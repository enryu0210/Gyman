import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/date_format_ko.dart';
import 'operator_page.dart';
import 'operator_repository.dart';

class OperatorIncidents extends ConsumerWidget {
  const OperatorIncidents({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => OperatorPage(
    title: '서비스 장애',
    body: (data, busy) => ListView(
      padding: const EdgeInsets.all(16),
      children: [
        FilledButton.icon(
          onPressed: busy ? null : () => _report(context, ref),
          icon: const Icon(Icons.add),
          label: const Text('장애 등록'),
        ),
        const SizedBox(height: 16),
        Text(data.incidents.isEmpty ? '등록한 장애가 없습니다.' : '진행 중인 장애와 최근 해결한 20건'),
        const SizedBox(height: 8),
        for (final incident in data.incidents)
          Card(
            margin: const EdgeInsets.only(bottom: 14),
            child: ListTile(
              title: Text(incident.title),
              subtitle: Text(
                [
                  '발생 기록 ${formatKoreanDateTime(incident.openedAt)}',
                  if (incident.resolvedAt != null)
                    '해결 ${formatKoreanDateTime(incident.resolvedAt!)}',
                ].join('\n'),
              ),
              trailing: incident.resolvedAt != null
                  ? const Icon(
                      Icons.check_circle_outline,
                      semanticLabel: '해결 완료',
                    )
                  : TextButton(
                      onPressed: busy
                          ? null
                          : () => _resolve(context, ref, incident),
                      child: const Text('해결'),
                    ),
            ),
          ),
      ],
    ),
  );

  Future<void> _report(BuildContext context, WidgetRef ref) async {
    final title = await operatorDialog<String>(
      context,
      ref,
      const OperatorInput(
        title: '장애 등록',
        label: '장애 내용',
        maxLength: 120,
        note: '영향을 받는 기능과 증상만 작성해 주세요. 회원 이름이나 연락처는 남기지 마세요.',
      ),
    );
    if (title == null || !context.mounted) return;
    await saveOperation(context, ref, (repo) => repo.reportIncident(title));
  }

  Future<void> _resolve(
    BuildContext context,
    WidgetRef ref,
    ServiceIncident incident,
  ) async {
    // 해결 시각은 서버가 기록하고 다시 열 수 없으므로 대상을 한 번 더 확인한다.
    final confirm = await operatorDialog<bool>(
      context,
      ref,
      AlertDialog(
        title: const Text('장애를 해결 처리할까요?'),
        scrollable: true,
        content: Text(incident.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('해결 완료'),
          ),
        ],
      ),
    );
    if (confirm != true || !context.mounted) return;
    await saveOperation(
      context,
      ref,
      (repo) => repo.resolveIncident(incident.id),
    );
  }
}
