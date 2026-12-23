import { createClient, type SupabaseClient } from "jsr:@supabase/supabase-js@2";
import { type DraftKind, geminiFailureCode, GeminiLimit, generateDraftText, phraseKey } from "./gemini.ts";

// 무료 한도를 초과해도 말투와 용도를 유지한다. 구체적인 사실은 각 기능이 검증한 뒤 붙인다.
const templates: Record<DraftKind, string> = {
  friendly: "궁금한 점은 언제든 편하게 물어봐 주세요.",
  formal: "문의 사항이 있으시면 언제든지 말씀해 주세요.",
  brief: "편하게 문의해 주세요.",
  detailed: "궁금한 점이 있으면 편하게 말씀해 주세요. 다음 수업에서 함께 확인해 봐요.",
  memo: "지난 수업에서 다시 연습해 보고 싶은 동작이 있나요?",
  renewal: "앞으로의 운동 계획을 함께 정해 볼까요? 수업 연장도 편하게 상의해 주세요.",
  coaching: "다음 수업에서 동작을 천천히 연습하며 자세를 함께 확인해 봐요.",
};

interface RequestContext {
  supabase: SupabaseClient;
  trainerId: string;
  memberId: string;
  model: string;
  apiKey: string;
  kind: DraftKind;
  // 검수할 내용이 바뀐 요청을 이전 결과로 덮지 않기 위한 내부 비교용이다.
  context: unknown;
  instant: boolean;
  json: (body: unknown, status?: number) => Response;
  log: (status: string, error?: string) => Promise<void>;
}

// 동일한 요청임을 비교할 수 있는 서명만 DB에 보낸다. 외부 AI 요청에는 포함하지 않는다.
async function requestSignature(request: RequestContext): Promise<string> {
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey(
    "raw", encoder.encode(request.apiKey), { name: "HMAC", hash: "SHA-256" }, false, ["sign"],
  );
  const input = JSON.stringify([
    "gyman-draft-v1", request.trainerId, request.memberId, request.model, request.kind, request.context,
  ]);
  const signature = await crypto.subtle.sign("HMAC", key, encoder.encode(input));
  return Array.from(new Uint8Array(signature), (value) => value.toString(16).padStart(2, "0")).join("");
}

async function existingDraft(req: RequestContext, id: string) {
  // 서비스 권한은 한도 관리에만 쓴다. 인수인계, 삭제, 검수 등으로 열람 권한이
  // 달라질 수 있으므로 반드시 현재 로그인한 사용자의 권한으로 본문을 다시 읽는다.
  const { supabase, trainerId, memberId, json } = req;
  if (req.kind === "memo") {
    const { data } = await supabase.from("member_notes").select("content,is_template")
      .eq("id", id).eq("trainer_id", trainerId).eq("member_id", memberId).eq("source", "ai_draft").maybeSingle();
    if (data) return json({ ok: true, noteId: id, content: data.content, fallback: data.is_template, reused: true });
  } else {
    const { data } = await supabase.from("outgoing_notifications").select("content,ai_generated")
      .eq("id", id).eq("trainer_id", trainerId).eq("target_member_id", memberId).eq("status", "draft").maybeSingle();
    if (data) return json({ ok: true, draftId: id, content: data.content, fallback: !data.ai_generated, reused: true });
  }
  return json({ ok: false, code: "draft_changed", message: "초안이 변경되었습니다. 목록을 새로고침해 주세요." }, 409);
}

interface PreparedDraft {
  text: string;
  fallback: boolean;
  source: "cached" | "gemini" | "instant" | "limit";
  finish: (id: string | null) => Promise<void>;
}

export async function prepareDraft(req: RequestContext): Promise<PreparedDraft | Response> {
  const { memberId, trainerId, apiKey, kind, model, log, json } = req;
  try {
    // 앱에서 직접 무료 횟수를 차감하거나 잠금을 조작하지 못하도록 두 RPC에만 사용한다.
    const budget = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    // 안내의 네 가지 말투는 같은 기능으로 묶고 센터에는 문구와 회원 정보를 남기지 않는다.
    const feature = kind === "memo" || kind === "renewal" || kind === "coaching" ? kind : "message";
    const { data, error } = await budget.rpc("reserve_draft_generation", {
      p_phrase_key: await phraseKey(model, kind), p_instant: req.instant,
      p_key: await requestSignature(req), p_member: memberId, p_trainer: trainerId, p_feature: feature,
    });
    if (error || !data) throw new Error("reservation_failed");
    if (data.state === "reuse") return await existingDraft(req, data.id);
    if (data.state === "busy") {
      return json({ ok: false, code: "duplicate_request", message: "같은 초안을 만들고 있습니다. 잠시 후 목록을 확인해 주세요." }, 409);
    }
    if (data.state !== "reserved" || !data.lease) throw new Error("reservation_failed");

    // 검수용으로 조립한 본문이 이 경계를 넘지 않게 모델의 반환값만 따로 둔다.
    let commonPhrase: string | null = null;
    const update = async (id: string | null, limit: string | null) => {
      // 저장까지 마친 초안을 재시도하지 않는다. 통신 실패 시에도 선점은 자동 만료된다.
      try {
        const result = await budget.rpc("finish_draft_generation", {
          p_phrase: id ? commonPhrase : null,
          p_lease: data.lease, p_result: id, p_limit: limit,
        });
        if (!result.error) return;
      } catch { /* 로그에는 오류 원문을 남기지 않는다. */ }
      await log("failed", "quota_update_failed");
    };
    let reason = data.fallback;
    const finish = async (id: string | null) => {
      await update(id, null);
      if (id) {
        if (reason) await log("blocked", reason);
        else await log("success");
      }
    };
    if (data.phrase) return { text: data.phrase, fallback: false, source: "cached", finish };
    if (!reason) {
      // 서버 버전이 맞지 않더라도 빠른 작성을 선택한 요청으로 외부 한도를 쓰지 않는다.
      if (req.instant) {
        await finish(null);
        throw new Error("instant_unavailable");
      }
      try {
        const { text } = await generateDraftText({ apiKey, model, kind });
        commonPhrase = text;
        return { text, fallback: false, source: "gemini", finish };
      } catch (error) {
        if (!(error instanceof GeminiLimit)) {
          await finish(null);
          await log("failed", geminiFailureCode(error));
          return json({ ok: false, code: "llm_failed", message: "AI 초안 생성에 실패했습니다. 잠시 후 다시 시도하거나 직접 작성해 주세요." }, 502);
        }
        // 제공자가 먼저 한도를 알리면 다음 요청도 잠시 멈춘다. 자동 재시도하지 않는다.
        reason = "gemini_http_429";
        await update(null, error.period);
      }
    }
    return { text: templates[kind], fallback: true, source: reason === "instant" ? "instant" : "limit", finish };
  } catch {
    await log("failed", "quota_unavailable");
    return json({ ok: false, code: "quota_unavailable", message: "AI 한도를 확인할 수 없습니다. 잠시 후 다시 시도해 주세요." }, 503);
  }
}
