import 'package:flutter_test/flutter_test.dart';
import 'package:table_core/table_core.dart' show ChangeKind;
import 'package:table_staff/data.dart';
import 'package:table_staff/orders_data.dart';
import 'package:table_staff/schedule_screen.dart';
import 'package:table_staff/ui.dart';

void main() {
  test('numer telefonu w postaci +48XXXXXXXXX', () {
    expect(normalizePolishPhone('600 700 800'), '+48600700800');
    expect(normalizePolishPhone('48600700800'), '+48600700800');
    expect(normalizePolishPhone('60070080'), isNull);
  });

  test('zmiana bez końca trwa do teraz', () {
    final shift = Shift(
      id: 'a',
      restaurantName: 'REVE',
      startedAt: DateTime.now().subtract(const Duration(hours: 2)),
    );
    expect(shift.duration.inMinutes, inInclusiveRange(119, 121));
  });

  test('zgłoszenie godzin przyjęte ze zmianą', () {
    final shift = PlannedShift.fromJson({
      'id': 's1',
      'member_id': 'm1',
      'restaurant_name': 'REVE',
      'day': '2026-10-01',
      'starts': '13:00:00',
      'ends': '20:00:00',
      'requested_starts': '12:00:00',
      'requested_ends': '20:00:00',
      'status': 'accepted',
    });
    expect(shift.accepted, isTrue);
    expect(shift.changed, isTrue);
    expect((shift.starts, shift.ends), ('13:00', '20:00'));
  });

  test('zgłoszenie czeka na przełożonego', () {
    final shift = PlannedShift.fromJson({
      'id': 's2',
      'member_id': 'm1',
      'restaurant_name': 'REVE',
      'day': '2026-10-02',
      'starts': '10:00:00',
      'ends': '18:00:00',
      'requested_starts': '10:00:00',
      'requested_ends': '18:00:00',
      'status': 'pending',
    });
    expect(shift.pending, isTrue);
    expect(shift.changed, isFalse);
  });

  test('wolne od przełożonego', () {
    final shift = PlannedShift.fromJson({
      'id': 's3',
      'member_id': 'm1',
      'restaurant_name': 'REVE',
      'day': '2026-10-03',
      'starts': null,
      'ends': null,
      'status': 'off',
    });
    expect(shift.off, isTrue);
    expect(shift.pending, isFalse);
    expect(shift.starts, isEmpty);
  });

  test('okres grafiku lokalu z danych pracownika', () {
    Job job(Object? period) => Job.fromJson({
      'member_id': 'm',
      'restaurant_id': 'r',
      'restaurant_name': 'REVE',
      'member_name': 'Ola',
      'week_seconds': 0,
      'schedule_period': period,
    });
    expect(job('month').schedulePeriod, 'month');
    expect(job(null).schedulePeriod, 'week');
  });

  test('okresy grafiku idą jeden po drugim', () {
    for (final kind in ['week', 'two_weeks', 'month']) {
      final now = periodFor(kind, 0);
      final next = periodFor(kind, 1);
      final today = DateTime.now();
      expect(now.from.isAfter(DateTime(today.year, today.month, today.day)), isFalse, reason: kind);
      expect(now.to.isBefore(DateTime(today.year, today.month, today.day)), isFalse, reason: kind);
      expect(next.from, DateTime(now.to.year, now.to.month, now.to.day + 1), reason: kind);
      if (kind == 'month') {
        expect(now.from.day, 1);
        expect(DateTime(now.to.year, now.to.month, now.to.day + 1).day, 1);
      } else {
        expect(now.from.weekday, DateTime.monday, reason: kind);
        expect(now.to.difference(now.from).inDays, kind == 'week' ? 6 : 13, reason: kind);
      }
    }
    // Pary tygodni są wspólne dla całego lokalu: liczone od poniedziałku 5 stycznia 2026.
    final from = periodFor('two_weeks', 0).from;
    expect(DateTime.utc(from.year, from.month, from.day).difference(DateTime.utc(2026, 1, 5)).inDays % 14, 0);
  });

  test('Kalendarz: okres lokalu dla dowolnego dnia, także przy zmianie czasu', () {
    final today = DateTime.now();
    for (final kind in ['week', 'two_weeks', 'month']) {
      expect(periodOf(kind, today), periodFor(kind, 0), reason: kind);
      // Każdy dzień od października do grudnia leży w swoim okresie (25.10.2026 zmiana czasu na zimowy).
      for (var d = DateTime(2026, 10, 1); d.isBefore(DateTime(2027, 1, 1)); d = DateTime(d.year, d.month, d.day + 1)) {
        final p = periodOf(kind, d);
        expect(p.from.isAfter(d) || p.to.isBefore(d), isFalse, reason: '$kind $d');
        expect(p.from.hour, 0, reason: '$kind $d');
      }
    }
    expect(periodOf('week', DateTime(2026, 11, 8)), (from: DateTime(2026, 11, 2), to: DateTime(2026, 11, 8)));
    expect(periodOf('two_weeks', DateTime(2026, 10, 26)).from.weekday, DateTime.monday);
  });

  test('menu kelnera: „od” tylko przy różnych cenach wariantów', () {
    WMenuItem item(List<Map<String, Object>> variants) =>
        WMenuItem.fromJson({'id': 'm1', 'name': 'Tonic', 'price_grosze': 1500, 'variants': variants});
    final tonic = item([{'name': '200 ml', 'price_grosze': 1500}]);
    expect(tonic.priceVaries, isFalse);
    expect(tonic.fromPrice, 1500);
    final pizza = item([{'name': 'Duża', 'price_grosze': 3900}, {'name': 'Mała', 'price_grosze': 2500}]);
    expect(pizza.priceVaries, isTrue);
    expect(pizza.fromPrice, 2500);
  });

  test('rachunek kelnera: rabat od części i równy podział', () {
    final due = WDue.fromJson({'total': 11000, 'discount': 1100, 'due': 9900, 'discount_percent': 10});
    expect(due.forPart(4200), (420, 3780));
    expect(splitEqually(6120, 2), [3060, 3060]);
    expect(const WPart(WPayment.cash, 3060, tip: 100).toJson(), {'method': 'cash', 'amount': 3060, 'tip': 100});
  });

  test('zadatek z rezerwacji w kwocie do zapłaty', () {
    final due = WDue.fromJson({'total': 25200, 'discount': 0, 'deposit': 20000, 'due': 5200});
    expect(due.deposit, 20000);
    expect(due.due, 5200);
  });

  test('kod rabatowy przy rachunku i podpowiedzi kodów', () {
    final due = WDue.fromJson({
      'total': 4400,
      'discount': 500,
      'due': 3900,
      'discount_label': 'TESTPIEC (−5,00 zł)',
      'discount_code': 'TESTPIEC',
      'reservation_code': null,
    });
    expect(due.code, 'TESTPIEC');
    expect(due.reservationCode, isNull);
    expect(due.forPart(2200), (0, 2200));
    final hint = WDiscountHint.fromJson({'code': 'LATO10', 'kind': 'percent', 'value': 10, 'note': ' '});
    expect(hint.valueText, '−10%');
    expect(hint.note, isNull);
    expect(WDiscountHint.fromJson({'code': 'PIEC', 'kind': 'amount', 'value': 500}).valueText, '−5,00 zł');
  });

  test('menu kelnera ze składnikami i zmiany w pozycji', () {
    final item = WMenuItem.fromJson({
      'id': 'm1',
      'name': 'Pizza',
      'price_grosze': 3600,
      'variants': [],
      'addons': [],
      'menu_item_ingredients': [
        {'item_id': 'inv1', 'inventory_items': {'name': 'Cebula'}},
        {'item_id': 'inv2', 'inventory_items': null},
      ],
    });
    expect(item.ingredients.single.name, 'Cebula');
    // Od 02.12.2026: podwójnie i potrójnie zamiast bez i więcej.
    const change = WChange('Cebula', kind: ChangeKind.doubled, itemId: 'inv1');
    expect(change.toJson(), {'name': 'Cebula', 'kind': 'double', 'item_id': 'inv1'});
    final line = WLine.fromJson({
      'id': 'l1',
      'name': 'Pizza',
      'unit_price_grosze': 3600,
      'quantity': 1,
      'status': 'new',
      'created_at': '2026-10-08T10:00:00Z',
      'changes': [
        change.toJson(),
        {'name': 'Bekon', 'kind': 'triple'},
        // Dawne zamówienie: „bez” zostaje czytelne.
        {'name': 'Ser', 'kind': 'without'},
        {'name': 'Coś', 'kind': 'nieznane'},
      ],
    });
    expect(line.details, 'podwójnie: cebula, potrójnie: bekon, bez: ser');
  });

  test('propozycja przełożonego i niedostępny dzień ze stanowiskiem', () {
    final proposal = PlannedShift.fromJson({
      'id': 's1',
      'member_id': 'm1',
      'restaurant_name': 'REVE',
      'day': '2026-10-14',
      'starts': '12:00:00',
      'ends': '20:00:00',
      'status': 'proposed',
      'position_name': 'Barman',
    });
    expect(proposal.proposed, isTrue);
    expect(proposal.positionName, 'Barman');
    final no = PlannedShift.fromJson({
      'id': 's2',
      'member_id': 'm1',
      'restaurant_name': 'REVE',
      'day': '2026-10-15',
      'starts': null,
      'ends': null,
      'status': 'unavailable',
    });
    expect(no.unavailable, isTrue);
    expect(no.starts, '');
  });

  test('czas zmiany dla czytnika ekranu po polsku', () {
    expect(hoursText(const Duration(hours: 7, minutes: 45)), '7:45');
    expect(hoursSpoken(const Duration(hours: 7, minutes: 45)), '7 godzin 45 minut');
    expect(hoursSpoken(const Duration(hours: 1, minutes: 1)), '1 godzina 1 minuta');
    expect(hoursSpoken(const Duration(hours: 2, minutes: 22)), '2 godziny 22 minuty');
    expect(hoursSpoken(const Duration(hours: 12)), '12 godzin');
    expect(hoursSpoken(const Duration(minutes: 14)), '14 minut');
    expect(hoursSpoken(Duration.zero), '0 minut');
  });
}
