import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gyman/domain/models/member.dart';
import 'package:gyman/features/trainer/member/posture_dashboard.dart';
import 'package:gyman/features/trainer/member/member_providers.dart';
import 'package:gyman/features/self_log/self_log_providers.dart';
import 'package:gyman/features/self_log/workout_feedback.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/domain/models/self_workout_log.dart';
import 'package:gyman/features/self_log/workout_stats.dart';

void main() {
  final now = DateTime(2027, 1, 3);
  SelfWorkoutLog log(DateTime date, num? value, {String exercise = 'front'}) =>
      SelfWorkoutLog(
        id: 'a',
        memberId: 'm',
        loggedAt: date,
        createdAt: now,
        sets: [
          {
            'exercise': exercise,
            'center': value,
            'manual': value == null ? 1 : 0,
            'flags': 0,
            'measured': value == null ? 0 : 1,
          },
        ],
      );
  final logs = [
    log(now, 20),
    log(DateTime(2026, 12, 28), 30),
    log(now, 100, exercise: 'side'),
    log(now, null),
    log(DateTime(2026, 11), null),
  ];
  test('연말 월요일부터 일요일까지 같은 주에 방향별로 집계한다', () {
    final data = periods(logs, 'front', now, false);
    expect(data.first.median, 25);
    expect(data.first.manual, 1);
    expect(data.first.count, 3);
    expect(data[1].count, 0);
  });
  test('월별 경계와 측정 보류를 구분한다', () {
    final data = periods(logs, 'front', now, true);
    expect(data.map((e) => e.median), [20, 30, null, null, null, null]);
    expect(data[2].count, 1);
    expect(data[3].count, 0);
  });

  test('과거 측정값만 사용하고 방향과 보류를 구분한다', () {
    expect(workoutFeedback(logs, 'front'), contains('2세트가 더'));
    final history = [
      log(now, 31),
      log(now, 34),
      log(now, null),
      log(now, 35),
      log(now, 80),
    ];
    expect(workoutFeedback(history, 'front'), contains('4.0%p 낮아요'));
    expect(
      workoutFeedback([log(now, null), ...history], 'front'),
      contains('측정 보류'),
    );
  });
  testWidgets('회원 선택을 바꾸면 이전 회원의 결과가 사라진다', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          membersListProvider.overrideWith(
            (ref) async => [
              Member(id: 'm', name: '회원 하나', createdAt: now),
              Member(id: 'n', name: '회원 둘', createdAt: now),
            ],
          ),
          selfLogsForMemberProvider.overrideWith(
            (ref, id) async => id == 'm' ? [log(now, 31)] : <SelfWorkoutLog>[],
          ),
        ],
        child: const MaterialApp(home: PostureDashboard()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('최근 측정값 31'), findsOneWidget);
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('회원 둘').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('최근 측정값 31'), findsNothing);
    expect(find.text('저장한 세트가 없습니다.'), findsOneWidget);
  });
}
