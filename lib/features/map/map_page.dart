import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/app_state.dart';
import '../../core/backend.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import '../../core/widgets.dart';
import '../../theme.dart';
import '../stories/story_detail_page.dart';

const LatLng _defaultCenter = LatLng(25.0400, 121.5300); // Taipei
const double _defaultZoom = 13;
const Duration _queryDebounce = Duration(milliseconds: 350);

/// Guest-browsable explore map (spec §06 地圖).
class MapPage extends StatefulWidget {
  const MapPage({super.key});

  @override
  State<MapPage> createState() => MapPageState();
}

class MapPageState extends State<MapPage> {
  /// Re-runs the viewport query. The map only queries on camera movement, so
  /// returning to the tab after content changed elsewhere (an approval, a new
  /// submission) would otherwise show a stale viewport until the user panned.
  void refresh() => _runQuery();

  final MapController _mapController = MapController();
  Timer? _debounce;

  /// Monotonically increasing id for the in-flight/most-recent map query.
  /// A response is only applied if its captured id still equals this field
  /// at completion time — an older, slower request can never clobber a
  /// newer viewport's result, however the requests race.
  int _queryRequestSeq = 0;

  List<MapFeature> _features = const [];
  bool _loading = false;
  bool _hasQueried = false;
  String? _bannerMessage;

  /// Story behind the bottom preview card, or null when nothing is selected.
  String? _selectedStoryId;

  /// Viewport centre of the most recent query — the reference point the
  /// preview card's 距離 is measured from. Captured at query time so the card
  /// never has to touch [MapController.camera] during a build.
  LatLng _queryCenter = _defaultCenter;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _onMapEvent(MapEvent event) {
    // Taps/long-presses never move the camera; don't churn a requery for them.
    if (event is MapEventTap ||
        event is MapEventSecondaryTap ||
        event is MapEventLongPress) {
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(_queryDebounce, _runQuery);
  }

  Future<void> _runQuery() async {
    _debounce?.cancel();
    final backend = AppState.read(context).backend;
    final camera = _mapController.camera;
    final visible = camera.visibleBounds;
    final zoom = camera.zoom.round();
    final center = camera.center;

    final requestSeq = ++_queryRequestSeq;
    setState(() => _loading = true);

    try {
      final features = await backend.queryMapFeatures(
        MapBounds(
          south: visible.south,
          west: visible.west,
          north: visible.north,
          east: visible.east,
        ),
        zoom,
      );
      // Discard if a newer query has started since this one was issued.
      if (!mounted || requestSeq != _queryRequestSeq) return;
      setState(() {
        _features = features;
        _loading = false;
        _hasQueried = true;
        _bannerMessage = null;
        _queryCenter = center;
        // The selected story may have panned/clustered out of the result set.
        if (_selectedStoryId != null && _selectedFeature == null) {
          _selectedStoryId = null;
        }
      });
    } on Object catch (e) {
      if (!mounted || requestSeq != _queryRequestSeq) return;
      setState(() {
        _loading = false;
        _hasQueried = true;
        _bannerMessage = messageFor(e);
      });
    }
  }

  void _resetToDefault() {
    _mapController.move(_defaultCenter, _defaultZoom);
  }

  void _onClusterTap(MapFeature feature) {
    final targetZoom = (_mapController.camera.zoom + 2)
        .clamp(Limits.minZoom.toDouble(), Limits.maxZoom.toDouble());
    _mapController.move(LatLng(feature.latitude, feature.longitude), targetZoom);
  }

  /// Story ids in the current viewport, in result order — the set
  /// `StoryDetailPage` pages through with 下一篇.
  List<String> get _storyIds => [
        for (final f in _features)
          if (!f.isCluster && f.storyId != null) f.storyId!,
      ];

  MapFeature? get _selectedFeature {
    final id = _selectedStoryId;
    if (id == null) return null;
    for (final f in _features) {
      if (!f.isCluster && f.storyId == id) return f;
    }
    return null;
  }

  void _onStoryTap(MapFeature feature) {
    final storyId = feature.storyId;
    if (storyId == null) return;
    if (_selectedStoryId == storyId) {
      _openStory(storyId);
      return;
    }
    setState(() => _selectedStoryId = storyId);
  }

  void _openStory(String storyId) {
    final ids = _storyIds;
    final index = ids.indexOf(storyId);
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => StoryDetailPage(
        storyId: storyId,
        siblingIds: ids,
        initialIndex: index < 0 ? 0 : index,
      ),
    ));
  }

  List<Marker> _buildMarkers() {
    return _features.map((feature) {
      final point = LatLng(feature.latitude, feature.longitude);
      if (feature.isCluster) {
        return Marker(
          point: point,
          width: 48,
          height: 48,
          child: GestureDetector(
            onTap: () => _onClusterTap(feature),
            child: _ClusterBadge(count: feature.count),
          ),
        );
      }
      return Marker(
        point: point,
        width: 48,
        height: 48,
        alignment: Alignment.topCenter,
        child: GestureDetector(
          onTap: () => _onStoryTap(feature),
          child: _StoryPin(selected: feature.storyId == _selectedStoryId),
        ),
      );
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final showEmptyOverlay =
        _hasQueried && !_loading && _bannerMessage == null && _features.isEmpty;
    // The shell's BrowsePill (56 high + 26 inset) floats over this page, so the
    // map insets its own bottom furniture rather than sliding under it.
    final bottomInset = MediaQuery.paddingOf(context).bottom + 94;

    return Scaffold(
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _defaultCenter,
              initialZoom: _defaultZoom,
              onMapReady: _runQuery,
              onMapEvent: _onMapEvent,
            ),
            children: [
              // ponytail: the light OSM raster stays until a licensed dark
              // basemap is chosen (spec §7 待決 #1) — this urlTemplate is the
              // whole swap. Deliberately no tileBuilder ColorFilter: OSM's
              // tile policy forbids derivative styling, and inverting a
              // labelled raster looks wrong.
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.example.place_echo',
              ),
              MarkerLayer(markers: _buildMarkers()),
            ],
          ),
          if (showEmptyOverlay)
            const Positioned(
              top: 16,
              left: 16,
              right: 16,
              child: IgnorePointer(
                child: Center(
                  child: _InfoChip(
                    icon: Icons.explore_off_outlined,
                    label: '這個範圍還沒有故事',
                  ),
                ),
              ),
            ),
          if (_bannerMessage != null)
            Positioned(
              top: 16,
              left: 16,
              right: 16,
              child: MaterialBanner(
                content: Text(_bannerMessage!, style: WallText.body),
                backgroundColor: theme.colorScheme.errorContainer,
                actions: [
                  TextButton(
                    onPressed: () => setState(() => _bannerMessage = null),
                    child: const Text('關閉'),
                  ),
                ],
              ),
            ),
          Positioned(
            left: 12,
            right: 12,
            bottom: bottomInset,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                FloatingActionButton.small(
                  heroTag: 'map_reset',
                  onPressed: _resetToDefault,
                  tooltip: '回到初始位置',
                  child: const Icon(Icons.my_location),
                ),
                const SizedBox(height: 12),
                _PreviewCard(
                  loading: _loading,
                  count: _features.length,
                  feature: _selectedFeature,
                  origin: _queryCenter,
                  onTap: _openStory,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Persistent bottom card (spec §06): the viewport's count, plus the selected
/// pin's story. Tapping the story row opens it with the whole viewport as its
/// 下一篇 result set.
class _PreviewCard extends StatelessWidget {
  const _PreviewCard({
    required this.loading,
    required this.count,
    required this.feature,
    required this.origin,
    required this.onTap,
  });

  final bool loading;
  final int count;
  final MapFeature? feature;
  final LatLng origin;
  final ValueChanged<String> onTap;

  static const _distance = Distance();

  static String _distanceLabel(LatLng origin, MapFeature feature) {
    final metres =
        _distance.as(LengthUnit.Meter, origin, LatLng(feature.latitude, feature.longitude));
    if (metres < 1000) return '${metres.round()} 公尺';
    return '${(metres / 1000).toStringAsFixed(1)} 公里';
  }

  @override
  Widget build(BuildContext context) {
    final selected = feature;
    return Panel(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (loading)
                const Padding(
                  padding: EdgeInsets.only(right: 8),
                  child: SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              // Verbatim, single Text: asserted by test/map_stale_query_test.dart
              // and integration_test/app_test.dart. Do not reword or pluralise.
              Text(
                loading ? '查詢中…' : '顯示 $count 個地點',
                style: WallText.microLabel.copyWith(color: WallColors.microGrey),
              ),
            ],
          ),
          if (selected != null) ...[
            const SizedBox(height: 8),
            _StoryRow(
              feature: selected,
              distanceLabel: _distanceLabel(origin, selected),
              onTap: () => onTap(selected.storyId!),
            ),
          ],
        ],
      ),
    );
  }
}

class _StoryRow extends StatelessWidget {
  const _StoryRow({
    required this.feature,
    required this.distanceLabel,
    required this.onTap,
  });

  final MapFeature feature;
  final String distanceLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final backend = AppState.read(context).backend;
    final thumbnailPath = feature.thumbnailPath;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: SizedBox(
                width: 56,
                height: 56,
                child: thumbnailPath == null
                    ? const ColoredBox(
                        color: WallColors.surfaceContainerHigh,
                        child: Icon(Icons.article_outlined, size: 20),
                      )
                    : StoredImage(
                        backend: backend,
                        storagePath: thumbnailPath,
                        width: 56,
                        height: 56,
                        cacheWidth: 112,
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    feature.title?.isNotEmpty == true ? feature.title! : '未命名故事',
                    style: WallText.tileTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  // ponytail: MapFeature carries no era or location name, so the
                  // spec's 年代·地點·距離 line shows 距離 only. Widening the map
                  // projection is a backend change, not a reskin.
                  MicroLabel(distanceLabel),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 20),
          ],
        ),
      ),
    );
  }
}

/// Amber pin with a `#17140F` edge (spec §06), drawn as two stacked glyphs so
/// the edge follows the pin's silhouette.
class _StoryPin extends StatelessWidget {
  const _StoryPin({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      alignment: Alignment.topCenter,
      children: [
        Icon(Icons.location_on, size: selected ? 48 : 42, color: scheme.surface),
        Icon(
          Icons.location_on,
          size: selected ? 42 : 36,
          color: scheme.primary,
        ),
      ],
    );
  }
}

class _ClusterBadge extends StatelessWidget {
  const _ClusterBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: theme.colorScheme.primary,
        // colorScheme.surface is #17140F under wallTheme — the spec's pin edge.
        border: Border.all(color: theme.colorScheme.surface, width: 2),
      ),
      alignment: Alignment.center,
      child: Text(
        '$count',
        style: WallText.label.copyWith(color: theme.colorScheme.onPrimary),
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: WallColors.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: WallColors.hairlinePanel),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 8),
            Text(label, style: WallText.body),
          ],
        ),
      ),
    );
  }
}
