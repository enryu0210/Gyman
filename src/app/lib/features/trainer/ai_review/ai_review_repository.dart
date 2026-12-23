/// 회원 안내 검수와 앱 내 발송을 맡는다. 인계 전 열어 둔 화면에서 보낸 요청은
/// 실제 변경 건수를 확인해야 잘못된 발송 성공 안내를 막을 수 있다.
library;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../domain/models/enums.dart';

// =====================================================================
// NotificationStatus ↔ DB ENUM 문자열 변환
// =====================================================================

/// PG ENUM `notification_status` ↔ Dart [NotificationStatus].
/// 변환 책임을 data 계층에 모은다 (도메인은 enum 만 안다 — enums.dart 주석).
NotificationStatus _statusFromDb(String raw) {
  switch (raw) {
    case 'draft':
      return NotificationStatus.draft;
    case 'approved':
      return NotificationStatus.approved;
    case 'sent':
      return NotificationStatus.sent;
    case 'canceled':
      return NotificationStatus.canceled;
    default:
      // DB ENUM 에 새 값이 생겼는데 매핑을 안 했다면 조용히 넘기지 않고 실패.
      throw StateError('알 수 없는 notification_status 값: $raw');
  }
}

String _statusToDb(NotificationStatus status) {
  switch (status) {
    case NotificationStatus.draft:
      return 'draft';
    case NotificationStatus.approved:
      return 'approved';
    case NotificationStatus.sent:
      return 'sent';
    case NotificationStatus.canceled:
      return 'canceled';
  }
}

/// `trigger_type` 문자열을 트레이너가 읽을 한국어 라벨로.
///
/// trigger_type 은 DB 에서 자유 text 라(0007) enum 으로 못 박지 않고 매핑 + 폴백.
/// 새 트리거가 생겨도 화면이 깨지지 않게 default 는 원문 노출.
String triggerTypeLabel(String triggerType) {
  switch (triggerType) {
    case 'coaching_guide':
      return '코칭 가이드(AI)';
    case 'pre_session':
      return '내일 수업 안내';
    case 'renewal_half':
      return '재등록 — 절반 소진';
    case 'renewal_five_left':
      return '재등록 — 5회 남음';
    case 'renewal_expiring':
      return '재등록 — 만료 임박';
    case 'late_cancel_notice':
      return '당일 취소 안내';
    case 'renewal_pitch':
      return '재등록 유도(AI)';
    case 'manual':
      return '수동 작성';
    default:
      return triggerType;
  }
}

// =====================================================================
// 화면 표시용 모델 — 알림 1건 + 회원 표시명
// =====================================================================

/// 검수 화면 카드 1개에 필요한 데이터 묶음.
///
/// RenewalAlertItem / TrainerBookingRow 와 같은 결.
/// 화면은 본 객체만 받으면 카드/검수 다이얼로그를 그릴 수 있다.
class MessageDraft {
  final String id;
  final String memberId;
  final String memberName;

  /// 트리거 종류 원문 (pre_session 등). 라벨은 [triggerTypeLabel].
  final String triggerType;

  /// 실제 발송될 본문.
  final String content;

  final NotificationStatus status;

  /// AI 가 생성했는가 (false = 기본 템플릿/수동).
  final bool aiGenerated;

  /// 발송 예정 시각.
  final DateTime scheduledFor;

  // 전날 안내의 예정 시각은 실제 UTC 시점이다. 한국 시각으로 표시해 기기 설정에 따른 차이를 없앤다.
  DateTime get displayTime => triggerType == 'pre_session'
      ? scheduledFor.toUtc().add(const Duration(hours: 9))
      : scheduledFor;

  final DateTime createdAt;

  const MessageDraft({
    required this.id,
    required this.memberId,
    required this.memberName,
    required this.triggerType,
    required this.content,
    required this.status,
    required this.aiGenerated,
    required this.scheduledFor,
    required this.createdAt,
  });
}

// =====================================================================
// AiReviewRepository
// =====================================================================

/// AI 초안 생성 결과 — 생성된 draft id + 본문(생성 즉시 화면에 보여주기 위함).
class AiDraftResult {
  const AiDraftResult({
    required this.draftId,
    required this.content,
    this.fallback = false,
    this.reused = false,
    this.source,
  });

  factory AiDraftResult.fromJson(Map data) => AiDraftResult(
    draftId: (data['draftId'] ?? data['noteId']) as String,
    content: (data['content'] as String?) ?? '',
    fallback: data['fallback'] == true,
    reused: data['reused'] == true,
    source: data['source'] as String?,
  );

  final String draftId;
  final String content;
  final bool fallback;
  final bool reused;
  final String? source;

  // 중복 요청은 새 초안 생성으로 표시하지 않고, 실제 반환된 결과의 출처를 알린다.
  String feedback(String success) {
    if (reused) return fallback ? '기존 기본 문구 초안을 불러왔습니다.' : '기존 AI 초안을 불러왔습니다.';
    if (source == 'cached') return 'AI 공통 문장으로 새 초안을 만들었습니다. 검수해 주세요.';
    if (source == 'instant') return '빠른 작성으로 기본 문구를 사용했습니다. 검수해 주세요.';
    if (fallback) return 'AI 한도로 기본 문구를 사용했습니다. 초안을 검수해 주세요.';
    return success;
  }
}

class ReviewChanged implements Exception {
  const ReviewChanged();

  @override
  String toString() => '담당자나 수업, 안내 상태가 바뀌었습니다. 검수 목록을 다시 확인해 주세요.';
}

class AiReviewRepository {
  final SupabaseClient _client;
  AiReviewRepository(this._client);

  static const _table = 'outgoing_notifications';

  MessageDraft _fromRow(Map<String, dynamic> row) {
    final member = row['member_profiles'] as Map<String, dynamic>;
    return MessageDraft(
      id: row['id'] as String,
      memberId: member['id'] as String,
      memberName: member['name'] as String,
      triggerType: row['trigger_type'] as String,
      content: row['content'] as String,
      status: _statusFromDb(row['status'] as String),
      aiGenerated: (row['ai_generated'] as bool?) ?? false,
      scheduledFor: DateTime.parse(row['scheduled_for'] as String),
      createdAt: DateTime.parse(row['created_at'] as String),
    );
  }

  // ---------------------------------------------------------------------
  // 조회
  // ---------------------------------------------------------------------

  /// 검수 대상 메시지 = 아직 발송 안 된 것(draft + approved).
  ///
  /// draft = 검수 대기, approved = 승인됐으나 발송 대기(실발송 채널 준비 전엔 여기 머묾).
  /// sent/canceled 는 검수 큐에서 제외.
  ///
  /// 회원 이름은 target_member_id → member_profiles(id) FK 로 inner join.
  /// RLS(notif_trainer_rw)가 트레이너 본인 행만 노출하므로 별도 trainer 필터 불필요.
  ///
  /// 정렬: 발송 예정 빠른 순.
  Future<List<MessageDraft>> listPendingMessages() async {
    final rows = await _client
        .from(_table)
        .select('''
          id, target_member_id, trigger_type, content, status,
          ai_generated, scheduled_for, created_at,
          member_profiles!inner(id, name)
        ''')
        .inFilter('status', ['draft', 'approved'])
        .order('scheduled_for', ascending: true);

    return (rows as List)
        .cast<Map<String, dynamic>>()
        .map(_fromRow)
        .toList(growable: false);
  }

  // ---------------------------------------------------------------------
  // 검수 상태 전이 payload (순수 — 게이트 불변식 단위 테스트 대상)
  //
  // update() 대상 맵을 순수 정적 함수로 분리한다. "트레이너 검수 없이는 회원에게
  // 안 간다"는 게이트의 클라이언트측 불변식(특히 수정 시 approved_at 을 반드시
  // null 로 되돌림)을 SupabaseClient 없이 단위 테스트로 고정하기 위함이다.
  // (DB 측 RLS/CHECK 강제는 마이그레이션 0007 검증 SQL 의 몫.)
  // ---------------------------------------------------------------------

  /// 발송 승인 payload — status='approved' + approved_at 채움.
  /// approved_at 을 채워야 이후 sent 전이의 CHECK(chk_sent_requires_approval)를 통과.
  static Map<String, dynamic> approvePayload(DateTime now) => {
    'status': _statusToDb(NotificationStatus.approved),
    'approved_at': now.toIso8601String(),
  };

  /// 보류/취소 payload — status='canceled'. 발송 큐에서 제외.
  static Map<String, dynamic> cancelPayload() => {
    'status': _statusToDb(NotificationStatus.canceled),
  };

  /// 발송(앱 내 전달) payload — status='sent' + sent_at + send_channel='in_app'.
  /// approved_at 은 건드리지 않는다 — 승인 시점 기록을 보존해야 CHECK 가 유지된다.
  static Map<String, dynamic> markSentPayload(DateTime now) => {
    'status': _statusToDb(NotificationStatus.sent),
    'sent_at': now.toIso8601String(),
    'send_channel': 'in_app',
  };

  /// **승인+발송을 한 번의 원자적 update 로** — status='sent' + approved_at + sent_at
  /// + send_channel='in_app'. approved_at 을 sent 와 같이 채워 CHECK
  /// (chk_sent_requires_approval, sent 엔 approved_at 필수)를 단일 update 로 만족한다.
  ///
  /// approve→markSent 2단계(중간 'approved 만' 상태 + DB 왕복 2회)를 없애, 트레이너가
  /// "승인하고 발송"을 한 번 누르면 바로 회원 "받은 안내"에 뜨게 한다. 감사용으로
  /// approved_at·sent_at 을 모두 남긴다(승인 시점 = 발송 시점).
  static Map<String, dynamic> approveAndSendPayload(DateTime now) => {
    'status': _statusToDb(NotificationStatus.sent),
    'approved_at': now.toIso8601String(),
    'sent_at': now.toIso8601String(),
    'send_channel': 'in_app',
  };

  /// 내용 수정 payload — **항상 draft 로 되돌리고 approved_at 을 null 로**(재검수 강제).
  /// 승인 후 수정해도 승인을 무효화해서 "검수 안 된 내용이 승인 상태로 남는" 구멍을 막음
  /// (와이어 6.2: "내용 수정 → status='draft' 유지").
  static Map<String, dynamic> editPayload(String content) => {
    'content': content,
    'status': _statusToDb(NotificationStatus.draft),
    'approved_at': null,
  };

  // ---------------------------------------------------------------------
  // 변경 — 검수 액션 (위 payload 를 실제 update 로 적용)
  // ---------------------------------------------------------------------

  // 이미 처리된 행은 변경하지 않는다. 권한이 옮겨지면 서버가 오류 없이 0건을 돌려줄 수도 있다.
  Future<void> _change(
    List<String> ids,
    Map<String, dynamic> payload, {
    List<String> from = const ['draft', 'approved'],
  }) async {
    if (ids.isEmpty) return;
    try {
      final rows = await _client
          .from(_table)
          .update(payload)
          .inFilter('id', ids)
          .inFilter('status', from)
          .select('id');
      if (rows.length != ids.length) throw const ReviewChanged();
    } on PostgrestException catch (error) {
      if (error.code == 'PT409') throw const ReviewChanged();
      rethrow;
    }
  }

  Future<void> approve(String id) => approveMany([id]);

  Future<void> approveMany(List<String> ids) =>
      _change(ids, approvePayload(DateTime.now()), from: const ['draft']);

  Future<void> cancel(String id) => _change([id], cancelPayload());

  Future<void> markSent(String id) =>
      _change([id], markSentPayload(DateTime.now()), from: const ['approved']);

  // 재등록 창에서 검수한 문구는 승인과 같은 요청에 저장한다. 수정 저장만 실패한 뒤
  // 회원에게 수정 전 원문을 발송하는 경로를 없앤다.
  Future<void> approveAndSend(String id, {String? reviewedContent}) {
    final payload = approveAndSendPayload(DateTime.now());
    if (reviewedContent != null) {
      if (reviewedContent.trim().isEmpty) {
        throw ArgumentError('발송할 안내 문구가 비어 있습니다.');
      }
      payload['content'] = reviewedContent.trim();
    }
    return _change([id], payload, from: const ['draft']);
  }

  // 일괄 발송은 한 건이라도 이미 처리됐으면 서버가 전체를 취소한다.
  Future<void> approveAndSendMany(List<String> ids) async {
    if (ids.isEmpty) return;
    try {
      await _client.rpc('send_reviewed_notices', params: {'p_ids': ids});
    } on PostgrestException catch (error) {
      if (error.code == 'PT409') throw const ReviewChanged();
      rethrow;
    }
  }

  Future<void> editContent({required String id, required String content}) =>
      _change([id], editPayload(content));

  // ---------------------------------------------------------------------
  // AI 초안 생성 (AI-B) — Edge Function 호출
  // ---------------------------------------------------------------------

  /// `generate-message-draft` Edge Function 을 호출해 AI 메시지 초안을 생성한다.
  ///
  /// **LLM 키는 서버(시크릿)에만** 있으므로 클라이언트는 함수 호출만 한다.
  /// 서버가 동의 확인 / 외부 입력 제한 / 호출 한도 / Gemini 호출 / draft 적재를 모두 처리.
  /// 성공 시 초안과 생성 방식 반환(초안은 검수 큐에 status='draft' 로 쌓임).
  ///
  /// 실패는 [AiGenerationException] 으로 던진다(code 로 폴백 UX 분기):
  ///   - consent_required : 회원 AI 동의 없음
  ///   - duplicate_request : 같은 초안을 이미 생성 중
  ///   - llm_failed       : LLM/네트워크 오류 → 수동 작성 폴백 유도
  Future<AiDraftResult> generateMessageDraft({
    bool instant = false,
    required String memberId,
    required String triggerType,
    String? tone,
    String? sessionId,
  }) async {
    return _invokeDraftFunction('generate-message-draft', {
      if (instant) 'instant': true,
      'memberId': memberId,
      'triggerType': triggerType,
      // null-aware 맵 요소: 값이 null 이면 해당 키 자체가 빠짐.
      'tone': ?tone,
      'sessionId': ?sessionId,
    });
  }

  /// `generate-renewal-pitch` Edge Function 을 호출해 재등록 유도 멘트 초안을 만든다.
  ///
  /// **왜 별도 함수인가:** 일반 안내(generateMessageDraft)와 달리, 서버가 회원의
  /// 운동 중량 변화 + 인바디 변화 + 계약 현황을 모아 "성장 근거"로 삼아 재등록을
  /// 유도하는 설득 멘트를 만든다. 진척 근거가 하나도 없으면 서버가 생성을 막는다
  /// (성장 지어내기 방지 — code=`no_progress_data`).
  ///
  /// [contractId] 를 주면 해당 계약을, 없으면 잔여가 가장 적은 계약을 기준으로 한다.
  /// 성공 시 draft id 반환(검수 큐 status='draft', trigger_type='renewal_pitch').
  ///
  /// 실패는 [AiGenerationException] 으로 던진다(code 로 폴백 UX 분기):
  ///   - consent_required  : 회원 AI 동의 없음
  ///   - duplicate_request : 같은 초안을 이미 생성 중
  ///   - no_progress_data  : 분석할 운동/인바디 기록 없음 → 직접 작성 유도
  ///   - llm_failed        : LLM/네트워크 오류
  Future<AiDraftResult> generateRenewalPitch({
    bool instant = false,
    required String memberId,
    String? contractId,
  }) {
    return _invokeDraftFunction('generate-renewal-pitch', {
      if (instant) 'instant': true,
      'memberId': memberId,
      'contractId': ?contractId,
    });
  }

  /// 회원용 코칭 근거를 엮은 초안을 검수 큐에만 저장한다.
  /// 실패 코드: consent_required / duplicate_request / no_coaching_data / llm_failed.
  Future<AiDraftResult> generateCoachingDraft({
    bool instant = false,
    required String memberId,
  }) {
    return _invokeDraftFunction('generate-coaching-draft', {
      if (instant) 'instant': true,
      'memberId': memberId,
    });
  }

  /// AI 초안 생성 Edge Function 공용 호출 헬퍼.
  ///
  /// generate-message-draft / generate-renewal-pitch 가 응답 스키마
  /// (`{ok, draftId, content, code, message}`)와 실패 분류(함수 4xx·5xx /
  /// 네트워크)를 공유하므로 한 곳에 모은다. 성공 시 draft id + 본문을 반환한다
  /// (본문은 재등록 멘트 다이얼로그가 생성 즉시 보여주는 데 쓰인다).
  Future<AiDraftResult> _invokeDraftFunction(
    String functionName,
    Map<String, dynamic> body,
  ) async {
    try {
      final res = await _client.functions.invoke(functionName, body: body);
      final data = res.data;
      if (data is Map && data['ok'] == true && data['draftId'] != null) {
        return AiDraftResult.fromJson(data);
      }
      // 2xx 인데 ok=false 인 비정상 응답.
      throw AiGenerationException(
        code: (data is Map ? data['code'] as String? : null) ?? 'unknown',
        message:
            (data is Map ? data['message'] as String? : null) ??
            'AI 초안 생성에 실패했습니다.',
      );
    } on FunctionException catch (e) {
      // 함수가 4xx/5xx 를 반환하면 여기로. details 에 구조화된 본문(code/message)이 옴.
      final d = e.details;
      throw AiGenerationException(
        code: (d is Map ? d['code'] as String? : null) ?? 'unknown',
        message:
            (d is Map ? d['message'] as String? : null) ??
            'AI 초안 생성에 실패했습니다. (오류 ${e.status})',
      );
    } on AiGenerationException {
      rethrow; // 위에서 이미 분류한 건 그대로.
    } catch (e) {
      // 네트워크/연결 실패(ClientException: Failed to fetch 등) — 함수에 닿지 못함.
      // 함수 미배포가 가장 흔한 원인. 원시 에러 대신 폴백 가능한 안내로 감쌈(§7).
      throw AiGenerationException(
        code: 'network',
        message: '함수에 연결하지 못했습니다. 함수 배포 상태와 네트워크를 확인해 주세요.',
      );
    }
  }
}

/// AI 초안 생성 실패 — [code] 로 폴백 UX 를 분기한다.
class AiGenerationException implements Exception {
  /// consent_required / duplicate_request / llm_failed / unknown 등.
  final String code;

  /// 사용자에게 보여줄 한국어 메시지(서버 제공).
  final String message;

  AiGenerationException({required this.code, required this.message});

  @override
  String toString() => message;
}
