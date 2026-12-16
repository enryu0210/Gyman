part of 'member_home_screen.dart';

/// 수업 시각은 크게, 남은 횟수는 한 번만 표시한다.
class _TodayHeroSection extends StatelessWidget {
  const _TodayHeroSection({required this.focus, required this.summary});

  final MemberHomeFocus focus;
  final MemberHomeSummary summary;

  @override
  Widget build(BuildContext context) {
    // 잔여 횟수는 히어로의 부제로도 한 번 보여 준다 — 순서상 아래로 내려간 정보라
    // "몇 회 남았더라"를 확인하려고 스크롤하지 않게.
    final remainingLabel = summary.hasContract
        ? '잔여 ${summary.totalRemaining}회'
        : '등록된 PT 계약이 없습니다.';
    return switch (focus.kind) {
      MemberFocusKind.inProgress ||
      MemberFocusKind.todayUpcoming ||
      MemberFocusKind.future => _SessionCard(
        focus: focus,
        remainingLabel: remainingLabel,
      ),
      MemberFocusKind.awaitingApproval => _PlainHeroCard(
        icon: Icons.hourglass_empty,
        overline: '승인 대기',
        headline: focus.at == null
            ? '예약 신청을 확인 중이에요'
            : '${formatKoreanDateHeader(focus.at!)} ${formatHm(focus.at!)}',
        message: '트레이너가 확인하면 예약이 확정돼요.',
        actionLabel: '신청 내역 보기',
        onAction: (context) => context.push('/member/booking'),
        caption: remainingLabel,
      ),
      MemberFocusKind.todayDone => _PlainHeroCard(
        icon: Icons.check_circle_outline,
        overline: '오늘 수업 완료',
        headline: '오늘 운동을 마쳤어요',
        message: _upNextMessage(focus),
        caption: remainingLabel,
        actionLabel: '수업 기록 보기',
        // 기록 상세는 목록 화면의 시트라 딥링크가 없다 → 기록 탭 루트로 이동
        // (탭 루트는 go, 드릴인은 push — shipped.md §3.8).
        onAction: (context) => context.go('/member/records'),
      ),
      MemberFocusKind.todayFinished => _PlainHeroCard(
        icon: Icons.check_circle_outline,
        overline: '오늘 수업 종료',
        headline: '오늘 운동을 마쳤어요',
        message:
            '트레이너가 기록을 정리하면 기록 탭에서 볼 수 있어요.'
            '${_upNextSuffix(focus)}',
        caption: remainingLabel,
      ),
      MemberFocusKind.none => _PlainHeroCard(
        icon: Icons.event_busy_outlined,
        overline: '예정된 수업 없음',
        headline: '다음 수업을 잡아 볼까요?',
        message: '예약을 신청하면 트레이너가 확인 후 확정해 드려요.',
        caption: remainingLabel,
        actionLabel: '예약 신청',
        // 예약이 없을 때는 이게 이 화면의 대표 행동 → 유일한 볼트 강조.
        onAction: (context) => context.push('/member/booking'),
        emphasizeAction: true,
      ),
    };
  }

  /// 오늘 수업이 끝난 뒤 붙이는 "다음은 언제" 한 줄.
  static String _upNextMessage(MemberHomeFocus focus) {
    final next = focus.upNextAt;
    if (next == null) return '다음 예약이 잡히면 여기에서 알려드릴게요.';
    return '다음 수업은 ${formatKoreanDateHeader(next)} ${formatHm(next)}예요.';
  }

  /// 기록 대기 문구 뒤에 덧붙이는 다음 수업 안내(없으면 빈 문자열).
  static String _upNextSuffix(MemberHomeFocus focus) {
    final next = focus.upNextAt;
    if (next == null) return '';
    return '\n다음 수업은 ${formatKoreanDateHeader(next)} ${formatHm(next)}예요.';
  }
}

class _SessionCard extends ConsumerWidget {
  const _SessionCard({required this.focus, required this.remainingLabel});
  final MemberHomeFocus focus;
  final String remainingLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final at = focus.at!;
    final live = focus.kind == MemberFocusKind.inProgress;
    final future = focus.kind == MemberFocusKind.future;
    return Card(
      child: InkWell(
        onTap: () => context.push('/member/booking'),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      future
                          ? '다음 수업 · ${formatKoreanDateHeader(at)}'
                          : '오늘 수업',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppTheme.volt,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      child: Text(
                        live ? '진행 중' : '확정',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: AppTheme.ink,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                children: [
                  Text(
                    '${formatHm(at)} PT',
                    style: theme.textTheme.displaySmall
                        ?.merge(AppTheme.figures)
                        .copyWith(
                          letterSpacing: -1,
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                  if (!live)
                    Text(
                      untilLabel(at, now: ref.watch(nowProvider)),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                '${formatBookingEnd(at)} 종료',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 10),
              const Divider(),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      remainingLabel,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  Text('예약 내역', style: theme.textTheme.labelMedium),
                  const Icon(Icons.chevron_right, size: 18),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 차분한 카드 히어로 — 알리기만 하면 되는 상황(완료·대기·다음 수업·예약 없음).
class _PlainHeroCard extends StatelessWidget {
  const _PlainHeroCard({
    required this.icon,
    required this.overline,
    required this.headline,
    this.message,
    this.caption,
    this.actionLabel,
    this.onAction,
    this.emphasizeAction = false,
  });

  final IconData icon;
  final String overline;
  final String headline;
  final String? message;
  final String? caption;
  final String? actionLabel;

  /// `BuildContext` 를 받는 이유 — 라우팅에 필요.
  final void Function(BuildContext context)? onAction;

  /// true 면 볼트 채우기 버튼(화면 유일 강조), false 면 테두리 버튼.
  final bool emphasizeAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: colors.onSurfaceVariant),
                const SizedBox(width: 6),
                Text(
                  overline,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              headline,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            if (message != null) ...[
              const SizedBox(height: 6),
              Text(
                message!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
            if (caption != null) ...[
              const SizedBox(height: 6),
              Text(
                caption!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: emphasizeAction
                    ? FilledButton(
                        onPressed: () => onAction!(context),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.volt,
                          foregroundColor: AppTheme.onVolt,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: Text(actionLabel!),
                      )
                    : OutlinedButton(
                        onPressed: () => onAction!(context),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: Text(actionLabel!),
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// =====================================================================
// ② 트레이너 메시지·안내
// =====================================================================
