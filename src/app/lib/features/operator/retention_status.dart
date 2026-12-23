import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_providers.dart';
import 'operator_providers.dart';

final retentionHealthProvider =
    FutureProvider.autoDispose<Map<String, dynamic>?>((ref) async {
      if (ref.watch(managementScopeProvider)?.isServiceOperator != true ||
          !ref.watch(isSupabaseReadyProvider)) {
        return null;
      }
      // 장시간 열어 둔 운영 화면에서도 새 장애와 복구를 확인한다.
      final timer = Timer(const Duration(minutes: 5), ref.invalidateSelf);
      ref.onDispose(timer.cancel);
      return ref.watch(operatorRepositoryProvider).retentionHealth();
    });

class RetentionStatus extends ConsumerWidget {
  const RetentionStatus({super.key});

  String _koreaTime(Object? raw) {
    final local = DateTime.tryParse(
      raw?.toString() ?? '',
    )?.toUtc().add(const Duration(hours: 9));
    if (local == null) return '기록 없음';
    return local.toIso8601String().substring(5, 16).replaceFirst('T', ' ');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final result = ref.watch(retentionHealthProvider);
    if (result.hasError) {
      return TextButton.icon(
        onPressed: () => ref.invalidate(retentionHealthProvider),
        icon: const Icon(Icons.refresh),
        label: const Text('AI 파기 상태 조회 실패 · 다시 확인'),
      );
    }
    final row = result.asData?.value;
    if (row == null) return const SizedBox.shrink();
    final expired = row['expired'] as int;
    final departed = row['departed'] as int;
    final delayed = row['delayed'] == true;
    final problem = delayed || expired > 0 || departed > 0;
    final colors = Theme.of(context).colorScheme;
    final recovered = row['recovered_at'];
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: problem ? colors.errorContainer : colors.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            problem ? Icons.warning_amber_rounded : Icons.check_circle_outline,
            color: problem ? colors.onErrorContainer : colors.onSurface,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              [
                if (problem)
                  'AI 기록 파기 확인 필요 · ${_koreaTime(row['started_at'])}부터'
                else if (recovered != null)
                  'AI 기록 파기 정상 · ${_koreaTime(recovered)} 복구'
                else
                  'AI 기록 파기 정상',
                if (delayed) '최근 10분 이내 성공 기록 없음',
                if (problem) '만료 후 잔존 $expired건 · 탈퇴 후 잔존 $departed건',
                '최근 성공 ${_koreaTime(row['last_success'])} (한국 시각)',
              ].join('\n'),
              style: TextStyle(
                color: problem ? colors.onErrorContainer : colors.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
