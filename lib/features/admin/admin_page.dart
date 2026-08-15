import 'package:flutter/material.dart';

import '../../core/app_state.dart';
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
class AdminPage extends StatelessWidget {
  const AdminPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppState.of(context);
    if (!state.isAdmin) {
      return Scaffold(
        appBar: AppBar(title: const Text('審核')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text('此頁面僅限管理員使用。', textAlign: TextAlign.center),
          ),
        ),
      );
    }

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('審核'),
          bottom: const TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: '待審佇列'),
              Tab(text: '故事管理'),
              Tab(text: '檢舉'),
              Tab(text: '使用者與稽核'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            ModerationQueueTab(),
            StoryManagementTab(),
            ReportsTab(),
            UsersAuditTab(),
          ],
        ),
      ),
    );
  }
}
