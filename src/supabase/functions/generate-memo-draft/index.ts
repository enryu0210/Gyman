// =====================================================================
// generate-memo-draft — AI-C 트레이너 전용 메모 초안 생성 (Phase 1.10 + 1.11)
//
// 수업 기록(condition/pain/next_memo/exercises)을 바탕으로 트레이너 "본인만 보는"
// 메모 초안을 만들어 member_notes 에 source='ai_draft', visibility='trainer_only' 로
// 적재한다. RLS(notes_member_deny)로 회원에게는 어떤 경우에도 안 보임.
//
// Gemini에는 공통 질문만 요청한다. 수업 요약은 Gyman 내부에서 조립한다.
//   - ai_draft 로만 저장. ai_confirmed(확정)는 트레이너가 검수 후 앱에서 전환.
//
// 모델 선택과 응답 처리는 다른 초안 함수와 공유한다.
// 참고: docs/develop_plan.md §4 1.10/1.11, 와이어 06_ai_review.md 6.4.
// =====================================================================

import { createClient } from "jsr:@supabase/supabase-js@2";
import { geminiModel, generateDraftText } from "../_shared/gemini.ts";
import { conditionInKorean, localizeMemoConditions } from "./condition_text.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

const MODEL = geminiModel(Deno.env.get("LLM_MODEL"));
const DAILY_LIMIT = Number(Deno.env.get("AI_DAILY_LIMIT") ?? "50");

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ ok: false, code: "method_not_allowed" }, 405);

  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return json({ ok: false, code: "unauthorized" }, 401);

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_ANON_KEY")!,
    { global: { headers: { Authorization: authHeader } } },
  );

  const { data: userData } = await supabase.auth.getUser();
  const trainer = userData.user;
  if (!trainer) return json({ ok: false, code: "unauthorized" }, 401);

  let payload: { memberId?: string; sessionId?: string };
  try {
    payload = await req.json();
  } catch {
    return json({ ok: false, code: "bad_request", message: "JSON 본문 필요" }, 400);
  }
  const memberId = payload.memberId;
  if (!memberId) {
    return json({ ok: false, code: "bad_request", message: "memberId 필요" }, 400);
  }

  const log = async (status: string, error?: string) => {
    try {
      await supabase.from("ai_call_logs").insert({
        trainer_id: trainer.id,
        member_id: memberId,
        function_name: "generate-memo-draft",
        trigger_type: "session_memo",
        status,
        model: MODEL,
        error: error?.slice(0, 500),
      });
    } catch (_) { /* 로깅 실패는 무시 */ }
  };

  // ----- 기반 수업 선택 (sessionId 미지정 시 최근 done 수업) -----
  let q = supabase.from("sessions").select(`
      id, scheduled_at, status,
      session_records(condition, pain, next_memo, exercises),
      pt_contracts!inner(member_id, member_profiles!inner(ai_consent_effective))
    `).eq("pt_contracts.member_id", memberId)
      // 센터 관리자도 직접 담당하는 수업만 개인 메모로 요약할 수 있다.
      .eq("pt_contracts.trainer_id", trainer.id);
  q = payload.sessionId
    ? q.eq("id", payload.sessionId)
    : q.eq("status", "done").order("scheduled_at", { ascending: false });
  const { data: sessRows, error: sessErr } = await q.limit(1);
  const session = sessRows?.[0];
  if (sessErr || !session) {
    await log("blocked", "no_session");
    return json(
      {
        ok: false,
        code: "no_session",
        message: "메모의 기반이 될 수업 기록이 없습니다. 수업을 먼저 기록해 주세요.",
      },
      404,
    );
  }

  // deno-lint-ignore no-explicit-any
  const contract = (session as any).pt_contracts;
  const member = contract.member_profiles;
  if (member.ai_consent_effective !== true) {
    await log("blocked", "consent_required");
    return json(
      {
        ok: false,
        code: "consent_required",
        message: "회원이 AI 사용에 동의하지 않았습니다. 메모를 직접 작성해 주세요.",
      },
      403,
    );
  }

  // ----- 일일 한도 -----
  const kstNow = new Date(Date.now() + 9 * 60 * 60 * 1000);
  const todayKst = kstNow.toISOString().slice(0, 10);
  const todayStartIso = new Date(`${todayKst}T00:00:00+09:00`).toISOString();
  // trainer_id 를 명시적으로 건다 — 현재는 RLS(0017, trainer_id=auth.uid())가
  // 암묵적으로 본인 행만 세지만, 향후 admin read 정책 등이 추가돼도 '1인 한도'가
  // 전체 합산으로 새지 않도록 방어한다(generate-message-draft/-renewal-pitch 와 대칭).
  const { count } = await supabase
    .from("ai_call_logs")
    .select("*", { count: "exact", head: true })
    .eq("trainer_id", trainer.id)
    .eq("status", "success")
    .gte("created_at", todayStartIso);
  if ((count ?? 0) >= DAILY_LIMIT) {
    await log("blocked", "rate_limited");
    return json(
      {
        ok: false,
        code: "rate_limited",
        message: "오늘 AI 생성 한도를 초과했습니다. 내일 다시 시도하거나 직접 작성해 주세요.",
      },
      429,
    );
  }

  // 자유 입력에는 이름 이외의 연락처와 통증 기록도 있을 수 있어 내부 요약에만 사용한다.
  const rec = Array.isArray(session.session_records)
    ? session.session_records[0] : session.session_records;
  const condition = conditionInKorean(rec?.condition);
  const exerciseNames = Array.isArray(rec?.exercises)
    ? rec.exercises.map((item: { name?: unknown }) =>
      typeof item?.name === "string" ? item.name.trim() : ""
    ).filter(Boolean).join(", ")
    : "";

  // 기록 내용이 비어 있으면 모델이 메모를 지어낸다(환각: 없는 비대칭/통증 등).
  // 컨디션/통증/메모/종목 중 하나도 없으면 생성을 막는다(목적은 프로필이라 제외).
  const hasRecordContent = Boolean(
    condition ||
      (rec?.pain && String(rec.pain).trim()) ||
      (rec?.next_memo && String(rec.next_memo).trim()) ||
      exerciseNames,
  );
  if (!hasRecordContent) {
    await log("blocked", "no_record_content");
    return json(
      {
        ok: false,
        code: "no_record_content",
        message:
          "수업 기록 내용(컨디션/통증/메모/종목)이 비어 있어 메모를 생성할 수 없습니다. 수업 기록을 입력한 뒤 다시 시도해 주세요.",
      },
      409,
    );
  }

  // ----- Gemini 초안 생성 -----
  const apiKey = Deno.env.get("LLM_API_KEY");
  if (!apiKey) {
    await log("failed", "missing_api_key");
    return json({ ok: false, code: "llm_failed", message: "AI 키가 설정되지 않았습니다." }, 502);
  }

  let draft;
  try {
    draft = await generateDraftText({ apiKey, model: MODEL, kind: "memo" });
  } catch (e) {
    await log("failed", e instanceof Error ? e.message : String(e));
    return json(
      {
        ok: false,
        code: "llm_failed",
        message: "AI 메모 초안 생성에 실패했습니다. 잠시 후 다시 시도하거나 직접 작성해 주세요.",
      },
      502,
    );
  }

  // 모델은 회원 기록을 모르므로 확인 질문과 실제 기록을 구분해 표시한다.
  const summary = [
    exerciseNames && `진행 종목 · ${exerciseNames}`,
    condition && `컨디션은 ${condition} 상태로 확인됨.`,
    rec?.pain?.trim() && `통증 및 특이사항 · ${rec.pain.trim()}`,
    rec?.next_memo?.trim() && `다음 수업 메모 · ${rec.next_memo.trim()}`,
    `다음 확인 질문 · ${localizeMemoConditions(draft.text)}`,
  ];
  const finalContent = summary.filter(Boolean).map((line) => `• ${line}`).join("\n");

  const { data: inserted, error: insertErr } = await supabase
    .from("member_notes")
    .insert({
      member_id: memberId,
      trainer_id: trainer.id,
      content: finalContent,
      visibility: "trainer_only",
      source: "ai_draft",
      source_session_id: session.id,
    })
    .select("id")
    .single();

  if (insertErr || !inserted) {
    await log("failed", `insert_failed: ${insertErr?.message ?? "unknown"}`);
    return json({ ok: false, code: "save_failed", message: "메모 초안 저장에 실패했습니다." }, 500);
  }

  await log("success");
  return json({ ok: true, noteId: inserted.id, content: finalContent });
});
