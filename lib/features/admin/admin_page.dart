import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../theme.dart';
import 'admin_common.dart';
import 'moderation_queue_tab.dart';
import 'reports_tab.dart';
import 'story_management_tab.dart';
import 'users_audit_tab.dart';

/// 管理端 — the minimal moderation console. This same widget tree is also
/// the 最小 Web 管理端 (the app builds for web from the same source), so
/// every tab is a scrollable `ListView` capped to [kAdminMaxWidth] rather
/// than a layout tuned for a phone.
///
/// The shell only mounts this page for admins, but the page defends itself
/// too: the UI is never the security boundary, and every action below still
/// goes through backend calls that re-check the admin role server-side.
class AdminPage extends StatefulWidget {
  const AdminPage({super.key});

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  /// 未處理計數 for the 待審 and 檢舉 tab labels (spec §4 10–12). Null until
  /// the first load, and never blocks the tabs from rendering.
  int? _pendingCount;
  int? _openReportCount;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => refreshCounts());
  }

  Future<void> refreshCounts() async {
    if (!mounted) return;
    final state = AppState.read(context);
    if (!state.isAdmin) return;
    try {
      final pending =
          await state.backend.listModerationQueue(status: ModerationStatus.pending);
      final reports = await state.backend.listReports(status: ReportStatus.open);
      if (!mounted) return;
      setState(() {
        _pendingCount = pending.length;
        _openReportCount = reports.length;
      });
    } on Object {
      // A count is decoration; the tabs below surface their own errors.
    }
  }

  String _label(String text, int? count) =>
      count == null || count == 0 ? text : '$text $count';

  @override
  Widget build(BuildContext context) {
    final state = AppState.of(context);
    if (!state.isAdmin) {
      return Scaffold(
        appBar: AppBar(title: const Text('審核')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text('此頁面僅限管理員使用。',
                textAlign: TextAlign.center, style: WallText.body),
          ),
        ),
      );
    }

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('審核'),
          bottom: TabBar(
            isScrollable: true,
            indicatorColor: wallScheme.primary,
            indicatorWeight: 2,
            dividerColor: WallColors.hairlineList,
            labelColor: wallScheme.onSurface,
            unselectedLabelColor: wallScheme.onSurfaceVariant,
            labelStyle: WallText.label,
            unselectedLabelStyle: WallText.label,
            tabs: [
              Tab(text: _label('待審佇列', _pendingCount)),
              const Tab(text: '故事管理'),
              Tab(text: _label('檢舉', _openReportCount)),
              const Tab(text: '使用者與稽核'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            ModerationQueueTab(onDataChanged: refreshCounts),
            const StoryManagementTab(),
            ReportsTab(onDataChanged: refreshCounts),
            const UsersAuditTab(),
          ],
        ),
      ),
    );
  }
}
