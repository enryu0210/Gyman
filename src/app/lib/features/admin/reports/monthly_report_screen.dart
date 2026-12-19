import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/util/clock_providers.dart';
import '../../../core/widgets/async_state_views.dart';
import '../../auth/auth_providers.dart';
import '../settlements/settlement.dart';
import 'monthly_report.dart';
import 'report_cards.dart';
import 'report_repository.dart';
import 'report_workbook.dart';

class MonthlyReportScreen extends ConsumerStatefulWidget {
  const MonthlyReportScreen({super.key});
  @override
  ConsumerState<MonthlyReportScreen> createState() => _MonthlyReportState();
}

class _MonthlyReportState extends ConsumerState<MonthlyReportScreen> {
  DateTime? selected;
  bool byTrainer = false;
  bool exporting = false;

  void _notice(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _save(MonthlyReport report) async {
    if (exporting) return;
    final scope = ref.read(managementScopeProvider);
    if (scope?.centerId == null) return;
    setState(() => exporting = true);
    try {
      // 이미 열린 화면에서도 권한 회수와 재정산을 확인한 뒤에만 파일 저장창을 연다.
      final updated = await ref
          .read(reportRepositoryProvider)
          .load(report.month);
      if (!mounted || ref.read(managementScopeProvider) != scope) return;
      if (updated.revision != report.revision) {
        ref.invalidate(monthlyReportProvider(report.month));
        _notice('리포트가 변경됐습니다. 새 내용을 확인한 뒤 다시 저장해 주세요.');
        return;
      }
      final saved = await ref.read(saveReportProvider)(
        reportFilename(report.month),
        buildReportWorkbook(report),
      );
      if (!mounted || ref.read(managementScopeProvider) != scope) return;
      if (saved) _notice(kIsWeb ? '엑셀 다운로드를 시작했습니다.' : '엑셀 파일을 저장했습니다.');
    } catch (_) {
      if (!mounted || ref.read(managementScopeProvider) != scope) return;
      ref.invalidate(monthlyReportProvider(report.month));
      _notice('파일을 저장하지 못했습니다. 권한과 저장 위치를 확인해 주세요.');
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(managementScopeProvider)?.centerId == null) {
      return const Scaffold(body: AppLoadingView());
    }
    final now = ref.watch(nowProvider).toUtc().add(const Duration(hours: 9));
    final current = DateTime(now.year, now.month);
    final month = selected ?? current;
    final source = monthlyReportProvider(month);
    final result = ref.watch(source);
    final report = result.isLoading ? null : result.asData?.value;
    void refresh() => ref.invalidate(source);
    void move(int offset) =>
        setState(() => selected = DateTime(month.year, month.month + offset));
    return Scaffold(
      appBar: AppBar(
        title: const Text('월별 경영 리포트'),
        actions: [
          IconButton(
            tooltip: '리포트 새로고침',
            onPressed: exporting ? null : refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: '이전 달',
                  onPressed: exporting ? null : () => move(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Text(
                  monthLabel(month),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                IconButton(
                  tooltip: '다음 달',
                  onPressed: !exporting && month.isBefore(current)
                      ? () => move(1)
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            if (exporting) const LinearProgressIndicator(),
            Expanded(
              child: result.when(
                skipLoadingOnRefresh: false,
                skipLoadingOnReload: false,
                loading: () => const AppLoadingView(),
                error: (_, _) => AppErrorView(
                  message: '월별 리포트를 불러오지 못했습니다.',
                  onRetry: refresh,
                ),
                data: (r) =>
                    AbsorbPointer(absorbing: exporting, child: _content(r)),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: report == null
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  icon: const Icon(Icons.file_download_outlined),
                  onPressed: exporting ? null : () => _save(report),
                  label: Text(exporting ? '리포트 확인 중' : '엑셀 다운로드'),
                ),
              ),
            ),
    );
  }

  Widget _content(MonthlyReport r) {
    final theme = Theme.of(context);
    return ListView.builder(
      key: ValueKey((r.month, byTrainer)),
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 28),
      itemCount: 1 + (byTrainer ? r.trainers.length : 0),
      itemBuilder: (context, index) {
        if (index > 0) return TrainerReportCard(r.trainers[index - 1]);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              r.period,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('센터 요약')),
                ButtonSegment(value: true, label: Text('트레이너별')),
              ],
              selected: {byTrainer},
              onSelectionChanged: (s) => setState(() => byTrainer = s.single),
            ),
            const SizedBox(height: 14),
            if (r.warning != null)
              Card(
                margin: const EdgeInsets.only(bottom: 12),
                color: theme.colorScheme.surfaceContainerHigh,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(r.warning!),
                      TextButton(
                        onPressed: () async {
                          await context.push<void>(
                            '/admin/settlements',
                            extra: r.month,
                          );
                          if (mounted) {
                            ref.invalidate(monthlyReportProvider(r.month));
                          }
                        },
                        child: const Text('해당 월 정산 보기'),
                      ),
                    ],
                  ),
                ),
              ),
            if (!byTrainer)
              CenterSummary(r)
            else if (r.trainers.isEmpty)
              const Text('이달에 등록된 계약이나 완료 수업이 없습니다.')
            else
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  '${r.state} · 실적이 있는 트레이너 ${r.trainers.where((t) => t.assigned).length}명\n판매와 수업의 담당자가 다르면 잔여 매출이 음수일 수 있습니다.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        );
      },
    );
  }
}
