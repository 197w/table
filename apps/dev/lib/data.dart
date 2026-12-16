import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:table_core/table_core.dart' show AppFailure;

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

// ---------------------------------------------------------------
// Lokale i zgłoszenia ze strony Table (0112)
// ---------------------------------------------------------------

String? _str(Object? v) => v == null || '$v'.trim().isEmpty ? null : '$v';
int _int(Object? v) => (v as num?)?.toInt() ?? 0;

/// Lokal w TableDev: wiersz wyszukiwarki, widżetów i zgłoszeń (`private.dev_restaurant_card`).
class DevRestaurant {
  const DevRestaurant({
    required this.id,
    required this.name,
    required this.createdAt,
    this.city,
    this.address,
    this.cuisine,
    this.phone,
    this.plan = 'free',
    this.listed = false,
    this.verified = false,
    this.firstListedAt,
    this.hasCover = false,
    this.isExample = false,
    this.nip,
    this.ownerEmail,
    this.verification,
    this.proPending = false,
    this.at,
  });

  final String id;
  final String name;
  final DateTime createdAt;
  final String? city;
  final String? address;
  final String? cuisine;
  final String? phone;
  final String plan;

  /// Widoczny dla gości w aplikacji Table.
  final bool listed;

  /// Zweryfikowany przez Table (`first_listed_at`).
  final bool verified;
  final DateTime? firstListedAt;
  final bool hasCover;

  /// Dane testowe (lokale z plików seed).
  final bool isExample;
  final String? nip;
  final String? ownerEmail;

  /// Decyzja zespołu: `verified`, `rejected` albo null (bez decyzji w TableDev).
  final String? verification;

  /// Zamówienie Pro czeka na fakturę i włączenie.
  final bool proPending;

  /// Chwila z widżetu: otwarcia z wyszukiwarki albo weryfikacji.
  final DateTime? at;

  bool get isPro => plan == 'pro';
  bool get rejected => !verified && verification == 'rejected';

  /// „ul. Lipowa 12, Białystok”.
  String get place => [?_str(address), ?_str(city)].join(', ');

  /// Stan dla zespołu: „Widoczny”, „Ukryty”, „Do weryfikacji”, „Odrzucony”.
  String get stateLabel => listed
      ? 'Widoczny'
      : verified
      ? 'Ukryty'
      : rejected
      ? 'Odrzucony'
      : 'Do weryfikacji';

  factory DevRestaurant.fromJson(Map<String, dynamic> j) => DevRestaurant(
    id: '${j['id']}',
    name: '${j['name'] ?? ''}',
    createdAt: _date(j['created_at']) ?? DateTime.now(),
    city: _str(j['city']),
    address: _str(j['address']),
    cuisine: _str(j['cuisine']),
    phone: _str(j['phone']),
    plan: '${j['plan'] ?? 'free'}',
    listed: j['listed'] == true,
    verified: j['verified'] == true,
    firstListedAt: _date(j['first_listed_at']),
    hasCover: j['has_cover'] == true,
    isExample: j['is_example'] == true,
    nip: _str(j['nip']),
    ownerEmail: _str(j['owner_email']),
    verification: _str(j['verification']),
    proPending: j['pro_pending'] == true,
    at: _date(j['at']),
  );
}

/// Widżety pod wyszukiwarką (`dev_restaurants_home`).
class RestaurantsHome {
  const RestaurantsHome({
    this.recent = const [],
    this.added = const [],
    this.addedCount = 0,
    this.restaurants = 0,
    this.listed = 0,
    this.pro = 0,
  });

  /// Ostatnio otwarte z wyszukiwarki.
  final List<DevRestaurant> recent;

  /// Zweryfikowane przez zalogowaną osobę.
  final List<DevRestaurant> added;
  final int addedCount;

  /// Liczby lokali bez danych testowych: wszystkie, widoczne, z planem Pro.
  final int restaurants;
  final int listed;
  final int pro;

  factory RestaurantsHome.fromJson(Map<String, dynamic> j) => RestaurantsHome(
    recent: [for (final r in j['recent'] as List? ?? const []) DevRestaurant.fromJson((r as Map).cast())],
    added: [for (final r in j['added'] as List? ?? const []) DevRestaurant.fromJson((r as Map).cast())],
    addedCount: _int(j['added_count']),
    restaurants: _int(j['restaurants']),
    listed: _int(j['listed']),
    pro: _int(j['pro']),
  );
}

/// Konto Table przypisane do lokalu (`restaurant_staff`).
typedef DevAccount = ({String email, String role, DateTime? since});

/// Zamówienie planu Pro (`private.pro_orders`).
class DevProOrder {
  const DevProOrder({
    required this.id,
    required this.status,
    required this.createdAt,
    this.handledAt,
    this.handledBy,
    this.company,
    this.priceNetGrosze = 0,
    this.note,
  });

  final String id;
  final SiteRequestStatus status;
  final DateTime createdAt;
  final DateTime? handledAt;
  final String? handledBy;
  final String? company;
  final int priceNetGrosze;
  final String? note;

  factory DevProOrder.fromJson(Map<String, dynamic> j) => DevProOrder(
    id: '${j['id']}',
    status: SiteRequestStatus.from(j['status'] as String?),
    createdAt: _date(j['created_at']) ?? DateTime.now(),
    handledAt: _date(j['handled_at']),
    handledBy: _str(j['handled_by']),
    company: _str(j['company']),
    priceNetGrosze: _int(j['price_net_grosze']),
    note: _str(j['note']),
  );
}

/// Cały lokal dla zespołu (`dev_restaurant`).
class DevRestaurantDetails {
  const DevRestaurantDetails({
    required this.restaurant,
    this.description,
    this.lat,
    this.lng,
    this.deliveryEnabled = false,
    this.pickupEnabled = false,
    this.removedExtensions = const [],
    this.owner = const {},
    this.accounts = const [],
    this.staff = 0,
    this.menuItems = 0,
    this.orders30d = 0,
    this.reservations30d = 0,
    this.lastOrderAt,
    this.verifiedBy,
    this.verifiedAt,
    this.verificationNote,
    this.proOrders = const [],
  });

  final DevRestaurant restaurant;
  final String? description;
  final double? lat;
  final double? lng;
  final bool deliveryEnabled;
  final bool pickupEnabled;
  final List<String> removedExtensions;

  /// Dane właściciela (`restaurant_owner_details`): name, phone, email, company, nip, company_address.
  final Map<String, String> owner;
  final List<DevAccount> accounts;
  final int staff;
  final int menuItems;
  final int orders30d;
  final int reservations30d;
  final DateTime? lastOrderAt;
  final String? verifiedBy;
  final DateTime? verifiedAt;
  final String? verificationNote;
  final List<DevProOrder> proOrders;

  factory DevRestaurantDetails.fromJson(Map<String, dynamic> j) {
    final counts = (j['counts'] as Map?)?.cast<String, dynamic>() ?? const {};
    final ver = (j['verification_info'] as Map?)?.cast<String, dynamic>();
    return DevRestaurantDetails(
      restaurant: DevRestaurant.fromJson(j),
      description: _str(j['description']),
      lat: (j['lat'] as num?)?.toDouble(),
      lng: (j['lng'] as num?)?.toDouble(),
      deliveryEnabled: j['delivery_enabled'] == true,
      pickupEnabled: j['pickup_enabled'] == true,
      removedExtensions: [for (final e in j['removed_extensions'] as List? ?? const []) '$e'],
      owner: {
        for (final e in ((j['owner'] as Map?) ?? const {}).entries)
          '${e.key}': ?_str(e.value),
      },
      accounts: [
        for (final a in j['accounts'] as List? ?? const [])
          (
            email: '${(a as Map)['email'] ?? ''}',
            role: '${a['role'] ?? ''}',
            since: _date(a['since']),
          ),
      ],
      staff: _int(counts['staff']),
      menuItems: _int(counts['menu_items']),
      orders30d: _int(counts['orders_30d']),
      reservations30d: _int(counts['reservations_30d']),
      lastOrderAt: _date(counts['last_order_at']),
      verifiedBy: _str(ver?['by']),
      verifiedAt: _date(ver?['at']),
      verificationNote: _str(ver?['note']),
      proOrders: [for (final o in j['pro_orders'] as List? ?? const []) DevProOrder.fromJson((o as Map).cast())],
    );
  }
}

/// Rodzaj zgłoszenia ze strony Table.
enum SiteRequestKind {
  restaurant('restaurant', 'Nowy lokal'),
  pro('pro', 'Plan Pro');

  const SiteRequestKind(this.key, this.label);

  final String key;
  final String label;

  static SiteRequestKind from(String? key) => key == 'pro' ? pro : restaurant;
}

/// Stan zgłoszenia ze strony: lokal (do sprawdzenia, zweryfikowany, odrzucony) albo zamówienie Pro (czeka,
/// włączone, odrzucone, wycofane przez właściciela).
enum SiteRequestStatus {
  pending('pending', 'Do sprawdzenia'),
  verified('verified', 'Zweryfikowany'),
  active('active', 'Pro włączony'),
  rejected('rejected', 'Odrzucone'),
  cancelled('cancelled', 'Wycofane');

  const SiteRequestStatus(this.key, this.label);

  final String key;
  final String label;

  bool get done => this != pending;

  static SiteRequestStatus from(String? key) => values.firstWhere((s) => s.key == key, orElse: () => pending);
}

/// Zgłoszenie ze strony Table (`dev_site_requests`): lokal do weryfikacji albo zamówienie planu Pro.
class SiteRequest {
  const SiteRequest({
    required this.id,
    required this.kind,
    required this.status,
    required this.createdAt,
    required this.restaurant,
    this.handledAt,
    this.handledBy,
    this.note,
    this.orderedBy,
    this.invoiceCompany,
    this.invoiceAddress,
    this.invoiceNip,
    this.invoiceEmail,
    this.priceNetGrosze = 0,
  });

  /// Id lokalu (nowy lokal) albo zamówienia Pro.
  final String id;
  final SiteRequestKind kind;
  final SiteRequestStatus status;
  final DateTime createdAt;
  final DevRestaurant restaurant;
  final DateTime? handledAt;
  final String? handledBy;
  final String? note;
  final String? orderedBy;
  final String? invoiceCompany;
  final String? invoiceAddress;
  final String? invoiceNip;
  final String? invoiceEmail;
  final int priceNetGrosze;

  /// Konto, które wysłało zgłoszenie: zamawiający Pro albo właściciel lokalu.
  String? get sender => kind == SiteRequestKind.pro ? orderedBy ?? restaurant.ownerEmail : restaurant.ownerEmail;

  factory SiteRequest.fromJson(Map<String, dynamic> j) => SiteRequest(
    id: '${j['id']}',
    kind: SiteRequestKind.from(j['kind'] as String?),
    status: SiteRequestStatus.from(j['status'] as String?),
    createdAt: _date(j['created_at']) ?? DateTime.now(),
    restaurant: DevRestaurant.fromJson(((j['restaurant'] as Map?) ?? const {}).cast()),
    handledAt: _date(j['handled_at']),
    handledBy: _str(j['handled_by']),
    note: _str(j['note']),
    orderedBy: _str(j['ordered_by']),
    invoiceCompany: _str(j['invoice_company']),
    invoiceAddress: _str(j['invoice_address']),
    invoiceNip: _str(j['invoice_nip']),
    invoiceEmail: _str(j['invoice_email']),
    priceNetGrosze: _int(j['price_net_grosze']),
  );
}

/// Liczby do kropek w pasku: nowe zgłoszenia błędów, lokale do weryfikacji i zamówienia Pro do włączenia.
typedef DevBadges = ({int reportsNew, int restaurantsPending, int proPending});

/// Współrzędne wklejone z mapy: „53.1325, 23.1688” albo „53,1325 23,1688”. Null: nie da się odczytać.
({double lat, double lng})? parseCoordinates(String raw) {
  final numbers = RegExp(r'-?\d+(?:[.,]\d+)?').allMatches(raw).map((m) => double.tryParse(m[0]!.replaceAll(',', '.'))).toList();
  if (numbers.length != 2 || numbers.contains(null)) return null;
  return (lat: numbers[0]!, lng: numbers[1]!);
}

/// Filtry listy zgłoszeń. Null: wszystkie.
typedef ReportFilter = ({ReportStatus? status, String? app, ReportKind? kind, String search});

/// Konto przy logowaniu do TableDev (`dev_account`, 0118): czy jest w zespole i czy musi jeszcze zmienić hasło
/// tymczasowe (działa 7 dni, potem [expired]). Od 0119 też stanowisko i jego uprawnienia (klucze [DevPermission]).
class DevLogin {
  const DevLogin({
    required this.member,
    this.mustChangePassword = false,
    this.expired = false,
    this.validUntil,
    this.position,
    this.permissions = const {},
  });

  final bool member;
  final bool mustChangePassword;
  final bool expired;
  final DateTime? validUntil;
  final String? position;
  final Set<String> permissions;

  factory DevLogin.fromJson(Map<String, dynamic> j) => DevLogin(
    member: j['member'] == true,
    mustChangePassword: j['must_change_password'] == true,
    expired: j['expired'] == true,
    validUntil: _date(j['valid_until']),
    position: j['position'] as String?,
    permissions: {for (final p in j['permissions'] as List? ?? const []) '$p'},
  );
}

/// Uprawnienia stanowisk zespołu Table (0119, prośba użytkownika: „wygląd »Pracownicy« w TableDev ma być podobny jak
/// w Table, przy okazji dodaj stanowiska”), jak [StaffPermission] w panelu. Klucze takie same jak
/// `private.dev_all_permissions()`; nowe dopisujemy w obu miejscach. Baza pilnuje każdego w funkcjach `dev_*`.
enum DevPermission {
  restaurants('restaurants', 'Lokale', 'Lokale', 'Wyszukiwarka lokali, strona lokalu i jego statystyki'),
  ownerDetails('owner_details', 'Lokale', 'Dane właściciela', 'Zmiana danych właściciela na stronie lokalu'),
  requests('requests', 'Lokale', 'Zgłoszenia ze strony', 'Weryfikacja nowych lokali i zamówienia planu Pro'),
  remote('remote', 'Lokale', 'Zdalne sterowanie', 'Otwieranie panelu lokalu z prawami właściciela'),
  reports('reports', 'Aplikacje', 'Błędy i problemy', 'Zgłoszenia błędów i problemów ze wszystkich aplikacji'),
  integrations('integrations', 'Aplikacje', 'Integracje', 'Webhooki i tokeny API dla botów'),
  team('team', 'Zespół', 'Pracownicy', 'Dodawanie osób, hasła tymczasowe, zmiana stanowiska i usuwanie'),
  positions('positions', 'Zespół', 'Stanowiska', 'Tworzenie stanowisk i zmiana ich uprawnień');

  const DevPermission(this.key, this.group, this.label, this.description);

  final String key;
  final String group;
  final String label;
  final String description;

  static DevPermission? byKey(String key) => values.where((p) => p.key == key).firstOrNull;
}

/// Stanowisko w zespole Table (`dev_positions`, 0119). [system] to Administrator: zawsze wszystkie uprawnienia,
/// bez zmiany i usuwania. [mine]: stanowisko zalogowanej osoby (swojego nie zmienia się samemu).
class DevPosition {
  const DevPosition({
    required this.id,
    required this.name,
    this.system = false,
    this.permissions = const {},
    this.members = 0,
    this.mine = false,
  });

  final String id;
  final String name;
  final bool system;
  final Set<String> permissions;
  final int members;
  final bool mine;

  /// Czy osoba z uprawnieniami [my] może zmienić albo usunąć to stanowisko (jak sprawdza baza).
  bool editableWith(Set<String> my) =>
      !system && !mine && my.contains(DevPermission.positions.key) && my.containsAll(permissions);

  factory DevPosition.fromJson(Map<String, dynamic> j) => DevPosition(
    id: j['id'] as String,
    name: j['name'] as String? ?? '',
    system: j['system'] == true,
    permissions: {for (final p in j['permissions'] as List? ?? const []) '$p'},
    members: (j['members'] as num?)?.toInt() ?? 0,
    mine: j['mine'] == true,
  );
}

/// Osoba z zespołu Table w zakładce „Pracownicy” (`dev_team`, 0118).
class TeamMember {
  const TeamMember({
    required this.userId,
    required this.email,
    this.addedAt,
    this.addedBy,
    this.lastSignInAt,
    this.mustChangePassword = false,
    this.validUntil,
    this.me = false,
    this.positionId,
  });

  final String userId;
  final String email;
  final DateTime? addedAt;

  /// E-mail osoby, która dodała (wpisy sprzed 0118 go nie mają).
  final String? addedBy;
  final DateTime? lastSignInAt;

  /// Ma hasło tymczasowe, ważne do [validUntil]: nie ustawiła jeszcze własnego.
  final bool mustChangePassword;
  final DateTime? validUntil;
  final bool me;

  /// Stanowisko (0119); null tylko u wpisu dodanego ręcznie, który liczy się jak Administrator.
  final String? positionId;

  bool get expired => mustChangePassword && validUntil != null && validUntil!.isBefore(DateTime.now());

  factory TeamMember.fromJson(Map<String, dynamic> j) => TeamMember(
    userId: j['user_id'] as String,
    email: j['email'] as String? ?? '',
    addedAt: _date(j['added_at']),
    addedBy: j['added_by'] as String?,
    lastSignInAt: _date(j['last_sign_in_at']),
    mustChangePassword: j['must_change_password'] == true,
    validUntil: _date(j['valid_until']),
    me: j['me'] == true,
    positionId: j['position_id'] as String?,
  );
}

/// Wynik dodania pracownika albo nowego hasła tymczasowego (funkcja Edge `tabledev-team`). [password] widać tylko
/// teraz; null, gdy konto już istniało i ma własne hasło ([existing]).
class TeamAccount {
  const TeamAccount({required this.email, this.password, this.validUntil, this.existing = false});

  final String email;
  final String? password;
  final DateTime? validUntil;
  final bool existing;

  factory TeamAccount.fromJson(Map<String, dynamic> j) => TeamAccount(
    email: j['email'] as String? ?? '',
    password: j['password'] as String?,
    validUntil: _date(j['valid_until']),
    existing: j['existing'] == true,
  );
}

/// Otwarte zdalne sterowanie (`dev_remote_start`, 0118): sesja i lokal w kształcie `panel_my_restaurants`.
class RemoteSession {
  const RemoteSession({required this.id, required this.expiresAt, required this.restaurant});

  final String id;
  final DateTime expiresAt;
  final Map<String, dynamic> restaurant;

  factory RemoteSession.fromJson(Map<String, dynamic> j) => RemoteSession(
    id: j['session_id'] as String,
    expiresAt: _date(j['expires_at']) ?? DateTime.now(),
    restaurant: (j['restaurant'] as Map).cast(),
  );
}

/// Sesja zdalnego sterowania w historii lokalu (`dev_remote_history`).
class RemoteVisit {
  const RemoteVisit({required this.email, required this.startedAt, this.endedAt, this.active = false});

  final String email;
  final DateTime startedAt;

  /// Wyjście z panelu albo koniec ważności sesji; null, gdy trwa.
  final DateTime? endedAt;
  final bool active;

  factory RemoteVisit.fromJson(Map<String, dynamic> j) => RemoteVisit(
    email: j['email'] as String? ?? '',
    startedAt: _date(j['started_at']) ?? DateTime.now(),
    endedAt: _date(j['ended_at']),
    active: j['active'] == true,
  );
}

/// Komunikat po polsku dla błędu zmiany hasła z Supabase Auth.
String passwordErrorText(AuthException e) {
  if (e is AuthWeakPasswordException) {
    final reasons = [
      if (e.reasons.contains('length')) 'jest za krótkie',
      if (e.reasons.contains('characters')) 'potrzebuje małych i wielkich liter, cyfr i znaku specjalnego',
      if (e.reasons.contains('pwned')) 'wyciekło kiedyś z innej strony, wybierz inne',
    ];
    return reasons.isEmpty ? 'Hasło jest za słabe. Wybierz dłuższe.' : 'To hasło ${reasons.join(' i ')}.';
  }
  return switch (e.code) {
    'same_password' => 'Nowe hasło musi być inne niż tymczasowe.',
    'reauthentication_needed' => 'Zaloguj się jeszcze raz i od razu ustaw hasło.',
    _ => 'Nie udało się zmienić hasła. Spróbuj ponownie.',
  };
}

/// Dostęp przez funkcje `dev_*` (zgłoszenia błędów i boty 0111, lokale i zgłoszenia ze strony 0112). Każda sprawdza
/// w bazie, czy konto jest w `private.table_devs`.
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

  /// Stan konta przy logowaniu: w zespole, z hasłem tymczasowym do zmiany albo po jego terminie (0118).
  Future<DevLogin> account() async => DevLogin.fromJson(((await _db.rpc<dynamic>('dev_account')) as Map).cast());

  /// Pierwsze logowanie z hasłem tymczasowym: własne hasło w Supabase Auth, potem baza sprawdza, że hasło jest
  /// już inne, i wpuszcza do TableDev (`dev_password_changed`).
  Future<void> changePassword(String password) async {
    try {
      await _db.auth.updateUser(UserAttributes(password: password));
    } on AuthException catch (e) {
      throw AppFailure(passwordErrorText(e));
    }
    await _guard(() => _db.rpc<void>('dev_password_changed'));
  }

  // Pracownicy zespołu (0118)

  Future<List<TeamMember>> team() async {
    final rows = await _guard(() => _db.rpc<dynamic>('dev_team'));
    return [for (final r in rows as List? ?? const []) TeamMember.fromJson((r as Map).cast())];
  }

  /// Nowe konto z hasłem tymczasowym (albo sam dostęp dla konta, które ma już własne hasło) na stanowisku.
  Future<TeamAccount> addTeamMember(String email, String positionId) =>
      _team({'action': 'create', 'email': email.trim(), 'position_id': positionId});

  /// Nowe hasło tymczasowe dla osoby, która jeszcze nie ustawiła własnego (zgubione albo po terminie).
  Future<TeamAccount> resetTeamPassword(String userId) => _team({'action': 'reset', 'user_id': userId});

  /// Odbiera dostęp do TableDev; konto Table zostaje.
  Future<void> removeTeamMember(String userId) =>
      _guard(() => _db.rpc<void>('dev_team_remove', params: {'p_user_id': userId}));

  /// Stanowisko osoby z zespołu (0119).
  Future<void> setTeamPosition(String userId, String positionId) => _guard(
    () => _db.rpc<void>('dev_team_set_position', params: {'p_user_id': userId, 'p_position_id': positionId}),
  );

  // Stanowiska zespołu (0119)

  Future<List<DevPosition>> positions() async {
    final rows = await _guard(() => _db.rpc<dynamic>('dev_positions'));
    return [for (final r in rows as List? ?? const []) DevPosition.fromJson((r as Map).cast())];
  }

  /// Nowe stanowisko ([id] null) albo zmiana nazwy i uprawnień. Zwraca id.
  Future<String> savePosition({String? id, required String name, required Set<String> permissions}) async {
    final res = await _guard(
      () => _db.rpc<dynamic>(
        'dev_save_position',
        params: {'p_id': id, 'p_name': name.trim(), 'p_permissions': permissions.toList()..sort()},
      ),
    );
    return '$res';
  }

  Future<void> deletePosition(String id) => _guard(() => _db.rpc<void>('dev_delete_position', params: {'p_id': id}));

  Future<TeamAccount> _team(Map<String, dynamic> body) async {
    try {
      final res = await _db.functions.invoke('tabledev-team', body: body);
      return TeamAccount.fromJson((res.data as Map).cast());
    } on FunctionException catch (e) {
      final details = e.details;
      final message = details is Map ? details['error'] : null;
      throw AppFailure(
        message is String && message.isNotEmpty ? message : 'Nie udało się zapisać konta. Spróbuj ponownie.',
      );
    }
  }

  // Zdalne sterowanie panelem lokalu (0118)

  /// Otwiera sesję na 30 minut: w tym lokalu konto ma prawa właściciela.
  Future<RemoteSession> startRemote(String restaurantId) async => RemoteSession.fromJson(
    ((await _guard(() => _db.rpc<dynamic>('dev_remote_start', params: {'p_restaurant_id': restaurantId}))) as Map)
        .cast(),
  );

  /// Sygnał z otwartego panelu: sesja trwa kolejne 30 minut. Błąd, gdy sesja już się skończyła.
  Future<DateTime> keepRemote(String sessionId) async {
    final expires = await _guard(() => _db.rpc<dynamic>('dev_remote_keepalive', params: {'p_session_id': sessionId}));
    return _date(expires) ?? DateTime.now();
  }

  /// Lokal na nowo w otwartej sesji (panel po zmianie ustawień). Błąd, gdy sesja się skończyła.
  Future<Map<String, dynamic>> remoteRestaurant(String restaurantId) async =>
      ((await _guard(() => _db.rpc<dynamic>('dev_remote_restaurant', params: {'p_restaurant_id': restaurantId})))
              as Map)
          .cast();

  Future<void> endRemote(String sessionId) => _db.rpc<void>('dev_remote_end', params: {'p_session_id': sessionId});

  /// Ostatnie sesje zdalnego sterowania lokalu (do 20).
  Future<List<RemoteVisit>> remoteHistory(String restaurantId) async {
    final rows = await _guard(() => _db.rpc<dynamic>('dev_remote_history', params: {'p_restaurant_id': restaurantId}));
    return [for (final r in rows as List? ?? const []) RemoteVisit.fromJson((r as Map).cast())];
  }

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

  // Lokale i zgłoszenia ze strony (0112)

  Future<List<DevRestaurant>> searchRestaurants(String query) async {
    final rows = await _db.rpc<dynamic>('dev_search_restaurants', params: {'p_query': query.trim()});
    return [for (final r in rows as List? ?? const []) DevRestaurant.fromJson((r as Map).cast())];
  }

  Future<RestaurantsHome> restaurantsHome() async =>
      RestaurantsHome.fromJson(((await _db.rpc<dynamic>('dev_restaurants_home')) as Map).cast());

  /// Lokal otwarty z wyszukiwarki: na początek „Ostatnio wyszukiwane”.
  Future<void> rememberRestaurant(String id) => _db.rpc<void>('dev_remember_restaurant', params: {'p_restaurant_id': id});

  Future<DevRestaurantDetails> restaurant(String id) async => DevRestaurantDetails.fromJson(
    ((await _db.rpc<dynamic>('dev_restaurant', params: {'p_restaurant_id': id})) as Map).cast(),
  );

  Future<List<SiteRequest>> siteRequests() async {
    final rows = await _db.rpc<dynamic>('dev_site_requests');
    return [for (final r in rows as List? ?? const []) SiteRequest.fromJson((r as Map).cast())];
  }

  Future<DevBadges> badges() async {
    final j = ((await _db.rpc<dynamic>('dev_badges')) as Map).cast<String, dynamic>();
    return (
      reportsNew: _int(j['reports_new']),
      restaurantsPending: _int(j['restaurants_pending']),
      proPending: _int(j['pro_pending']),
    );
  }

  /// Weryfikacja lokalu ze strony. Bez współrzędnych zostaje położenie przybliżone z rejestracji.
  Future<void> verifyRestaurant(String id, {double? lat, double? lng, String? note}) => _db.rpc<void>(
    'dev_verify_restaurant',
    params: {'p_restaurant_id': id, 'p_lat': lat, 'p_lng': lng, 'p_note': note},
  );

  Future<void> rejectRestaurant(String id, {String? note}) =>
      _db.rpc<void>('dev_reject_restaurant', params: {'p_restaurant_id': id, 'p_note': note});

  /// Zamówienie Pro po wpłacie: lokal dostaje plan Pro.
  Future<void> activatePro(String orderId, {String? note}) =>
      _db.rpc<void>('dev_activate_pro', params: {'p_order_id': orderId, 'p_note': note});

  Future<void> rejectPro(String orderId, {String? note}) =>
      _db.rpc<void>('dev_reject_pro', params: {'p_order_id': orderId, 'p_note': note});

  /// Dane właściciela lokalu (0115, `dev_set_owner_details`). Puste pole czyści wartość. Baza sprawdza NIP (10 cyfr),
  /// e-mail i telefon (co najmniej 9 cyfr) i odpowiada po polsku.
  Future<void> setOwnerDetails(String restaurantId, Map<String, String> owner) => _guard(
    () => _db.rpc<void>(
      'dev_set_owner_details',
      params: {
        'p_restaurant_id': restaurantId,
        'p_owner_name': owner['name'],
        'p_owner_phone': owner['phone'],
        'p_owner_email': owner['email'],
        'p_company_name': owner['company'],
        'p_nip': owner['nip'],
        'p_company_address': owner['company_address'],
      },
    ),
  );

  /// Statystyki lokalu jak w panelu (0115): `dev_stats`, `dev_occasion_stats`, `dev_sales_stats`,
  /// `dev_inventory_usage`, `dev_team_stats`, `dev_team_summary` i `dev_business_day` przyjmują te same parametry co
  /// funkcje `panel_*` i zwracają ich wynik (listy jako tablice JSON).
  Future<dynamic> statsRpc(String function, Map<String, dynamic> params) =>
      _guard(() => _db.rpc<dynamic>(function, params: params));

  /// Komunikaty z funkcji w bazie są po polsku: pokazujemy je zamiast ogólnego błędu.
  static Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on PostgrestException catch (e) {
      if (e.code == 'P0001' && e.message.isNotEmpty) throw AppFailure(e.message);
      rethrow;
    }
  }

  /// Adres API dla botów (funkcja Edge `tabledev-api`).
  static String apiUrl(String supabaseUrl) => '${supabaseUrl.replaceAll(RegExp(r'/+$'), '')}/functions/v1/tabledev-api';
}
