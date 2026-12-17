import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/models/member_condition.dart';
import '../../coaching/coaching_providers.dart';

/// 운동을 입력하지 않아도 자유 입력 항목까지 확인할 수 있다.
/// 홈을 열자마자 체형 정보가 노출되지 않도록 설명과 항목명은 접어 둔다.
class MemberConditionSummary extends ConsumerWidget {
  const MemberConditionSummary({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conditions = ref.watch(myConditionsProvider);
    return conditions.when(
      skipLoadingOnRefresh: false,
      loading: () => const SizedBox.shrink(),
      error: (_, _) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Card(
          child: ListTile(
            title: const Text('체형 설명을 불러오지 못했습니다.'),
            trailing: IconButton(
              tooltip: '체형 설명 다시 불러오기',
              onPressed: () => ref.invalidate(myConditionsProvider),
              icon: const Icon(Icons.refresh),
            ),
          ),
        ),
      ),
      data: (items) {
        final shared = items.where((c) => c.sharedDescription != null).toList();
        if (shared.isEmpty) return const SizedBox.shrink();

        return Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Card(
            child: ExpansionTile(
              leading: const Icon(Icons.accessibility_new_outlined),
              title: const Text('트레이너가 공유한 체형 설명'),
              subtitle: Text('설명 ${shared.length}건'),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final item in shared) ...[
                  const Divider(height: 24),
                  _Explanation(condition: item),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Explanation extends StatelessWidget {
  const _Explanation({required this.condition});
  final MemberCondition condition;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 트레이너가 관찰한 내용과 회원이 제공한 진단 이력의 출처를 구분한다.
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(condition.displayName, style: theme.textTheme.titleSmall),
            Text(
              condition.isMedical ? '회원이 제공한 진단 이력' : condition.source.label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(condition.sharedDescription!, style: theme.textTheme.bodyMedium),
      ],
    );
  }
}
