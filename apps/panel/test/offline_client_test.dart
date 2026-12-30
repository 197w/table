import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:table_core/table_core.dart' show AppFailure;
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/repository.dart';
import 'package:table_panel/offline/offline_client.dart';
import 'package:table_panel/offline/offline_files.dart';
import 'package:table_panel/offline/offline_op.dart';

const _url = 'https://baza.test';
const _r = '11111111-1111-4111-8111-111111111111';
const _table = '22222222-2222-4222-8222-222222222222';
const _soup = '33333333-3333-4333-8333-333333333333';
const _wine = '44444444-4444-4444-8444-444444444444';
const _anna = '55555555-5555-4555-8555-555555555555';
const _user = '66666666-6666-4666-8666-666666666666';

String _jwt({Duration valid = const Duration(hours: 1), String user = _user}) {
  String part(Object v) => base64Url.encode(utf8.encode(jsonEncode(v))).replaceAll('=', '');
  final exp = DateTime.now().add(valid).millisecondsSinceEpoch ~/ 1000;
  return '${part({'alg': 'HS256'})}.${part({'sub': user, 'role': 'authenticated', 'exp': exp})}.podpis';
}

/// Baza w pamięci: tyle, ile potrzebuje panel w tych testach.
class _Server extends http.BaseClient {
  bool online = true;

  /// Połączenie wisi: ani odpowiedzi, ani błędu (np. Wi-Fi bez internetu).
  bool hanging = false;

  /// Następny zapis dociera do bazy, ale odpowiedź ginie.
  bool loseAnswer = false;
  final calls = <Json>[];
  final done = <String, Object?>{};
  final tables = <({String method, String path, Object? body})>[];
  final refusals = <String, String>{};
  final bearer = <String>[];
  var refreshes = 0;
  List<Json> open = [];

  /// Rachunek, który ma już ten stolik w bazie.
  String? existing;

  http.StreamedResponse _json(http.BaseRequest r, Object? body, [int code = 200]) {
    final bytes = utf8.encode(jsonEncode(body));
    return http.StreamedResponse(Stream.value(bytes), code, request: r, headers: {'content-type': 'application/json'});
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (hanging) return Completer<http.StreamedResponse>().future;
    if (!online) throw http.ClientException('Brak sieci', request.url);
    final path = request.url.path;
    final body = request is http.Request && request.body.isNotEmpty ? jsonDecode(request.body) : null;
    if (path.endsWith('/token')) {
      refreshes++;
      return _json(request, {
        'access_token': _jwt(),
        'token_type': 'bearer',
        'expires_in': 3600,
        'refresh_token': 'nowy',
        'user': {'id': _user, 'aud': 'authenticated', 'created_at': ''},
      });
    }
    if (request.headers['Authorization'] case final a?) bearer.add(a);
    final target = path.split('/rest/v1/').last;
    if (target == 'rpc/panel_apply') return _apply(request, body as Json);
    if (request.method != 'GET' && !target.startsWith('rpc/')) {
      tables.add((method: request.method, path: '$target?${request.url.query}', body: body));
      if (loseAnswer) {
        loseAnswer = false;
        throw http.ClientException('Zerwane połączenie', request.url);
      }
      return _json(request, [], request.method == 'POST' ? 201 : 200);
    }
    return _json(request, _read(target, request.url.queryParameters, body as Json? ?? const {}));
  }

  http.StreamedResponse _apply(http.BaseRequest request, Json body) {
    final key = body['p_key'] as String;
    final fn = body['p_fn'] as String;
    if (!done.containsKey(key)) {
      if (refusals[fn] case final message?) {
        return _json(request, {'code': 'P0001', 'message': message}, 400);
      }
      calls.add(body);
      done[key] = switch (fn) {
        'panel_open_order' => existing ?? key,
        'panel_add_order_item' => key,
        'panel_send_order' => 1,
        'panel_takeaway_create' => {'id': key, 'number': body['p_number'] ?? 1},
        'panel_create_reservation' => '99999999-9999-4999-8999-999999999999',
        _ => null,
      };
    }
    if (loseAnswer) {
      loseAnswer = false;
      throw http.ClientException('Zerwane połączenie', request.url);
    }
    return _json(request, done[key]);
  }

  Object? _read(String target, Map<String, String> params, Json args) => switch (target) {
    'restaurants' => {'id': _r, 'kitchen_lead_pickup_min': 20, 'kitchen_lead_delivery_min': 40},
    'menu_sections' => [
      {
        'id': 's1',
        'name': 'Zupy',
        'position': 0,
        'menu_items': [
          {
            'id': _soup, 'section_id': 's1', 'name': 'Żurek', 'price_grosze': 2500, 'variants': <Object>[],
            'addons': [
              {'name': 'Jajko', 'price_grosze': 300},
            ],
            'vat_rate': 8, 'available': true, 'show_in_kitchen': true, 'position': 0,
          },
          {
            'id': _wine, 'section_id': 's1', 'name': 'Wino', 'price_grosze': 1800, 'variants': <Object>[],
            'addons': <Object>[], 'vat_rate': 23, 'available': true, 'show_in_kitchen': false, 'position': 1,
          },
        ],
      },
    ],
    'dining_tables' => [
      {'id': _table, 'restaurant_id': _r, 'label': '4', 'seats': 4, 'active': true, 'x': 0, 'y': 0},
    ],
    'orders' => params['kind'] == 'eq.dine_in' ? open : <Object>[],
    'order_items' => <Object>[],
    'rpc/panel_member_login' => args['p_code'] == '1234'
        ? {
            'claimed': true,
            'member_id': _anna,
            'name': 'Anna',
            'position': 'Kelner',
            'permissions': ['orders'],
            'shift_started_at': DateTime.now().subtract(const Duration(hours: 1)).toUtc().toIso8601String(),
            'positions': <Object>[],
            'choose_position': false,
          }
        : {'error': 'Nie ma takiego kodu.'},
    'rpc/panel_business_day' => {'day': '2026-12-30', 'open_day': '2026-12-30', 'starts': '2026-12-29T23:00:00Z', 'ends': null},
    'rpc/panel_day_summary' => {
      'day': '2026-12-30', 'open_day': '2026-12-30', 'revenue': 10000, 'orders': 2, 'dine_in': 2, 'takeaway': 0,
      'cash': 10000, 'card': 0, 'card_online': 0, 'other': 0, 'cancelled': 0, 'petty_out': 0, 'petty_in': 0,
      'petty': <Object>[], 'report': null,
    },
    'rpc/panel_order_due' => {'total': 0, 'due': 0},
    'rpc/panel_reservations' => <Object>[],
    _ => <Object>[],
  };
}

class _Panel {
  _Panel(this.server, {OfflineFiles? files, String? token}) : files = files ?? MemoryOfflineFiles(), jwt = token ?? _jwt() {
    client = OfflineClient(
      url: _url,
      apiKey: 'klucz',
      inner: server,
      probeEvery: const Duration(milliseconds: 20),
      slowAfter: const Duration(milliseconds: 60),
      probeTimeout: const Duration(milliseconds: 60),
      writeTimeout: const Duration(milliseconds: 300),
      readTimeout: const Duration(milliseconds: 300),
    );
    db = SupabaseClient(_url, 'klucz', httpClient: client, accessToken: () async => jwt);
    repo = PanelRepository(db);
  }

  final _Server server;
  final OfflineFiles files;
  String jwt;
  late final OfflineClient client;
  late final SupabaseClient db;
  late final PanelRepository repo;

  Future<void> start() async {
    await client.start(files);
    client.resume(({bool renew = false}) async => jwt);
  }

  /// To, co pasek panelu pobiera zawczasu.
  Future<void> warm() async {
    await repo.menu(_r);
    await repo.tables(_r);
    await repo.openOrders(_r);
    await repo.kitchenConfig(_r);
    await repo.takeawayDrafts(_r);
    await repo.businessDay(_r);
    await repo.daySummary(_r, DateTime(2026, 12, 30));
    final today = DateTime.now().toUtc();
    await repo.reservations(restaurantId: _r, from: DateTime.utc(today.year, today.month, today.day), to: DateTime.utc(today.year, today.month, today.day + 2));
  }

  Future<void> until(bool Function(OfflineStatus s) test) async {
    final limit = DateTime.now().add(const Duration(seconds: 5));
    while (!test(client.status.value)) {
      if (DateTime.now().isAfter(limit)) fail('Stan nie nadszedł: ${client.status.value.mode} ${client.status.value.waiting}');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<String> bill() async {
    final id = await repo.openOrder(_r, _table, memberId: _anna, guests: 2);
    await repo.addOrderItem(orderId: id, menuItemId: _soup, addons: const ['Jajko'], quantity: 2, memberId: _anna);
    await repo.sendOrder(id);
    return id;
  }

  void close() => client.close();
}

void main() {
  late _Server server;
  late _Panel panel;

  Future<_Panel> open({OfflineFiles? files}) async {
    final p = _Panel(server, files: files);
    addTearDown(p.close);
    await p.start();
    return p;
  }

  setUp(() async {
    server = _Server();
    panel = await open();
  });

  test('z internetem zmiana idzie do bazy przez panel_apply i trafia od razu do kopii', () async {
    await panel.warm();
    final id = await panel.bill();
    expect([for (final c in server.calls) c['p_fn']], ['panel_open_order', 'panel_add_order_item', 'panel_send_order']);
    expect(server.calls.every((c) => c['p_at'] == null), isTrue, reason: 'Z internetem godzinę daje baza');
    expect(panel.client.data.book.orders[id]!['order_items'], hasLength(1));
    expect(panel.client.status.value.quiet, isTrue);
  });

  test('bez internetu cały rachunek działa na komputerze, a potem trafia do bazy raz i w kolejności', () async {
    await panel.warm();
    server.online = false;
    final id = await panel.bill();
    expect(panel.client.mode, OfflineMode.offline);

    final order = (await panel.repo.openOrders(_r)).single;
    expect(order.id, id);
    expect(order.items.single.name, 'Żurek');
    expect((await panel.repo.kitchenTickets(_r)).single.items.single.quantity, 2);
    await panel.repo.kitchenUnits([(id: order.items.single.id, delta: 2)]);
    await panel.repo.serveItems([order.items.single.id]);
    final due = await panel.repo.orderDue(id);
    expect(due.dueGrosze, 2 * (2500 + 300));
    await panel.repo.settleOrder(id, [PaymentPart(PaymentMethod.cash, due.dueGrosze)], memberId: _anna);
    expect(await panel.repo.openOrders(_r), isEmpty);

    final day = await panel.repo.daySummary(_r, DateTime(2026, 12, 30));
    expect(day.revenueGrosze, 10000 + 5600);
    expect(day.cashGrosze, 10000 + 5600);
    expect(day.orders, 3);
    expect(server.calls, isEmpty);
    expect(panel.client.status.value.waiting, 6);

    server.online = true;
    await panel.until((s) => s.quiet && s.waiting == 0);
    expect([for (final c in server.calls) c['p_fn']], [
      'panel_open_order', 'panel_add_order_item', 'panel_send_order', 'panel_kitchen_units', 'panel_serve_items',
      'panel_settle_order',
    ]);
    expect(server.calls.first['p_key'], id, reason: 'Rachunek zachowuje numer z komputera');
    expect(server.calls.every((c) => c['p_at'] != null), isTrue);
    expect((panel.files as MemoryOfflineFiles).queue, isEmpty);
  });

  test('zgubiona odpowiedź nie dodaje dania drugi raz', () async {
    await panel.warm();
    final id = await panel.repo.openOrder(_r, _table);
    server.loseAnswer = true;
    await panel.repo.addOrderItem(orderId: id, menuItemId: _soup);
    expect(server.calls.where((c) => c['p_fn'] == 'panel_add_order_item'), hasLength(1));
    expect(panel.client.mode, OfflineMode.online);
  });

  test('wiszące połączenie: po chwili panel przechodzi na pliki, a zapis nie ginie', () async {
    await panel.warm();
    server.hanging = true;
    final id = await panel.repo.openOrder(_r, _table);
    expect(panel.client.mode, OfflineMode.offline);
    expect((await panel.repo.openOrders(_r)).single.id, id);
    server.hanging = false;
    await panel.until((s) => s.quiet);
    expect(server.calls.single['p_key'], id);
  });

  test('paragon bez internetu: rachunek czeka na wydruk raz, a numer trafia potem do bazy', () async {
    await panel.warm();
    server.online = false;
    final since = DateTime.now().subtract(const Duration(hours: 1));
    final id = await panel.bill();
    await panel.repo.settleOrder(id, const [PaymentPart(PaymentMethod.card, 5600)], memberId: _anna);
    expect(await panel.repo.fiscalPendingIds(_r, since), [id]);
    final (order, _) = (await panel.repo.fiscalOrders([id])).single;
    expect(order.items.single.quantity, 2);
    expect(await panel.repo.fiscalClaim(id), isTrue);
    expect(await panel.repo.fiscalClaim(id), isFalse, reason: 'Drugi wydruk tego samego rachunku');
    await panel.repo.fiscalDone(id, 'W000123', 'Novitus');
    expect(await panel.repo.fiscalPendingIds(_r, since), isEmpty);
    server.online = true;
    await panel.until((s) => s.quiet);
    expect((server.calls.last['p_args'] as Json)['p_receipt_no'], 'W000123');
  });

  test('po ponownym uruchomieniu bez internetu rachunki są na miejscu, a z internetem idą do bazy', () async {
    await panel.warm();
    server.online = false;
    final id = await panel.bill();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    panel.close();

    final again = await open(files: panel.files);
    expect(again.client.mode, OfflineMode.offline);
    expect((await again.repo.openOrders(_r)).single.id, id);
    expect((await again.repo.openOrders(_r)).single.items.single.quantity, 2, reason: 'Zmiany nie liczą się drugi raz');
    expect((await again.repo.menu(_r)).single.items, hasLength(2));

    server.online = true;
    await again.until((s) => s.quiet);
    expect(server.calls, hasLength(3));
  });

  test('nagłe wyłączenie: niedokończona linia nie psuje kolejki, a zmiana bez kopii wraca na ekran', () async {
    await panel.warm();
    server.online = false;
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await panel.bill();
    final files = panel.files as MemoryOfflineFiles;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    panel.close();
    final json = jsonDecode(files.book!) as Json;
    json['book'] = {'orders': <Object>[], 'applied': <Object>[], 'receipts': <String, Object>{}};
    files
      ..book = jsonEncode(json)
      ..queue.add('{"op":{"key":"urwa');
    final again = await open(files: files);
    expect((await again.repo.openOrders(_r)).single.items.single.name, 'Żurek');
    expect(again.client.status.value.waiting, 3);
  });

  test('odrzucona zmiana czeka na liście, reszta idzie dalej', () async {
    await panel.warm();
    server.online = false;
    await panel.bill();
    server
      ..refusals['panel_send_order'] = 'Nie ma nic do wysłania.'
      ..online = true;
    await panel.until((s) => s.mode == OfflineMode.online && s.problems.isNotEmpty);
    final problem = panel.client.status.value.problems.single;
    expect(problem.message, 'Nie ma nic do wysłania.');
    expect(server.calls, hasLength(2));

    server.refusals.clear();
    await panel.client.retryProblems();
    await panel.until((s) => s.quiet);
    expect(server.calls.last['p_fn'], 'panel_send_order');
  });

  test('stolik ma już rachunek w bazie: dania z tego komputera trafiają na niego', () async {
    await panel.warm();
    server.online = false;
    final id = await panel.bill();
    const real = '77777777-7777-4777-8777-777777777777';
    server
      ..existing = real
      ..online = true;
    await panel.until((s) => s.quiet);
    expect((server.calls[1]['p_args'] as Json)['p_order_id'], real);
    // Otwarty ekran dalej zna rachunek pod numerem z komputera.
    await panel.repo.sendOrder(id);
    expect((server.calls.last['p_args'] as Json)['p_order_id'], real);
  });

  test('zamówienie na wynos bez internetu ma kolejny numer i dane klienta', () async {
    await panel.warm();
    server.online = false;
    final id = await panel.repo.createTakeaway(
      _r,
      OrderKind.pickup,
      const TakeawayCustomer(name: 'Jan Kowalski', phone: '500 600 700'),
      memberId: _anna,
    );
    await panel.repo.addOrderItem(orderId: id, menuItemId: _wine);
    await panel.repo.submitTakeaway(id, 30, memberId: _anna);
    final order = (await panel.repo.takeawayOrders(_r, since: DateTime.now().subtract(const Duration(hours: 5)))).single;
    expect(order.number, 1);
    expect(order.stage, TakeawayStage.accepted);
    server.online = true;
    await panel.until((s) => s.quiet);
    expect(server.calls.first['p_number'], 1);
  });

  test('kod pracownika działa bez internetu tylko, gdy logował się wcześniej na tym komputerze', () async {
    await panel.warm();
    await panel.repo.memberLogin(restaurantId: _r, code: '1234');
    server.online = false;
    final member = await panel.repo.memberLogin(restaurantId: _r, code: '1234');
    expect(member.name, 'Anna');
    await expectLater(panel.repo.memberLogin(restaurantId: _r, code: '9999'), throwsA(isA<Exception>()));
    await panel.repo.memberLogin(restaurantId: _r, code: '1234');
    expect(panel.client.status.value.waiting, 1, reason: 'Początek zmiany zapisuje się raz');
    final ended = await panel.repo.memberEndShift(restaurantId: _r, code: '1234');
    expect(ended.shiftEndedAt, isNotNull);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final files = panel.files as MemoryOfflineFiles;
    expect('${files.book}${files.queue}${files.reads}'.contains('1234'), isFalse, reason: 'Kodu nie ma na dysku');
    server.online = true;
    await panel.until((s) => s.quiet);
    expect([for (final c in server.calls) (c['p_args'] as Json)['p_end']], [null, true]);
  });

  test('zapisy do tabel czekają z numerem wiersza i pokazują się od razu', () async {
    await panel.warm();
    server.online = false;
    await panel.repo.addSection(_r, 'Desery', 1);
    await panel.repo.setItemAvailable(_soup, false);
    final menu = await panel.repo.menu(_r);
    expect([for (final s in menu) s.name], ['Zupy', 'Desery']);
    expect(menu.first.items.first.available, isFalse);
    server
      ..online = true
      ..loseAnswer = true;
    await panel.until((s) => s.quiet);
    final sent = server.tables.where((t) => t.method == 'POST').toList();
    expect(sent, hasLength(2), reason: 'Powtórka po zgubionej odpowiedzi');
    expect((sent.first.body! as Json)['id'], (sent.last.body! as Json)['id']);
  });

  test('czego nie da się zrobić bez bazy, to mówi komunikat', () async {
    await panel.warm();
    server.online = false;
    await expectLater(
      panel.repo.closeDay(_r, DateTime(2026, 12, 30)),
      throwsA(isA<AppFailure>().having((e) => e.message, 'komunikat', contains('Dzień zakończysz'))),
    );
    expect(panel.client.status.value.waiting, 0);
  });

  test('rezerwacja bez internetu zajmuje stolik i dostaje numer z bazy po wysłaniu', () async {
    await panel.warm();
    server.online = false;
    final now = DateTime.now().toUtc();
    final from = DateTime.utc(now.year, now.month, now.day);
    final to = DateTime.utc(now.year, now.month, now.day + 2);
    final at = now.add(const Duration(minutes: 5));
    NewReservation reservation(String name) =>
        NewReservation(startsAt: at, partySize: 2, source: ReservationSource.phone, guestName: name);
    await panel.repo.createReservation(_r, reservation('Ewa'));
    final row = (await panel.repo.reservations(restaurantId: _r, from: from, to: to)).single;
    expect(row.tableLabels, ['4']);
    await expectLater(panel.repo.createReservation(_r, reservation('Adam')), throwsA(isA<Exception>()));
    server.online = true;
    await panel.until((s) => s.quiet);
    expect((server.calls.single['p_args'] as Json)['p_table_ids'], [_table]);
  });

  test('logowanie konta przedłuża się bez internetu, ale taki token nie trafia do bazy', () async {
    final files = MemoryOfflineFiles();
    final client = OfflineClient(url: _url, apiKey: 'klucz', inner: server, probeEvery: const Duration(milliseconds: 20));
    addTearDown(client.close);
    await client.start(files);
    final db = SupabaseClient(_url, 'klucz', httpClient: client, authOptions: const AuthClientOptions(autoRefreshToken: false));
    addTearDown(db.dispose);
    client.resume(({bool renew = false}) async {
      final s = db.auth.currentSession;
      if (s != null && !renew && !s.isExpired && !OfflineClient.isLocalToken(s.accessToken)) return s.accessToken;
      return (await db.auth.refreshSession()).session?.accessToken;
    });
    await db.auth.setSession('stary');
    final repo = PanelRepository(db);
    await repo.menu(_r);
    await repo.openOrders(_r);

    server.online = false;
    await repo.openOrder(_r, _table);
    await db.auth.refreshSession();
    expect(OfflineClient.isLocalToken(db.auth.currentSession!.accessToken), isTrue);
    expect(db.auth.currentSession!.refreshToken, 'nowy');
    expect((await repo.menu(_r)), isNotEmpty);

    server
      ..bearer.clear()
      ..online = true;
    final limit = DateTime.now().add(const Duration(seconds: 5));
    while (!client.status.value.quiet && DateTime.now().isBefore(limit)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(server.calls.single['p_fn'], 'panel_open_order');
    await repo.menu(_r);
    expect(server.bearer.any((b) => b.endsWith('.offline')), isFalse);
    expect(OfflineClient.isLocalToken(db.auth.currentSession!.accessToken), isFalse);
  });

  test('inne konto nie widzi danych poprzedniego i nie wysyła jego zmian', () async {
    await panel.warm();
    server.online = false;
    await panel.bill();
    panel.jwt = _jwt(user: '88888888-8888-4888-8888-888888888888');
    server.online = true;
    await panel.repo.tables(_r).catchError((_) => <DiningTable>[]);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(server.calls, isEmpty);
    expect(panel.client.data.book.orders, isEmpty);
    expect((panel.files as MemoryOfflineFiles).queue, isNotEmpty);
  });

  group('pliki na dysku', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('table_offline_test'));
    tearDown(() async => dir.delete(recursive: true));

    test('kolejka i kopie wracają po ponownym otwarciu', () async {
      final files = await DiskOfflineFiles.open(dir);
      await files.append('{"op":1}');
      await files.append('{"done":2}');
      await files.saveBook('{"a":1}');
      await files.saveRead('menu', '{"b":2}');
      await files.close();
      final again = await DiskOfflineFiles.open(dir);
      final saved = await again.load();
      expect(saved.queue, ['{"op":1}', '{"done":2}']);
      expect(saved.book, '{"a":1}');
      expect(saved.reads, {'menu': '{"b":2}'});
      await again.clearCopies();
      final cleared = await again.load();
      expect(cleared.queue, hasLength(2), reason: 'Kolejka zostaje po wylogowaniu');
      expect(cleared.reads, isEmpty);
      await again.close();
    });

    test('drugi panel ma własny folder, a jego kolejkę przejmuje następne uruchomienie', () async {
      final first = await DiskOfflineFiles.open(dir);
      final second = await DiskOfflineFiles.open(dir);
      await second.append('{"op":2}');
      expect((await first.load()).queue, isEmpty);
      await second.close();
      await first.close();
      final next = await DiskOfflineFiles.open(dir);
      expect((await next.load()).queue, ['{"op":2}']);
      await next.close();
    });
  });
}
