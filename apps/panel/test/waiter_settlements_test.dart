import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/data/waiter_settlements.dart';
import 'package:table_panel/features/management/settlements_screen.dart';
import 'package:table_panel/features/management/waiter_settlements_view.dart';
import 'package:table_panel/features/profile/waiter_settlement_card.dart';

WaiterBill _bill(
  String id,
  List<Map<String, dynamic>> payments, {
  String? member = 'm1',
  String? name = 'Ania',
  String? table = 'B7',
  String kind = 'dine_in',
  int? number,
  bool part = false,
}) => WaiterBill.fromJson({
  'id': id,
  'kind': kind,
  'number': number,
  'table_label': table,
  'part': part,
  'closed_at': '2026-12-21T18:30:00Z',
  'member_id': member,
  'member_name': name,
  'member_color': 1,
  'payments': payments,
});

final _bills = [
  _bill('a', [
    {'method': 'cash', 'amount': 5000, 'tip': 500, 'received': 10000},
    {'method': 'card', 'amount': 4000, 'tip': 0, 'received': null},
  ]),
  _bill('b', [
    {'method': 'cash', 'amount': 3000, 'tip': 200, 'received': null},
  ], table: 'A1', part: true),
  _bill('c', [
    {'method': 'other', 'amount': 2500, 'tip': 300, 'received': null},
  ], member: 'm2', name: 'Bartek', table: null, kind: 'pickup', number: 12),
  _bill('d', [
    {'method': 'card', 'amount': 1000, 'tip': 0, 'received': null},
  ], member: null, name: null),
];

class _Repo implements WaiterSettlementRepository {
  WaiterSettlementMode current = WaiterSettlementMode.live;
  final saved = <WaiterSettlementMode>[];

  @override
  Future<WaiterSettlementMode> mode(String restaurantId) async => current;

  @override
  Future<void> setMode(String restaurantId, WaiterSettlementMode mode) async {
    saved.add(mode);
    current = mode;
  }

  @override
  Future<WaiterSettlements> settlements(String restaurantId, DateTime from, DateTime to) async =>
      (mode: current, bills: _bills);
}

Future<void> _pump(WidgetTester tester, _Repo repo, Widget child) async {
  await tester.runAsync(() async {
    await initializeDateFormatting('pl_PL');
    final loader = FontLoader('packages/table_core/Geist');
    for (final weight in ['Regular', 'Medium', 'SemiBold']) {
      loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
    }
    await loader.load();
  });
  // Najmniejsze okno panelu.
  tester.view.physicalSize = const Size(1100, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppColors.use(PanelPalette.dark);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currentRestaurantProvider.overrideWithValue(
          const PanelRestaurant(id: 'r1', name: 'Lokal', city: 'Białystok', isPro: true, role: StaffRole.owner),
        ),
        businessDayProvider.overrideWith(
          (ref, id) => BusinessDay(day: DateTime(2026, 12, 21), openDay: DateTime(2026, 12, 21), startsAt: DateTime(2026, 12, 21)),
        ),
        courierSettlementsProvider.overrideWith((ref, q) async => const <SettlementOrder>[]),
        waiterSettlementRepositoryProvider.overrideWithValue(repo),
        waiterSettlementsProvider.overrideWith((ref, q) => repo.settlements(q.restaurantId, q.from, q.to)),
      ],
      child: MaterialApp(
        theme: PanelTheme.build(PanelPalette.dark),
        builder: (_, child) => ToastHost(child: child!),
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting('pl_PL'));

  test('rachunek: do zapłaty, otrzymano i napiwek', () {
    final [a, b, c, d] = _bills;
    expect((a.dueGrosze, a.receivedGrosze, a.tipGrosze), (9000, 14000, 500));
    expect(a.title, 'Stolik B7');
    expect(a.methodText, 'Gotówka, Karta');
    // Gotówka bez zapisanej kwoty (starszy rachunek): nie wiadomo, ile dał gość.
    expect((b.dueGrosze, b.receivedGrosze, b.tipGrosze), (3000, null, 200));
    expect(b.title, 'Stolik A1 (część)');
    // Karta i inne: kwota z napiwkiem.
    expect(c.receivedGrosze, 2800);
    expect(c.title, 'Odbiór #12');
    expect(d.receivedGrosze, 1000);
  });

  test('grupowanie po kelnerze: sumy, kolejność i rachunki bez pracownika na końcu', () {
    final groups = WaiterSettlement.group(_bills);
    expect([for (final g in groups) g.name], ['Ania', 'Bartek', 'Bez pracownika']);
    final ania = groups.first;
    expect((ania.dueGrosze, ania.tipGrosze), (12000, 700));
    expect(ania.amountBy(PaymentMethod.cash), 8000);
    expect(ania.amountBy(PaymentMethod.card), 4000);
    expect((ania.receivedGrosze, ania.unknownReceived), (14000, 1));
    expect(filterWaiterBills(_bills, query: 'b7').length, 2);
    expect(filterWaiterBills(_bills, query: 'bartek').single.id, 'c');
    expect(filterWaiterBills(_bills, members: {'-'}).single.id, 'd');
    expect([billsText(1), billsText(3), billsText(12), billsText(22)], [
      '1 rachunek',
      '3 rachunki',
      '12 rachunków',
      '22 rachunki',
    ]);
  });

  testWidgets('na bieżąco: napiwki do wzięcia z kasy i szczegóły rachunków kelnera', (tester) async {
    await _pump(tester, _Repo(), const SettlementsScreen());
    expect(find.text('Dostawcy'), findsOneWidget);
    await tester.tap(find.text('Kelnerzy'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Rozliczenie na bieżąco'), findsOneWidget);
    expect(find.text('Napiwki z kasy'), findsOneWidget);
    expect(find.text('Napiwki do wzięcia z kasy'), findsOneWidget);
    // Wszystkie napiwki: 5 + 2 + 3 zł.
    expect(find.text(Fmt.price(1000)), findsWidgets);

    await tester.tap(find.descendant(of: find.byType(WaitersTable), matching: find.text('Ania')));
    await tester.pumpAndSettle();
    final sheet = find.byType(WaiterSheet);
    for (final t in ['Do zapłaty', 'Otrzymano', 'Napiwek', 'Stolik B7', 'Stolik A1 (część)']) {
      expect(find.descendant(of: sheet, matching: find.text(t)), findsWidgets, reason: t);
    }
    expect(find.descendant(of: sheet, matching: find.text(Fmt.price(9000))), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text(Fmt.price(14000))), findsNWidgets(2));
    expect(find.descendant(of: sheet, matching: find.text(Fmt.price(700))), findsNWidgets(2));
    await tester.tap(find.byTooltip('Zamknij'));
    await tester.pumpAndSettle();
    expect(find.byType(WaiterSheet), findsNothing);
  });

  testWidgets('na koniec dnia: suma zamkniętych rachunków i gotówka do oddania', (tester) async {
    await _pump(tester, _Repo()..current = WaiterSettlementMode.dayEnd, const SettlementsScreen());
    await tester.tap(find.text('Kelnerzy'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Rozliczenie na koniec dnia'), findsOneWidget);
    expect(find.text('Napiwki z kasy'), findsNothing);
    expect(find.text('Suma rachunków'), findsOneWidget);
    // 90 + 30 + 25 + 10 zł.
    expect(find.text(Fmt.price(15500)), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(WaitersTable), matching: find.text('Bartek')));
    await tester.pumpAndSettle();
    expect(find.text('Suma zamkniętych rachunków'), findsOneWidget);
    expect(find.text('Napiwki poza gotówką, do wypłaty z kasy'), findsOneWidget);
  });

  testWidgets('pasek sum stoi w miejscu przy zmianie zakładki i okresu', (tester) async {
    for (final mode in WaiterSettlementMode.values) {
      await _pump(tester, _Repo()..current = mode, const SettlementsScreen());
      final bar = find.byType(SettlementBar);
      final rect = tester.getRect(bar);
      // Prawa krawędź ostatniej kwoty w obu zakładkach.
      final right = tester.getTopRight(find.text('Suma kursów opłaconych z góry')).dx;
      Future<void> still(String what) async {
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          expect(tester.getRect(bar), rect, reason: '$what, ${mode.name}, klatka $i');
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await tester.tap(find.text('Kelnerzy'));
      await still('na Kelnerów');
      final last = mode == WaiterSettlementMode.live ? 'Napiwki do wzięcia z kasy' : 'Suma rachunków';
      expect(tester.getTopRight(find.descendant(of: bar, matching: find.text(last))).dx, moreOrLessEquals(right));
      await tester.tap(find.text('Wczoraj'));
      await still('inny okres');
      await tester.tap(find.text('Dostawcy'));
      await still('na Dostawców');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('ustawienie „Rozliczenie kelnerów” zapisuje się od razu', (tester) async {
    final repo = _Repo();
    await _pump(tester, repo, const WaiterSettlementCard(restaurantId: 'r1', editable: true));
    expect(find.text('Rozliczenie kelnerów'), findsOneWidget);
    await tester.tap(find.text('Na koniec dnia'));
    await tester.pumpAndSettle();
    expect(repo.saved, [WaiterSettlementMode.dayEnd]);
    expect(find.textContaining('na koniec dnia'), findsWidgets);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('ustawienie bez uprawnień kierownika się nie zmienia', (tester) async {
    final repo = _Repo();
    await _pump(tester, repo, const WaiterSettlementCard(restaurantId: 'r1', editable: false));
    await tester.tap(find.text('Na koniec dnia'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(repo.saved, isEmpty);
  });
}
