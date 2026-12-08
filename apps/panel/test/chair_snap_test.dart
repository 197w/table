import 'package:flutter_test/flutter_test.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/features/floor/floor_canvas.dart';

DiningTable _table({TableShape shape = TableShape.rect, int w = 120, int h = 80, int seats = 4}) => DiningTable(
  id: 't',
  label: 'S1',
  seats: seats,
  widthCm: w,
  heightCm: h,
  zone: 'sala',
  priority: 0,
  active: true,
  xCm: 0,
  yCm: 0,
  rotation: 0,
  shape: shape,
);

void main() {
  // Stolik 120 × 80 z czterema krzesłami: (-20, -65), (20, -65), (-20, 65), (20, 65).
  test('krzesło blisko środka boku staje na osi stolika, linia idzie przez cały blat', () {
    final t = _table();
    final snap = snapChair(t, 0, const Offset(-4, -75), tolerance: 8);
    expect((snap.chair.x, snap.chair.y), (0.0, -75.0));
    expect(snap.alignX, 0);
    expect(snap.alignY, isNull);
    final guides = chairGuides(t, 0, snap);
    expect(guides, hasLength(1));
    final (a, b) = guides.single;
    expect((a.dx, b.dx), (0.0, 0.0));
    // Od krzesła nad blatem do dolnej krawędzi blatu, z zapasem na krzesło.
    expect(a.dy, lessThan(-75 - 19));
    expect(b.dy, greaterThan(40));
  });

  test('krzesło wyrównuje się do krzesła po drugiej stronie stolika', () {
    final t = _table();
    final snap = snapChair(t, 1, const Offset(-16, -75), tolerance: 6);
    // Najbliżej jest krzesło (-20, 65) po drugiej stronie, a nie oś stolika.
    expect(snap.chair.x, -20);
    expect(snap.alignX, -20);
    final (a, b) = chairGuides(t, 1, snap).single;
    expect(a.dy, lessThan(-75));
    expect(b.dy, greaterThan(65));
  });

  test('krzesło staje w tej samej odległości od blatu co sąsiednie krzesło', () {
    final t = _table();
    final snap = snapChair(t, 0, const Offset(-35, -69), tolerance: 6);
    expect((snap.chair.x, snap.chair.y), (-35.0, -65.0));
    expect(snap.alignY, -65);
    final (a, b) = chairGuides(t, 0, snap).single;
    // Od przestawianego krzesła do krzesła (20, -65) obok.
    expect(a.dx, lessThan(-35));
    expect(b.dx, greaterThan(20));
    expect((a.dy, b.dy), (-65.0, -65.0));
  });

  test('krzesło przy boku wyrównuje się w poziomie z osią stolika', () {
    final t = _table();
    final snap = snapChair(t, 0, const Offset(85, 5), tolerance: 6);
    expect((snap.chair.x, snap.chair.y), (85.0, 0.0));
    expect(snap.alignY, 0);
  });

  test('daleko od osi i krzeseł krzesło stoi tam, gdzie je postawiono', () {
    final t = _table();
    final snap = snapChair(t, 0, const Offset(-45, -78), tolerance: 6);
    expect((snap.chair.x, snap.chair.y), (-45.0, -78.0));
    expect((snap.alignX, snap.alignY), (null, null));
    expect(chairGuides(t, 0, snap), isEmpty);
  });

  test('na okrągłym stoliku krzesło zostaje w tej samej odległości od środka', () {
    final t = _table(shape: TableShape.round, w: 100, h: 100);
    final snap = snapChair(t, 0, const Offset(4, -74), tolerance: 6);
    expect(snap.chair.x, closeTo(0, 1e-9));
    expect(snap.alignX, closeTo(0, 1e-9));
    expect(Offset(snap.chair.x, snap.chair.y).distance, closeTo(const Offset(4, -74).distance, 1e-9));
  });
}
