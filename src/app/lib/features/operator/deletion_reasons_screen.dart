import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/supabase/supabase_client.dart';
import '../../core/util/date_format_ko.dart';
import '../../core/widgets/async_state_views.dart';
import '../../domain/deletion_reasons.dart';
import '../auth/auth_providers.dart';

typedef DeletionReason = ({String reason, String? detail, DateTime createdAt});

// 운영자가 화면을 직접 열 때만 가져온다. 탈퇴 계정 식별번호와 역할은 요청하지 않는다.
final recentDeletionReasonsProvider =
    FutureProvider.autoDispose<List<DeletionReason>>((ref) async {
      if (ref.watch(managementScopeProvider)?.isServiceOperator != true) {
        return const [];
      }
      final rows = await ref
          .watch(supabaseClientProvider)
          .from('account_deletion_logs')
          .select('reason,detail,created_at')
          .order('created_at', ascending: false)
          .limit(50);
      return [
        for (final row in rows)
          (
            reason: row['reason'] as String? ?? '',
            detail: row['detail'] as String?,
            createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
          ),
      ];
    });

class DeletionReasonsScreen extends ConsumerWidget {
  const DeletionReasonsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('탈퇴 사유')),
      body: _body(ref),
    );
  }

  Widget _body(WidgetRef ref) {
    if (ref.watch(managementScopeProvider)?.isServiceOperator != true) {
      return const AppEmptyView(
        icon: Icons.lock_outline,
        message: '서비스 운영자만 볼 수 있습니다.',
      );
    }
    return ref
        .watch(recentDeletionReasonsProvider)
        .when(
          skipLoadingOnRefresh: false,
          loading: () => const AppLoadingView(),
          error: (_, _) => AppErrorView(
            message: '탈퇴 사유를 불러오지 못했습니다.',
            onRetry: () => ref.invalidate(recentDeletionReasonsProvider),
          ),
          data: (entries) => RefreshIndicator(
            onRefresh: () async {
              // 새로고침 실패도 처음 조회할 때와 같은 오류 화면에서 복구한다.
              await AsyncValue.guard(
                () => ref.refresh(recentDeletionReasonsProvider.future),
              );
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                Text(entries.isEmpty ? '탈퇴 기록이 없습니다.' : '최근 50건까지 표시합니다.'),
                const SizedBox(height: 12),
                for (final entry in entries) _entry(entry),
              ],
            ),
          ),
        );
  }

  Widget _entry(DeletionReason entry) {
    final reason = deletionReasons
        .where((item) => item.code == entry.reason)
        .firstOrNull;
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      child: ListTile(
        title: Text(reason?.label ?? '기타 또는 미입력'),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(formatKoreanDateTime(entry.createdAt)),
            if (entry.detail?.trim().isNotEmpty == true) Text(entry.detail!),
          ],
        ),
      ),
    );
  }
}
