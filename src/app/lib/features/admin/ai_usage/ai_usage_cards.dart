import 'package:flutter/material.dart';

import '../../../core/util/date_format_ko.dart';
import 'ai_usage.dart';

class AiUsageSummary extends StatelessWidget {
  const AiUsageSummary({super.key, required this.usage});

  final AiUsage usage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final rate = usage.fallbackRate;
    Widget count(String label, int number, Color color) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelLarge),
          Text(
            '$number건',
            style: theme.textTheme.headlineMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                count('AI 초안', usage.generated, colors.primary),
                count('기본 문구 대체', usage.fallback, colors.tertiary),
              ],
            ),
            const SizedBox(height: 12),
            if (rate != null) ...[
              LinearProgressIndicator(
                value: 1 - rate,
                minHeight: 10,
                borderRadius: BorderRadius.circular(6),
                color: colors.primary,
                backgroundColor: colors.tertiary,
                semanticsLabel: 'AI 초안 비율',
              ),
              const SizedBox(height: 8),
              Text(
                '전체 초안 ${usage.drafts}건 중 기본 문구 ${(rate * 100).toStringAsFixed(1)}%',
              ),
            ] else
              const Text('이 기간에 저장된 새 초안이 없습니다.'),
            const Divider(height: 28),
            Text(
              'Gemini 호출 시도 ${usage.calls}회',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              '호출에는 실패와 한도 초과 응답도 포함됩니다. 한도 초과 응답 후 기본 문구를 제공하면 호출과 대체에 각각 한 번씩 집계됩니다.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Text('AI 초안 중 공통 문장 재사용 ${usage.cached}건'),
            Text(
              usage.averageSeconds == null
                  ? '서버 처리 시간 미측정'
                  : '서버 평균 ${usage.averageSeconds!.toStringAsFixed(2)}초 · 저장 성공 ${usage.timedDrafts}건',
            ),
            Text(
              '한도 확인부터 저장 결과 확인까지 측정합니다. 기기 통신 시간은 제외합니다.',
              style: theme.textTheme.bodySmall,
            ),
            if (usage.fallback > 0) ...[
              const Divider(height: 28),
              Text('기본 문구를 사용한 이유', style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              for (final (reason, n) in [
                ('하루 한도 소진', usage.daily),
                ('분당 한도 또는 일시 제한', usage.temporary),
                ('Gemini가 직접 제한', usage.provider),
                ('빠른 작성 선택', usage.instant),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Expanded(child: Text(reason)),
                      Text('$n건'),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class AiUsageBreakdown extends StatefulWidget {
  const AiUsageBreakdown({super.key, required this.report});
  final CenterAiUsage report;
  @override
  State<AiUsageBreakdown> createState() => _AiUsageBreakdownState();
}

class _AiUsageBreakdownState extends State<AiUsageBreakdown> {
  bool byDay = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entries = byDay
        ? widget.report.days.entries.map(
            (e) => (formatKoreanDate(e.key).substring(5), e.value),
          )
        : widget.report.features.entries.map((e) => (e.key.label, e.value));
    Widget row(String label, AiUsage? value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: DefaultTextStyle.merge(
        style: value == null
            ? theme.textTheme.labelLarge
            : theme.textTheme.bodyMedium,
        child: Row(
          children: [
            Expanded(flex: 4, child: Text(label)),
            for (final text
                in value == null
                    ? ['호출', 'AI 초안', '대체']
                    : [
                        '${value.calls}회',
                        '${value.generated}건',
                        '${value.fallback}건',
                      ])
              Expanded(flex: 3, child: Text(text, textAlign: TextAlign.end)),
          ],
        ),
      ),
    );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('날짜별')),
                ButtonSegment(value: false, label: Text('기능별')),
              ],
              selected: {byDay},
              onSelectionChanged: (selected) =>
                  setState(() => byDay = selected.first),
            ),
            const SizedBox(height: 6),
            row(byDay ? '날짜' : '기능', null),
            for (final (label, value) in entries) ...[
              const Divider(height: 1),
              row(label, value),
            ],
          ],
        ),
      ),
    );
  }
}
