import 'package:table_car/table_car.dart';
import 'package:table_core/table_core.dart';

import 'deliveries_data.dart';
import 'ui.dart';

/// Ekran samochodu (Android Auto, CarPlay) z tablicy dostawcy: najbliższa dostawa i lista wszystkich, a bez kursu
/// kolejka albo powrót do lokalu. Krótkie teksty, bez dań: w czasie jazdy liczy się adres, godzina i pieniądze.
CarView carViewOf(DeliveryBoard board, String memberId) {
  if (board.courses.isNotEmpty) {
    final first = routeStops(board.courses);
    final rest = routeStops([for (final c in board.courses) if (!first.contains(c)) c]);
    return CarView(stops: [for (final c in [...first, ...rest]) _stop(c, board.courses)]);
  }
  final today = [if (board.todayCount > 0) _today(board)];
  if (!board.isCourier) {
    return const CarView(
      rows: [
        CarRow(
          glyph: CarGlyph.moped,
          title: 'Nie jesteś w kolejce dostawców',
          lines: ['Kursy dostają osoby na stanowisku Dostawca.'],
        ),
      ],
    );
  }
  if (board.returning) {
    final address = board.restaurantAddress.trim();
    return CarView(
      returnTo: address.isEmpty ? null : address,
      rows: [
        const CarRow(
          glyph: CarGlyph.restaurant,
          tone: CarTone.accent,
          title: 'Wracasz do lokalu',
          lines: ['Następny kurs dostaniesz, gdy obsługa zaznaczy, że jesteś na miejscu.'],
        ),
        ...today,
      ],
    );
  }
  final position = board.positionOf(memberId);
  final free = board.queue.where((q) => !q.busy).length;
  return CarView(
    rows: [
      CarRow(
        glyph: CarGlyph.moped,
        tone: CarTone.accent,
        title: switch (position) {
          null => 'Czekasz na kurs',
          1 => 'Jesteś pierwszy w kolejce',
          final n => 'Jesteś $n. w kolejce',
        },
        lines: [
          switch (position) {
            null => 'Jesteś na zmianie w ${board.restaurantName}.',
            1 => 'Następne zamówienie z dostawą jest Twoje.',
            _ => 'Wolnych dostawców na zmianie: $free.',
          },
        ],
      ),
      ...today,
    ],
  );
}

/// Bez trwającej zmiany.
const carViewOffShift = CarView(
  rows: [
    CarRow(
      glyph: CarGlyph.shift,
      tone: CarTone.accent,
      title: 'Zacznij zmianę w telefonie',
      lines: ['Otwórz Table for employees i zeskanuj kod w lokalu.'],
    ),
  ],
);

CarStop _stop(Course c, List<Course> all) {
  final (stageText, stageGlyph, stageTone) = switch (c.stage) {
    CourseStage.preparing => ('W przygotowaniu', CarGlyph.cooking, CarTone.pending),
    CourseStage.ready => ('Gotowe do odbioru', CarGlyph.pickup, CarTone.accent),
    CourseStage.onTheWay => ('W drodze', CarGlyph.moped, CarTone.info),
  };
  final number = ['#${c.number}', if (c.promisedAt case final at?) 'na ${hm(at)}'].join(' · ');
  final mates = [
    for (final m in all)
      if (c.courseId != null && m.courseId == c.courseId && m.id != c.id) '#${m.number}',
  ];
  final address = c.address.trim();
  final price = Fmt.price(c.totalGrosze);
  final payment = !c.collect
      ? 'Opłacone · $price'
      : c.cash
      ? 'Pobierz $price gotówką'
      : 'Pobierz $price kartą';
  final who = [?c.company, if (c.customerName != c.company && c.customerName.isNotEmpty) c.customerName].join(' · ');
  final phone = c.customerPhone.trim();
  return CarStop(
    id: c.id,
    address: address,
    phone: phone,
    summary: CarRow(
      glyph: stageGlyph,
      tone: stageTone,
      title: address.isEmpty ? number : address,
      status: '$number · $stageText',
      lines: [payment],
    ),
    rows: [
      CarRow(
        glyph: CarGlyph.address,
        tone: CarTone.accent,
        title: address.isEmpty ? 'Brak adresu' : address,
        lines: [?c.addressNote, if (c.note case final note? when note.trim().isNotEmpty) 'Uwagi: $note'],
      ),
      CarRow(
        glyph: stageGlyph,
        tone: stageTone,
        title: number,
        status: stageText,
        lines: [if (mates.isNotEmpty) 'Jeden kurs z ${mates.join(', ')}'],
      ),
      CarRow(
        glyph: !c.collect
            ? CarGlyph.paid
            : c.cash
            ? CarGlyph.cash
            : CarGlyph.card,
        tone: c.collect ? CarTone.pending : CarTone.accent,
        title: payment,
        status: [
          c.collect ? 'Nieopłacone' : 'Nic nie pobierasz',
          _count(c.items.fold(0, (sum, i) => sum + i.quantity), 'pozycja', 'pozycje', 'pozycji'),
        ].join(' · '),
      ),
      CarRow(
        glyph: CarGlyph.customer,
        title: who.isEmpty ? 'Klient' : who,
        lines: [if (phone.isNotEmpty) phone],
      ),
    ],
  );
}

CarRow _today(DeliveryBoard board) => CarRow(
  glyph: CarGlyph.paid,
  title: 'Dzisiaj ${_count(board.todayCount, 'kurs', 'kursy', 'kursów')}',
  lines: ['Gotówka do rozliczenia: ${Fmt.price(board.todayCashGrosze)}'],
);

/// „1 pozycja”, „3 pozycje”, „12 pozycji”.
String _count(int n, String one, String few, String many) {
  if (n == 1) return '1 $one';
  final teens = n % 100 >= 12 && n % 100 <= 14;
  return '$n ${n % 10 >= 2 && n % 10 <= 4 && !teens ? few : many}';
}
