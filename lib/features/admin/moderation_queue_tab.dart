import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/backend.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import '../../core/widgets.dart';
import '../../theme.dart';
import 'admin_common.dart';

/// 待審佇列 — the queue of story revisions awaiting a moderation decision,
/// with a status filter so an admin can also review already-approved,
/// rejected or draft revisions (admin-only reads; enforced by the backend).
class ModerationQueueTab extends StatefulWidget {
  const ModerationQueueTab({super.key, this.onDataChanged});

  /// Lets [AdminPage] re-read the 未處理 count after a decision lands.
  final VoidCallback? onDataChanged;

  @override
  State<ModerationQueueTab> createState() => _ModerationQueueTabState();
}

class _ModerationQueueTabState extends State<ModerationQueueTab> {
  ModerationStatus _status = ModerationStatus.pending;
  late Future<List<ModerationItem>> _future;

  @override
  void initState() {
    super.initState();
    _future = _fetch();
  }

  Future<List<ModerationItem>> _fetch() {
    final backend = AppState.read(context).backend;
    return backend.listModerationQueue(status: _status);
  }

  void _reload() => setState(() {
    _future = _fetch();
  });

  void _setStatus(ModerationStatus status) {
    if (status == _status) return;
    setState(() {
      _status = status;
      _future = _fetch();
    });
  }

  Future<void> _approve(BuildContext context, ModerationItem item) async {
    final backend = AppState.read(context).backend;
    final reason = await promptForReason(context, title: '核准並填寫備註（選填）', required: false);
    if (reason == null) return;
    if (!context.mounted) return;
    final ok = await runAction(
      context,
      () => backend.approveRevision(item.revision.id, reason),
      successMessage: '已核准。',
    );
    if (ok) {
      _reload();
      widget.onDataChanged?.call();
    }
  }

  Future<void> _reject(BuildContext context, ModerationItem item) async {
    final backend = AppState.read(context).backend;
    final reason = await promptForReason(context, title: '拒絕原因', required: true);
    if (reason == null) return;
    if (!context.mounted) return;
    final ok = await runAction(
      context,
      () => backend.rejectRevision(item.revision.id, reason),
      successMessage: '已拒絕。',
    );
    if (ok) {
      _reload();
      widget.onDataChanged?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final backend = AppState.of(context).backend;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: AdminWidthBound(
            child: Align(
              alignment: Alignment.centerLeft,
              child: SegmentedButton<ModerationStatus>(
                style: kAdminSegmentStyle,
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: ModerationStatus.pending, label: Text('待審')),
                  ButtonSegment(value: ModerationStatus.approved, label: Text('已核准')),
                  ButtonSegment(value: ModerationStatus.rejected, label: Text('已拒絕')),
                  ButtonSegment(value: ModerationStatus.draft, label: Text('草稿')),
                ],
                selected: {_status},
                onSelectionChanged: (s) => _setStatus(s.first),
              ),
            ),
          ),
        ),
        Expanded(
          child: AsyncView<List<ModerationItem>>(
            future: _future,
            onRetry: _reload,
            emptyMessage: '此分類目前沒有項目。',
            isEmpty: (data) => data.isEmpty,
            builder: (context, items) => ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              itemCount: items.length,
              itemBuilder: (context, i) => AdminWidthBound(
                child: _QueueCard(
                  item: items[i],
                  backend: backend,
                  onApprove: () => _approve(context, items[i]),
                  onReject: () => _reject(context, items[i]),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _QueueCard extends StatelessWidget {
  const _QueueCard({
    required this.item,
    required this.backend,
    required this.onApprove,
    required this.onReject,
  });

  final ModerationItem item;
  final Backend backend;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final rev = item.revision;
    final handled = rev.moderationStatus != ModerationStatus.pending;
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
                  child: MicroLabel(
                    'REV #${shortId(rev.id)}　${formatDateTime(rev.createdAt)}',
                  ),
                ),
                StatusBadge(moderationStatusLabel(rev.moderationStatus)),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              rev.title.isEmpty ? '(未命名)' : rev.title,
              style: WallText.cardTitle,
            ),
            const SizedBox(height: 4),
            Text(
              '年代：${rev.eraText.isEmpty ? '未填寫' : rev.eraText}　'
              '地點：${rev.locationName.isEmpty ? '未填寫' : rev.locationName}',
              style: WallText.secondary,
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(Icons.person_outline,
                    size: 16, color: Theme.of(context).colorScheme.onSurfaceVariant),
                const SizedBox(width: 4),
                Text(item.authorName, style: WallText.secondary),
                if (item.authorSuspended) ...[
                  const SizedBox(width: 8),
                  const StatusBadge('作者已停權'),
                ],
              ],
            ),
            if (item.isUpdateToPublished) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: WallColors.pendingContainer,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline,
                        size: 16, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '已發布故事的新版本｜舊版本在核准前仍為公開',
                        style: TextStyle(
                          fontSize: 12,
                          height: 18 / 12,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            // 內文引用塊 (spec §4 10–12).
            Panel(
              nested: true,
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: double.infinity,
                child: Text(
                  rev.body.isEmpty ? '(內文為空)' : rev.body,
                  style: WallText.body,
                ),
              ),
            ),
            if (item.imagePaths.isNotEmpty) ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 80,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: item.imagePaths.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, i) => ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: StoredImage(
                      backend: backend,
                      storagePath: item.imagePaths[i],
                      width: 80,
                      height: 80,
                      cacheWidth: 240,
                    ),
                  ),
                ),
              ),
            ],
            if (!handled) ...[
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
                      side: BorderSide(color: Theme.of(context).colorScheme.error),
                    ),
                    onPressed: onReject,
                    child: const Text('拒絕'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(96, 44)),
                    onPressed: onApprove,
                    child: const Text('核准'),
                  ),
                ],
              ),
            ] else if (rev.moderationNote != null && rev.moderationNote!.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('處理備註：${rev.moderationNote}', style: WallText.secondary),
            ],
          ],
        ),
      ),
    );
    // 已處理項目降階但不隱藏 (spec §4 10–12).
    return handled ? Opacity(opacity: 0.55, child: card) : card;
  }
}
