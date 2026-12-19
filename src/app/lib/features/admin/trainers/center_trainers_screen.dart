import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/async_state_views.dart';
import '../../auth/auth_providers.dart';
import '../../operator/center_invites_dialog.dart';
import '../../operator/operator_page.dart';
import 'center_trainer.dart';
import 'center_trainer_repository.dart';
import 'trainer_details.dart';

class CenterTrainersScreen extends ConsumerStatefulWidget {
  const CenterTrainersScreen({super.key});

  @override
  ConsumerState<CenterTrainersScreen> createState() =>
      _CenterTrainersScreenState();
}

class _CenterTrainersScreenState extends ConsumerState<CenterTrainersScreen> {
  final search = TextEditingController();
  bool? paused;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> _invite(String centerId, String centerName) async {
    await operatorDialog<void>(
      context,
      ref,
      CenterInvitesDialog(
        centerId: centerId,
        centerName: centerName,
        trainer: true,
      ),
      forCenter: true,
    );
    // 초대 내역을 보는 사이 상대방이 수락했을 수 있다.
    if (mounted) ref.invalidate(trainerRosterProvider);
  }

  Future<void> _details(CenterTrainer trainer) async {
    final scope = ref.read(managementScopeProvider);
    final transfer = await operatorDialog<bool>(
      context,
      ref,
      TrainerDetails(trainer: trainer),
      forCenter: true,
    );
    if (!mounted ||
        transfer != true ||
        scope != ref.read(managementScopeProvider)) {
      return;
    }
    // 동명이인이 있어도 선택한 담당자의 회원만 보이도록 이름 대신 식별자를 넘긴다.
    context.push(
      Uri(
        path: '/admin/handover',
        queryParameters: {'trainer': trainer.id},
      ).toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final centerId = ref.watch(managementScopeProvider)?.centerId;
    if (centerId == null) return const Scaffold(body: AppLoadingView());
    return Scaffold(
      appBar: AppBar(
        title: const Text('트레이너 관리'),
        actions: [
          IconButton(
            tooltip: '명단 새로고침',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.invalidate(trainerRosterProvider),
          ),
        ],
      ),
      body: ref
          .watch(trainerRosterProvider)
          .when(
            loading: () => const AppLoadingView(),
            error: (_, _) => AppErrorView(
              message: '소속 트레이너를 불러오지 못했습니다.',
              onRetry: () => ref.invalidate(trainerRosterProvider),
            ),
            data: (roster) => _list(centerId, roster),
          ),
    );
  }

  Widget _list(String centerId, TrainerRoster roster) {
    final trainers = roster.trainers;
    final inactive = trainers.where((t) => t.paused).length;
    final visible = trainers
        .where(
          (t) =>
              (paused == null || t.paused == paused) && t.matches(search.text),
        )
        .toList();
    final theme = Theme.of(context);
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(trainerRosterProvider);
      },
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        itemCount: visible.length + 1,
        itemBuilder: (context, index) {
          if (index > 0) {
            final trainer = visible[index - 1];
            return _TrainerCard(
              trainer: trainer,
              onTap: () => _details(trainer),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(roster.centerName, style: theme.textTheme.titleLarge),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: () => _invite(centerId, roster.centerName),
                icon: const Icon(Icons.person_add_outlined),
                label: const Text('트레이너 초대 · 내역'),
              ),
              if (trainers.isNotEmpty) ...[
                const SizedBox(height: 18),
                TextField(
                  controller: search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: '이름 또는 연락처 검색',
                    suffixIcon: search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '검색어 지우기',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(search.clear),
                          ),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final option in <bool?, String>{
                      null: '전체 ${trainers.length}',
                      false: '활동 중 ${trainers.length - inactive}',
                      true: '중지 $inactive',
                    }.entries)
                      ChoiceChip(
                        label: Text(option.value),
                        showCheckmark: false,
                        selected: paused == option.key,
                        onSelected: (_) => setState(() => paused = option.key),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              if (visible.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 44),
                  child: Text(
                    trainers.isEmpty
                        ? '아직 소속 트레이너가 없습니다.\n초대를 수락하면 명단에 표시됩니다.'
                        : '조건에 맞는 트레이너가 없습니다.',
                    textAlign: TextAlign.center,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _TrainerCard extends StatelessWidget {
  const _TrainerCard({required this.trainer, required this.onTap});
  final CenterTrainer trainer;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = colors.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        trainer.name,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      trainer.paused
                          ? Icons.pause_circle_outline
                          : Icons.check_circle_outline,
                      size: 16,
                      color: trainer.paused ? muted : colors.primary,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      trainer.paused ? '활동 중지' : '활동 중',
                      style: theme.textTheme.labelMedium,
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.chevron_right, size: 20),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  [
                    if (trainer.isManager) '관리자 겸직',
                    trainer.hoursSummary,
                  ].join('  ·  '),
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
                const SizedBox(height: 12),
                Text(
                  '담당 회원 ${trainer.activeMembers}명   ·   승인 대기·예정 ${trainer.openSessions}건',
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
