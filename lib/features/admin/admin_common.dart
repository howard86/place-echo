import 'package:flutter/material.dart';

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

String formatDateTime(DateTime dt) {
  final local = dt.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

/// A short, readable stand-in for an id in UI copy (full ids are opaque
/// UUIDs and not worth showing in full).
String shortId(String id) => id.length <= 8 ? id : id.substring(0, 8);
