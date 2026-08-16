import 'package:flutter/material.dart';

import '../../core/backend.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import '../../core/widgets.dart';
import '../../theme.dart';

/// The two interleaved height sequences from spec §2. Which sequence a tile
/// draws from is decided by its column, the offset by `storyId.hashCode % 4` —
/// so a tile keeps its height across reloads and the wall never re-flows.
const List<double> _columnAHeights = [176, 120, 150, 104];
const List<double> _columnBHeights = [120, 186, 112, 132];

/// Stable height for [item] when packed into [column] (0 = left, 1 = right).
/// 字牌 (no photo) is always 120 (spec §5.1).
double wallTileHeight(WallItem item, int column) {
  if (item.isPlaque) return 120;
  final sequence = column.isEven ? _columnAHeights : _columnBHeights;
  // `%` with a positive divisor is never negative in Dart, so this is safe
  // even for a negative hashCode.
  return sequence[item.storyId.hashCode % 4];
}

/// One brick of the memory wall. The whole tile is the tap target (spec §7
/// 命中區), so no inner element gets its own gesture.
class WallTile extends StatelessWidget {
  const WallTile({
    super.key,
    required this.backend,
    required this.item,
    required this.width,
    required this.height,
    required this.onTap,
  });

  final Backend backend;
  final WallItem item;
  final double width;
  final double height;
  final VoidCallback onTap;

  /// 年代·地點. 年代未填 shows the location alone (spec §5.2).
  String get _meta {
    final era = item.eraText?.trim() ?? '';
    if (era.isEmpty) return item.locationName;
    return '$era · ${item.locationName}';
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: Material(
        color: WallColors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(3),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: item.isPlaque ? _buildPlaque() : _buildPhoto(context),
        ),
      ),
    );
  }

  /// 字牌: no photo, centred 17/26 w700 title, 年代·地點 underneath (spec §5.1).
  Widget _buildPlaque() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: Text(
              item.title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 17,
                height: 26 / 17,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 6),
          MicroLabel(_meta),
        ],
      ),
    );
  }

  Widget _buildPhoto(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        StoredImage(
          backend: backend,
          storagePath: item.thumbnailPath!,
          width: width,
          height: height,
          // Logical width; StoredImage scales it by devicePixelRatio itself.
          cacheWidth: width.round(),
        ),
        // Bottom scrim so the caption stays legible over any photo.
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Color(0xD917140F), Color(0x0017140F)],
              stops: [0, 0.6],
            ),
          ),
        ),
        Positioned(
          left: 12,
          right: 12,
          bottom: 12,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              MicroLabel(_meta, color: wallScheme.primary),
              const SizedBox(height: 4),
              Text(
                item.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: WallText.tileTitle.copyWith(color: wallScheme.onSurface),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
