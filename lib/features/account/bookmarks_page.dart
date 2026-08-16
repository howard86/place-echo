import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/backend.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import '../../core/widgets.dart';
import '../../theme.dart';
import '../stories/story_detail_page.dart';

/// 收藏 (spec §6.1) — the caller's own bookmarks, newest first.
///
/// Bookmarks of suspended or deleted stories stay in the table but the backend
/// omits them, so there is nothing to filter here.
class BookmarksPage extends StatefulWidget {
  const BookmarksPage({super.key});

  @override
  State<BookmarksPage> createState() => _BookmarksPageState();
}

class _BookmarksPageState extends State<BookmarksPage> {
  Future<List<PublicStory>>? _future;

  void _reload() {
    final backend = AppState.read(context).backend;
    setState(() {
      _future = backend.listBookmarks();
    });
  }

  Future<void> _open(List<PublicStory> stories, int index) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StoryDetailPage(
          storyId: stories[index].storyId,
          siblingIds: [for (final s in stories) s.storyId],
          initialIndex: index,
        ),
      ),
    );
    if (!mounted) return;
    // 收藏 can be removed from the story page itself, so the list is stale on
    // the way back.
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppState.of(context);
    _future ??= state.backend.listBookmarks();

    return Scaffold(
      appBar: AppBar(title: const MicroLabel('BOOKMARKS')),
      body: AsyncView<List<PublicStory>>(
        future: _future,
        emptyMessage: '還沒有收藏任何故事。',
        isEmpty: (data) => data.isEmpty,
        onRetry: _reload,
        builder: (context, data) => RefreshIndicator(
          onRefresh: () async {
            _reload();
            await _future;
          },
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
            itemCount: data.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, i) => _BookmarkRow(
              story: data[i],
              backend: state.backend,
              onTap: () => _open(data, i),
            ),
          ),
        ),
      ),
    );
  }
}

class _BookmarkRow extends StatelessWidget {
  const _BookmarkRow({
    required this.story,
    required this.backend,
    required this.onTap,
  });

  final PublicStory story;
  final Backend backend;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final revision = story.revision;
    final title = revision.title.isEmpty ? '未命名故事' : revision.title;
    final metaParts = [
      if (revision.eraText.isNotEmpty) revision.eraText,
      if (revision.locationName.isNotEmpty) revision.locationName,
    ];

    return Panel(
      padding: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: story.imagePaths.isNotEmpty
                    ? StoredImage(
                        backend: backend,
                        storagePath: story.imagePaths.first,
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
                    Text(title, style: WallText.tileTitle),
                    if (metaParts.isNotEmpty)
                      Text(metaParts.join(' · '), style: WallText.secondary),
                    Text(story.authorName, style: WallText.secondary),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
