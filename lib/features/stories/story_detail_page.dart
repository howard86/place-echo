import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/backend.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import '../../core/widgets.dart';
import '../../theme.dart';
import '../auth/sign_in_page.dart';

/// Height of the full-bleed hero photo (spec §4 頁 02).
const double _heroHeight = 470;

/// Height of the transparent → surface gradient sitting at the hero's foot.
const double _heroFadeHeight = 260;

/// Top spacing when a story has no photo at all: no empty hero, the title
/// simply starts here (spec §5.1).
/// Spec §5.1: with no hero photo the title starts 96px down. That 96 is
/// measured from the top of the *content*, but the body is drawn behind a
/// transparent AppBar (extendBodyBehindAppBar), which on a notched phone
/// occupies more than 96 on its own — so the status-bar inset and the bar
/// itself have to be added, or the era line lands underneath them.
const double _noHeroTopPadding = 96;

const double _gutter = 20;

/// How far a story has to be dragged past its end to turn to the next one.
const double _pageTurnOverscroll = 72;

/// Public story view: only what `Backend.getPublicStory` returns is ever
/// shown here — no exact coordinates, no moderation notes (spec §05).
///
/// [siblingIds] is the caller's result set (the wall or map query the reader
/// came from); the page turns through it with a vertical `PageView`, exactly
/// as spec §4 頁 02「下一篇」 asks. Leave it empty — as a deep link or the
/// moderation queue does — and the page is a single, non-paging story.
class StoryDetailPage extends StatefulWidget {
  const StoryDetailPage({
    super.key,
    required this.storyId,
    this.siblingIds = const <String>[],
    this.initialIndex = 0,
    this.loadMore,
  });

  final String storyId;

  /// Ordered story ids to page through. Empty = no paging.
  final List<String> siblingIds;

  /// Index of [storyId] inside [siblingIds].
  final int initialIndex;

  /// Fetches the NEXT page of ids (not the accumulated list). Returning an
  /// empty list — or throwing — ends the paging. Null = no further pages.
  final Future<List<String>> Function()? loadMore;

  @override
  State<StoryDetailPage> createState() => _StoryDetailPageState();
}

class _StoryDetailPageState extends State<StoryDetailPage> {
  /// One `getPublicStory` future per id, created on demand. The AppBar and the
  /// page body share the entry so a story is fetched once, not twice.
  final Map<String, Future<PublicStory>> _futures = {};

  late final List<String> _ids = widget.siblingIds.isEmpty
      ? <String>[widget.storyId]
      : List<String>.of(widget.siblingIds);

  late int _index = widget.siblingIds.isEmpty
      ? 0
      : widget.initialIndex.clamp(0, _ids.length - 1);

  late final PageController _pager = PageController(initialPage: _index);

  bool _loadingMore = false;
  bool _exhausted = false;
  double _overscroll = 0;

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  String get _currentId => _ids[_index];

  Future<PublicStory> _futureFor(String id) =>
      _futures[id] ??= AppState.read(context).backend.getPublicStory(id);

  void _reload(String id) {
    setState(() => _futures.remove(id));
  }

  /// Always false without siblings: a deep-linked story has nothing to page to.
  bool get _hasNext =>
      widget.siblingIds.isNotEmpty &&
      (_index < _ids.length - 1 || (widget.loadMore != null && !_exhausted));

  Future<void> _maybeLoadMore() async {
    final loadMore = widget.loadMore;
    if (loadMore == null || _loadingMore || _exhausted) return;
    if (_index < _ids.length - 2) return;
    _loadingMore = true;
    try {
      final ids = await loadMore();
      final fresh = ids.where((id) => !_ids.contains(id)).toList();
      if (!mounted) return;
      if (fresh.isEmpty) {
        _exhausted = true;
      } else {
        setState(() => _ids.addAll(fresh));
      }
    } on Object {
      // Paging further is a nicety; a failure just ends the run rather than
      // interrupting the story the reader is already looking at.
      _exhausted = true;
    } finally {
      _loadingMore = false;
    }
  }

  void _goToPage(int target) {
    if (target < 0 || target >= _ids.length || target == _index) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pager.jumpToPage(target);
    } else {
      _pager.animateToPage(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOut,
      );
    }
  }

  /// Each story is itself a `ListView`, and a nested scrollable wins the
  /// gesture arena outright — so the vertical `PageView` would never see a
  /// drag. Bridge it: dragging past either end of a story turns the page.
  bool _onScroll(ScrollNotification notification) {
    // depth 1 == the story's own list, bubbling through the PageView.
    if (notification.depth != 1) return false;
    if (notification is ScrollStartNotification ||
        notification is ScrollEndNotification) {
      _overscroll = 0;
    } else if (notification is OverscrollNotification &&
        notification.dragDetails != null) {
      _overscroll += notification.overscroll;
      if (_overscroll > _pageTurnOverscroll) {
        _overscroll = 0;
        _goToPage(_index + 1);
      } else if (_overscroll < -_pageTurnOverscroll) {
        _overscroll = 0;
        _goToPage(_index - 1);
      }
    }
    return false;
  }

  Future<void> _toggleBookmark(String storyId) async {
    if (!await ensureSignedIn(context) || !mounted) return;
    final appState = AppState.read(context);
    final adding = !appState.bookmarkedStoryIds.contains(storyId);
    await runAction(
      context,
      () => appState.toggleBookmark(storyId),
      successMessage: adding ? '已加入收藏。' : '已移除收藏。',
    );
  }

  Future<void> _report(PublicStory story) async {
    if (!await ensureSignedIn(context) || !mounted) return;
    final result = await showDialog<(ReportReason, String)>(
      context: context,
      builder: (context) => const _ReportDialog(),
    );
    if (result == null || !mounted) return;
    final backend = AppState.read(context).backend;
    await runAction(
      context,
      () => backend.reportStory(story.storyId, result.$1, result.$2),
      successMessage: '已送出檢舉，管理員會盡快處理。',
    );
  }

  Future<void> _block(PublicStory story) async {
    if (!await ensureSignedIn(context) || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('封鎖此投稿者'),
        content: const Text('封鎖後，對方的故事不會再出現在你的地圖與列表中。確定要封鎖嗎？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('封鎖'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final appState = AppState.read(context);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await appState.backend.blockUser(story.authorId);
      await appState.refresh();
      if (!mounted) return;
      navigator.pop();
      messenger.showSnackBar(
        const SnackBar(content: Text('已封鎖，對方的故事不會再出現在你的地圖與列表中。')),
      );
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(messageFor(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppState.of(context);
    final bookmarked = state.bookmarkedStoryIds.contains(_currentId);
    final showNext = _hasNext;

    Widget page(String id) => _StoryView(
      key: ValueKey(id),
      backend: state.backend,
      future: _futureFor(id),
      onRetry: () => _reload(id),
      showNextHint: showNext,
      onNext: () => _goToPage(_index + 1),
    );

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        actions: [
          IconButton(
            tooltip: '收藏',
            onPressed: () => _toggleBookmark(_currentId),
            icon: Icon(
              bookmarked ? Icons.bookmark : Icons.bookmark_border,
              color: bookmarked
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.onSurface,
            ),
          ),
          FutureBuilder<PublicStory>(
            future: _futureFor(_currentId),
            builder: (context, snapshot) {
              final story = snapshot.data;
              if (story == null) return const SizedBox.shrink();
              final isAuthor = state.session?.userId == story.authorId;
              if (isAuthor) return const SizedBox.shrink();
              return PopupMenuButton<String>(
                onSelected: (value) {
                  if (value == 'report') _report(story);
                  if (value == 'block') _block(story);
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'report', child: Text('檢舉這篇故事')),
                  PopupMenuItem(value: 'block', child: Text('封鎖此投稿者')),
                ],
              );
            },
          ),
        ],
      ),
      body: widget.siblingIds.isEmpty
          ? page(_ids.first)
          : NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: PageView.builder(
                controller: _pager,
                scrollDirection: Axis.vertical,
                // Never pre-build a neighbour: only the story on screen may
                // render its title (integration test asserts findsOneWidget).
                allowImplicitScrolling: false,
                itemCount: _ids.length,
                onPageChanged: (index) {
                  setState(() => _index = index);
                  _maybeLoadMore();
                },
                itemBuilder: (context, index) => page(_ids[index]),
              ),
            ),
    );
  }
}

/// One story, as its own scroll view. Owns no fetching — the future is handed
/// down so the AppBar above and this body agree on the same request.
class _StoryView extends StatelessWidget {
  const _StoryView({
    super.key,
    required this.backend,
    required this.future,
    required this.onRetry,
    required this.showNextHint,
    required this.onNext,
  });

  final Backend backend;
  final Future<PublicStory> future;
  final VoidCallback onRetry;
  final bool showNextHint;
  final VoidCallback onNext;

  void _openGallery(BuildContext context, List<String> paths, int index) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _FullScreenGallery(
          backend: backend,
          paths: paths,
          initialIndex: index,
        ),
        fullscreenDialog: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AsyncView<PublicStory>(
      future: future,
      onRetry: onRetry,
      builder: (context, story) {
        final revision = story.revision;
        final images = story.imagePaths;
        final hasHero = images.isNotEmpty;
        final width = MediaQuery.sizeOf(context).width;
        return ListView(
          padding: EdgeInsets.only(
            bottom: 40 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            if (hasHero)
              _Hero(
                backend: backend,
                storagePath: images.first,
                width: width,
                onTap: () => _openGallery(context, images, 0),
                child: _headerText(story),
              )
            else ...[
              SizedBox(
                height: _noHeroTopPadding +
                    MediaQuery.paddingOf(context).top +
                    kToolbarHeight,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: _gutter),
                child: _headerText(story),
              ),
            ],
            const SizedBox(height: 24),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: _gutter),
              child: Text(revision.body, style: WallText.readBody),
            ),
            if (images.length > 1) ...[
              const SizedBox(height: 24),
              SizedBox(
                height: 74,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: _gutter),
                  itemCount: images.length - 1,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) => GestureDetector(
                    onTap: () => _openGallery(context, images, index + 1),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: StoredImage(
                        backend: backend,
                        storagePath: images[index + 1],
                        width: 74,
                        height: 74,
                        cacheWidth: 74,
                      ),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 24),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: _gutter),
              child: Text(
                '${story.authorName} · '
                '${precisionLabel(revision.locationPrecision)}',
                style: WallText.secondary,
              ),
            ),
            if (showNextHint) ...[
              const SizedBox(height: 32),
              Center(
                child: TextButton(
                  onPressed: onNext,
                  child: const Text('↑ 下一篇'),
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _headerText(PublicStory story) {
    final revision = story.revision;
    final meta = <String>[
      if (revision.eraText.isNotEmpty) revision.eraText,
      if (revision.locationName.isNotEmpty) revision.locationName,
      'NO.${_shortNumber(story.storyId)}',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        MicroLabel(meta.join(' · ').toUpperCase(), color: wallScheme.primary),
        const SizedBox(height: 10),
        Text(revision.title, style: WallText.storyDisplay),
      ],
    );
  }
}

/// Last few characters of the story id, as the wireframe's 「NO.014」.
String _shortNumber(String storyId) {
  final trimmed = storyId.replaceAll('-', '');
  final tail = trimmed.length <= 4 ? trimmed : trimmed.substring(trimmed.length - 4);
  return tail.toUpperCase();
}

/// First photo, full-bleed, with the spec's transparent → `#17140F` fade and
/// the title block sitting on top of it.
class _Hero extends StatelessWidget {
  const _Hero({
    required this.backend,
    required this.storagePath,
    required this.width,
    required this.onTap,
    required this.child,
  });

  final Backend backend;
  final String storagePath;
  final double width;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _heroHeight,
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onTap: onTap,
            child: StoredImage(
              backend: backend,
              storagePath: storagePath,
              width: width,
              height: _heroHeight,
              cacheWidth: width.round(),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: _heroFadeHeight,
            child: const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x0017140F), Color(0xFF17140F)],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: _gutter,
            right: _gutter,
            bottom: 24,
            child: child,
          ),
        ],
      ),
    );
  }
}

class _ReportDialog extends StatefulWidget {
  const _ReportDialog();

  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  ReportReason _reason = ReportReason.spam;
  final _detailController = TextEditingController();

  @override
  void dispose() {
    _detailController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('檢舉這篇故事'),
      content: SingleChildScrollView(
        child: RadioGroup<ReportReason>(
          groupValue: _reason,
          onChanged: (value) => setState(() => _reason = value!),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final reason in ReportReason.values)
                RadioListTile<ReportReason>(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(reportReasonLabel(reason)),
                  value: reason,
                ),
              const SizedBox(height: 8),
              TextField(
                controller: _detailController,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: '補充說明（選填）',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, (_reason, _detailController.text.trim())),
          child: const Text('送出檢舉'),
        ),
      ],
    );
  }
}

class _FullScreenGallery extends StatefulWidget {
  const _FullScreenGallery({
    required this.backend,
    required this.paths,
    required this.initialIndex,
  });

  final Backend backend;
  final List<String> paths;
  final int initialIndex;

  @override
  State<_FullScreenGallery> createState() => _FullScreenGalleryState();
}

class _FullScreenGalleryState extends State<_FullScreenGallery> {
  late final PageController _controller = PageController(
    initialPage: widget.initialIndex,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // ponytail: the #000 ban is about text surfaces. This is a photo
      // lightbox and spec §4 頁 02 blesses the black背景 explicitly.
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: const Color(0xFFF2ECE1),
        iconTheme: const IconThemeData(color: Color(0xFFF2ECE1)),
      ),
      body: PageView.builder(
        controller: _controller,
        itemCount: widget.paths.length,
        itemBuilder: (context, index) => Center(
          child: InteractiveViewer(
            child: StoredImage(
              backend: widget.backend,
              storagePath: widget.paths[index],
              fit: BoxFit.contain,
            ),
          ),
        ),
      ),
    );
  }
}
