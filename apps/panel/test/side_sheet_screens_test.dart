import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/features/customers/customers_screen.dart';
import 'package:table_panel/features/management/discounts_screen.dart';
import 'package:table_panel/features/management/guest_code_rules.dart';
import 'package:table_panel/features/reviews/reviews_screen.dart';
import 'package:table_panel/shared/side_panel.dart';

// Kody rabatowe, Klienci i Opinie w nowym układzie (03.12.2026, prośba użytkownika: „zaktualizuj do nowego UI”):
// panel z filtrami po lewej, tabela, a kliknięty wiersz otwiera okno przy prawej krawędzi, nie okno na środku.

const _restaurant = PanelRestaurant(id: 'r1', name: 'Lokal', city: 'Białystok', isPro: true, role: StaffRole.owner);

Future<void> _boot(WidgetTester tester, Widget screen, List overrides) async {
  await tester.runAsync(() async {
    await initializeDateFormatting('pl_PL');
    final loader = FontLoader('packages/table_core/Geist');
    for (final weight in ['Regular', 'Medium', 'SemiBold']) {
      loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
    }
    await loader.load();
  });
  tester.view.physicalSize = const Size(1600, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppColors.use(PanelPalette.dark);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [currentRestaurantProvider.overrideWithValue(_restaurant), ...overrides.cast()],
      child: MaterialApp(
        theme: PanelTheme.build(PanelPalette.dark),
        home: Scaffold(body: screen),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Okno stoi przy prawej krawędzi ekranu i ma swoją szerokość.
void _expectEndSheet(WidgetTester tester, double width) {
  final frame = tester.getRect(find.byType(SideSheetFrame));
  expect(frame.right, 1600);
  expect(frame.width, width);
  expect(find.byType(AlertDialog), findsNothing);
}

void main() {
  testWidgets('Kody rabatowe: filtry, tabela, kod i nowy kod w oknie z prawej, zakładka Dla gości', (tester) async {
    final codes = [
      DiscountCode.fromJson({'id': 'c1', 'code': 'JESIEN10', 'kind': 'percent', 'value': 10, 'uses': 3, 'max_uses': 50}),
      DiscountCode.fromJson({
        'id': 'c2',
        'code': 'STARY20',
        'kind': 'amount',
        'value': 2000,
        'active': false,
        'note': 'Dla stałych gości',
      }),
    ];
    const rules = [
      GuestCodeRule(event: 'reservation', active: true, percent: true, value: 10, validDays: 30, issued: 4, used: 1),
      GuestCodeRule(event: 'review', active: false, percent: false, value: 1500, validDays: 14),
    ];
    await _boot(tester, const DiscountsScreen(), [
      memberPermissionsProvider.overrideWithValue(const {'discounts'}),
      discountCodesProvider.overrideWith((ref, id) async => codes),
      guestCodeRulesProvider.overrideWith((ref, id) async => rules),
    ]);

    expect(find.text('Kody lokalu'), findsOneWidget);
    expect(find.text('Dla gości'), findsOneWidget);
    expect(find.text('JESIEN10'), findsOneWidget);
    expect(find.text('STARY20'), findsOneWidget);
    expect(find.text('3/50'), findsOneWidget);
    expect(find.text('Działa (1)'), findsOneWidget);
    expect(find.text('Wyłączony (1)'), findsOneWidget);

    // Filtr „Wyłączony” zostawia jeden kod.
    await tester.tap(find.text('Wyłączony (1)'));
    await tester.pumpAndSettle();
    expect(find.text('JESIEN10'), findsNothing);
    expect(find.text('STARY20'), findsOneWidget);
    await tester.tap(find.text('Wyłączony (1)'));
    await tester.pumpAndSettle();

    // Kliknięty kod: okno z prawej z formularzem.
    await tester.tap(find.text('JESIEN10'));
    await tester.pumpAndSettle();
    _expectEndSheet(tester, discountSheetWidth);
    expect(find.widgetWithText(FilledButton, 'Zapisz'), findsOneWidget);
    expect(find.text('Użyty 3 z 50.'), findsOneWidget);
    await tester.tap(find.byTooltip('Zamknij'));
    await tester.pumpAndSettle();
    expect(find.byType(SideSheetFrame), findsNothing);

    // „Nowy kod” otwiera to samo okno, puste.
    await tester.tap(find.text('Nowy kod'));
    await tester.pumpAndSettle();
    _expectEndSheet(tester, discountSheetWidth);
    expect(find.text('Nowy kod rabatowy'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Dodaj kod'), findsOneWidget);

    // Dwie zakładki w panelu: obie z ikoną i nazwą. „Dla gości” to zasady kodów jako tabela z oknem z prawej.
    await tester.tap(find.text('Dla gości'));
    await tester.pumpAndSettle();
    expect(find.byType(SideSheetFrame), findsNothing);
    expect(find.text('Po zrealizowanej rezerwacji'), findsOneWidget);
    expect(find.text('Po zweryfikowanej opinii'), findsOneWidget);
    await tester.tap(find.text('Po zweryfikowanej opinii'));
    await tester.pumpAndSettle();
    _expectEndSheet(tester, guestRuleSheetWidth);
    expect(find.text('Wydawaj kody'), findsOneWidget);
  });

  testWidgets('Klienci: wyszukiwanie, filtry i klient w oknie z prawej', (tester) async {
    final customers = [
      Customer.fromJson({
        'key': 'k1',
        'name': 'Anna Nowak',
        'phone': '48600100200',
        'from_app': true,
        'visits': 3,
        'reservations': 3,
        'spent_grosze': 45000,
        'next_reservation': '2026-12-05T19:00:00',
      }),
      Customer.fromJson({'key': 'k2', 'name': 'Jan Kowalski', 'orders': 1, 'spent_grosze': 8600, 'address': 'Lipowa 1'}),
    ];
    await _boot(tester, const CustomersScreen(), [
      customersProvider.overrideWith((ref, id) async => customers),
      customerHistoryProvider.overrideWith((ref, q) async => const <CustomerEvent>[]),
      customerNotesProvider.overrideWith((ref, q) async => const <Note>[]),
      customerAppAddressProvider.overrideWith((ref, q) async => null),
    ]);

    expect(find.text('Anna Nowak'), findsOneWidget);
    expect(find.text('Jan Kowalski'), findsOneWidget);
    expect(find.text('Z kontem w aplikacji (1)'), findsOneWidget);

    await tester.tap(find.text('Na wynos (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Anna Nowak'), findsNothing);
    expect(find.text('Jan Kowalski'), findsOneWidget);
    await tester.tap(find.text('Na wynos (1)'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'anna');
    await tester.pumpAndSettle();
    expect(find.text('Jan Kowalski'), findsNothing);

    await tester.tap(find.text('Anna Nowak'));
    await tester.pumpAndSettle();
    _expectEndSheet(tester, customerSheetWidth);
    expect(find.text('Notatki'), findsOneWidget);
    expect(find.text('Historia'), findsOneWidget);
    expect(find.text('Konto w aplikacji Table'), findsOneWidget);
  });

  testWidgets('Opinie: filtry zamiast przełącznika, opinia i odpowiedź w oknie z prawej', (tester) async {
    final reviews = [
      PanelReview.fromJson({
        'id': 'o1',
        'food': 5,
        'service': 4,
        'ambience': 5,
        'body': 'Świetne pierogi',
        'verification': 'reservation',
        'author': 'Kasia',
        'created_at': '2026-12-01T20:00:00',
      }),
      PanelReview.fromJson({
        'id': 'o2',
        'food': 2,
        'service': 3,
        'ambience': 3,
        'verification': 'none',
        'author': 'Piotr',
        'created_at': '2026-11-28T12:00:00',
        'reply_body': 'Dziękujemy',
        'reply_at': '2026-11-29T09:00:00',
      }),
    ];
    await _boot(tester, const ReviewsScreen(), [reviewsProvider.overrideWith((ref, id) async => reviews)]);

    expect(find.text('Kasia'), findsOneWidget);
    expect(find.text('Piotr'), findsOneWidget);
    expect(find.text('Bez odpowiedzi (1)'), findsOneWidget);

    await tester.tap(find.text('Bez odpowiedzi (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Piotr'), findsNothing);

    // Właściciel odpowiada: przycisk w wierszu to „Odpowiedz”, okno z polem odpowiedzi.
    await tester.tap(find.widgetWithText(TextButton, 'Odpowiedz'));
    await tester.pumpAndSettle();
    _expectEndSheet(tester, reviewSheetWidth);
    expect(find.text('Odpowiedź lokalu'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Opublikuj odpowiedź'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Opublikuj odpowiedź')).onPressed, isNull);
  });
}
