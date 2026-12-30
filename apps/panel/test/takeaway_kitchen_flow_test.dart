import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/data/repository.dart';
import 'package:table_panel/features/deliveries/deliveries_screen.dart';
import 'package:table_panel/features/orders/takeaway_form.dart';

// 02.12.2026, prośby użytkownika: duplikat na kuchni (ten sam telefon tego samego dnia), kolumny Dostaw według
// kuchni z czasem, kuchnia bez stanu opłacenia, dane klienta uzupełniane same po numerze telefonu.

Map<String, dynamic> _item(String id, String status, {String? sentAt, String? readyAt, String order = 'o1'}) => {
  'id': id,
  'order_id': order,
  'name': 'Danie $id',
  'quantity': 1,
  'unit_price_grosze': 2000,
  'status': status,
  'created_at': '2026-12-02T17:00:00Z',
  'sent_at': sentAt,
  'ready_at': readyAt,
};

TakeawayOrder _order(String fulfillment, List<Map<String, dynamic>> items) => TakeawayOrder.fromJson({
  'id': 'o1',
  'kind': 'delivery',
  'number': 5,
  'fulfillment': fulfillment,
  'opened_at': '2026-12-02T17:00:00Z',
  'customer_name': 'Ola',
  'customer_phone': '+48 600 100 200',
  'order_items': items,
});

class _Repo implements PanelRepository {
  _Repo(this.lookups);

  final Map<String, CustomerLookup> lookups;

  @override
  Future<CustomerLookup> customerLookup(String restaurantId, String phone) async =>
      lookups[phone] ?? const CustomerLookup();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('kuchnia: duplikat to drugie i dalsze zamówienie z tego samego numeru dziś', () {
    Map<String, dynamic> row(String order, int number) => {
      ..._item('i$order', 'sent', sentAt: '2026-12-02T17:05:00Z', order: order),
      'orders': {'kind': 'delivery', 'number': number, 'customer_name': 'Ola'},
    };
    final today = [
      {'id': 'o1', 'number': 11, 'customer_phone': '+48 600 100 200', 'opened_at': '2026-12-02T16:00:00Z'},
      // Ten sam numer zapisany inaczej (bez +48, z myślnikami).
      {'id': 'o2', 'number': 12, 'customer_phone': '600-100-200', 'opened_at': '2026-12-02T17:00:00Z'},
      {'id': 'o3', 'number': 13, 'customer_phone': '+48 700 000 000', 'opened_at': '2026-12-02T17:01:00Z'},
      {'id': 'o4', 'number': 14, 'customer_phone': '600100200', 'opened_at': '2026-12-02T17:02:00Z'},
    ];
    final tickets = {
      for (final t in KitchenTicket.fromRows([row('o1', 11), row('o2', 12), row('o3', 13), row('o4', 14)], today: today))
        t.orderId: t,
    };
    expect(tickets['o1']!.duplicateOf, isEmpty);
    expect(tickets['o2']!.duplicateOf, [11]);
    expect(tickets['o3']!.duplicateOf, isEmpty);
    expect(tickets['o4']!.duplicateOf, [11, 12]);
    expect(phoneKey('+48 600 100 200'), '600100200');
    expect(phoneKey('123'), isNull);
  });

  test('kuchnia: czasówki w „Zaplanowane” tylko w dniu zamówienia', () {
    KitchenTicket ticket(DateTime sentAt, DateTime at) =>
        KitchenTicket(orderId: 'o1', sentAt: sentAt, items: const [], scheduledFor: at);
    final now = DateTime(2026, 12, 30, 12);
    final today = ticket(DateTime(2026, 12, 30, 17, 30), DateTime(2026, 12, 30, 18));
    final tomorrow = ticket(DateTime(2026, 12, 31, 17, 30), DateTime(2026, 12, 31, 18));
    expect(today.plannedAt(now), isTrue);
    expect(tomorrow.plannedAt(now), isFalse);
    // Pora kuchni przyszła: bilecik jest już w kuchni, nie w pasku.
    expect(today.plannedAt(DateTime(2026, 12, 30, 17, 31)), isFalse);
    expect(tomorrow.plannedAt(DateTime(2026, 12, 31, 8)), isTrue);
    // Tuż po północy: widać je wieczorem, a przy zamknięciu dnia o 02:00 cały dzień.
    final night = ticket(DateTime(2026, 12, 31, 0, 0), DateTime(2026, 12, 31, 0, 30));
    expect(night.plannedAt(now), isFalse);
    expect(night.plannedAt(DateTime(2026, 12, 30, 22)), isTrue);
    expect(night.plannedAt(now, const Duration(hours: 2)), isTrue);
  });

  test('Dostawy: na kuchni w „Nowe” z czasem kuchni, zbite w „Oczekujące” z czasem od zbicia', () {
    const kitchen = KitchenConfig(warnMinutes: 4, lateMinutes: 6);
    final now = DateTime.parse('2026-12-02T17:10:00Z');

    final placed = _order('placed', [_item('a', 'new')]);
    expect(placed.inNewColumn, isTrue);
    expect(kitchenClock(placed, kitchen, now), isNull);

    final cooking = _order('accepted', [
      _item('a', 'sent', sentAt: '2026-12-02T17:05:00Z'),
      _item('b', 'ready', sentAt: '2026-12-02T17:05:00Z', readyAt: '2026-12-02T17:08:00Z'),
    ]);
    expect(cooking.inNewColumn, isTrue);
    expect(cooking.inPreparingColumn, isFalse);
    final cookingClock = kitchenClock(cooking, kitchen, now)!;
    expect(cookingClock.text, 'Na kuchni 5 min');
    expect(cookingClock.done, isFalse);
    expect(cookingClock.color, const Color(0xFFD99A15));

    final bumped = _order('accepted', [
      _item('a', 'ready', sentAt: '2026-12-02T17:05:00Z', readyAt: '2026-12-02T17:09:00Z'),
      _item('b', 'ready', sentAt: '2026-12-02T17:05:00Z', readyAt: '2026-12-02T17:08:00Z'),
    ]);
    expect(bumped.inNewColumn, isFalse);
    expect(bumped.inPreparingColumn, isTrue);
    expect(bumped.kitchenDoneAt!.toUtc(), DateTime.utc(2026, 12, 2, 17, 9));
    final bumpedClock = kitchenClock(bumped, kitchen, now)!;
    expect(bumpedClock.text, 'Zbite na kuchni 1 min temu');
    expect(bumpedClock.done, isTrue);

    // Na godzinę: kuchnia dostanie je później, więc jeszcze bez czasu.
    final scheduled = _order('accepted', [_item('a', 'sent', sentAt: '2026-12-02T18:00:00Z')]);
    expect(scheduled.inNewColumn, isTrue);
    expect(kitchenClock(scheduled, kitchen, now), isNull);
  });

  testWidgets('formularz: znany numer uzupełnia dane sam, z obramówką w kolorze firmy; inny numer je cofa', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final loader = FontLoader('packages/table_core/Geist');
      for (final weight in ['Regular', 'Medium', 'SemiBold']) {
        loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
      }
      await loader.load();
    });
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppColors.use(PanelPalette.dark);
    final repo = _Repo({
      '600100200': const CustomerLookup(orders: 3, name: 'Ola Nowak', street: 'Lipowa', house: '14/3', city: 'Białystok'),
    });
    TakeawayCustomer? last;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [repositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(
          theme: PanelTheme.build(PanelPalette.dark),
          home: Scaffold(
            body: SingleChildScrollView(
              child: TakeawayForm(
                restaurantId: 'r1',
                kind: OrderKind.delivery,
                initial: const TakeawayCustomer(),
                onChanged: (c) => last = c,
              ),
            ),
          ),
        ),
      ),
    );

    TextField fieldWith(String label) =>
        tester.widget<TextField>(find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText ?? '').startsWith(label)));
    Color? borderOf(String label) => (fieldWith(label).decoration?.enabledBorder as OutlineInputBorder?)?.borderSide.color;

    await tester.enterText(find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == 'Telefon *'), '+48 600 100 200');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(fieldWith('Imię i nazwisko').controller!.text, 'Ola Nowak');
    expect(fieldWith('Ulica').controller!.text, 'Lipowa');
    expect(fieldWith('Nr domu').controller!.text, '14/3');
    expect(last?.name, 'Ola Nowak');
    expect(borderOf('Imię i nazwisko'), AppColors.accent);
    expect(find.text('Dane uzupełnione z ostatniego zamówienia'), findsOneWidget);
    // Pole bez danych w poprzednim zamówieniu nie ma obramówki.
    expect(borderOf('NIP'), isNull);

    // Ręczna zmiana: pole przestaje być „uzupełnione”.
    await tester.enterText(find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText ?? '').startsWith('Ulica')), 'Lipowa 2');
    await tester.pump();
    expect(borderOf('Ulica'), isNull);

    // Inny, nieznany numer: uzupełnione i nieruszane pola wracają do pustych, poprawione zostaje.
    await tester.enterText(find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == 'Telefon *'), '+48 700 000 000');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(fieldWith('Imię i nazwisko').controller!.text, isEmpty);
    expect(fieldWith('Ulica').controller!.text, 'Lipowa 2');
    expect(find.text('Dane uzupełnione z ostatniego zamówienia'), findsNothing);
  });
}
