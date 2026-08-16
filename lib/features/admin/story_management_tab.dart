import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import '../../core/widgets.dart';
import '../../theme.dart';
import 'admin_common.dart';

String _lifecycleLabel(LifecycleStatus s) => switch (s) {
      LifecycleStatus.active => '上架中',
      LifecycleStatus.suspended => '已下架',
      LifecycleStatus.deleted => '已刪除',
    };

/// 故事管理 — story-level lifecycle actions (下架／恢復／刪除).
///
/// There is no "list all stories" backend call, so this tab derives the
/// distinct set of stories by fetching the moderation queue across every
/// [ModerationStatus] and de-duplicating by story id (every story has at
/// least one revision, so this covers the full set).
class StoryManagementTab extends StatefulWidget {
  const StoryManagementTab({super.key});

  @override
  State<StoryManagementTab> createState() => _StoryManagementTabState();
}

class _StoryManagementTabState extends State<StoryManagementTab> {
  late Future<List<ModerationItem>> _future;

  @override
  void initState() {
    super.initState();
    _future = _fetch();
  }

  Future<List<ModerationItem>> _fetch() async {
    final backend = AppState.read(context).backend;
    final results = await Future.wait(
      ModerationStatus.values.map((s) => backend.listModerationQueue(status: s)),
    );
    final byStory = <String, ModerationItem>{};
    for (final list in results) {
      for (final item in list) {
        final existing = byStory[item.story.id];
        if (existing == null || item.revision.createdAt.isAfter(existing.revision.createdAt)) {
          byStory[item.story.id] = item;
        }
      }
    }
    final rows = byStory.values.toList()
      ..sort((a, b) => b.story.createdAt.compareTo(a.story.createdAt));
    return rows;
  }

  void _reload() => setState(() {
    _future = _fetch();
  });

  Future<void> _suspend(BuildContext context, ModerationItem item) async {
    final backend = AppState.read(context).backend;
    final reason = await promptForReason(context, title: '下架原因', required: true);
    if (reason == null) return;
    if (!context.mounted) return;
    final ok = await runAction(
      context,
      () => backend.suspendStory(item.story.id, reason),
      successMessage: '已下架。',
    );
    if (ok) _reload();
  }

  Future<void> _restore(BuildContext context, ModerationItem item) async {
    final backend = AppState.read(context).backend;
    final reason = await promptForReason(context, title: '恢復備註（選填）', required: false);
    if (reason == null) return;
    if (!context.mounted) return;
    final ok = await runAction(
      context,
      () => backend.restoreStory(item.story.id, reason),
      successMessage: '已恢復。',
    );
    if (ok) _reload();
  }

  Future<void> _delete(BuildContext context, ModerationItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('刪除故事？'),
        content: Text(
          '確定要刪除「${item.revision.title.isEmpty ? '(未命名)' : item.revision.title}」嗎？'
          '此動作無法復原。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('刪除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (!context.mounted) return;
    final backend = AppState.read(context).backend;
    final reason = await promptForReason(context, title: '刪除原因', required: true);
    if (reason == null) return;
    if (!context.mounted) return;
    final ok = await runAction(
      context,
      () => backend.softDeleteStory(item.story.id, reason),
      successMessage: '已刪除。',
    );
    if (ok) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return AsyncView<List<ModerationItem>>(
      future: _future,
      onRetry: _reload,
      emptyMessage: '目前沒有任何故事。',
      isEmpty: (data) => data.isEmpty,
      builder: (context, items) => ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        itemCount: items.length,
        itemBuilder: (context, i) => AdminWidthBound(
          child: _StoryRow(
            item: items[i],
            onSuspend: () => _suspend(context, items[i]),
            onRestore: () => _restore(context, items[i]),
            onDelete: () => _delete(context, items[i]),
          ),
        ),
      ),
    );
  }
}

class _StoryRow extends StatelessWidget {
  const _StoryRow({
    required this.item,
    required this.onSuspend,
    required this.onRestore,
    required this.onDelete,
  });

  final ModerationItem item;
  final VoidCallback onSuspend;
  final VoidCallback onRestore;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final story = item.story;
    final deleted = story.lifecycleStatus == LifecycleStatus.deleted;
    final card = Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    item.revision.title.isEmpty ? '(未命名)' : item.revision.title,
                    style: WallText.tileTitle,
                  ),
                ),
                const SizedBox(width: 8),
                StatusBadge(_lifecycleLabel(story.lifecycleStatus)),
              ],
            ),
            const SizedBox(height: 4),
            Text('作者：${item.authorName}', style: WallText.secondary),
            if (story.suspendedReason != null && story.suspendedReason!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text('下架原因：${story.suspendedReason}', style: WallText.secondary),
            ],
            if (deleted && story.deletedAt != null) ...[
              const SizedBox(height: 4),
              Text('刪除時間：${formatDateTime(story.deletedAt!)}',
                  style: WallText.secondary),
            ],
            if (!deleted) ...[
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (story.lifecycleStatus == LifecycleStatus.active)
                    OutlinedButton(onPressed: onSuspend, child: const Text('下架'))
                  else
                    OutlinedButton(onPressed: onRestore, child: const Text('恢復')),
                  const SizedBox(width: 8),
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
                    ),
                    onPressed: onDelete,
                    child: const Text('刪除'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
    // 已下架／已刪除的故事降階但不隱藏 (spec §4 10–12).
    return story.lifecycleStatus == LifecycleStatus.active
        ? card
        : Opacity(opacity: 0.55, child: card);
  }
}
