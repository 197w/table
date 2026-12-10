import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Aplikacje Table, z których przychodzą zgłoszenia (`bug_reports.app`).
enum ReportApp {
  panel('panel', 'Panel'),
  staff('staff', 'Table for employees'),
  guest('guest', 'Table'),
  dev('dev', 'TableDev');

  const ReportApp(this.key, this.label);

  final String key;
  final String label;

  static ReportApp? from(String? key) => values.where((a) => a.key == key).firstOrNull;
}

/// Stan zgłoszenia (`bug_reports.status`).
enum ReportStatus {
  open('new', 'Nowe'),
  inProgress('in_progress', 'W toku'),
  resolved('resolved', 'Rozwiązane'),
  ignored('ignored', 'Pominięte');

  const ReportStatus(this.key, this.label);

  final String key;
  final String label;

  static ReportStatus from(String? key) => values.firstWhere((s) => s.key == key, orElse: () => open);
}

/// Rodzaj: od człowieka („Zgłoś problem”) albo błąd złapany przez aplikację.
enum ReportKind {
  user('user', 'Od użytkownika'),
  error('error', 'Błąd aplikacji');

  const ReportKind(this.key, this.label);

  final String key;
  final String label;

  static ReportKind from(String? key) => key == 'error' ? error : user;
}

DateTime? _date(Object? v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();

/// Zgłoszenie z `dev_reports` (wiersz listy) albo `dev_report` (całe, z [details] i notatką).
class DevReport {
  const DevReport({
    required this.id,
    required this.app,
    required this.kind,
    required this.message,
    required this.status,
    required this.occurrences,
    required this.createdAt,
    required this.lastSeenAt,
    this.appVersion,
    this.platform,
    this.os,
    this.restaurantName,
    this.memberName,
    this.reporter,
    this.hasScreenshot = false,
    this.details = const {},
    this.fingerprint,
    this.screenshotPath,
    this.devNote,
    this.full = false,
  });

  final int id;
  final String app;
  final ReportKind kind;
  final String message;
  final ReportStatus status;
  final int occurrences;
  final DateTime createdAt;
  final DateTime lastSeenAt;
  final String? appVersion;
  final String? platform;
  final String? os;
  final String? restaurantName;
  final String? memberName;

  /// E-mail konta, z którego przyszło zgłoszenie (bez konta: null).
  final String? reporter;
  final bool hasScreenshot;

  /// Szczegóły od aplikacji: `stack`, `log`, `route`, `topic`, `build`, `error_type`…
  final Map<String, Object?> details;
  final String? fingerprint;
  final String? screenshotPath;
  final String? devNote;

  /// Wczytane w całości (`dev_report`), nie tylko wiersz listy.
  final bool full;

  String get appLabel => ReportApp.from(app)?.label ?? app;

  String? get stack => _text(details['stack']);
  String? get route => _text(details['route']);
  String? get where => _text(details['where']);
  String? get build => _text(details['build']);

  List<String> get log => [for (final l in details['log'] as List? ?? const []) '$l'];

  /// Rodzaj zgłoszenia od człowieka: błąd, działa inaczej, pomysł.
  String? get topicLabel => switch (details['topic']) {
    'bug' => 'Błąd',
    'wrong' => 'Działa inaczej',
    'idea' => 'Pomysł',
    _ => null,
  };

  static String? _text(Object? v) => v == null || '$v'.trim().isEmpty ? null : '$v';

  factory DevReport.fromJson(Map<String, dynamic> j, {bool full = false}) => DevReport(
    id: (j['id'] as num).toInt(),
    app: '${j['app'] ?? 'guest'}',
    kind: ReportKind.from(j['kind'] as String?),
    message: '${j['message'] ?? ''}',
    status: ReportStatus.from(j['status'] as String?),
    occurrences: (j['occurrences'] as num?)?.toInt() ?? 1,
    createdAt: _date(j['created_at']) ?? DateTime.now(),
    lastSeenAt: _date(j['last_seen_at']) ?? _date(j['created_at']) ?? DateTime.now(),
    appVersion: j['app_version'] as String?,
    platform: j['platform'] as String?,
    os: j['os'] as String?,
    restaurantName: j['restaurant_name'] as String?,
    memberName: j['member_name'] as String?,
    reporter: j['reporter'] as String?,
    hasScreenshot: j['has_screenshot'] == true,
    details: (j['details'] as Map?)?.cast<String, Object?>() ?? const {},
    fingerprint: j['fingerprint'] as String?,
    screenshotPath: j['screenshot_path'] as String?,
    devNote: j['dev_note'] as String?,
    full: full,
  );
}

/// Liczby do paska: nowe, w toku, błędy z ostatnich 24 godzin.
typedef ReportCounts = ({int open, int inProgress, int errorsToday});

/// Wysyłka do webhooka: kiedy, próbna czy nie, odpowiedź bota.
class WebhookCall {
  const WebhookCall({required this.at, required this.test, this.reportId, this.statusCode, this.error, this.timedOut = false});

  final DateTime at;
  final bool test;
  final int? reportId;

  /// Null: odpowiedź jeszcze nie przyszła (pg_net wysyła w tle).
  final int? statusCode;
  final String? error;
  final bool timedOut;

  bool get ok => statusCode != null && statusCode! >= 200 && statusCode! < 300;
  bool get pending => statusCode == null && error == null && !timedOut;

  factory WebhookCall.fromJson(Map<String, dynamic> j) => WebhookCall(
    at: _date(j['at']) ?? DateTime.now(),
    test: j['test'] == true,
    reportId: (j['report_id'] as num?)?.toInt(),
    statusCode: (j['status_code'] as num?)?.toInt(),
    error: j['error'] as String?,
    timedOut: j['timed_out'] == true,
  );
}

/// Format wysyłki: pełne zgłoszenie w JSON albo `{message, name}` dla botów z wejściem „agent” (np. OpenClaw
/// `/hooks/agent`).
enum WebhookFormat {
  json('json', 'JSON (całe zgłoszenie)'),
  agent('agent', 'Wiadomość dla bota (message, name)');

  const WebhookFormat(this.key, this.label);

  final String key;
  final String label;

  static WebhookFormat from(String? key) => key == 'agent' ? agent : json;
}

class DevWebhook {
  const DevWebhook({
    required this.id,
    required this.name,
    required this.url,
    required this.hasToken,
    required this.format,
    required this.apps,
    required this.kinds,
    required this.enabled,
    this.calls = const [],
  });

  final String id;
  final String name;
  final String url;
  final bool hasToken;
  final WebhookFormat format;
  final Set<String> apps;
  final Set<String> kinds;
  final bool enabled;
  final List<WebhookCall> calls;

  factory DevWebhook.fromJson(Map<String, dynamic> j) => DevWebhook(
    id: j['id'] as String,
    name: '${j['name']}',
    url: '${j['url']}',
    hasToken: j['has_token'] == true,
    format: WebhookFormat.from(j['format'] as String?),
    apps: {for (final a in j['apps'] as List? ?? const []) '$a'},
    kinds: {for (final k in j['kinds'] as List? ?? const []) '$k'},
    enabled: j['enabled'] != false,
    calls: [for (final c in j['calls'] as List? ?? const []) WebhookCall.fromJson((c as Map).cast())],
  );
}

class DevApiToken {
  const DevApiToken({required this.id, required this.name, required this.prefix, required this.createdAt, this.lastUsedAt, this.revokedAt});

  final String id;
  final String name;

  /// Początek tokenu („tdv_1a2b3c”), żeby rozpoznać, który to.
  final String prefix;
  final DateTime createdAt;
  final DateTime? lastUsedAt;
  final DateTime? revokedAt;

  bool get revoked => revokedAt != null;

  factory DevApiToken.fromJson(Map<String, dynamic> j) => DevApiToken(
    id: j['id'] as String,
    name: '${j['name']}',
    prefix: '${j['prefix']}',
    createdAt: _date(j['created_at']) ?? DateTime.now(),
    lastUsedAt: _date(j['last_used_at']),
    revokedAt: _date(j['revoked_at']),
  );
}

/// Filtry listy zgłoszeń. Null: wszystkie.
typedef ReportFilter = ({ReportStatus? status, String? app, ReportKind? kind, String search});

/// Dostęp do zgłoszeń przez funkcje `dev_*` (0111). Każda sprawdza w bazie, czy konto jest w `private.table_devs`.
class DevRepository {
  DevRepository(SupabaseClient db) : _client = db;

  DevRepository.fromSupabase() : _client = Supabase.instance.client;

  /// Na testy: bez połączenia (podklasa nadpisuje używane metody).
  @visibleForTesting
  DevRepository.offline() : _client = null;

  final SupabaseClient? _client;

  SupabaseClient get _db => _client!;

  /// Zmiany logowania (zalogowanie, wylogowanie, wygaśnięcie sesji).
  Stream<AuthState> get authChanges => _db.auth.onAuthStateChange;

  bool get signedIn => _db.auth.currentSession != null;

  String? get email => _db.auth.currentUser?.email;

  Future<void> signIn(String email, String password) =>
      _db.auth.signInWithPassword(email: email.trim(), password: password);

  Future<void> signOut() => _db.auth.signOut();

  Future<bool> isDev() async => await _db.rpc<dynamic>('dev_me') == true;

  Future<List<DevReport>> reports(ReportFilter f) async {
    final rows = await _db.rpc<dynamic>(
      'dev_reports',
      params: {
        'p_status': f.status?.key,
        'p_app': f.app,
        'p_kind': f.kind?.key,
        'p_search': f.search.trim().isEmpty ? null : f.search.trim(),
        'p_limit': 300,
      },
    );
    return [for (final r in rows as List? ?? const []) DevReport.fromJson((r as Map).cast())];
  }

  Future<DevReport> report(int id) async {
    final row = await _db.rpc<dynamic>('dev_report', params: {'p_id': id});
    return DevReport.fromJson((row as Map).cast(), full: true);
  }

  Future<DevReport> setReport(int id, {ReportStatus? status, String? note}) async {
    final row = await _db.rpc<dynamic>(
      'dev_set_report',
      params: {'p_id': id, 'p_status': status?.key, 'p_note': note},
    );
    return DevReport.fromJson((row as Map).cast(), full: true);
  }

  Future<ReportCounts> counts() async {
    final j = ((await _db.rpc<dynamic>('dev_report_counts')) as Map).cast<String, dynamic>();
    int n(String k) => (j[k] as num?)?.toInt() ?? 0;
    return (open: n('new'), inProgress: n('in_progress'), errorsToday: n('errors_today'));
  }

  /// Podpisany adres zrzutu ekranu na 10 minut (prywatny zasobnik `app-reports`, czytają tylko członkowie zespołu).
  Future<String> screenshotUrl(String path) => _db.storage.from('app-reports').createSignedUrl(path, 600);

  Future<List<DevWebhook>> webhooks() async {
    final rows = await _db.rpc<dynamic>('dev_webhooks');
    return [for (final r in rows as List? ?? const []) DevWebhook.fromJson((r as Map).cast())];
  }

  /// [token] null zostawia obecny, pusty napis go usuwa.
  Future<String> saveWebhook({
    String? id,
    required String name,
    required String url,
    String? token,
    required WebhookFormat format,
    required Set<String> apps,
    required Set<String> kinds,
    required bool enabled,
  }) async {
    final saved = await _db.rpc<dynamic>(
      'dev_save_webhook',
      params: {
        'p_id': id,
        'p_name': name,
        'p_url': url,
        'p_token': token,
        'p_format': format.key,
        'p_apps': apps.toList(),
        'p_kinds': kinds.toList(),
        'p_enabled': enabled,
      },
    );
    return '$saved';
  }

  Future<void> deleteWebhook(String id) => _db.rpc<void>('dev_delete_webhook', params: {'p_id': id});

  Future<void> testWebhook(String id) => _db.rpc<dynamic>('dev_test_webhook', params: {'p_id': id});

  Future<List<DevApiToken>> apiTokens() async {
    final rows = await _db.rpc<dynamic>('dev_api_tokens');
    return [for (final r in rows as List? ?? const []) DevApiToken.fromJson((r as Map).cast())];
  }

  /// Cały token widać tylko teraz: baza trzyma jego skrót.
  Future<String> createApiToken(String name) async => '${await _db.rpc<dynamic>('dev_create_api_token', params: {'p_name': name})}';

  Future<void> revokeApiToken(String id) => _db.rpc<void>('dev_revoke_api_token', params: {'p_id': id});

  /// Adres API dla botów (funkcja Edge `tabledev-api`).
  static String apiUrl(String supabaseUrl) => '${supabaseUrl.replaceAll(RegExp(r'/+$'), '')}/functions/v1/tabledev-api';
}
