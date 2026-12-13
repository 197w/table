import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table/data/geocoding.dart';
import 'package:table/data/models.dart';
import 'package:table/data/providers.dart';
import 'package:table/data/repository.dart';
import 'package:table/features/booking/booking_screen.dart';
import 'package:table/features/booking/waitlist_sheet.dart';
import 'package:table/features/ordering/order_screens.dart';
import 'package:table_core/table_core.dart';

void main() {
  setUpAll(() => initializeDateFormatting('pl_PL'));

  group('kod przy rezerwacji', () {
    testWidgets('da się go wpisać, sprawdzić i usunąć', (tester) async {
      _phone(tester);
      final repo = _FakeRepo();
      await _pumpBooking(tester, repo);
      await tester.tap(find.text('Kod rabatowy'));
      await tester.pumpAndSettle();
      await tester.enterText(_codeField, 'lato10');
      await tester.pump();
      await tester.tap(find.text('Sprawdź'));
      await tester.pumpAndSettle();

      expect(repo.checked, [('lato10', false)]);
      expect(find.text('Kod rabatowy: LATO10'), findsOneWidget);
      expect(find.text('−10% od rachunku'), findsOneWidget);

      await tester.tap(find.text('Usuń'));
      await tester.pumpAndSettle();
      expect(find.text('−10% od rachunku'), findsNothing);
      expect(find.text('Sprawdź'), findsOneWidget);
    });

    testWidgets('zły kod pokazuje powód pod polem', (tester) async {
      _phone(tester);
      await _pumpBooking(tester, _FakeRepo(problem: 'Ten kod rabatowy nie działa w tym lokalu.'));
      await tester.tap(find.text('Kod rabatowy'));
      await tester.pumpAndSettle();
      await tester.enterText(_codeField, 'zly');
      await tester.pump();
      await tester.tap(find.text('Sprawdź'));
      await tester.pumpAndSettle();
      expect(find.text('Ten kod rabatowy nie działa w tym lokalu.'), findsOneWidget);
    });
  });

  group('kod w koszyku', () {
    testWidgets('rabat jest w sumie, na przycisku i w zamówieniu, a od dostawy się nie liczy', (tester) async {
      _phone(tester);
      final repo = _FakeRepo();
      await _pumpCheckout(tester, repo);
      expect(_texts(tester), contains('Zamawiam · 47,00 zł'));

      await tester.enterText(_codeField, 'LATO10');
      await tester.pump();
      await tester.tap(find.text('Sprawdź'));
      await tester.pumpAndSettle();
      expect(repo.checked, [('LATO10', true)]);
      // 40,00 zł dań −10% i 7,00 zł dostawy.
      expect(_texts(tester), containsAll(['Rabat LATO10', '-4,00 zł', '43,00 zł', 'Zamawiam · 43,00 zł']));

      await tester.tap(find.byType(FilledButton).last);
      await tester.pumpAndSettle();
      expect(repo.placedWith, 'LATO10');
      expect(find.text('zamówienie o1'), findsOneWidget);
    });

    testWidgets('niesprawdzony kod sprawdza się przed wysłaniem, a zły zatrzymuje zamówienie', (tester) async {
      _phone(tester);
      final repo = _FakeRepo(problem: 'Ten kod rabatowy nie działa w tym lokalu.');
      await _pumpCheckout(tester, repo);
      await tester.enterText(_codeField, 'zly');
      await tester.pump();
      await tester.tap(find.byType(FilledButton).last);
      await tester.pumpAndSettle();
      expect(repo.checked, [('zly', true)]);
      expect(repo.placedWith, isNull);
      expect(find.text('Ten kod rabatowy nie działa w tym lokalu.'), findsWidgets);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    });

    testWidgets('kod od kwoty: pokazuje, ile brakuje, i nie odejmuje rabatu', (tester) async {
      _phone(tester);
      final repo = _FakeRepo(
        discount: const GuestDiscount(code: 'DUZY', percent: false, value: 1000, minTotal: 10000),
      );
      await _pumpCheckout(tester, repo);
      await tester.enterText(_codeField, 'DUZY');
      await tester.pump();
      await tester.tap(find.text('Sprawdź'));
      await tester.pumpAndSettle();
      expect(_texts(tester), contains('Kod działa od 100 zł za dania. Brakuje 60 zł.'));
      expect(_texts(tester), contains('Zamawiam · 47,00 zł'));
      await tester.tap(find.byType(FilledButton).last);
      await tester.pumpAndSettle();
      expect(repo.placedWith, isNull);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    });

    test('rabat liczy się jak w bazie', () {
      const percent = GuestDiscount(code: 'A', percent: true, value: 15);
      expect(percent.amountFor(3333), 500); // 499,95 → 500
      expect(percent.amountFor(0), 0);
      const amount = GuestDiscount(code: 'B', percent: false, value: 5000, minTotal: 2000);
      expect(amount.amountFor(3000), 3000);
      expect(amount.amountFor(1999), 0);
      expect(amount.missingFor(1999), 1);
    });

    test('zamówienie z rabatem: kwota do zapłaty', () {
      final o = GuestOrder.fromJson({
        ..._orderJson,
        'discount_grosze': 400,
        'discount_label': 'LATO10 (−10%)',
      });
      expect(o.totalGrosze, 4000 + 700 - 400);
      expect(o.discountLabel, 'LATO10 (−10%)');
      expect(GuestOrder.fromJson(_orderJson).totalGrosze, 4700);
    });
  });

  group('godziny na liście oczekujących', () {
    Future<List<WaitlistRequest?>> open(WidgetTester tester) async {
      final results = <WaitlistRequest?>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppPalette.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => results.add(
                  await showWaitlistSheet(
                    context,
                    day: DateTime(2026, 12, 18),
                    party: 2,
                    opens: '12:00',
                    closes: '22:00',
                  ),
                ),
                child: const Text('otwórz'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('otwórz'));
      await tester.pumpAndSettle();
      return results;
    }

    testWidgets('Android: małe kółka tylko z godzinami otwarcia, bez listy na cały ekran', (tester) async {
      _phone(tester, height: 2340);
      final results = await open(tester);
      await tester.tap(find.text('12:00'));
      await tester.pumpAndSettle();
      // Okno z kółkami, a nie lista godzin na całą wysokość.
      expect(find.text('Gotowe'), findsOneWidget);
      final wheels = tester.getRect(find.byType(ListWheelScrollView).first);
      expect(wheels.height, lessThan(220));
      expect(find.text('11'), findsNothing);

      // Od 14:30.
      await tester.drag(find.byType(ListWheelScrollView).first, const Offset(0, -80));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListWheelScrollView).last, const Offset(0, -40));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gotowe'));
      await tester.pumpAndSettle();
      expect(find.text('14:30'), findsOneWidget);

      await tester.tap(find.text('Zapisz się'));
      await tester.pumpAndSettle();
      expect(results.single, (from: '14:30', to: '22:00', note: ''));
    });

    testWidgets('„Do” jest zawsze później niż „Od”', (tester) async {
      _phone(tester, height: 2340);
      final results = await open(tester);
      // Do: najwcześniej 12:30.
      await tester.tap(find.text('22:00'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListWheelScrollView).first, const Offset(0, 2000));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gotowe'));
      await tester.pumpAndSettle();
      expect(find.text('12:30'), findsOneWidget);
      // Od 21:30 przesuwa „Do” na 22:00.
      await tester.tap(find.text('12:00'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListWheelScrollView).first, const Offset(0, -2000));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListWheelScrollView).last, const Offset(0, -40));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gotowe'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zapisz się'));
      await tester.pumpAndSettle();
      expect(results.single, (from: '21:30', to: '22:00', note: ''));
    });

    testWidgets('iPhone: systemowy wybór godziny Apple, bez niego kółka', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      _phone(tester, height: 2340);
      const channel = MethodChannel('pl.table.glass');
      final calls = <MethodCall>[];
      Object? answer = 15 * 60;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'pickTime') return null;
        calls.add(call);
        if (answer case final PlatformException e) throw e;
        return answer;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await open(tester);
      await tester.tap(find.text('12:00'));
      await tester.pumpAndSettle();
      expect(find.byType(ListWheelScrollView), findsNothing);
      expect(find.text('15:00'), findsOneWidget);
      expect(calls.single.arguments, containsPair('initial', 12 * 60));
      expect(calls.single.arguments, containsPair('min', 12 * 60));
      expect(calls.single.arguments, containsPair('max', 21 * 60 + 30));
      expect(calls.single.arguments, containsPair('step', 30));

      // Anulowane: godzina zostaje.
      answer = null;
      await tester.tap(find.text('15:00'));
      await tester.pumpAndSettle();
      expect(find.byType(ListWheelScrollView), findsNothing);
      expect(find.text('15:00'), findsOneWidget);

      // Starszy iPhone bez systemowego okna: kółka aplikacji.
      answer = PlatformException(code: 'unavailable');
      await tester.tap(find.text('15:00'));
      await tester.pumpAndSettle();
      expect(find.byType(ListWheelScrollView), findsNWidgets(2));
      debugDefaultTargetPlatformOverride = null;
    });
  });
}

RestaurantDetail _restaurant() => RestaurantDetail.fromJson({
  'id': 'r1', 'name': 'Pierogarnia', 'cuisine': 'polska', 'price_level': 2, 'address': 'Rynek 1',
  'city': 'Białystok', 'phone': '600', 'plan': 'pro', 'max_party_size': 12, 'delivery_enabled': true,
  'pickup_enabled': true, 'takeaway_cash': true, 'delivery_fee_grosze': 700,
}, Rating.empty);

const _orderJson = {
  'id': 'o1', 'restaurant_id': 'r1', 'kind': 'delivery', 'number': 7, 'fulfillment': 'accepted',
  'opened_at': '2026-12-13T17:00:00Z', 'delivery_fee_grosze': 700,
  'order_items': [
    {'name': 'Pierogi', 'quantity': 1, 'unit_price_grosze': 4000, 'addons': <Object>[], 'status': 'sent'},
  ],
};

final _codeField = find.widgetWithText(TextField, 'Na przykład JESIEN10');

void _phone(WidgetTester tester, {double height = 6000}) {
  tester.view.physicalSize = Size(1080, height);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

/// Teksty na ekranie ze zwykłą spacją zamiast twardej z `Fmt.price`.
List<String> _texts(WidgetTester tester) => [
  for (final t in tester.widgetList<Text>(find.byType(Text)))
    (t.data ?? '').replaceAll(RegExp('[  ]'), ' ').replaceAll('−', '-'),
];

Future<void> _pumpBooking(WidgetTester tester, _FakeRepo repo) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [repositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(
        theme: AppTheme.build(AppPalette.dark),
        builder: (context, child) => ToastHost(child: child!),
        home: const BookingScreen(restaurantId: 'r1'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpCheckout(WidgetTester tester, _FakeRepo repo) async {
  final container = ProviderContainer(
    overrides: [
      repositoryProvider.overrideWithValue(repo),
      restaurantProvider('r1').overrideWith((ref) async => _restaurant()),
      profileProvider.overrideWith((ref) async => null),
    ],
  );
  addTearDown(container.dispose);
  container.read(cartProvider('r1').notifier).add(
    const CartLine(menuItemId: 'i1', name: 'Pierogi', unitPriceGrosze: 4000, quantity: 1),
  );
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const CheckoutScreen(restaurantId: 'r1')),
      GoRoute(path: '/zamowienia/:id', builder: (_, s) => Text('zamówienie ${s.pathParameters['id']}')),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        theme: AppTheme.build(AppPalette.dark),
        builder: (context, child) => ToastHost(child: child!),
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.enterText(find.widgetWithText(TextField, 'Imię'), 'Ala');
  await tester.enterText(find.widgetWithText(TextField, 'Telefon'), '500 600 700');
  await tester.enterText(find.widgetWithText(TextField, 'Ulica, numer domu i mieszkania'), 'Lipowa 1');
  await tester.tap(find.text('Gotówka'));
  await tester.pumpAndSettle();
}

class _FakeRepo implements Repository {
  _FakeRepo({this.problem, this.discount = const GuestDiscount(code: 'LATO10', percent: true, value: 10)});

  final String? problem;
  final GuestDiscount discount;
  final checked = <(String, bool)>[];
  String? placedWith;

  @override
  Future<GuestDiscount> checkDiscount(String restaurantId, String code, {DateTime? startsAt, bool takeaway = false}) async {
    checked.add((code, takeaway));
    if (problem != null) throw AppFailure(problem!);
    return discount;
  }

  @override
  Future<({String id, int totalGrosze})> placeOrder({
    required String restaurantId,
    required OrderKind kind,
    required List<CartLine> lines,
    required PaymentChoice payment,
    required String name,
    required String phone,
    String? address,
    String? note,
    String? addressNote,
    DateTime? scheduledFor,
    GeoPoint? addressPoint,
    String? discountCode,
  }) async {
    placedWith = discountCode;
    return (id: 'o1', totalGrosze: 4300);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw const AppFailure('Bez sieci w teście.');
}
