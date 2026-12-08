import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/features/floor/plan_geometry.dart';

FloorElement _element({int x = 500, int y = 300, int w = 200, int h = 60, int rotation = 0}) => FloorElement(
  id: null,
  draftKey: 'e',
  zone: 'sala',
  xCm: x,
  yCm: y,
  widthCm: w,
  heightCm: h,
  rotation: rotation,
  shape: TableShape.rect,
);

FloorWall _wall(String key, Offset a, Offset b, {int thickness = 12}) => FloorWall(
  id: null,
  draftKey: key,
  zone: 'sala',
  x1Cm: a.dx.round(),
  y1Cm: a.dy.round(),
  x2Cm: b.dx.round(),
  y2Cm: b.dy.round(),
  thicknessCm: thickness,
);

/// Czy punkt leży w wielokącie (liczenie przecięć).
bool _inside(List<Offset> polygon, Offset p) {
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final a = polygon[i];
    final b = polygon[j];
    if ((a.dy > p.dy) != (b.dy > p.dy) && p.dx < (b.dx - a.dx) * (p.dy - a.dy) / (b.dy - a.dy) + a.dx) {
      inside = !inside;
    }
  }
  return inside;
}

void main() {
  test('dopasowanie mieści cały obszar planu na środku widoku', () {
    final view = PlanView.fit(const Rect.fromLTWH(0, 0, 1000, 600), const Rect.fromLTWH(0, 0, 500, 500));
    expect(view.scale, 0.5);
    expect(view.toScreen(const Offset(500, 300)), const Offset(250, 250));
    // Obszar poza początkiem planu (plan nie ma już ramki strefy).
    final shifted = PlanView.fit(const Rect.fromLTWH(-400, -200, 800, 400), const Rect.fromLTWH(0, 0, 800, 400));
    expect(shifted.toScreen(Offset.zero), const Offset(400, 200));
  });

  test('przybliżenie zostawia punkt pod kursorem w miejscu', () {
    const view = PlanView(0.5, Offset(10, 20));
    const focal = Offset(200, 150);
    final before = view.toCm(focal);
    final zoomed = view.zoomAt(focal, 2, min: 0.1, max: 4);
    expect(zoomed.scale, 1);
    expect(zoomed.toCm(focal).dx, closeTo(before.dx, 1e-9));
    expect(zoomed.toCm(focal).dy, closeTo(before.dy, 1e-9));
  });

  test('przybliżenie ma granice', () {
    const view = PlanView(1, Offset.zero);
    expect(view.zoomAt(Offset.zero, 100, min: 0.2, max: 4).scale, 4);
    expect(view.zoomAt(Offset.zero, 0.001, min: 0.2, max: 4).scale, 0.2);
  });

  test('obrócony element trafia się po obrocie, a nie po prostokącie bez obrotu', () {
    final box = PlanBox.of(_element(rotation: 90));
    expect(box.contains(const Offset(500, 390)), isTrue);
    expect(box.contains(const Offset(590, 300)), isFalse);
    expect(box.bounds.width, closeTo(60, 1e-9));
    expect(box.bounds.height, closeTo(200, 1e-9));
  });

  test('krawędź przyciąga się do krawędzi innego obiektu', () {
    final s = snapToGuides(
      const Rect.fromLTWH(103, 400, 100, 50),
      [const Rect.fromLTWH(100, 100, 120, 80)],
      5,
    );
    expect(s.dx, -3);
    expect(s.guideX, 100);
  });

  test('bez niczego w pobliżu nic nie przyciąga', () {
    final s = snapToGuides(
      const Rect.fromLTWH(333, 222, 10, 10),
      const [],
      5,
    );
    expect(s.dx, isNull);
    expect(s.dy, isNull);
  });

  test('prawy uchwyt wydłuża blat, a lewa krawędź zostaje w miejscu', () {
    final start = PlanBox.of(_element(x: 500, y: 300, w: 200, h: 60));
    final r = resizeBox(start, const Offset(1, 0), const Offset(702, 330), min: 5, max: 5000, step: 5);
    expect(r.size.width, 300);
    expect(r.size.height, 60);
    expect(r.center.dx, 550);
    expect(r.center.dy, 300);
  });

  test('uchwyt obróconego blatu działa w jego osiach', () {
    final start = PlanBox.of(_element(x: 500, y: 300, w: 200, h: 60, rotation: 90));
    final r = resizeBox(start, const Offset(1, 0), const Offset(500, 450), min: 5, max: 5000, step: 5);
    expect(r.size.width, 250);
    expect(r.center.dx, closeTo(500, 1e-9));
    expect(r.center.dy, closeTo(325, 1e-9));
  });

  test('obrót co 15 stopni, zero to kierunek w górę', () {
    expect(rotationTowards(Offset.zero, const Offset(0, -10)), 0);
    expect(rotationTowards(Offset.zero, const Offset(10, 0)), 90);
    expect(rotationTowards(Offset.zero, const Offset(10, -9)), 45);
    expect(rotationTowards(Offset.zero, const Offset(-10, 0)), 270);
  });

  test('narożnik L: krawędzie ścian schodzą się pod kątem, bez szczeliny i zakładki', () {
    final walls = [
      _wall('a', const Offset(0, 0), const Offset(300, 0)),
      _wall('b', const Offset(0, 0), const Offset(0, 200)),
    ];
    final o = wallOutlines(walls);
    expect(o.hubs, isEmpty);
    // Zewnętrzny narożnik (−6, −6) i wewnętrzny (6, 6) należą do obu ścian.
    for (final key in ['a', 'b']) {
      final polygon = o.walls[key]!;
      expect(polygon.any((p) => (p - const Offset(-6, -6)).distance < 1e-6), isTrue, reason: key);
      expect(polygon.any((p) => (p - const Offset(6, 6)).distance < 1e-6), isTrue, reason: key);
    }
    // Róg za punktem połączenia jest zamalowany (dawniej zostawała tam szczelina).
    expect(_inside(o.walls['a']!, const Offset(-4, -3)) || _inside(o.walls['b']!, const Offset(-4, -3)), isTrue);
  });

  test('ściany pod kątem 30° też się domykają, a wolny koniec jest ucięty prosto', () {
    final walls = [
      _wall('a', const Offset(0, 0), const Offset(400, 0)),
      _wall('b', const Offset(0, 0), const Offset(346, 200)),
    ];
    final o = wallOutlines(walls);
    final a = o.walls['a']!;
    final b = o.walls['b']!;
    // Wspólne punkty obu wielokątów: wewnętrzny i zewnętrzny narożnik.
    final shared = [
      for (final p in a)
        if (b.any((q) => (q - p).distance < 1e-6)) p,
    ];
    expect(shared, hasLength(2));
    // Wolny koniec pierwszej ściany: prosto, ±6 cm od osi na x = 400.
    expect(a.where((p) => (p.dx - 400).abs() < 1e-6).map((p) => p.dy.abs()), everyElement(closeTo(6, 1e-6)));
  });

  test('trzy ściany w jednym punkcie mają środek połączenia', () {
    final walls = [
      _wall('l', const Offset(0, 0), const Offset(-300, 0)),
      _wall('r', const Offset(0, 0), const Offset(300, 0)),
      _wall('d', const Offset(0, 0), const Offset(0, 300)),
    ];
    final o = wallOutlines(walls);
    expect(o.hubs, hasLength(1));
    // Środek połączenia albo któraś ściana zakrywa sam punkt.
    final covered = [...o.walls.values, ...o.hubs].any((polygon) => _inside(polygon, const Offset(0, 1)));
    expect(covered, isTrue);
  });

  test('punkty połączeń zbierają końce ścian w tym samym miejscu', () {
    final joints = wallJoints([
      _wall('a', const Offset(0, 0), const Offset(300, 0)),
      _wall('b', const Offset(300, 0), const Offset(300, 200)),
    ]);
    expect(joints[const Offset(300, 0)], [(key: 'a', end: 1), (key: 'b', end: 0)]);
    expect(joints[const Offset(0, 0)], hasLength(1));
  });

  test('przesunięta ściana pokoju rozciąga ściany do niej przyłączone', () {
    final room = [
      _wall('top', const Offset(0, 0), const Offset(400, 0)),
      _wall('right', const Offset(400, 0), const Offset(400, 300)),
      _wall('bottom', const Offset(400, 300), const Offset(0, 300)),
      _wall('left', const Offset(0, 300), const Offset(0, 0)),
    ];
    final moved = moveWalls(room, {'right'}, const Offset(100, 0));
    final byKey = {for (final w in moved) w.key: w};
    expect((byKey['right']!.a, byKey['right']!.b), (const Offset(500, 0), const Offset(500, 300)));
    expect(byKey['top']!.b, const Offset(500, 0));
    expect(byKey['bottom']!.a, const Offset(500, 300));
    expect(byKey['left'], room[3]);
  });

  test('porządek ścian usuwa zerowe odcinki i powtórzenia', () {
    final walls = tidyWalls([
      _wall('a', const Offset(0, 0), const Offset(300, 0)),
      _wall('b', const Offset(300, 0), const Offset(0, 0)),
      _wall('c', const Offset(50, 50), const Offset(50, 50)),
    ]);
    expect(walls.map((w) => w.key), ['a']);
  });

  test('rzut punktu na ścianę', () {
    final p = projectOnSegment(const Offset(0, 0), const Offset(400, 0), const Offset(150, 7));
    expect(p.point, const Offset(150, 0));
    expect(p.t, closeTo(0.375, 1e-9));
    expect(p.distance, closeTo(7, 1e-9));
  });

  test('wpisana długość: liczba to centymetry, z przecinkiem metry', () {
    expect(parseLengthCm('350'), 350);
    expect(parseLengthCm('3,5'), 350);
    expect(parseLengthCm('3.25'), 325);
    expect(parseLengthCm('4 m'), 400);
    expect(parseLengthCm('120cm'), 120);
    expect(parseLengthCm(''), isNull);
    expect(parseLengthCm('abc'), isNull);
  });

  test('kąt ściany przyciąga się co 15 stopni', () {
    final p = snapAngle(Offset.zero, const Offset(100, 4));
    expect(p.dy, closeTo(0, 1e-9));
    expect(p.dx, 100);
  });

  test('podpis długości w metrach', () {
    expect(metersLabel(1000), '10 m');
    expect(metersLabel(340), '3,4 m');
    expect(metersLabel(345), '3,45 m');
    expect(metersLabel(50), '0,5 m');
  });
}
