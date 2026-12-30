import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'offline_calls.dart';
import 'offline_data.dart';
import 'offline_files.dart';
import 'offline_op.dart';
import 'order_book.dart';

enum OfflineMode { online, offline, sending }

/// Zmiana, której baza nie przyjęła po powrocie internetu. Czeka na decyzję obsługi.
class OfflineProblem {
  const OfflineProblem(this.op, this.message);

  final OfflineOp op;
  final String message;
}

/// Stan pokazywany na pasku panelu.
@immutable
class OfflineStatus {
  const OfflineStatus({
    this.mode = OfflineMode.online,
    this.waiting = 0,
    this.sent = 0,
    this.problems = const [],
    this.diskError = false,
    this.signedIn = true,
  });

  final OfflineMode mode;

  /// Zmiany w kolejce i wysłane od powrotu internetu.
  final int waiting;
  final int sent;
  final List<OfflineProblem> problems;

  /// Kolejki nie udało się zapisać na dysku: zmiany są tylko w pamięci.
  final bool diskError;

  /// Konto lokalu jest zalogowane. Bez niego nie ma na czym pracować.
  final bool signedIn;

  bool get quiet => mode == OfflineMode.online && problems.isEmpty;
}

sealed class OfflineEvent {
  const OfflineEvent();
}

/// Dane na tym komputerze się zmieniły: ekrany czytają je od nowa.
class OfflineChanged extends OfflineEvent {
  const OfflineChanged();
}

/// Zmiana czeka w kolejce, a ekran pokaże ją dopiero po wysłaniu.
class OfflineQueued extends OfflineEvent {
  const OfflineQueued();
}

/// Wszystko jest w bazie.
class OfflineRestored extends OfflineEvent {
  const OfflineRestored(this.sent);

  final int sent;
}

/// Połączenie panelu z bazą, które działa też bez internetu (30.12.2026, prośba użytkownika: „w momencie kiedy system
/// Table w restauracji jest offline, wszystkie rzeczy mają się zapisywać w plikach tymczasowych, kiedy system
/// w restauracji ponownie będzie online, wszystko ma pojawić się w bazie”).
///
/// Klient HTTP podany do `Supabase.initialize`, więc ekrany i `PanelRepository` o nim nie wiedzą. Z internetem
/// przepuszcza zapytania i zapamiętuje odpowiedzi. Bez internetu odpowiada z plików, a zmiany dopisuje do kolejki.
/// Gdy internet wróci, wysyła je po kolei (`panel_apply`, migracja 0130), każdą dokładnie raz.
class OfflineClient extends http.BaseClient {
  OfflineClient({
    required String url,
    required this.apiKey,
    http.Client? inner,
    DateTime Function()? clock,
    this.probeEvery = const Duration(seconds: 5),
    this.slowAfter = const Duration(seconds: 5),
    this.probeTimeout = const Duration(seconds: 4),
    this.writeTimeout = const Duration(seconds: 20),
    this.readTimeout = const Duration(seconds: 60),
  }) : _base = Uri.parse(url),
       _inner = inner ?? http.Client(),
       _clock = clock ?? DateTime.now {
    data = OfflineData(clock: _clock, onStored: _storeRead);
  }

  final Uri _base;
  final String apiKey;
  final http.Client _inner;
  final DateTime Function() _clock;
  final Duration probeEvery;
  final Duration slowAfter;
  final Duration probeTimeout;
  final Duration writeTimeout;
  final Duration readTimeout;

  late final OfflineData data;
  OfflineFiles? _files;

  /// Ważny token konta. Podaje go aplikacja po `Supabase.initialize`; null: nikt nie jest zalogowany.
  Future<String?> Function({bool renew})? accessToken;

  final status = ValueNotifier<OfflineStatus>(const OfflineStatus());
  final _events = StreamController<OfflineEvent>.broadcast();
  Stream<OfflineEvent> get events => _events.stream;

  final _queue = <OfflineOp>[];
  final _problems = <OfflineProblem>[];

  /// Numer nadany na tym komputerze → numer w bazie.
  final _ids = <String, String>{};
  OfflineMode _mode = OfflineMode.online;
  int _sent = 0;
  bool _diskError = false;
  Json? _claims;
  Json? _user;
  Duration _serverAhead = Duration.zero;
  Timer? _probeTimer;
  Timer? _bookTimer;
  Future<bool>? _probing;
  bool _sending = false;
  bool _closed = false;

  bool get enabled => _files != null;
  OfflineMode get mode => _mode;
  String? get _userId => _claims?['sub'] as String?;
  Iterable<OfflineOp> get _mine => _queue.where((o) => o.userId == _userId);

  static const _fakeSignature = 'offline';
  static bool isLocalToken(String? token) => token != null && token.endsWith('.$_fakeSignature');

  // ── Start ───────────────────────────────────────────────────────────────────────────────────────────────────────

  /// Włącza tryb offline: wczytuje pliki z poprzedniego uruchomienia. Przed `Supabase.initialize`.
  Future<void> start(OfflineFiles files) async {
    final saved = await files.load();
    for (final e in saved.reads.entries) {
      try {
        data.reads[e.key] = StoredRead.fromJson(e.value);
      } catch (_) {
        // Plik urwany przy wyłączeniu komputera: następny odczyt zapisze go od nowa.
      }
    }
    if (saved.book case final text?) {
      try {
        final json = jsonDecode(text) as Json;
        data.load(json);
        _claims = json['claims'] as Json?;
        _user = json['user'] as Json?;
      } catch (_) {
        data.clear();
      }
    }
    _readQueue(saved.queue);
    _files = files;
    // Zmiana mogła trafić do kolejki tuż przed wyłączeniem komputera, zanim zapisała się kopia rachunków.
    for (final op in _mine.toList()) {
      try {
        data.apply(op);
      } catch (_) {}
    }
    await files.rewriteQueue(_queueLines());
    if (_mine.isNotEmpty) {
      _mode = OfflineMode.offline;
    } else {
      data.book.settle();
    }
    _publish();
  }

  void _readQueue(List<String> lines) {
    for (final line in lines) {
      try {
        final json = jsonDecode(line) as Json;
        if (json['op'] case final Json op?) {
          _queue.add(OfflineOp.fromJson(op));
        } else if (json['done'] case final String key?) {
          _queue.removeWhere((o) => o.key == key);
          _problems.removeWhere((p) => p.op.key == key);
          if (json['id'] case final String id?) _ids[key] = id;
        } else if (json['problem'] case final String key?) {
          final op = _queue.where((o) => o.key == key).firstOrNull;
          if (op == null) continue;
          _queue.remove(op);
          _problems.add(OfflineProblem(op, json['message'] as String? ?? ''));
        } else if (json['again'] case final String key?) {
          final problem = _problems.where((p) => p.op.key == key).firstOrNull;
          if (problem == null) continue;
          _problems.remove(problem);
          _queue.add(problem.op);
        }
      } catch (_) {
        // Niedokończona linia (nagłe wyłączenie w trakcie zapisu): ta zmiana nie została potwierdzona na ekranie.
      }
    }
  }

  List<String> _queueLines() => [
    for (final e in _ids.entries)
      if (_queue.isNotEmpty || _problems.isNotEmpty) jsonEncode({'done': e.key, 'id': e.value}),
    for (final o in _queue) jsonEncode({'op': o.toJson()}),
    for (final p in _problems) ...[
      jsonEncode({'op': p.op.toJson()}),
      jsonEncode({'problem': p.op.key, 'message': p.message}),
    ],
  ];

  /// Po `Supabase.initialize`: wysyła zmiany z poprzedniego uruchomienia i odświeża lokalny token.
  void resume(Future<String?> Function({bool renew}) token) {
    accessToken = token;
    if (enabled && _mode != OfflineMode.online) _scheduleProbe(Duration.zero);
  }

  // ── Zapytania ───────────────────────────────────────────────────────────────────────────────────────────────────

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!enabled) return _inner.send(request);
    final path = request.url.path;
    if (path.endsWith('/auth/v1/token') && request.url.queryParameters['grant_type'] == 'refresh_token') {
      return _refresh(request);
    }
    final at = path.indexOf('/rest/v1/');
    if (at >= 0 && request is http.Request && request.method != 'HEAD') {
      return _rest(request, path.substring(at + '/rest/v1/'.length));
    }
    if (path.contains('/auth/v1/')) {
      if (path.endsWith('/logout')) await forget();
      final response = await _inner.send(request);
      if (path.endsWith('/token') && response.statusCode == 200) {
        final bytes = await response.stream.toBytes();
        _rememberSession(bytes);
        // Konto wróciło: zmiany, które na nie czekały, idą do bazy.
        if (_mine.isNotEmpty && _mode == OfflineMode.online) {
          _mode = OfflineMode.offline;
          _scheduleProbe(Duration.zero);
        }
        return _copy(response, bytes);
      }
      return response;
    }
    // Pliki i funkcje serwera działają tylko z internetem.
    if (_mode == OfflineMode.offline) throw http.ClientException('Brak internetu.', request.url);
    return _inner.send(request);
  }

  static http.StreamedResponse _copy(http.StreamedResponse r, List<int> bytes) => http.StreamedResponse(
    Stream.value(bytes),
    r.statusCode,
    contentLength: bytes.length,
    request: r.request,
    headers: r.headers,
    reasonPhrase: r.reasonPhrase,
  );

  static http.StreamedResponse _json(http.BaseRequest request, int code, Object? body) {
    final bytes = body == null && code == 204 ? const <int>[] : utf8.encode(jsonEncode(body));
    return http.StreamedResponse(
      Stream.value(bytes),
      code,
      contentLength: bytes.length,
      request: request,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );
  }

  /// Odmowa wygląda jak komunikat z funkcji w bazie, więc ekrany pokazują jej treść.
  static http.StreamedResponse _refused(http.BaseRequest request, String message) =>
      _json(request, 400, {'code': 'P0001', 'message': message, 'details': null, 'hint': null});

  Future<http.StreamedResponse> _rest(http.Request original, String target) async {
    var request = original;
    final authorization = request.headers['Authorization'] ?? '';
    _seen(authorization);
    if (_mode == OfflineMode.online) {
      // Token przedłużony bez internetu jest ważny tylko na tym komputerze.
      if (isLocalToken(authorization)) {
        try {
          final jwt = await accessToken?.call(renew: false);
          if (jwt != null && !isLocalToken(jwt)) {
            request = _rebuilt(request)..headers['Authorization'] = 'Bearer $jwt';
          }
        } catch (_) {
          _down();
        }
      }
      request = _renumbered(request);
    }
    final query = _parse(request, target);
    if (query == null) return _inner.send(original);
    final write = _change(query);
    if (write == null) return _read(request, query);

    if (_mode == OfflineMode.online) {
      final response = await _writeOnline(request, query, write);
      if (response != null) return response;
      _down();
    }
    return _writeLocal(request, query, write);
  }

  /// Ekran otwarty bez internetu może jeszcze pytać o wpis pod numerem z tego komputera.
  http.Request _renumbered(http.Request request) {
    var url = '${request.url}';
    var body = request.bodyBytes.isEmpty ? '' : request.body;
    final known = _ids.entries.where((e) => url.contains(e.key) || body.contains(e.key)).toList();
    if (known.isEmpty) return request;
    for (final e in known) {
      url = url.replaceAll(e.key, e.value);
      body = body.replaceAll(e.key, e.value);
    }
    return _rebuilt(request, url: Uri.parse(url), body: body.isEmpty ? null : body);
  }

  DataRequest? _parse(http.Request request, String target) {
    try {
      final call = target.startsWith('rpc/');
      final get = request.method == 'GET';
      final accept = request.headers['Accept'] ?? request.headers['accept'] ?? '';
      return DataRequest(
        method: request.method,
        target: target,
        params: call && get ? const {} : request.url.queryParametersAll,
        body: get
            ? (call ? {for (final e in request.url.queryParameters.entries) e.key: e.value} : null)
            : (request.body.isEmpty ? null : jsonDecode(request.body)),
        single: accept.contains('vnd.pgrst.object'),
        prefer: request.headers['Prefer'] ?? request.headers['prefer'] ?? '',
      );
    } on FormatException {
      return null;
    }
  }

  /// Zmiana, którą robi zapytanie; null: to odczyt.
  OfflineOp? _change(DataRequest q) {
    final user = _userId ?? '';
    if (q.isCall) {
      if (offlineCall(q.fn) == OfflineCall.refused) return null;
      var args = q.args;
      // Domyślne wartości funkcji zostają po stronie bazy: null w polu listy byłby błędem.
      if (q.fn == 'panel_fiscal_claim' && args['p_force'] == null) args = {...args}..remove('p_force');
      return OfflineOp(key: newOfflineId(), userId: user, at: _clock(), fn: q.fn, args: args);
    }
    if (q.method == 'GET' || !offlineTables.contains(q.target)) return null;
    final uri = Uri(path: q.target, queryParameters: q.params.isEmpty ? null : q.params);
    return OfflineOp(
      key: newOfflineId(),
      userId: user,
      at: _clock(),
      method: q.method,
      path: '$uri',
      body: q.method == 'POST' && !tablesWithoutId.contains(q.target) ? _withIds(q.body) : q.body,
      prefer: q.prefer,
    );
  }

  static Object? _withIds(Object? body) => switch (body) {
    List() => [for (final row in body) _withIds(row)],
    Json() => {...body, 'id': body['id'] ?? newOfflineId()},
    _ => body,
  };

  // ── Z internetem ────────────────────────────────────────────────────────────────────────────────────────────────

  static const _unreachable = {408, 502, 503, 504, 520, 521, 522, 523, 524, 525, 526, 527, 530};

  /// Wysyła zapytanie. Null: bazy nie ma (brak internetu albo przerwa po stronie serwera). Odczyt, na który baza nie
  /// odpowiada, choć działa ([read]), kończy się zwykłym błędem.
  Future<http.StreamedResponse?> _tryOnline(http.Request Function() build, Duration timeout, {bool read = false}) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final request = build();
      http.StreamedResponse? response;
      Object? failure;
      try {
        response = await _watched(request, timeout);
        if (response != null && !_unreachable.contains(response.statusCode)) return response;
      } on http.RequestAbortedException {
        rethrow;
      } catch (e) {
        failure = e;
      }
      if (_closed) throw http.ClientException('Połączenie zamknięte ($failure).', request.url);
      if (!await _reachable()) return null;
      if (read && attempt == 1) {
        if (response != null) return response;
        throw http.ClientException('Baza nie odpowiedziała na czas.', request.url);
      }
    }
    // Baza odpowiada, ale nie na tę zmianę: poczeka w kolejce.
    return null;
  }

  /// Czeka na odpowiedź, a gdy długo jej nie ma, sprawdza, czy baza w ogóle odpowiada.
  Future<http.StreamedResponse?> _watched(http.Request request, Duration timeout) async {
    final done = Completer<http.StreamedResponse?>();
    final watch = Timer(slowAfter, () async {
      if (!await _reachable() && !done.isCompleted) done.complete(null);
    });
    final limit = Timer(timeout, () {
      if (!done.isCompleted) done.complete(null);
    });
    unawaited(() async {
      try {
        final response = await _inner.send(request);
        final bytes = await response.stream.toBytes();
        _syncClock(response.headers['date']);
        if (!done.isCompleted) done.complete(_copy(response, bytes));
      } catch (e, s) {
        if (!done.isCompleted) done.completeError(e, s);
      }
    }());
    try {
      return await done.future;
    } finally {
      watch.cancel();
      limit.cancel();
    }
  }

  void _syncClock(String? date) {
    if (date == null) return;
    final server = _httpDate(date);
    if (server == null) return;
    final ahead = server.difference(_clock().toUtc());
    // Nagłówek ma dokładność do sekundy, drobnych różnic nie poprawiamy.
    _serverAhead = ahead.abs() < const Duration(seconds: 3) ? Duration.zero : ahead;
  }

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  static DateTime? _httpDate(String text) {
    final m = RegExp(r'(\d{1,2}) (\w{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2})').firstMatch(text);
    final month = m == null ? -1 : _months.indexOf(m.group(2)!);
    if (month < 0) return null;
    int n(int i) => int.parse(m!.group(i)!);
    return DateTime.utc(n(3), month + 1, n(1), n(4), n(5), n(6));
  }

  http.Request _rebuilt(http.Request from, {Uri? url, String? method, String? body}) {
    final request = from is http.Abortable
        ? http.AbortableRequest(method ?? from.method, url ?? from.url, abortTrigger: (from as http.Abortable).abortTrigger)
        : http.Request(method ?? from.method, url ?? from.url);
    request.headers.addAll(from.headers);
    if (body != null) {
      request.body = body;
    } else if (from.bodyBytes.isNotEmpty) {
      request.bodyBytes = from.bodyBytes;
    }
    return request;
  }

  Uri _endpoint(String path) => _base.resolve('${_base.path.endsWith('/') ? '' : '${_base.path}/'}rest/v1/$path');

  Future<http.StreamedResponse> _read(http.Request request, DataRequest q) async {
    final call = q.isCall ? q.fn : null;
    // Funkcja, która coś zapisuje, ale nie działa bez bazy (albo której panel nie zna).
    final writes = call == null ? q.method != 'GET' : !readCalls.contains(call);
    if (_mode == OfflineMode.online) {
      final response = await _tryOnline(
        () => _rebuilt(request),
        writes ? writeTimeout : readTimeout,
        read: true,
      );
      if (response != null) {
        if (response.statusCode != 200) return response;
        final bytes = await response.stream.toBytes();
        _rememberRead(q, bytes);
        return _copy(response, bytes);
      }
      _down();
    }
    if (call == 'panel_member_login' || call == 'panel_member_end_shift') {
      return _member(request, q, end: call == 'panel_member_end_shift');
    }
    if (writes) return _refused(request, refusalFor(call ?? ''));
    try {
      return _json(request, 200, data.answer(q));
    } on OfflineRefusal catch (e) {
      return _refused(request, e.message);
    } catch (_) {
      return _refused(request, 'Brak internetu. Tych danych nie ma na tym komputerze.');
    }
  }

  void _rememberRead(DataRequest q, List<int> bytes) {
    if (_mode != OfflineMode.online || _userId == null) return;
    try {
      final body = utf8.decode(bytes);
      if (q.isCall && (q.fn == 'panel_member_login' || q.fn == 'panel_member_end_shift')) {
        final session = jsonDecode(body);
        if (session is Json) data.rememberMember('${q.args['p_restaurant_id']}', '${q.args['p_code']}', session);
      } else if (q.isCall ? readCalls.contains(q.fn) : q.method == 'GET') {
        data.remember(q, body);
      }
      _saveBook();
    } catch (_) {
      // Kopia jest dodatkiem: panel i tak ma odpowiedź z bazy.
    }
  }

  Future<http.StreamedResponse?> _writeOnline(http.Request request, DataRequest q, OfflineOp op) async {
    final http.StreamedResponse? response;
    if (op.isTable) {
      response = await _tryOnline(() => _rebuilt(request, body: op.body == null ? null : jsonEncode(op.body)), writeTimeout);
      // Pierwsza próba zapisała wiersz, tylko odpowiedź nie dotarła.
      if (response == null || response.statusCode != 409 || op.method != 'POST') return response;
      final bytes = await response.stream.toBytes();
      if (!_idTaken(op, utf8.decode(bytes, allowMalformed: true))) return _copy(response, bytes);
      final rows = op.body is List ? op.body : [op.body];
      return _json(request, 201, q.wantsRows ? (q.single ? (rows! as List).first : rows) : null);
    }
    response = await _tryOnline(
      () => _rebuilt(request, method: 'POST', url: _endpoint('rpc/panel_apply'), body: jsonEncode({
        'p_key': op.key,
        'p_fn': op.fn,
        'p_args': op.args,
      })),
      writeTimeout,
    );
    if (response == null || response.statusCode != 200) return response;
    final bytes = await response.stream.toBytes();
    try {
      final answer = jsonDecode(utf8.decode(bytes));
      if (OrderBook.calls.contains(op.fn)) data.book.mirror(op, answer);
      if (op.fn == 'panel_set_shift_position' && answer is Json) data.updateSession(answer);
      _saveBook();
    } catch (_) {
      // Kopia jest dodatkiem: zmiana jest już w bazie.
    }
    return _copy(response, bytes);
  }

  // ── Bez internetu ───────────────────────────────────────────────────────────────────────────────────────────────

  Future<http.StreamedResponse> _writeLocal(http.Request request, DataRequest q, OfflineOp op) async {
    try {
      var change = op;
      if (op.fn == 'panel_create_reservation') change = _with(op, args: data.withTables(op.args));
      if (op.fn == 'panel_takeaway_create') {
        change = _with(op, number: data.book.nextNumber('${op.args['p_restaurant_id']}', op.at));
      }
      final result = data.apply(change, request: q);
      await _enqueue(change);
      if (op.fn == null || offlineCall(op.fn!) == OfflineCall.shown) {
        _events.add(const OfflineChanged());
      } else {
        _events.add(const OfflineQueued());
      }
      return _json(request, result == null && op.isTable ? 204 : 200, result);
    } on OfflineRefusal catch (e) {
      return _refused(request, e.message);
    }
  }

  static OfflineOp _with(OfflineOp op, {Json? args, int? number}) => OfflineOp(
    key: op.key,
    userId: op.userId,
    at: op.at,
    fn: op.fn,
    args: args ?? op.args,
    number: number ?? op.number,
  );

  Future<http.StreamedResponse> _member(http.Request request, DataRequest q, {required bool end}) async {
    final (answer, op) = data.member(
      q.args,
      end: end,
      change: (fn, args) => OfflineOp(key: newOfflineId(), userId: _userId ?? '', at: _clock(), fn: fn, args: args),
      started: (member) {
        final last = _mine.where((o) => o.fn == 'panel_offline_shift' && o.args['p_member_id'] == member).lastOrNull;
        return last != null && last.args['p_end'] != true;
      },
    );
    if (op != null) {
      data.book.applied.add(op.key);
      await _enqueue(op);
      _events.add(const OfflineChanged());
    }
    return _json(request, 200, answer);
  }

  Future<void> _enqueue(OfflineOp op) async {
    _queue.add(op);
    _publish();
    await _append({'op': op.toJson()});
    _saveBook(now: true);
  }

  Future<void> _append(Json line) async {
    try {
      await _files?.append(jsonEncode(line));
      _diskError = false;
    } catch (_) {
      _diskError = true;
      _publish();
    }
  }

  void _down() {
    if (_mode == OfflineMode.offline) return;
    _mode = OfflineMode.offline;
    _sent = 0;
    _saveBook(now: true);
    _publish();
    _events.add(const OfflineChanged());
    _scheduleProbe(probeEvery);
  }

  void _scheduleProbe(Duration after) {
    _probeTimer?.cancel();
    if (_closed) return;
    _probeTimer = Timer(after, () async {
      if (_mode != OfflineMode.offline) return;
      if (await _reachable()) {
        await sendQueue();
      } else {
        _scheduleProbe(probeEvery);
      }
    });
  }

  /// Czy baza odpowiada (krótkie pytanie bez danych).
  Future<bool> _reachable() => _probing ??= () async {
    try {
      final request = http.Request('GET', _endpoint('restaurants?select=id&limit=1'))..headers['apikey'] = apiKey;
      final response = await _inner.send(request).timeout(probeTimeout);
      await response.stream.drain<void>().timeout(probeTimeout);
      _syncClock(response.headers['date']);
      return response.statusCode < 500;
    } catch (_) {
      return false;
    } finally {
      _probing = null;
    }
  }();

  // ── Wysyłanie po powrocie internetu ─────────────────────────────────────────────────────────────────────────────

  Future<void> sendQueue() async {
    if (_sending || _closed || !enabled) return;
    _sending = true;
    try {
      final token = accessToken;
      if (token == null) return _scheduleProbe(probeEvery);
      _mode = OfflineMode.sending;
      _publish();
      String? jwt;
      try {
        jwt = await token(renew: false);
      } catch (_) {
        // Odświeżenie nie doszło: dalej bez internetu. Odrzucone wylogowuje konto i oddaje null przy następnej próbie.
        return _backOffline();
      }
      if (jwt == null || isLocalToken(jwt)) {
        // Nikt nie jest zalogowany: kolejka czeka na to konto.
        if (jwt != null) return _backOffline();
        _mode = OfflineMode.online;
        return _publish();
      }
      _seen('Bearer $jwt');
      var renewed = false;
      var failures = 0;
      while (true) {
        final op = _mine.firstOrNull;
        if (op == null) break;
        final outcome = await _deliver(op, jwt!);
        if (outcome == _Outcome.unreachable) {
          // Baza działa, ale tej jednej zmiany stale nie kończy: nie może zatrzymać całej kolejki.
          if (++failures < 4 && await _reachable()) {
            await Future<void>.delayed(Duration(milliseconds: 400 * failures));
            continue;
          }
          if (failures < 4 || !await _reachable()) return _backOffline();
          await _problem(op, 'Baza nie odpowiedziała na tę zmianę.');
        }
        if (outcome == _Outcome.unauthorized) {
          if (renewed) return _backOffline();
          renewed = true;
          try {
            jwt = await token(renew: true);
          } catch (_) {
            return _backOffline();
          }
          if (jwt == null) return _backOffline();
          continue;
        }
        failures = 0;
        _publish();
      }
      _mode = OfflineMode.online;
      data.book.settle();
      await _files?.rewriteQueue(_queueLines());
      _saveBook(now: true);
      final sent = _sent;
      _sent = 0;
      _publish();
      _events
        ..add(OfflineRestored(sent))
        ..add(const OfflineChanged());
    } finally {
      _sending = false;
    }
  }

  void _backOffline() {
    _mode = OfflineMode.offline;
    _publish();
    _scheduleProbe(probeEvery);
  }

  Object? _mapped(Object? value) => switch (value) {
    String() => _ids[value] ?? value,
    List() => [for (final v in value) _mapped(v)],
    Map() => {for (final e in value.entries) '${e.key}': _mapped(e.value)},
    _ => value,
  };

  Future<_Outcome> _deliver(OfflineOp op, String jwt) async {
    final http.Request request;
    if (op.isTable) {
      var path = op.path!;
      for (final e in _ids.entries) {
        path = path.replaceAll(e.key, e.value);
      }
      request = http.Request(op.method!, _endpoint(path))
        ..headers['Prefer'] = [
          'return=minimal',
          for (final p in (op.prefer ?? '').split(',')) if (p.startsWith('resolution=')) p,
        ].join(',');
      if (op.body != null) request.body = jsonEncode(_mapped(op.body));
    } else {
      request = http.Request('POST', _endpoint('rpc/panel_apply'))
        ..body = jsonEncode({
          'p_key': op.key,
          'p_fn': op.fn,
          'p_args': _mapped(op.args),
          'p_at': op.at.toUtc().add(_serverAhead).toIso8601String(),
          'p_number': ?op.number,
        });
    }
    request.headers.addAll({
      'apikey': apiKey,
      'Authorization': 'Bearer $jwt',
      'Content-Type': 'application/json',
    });

    final http.StreamedResponse? response;
    try {
      response = await _watched(request, writeTimeout);
    } catch (_) {
      return _Outcome.unreachable;
    }
    if (response == null) return _Outcome.unreachable;
    final text = utf8.decode(await response.stream.toBytes(), allowMalformed: true);
    final code = response.statusCode;
    if (code >= 200 && code < 300) {
      await _done(op, text);
      return _Outcome.done;
    }
    if (code == 401) return _Outcome.unauthorized;
    Json error;
    try {
      error = jsonDecode(text) as Json;
    } catch (_) {
      error = const {};
    }
    final sql = '${error['code'] ?? ''}';
    // Chwilowe: blokada w bazie, przeciążenie, przerwa.
    if (code >= 500 && sql.isEmpty || code == 408 || code == 429 || const {'40001', '40P01', '55P03', '57014'}.contains(sql)) {
      return _Outcome.unreachable;
    }
    if (op.isTable && op.method == 'POST' && _idTaken(op, text)) {
      await _done(op, '');
      return _Outcome.done;
    }
    await _problem(op, sql == 'P0001' && error['message'] is String ? error['message'] as String : _reason(sql));
    return _Outcome.problem;
  }

  /// Zajęty jest numer wiersza (powtórka tego samego zapisu), a nie np. nazwa.
  static bool _idTaken(OfflineOp op, String text) {
    if (!text.contains('23505')) return false;
    final rows = op.body is List ? op.body! as List : [op.body];
    return rows.any((r) => r is Json && r['id'] != null && text.contains('${r['id']}'));
  }

  static String _reason(String sql) => switch (sql) {
    '42501' => 'To konto nie ma uprawnień do tej zmiany.',
    '23503' => 'Tej rzeczy nie ma już w bazie.',
    '23505' => 'Taki wpis jest już w bazie.',
    _ => 'Baza nie przyjęła tej zmiany.',
  };

  Future<void> _done(OfflineOp op, String text) async {
    _queue.remove(op);
    _sent++;
    String? id;
    if (!op.isTable && text.isNotEmpty) {
      try {
        final result = jsonDecode(text);
        final value = result is Map ? result['id'] ?? result['order_id'] : result;
        if (value is String && value != op.key && RegExp(r'^[0-9a-f]{8}-[0-9a-f-]{27}$').hasMatch(value)) id = value;
      } catch (_) {}
    }
    if (id != null) {
      _ids[op.key] = id;
      if (!OrderBook.calls.contains(op.fn)) data.renamed(op.key, id);
    }
    await _append({'done': op.key, 'id': ?id});
  }

  Future<void> _problem(OfflineOp op, String message) async {
    _queue.remove(op);
    _problems.add(OfflineProblem(op, message));
    await _append({'problem': op.key, 'message': message});
  }

  /// „Spróbuj ponownie” przy zmianach, których baza nie przyjęła.
  Future<void> retryProblems() async {
    if (_problems.isEmpty) return;
    for (final p in _problems.toList()) {
      _problems.remove(p);
      _queue.add(p.op);
      await _append({'again': p.op.key});
    }
    _publish();
    await sendQueue();
  }

  /// Usuwa zmianę, której baza nie przyjęła.
  Future<void> dropProblem(OfflineProblem problem) async {
    _problems.remove(problem);
    _publish();
    await _append({'done': problem.op.key});
  }

  // ── Konto ───────────────────────────────────────────────────────────────────────────────────────────────────────

  static Json? _decode(String? token) {
    final parts = token?.split('.') ?? const [];
    if (parts.length != 3) return null;
    try {
      return jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Json;
    } catch (_) {
      return null;
    }
  }

  /// Konto z tokenu zapytania. Token z kluczem publicznym nie ma konta.
  void _seen(String? authorization) {
    final token = authorization?.startsWith('Bearer ') ?? false ? authorization!.substring(7) : null;
    final claims = _decode(token);
    if (claims == null || claims['sub'] == null) return;
    final changed = claims['sub'] != _userId;
    if (changed || !isLocalToken(token)) _claims = claims;
    if (!changed) return;
    _user = null;
    // Zalogowało się inne konto: kopia poprzedniego znika, a jego kolejka czeka na nie.
    data.clear();
    unawaited(_files?.clearCopies() ?? Future<void>.value());
    if (_mine.isNotEmpty) {
      _mode = OfflineMode.offline;
      _scheduleProbe(Duration.zero);
    }
    _publish();
  }

  void _rememberSession(List<int> bytes) {
    try {
      final json = jsonDecode(utf8.decode(bytes)) as Json;
      _seen('Bearer ${json['access_token']}');
      _user = json['user'] as Json?;
      _saveBook();
    } catch (_) {}
  }

  /// Odświeżenie logowania. Bez internetu panel przedłuża je sam, żeby konto lokalu nie wylogowało się w trakcie
  /// pracy. Takiego tokenu nie wysyła do bazy: po powrocie internetu najpierw bierze prawdziwy.
  Future<http.StreamedResponse> _refresh(http.BaseRequest request) async {
    if (_mode != OfflineMode.offline) {
      final source = request is http.Request ? request : null;
      if (source == null) return _inner.send(request);
      final response = await _tryOnline(() => _rebuilt(source), writeTimeout);
      if (response != null) {
        final bytes = await response.stream.toBytes();
        if (response.statusCode == 200) _rememberSession(bytes);
        return _copy(response, bytes);
      }
      if (_mode == OfflineMode.sending) throw http.ClientException('Brak internetu.', request.url);
      _down();
    }
    final claims = _claims;
    if (claims == null) throw http.ClientException('Brak internetu.', request.url);
    final body = request is http.Request ? jsonDecode(request.body) as Json : const <String, dynamic>{};
    const minutes = 10;
    final now = _clock().millisecondsSinceEpoch ~/ 1000;
    String part(Object json) => base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
    final token =
        '${part({'alg': 'none', 'typ': 'JWT'})}.${part({...claims, 'iat': now, 'exp': now + minutes * 60})}.$_fakeSignature';
    return _json(request, 200, {
      'access_token': token,
      'token_type': 'bearer',
      'expires_in': minutes * 60,
      'refresh_token': body['refresh_token'],
      'user':
          _user ??
          {
            'id': claims['sub'],
            'aud': claims['aud'] ?? 'authenticated',
            'role': claims['role'],
            'email': claims['email'],
            'phone': claims['phone'],
            'app_metadata': claims['app_metadata'] ?? const <String, dynamic>{},
            'user_metadata': claims['user_metadata'] ?? const <String, dynamic>{},
            'created_at': '',
          },
    });
  }

  /// Wylogowanie konta lokalu: kopia danych znika z komputera, kolejka zostaje do następnego logowania tego konta.
  Future<void> forget() async {
    _claims = null;
    _user = null;
    _bookTimer?.cancel();
    data.clear();
    _mode = OfflineMode.online;
    _probeTimer?.cancel();
    _publish();
    await _files?.clearCopies();
  }

  // ── Zapis kopii ─────────────────────────────────────────────────────────────────────────────────────────────────

  void _storeRead(String name, StoredRead? read) {
    unawaited(_files?.saveRead(name, read?.toJson()).catchError((_) {}) ?? Future<void>.value());
  }

  /// Kopia rachunków: z internetem najwyżej co kilka sekund, bez internetu po każdej zmianie.
  void _saveBook({bool now = false}) {
    if (now) {
      _bookTimer?.cancel();
      _bookTimer = null;
      _writeBook();
      return;
    }
    _bookTimer ??= Timer(const Duration(seconds: 4), () {
      _bookTimer = null;
      _writeBook();
    });
  }

  void _writeBook() {
    if (_claims == null) return;
    final text = jsonEncode({...data.toJson(), 'claims': _claims, 'user': _user});
    unawaited(_files?.saveBook(text).catchError((_) {}) ?? Future<void>.value());
  }

  void _publish() {
    if (_closed) return;
    status.value = OfflineStatus(
      mode: _mode,
      waiting: _mine.length,
      sent: _sent,
      problems: [for (final p in _problems) if (p.op.userId == _userId) p],
      diskError: _diskError,
      signedIn: _userId != null,
    );
  }

  @override
  void close() {
    _closed = true;
    _probeTimer?.cancel();
    _bookTimer?.cancel();
    unawaited(_events.close());
    _inner.close();
  }
}

enum _Outcome { done, problem, unreachable, unauthorized }
