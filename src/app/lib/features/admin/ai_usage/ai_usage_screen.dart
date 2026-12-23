import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/date_format_ko.dart';
import '../../../core/widgets/async_state_views.dart';
import '../../auth/auth_providers.dart';
import '../reports/report_repository.dart';
import 'ai_usage.dart';
import 'ai_usage_cards.dart';
import 'ai_usage_repository.dart';
import 'ai_usage_workbook.dart';

class AiUsageScreen extends ConsumerStatefulWidget {
  const AiUsageScreen({super.key});

  @override
  ConsumerState<AiUsageScreen> createState() => _AiUsageScreenState();
}

class _AiUsageScreenState extends ConsumerState<AiUsageScreen> {
  DateTime? start;
  bool saving = false;

  Future<void> _pickDate(CenterAiUsage report) async {
    final scope = ref.read(managementScopeProvider);
    final chosen = await showDatePicker(
      context: context,
      helpText: '7일 집계 시작일',
      firstDate: report.today.subtract(const Duration(days: 29)),
      lastDate: report.today,
      currentDate: report.today,
      initialDate: report.start,
    );
    if (chosen == null ||
        !mounted ||
        scope != ref.read(managementScopeProvider)) {
      return;
    }
    setState(() => start = DateTime.utc(chosen.year, chosen.month, chosen.day));
  }

  Future<void> _export(CenterAiUsage report) async {
    final scope = ref.read(managementScopeProvider);
    if (saving || scope?.centerId == null || scope!.isServiceOperator) return;
    setState(() => saving = true);
    try {
      // 장시간 열린 탭의 조회 권한을 다시 확인하고 화면의 시작일을 파일에도 고정한다.
      final current = await ref
          .read(aiUsageRepositoryProvider)
          .load(report.start);
      if (!mounted || ref.read(managementScopeProvider) != scope) return;
      await recordCenterExport(ref, scope, 'ai_usage', current.start);
      if (!mounted || ref.read(managementScopeProvider) != scope) return;
      final saved = await ref.read(saveReportProvider)(
        'Gyman_AI사용량_${formatKoreanDate(current.start)}_${formatKoreanDate(current.end)}.xlsx',
        aiUsageWorkbook(current),
      );
      if (saved && mounted && scope == ref.read(managementScopeProvider)) {
        _notice(kIsWeb ? '엑셀 다운로드를 시작했습니다.' : '엑셀 파일을 저장했습니다.');
      }
    } catch (_) {
      if (mounted && scope == ref.read(managementScopeProvider)) {
        _notice('저장하지 못했습니다. 센터 권한과 저장 위치를 확인해 주세요.');
      }
    } finally {
      if (mounted) {
        ref.invalidate(centerAiUsageProvider(start));
        setState(() => saving = false);
      }
    }
  }

  void _notice(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final provider = centerAiUsageProvider(start);
    final report = ref.watch(provider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('센터 AI 사용량'),
        actions: [
          IconButton(
            tooltip: '새로고침',
            onPressed: saving ? null : () => ref.invalidate(provider),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: report.when(
        skipLoadingOnReload: false,
        loading: () => const AppLoadingView(),
        error: (_, _) => AppErrorView(
          message: '사용량을 불러오지 못했습니다. 센터 권한과 조회 기간을 확인해 주세요.',
          onRetry: () {
            setState(() => start = null);
            ref.invalidate(centerAiUsageProvider(null));
          },
        ),
        data: (data) => Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
              children: [
                Text(
                  data.period,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 4),
                Text(start == null ? '최근 7일 · 한국 시간' : '선택한 날부터 최대 7일 · 한국 시간'),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    OutlinedButton.icon(
                      onPressed: saving ? null : () => _pickDate(data),
                      icon: const Icon(Icons.calendar_month_outlined),
                      label: const Text('시작일 선택'),
                    ),
                    if (start != null)
                      TextButton(
                        onPressed: saving
                            ? null
                            : () => setState(() => start = null),
                        child: const Text('최근 7일'),
                      ),
                    if (data.days.isNotEmpty)
                      TextButton.icon(
                        onPressed: saving ? null : () => _export(data),
                        icon: const Icon(Icons.download_outlined),
                        label: Text(saving ? '저장 중…' : '엑셀 저장'),
                      ),
                  ],
                ),
                if (data.start.isBefore(data.trackingStart))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      '${formatKoreanDate(data.trackingStart)}부터 집계했습니다. 이전 날짜는 제외됩니다.',
                    ),
                  ),
                if (data.days.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  AiUsageSummary(usage: data.total),
                  const SizedBox(height: 12),
                  AiUsageBreakdown(report: data),
                  const SizedBox(height: 12),
                  Text(
                    '최근 30일간 이 센터에서 새로 만든 초안만 집계합니다. 같은 초안 재사용, 직접 작성과 자동 예약 안내는 제외합니다.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
