import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthState;
import 'package:table_core/table_core.dart';
import 'package:table_dev/app.dart';
import 'package:table_dev/integrations_screen.dart';
import 'package:table_dev/remote_control.dart';
import 'package:table_dev/reports_screen.dart';
import 'package:table_panel/app/updater.dart' show availableUpdateProvider;
import 'package:table_panel/data/models.dart' show PanelRestaurant;
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/shared/side_panel.dart' show SheetField;

Map<String, dynamic> _card(String id, String name, {bool verified = false, String? verification, bool pro = false}) => {
  'id': id,
  'name': name,
  'created_at': '2026-12-09T10:00:00Z',
  'city': 'Białystok',
  'address': 'Lipowa 12',
  'cuisine': 'polska',
  'plan': pro ? 'pro' : 'free',
  'listed': verified,
  'verified': verified,
  'first_listed_at': verified ? '2026-12-09T12:00:00Z' : null,
  'nip': '5420000000',
  'owner_email': 'wlasciciel@lokal.test',
  'verification': verification,
};

/// Udawana baza: dwa zgłoszenia błędów, webhook, token, trzy lokale i dwa zgłoszenia ze strony.
class _FakeRepo extends DevRepository {
  _FakeRepo() : super.offline();

  final calls = <String>[];
  ReportStatus status = ReportStatus.open;

  DevReport _error({bool full = false}) => DevReport.fromJson({
    'id': 41,
    'app': 'panel',
    'kind': 'error',
    'message': 'Bad state: No element',
    'status': status.key,
    'occurrences': 3,
    'created_at': '2026-12-10T08:00:00Z',
    'last_seen_at': '2026-12-10T09:30:00Z',
    'app_version': '0.59.0',
    'platform': 'windows',
    'os': 'windows 10.0.22631',
    'restaurant_name': 'REVE Restaurant',
    'member_name': 'Kasia',
    'has_screenshot': false,
    if (full) ...{
      'details': {
        'stack': '#0 Foo.bar (package:table_panel/features/deliveries/deliveries_screen.dart:120:5)',
        'log': ['09:29:58.100 [ekran] /dostawy', '09:30:00.004 [błąd] Bad state: No element'],
        'route': '/dostawy',
        'build': 'release',
      },
      'fingerprint': '0123456789abcdef',
      'dev_note': null,
    },
  }, full: full);

  DevReport get _user => DevReport.fromJson({
    'id': 42,
    'app': 'staff',
    'kind': 'user',
    'message': 'Nie mogę zgłosić problemu z dostawą.',
    'status': 'new',
    'occurrences': 1,
    'created_at': '2026-12-10T10:00:00Z',
    'last_seen_at': '2026-12-10T10:00:00Z',
  });

  @override
  String? get email => 'dev@table.test';

  @override
  Future<List<DevReport>> reports(ReportFilter f) async {
    calls.add('reports:${f.status?.key}:${f.app}:${f.kind?.key}');
    return [_user, _error()].where((r) => f.kind == null || r.kind == f.kind).toList();
  }

  @override
  Future<DevReport> report(int id) async => id == 41 ? _error(full: true) : _user;

  @override
  Future<DevReport> setReport(int id, {ReportStatus? status, String? note}) async {
    calls.add('set:$id:${status?.key}:$note');
    if (status != null) this.status = status;
    return _error(full: true);
  }

  @override
  Future<ReportCounts> counts() async => (open: 2, inProgress: 0, errorsToday: 1);

  @override
  Future<List<DevWebhook>> webhooks() async => [
    DevWebhook.fromJson({
      'id': 'w1',
      'name': 'OpenBot',
      'url': 'https://bot.example/hooks/agent',
      'has_token': true,
      'format': 'agent',
      'apps': ['panel', 'staff'],
      'kinds': ['user', 'error'],
      'enabled': true,
      'calls': [
        {'at': '2026-12-10T10:00:01Z', 'test': true, 'status_code': 200},
        {'at': '2026-12-10T09:30:01Z', 'test': false, 'report_id': 41, 'timed_out': true},
      ],
    }),
  ];

  @override
  Future<void> testWebhook(String id) async => calls.add('test:$id');

  @override
  Future<List<DevApiToken>> apiTokens() async => [
    DevApiToken.fromJson({'id': 't1', 'name': 'OpenBot', 'prefix': 'tdv_1a2b3c', 'created_at': '2026-12-09T10:00:00Z'}),
  ];

  @override
  Future<String> createApiToken(String name) async {
    calls.add('token:$name');
    return 'tdv_${'ab' * 24}';
  }

  bool verified = false;

  @override
  Future<DevBadges> badges() async => (reportsNew: 2, restaurantsPending: verified ? 0 : 1, proPending: 1);

  @override
  Future<RestaurantsHome> restaurantsHome() async => RestaurantsHome.fromJson({
    'recent': [
      {..._card('r1', 'Pierogarnia Na Mostku', verified: true, pro: true), 'at': '2026-12-11T09:00:00Z'},
    ],
    'added': [
      {..._card('r2', 'Gruzińska Chata', verified: true), 'at': '2026-12-10T09:00:00Z'},
    ],
    'added_count': 4,
    'restaurants': 12,
    'listed': 9,
    'pro': 3,
  });

  @override
  Future<List<DevRestaurant>> searchRestaurants(String query) async {
    calls.add('search:$query');
    return [DevRestaurant.fromJson(_card('r3', 'Bistro Nowe', verified: verified))];
  }

  @override
  Future<void> rememberRestaurant(String id) async => calls.add('remember:$id');

  @override
  Future<DevRestaurantDetails> restaurant(String id) async => DevRestaurantDetails.fromJson({
    // `dev_restaurant`: karta lokalu i szczegóły w jednym obiekcie.
    ..._card(id, id == 'r3' ? 'Bistro Nowe' : 'Pierogarnia Na Mostku', verified: verified || id != 'r3'),
    'lat': 53.13,
    'lng': 23.16,
    'owner': {...owner, 'updated_at': '2026-12-09T10:00:00Z'},
    'accounts': [
      {'email': 'wlasciciel@lokal.test', 'role': 'owner', 'since': '2026-12-09T10:00:00Z'},
    ],
    'counts': {'staff': 3, 'menu_items': 24, 'orders_30d': 0, 'reservations_30d': 0},
    'pro_orders': [
      if (id == 'r1') {'id': 'p1', 'status': 'pending', 'created_at': '2026-12-10T08:00:00Z', 'price_net_grosze': 100000},
    ],
  });

  @override
  Future<List<SiteRequest>> siteRequests() async => [
    SiteRequest.fromJson({
      'id': 'r3',
      'kind': 'restaurant',
      'status': verified ? 'verified' : 'pending',
      'created_at': '2026-12-09T10:00:00Z',
      'restaurant': _card('r3', 'Bistro Nowe', verified: verified),
    }),
    SiteRequest.fromJson({
      'id': 'p1',
      'kind': 'pro',
      'status': 'pending',
      'created_at': '2026-12-10T08:00:00Z',
      'ordered_by': 'wlasciciel@lokal.test',
      'invoice_company': 'Pierogi sp. z o.o.',
      'price_net_grosze': 100000,
      'restaurant': _card('r1', 'Pierogarnia Na Mostku', verified: true),
    }),
  ];

  @override
  Future<void> verifyRestaurant(String id, {double? lat, double? lng, String? note}) async {
    calls.add('verify:$id:$lat:$lng:$note');
    verified = true;
  }

  @override
  Future<void> activatePro(String orderId, {String? note}) async => calls.add('pro:$orderId:$note');

  Map<String, String> owner = {'name': 'Jan Kowalski', 'email': 'wlasciciel@lokal.test'};

  @override
  Future<void> setOwnerDetails(String restaurantId, Map<String, String> owner) async {
    calls.add('owner:$restaurantId:${owner['name']}:${owner['phone']}:${owner['nip']}:${owner['company']}');
    this.owner = {for (final e in owner.entries) if (e.value.isNotEmpty) e.key: e.value};
  }

  // Logowanie z hasłem tymczasowym i pracownicy zespołu (0118).
  DevLogin login = const DevLogin(member: true);

  @override
  bool get signedIn => true;

  @override
  Stream<AuthState> get authChanges => const Stream.empty();

  @override
  Future<DevLogin> account() async => login;

  @override
  Future<void> changePassword(String password) async {
    calls.add('password:$password');
    login = const DevLogin(member: true);
  }

  List<TeamMember> members = [
    TeamMember(userId: 'u1', email: 'dev@table.test', addedAt: DateTime(2026, 12, 10), me: true),
    TeamMember(
      userId: 'u2',
      email: 'nowy@table.test',
      addedBy: 'dev@table.test',
      addedAt: DateTime(2026, 12, 15),
      mustChangePassword: true,
      validUntil: DateTime(2099, 12, 22, 14, 5),
    ),
    TeamMember(
      userId: 'u3',
      email: 'stary@table.test',
      addedAt: DateTime(2026, 12, 11),
      lastSignInAt: DateTime(2026, 12, 16, 9, 30),
    ),
  ];

  @override
  Future<List<TeamMember>> team() async => members;

  @override
  Future<TeamAccount> addTeamMember(String email) async {
    calls.add('add:$email');
    members = [...members, TeamMember(userId: 'u4', email: email, mustChangePassword: true, validUntil: DateTime(2099, 12, 23))];
    return TeamAccount(email: email, password: 'Kx7m-Pq3r-Zt9w', validUntil: DateTime(2099, 12, 23, 14, 5));
  }

  @override
  Future<TeamAccount> resetTeamPassword(String userId) async {
    calls.add('reset:$userId');
    return TeamAccount(email: 'nowy@table.test', password: 'Ab3d-Ef4g-Hj5k', validUntil: DateTime(2099, 12, 23, 14, 5));
  }

  @override
  Future<void> removeTeamMember(String userId) async {
    calls.add('remove:$userId');
    members = [for (final m in members) if (m.userId != userId) m];
  }

  // Zdalne sterowanie (0118).
  List<RemoteVisit> visits = [];

  @override
  Future<RemoteSession> startRemote(String restaurantId) async {
    calls.add('remote:start:$restaurantId');
    return RemoteSession(
      id: 's1',
      expiresAt: DateTime.now().add(const Duration(minutes: 30)),
      restaurant: {
        'id': restaurantId,
        'name': 'Pierogarnia Na Mostku',
        'city': 'Białystok',
        'plan': 'pro',
        'role': 'owner',
        'listed': true,
        'day_close': '00:00',
        'removed_extensions': <String>[],
      },
    );
  }

  @override
  Future<DateTime> keepRemote(String sessionId) async {
    calls.add('remote:keep:$sessionId');
    return DateTime.now().add(const Duration(minutes: 30));
  }

  @override
  Future<void> endRemote(String sessionId) async {
    calls.add('remote:end:$sessionId');
    visits = [
      RemoteVisit(email: 'dev@table.test', startedAt: DateTime(2026, 12, 16, 10), endedAt: DateTime(2026, 12, 16, 10, 25)),
    ];
  }

  @override
  Future<List<RemoteVisit>> remoteHistory(String restaurantId) async => visits;

  /// Statystyki lokalu jak z funkcji `dev_*` (0115).
  @override
  Future<dynamic> statsRpc(String function, Map<String, dynamic> params) async {
    calls.add('$function:${params['p_restaurant_id']}');
    return switch (function) {
      'dev_sales_stats' => {
        'revenue': 154000,
        'orders': 12,
        'items': 30,
        'prev_revenue': 120000,
        'prev_orders': 10,
        'daily': [
          {'day': '2026-12-10', 'revenue': 154000, 'orders': 12},
        ],
        'top_items': [
          {'name': 'Pierogi ruskie', 'quantity': 9, 'revenue': 31500},
        ],
      },
      'dev_stats' => [
        {'day': '2026-12-10', 'views': 37, 'call_clicks': 2, 'reservations': 4, 'covers': 11, 'likes': 1, 'likes_total': 8},
      ],
      'dev_occasion_stats' => [],
      'dev_inventory_usage' => {'items': []},
      'dev_team_stats' => [
        {'member_id': 'm1', 'name': 'Kasia Nowak', 'position_name': 'Kelner', 'active': true, 'seconds': 27000, 'shifts': 3,
          'rate': 3000, 'earnings': 22500},
      ],
      'dev_team_summary' => {'revenue': 154000, 'tables': 12, 'guests': 30},
      'dev_business_day' => {'day': '2026-12-11', 'open_day': '2026-12-11', 'starts': '2026-12-11T05:00:00Z'},
      _ => throw StateError(function),
    };
  }
}

/// [app]: [child] to cała aplikacja z własnym `MaterialApp` (np. [TableDevApp]).
Future<void> _boot(WidgetTester tester, Widget child, {Size size = const Size(1400, 1000), bool app = false}) async {
  await initializeDateFormatting('pl_PL');
  await tester.runAsync(() async {
    final loader = FontLoader('packages/table_core/Geist');
    for (final weight in ['Regular', 'Medium', 'SemiBold']) {
      loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
    }
    await loader.load();
  });
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    app
        ? child
        : MaterialApp(
            theme: devTheme(),
            builder: (context, child) => ToastHost(child: child!),
            home: child,
          ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('kiedy: dziś, wczoraj, wcześniej', () async {
    await initializeDateFormatting('pl_PL');
    final now = DateTime(2026, 12, 10, 15);
    expect(whenText(DateTime(2026, 12, 10, 9, 5), now: now), 'dziś 09:05');
    expect(whenText(DateTime(2026, 12, 9, 23, 59), now: now), 'wczoraj 23:59');
    expect(whenText(DateTime(2026, 12, 3, 18, 42), now: now), '3 gru, 18:42');
    expect(whenText(DateTime(2025, 12, 3, 18, 42), now: now), '3 gru 2025, 18:42');
  });

  testWidgets('start na wyszukiwarce: widżety, wyszukanie i lokal na całym ekranie', (tester) async {
    final repo = _FakeRepo();
    await _boot(tester, DevShell(repository: repo));
    // Widżety pod wyszukiwarką i liczby lokali.
    expect(find.text('Ostatnio wyszukiwane'), findsOneWidget);
    expect(find.text('Dodane przez ciebie'), findsOneWidget);
    expect(find.text('Pierogarnia Na Mostku'), findsOneWidget);
    expect(find.text('Gruzińska Chata'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    // Liczba czekających zgłoszeń ze strony przy „Zgłoszenia” w pasku bocznym.
    expect(find.byTooltip('Zgłoszenia · czeka: 2'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'bistro');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('search:bistro'));
    expect(find.text('Ostatnio wyszukiwane'), findsNothing);
    await tester.tap(find.text('Bistro Nowe'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('remember:r3'));
    // Lokal na całym ekranie zamiast listy: nazwa, właściciel (bez pól technicznych), decyzje u góry.
    expect(find.text('Bistro Nowe'), findsOneWidget);
    expect(find.text('Wyszukiwarka'), findsOneWidget);
    expect(find.text('Jan Kowalski'), findsOneWidget);
    expect(find.text('24'), findsOneWidget);
    expect(find.text('updated_at'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Zweryfikuj'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Odrzuć'), findsOneWidget);

    // „‹ Wyszukiwarka” wraca do wyników z wpisanym tekstem.
    await tester.tap(find.text('Wyszukiwarka'));
    await tester.pumpAndSettle();
    expect(find.text('Jan Kowalski'), findsNothing);
    expect(find.text('Bistro Nowe'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'bistro'), findsOneWidget);
  });

  testWidgets('lokal: dane właściciela do zmiany i statystyki jak w panelu', (tester) async {
    final repo = _FakeRepo();
    await _boot(tester, DevShell(repository: repo));
    await tester.tap(find.text('Pierogarnia Na Mostku'));
    await tester.pumpAndSettle();
    expect(find.text('Dane właściciela'), findsOneWidget);

    // Formularz: zły NIP zatrzymuje zapis przy polu, dobry idzie do bazy.
    await tester.tap(find.widgetWithText(TextButton, 'Edytuj'));
    await tester.pumpAndSettle();
    Finder field(String label) =>
        find.descendant(of: find.widgetWithText(SheetField, label), matching: find.byType(TextField));
    expect(tester.widget<TextField>(field('Imię i nazwisko')).controller!.text, 'Jan Kowalski');
    await tester.enterText(field('NIP'), '123');
    await tester.enterText(field('Telefon'), '+48 600 100 200');
    await tester.enterText(field('Firma'), 'Pierogi sp. z o.o.');
    await tester.tap(find.widgetWithText(FilledButton, 'Zapisz'));
    await tester.pumpAndSettle();
    expect(find.text('NIP ma 10 cyfr.'), findsOneWidget);
    expect(repo.calls.where((c) => c.startsWith('owner:')), isEmpty);
    await tester.enterText(field('NIP'), '542-000-00-00');
    await tester.tap(find.widgetWithText(FilledButton, 'Zapisz'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('owner:r1:Jan Kowalski:+48 600 100 200:542-000-00-00:Pierogi sp. z o.o.'));
    expect(find.text('Pierogi sp. z o.o.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Zapisz'), findsNothing);

    // Statystyki: Sprzedaż i Goście z ekranu Statystyk panelu, dane z `dev_*`.
    await tester.tap(find.text('Statystyki'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('dev_sales_stats:r1'));
    expect(find.text('Obrót'), findsOneWidget);
    expect(find.text('Rachunki'), findsOneWidget);
    await tester.tap(find.byTooltip('Goście'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('dev_stats:r1'));
    // Kafel i przełącznik wykresu.
    expect(find.text('Wyświetlenia profilu'), findsNWidgets(2));
    expect(find.text('37'), findsOneWidget);

    // Statystyki zespołu z wynagrodzeniami.
    await tester.tap(find.text('Statystyki zespołu'));
    await tester.pumpAndSettle();
    expect(repo.calls, containsAll(['dev_team_stats:r1', 'dev_team_summary:r1']));
    expect(find.text('Kasia Nowak'), findsOneWidget);
    expect(find.text('Wynagrodzenia brutto'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('zgłoszenia ze strony: weryfikacja lokalu z położeniem i włączenie Pro', (tester) async {
    final repo = _FakeRepo();
    await _boot(tester, DevShell(repository: repo, initial: DevTab.requests));
    expect(find.text('Bistro Nowe'), findsOneWidget);
    expect(find.textContaining('Pierogi sp. z o.o. · '), findsOneWidget);

    await tester.tap(find.text('Bistro Nowe'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Zweryfikuj'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Położenie (opcjonalnie)'), 'abc');
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Zweryfikuj')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Wklej dwie liczby'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Położenie (opcjonalnie)'), '53.1325, 23.1688');
    await tester.enterText(find.widgetWithText(TextField, 'Notatka (opcjonalnie)'), 'NIP sprawdzony');
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Zweryfikuj')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('verify:r3:53.1325:23.1688:NIP sprawdzony'));
    // Zweryfikowany znika z „Do sprawdzenia”, a liczba w pasku spada.
    expect(find.byTooltip('Zgłoszenia · czeka: 1'), findsOneWidget);
    await tester.tap(find.text('Zgłoszenia').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pierogarnia Na Mostku'));
    await tester.pumpAndSettle();
    expect(find.text('Zamówienie Pro ze strony'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Włącz Pro'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Włącz Pro')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('pro:p1:null'));
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('błędy i problemy: filtry z liczbami, szczegóły ze stosem i dziennikiem, zmiana stanu', (tester) async {
    final repo = _FakeRepo();
    await _boot(tester, DevShell(repository: repo));
    await tester.tap(find.byTooltip('Aplikacje'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Błędy i problemy · czeka: 2'));
    await tester.pumpAndSettle();
    // Baza dostaje tylko wyszukiwanie, filtry działają w panelu.
    expect(repo.calls, contains('reports:null:null:null'));
    expect(find.text('Nie mogę zgłosić problemu z dostawą.'), findsOneWidget);
    expect(find.text('Bad state: No element'), findsOneWidget);

    await tester.tap(find.text('Bad state: No element'));
    await tester.pumpAndSettle();
    expect(find.text('#41'), findsOneWidget);
    expect(find.text('Stos błędu'), findsOneWidget);
    expect(find.textContaining('deliveries_screen.dart:120'), findsOneWidget);
    expect(find.textContaining('[ekran] /dostawy'), findsOneWidget);
    expect(find.text('REVE Restaurant'), findsWidgets);

    await tester.tap(find.widgetWithText(ChoiceChip, 'W toku').last);
    await tester.pump();
    expect(repo.calls, contains('set:41:in_progress:null'));
    await tester.pump(const Duration(seconds: 10));
    await tester.tap(find.byTooltip('Zamknij'));
    await tester.pumpAndSettle();

    // Rodzaj „Błąd aplikacji” chowa zgłoszenie od użytkownika.
    // Liczba przy filtrze liczy zgłoszenia po pozostałych filtrach (Nowe i W toku).
    await tester.tap(find.text('Błąd aplikacji (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Nie mogę zgłosić problemu z dostawą.'), findsNothing);
    expect(find.text('Bad state: No element'), findsOneWidget);
  });

  testWidgets('integracje: webhook z ostatnimi wysyłkami, próba i nowy token pokazany raz', (tester) async {
    final repo = _FakeRepo();
    await _boot(
      tester,
      IntegrationsScreen(repository: repo, supabaseUrl: 'https://projekt.supabase.co/'),
      size: const Size(1400, 2200),
    );
    expect(find.text('OpenBot'), findsNWidgets(2));
    expect(find.textContaining('https://projekt.supabase.co/functions/v1/tabledev-api'), findsWidgets);
    expect(find.textContaining('HTTP 200'), findsOneWidget);
    expect(find.textContaining('bot nie odpowiedział'), findsOneWidget);

    await tester.tap(find.text('Wyślij próbę'));
    await tester.pump();
    expect(repo.calls, contains('test:w1'));
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.text('Nowy token'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Utwórz'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('token:OpenBot'));
    expect(find.text('tdv_${'ab' * 24}'), findsOneWidget);
    await tester.tap(find.text('Gotowe'));
    await tester.pumpAndSettle();
    expect(find.text('tdv_${'ab' * 24}'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('logowanie: hasło tymczasowe do zmiany przed wejściem, po terminie i konto spoza zespołu', (tester) async {
    final repo = _FakeRepo()..login = DevLogin(member: true, mustChangePassword: true, validUntil: DateTime(2099, 12, 22, 14, 5));
    await _boot(tester, TableDevApp(repository: repo), app: true);
    // Zamiast TableDev tylko ustawienie hasła.
    expect(find.text('Ustaw własne hasło'), findsOneWidget);
    expect(find.textContaining('działa do 22.12.2099, 14:05'), findsOneWidget);
    expect(find.text('Ostatnio wyszukiwane'), findsNothing);

    Finder field(String label) => find.widgetWithText(TextField, label);
    final save = find.widgetWithText(FilledButton, 'Ustaw hasło i wejdź');
    await tester.enterText(field('Nowe hasło'), 'krotkie');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Hasło musi mieć co najmniej 8 znaków.'), findsOneWidget);
    await tester.enterText(field('Nowe hasło'), 'MojeNoweHaslo7');
    await tester.enterText(field('Powtórz nowe hasło'), 'MojeNoweHaslo8');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Hasła się różnią. Wpisz to samo hasło dwa razy.'), findsOneWidget);
    expect(repo.calls.where((c) => c.startsWith('password:')), isEmpty);
    await tester.enterText(field('Powtórz nowe hasło'), 'MojeNoweHaslo7');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(repo.calls, contains('password:MojeNoweHaslo7'));
    // Po zmianie od razu TableDev.
    expect(find.text('Ostatnio wyszukiwane'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    // Hasło tymczasowe po terminie: wejść się nie da.
    final expired = _FakeRepo()
      ..login = DevLogin(member: true, mustChangePassword: true, expired: true, validUntil: DateTime(2026, 12, 9, 8));
    await tester.pumpWidget(TableDevApp(repository: expired));
    await tester.pumpAndSettle();
    expect(find.text('Hasło tymczasowe wygasło'), findsOneWidget);
    expect(find.textContaining('ważne do 9.12.2026, 08:00'), findsOneWidget);
    expect(find.text('Ustaw własne hasło'), findsNothing);
    await tester.pumpWidget(const SizedBox());

    // Konto spoza zespołu.
    final outsider = _FakeRepo()..login = const DevLogin(member: false);
    await tester.pumpWidget(TableDevApp(repository: outsider));
    await tester.pumpAndSettle();
    expect(find.text('To konto nie ma dostępu do TableDev'), findsOneWidget);
    expect(find.textContaining('Zespół → Pracownicy'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pracownicy: zespół, nowe konto z hasłem tymczasowym pokazanym raz, nowe hasło i usunięcie', (tester) async {
    final repo = _FakeRepo();
    await _boot(tester, DevShell(repository: repo));
    await tester.tap(find.byTooltip('Zespół'));
    await tester.pumpAndSettle();
    expect(find.text('Pracownicy'), findsWidgets);
    // Swój wiersz z „Ty” (e-mail jest też w górnym pasku).
    expect(find.text('Ty'), findsOneWidget);
    expect(find.text('dodał(a) dev@table.test · w zespole od 15.12.2026'), findsOneWidget);
    expect(find.text('Czeka na pierwsze logowanie'), findsOneWidget);
    expect(find.text('hasło tymczasowe do 22.12.2099, 14:05'), findsOneWidget);
    expect(find.text('Aktywny'), findsNWidgets(2));
    expect(find.text('jeszcze nie'), findsNWidgets(2));
    // Siebie usunąć nie można, nowe hasło tylko dla osoby bez własnego.
    expect(find.widgetWithText(TextButton, 'Usuń'), findsNWidgets(2));
    expect(find.widgetWithText(TextButton, 'Nowe hasło'), findsOneWidget);

    // Dodanie: zły e-mail zatrzymuje, dobry zakłada konto i pokazuje hasło tymczasowe raz.
    await tester.tap(find.widgetWithText(FilledButton, 'Dodaj pracownika'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'E-mail pracownika'), 'kasia');
    await tester.tap(find.widgetWithText(FilledButton, 'Utwórz konto'));
    await tester.pumpAndSettle();
    expect(find.text('Wpisz poprawny adres e-mail.'), findsOneWidget);
    expect(repo.calls.where((c) => c.startsWith('add:')), isEmpty);
    await tester.enterText(find.widgetWithText(TextField, 'E-mail pracownika'), ' kasia@table.test ');
    await tester.tap(find.widgetWithText(FilledButton, 'Utwórz konto'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('add:kasia@table.test'));
    expect(find.text('Konto pracownika gotowe'), findsOneWidget);
    expect(find.text('Kx7m-Pq3r-Zt9w'), findsOneWidget);
    expect(find.textContaining('działa do 23.12.2099, 14:05'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Gotowe'));
    await tester.pumpAndSettle();
    expect(find.text('Kx7m-Pq3r-Zt9w'), findsNothing);
    expect(find.text('kasia@table.test'), findsOneWidget);

    // Nowe hasło tymczasowe dla osoby, która jeszcze nie ustawiła własnego.
    await tester.tap(find.widgetWithText(TextButton, 'Nowe hasło').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Nadaj nowe'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('reset:u2'));
    expect(find.text('Ab3d-Ef4g-Hj5k'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Gotowe'));
    await tester.pumpAndSettle();

    // Usunięcie z zespołu po potwierdzeniu.
    // Kolejność: dev (bez „Usuń”), nowy, stary, kasia.
    await tester.tap(find.widgetWithText(TextButton, 'Usuń').at(1));
    await tester.pumpAndSettle();
    expect(find.text('Usunąć stary@table.test z zespołu?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Usuń z zespołu'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('remove:u3'));
    expect(find.text('stary@table.test'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('zdalne sterowanie: panel lokalu na całe okno, sygnał sesji co 5 minut i wyjście', (tester) async {
    RemoteControlScreen.panelForTests = (r) => Text('Panel ${r.name} (${r.role.name}, ${r.isPro ? 'Pro' : 'Free'})');
    addTearDown(() => RemoteControlScreen.panelForTests = null);
    final repo = _FakeRepo();
    await _boot(tester, DevShell(repository: repo));
    await tester.tap(find.text('Pierogarnia Na Mostku'));
    await tester.pumpAndSettle();
    expect(find.text('Nikt z zespołu nie otwierał jeszcze panelu tego lokalu.'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Zdalne sterowanie'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('remote:start:r1'));
    expect(find.text('Panel Pierogarnia Na Mostku (owner, Pro)'), findsOneWidget);
    expect(find.text('Działasz w panelu lokalu jako zespół Table. Każda zmiana od razu zapisuje się w lokalu.'), findsOneWidget);
    // Strony lokalu pod spodem nie widać.
    expect(find.text('Dane właściciela'), findsNothing);

    await tester.pump(RemoteControlScreen.keepAliveEvery);
    await tester.pumpAndSettle();
    expect(repo.calls.where((c) => c == 'remote:keep:s1'), hasLength(1));

    await tester.tap(find.widgetWithText(FilledButton, 'Wyjdź z panelu'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('remote:end:s1'));
    expect(find.text('Wyjdź z panelu'), findsNothing);
    // Z powrotem na stronie lokalu, z historią sesji.
    expect(find.text('Dane właściciela'), findsOneWidget);
    expect(find.textContaining('dev@table.test · do 10:25 (25 min)'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('zdalne sterowanie: panel z jednym lokalem, Zespół Table zalogowany na stałe, bez aktualizacji', (tester) async {
    var exited = false;
    final restaurant = PanelRestaurant.fromJson({
      'id': 'r1',
      'name': 'Pierogarnia Na Mostku',
      'city': 'Białystok',
      'plan': 'free',
      'role': 'owner',
    });
    final container = ProviderContainer(
      overrides: remotePanelOverrides(
        restaurant,
        onExit: () => exited = true,
        reload: () async => PanelRestaurant.fromJson({
          'id': 'r1',
          'name': 'Pierogarnia Na Mostku',
          'plan': 'free',
          'role': 'owner',
          'removed_extensions': ['kitchen'],
        }),
      ),
    );
    addTearDown(container.dispose);

    expect(await container.read(restaurantsProvider.future), [restaurant]);
    expect(container.read(currentRestaurantProvider)?.id, 'r1');
    // Panel po zmianie ustawień wczytuje lokal od nowa: wtedy z bazy.
    container.invalidate(restaurantsProvider);
    expect((await container.read(restaurantsProvider.future)).single.removedExtensions, ['kitchen']);
    final member = container.read(panelMemberProvider)!;
    expect(member.name, 'Zespół Table');
    expect(member.isAccount, isTrue);
    expect(member.permissions, containsAll(['orders', 'day_close', 'staff_logins', 'export']));
    // Wylogowanie pracownika nie prosi o kod: zespół zostaje zalogowany.
    container.read(panelMemberProvider.notifier).signOut();
    expect(container.read(panelMemberProvider)?.name, 'Zespół Table');
    expect(container.read(availableUpdateProvider), isNull);
    expect(container.read(alertsMutedProvider), isTrue);
    await container.read(themeSettingProvider.notifier).set(AppThemeSetting.light);
    expect(container.read(themeSettingProvider), AppThemeSetting.dark);
    expect(container.read(remoteControlProvider)?.restaurantName, 'Pierogarnia Na Mostku');
    container.read(remoteControlProvider)!.exit();
    expect(exited, isTrue);
  });
}
