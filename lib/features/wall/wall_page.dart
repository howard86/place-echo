import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/backend.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import '../../core/widgets.dart';
import '../../theme.dart';
import '../account/account_page.dart';
import '../stories/story_detail_page.dart';
import 'wall_tile.dart';

/// 記憶牆 (spec §4 page 01): a two-column staggered wall of published stories,
/// newest first, filterable by decade from the right-edge [EraScrubber].
///
/// The page is guest-readable end to end; only 投稿 and the account layer need
/// a session (spec §5.2). Blocked authors are filtered server-side by
/// `listWall`, never here — filtering client-side would leave holes in the wall.
class WallPage extends StatefulWidget {
  const WallPage({super.key, this.onCompose});

  /// 投稿. Owned by `AppShell` (compose is an action, not a tab) and handed
  /// down so the empty state can offer the same entry point as the pill.
  final VoidCallback? onCompose;

  @override
  State<WallPage> createState() => WallPageState();
}

class WallPageState extends State<WallPage> {
  /// ponytail: nothing in the data model carries a city; every seeded story is
  /// Taipei. Swap this const when a city ever lands on `WallItem`.
  static const String _city = '臺北';

  /// BrowsePill is 56 high with a 26 bottom inset and floats over this page.
  static const double _pillReserve = 56 + 26;

  /// The scrubber's own footprint (44 rail + 8 right margin). The scroll view
  /// insets by this much instead of sliding under the rail, so no tile ever
  /// loses part of its tap target to it.
  static const double _scrubberReserve = EraScrubber.entryExtent + 8;

  static const double _gutter = 20;
  static const double _gap = 6;

  final _scrollController = ScrollController();

  int? _decade;
  List<WallItem> _items = const [];
  String? _cursor;
  bool _hasMore = false;
  bool _loadingMore = false;

  /// Latched from page 1 (spec §5.1 via UI_PLAN §0.9): recomputing per appended
  /// page would flip the layout mid-scroll.
  bool _singleColumn = false;

  /// Decade stops for the rail, derived from the first unfiltered page and then
  /// latched. ponytail: the backend enumerates no decades, so this only ever
  /// sees the newest 30 stories — good enough for a rail that must not scroll.
  List<int?> _railDecades = const [null];
  bool _railLatched = false;

  Future<List<WallItem>>? _future;

  Backend get _backend => AppState.read(context).backend;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Not initState (AppState.read needs the element wired up) and not a
    // post-frame callback: that leaves _future null for one whole build, and
    // FutureBuilder reports a null future as ConnectionState.none rather than
    // waiting — so frame 1 of a cold launch painted the error state.
    _future ??= _loadFirstPage();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  /// The decade currently on screen — 隨機翻閱 stays inside it.
  int? get decade => _decade;

  Future<List<WallItem>> _loadFirstPage() async {
    final page = await _backend.listWall(decade: _decade);
    _items = page;
    _cursor = page.isEmpty ? null : page.last.cursor;
    _hasMore = page.length >= Limits.wallPageSize;
    _singleColumn = page.isNotEmpty &&
        page.where((i) => !i.isPlaque).length / page.length < 0.3;
    if (!_railLatched && _decade == null) {
      _railDecades = _deriveDecades(page);
      _railLatched = true;
    }
    return page;
  }

  /// Distinct decades present in the data, oldest first, with 全部 pinned first.
  /// Derived from what came back rather than a fixed 1850–2020 range: the rail
  /// does not scroll, so a hardcoded range would run off the screen.
  List<int?> _deriveDecades(List<WallItem> page) {
    final years = <int>{
      for (final item in page)
        if (item.eraStartYear != null) (item.eraStartYear! ~/ 10) * 10,
    }.toList()
      ..sort();
    return [null, ...years];
  }

  void _reload() {
    setState(() {
      _items = const [];
      _cursor = null;
      _hasMore = false;
      _future = _loadFirstPage();
    });
  }

  Future<void> _refresh() async {
    final page = await _loadFirstPage();
    if (!mounted) return;
    setState(() {
      _future = Future.value(page);
    });
  }

  void _selectDecade(int? decade) {
    if (decade == _decade) return;
    setState(() => _decade = decade);
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    _reload();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.extentAfter < 300) _loadMore();
  }

  Future<List<String>> _loadMore() async {
    if (_loadingMore || !_hasMore || _cursor == null) return const [];
    _loadingMore = true;
    try {
      final page = await _backend.listWall(decade: _decade, cursor: _cursor);
      if (!mounted) return const [];
      setState(() {
        _items = [..._items, ...page];
        _cursor = page.isEmpty ? _cursor : page.last.cursor;
        _hasMore = page.length >= Limits.wallPageSize;
      });
      return [for (final item in page) item.storyId];
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(messageFor(e))));
      }
      return const [];
    } finally {
      _loadingMore = false;
    }
  }

  void _openStory(int index) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StoryDetailPage(
          storyId: _items[index].storyId,
          siblingIds: [for (final item in _items) item.storyId],
          initialIndex: index,
          loadMore: _hasMore ? _loadMore : null,
        ),
      ),
    );
  }

  /// 隨機翻閱 — the pill's 記憶牆 long-press and the empty state both land here.
  Future<void> openRandomStory() async {
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final story = await _backend.randomStory(decade: _decade);
      if (!mounted) return;
      if (story == null) {
        messenger.showSnackBar(const SnackBar(content: Text('這個年代還沒有記憶')));
        return;
      }
      navigator.push(
        MaterialPageRoute(
          builder: (_) => StoryDetailPage(storyId: story.storyId),
        ),
      );
    } on Object catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(messageFor(e))));
    }
  }

  void _openAccount() {
    // Pushed unconditionally, not through `ensureSignedIn`: AccountHubPage has
    // its own guest state, and the policy pages must stay readable without an
    // account (spec §07).
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const AccountHubPage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      extendBody: true,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildTopBar(context),
            Expanded(
              child: Stack(
                children: [
                  RefreshIndicator(
                    onRefresh: _refresh,
                    color: wallScheme.primary,
                    backgroundColor: WallColors.surfaceContainer,
                    child: AsyncView<List<WallItem>>(
                      future: _future,
                      onRetry: _reload,
                      loading: _buildSkeletons(bottomInset),
                      builder: (context, _) => _items.isEmpty
                          ? _buildEmpty(bottomInset)
                          : _buildWall(bottomInset),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    bottom: _pillReserve + bottomInset,
                    right: 0,
                    child: LayoutBuilder(
                      builder: (context, constraints) => Center(
                        child: EraScrubber(
                          decades: _fitRail(constraints.maxHeight),
                          selected: _decade,
                          onChanged: _selectDecade,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The rail must never scroll, so drop the oldest stops if they can't fit.
  /// 全部 and the current selection always survive.
  List<int?> _fitRail(double available) {
    final capacity = (available / EraScrubber.entryExtent).floor();
    if (capacity >= _railDecades.length || capacity < 2) return _railDecades;
    // Reserve a slot for 全部, and another for the current selection when it
    // would otherwise be dropped — without that second reservation the result
    // is capacity + 1 long and overflows the fixed-height rail.
    final selectionNeedsSlot = _decade != null &&
        !_railDecades
            .sublist(_railDecades.length - (capacity - 1))
            .contains(_decade);
    final room = capacity - (selectionNeedsSlot ? 2 : 1);
    final kept = _railDecades.sublist(_railDecades.length - room);
    return [
      null,
      if (selectionNeedsSlot) _decade,
      ...kept.where((d) => d != null),
    ];
  }

  Widget _buildTopBar(BuildContext context) {
    final title = StringBuffer('MEMORY WALL · $_city');
    if (_decade != null) title.write(' · ${_decade}s');
    final profile = AppState.of(context).profile;
    final initial = profile?.displayName.trim() ?? '';

    return Padding(
      padding: const EdgeInsets.only(left: _gutter, right: 8, top: 8),
      child: Row(
        children: [
          Expanded(child: MicroLabel(title.toString())),
          // The tooltip is also how integration_test/app_test.dart reaches the
          // account layer — keep the message in step with that finder.
          Tooltip(
            message: '我的',
            child: InkWell(
              onTap: _openAccount,
              customBorder: const CircleBorder(),
              child: SizedBox(
                width: 44,
                height: 44,
                child: Center(
                  child: Container(
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: WallColors.surfaceContainerHigh,
                      shape: BoxShape.circle,
                    ),
                    child: initial.isEmpty
                        ? Icon(
                            Icons.person_outline,
                            size: 18,
                            color: wallScheme.onSurfaceVariant,
                          )
                        : Text(
                            initial.characters.first,
                            style: WallText.label.copyWith(
                              color: wallScheme.onSurface,
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSkeletons(double bottomInset) {
    const heights = [176.0, 120.0, 150.0, 104.0, 120.0, 186.0, 112.0, 132.0];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = _tileWidth(constraints.maxWidth);
        return ListView(
          padding: EdgeInsets.only(
            left: _gutter,
            right: _scrubberReserve,
            top: 8,
            bottom: _pillReserve + bottomInset + 16,
          ),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var column = 0; column < 2; column++) ...[
                  if (column == 1) const SizedBox(width: _gap),
                  Expanded(
                    child: Column(
                      children: [
                        for (var i = column; i < heights.length; i += 2) ...[
                          SizedBox(
                            width: width,
                            child: WallSkeleton(height: heights[i]),
                          ),
                          const SizedBox(height: _gap),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ],
        );
      },
    );
  }

  /// Spec §01: 「這個年代還沒有記憶」 plus a way out of the filter and a way in
  /// to writing one. Must stay scrollable so pull-to-refresh still works.
  Widget _buildEmpty(double bottomInset) {
    return ListView(
      padding: EdgeInsets.only(
        left: _gutter,
        right: _gutter,
        top: 64,
        bottom: _pillReserve + bottomInset + 16,
      ),
      children: [
        Column(
          children: [
            const MicroLabel('MEMORY WALL'),
            const SizedBox(height: 12),
            Text(
              _decade == null ? '還沒有任何記憶' : '這個年代還沒有記憶',
              textAlign: TextAlign.center,
              style: WallText.sectionTitle,
            ),
            const SizedBox(height: 24),
            if (_decade != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240),
                child: FilledButton(
                  onPressed: () => _selectDecade(null),
                  child: const Text('看全部年代'),
                ),
              ),
            const SizedBox(height: 8),
            TextButton(onPressed: openRandomStory, child: const Text('隨機翻閱')),
            if (widget.onCompose != null)
              TextButton(
                onPressed: widget.onCompose,
                child: const Text('投一則'),
              ),
          ],
        ),
      ],
    );
  }

  double _tileWidth(double maxWidth) =>
      (maxWidth - _gutter - _scrubberReserve - _gap) / 2;

  Widget _buildWall(double bottomInset) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final padding = EdgeInsets.only(
          left: _gutter,
          right: _scrubberReserve,
          top: 8,
          bottom: _pillReserve + bottomInset + 16,
        );

        if (_singleColumn) {
          final width = constraints.maxWidth - _gutter - _scrubberReserve;
          return ListView.separated(
            controller: _scrollController,
            padding: padding,
            itemCount: _items.length,
            separatorBuilder: (_, _) => const SizedBox(height: _gap),
            itemBuilder: (context, i) => WallTile(
              backend: _backend,
              item: _items[i],
              width: width,
              height: wallTileHeight(_items[i], 0),
              onTap: () => _openStory(i),
            ),
          );
        }

        final width = _tileWidth(constraints.maxWidth);
        // Shortest-column-first packing. Deterministic over a stable prefix, so
        // appending a page never moves a tile that is already on screen.
        // ponytail: spec §5.1's 「連續兩塊字牌不相鄰」 is deliberately dropped —
        // it cannot coexist with stable ordering plus cursor paging, and
        // stability is the stronger guarantee (ADDENDUM R8).
        final columns = <List<Widget>>[[], []];
        final extents = <double>[0, 0];
        for (var i = 0; i < _items.length; i++) {
          final column = extents[0] <= extents[1] ? 0 : 1;
          final height = wallTileHeight(_items[i], column);
          final index = i;
          columns[column].add(
            Padding(
              padding: const EdgeInsets.only(bottom: _gap),
              child: WallTile(
                backend: _backend,
                item: _items[index],
                width: width,
                height: height,
                onTap: () => _openStory(index),
              ),
            ),
          );
          extents[column] += height + _gap;
        }

        // ponytail: one ListView child means sliver laziness never applies —
        // every loaded tile is built at once. Bounded by the 500-row hard cap
        // (Limits.maxMapFeatures). Split into two SliverLists keyed by column
        // if wall sessions routinely page that deep.
        return ListView(
          controller: _scrollController,
          padding: padding,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Column(children: columns[0])),
                const SizedBox(width: _gap),
                Expanded(child: Column(children: columns[1])),
              ],
            ),
          ],
        );
      },
    );
  }
}
