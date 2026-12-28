import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:table_car/table_car.dart';
import 'package:table_staff/car_view.dart';
import 'package:table_staff/deliveries_data.dart';

/// Ekran samochodu (Android Auto, CarPlay) z tablicy dostawcy.
void main() {
  Map<String, Object?> course(int number, {String stage = 'on_the_way', Map<String, Object?> more = const {}}) => {
    'id': 'o$number',
    'number': number,
    'fulfillment': stage,
    'customer_name': 'Anna Nowak',
    'customer_phone': '600 100 200',
    'delivery_address': 'Lipowa $number, Białystok',
    'payment_choice': 'cash',
    'payment_status': 'unpaid',
    'total_grosze': 8600,
    'items': [
      {'name': 'Pizza', 'quantity': 2},
      {'name': 'Cola', 'quantity': 1},
    ],
    ...more,
  };

  DeliveryBoard board({
    List<Map<String, Object?>> courses = const [],
    List<String> queue = const [],
    bool courier = true,
    bool returning = false,
    String address = 'Rynek 1, Białystok',
    int today = 0,
  }) => DeliveryBoard.fromJson({
    'restaurant_name': 'REVE',
    'restaurant_address': address,
    'on_shift': true,
    'is_courier': courier,
    'returning': returning,
    'queue': [
      for (final id in queue) {'member_id': id, 'name': id, 'busy': false},
    ],
    'courses': courses,
    'today_count': today,
    'today_cash_grosze': 24000,
  });

  /// Zwykłe spacje zamiast twardych z formatu kwot.
  String plain(String text) => text.replaceAll('\u00a0', ' ').replaceAll('\u202f', ' ');

  test('dostawa: adres z uwagami, etap z godziną, płatność i klient', () {
    final view = carViewOf(
      board(
        courses: [
          course(
            12,
            more: {
              'address_note': 'Kod 1234, 2. piętro',
              'delivery_note': 'Proszę nie dzwonić domofonem',
              'promised_at': DateTime(2026, 12, 28, 19, 30).toUtc().toIso8601String(),
            },
          ),
        ],
      ),
      'ja',
    );
    final stop = view.stops.single;
    expect(stop.address, 'Lipowa 12, Białystok');
    expect(stop.phone, '600 100 200');
    final [address, stage, payment, customer] = stop.rows;
    expect(address.title, 'Lipowa 12, Białystok');
    expect(address.lines, ['Kod 1234, 2. piętro', 'Uwagi: Proszę nie dzwonić domofonem']);
    expect((stage.title, stage.status, stage.tone), ('#12 · na 19:30', 'W drodze', CarTone.info));
    expect(plain(payment.title), 'Pobierz 86,00 zł gotówką');
    expect((payment.status, payment.glyph, payment.tone), ('Nieopłacone · 3 pozycje', CarGlyph.cash, CarTone.pending));
    expect((customer.title, customer.lines.single), ('Anna Nowak', '600 100 200'));
    expect(stop.summary.status, '#12 · na 19:30 · W drodze');
  });

  test('opłacone i karta u dostawcy, firma przed nazwiskiem', () {
    CarStop stop(Map<String, Object?> more) => carViewOf(board(courses: [course(7, more: more)]), 'ja').stops.single;
    final paid = stop({'payment_choice': 'prepaid', 'customer_company': 'Biuro sp. z o.o.'});
    expect(plain(paid.rows[2].title), 'Opłacone · 86,00 zł');
    expect((paid.rows[2].status, paid.rows[2].tone), ('Nic nie pobierasz · 3 pozycje', CarTone.accent));
    expect(paid.rows[3].title, 'Biuro sp. z o.o. · Anna Nowak');
    final card = stop({'payment_choice': 'card_on_delivery'});
    expect(plain(card.rows[2].title), 'Pobierz 86,00 zł kartą');
    expect(card.rows[2].glyph, CarGlyph.card);
  });

  test('kilka dostaw: najpierw w drodze według godziny, potem reszta', () {
    String at(int hour) => DateTime(2026, 12, 28, hour).toUtc().toIso8601String();
    final view = carViewOf(
      board(
        courses: [
          course(1, stage: 'preparing', more: {'promised_at': at(18)}),
          course(2, more: {'promised_at': at(20), 'course_id': 'k'}),
          course(3, more: {'promised_at': at(19), 'course_id': 'k'}),
          course(4, stage: 'ready', more: {'promised_at': at(17)}),
        ],
      ),
      'ja',
    );
    expect([for (final s in view.stops) s.id], ['o3', 'o2', 'o4', 'o1']);
    expect(view.stops.first.rows[1].lines, ['Jeden kurs z #2']);
    expect(view.stops.last.rows[1].lines, isEmpty);
    expect([for (final s in view.stops) s.summary.tone], [
      CarTone.info,
      CarTone.info,
      CarTone.accent,
      CarTone.pending,
    ]);
  });

  test('bez kursu: kolejka, powrót do lokalu, poza kolejką', () {
    expect(carViewOf(board(queue: ['ja', 'a']), 'ja').rows.single.title, 'Jesteś pierwszy w kolejce');
    final third = carViewOf(board(queue: ['a', 'b', 'ja'], today: 6), 'ja');
    expect([for (final r in third.rows) r.title], ['Jesteś 3. w kolejce', 'Dzisiaj 6 kursów']);
    expect(third.rows.first.lines, ['Wolnych dostawców na zmianie: 3.']);
    expect(third.returnTo, isNull);

    final back = carViewOf(board(returning: true, today: 1), 'ja');
    expect([for (final r in back.rows) r.title], ['Wracasz do lokalu', 'Dzisiaj 1 kurs']);
    expect(back.returnTo, 'Rynek 1, Białystok');
    expect(carViewOf(board(returning: true, address: ' '), 'ja').returnTo, isNull);

    expect(carViewOf(board(courier: false), 'ja').rows.single.title, 'Nie jesteś w kolejce dostawców');
  });

  test('brak adresu i telefonu nie psuje ekranu', () {
    final stop = carViewOf(
      board(courses: [course(5, more: {'delivery_address': ' ', 'customer_phone': '', 'customer_name': ''})]),
      'ja',
    ).stops.single;
    expect((stop.address, stop.phone), ('', ''));
    expect([for (final r in stop.rows) r.title.isEmpty], everyElement(isFalse));
    expect(stop.summary.title, '#5');
    expect(stop.rows.last.lines, isEmpty);
  });

  testWidgets('do kodu natywnego idą same teksty i listy, bez pustych pól', (tester) async {
    MethodCall? sent;
    const channel = MethodChannel('pl.table.car');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      sent = call;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

    await TableCar.show(carViewOf(board(courses: [course(12)]), 'ja'));
    final args = sent!.arguments as Map;
    expect(sent!.method, 'show');
    expect(args.containsKey('returnTo'), isFalse);
    final stop = (args['stops'] as List).single as Map;
    expect(stop.keys, containsAll(['id', 'address', 'phone', 'rows', 'summary']));
    final rows = (stop['rows'] as List).cast<Map>();
    expect(rows, hasLength(4));
    expect([for (final r in rows) r['icon']], ['address', 'moped', 'cash', 'customer']);
    expect(rows.first.containsKey('status'), isFalse);

    await TableCar.show(carViewOffShift);
    expect(((sent!.arguments as Map)['rows'] as List).single['icon'], 'shift');
  });
}
