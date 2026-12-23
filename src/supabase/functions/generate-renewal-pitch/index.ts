// =====================================================================
// generate-renewal-pitch — AI 재등록 유도 멘트 초안 생성 (Phase 1.9 확장 + 1.11)
//
// 재등록 알림이 뜬 회원에 대해, 그동안의 "성장 근거"(운동 중량 변화 + 인바디 변화)를
// 모아 재등록을 자연스럽게 유도하는 안내 메시지 초안을 만든다. 초안은
// outgoing_notifications 에 trigger_type='renewal_pitch', status='draft' 로 쌓이고,
// 기존 AI 검수 허브(1.9) → 승인 → markSent 게이트를 그대로 통과해야 회원에게 간다.
//
// 흐름(모두 트레이너 JWT 컨텍스트 = RLS 적용):
//   1) 인증 확인 (verify_jwt=true 기본)
//   2) 입력 검증 (memberId, contractId?)
//   3) 회원 조회 + AI 사용 동의(ai_consent_effective) 확인 — 거부 시 차단
//      ※ 트레이너 기록(ai_consent) AND NOT 회원 거부(ai_consent_member_optout).
//        회원이 거부하면 트레이너가 켜도 전송되지 않는다 (0040).
//   4) 일일 호출 한도(비용 가드) 확인 — 초과 시 차단
//   5) 진척 근거 수집: 계약 현황(v_contract_status) + 종목별 중량 향상 + 인바디 변화
//   6) 근거가 하나도 없으면 차단(no_progress_data) — "성장"을 지어내지 않기 위함
//   7) Gemini에는 공통 재등록 권유 문장만 요청한다.
//   8) 이름과 성과는 서버에서 결합해 트레이너 검수함에만 저장한다.
//
// 환경변수(supabase secrets): LLM_API_KEY(필수) / LLM_MODEL / AI_DAILY_LIMIT.
// 모델 선택과 응답 처리는 다른 초안 함수와 공유한다.
// 참고: docs/develop_plan.md §4 1.7/1.9/1.11, 와이어 06_ai_review.md.
// =====================================================================

import { createClient } from "jsr:@supabase/supabase-js@2";
import { geminiModel, generateDraftText } from "../_shared/gemini.ts";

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

// exercises JSON 한 종목의 최고 세트 중량(kg). 세트가 없으면 0.
// 도메인 WeightTrendCalculator._topSetWeight 와 동일 규칙(그날 든 제일 무거운 무게).
// deno-lint-ignore no-explicit-any
function topSetWeight(ex: any): number {
  const sets = Array.isArray(ex?.sets) ? ex.sets : [];
  let top = 0;
  for (const s of sets) {
    const w = Number(s?.weight) || 0;
    if (w > top) top = w;
  }
  return top;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return json({ ok: false, code: "method_not_allowed" }, 405);
  }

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

  // ----- 입력 -----
  let payload: { memberId?: string; contractId?: string };
  try {
    payload = await req.json();
  } catch {
    return json({ ok: false, code: "bad_request", message: "JSON 본문 필요" }, 400);
  }
  const memberId = payload?.memberId;
  const contractId = payload?.contractId;
  if (typeof memberId !== "string" || !memberId.trim() ||
    (contractId != null && (typeof contractId !== "string" || !contractId.trim()))) {
    return json({ ok: false, code: "bad_request", message: "회원 또는 계약 정보를 확인해 주세요." }, 400);
  }

  // ai_call_logs 기록 헬퍼 (실패해도 본 흐름을 막지 않음).
  const log = async (status: string, error?: string) => {
    try {
      await supabase.from("ai_call_logs").insert({
        trainer_id: trainer.id,
        member_id: memberId,
        function_name: "generate-renewal-pitch",
        trigger_type: "renewal_pitch",
        status,
        model: MODEL,
        error: error?.slice(0, 500),
      });
    } catch (_) { /* 로깅 실패는 무시 */ }
  };

  // ----- 3) 회원 + 동의 확인 (RLS 가 본인 담당 회원만 노출) -----
  const { data: member, error: memberErr } = await supabase
    // 센터 관리자 겸직자도 인계한 회원의 자료를 모델에 보낼 수 없어야 한다.
    .from("v_trainer_members")
    .select("id, name, ai_consent_effective")
    .eq("id", memberId)
    .maybeSingle();

  if (memberErr || !member) {
    await log("blocked", "member_not_found_or_forbidden");
    return json(
      { ok: false, code: "not_found", message: "회원을 찾을 수 없습니다." },
      404,
    );
  }
  if (member.ai_consent_effective !== true) {
    await log("blocked", "consent_required");
    return json(
      {
        ok: false,
        code: "consent_required",
        message: "회원이 AI 사용에 동의하지 않았습니다. 멘트를 직접 작성해 주세요.",
      },
      403,
    );
  }

  // ----- 4) 일일 호출 한도(비용 가드) -----
  // KST 기준 오늘 시작 이후의 성공 호출 수. trainer_id 를 명시적으로 걸어
  // '1인 한도'가 전체 합산으로 새지 않게 방어(defense in depth).
  const kstNow = new Date(Date.now() + 9 * 60 * 60 * 1000);
  const todayKst = kstNow.toISOString().slice(0, 10);
  const todayStartIso = new Date(`${todayKst}T00:00:00+09:00`).toISOString();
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

  // ----- 5a) 계약 현황 (재등록 시급성) -----
  // contractId 가 오면 그 계약을, 없으면 잔여가 가장 적은(가장 시급한) 활성 계약을 본다.
  let statusQuery = supabase
    .from("v_contract_status")
    .select("contract_id, remaining_sessions")
    .eq("member_id", memberId)
    .eq("trainer_id", trainer.id);
  statusQuery = contractId
    ? statusQuery.eq("contract_id", contractId)
    : statusQuery.order("remaining_sessions", { ascending: true });
  const dataFailure = async () => {
    await log("failed", "evidence_query_failed");
    return json({
      ok: false, code: "data_failed", message: "재등록 근거를 불러오지 못했습니다.",
    }, 500);
  };
  const { data: status, error: statusError } = await statusQuery.limit(1).maybeSingle();
  if (statusError) return await dataFailure();
  // 오래된 알림에서 다른 계약의 자료로 초안을 만들지 않는다.
  if (!status) {
    await log("blocked", "contract_not_found");
    return json({
      ok: false, code: "not_found", message: "담당 계약을 다시 확인해 주세요.",
    }, 404);
  }
  // 잔여 횟수에는 노쇼와 당일 취소도 차감되므로 실제 참여 횟수는 따로 센다.
  const completed = await supabase.from("sessions")
    .select("id", { count: "exact", head: true })
    .eq("contract_id", status.contract_id).eq("status", "done");
  if (completed.error || completed.count == null) return await dataFailure();
  const attended = completed.count;

  // ----- 5b) 종목별 중량 향상 (done 수업의 운동기록) -----
  // 장기 회원도 최신 수업이 빠지지 않게 최근 300건을 받은 다음 과거부터 비교한다.
  const { data: sessRows, error: sessionError } = await supabase
    .from("sessions")
    .select(`
      session_records(exercises),
      pt_contracts!inner(member_id, trainer_id, deleted_at)
    `)
    .eq("pt_contracts.member_id", memberId)
    .eq("pt_contracts.trainer_id", trainer.id)
    .is("pt_contracts.deleted_at", null)
    .eq("status", "done")
    .order("scheduled_at", { ascending: false })
    .limit(300);
  if (sessionError) return await dataFailure();

  const byExercise = new Map<string, { first: number; last: number }>();
  for (const s of (sessRows ?? []).reverse()) {
    const rec = Array.isArray(s.session_records)
      ? s.session_records[0]
      : s.session_records;
    const exs = rec?.exercises;
    if (!Array.isArray(exs)) continue;
    // 한 수업 안에서 같은 종목이 여러 번 나오면 최고중량으로 먼저 합친다.
    const topThisSession = new Map<string, number>();
    for (const ex of exs) {
      const name = typeof ex?.name === "string" ? ex.name.trim() : "";
      if (!name) continue;
      const top = topSetWeight(ex);
      if (top <= 0) continue; // 맨몸/무게 미기록은 중량 변화에서 제외
      const prev = topThisSession.get(name) ?? 0;
      if (top > prev) topThisSession.set(name, top);
    }
    for (const [name, top] of topThisSession) {
      const p = byExercise.get(name);
      if (!p) {
        byExercise.set(name, { first: top, last: top });
      } else {
        // 오름차순이라 나중 수업이 last 를 덮어쓴다.
        p.last = top;
      }
    }
  }
  // 가장 큰 변화 한 건만 골라 실제 기록과 권유 문장을 구분한다.
  const improvement = [...byExercise.entries()]
    .map(([name, p]) => ({ name, gain: p.last - p.first, first: p.first, last: p.last }))
    .filter((x) => x.gain > 0)
    .sort((a, b) => b.gain - a.gain)[0];

  // ----- 5c) 인바디 변화 (첫 측정 → 최신 측정) -----
  // AI 사용 동의만으로는 인바디를 조회하지 않는다. 확인 실패 시에도 수업 근거만 사용한다.
  let sensitiveConsent = false;
  try {
    const consent = await supabase.rpc("member_sensitive_consent", { p_member_id: memberId });
    sensitiveConsent = !consent.error && consent.data === true;
  } catch (_) { /* 동의가 확인되지 않으면 인바디 조회를 생략한다. */ }
  // 비교 가능 여부만 필요하다. 실제 수치와 측정일은 DB에서 가져오지 않는다.
  let comparable = false;
  if (sensitiveConsent) {
    const counts = await Promise.all(
      ["weight_kg", "skeletal_muscle_kg", "body_fat_pct"].map((metric) =>
        supabase.from("body_measurements")
          .select("id", { count: "exact", head: true })
          .eq("member_id", memberId).not(metric, "is", null)
      ),
    );
    if (counts.some((result) => result.error)) return await dataFailure();
    comparable = counts.some((result) => (result.count ?? 0) >= 2);
  }
  const hasEvidence = improvement || comparable || attended >= 1;
  if (!hasEvidence) {
    await log("blocked", "no_progress_data");
    return json(
      {
        ok: false,
        code: "no_progress_data",
        message:
          "분석할 운동/인바디 기록이 없습니다. 수업 기록이나 인바디 측정을 남긴 뒤 다시 시도하거나 직접 작성해 주세요.",
      },
      409,
    );
  }

  // ----- Gemini 초안 생성 -----
  const apiKey = Deno.env.get("LLM_API_KEY");
  if (!apiKey) {
    await log("failed", "missing_api_key");
    return json(
      { ok: false, code: "llm_failed", message: "AI 키가 설정되지 않았습니다." },
      502,
    );
  }

  let draft;
  try {
    draft = await generateDraftText({ apiKey, model: MODEL, kind: "renewal" });
  } catch (e) {
    await log("failed", e instanceof Error ? e.message : String(e));
    return json(
      {
        ok: false,
        code: "llm_failed",
        message: "AI 멘트 생성에 실패했습니다. 잠시 후 다시 시도하거나 직접 작성해 주세요.",
      },
      502,
    );
  }

  const facts: string[] = [];
  if (improvement) {
    facts.push(`${improvement.name} 최고 중량이 ${improvement.first}kg에서 ${improvement.last}kg으로 늘었어요.`);
  }
  if (attended > 0) facts.push(`이번 계약에서 ${attended}회 함께 운동했어요.`);
  const remaining = Math.max(0, Number(status.remaining_sessions));
  facts.push(`남은 수업은 ${remaining}회입니다.`);
  if (comparable) facts.push("인바디 기록도 함께 비교해 봐요.");
  const finalContent = `${member.name}님, ${facts.join(" ")} ${draft.text}`;
  // 재등록 멘트는 트레이너 승인 즉시(markSent) 발송되는 흐름이라 scheduled_for 는
  // 검수 여유용 placeholder(1시간 뒤)로 둔다.
  const scheduledFor = new Date(Date.now() + 60 * 60 * 1000).toISOString();

  const { data: inserted, error: insertErr } = await supabase
    .from("outgoing_notifications")
    .insert({
      trainer_id: trainer.id,
      target_member_id: memberId,
      // 특정 수업이 아니라 누적 진척 기반이라 source_session_id 는 없음.
      source_session_id: null,
      trigger_type: "renewal_pitch",
      content: finalContent,
      status: "draft",
      ai_generated: true,
      uses_sensitive_data: comparable,
      ai_prompt_snapshot: draft.promptSnapshot,
      ai_original_content: finalContent,
      scheduled_for: scheduledFor,
    })
    .select("id")
    .single();

  if (insertErr?.code === "PT409") {
    await log("blocked", "consent_changed");
    return json({ ok: false, code: "consent_changed", message: "동의 상태가 바뀌었습니다. 초안을 다시 생성해 주세요." }, 409);
  }
  if (insertErr || !inserted) {
    await log("failed", `insert_failed: ${insertErr?.message ?? "unknown"}`);
    return json(
      { ok: false, code: "save_failed", message: "초안 저장에 실패했습니다." },
      500,
    );
  }

  await log("success");
  return json({ ok: true, draftId: inserted.id, content: finalContent });
});
