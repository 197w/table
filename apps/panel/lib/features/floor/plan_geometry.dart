import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';

/// Grubość nowej ściany narysowanej narzędziem „Ściana” albo „Pokój”, w centymetrach.
const wallThicknessCm = 12;

/// Plan nie ma ramki strefy (od 08.12.2026): obiekty i ściany stoją w ±200 m od początku (ograniczenie w bazie).
const planLimitCm = 20000;

/// Współrzędna planu w centymetrach, w granicach [planLimitCm].
int planCm(double v) => v.round().clamp(-planLimitCm, planLimitCm);

/// Punkt planu na pełnych centymetrach, w granicach [planLimitCm].
Offset planPoint(Offset p) => Offset(planCm(p.dx).toDouble(), planCm(p.dy).toDouble());

/// Obrót punktu wokół zera o kąt w stopniach (zgodnie z ruchem wskazówek zegara na ekranie).
Offset rotateOffset(Offset p, double degrees) {
  final a = degrees * math.pi / 180;
  return Offset(
    p.dx * math.cos(a) - p.dy * math.sin(a),
    p.dx * math.sin(a) + p.dy * math.cos(a),
  );
}

/// Widok planu jak w UniFi Design Center: skala (piksele na centymetr) i miejsce
/// lewego górnego rogu strefy na ekranie. Przybliżanie i przesuwanie zmienia tylko widok, nie układ.
@immutable
class PlanView {
  const PlanView(this.scale, this.origin);

  /// Cały obszar planu [bounds] (cm) w [area] (współrzędne widoku), na środku.
  factory PlanView.fit(Rect bounds, Rect area) {
    final w = math.max(bounds.width, 50);
    final h = math.max(bounds.height, 50);
    final scale = math.max(0.005, math.min(area.width / w, area.height / h));
    return PlanView(scale, area.center - bounds.center * scale);
  }

  final double scale;
  final Offset origin;

  Offset toScreen(Offset cm) => origin + cm * scale;
  Offset toCm(Offset px) => (px - origin) / scale;

  /// Przybliżenie o [factor] wokół punktu [focal] na ekranie: punkt pod kursorem zostaje w miejscu.
  PlanView zoomAt(Offset focal, double factor, {required double min, required double max}) {
    final s = (scale * factor).clamp(min, max);
    return PlanView(s, focal - toCm(focal) * s);
  }

  PlanView pannedBy(Offset delta) => PlanView(scale, origin + delta);

  @override
  bool operator ==(Object other) => other is PlanView && other.scale == scale && other.origin == origin;

  @override
  int get hashCode => Object.hash(scale, origin);
}

/// Blat stolika albo element stały jako prostokąt lub koło w centymetrach, z obrotem w stopniach.
@immutable
class PlanBox {
  const PlanBox(this.center, this.size, this.rotation, {this.round = false});

  factory PlanBox.of(Object item) => switch (item) {
    final DiningTable t => PlanBox(
      Offset(t.xCm.toDouble(), t.yCm.toDouble()),
      Size(t.widthCm.toDouble(), t.heightCm.toDouble()),
      t.rotation.toDouble(),
      round: t.shape == TableShape.round || t.isSeat,
    ),
    final FloorElement e => PlanBox(
      Offset(e.xCm.toDouble(), e.yCm.toDouble()),
      Size(e.widthCm.toDouble(), e.heightCm.toDouble()),
      e.rotation.toDouble(),
      round: e.shape == TableShape.round,
    ),
    _ => throw ArgumentError.value(item, 'item', 'Stolik albo element stały'),
  };

  final Offset center;
  final Size size;
  final double rotation;
  final bool round;

  /// Punkt planu w układzie kształtu: środek w zerze, przed obrotem.
  Offset toLocal(Offset p) => rotateOffset(p - center, -rotation);

  /// Punkt w układzie kształtu z powrotem na planie.
  Offset toPlan(Offset local) => center + rotateOffset(local, rotation);

  /// Prostokąt opisany na obróconym kształcie, w osiach planu.
  Rect get bounds {
    if (round) return Rect.fromCenter(center: center, width: size.width, height: size.height);
    final a = rotation * math.pi / 180;
    final w = (size.width * math.cos(a)).abs() + (size.height * math.sin(a)).abs();
    final h = (size.width * math.sin(a)).abs() + (size.height * math.cos(a)).abs();
    return Rect.fromCenter(center: center, width: w, height: h);
  }

  /// Czy punkt planu leży na kształcie, z zapasem [tolerance] cm wokół krawędzi.
  bool contains(Offset p, {double tolerance = 0}) {
    final l = toLocal(p);
    final hw = size.width / 2 + tolerance;
    final hh = size.height / 2 + tolerance;
    if (round) return (l.dx * l.dx) / (hw * hw) + (l.dy * l.dy) / (hh * hh) <= 1;
    return l.dx.abs() <= hw && l.dy.abs() <= hh;
  }
}

/// Zaokrąglenie do wielokrotności [step].
double snapTo(double v, double step) => (v / step).roundToDouble() * step;

/// Punkt na kratce co [step] cm.
Offset snapPoint(Offset p, double step) => Offset(snapTo(p.dx, step), snapTo(p.dy, step));

/// Kierunek od [from] do [to] przyciągnięty do wielokrotności [stepDegrees], długość co 5 cm.
Offset snapAngle(Offset from, Offset to, {double stepDegrees = 15}) {
  final v = to - from;
  final length = v.distance;
  if (length < 0.01) return to;
  final step = stepDegrees * math.pi / 180;
  final angle = snapTo(math.atan2(v.dy, v.dx), step);
  return from + Offset(math.cos(angle), math.sin(angle)) * snapTo(length, 5);
}

/// Linie prowadzące przy przesuwaniu: lewa krawędź, środek albo prawa krawędź przesuwanego obszaru
/// przyciąga się do krawędzi i środków innych obiektów, jeśli jest bliżej niż [tolerance].
/// Zwraca poprawkę przesunięcia na każdej osi i miejsce linii (null, gdy nic nie przyciąga).
({double? dx, double? dy, double? guideX, double? guideY}) snapToGuides(
  Rect moving,
  Iterable<Rect> others,
  double tolerance,
) {
  final targetsX = <double>[];
  final targetsY = <double>[];
  for (final r in others) {
    targetsX.addAll([r.left, r.center.dx, r.right]);
    targetsY.addAll([r.top, r.center.dy, r.bottom]);
  }

  (double, double)? best(List<double> mine, List<double> targets) {
    (double, double)? found;
    for (final m in mine) {
      for (final t in targets) {
        final d = t - m;
        if (d.abs() <= tolerance && (found == null || d.abs() < found.$1.abs())) found = (d, t);
      }
    }
    return found;
  }

  final x = best([moving.left, moving.center.dx, moving.right], targetsX);
  final y = best([moving.top, moving.center.dy, moving.bottom], targetsY);
  return (dx: x?.$1, dy: y?.$1, guideX: x?.$2, guideY: y?.$2);
}

/// Nowy środek i wymiary po przeciągnięciu uchwytu do punktu [p] planu. [handle] to strona uchwytu
/// na każdej osi (−1, 0 albo 1, w układzie kształtu); przeciwna krawędź zostaje w miejscu.
/// Koło zmienia oba wymiary naraz.
({Offset center, Size size}) resizeBox(
  PlanBox start,
  Offset handle,
  Offset p, {
  required double min,
  required double max,
  required double step,
}) {
  final local = start.toLocal(p);
  final w = start.size.width;
  final h = start.size.height;
  var nw = handle.dx == 0 ? w : snapTo(handle.dx * local.dx + w / 2, step).clamp(min, max);
  var nh = handle.dy == 0 ? h : snapTo(handle.dy * local.dy + h / 2, step).clamp(min, max);
  if (start.round) {
    final s = math.max(handle.dx == 0 ? 0.0 : nw, handle.dy == 0 ? 0.0 : nh);
    nw = s;
    nh = s;
  }
  final shift = Offset(
    handle.dx == 0 ? 0 : handle.dx * (nw - w) / 2,
    handle.dy == 0 ? 0 : handle.dy * (nh - h) / 2,
  );
  return (center: start.toPlan(shift), size: Size(nw, nh));
}

/// Obrót wskazywany kursorem: kąt od środka do punktu [p], gdzie 0° to kierunek „w górę”,
/// co [step] stopni, w zakresie 0–359.
int rotationTowards(Offset center, Offset p, {int step = 15}) {
  final degrees = math.atan2(p.dy - center.dy, p.dx - center.dx) * 180 / math.pi + 90;
  final snapped = (degrees / step).round() * step;
  return ((snapped % 360) + 360) % 360;
}

/// Koniec ściany: klucz ściany i numer końca (0 to początek, 1 to koniec).
typedef WallEnd = ({String key, int end});

/// Punkty połączeń: końce ścian w tym samym miejscu (współrzędne są w pełnych centymetrach,
/// więc połączone końce są dokładnie równe).
Map<Offset, List<WallEnd>> wallJoints(Iterable<FloorWall> walls) {
  final joints = <Offset, List<WallEnd>>{};
  for (final w in walls) {
    for (final i in const [0, 1]) {
      (joints[w.end(i)] ??= []).add((key: w.key, end: i));
    }
  }
  return joints;
}

/// Najbliższy punkt odcinka [a]–[b] dla punktu [p]: punkt, położenie na odcinku (0–1) i odległość.
({Offset point, double t, double distance}) projectOnSegment(Offset a, Offset b, Offset p) {
  final v = b - a;
  final len2 = v.dx * v.dx + v.dy * v.dy;
  final t = len2 < 1e-9 ? 0.0 : (((p - a).dx * v.dx + (p - a).dy * v.dy) / len2).clamp(0.0, 1.0);
  final point = a + v * t;
  return (point: point, t: t, distance: (p - point).distance);
}

/// Prostokąt opisany na ścianie razem z jej grubością.
Rect wallBounds(FloorWall w) =>
    Rect.fromPoints(w.a, w.b).inflate(w.thicknessCm / 2);

/// Ściany narysowane jak w UniFi Design Center: każda ściana to wielokąt, a w punkcie połączenia krawędzie
/// sąsiednich ścian schodzą się pod kątem (bez szczelin i zakładek). Wolny koniec jest ucięty prosto.
/// Przy trzech i więcej ścianach w punkcie dochodzi środek połączenia. Wszystko w cm; wielokąty mają
/// ten sam obieg, więc można je wypełnić jedną ścieżką.
({Map<String, List<Offset>> walls, List<List<Offset>> hubs}) wallOutlines(List<FloorWall> walls) {
  final byKey = {for (final w in walls) w.key: w};
  // Narożniki końca ściany: po stronie „plus” (obrót kierunku od punktu o +90°) i „minus”.
  final plus = <WallEnd, Offset>{};
  final minus = <WallEnd, Offset>{};
  final hubs = <List<Offset>>[];

  for (final entry in wallJoints(walls).entries) {
    final p = entry.key;
    final ends = [
      for (final e in entry.value)
        if (byKey[e.key]!.length > 0.01) e,
    ];
    if (ends.length < 2) continue;
    Offset dir(WallEnd e) {
      final w = byKey[e.key]!;
      final v = w.end(1 - e.end) - p;
      return v / v.distance;
    }

    final sorted = [...ends]..sort((x, y) {
      final ax = math.atan2(dir(x).dy, dir(x).dx);
      final ay = math.atan2(dir(y).dy, dir(y).dx);
      return ax.compareTo(ay);
    });
    var bevel = false;
    for (var i = 0; i < sorted.length; i++) {
      final k = sorted[i];
      final j = sorted[(i + 1) % sorted.length];
      final uk = dir(k);
      final uj = dir(j);
      final hk = byKey[k.key]!.thicknessCm / 2;
      final hj = byKey[j.key]!.thicknessCm / 2;
      final nk = Offset(-uk.dy, uk.dx);
      final mj = Offset(uj.dy, -uj.dx);
      final pk = p + nk * hk;
      final pj = p + mj * hj;
      final cross = uk.dx * uj.dy - uk.dy * uj.dx;
      Offset? corner;
      if (cross.abs() > 1e-6) {
        // Przecięcie prostej pk + s·uk z prostą pj + t·uj.
        final d = pj - pk;
        final s = (d.dx * uj.dy - d.dy * uj.dx) / cross;
        final c = pk + uk * s;
        // Bardzo ostry kąt dałby szpic daleko za punktem: wtedy ścięcie.
        if ((c - p).distance <= 4 * math.max(hk, hj)) corner = c;
      } else if ((uk + uj).distance < 1e-6) {
        // Ściany w jednej linii: wspólna krawędź prosto przez punkt.
        corner = (pk + pj) / 2;
      }
      if (corner == null) bevel = true;
      plus[k] = corner ?? pk;
      minus[j] = corner ?? pj;
    }
    if (sorted.length >= 3 || bevel) {
      hubs.add([
        for (final e in sorted) ...[minus[e]!, plus[e]!],
      ]);
    }
  }

  final outlines = <String, List<Offset>>{};
  for (final w in walls) {
    final len = w.length;
    if (len <= 0.01) continue;
    final d = (w.b - w.a) / len;
    final n = Offset(-d.dy, d.dx) * (w.thicknessCm / 2);
    final a = (key: w.key, end: 0);
    final b = (key: w.key, end: 1);
    // Na początku „plus” leży po stronie n, na końcu po stronie −n (kierunek od punktu jest odwrotny).
    outlines[w.key] = _clockwise([
      plus[a] ?? w.a + n,
      minus[b] ?? w.b + n,
      plus[b] ?? w.b - n,
      minus[a] ?? w.a - n,
    ]);
  }
  return (walls: outlines, hubs: [for (final h in hubs) _clockwise(h)]);
}

/// Wielokąt z dodatnim polem (jeden obieg dla wszystkich, żeby nakładające się kształty się nie znosiły).
List<Offset> _clockwise(List<Offset> points) {
  var area = 0.0;
  for (var i = 0; i < points.length; i++) {
    final a = points[i];
    final b = points[(i + 1) % points.length];
    area += a.dx * b.dy - b.dx * a.dy;
  }
  return area < 0 ? points.reversed.toList() : points;
}

/// Ściany po przesunięciu: ściany z [moved] o [delta] w całości, a końce innych ścian, które się z nimi
/// łączyły, idą za nimi (pokój się rozciąga, połączenia zostają).
List<FloorWall> moveWalls(List<FloorWall> walls, Set<String> moved, Offset delta) {
  final points = <Offset>{
    for (final w in walls)
      if (moved.contains(w.key)) ...[w.a, w.b],
  };
  Offset shift(Offset p) => planPoint(p + delta);
  return [
    for (final w in walls)
      if (moved.contains(w.key))
        w.copyWith(a: shift(w.a), b: shift(w.b))
      else if (points.contains(w.a) || points.contains(w.b))
        w.copyWith(
          a: points.contains(w.a) ? shift(w.a) : null,
          b: points.contains(w.b) ? shift(w.b) : null,
        )
      else
        w,
  ];
}

/// Ściany bez zerowych odcinków i bez powtórzeń tego samego odcinka (po przeciągnięciu punktu na punkt).
List<FloorWall> tidyWalls(List<FloorWall> walls) {
  final seen = <(Offset, Offset)>{};
  return [
    for (final w in walls)
      if (w.a != w.b && seen.add(_segmentKey(w))) w,
  ];
}

(Offset, Offset) _segmentKey(FloorWall w) {
  final first = w.a.dx < w.b.dx || (w.a.dx == w.b.dx && w.a.dy <= w.b.dy);
  return first ? (w.a, w.b) : (w.b, w.a);
}

/// Obszar zajęty przez plan strefy: stoliki z krzesłami, elementy, ściany i podkład. Null: pusty plan.
Rect? planContentBounds({
  Iterable<Rect> items = const [],
  Iterable<FloorWall> walls = const [],
  Rect? image,
}) {
  Rect? all;
  void add(Rect r) => all = all == null ? r : all!.expandToInclude(r);
  for (final r in items) {
    add(r);
  }
  for (final w in walls) {
    add(wallBounds(w));
  }
  if (image != null) add(image);
  return all;
}

/// Długość wpisana z klawiatury albo w oknie: liczba całkowita to centymetry („350”), z przecinkiem albo kropką
/// metry („3,5”). Można dopisać jednostkę: „350 cm”, „3 m”. Null: to nie jest długość.
double? parseLengthCm(String text) {
  var t = text.trim().toLowerCase().replaceAll(' ', '');
  var meters = false;
  if (t.endsWith('cm')) {
    t = t.substring(0, t.length - 2);
  } else if (t.endsWith('m')) {
    t = t.substring(0, t.length - 1);
    meters = true;
  }
  if (t.isEmpty) return null;
  if (t.contains(',') || t.contains('.')) meters = true;
  final v = double.tryParse(t.replaceAll(',', '.'));
  if (v == null || v <= 0) return null;
  return meters ? v * 100 : v;
}

/// Długość w metrach do podpisu: „3,4 m”, „12 m”.
String metersLabel(double cm) {
  final text = (cm / 100).toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  return '${text.replaceAll('.', ',')} m';
}
