import 'package:flutter/material.dart';

import 'core/app_state.dart';
import 'features/account/account_page.dart';
import 'features/admin/admin_page.dart';
import 'features/map/map_page.dart';
import 'features/stories/my_stories_page.dart';

/// Bottom-nav shell. 地圖 is reachable as a guest; the rest require a session,
/// and 審核 only appears for an admin profile.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final state = AppState.of(context);
    final isAdmin = state.isAdmin;

    final destinations = <NavigationDestination>[
      const NavigationDestination(
          icon: Icon(Icons.map_outlined), selectedIcon: Icon(Icons.map), label: '地圖'),
      const NavigationDestination(
          icon: Icon(Icons.edit_note_outlined),
          selectedIcon: Icon(Icons.edit_note),
          label: '我的投稿'),
      if (isAdmin)
        const NavigationDestination(
            icon: Icon(Icons.gavel_outlined),
            selectedIcon: Icon(Icons.gavel),
            label: '審核'),
      const NavigationDestination(
          icon: Icon(Icons.person_outline),
          selectedIcon: Icon(Icons.person),
          label: '帳號'),
    ];

    final pages = <Widget>[
      const MapPage(),
      const MyStoriesPage(),
      if (isAdmin) const AdminPage(),
      const AccountPage(),
    ];

    final index = _index.clamp(0, pages.length - 1);

    return Scaffold(
      body: IndexedStack(index: index, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        destinations: destinations,
        onDestinationSelected: (i) => setState(() => _index = i),
      ),
    );
  }
}
