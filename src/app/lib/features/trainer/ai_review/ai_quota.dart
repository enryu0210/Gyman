import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/supabase/supabase_client.dart';
import '../../auth/auth_providers.dart';

class AiQuota {
  final int remaining;
  final int limit;
  final DateTime resetsAt;
  final DateTime? retryAt;

  AiQuota.fromJson(Map<String, dynamic> data)
    : remaining = data['remaining'] as int,
      limit = data['limit'] as int,
      resetsAt = DateTime.parse(data['resetsAt'] as String),
      retryAt = DateTime.tryParse(data['retryAt'] as String? ?? '');

  bool get useTemplate => remaining == 0 || retryAt != null;

  // 해외에서 접속해도 한국 센터에 같은 갱신 시각을 표시한다.
  String get resetTime {
    final korea = resetsAt.toUtc().add(const Duration(hours: 9));
    return '${korea.hour}시';
  }
}

// 앱 밖의 요청까지 볼 수 없으므로 서버에서 실제로 선점한 수량만 안내한다.
// 화면 여러 곳이 같은 조회를 공유하며, 화면을 떠나면 타이머도 해제한다.
final aiQuotaProvider = FutureProvider.autoDispose<AiQuota?>((ref) async {
  if (!ref.watch(isSupabaseReadyProvider) ||
      ref.watch(authStateProvider).value == null) {
    return null;
  }
  Timer? timer;
  var disposed = false;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });
  var delay = const Duration(minutes: 1);
  try {
    final data = await ref.watch(supabaseClientProvider).rpc('ai_quota_status');
    final quota = AiQuota.fromJson(data as Map<String, dynamic>);
    for (final time in [quota.resetsAt, quota.retryAt]) {
      if (time == null) continue;
      final left = time.difference(DateTime.now()) + const Duration(seconds: 1);
      if (left > Duration.zero && left < delay) delay = left;
    }
    return quota;
  } finally {
    if (!disposed) timer = Timer(delay, ref.invalidateSelf);
  }
});

bool useBasicDraft(WidgetRef ref) =>
    ref.watch(aiQuotaProvider).asData?.value?.useTemplate ?? false;

// 브라우저에 남기지 않고 같은 로그인 안에서만 네 가지 작성 화면의 선택을 공유한다.
final instantDraftProvider = StateProvider<bool>((ref) {
  ref.watch(authStateProvider.select((user) => user.value?.id));
  return false;
});

class AiQuotaBanner extends ConsumerWidget {
  const AiQuotaBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final instant = ref.watch(instantDraftProvider);
    return ref
        .watch(aiQuotaProvider)
        .when(
          loading: () => const Text('AI 잔여 횟수 확인 중…'),
          error: (_, _) => TextButton.icon(
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.invalidate(aiQuotaProvider),
            label: const Text('AI 잔여 횟수 다시 확인'),
          ),
          data: (quota) {
            if (quota == null) return const SizedBox.shrink();
            final basic = quota.useTemplate;
            return Container(
              margin: const EdgeInsets.symmetric(vertical: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: basic
                    ? colors.secondaryContainer
                    : colors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    basic
                        ? Icons.description_outlined
                        : Icons.auto_awesome_outlined,
                    color: basic ? colors.onSecondaryContainer : colors.primary,
                    size: 19,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '공용 AI · ${quota.limit}회 중 약 ${quota.remaining}회 남음',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        if (!basic)
                          Row(
                            children: [
                              const Expanded(child: Text('빠른 작성')),
                              Switch(
                                value: instant,
                                onChanged: (value) =>
                                    ref
                                            .read(instantDraftProvider.notifier)
                                            .state =
                                        value,
                              ),
                            ],
                          ),
                        if (!basic)
                          Text(
                            instant
                                ? '저장된 AI 공통 문장이 없으면 기본 문구로 바로 작성해요. 새 호출은 없어요.'
                                : 'AI 공통 문장을 재사용해요. 새로 만들 때는 1분 이상 걸릴 수 있어요.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        if (basic)
                          Text(
                            quota.remaining == 0
                                ? '오늘 한도를 모두 써서 기본 문구로 초안을 만듭니다.'
                                : '잠시 AI 사용이 제한되어 기본 문구로 초안을 만듭니다.',
                          ),
                        Text(
                          'Gyman 전체 기준 · 한국 시간 ${quota.resetTime} 갱신',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
  }
}
