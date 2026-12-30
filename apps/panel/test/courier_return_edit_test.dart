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
// 5 minut (wraca do „Oczekujące” na żółto), komentarze dla pracowników po numerze telefonu.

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

  test('„Edytuj” przez 5 minut od „Gotowe”, potem kurs w edycji na żółto w „Oczekujące”', () {
    final ready = _order('ready', extra: {'ready_at': '2026-12-02T17:37:00Z'});
    expect(ready.editableUntil(now)!.toUtc(), DateTime.utc(2026, 12, 2, 17, 42));
    final onTheWay = _order('on_the_way', extra: {'ready_at': '2026-12-02T17:36:00Z'});
    expect(onTheWay.editableUntil(now), isNotNull);
    final late = _order('ready', extra: {'ready_at': '2026-12-02T17:34:59Z'});
    expect(late.editableUntil(now), isNull);
    expect(_order('accepted', extra: {'ready_at': '2026-12-02T17:39:00Z'}).editableUntil(now), isNull);

    final editing = _order('accepted', extra: {'editing_since': '2026-12-02T17:39:00Z'});
    expect(editing.editing, isTrue);
    // Kierowcę wybiera się w „Oczekujące” od razu, bez „Edytuj” (30.12.2026); w „Gotowe i w drodze” dopiero, gdy
    // kurs został bez kierowcy.
    expect(editing.canChooseCourier, isTrue);
    expect(_order('accepted').canChooseCourier, isTrue);
    expect(_order('ready', extra: {'courier_member': 'm1'}).canChooseCourier, isFalse);
    expect(_order('ready').canChooseCourier, isTrue);
    expect(_order('on_the_way', extra: {'courier_member': 'm1'}).canChooseCourier, isFalse);
    // Kuchnia zbiła wszystko, więc wraca do „Oczekujące”, nie do „Nowe”.
    expect(editing.inPreparingColumn, isTrue);
    expect(editing.inNewColumn, isFalse);
  });

  test('niedostarczone: czeka na powrót kierowcy z powodem anulacji, potem zakończone (0129)', () {
    Map<String, dynamic> cancelled({String? courier = 'm1', String? returned}) => {
      'courier_member': courier,
      'courier_returned_at': returned,
      'picked_up_at': '2026-12-02T17:20:00Z',
      'reject_reason': 'Nie dostarczono: klient nie otworzył drzwi',
      'delivery_problems': [
        {'id': 'p1', 'reason': 'delay', 'created_at': '2026-12-02T17:25:00Z', 'resolved_at': '2026-12-02T17:26:00Z'},
        {
          'id': 'p2',
          'reason': 'no_open',
          'note': 'Dzwoniłem trzy razy',
          'created_at': '2026-12-02T17:35:00Z',
          'resolved_at': '2026-12-02T17:35:00Z',
          'member': {'name': 'Wiktor'},
        },
      ],
    };
    final o = _order('cancelled', extra: cancelled());
    expect(o.undelivered, isTrue);
    expect(o.awaitingReturn, isTrue);
    expect(o.done, isFalse);
    expect(o.problem!.text, 'Klient nie otworzył drzwi · Dzwoniłem trzy razy');
    expect(courseClock(o, now)!.text, 'Na kursie 20 min');

    final back = _order('cancelled', extra: cancelled(returned: '2026-12-02T17:39:00Z'));
    expect(back.awaitingReturn, isFalse);
    expect(back.done, isTrue);

    // Anulowane w panelu albo przez gościa nie ma kierowcy: od razu zakończone.
    final byPanel = _order('cancelled', extra: cancelled(courier: null));
    expect(byPanel.undelivered, isFalse);
    expect(byPanel.done, isTrue);
  });

  test('kierowcy do wyboru: na zmianie i z autem, także „Bez zdjęć” (0129)', () {
    final onShift = Courier.fromJson({'member_id': 'm1', 'name': 'Wiktor', 'busy': true, 'has_vehicle': true, 'on_shift': true});
    final offShift = Courier.fromJson({'member_id': 'm2', 'name': 'Tomasz', 'busy': false, 'has_vehicle': false, 'on_shift': false});
    final noCar = Courier.fromJson({'member_id': 'm3', 'name': 'Ola', 'busy': false, 'has_vehicle': false, 'on_shift': true});
    expect(onShift.choiceLabel, 'Wiktor · w kursie');
    expect(onShift.selectable, isTrue);
    expect(offShift.selectable, isFalse);
    expect(noCar.selectable, isFalse);
    final noPhotos = Courier.fromJson({
      'member_id': 'm5', 'name': 'Ewa', 'busy': false, 'has_vehicle': true, 'on_shift': true, 'photos': false,
    });
    expect(noPhotos.choiceLabel, 'Ewa · Bez zdjęć');
    expect(noPhotos.selectable, isTrue);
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
