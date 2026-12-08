import 'package:intl/intl.dart';

import 'formatters.dart';

/// Strefa opłaty za dostawę (0108, 08.12.2026, prośba użytkownika: „inna cena dostawy w zależności od KM”): do [km]
/// kilometrów w linii prostej od lokalu opłata [feeGrosze]. Strefy idą rosnąco; dalej niż ostatnia lokal nie dowozi.
/// Bez stref lokal ma jedną opłatę (`delivery_fee_grosze`).
class DeliveryFeeTier {
  const DeliveryFeeTier({required this.km, required this.feeGrosze});

  /// Granica strefy w km, z jednym miejscem po przecinku (0,1–100).
  final double km;
  final int feeGrosze;

  static const maxTiers = 10;
  static const maxKm = 100.0;

  Map<String, dynamic> toJson() => {'km': km == km.roundToDouble() ? km.round() : km, 'fee_grosze': feeGrosze};

  /// Strefy z bazy (`restaurants.delivery_fee_tiers`), rosnąco.
  static List<DeliveryFeeTier> listFrom(Object? json) {
    final list = [
      if (json is List)
        for (final t in json)
          if (t is Map && t['km'] is num && t['fee_grosze'] is num)
            DeliveryFeeTier(km: (t['km'] as num).toDouble(), feeGrosze: (t['fee_grosze'] as num).toInt()),
    ];
    list.sort((a, b) => a.km.compareTo(b.km));
    return list;
  }

  @override
  bool operator ==(Object other) => other is DeliveryFeeTier && other.km == km && other.feeGrosze == feeGrosze;

  @override
  int get hashCode => Object.hash(km, feeGrosze);
}

final _km = NumberFormat('0.#', 'pl_PL');

/// „3 km”, „2,5 km”.
String kmText(double km) => '${_km.format(km)} km';

/// Opłata za dostawę dla gościa: „gratis”, „8,00 zł” albo przy strefach „od 5,00 zł” (najtańsza strefa).
String deliveryFeeText(int flatGrosze, List<DeliveryFeeTier> tiers) {
  if (tiers.isEmpty) return flatGrosze == 0 ? 'gratis' : Fmt.price(flatGrosze);
  final fees = tiers.map((t) => t.feeGrosze);
  final min = fees.reduce((a, b) => a < b ? a : b);
  final max = fees.reduce((a, b) => a > b ? a : b);
  if (min == max) return min == 0 ? 'gratis' : Fmt.price(min);
  return min == 0 ? 'od 0 zł' : 'od ${Fmt.price(min)}';
}

/// Strefy jednym zdaniem: „do 3 km 5,00 zł · do 6 km 8,00 zł · do 10 km 12,00 zł”.
String deliveryTiersText(List<DeliveryFeeTier> tiers) => [
  for (final t in tiers) 'do ${kmText(t.km)} ${t.feeGrosze == 0 ? 'gratis' : Fmt.price(t.feeGrosze)}',
].join(' · ');

/// Strefa dla odległości w metrach; null: dalej niż ostatnia strefa (albo brak stref).
DeliveryFeeTier? tierForDistance(List<DeliveryFeeTier> tiers, int distanceM) {
  for (final t in tiers) {
    if (distanceM <= t.km * 1000) return t;
  }
  return null;
}

/// Wycena dostawy pod adres z bazy (`delivery_quote`): odległość, opłata i czy adres jest w obszarze dostawy.
class DeliveryQuote {
  const DeliveryQuote({this.distanceM, this.feeGrosze, this.inArea = false, this.tiers = false, this.maxKm});

  /// Odległość w linii prostej od lokalu. Null: lokal bez położenia albo adres bez położenia.
  final int? distanceM;

  /// Opłata za dostawę. Null: poza obszarem dostawy albo odległość nieznana (przy strefach).
  final int? feeGrosze;
  final bool inArea;

  /// Lokal ma strefy według odległości.
  final bool tiers;

  /// Najdalsza strefa w km.
  final double? maxKm;

  factory DeliveryQuote.fromJson(Map<String, dynamic> json) => DeliveryQuote(
    distanceM: (json['distance_m'] as num?)?.toInt(),
    feeGrosze: (json['fee_grosze'] as num?)?.toInt(),
    inArea: json['in_area'] == true,
    tiers: json['tiers'] == true,
    maxKm: (json['max_km'] as num?)?.toDouble(),
  );
}
