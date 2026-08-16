import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/models.dart';
import '../../core/ui.dart';
import '../../core/widgets.dart';
import '../../theme.dart';
import 'geocoding.dart';

/// Result of picking a story location, by map long-press or address search.
class PickedLocation {
  const PickedLocation({
    required this.lat,
    required this.lng,
    required this.name,
    required this.precision,
  });

  final double lat;
  final double lng;
  final String name;

  /// How much of [lat]/[lng] the public map is allowed to show. Chosen here
  /// rather than in compose (spec §05) so the blurring can be demonstrated
  /// against the coordinate the user just picked.
  final LocationPrecision precision;
}

const LatLng _defaultCenter = LatLng(25.0400, 121.5300); // Taipei
const double _defaultZoom = 13;

/// Full-screen picker: long-press to drop/move the pin, or search an address.
/// Pops a [PickedLocation] on confirm, or null if the user backs out.
class LocationPickerPage extends StatefulWidget {
  const LocationPickerPage({
    super.key,
    this.initialLat,
    this.initialLng,
    this.initialName,
    this.initialPrecision = LocationPrecision.approximate,
  });

  final double? initialLat;
  final double? initialLng;
  final String? initialName;
  final LocationPrecision initialPrecision;

  @override
  State<LocationPickerPage> createState() => _LocationPickerPageState();
}

class _LocationPickerPageState extends State<LocationPickerPage> {
  final _mapController = MapController();
  final _searchController = TextEditingController();
  final _nameController = TextEditingController();

  LatLng? _picked;
  late LocationPrecision _precision = widget.initialPrecision;
  Timer? _searchDebounce;
  List<GeoResult> _results = [];
  bool _searching = false;
  String? _searchError;

  @override
  void initState() {
    super.initState();
    if (widget.initialLat != null && widget.initialLng != null) {
      _picked = LatLng(widget.initialLat!, widget.initialLng!);
    }
    _nameController.text = widget.initialName ?? '';
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    _searchDebounce?.cancel();
    final query = _searchController.text.trim();
    if (query.length < 2) {
      setState(() {
        _results = [];
        _searching = false;
        _searchError = null;
      });
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 400), () => _runSearch(query));
  }

  Future<void> _runSearch(String query) async {
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final results = await searchAddress(query);
      if (!mounted || _searchController.text.trim() != query) return;
      setState(() {
        _results = results;
        _searching = false;
      });
    } on Object {
      if (!mounted || _searchController.text.trim() != query) return;
      setState(() {
        _results = [];
        _searching = false;
        _searchError = '地址搜尋暫時無法使用，可長按地圖直接選點';
      });
    }
  }

  void _selectResult(GeoResult result) {
    final point = LatLng(result.lat, result.lng);
    _searchDebounce?.cancel();
    // Setting the controller's text would normally re-fire the search
    // listener and reopen a stale results list a moment later; suppress
    // that single notification since this change came from a selection,
    // not typing.
    _searchController.removeListener(_onSearchChanged);
    _searchController.text = result.displayName;
    _searchController.addListener(_onSearchChanged);
    setState(() {
      _picked = point;
      _nameController.text = result.displayName;
      _results = [];
    });
    _mapController.move(point, _defaultZoom);
  }

  void _onLongPress(TapPosition tapPosition, LatLng point) {
    setState(() => _picked = point);
  }

  void _confirm() {
    final picked = _picked;
    if (picked == null) return;
    Navigator.of(context).pop(PickedLocation(
      lat: picked.latitude,
      lng: picked.longitude,
      name: _nameController.text.trim(),
      precision: _precision,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: '選擇地點',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const MicroLabel('PICK LOCATION'),
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _picked ?? _defaultCenter,
              initialZoom: _defaultZoom,
              onLongPress: _onLongPress,
            ),
            children: [
              // ponytail: same light OSM raster as the explore map; this is the
              // one line to swap when a licensed dark basemap is chosen
              // (spec §7 待決 #1). No tileBuilder filter — OSM forbids
              // derivative styling.
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.example.place_echo',
              ),
              if (_picked != null)
                MarkerLayer(markers: [
                  Marker(
                    point: _picked!,
                    width: 44,
                    height: 44,
                    alignment: Alignment.topCenter,
                    child: Icon(
                      Icons.location_on,
                      size: 44,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ]),
            ],
          ),
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: Panel(
              padding: const EdgeInsets.all(8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      hintText: '搜尋地址或地點名稱',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _searching
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                            )
                          : null,
                    ),
                  ),
                  if (_searchError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        _searchError!,
                        style: WallText.secondary
                            .copyWith(color: theme.colorScheme.error),
                      ),
                    ),
                  if (_results.isNotEmpty)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 240),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: _results.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, i) {
                          final r = _results[i];
                          return ListTile(
                            leading: const Icon(Icons.place_outlined),
                            title: Text(r.displayName, style: WallText.body),
                            onTap: () => _selectResult(r),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_picked == null)
            Positioned(
              bottom: 12,
              left: 12,
              right: 12,
              child: const Panel(
                padding: EdgeInsets.all(12),
                child: Text('長按地圖以放置地點標記', style: WallText.body),
              ),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _nameController,
                decoration: const InputDecoration(labelText: '地點名稱'),
              ),
              const SizedBox(height: 8),
              _PrecisionSelector(
                selected: _precision,
                onChanged: (p) => setState(() => _precision = p),
              ),
              const SizedBox(height: 4),
              Text(
                '公開地圖上的位置會依所選精度模糊至固定網格，以保護你的隱私。',
                style: WallText.secondary,
              ),
              const SizedBox(height: 8),
              _CoordinateComparison(picked: _picked, precision: _precision),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _picked == null ? null : _confirm,
                child: const Text('確認地點'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Three-segment location-precision control (spec §05). Moved here out of
/// compose so the choice sits next to the coordinate it blurs.
class _PrecisionSelector extends StatelessWidget {
  const _PrecisionSelector({required this.selected, required this.onChanged});

  final LocationPrecision selected;
  final ValueChanged<LocationPrecision> onChanged;

  static const _segments = <(LocationPrecision, String)>[
    (LocationPrecision.exact, '精確'),
    (LocationPrecision.approximate, '約300m'),
    (LocationPrecision.district, '約2km'),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            for (final (precision, label) in _segments)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: WallFilterChip(
                  label: label,
                  selected: precision == selected,
                  onTap: () => onChanged(precision),
                ),
              ),
          ],
        ),
        // The long form of the same choice, reused verbatim from core/ui.dart
        // so the picker and 故事頁 never describe a precision differently.
        Text(precisionLabel(selected), style: WallText.body),
      ],
    );
  }
}

/// Live exact → public comparison, so the user can see what the map will
/// actually publish before confirming.
class _CoordinateComparison extends StatelessWidget {
  const _CoordinateComparison({required this.picked, required this.precision});

  final LatLng? picked;
  final LocationPrecision precision;

  static String _format(double lat, double lng) =>
      '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}';

  @override
  Widget build(BuildContext context) {
    final point = picked;
    if (point == null) {
      return Text('尚未選擇座標', style: WallText.secondary);
    }
    // blurLocation is the backend's own grid snap (models.dart) — never
    // re-derive it here, or the preview and the published pin will drift.
    final (publicLat, publicLng) =
        blurLocation(point.latitude, point.longitude, precision);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '座標：${_format(point.latitude, point.longitude)}',
          style: WallText.secondary,
        ),
        Text(
          '公開座標：${_format(publicLat, publicLng)}',
          style: WallText.secondary.copyWith(
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      ],
    );
  }
}
