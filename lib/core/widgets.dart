import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../theme.dart';

/// The shared visual vocabulary of the memory wall (spec §2). Every feature
/// imports these instead of restating the palette, so a token change lands in
/// one place.

/// bg surfaceContainer, radius 6, 1px hairline, padding 16.
/// `nested: true` -> bg surfaceContainerHigh, radius 4 (巢狀區塊).
class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.nested = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool nested;

  @override
  Widget build(BuildContext context) {
    // A real Card, not a decorated Container: spec §2 names Card as the
    // implementation, and the integration suite finds panels by
    // `find.ancestor(matching: find.byType(Card))`.
    return Card(
      color: nested
          ? WallColors.surfaceContainerHigh
          : WallColors.surfaceContainer,
      // Explicit, not inherited: under a bare MaterialApp (as in other
      // agents' widget tests) Card's own default margin would reappear.
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(nested ? 4 : 6),
        side: const BorderSide(color: WallColors.hairlinePanel),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// h22 r3 pad 8, 11px w500. The colour is chosen from the 繁中 label itself so
/// callers can hand over `MyStoryEntry.statusLabel` / `moderationStatusLabel()`
/// verbatim. Unknown labels fall back to the neutral 草稿 style.
class StatusBadge extends StatelessWidget {
  const StatusBadge(this.label, {super.key});

  final String label;

  static const _neutral = (bg: WallColors.surfaceContainerHigh, fg: WallColors.chipUnselected);
  static const _pending = (bg: WallColors.pendingContainer, fg: Color(0xFFE0A458));
  static const _ok = (bg: WallColors.okContainer, fg: WallColors.okText);
  static const _bad = (bg: Color(0xFF4A2420), fg: Color(0xFFFF8A80));

  static const Map<String, ({Color bg, Color fg})> _styles = {
    // MyStoryEntry.statusLabel
    '草稿': _neutral,
    '待審': _pending,
    '已發布（新版待審）': _pending,
    '已發布': _ok,
    '已發布（新版遭拒）': _bad,
    '已拒絕': _bad,
    '已下架': _bad,
    '已刪除': _bad,
    // moderationStatusLabel()
    '已核准': _ok,
    // story lifecycle (_lifecycleLabel)
    '上架中': _ok,
    // user lifecycle
    '已停權': _bad,
  };

  @override
  Widget build(BuildContext context) {
    final style = _styles[label] ?? _neutral;
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: style.bg,
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: style.fg),
      ),
    );
  }
}

/// 10px mono micro label (spec §1.2 microLabel). Latin text should already be
/// uppercased by the caller.
class MicroLabel extends StatelessWidget {
  const MicroLabel(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: WallText.microLabel.copyWith(color: color ?? WallColors.microGrey),
    );
  }
}

/// h34 r17 pad 14. Selected: primary bg / onPrimary text. Unselected: 1px
/// outline / chipUnselected. No M3 check icon. The 34px visual sits inside a
/// 44px hit box (spec §7 命中區).
class WallFilterChip extends StatelessWidget {
  const WallFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected ? wallScheme.primary : Colors.transparent,
                borderRadius: BorderRadius.circular(17),
                border: selected
                    ? null
                    : Border.all(color: wallScheme.outline),
              ),
              child: Text(
                label,
                style: WallText.label.copyWith(
                  color: selected ? wallScheme.onPrimary : WallColors.chipUnselected,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Frosted 3-segment browse bar. `index`: 0 記憶牆, 1 地圖, 2 投稿.
/// Height 56 with a 26px bottom inset; callers put it in a `Stack`
/// (bottom-aligned), not in `bottomNavigationBar`.
class BrowsePill extends StatelessWidget {
  const BrowsePill({
    super.key,
    required this.index,
    required this.onSelect,
    this.onWallLongPress,
  });

  final int index;
  final ValueChanged<int> onSelect;

  /// 長按「記憶牆」＝隨機翻閱一篇 (spec §01).
  final VoidCallback? onWallLongPress;

  static const _segments =
      <({String label, String tooltip, IconData active, IconData inactive})>[
    (label: '記憶牆', tooltip: '記憶牆', active: Icons.grid_view, inactive: Icons.grid_view_outlined),
    (label: '地圖', tooltip: '地圖', active: Icons.map, inactive: Icons.map_outlined),
    // The tooltip is the長按/hover copy AND the handle the integration suite
    // taps compose by (`find.byTooltip('新增故事')`), so it is not '投稿'.
    (label: '投稿', tooltip: '新增故事', active: Icons.edit, inactive: Icons.edit_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    final bar = Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        // canvaskit pays a real cost for a live blur, so the web build takes
        // an opaque panel instead (spec §2 BrowsePill).
        color: kIsWeb ? WallColors.surfaceContainer : const Color(0x1AF2ECE1),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: const Color(0x24F2ECE1)),
      ),
      child: Row(
        children: [
          for (var i = 0; i < _segments.length; i++)
            Expanded(
              child: _BrowseSegment(
                segment: _segments[i],
                selected: i == index,
                onTap: () => onSelect(i),
                onLongPress: i == 0 ? onWallLongPress : null,
              ),
            ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(left: 20, right: 20, bottom: 26),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: kIsWeb
            ? bar
            : BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                child: bar,
              ),
      ),
    );
  }
}

class _BrowseSegment extends StatelessWidget {
  const _BrowseSegment({
    required this.segment,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
  });

  final ({String label, String tooltip, IconData active, IconData inactive}) segment;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: segment.label,
      child: Tooltip(
        message: segment.tooltip,
        child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(20),
        // The whole 48-high segment is the hit box; the amber pill inside is
        // only 40 (spec §2 BrowsePill).
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 44),
          child: Center(
            child: Container(
              height: 40,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: selected ? wallScheme.primary : Colors.transparent,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    selected ? segment.active : segment.inactive,
                    size: 20,
                    color: selected
                        ? wallScheme.onPrimary
                        : wallScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      segment.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: WallText.label.copyWith(
                        fontSize: 13,
                        color: selected
                            ? wallScheme.onPrimary
                            : wallScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        ),
      ),
    );
  }
}

/// Right-edge decade rail. `decades` is e.g. `[null, 1950, 1960, …]`;
/// `null` = 全部. Tap or drag vertically to pick one.
class EraScrubber extends StatelessWidget {
  const EraScrubber({
    super.key,
    required this.decades,
    required this.selected,
    required this.onChanged,
  });

  final List<int?> decades;
  final int? selected;
  final ValueChanged<int?> onChanged;

  /// 44px per entry so every stop clears the hit-target floor; the spec's 14px
  /// item spacing lives inside that box as padding.
  static const double entryExtent = 44;

  static String labelFor(int? decade) =>
      decade == null ? '全部' : (decade % 100).toString().padLeft(2, '0');

  void _selectAt(double dy) {
    if (decades.isEmpty) return;
    final i = (dy ~/ entryExtent).clamp(0, decades.length - 1);
    if (decades[i] != selected) onChanged(decades[i]);
  }

  @override
  Widget build(BuildContext context) {
    // Listener rather than GestureDetector: dragging the rail must not have to
    // win an arena against the wall's scroll view behind it.
    return Listener(
      onPointerDown: (e) => _selectAt(e.localPosition.dy),
      onPointerMove: (e) => _selectAt(e.localPosition.dy),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final decade in decades)
              SizedBox(
                height: entryExtent,
                width: entryExtent,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                    decoration: BoxDecoration(
                      color: decade == selected
                          ? wallScheme.primary
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Text(
                      labelFor(decade),
                      style: WallText.mono.copyWith(
                        fontSize: 11,
                        color: decade == selected
                            ? wallScheme.onPrimary
                            : WallColors.microGrey,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Shimmering tile placeholder (spec §2 States 載入). Inert when
/// `MediaQuery.disableAnimations` is true.
class WallSkeleton extends StatefulWidget {
  const WallSkeleton({super.key, this.height = 150});

  final double height;

  @override
  State<WallSkeleton> createState() => _WallSkeletonState();
}

class _WallSkeletonState extends State<WallSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
      _controller.value = 0;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final box = DecoratedBox(
      decoration: BoxDecoration(
        color: WallColors.surfaceContainer,
        borderRadius: BorderRadius.circular(3),
      ),
      child: SizedBox(height: widget.height, width: double.infinity),
    );
    if (MediaQuery.disableAnimationsOf(context)) return box;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) => Opacity(
        opacity: 0.65 + 0.35 * _controller.value,
        child: child,
      ),
      child: box,
    );
  }
}

/// Ledger row for the audit log (spec §2 AuditRow). The time column is a fixed
/// 78px so the mono columns line up down the page. Not tappable.
class AuditRow extends StatelessWidget {
  const AuditRow({
    super.key,
    required this.time,
    required this.action,
    required this.actionColor,
    this.reason,
  });

  final String time;
  final String action;
  final Color actionColor;
  final String? reason;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: WallColors.hairlineList)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 78,
            child: Text(
              time,
              style: WallText.microLabel.copyWith(
                letterSpacing: 0,
                color: WallColors.microGrey,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(action, style: WallText.mono.copyWith(color: actionColor)),
                if (reason != null && reason!.isNotEmpty)
                  Text(
                    reason!,
                    style: const TextStyle(
                      fontSize: 11,
                      height: 18 / 11,
                      color: Color(0xFFA89E91),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
