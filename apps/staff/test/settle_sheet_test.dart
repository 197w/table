import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_staff/orders_data.dart';
import 'package:table_staff/waiter_screens.dart';

/// Zapisuje płatności, którymi kelner zamyka rachunek.
class _Repo implements WaiterRepository {
  final settled = <List<Map<String, dynamic>>>[];
  final paidItems = <List<Map<String, dynamic>>>[];

  @override
  Future<void> settle(String orderId, List<WPart> payments, String memberId) async =>
      settled.add([for (final p in payments) p.toJson()]);

  @override
  Future<void> payItems(String orderId, Map<String, int> items, List<WPart> payments, String memberId) async =>
      paidItems.add([for (final p in payments) p.toJson()]);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _order = WOrder(
  id: 'o1',
  tableId: 't1',
  lines: [
    WLine(
      id: 'i1',
      name: 'Pizza',
      unitPriceGrosze: 6000,
      quantity: 1,
      status: LineStatus.served,
      createdAt: DateTime(2026, 12, 21, 18),
    ),
    WLine(
      id: 'i2',
      name: 'Lemoniada',
      unitPriceGrosze: 2000,
      quantity: 2,
      status: LineStatus.served,
      createdAt: DateTime(2026, 12, 21, 18, 1),
    ),
  ],
);

Future<_Repo> _pump(WidgetTester tester) async {
  await tester.runAsync(() async {
    await initializeDateFormatting('pl_PL');
    final loader = FontLoader('packages/table_core/Geist');
    for (final weight in ['Regular', 'Medium', 'SemiBold']) {
      loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
    }
    await loader.load();
  });
  // Szerokość iPhone'a 14 i S23 (390 i 360 punktów): liczy się węższy.
  tester.view.physicalSize = const Size(360, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = _Repo();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        waiterRepositoryProvider.overrideWithValue(repo),
        openOrdersProvider.overrideWith((ref, id) async => [_order]),
        orderDueProvider.overrideWith((ref, id) async => const WDue(total: 10000, discount: 0, due: 10000)),
      ],
      child: MaterialApp(
        theme: AppTheme.build(AppPalette.dark),
        builder: (_, child) => ToastHost(child: child!),
        home: const Scaffold(body: SettleSheet(restaurantId: 'r1', orderId: 'o1', memberId: 'm1')),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

Finder _fieldNamed(String label) => find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == label);

Future<void> _tapClose(WidgetTester tester, [String label = 'Zamknij rachunek']) async {
  await tester.tap(find.text(label));
  await tester.pump();
}

void main() {
  testWidgets('gotówka: „Otrzymano” nad „Napiwkiem”, bez kwoty i z za małą rachunek się nie zamyka', (tester) async {
    final repo = await _pump(tester);
    expect(tester.getTopLeft(_fieldNamed('Otrzymano')).dy, lessThan(tester.getTopLeft(_fieldNamed('Napiwek')).dy));

    await _tapClose(tester);
    expect(repo.settled, isEmpty);
    expect(find.text('Wpisz kwotę, którą dał gość.'), findsNWidgets(2));

    await tester.enterText(_fieldNamed('Otrzymano'), '90');
    await tester.pump();
    final low = 'Za mało: brakuje ${Fmt.price(1000)}. Powinno być co najmniej ${Fmt.price(10000)}.';
    expect(find.text(low), findsOneWidget);
    await _tapClose(tester);
    expect(repo.settled, isEmpty);

    await tester.enterText(_fieldNamed('Otrzymano'), '120');
    await tester.pump();
    expect(find.text('Reszta ${Fmt.price(2000)}'), findsOneWidget);
    await tester.tap(find.text('Bez reszty'));
    await tester.pump();
    await _tapClose(tester);
    await tester.pumpAndSettle();
    expect(repo.settled.single, [
      {'method': 'cash', 'amount': 10000, 'tip': 2000, 'received': 12000},
    ]);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('karta: bez napiwku i bez wpisywania kwoty', (tester) async {
    final repo = await _pump(tester);
    await tester.enterText(_fieldNamed('Napiwek'), '15');
    await tester.tap(find.text('Karta'));
    await tester.pumpAndSettle();
    expect(_fieldNamed('Napiwek'), findsNothing);
    expect(_fieldNamed('Otrzymano'), findsNothing);
    await _tapClose(tester);
    await tester.pumpAndSettle();
    expect(repo.settled.single, [
      {'method': 'card', 'amount': 10000, 'tip': 0},
    ]);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('równo: każda osoba z gotówką podaje kwotę', (tester) async {
    final repo = await _pump(tester);
    await tester.tap(find.text('Równo'));
    await tester.pumpAndSettle();
    expect(_fieldNamed('Otrzymano'), findsNWidgets(2));
    await tester.enterText(_fieldNamed('Otrzymano').first, '50');
    await tester.enterText(_fieldNamed('Otrzymano').last, '40');
    await tester.pump();
    await _tapClose(tester);
    expect(repo.settled, isEmpty);
    expect(find.textContaining('Osoba 2: Za mało'), findsOneWidget);
    await tester.enterText(_fieldNamed('Otrzymano').last, '60');
    await tester.enterText(_fieldNamed('Napiwek').last, '10');
    await tester.pump();
    await _tapClose(tester);
    await tester.pumpAndSettle();
    expect(repo.settled.single, [
      {'method': 'cash', 'amount': 5000, 'tip': 0, 'received': 5000},
      {'method': 'cash', 'amount': 5000, 'tip': 1000, 'received': 6000},
    ]);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('po pozycjach: kwota za wybrane, następna osoba zaczyna od pustych pól', (tester) async {
    final repo = await _pump(tester);
    await tester.tap(find.text('Pozycje'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Więcej').last);
    await tester.pump();
    await tester.enterText(_fieldNamed('Otrzymano'), '10');
    await tester.pump();
    await _tapClose(tester, 'Zapłać za wybrane');
    expect(repo.paidItems, isEmpty);
    await tester.enterText(_fieldNamed('Otrzymano'), '50');
    await tester.pump();
    await _tapClose(tester, 'Zapłać za wybrane');
    await tester.pumpAndSettle();
    expect(repo.paidItems.single, [
      {'method': 'cash', 'amount': 2000, 'tip': 0, 'received': 5000},
    ]);
    expect(tester.widget<TextField>(_fieldNamed('Otrzymano')).controller!.text, isEmpty);
    await tester.pump(const Duration(seconds: 10));
  });
}
