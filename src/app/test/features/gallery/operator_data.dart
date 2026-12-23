import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gyman/domain/models/enums.dart';
import 'package:gyman/features/admin/support/support_inbox_providers.dart';
import 'package:gyman/features/admin/support/support_inbox_repository.dart';
import 'package:gyman/features/operator/deletion_reasons_screen.dart';
import 'package:gyman/features/operator/operator_providers.dart';
import 'package:gyman/features/operator/retention_status.dart';
import 'package:gyman/features/operator/operator_repository.dart';

import '../redesign_samples.dart';

// 운영 화면의 구조와 시간 변환을 실제 응답과 같은 형식의 가상 자료로 확인한다.
OperatorOverview sampleOverview() => OperatorOverview.fromJson({
  'centers': [
    {
      'id': 'a',
      'name': '그라운드짐 성수점',
      'revision': 8,
      'subscription': 'active',
      'payment': 'paid',
      'recorded_at': '2026-12-15T14:00:00+09:00',
    },
    {
      'id': 'b',
      'name': '밸런스 스튜디오',
      'revision': 7,
      'subscription': 'active',
      'payment': 'overdue',
      'recorded_at': '2026-12-14T14:00:00+09:00',
    },
    {
      'id': 'c',
      'name': '웰핏 PT 잠실점',
      'revision': 6,
      'subscription': 'trial',
      'payment': 'unbilled',
      'recorded_at': '2026-12-13T14:00:00+09:00',
    },
    {'id': 'd', 'name': '제이 피트니스'},
  ],
  'incidents': [
    {
      'id': 'delay',
      'title': '예약 알림 발송 지연',
      'opened_at': '2026-12-19T09:00:00+09:00',
    },
    {
      'id': 'login',
      'title': '로그인 화면 로딩 지연',
      'opened_at': '2026-12-18T15:20:00+09:00',
      'resolved_at': '2026-12-18T15:40:00+09:00',
    },
  ],
  'unassigned': 1,
});

List<Override> operatorData() => [
  ...samples(role: UserRole.admin, serviceOperator: true),
  retentionHealthProvider.overrideWith(
    (_) async => {
      'delayed': false,
      'expired': 0,
      'departed': 0,
      'last_success': '2026-12-23T02:20:00Z',
      'recovered_at': '2026-12-23T02:22:00Z',
    },
  ),
  operatorOverviewProvider.overrideWith((_) async => sampleOverview()),
  openInquiryCountProvider.overrideWith((_) async => 2),
  supportInquiriesProvider.overrideWith(
    (ref) async => [
      for (final id in [null, if (!ref.watch(unassignedOnlyProvider)) 'a'])
        SupportInquiry(
          id: 'ticket-$id',
          centerId: id,
          userId: null,
          role: 'member',
          message: id == null ? '초대 코드를 다시 받고 싶어요.' : '수업 알림이 늦게 도착해요.',
          appVersion: '1.0.0',
          status: 'open',
          createdAt: DateTime(2026, 12, 19, 9, 10),
          handledAt: null,
        ),
    ],
  ),
  recentDeletionReasonsProvider.overrideWith(
    (_) async => [
      (reason: 'switched', detail: null, createdAt: DateTime(2026, 12, 18)),
      (
        reason: 'privacy',
        detail: '앱 사용을 중단합니다.',
        createdAt: DateTime(2026, 12, 17),
      ),
    ],
  ),
];
