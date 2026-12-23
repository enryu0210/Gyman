import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/util/clock_providers.dart';
import '../../../core/widgets/async_state_views.dart';
import '../../auth/auth_providers.dart';
import '../../operator/operator_page.dart';
import '../dashboard/admin_dashboard_providers.dart';
import 'settlement.dart';
import 'settlement_cards.dart';
import 'settlement_dialogs.dart';
import 'settlement_repository.dart';

class SettlementScreen extends ConsumerStatefulWidget {
  const SettlementScreen({super.key, this.initialMonth});
  final DateTime? initialMonth;

  @override
  ConsumerState<SettlementScreen> createState() => _SettlementScreenState();
}

class _SettlementScreenState extends ConsumerState<SettlementScreen> {
  late DateTime month;
  bool details = false;
  bool busy = false;
  String? filter;

  @override
  void initState() {
    super.initState();
    final korea = ref.read(nowProvider).toUtc().add(const Duration(hours: 9));
    final target = widget.initialMonth ?? korea;
    month = DateTime(target.year, target.month);
  }

  void _move(int delta) => setState(() {
    month = DateTime(month.year, month.month + delta);
    filter = null;
  });

  void _refresh() => ref.invalidate(settlementProvider(month));

  Future<void> _submit<T>(
    Settlement report,
    Widget form,
    Future<void> Function(SettlementRepository, T) action,
    String message,
  ) async {
    if (busy) return;
    final scope = ref.read(managementScopeProvider);
    final input = await operatorDialog<T>(context, ref, form, forCenter: true);
    if (input == null ||
        !mounted ||
        scope != ref.read(managementScopeProvider) ||
        busy) {
      return;
    }
    setState(() => busy = true);
    try {
      await action(ref.read(settlementRepositoryProvider), input);
      // 마지막 미확인 항목을 보완하고 나면 빈 필터 대신 전체 내역을 보여 준다.
      if (filter == 'missing' && report.missing == 1) filter = null;
    } on PostgrestException catch (e) {
      message = switch (e.code) {
        'PT400' || 'PT409' || 'PT422' => e.message,
        '42501' => '센터 관리자 권한을 다시 확인해 주세요.',
        _ => '저장 결과를 확인하지 못했습니다. 새로 불러온 내역을 확인해 주세요.',
      };
    } catch (_) {
      message = '연결이 끊겼습니다. 재시도 전에 정산 상태를 확인해 주세요.';
    } finally {
      // 응답을 잃어도 마지막 저장이 성공했을 수 있으므로 같은 버전을 재사용하지 않는다.
      if (mounted && scope == ref.read(managementScopeProvider)) {
        ref.invalidate(settlementProvider(report.month));
        ref.invalidate(adminDashboardProvider);
        setState(() => busy = false);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }

  void _rates(Settlement report, TrainerEarnings trainer) => _submit<Rates>(
    report,
    RatesDialog(month: month, trainer: trainer),
    (repo, rates) => repo.setRates(report, trainer.id, rates),
    '정산 기준을 저장했습니다.',
  );

  void _correct(Settlement report, SettlementItem item) => _submit<Correction>(
    report,
    CorrectionDialog(item: item, report: report),
    (repo, change) => repo.correct(report, item, change),
    '정산 내역을 정정했습니다.',
  );

  void _close(Settlement report) => _submit<bool>(
    report,
    CloseSettlementDialog(report: report),
    (repo, _) => repo.setClosed(report, !report.closed),
    report.closed ? '확정을 취소하고 다시 계산했습니다.' : '이번 달 정산을 확정했습니다.',
  );

  @override
  Widget build(BuildContext context) {
    if (ref.watch(managementScopeProvider)?.centerId == null) {
      return const Scaffold(body: AppLoadingView());
    }
    final report = ref.watch(settlementProvider(month));
    final loaded = report.isLoading ? null : report.asData?.value;
    return Scaffold(
      appBar: AppBar(
        title: const Text('매출·수업 정산'),
        actions: [
          IconButton(
            tooltip: '계산 방법',
            icon: const Icon(Icons.help_outline),
            onPressed: _help,
          ),
          IconButton(
            tooltip: '정산 새로고침',
            icon: const Icon(Icons.refresh),
            onPressed: busy ? null : _refresh,
          ),
        ],
      ),
      // 기준 저장 안내가 확정 버튼을 가리지 않도록 별도 하단 영역을 사용한다.
      bottomNavigationBar: loaded == null
          ? null
          : SafeArea(top: false, child: _footer(loaded)),
      body: SafeArea(
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: '이전 달',
                  onPressed: busy ? null : () => _move(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Text(
                  monthLabel(month),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                IconButton(
                  tooltip: '다음 달',
                  onPressed: busy ? null : () => _move(1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            if (busy) const LinearProgressIndicator(),
            Expanded(
              child: report.when(
                skipLoadingOnRefresh: false,
                loading: () => const AppLoadingView(),
                error: (_, _) => AppErrorView(
                  message: '정산 자료를 불러오지 못했습니다.',
                  onRetry: _refresh,
                ),
                data: (data) =>
                    AbsorbPointer(absorbing: busy, child: _body(data)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(Settlement data) {
    final items = data.items
        .where(
          (item) => switch (filter) {
            'missing' => item.missing,
            'sale' => item.sale,
            'lesson' => !item.sale,
            _ => true,
          },
        )
        .toList();
    return ListView.builder(
      key: ValueKey((month, details, filter)),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      itemCount: 1 + (details ? items.length : data.trainers.length),
      itemBuilder: (context, index) {
        if (index == 0) return _header(data, items.isEmpty);
        if (details) {
          final item = items[index - 1];
          return SettlementLine(
            report: data,
            item: item,
            onEdit: data.closed ? null : () => _correct(data, item),
          );
        }
        final trainer = data.trainers[index - 1];
        return EarningsCard(
          trainer: trainer,
          onEdit: data.closed ? null : () => _rates(data, trainer),
        );
      },
    );
  }

  Widget _footer(Settlement data) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
    child: SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: !busy && (data.closed || data.ready)
            ? () => _close(data)
            : null,
        icon: Icon(
          data.closed ? Icons.lock_open_outlined : Icons.check_circle_outline,
        ),
        label: Text(data.closed ? '확정 취소' : '월 정산 확정'),
      ),
    ),
  );

  Widget _header(Settlement data, bool empty) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettlementSummary(report: data),
        if (data.changed)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text('확정 후 계약이나 수업이 변경됐습니다. 확정을 취소하면 현재 내역으로 다시 계산합니다.'),
          ),
        if (data.missing > 0)
          TextButton.icon(
            onPressed: () => setState(() {
              details = true;
              filter = 'missing';
            }),
            icon: const Icon(Icons.error_outline),
            label: Text('담당자·금액 확인 필요 ${data.missing}건'),
          ),
        if (data.needRates > 0)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              '정산 기준이 없는 ${data.needRates}명의 지급액은 합계에서 제외했습니다.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
        if (data.items.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text('이번 달에 등록된 계약이나 완료 수업이 없습니다.'),
          ),
        const SizedBox(height: 16),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('트레이너별')),
            ButtonSegment(value: true, label: Text('건별 내역')),
          ],
          showSelectedIcon: false,
          selected: {details},
          onSelectionChanged: (v) => setState(() {
            details = v.single;
            filter = null;
          }),
        ),
        const SizedBox(height: 12),
        if (details) ...[
          Wrap(
            spacing: 8,
            children: [
              for (final choice in <String?, String>{
                null: '전체',
                'sale': '판매',
                'lesson': '수업',
                if (data.missing > 0) 'missing': '확인 필요',
              }.entries)
                ChoiceChip(
                  label: Text(choice.value),
                  selected: filter == choice.key,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => filter = choice.key),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (empty) const Text('해당하는 내역이 없습니다.'),
        ] else if (data.trainers.isEmpty)
          const Text('센터에 등록된 트레이너가 없습니다.'),
      ],
    );
  }

  void _help() => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('정산 계산 방법'),
      scrollable: true,
      content: const Text(
        '판매 인센티브\n한국 시간 기준 계약 등록 월의 판매액 합계에 인센티브율을 곱하고 1원 미만을 버립니다.\n\n수업료\n수업일 기준 완료 횟수에 회당 수업료를 곱합니다. 예약, 취소, 노쇼는 제외합니다.\n\n인수인계 후에도 최초 판매자와 완료 기록자의 실적은 유지됩니다. 대강이나 누락된 금액은 건별 내역에서 정정하세요.\n\n정산액은 두 항목의 합입니다. 기본급, 세금, 실제 송금은 포함하지 않습니다.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('닫기'),
        ),
      ],
    ),
  );
}
