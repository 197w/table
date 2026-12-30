import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'offline_calls.dart';
import 'offline_op.dart';
import 'order_book.dart';

/// Pytanie panelu do bazy (PostgREST) rozłożone na części.
class DataRequest {
  DataRequest({
    required this.method,
    required this.target,
    this.params = const {},
    this.body,
    this.single = false,
    this.prefer = '',
  });

  final String method;

  /// Tabela albo `rpc/funkcja`.
  final String target;
  final Map<String, List<String>> params;
  final Object? body;

  /// Odpowiedź ma być jednym wierszem, a nie listą.
  final bool single;
  final String prefer;

  bool get isCall => target.startsWith('rpc/');
  String get fn => target.substring(4);
  Json get args => body is Json ? body! as Json : const {};
  bool get wantsRows => prefer.contains('return=representation');

  String? eq(String key) {
    final v = params[key]?.firstOrNull;
    return v != null && v.startsWith('eq.') ? v.substring(3) : null;
  }

  /// Wartości filtra `eq` albo `in`.
  List<String>? values(String key) {
    if (eq(key) case final v?) return [v];
    final v = params[key]?.firstOrNull;
    final m = v == null ? null : RegExp(r'^in\.\((.*)\)$').firstMatch(v);
    return m == null ? null : [for (final x in m.group(1)!.split(',')) x.replaceAll('"', '')];
  }

  String get key {
    final names = params.keys.toList()..sort();
    return '$target|${[for (final n in names) '$n=${params[n]!.join('&')}'].join('&')}|${jsonEncode(_sorted(body))}|$single';
  }

  static Object? _sorted(Object? v) => switch (v) {
    Map() => {for (final k in v.keys.toList()..sort()) k: _sorted(v[k])},
    List() => [for (final x in v) _sorted(x)],
    _ => v,
  };
}

/// Ostatnia odpowiedź bazy na jedno pytanie.
class StoredRead {
  StoredRead({required this.target, required this.params, required this.args, required this.at, required String body})
    : _raw = body;

  final String target;
  final Map<String, List<String>> params;
  final Json args;
  DateTime at;

  String? _raw;
  Object? _json;

  String get body => _raw ??= jsonEncode(_json);
  Object? get json => _json ??= jsonDecode(_raw!);

  /// Wiersze listy (pusta, gdy odpowiedź nie jest listą).
  List<Json> get rows => json is List ? (json! as List).whereType<Json>().toList() : const [];

  /// Po zmianie w [json].
  void changed() => _raw = null;

  String toJson() => jsonEncode({
    'target': target,
    'params': params,
    'args': args,
    'at': at.toUtc().toIso8601String(),
    'body': body,
  });

  factory StoredRead.fromJson(String text) {
    final json = jsonDecode(text) as Json;
    return StoredRead(
      target: json['target'] as String,
      params: {
        for (final e in (json['params'] as Json).entries) e.key: [for (final v in e.value as List) '$v'],
      },
      args: json['args'] as Json,
      at: DateTime.parse(json['at'] as String),
      body: json['body'] as String,
    );
  }
}

/// Dane lokalu na tym komputerze: ostatnie odczyty z bazy i rachunki. Bez internetu panel czyta je i zmienia tutaj.
class OfflineData implements OfflineLookup {
  OfflineData({DateTime Function()? clock, this.onStored}) : clock = clock ?? DateTime.now {
    book = OrderBook(this, clock: this.clock);
  }

  final DateTime Function() clock;

  /// Odczyt do zapisania na dysku; null: usunięty.
  final void Function(String name, StoredRead? read)? onStored;

  late final OrderBook book;
  final reads = <String, StoredRead>{};

  /// Pracownicy, którzy logowali się kodem na tym komputerze: skrót kodu → sesja. Samego kodu tu nie ma.
  final members = <String, Json>{};
  String salt = newOfflineId();

  static const _maxReads = 400;
  static const _maxBody = 3000000;
  static const _noData = OfflineRefusal('Brak internetu. Tych danych nie ma na tym komputerze.');

  // ── Kopia na dysku ──────────────────────────────────────────────────────────────────────────────────────────────

  Json toJson() => {'book': book.toJson(), 'members': members, 'salt': salt};

  void load(Json json) {
    book.load(json['book'] as Json? ?? const {});
    salt = json['salt'] as String? ?? salt;
    members
      ..clear()
      ..addAll({for (final e in (json['members'] as Json? ?? const {}).entries) e.key: e.value as Json});
  }

  void clear() {
    book.load(const {});
    reads.clear();
    members.clear();
    _menu = null;
  }

  static String _name(String key) => sha256.convert(utf8.encode(key)).toString().substring(0, 40);

  void _store(String name, StoredRead read) {
    if (read.target == 'menu_sections') _menu = null;
    onStored?.call(name, read);
  }

  // ── Kopia odczytów ──────────────────────────────────────────────────────────────────────────────────────────────

  void remember(DataRequest request, String body) {
    final table = request.isCall ? request.fn : request.target;
    if (secretReads.contains(table) || body.length > _maxBody) return;
    final query = request.isCall ? null : OrderQuery.parse(table, request.params);
    if (query != null) {
      book.remember(query, jsonDecode(body) as List);
      if (query.kind != OrderList.history && query.kind != OrderList.byIds) return;
    }
    final name = _name(request.key);
    if (reads[name] case final old? when old.body == body) {
      old.at = clock();
      return;
    }
    final read = StoredRead(
      target: request.target,
      params: request.params,
      args: request.args,
      at: clock(),
      body: body,
    );
    reads[name] = read;
    _store(name, read);
    if (reads.length > _maxReads) {
      final oldest = reads.entries.reduce((a, b) => a.value.at.isBefore(b.value.at) ? a : b).key;
      reads.remove(oldest);
      onStored?.call(oldest, null);
    }
  }

  Iterable<StoredRead> _of(String target, [bool Function(StoredRead r)? where]) =>
      reads.values.where((r) => r.target == target && (where == null || where(r)));

  // ── Odpowiedzi bez internetu ────────────────────────────────────────────────────────────────────────────────────

  Object? answer(DataRequest q) {
    final stored = reads[_name(q.key)];
    if (!q.isCall) {
      if (OrderQuery.parse(q.target, q.params) case final query?) {
        final rows = book.answer(query, cached: stored?.json as List?);
        if (rows != null) return rows;
      }
      if (q.target == 'staff_shifts') return _shifts(q);
      if (q.target == 'fiscal_receipts') return _receipts(q);
    } else {
      final a = q.args;
      if (freshOnlyReads.contains(q.fn)) {
        throw const OfflineRefusal('Brak internetu. Te kwoty policzę, gdy zapisane rachunki trafią do bazy.');
      }
      switch (q.fn) {
        case 'panel_order_due':
          final o = book.orders['${a['p_order_id']}'];
          if (o != null && o['_partial'] != true) return book.due('${a['p_order_id']}');
        case 'panel_fiscal_pending':
          return book.pendingReceipts('${a['p_restaurant_id']}', DateTime.parse('${a['p_since']}'));
        case 'panel_business_day':
          return stored?.json ?? _businessDay(a) ?? (throw _noData);
        case 'panel_day_summary':
          if (stored == null) throw _noData;
          final base = stored.json! as Json;
          if (base['open_day'] != null && base['open_day'] != base['day']) return base;
          return book.daySummary('${a['p_restaurant_id']}', base, stored.at);
        case 'panel_reservations':
          return _reservations(a);
      }
    }
    if (stored == null) throw _noData;
    return stored.json;
  }

  /// Bieżący dzień z pytania bez daty odpowiada też na pytanie o tę datę.
  Object? _businessDay(Json a) {
    for (final r in _of('rpc/panel_business_day')) {
      final day = r.json as Json?;
      if (r.args['p_restaurant_id'] == a['p_restaurant_id'] && day?['day'] == a['p_day']) return day;
    }
    return null;
  }

  /// Rezerwacje ze wszystkich pobranych dni. Dnia, którego panel nie pobrał, nie pokazuje jako pustego.
  List<Json> _reservations(Json a) {
    final from = DateTime.parse('${a['p_from']}');
    final to = DateTime.parse('${a['p_to']}');
    final rows = <Object?, Json>{};
    var known = false;
    for (final r in _of('rpc/panel_reservations', (r) => r.args['p_restaurant_id'] == a['p_restaurant_id'])) {
      final start = DateTime.parse('${r.args['p_from']}');
      final end = DateTime.parse('${r.args['p_to']}');
      if (!start.isAfter(from) && end.isAfter(from)) known = true;
      for (final row in r.rows) {
        final at = DateTime.parse('${row['starts_at']}');
        if (!at.isBefore(from) && at.isBefore(to)) rows[row['id']] = row;
      }
    }
    if (!known) throw _noData;
    return rows.values.toList()..sort((x, y) => _time(x['starts_at']).compareTo(_time(y['starts_at'])));
  }

  List<Json> _shifts(DataRequest q) {
    final restaurant = q.eq('restaurant_id');
    final from = RegExp(r'started_at\.gte\.([^,)]+)').firstMatch(q.params['or']?.firstOrNull ?? '')?.group(1);
    final to = [for (final v in q.params['started_at'] ?? const <String>[]) if (v.startsWith('lt.')) v.substring(3)].firstOrNull;
    final all = _of('staff_shifts', (r) => r.params['restaurant_id']?.firstOrNull == 'eq.$restaurant').toList();
    if (restaurant == null || all.isEmpty) {
      final stored = reads[_name(q.key)];
      return stored?.rows ?? (throw _noData);
    }
    bool inRange(Json row) {
      final started = _time(row['started_at']);
      if (to != null && !started.isBefore(DateTime.parse(to))) return false;
      return from == null || row['ended_at'] == null || !started.isBefore(DateTime.parse(from));
    }

    final rows = <Object?, Json>{
      for (final r in all)
        for (final row in r.rows)
          if (inRange(row)) row['id']: row,
    };
    return rows.values.toList()..sort((x, y) => _time(x['started_at']).compareTo(_time(y['started_at'])));
  }

  List<Json> _receipts(DataRequest q) => <Object?, Json>{
    for (final r in _of('fiscal_receipts', (r) => r.params['restaurant_id']?.firstOrNull == q.params['restaurant_id']?.firstOrNull))
      for (final row in r.rows) row['order_id']: row,
    for (final e in book.receipts.entries)
      e.key: {
        'order_id': e.key,
        'printed_at': e.value ? _closedAt(e.key) : null,
        'receipt_no': null,
      },
  }.values.toList();

  Object? _closedAt(String orderId) => book.orders[orderId]?['closed_at'];

  static DateTime _time(Object? v) => DateTime.tryParse('$v') ?? DateTime(0);

  // ── Dane do rachunków ───────────────────────────────────────────────────────────────────────────────────────────

  Map<String, Json>? _menu;

  @override
  Json? menuItem(String id) {
    final menu = _menu ??= {
      for (final r in _of('menu_sections'))
        for (final section in r.rows)
          for (final item in (section['menu_items'] as List? ?? const []).whereType<Json>()) '${item['id']}': item,
    };
    return menu[id];
  }

  @override
  String? memberName(String id) {
    for (final s in members.values) {
      final session = s['session'] as Json;
      if (session['member_id'] == id) return session['name'] as String?;
    }
    for (final (target, key) in const [('staff_members', 'id'), ('rpc/panel_couriers', 'member_id')]) {
      for (final r in _of(target)) {
        for (final row in r.rows) {
          if (row[key] == id && row['name'] != null) return '${row['name']}';
        }
      }
    }
    return null;
  }

  Iterable<Json> get _allReservations => [for (final r in _of('rpc/panel_reservations')) ...r.rows];

  @override
  Json? reservationAt(String tableId, DateTime at) {
    Json? best;
    for (final r in _allReservations) {
      final status = r['status'];
      if (status != 'seated' && status != 'confirmed') continue;
      if (!(r['table_ids'] as List? ?? const []).contains(tableId)) continue;
      final starts = _time(r['starts_at']).subtract(const Duration(minutes: 30));
      final ends = _time(r['ends_at']).add(Duration(minutes: ((r['party_size'] as num?) ?? 2) <= 4 ? 15 : 20));
      if (at.isBefore(starts) || !at.isBefore(ends)) continue;
      if (best == null || status == 'seated' && best['status'] != 'seated') best = r;
    }
    return best;
  }

  @override
  Json? reservation(String id) => _allReservations.where((r) => r['id'] == id).firstOrNull;

  @override
  Json? due(String orderId) =>
      _of('rpc/panel_order_due', (r) => r.args['p_order_id'] == orderId).firstOrNull?.json as Json?;

  Object? _restaurant(String id, String column) {
    for (final r in _of('restaurants', (r) => r.params['id']?.firstOrNull == 'eq.$id')) {
      final row = r.json;
      if (row is Json && row.containsKey(column)) return row[column];
    }
    for (final r in _of('rpc/panel_my_restaurants')) {
      for (final row in r.rows) {
        if (row['id'] == id && row.containsKey(column)) return row[column];
      }
    }
    return null;
  }

  @override
  int deliveryFee(String restaurantId) {
    final tiers = _restaurant(restaurantId, 'delivery_fee_tiers');
    final first = tiers is List && tiers.isNotEmpty ? (tiers.first as Json)['fee_grosze'] : null;
    return ((first ?? _restaurant(restaurantId, 'delivery_fee_grosze')) as num?)?.toInt() ?? 0;
  }

  @override
  int kitchenLead(String restaurantId, String kind) {
    final delivery = kind == 'delivery';
    final value = _restaurant(restaurantId, delivery ? 'kitchen_lead_delivery_min' : 'kitchen_lead_pickup_min');
    return (value as num?)?.toInt() ?? (delivery ? 40 : 20);
  }

  @override
  bool kitchenRemoved(String restaurantId) {
    final removed = _restaurant(restaurantId, 'removed_extensions');
    return removed is List && removed.contains('kitchen');
  }

  // ── Logowanie kodem ─────────────────────────────────────────────────────────────────────────────────────────────

  String _codeKey(String restaurantId, String code) {
    List<int> hash = utf8.encode('$salt:$restaurantId:${code.trim()}');
    for (var i = 0; i < 20000; i++) {
      hash = sha256.convert(hash).bytes;
    }
    return base64Url.encode(hash);
  }

  /// Zapamiętuje, kto się zalogował (albo że kod już nie działa).
  void rememberMember(String restaurantId, String code, Json session) {
    final key = _codeKey(restaurantId, code);
    if (session['member_id'] == null) {
      members.remove(key);
      return;
    }
    members.removeWhere(
      (_, m) =>
          (m['session'] as Json)['member_id'] == session['member_id'] ||
          clock().difference(_time(m['at'])) > const Duration(days: 60),
    );
    members[key] = {
      'at': clock().toUtc().toIso8601String(),
      'session': {
        for (final e in session.entries)
          if (e.key != 'ended_shift_started_at' && e.key != 'ended_at') e.key: e.value,
      },
    };
  }

  /// Zapamiętana sesja po zmianie, np. wybranym stanowisku.
  void updateSession(Json session) {
    for (final m in members.values) {
      if ((m['session'] as Json)['member_id'] == session['member_id']) m['session'] = {...session};
    }
  }

  /// Logowanie albo koniec zmiany kodem bez internetu. Oddaje odpowiedź panelu i zmianę do wysłania. [started]: początek
  /// tej zmiany czeka już w kolejce.
  (Json, OfflineOp?) member(
    Json a, {
    required bool end,
    required OfflineOp Function(String fn, Json args) change,
    required bool Function(String memberId) started,
  }) {
    final restaurant = '${a['p_restaurant_id']}';
    final saved = members[_codeKey(restaurant, '${a['p_code']}')];
    if (saved == null) {
      return (
        {'error': 'Bez internetu zaloguje się tylko osoba, która logowała się już kodem na tym komputerze.'},
        null,
      );
    }
    final session = saved['session'] as Json;
    final id = session['member_id'] as String;
    final wanted = a['p_member_id'];
    if (wanted != null && wanted != id) {
      return ({'error': 'To kod innej osoby. Wpisz kod: ${memberName('$wanted') ?? 'tej osoby'}.'}, null);
    }
    final now = clock();
    final open = session['shift_started_at'];
    final active = open != null && now.difference(_time(open)) < const Duration(hours: 16);
    if (end) {
      if (!active) return ({'error': '${session['name']} nie ma teraz zmiany.'}, null);
      final op = change('panel_offline_shift', {'p_restaurant_id': restaurant, 'p_member_id': id, 'p_end': true});
      session['shift_started_at'] = null;
      session['choose_position'] = false;
      _shift(op, end: true);
      return ({...session, 'ended_shift_started_at': open, 'ended_at': now.toUtc().toIso8601String()}, op);
    }
    if (active && started(id)) return ({...session}, null);
    // Baza pominie początek zmiany, jeśli ta zmiana już trwa.
    final op = change('panel_offline_shift', {'p_restaurant_id': restaurant, 'p_member_id': id});
    if (!active) {
      session['shift_started_at'] = now.toUtc().toIso8601String();
      session['choose_position'] = (session['positions'] as List? ?? const []).length > 1;
      _shift(op, end: false);
    }
    return ({...session}, op);
  }

  void _shift(OfflineOp op, {required bool end}) {
    final member = op.args['p_member_id'];
    final at = op.at.toUtc().toIso8601String();
    _change(
      (r) => r.target == 'staff_shifts' && r.params['restaurant_id']?.firstOrNull == 'eq.${op.args['p_restaurant_id']}',
      (r) {
        final list = r.json as List;
        final open = list.whereType<Json>().where((s) => s['member_id'] == member && s['ended_at'] == null).firstOrNull;
        if (end) {
          open?['ended_at'] = at;
        } else if (open == null) {
          list.add(
            _shaped(list, {
              'id': op.key,
              'restaurant_id': op.args['p_restaurant_id'],
              'member_id': member,
              'started_at': at,
              'created_at': at,
              'source': 'station',
            }),
          );
        }
      },
    );
  }

  // ── Zmiany bez internetu ────────────────────────────────────────────────────────────────────────────────────────

  /// Zmienia dane na tym komputerze i oddaje to, co oddałaby baza. Rzuca [OfflineRefusal], gdy tak nie wolno.
  Object? apply(OfflineOp op, {DataRequest? request}) {
    final fn = op.fn;
    if (fn != null && OrderBook.calls.contains(fn)) return book.apply(op);
    if (book.applied.contains(op.key)) return null;
    final Object? result;
    if (fn == null) {
      result = _table(op, request);
    } else if (shownCalls.contains(fn)) {
      result = _call(op);
    } else {
      result = switch (queuedCalls[fn]) {
        'uuid' => op.key,
        'integer' => 1,
        _ => null,
      };
    }
    book.applied.add(op.key);
    return result;
  }

  void _change(bool Function(StoredRead r) where, void Function(StoredRead r) change) {
    for (final e in reads.entries) {
      if (!where(e.value) || e.value.json is! List && e.value.json is! Map) continue;
      change(e.value);
      e.value.changed();
      _store(e.key, e.value);
    }
  }

  /// Zmienia wiersz [id] we wszystkich zapisanych odczytach (też zagnieżdżony, np. danie w dziale menu).
  bool _merge(Object? id, Json changes) {
    var found = false;
    void walk(Object? node) {
      if (node is List) {
        node.forEach(walk);
      } else if (node is Json) {
        if (node['id'] == id) {
          found = true;
          for (final e in changes.entries) {
            if (node.containsKey(e.key)) node[e.key] = e.value;
          }
        }
        node.values.forEach(walk);
      }
    }

    _change((r) => r.body.contains('"$id"'), (r) => walk(r.json));
    return found;
  }

  void _remove(bool Function(Json row) gone, {String? target, String? text}) {
    void walk(Object? node) {
      if (node is List) {
        node.removeWhere((x) => x is Json && gone(x));
        node.forEach(walk);
      } else if (node is Json) {
        node.values.forEach(walk);
      }
    }

    _change(
      (r) => (target == null || r.target == target) && (text == null || r.body.contains('"$text"')),
      (r) => walk(r.json),
    );
  }

  /// Nowy wiersz z takimi samymi polami, jakie mają pozostałe wiersze odczytu.
  static Json _shaped(List<dynamic> rows, Json row, [Json extra = const {}]) {
    final template = rows.whereType<Json>().firstOrNull;
    const defaults = {'available': true, 'show_in_kitchen': true, 'active': true, 'vat_rate': 8, 'position': 0};
    if (template == null) return {...extra, ...row};
    return {
      for (final e in template.entries)
        e.key: row.containsKey(e.key) ? row[e.key] : (e.value is List ? <dynamic>[] : defaults[e.key]),
    };
  }

  Object? _table(OfflineOp op, DataRequest? request) {
    final table = op.table!;
    final uri = Uri.parse(op.path!);
    final q = request ?? DataRequest(method: op.method!, target: table, params: uri.queryParametersAll, body: op.body);
    switch (op.method) {
      case 'PATCH':
        final id = q.eq('id');
        if (id == null) throw const OfflineRefusal('Brak internetu. Tego nie zapiszę bez połączenia z bazą.');
        final body = op.body! as Json;
        _merge(id, body);
        return _answerRows(q, [
          {'id': id, ...body},
        ]);
      case 'DELETE':
        final ids = q.values('id');
        if (ids != null) {
          for (final id in ids) {
            _remove((row) => row['id'] == id, text: id);
          }
        } else {
          final filters = {for (final k in q.params.keys) k: ?q.eq(k)};
          if (filters.isEmpty) throw const OfflineRefusal('Brak internetu. Tego nie zapiszę bez połączenia z bazą.');
          _remove((row) => filters.entries.every((f) => '${row[f.key]}' == f.value), target: table);
        }
        return _answerRows(q, const []);
      default:
        final rows = [for (final r in op.body is List ? op.body! as List : [op.body]) {...(r as Json)}];
        for (final row in rows) {
          _insert(table, row);
        }
        return _answerRows(q, rows);
    }
  }

  static Object? _answerRows(DataRequest q, List<Json> rows) {
    if (!q.wantsRows) return null;
    return q.single ? rows.firstOrNull : rows;
  }

  void _insert(String table, Json row) {
    if (row['id'] != null && _merge(row['id'], row)) return;
    if (table == 'opening_exceptions') {
      _remove((r) => r['restaurant_id'] == row['restaurant_id'] && r['day'] == row['day'], target: table);
    }
    if (table == 'menu_items') {
      _change(
        (r) => r.target == 'menu_sections',
        (r) {
          for (final section in r.rows.where((s) => s['id'] == row['section_id'])) {
            final items = section['menu_items'];
            if (items is List) items.add(_shaped(items, row, const {'available': true, 'show_in_kitchen': true}));
          }
        },
      );
      return;
    }
    _change(
      (r) {
        final own = r.params['restaurant_id']?.firstOrNull;
        return r.target == table && r.json is List && (own == null || own == 'eq.${row['restaurant_id']}');
      },
      (r) {
        final list = r.json! as List;
        list.add(_shaped(list, row, table == 'menu_sections' ? {'menu_items': <dynamic>[]} : const {}));
      },
    );
  }

  Object? _call(OfflineOp op) {
    final a = op.args;
    final at = op.at.toUtc().toIso8601String();
    switch (op.fn) {
      case 'panel_set_menu_item_available':
        _merge(a['p_item_id'], {'available': a['p_available'] ?? true});
        _menu = null;
      case 'panel_set_staff_note':
        final note = (a['p_note'] as String? ?? '').trim();
        _merge(a['p_reservation_id'], {'staff_note': note.isEmpty ? null : note});
      case 'panel_set_reservation_status':
        final id = a['p_reservation_id'];
        final status = a['p_status'];
        final before = reservation('$id') ?? (throw const OfflineRefusal('Nie znaleziono rezerwacji na tym komputerze.'));
        _merge(id, {
          'status': status,
          if (status == 'seated') 'seated_at': before['seated_at'] ?? at,
          if (status == 'confirmed') 'seated_at': null,
        });
      case 'panel_cancel_reservations':
        final ids = a['p_ids'] as List;
        for (final id in ids) {
          _merge(id, {'status': 'cancelled'});
        }
        return ids.length;
      case 'panel_move_reservation':
        final tables = [for (final t in a['p_table_ids'] as List) '$t'];
        final r = reservation('${a['p_reservation_id']}');
        if (r == null) throw const OfflineRefusal('Nie znaleziono rezerwacji na tym komputerze.');
        _checkFree(tables, _time(r['starts_at']), _time(r['ends_at']), except: r['id']);
        _merge(r['id'], {'table_ids': tables, 'table_labels': _labels(tables)});
      case 'panel_create_reservation':
        return _reserve(op);
      case 'panel_add_petty':
        final amount = (a['p_amount'] as num?)?.toInt() ?? 0;
        final kind = a['p_kind'] as String? ?? 'out';
        if ('${a['p_description'] ?? ''}'.trim().isEmpty) throw const OfflineRefusal('Wpisz, na co poszły pieniądze.');
        if (amount <= 0) throw const OfflineRefusal('Wpisz kwotę większą od zera.');
        _day(a, (day) {
          final petty = [...(day['petty'] as List? ?? const [])];
          if (petty.any((p) => (p as Json)['id'] == op.key)) return;
          day['petty'] = petty
            ..add({
              'id': op.key,
              'kind': kind,
              'description': '${a['p_description']}'.trim(),
              'amount_grosze': amount,
              'author_name': memberName('${a['p_member_id']}'),
              'created_at': at,
            });
          day['petty_$kind'] = ((day['petty_$kind'] as num?) ?? 0) + amount;
        });
        return op.key;
      case 'panel_delete_petty':
        _change((r) => r.target == 'rpc/panel_day_summary', (r) {
          final day = r.json! as Json;
          final petty = day['petty'] as List? ?? const [];
          final gone = petty.whereType<Json>().where((p) => a.values.contains(p['id'])).firstOrNull;
          if (gone == null) return;
          day['petty'] = [for (final p in petty) if (p != gone) p];
          final key = 'petty_${gone['kind']}';
          day[key] = ((day[key] as num?) ?? 0) - ((gone['amount_grosze'] as num?) ?? 0);
        });
      case 'panel_save_day_report':
        final extra = a['p_extra'] as Json? ?? const {};
        _day(a, (day) {
          day['report'] = {
            ...?day['report'] as Json?,
            'fiscal_grosze': a['p_fiscal'],
            'fiscal_net_grosze': a['p_fiscal_net'],
            'terminals': a['p_terminals'] ?? const [],
            'cash_counted_grosze': a['p_cash_counted'],
            'note': a['p_note'],
            'platforms': a['p_platforms'] ?? const [],
            'online_grosze': extra['online_grosze'],
            'sales_correction_grosze': extra['sales_correction_grosze'],
            'cash_counts': extra['cash_counts'],
            'updated_at': at,
            'updated_by_name': memberName('${a['p_member_id']}'),
          };
        });
      case 'panel_set_shift_position':
        final session = [
          for (final m in members.values)
            if ((m['session'] as Json)['member_id'] == a['p_member_id']) m['session'] as Json,
        ].firstOrNull;
        if (session == null) throw const OfflineRefusal('Brak internetu. Stanowisko wybierzesz, gdy wróci połączenie.');
        final position = (session['positions'] as List? ?? const [])
            .whereType<Json>()
            .where((p) => p['id'] == a['p_position_id'])
            .firstOrNull;
        if (position == null) throw const OfflineRefusal('Ten pracownik nie ma takiego stanowiska.');
        session['position'] = position['name'];
        session['choose_position'] = false;
        return {...session};
    }
    return null;
  }

  void _day(Json a, void Function(Json day) change) => _change(
    (r) =>
        r.target == 'rpc/panel_day_summary' &&
        r.args['p_restaurant_id'] == a['p_restaurant_id'] &&
        r.args['p_day'] == a['p_day'],
    (r) => change(r.json! as Json),
  );

  // ── Rezerwacje ──────────────────────────────────────────────────────────────────────────────────────────────────

  Iterable<Json> _tables(String? restaurantId) =>
      [for (final r in _of('dining_tables')) ...r.rows].where((t) => restaurantId == null || t['restaurant_id'] == restaurantId);

  List<String> _labels(List<String> ids) => [
    for (final id in ids) ?_tables(null).where((t) => t['id'] == id).firstOrNull?['label'] as String?,
  ];

  bool _busy(String table, DateTime from, DateTime to, {Object? except}) => _allReservations.any((r) {
    if (r['id'] == except || r['status'] != 'seated' && r['status'] != 'confirmed') return false;
    if (!(r['table_ids'] as List? ?? const []).contains(table)) return false;
    return _time(r['starts_at']).isBefore(to) && _time(r['ends_at']).add(const Duration(minutes: 15)).isAfter(from);
  });

  void _checkFree(List<String> tables, DateTime from, DateTime to, {Object? except}) {
    if (tables.isEmpty) throw const OfflineRefusal('Wybierz co najmniej jeden stolik.');
    if (tables.any((t) => _busy(t, from, to, except: except))) {
      throw const OfflineRefusal('Wybrany stolik jest zajęty w tym czasie.');
    }
  }

  /// Stoliki nowej rezerwacji: wybrane przez obsługę albo najmniejszy wolny. Trafiają do zmiany, więc baza zapisze ten
  /// sam stolik, który widziała obsługa.
  Json withTables(Json a) {
    if ((a['p_table_ids'] as List? ?? const []).isNotEmpty) return a;
    final party = (a['p_party_size'] as num?)?.toInt() ?? 1;
    final from = _time(a['p_starts_at']);
    final to = from.add(Duration(minutes: _visit(a)));
    final free = [
      for (final t in _tables('${a['p_restaurant_id']}'))
        if (t['active'] != false && ((t['seats'] as num?) ?? 0) >= party && !_busy('${t['id']}', from, to)) t,
    ]..sort((x, y) => (x['seats'] as num).compareTo(y['seats'] as num));
    if (free.isEmpty) {
      throw OfflineRefusal('Brak wolnego stolika dla $party os. o tej godzinie. Wybierz stolik ręcznie albo inną godzinę.');
    }
    return {
      ...a,
      'p_table_ids': ['${free.first['id']}'],
    };
  }

  static int _visit(Json a) {
    final party = (a['p_party_size'] as num?)?.toInt() ?? 1;
    return (a['p_duration_min'] as num?)?.toInt() ?? (party <= 2 ? 90 : (party <= 4 ? 105 : 120));
  }

  Object _reserve(OfflineOp op) {
    final a = op.args;
    final starts = _time(a['p_starts_at']);
    final ends = starts.add(Duration(minutes: _visit(a)));
    final source = a['p_source'] as String?;
    final name = '${a['p_guest_name'] ?? ''}'.trim();
    if (source != 'block' && name.isEmpty) throw const OfflineRefusal('Wpisz imię gościa.');
    final tables = [for (final t in a['p_table_ids'] as List) '$t'];
    _checkFree(tables, starts, ends);
    final row = <String, dynamic>{
      'id': op.key,
      'starts_at': starts.toUtc().toIso8601String(),
      'ends_at': ends.toUtc().toIso8601String(),
      'party_size': a['p_party_size'],
      'status': source == 'walk_in' ? 'seated' : 'confirmed',
      'source': source,
      'occasion': a['p_occasion'],
      'message': a['p_message'],
      'diet': null,
      'guest_name': name.isEmpty ? null : name,
      'guest_phone': a['p_guest_phone'],
      'staff_note': a['p_staff_note'],
      'seated_at': source == 'walk_in' ? op.at.toUtc().toIso8601String() : null,
      'created_at': op.at.toUtc().toIso8601String(),
      'table_ids': tables,
      'table_labels': _labels(tables),
      'from_app': false,
      'guest_visits': 0,
      'guest_no_shows': 0,
      'discount_code': null,
      'discount_kind': null,
      'discount_value': null,
      'deposit_grosze': 0,
      'deposit_status': 'none',
    };
    _change(
      (r) =>
          r.target == 'rpc/panel_reservations' &&
          r.args['p_restaurant_id'] == a['p_restaurant_id'] &&
          !starts.isBefore(_time(r.args['p_from'])) &&
          starts.isBefore(_time(r.args['p_to'])),
      (r) {
        final list = r.json! as List;
        if (!list.any((x) => (x as Json)['id'] == op.key)) list.add(row);
      },
    );
    return op.key;
  }

  /// Wpis dostał w bazie inny numer niż na tym komputerze.
  void renamed(String from, String to) {
    for (final e in reads.entries) {
      if (!e.value.body.contains(from)) continue;
      final next = StoredRead(
        target: e.value.target,
        params: e.value.params,
        args: e.value.args,
        at: e.value.at,
        body: e.value.body.replaceAll(from, to),
      );
      reads[e.key] = next;
      _store(e.key, next);
    }
  }
}
