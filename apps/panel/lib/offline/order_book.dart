import 'offline_op.dart';

/// Dane z ostatnich odczytów, których rachunki potrzebują bez internetu (menu, imiona, rezerwacje).
abstract class OfflineLookup {
  Json? menuItem(String id);
  String? memberName(String id);

  /// Rezerwacja, która zajmuje teraz stolik (od pół godziny przed do końca wizyty).
  Json? reservationAt(String tableId, DateTime at);
  Json? reservation(String id);

  /// Ostatnia znana kwota do zapłaty rachunku (`panel_order_due`): rabat i zadatek.
  Json? due(String orderId);

  /// Opłata za dostawę, gdy nie da się policzyć odległości.
  int deliveryFee(String restaurantId);

  /// Ile minut przed godziną zamówienia zaczyna kuchnia.
  int kitchenLead(String restaurantId, String kind);
  bool kitchenRemoved(String restaurantId);
}

/// Rachunki i zamówienia tego lokalu w pamięci panelu. Z internetem są kopią ostatnich odczytów z bazy, a bez internetu
/// panel zmienia je sam, według tych samych reguł co funkcje `panel_*` w bazie (migracja 0130 wykona je potem w bazie).
class OrderBook {
  OrderBook(this.lookup, {DateTime Function()? clock}) : clock = clock ?? DateTime.now;

  final OfflineLookup lookup;
  final DateTime Function() clock;

  final Map<String, Json> orders = {};

  /// Zmiany już uwzględnione w [orders] (po ponownym uruchomieniu nie liczą się drugi raz).
  final Set<String> applied = {};

  /// Paragony z tego komputera bez internetu: rachunek → czy wydrukowany.
  final Map<String, bool> receipts = {};

  static const _hidden = {'draft', 'awaiting_payment'};

  // ── Zapis i odczyt z pliku ──────────────────────────────────────────────────────────────────────────────────────

  Json toJson() {
    // Dawno zamknięte rachunki nie są już potrzebne.
    final limit = clock().subtract(const Duration(hours: 36));
    orders.removeWhere((_, o) => o['_local'] != true && (_at(o['closed_at'])?.isBefore(limit) ?? false));
    return {'orders': orders.values.toList(), 'applied': applied.toList(), 'receipts': receipts};
  }

  void load(Json json) {
    orders
      ..clear()
      ..addEntries([
        for (final o in json['orders'] as List? ?? const []) MapEntry((o as Json)['id'] as String, _editable(o)),
      ]);
    applied
      ..clear()
      ..addAll([for (final k in json['applied'] as List? ?? const []) '$k']);
    receipts
      ..clear()
      ..addAll({for (final e in (json['receipts'] as Map? ?? const {}).entries) '${e.key}': e.value == true});
  }

  /// Wszystko jest już w bazie: kolejny odczyt zastąpi lokalne dane.
  void settle() {
    applied.clear();
    receipts.clear();
    for (final o in orders.values) {
      o.remove('_local');
    }
  }

  // ── Kopia odczytów z bazy ───────────────────────────────────────────────────────────────────────────────────────

  void remember(OrderQuery query, List<dynamic> rows) {
    final restaurant = query.restaurantId;
    if (query.isItems) {
      _rememberItems(query, rows);
      return;
    }
    final ids = <String>{};
    for (final row in rows) {
      final o = _editable(row as Json);
      final id = o['id'] as String;
      ids.add(id);
      final old = orders[id];
      // Historia i wyszukiwanie: stare rachunki zostają w zapisanych odczytach, a nie tutaj.
      if (old == null && (query.kind == OrderList.history || query.kind == OrderList.byIds)) continue;
      if (o['order_items'] is List && old != null) _keepNames(old, o);
      // Ekran kuchni pobiera same telefony dzisiejszych zamówień: to jeszcze nie cały rachunek.
      final partial = query.kind == OrderList.phones && (old == null || old['_partial'] == true);
      orders[id] = {
        ...?old,
        ...o,
        '_r': restaurant ?? old?['_r'],
        if (query.kind == OrderList.open) ...{'kind': 'dine_in', 'status': 'open'},
        if (query.kind == OrderList.drafts) 'status': 'open',
        if (query.kind == OrderList.takeaway) 'status': _takeawayStatus(o),
        '_partial': partial,
      };
    }
    orders.removeWhere((id, o) {
      if (o['_r'] != restaurant || ids.contains(id) || o['_local'] == true) return false;
      final open = o['status'] == 'open';
      final dineIn = o['kind'] == 'dine_in';
      return switch (query.kind) {
        OrderList.open => dineIn && open,
        OrderList.drafts => o['fulfillment'] == 'draft',
        OrderList.takeaway => !dineIn && open && !_hidden.contains(o['fulfillment']),
        OrderList.unclosed => open,
        OrderList.phones => o['_partial'] == true && _items(o).isEmpty,
        _ => false,
      };
    });
  }

  static String _takeawayStatus(Json o) => switch (o['fulfillment']) {
    'delivered' => 'paid',
    'cancelled' || 'rejected' => 'cancelled',
    _ => 'open',
  };

  /// Ekran kuchni i kompletowania czyta same pozycje. Komputer, który ma tylko kuchnię, zna rachunki z tych wierszy.
  void _rememberItems(OrderQuery query, List<dynamic> rows) {
    final seen = <String>{};
    for (final raw in rows) {
      final row = _editable(raw as Json);
      final orderId = row['order_id'] as String;
      final embedded = row.remove('orders') as Json? ?? {};
      final id = row['id'] as String;
      seen.add(id);
      final order = orders.putIfAbsent(orderId, () => {'id': orderId, '_partial': true, 'order_items': <Json>[]});
      order.addAll({...embedded, '_r': query.restaurantId});
      final items = _items(order);
      final at = items.indexWhere((i) => i['id'] == id);
      if (at < 0) {
        items.add(row);
      } else {
        items[at] = {...items[at], ...row};
      }
    }
    for (final o in orders.values) {
      if (o['_partial'] != true || o['_r'] != query.restaurantId || o['_local'] == true) continue;
      _items(o).removeWhere((i) => query.statuses.contains(i['status']) && !seen.contains(i['id']));
    }
    orders.removeWhere((_, o) => o['_partial'] == true && _items(o).isEmpty && o['customer_phone'] == null);
  }

  /// `order_items(*)` nie ma imienia kelnera ani znacznika kuchni, które są w odczycie kuchni.
  void _keepNames(Json old, Json next) {
    final before = {for (final i in _items(old)) i['id']: i};
    for (final i in _items(next)) {
      final b = before[i['id']];
      if (b == null) continue;
      if (b['member'] != null) i.putIfAbsent('member', () => b['member']);
      if (b['menu_items'] != null) i.putIfAbsent('menu_items', () => b['menu_items']);
    }
  }

  // ── Odpowiedzi na odczyty ───────────────────────────────────────────────────────────────────────────────────────

  /// Wiersze takie, jakie oddałaby baza. [cached]: ostatnia odpowiedź na to samo pytanie (historia).
  /// Null: tego panel bez internetu nie wie.
  List<Json>? answer(OrderQuery query, {List<dynamic>? cached}) {
    final all = orders.values.where((o) => query.restaurantId == null || o['_r'] == query.restaurantId);
    List<Json> sorted(Iterable<Json> rows, [String by = 'opened_at']) =>
        rows.toList()..sort((a, b) => _compare(a[by], b[by]));
    bool within(Object? value) {
      final at = _at(value);
      if (at == null) return false;
      return !(query.from != null && at.isBefore(query.from!)) && !(query.to != null && !at.isBefore(query.to!));
    }

    switch (query.kind) {
      case OrderList.open:
        return sorted(all.where((o) => o['kind'] == 'dine_in' && o['status'] == 'open' && o['_partial'] != true));
      case OrderList.drafts:
        return sorted(all.where((o) => o['fulfillment'] == 'draft' && o['status'] == 'open' && o['_partial'] != true));
      case OrderList.takeaway:
        return sorted(
          all.where(
            (o) =>
                o['kind'] != 'dine_in' &&
                o['_partial'] != true &&
                !_hidden.contains(o['fulfillment']) &&
                (o['closed_at'] == null || within(o['closed_at'])),
          ),
        );
      case OrderList.phones:
        return sorted(
          all.where(
            (o) =>
                o['kind'] != 'dine_in' &&
                o['customer_phone'] != null &&
                o['opened_at'] != null &&
                !const {'draft', 'awaiting_payment', 'rejected', 'cancelled'}.contains(o['fulfillment']) &&
                within(o['opened_at']),
          ),
        );
      case OrderList.unclosed:
        return sorted(all.where((o) => o['status'] == 'open' && o['_partial'] != true));
      case OrderList.history:
        final known = {for (final o in all) o['id']};
        final past = query.to != null && query.to!.isBefore(clock().subtract(const Duration(hours: 24)));
        if (cached == null && past) return null;
        return sorted([
          for (final r in cached ?? const <dynamic>[])
            if (!known.contains((r as Json)['id'])) r,
          ...all.where((o) => const {'paid', 'cancelled'}.contains(o['status']) && within(o['closed_at'])),
        ], 'closed_at').reversed.toList();
      case OrderList.byIds:
        final rows = [
          for (final id in query.ids)
            if (orders[id] case final o? when o['_partial'] != true) o,
        ];
        return rows.length == query.ids.length ? rows : null;
      case OrderList.kitchen || OrderList.serving:
        final rows = <Json>[
          for (final o in all)
            if (o['status'] == 'open')
              for (final i in _items(o))
                if (query.statuses.contains(i['status']) && within(i['sent_at'])) _itemRow(o, i),
        ];
        return rows..sort((a, b) => _compare(a['sent_at'], b['sent_at']));
    }
  }

  Json _itemRow(Json order, Json item) => {
    ...item,
    'menu_items':
        item['menu_items'] ??
        {'show_in_kitchen': lookup.menuItem('${item['menu_item_id']}')?['show_in_kitchen'] ?? true},
    'member': item['member'] ?? _named(item['created_by_member']),
    'orders': {
      for (final e in order.entries)
        if (e.key != 'order_items') e.key: e.value,
      'opener': order['opener'] ?? _named(order['opened_by_member']),
    },
  };

  Json? _named(Object? memberId) {
    final name = memberId is String ? lookup.memberName(memberId) : null;
    return name == null ? null : {'name': name};
  }

  /// Kwota do zapłaty, tak jak `panel_order_due`.
  Json due(String orderId) {
    final o = _order(orderId);
    return _due(o, _total(o));
  }

  /// Opłacone rachunki z tego komputera bez paragonu (`panel_fiscal_pending`).
  List<String> pendingReceipts(String restaurantId, DateTime since) => [
    for (final o in orders.values)
      if (o['_local'] == true &&
          o['_r'] == restaurantId &&
          o['status'] == 'paid' &&
          !receipts.containsKey(o['id']) &&
          !(_at(o['closed_at'])?.isBefore(since) ?? true))
        o['id'] as String,
  ];

  /// Podsumowanie dnia z ostatniego odczytu ([base] z chwili [readAt]) razem z rachunkami zamkniętymi później na tym
  /// komputerze, do końca dnia [to]. Te same zasady co `private.day_summary`.
  Json daySummary(String restaurantId, Json base, DateTime readAt, {DateTime? to}) {
    final sum = {...base};
    void add(String key, num value) => sum[key] = ((sum[key] as num?) ?? 0) + value;
    final bills = <String>{};
    for (final o in orders.values) {
      final closed = _at(o['closed_at']);
      if (o['_r'] != restaurantId || o['_partial'] == true || closed == null || !closed.isAfter(readAt)) continue;
      if (to != null && !closed.isBefore(to)) continue;
      if (o['status'] == 'cancelled') add('cancelled', 1);
      if (o['status'] != 'paid') continue;
      final gross = _total(o);
      final fee = _int(o['delivery_fee_grosze']);
      final discount = _int(o['discount_grosze']);
      final total = gross + fee - discount;
      final net = _items(o).where((i) => i['status'] != 'cancelled').fold<double>(
        0,
        (s, i) => s + _int(i['unit_price_grosze']) * _int(i['quantity'], 1) * 100 / (100 + _int(i['vat_rate'], 8)),
      );
      final takeaway = o['kind'] != 'dine_in';
      add('revenue', total);
      if (gross + fee > 0) add('revenue_net', ((net + fee * 100 / 108) * total / (gross + fee)).round());
      add('orders', 1);
      if (total > 0 && bills.add('${o['kind']}:${o['table_id'] ?? o['id']}:${o['opened_at']}')) add('orders_net', 1);
      add(takeaway ? 'takeaway' : 'dine_in', 1);
      if (discount > 0) {
        add('discounts', discount);
        add('discounts_count', 1);
      }
      void paid(String method, int amount, int tip) {
        add(method, amount);
        add('tips', tip);
        if (method == 'cash' || method == 'card') add('tips_$method', tip);
        if (method == 'card_online' && takeaway) add('takeaway_online', amount);
      }

      final deposit = _int(o['deposit_grosze']);
      if (deposit > 0) {
        add('deposits', deposit);
        paid('card_online', deposit, 0);
      }
      final online = o['payment_choice'] == 'card_online';
      if (takeaway && online) add('takeaway_online_count', 1);
      final payments = o['order_payments'] as List? ?? const [];
      for (final p in payments) {
        paid('${(p as Json)['method']}', _int(p['amount_grosze']), _int(p['tip_grosze']));
      }
      if (payments.isEmpty) {
        final method = o['payment_method'];
        paid(online ? 'card_online' : (method == 'cash' || method == 'card' ? '$method' : 'other'), total, _int(o['tip_grosze']));
      }
    }
    return sum;
  }

  // ── Zmiany ──────────────────────────────────────────────────────────────────────────────────────────────────────

  static const calls = {
    'panel_open_order',
    'panel_add_order_item',
    'panel_update_order_item',
    'panel_send_order',
    'panel_set_order_guests',
    'panel_set_items_guest',
    'panel_cancel_order',
    'panel_move_order',
    'panel_kitchen_set',
    'panel_kitchen_units',
    'panel_serve_items',
    'panel_settle_order',
    'panel_pay_items',
    'panel_takeaway_create',
    'panel_takeaway_update',
    'panel_takeaway_submit',
    'panel_takeaway_accept',
    'panel_takeaway_reject',
    'panel_takeaway_discard',
    'panel_takeaway_ready',
    'panel_takeaway_handed',
    'panel_takeaway_finish',
    'panel_takeaway_cancel',
    'panel_takeaway_assign',
    'panel_takeaway_edit',
    'panel_takeaway_merge',
    'panel_takeaway_split',
    'panel_courier_returned',
    'panel_delivery_problem_resolve',
    'panel_fiscal_claim',
    'panel_fiscal_done',
    'panel_fiscal_release',
  };

  /// Wykonuje zmianę na lokalnych rachunkach i oddaje to samo, co oddałaby baza. [local]: zmiana bez internetu
  /// (inaczej to kopia zmiany, którą baza już zapisała). Rzuca [OfflineRefusal], gdy baza też by odmówiła.
  Object? apply(OfflineOp op, {bool local = true}) {
    if (applied.contains(op.key)) return null;
    final result = _Change(this, op, local).run();
    if (local) applied.add(op.key);
    return result;
  }

  /// Zmiana, którą baza właśnie zapisała. Kopia ma ją od razu, zanim panel pobierze rachunki od nowa.
  void mirror(OfflineOp op, Object? answer) {
    try {
      final result = apply(op, local: false);
      final id = answer is Map ? answer['id'] ?? answer['order_id'] : answer;
      // Baza oddała inny rachunek (np. stolik miał już otwarty): własna kopia byłaby drugim rachunkiem.
      if (id is String && id != op.key && op.fn != 'panel_takeaway_merge') orders.remove(op.key);
      if (result is Map && answer is Map && answer['number'] != null) orders[op.key]?['number'] = answer['number'];
    } on OfflineRefusal {
      // Kopia nie zna tego rachunku. Następny odczyt i tak przyniesie dane z bazy.
    }
  }

  /// Następny numer zamówienia na wynos w dniu [at], tak jak liczy go baza.
  int nextNumber(String restaurantId, DateTime at) {
    final day = at.toLocal();
    var top = 0;
    for (final o in orders.values) {
      if (o['_r'] != restaurantId || o['kind'] == 'dine_in') continue;
      final opened = _at(o['opened_at'])?.toLocal();
      if (opened == null || opened.year != day.year || opened.month != day.month || opened.day != day.day) continue;
      final n = (o['number'] as num?)?.toInt() ?? 0;
      if (n > top) top = n;
    }
    return top + 1;
  }

  Json _order(Object? id) => orders['$id'] ?? (throw const OfflineRefusal('Nie znaleziono rachunku na tym komputerze.'));

  static int _total(Json o) => _items(o)
      .where((i) => i['status'] != 'cancelled')
      .fold(0, (sum, i) => sum + _int(i['unit_price_grosze']) * _int(i['quantity'], 1));

  /// Rabat i zadatek: [total] to kwota pozycji, [basis] cały rachunek (minimalna kwota kodu liczy się od całości).
  Json _due(Json o, int total, [int? basis]) {
    final cached = lookup.due(o['id'] as String);
    final reservationId = o['reservation_id'] as String?;
    final r = reservationId == null ? null : lookup.reservation(reservationId);
    final whole = basis ?? total;

    var discount = 0;
    int? percent;
    int? min;
    int? missing;
    String? label;
    String? kind;
    final cachedLabel = cached?['discount_label'] as String?;
    if (cachedLabel != null) {
      label = cachedLabel;
      min = _intOrNull(cached!['discount_min']);
      percent = _intOrNull(cached['discount_percent']);
      kind = percent != null ? 'percent' : 'amount';
      final value = percent ?? _labelGrosze(cachedLabel) ?? _int(cached['discount']);
      discount = percent != null ? _share(total, percent) : (value < total ? value : total);
    } else if (cached?['discount_missing'] != null) {
      min = _int(cached!['discount_min']);
      if (whole >= min) {
        throw const OfflineRefusal('Rabat z kodu policzy dopiero baza. Zamknij ten rachunek, gdy wróci internet.');
      }
    } else if (cached == null && r?['discount_kind'] != null) {
      kind = r!['discount_kind'] as String;
      final value = _int(r['discount_value']);
      if (kind == 'percent') {
        percent = value;
        label = '${r['discount_code']} (−$value%)';
        discount = _share(total, value);
      } else {
        label = '${r['discount_code']} (−${(value / 100).toStringAsFixed(2).replaceAll('.', ',')} zł)';
        discount = value < total ? value : total;
      }
    }
    if (min != null && whole < min) {
      missing = min - whole;
      discount = 0;
      label = null;
      percent = null;
      kind = null;
    }
    final paidDeposit = r?['deposit_status'] == 'paid' ? _int(r!['deposit_grosze']) : _int(cached?['deposit']);
    final after = total - discount;
    final deposit = paidDeposit < after ? paidDeposit : after;
    return {
      'total': total,
      'discount': discount,
      'discount_label': label,
      'discount_percent': percent,
      'discount_kind': kind,
      'discount_code': cached?['discount_code'],
      'reservation_code': cached?['reservation_code'] ?? r?['discount_code'],
      'discount_min': min,
      'discount_missing': missing,
      'deposit': deposit,
      'due': after - deposit,
    };
  }

  static int _share(int total, int percent) => (total * percent / 100).round();

  /// Kwota z opisu rabatu, np. „LATO (−20,00 zł)” → 2000.
  static int? _labelGrosze(String label) {
    final m = RegExp(r'−(\d+),(\d\d) zł').firstMatch(label);
    return m == null ? null : int.parse(m.group(1)!) * 100 + int.parse(m.group(2)!);
  }
}

/// Jedna zmiana na rachunkach. Nazwy i reguły jak w funkcjach `panel_*`.
class _Change {
  _Change(this.book, this.op, this.local) : at = op.at.toUtc().toIso8601String();

  final OrderBook book;
  final OfflineOp op;
  final bool local;
  final String at;

  Json get a => op.args;
  OfflineLookup get lookup => book.lookup;

  Object? run() => switch (op.fn) {
    'panel_open_order' => _open(),
    'panel_add_order_item' => _add(),
    'panel_update_order_item' => _update(),
    'panel_send_order' => _send(),
    'panel_set_order_guests' => _guests(),
    'panel_set_items_guest' => _itemsGuest(),
    'panel_cancel_order' => _cancel(),
    'panel_move_order' => _move(),
    'panel_kitchen_set' => _kitchenSet(),
    'panel_kitchen_units' => _kitchenUnits(),
    'panel_serve_items' => _serve(),
    'panel_settle_order' => _settle(_open_(a['p_order_id'])),
    'panel_pay_items' => _payItems(),
    'panel_takeaway_create' => _create(),
    'panel_takeaway_update' => _customer(),
    'panel_takeaway_submit' => _submit(),
    'panel_takeaway_accept' => _accept(),
    'panel_takeaway_reject' => _reject(),
    'panel_takeaway_discard' => _discard(),
    'panel_takeaway_ready' => _ready(),
    'panel_takeaway_handed' => _handed(),
    'panel_takeaway_finish' => _finish(),
    'panel_takeaway_cancel' => _cancelTakeaway(),
    'panel_takeaway_assign' => _assign(),
    'panel_takeaway_edit' => _edit(),
    'panel_takeaway_merge' => _merge(),
    'panel_takeaway_split' => _split(),
    'panel_courier_returned' => _returned(),
    'panel_delivery_problem_resolve' => _resolve(),
    'panel_fiscal_claim' => _claim(),
    'panel_fiscal_done' => _printed(),
    'panel_fiscal_release' => _release(),
    _ => throw const OfflineRefusal('Tego bez internetu nie zapiszę.'),
  };

  Never _refuse(String message) => throw OfflineRefusal(message);

  void _touch(Json o) {
    if (local) o['_local'] = true;
  }

  Json _open_(Object? id) {
    final o = book._order(id);
    if (o['status'] != 'open') _refuse('Ten rachunek jest już zamknięty.');
    return o;
  }

  (Json, Json) _item(Object? id) {
    for (final o in book.orders.values) {
      for (final i in _items(o)) {
        if (i['id'] == id) return (o, i);
      }
    }
    _refuse('Nie znaleziono pozycji.');
  }

  // ── Rachunek na sali ────────────────────────────────────────────────────────────────────────────────────────────

  Object _open() {
    final table = a['p_table_id'] as String;
    final guests = _intOrNull(a['p_guests']);
    for (final o in book.orders.values) {
      if (o['table_id'] != table || o['status'] != 'open' || o['kind'] != 'dine_in') continue;
      if (guests != null && o['guests'] == null) {
        o['guests'] = guests;
        o['guests_skipped'] = false;
        _touch(o);
      }
      return o['id'] as String;
    }
    if (book.orders.containsKey(op.key)) return op.key;
    final r = lookup.reservationAt(table, op.at);
    final party = _intOrNull(r?['party_size']);
    final o = <String, dynamic>{
      'id': op.key,
      '_r': a['p_restaurant_id'],
      'kind': 'dine_in',
      'status': 'open',
      'table_id': table,
      'reservation_id': r?['id'],
      'note': null,
      'number': null,
      'fulfillment': null,
      'opened_at': at,
      'closed_at': null,
      'guests': guests ?? party,
      'guests_skipped': a['p_skip_guests'] == true && guests == null && party == null,
      'opened_by_member': a['p_member_id'],
      'opener': book._named(a['p_member_id']),
      'discount_grosze': 0,
      'deposit_grosze': 0,
      'tip_grosze': 0,
      'delivery_fee_grosze': 0,
      'order_items': <Json>[],
      'order_payments': <Json>[],
    };
    _touch(o);
    book.orders[op.key] = o;
    return op.key;
  }

  Object _add() {
    final o = _open_(a['p_order_id']);
    final items = _items(o);
    if (items.any((i) => i['id'] == op.key)) return op.key;
    final dish = lookup.menuItem('${a['p_menu_item_id']}');
    if (dish == null) _refuse('Tego dania nie ma w menu zapisanym na tym komputerze.');
    if (dish['available'] == false) _refuse('Ta pozycja jest chwilowo niedostępna.');
    final quantity = _int(a['p_quantity'], 1);
    if (quantity < 1 || quantity > 99) _refuse('Ilość od 1 do 99.');

    var price = _int(dish['price_grosze']);
    String? variant;
    final variants = dish['variants'] as List? ?? const [];
    if (variants.isNotEmpty) {
      final v = variants.cast<Json>().where((v) => v['name'] == a['p_variant']).firstOrNull;
      if (v == null) _refuse('Wybierz wariant pozycji „${dish['name']}”.');
      price = _int(v['price_grosze']);
      variant = v['name'] as String;
    }
    final addons = <Json>[];
    for (final name in a['p_addons'] as List? ?? const []) {
      final option = (dish['addons'] as List? ?? const []).cast<Json>().where((x) => x['name'] == name).firstOrNull;
      if (option == null) _refuse('Pozycja „${dish['name']}” nie ma dodatku „$name”.');
      price += _int(option['price_grosze']);
      addons.add(option);
    }
    final note = (a['p_note'] as String?)?.trim() ?? '';
    items.add({
      'id': op.key,
      'order_id': o['id'],
      'restaurant_id': o['_r'],
      'menu_item_id': dish['id'],
      'name': dish['name'],
      'variant': variant,
      'addons': addons,
      'unit_price_grosze': price,
      'vat_rate': _int(dish['vat_rate'], 8),
      'quantity': quantity,
      'note': note.isEmpty ? null : note,
      'course': _int(a['p_course'], 1).clamp(1, 5),
      'status': 'new',
      'created_at': at,
      'created_by_member': a['p_member_id'],
      'member': book._named(a['p_member_id']),
      'menu_items': {'show_in_kitchen': dish['show_in_kitchen'] ?? true},
      'changes': a['p_changes'] ?? const [],
      'guest_no': a['p_guest'],
      'kitchen_done': 0,
      'sent_at': null,
      'ready_at': null,
      'recalled_at': null,
      'served_at': null,
      'cancelled_at': null,
    });
    _touch(o);
    return op.key;
  }

  Object? _update() {
    final (o, i) = _item(a['p_item_id']);
    if (o['status'] != 'open') _refuse('Ten rachunek jest już zamknięty.');
    final status = a['p_status'] as String?;
    _touch(o);
    if (status == 'cancelled' && i['status'] == 'new') {
      _items(o).remove(i);
      return null;
    }
    if (_intOrNull(a['p_quantity']) case final q?) {
      if (i['status'] != 'new') _refuse('Ilość zmienisz tylko przed wysłaniem na kuchnię.');
      if (q < 1 || q > 99) _refuse('Ilość od 1 do 99.');
      i['quantity'] = q;
    }
    if (a['p_note'] case final String note) i['note'] = note.trim().isEmpty ? null : note.trim();
    if (status != null) {
      if (status == 'sent') i['sent_at'] ??= at;
      _status(i, status);
    }
    return null;
  }

  void _status(Json i, String status) {
    if (status == 'served' && i['status'] != 'served') i['served_at'] = at;
    if (status != 'served') i['served_at'] = null;
    if (status == 'cancelled' && i['status'] != 'cancelled') i['cancelled_at'] = at;
    if (status != 'cancelled') i['cancelled_at'] = null;
    i['status'] = status;
  }

  /// Pozycja trafia do kuchni albo od razu jest gotowa (danie bez kuchni, lokal bez zakładki Kuchnia).
  void _toKitchen(Json o, Json i, String sentAt) {
    final cooked = lookup.menuItem('${i['menu_item_id']}')?['show_in_kitchen'] ?? (i['menu_items'] as Map?)?['show_in_kitchen'];
    i['sent_at'] = sentAt;
    if (cooked == false) {
      _status(i, 'ready');
    } else if (lookup.kitchenRemoved('${o['_r']}')) {
      i['ready_at'] ??= at;
      _status(i, 'ready');
    } else {
      _status(i, 'sent');
    }
  }

  Object _send() {
    final o = _open_(a['p_order_id']);
    final fresh = _items(o).where((i) => i['status'] == 'new').toList();
    for (final i in fresh) {
      _toKitchen(o, i, at);
    }
    _touch(o);
    return fresh.length;
  }

  Object? _guests() {
    final guests = _int(a['p_guests']);
    if (guests < 1 || guests > 99) _refuse('Liczba gości od 1 do 99.');
    final o = book._order(a['p_order_id']);
    o['guests'] = guests;
    o['guests_skipped'] = false;
    _touch(o);
    return null;
  }

  Object? _itemsGuest() {
    for (final id in a['p_item_ids'] as List) {
      final (o, i) = _item(id);
      if (o['status'] != 'open') _refuse('Ten rachunek jest już zamknięty.');
      i['guest_no'] = a['p_guest'];
      _touch(o);
    }
    return null;
  }

  void _close(Json o, String status) {
    o['status'] = status;
    o['closed_at'] = at;
    o['closed_by_member'] = a['p_member_id'];
    _touch(o);
  }

  void _setAll(Json o, Set<String> from, String to) {
    for (final i in _items(o)) {
      if (from.contains(i['status'])) _status(i, to);
    }
  }

  Object? _cancel() {
    final o = _open_(a['p_order_id']);
    _setAll(o, const {'new', 'sent', 'ready', 'served'}, 'cancelled');
    _close(o, 'cancelled');
    return null;
  }

  Object? _move() {
    final o = _open_(a['p_order_id']);
    final table = a['p_table_id'];
    if (book.orders.values.any((x) => x != o && x['table_id'] == table && x['status'] == 'open')) {
      _refuse('Przy tym stoliku jest już otwarty rachunek.');
    }
    o['table_id'] = table;
    _touch(o);
    return null;
  }

  // ── Kuchnia i wydawanie ─────────────────────────────────────────────────────────────────────────────────────────

  Object _kitchenSet() {
    final done = a['p_done'] == true;
    var count = 0;
    for (final id in a['p_item_ids'] as List) {
      final (o, i) = _item(id);
      if (o['status'] != 'open' || i['status'] != (done ? 'sent' : 'ready')) continue;
      _status(i, done ? 'ready' : 'sent');
      i['ready_at'] = done ? at : null;
      i['recalled_at'] = done ? null : at;
      i['kitchen_done'] = done ? i['quantity'] : 0;
      _touch(o);
      count++;
    }
    return count;
  }

  Object _kitchenUnits() {
    var count = 0;
    for (final change in (a['p_changes'] as List).cast<Json>()) {
      final delta = _int(change['delta']);
      if (delta == 0) continue;
      final (o, i) = _item(change['id']);
      final status = i['status'];
      if (o['status'] != 'open' || status != 'sent' && status != 'ready') continue;
      final quantity = _int(i['quantity'], 1);
      final done = _int(i['kitchen_done']);
      final current = status == 'ready' ? quantity : (done < quantity - 1 ? done : quantity - 1);
      final next = (current + delta).clamp(0, quantity);
      if (next == current) continue;
      if (next >= quantity) {
        _status(i, 'ready');
        i['ready_at'] = at;
        i['recalled_at'] = null;
      } else if (status == 'ready') {
        _status(i, 'sent');
        i['ready_at'] = null;
        i['recalled_at'] = at;
      }
      i['kitchen_done'] = next;
      _touch(o);
      count++;
    }
    return count;
  }

  Object _serve() {
    final undo = a['p_undo'] == true;
    var count = 0;
    for (final id in a['p_item_ids'] as List) {
      final (o, i) = _item(id);
      if (o['status'] != 'open' || o['kind'] != 'dine_in' || i['status'] != (undo ? 'served' : 'ready')) continue;
      _status(i, undo ? 'ready' : 'served');
      _touch(o);
      count++;
    }
    return count;
  }

  // ── Płatność ────────────────────────────────────────────────────────────────────────────────────────────────────

  static String _money(int grosze) => (grosze / 100).toStringAsFixed(2).replaceAll('.', ',');

  /// Zapisuje płatności i oddaje napiwki. Suma musi zgadzać się z kwotą, tak jak w bazie.
  int _pay(Json o, int due) {
    final payments = (a['p_payments'] as List? ?? const []).cast<Json>();
    if (payments.isEmpty) _refuse('Wybierz, jak gość płaci.');
    var sum = 0;
    var tips = 0;
    for (final p in payments) {
      final amount = _int(p['amount']);
      final tip = _int(p['tip']);
      final received = _intOrNull(p['received']);
      if (received != null && received < amount + tip) {
        _refuse('Otrzymano za mało: ${_money(received)} zł, a powinno być co najmniej ${_money(amount + tip)} zł.');
      }
      sum += amount;
      tips += tip;
    }
    if (sum != due) _refuse('Płatności dają ${_money(sum)}, a do zapłaty jest ${_money(due)} zł.');
    o['order_payments'] = [
      for (final p in payments)
        <String, dynamic>{
          'method': p['method'],
          'amount_grosze': _int(p['amount']),
          'tip_grosze': _int(p['tip']),
          'received_grosze': p['received'],
        },
    ];
    final methods = {for (final p in payments) p['method'] as String};
    o['payment_method'] = methods.length == 1 ? methods.first : 'other';
    o['tip_grosze'] = tips;
    return tips;
  }

  Object _settle(Json o) {
    final total = OrderBook._total(o);
    if (total == 0) _refuse('Rachunek jest pusty. Anuluj go zamiast zamykać.');
    final due = book._due(o, total);
    final tips = _pay(o, due['due'] as int);
    _setAll(o, const {'new', 'sent', 'ready'}, 'served');
    o['discount_grosze'] = due['discount'];
    o['discount_label'] = due['discount_label'];
    o['deposit_grosze'] = due['deposit'];
    _close(o, 'paid');
    return {
      'total': total,
      'discount': due['discount'],
      'deposit': due['deposit'],
      'due': due['due'],
      'tip': tips,
    };
  }

  Object _payItems() {
    final o = _open_(a['p_order_id']);
    if (book.orders.containsKey(op.key)) return {'order_id': op.key};
    final picked = [
      for (final s in (a['p_items'] as List).cast<Json>())
        (
          _items(o).where((i) => i['id'] == s['id'] && i['status'] != 'cancelled').firstOrNull ??
              _refuse('Pozycji nie ma już na rachunku.'),
          _int(s['quantity']),
        ),
    ];
    if (picked.isEmpty) _refuse('Wybierz pozycje, za które gość płaci.');
    var part = 0;
    for (final (i, q) in picked) {
      if (q < 1 || q > _int(i['quantity'], 1)) _refuse('Nieprawidłowa ilość pozycji „${i['name']}”.');
      part += _int(i['unit_price_grosze']) * q;
    }
    final left = OrderBook._total(o) - part;
    if (left <= 0) return _settle(o);

    // Rabat procentowy liczy się od części, kwotowy i zadatek zostają na resztę rachunku.
    final due = book._due(o, part, part + left);
    final discount = due['discount_kind'] == 'percent' ? due['discount'] as int : 0;
    final paid = <String, dynamic>{
      for (final e in o.entries)
        if (e.key != 'order_items') e.key: e.value,
      'id': op.key,
      'note': 'Część rachunku',
      'order_items': <Json>[],
      'guests': null,
      'guests_skipped': false,
      'deposit_grosze': 0,
      'discount_grosze': discount,
      'discount_label': discount > 0 ? due['discount_label'] : null,
    };
    final tips = _pay(paid, part - discount);
    for (final (i, q) in picked) {
      final quantity = _int(i['quantity'], 1);
      if (q == quantity) {
        _items(o).remove(i);
        i['order_id'] = op.key;
        _items(paid).add(i);
      } else {
        i['quantity'] = quantity - q;
        _items(paid).add({...i, 'id': newOfflineId(), 'order_id': op.key, 'quantity': q});
      }
    }
    _setAll(paid, const {'new', 'sent', 'ready'}, 'served');
    book.orders[op.key] = paid;
    _close(paid, 'paid');
    _touch(o);
    return {'total': part, 'discount': discount, 'due': part - discount, 'tip': tips, 'left': left, 'order_id': op.key};
  }

  // ── Na wynos i dostawy ──────────────────────────────────────────────────────────────────────────────────────────

  Json _takeaway(Object? id, Set<String> stages, String refusal) {
    final o = book._order(id);
    if (o['kind'] == 'dine_in') _refuse('Nie znaleziono zamówienia.');
    if (!stages.contains(o['fulfillment'])) _refuse(refusal);
    return o;
  }

  /// Dane klienta z formularza, z tymi samymi wymaganiami co w bazie.
  Json _customerFields(String kind, Json c) {
    String? text(String key) {
      final v = (c[key] as String?)?.trim() ?? '';
      return v.isEmpty ? null : v;
    }

    final name = text('name');
    final company = text('company');
    final phone = text('phone');
    if (name == null && company == null) _refuse('Podaj imię i nazwisko albo nazwę lokalu.');
    if ((phone ?? '').replaceAll(RegExp(r'\D'), '').length < 9) _refuse('Podaj numer telefonu (co najmniej 9 cyfr).');
    final delivery = kind == 'delivery';
    final street = delivery ? text('street') : null;
    final house = delivery ? text('house') : null;
    final city = delivery ? text('city') : null;
    if (delivery && (street == null || house == null || city == null)) {
      _refuse('Podaj ulicę, numer domu albo lokalu i miasto.');
    }
    final paid = c['paid'] == true;
    return {
      'customer_name': name ?? company,
      'customer_company': company,
      'customer_nip': text('nip'),
      'customer_phone': phone,
      'address_street': street,
      'address_house': house,
      'address_city': city,
      'delivery_address': delivery ? '$street $house, $city' : null,
      'delivery_note': text('note'),
      'staff_note': text('staff_note'),
      'address_note': delivery ? text('address_note') : null,
      'payment_choice': paid ? 'prepaid' : (c['payment'] == 'card_on_delivery' ? 'card_on_delivery' : 'cash'),
      'payment_status': paid ? 'paid' : 'unpaid',
    };
  }

  Object _create() {
    final kind = a['p_kind'] as String;
    final restaurant = a['p_restaurant_id'] as String;
    final number = op.number ?? book.nextNumber(restaurant, op.at);
    if (!book.orders.containsKey(op.key)) {
      final customer = a['p_customer'] as Json;
      final o = <String, dynamic>{
        'id': op.key,
        '_r': restaurant,
        'kind': kind,
        'number': number,
        'status': 'open',
        'fulfillment': 'draft',
        'opened_at': at,
        'closed_at': null,
        ..._customerFields(kind, customer),
        'delivery_fee_grosze': kind == 'delivery' ? lookup.deliveryFee(restaurant) : 0,
        'discount_grosze': 0,
        'deposit_grosze': 0,
        'tip_grosze': 0,
        'payment_test': false,
        'scheduled_for': _scheduled(customer),
        'opened_by_member': a['p_member_id'],
        'opener': book._named(a['p_member_id']),
        'delivery_problems': const [],
        'order_items': <Json>[],
        'order_payments': <Json>[],
      };
      _touch(o);
      book.orders[op.key] = o;
    }
    return {'id': op.key, 'number': number};
  }

  Object? _scheduled(Json customer) {
    final when = customer['scheduled_for'] as String?;
    if (when == null || when.isEmpty) return null;
    if (!DateTime.parse(when).isAfter(op.at)) _refuse('Wybierz godzinę, która jeszcze nie minęła.');
    return when;
  }

  Object? _customer() {
    final o = _takeaway(a['p_order_id'], const {'draft', 'placed', 'accepted', 'ready'}, 'Zamówienie wyjechało już z lokalu.');
    if (o['guest_id'] != null) _refuse('Dane zamówienia z aplikacji Table zmienia gość.');
    final customer = a['p_customer'] as Json;
    o.addAll(_customerFields(o['kind'] as String, customer));
    if (customer.containsKey('scheduled_for')) {
      o['scheduled_for'] = _scheduled(customer);
      if (o['fulfillment'] == 'accepted') _plan(o, null);
    }
    _touch(o);
    return null;
  }

  /// Godzina wejścia do kuchni i obiecana godzina, tak jak `private.takeaway_plan`.
  void _plan(Json o, int? minutes) {
    final scheduled = _at(o['scheduled_for']);
    final lead = lookup.kitchenLead('${o['_r']}', '${o['kind']}');
    final start = scheduled?.subtract(Duration(minutes: lead));
    final later = start != null && start.isAfter(op.at) ? start.toUtc().toIso8601String() : null;
    for (final i in _items(o)) {
      if (i['status'] == 'new') {
        _toKitchen(o, i, later ?? at);
      } else if (o['kitchen_at'] != null && (i['status'] == 'sent' || i['status'] == 'ready')) {
        i['sent_at'] = later ?? at;
      }
    }
    o['kitchen_at'] = later;
    o['promised_at'] = scheduled != null && scheduled.isAfter(op.at)
        ? o['scheduled_for']
        : op.at.toUtc().add(Duration(minutes: (minutes ?? 30).clamp(5, 240))).toIso8601String();
  }

  Object? _submit() {
    final o = _takeaway(a['p_order_id'], const {'draft'}, 'To zamówienie jest już przyjęte.');
    if (!_items(o).any((i) => i['status'] != 'cancelled')) _refuse('Dodaj dania z menu.');
    final scheduled = _at(o['scheduled_for']);
    if (scheduled != null && !scheduled.isAfter(op.at)) {
      _refuse('Godzina zamówienia już minęła. Zmień ją w danych zamówienia.');
    }
    return _accepted(o);
  }

  Object? _accept() =>
      _accepted(_takeaway(a['p_order_id'], const {'placed'}, 'To zamówienie jest już przyjęte albo odwołane.'));

  Object? _accepted(Json o) {
    _plan(o, _intOrNull(a['p_minutes']));
    o['fulfillment'] = 'accepted';
    o['accepted_at'] = at;
    if (o['opened_by_member'] == null) {
      o['opened_by_member'] = a['p_member_id'];
      o['opener'] = book._named(a['p_member_id']);
    }
    _touch(o);
    return null;
  }

  void _withoutCourier(Json o) {
    o['courier_member'] = null;
    o['courier'] = null;
    o['courier_assigned_at'] = null;
  }

  Object? _reject() {
    final o = _takeaway(a['p_order_id'], const {'placed', 'accepted', 'ready'}, 'Tego zamówienia nie można już odrzucić.');
    _setAll(o, const {'new', 'sent', 'ready', 'served'}, 'cancelled');
    o['fulfillment'] = 'rejected';
    o['reject_reason'] = a['p_reason'];
    _withoutCourier(o);
    _close(o, 'cancelled');
    return null;
  }

  Object? _discard() {
    _takeaway(a['p_order_id'], const {'draft'}, 'Przyjęte zamówienie odrzuca się w Dostawach.');
    book.orders.remove(a['p_order_id']);
    return null;
  }

  Iterable<Json> _course(Json o) =>
      o['course_id'] == null ? [o] : book.orders.values.where((x) => x == o || x['course_id'] == o['course_id']);

  Object? _ready() {
    final o = _takeaway(a['p_order_id'], const {'accepted'}, 'Zamówienie nie czeka na oznaczenie jako gotowe.');
    if (o['kind'] == 'delivery' && o['courier_member'] == null) {
      _refuse('Najpierw wybierz kierowcę. Bez kierowcy dostawa nie może być gotowa.');
    }
    final edited = o['editing_since'] != null;
    for (final x in _course(o).toList()) {
      final waiting = _items(x).any((i) => i['status'] == 'new' || i['status'] == 'sent');
      if (x != o && !(edited && x['fulfillment'] == 'accepted' && !waiting)) continue;
      final before = x['_before'] as Map?;
      final away = before?['fulfillment'] == 'on_the_way' && before?['courier'] == x['courier_member'];
      x
        ..['fulfillment'] = away ? 'on_the_way' : 'ready'
        ..['picked_up_at'] = away ? before!['picked_up_at'] : null
        ..['ready_at'] = at
        ..['editing_since'] = null
        ..remove('_before');
      _touch(x);
    }
    return null;
  }

  Object? _handed() {
    final o = _takeaway(a['p_order_id'], const {'accepted', 'ready'}, 'Zamówienie nie czeka na odbiór.');
    if (o['kind'] != 'pickup') _refuse('Dostawę zamyka dostawca w aplikacji Table for employees.');
    _setAll(o, const {'sent', 'ready'}, 'served');
    _delivered(o, switch (o['payment_choice']) {
      'card_online' || 'card_on_delivery' => 'card',
      'prepaid' => 'other',
      _ => 'cash',
    });
    return null;
  }

  void _delivered(Json o, String method) {
    o['fulfillment'] = 'delivered';
    o['delivered_at'] ??= at;
    o['payment_status'] = 'paid';
    o['payment_method'] = method;
    _close(o, 'paid');
  }

  static const _closed = {'delivered', 'rejected', 'cancelled'};

  Object? _finish() {
    final o = _open_(a['p_order_id']);
    if (o['kind'] == 'dine_in') _refuse('Nie znaleziono zamówienia.');
    if (_closed.contains(o['fulfillment'])) _refuse('To zamówienie jest już zamknięte.');
    if (const {'draft', 'awaiting_payment'}.contains(o['fulfillment'])) {
      _refuse('To zamówienie nie zostało jeszcze przyjęte. Anuluj je albo dokończ w Zamówieniach.');
    }
    _setAll(o, const {'new', 'sent', 'ready'}, 'served');
    _delivered(o, switch (o['payment_choice']) {
      'card_online' => 'card',
      'prepaid' => 'other',
      _ => a['p_method'] as String? ?? 'cash',
    });
    if (o['kind'] == 'delivery') _backInRestaurant(o);
    return null;
  }

  int _backInRestaurant(Json o) {
    var count = 0;
    for (final x in book.orders.values) {
      final same = x == o || o['courier_member'] != null && x['courier_member'] == o['courier_member'];
      if (!same || x['kind'] != 'delivery' || x['courier_returned_at'] != null) continue;
      if (x['fulfillment'] != 'delivered' && x['fulfillment'] != 'cancelled') continue;
      x['courier_returned_at'] = at;
      _touch(x);
      count++;
    }
    return count;
  }

  Object? _cancelTakeaway() {
    final o = _open_(a['p_order_id']);
    if (_closed.contains(o['fulfillment'])) _refuse('To zamówienie jest już zamknięte.');
    _setAll(o, const {'new', 'sent', 'ready', 'served'}, 'cancelled');
    o['fulfillment'] = 'cancelled';
    o['reject_reason'] = a['p_reason'];
    _withoutCourier(o);
    _close(o, 'cancelled');
    return null;
  }

  void _give(Json o, Object? courier) {
    if (o['courier_member'] != courier) o['courier_assigned_at'] = courier == null ? null : at;
    o['courier_member'] = courier;
    o['courier'] = book._named(courier);
    _touch(o);
  }

  static const _waiting = {'accepted', 'ready'};

  Object? _assign() {
    final o = _takeaway(a['p_order_id'], _waiting, 'Dostawcę zmienia się, zanim zamówienie wyjedzie z lokalu.');
    for (final x in _course(o).toList()) {
      if (x == o || _waiting.contains(x['fulfillment'])) _give(x, a['p_courier']);
    }
    return null;
  }

  Object? _edit() {
    final o = _takeaway(
      a['p_order_id'],
      const {'accepted', 'ready', 'on_the_way'},
      'Edytować można dostawę gotową albo w drodze.',
    );
    if (o['fulfillment'] == 'accepted') {
      for (final x in _course(o)) {
        if (x['fulfillment'] == 'accepted') x['editing_since'] ??= at;
        _touch(x);
      }
      return null;
    }
    final ready = _at(o['ready_at']);
    if (ready == null || op.at.difference(ready) > const Duration(minutes: 5)) {
      _refuse('Kurs można edytować tylko przez 5 minut od oznaczenia jako gotowy.');
    }
    for (final x in _course(o).toList()) {
      if (x['fulfillment'] != 'ready' && x['fulfillment'] != 'on_the_way') continue;
      x
        ..['_before'] = {
          'fulfillment': x['fulfillment'],
          'picked_up_at': x['picked_up_at'],
          'courier': x['courier_member'],
        }
        ..['fulfillment'] = 'accepted'
        ..['picked_up_at'] = null
        ..['editing_since'] = at;
      _touch(x);
    }
    return null;
  }

  Object _merge() {
    final ids = (a['p_order_ids'] as List).toSet();
    if (ids.length < 2) _refuse('Wybierz co najmniej dwa zamówienia.');
    final picked = [
      for (final id in ids)
        _takeaway(id, _waiting, 'Połączyć można tylko przyjęte dostawy, które jeszcze nie wyjechały z lokalu.'),
    ];
    final course = [for (final o in picked) ?o['course_id'] as String?].firstOrNull ?? op.key;
    final all = [
      ...picked,
      ...book.orders.values.where(
        (x) => x['course_id'] == course && !picked.contains(x) && _waiting.contains(x['fulfillment']),
      ),
    ];
    final courier = a['p_courier'] ?? [for (final o in all) ?o['courier_member']].firstOrNull;
    for (final o in all) {
      o['course_id'] = course;
      _give(o, courier);
    }
    return course;
  }

  Object? _split() {
    final o = _takeaway(a['p_order_id'], _waiting, 'Zamówienie wyjechało już z lokalu.');
    final course = o['course_id'];
    if (course == null) return null;
    o['course_id'] = null;
    _withoutCourier(o);
    _touch(o);
    final left = book.orders.values.where((x) => x['course_id'] == course).toList();
    if (left.length == 1) {
      left.single['course_id'] = null;
      _touch(left.single);
    }
    return null;
  }

  Object _returned() {
    final o = _takeaway(a['p_order_id'], const {'delivered', 'cancelled'}, 'Zamówienie nie jest jeszcze dostarczone.');
    if (o['courier_returned_at'] != null) _refuse('Kierowca już wrócił, zamówienie jest zakończone.');
    return _backInRestaurant(o);
  }

  Object? _resolve() {
    final o = book._order(a['p_order_id']);
    o['problem_at'] = null;
    o['delivery_problems'] = [
      for (final p in o['delivery_problems'] as List? ?? const [])
        {...(p as Json), 'resolved_at': p['resolved_at'] ?? at},
    ];
    _touch(o);
    return null;
  }

  // ── Paragony ────────────────────────────────────────────────────────────────────────────────────────────────────

  Object _claim() {
    final o = book._order(a['p_order_id']);
    // Rachunek zamknięty z internetem mógł już wydrukować inny komputer. Wie o tym tylko baza.
    if (o['_local'] != true || o['status'] != 'paid') _refuse('Paragon do tego rachunku wydrukujesz, gdy wróci internet.');
    final id = o['id'] as String;
    if (book.receipts[id] == true || book.receipts.containsKey(id) && a['p_force'] != true) return false;
    book.receipts[id] = false;
    return true;
  }

  Object? _printed() {
    book.receipts['${a['p_order_id']}'] = true;
    return null;
  }

  Object? _release() {
    final id = '${a['p_order_id']}';
    if (book.receipts[id] == false) book.receipts.remove(id);
    return null;
  }
}

/// Które rachunki albo pozycje czyta ekran.
enum OrderList { open, drafts, takeaway, phones, unclosed, history, byIds, kitchen, serving }

/// Pytanie panelu o rachunki, odczytane z adresu zapytania do bazy.
class OrderQuery {
  const OrderQuery(this.kind, {this.restaurantId, this.from, this.to, this.ids = const [], this.statuses = const {}});

  final OrderList kind;
  final String? restaurantId;
  final DateTime? from;
  final DateTime? to;
  final List<String> ids;
  final Set<String> statuses;

  bool get isItems => kind == OrderList.kitchen || kind == OrderList.serving;

  static OrderQuery? parse(String table, Map<String, List<String>> params) {
    String? eq(String key) {
      final v = params[key]?.firstOrNull;
      return v != null && v.startsWith('eq.') ? v.substring(3) : null;
    }

    List<String> list(String key) => [
      for (final v in params[key] ?? const <String>[])
        if (RegExp(r'^in\.\((.*)\)$').firstMatch(v) case final m?)
          for (final x in m.group(1)!.split(',')) x.replaceAll('"', ''),
    ];
    DateTime? time(String key, String op) {
      for (final v in params[key] ?? const <String>[]) {
        if (v.startsWith('$op.')) return DateTime.tryParse(v.substring(op.length + 1));
      }
      return null;
    }

    final restaurant = eq('restaurant_id');
    if (table == 'order_items') {
      if (eq('orders.status') != 'open') return null;
      final statuses = list('status').toSet();
      return OrderQuery(
        statuses.contains('served') ? OrderList.serving : OrderList.kitchen,
        restaurantId: restaurant,
        from: time('sent_at', 'gte'),
        // `lte`: wiersze z tej samej chwili też się liczą.
        to: time('sent_at', 'lte')?.add(const Duration(milliseconds: 1)),
        statuses: statuses,
      );
    }
    if (table != 'orders') return null;
    final select = (params['select']?.firstOrNull ?? '').replaceAll(RegExp(r'\s'), '');
    if (list('id') case final ids when ids.isNotEmpty) return OrderQuery(OrderList.byIds, ids: ids);
    if (restaurant == null) return null;
    if (select == 'id,number,customer_phone,opened_at') {
      return OrderQuery(OrderList.phones, restaurantId: restaurant, from: time('opened_at', 'gte'));
    }
    if (!select.contains('order_items(*)')) return null;
    if (eq('fulfillment') == 'draft') return OrderQuery(OrderList.drafts, restaurantId: restaurant);
    if (eq('kind') == 'dine_in' && eq('status') == 'open') return OrderQuery(OrderList.open, restaurantId: restaurant);
    if (params['kind']?.firstOrNull == 'neq.dine_in') {
      final since = RegExp(r'closed_at\.gte\.([^,)]+)').firstMatch(params['or']?.firstOrNull ?? '');
      return OrderQuery(
        OrderList.takeaway,
        restaurantId: restaurant,
        from: since == null ? null : DateTime.tryParse(since.group(1)!),
      );
    }
    if (eq('status') == 'open') return OrderQuery(OrderList.unclosed, restaurantId: restaurant);
    if (list('status').contains('paid')) {
      return OrderQuery(
        OrderList.history,
        restaurantId: restaurant,
        from: time('closed_at', 'gte'),
        to: time('closed_at', 'lt'),
      );
    }
    return null;
  }
}

// ── Pomocnicze ────────────────────────────────────────────────────────────────────────────────────────────────────

List<Json> _items(Json o) {
  final list = o['order_items'];
  if (list is List<Json>) return list;
  final typed = [for (final i in list as List? ?? const []) i as Json];
  o['order_items'] = typed;
  return typed;
}

/// Kopia wiersza, którą można zmieniać (pozycje też).
Json _editable(Json row) => {
  ...row,
  if (row['order_items'] is List) 'order_items': <Json>[for (final i in row['order_items'] as List) {...(i as Json)}],
};

int _int(Object? v, [int fallback = 0]) => (v as num?)?.toInt() ?? fallback;
int? _intOrNull(Object? v) => (v as num?)?.toInt();
DateTime? _at(Object? v) => v is String ? DateTime.tryParse(v) : null;
int _compare(Object? a, Object? b) => (_at(a) ?? DateTime(0)).compareTo(_at(b) ?? DateTime(0));
