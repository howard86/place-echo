import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/backend.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import '../auth/sign_in_page.dart';

/// Public story view: only what `Backend.getPublicStory` returns is ever
/// shown here — no exact coordinates, no moderation notes (spec §05).
class StoryDetailPage extends StatefulWidget {
  const StoryDetailPage({super.key, required this.storyId});

  final String storyId;

  @override
  State<StoryDetailPage> createState() => _StoryDetailPageState();
}

class _StoryDetailPageState extends State<StoryDetailPage> {
  late Future<PublicStory> _future;

  void _load() {
    final backend = AppState.read(context).backend;
    _future = backend.getPublicStory(widget.storyId);
  }

  @override
  void initState() {
    super.initState();
    _load();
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('故事'),
        actions: [
          FutureBuilder<PublicStory>(
            future: _future,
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
      body: AsyncView<PublicStory>(
        future: _future,
        onRetry: () => setState(_load),
        builder: (context, story) {
          final revision = story.revision;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                revision.title,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  if (revision.eraText.isNotEmpty)
                    _MetaChip(icon: Icons.schedule, label: revision.eraText),
                  if (revision.locationName.isNotEmpty)
                    _MetaChip(
                      icon: Icons.place_outlined,
                      label: revision.locationName,
                    ),
                  _MetaChip(
                    icon: Icons.person_outline,
                    label: story.authorName,
                  ),
                ],
              ),
              if (story.imagePaths.isNotEmpty) ...[
                const SizedBox(height: 16),
                SizedBox(
                  height: 180,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: story.imagePaths.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) => ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: GestureDetector(
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => _FullScreenGallery(
                              backend: state.backend,
                              paths: story.imagePaths,
                              initialIndex: index,
                            ),
                            fullscreenDialog: true,
                          ),
                        ),
                        child: StoredImage(
                          backend: state.backend,
                          storagePath: story.imagePaths[index],
                          width: 180,
                          height: 180,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Text(revision.body, style: Theme.of(context).textTheme.bodyLarge),
            ],
          );
        },
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: Theme.of(context).colorScheme.outline),
        const SizedBox(width: 4),
        Text(label, style: Theme.of(context).textTheme.bodyMedium),
      ],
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
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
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
