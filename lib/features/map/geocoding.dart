import 'dart:convert';

import 'package:http/http.dart' as http;

/// One Nominatim search result.
class GeoResult {
  const GeoResult({
    required this.displayName,
    required this.lat,
    required this.lng,
  });

  final String displayName;
  final double lat;
  final double lng;
}

/// Searches OSM Nominatim for an address / place name.
///
/// Throws on network failure or an unexpected response so the caller can show
/// a retry and degrade gracefully to long-press picking.
Future<List<GeoResult>> searchAddress(
  String query, {
  String countryCodes = 'tw',
}) async {
  final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
    'format': 'jsonv2',
    'limit': '8',
    'countrycodes': countryCodes,
    'q': query,
  });
  final response = await http.get(
    uri,
    headers: const {'User-Agent': 'place_echo/1.0 (MVP)'},
  ).timeout(const Duration(seconds: 8));

  if (response.statusCode != 200) {
    throw Exception('Nominatim request failed: ${response.statusCode}');
  }

  final body = jsonDecode(response.body);
  if (body is! List) {
    throw Exception('Unexpected Nominatim response shape');
  }

  return body
      .whereType<Map<String, dynamic>>()
      .map((j) => GeoResult(
            displayName: j['display_name'] as String? ?? '',
            lat: double.parse(j['lat'] as String),
            lng: double.parse(j['lon'] as String),
          ))
      .toList();
}
