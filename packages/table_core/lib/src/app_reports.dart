import 'dart:async';
import 'dart:collection';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Zgłoszenia błędów i problemów do TableDev (0111, 10.12.2026, prośba użytkownika: „stwórz środowisko raportowania
/// błędów i problemów w aplikacji na Windows i Mac … gdzieś muszą lądować te błędy, czyli TableDev”).
///
/// Wszystko idzie przez `report_app_issue` w bazie (tabela `bug_reports`): zgłoszenie od człowieka (`user`, opis
/// co najmniej 10 znaków, opcjonalnie zrzut ekranu i dziennik) albo błąd złapany przez aplikację (`error`, ze
/// śladem stosu). Baza łączy te same błędy (aplikacja, odcisk, wersja) w jedno zgłoszenie z licznikiem.

/// Dziennik zdarzeń aplikacji w pamięci: ostatnie [capacity] wpisów, dołączany do zgłoszeń. Nic nie zapisuje
/// na dysku i nic nie wysyła sam.
abstract final class AppLog {
  static const capacity = 200;
  static final _lines = ListQueue<String>();

  /// Dopisuje wpis z godziną, np. „18:42:07.120 [trasa] /dostawy”.
  static void add(String message, {String tag = 'info'}) {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final ms = now.millisecond.toString().padLeft(3, '0');
    final line = '${two(now.hour)}:${two(now.minute)}:${two(now.second)}.$ms [$tag] ${message.trim()}';
    _lines.addLast(line.length > 400 ? '${line.substring(0, 400)}…' : line);
    while (_lines.length > capacity) {
      _lines.removeFirst();
    }
  }

  static List<String> get lines => List.unmodifiable(_lines);

  @visibleForTesting
  static void clear() => _lines.clear();
}

/// Kontekst zgłoszenia w chwili wysłania: lokal, zalogowany pracownik i ekran.
typedef AppReportContext = ({String? restaurantId, String? memberId, String? route});

/// Wysyła zgłoszenia i łapie nieobsłużone błędy aplikacji ([install]).
abstract final class AppReporter {
  /// Najwyżej tyle automatycznych zgłoszeń błędów w jednym uruchomieniu aplikacji.
  static const maxErrorsPerSession = 20;

  /// Ten sam błąd (odcisk) nie częściej niż raz na tyle czasu.
  static const sameErrorEvery = Duration(minutes: 10);

  static String _app = 'panel';
  static String? _version;
  static AppReportContext Function()? _context;
  static int _sent = 0;
  static final _lastSent = <String, DateTime>{};
  static bool _sending = false;

  /// Automatyczne zgłoszenia błędów idą tylko z wersji wydanej (instalator, TestFlight itd.). W `flutter run`
  /// błąd zapisuje się tylko w dzienniku, żeby praca nad kodem nie zasypywała TableDev. Testy włączają to ręcznie.
  static bool reportErrorsInDebug = false;

  /// Na testy: zamiast bazy (argumenty jak w `report_app_issue`).
  @visibleForTesting
  static Future<int?> Function(Map<String, Object?> params)? sendOverride;

  /// Włącza łapanie błędów: `FlutterError.onError` (błędy rysowania i widżetów) i `PlatformDispatcher.onError`
  /// (błędy asynchroniczne). Poprzednie obsługi dalej działają (błąd wypisuje się w konsoli jak dotąd).
  static void install({
    required String app,
    String? version,
    AppReportContext Function()? context,
  }) {
    _app = app;
    _version = version;
    _context = context;
    final previousFlutter = FlutterError.onError;
    FlutterError.onError = (details) {
      previousFlutter?.call(details);
      // Błędy obrazków z sieci i podobne „ciche” nie są błędami aplikacji.
      if (details.silent) return;
      unawaited(reportError(details.exception, details.stack, where: details.context?.toDescription()));
    };
    final previousPlatform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      unawaited(reportError(error, stack, where: 'asynchronicznie'));
      return previousPlatform?.call(error, stack) ?? false;
    };
    AppLog.add('Start $app ${version ?? ''}'.trim(), tag: 'start');
  }

  /// Wersja znana dopiero po starcie (np. z `package_info_plus`).
  static set version(String? value) => _version = value;

  /// Lokal, pracownik i ekran do zgłoszeń, gdy aplikacja już działa (np. z providerów).
  static set context(AppReportContext Function()? value) => _context = value;

  static String get platform => kIsWeb ? 'web' : defaultTargetPlatform.name;

  static String? get os {
    if (kIsWeb) return null;
    try {
      return '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
    } catch (_) {
      return null;
    }
  }

  /// Odcisk błędu: rodzaj błędu i pierwsze ramki stosu z kodu Table (bez numerów kolumn), skrót FNV-1a 64 bity.
  /// Ten sam błąd w tym samym miejscu ma ten sam odcisk także po ponownym uruchomieniu.
  static String fingerprint(Object error, StackTrace? stack) {
    final frames = (stack?.toString() ?? '')
        .split('\n')
        .where((l) => l.contains('package:table_') || l.contains('file:///'))
        .take(5)
        .map((l) => l.replaceAll(RegExp(r'^#\d+\s+'), '').replaceAll(RegExp(r':\d+\)$'), ')').trim());
    final key = [error.runtimeType.toString(), ...frames].join('|');
    var hash = BigInt.parse('cbf29ce484222325', radix: 16);
    final prime = BigInt.parse('100000001b3', radix: 16);
    final mask = (BigInt.one << 64) - BigInt.one;
    for (final unit in key.codeUnits) {
      hash = ((hash ^ BigInt.from(unit)) * prime) & mask;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }

  /// Zgłasza złapany błąd. Zwraca numer zgłoszenia albo null (pominięty: limit, ten sam przed chwilą, brak sieci).
  static Future<int?> reportError(Object error, StackTrace? stack, {String? where}) async {
    if (_sending) return null; // błąd przy wysyłaniu zgłoszenia nie zgłasza sam siebie
    if (kDebugMode && !reportErrorsInDebug && sendOverride == null) {
      AppLog.add(error.toString().split('\n').first, tag: 'błąd');
      return null;
    }
    final fp = fingerprint(error, stack);
    final now = DateTime.now();
    final last = _lastSent[fp];
    if (last != null && now.difference(last) < sameErrorEvery) return null;
    if (_sent >= maxErrorsPerSession) return null;
    _lastSent[fp] = now;
    _sent++;
    final message = error.toString().split('\n').first.trim();
    AppLog.add(message, tag: 'błąd');
    return _send(
      kind: 'error',
      message: message.isEmpty ? error.runtimeType.toString() : message,
      fingerprint: fp,
      details: {
        'error_type': error.runtimeType.toString(),
        'error': _cut(error.toString(), 4000),
        'stack': _cut(stack?.toString() ?? '', 20000),
        'where': ?where,
        'log': AppLog.lines.takeLast(60),
      },
    );
  }

  /// Zgłoszenie od człowieka („Zgłoś problem”). [screenshot] to PNG; wysyła się do zasobnika `app-reports`
  /// w folderze konta (tylko zalogowany). Rzuca błąd, gdy zgłoszenie nie dotarło.
  static Future<int> reportUser({
    required String message,
    Uint8List? screenshot,
    bool includeLog = true,
    Map<String, Object?> extra = const {},
  }) async {
    String? path;
    final client = _client;
    final uid = client?.auth.currentUser?.id;
    if (screenshot != null && client != null && uid != null && sendOverride == null) {
      path = '$uid/${DateTime.now().millisecondsSinceEpoch}.png';
      await client.storage
          .from('app-reports')
          .uploadBinary(path, screenshot, fileOptions: const FileOptions(contentType: 'image/png'));
    }
    final id = await _send(
      kind: 'user',
      message: message.trim(),
      screenshotPath: path,
      details: {
        if (includeLog) 'log': AppLog.lines,
        ...extra,
      },
      throwOnError: true,
    );
    AppLog.add('Zgłoszenie #$id wysłane', tag: 'zgłoszenie');
    return id!;
  }

  static SupabaseClient? get _client {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null; // Supabase jeszcze nie działa (ekran braku konfiguracji, testy)
    }
  }

  static Future<int?> _send({
    required String kind,
    required String message,
    String? fingerprint,
    String? screenshotPath,
    Map<String, Object?> details = const {},
    bool throwOnError = false,
  }) async {
    AppReportContext? context;
    try {
      context = _context?.call();
    } catch (_) {}
    final params = <String, Object?>{
      'p_app': _app,
      'p_kind': kind,
      'p_message': message,
      'p_app_version': _version,
      'p_platform': platform,
      'p_os': os,
      'p_restaurant_id': context?.restaurantId,
      'p_member_id': context?.memberId,
      'p_details': {
        'route': ?context?.route,
        'build': kReleaseMode ? 'release' : (kProfileMode ? 'profile' : 'debug'),
        ...details,
      },
      'p_fingerprint': fingerprint,
      'p_screenshot_path': screenshotPath,
    };
    _sending = true;
    try {
      final override = sendOverride;
      if (override != null) return await override(params);
      final client = _client;
      if (client == null) {
        if (throwOnError) throw StateError('Brak połączenia z Table.');
        return null;
      }
      final id = await client.rpc<dynamic>('report_app_issue', params: params);
      return (id as num?)?.toInt();
    } catch (e) {
      if (throwOnError) rethrow;
      debugPrint('Nie udało się wysłać zgłoszenia błędu: $e');
      return null;
    } finally {
      _sending = false;
    }
  }

  static String _cut(String text, int max) => text.length <= max ? text : '${text.substring(0, max)}…';

  @visibleForTesting
  static void resetForTest() {
    _sent = 0;
    _lastSent.clear();
    _sending = false;
    sendOverride = null;
    reportErrorsInDebug = false;
  }
}

extension<T> on List<T> {
  List<T> takeLast(int n) => length <= n ? this : sublist(length - n);
}
