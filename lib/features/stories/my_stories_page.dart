import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/backend.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import '../auth/sign_in_page.dart';
import 'compose_page.dart';

/// 我的投稿: every story the signed-in user has authored, across every
/// moderation state (spec §04 我的投稿).
class MyStoriesPage extends StatefulWidget {
  const MyStoriesPage({super.key});

  @override
  State<MyStoriesPage> createState() => _MyStoriesPageState();
}

class _MyStoriesPageState extends State<MyStoriesPage> {
  Future<List<MyStoryEntry>>? _future;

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

  Future<void> _openCompose(String revisionId) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ComposePage(revisionId: revisionId)),
    );
    if (!mounted) return;
    _reload();
  }

  Future<void> _createDraft() async {
    final backend = AppState.read(context).backend;
    try {
      final rev = await backend.createDraft();
      if (!mounted) return;
      await _openCompose(rev.id);
    } on Object catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(messageFor(e))));
    }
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
      await _openCompose(rev.id);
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
        appBar: AppBar(title: const Text('我的投稿')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('登入後即可查看與管理你的投稿。', textAlign: TextAlign.center),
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
      appBar: AppBar(title: const Text('我的投稿')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createDraft,
        icon: const Icon(Icons.add),
        label: const Text('新增故事'),
      ),
      body: AsyncView<List<MyStoryEntry>>(
        future: _future,
        emptyMessage: '還沒有投稿，點右下角「新增故事」開始寫下第一篇吧。',
        isEmpty: (data) => data.isEmpty,
        onRetry: _reload,
        builder: (context, data) {
          final groups = <String, List<MyStoryEntry>>{};
          for (final entry in data) {
            groups.putIfAbsent(entry.statusLabel, () => []).add(entry);
          }
          return RefreshIndicator(
            onRefresh: () async {
              _reload();
              await _future;
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
              children: [
                for (final group in groups.entries) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
                    child: Text(
                      group.key,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  for (final entry in group.value)
                    _StoryCard(
                      entry: entry,
                      backend: state.backend,
                      onEdit: () => _openCompose(entry.latestRevision.id),
                      onDelete: () => _deleteDraft(entry.latestRevision),
                      onModify: () => _modify(entry),
                    ),
                ],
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
  });

  final MyStoryEntry entry;
  final Backend backend;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onModify;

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

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: entry.imagePaths.isNotEmpty
                      ? StoredImage(
                          backend: backend,
                          storagePath: entry.imagePaths.first,
                          width: 64,
                          height: 64,
                        )
                      : Container(
                          width: 64,
                          height: 64,
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest,
                          child: const Icon(Icons.photo_outlined),
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        entry.statusLabel,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                      if (metaParts.isNotEmpty)
                        Text(
                          metaParts.join(' · '),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (showModerationNote) ...[
              const SizedBox(height: 8),
              Text(
                '審核備註：${revision.moderationNote}',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (canEdit || canModify) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  if (canEdit) ...[
                    OutlinedButton(onPressed: onEdit, child: const Text('編輯')),
                    TextButton(onPressed: onDelete, child: const Text('刪除草稿')),
                  ],
                  if (canModify)
                    OutlinedButton(
                      onPressed: onModify,
                      child: const Text('修改'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
