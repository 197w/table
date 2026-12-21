import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'models.dart';
import 'panel_rpc.dart';
import 'providers.dart';

/// Kiedy kelnerzy rozliczają się z kasą (Ustawienia lokalu → Rozliczenia, 0126; 21.12.2026, prośba użytkownika).
enum WaiterSettlementMode {
  /// Pieniądze z każdego rachunku trafiają do kasy od razu, a kelner bierze z niej swoje napiwki.
  live('live', 'Na bieżąco', 'Pieniądze z każdego rachunku idą od razu do kasy. W Rozliczeniach widać, ile napiwków '
      'kelner ma wziąć z kasy.'),

  /// Kelner oddaje pieniądze na koniec dnia: liczy się suma jego zamkniętych rachunków.
  dayEnd('day_end', 'Na koniec dnia', 'Kelner rozlicza się raz, na koniec dnia. W Rozliczeniach widać sumę wszystkich '
      'jego zamkniętych rachunków.');

  const WaiterSettlementMode(this.db, this.label, this.description);
  final String db;
  final String label;
  final String description;

  static WaiterSettlementMode fromDb(Object? value) =>
      values.firstWhere((m) => m.db == value, orElse: () => WaiterSettlementMode.live);
}

/// Zamknięty rachunek w rozliczeniu kelnera: do zapłaty, otrzymano i napiwek.
class WaiterBill {
  const WaiterBill({
    required this.id,
    required this.closedAt,
    required this.payments,
    this.pickup = false,
    this.part = false,
    this.number,
    this.tableLabel,
    this.memberId,
    this.memberName,
    this.memberColor = 0,
  });

  final String id;
  final DateTime closedAt;

  /// Odbiór osobisty wydany i opłacony w lokalu; inaczej rachunek stolika.
  final bool pickup;

  /// „Część rachunku”: płatność za wybrane pozycje.
  final bool part;
  final int? number;
  final String? tableLabel;

  /// Kto przyjął płatność. Null: rachunek zamknięty bez pracownika (np. z konta restauracji).
  final String? memberId;
  final String? memberName;
  final int memberColor;
  final List<PaymentPart> payments;

  int get dueGrosze => payments.fold(0, (s, p) => s + p.amountGrosze);
  int get tipGrosze => payments.fold(0, (s, p) => s + p.tipGrosze);

  /// Ile dał gość. Karta i inne: kwota z napiwkiem. Null: gotówka bez zapisanej kwoty (rachunki sprzed 0126).
  int? get receivedGrosze {
    var sum = 0;
    for (final p in payments) {
      if (p.method == PaymentMethod.cash && p.receivedGrosze == null) return null;
      sum += p.receivedGrosze ?? p.amountGrosze + p.tipGrosze;
    }
    return sum;
  }

  int amountBy(PaymentMethod method) => payments.fold(0, (s, p) => s + (p.method == method ? p.amountGrosze : 0));

  /// „Stolik B7”, „Odbiór #12”.
  String get title {
    final base = pickup
        ? 'Odbiór${number == null ? '' : ' #$number'}'
        : (tableLabel == null ? 'Rachunek' : 'Stolik $tableLabel');
    return part ? '$base (część)' : base;
  }

  /// „Gotówka”, „Karta, gotówka”.
  String get methodText => {for (final p in payments) p.method.label}.join(', ');

  factory WaiterBill.fromJson(Map<String, dynamic> json) {
    int toInt(Object? v) => (v as num?)?.toInt() ?? 0;
    return WaiterBill(
      id: json['id'] as String,
      closedAt: DateTime.parse(json['closed_at'] as String),
      pickup: json['kind'] == 'pickup',
      part: json['part'] as bool? ?? false,
      number: (json['number'] as num?)?.toInt(),
      tableLabel: json['table_label'] as String?,
      memberId: json['member_id'] as String?,
      memberName: json['member_name'] as String?,
      memberColor: toInt(json['member_color']),
      payments: [
        for (final p in (json['payments'] as List? ?? const []).cast<Map<String, dynamic>>())
          PaymentPart(
            PaymentMethod.fromDb(p['method']) ?? PaymentMethod.other,
            toInt(p['amount']),
            tipGrosze: toInt(p['tip']),
            receivedGrosze: (p['received'] as num?)?.toInt(),
          ),
      ],
    );
  }
}

/// Rozliczenie jednego kelnera: jego zamknięte rachunki z okresu i sumy.
class WaiterSettlement {
  const WaiterSettlement({required this.key, required this.name, required this.color, required this.bills});

  /// Numer pracownika albo '-' (bez pracownika).
  final String key;
  final String name;
  final int color;

  /// Od najnowszego.
  final List<WaiterBill> bills;

  int get dueGrosze => bills.fold(0, (s, b) => s + b.dueGrosze);
  int get tipGrosze => bills.fold(0, (s, b) => s + b.tipGrosze);
  int amountBy(PaymentMethod method) => bills.fold(0, (s, b) => s + b.amountBy(method));

  /// Suma otrzymanych kwot; rachunki bez zapisanej kwoty się nie liczą ([unknownReceived]).
  int get receivedGrosze => bills.fold(0, (s, b) => s + (b.receivedGrosze ?? 0));
  int get unknownReceived => bills.where((b) => b.receivedGrosze == null).length;

  /// Rachunki po osobie, największa suma pierwsza, „Bez pracownika” na końcu.
  static List<WaiterSettlement> group(List<WaiterBill> bills) {
    final byMember = <String, List<WaiterBill>>{};
    for (final b in bills) {
      byMember.putIfAbsent(b.memberId ?? '-', () => []).add(b);
    }
    return [
      for (final e in byMember.entries)
        WaiterSettlement(
          key: e.key,
          name: e.value.first.memberName ?? 'Bez pracownika',
          color: e.value.first.memberColor,
          bills: e.value,
        ),
    ]..sort((a, b) {
      if ((a.key == '-') != (b.key == '-')) return a.key == '-' ? 1 : -1;
      final byDue = b.dueGrosze.compareTo(a.dueGrosze);
      return byDue != 0 ? byDue : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
  }
}

/// Rozliczenia kelnerów z okresu razem z ustawieniem lokalu.
typedef WaiterSettlements = ({WaiterSettlementMode mode, List<WaiterBill> bills});

class WaiterSettlementRepository {
  WaiterSettlementRepository(this._db);

  final SupabaseClient _db;

  static String _day(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<WaiterSettlements> settlements(String restaurantId, DateTime from, DateTime to) => panelCall(() async {
    final json = await _db.rpc<Map<String, dynamic>>(
      'panel_waiter_settlements',
      params: {'p_restaurant_id': restaurantId, 'p_from': _day(from), 'p_to': _day(to)},
    );
    return (
      mode: WaiterSettlementMode.fromDb(json['mode']),
      bills: [
        for (final b in (json['bills'] as List? ?? const []).cast<Map<String, dynamic>>()) WaiterBill.fromJson(b),
      ],
    );
  });

  Future<WaiterSettlementMode> mode(String restaurantId) => panelCall(() async {
    final json = await _db.rpc<Map<String, dynamic>>('panel_day_settings', params: {'p_restaurant_id': restaurantId});
    return WaiterSettlementMode.fromDb(json['waiter_settlement']);
  });

  Future<void> setMode(String restaurantId, WaiterSettlementMode mode) => panelCall(
    () => _db.rpc<void>('panel_set_waiter_settlement', params: {'p_restaurant_id': restaurantId, 'p_mode': mode.db}),
  );
}

final waiterSettlementRepositoryProvider = Provider<WaiterSettlementRepository>(
  (ref) => WaiterSettlementRepository(Supabase.instance.client),
);

/// Zamknięte rachunki kelnerów z okresu (Management → Rozliczenia → Kelnerzy). Odświeżają się na żywo.
final waiterSettlementsProvider = FutureProvider.autoDispose.family<WaiterSettlements, SettlementQuery>((ref, q) {
  ref.watch(ordersLiveProvider(q.restaurantId).select((s) => s.version));
  return ref.watch(waiterSettlementRepositoryProvider).settlements(q.restaurantId, q.from, q.to);
});

/// „Rozliczenie kelnerów” w Ustawieniach lokalu.
final waiterSettlementModeProvider = FutureProvider.autoDispose.family<WaiterSettlementMode, String>(
  (ref, id) => ref.watch(waiterSettlementRepositoryProvider).mode(id),
);
