import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'geocoding.dart';

/// Result of picking a story location, by map long-press or address search.
class PickedLocation {
  const PickedLocation({required this.lat, required this.lng, required this.name});

  final double lat;
  final double lng;
  final String name;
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
  });

  final double? initialLat;
  final double? initialLng;
  final String? initialName;

  @override
  State<LocationPickerPage> createState() => _LocationPickerPageState();
}

class _LocationPickerPageState extends State<LocationPickerPage> {
  final _mapController = MapController();
  final _searchController = TextEditingController();
  final _nameController = TextEditingController();

  LatLng? _picked;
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
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('選擇地點')),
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
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _searchController,
                      decoration: InputDecoration(
                        hintText: '搜尋地址或地點名稱',
                        border: const OutlineInputBorder(),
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
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: theme.colorScheme.error),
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
                              dense: true,
                              leading: const Icon(Icons.place_outlined),
                              title: Text(r.displayName),
                              onTap: () => _selectResult(r),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (_picked == null)
            Positioned(
              bottom: 96,
              left: 12,
              right: 12,
              child: Card(
                color: theme.colorScheme.secondaryContainer,
                child: const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('長按地圖以放置地點標記'),
                ),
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
                decoration: const InputDecoration(
                  labelText: '地點名稱',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _picked == null
                    ? '尚未選擇座標'
                    : '座標：${_picked!.latitude.toStringAsFixed(5)}, '
                        '${_picked!.longitude.toStringAsFixed(5)}',
                style: theme.textTheme.bodySmall,
              ),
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
