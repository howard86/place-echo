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

enum _Tab { map, myStories, admin, account }

class _AppShellState extends State<AppShell> {
  // Tracked by identity, not position: the 審核 tab appears and disappears with
  // the admin role, and an index would silently point at a different tab when
  // signing in or out.
  _Tab _tab = _Tab.map;

  final _mapKey = GlobalKey<MapPageState>();

  @override
  Widget build(BuildContext context) {
    final isAdmin = AppState.of(context).isAdmin;

    final tabs = <_Tab>[
      _Tab.map,
      _Tab.myStories,
      if (isAdmin) _Tab.admin,
      _Tab.account,
    ];

    // Losing the admin role while on 審核 falls back to the map.
    final selected = tabs.contains(_tab) ? _tab : _Tab.map;

    return Scaffold(
      body: IndexedStack(
        index: tabs.indexOf(selected),
        children: [for (final tab in tabs) _pageFor(tab)],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tabs.indexOf(selected),
        destinations: [for (final tab in tabs) _destinationFor(tab)],
        onDestinationSelected: (i) {
          setState(() => _tab = tabs[i]);
          // The map is kept alive by the IndexedStack and only queries on
          // camera movement, so coming back to it after moderating or
          // submitting elsewhere needs an explicit re-query.
          if (tabs[i] == _Tab.map) _mapKey.currentState?.refresh();
        },
      ),
    );
  }

  Widget _pageFor(_Tab tab) => switch (tab) {
        _Tab.map => MapPage(key: _mapKey),
        _Tab.myStories => const MyStoriesPage(),
        _Tab.admin => const AdminPage(),
        _Tab.account => const AccountPage(),
      };

  NavigationDestination _destinationFor(_Tab tab) => switch (tab) {
        _Tab.map => const NavigationDestination(
            icon: Icon(Icons.map_outlined),
            selectedIcon: Icon(Icons.map),
            label: '地圖'),
        _Tab.myStories => const NavigationDestination(
            icon: Icon(Icons.edit_note_outlined),
            selectedIcon: Icon(Icons.edit_note),
            label: '我的投稿'),
        _Tab.admin => const NavigationDestination(
            icon: Icon(Icons.gavel_outlined),
            selectedIcon: Icon(Icons.gavel),
            label: '審核'),
        _Tab.account => const NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: '帳號'),
      };
}
