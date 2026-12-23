import 'dart:typed_data';

import '../../../core/util/date_format_ko.dart';
import '../reports/xlsx_writer.dart';
import 'ai_usage.dart';

Uint8List aiUsageWorkbook(CenterAiUsage report) {
  // 시범 운영 결과를 공유해도 회원이나 담당자를 식별하는 정보가 포함되지 않게 한다.
  List<Cell> summaryRow(String label, AiUsage value) => [
    cell(label),
    for (final number in [value.calls, value.generated, value.fallback])
      cell(number, CellStyle.count),
    cell(value.fallbackRate, CellStyle.percent),
    for (final number in [value.daily, value.temporary, value.provider])
      cell(number, CellStyle.count),
  ];

  ReportSheet sheet(String name, String label, List<List<Cell>> rows) =>
      ReportSheet(
        name,
        [22, 17, 14, 16, 13, 16, 16, 16],
        [
          [cell('센터 AI 사용량  ·  ${report.period}  ·  한국 시간', CellStyle.title)],
          [
            cell(
              '집계 시작일 ${formatKoreanDate(report.trackingStart)} · 측정 전 날짜는 제외',
              CellStyle.note,
            ),
          ],
          [
            for (final title in [
              label,
              '호출 시도',
              'AI 초안',
              '기본 문구 대체',
              '대체율',
              '일일 한도',
              '일시 제한',
              'Gemini 제한',
            ])
              cell(title, CellStyle.header),
          ],
          ...rows,
          summaryRow('합계', report.total),
          [cell('대체율은 저장된 전체 초안 중 기본 문구 비율입니다.', CellStyle.note)],
          [cell('호출 시도에는 실패와 Gemini 제한 응답도 포함됩니다.', CellStyle.note)],
        ],
      );

  return encodeWorkbook([
    sheet('날짜별', '한국 날짜', [
      for (final row in report.days.entries)
        summaryRow(formatKoreanDate(row.key), row.value),
    ]),
    sheet('기능별', '기능', [
      for (final row in report.features.entries)
        summaryRow(row.key.label, row.value),
    ]),
  ]);
}
