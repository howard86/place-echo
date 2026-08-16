import 'package:flutter/material.dart';

import '../../theme.dart';

/// Shared layout/formatting helpers for the admin console tabs.
///
/// This same widget tree is the 最小 Web 管理端 (the app builds for web from
/// the same source), so every tab caps its content width instead of
/// stretching cards edge-to-edge on a desktop browser.
const double kAdminMaxWidth = 900;

/// Centers content and caps its width so wide (web) layouts stay usable.
class AdminWidthBound extends StatelessWidget {
  const AdminWidthBound({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kAdminMaxWidth),
          child: child,
        ),
      );
}

/// The 狀態篩選 `SegmentedButton` look shared by 待審佇列 and 檢舉: selected
/// segment on primary, the rest a hairline outline, every segment ≥44 tall.
final ButtonStyle kAdminSegmentStyle = ButtonStyle(
  backgroundColor: WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.selected)
        ? wallScheme.primary
        : Colors.transparent,
  ),
  foregroundColor: WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.selected)
        ? wallScheme.onPrimary
        : WallColors.chipUnselected,
  ),
  side: const WidgetStatePropertyAll(
    BorderSide(color: WallColors.hairlinePanel),
  ),
  minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
  textStyle: const WidgetStatePropertyAll(WallText.label),
);

/// Ledger form for [AuditRow]'s fixed 78px time column (spec §2). The full
/// date is ~96px at 10px mono and wraps every row, which destroys the column
/// alignment the ledger layout exists for. The year is dropped, not the time:
/// an audit log is read by "when today", and the full stamp stays in
/// [formatDateTime] for everywhere else.
String formatAuditTime(DateTime dt) {
  final local = dt.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

String formatDateTime(DateTime dt) {
  final local = dt.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

/// A short, readable stand-in for an id in UI copy (full ids are opaque
/// UUIDs and not worth showing in full).
String shortId(String id) => id.length <= 8 ? id : id.substring(0, 8);
