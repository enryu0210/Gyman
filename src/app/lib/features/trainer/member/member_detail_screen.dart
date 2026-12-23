/// 회원 상세 화면 (Phase 1.2-B).
///
/// 라우트: `/trainer/members/:id`
///
/// **Phase 1.2-B 범위 (지금):**
///   - 회원 기본 정보 (이름/연락처/생년월일/등록일) 표시
///   - 목적/배경/부상이력/체형/생활패턴 표시
///   - 매핑 상태(앱 가입 여부) 표시
///   - 수정 다이얼로그 진입
///   - soft delete (확인 다이얼로그 후)
///
/// **추후 단계에서 채워질 섹션 (placeholder만 둠):**
///   - 현재 계약 / 잔여 횟수  → Phase 1.3
///   - 최근 수업 5건           → Phase 1.4
///   - 트레이너 전용 메모     → Phase 1.10 + AI-C
///   - 변화 추이 그래프       → Phase 2 (S1)
///
/// 와이어프레임 출처: docs/wireframes/04_member_card.md 화면 4.2.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/widgets/async_state_views.dart';
import '../../../domain/models/member.dart';
import '../ai_review/ai_message_card.dart';
import '../contract/contract_section.dart';
import '../member_card/body_measurements_card.dart';
import '../member_card/class_videos_card.dart';
import '../member_card/member_conditions_card.dart';
import '../member_card/member_notes_card.dart';
import '../member_card/self_log_card.dart';
import '../session_log/recent_sessions_section.dart';
import 'edit_member_dialog.dart';
import 'health_permission.dart';
import 'member_providers.dart';

class MemberDetailScreen extends ConsumerWidget {
  const MemberDetailScreen({super.key, required this.memberId});

  /// 라우트 path parameter — `/trainer/members/:id` 의 `:id`.
  final String memberId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final memberAsync = ref.watch(memberByIdProvider(memberId));

    return Scaffold(
      appBar: AppBar(
        title: const Text('회원 상세'),
        actions: [
          // 채팅/메뉴는 회원이 로드된 경우에만 보이게
          memberAsync.maybeWhen(
            data: (member) => member == null
                ? const SizedBox.shrink()
                : IconButton(
                    tooltip: '채팅',
                    icon: const Icon(Icons.chat_bubble_outline),
                    onPressed: () =>
                        context.push('/trainer/members/${member.id}/chat'),
                  ),
            orElse: () => const SizedBox.shrink(),
          ),
          memberAsync.maybeWhen(
            data: (member) => member == null
                ? const SizedBox.shrink()
                : _DetailMenu(member: member),
            orElse: () => const SizedBox.shrink(),
          ),
        ],
      ),
      body: memberAsync.when(
        loading: () => const AppLoadingView(),
        error: (e, _) => AppErrorView(
          message: '회원 정보를 불러오지 못했습니다.',
          detail: e.toString(),
          onRetry: () => ref.invalidate(memberByIdProvider(memberId)),
        ),
        data: (member) {
          if (member == null) {
            return const AppEmptyView(
              icon: Icons.person_off_outlined,
              title: '회원을 찾을 수 없습니다',
              message: '삭제됐거나 접근 권한이 없는 회원일 수 있습니다.',
            );
          }
          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(healthPermissionProvider(memberId));
              ref.invalidate(memberByIdProvider(memberId));
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              children: [
                _HeaderCard(member: member),
                HealthPermissionNotice(member.id),
                const SizedBox(height: 16),
                ContractSection(memberId: member.id),
                const SizedBox(height: 16),
                _ProfileCard(member: member),
                const SizedBox(height: 16),
                // 프로필의 자유 서술(부상이력/체형)과 같은 맥락이라 바로 아래 배치 —
                // 그중 "동작 큐로 연결할 수 있는" 항목만 구조화한 것이 이 카드다.
                MemberConditionsCard(memberId: member.id),
                const SizedBox(height: 16),
                AiMessageCard(memberId: member.id, memberName: member.name),
                const SizedBox(height: 16),
                MemberNotesCard(memberId: member.id, memberName: member.name),
                const SizedBox(height: 16),
                BodyMeasurementsCard(
                    memberId: member.id, memberName: member.name),
                const SizedBox(height: 16),
                ClassVideosCard(memberId: member.id, memberName: member.name),
                const SizedBox(height: 16),
                SelfLogCard(memberId: member.id),
                const SizedBox(height: 16),
                RecentSessionsSection(memberId: member.id),
              ],
            ),
          );
        },
      ),
    );
  }
}

// =====================================================================
// 상단 헤더 카드 — 이름/매핑 상태/연락처/등록일
// =====================================================================

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({required this.member});
  final Member member;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 32,
              backgroundColor: colors.primaryContainer,
              child: Text(
                member.name.isNotEmpty ? member.name.characters.first : '?',
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: colors.onPrimaryContainer,
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(member.name, style: theme.textTheme.titleLarge),
                  const SizedBox(height: 4),
                  // 칩이 둘로 늘어(가입 상태 + AI 동의) 좁은 화면에서 겹칠 수
                  // 있어 Row 대신 Wrap — 폭이 모자라면 다음 줄로 자연 배치.
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (member.isLinkedToAuth)
                        Chip(
                          visualDensity: VisualDensity.compact,
                          // 초록(팔레트 밖·다크 함정) 대신 브랜드 강조색 체크
                          // — 라이트=잉크, 다크=볼트로 자동 대비.
                          avatar: Icon(
                            Icons.check_circle,
                            size: 16,
                            color: colors.primary,
                          ),
                          label: const Text('앱 가입 완료'),
                          labelStyle: const TextStyle(fontSize: 12),
                        )
                      else
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: const Text('앱 미가입'),
                          labelStyle: TextStyle(
                            fontSize: 12,
                            color: colors.onSurfaceVariant,
                          ),
                          backgroundColor: colors.surfaceContainerHighest,
                          side: BorderSide.none,
                        ),
                      // AI 동의 상태 — 상세를 열면 이 회원에게 AI 3종이 켜지는지
                      // 한눈에. 값 변경은 [수정] 다이얼로그의 동의 스위치.
                      _AiConsentChip(granted: member.aiConsent),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if ((member.phone ?? '').isNotEmpty)
                    _IconLine(icon: Icons.phone, text: member.phone!),
                  if (member.birthDate != null)
                    _IconLine(
                      icon: Icons.cake_outlined,
                      text: _formatBirth(member.birthDate!),
                    ),
                  _IconLine(
                    icon: Icons.event_outlined,
                    text: '등록일: ${_formatDate(member.createdAt)}',
                  ),
                  // 앱 미가입 회원: 초대 코드 노출(회원에게 전달용). 연결되면 숨김.
                  if (!member.isLinkedToAuth &&
                      (member.inviteCode ?? '').isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _InviteCodeChip(code: member.inviteCode!),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// "1992-03-14 (만 34세)" 형태로 포맷.
  /// intl 패키지가 의존성에 잡혀 있어 별도 utility 미사용.
  String _formatBirth(DateTime birth) {
    final age = _calculateAge(birth, DateTime.now());
    final ymd = DateFormat('yyyy-MM-dd').format(birth);
    return '$ymd (만 $age세)';
  }

  /// 만 나이 계산. 생일이 지났는지로 1 차감.
  static int _calculateAge(DateTime birth, DateTime today) {
    var age = today.year - birth.year;
    final beforeBirthday = (today.month < birth.month) ||
        (today.month == birth.month && today.day < birth.day);
    if (beforeBirthday) age -= 1;
    return age;
  }

  String _formatDate(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
}

/// 초대 코드 칩 — 탭하면 클립보드 복사. 트레이너가 회원에게 전달용.
class _InviteCodeChip extends StatelessWidget {
  const _InviteCodeChip({required this.code});
  final String code;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () async {
        await Clipboard.setData(ClipboardData(text: code));
        if (!context.mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('초대 코드 복사됨: $code')));
      },
      child: Container(
        decoration: BoxDecoration(
          color: colors.secondaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.vpn_key_outlined,
                size: 14, color: colors.onSecondaryContainer),
            const SizedBox(width: 6),
            Text(
              '초대 코드 $code',
              style: TextStyle(
                color: colors.onSecondaryContainer,
                fontWeight: FontWeight.w600,
                fontFamily: 'monospace',
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.copy, size: 14, color: colors.onSecondaryContainer),
          ],
        ),
      ),
    );
  }
}

/// AI 사용 동의 상태 배지 — 이 회원에게 AI 3종(메시지/메모/재등록 멘트)이
/// 켜지는지 트레이너가 상세에서 바로 보게 한다.
///
/// 동의 여부는 트레이너의 작업 판단(왜 이 회원은 AI가 안 되지)에 직결하므로
/// **동의/미동의 둘 다** 명시한다. 동의(true)는 브랜드 강조색으로, 미동의는
/// 회색으로 — 위 "앱 가입 완료 / 앱 미가입" 칩과 같은 대비 언어.
class _AiConsentChip extends StatelessWidget {
  const _AiConsentChip({required this.granted});
  final bool granted;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (granted) {
      return Chip(
        visualDensity: VisualDensity.compact,
        avatar: Icon(
          Icons.smart_toy_outlined,
          size: 16,
          color: colors.primary,
        ),
        label: const Text('AI 사용 동의'),
        labelStyle: const TextStyle(fontSize: 12),
      );
    }
    return Chip(
      visualDensity: VisualDensity.compact,
      avatar: Icon(
        Icons.smart_toy_outlined,
        size: 16,
        color: colors.onSurfaceVariant,
      ),
      label: const Text('AI 미동의'),
      labelStyle: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
      backgroundColor: colors.surfaceContainerHighest,
      side: BorderSide.none,
    );
  }
}

class _IconLine extends StatelessWidget {
  const _IconLine({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          Icon(icon, size: 16, color: colors.onSurfaceVariant),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

// =====================================================================
// 프로필 카드 — 목적/경험/부상이력/체형/생활패턴 (회원도 볼 수 있는 영역)
// =====================================================================

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({required this.member});
  final Member member;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final fields = <(String, String?)>[
      ('운동 목적', member.goal),
      ('운동 경험', member.experience),
      ('부상 이력', member.injuryHistory),
      ('체형 특징', member.bodyFeatures),
      ('생활 패턴', member.lifestyle),
    ];

    final hasAny = fields.any((f) => (f.$2 ?? '').trim().isNotEmpty);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.flag_outlined, size: 18, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '목적 / 배경',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                Tooltip(
                  message: '회원 본인도 자신의 카드에서 볼 수 있는 정보',
                  child: Icon(
                    Icons.info_outline,
                    size: 16,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (!hasAny)
              Text(
                '입력된 정보가 없습니다. 오른쪽 위 메뉴에서 [수정]으로 채워보세요.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              )
            else
              ...fields
                  .where((f) => (f.$2 ?? '').trim().isNotEmpty)
                  .map((f) => _FieldRow(label: f.$1, value: f.$2!)),
          ],
        ),
      ),
    );
  }
}

class _FieldRow extends StatelessWidget {
  const _FieldRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 80,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

// =====================================================================
// AppBar 메뉴 — 수정 / 삭제
// =====================================================================

class _DetailMenu extends ConsumerWidget {
  const _DetailMenu({required this.member});
  final Member member;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopupMenuButton<_DetailMenuAction>(
      tooltip: '메뉴',
      onSelected: (action) async {
        switch (action) {
          case _DetailMenuAction.edit:
            final updated = await showEditMemberDialog(context, member);
            if (updated == true && context.mounted) {
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  const SnackBar(content: Text('회원 정보가 수정되었습니다.')),
                );
            }
          case _DetailMenuAction.delete:
            final confirmed = await _confirmDelete(context, member.name);
            if (confirmed != true || !context.mounted) return;

            await ref
                .read(editMemberControllerProvider.notifier)
                .softDelete(member.id);

            if (!context.mounted) return;
            final state = ref.read(editMemberControllerProvider);
            if (state.hasError) {
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(
                    content: Text(
                      state.error?.toString() ?? '삭제에 실패했습니다.',
                    ),
                  ),
                );
              return;
            }
            // 성공 — 목록으로 돌아감
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(content: Text('${member.name} 회원이 삭제되었습니다.')),
              );
            context.pop();
        }
      },
      itemBuilder: (context) {
        // 삭제는 위험 동작이라 error 색으로 구분(하드코딩 red 대신 다크 대응 테마색).
        final error = Theme.of(context).colorScheme.error;
        return [
          const PopupMenuItem(
            value: _DetailMenuAction.edit,
            child: ListTile(
              leading: Icon(Icons.edit_outlined),
              title: Text('수정'),
              dense: true,
            ),
          ),
          PopupMenuItem(
            value: _DetailMenuAction.delete,
            child: ListTile(
              leading: Icon(Icons.delete_outline, color: error),
              title: Text('삭제', style: TextStyle(color: error)),
              dense: true,
            ),
          ),
        ];
      },
    );
  }

  /// 확인 다이얼로그 — "정말 삭제" 명시. soft delete임을 안내.
  Future<bool?> _confirmDelete(BuildContext context, String name) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('회원 삭제'),
        content: Text(
          '$name 회원을 삭제하시겠습니까?\n'
          '계약/수업 기록은 보존되지만 목록과 자동 알림에서 즉시 제외됩니다.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
  }
}

enum _DetailMenuAction { edit, delete }


