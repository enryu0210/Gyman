import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/util/clock_providers.dart';
import '../../../core/widgets/async_state_views.dart';
import '../../auth/auth_providers.dart';
import '../../operator/operator_page.dart';
import '../settlements/settlement.dart';
import 'operating_expense.dart';
import 'profit_cards.dart';
import 'monthly_report.dart';
import 'report_cards.dart';
import 'report_repository.dart';
import 'report_workbook.dart';

enum _ReportTab { summary, trainers, profit }

class MonthlyReportScreen extends ConsumerStatefulWidget {
  const MonthlyReportScreen({super.key});
  @override
  ConsumerState<MonthlyReportScreen> createState() => _MonthlyReportState();
}

class _MonthlyReportState extends ConsumerState<MonthlyReportScreen> {
  DateTime? selected;
  _ReportTab tab = _ReportTab.summary;
  bool exporting = false;
  bool saving = false;
  bool get busy => exporting || saving;

  void _notice(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _edit(MonthlyReport report, Widget dialog) async {
    if (busy) return;
    final scope = ref.read(managementScopeProvider);
    if (scope?.centerId == null) return;
    final change = await operatorDialog<ExpenseChange>(
      context,
      ref,
      dialog,
      forCenter: true,
    );
    if (change == null ||
        !mounted ||
        busy ||
        ref.read(managementScopeProvider) != scope) {
      return;
    }
    setState(() => saving = true);
    String message = '운영비를 반영했습니다.';
    try {
      await ref.read(reportRepositoryProvider).saveExpense(report, change);
    } on PostgrestException catch (e) {
      message = switch (e.code) {
        'PT400' || 'PT409' => e.message,
        '42501' => '센터 관리자 권한을 확인해 주세요.',
        _ => '저장 결과를 확인하지 못했습니다. 새로 불러온 내역을 확인해 주세요.',
      };
    } catch (_) {
      message = '통신이 끊겼습니다. 다시 저장하기 전에 내역을 확인해 주세요.';
    } finally {
      // 저장 응답이 유실되더라도 이전 버전으로 중복 등록하지 않는다.
      if (mounted && scope == ref.read(managementScopeProvider)) {
        ref.invalidate(monthlyReportProvider(report.month));
        setState(() => saving = false);
        _notice(message);
      }
    }
  }

  Future<void> _save(MonthlyReport report) async {
    if (busy) return;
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
      await recordCenterExport(ref, scope!, 'monthly', report.month);
      if (!mounted || ref.read(managementScopeProvider) != scope) return;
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
            onPressed: busy ? null : refresh,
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
                  onPressed: busy ? null : () => move(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Text(
                  monthLabel(month),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                IconButton(
                  tooltip: '다음 달',
                  onPressed: !busy && month.isBefore(current)
                      ? () => move(1)
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            if (busy) const LinearProgressIndicator(),
            Expanded(
              child: result.when(
                skipLoadingOnRefresh: false,
                skipLoadingOnReload: false,
                loading: () => const AppLoadingView(),
                error: (_, _) => AppErrorView(
                  message: '월별 리포트를 불러오지 못했습니다.',
                  onRetry: refresh,
                ),
                data: (r) => AbsorbPointer(absorbing: busy, child: _content(r)),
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
                  onPressed: busy ? null : () => _save(report),
                  label: Text(exporting ? '리포트 확인 중' : '엑셀 다운로드'),
                ),
              ),
            ),
    );
  }

  Widget _content(MonthlyReport r) {
    final theme = Theme.of(context);
    final byTrainer = tab == _ReportTab.trainers;
    final profit = tab == _ReportTab.profit;
    void open(Widget dialog) => _edit(r, dialog);
    return ListView.builder(
      key: ValueKey((r.month, tab)),
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 28),
      itemCount:
          1 +
          (byTrainer
              ? r.trainers.length
              : profit
              ? r.expenses.entries.length
              : 0),
      itemBuilder: (context, index) {
        if (index > 0 && profit) {
          return ExpenseTile(r, r.expenses.entries[index - 1], open: open);
        }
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
            SegmentedButton<_ReportTab>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: _ReportTab.summary, label: Text('센터 요약')),
                ButtonSegment(value: _ReportTab.trainers, label: Text('트레이너별')),
                ButtonSegment(value: _ReportTab.profit, label: Text('운영비·손익')),
              ],
              selected: {tab},
              onSelectionChanged: (s) => setState(() => tab = s.single),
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
            if (profit)
              ProfitOverview(r, open: open)
            else if (!byTrainer)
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
