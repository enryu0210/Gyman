import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/async_state_views.dart';
import '../../auth/auth_providers.dart';
import 'trainer_hours_setup.dart';
import 'working_hours_screen.dart';

/// 조회가 끝나기 전에는 빈 근무표를 그리지 않는다. 기존 근무표를 덮어쓰는 실수를 막는다.
class TrainerHoursSetupScreen extends ConsumerWidget {
  const TrainerHoursSetupScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trainerId = ref.watch(activeTrainerIdProvider);
    final ready = ref.watch(trainerHoursSetupProvider);
    if (trainerId == null || ready.isLoading || ready.asData?.value == true) {
      return const Scaffold(body: AppLoadingView());
    }

    final signingOut = ref.watch(signInControllerProvider).isLoading;
    ref.listen(signInControllerProvider, (_, next) {
      if (next.hasError) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('로그아웃하지 못했습니다. 다시 시도해 주세요.')),
        );
      }
    });

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('근무 시간 설정'),
        actions: [
          // 조회가 계속 실패하더라도 다른 계정으로 로그인할 수 있어야 한다.
          IconButton(
            tooltip: '로그아웃',
            icon: const Icon(Icons.logout),
            onPressed: signingOut
                ? null
                : () => ref.read(signInControllerProvider.notifier).signOut(),
          ),
        ],
      ),
      body: SafeArea(
        child: ready.hasError
            ? AppErrorView(
                message: '근무 시간을 불러오지 못했습니다.',
                onRetry: () => ref.invalidate(trainerHoursSetupProvider),
              )
            : WorkingWeekEditor(
                // 계정이 바뀐 뒤 같은 화면이 열려도 이전 트레이너의 초안을 이어 쓰지 않는다.
                key: ValueKey(trainerId),
                initial: null,
                firstSetup: true,
                onSave: (week) => ref
                    .read(trainerHoursSetupProvider.notifier)
                    .save(trainerId, week),
              ),
      ),
    );
  }
}
