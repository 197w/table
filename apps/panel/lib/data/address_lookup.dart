import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

export 'package:latlong2/latlong.dart' show LatLng;

/// Adres znaleziony w państwowej bazie adresów: punkt i pełny zapis („Lodowa 71A, 15-698 Białystok”).
typedef AddressMatch = ({LatLng point, String label});

/// Baza adresów nie odpowiedziała (brak internetu, przerwa): adres można sprawdzić później.
class AddressLookupUnavailable implements Exception {
  const AddressLookupUnavailable();
}

/// Położenie adresu lokalu z usługi lokalizacji adresów GUGiK (Uniwersalna Usługa Geokodowania, dane PRG, bez klucza;
/// 23.12.2026, zgłoszenie: „lokalizacja restauracji na mapie nie zgadza się z tą, która jest wpisana w danych lokalu”).
/// W odróżnieniu od Mapbox wynik wolno zapisać w bazie. Usługa dobiera też podobne nazwy ulic, więc przyjmujemy tylko
/// adres, w którym zgadzają się miasto, numer i wszystkie słowa ulicy, a przy kilku różnych ulicach albo
/// miejscowościach o tej samej nazwie nie zgadujemy.
class AddressFinder {
  AddressFinder({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// Null: nie ma takiego adresu albo pasuje kilka różnych.
  Future<AddressMatch?> find({required String address, required String city}) async {
    final query = AddressQuery.parse(address, city);
    if (query == null) return null;
    for (final number in query.numbers) {
      final results = await _search('${query.city}, ${[query.street, number].where((s) => s.isNotEmpty).join(' ')}');
      final match = _pick(results, query, number);
      if (match != null) return match;
    }
    return null;
  }

  Future<List<_Result>> _search(String address) async {
    final uri = Uri.https('services.gugik.gov.pl', '/uug/', {
      'request': 'GetAddress',
      'address': address,
      'srid': '4326',
    });
    try {
      final res = await _client.get(uri).timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) throw const AddressLookupUnavailable();
      final json = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      final results = json['results'];
      return [
        if (results is Map)
          for (final r in results.values)
            if (r is Map) ?_Result.fromJson(r),
      ];
    } on AddressLookupUnavailable {
      rethrow;
    } catch (_) {
      throw const AddressLookupUnavailable();
    }
  }

  static AddressMatch? _pick(List<_Result> results, AddressQuery q, String number) {
    final typed = addressWords(q.street);
    var found = [
      for (final r in results)
        if (addressWords(r.city).join(' ') == addressWords(q.city).join(' ') &&
            r.number.toLowerCase().replaceAll(' ', '') == number.toLowerCase() &&
            (typed.isEmpty ? r.street.isEmpty : typed.every((w) => addressWords(r.street).any((x) => sameWord(w, x)))))
          r,
    ];
    if (q.postcode != null && found.any((r) => r.postcode == q.postcode)) {
      found = found.where((r) => r.postcode == q.postcode).toList();
    }
    // „Rynek 1” przy „Rynek” i „Rynek Główny”: ta z dokładnie tymi słowami.
    final exact = found.where((r) => addressWords(r.street).length == typed.length).toList();
    if (exact.isNotEmpty) found = exact;
    if (found.isEmpty) return null;
    final first = found.first;
    const distance = Distance();
    // Kilka różnych miejsc o tej samej nazwie: nie wiadomo, które wybrać.
    if (found.any((r) => r.street != first.street || distance(r.point, first.point) > 1000)) return null;
    return (
      point: first.point,
      label: [
        [first.street.isEmpty ? first.city : first.street, first.number].join(' '),
        [first.postcode, first.city].nonNulls.join(' '),
      ].join(', '),
    );
  }
}

class _Result {
  const _Result({required this.city, required this.street, required this.number, required this.point, this.postcode});

  final String city;
  final String street;
  final String number;
  final String? postcode;
  final LatLng point;

  static _Result? fromJson(Map<dynamic, dynamic> r) {
    final lat = double.tryParse('${r['y']}');
    final lng = double.tryParse('${r['x']}');
    if (lat == null || lng == null || r['city'] == null) return null;
    return _Result(
      city: '${r['city']}',
      street: '${r['street'] ?? ''}'.replaceFirst(RegExp(r'^ulica\s+', caseSensitive: false), ''),
      number: '${r['number'] ?? ''}',
      postcode: r['code'] as String?,
      point: LatLng(lat, lng),
    );
  }
}

/// Adres wpisany w danych lokalu rozłożony na ulicę, numer i miasto: „ul. Lodowa 71a/6”, „Generała Józefa Hallera 4,
/// 15-814”, „Rynek 5 lok. 2”, a na wsi bez ulic samo „12” albo „Nowodworce 12”.
class AddressQuery {
  const AddressQuery({required this.street, required this.numbers, required this.city, this.postcode});

  final String street;

  /// Numery do sprawdzenia po kolei: „71a/6” to najpierw cały numer (budynki narożne mają „104/122”), potem „71a”.
  final List<String> numbers;
  final String city;
  final String? postcode;

  static final _postcode = RegExp(r'\b\d{2}-\d{3}\b');
  static final _number = RegExp(
    r'^(.*?)(?:^|[\s,.])(\d+\s?[a-z]?)(?:\s*/\s*(\d+\s?[a-z]?))?(?:[\s,]*(?:lokal|lok|mieszkanie|m|u)\.?\s*\d+\s?[a-z]?)?$',
    caseSensitive: false,
  );

  static AddressQuery? parse(String address, String city) {
    final place = city.replaceAll(_postcode, '').replaceAll(',', ' ').trim();
    if (place.isEmpty) return null;
    var rest = '$address '.replaceAll(_postcode, ' ');
    // Miasto dopisane do adresu („Lipowa 12, Białystok”).
    rest = rest.replaceAll(RegExp(',\\s*${RegExp.escape(place)}\\s*\$', caseSensitive: false), ' ');
    rest = rest.replaceAll(RegExp(r'\s+'), ' ').replaceAll(RegExp(r'^[\s,]+|[\s,]+$'), '');
    final match = _number.firstMatch(rest);
    if (match == null) return null;
    String clean(String s) => s.replaceAll(' ', '');
    final number = clean(match[2]!);
    var street = match[1]!.replaceAll(RegExp(r'[\s,]+$'), '').trim();
    street = street.replaceFirst(RegExp(r'^(ulica|ul\.?)\s+', caseSensitive: false), '');
    if (street.toLowerCase() == place.toLowerCase()) street = '';
    return AddressQuery(
      street: street,
      numbers: [if (match[3] != null) '$number/${clean(match[3]!)}', number],
      city: place,
      postcode: _postcode.firstMatch('$address $city')?[0],
    );
  }
}

const _folds = {'ą': 'a', 'ć': 'c', 'ę': 'e', 'ł': 'l', 'ń': 'n', 'ó': 'o', 'ś': 's', 'ź': 'z', 'ż': 'z'};

/// Słowa nazwy ulicy albo miasta: małe litery bez polskich znaków i kropek.
List<String> addressWords(String s) => s
    .toLowerCase()
    .split('')
    .map((c) => _folds[c] ?? c)
    .join()
    .split(RegExp(r'[^a-z0-9]+'))
    .where((w) => w.isNotEmpty)
    .toList();

/// To samo słowo, także jako skrót: „gen” i „generala”, „sw” i „swietego”, „al” i „aleja”.
bool sameWord(String a, String b) {
  if (a == b) return true;
  final short = a.length < b.length ? a : b;
  final long = a.length < b.length ? b : a;
  return short.length <= 4 && RegExp(r'^[a-z]+$').hasMatch(short) && long.startsWith(short);
}

/// Odległość do napisu: „120 m”, „4,9 km”.
String distanceText(double meters) => meters < 1000
    ? '${math.max(10, (meters / 10).round() * 10)} m'
    : '${(meters / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';

final addressFinderProvider = Provider<AddressFinder>((ref) => AddressFinder());
