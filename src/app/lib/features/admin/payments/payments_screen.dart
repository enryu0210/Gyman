import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/widgets/async_state_views.dart';
import '../../auth/auth_providers.dart';
import '../../operator/operator_page.dart';
import '../reports/report_repository.dart';
import 'contract_card.dart';
import 'member_payment.dart';
import 'payment_directory.dart';
import 'payment_repository.dart';

class PaymentsScreen extends ConsumerStatefulWidget {
  const PaymentsScreen({super.key, this.memberId});
  final String? memberId;
  @override
  ConsumerState<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends ConsumerState<PaymentsScreen> {
  bool saving = false;

  Future<void> _edit(PaymentContract contract, Widget dialog) async {
    final scope = ref.read(managementScopeProvider);
    if (saving || scope?.centerId == null) return;
    final change = await operatorDialog<PaymentChange>(
      context,
      ref,
      dialog,
      forCenter: true,
    );
    if (change == null ||
        !mounted ||
        saving ||
        ref.read(managementScopeProvider) != scope) {
      return;
    }
    setState(() => saving = true);
    String message = '수납 내역을 반영했습니다.';
    try {
      await ref.read(paymentRepositoryProvider).save(contract, change);
    } on PostgrestException catch (e) {
      message = switch (e.code) {
        'PT400' || 'PT409' => e.message,
        '42501' => '센터 관리자 권한을 확인해 주세요.',
        _ => '저장 결과를 확인하지 못했습니다. 최신 내역을 확인해 주세요.',
      };
    } catch (_) {
      message = '통신이 끊겼습니다. 다시 저장하기 전에 최신 내역을 확인해 주세요.';
    } finally {
      // 응답이 유실돼도 실제 입금이 두 번 기록되지 않도록 이전 버전의 화면을 폐기한다.
      if (mounted && ref.read(managementScopeProvider) == scope) {
        ref.invalidate(paymentBookProvider);
        ref.invalidate(monthlyReportProvider);
        setState(() => saving = false);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = paymentBookProvider(widget.memberId);
    final state = ref.watch(source);
    void refresh() => ref.invalidate(source);
    return PopScope(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.memberId == null ? '회원 결제 관리' : '회원별 수납 내역'),
          actions: [
            IconButton(
              tooltip: '수납 새로고침',
              onPressed: saving ? null : refresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: state.when(
            skipLoadingOnRefresh: widget.memberId == null,
            skipLoadingOnReload: false,
            loading: () => const AppLoadingView(),
            error: (_, _) =>
                AppErrorView(message: '수납 내역을 불러오지 못했습니다.', onRetry: refresh),
            data: (book) {
              if (book.members.isEmpty) {
                return const AppEmptyView(message: '조회할 계약이 없습니다.');
              }
              if (widget.memberId == null) return PaymentDirectory(book);
              final member = book.members.single;
              return Column(
                children: [
                  if (saving) const LinearProgressIndicator(),
                  Expanded(
                    child: AbsorbPointer(
                      absorbing: saving,
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 32),
                        itemCount: member.contracts.length + 1,
                        itemBuilder: (context, i) {
                          if (i == 0) return MemberHeader(member);
                          final contract = member.contracts[i - 1];
                          return ContractCard(
                            contract,
                            book.today,
                            open: (dialog) => _edit(contract, dialog),
                          );
                        },
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
