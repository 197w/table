import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:table_core/table_core.dart';

/// Punkt na mapie w stopniach.
class GeoPoint {
  const GeoPoint(this.lat, this.lng);

  final double lat;
  final double lng;
}

/// Mapbox nie odpowiedział (brak internetu, zły klucz, limit).
class GeocodingUnavailable implements Exception {
  const GeocodingUnavailable();

  @override
  String toString() => 'Nie udało się sprawdzić adresu na mapie. Sprawdź internet i spróbuj jeszcze raz.';
}

/// Położenie adresu dostawy (0108, opłata za dostawę według odległości): Mapbox Geocoding v6 z publicznym kluczem
/// z env.json (`Env.mapboxToken`, ten sam co mapa dostawców w panelu). Wynik trzymamy tylko w pamięci aplikacji:
/// tymczasowych wyników Mapbox nie wolno zapisywać. Do bazy idzie samo położenie przy wycenie i zamówieniu, a baza
/// zapisuje z niego tylko odległość.
class AddressGeocoder {
  AddressGeocoder(this.token, {http.Client? client}) : _client = client ?? http.Client();

  final String token;
  final http.Client _client;
  final _cache = <String, GeoPoint?>{};

  bool get configured => token.isNotEmpty;

  /// Położenie ulicy z numerem w mieście, w Polsce. Null: nie znaleziono adresu (albo znaleziono tylko miasto).
  Future<GeoPoint?> locate(String street, String city) async {
    final q = [street.trim(), city.trim()].where((p) => p.isNotEmpty).join(', ');
    if (q.isEmpty || !configured) return null;
    final key = q.toLowerCase();
    if (_cache.containsKey(key)) return _cache[key];
    final uri = Uri.https('api.mapbox.com', '/search/geocode/v6/forward', {
      'q': q,
      'country': 'pl',
      'language': 'pl',
      'limit': '1',
      'types': 'address,street',
      'access_token': token,
    });
    final http.Response res;
    try {
      res = await _client.get(uri).timeout(const Duration(seconds: 12));
    } on Exception {
      throw const GeocodingUnavailable();
    }
    if (res.statusCode != 200) throw const GeocodingUnavailable();
    final json = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final feature = (json['features'] as List?)?.firstOrNull as Map<String, dynamic>?;
    final coords = (feature?['geometry'] as Map<String, dynamic>?)?['coordinates'] as List?;
    final point = coords == null || coords.length < 2
        ? null
        : GeoPoint((coords[1] as num).toDouble(), (coords[0] as num).toDouble());
    _cache[key] = point;
    return point;
  }
}

final geocoderProvider = Provider<AddressGeocoder>((ref) => AddressGeocoder(Env.mapboxToken));
