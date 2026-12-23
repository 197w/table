import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthState;
import 'package:table_core/table_core.dart';
import 'package:table_dev/app.dart';
import 'package:table_dev/integrations_screen.dart';
import 'package:table_dev/login_email.dart';
import 'package:table_dev/remote_control.dart';
import 'package:table_dev/reports_screen.dart';
import 'package:table_dev/restaurants_screen.dart' show AddRestaurantSheet;
import 'package:table_dev/team_stats_screen.dart';
import 'package:table_dev/ui.dart' show DevAccess;
import 'package:table_panel/app/updater.dart' show availableUpdateProvider;
import 'package:table_panel/data/address_lookup.dart' show AddressMatch, LatLng;
import 'package:table_panel/data/models.dart' show PanelRestaurant;
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/shared/side_panel.dart' show ChoiceCard, PanelCheck, SheetField, SideSheetFrame;

/// Kto dodał lokal r3 („Dodaj lokal” w TableDev, 0125).
const _addedByTeam = {'via': 'tabledev', 'name': 'Ola Zespołowa', 'email': 'ola@table.pl', 'at': '2026-12-09T10:00:00Z'};

Map<String, dynamic> _card(
  String id,
  String name, {
  bool verified = false,
  String? verification,
  bool pro = false,
  Map<String, dynamic>? addedBy,
}) => {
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
  'added_by': ?addedBy,
};

final _allPermissions = {for (final p in DevPermission.values) p.key};

/// Udawana baza: dwa zgłoszenia błędów, webhook, token, trzy lokale i dwa zgłoszenia ze strony.
class _FakeRepo extends DevRepository {
  _FakeRepo() : super.offline();

  final calls = <String>[];
  ReportStatus status = ReportStatus.open;

  /// Ile lokali zwraca „Ostatnio wyszukiwane” (baza daje do 10, widżet pokazuje 5).
  int recentCount = 1;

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
      for (var i = 1; i < recentCount; i++) {..._card('rr$i', 'Lokal $i', verified: true), 'at': '2026-12-11T08:00:00Z'},
    ],
    'added': [
      {..._card('r2', 'Gruzińska Chata', verified: true), 'at': '2026-12-10T09:00:00Z', 'added_kind': 'added'},
    ],
    'added_count': 4,
    'restaurants': 12,
    'listed': 9,
    'pro': 3,
  });

  @override
  Future<List<DevRestaurant>> searchRestaurants(String query) async {
    calls.add('search:$query');
    return [DevRestaurant.fromJson(_card('r3', 'Bistro Nowe', verified: verified, addedBy: _addedByTeam))];
  }

  /// Adres znaleziony w bazie adresów (null: brak).
  AddressMatch? address;

  @override
  Future<AddressMatch?> findAddress(String address, String city) async {
    calls.add('address:$address|$city');
    return this.address;
  }

  @override
  Future<void> setRestaurantLocation(String id, {required double lat, required double lng}) async =>
      calls.add('location:$id:$lat:$lng');

  @override
  Future<String> addRestaurant({
    required String name,
    required String city,
    required String address,
    required String phone,
    String? cuisine,
    String? nip,
    String? ownerEmail,
  }) async {
    calls.add('restaurant:add:$name|$city|$address|$phone|${cuisine ?? '-'}|${nip ?? '-'}|${ownerEmail ?? '-'}');
    return 'r9';
  }

  @override
  Future<void> rememberRestaurant(String id) async => calls.add('remember:$id');

  @override
  Future<DevRestaurantDetails> restaurant(String id) async => DevRestaurantDetails.fromJson({
    // `dev_restaurant`: karta lokalu i szczegóły w jednym obiekcie.
    ..._card(
      id,
      id == 'r3' ? 'Bistro Nowe' : 'Pierogarnia Na Mostku',
      verified: verified || id != 'r3',
      addedBy: id == 'r3' ? _addedByTeam : const {'via': 'owner', 'email': 'wlasciciel@lokal.test'},
    ),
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
  DevLogin login = DevLogin(member: true, position: 'CEO', permissions: _allPermissions);

  @override
  bool get signedIn => true;

  @override
  Stream<AuthState> get authChanges => const Stream.empty();

  @override
  Future<DevLogin> account() async => login;

  @override
  Future<void> startWorkSession() async => calls.add('session:start');

  @override
  Future<void> pingWorkSession() async => calls.add('session:ping');

  @override
  Future<void> endWorkSession(String reason) async => calls.add('session:end:$reason');

  /// Statystyki zespołu: Ania w pracy od 8:00 (dwie sesje na dwóch komputerach naraz), Bartek bez logowań.
  @override
  Future<List<DevTeamStat>> teamStats(DateTime from, DateTime to) async {
    calls.add('team-stats:${from.day}.${from.month}');
    final now = DateTime.now();
    return [
      DevTeamStat.fromJson({
        'user_id': 'u1',
        'email': 'ania@table.pl',
        'full_name': 'Ania Nowak',
        'position': 'CEO',
        'me': true,
        'seconds': 3 * 3600 + 30 * 60,
        'sessions': 3,
        'days': 2,
        'online_since': DateTime(now.year, now.month, now.day, 8).toUtc().toIso8601String(),
        'last_seen_at': now.toUtc().toIso8601String(),
        'verified': 4,
        'rejected': 1,
        'pro': 2,
        'remote': 5,
        'added': 1,
      }),
      DevTeamStat.fromJson({'user_id': 'u2', 'email': 'bartek@table.pl', 'position': 'Wsparcie'}),
    ];
  }

  @override
  Future<List<WorkSession>> teamSessions(String userId, DateTime from, DateTime to) async {
    calls.add('team-sessions:$userId');
    String at(int day, int h, int m) => DateTime(2026, 12, day, h, m).toUtc().toIso8601String();
    return [
      // 19.12: dwa komputery naraz, 9:00–11:00 i 10:00–12:30 = 3:30 razem.
      WorkSession.fromJson({'id': 3, 'started_at': at(19, 10, 0), 'ended_at': at(19, 12, 30), 'end_reason': 'close'}),
      WorkSession.fromJson({'id': 2, 'started_at': at(19, 9, 0), 'ended_at': at(19, 11, 0), 'end_reason': 'logout'}),
      // 18.12: przez północ, urwana.
      WorkSession.fromJson({'id': 1, 'started_at': at(18, 22, 0), 'ended_at': at(19, 1, 15), 'end_reason': 'timeout'}),
    ];
  }

  @override
  Future<void> changePassword(String password) async {
    calls.add('password:$password');
    login = DevLogin(member: true, position: 'CEO', permissions: _allPermissions);
  }

  List<TeamMember> members = [
    TeamMember(userId: 'u1', email: 'dev@table.test', addedAt: DateTime(2026, 12, 10), me: true, positionId: 'p1'),
    TeamMember(
      userId: 'u2',
      email: 'nowy@table.test',
      addedBy: 'dev@table.test',
      addedAt: DateTime(2026, 12, 15),
      mustChangePassword: true,
      validUntil: DateTime(2099, 12, 22, 14, 5),
      positionId: 'p3',
    ),
    TeamMember(
      userId: 'u3',
      email: 'stary@table.test',
      addedAt: DateTime(2026, 12, 11),
      lastSignInAt: DateTime(2026, 12, 16, 9, 30),
      positionId: 'p1',
    ),
  ];

  // Stanowiska zespołu (0119).
  List<DevPosition> positionList = [
    DevPosition(id: 'p1', name: 'CEO', system: true, permissions: _allPermissions, members: 2, mine: true),
    const DevPosition(id: 'p2', name: 'Wsparcie', permissions: {'reports'}),
    const DevPosition(id: 'p3', name: 'Sprzedaż', permissions: {'restaurants', 'requests'}, members: 1),
  ];

  @override
  Future<List<TeamMember>> team() async => members;

  @override
  Future<List<DevPosition>> positions() async => positionList;

  @override
  Future<String> savePosition({String? id, required String name, required Set<String> permissions}) async {
    calls.add('save:$id:$name:${(permissions.toList()..sort()).join(',')}');
    final newId = id ?? 'p${positionList.length + 1}';
    positionList = [
      for (final p in positionList) if (p.id != newId) p,
      DevPosition(id: newId, name: name, permissions: permissions),
    ];
    return newId;
  }

  @override
  Future<void> deletePosition(String id) async {
    calls.add('delete-position:$id');
    positionList = [for (final p in positionList) if (p.id != id) p];
  }

  @override
  Future<void> setTeamPosition(String userId, String positionId) async {
    calls.add('position:$userId:$positionId');
    members = [
      for (final m in members)
        m.userId == userId
            ? TeamMember(
                userId: m.userId,
                email: m.email,
                addedAt: m.addedAt,
                mustChangePassword: m.mustChangePassword,
                validUntil: m.validUntil,
                positionId: positionId,
              )
            : m,
    ];
  }

  @override
  Future<TeamAccount> addTeamMember(String email, String positionId, String fullName) async {
    calls.add('add:$email:$positionId:$fullName');
    members = [
      ...members,
      TeamMember(
        userId: 'u4',
        email: email,
        fullName: fullName,
        mustChangePassword: true,
        validUntil: DateTime(2099, 12, 23),
        positionId: positionId,
      ),
    ];
    return TeamAccount(email: email, password: 'Kx7m-Pq3r-Zt9w', validUntil: DateTime(2099, 12, 23, 14, 5));
  }

  @override
  Future<void> setTeamName(String userId, String fullName) async {
    calls.add('name:$userId:$fullName');
    members = [
      for (final m in members)
        m.userId == userId
            ? TeamMember(
                userId: m.userId,
                email: m.email,
                fullName: fullName.isEmpty ? null : fullName,
                addedAt: m.addedAt,
                me: m.me,
                mustChangePassword: m.mustChangePassword,
                validUntil: m.validUntil,
                positionId: m.positionId,
              )
            : m,
    ];
  }

  // Statystyki (0120): księga Table i wszystkie lokale.
  List<FinanceEntry> financeEntries = [
    FinanceEntry(
      id: 'f1',
      kind: FinanceKind.income,
      category: 'Plan Pro',
      title: 'Pro – REVE',
      amount: 100000,
      vatRate: 23,
      occurredOn: DateTime(2026, 12, 1),
      recurring: true,
      restaurantId: 'r1',
      restaurant: 'REVE Restaurant',
      times: 1,
      total: 100000,
    ),
    FinanceEntry(
      id: 'f2',
      kind: FinanceKind.expense,
      category: 'Serwery i usługi',
      title: 'Supabase Pro',
      amount: 10000,
      vatRate: 23,
      occurredOn: DateTime(2026, 12, 5),
      times: 1,
      total: 10000,
    ),
  ];

  @override
  Future<DevFinances> finances(DateTime from, DateTime to) async {
    calls.add('finances:${isoDay(from)}:${isoDay(to)}');
    final income = financeEntries.where((e) => e.kind == FinanceKind.income).fold(0, (a, e) => a + e.total);
    final expense = financeEntries.where((e) => e.kind == FinanceKind.expense).fold(0, (a, e) => a + e.total);
    return DevFinances(
      from: from,
      to: to,
      income: income,
      expense: expense,
      incomeCount: 1,
      expenseCount: 1,
      vatIncome: (income * 0.23).round(),
      vatExpense: (expense * 0.23).round(),
      categories: [
        (kind: FinanceKind.income, category: 'Plan Pro', total: income, count: 1),
        (kind: FinanceKind.expense, category: 'Serwery i usługi', total: expense, count: 1),
      ],
      monthly: [
        for (var i = 11; i >= 0; i--)
          (month: DateTime(to.year, to.month - i), income: i == 0 ? income : 0, expense: i == 0 ? expense : 0),
      ],
      recurringIncome: 100000,
      entries: financeEntries,
      categoryNames: const ['Plan Pro', 'Serwery i usługi'],
      proRestaurants: 2,
      restaurants: 14,
      proPending: 1,
      proPendingValue: 100000,
    );
  }

  FinanceDraft? savedEntry;

  @override
  Future<String> saveFinanceEntry(FinanceDraft d) async {
    calls.add('finance:save:${d.id}:${d.kind.key}:${d.title}:${d.category}:${d.amount}:${d.vatRate}:${d.recurring}');
    savedEntry = d;
    return d.id ?? 'f3';
  }

  @override
  Future<void> deleteFinanceEntry(String id) async {
    calls.add('finance:delete:$id');
    financeEntries = [for (final e in financeEntries) if (e.id != id) e];
  }

  @override
  Future<DevRestaurantStats> restaurantStats(int days, {bool examples = false}) async {
    calls.add('stats:$days:$examples');
    return DevRestaurantStats(
      days: days,
      restaurants: examples ? 16 : 2,
      listed: 2,
      verified: 2,
      pro: 2,
      examples: 14,
      revenue: 294162,
      orders: 24,
      todayRevenue: 12500,
      todayOrders: 3,
      dineIn: 200000,
      dineInOrders: 18,
      deliveryRevenue: 94162,
      deliveryOrders: 6,
      daily: [for (var i = 6; i >= 0; i--) (day: DateTime(2026, 12, 17 - i), revenue: i * 1000, orders: i)],
      top: const [(id: 'r1', name: 'REVE Restaurant', city: 'Białystok', pro: true, revenue: 294162, orders: 24)],
      byCity: const [(city: 'Białystok', restaurants: 2, revenue: 294162)],
    );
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
/// Pamięć e-maila bez komputera.
class _FakeEmails extends LoginEmailStore {
  String? saved;

  @override
  Future<String?> load() async => saved;

  @override
  Future<void> save(String email) async => saved = email.trim();
}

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
    // Napis grupy „Statystyki” w górnym pasku też jest w drzewie (schowany), więc zakładka lokalu to ostatni.
    await tester.tap(find.text('Statystyki').last);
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
    expect(repo.calls, contains('address:Lipowa 12|Białystok'));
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

  testWidgets('weryfikacja: położenie według adresu wpisuje się samo', (tester) async {
    final repo = _FakeRepo()..address = (point: const LatLng(53.13201, 23.15502), label: 'Lipowa 12, 15-427 Białystok');
    await _boot(tester, DevShell(repository: repo, initial: DevTab.requests));
    await tester.tap(find.text('Bistro Nowe'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Zweryfikuj'));
    await tester.pumpAndSettle();
    expect(find.text('Według adresu: Lipowa 12, 15-427 Białystok'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Zweryfikuj')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('verify:r3:53.13201:23.15502:null'));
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
    expect(repo.calls, isNot(contains('session:start')), reason: 'czas pracy liczy się od wejścia do TableDev');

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
    // Po zmianie od razu TableDev, a z nim początek sesji pracy (0123) i znak życia co minutę.
    expect(find.text('Ostatnio wyszukiwane'), findsOneWidget);
    expect(repo.calls.where((c) => c == 'session:start'), hasLength(1));
    await tester.pump(const Duration(minutes: 1));
    expect(repo.calls, contains('session:ping'));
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

  testWidgets('logowanie: e-mail z ostatniego logowania wpisany od razu, kursor w haśle', (tester) async {
    final emails = _FakeEmails();
    TextField field(String label) => tester.widget<TextField>(find.widgetWithText(TextField, label));
    bool focused(String label) => field(label).focusNode!.hasFocus;

    // Pierwszy raz: puste pola, kursor w e-mailu; e-mail zapamiętuje się przy „Zaloguj się”.
    await _boot(tester, LoginScreen(repository: _FakeRepo(), emails: emails));
    expect(field('E-mail').controller!.text, isEmpty);
    expect(focused('E-mail'), isTrue);
    await tester.enterText(find.widgetWithText(TextField, 'E-mail'), ' ola@table.pl ');
    await tester.enterText(find.widgetWithText(TextField, 'Hasło'), 'x');
    await tester.tap(find.widgetWithText(FilledButton, 'Zaloguj się'));
    await tester.pumpAndSettle();
    expect(emails.saved, 'ola@table.pl');

    // Następnym razem e-mail już jest, a kursor stoi w pustym haśle.
    await tester.pumpWidget(const SizedBox());
    await _boot(tester, LoginScreen(repository: _FakeRepo(), emails: emails));
    expect(field('E-mail').controller!.text, 'ola@table.pl');
    expect(field('Hasło').controller!.text, isEmpty);
    expect(focused('Hasło'), isTrue);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('pracownicy: układ jak w panelu, nowe konto ze stanowiskiem, zmiana stanowiska, hasło i usunięcie', (tester) async {
    final repo = _FakeRepo();
    await _boot(tester, DevShell(repository: repo));
    await tester.tap(find.byTooltip('Zespół'));
    await tester.pumpAndSettle();
    // Panel po lewej z zakładkami Zespół / Stanowiska i filtrami, tabela po prawej.
    expect(find.text('Stanowiska'), findsOneWidget);
    expect(find.text('Dodaj pracownika'), findsOneWidget);
    expect(find.text('Stanowisko'), findsWidgets);
    expect(find.text('Hasło tymczasowe (1)'), findsOneWidget);
    expect(find.text('nowy@table.test'), findsOneWidget);
    expect(find.text('Ty'), findsOneWidget);
    expect(find.text('Hasło tymczasowe'), findsOneWidget);
    expect(find.text('CEO'), findsWidgets);
    expect(find.text('Sprzedaż'), findsWidgets);

    // Filtr stanu: tylko osoba bez własnego hasła.
    await tester.tap(find.text('Hasło tymczasowe (1)'));
    await tester.pumpAndSettle();
    expect(find.text('stary@table.test'), findsNothing);
    expect(find.text('nowy@table.test'), findsOneWidget);
    await tester.tap(find.text('Hasło tymczasowe (1)'));
    await tester.pumpAndSettle();
    expect(find.text('stary@table.test'), findsOneWidget);

    // Nowa osoba: zły e-mail i brak stanowiska zatrzymują, potem konto i hasło tymczasowe pokazane raz.
    await tester.tap(find.text('Dodaj pracownika'));
    await tester.pumpAndSettle();
    expect(find.text('Nowy pracownik'), findsOneWidget);
    final email = find.widgetWithText(TextField, 'imie@firma.pl');
    final name = find.widgetWithText(TextField, 'Jan Kowalski');
    final create = find.widgetWithText(FilledButton, 'Utwórz konto');
    await tester.enterText(email, 'kasia');
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.text('Wpisz poprawny adres e-mail.'), findsOneWidget);
    // Imię i nazwisko jest wymagane (0120).
    expect(find.text('Wpisz imię i nazwisko.'), findsOneWidget);
    await tester.enterText(name, '  Kasia   Nowak ');
    await tester.enterText(email, ' kasia@table.test ');
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.text('Wpisz imię i nazwisko.'), findsNothing);
    expect(find.text('Wybierz stanowisko.'), findsOneWidget);
    expect(repo.calls.where((c) => c.startsWith('add:')), isEmpty);
    await tester.tap(find.widgetWithText(ChoiceCard, 'Wsparcie'));
    await tester.pumpAndSettle();
    expect(find.text('Uprawnienia: Błędy i problemy'), findsOneWidget);
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(repo.calls, contains('add:kasia@table.test:p2:Kasia Nowak'));
    expect(find.text('Konto pracownika gotowe'), findsOneWidget);
    expect(find.text('Kx7m-Pq3r-Zt9w'), findsOneWidget);
    expect(find.textContaining('działa do 23.12.2099, 14:05'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Gotowe'));
    await tester.pumpAndSettle();
    expect(find.text('Kx7m-Pq3r-Zt9w'), findsNothing);
    // Po założeniu konta otwiera się nowa osoba przy prawej krawędzi.
    expect(find.text('Osoba z zespołu'), findsOneWidget);
    // Imię i nazwisko w tabeli i w oknie, e-mail pod nim.
    expect(find.text('Kasia Nowak'), findsWidgets);
    expect(find.text('kasia@table.test'), findsWidgets);
    expect(find.text('BŁĘDY I PROBLEMY'), findsOneWidget);

    // Siebie: samo imię i nazwisko, bez stanowiska.
    await tester.tap(find.text('dev@table.test').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('To Ty. Zmienisz tu swoje imię i nazwisko'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Edytuj'));
    await tester.pumpAndSettle();
    expect(find.text('Swoje stanowisko zmieni ktoś inny z uprawnieniem „Pracownicy”.'), findsOneWidget);
    expect(find.widgetWithText(ChoiceCard, 'Wsparcie'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Usuń z zespołu'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'Jan Kowalski'), 'Ola Dev');
    await tester.tap(find.widgetWithText(FilledButton, 'Zapisz'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('name:u1:Ola Dev'));
    expect(repo.calls.where((c) => c.startsWith('position:u1')), isEmpty);
    expect(find.text('Ola Dev'), findsWidgets);

    // Osoba bez własnego hasła: zmiana stanowiska i nowe hasło tymczasowe.
    await tester.tap(find.text('nowy@table.test'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tymczasowe, działa do 22.12.2099, 14:05'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Edytuj'));
    await tester.pumpAndSettle();
    expect(find.text('Zmiana osoby z zespołu'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Nowe hasło tymczasowe'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Nadaj nowe'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('reset:u2'));
    expect(find.text('Ab3d-Ef4g-Hj5k'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Gotowe'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceCard, 'Wsparcie'));
    await tester.tap(find.widgetWithText(FilledButton, 'Zapisz'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('position:u2:p2'));
    expect(find.text('Zmiana osoby z zespołu'), findsNothing);

    // Usunięcie z zespołu po potwierdzeniu.
    await tester.tap(find.text('stary@table.test'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Edytuj'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Usuń z zespołu'));
    await tester.pumpAndSettle();
    expect(find.text('Usunąć stary@table.test z zespołu?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Usuń z zespołu'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('remove:u3'));
    expect(find.text('stary@table.test'), findsNothing);

    // Stanowiska: tabela, CEO tylko do odczytu, nowe stanowisko.
    await tester.tap(find.text('Stanowiska'));
    await tester.pumpAndSettle();
    expect(find.text('Wszystkie uprawnienia, także te dodane w przyszłości'), findsOneWidget);
    expect(find.text('Lokale · Zgłoszenia ze strony'), findsOneWidget);
    expect(find.text('Twoje'), findsOneWidget);
    await tester.tap(find.text('CEO'));
    await tester.pumpAndSettle();
    expect(find.textContaining('CEO ma zawsze wszystkie uprawnienia'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Zapisz'), findsNothing);
    await tester.tap(find.text('Dodaj stanowisko'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Wsparcie, Sprzedaż, Programista'), 'Programista');
    Finder inSheet(String label) => find.descendant(of: find.byType(SideSheetFrame), matching: find.text(label));
    await tester.tap(inSheet('Integracje'));
    await tester.tap(inSheet('Błędy i problemy'));
    await tester.tap(find.widgetWithText(FilledButton, 'Dodaj stanowisko'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('save:null:Programista:integrations,reports'));
    expect(find.text('Programista'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('stanowiska: zakładki, przyciski i nadawanie tylko w granicach własnych uprawnień', (tester) async {
    final repo = _FakeRepo()
      ..members = [
        const TeamMember(userId: 'u1', email: 'lider@table.test', me: true, positionId: 'p4'),
        const TeamMember(userId: 'u3', email: 'stary@table.test', positionId: 'p1'),
        const TeamMember(userId: 'u5', email: 'wsparcie@table.test', positionId: 'p2'),
      ]
      ..positionList = [
        DevPosition(id: 'p1', name: 'CEO', system: true, permissions: _allPermissions, members: 1),
        const DevPosition(id: 'p2', name: 'Wsparcie', permissions: {'reports'}, members: 1),
        const DevPosition(id: 'p3', name: 'Sprzedaż', permissions: {'restaurants', 'requests'}),
        const DevPosition(
          id: 'p4',
          name: 'Lider',
          permissions: {'restaurants', 'reports', 'team', 'positions'},
          members: 1,
          mine: true,
        ),
      ];
    const my = {'restaurants', 'reports', 'team', 'positions'};
    await _boot(tester, DevAccess(permissions: my, child: DevShell(repository: repo, permissions: my)));

    // Lokale: sama wyszukiwarka; strona lokalu bez zdalnego sterowania, decyzji i zmiany danych właściciela.
    expect(find.byTooltip('Zgłoszenia'), findsNothing);
    await tester.tap(find.text('Pierogarnia Na Mostku'));
    await tester.pumpAndSettle();
    expect(find.text('Dane właściciela'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Zdalne sterowanie'), findsNothing);
    expect(find.text('Edytuj'), findsNothing);
    expect(find.text('Nikt z zespołu nie otwierał jeszcze panelu tego lokalu.'), findsNothing);
    expect(repo.calls.where((c) => c.startsWith('remote:')), isEmpty);
    // Aplikacje bez Integracji.
    await tester.tap(find.byTooltip('Aplikacje'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Integracje'), findsNothing);

    await tester.tap(find.byTooltip('Zespół'));
    await tester.pumpAndSettle();
    // CEO nie zmienię: mam mniej uprawnień.
    await tester.tap(find.text('stary@table.test'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(OutlinedButton, 'Edytuj'), findsNothing);
    expect(find.textContaining('Ta osoba ma uprawnienia, których nie masz'), findsOneWidget);
    // Nowa osoba: tylko stanowiska w moich granicach.
    await tester.tap(find.text('Dodaj pracownika'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceCard, 'Wsparcie'), findsOneWidget);
    expect(find.widgetWithText(ChoiceCard, 'Lider'), findsOneWidget);
    expect(find.widgetWithText(ChoiceCard, 'CEO'), findsNothing);
    expect(find.widgetWithText(ChoiceCard, 'Sprzedaż'), findsNothing);

    // Stanowiska: Sprzedaż ma „Zgłoszenia ze strony”, których nie mam; swojego nie zmienię.
    await tester.tap(find.text('Stanowiska'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sprzedaż'));
    await tester.pumpAndSettle();
    expect(find.textContaining('To stanowisko ma uprawnienia, których nie masz'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Zapisz'), findsNothing);
    await tester.tap(find.text('Lider'));
    await tester.pumpAndSettle();
    expect(find.text('To Twoje stanowisko. Zmienić je może ktoś inny z uprawnieniem „Stanowiska”.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Zapisz'), findsNothing);
    // Wsparcie mogę zmienić, ale uprawnień, których nie mam, nie zaznaczę (kłódka).
    await tester.tap(find.text('Wsparcie'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Nie masz tego uprawnienia, więc nie możesz go nadać'), findsNWidgets(6));
    await tester.tap(find.text('Integracje'));
    await tester.tap(find.text('Lokale').last);
    await tester.tap(find.widgetWithText(FilledButton, 'Zapisz'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('save:p2:Wsparcie:reports,restaurants'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('statystyki: finanse Table z księgą wpisów i wszystkie lokale', (tester) async {
    final repo = _FakeRepo();
    await _boot(tester, DevShell(repository: repo), size: const Size(1600, 1100));
    await tester.tap(find.byTooltip('Statystyki').first);
    await tester.pumpAndSettle();
    // Table: przychody, koszty, wynik i VAT z bazy, plan Pro, wpisy w okresie.
    expect(repo.calls.where((c) => c.startsWith('finances:')), hasLength(1));
    expect(find.text('Przychody'), findsWidgets);
    expect(find.text('Wynik'), findsOneWidget);
    expect(find.text(Fmt.price(90000)), findsWidgets);
    expect(find.text('marża 90%'), findsOneWidget);
    expect(find.text('VAT do zapłaty'), findsOneWidget);
    expect(find.text('Plan Pro co miesiąc'), findsOneWidget);
    expect(find.text(Fmt.price(200000)), findsWidgets);
    expect(find.text('Ostatnie 12 miesięcy'), findsOneWidget);
    expect(find.text('Supabase Pro'), findsOneWidget);
    expect(find.text('REVE Restaurant'), findsOneWidget);

    // Filtr „Koszty” liczy kafle tylko z kosztów.
    await tester.tap(find.text('Koszty (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Pro – REVE'), findsNothing);
    expect(find.text('bez przychodów'), findsOneWidget);
    await tester.tap(find.text('Koszty (1)'));
    await tester.pumpAndSettle();

    // Nowy wpis: bez nazwy i kwoty nie zapisze, kwota po polsku, kategoria z podpowiedzi.
    final tableBefore = tester.getRect(find.text('Supabase Pro'));
    await tester.tap(find.text('Dodaj wpis'));
    await tester.pumpAndSettle();
    expect(find.text('Nowy wpis'), findsOneWidget);
    // Okno leży nad statystykami (20.12.2026), a nie ściska ich w bok.
    expect(tester.getRect(find.text('Supabase Pro')), tableBefore);
    await tester.tap(find.widgetWithText(FilledButton, 'Dodaj wpis'));
    await tester.pumpAndSettle();
    expect(find.text('Wpisz nazwę.'), findsOneWidget);
    expect(repo.calls.where((c) => c.startsWith('finance:save')), isEmpty);
    await tester.enterText(find.widgetWithText(TextField, 'np. Supabase Pro'), 'Figma');
    await tester.tap(find.widgetWithText(ActionChip, 'Serwery i usługi'));
    await tester.enterText(find.widgetWithText(TextField, '0,00'), '1 234,50');
    await tester.pumpAndSettle();
    expect(find.text('VAT ${Fmt.price(28394)} · brutto ${Fmt.price(151844)}'), findsOneWidget);
    await tester.tap(find.byType(PanelCheck).last);
    await tester.pumpAndSettle();
    expect(find.text('Do kiedy'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Dodaj wpis'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('finance:save:null:expense:Figma:Serwery i usługi:123450:23:true'));
    expect(find.text('Nowy wpis'), findsNothing);
    expect(repo.calls.where((c) => c.startsWith('finances:')), hasLength(2));

    // Kliknięty wpis otwiera się do zmiany i usunięcia.
    await tester.ensureVisible(find.text('Supabase Pro'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supabase Pro'));
    await tester.pumpAndSettle();
    expect(find.text('dodał(a) dev@table.test'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, 'Usuń'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Usuń'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('finance:delete:f2'));
    expect(find.text('Supabase Pro'), findsNothing);

    // Lokale: dziś, potem 30 dni z lokalami przykładowymi.
    await tester.tap(find.text('Lokale').last);
    await tester.pumpAndSettle();
    expect(repo.calls, contains('stats:1:false'));
    expect(find.text('Obrót dziś'), findsOneWidget);
    expect(find.text(Fmt.price(12500)), findsWidgets);
    expect(find.text('Najlepsze lokale (dziś)'), findsOneWidget);
    await tester.tap(find.text('30 dni'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('stats:30:false'));
    expect(find.text('Obrót w 30 dniach'), findsOneWidget);
    await tester.tap(find.text('Licz lokale przykładowe (14)'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('stats:30:true'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('statystyki w najmniejszym oknie z otwartym wpisem: wszystko się mieści', (tester) async {
    final repo = _FakeRepo();
    await _boot(tester, DevShell(repository: repo), size: const Size(1100, 720));
    await tester.tap(find.byTooltip('Statystyki').first);
    await tester.pumpAndSettle();
    Finder list(String anchor) =>
        find.byWidget(tester.widget(find.ancestor(of: find.text(anchor), matching: find.byType(Scrollable)).first));
    await tester.tap(find.text('Dodaj wpis'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Supabase Pro'), 300, scrollable: list('VAT do zapłaty'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Zamknij').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lokale').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Miasta'), 300, scrollable: list('Obrót dziś'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('wyszukiwarka: dodaj lokal w oknie z prawej, błędy przy polach i zapis', (tester) async {
    final repo = _FakeRepo()
      ..address = (point: const LatLng(53.1325, 23.1601), label: 'Lipowa 5, 15-424 Białystok');
    await _boot(tester, DevShell(repository: repo));
    Finder field(String label) =>
        find.descendant(of: find.widgetWithText(SheetField, label), matching: find.byType(TextField));
    final save = find.widgetWithText(FilledButton, 'Dodaj lokal');
    final searchField = find.widgetWithText(TextField, 'Szukaj lokalu: nazwa, miasto, adres, NIP, telefon albo e-mail właściciela');
    final searchBefore = tester.getRect(searchField);
    await tester.tap(find.text('Dodaj lokal'));
    await tester.pumpAndSettle();
    expect(find.text('Nowy lokal'), findsOneWidget);
    // Okno leży nad treścią (20.12.2026): wyszukiwarka zostaje na miejscu, okno ją przykrywa.
    expect(tester.getRect(searchField), searchBefore);
    expect(tester.getRect(find.byType(AddRestaurantSheet)).left, lessThan(searchBefore.right));
    expect(find.text('Inna'), findsOneWidget, reason: 'kuchnia bez wyboru to „Inna”');

    // Puste wymagane pola: błąd pod każdym, nic nie idzie do bazy.
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Wpisz nazwę lokalu.'), findsOneWidget);
    expect(find.text('Wpisz telefon lokalu, co najmniej 9 cyfr.'), findsOneWidget);
    expect(find.text('Wpisz miasto.'), findsOneWidget);
    expect(find.text('Wpisz ulicę i numer.'), findsOneWidget);
    expect(repo.calls.where((c) => c.startsWith('restaurant:add')), isEmpty);

    await tester.enterText(field('Nazwa'), 'Pierogi u Ani');
    await tester.pump();
    expect(find.text('Wpisz nazwę lokalu.'), findsNothing, reason: 'poprawione pole traci błąd od razu');
    await tester.enterText(field('Telefon lokalu'), '12 34');
    await tester.enterText(field('Miasto'), 'Białystok');
    await tester.enterText(field('Ulica i numer'), 'Lipowa 5');
    await tester.enterText(field('NIP'), '542-000');
    await tester.enterText(field('E-mail'), 'ania@');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Wpisz telefon lokalu, co najmniej 9 cyfr.'), findsOneWidget);
    expect(find.text('NIP ma 10 cyfr.'), findsOneWidget);
    expect(find.text('Wpisz poprawny adres e-mail.'), findsOneWidget);
    expect(repo.calls.where((c) => c.startsWith('restaurant:add')), isEmpty);

    await tester.enterText(field('Telefon lokalu'), '85 111 22 33');
    await tester.enterText(field('NIP'), '542-000-00-00');
    await tester.enterText(field('E-mail'), 'ania@example.pl');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(
      repo.calls,
      contains('restaurant:add:Pierogi u Ani|Białystok|Lipowa 5|85 111 22 33|inna|542-000-00-00|ania@example.pl'),
    );
    // Punkt na mapie od razu według wpisanego adresu.
    expect(repo.calls, containsAllInOrder(['address:Lipowa 5|Białystok', 'location:r9:53.1325:23.1601']));
    // Po zapisie okno się zamyka, a lokal jest od razu na liście wyszukiwania.
    expect(find.text('Nowy lokal'), findsNothing);
    expect(repo.calls, contains('search:Pierogi u Ani'));
  });

  testWidgets('wyszukiwarka: na środku okna, widżety po 5 lokali, wyniki od góry', (tester) async {
    final repo = _FakeRepo()..recentCount = 8;
    await _boot(tester, DevShell(repository: repo));
    expect(find.text('Lokal 4'), findsOneWidget);
    expect(find.text('Lokal 5'), findsNothing);
    final input = find.byType(TextField).first;
    final centered = tester.getTopLeft(input).dy;
    expect(centered, greaterThan(150), reason: 'bez wpisanego tekstu wyszukiwarka stoi na środku okna');
    await tester.enterText(input, 'bistro');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Bistro Nowe'), findsOneWidget);
    expect(tester.getTopLeft(input).dy, lessThan(centered), reason: 'z wynikami wyszukiwarka idzie do góry');
  });

  testWidgets('wyszukiwarka: kto dodał lokal w wynikach, na stronie lokalu i w „Dodane przez ciebie”', (tester) async {
    final repo = _FakeRepo();
    await _boot(tester, DevShell(repository: repo));
    // „Dodane przez ciebie”: lokal dodany ręcznie ma „dodany”, nie „zweryfikowany”.
    expect(find.textContaining('dodany '), findsOneWidget);
    expect(find.textContaining('zweryfikowany '), findsNothing);
    expect(find.text('Lokale, które dodasz albo zweryfikujesz, pojawią się tutaj.'), findsNothing);

    await tester.enterText(find.byType(TextField).first, 'bistro');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Kto dodał'), findsOneWidget);
    expect(find.text('Ola Zespołowa'), findsOneWidget);
    expect(find.text('w TableDev · 9 gru 2026'), findsOneWidget);

    await tester.tap(find.text('Bistro Nowe'));
    await tester.pumpAndSettle();
    expect(find.text('Kto dodał'), findsOneWidget);
    expect(find.text('Ola Zespołowa (ola@table.pl) w TableDev'), findsOneWidget);

    // Lokal założony z konta właściciela.
    await tester.tap(find.text('Wyszukiwarka'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pierogarnia Na Mostku'));
    await tester.pumpAndSettle();
    expect(find.text('Właściciel lokalu z konta wlasciciel@lokal.test'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('kto dodał: opis dla każdego źródła i starsza baza bez danych', () {
    RestaurantAuthor? author(Map<String, dynamic> j) => RestaurantAuthor.fromJson(j);
    expect(author({'via': 'tabledev', 'email': 'ola@table.pl'})!.description, 'ola@table.pl w TableDev');
    expect(author({'via': 'owner'})!.who, 'Właściciel lokalu');
    expect(author({'via': 'example'})!.how, isNull);
    expect(author({'via': 'team'})!.description, 'Zespół Table w bazie');
    expect(RestaurantAuthor.fromJson(null), isNull);
    expect(author({'via': 'coś nowego'}), isNull);
    expect(DevRestaurant.fromJson(_card('r9', 'Bez autora')).addedBy, isNull);
  });

  testWidgets('stanowisko bez zakładek: komunikat zamiast TableDev', (tester) async {
    final repo = _FakeRepo()..login = const DevLogin(member: true, position: 'Nowe', permissions: {});
    await _boot(tester, TableDevApp(repository: repo), app: true);
    expect(find.text('Twoje stanowisko nie ma jeszcze uprawnień'), findsOneWidget);
    expect(find.text('Ostatnio wyszukiwane'), findsNothing);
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

  testWidgets('statystyki zespołu: godziny od zalogowania, kto teraz w pracy i zalogowania osoby', (tester) async {
    final repo = _FakeRepo();
    await _boot(tester, DevShell(repository: repo, initial: DevTab.teamStats));
    final month = DateTime.now();
    expect(repo.calls, contains('team-stats:1.${month.month}'), reason: 'na start bieżący miesiąc');

    // Kafle i tabela jak w panelu.
    expect(find.text('Godziny pracy'), findsOneWidget);
    expect(find.text('średnio 3:30 h na osobę'), findsOneWidget);
    expect(find.text('Teraz w pracy'), findsOneWidget);
    expect(find.text('Ania Nowak (Ty)'), findsOneWidget);
    expect(find.text('w pracy od 08:00'), findsOneWidget);
    expect(find.text('jeszcze bez logowania'), findsOneWidget);
    expect(find.text('Wsparcie'), findsOneWidget);
    expect(find.text('odrzucone: 1'), findsWidgets);

    await tester.tap(find.text('7 dni'));
    await tester.pumpAndSettle();
    final week = DateTime(month.year, month.month, month.day - 6);
    expect(repo.calls.last, 'team-stats:${week.day}.${week.month}');

    // Kliknięta osoba: zalogowania dzień po dniu, sesje z dwóch komputerów naraz liczą się raz.
    await tester.tap(find.text('Ania Nowak (Ty)'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('team-sessions:u1'));
    final sheet = find.byType(WorkSessionsSheet);
    Finder inSheet(String text) => find.descendant(of: sheet, matching: find.text(text));
    expect(inSheet('sobota, 19 grudnia'), findsOneWidget);
    expect(inSheet('3:30 h'), findsOneWidget, reason: '9:00–11:00 i 10:00–12:30 to 3,5 h, nie 4,5');
    expect(inSheet('09:00 – 11:00'), findsOneWidget);
    expect(inSheet('Wylogowanie'), findsOneWidget);
    expect(inSheet('Zamknięcie TableDev'), findsOneWidget);
    expect(inSheet('piątek, 18 grudnia'), findsOneWidget);
    expect(inSheet('22:00 – 01:15 (19.12)'), findsOneWidget);
    expect(inSheet('Brak połączenia'), findsOneWidget);
    // Okno leży nad tabelą, Esc je zamyka.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
