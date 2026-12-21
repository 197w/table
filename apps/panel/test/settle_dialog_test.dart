import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/data/repository.dart';
import 'package:table_panel/features/orders/settle_dialog.dart';

/// Zapisuje płatności, którymi panel zamyka rachunek.
class _Repo implements PanelRepository {
  final settled = <List<Map<String, dynamic>>>[];
  final paidItems = <List<Map<String, dynamic>>>[];

  @override
  Future<void> settleOrder(String orderId, List<PaymentPart> payments, {String? memberId}) async =>
      settled.add([for (final p in payments) p.toJson()]);

  @override
  Future<void> payItems(
    String orderId,
    Map<String, int> items,
    List<PaymentPart> payments, {
    String? memberId,
  }) async => paidItems.add([for (final p in payments) p.toJson()]);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _order = PanelOrder.fromJson({
  'id': '12345678-aaaa',
  'opened_at': '2026-12-21T18:00:00Z',
  'status': 'open',
  'order_items': [
    {
      'id': 'i1',
      'order_id': '12345678-aaaa',
      'name': 'Pizza',
      'quantity': 1,
      'unit_price_grosze': 6000,
      'status': 'served',
      'created_at': '2026-12-21T18:00:00Z',
    },
    {
      'id': 'i2',
      'order_id': '12345678-aaaa',
      'name': 'Lemoniada',
      'quantity': 2,
      'unit_price_grosze': 2000,
      'status': 'served',
      'created_at': '2026-12-21T18:01:00Z',
    },
  ],
});

Future<_Repo> _pump(WidgetTester tester) async {
  await tester.runAsync(() async {
    await initializeDateFormatting('pl_PL');
    final loader = FontLoader('packages/table_core/Geist');
    for (final weight in ['Regular', 'Medium', 'SemiBold']) {
      loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
    }
    await loader.load();
  });
  tester.view.physicalSize = const Size(1300, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppColors.use(PanelPalette.dark);
  final repo = _Repo();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        openOrdersProvider.overrideWith((ref, id) async => [_order]),
        orderDueProvider.overrideWith((ref, id) async => OrderDue.fromJson({'total': 10000, 'discount': 0, 'due': 10000})),
      ],
      child: MaterialApp(
        theme: PanelTheme.build(PanelPalette.dark),
        builder: (_, child) => ToastHost(child: child!),
        home: const Scaffold(
          body: SettleDialog(restaurantId: 'r1', orderId: '12345678-aaaa', title: 'Rachunek · stolik 4'),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

Finder _fieldNamed(String label) =>
    find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == label);

Future<void> _close(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FilledButton, 'Zamknij rachunek'));
  await tester.pump();
}

void main() {
  test('otrzymano: brak kwoty, za mało i wystarczy', () {
    expect(receivedProblem(received: null, due: 5000), 'Wpisz kwotę, którą dał gość.');
    expect(
      receivedProblem(received: 5000, due: 5000, tip: 500),
      'Za mało: brakuje ${Fmt.price(500)}. Powinno być co najmniej ${Fmt.price(5500)}.',
    );
    expect(receivedProblem(received: 5500, due: 5000, tip: 500), isNull);
    // Zadatek pokrył cały rachunek: nie ma czego wpisywać.
    expect(receivedProblem(received: null, due: 0), isNull);
  });

  testWidgets('gotówka: „Otrzymano” nad „Napiwkiem”, bez kwoty i z za małą rachunek się nie zamyka', (tester) async {
    final repo = await _pump(tester);
    expect(
      tester.getTopLeft(_fieldNamed('Otrzymano')).dy,
      lessThan(tester.getTopLeft(_fieldNamed('Napiwek')).dy),
    );

    // Bez kwoty.
    await _close(tester);
    expect(repo.settled, isEmpty);
    expect(find.text('Wpisz kwotę, którą dał gość.'), findsNWidgets(2));

    // Za mało: komunikat pod polem i po próbie zamknięcia.
    await tester.enterText(_fieldNamed('Otrzymano'), '90');
    await tester.pump();
    final low = 'Za mało: brakuje ${Fmt.price(1000)}. Powinno być co najmniej ${Fmt.price(10000)}.';
    expect(find.text(low), findsOneWidget);
    await _close(tester);
    expect(repo.settled, isEmpty);

    // Napiwek też musi się zmieścić w otrzymanej kwocie.
    await tester.enterText(_fieldNamed('Otrzymano'), '100');
    await tester.enterText(_fieldNamed('Napiwek'), '10');
    await tester.pump();
    expect(find.textContaining('brakuje ${Fmt.price(1000)}'), findsWidgets);
    await _close(tester);
    expect(repo.settled, isEmpty);

    // Reszta idzie do napiwku.
    await tester.enterText(_fieldNamed('Napiwek'), '');
    await tester.enterText(_fieldNamed('Otrzymano'), '120');
    await tester.pump();
    expect(find.text('Reszta ${Fmt.price(2000)}'), findsOneWidget);
    await tester.tap(find.text('Bez reszty'));
    await tester.pump();
    await _close(tester);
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
    await _close(tester);
    await tester.pumpAndSettle();
    // Napiwek wpisany wcześniej przy gotówce nie przechodzi na kartę.
    expect(repo.settled.single, [
      {'method': 'card', 'amount': 10000, 'tip': 0},
    ]);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('równo: każda osoba z gotówką podaje kwotę, karta nie', (tester) async {
    final repo = await _pump(tester);
    await tester.tap(find.text('Równo'));
    await tester.pumpAndSettle();
    expect(_fieldNamed('Otrzymano'), findsNWidgets(2));
    await tester.tap(find.text('Karta').last);
    await tester.pumpAndSettle();
    expect(_fieldNamed('Otrzymano'), findsOneWidget);
    expect(_fieldNamed('Napiwek'), findsOneWidget);
    await _close(tester);
    expect(repo.settled, isEmpty);
    expect(find.text('Osoba 1: Wpisz kwotę, którą dał gość.'), findsOneWidget);
    await tester.enterText(_fieldNamed('Otrzymano'), '50');
    await tester.pump();
    await _close(tester);
    await tester.pumpAndSettle();
    expect(repo.settled.single, [
      {'method': 'cash', 'amount': 5000, 'tip': 0, 'received': 5000},
      {'method': 'card', 'amount': 5000, 'tip': 0},
    ]);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('po pozycjach: kwota za wybrane, a przy wszystkich za cały rachunek', (tester) async {
    final repo = await _pump(tester);
    await tester.tap(find.text('Po pozycjach'));
    await tester.pumpAndSettle();
    final plus = find.byWidgetPredicate((w) => w is Glyph && w.icon == AppIcons.plus);
    await tester.tap(plus.last);
    await tester.pump();
    await tester.enterText(_fieldNamed('Otrzymano'), '10');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Zapłać za wybrane'));
    await tester.pump();
    expect(repo.paidItems, isEmpty);
    await tester.enterText(_fieldNamed('Otrzymano'), '50');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Zapłać za wybrane'));
    await tester.pumpAndSettle();
    expect(repo.paidItems.single, [
      {'method': 'cash', 'amount': 2000, 'tip': 0, 'received': 5000},
    ]);
    // Następna osoba zaczyna od pustych pól.
    expect(tester.widget<TextField>(_fieldNamed('Otrzymano')).controller!.text, isEmpty);
    await tester.pump(const Duration(seconds: 10));
  });
}
