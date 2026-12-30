import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../self_log/self_log_providers.dart';
import '../../self_log/workout_trends.dart';
import 'member_providers.dart';

class PostureDashboard extends ConsumerStatefulWidget {
  const PostureDashboard({super.key});
  @override
  ConsumerState<PostureDashboard> createState() => _DashboardState();
}

class _DashboardState extends ConsumerState<PostureDashboard> {
  String? selected;
  @override
  Widget build(BuildContext context) {
    final members = ref.watch(membersListProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('회원별 자세 변화'),
        actions: [
          IconButton(
            tooltip: '새로고침',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              ref.invalidate(membersListProvider);
              ref.invalidate(selfLogsForMemberProvider);
            },
          ),
        ],
      ),
      body: members.when(
        skipLoadingOnRefresh: false,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const Center(child: Text('회원 목록을 새로고침해 주세요.')),
        data: (list) {
          if (list.isEmpty) return const Center(child: Text('담당 회원이 없어요.'));
          // 담당자가 변경되면 이전 선택과 통계를 새 회원에게 보여주지 않는다.
          final id = list.any((m) => m.id == selected)
              ? selected!
              : list.first.id;
          final logs = ref.watch(selfLogsForMemberProvider(id));
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              DropdownButton<String>(
                isExpanded: true,
                value: id,
                items: [
                  for (final member in list)
                    DropdownMenuItem(
                      value: member.id,
                      child: Text(member.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (value) => setState(() => selected = value),
              ),
              logs.when(
                skipLoadingOnRefresh: false,
                loading: () => const LinearProgressIndicator(),
                error: (_, _) => const Text('기록을 새로고침해 주세요.'),
                data: (items) {
                  final entries = items
                      .where((l) => l.sets.isNotEmpty)
                      .toList();
                  if (entries.isEmpty) return const Text('저장한 세트가 없습니다.');
                  final rows = entries.expand((l) => l.sets).toList();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Card(
                        child: ListTile(
                          title: Text(
                            '최근 운동 ${entries.first.loggedAt.toIso8601String().substring(0, 10)}',
                          ),
                          subtitle: Text(
                            '조회 기록 ${entries.length}건 · ${rows.length}세트 · 측정 보류 ${rows.where((r) => r["center"] == null).length}세트',
                          ),
                        ),
                      ),
                      WorkoutTrends(entries, key: ValueKey(id)),
                      const Divider(),
                      const Text('최근 운동 상세'),
                      for (final log in entries.take(5)) ...[
                        Text(log.loggedAt.toIso8601String().substring(0, 10)),
                        SetRows(log.sets, key: ValueKey(log.id)),
                      ],
                    ],
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }
}
