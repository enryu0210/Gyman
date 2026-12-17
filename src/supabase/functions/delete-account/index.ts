// =====================================================================
// delete-account — 회원 탈퇴(익명화) 처리 (운톡 불만 #1 해결 + Phase 3.5)
//
// 왜 Edge Function 인가:
//   클라 anon 키로는 (1) auth.users 삭제 불가, (2) user_id=NULL 분리 등
//   RLS 밖 작업이 막힌다. 둘 다 service_role 이 필요해 서버에서만 수행한다.
//
// 인증된 사용자 본인만 요청할 수 있다. 프로필을 지우기 전에 업로드한 사진을 정리하고,
// 0047의 서버 전용 함수에서 대화·일지 정리, 익명화, 탈퇴 기록을 한 트랜잭션으로 처리한다.
// 이후 인증 계정 삭제가 실패해도 동일한 사용자가 다시 요청할 수 있다.
//
// ── 삭제 범위 — "회원이 올린 것"만 지운다 (사용자 결정, 2026-08-01) ──────
//   기준: 업로드·작성 주체가 회원인가, 트레이너인가.
//   트레이너가 만든 것은 회원이 나가도 트레이너의 자산으로 남는다.
//
//   지운다:
//     - self_workout_logs        회원이 직접 쓴 운동 일지 (0028, member 가 INSERT)
//     - chat-images 의 "{uid}/"  회원이 채팅에 올린 사진 (0026, key 첫 세그먼트=업로더)
//     - messages (양방향)        아래 ⚠ 참조
//
//   남긴다 (전부 트레이너가 만든 것):
//     - class_videos / class-videos      트레이너가 촬영·업로드 (0027)
//     - body_assessments / body-photos   recorded_by = 트레이너 (0039)
//     - body_measurements                recorded_by = 트레이너 (0023)
//     - member_notes / member_conditions 트레이너 작성 (0004 / 0036)
//     - sessions·contracts               수업·계약 기록
//
//   ⚠ 채팅만 이 기준으로 쪼갤 수 없다. messages.sender_id/receiver_id 는
//     auth.users 를 참조하면서 **ON DELETE 절이 없는 유일한 FK**(NO ACTION)다.
//     회원 계정을 지우려면 그를 참조하는 행이 0이어야 하므로, 트레이너가 보낸
//     메시지도 함께 지울 수밖에 없다. 대화는 원래 양쪽이 같이 만든 것이고,
//     상대가 사라진 반쪽 대화는 스키마상 저장이 불가능하다.
//
//     ※ 알려진 한계: 대화가 지워지면 트레이너가 그 대화에 올렸던 사진은
//       chat-images 에 참조 없는 객체로 남는다. 트레이너 자산이라 규칙상
//       지우지 않는다 — 스토리지 정리 잡의 대상.
//
// verify_jwt: 기본값(true) 유지 — 인증된 사용자만 본인 계정을 지운다.
// 참고: docs/legal_docs_gap_check.md A-1, docs/untok_improvement_plan.md §5 A,
//       migrations 0006(messages FK)·0026·0028·0034·0047.
// =====================================================================

import { createClient, type SupabaseClient } from "jsr:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

/// Storage 한 폴더 아래의 객체를 전부 지운다.
///
/// list() 는 한 번에 다 주지 않으므로(기본 100건) 빈 페이지가 나올 때까지 돈다.
/// 페이지를 지우면 뒤가 앞으로 당겨지므로 offset 을 올리지 않고 **항상 첫 페이지**를
/// 다시 읽는다 — offset 을 올리면 삭제로 당겨진 만큼을 건너뛰어 남는 게 생긴다.
///
/// 반환: 지운 객체 수. 실패하면 throw (호출부가 탈퇴를 중단시킨다).
async function removeFolder(
  admin: SupabaseClient,
  bucket: string,
  folder: string,
): Promise<number> {
  const PAGE = 100;
  // 무한 루프 방지 — 삭제가 조용히 실패하면 같은 페이지가 계속 나온다.
  const MAX_PAGES = 200;
  let removed = 0;

  for (let page = 0; page < MAX_PAGES; page++) {
    const { data: files, error: listErr } = await admin
      .storage.from(bucket).list(folder, { limit: PAGE });
    if (listErr) throw listErr;
    if (!files || files.length === 0) return removed;

    // 이전 앱에서 하위 경로를 썼더라도 회원 본인 폴더 안의 파일만 정리한다.
    for (const entry of files.filter((file) => file.id === null)) {
      if (!entry.name || entry.name === "." || entry.name === ".." || entry.name.includes("/")) {
        throw new Error("잘못된 사진 디렉터리입니다.");
      }
      removed += await removeFolder(admin, bucket, `${folder}/${entry.name}`);
    }
    const paths = files
      .filter((file) => file.name && file.id !== null)
      .map((file) => `${folder}/${file.name}`);
    if (paths.length === 0) continue;

    const { error: rmErr } = await admin.storage.from(bucket).remove(paths);
    if (rmErr) throw rmErr;
    removed += paths.length;
  }

  // 여기 도달 = 200페이지를 지웠는데도 계속 남음. 조용히 넘기면 안 된다.
  throw new Error(`removeFolder: ${bucket}/${folder} 정리가 끝나지 않음`);
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ ok: false, code: "method_not_allowed" }, 405);

  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return json({ ok: false, code: "unauthorized" }, 401);

  const url = Deno.env.get("SUPABASE_URL")!;
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

  // 1) 호출자 식별 — 본인 JWT 컨텍스트로 uid 확인(여기서 service_role 안 씀).
  const caller = createClient(url, anonKey, {
    global: { headers: { Authorization: authHeader } },
  });
  const { data: userData } = await caller.auth.getUser();
  const user = userData.user;
  if (!user) return json({ ok: false, code: "unauthorized" }, 401);
  const uid = user.id;

  // service_role 미주입(설정 누락) 방어 — 잘못 삭제하느니 막는다.
  if (!serviceKey) {
    return json(
      { ok: false, code: "server_misconfigured", message: "서버 설정 오류로 탈퇴를 처리할 수 없습니다. 운영자에게 문의해 주세요." },
      500,
    );
  }

  // 사유(선택) 파싱 — 없어도 탈퇴는 진행.
  let reason: string | null = null;
  let detail: string | null = null;
  try {
    const body = await req.json();
    if (typeof body?.reason === "string") reason = body.reason.slice(0, 100);
    if (typeof body?.detail === "string") detail = body.detail.slice(0, 1000);
  } catch (_) { /* 본문 없거나 형식 어긋나도 진행 */ }

  // service_role 클라이언트 — RLS 우회. 이 아래 작업은 서버 신뢰 영역.
  const admin = createClient(url, serviceKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  // 조회 실패를 미연결 계정으로 해석하면 관리자나 겸직자의 데이터까지 지울 수 있다.
  // 저장소에 손대기 전과 DB 트랜잭션 안에서 각각 한 번씩 자격을 확인한다.
  const [trainer, manager] = await Promise.all(
    ["trainer_profiles", "admin_profiles"].map((table) =>
      admin.from(table).select("user_id").eq("user_id", uid).maybeSingle()
    ),
  );
  if (trainer.error || manager.error) {
    return json({ ok: false, code: "role_check_failed", message: "계정 유형을 확인할 수 없습니다." }, 503);
  }
  if (trainer.data || manager.data) {
    return json({
      ok: false,
      code: "not_supported",
      message: "트레이너와 관리자 계정은 운영자에게 문의해 주세요.",
    }, 403);
  }

  try {
    await removeFolder(admin, "chat-images", uid);
  } catch (_) {
    return json({
      ok: false,
      code: "content_delete_failed",
      message: "사진 삭제에 실패했습니다. 잠시 후 다시 시도해 주세요.",
    }, 500);
  }

  const { error: prepareError } = await admin.rpc("prepare_member_deletion", {
    p_user_id: uid,
    p_reason: reason,
    p_detail: detail,
  });
  if (prepareError) {
    return json({
      ok: false,
      code: "anonymize_failed",
      message: "회원 정보 처리에 실패했습니다. 잠시 후 다시 시도해 주세요.",
    }, 500);
  }

  // 프로필과 계정 연결이 끊긴 뒤에만 인증 계정을 삭제해야 계약·수업 이력이 보존된다.
  const { error: delErr } = await admin.auth.admin.deleteUser(uid);
  if (delErr) {
    // 익명화는 됐는데 계정 삭제만 실패 — 사용자에겐 재시도 안내.
    return json(
      { ok: false, code: "auth_delete_failed", message: "계정 삭제에 실패했습니다. 잠시 후 다시 시도해 주세요." },
      500,
    );
  }

  return json({ ok: true });
});
