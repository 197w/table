import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_dev/app.dart';
import 'package:table_dev/integrations_screen.dart';
import 'package:table_dev/reports_screen.dart';

/// Udawana baza: dwa zgłoszenia, jeden webhook, jeden token.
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
}

Future<void> _boot(WidgetTester tester, Widget child, {Size size = const Size(1400, 1000)}) async {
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
  AppColors.use(AppPalette.dark);
  await tester.pumpWidget(
    MaterialApp(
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

  testWidgets('zgłoszenia: lista nowych, szczegóły ze stosem i dziennikiem, zmiana stanu', (tester) async {
    final repo = _FakeRepo();
    await _boot(tester, DevShell(repository: repo));
    expect(repo.calls.first, 'reports:new:null:null');
    expect(find.text('Nie mogę zgłosić problemu z dostawą.'), findsOneWidget);
    expect(find.text('Bad state: No element'), findsOneWidget);
    // Liczba nowych przy „Zgłoszenia”.
    expect(find.text('2'), findsOneWidget);

    await tester.tap(find.text('Bad state: No element'));
    await tester.pumpAndSettle();
    expect(find.text('#41'), findsOneWidget);
    expect(find.text('Stos błędu'), findsOneWidget);
    expect(find.textContaining('deliveries_screen.dart:120'), findsOneWidget);
    expect(find.textContaining('[ekran] /dostawy'), findsOneWidget);
    expect(find.text('REVE Restaurant'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'W toku').last);
    await tester.pump();
    expect(repo.calls, contains('set:41:in_progress:null'));

    // Filtr rodzaju idzie do bazy.
    await tester.tap(find.widgetWithText(ChoiceChip, 'Błąd aplikacji'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('reports:new:null:error'));
    // Powiadomienie o zmianie stanu znika po swoim czasie.
    await tester.pump(const Duration(seconds: 10));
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
}
