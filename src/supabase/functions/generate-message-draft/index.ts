// =====================================================================
// generate-message-draft — AI-B 회원 안내 메시지 초안 생성 (Phase 1.9 + 1.11)
//
// 흐름 (모두 트레이너 JWT 컨텍스트 = RLS 적용):
//   1) 인증 확인 (verify_jwt=true 기본)
//   2) 입력 검증 (memberId, triggerType)
//   3) 회원 조회 + AI 사용 동의(ai_consent_effective) 확인 — 거부 시 차단
//      ※ 트레이너 기록(ai_consent) AND NOT 회원 거부(ai_consent_member_optout).
//        회원이 거부하면 트레이너가 켜도 전송되지 않는다 (0040).
//   4) 일일 호출 한도(비용 가드) 확인 — 초과 시 차단
//   5) 실제 예약과 계약은 Gyman 서버에서만 확인한다.
//   6) Gemini는 지정된 말투의 공통 마무리 문장만 작성한다.
//   7) 회원과 일정 정보를 내부에서 결합한 뒤 검수함에 저장한다.
//
// 환경변수(supabase secrets):
//   LLM_API_KEY   : Gemini API 키 (필수)
//   LLM_MODEL     : 모델명 (기본값은 _shared/gemini.ts에서 관리)
//   AI_DAILY_LIMIT: 트레이너 1인 일일 성공 호출 한도 (기본 50)
//
// 참고: docs/develop_plan.md §4 1.9/1.11, §6, 와이어 06_ai_review.md.
// =====================================================================

import { createClient } from "jsr:@supabase/supabase-js@2";
import { geminiFailureCode, geminiModel, generateDraftText, noticeKind } from "../_shared/gemini.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

const MODEL = geminiModel(Deno.env.get("LLM_MODEL"));
const DAILY_LIMIT = Number(Deno.env.get("AI_DAILY_LIMIT") ?? "50");

// 수업 시각이나 잔여 횟수가 외부로 새지 않도록 안내 목적별 본문은 서버에서 조립한다.
const noticeTypes = new Set([
  "manual", "pre_session", "renewal_five_left", "renewal_half", "renewal_expiring", "late_cancel_notice",
]);

// JSON 응답 헬퍼.
function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

const duplicateNotice = {
  ok: false,
  code: "notice_exists",
  message: "이미 안내가 만들어졌거나 처리된 수업입니다. 검수 목록을 확인해 주세요.",
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return json({ ok: false, code: "method_not_allowed" }, 405);
  }

  // 트레이너 JWT 컨텍스트 클라이언트 — 모든 DB 접근에 RLS 적용.
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) {
    return json({ ok: false, code: "unauthorized" }, 401);
  }
  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_ANON_KEY")!,
    { global: { headers: { Authorization: authHeader } } },
  );

  const { data: userData } = await supabase.auth.getUser();
  const trainer = userData.user;
  if (!trainer) {
    return json({ ok: false, code: "unauthorized" }, 401);
  }

  // ----- 입력 -----
  let payload: {
    memberId?: string;
    triggerType?: string;
    tone?: string;
    sessionId?: string;
  };
  try {
    payload = await req.json();
  } catch {
    return json({ ok: false, code: "bad_request", message: "JSON 본문 필요" }, 400);
  }
  const memberId = payload?.memberId;
  const triggerType = payload?.triggerType ?? "manual";
  const kind = noticeKind(payload?.tone ?? "친근하게");
  if (typeof memberId !== "string" || !memberId.trim() || !noticeTypes.has(triggerType) || !kind) {
    return json({ ok: false, code: "bad_request", message: "회원, 안내 유형과 말투를 확인해 주세요." }, 400);
  }

  // ai_call_logs 기록 헬퍼 (실패해도 본 흐름을 막지 않음).
  const log = async (status: string, error?: string) => {
    try {
      await supabase.from("ai_call_logs").insert({
        trainer_id: trainer.id,
        member_id: memberId,
        function_name: "generate-message-draft",
        trigger_type: triggerType,
        status,
        model: MODEL,
        error,
      });
    } catch (_) {
      // 로깅 실패는 무시 — 핵심 동작 우선.
    }
  };

  // ----- 3) 회원 + 동의 확인 (RLS 가 본인 담당 회원만 노출) -----
  const { data: member, error: memberErr } = await supabase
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
        message: "회원이 AI 사용에 동의하지 않았습니다. 수동으로 작성해 주세요.",
      },
      403,
    );
  }

  // ----- 4) 일일 호출 한도(비용 가드) -----
  // KST 기준 오늘 시작 이후의 성공 호출 수.
  const kstNow = new Date(Date.now() + 9 * 60 * 60 * 1000);
  const todayKst = kstNow.toISOString().slice(0, 10); // YYYY-MM-DD (KST)
  const todayStartIso = new Date(`${todayKst}T00:00:00+09:00`).toISOString();
  // trainer_id 를 명시적으로 건다 — 현재는 RLS(0017, trainer_id=auth.uid())가
  // 암묵적으로 본인 행만 세지만, 향후 admin read 정책 등이 추가돼도 '1인 한도'가
  // 전체 합산으로 새지 않도록 방어한다(defense in depth).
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
        message: "오늘 AI 생성 한도를 초과했습니다. 내일 다시 시도하거나 수동 작성해 주세요.",
      },
      429,
    );
  }

  // ----- pre_session: 내일 '예정(scheduled)' 수업이 실제로 있는지 검증 -----
  // 트리거 이름만 믿고 "내일 수업 있다"는 안내를 만들면, 취소/미존재 시 거짓 안내가 됨.
  // 내일 수업 시각은 Gemini 응답을 받은 뒤 안내에 넣는다.
  let resolvedSessionId: string | null = payload.sessionId ?? null;
  // 서버 저장 시 예약 변경을 확인한다. 외부 모델에는 시각을 전달하지 않는다.
  let sourceScheduledAt: string | null = null;
  let tomorrowSessionTime: string | null = null;
  if (triggerType === "pre_session") {
    // 정기 안내와 같은 수업 및 중복 기준을 쓴다. 본문이나 이전 담당자 정보는 조회하지 않는다.
    const { data: tom, error: lookupError } = await supabase.rpc("pre_session_candidate", {
      p_member_id: memberId,
      p_session_id: payload.sessionId ?? null,
    });
    if (lookupError) {
      await log("failed", "schedule_check_failed");
      return json({ ok: false, code: "schedule_check_failed", message: "내일 수업 정보를 다시 확인해 주세요." }, 503);
    }
    if (!tom) {
      await log("blocked", "no_scheduled_session");
      return json(
        {
          ok: false,
          code: "no_scheduled_session",
          message:
            "내일 예정된 수업이 없습니다(취소되었거나 일정 없음). 일정을 확인하거나 다른 안내 종류를 선택해 주세요.",
        },
        409,
      );
    }
    if (tom.already_handled) {
      await log("blocked", "notice_exists");
      return json(duplicateNotice, 409);
    }
    resolvedSessionId = tom.id as string;
    // 예약에 입력한 시각을 그대로 저장하므로 별도 시차를 더하면 밤 수업의 날짜가 밀린다.
    sourceScheduledAt = tom.scheduled_at as string;
    const scheduled = new Date(sourceScheduledAt);
    const hh = String(scheduled.getUTCHours()).padStart(2, "0");
    const mm = String(scheduled.getUTCMinutes()).padStart(2, "0");
    tomorrowSessionTime = `${hh}:${mm}`;
  }

  let detail = "";
  if (tomorrowSessionTime) {
    detail = `내일 ${tomorrowSessionTime}에 수업이 예정되어 있어요.`;
  } else if (triggerType.startsWith("renewal_")) {
    const { data: status, error } = await supabase.from("v_contract_status")
      .select("remaining_sessions, end_date").eq("member_id", memberId)
      .eq("trainer_id", trainer.id).order("remaining_sessions").limit(1).maybeSingle();
    if (error || !status) {
      await log("blocked", "contract_unavailable");
      return json({ ok: false, code: "contract_unavailable", message: "담당 계약을 확인해 주세요." }, 409);
    }
    const expiry = triggerType === "renewal_expiring" && status.end_date
      ? ` 계약 만료 예정일은 ${status.end_date}입니다.` : "";
    detail = `현재 남은 수업은 ${Math.max(0, Number(status.remaining_sessions))}회입니다.${expiry} 다음 수업 계획을 함께 정해 봐요.`;
  } else if (triggerType === "late_cancel_notice") {
    detail = "당일 취소 시 수업 차감 기준을 확인해 주세요.";
  }

  // ----- 6) Gemini 호출 (실패 시 폴백용 구조화 에러) -----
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
    draft = await generateDraftText({ apiKey, model: MODEL, kind });
  } catch (e) {
    await log("failed", geminiFailureCode(e));
    return json(
      {
        ok: false,
        code: "llm_failed",
        message: "AI 초안 생성에 실패했습니다. 잠시 후 다시 시도하거나 수동으로 작성해 주세요.",
      },
      502,
    );
  }

  const finalContent = [`${member.name}님,`, detail, draft.text].filter(Boolean).join(" ");
  // 발송 예정: pre_session 은 오늘 20:00(KST), 그 외는 1시간 뒤(검수 여유).
  const scheduledFor = triggerType === "pre_session"
    ? new Date(`${todayKst}T20:00:00+09:00`).toISOString()
    : new Date(Date.now() + 60 * 60 * 1000).toISOString();

  const { data: inserted, error: insertErr } = await supabase
    .from("outgoing_notifications")
    .insert({
      trainer_id: trainer.id,
      target_member_id: memberId,
      source_session_id: resolvedSessionId,
      source_scheduled_at: sourceScheduledAt,
      trigger_type: triggerType,
      content: finalContent,
      status: "draft",
      ai_generated: true,
      ai_original_content: finalContent,
      scheduled_for: scheduledFor,
    })
    .select("id")
    .single();

  if (insertErr || !inserted) {
    // AI 응답을 기다리는 동안 정기 작업 또는 인수인계에서 먼저 처리했을 수 있다.
    if (triggerType === "pre_session" && insertErr?.code === "23505") {
      await log("blocked", "notice_exists");
      return json(duplicateNotice, 409);
    }
    if (triggerType === "pre_session" && insertErr?.code === "PT409") {
      await log("blocked", "schedule_changed");
      return json({ ok: false, code: "schedule_changed", message: "수업 또는 담당자가 바뀌었습니다. 일정을 다시 확인해 주세요." }, 409);
    }
    await log("failed", "insert_failed");
    return json(
      { ok: false, code: "save_failed", message: "초안 저장에 실패했습니다." },
      500,
    );
  }

  await log("success");
  return json({ ok: true, draftId: inserted.id, content: finalContent });
});
