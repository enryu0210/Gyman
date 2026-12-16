import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../theme/app_theme.dart';

class AppMenuItem {
  const AppMenuItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.badgeCount = 0,
    this.highlight = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final int badgeCount;
  final bool highlight;

  bool get hasBadge => badgeCount > 0;
  String get badgeText => badgeCount > 99 ? '99+' : '$badgeCount';
}

const _padding = 14.0;
const _iconSize = 28.0;
const _chipSize = 44.0;
const _gap = 10.0;
const _badgePadding = 7.0;
TextStyle _badgeStyle(BuildContext context) => Theme.of(
  context,
).textTheme.bodySmall!.copyWith(fontSize: 12, fontWeight: FontWeight.w700);

/// 같은 줄의 아이콘 위치를 맞추기 위해 가장 긴 항목을 기준으로 격자 전체를 전환한다.
enum _Layout { horizontal, card, singleColumn }

class AppMenuGrid extends StatelessWidget {
  const AppMenuGrid({super.key, required this.items, this.spacing = 12});

  final List<AppMenuItem> items;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final style = Theme.of(
      context,
    ).textTheme.bodyLarge!.copyWith(fontWeight: FontWeight.w700);

    return LayoutBuilder(
      builder: (context, constraints) {
        final half = (constraints.maxWidth - spacing) / 2;
        final layout = _chooseLayout(context, half, style);
        // 권한에 따라 AI 검수 하나만 남을 때는 오른쪽에 빈 칸을 두지 않는다.
        final width = layout == _Layout.singleColumn
            ? constraints.maxWidth
            : half;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final item in items)
              SizedBox(
                width: width,
                child: _MenuTile(
                  item: item,
                  labelStyle: style,
                  vertical: layout == _Layout.card,
                ),
              ),
          ],
        );
      },
    );
  }

  _Layout _chooseLayout(BuildContext context, double half, TextStyle style) {
    if (items.length == 1) return _Layout.singleColumn;

    // 기기 폭만 보아서는 글자 확대, 한글 길이, 99+ 배지가 차지할 폭을 알 수 없다.
    double measure(String text, TextStyle textStyle) =>
        TextPainter.computeWidth(
          text: TextSpan(text: text, style: textStyle),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
        ).ceilToDouble();

    final available = half - 2 * _padding;
    var layout = _Layout.horizontal;
    for (final item in items) {
      final label = measure(item.label, style);
      final badgeWidth = item.hasBadge
          ? _gap +
                2 * _badgePadding +
                measure(item.badgeText, _badgeStyle(context))
          : 0.0;
      if (label > available || _chipSize + badgeWidth > available) {
        return _Layout.singleColumn;
      }
      if (_iconSize + _gap + label + badgeWidth > available) {
        layout = _Layout.card;
      }
    }
    return layout;
  }
}

class _MenuTile extends StatelessWidget {
  const _MenuTile({
    required this.item,
    required this.labelStyle,
    required this.vertical,
  });

  final AppMenuItem item;
  final TextStyle labelStyle;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = item.highlight ? AppTheme.onVolt : colors.onSurface;
    return Material(
      color: item.highlight
          ? AppTheme.volt
          : AppTheme.menuTileSurface(theme.brightness),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: item.highlight
            ? BorderSide.none
            : BorderSide(color: AppTheme.menuTileBorder(theme.brightness)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: item.onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 62),
          padding: const EdgeInsets.all(_padding),
          child: _content(foreground),
        ),
      ),
    );
  }

  Widget _content(Color foreground) {
    final icon = PhosphorIcon(item.icon, size: _iconSize, color: foreground);
    final label = Text(
      item.label,
      style: labelStyle.copyWith(color: foreground),
    );
    final badge = item.hasBadge ? _CountBadge(item: item) : null;

    if (!vertical) {
      return Row(
        children: [
          icon,
          const SizedBox(width: _gap),
          // 한 열로 바꿔도 부족할 만큼 큰 글자는 말줄임 없이 다음 줄에 표시한다.
          Expanded(child: label),
          if (badge != null) ...[const SizedBox(width: _gap), badge],
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Container(
              width: _chipSize,
              height: _chipSize,
              decoration: BoxDecoration(
                color: foreground.withValues(
                  alpha: item.highlight ? 0.10 : 0.05,
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: icon,
            ),
            ?badge,
          ],
        ),
        const SizedBox(height: 12),
        label,
      ],
    );
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.item});
  final AppMenuItem item;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: _badgePadding,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        item.badgeText,
        semanticsLabel: '${item.badgeCount}건',
        style: _badgeStyle(context).copyWith(color: colors.onErrorContainer),
      ),
    );
  }
}
