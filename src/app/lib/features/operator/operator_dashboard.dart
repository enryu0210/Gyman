import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../core/theme/app_theme.dart';
import '../admin/support/support_inbox_providers.dart';
import 'operator_page.dart';
import 'operator_repository.dart';
import 'retention_status.dart';

class OperatorDashboard extends ConsumerWidget {
  const OperatorDashboard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(openInquiryCountProvider).asData?.value;
    return OperatorPage(
      title: 'Gyman 서비스 운영',
      home: true,
      body: (data, busy) {
        final ongoing = data.incidents
            .where((i) => i.resolvedAt == null)
            .length;
        final overdue = data.centers
            .where((c) => c.payment == Payment.overdue)
            .length;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: AppTheme.ink,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 24,
                  horizontal: 8,
                ),
                child: Row(
                  children: [
                    _metric('등록 센터', data.centers.length),
                    _metric('미처리 문의', open),
                    _metric('진행 중 장애', ongoing),
                  ],
                ),
              ),
            ),
            const RetentionStatus(),
            const SizedBox(height: 24),
            Text('운영 업무', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            _link(
              context,
              PhosphorIconsDuotone.buildings,
              '센터 및 구독',
              '센터 등록 · 구독 상태 · 연체 $overdue곳',
              '/operator/centers',
            ),
            _link(
              context,
              PhosphorIconsDuotone.pulse,
              '서비스 장애',
              ongoing == 0 ? '진행 중인 장애가 없습니다.' : '해결 대기 $ongoing건',
              '/operator/incidents',
            ),
            _link(
              context,
              PhosphorIconsDuotone.tray,
              '전체 문의함',
              '담당 센터가 없는 미처리 문의 ${data.unassigned}건',
              '/operator/support',
            ),
            _link(
              context,
              PhosphorIconsDuotone.userMinus,
              '탈퇴 사유',
              '최근 50건 확인',
              '/operator/deletions',
            ),
          ],
        );
      },
    );
  }

  // 조회에 실패한 건수를 0으로 표시하면 담당자가 업무를 놓칠 수 있다.
  Widget _metric(String label, int? count) => Expanded(
    child: Column(
      children: [
        Text(
          count?.toString() ?? '—',
          style: const TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            color: AppTheme.volt,
          ),
        ),
        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppTheme.onInk, fontSize: 13),
        ),
      ],
    ),
  );

  Widget _link(
    BuildContext context,
    IconData icon,
    String title,
    String subtitle,
    String route,
  ) => Card(
    margin: const EdgeInsets.only(bottom: 14),
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      leading: Icon(icon, size: 28),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push(route),
    ),
  );
}
