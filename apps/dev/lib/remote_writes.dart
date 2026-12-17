import 'dart:async';

import 'package:http/http.dart' as http;

/// Zapisy zdalnego panelu (0120, 17.12.2026, zgłoszenie użytkownika: „»Zdalne sterowanie« w TableDev nie działa, nie
/// zmienia nic a ma zmieniać”). Zmiany z TableDev trafiały do bazy, ale panel otwarty w lokalu pobiera większość
/// danych raz i nie wiedział, że ma je wziąć od nowa. TableDev łączy się z Supabase przez ten klient: w czasie sesji
/// zdalnego sterowania ([active]) każde udane zapytanie, które coś zmienia, daje sygnał w [stream], a panel w TableDev
/// (`PanelSync`) wysyła go kanałem `panel-sync:<lokal>` do paneli w lokalu.
///
/// Zmienia: funkcje panelu z listy [writeFunctions] (`dev_panel_write_functions`, funkcje `panel_*` z `volatile`),
/// zapis wprost do tabeli (POST, PATCH, PUT, DELETE w `/rest/v1/`) i plików (`/storage/v1/object/` bez podpisywania
/// adresów i listy plików). Odczyty i funkcje TableDev (`dev_*`) nie dają sygnału.
class RemoteWrites extends http.BaseClient {
  RemoteWrites(this._inner);

  /// Klient Supabase w TableDev (`Supabase.initialize(httpClient:)`).
  static final client = RemoteWrites(http.Client());

  static final _changes = StreamController<void>.broadcast();

  /// Sygnał po każdej zmianie zdalnego panelu.
  static Stream<void> get stream => _changes.stream;

  /// Czy trwa sesja zdalnego sterowania (ustawia `RemoteControlScreen`).
  static bool active = false;

  /// Funkcje panelu, które coś zmieniają. Pusta lista: funkcje nie dają sygnału, tylko zapis do tabel i plików.
  static Set<String> writeFunctions = const {};

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request);
    if (active &&
        response.statusCode >= 200 &&
        response.statusCode < 300 &&
        isWrite(request.method, request.url.path, writeFunctions)) {
      _changes.add(null);
    }
    return response;
  }

  @override
  void close() => _inner.close();

  /// Czy zapytanie [method] na adres [path] coś zmienia w danych lokalu.
  static bool isWrite(String method, String path, Set<String> functions) {
    final m = method.toUpperCase();
    if (m == 'GET' || m == 'HEAD' || m == 'OPTIONS') return false;
    const rpc = '/rest/v1/rpc/';
    final at = path.indexOf(rpc);
    if (at >= 0) return functions.contains(path.substring(at + rpc.length).split('/').first);
    if (path.contains('/rest/v1/')) return true;
    const storage = '/storage/v1/object/';
    final s = path.indexOf(storage);
    if (s >= 0) {
      final rest = path.substring(s + storage.length);
      return !(rest.startsWith('sign/') || rest.startsWith('list/') || rest.startsWith('info/'));
    }
    return false;
  }
}
