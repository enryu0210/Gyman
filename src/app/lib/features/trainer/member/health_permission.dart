import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/supabase/supabase_client.dart';

/// 여러 기록 카드가 같은 조회를 공유한다. 서버도 저장 시점에 다시 확인한다.
final healthPermissionProvider = FutureProvider.autoDispose
    .family<bool, String>((ref, memberId) async {
      final client = ref.watch(supabaseClientProvider);
      final result = await client.rpc(
        'can_record_member_health',
        params: {'p_member_id': memberId},
      );
      return result == true;
    });

bool canRecordHealth(WidgetRef ref, String memberId) {
  final permission = ref.watch(healthPermissionProvider(memberId));
  return !permission.isLoading && permission.asData?.value == true;
}

class HealthPermissionNotice extends ConsumerWidget {
  const HealthPermissionNotice(this.memberId, {super.key});
  final String memberId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(healthPermissionProvider(memberId));
    if (state.asData?.value == true) return const SizedBox.shrink();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.health_and_safety_outlined),
      title: Text(
        state.isLoading
            ? '건강정보 동의 확인 중…'
            : state.hasError
            ? '건강정보 동의를 확인할 수 없습니다.'
            : '건강정보 동의가 필요합니다.',
      ),
      subtitle: const Text('동의 확인 전에는 건강정보를 메모에 적거나 촬영하지 마세요.'),
      trailing: IconButton(
        tooltip: '동의 상태 다시 확인',
        onPressed: state.isLoading
            ? null
            : () => ref.invalidate(healthPermissionProvider(memberId)),
        icon: const Icon(Icons.refresh),
      ),
    );
  }
}
