import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gyman/core/util/date_format_ko.dart';
import 'package:gyman/features/admin/ai_usage/ai_usage.dart';
import 'package:gyman/features/admin/ai_usage/ai_usage_repository.dart';
import 'package:gyman/features/admin/ai_usage/ai_usage_screen.dart';
import 'package:gyman/features/admin/ai_usage/ai_usage_workbook.dart';
import 'package:gyman/features/admin/reports/report_repository.dart';
import 'package:gyman/features/auth/auth_providers.dart';

CenterAiUsage _sample({DateTime? start, bool empty = false}) {
  final first = start ?? DateTime.utc(2026, 12, 17);
  return CenterAiUsage.fromJson({
    'center_id': '비공개센터번호',
    'start': formatKoreanDate(first),
    'today': '2026-12-23',
    'tracking_start': '2026-12-16',
    'rows': [
      if (!empty) ...[
        for (final feature in AiFeature.values)
          <String, dynamic>{
            'day': '2026-12-21',
            'feature': feature.name,
            'calls': feature == AiFeature.message ? 5 : 3,
            'generated': feature == AiFeature.message ? 4 : 3,
            'provider_fallback': feature == AiFeature.message ? 1 : 0,
            'daily_fallback': feature == AiFeature.message ? 0 : 1,
            'temporary_fallback': 0,
            'timed_drafts': feature == AiFeature.message ? 3 : 1,
            'elapsed_ms': feature == AiFeature.message ? 6000 : 1000,
            'cached': feature == AiFeature.message ? 2 : 0,
          },
      ],
    ],
  });
}

class _Repository extends Fake implements AiUsageRepository {
  bool fail = false;
  bool empty = false;
  int reads = 0;

  @override
  Future<CenterAiUsage> load(DateTime? start) async {
    reads++;
    if (fail) throw StateError('비공개 오류 원문');
    return _sample(start: start, empty: empty);
  }
}

Future<void> _open(
  WidgetTester tester,
  _Repository repo, {
  SaveReport? save,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(340, 740);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        managementScopeProvider.overrideWithValue((
          userId: '관리자',
          centerId: '센터',
          isServiceOperator: false,
        )),
        aiUsageRepositoryProvider.overrideWithValue(repo),
        if (save != null) saveReportProvider.overrideWithValue(save),
      ],
      child: const MaterialApp(home: AiUsageScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('하루 한도와 Gemini 제한을 분리하고 저장한 초안만 대체율에 쓴다', () {
    final report = _sample();
    expect(report.days, hasLength(7));
    expect(report.total.calls, 14);
    expect(report.total.cached, 2);
    expect(report.total.averageSeconds, 1.5);
    expect(_sample(empty: true).total.averageSeconds, isNull);
    expect(
      (const AiUsage(instant: 2, generated: 2, cached: 1)).fallbackRate,
      .5,
    );
    expect(report.total.generated, 13);
    expect(report.total.fallback, 4);
    expect(report.total.daily, 3);
    expect(report.total.provider, 1);
    expect(report.total.fallbackRate, closeTo(4 / 17, 0.0001));
    expect(report.days[DateTime.utc(2026, 12, 18)]!.drafts, 0);
    expect(_sample(empty: true).total.fallbackRate, isNull);
    final early = _sample(start: DateTime.utc(2026, 12, 12), empty: true);
    expect(early.days, hasLength(3));
    expect(early.days.keys.first, DateTime.utc(2026, 12, 16));
  });

  test('엑셀 날짜별·기능별 수치는 같고 센터 식별자는 내보내지 않는다', () {
    final archive = ZipDecoder().decodeBytes(
      aiUsageWorkbook(_sample()),
      verify: true,
    );
    for (var index = 1; index <= 2; index++) {
      final xml = utf8.decode(
        archive.findFile('xl/worksheets/sheet$index.xml')!.content,
      );
      expect(xml, contains(index == 1 ? '2026-12-21' : '회원 안내'));
      expect(xml, contains('<v>14</v>'));
      expect(xml, contains('서버 평균(초)'));
      expect(xml, contains('<v>1.5</v>'));
      expect(xml, contains('<v>13</v>'));
      expect(xml, contains('<v>4</v>'));
      expect(xml, isNot(contains('비공개센터번호')));
    }
  });

  testWidgets('좁은 화면에서 실제 생성과 대체를 구별하고 기능별로 전환한다', (tester) async {
    await _open(tester, _Repository());
    expect(find.text('Gemini 호출 시도 14회'), findsOneWidget);
    expect(find.text('전체 초안 17건 중 기본 문구 23.5%'), findsOneWidget);
    expect(find.textContaining('서버 평균 1.50초'), findsOneWidget);
    // 작은 화면은 통계 항목이 늘어나면 아래쪽 전환 버튼이 아직 생성되지 않을 수 있다.
    await tester.scrollUntilVisible(find.text('기능별'), 180);
    await tester.tap(find.text('기능별'));
    await tester.pumpAndSettle();
    expect(find.text('회원 안내'), findsOneWidget);
    expect(find.text('코칭'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('엑셀 저장 직전에 권한을 다시 확인하고 실패하면 파일을 만들지 않는다', (tester) async {
    final repo = _Repository();
    final exports = <String>[];
    await _open(
      tester,
      repo,
      save: (String name, Uint8List bytes) async {
        exports.add(name);
        expect(bytes, isNotEmpty);
        return true;
      },
    );
    await tester.tap(find.text('엑셀 저장'));
    await tester.pumpAndSettle();
    expect(exports.single, 'Gyman_AI사용량_2026-12-17_2026-12-23.xlsx');
    expect(repo.reads, greaterThan(1));
    repo.fail = true;
    await tester.tap(find.text('엑셀 저장'));
    await tester.pumpAndSettle();
    expect(exports, hasLength(1));
    expect(find.textContaining('비공개 오류 원문'), findsNothing);
  });

  testWidgets('시작일을 바꿔 체험 중인 기간을 보고 최근 7일로 복귀한다', (tester) async {
    await _open(tester, _Repository()..empty = true);
    expect(find.textContaining('저장된 새 초안이 없습니다'), findsOneWidget);
    await tester.tap(find.text('시작일 선택'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('20').last);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('2026-12-20 ~ 2026-12-23'), findsOneWidget);
    await tester.tap(find.text('최근 7일'));
    await tester.pumpAndSettle();
    expect(find.text('2026-12-17 ~ 2026-12-23'), findsOneWidget);
  });
}
