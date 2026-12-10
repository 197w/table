import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/app/report_problem.dart';

StackTrace _stack(String file, int line) => StackTrace.fromString(
  '#0      Foo.bar (package:table_panel/features/$file.dart:$line:17)\n'
  '#1      Baz.qux (package:table_panel/app/shell.dart:120:5)\n'
  '#2      _rootRun (dart:async/zone.dart:1525:13)\n',
);

void main() {
  setUp(() {
    AppReporter.resetForTest();
    AppLog.clear();
  });
  tearDown(AppReporter.resetForTest);

  group('zgłaszanie błędów', () {
    test('odcisk: ten sam błąd w tym samym miejscu ma ten sam, inne miejsce albo rodzaj inny', () {
      final a = AppReporter.fingerprint(StateError('x'), _stack('orders', 10));
      // Inny komunikat i inna kolumna: dalej ten sam błąd.
      final b = AppReporter.fingerprint(StateError('y'), StackTrace.fromString(_stack('orders', 10).toString().replaceAll(':17)', ':3)')));
      expect(a, b);
      expect(a, hasLength(16));
      expect(AppReporter.fingerprint(StateError('x'), _stack('orders', 11)), isNot(a));
      expect(AppReporter.fingerprint(ArgumentError('x'), _stack('orders', 10)), isNot(a));
    });

    test('błąd wysyła się z rodzajem, stosem i dziennikiem; ten sam drugi raz dopiero po 10 minutach', () async {
      final sent = <Map<String, Object?>>[];
      AppReporter.sendOverride = (p) async {
        sent.add(p);
        return sent.length;
      };
      AppReporter.install(app: 'panel', version: '0.59.0', context: () => (restaurantId: 'r1', memberId: null, route: '/dostawy'));
      AppLog.add('/dostawy', tag: 'ekran');

      expect(await AppReporter.reportError(StateError('Zły stan'), _stack('orders', 10)), 1);
      expect(await AppReporter.reportError(StateError('Zły stan'), _stack('orders', 10)), isNull);
      expect(await AppReporter.reportError(StateError('Inny'), _stack('menu', 4)), 2);

      final p = sent.first;
      expect(p['p_app'], 'panel');
      expect(p['p_kind'], 'error');
      expect(p['p_app_version'], '0.59.0');
      expect(p['p_restaurant_id'], 'r1');
      expect(p['p_message'], 'Bad state: Zły stan');
      expect(p['p_fingerprint'], AppReporter.fingerprint(StateError(''), _stack('orders', 10)));
      final details = p['p_details']! as Map<String, Object?>;
      expect(details['route'], '/dostawy');
      expect(details['error_type'], 'StateError');
      expect(details['stack'] as String, contains('orders.dart:10'));
      expect((details['log']! as List).join('\n'), contains('[ekran] /dostawy'));
    });

    test('najwyżej 20 błędów na jedno uruchomienie', () async {
      var count = 0;
      AppReporter.sendOverride = (_) async => ++count;
      for (var i = 0; i < 30; i++) {
        await AppReporter.reportError(StateError('$i'), _stack('orders', i));
      }
      expect(count, AppReporter.maxErrorsPerSession);
    });

    test('dziennik trzyma ostatnie 200 wpisów', () {
      for (var i = 0; i < 250; i++) {
        AppLog.add('krok $i');
      }
      expect(AppLog.lines, hasLength(AppLog.capacity));
      expect(AppLog.lines.first, endsWith('krok 50'));
      expect(AppLog.lines.last, endsWith('krok 249'));
    });
  });

  group('okno „Zgłoś problem”', () {
    Future<void> boot(WidgetTester tester, Widget dialog) async {
      await tester.runAsync(() async {
        final loader = FontLoader('packages/table_core/Geist');
        for (final weight in ['Regular', 'Medium', 'SemiBold']) {
          loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
        }
        await loader.load();
      });
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      AppColors.use(PanelPalette.dark);
      await tester.pumpWidget(
        MaterialApp(
          theme: PanelTheme.build(PanelPalette.dark),
          builder: (context, child) => ToastHost(child: child!),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showDialog<void>(context: context, builder: (_) => dialog),
                  child: const Text('Otwórz'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Otwórz'));
      await tester.pumpAndSettle();
    }

    testWidgets('za krótki opis nie idzie; wysłane zgłoszenie ma rodzaj, dziennik i numer w powiadomieniu', (
      tester,
    ) async {
      Map<String, Object?>? sent;
      AppReporter.sendOverride = (p) async {
        sent = p;
        return 4182;
      };
      await boot(tester, const ReportProblemDialog());
      // Bez zrzutu nie ma pola „Dołącz zrzut ekranu”.
      expect(find.text('Dołącz zrzut ekranu'), findsNothing);
      expect(find.text('Dołącz dziennik zdarzeń'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'za mało');
      await tester.tap(find.text('Wyślij zgłoszenie'));
      await tester.pump();
      expect(sent, isNull);
      expect(find.text('Opisz problem w co najmniej 10 znakach.'), findsOneWidget);

      await tester.tap(find.text('Pomysł'));
      await tester.enterText(find.byType(TextField), 'Brakuje sortowania kursów po godzinie.');
      await tester.tap(find.text('Wyślij zgłoszenie'));
      // Bez pumpAndSettle: powiadomienie odlicza swój czas i zniknęłoby.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(sent!['p_kind'], 'user');
      expect(sent!['p_message'], 'Brakuje sortowania kursów po godzinie.');
      expect(sent!['p_screenshot_path'], isNull);
      final details = sent!['p_details']! as Map<String, Object?>;
      expect(details['topic'], 'idea');
      expect(details.containsKey('log'), isTrue);
      expect(find.byType(ReportProblemDialog), findsNothing);
      expect(find.textContaining('Zgłoszenie #4182'), findsOneWidget);
    });

    testWidgets('ze zrzutem ekranu: podgląd i możliwość odznaczenia; bez dziennika', (tester) async {
      Map<String, Object?>? sent;
      AppReporter.sendOverride = (p) async {
        sent = p;
        return 1;
      };
      // Najmniejszy poprawny PNG 1×1.
      final png = Uint8List.fromList(const [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, //
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
        0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x60, 0x00, 0x02, 0x00,
        0x00, 0x05, 0x00, 0x01, 0xE9, 0xFA, 0xDC, 0xD8, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44,
        0xAE, 0x42, 0x60, 0x82,
      ]);
      await boot(tester, ReportProblemDialog(screenshot: png));
      expect(find.text('Dołącz zrzut ekranu'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      await tester.tap(find.text('Dołącz zrzut ekranu'));
      await tester.pump();
      expect(find.byType(Image), findsNothing);
      await tester.tap(find.text('Dołącz dziennik zdarzeń'));
      await tester.enterText(find.byType(TextField), 'Kuchnia nie dzwoni przy nowym bileciku.');
      await tester.tap(find.text('Wyślij zgłoszenie'));
      await tester.pumpAndSettle();
      final details = sent!['p_details']! as Map<String, Object?>;
      expect(details.containsKey('log'), isFalse);
      expect(details['topic'], 'bug');
    });
  });
}
