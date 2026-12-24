import 'package:flutter/material.dart';
import 'package:gyman/features/security/security_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/widgets/async_state_views.dart';
import '../admin/support/support_inbox_providers.dart';
import '../auth/auth_providers.dart';
import 'operator_providers.dart';
import 'operator_repository.dart';
import 'retention_status.dart';

class OperatorPage extends ConsumerWidget {
  const OperatorPage({
    super.key,
    required this.title,
    required this.body,
    this.home = false,
  });
  final String title;
  final bool home;
  final Widget Function(OperatorOverview data, bool busy) body;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(managementScopeProvider)?.isServiceOperator != true) {
      return const Scaffold(
        body: AppEmptyView(
          icon: Icons.lock_outline,
          message: '서비스 운영자만 볼 수 있습니다.',
        ),
      );
    }
    final busy = ref.watch(operatorBusyProvider);
    void refresh() {
      ref.invalidate(operatorOverviewProvider);
      ref.invalidate(openInquiryCountProvider);
      ref.invalidate(retentionHealthProvider);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          IconButton(
            tooltip: '새로고침',
            onPressed: busy ? null : refresh,
            icon: const Icon(Icons.refresh),
          ),
          if (home)
            IconButton(
              tooltip: '설정',
              onPressed: () => context.push('/settings'),
              icon: const SecuritySettingsIcon(Icons.settings_outlined),
            ),
        ],
        bottom: busy
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ref
                .watch(operatorOverviewProvider)
                .when(
                  skipLoadingOnRefresh: false,
                  loading: () => const AppLoadingView(),
                  error: (error, _) => AppErrorView(
                    message:
                        error is PostgrestException && error.code == '42501'
                        ? '운영 권한이 변경되었습니다. 다시 로그인해 주세요.'
                        : '운영 현황을 불러오지 못했습니다.',
                    onRetry: refresh,
                  ),
                  data: (data) => body(data, busy),
                ),
          ),
        ),
      ),
    );
  }
}

/// 다이얼로그는 원래 화면보다 오래 남을 수 있어 계정이 바뀌면 그 내용도 가린다.
Future<T?> operatorDialog<T>(
  BuildContext context,
  WidgetRef ref,
  Widget dialog, {
  bool forCenter = false,
  bool barrierDismissible = true,
}) {
  final scope = ref.read(managementScopeProvider);
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (context) => Consumer(
      builder: (context, ref, _) {
        if (scope != null &&
            scope.isServiceOperator == !forCenter &&
            ref.watch(managementScopeProvider) == scope) {
          return dialog;
        }
        return AlertDialog(
          title: const Text('로그인 계정이 변경되었습니다.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('닫기'),
            ),
          ],
        );
      },
    ),
  );
}

/// 처리 결과가 불분명한 네트워크 오류도 재시도 전에 최신 자료를 확인하도록 한다.
Future<void> saveOperation(
  BuildContext context,
  WidgetRef ref,
  Future<void> Function(OperatorRepository repository) action,
) async {
  if (!context.mounted || ref.read(operatorBusyProvider)) return;
  final scope = ref.read(managementScopeProvider);
  if (scope?.isServiceOperator != true) return;
  var message = '저장했습니다.';
  try {
    await ref.read(operatorBusyProvider.notifier).run(action);
  } on PostgrestException catch (error) {
    message = switch (error.code) {
      '42501' => '운영 권한이 변경되었습니다. 다시 로그인해 주세요.',
      '23505' => '같은 센터명이 있습니다. 지점명을 포함해 주세요.',
      '40001' => '다른 운영자가 먼저 처리했습니다. 최신 상태를 확인해 주세요.',
      _ => '저장하지 못했습니다. 내용을 확인해 주세요.',
    };
  } catch (_) {
    message = '저장 결과를 확인할 수 없습니다. 최신 상태를 확인해 주세요.';
  } finally {
    if (context.mounted && ref.read(managementScopeProvider) == scope) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }
}

class OperatorInput extends StatefulWidget {
  const OperatorInput({
    super.key,
    required this.title,
    required this.label,
    required this.note,
    required this.maxLength,
  });
  final String title;
  final String label;
  final String note;
  final int maxLength;

  @override
  State<OperatorInput> createState() => _OperatorInputState();
}

class _OperatorInputState extends State<OperatorInput> {
  String value = '';

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(widget.note),
        const SizedBox(height: 16),
        TextField(
          autofocus: true,
          maxLength: widget.maxLength,
          decoration: InputDecoration(labelText: widget.label),
          onChanged: (text) => setState(() => value = text.trim()),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('취소'),
      ),
      FilledButton(
        onPressed: value.isEmpty ? null : () => Navigator.pop(context, value),
        child: const Text('등록'),
      ),
    ],
  );
}
