import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/features/admin/handover/handover_providers.dart';
import 'package:gyman/features/auth/auth_providers.dart';
import 'package:gyman/features/admin/handover/handover_repository.dart';
import 'package:gyman/features/admin/handover/handover_screen.dart';

class _Repository extends Fake implements HandoverRepository {
  bool noCandidate = false;
  bool mixed = false;
  bool conflict = false;
  bool failedLoad = false;
  int attempts = 0;
  Completer<void>? delay;
  bool changed = false;
  String? issue;
  bool failPreview = false;
  @override
  Future<HandoverSchedule> schedule(
    HandoverMember member,
    String nextId,
  ) async {
    if (failPreview) throw StateError('연결 끊김');
    return HandoverSchedule.fromJson({
      'warnings': [
        if (issue != null) {'time': '2026-12-21 10:00', 'status': issue},
      ],
    });
  }

  @override
  Future<HandoverOverview> load() async {
    if (failedLoad) throw StateError('연결 실패');
    return HandoverOverview.fromJson({
      'trainers': [
        {'id': 'a', 'name': '김담당'},
        if (!noCandidate) {'id': 'b', 'name': '이담당', 'suffix': '1234'},
      ],
      'members': [
        {
          'id': 'm',
          'name': '정회원',
          'suffix': '4567',
          'trainer_id': changed ? 'b' : 'a',
          'trainer': changed ? '이담당' : '김담당',
          'contracts': 2,
          'remaining': 15,
          'bookings': 1,
          'mixed': mixed,
          'linked': false,
          'revision': '첫 조회',
        },
      ],
      'history': [
        if (changed)
          {
            'name': '정회원',
            'previous': '김담당',
            'next': '이담당',
            'actor': '관리자',
            'created_at': '2026-12-17T08:00:00Z',
            'contracts': 2,
            'remaining': 15,
            'bookings': 1,
          },
      ],
    });
  }

  @override
  Future<void> transfer(HandoverMember member, String nextId) async {
    expect(member.id, 'm');
    expect(member.revision, '첫 조회');
    expect(nextId, 'b');
    attempts++;
    await delay?.future;
    if (conflict) throw const HandoverFailure('새 담당자의 수업과 겹칩니다.');
    changed = true;
  }
}

Future<void> _open(WidgetTester tester, _Repository repository) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        managementScopeProvider.overrideWithValue((
          userId: 'manager',
          centerId: 'home',
          isServiceOperator: false,
        )),
        handoverRepositoryProvider.overrideWithValue(repository),
      ],
      child: const MaterialApp(home: HandoverScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _select(WidgetTester tester) async {
  await _tap(tester, find.text('정회원 · 4567'));
  expect(
    tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
    isNull,
  );
  expect(find.textContaining('비공개 메모'), findsOneWidget);
  expect(find.textContaining('과거 대화'), findsOneWidget);
  expect(find.textContaining('새 담당자 이름으로'), findsOneWidget);
  expect(find.textContaining('사진·영상'), findsOneWidget);
  expect(find.textContaining('초대 코드'), findsOneWidget);
  await _tap(tester, find.byType(DropdownButton<HandoverTrainer>));
  await _tap(tester, find.text('이담당 · 1234').last);
  expect(find.text('김담당 → 이담당 · 1234'), findsOneWidget);
}

void main() {
  testWidgets('일정을 다시 확인해 수업이 겹치면 확정을 막는다', (tester) async {
    final repo = _Repository()..failPreview = true;
    await _open(tester, repo);
    await _select(tester);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    repo
      ..failPreview = false
      ..issue = 'conflict';
    await _tap(tester, find.text('일정 다시 확인'));
    expect(find.textContaining('10:00 · 다른 수업과 겹침'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    expect(repo.attempts, 0);
  });
  testWidgets('근무표 밖 수업은 시각을 안내하고 기존 예약을 유지할 수 있다', (tester) async {
    final repo = _Repository()..issue = 'outside';
    await _open(tester, repo);
    await _select(tester);
    expect(find.textContaining('10:00 · 근무 시간 밖'), findsOneWidget);
    await _tap(tester, find.text('인수인계 확정'));
    expect(repo.changed, isTrue);
  });
  testWidgets('작은 화면에서 회원 검색 후 인계하고 중복 저장을 막으며 이력을 갱신한다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 620));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _Repository()..delay = Completer<void>();
    await _open(tester, repository);
    await tester.enterText(find.byType(TextField), '없는 이름');
    await tester.pumpAndSettle();
    expect(find.text('검색 결과가 없습니다.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '4567');
    await tester.pumpAndSettle();
    expect(find.text('계약 2건 · 잔여 15회 · 예약 1건'), findsOneWidget);
    await _select(tester);
    await _tap(tester, find.text('인수인계 확정'));
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    expect(repository.attempts, 1);
    repository.delay!.complete();
    await tester.pumpAndSettle();
    expect(find.text('현재 담당  이담당'), findsOneWidget);
    await _tap(tester, find.text('변경 이력'));
    expect(find.text('김담당 → 이담당'), findsOneWidget);
    expect(find.text('처리자 관리자'), findsOneWidget);
  });

  testWidgets('취소는 저장하지 않고 충돌 시 재확정을 막는다', (tester) async {
    final repository = _Repository()..conflict = true;
    await _open(tester, repository);
    await _select(tester);
    await _tap(tester, find.text('취소'));
    expect(repository.attempts, 0);
    await _select(tester);
    await _tap(tester, find.text('인수인계 확정'));
    expect(find.text('새 담당자의 수업과 겹칩니다.'), findsOneWidget);
    expect(find.text('인수인계 확정'), findsNothing);
    await _tap(tester, find.text('목록으로'));
    expect(repository.attempts, 1);
    expect(find.text('현재 담당  김담당'), findsOneWidget);
  });

  testWidgets('조회 실패 후 다시 시도하고 인계할 수 없는 사유를 구분한다', (tester) async {
    final repository = _Repository()..failedLoad = true;
    await _open(tester, repository);
    repository
      ..failedLoad = false
      ..noCandidate = true;
    await _tap(tester, find.text('다시 시도'));
    expect(find.textContaining('다른 트레이너가 없습니다'), findsOneWidget);
    repository
      ..noCandidate = false
      ..mixed = true;
    await _tap(tester, find.byTooltip('새로고침'));
    expect(find.textContaining('일괄 인계할 수 없습니다'), findsOneWidget);
    await _tap(tester, find.text('정회원 · 4567'));
    expect(find.byType(AlertDialog), findsNothing);
  });
}
