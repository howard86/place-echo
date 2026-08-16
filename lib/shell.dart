import 'package:flutter/material.dart';

import 'core/app_state.dart';
import 'core/ui.dart';
import 'core/widgets.dart';
import 'features/auth/sign_in_page.dart';
import 'features/map/map_page.dart';
import 'features/stories/quick_capture_page.dart';
import 'features/wall/wall_page.dart';

/// The browse layer (spec §3): 記憶牆 and 地圖 kept alive in an `IndexedStack`
/// under a floating [BrowsePill].
///
/// 投稿 is an action, not a tab — it signs the user in, opens a draft and
/// pushes 快速捕捉 on top, leaving the selected page where it was. The account
/// layer (我的投稿 / 收藏 / 政策 / 審核 / …) is pushed from the wall's top-right
/// avatar, so the shell no longer varies with the admin role.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const int _wallIndex = 0;
  static const int _mapIndex = 1;
  static const int _composeIndex = 2;

  int _index = _wallIndex;

  final _wallKey = GlobalKey<WallPageState>();
  final _mapKey = GlobalKey<MapPageState>();

  void _onSelect(int index) {
    if (index == _composeIndex) {
      _compose();
      return;
    }
    setState(() => _index = index);
    // The map is kept alive by the IndexedStack and only queries on camera
    // movement, so coming back to it after moderating or submitting elsewhere
    // needs an explicit re-query.
    if (index == _mapIndex) _mapKey.currentState?.refresh();
  }

  Future<void> _compose() async {
    final signedIn = await ensureSignedIn(context);
    if (!signedIn || !mounted) return;
    final backend = AppState.read(context).backend;
    try {
      final revision = await backend.createDraft();
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => QuickCapturePage(revisionId: revision.id),
      ));
    } on Object catch (e) {
      // 停權中的使用者 lands here: the entry point stays tappable and the
      // backend's own message is what the user sees (spec §5.2).
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(messageFor(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: true,
      body: Stack(
        children: [
          IndexedStack(
            index: _index,
            children: [
              WallPage(key: _wallKey, onCompose: _compose),
              MapPage(key: _mapKey),
            ],
          ),
          // BrowsePill draws its own left/right 20 and bottom 26, so it only
          // needs bottom-aligning here.
          Align(
            alignment: Alignment.bottomCenter,
            child: BrowsePill(
              index: _index,
              onSelect: _onSelect,
              onWallLongPress: () => _wallKey.currentState?.openRandomStory(),
            ),
          ),
        ],
      ),
    );
  }
}
