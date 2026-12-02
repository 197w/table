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

// 02.12.2026, prośby użytkownika: dostarczone na zielono do „Kierowca w lokalu”, czas na kursie, „Edytuj” przez
// 5 minut (wraca do „W przygotowaniu” na żółto), komentarze dla pracowników po numerze telefonu.

TakeawayOrder _order(String fulfillment, {Map<String, dynamic> extra = const {}}) => TakeawayOrder.fromJson({
  'id': 'o1',
  'kind': 'delivery',
  'number': 7,
  'fulfillment': fulfillment,
  'opened_at': '2026-12-02T17:00:00Z',
  'customer_name': 'Ola',
  'customer_phone': '+48 600 100 200',
  'courier': {'name': 'Wiktor'},
  'order_items': [
    {
      'id': 'i1',
      'order_id': 'o1',
      'name': 'Pizza',
      'quantity': 1,
      'unit_price_grosze': 3000,
      'status': 'served',
      'created_at': '2026-12-02T17:00:00Z',
      'sent_at': '2026-12-02T17:01:00Z',
      'ready_at': '2026-12-02T17:15:00Z',
    },
  ],
  ...extra,
});

class _Repo implements PanelRepository {
  @override
  Future<CustomerLookup> customerLookup(String restaurantId, String phone) async => CustomerLookup.fromJson({
    'orders': 2,
    'name': 'Ola',
    'staff_notes': ['Zawsze reszta drobnymi', '  ', 'Domofon nie działa'],
  });

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final now = DateTime.parse('2026-12-02T17:40:00Z');

  test('dostarczone czeka na powrót kierowcy: aktywne, zielone, z czasem na kursie', () {
    final delivered = _order('delivered', extra: {
      'picked_up_at': '2026-12-02T17:20:00Z',
      'delivered_at': '2026-12-02T17:35:00Z',
      'ready_at': '2026-12-02T17:16:00Z',
    });
    expect(delivered.awaitingReturn, isTrue);
    expect(delivered.done, isFalse);
    final clock = courseClock(delivered, now)!;
    expect(clock.text, startsWith('Na kursie 20 min · dostarczone o '));
    expect(clock.done, isTrue);

    final returned = _order('delivered', extra: {
      'delivered_at': '2026-12-02T17:35:00Z',
      'courier_returned_at': '2026-12-02T17:39:00Z',
    });
    expect(returned.awaitingReturn, isFalse);
    expect(returned.done, isTrue);

    // Odbiór osobisty kończy się wydaniem, bez powrotu kierowcy.
    final pickup = TakeawayOrder.fromJson({
      'id': 'p1', 'kind': 'pickup', 'number': 8, 'fulfillment': 'delivered', 'opened_at': '2026-12-02T17:00:00Z',
      'customer_name': 'Ola', 'customer_phone': '600100200', 'order_items': [],
    });
    expect(pickup.awaitingReturn, isFalse);
    expect(pickup.done, isTrue);

    final onTheWay = _order('on_the_way', extra: {'picked_up_at': '2026-12-02T17:28:00Z'});
    expect(courseClock(onTheWay, now)!.text, 'Na kursie 12 min');
    expect(courseClock(_order('ready'), now), isNull);
  });

  test('„Edytuj” przez 5 minut od „Gotowe”, potem kurs w edycji na żółto w „W przygotowaniu”', () {
    final ready = _order('ready', extra: {'ready_at': '2026-12-02T17:37:00Z'});
    expect(ready.editableUntil(now)!.toUtc(), DateTime.utc(2026, 12, 2, 17, 42));
    final onTheWay = _order('on_the_way', extra: {'ready_at': '2026-12-02T17:36:00Z'});
    expect(onTheWay.editableUntil(now), isNotNull);
    final late = _order('ready', extra: {'ready_at': '2026-12-02T17:34:59Z'});
    expect(late.editableUntil(now), isNull);
    expect(_order('accepted', extra: {'ready_at': '2026-12-02T17:39:00Z'}).editableUntil(now), isNull);

    final editing = _order('accepted', extra: {'editing_since': '2026-12-02T17:39:00Z'});
    expect(editing.editing, isTrue);
    expect(editing.canEditInPreparation, isFalse);
    // W „W przygotowaniu” bez edycji: „Edytuj” odblokowuje zmianę kierowcy (0104).
    expect(_order('accepted').canEditInPreparation, isTrue);
    expect(_order('ready', extra: {'ready_at': '2026-12-02T17:39:00Z'}).canEditInPreparation, isFalse);
    // Kuchnia zbiła wszystko, więc wraca do „W przygotowaniu”, nie do „Nowe”.
    expect(editing.inPreparingColumn, isTrue);
    expect(editing.inNewColumn, isFalse);
  });

  test('lista dostawców: wszyscy dostawcy dnia, wybrać można tylko na zmianie i z autem (0103)', () {
    final onShift = Courier.fromJson({'member_id': 'm1', 'name': 'Wiktor', 'busy': true, 'has_vehicle': true, 'on_shift': true});
    final offShift = Courier.fromJson({'member_id': 'm2', 'name': 'Tomasz', 'busy': false, 'has_vehicle': false, 'on_shift': false});
    final noCar = Courier.fromJson({'member_id': 'm3', 'name': 'Ola', 'busy': false, 'has_vehicle': false, 'on_shift': true});
    expect(onShift.choiceLabel, 'Wiktor · w kursie');
    expect(onShift.selectable, isTrue);
    expect(offShift.choiceLabel, 'Tomasz · nie na zmianie');
    expect(offShift.selectable, isFalse);
    expect(noCar.choiceLabel, 'Ola · bez auta');
    expect(noCar.selectable, isFalse);
    // Starsza baza bez on_shift: na zmianie.
    expect(Courier.fromJson({'member_id': 'm4', 'name': 'X', 'busy': false}).onShift, isTrue);
  });

  test('wyszukiwanie klienta: komentarze dla pracowników bez pustych', () {
    final lookup = CustomerLookup.fromJson({
      'orders': 1,
      'staff_notes': ['Stały klient', '', '  Płaci kartą  '],
    });
    expect(lookup.staffNotes, ['Stały klient', 'Płaci kartą']);
    expect(CustomerLookup.fromJson({'orders': 0}).staffNotes, isEmpty);
  });

  testWidgets('formularz: komentarze dla pracowników pokazują się same po wpisaniu telefonu', (tester) async {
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
    await tester.pumpWidget(
      ProviderScope(
        overrides: [repositoryProvider.overrideWithValue(_Repo())],
        child: MaterialApp(
          theme: PanelTheme.build(PanelPalette.dark),
          home: Scaffold(
            body: SingleChildScrollView(
              child: TakeawayForm(
                restaurantId: 'r1',
                kind: OrderKind.pickup,
                initial: const TakeawayCustomer(),
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.textContaining('Komentarze dla pracowników'), findsNothing);
    await tester.enterText(
      find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == 'Telefon *'),
      '+48 600 100 200',
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('Komentarze dla pracowników z wcześniejszych zamówień (2)'), findsOneWidget);
    expect(find.text('• Zawsze reszta drobnymi'), findsOneWidget);
    expect(find.text('• Domofon nie działa'), findsOneWidget);
  });
}
