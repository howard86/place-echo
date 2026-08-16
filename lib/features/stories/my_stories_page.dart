import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/backend.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import '../../core/widgets.dart';
import '../../theme.dart';
import '../auth/sign_in_page.dart';
import 'quick_capture_page.dart';
import 'story_detail_page.dart';
import 'submit_review_page.dart';

/// The four filter chips of 我的投稿 (spec §08). `MyStoryEntry.statusLabel` has
/// eight values; these four buckets are how they fold onto the chips.
enum StoryFilter { all, draft, pending, published }

String storyFilterLabel(StoryFilter filter) => switch (filter) {
      StoryFilter.all => '全部',
      StoryFilter.draft => '草稿',
      StoryFilter.pending => '待審',
      StoryFilter.published => '已發布',
    };

/// Maps the eight 繁中 status labels onto the four chips.
///
/// 已發布（新版待審） deliberately matches **both** 待審 and 已發布: the story is
/// published *and* has something in review. 已拒絕／已下架／已刪除 are reachable
/// only under 全部.
bool matchesStatusFilter(StoryFilter filter, MyStoryEntry entry) {
  final label = entry.statusLabel;
  return switch (filter) {
    StoryFilter.all => true,
    StoryFilter.draft => label == '草稿',
    StoryFilter.pending => label == '待審' || label == '已發布（新版待審）',
    StoryFilter.published => label.startsWith('已發布'),
  };
}

/// 我的投稿: every story the signed-in user has authored, across every
/// moderation state (spec §4 頁 08).
class MyStoriesPage extends StatefulWidget {
  const MyStoriesPage({super.key});

  @override
  State<MyStoriesPage> createState() => _MyStoriesPageState();
}

class _MyStoriesPageState extends State<MyStoriesPage> {
  Future<List<MyStoryEntry>>? _future;
  StoryFilter _filter = StoryFilter.all;

  void _reload() {
    final backend = AppState.read(context).backend;
    setState(() {
      _future = backend.listMyStories();
    });
  }

  Future<void> _signIn() async {
    final ok = await ensureSignedIn(context);
    if (!ok || !mounted) return;
    await AppState.read(context).refresh();
    if (!mounted) return;
    _reload();
  }

  /// 繼續寫 — an editable draft goes back to the one-field capture screen.
  Future<void> _openQuickCapture(String revisionId) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => QuickCapturePage(revisionId: revisionId)),
    );
    if (!mounted) return;
    _reload();
  }

  /// 修改 — an edit of a published story already has a title, body and
  /// location, so it opens the pre-submit form rather than 快速捕捉.
  Future<void> _openSubmitReview(String revisionId) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SubmitReviewPage(revisionId: revisionId)),
    );
    if (!mounted) return;
    _reload();
  }

  Future<void> _openOnWall(String storyId) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => StoryDetailPage(storyId: storyId)),
    );
    if (!mounted) return;
    _reload();
  }

  Future<void> _deleteDraft(StoryRevision revision) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('刪除草稿'),
        content: const Text('確定要刪除這篇草稿嗎？此動作無法復原。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('刪除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final backend = AppState.read(context).backend;
    final ok = await runAction(
      context,
      () => backend.deleteDraft(revision.id),
      successMessage: '草稿已刪除。',
    );
    if (ok && mounted) _reload();
  }

  Future<void> _modify(MyStoryEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('修改故事'),
        content: const Text('修改會建立新版本並重新送審；在新版本審核期間，舊版本仍會維持公開。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('繼續'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final backend = AppState.read(context).backend;
    try {
      final rev = await backend.createRevisionForStory(entry.story.id);
      if (!mounted) return;
      await _openSubmitReview(rev.id);
    } on Object catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(messageFor(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppState.of(context);

    if (!state.isSignedIn) {
      return Scaffold(
        appBar: AppBar(title: const MicroLabel('MY SUBMISSIONS')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '登入後即可查看與管理你的投稿。',
                  textAlign: TextAlign.center,
                  style: WallText.body,
                ),
                const SizedBox(height: 16),
                FilledButton(onPressed: _signIn, child: const Text('登入')),
              ],
            ),
          ),
        ),
      );
    }

    _future ??= state.backend.listMyStories();

    return Scaffold(
      appBar: AppBar(
        title: FutureBuilder<List<MyStoryEntry>>(
          future: _future,
          builder: (context, snapshot) {
            final n = snapshot.data?.length;
            return MicroLabel(
              n == null ? 'MY SUBMISSIONS' : 'MY SUBMISSIONS · $n',
            );
          },
        ),
      ),
      body: AsyncView<List<MyStoryEntry>>(
        future: _future,
        emptyMessage: '還沒有投稿，從下方「投稿」開始寫下第一篇吧。',
        isEmpty: (data) => data.isEmpty,
        onRetry: _reload,
        builder: (context, data) {
          final shown =
              data.where((e) => matchesStatusFilter(_filter, e)).toList();
          return RefreshIndicator(
            onRefresh: () async {
              _reload();
              await _future;
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final filter in StoryFilter.values) ...[
                        WallFilterChip(
                          label: storyFilterLabel(filter),
                          selected: filter == _filter,
                          onTap: () => setState(() => _filter = filter),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                if (shown.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 48),
                    child: EmptyState(message: '這個篩選底下還沒有投稿。'),
                  )
                else
                  for (final entry in shown)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _StoryCard(
                        entry: entry,
                        backend: state.backend,
                        onEdit: () => _openQuickCapture(entry.latestRevision.id),
                        onDelete: () => _deleteDraft(entry.latestRevision),
                        onModify: () => _modify(entry),
                        onOpenOnWall: () => _openOnWall(entry.story.id),
                      ),
                    ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StoryCard extends StatelessWidget {
  const _StoryCard({
    required this.entry,
    required this.backend,
    required this.onEdit,
    required this.onDelete,
    required this.onModify,
    required this.onOpenOnWall,
  });

  final MyStoryEntry entry;
  final Backend backend;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onModify;
  final VoidCallback onOpenOnWall;

  @override
  Widget build(BuildContext context) {
    final revision = entry.latestRevision;
    final title = revision.title.isEmpty ? '未命名草稿' : revision.title;
    final metaParts = [
      if (revision.eraText.isNotEmpty) revision.eraText,
      if (revision.locationName.isNotEmpty) revision.locationName,
    ];
    final canEdit = revision.isEditable;
    final isPending = revision.moderationStatus == ModerationStatus.pending;
    final canModify =
        !canEdit &&
        !isPending &&
        entry.story.lifecycleStatus == LifecycleStatus.active &&
        entry.story.pendingRevisionId == null;
    final showModerationNote =
        revision.moderationStatus == ModerationStatus.rejected &&
        (revision.moderationNote?.isNotEmpty ?? false);
    final canOpenOnWall = entry.publishedRevision != null &&
        entry.story.lifecycleStatus == LifecycleStatus.active;

    return Panel(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: entry.imagePaths.isNotEmpty
                    ? StoredImage(
                        backend: backend,
                        storagePath: entry.imagePaths.first,
                        width: 64,
                        height: 64,
                        cacheWidth: 128,
                      )
                    : Container(
                        width: 64,
                        height: 64,
                        alignment: Alignment.center,
                        color: WallColors.surfaceContainerHigh,
                        child: const MicroLabel('無圖'),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        StatusBadge(entry.statusLabel),
                        const SizedBox(width: 8),
                        Flexible(
                          child: MicroLabel('第 ${revision.revisionNo} 版'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(title, style: WallText.tileTitle),
                    if (metaParts.isNotEmpty)
                      Text(metaParts.join(' · '), style: WallText.secondary),
                    if (isPending)
                      Text('審核期間不可修改', style: WallText.secondary),
                  ],
                ),
              ),
            ],
          ),
          if (showModerationNote) ...[
            const SizedBox(height: 10),
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(
                    color: Theme.of(context).colorScheme.error,
                    width: 2,
                  ),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 2, 0, 2),
                child: Text(
                  '審核備註：${revision.moderationNote}',
                  style: WallText.body.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
            ),
          ],
          if (canEdit || canModify || canOpenOnWall) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                if (canEdit) ...[
                  OutlinedButton(onPressed: onEdit, child: const Text('繼續寫')),
                  TextButton(onPressed: onDelete, child: const Text('刪除草稿')),
                ],
                if (canModify)
                  OutlinedButton(onPressed: onModify, child: const Text('修改')),
                if (canOpenOnWall)
                  TextButton(
                    onPressed: onOpenOnWall,
                    child: const Text('在牆上看'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
