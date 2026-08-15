import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/app_state.dart';
import '../../core/backend.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import '../auth/sign_in_page.dart';
import '../stories/compose_page.dart';
import '../stories/story_detail_page.dart';

const LatLng _defaultCenter = LatLng(25.0400, 121.5300); // Taipei
const double _defaultZoom = 13;
const Duration _queryDebounce = Duration(milliseconds: 350);

/// Guest-browsable explore map (spec §02 地圖).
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

  void _onStoryTap(MapFeature feature) {
    final storyId = feature.storyId;
    if (storyId == null) return;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              feature.title?.isNotEmpty == true ? feature.title! : '未命名故事',
              style: Theme.of(sheetContext).textTheme.titleMedium,
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () {
                  Navigator.pop(sheetContext);
                  Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => StoryDetailPage(storyId: storyId),
                  ));
                },
                child: const Text('查看故事'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _startNewStory() async {
    final signedIn = await ensureSignedIn(context);
    if (!signedIn || !mounted) return;
    final backend = AppState.read(context).backend;
    try {
      final revision = await backend.createDraft();
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ComposePage(revisionId: revision.id),
      ));
    } on Object catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(messageFor(e))));
    }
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
        width: 40,
        height: 40,
        alignment: Alignment.topCenter,
        child: GestureDetector(
          onTap: () => _onStoryTap(feature),
          child: Icon(
            Icons.location_on,
            size: 40,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      );
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final showEmptyOverlay =
        _hasQueried && !_loading && _bannerMessage == null && _features.isEmpty;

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
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.example.place_echo',
              ),
              MarkerLayer(markers: _buildMarkers()),
            ],
          ),
          if (showEmptyOverlay)
            Positioned(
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
                content: Text(_bannerMessage!),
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
            bottom: 16,
            left: 16,
            child: _InfoChip(
              icon: _loading ? null : Icons.place_outlined,
              loading: _loading,
              label: _loading ? '查詢中…' : '顯示 ${_features.length} 個地點',
            ),
          ),
        ],
      ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FloatingActionButton.small(
            heroTag: 'map_reset',
            onPressed: _resetToDefault,
            tooltip: '回到初始位置',
            child: const Icon(Icons.my_location),
          ),
          const SizedBox(height: 12),
          FloatingActionButton(
            heroTag: 'map_new_story',
            onPressed: _startNewStory,
            tooltip: '新增故事',
            child: const Icon(Icons.add),
          ),
        ],
      ),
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
        border: Border.all(color: theme.colorScheme.surface, width: 2),
      ),
      alignment: Alignment.center,
      child: Text(
        '$count',
        style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onPrimary),
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({this.icon, this.label, this.loading = false});

  final IconData? icon;
  final String? label;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      elevation: 2,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (loading)
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else if (icon != null)
              Icon(icon, size: 16, color: theme.colorScheme.onSurfaceVariant),
            if (label != null) ...[
              const SizedBox(width: 8),
              Text(label!, style: theme.textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }
}
