import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../settlements/settlement.dart';
import 'monthly_report.dart';

class SalesChart extends StatefulWidget {
  const SalesChart(this.report, {super.key});
  final MonthlyReport report;
  @override
  State<SalesChart> createState() => _SalesChartState();
}

class _SalesChartState extends State<SalesChart> {
  int? selected;

  @override
  Widget build(BuildContext context) {
    final r = widget.report;
    final values = r.trend;
    final index = selected ?? values.length - 1;
    final focus = values[index];
    final maxSales = values.fold<int>(1, (peak, m) => math.max(peak, m.sales));
    final theme = Theme.of(context).textTheme;
    return Card(
      color: AppTheme.ink,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: DefaultTextStyle(
          style: theme.bodyMedium!.copyWith(color: Colors.white),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(r.trend.last.unknown == 0 ? '계약 매출' : '확인된 계약 매출'),
                  Text(
                    '판매 ${r.contracts}건  ·  완료 수업 ${r.lessons}회',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                won(r.sales),
                style: theme.headlineMedium?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              Text(r.movement),
              const Divider(height: 30, color: Colors.white24),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 8,
                runSpacing: 4,
                children: [
                  const Text('최근 6개월', style: TextStyle(color: Colors.white70)),
                  Text(
                    '${focus.month.month}월  ${won(focus.sales)}${focus.unknown == 0 ? '' : ' · 일부 누락'}',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final (i, m) in values.indexed)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: i == index,
                        label:
                            '${monthLabel(m.month)} ${won(m.sales)} ${m.state}',
                        child: InkWell(
                          onTap: () => setState(() => selected = i),
                          child: Column(
                            children: [
                              // 0원 막대에 최소 높이를 주면 매출이 있는 것처럼 보이므로 기준선만 남긴다.
                              SizedBox(
                                height: 74,
                                child: Align(
                                  alignment: Alignment.bottomCenter,
                                  child: Container(
                                    width: 27,
                                    height: m.sales == 0
                                        ? 1
                                        : math.max(
                                            2.0,
                                            74 * m.sales / maxSales,
                                          ),
                                    decoration: BoxDecoration(
                                      borderRadius: const BorderRadius.vertical(
                                        top: Radius.circular(5),
                                      ),
                                      color: i == index
                                          ? AppTheme.volt
                                          : Colors.white38,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 7),
                              Text(
                                '${m.month.month}월',
                                style: theme.labelMedium?.copyWith(
                                  color: i == index
                                      ? Colors.white
                                      : Colors.white70,
                                  fontWeight: i == index
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
