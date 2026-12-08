part of 'floor_screen.dart';

// Obsługa planu w Edycji sali jak w UniFi Design Center: kółko myszy przybliża wokół kursora,
// przeciąganie pustego miejsca przesuwa widok (z Shift albo Ctrl zaznacza ramką), spacja albo środkowy
// przycisk też przesuwa widok, prawy przycisk otwiera menu obiektu, a narzędzia z paska rysują ściany,
// pokoje i elementy oraz stawiają stoliki. Stolik łapie się za blat albo za krzesło.
//
// Ściany (od 08.12.2026, prośba użytkownika: „ściany się nie łączą w punktach, ma działać jak w UniFi Design
// Center”) to odcinki między punktami. Ściany o wspólnym punkcie są połączone: przeciągnięcie punktu przesuwa
// koniec każdej z nich, a przesunięcie ściany rozciąga ściany do niej przyłączone.

/// Pozycje menu pod prawym przyciskiem myszy.
enum _MenuAction { duplicate, rotate, split, copy, delete, paste, selectAll, fit }

/// Plan z ostatniego rysowania: mysz i klawiatura liczą na tym samym widoku, który widać.
class _PlanFrame {
  const _PlanFrame({
    required this.zone,
    required this.tables,
    required this.elements,
    required this.walls,
    required this.view,
    required this.area,
    required this.fitScale,
    required this.editing,
  });

  final FloorZone zone;
  final List<DiningTable> tables;
  final List<FloorElement> elements;
  final List<FloorWall> walls;
  final PlanView view;

  /// Część planu wolna od pływających paneli.
  final Rect area;

  /// Skala, w której wszystko na planie strefy mieści się w [area].
  final double fitScale;
  final bool editing;

  /// Oddalić można zawsze do 2 px na metr, żeby narysować nawet duży lokal.
  double get minScale => math.min(0.02, fitScale * 0.4);
  double get maxScale => math.max(4, fitScale * 2);
}

/// Rozpoczęty gest na planie. [pointer] to przycisk myszy albo palec, który go prowadzi.
sealed class _Gesture {
  _Gesture(this.pointer);

  final int pointer;

  /// Stan sprzed gestu jest już w historii. Zapisujemy go przy pierwszym ruchu,
  /// więc samo kliknięcie uchwytu nie dodaje pustego kroku do „Cofnij”.
  bool remembered = false;
}

/// Wciśnięcie, zanim wiadomo, czy to kliknięcie, czy przeciąganie.
class _Press extends _Gesture {
  _Press(
    super.pointer, {
    required this.downPx,
    required this.downCm,
    required this.hitKey,
    required this.additive,
    required this.touch,
  });

  final Offset downPx;
  final Offset downCm;
  final String? hitKey;

  /// Shift albo Ctrl: kliknięcie dodaje do zaznaczenia albo z niego zdejmuje.
  final bool additive;
  final bool touch;
}

class _PanGesture extends _Gesture {
  _PanGesture(super.pointer, this.lastPx);

  Offset lastPx;
}

class _MoveGesture extends _Gesture {
  _MoveGesture(
    super.pointer, {
    required this.startCm,
    required this.starts,
    required this.bounds,
    required this.anchor,
    required this.walls,
    required this.wallKeys,
    required this.others,
    this.axis,
  });

  final Offset startCm;

  /// Środek złapanego obiektu na początku gestu: bez linii prowadzących staje on na kratce co 10 cm.
  final Offset anchor;

  /// Środki przesuwanych obiektów (dla ścian środek odcinka) na początku gestu.
  final Map<String, Offset> starts;

  /// Wspólny obrys przesuwanych obiektów na początku gestu.
  final Rect bounds;

  /// Ściany strefy na początku gestu i klucze przesuwanych. Ściany przyłączone do nich się rozciągają.
  final List<FloorWall> walls;
  final Set<String> wallKeys;

  /// Obrysy obiektów, które stoją w miejscu (do linii prowadzących).
  final List<Rect> others;

  /// Jedna połączona ściana przesuwa się tylko w poprzek: pokój się rozciąga, a kąty zostają.
  final Offset? axis;
}

class _ResizeGesture extends _Gesture {
  _ResizeGesture(super.pointer, this.start, this.handle);

  final Object start;
  final Offset handle;
}

class _RotateGesture extends _Gesture {
  _RotateGesture(super.pointer, this.start);

  final Object start;
}

class _ChairGesture extends _Gesture {
  _ChairGesture(super.pointer, this.tableKey, this.index);

  final String tableKey;
  final int index;
}

class _BandGesture extends _Gesture {
  _BandGesture(super.pointer, this.startCm, this.base);

  final Offset startCm;

  /// Zaznaczenie sprzed ramki (z Shift ramka do niego dodaje).
  final Set<String> base;
}

/// Przeciąganie punktu połączenia ścian: wszystkie końce w tym punkcie idą razem.
class _JointGesture extends _Gesture {
  _JointGesture(
    super.pointer, {
    required this.point,
    required this.walls,
    required this.downPx,
    required this.hitKey,
    required this.touch,
  });

  /// Punkt na początku gestu.
  final Offset point;

  /// Ściany strefy na początku gestu.
  final List<FloorWall> walls;
  final Offset downPx;

  /// Ściana albo element pod punktem: samo kliknięcie go zaznacza.
  final String? hitKey;
  final bool touch;
  bool moved = false;
}

class _DrawGesture extends _Gesture {
  _DrawGesture(super.pointer, this.startCm);

  final Offset startCm;
}

/// Pokój: prostokąt z czterech połączonych ścian, od narożnika do narożnika.
class _RoomGesture extends _Gesture {
  _RoomGesture(super.pointer, this.startCm);

  final Offset startCm;
}

/// Przesuwanie podkładu strefy (tryb „Przesuń podkład”).
class _PlanMoveGesture extends _Gesture {
  _PlanMoveGesture(super.pointer, this.startCm, this.planStart);

  final Offset startCm;
  final Offset planStart;
}

/// Dwa palce: przybliżanie i przesuwanie widoku.
class _PinchGesture extends _Gesture {
  _PinchGesture(this.lastFocal, this.lastDistance) : super(-1);

  Offset lastFocal;
  double lastDistance;
}

/// Uchwyt na ekranie: zmiana wymiarów ([resize]: strona −1, 0 albo 1 na osiach kształtu), obrót,
/// krzesło zaznaczonego stolika ([chair]) albo punkt zaznaczonej ściany ([joint], w cm).
class _Handle {
  const _Handle(
    this.px, {
    this.resize,
    this.rotate = false,
    this.chair,
    this.joint,
    this.from,
  });

  final Offset px;
  final Offset? resize;
  final bool rotate;
  final int? chair;
  final Offset? joint;

  /// Początek kreski prowadzącej do uchwytu obrotu (środek górnej krawędzi).
  final Offset? from;
}

/// Punkt ściany pod kursorem po przyciąganiu: punkt połączenia ([joint]), punkt na innej ścianie
/// ([splitKey]: ta ściana podzieli się w tym miejscu) albo kratka i kąt, z liniami wyrównania.
class _WallSnap {
  const _WallSnap(this.point, {this.joint = false, this.splitKey, this.guideX, this.guideY});

  final Offset point;
  final bool joint;
  final String? splitKey;
  final double? guideX;
  final double? guideY;
}

/// Najbliższa wartość z [values] w odległości [tolerance] od [v].
double? _nearest(Iterable<double> values, double v, double tolerance) {
  double? best;
  for (final x in values) {
    if ((x - v).abs() <= tolerance && (best == null || (x - v).abs() < (best - v).abs())) best = x;
  }
  return best;
}

extension _PlanInput on _FloorScreenState {
  bool get _shift => HardwareKeyboard.instance.isShiftPressed;
  bool get _alt => HardwareKeyboard.instance.isAltPressed;
  bool get _ctrl => HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed;

  // W edycji liczymy na bieżącej kopii roboczej, bo między rysowaniami może przyjść kilka zdarzeń.
  FloorZone _zoneNow(_PlanFrame f) =>
      f.editing ? _zones.firstWhere((z) => z.name == f.zone.name, orElse: () => f.zone) : f.zone;

  List<DiningTable> _zoneTables(_PlanFrame f) => f.editing
      ? [
          for (final t in _tables)
            if (t.zone == f.zone.name) t,
        ]
      : f.tables;

  List<FloorElement> _zoneElements(_PlanFrame f) => f.editing
      ? [
          for (final e in _elements)
            if (e.zone == f.zone.name) e,
        ]
      : f.elements;

  List<FloorWall> _zoneWalls(_PlanFrame f) => f.editing
      ? [
          for (final w in _walls)
            if (w.zone == f.zone.name) w,
        ]
      : f.walls;

  String _keyOf(Object item) => switch (item) {
    final DiningTable t => FloorCanvas.keyOf(t),
    final FloorElement e => e.key,
    final FloorWall w => w.key,
    _ => throw ArgumentError.value(item, 'item', 'Stolik, element albo ściana'),
  };

  /// Czy obiekt stoi w strefie planu. Stolik przeniesiony w panelu do innej strefy zostaje zaznaczony,
  /// ale na tym planie nie ma już uchwytów i nie jedzie z resztą zaznaczenia.
  bool _inZone(Object item, _PlanFrame f) =>
      switch (item) {
        final DiningTable t => t.zone,
        final FloorElement e => e.zone,
        final FloorWall w => w.zone,
        _ => null,
      } ==
      f.zone.name;

  /// Stolik albo element stały o kluczu (ściany ma [_wallByKey]).
  Object? _itemByKey(String key) {
    for (final t in _tables) {
      if (FloorCanvas.keyOf(t) == key) return t;
    }
    for (final e in _elements) {
      if (e.key == key) return e;
    }
    return null;
  }

  FloorWall? _wallByKey(String key) {
    for (final w in _walls) {
      if (w.key == key) return w;
    }
    return null;
  }

  /// Punkt na kratce co 10 cm (z Alt co 1 cm).
  Offset _snap(Offset cm) =>
      _alt ? Offset(cm.dx.roundToDouble(), cm.dy.roundToDouble()) : snapPoint(cm, 10);

  /// Ściana pod punktem planu (najbliższa), z zapasem 4 px wokół jej grubości.
  FloorWall? _hitWall(_PlanFrame f, Offset cm) {
    final tolerance = 4 / f.view.scale;
    FloorWall? best;
    var bestDistance = double.infinity;
    for (final w in _zoneWalls(f)) {
      final d = projectOnSegment(w.a, w.b, cm).distance;
      if (d <= w.thicknessCm / 2 + tolerance && d < bestDistance) {
        best = w;
        bestDistance = d;
      }
    }
    return best;
  }

  /// Stolik, ściana albo element pod punktem planu, od wierzchu. Najpierw blaty, potem krzesła (krzesło należy
  /// do swojego stolika, więc za nie też się go łapie), potem ściany, na końcu elementy stałe.
  /// Na żywo tylko stoliki.
  Object? _hitItem(_PlanFrame f, Offset cm) {
    final tolerance = 4 / f.view.scale;
    final tables = _zoneTables(f).reversed.toList();
    for (final t in tables) {
      if (PlanBox.of(t).contains(cm, tolerance: tolerance)) return t;
    }
    for (final t in tables) {
      final box = PlanBox.of(t);
      for (final c in chairsOf(t)) {
        if ((box.toPlan(Offset(c.x, c.y)) - cm).distance <= chairDiameterCm / 2 + tolerance) return t;
      }
    }
    if (!f.editing) return null;
    if (_hitWall(f, cm) case final wall?) return wall;
    for (final e in _zoneElements(f).reversed) {
      if (PlanBox.of(e).contains(cm, tolerance: tolerance)) return e;
    }
    return null;
  }

  /// Punkt połączenia ścian pod kursorem (do 9 px). Końce zaznaczonej ściany wygrywają z sąsiednimi.
  Offset? _hitJoint(_PlanFrame f, Offset px) {
    final selected = _selectedKey == null ? null : _wallByKey(_selectedKey!);
    Offset? best;
    var bestDistance = 9.0;
    for (final p in wallJoints(_zoneWalls(f)).keys) {
      final bonus = selected != null && (p == selected.a || p == selected.b) ? 3.0 : 0.0;
      final d = (f.view.toScreen(p) - px).distance - bonus;
      if (d <= bestDistance) {
        best = p;
        bestDistance = d;
      }
    }
    return best;
  }

  /// Uchwyty na ekranie: wymiary, obrót i krzesła zaznaczonego obiektu albo punkty zaznaczonej ściany.
  List<_Handle> _handles(_PlanFrame f) {
    if (!f.editing || _tool != _Tool.select || _calibrating || _movingPlan) return const [];
    final view = f.view;
    final key = _selectedKey;
    if (key == null) return const [];
    if (_wallByKey(key) case final wall? when wall.zone == f.zone.name) {
      return [for (final p in [wall.a, wall.b]) _Handle(view.toScreen(p), joint: p)];
    }
    final list = <_Handle>[];
    final item = _itemByKey(key);
    if (item != null && _inZone(item, f) && !(item is DiningTable && item.isSeat)) {
      final box = PlanBox.of(item);
      final hw = box.size.width / 2;
      final hh = box.size.height / 2;
      Offset at(double x, double y) => view.toScreen(box.toPlan(Offset(x, y)));
      // Uchwyty krótkiego boku zlewałyby się w jeden: wąski element ma tylko uchwyty na końcach.
      final wide = box.size.width * view.scale >= 24;
      final tall = box.size.height * view.scale >= 24;
      if (wide && tall) {
        for (final sx in [-1.0, 1.0]) {
          for (final sy in [-1.0, 1.0]) {
            list.add(_Handle(at(sx * hw, sy * hh), resize: Offset(sx, sy)));
          }
        }
      }
      if (!box.round) {
        if (wide) {
          list
            ..add(_Handle(at(-hw, 0), resize: const Offset(-1, 0)))
            ..add(_Handle(at(hw, 0), resize: const Offset(1, 0)));
        }
        if (tall) {
          list
            ..add(_Handle(at(0, -hh), resize: const Offset(0, -1)))
            ..add(_Handle(at(0, hh), resize: const Offset(0, 1)));
        }
        // Obrót nad krzesłami, żeby uchwyt na nie nie nachodził.
        final reach = item is DiningTable ? hh + chairGapCm + chairDiameterCm : hh;
        final up = rotateOffset(const Offset(0, -1), box.rotation);
        list.add(_Handle(at(0, -reach) + up * 18, rotate: true, from: at(0, -hh)));
      }
      if (item is DiningTable) {
        final chairs = chairsOf(item);
        for (var i = 0; i < chairs.length; i++) {
          list.add(_Handle(at(chairs[i].x, chairs[i].y), chair: i));
        }
      }
    }
    return list;
  }

  /// Uchwyt zaznaczonego obiektu pod kursorem: najpierw wymiary, obrót i punkty ściany, potem krzesła.
  _Handle? _hitObjectHandle(_PlanFrame f, Offset px) {
    _Handle? chair;
    for (final h in _handles(f)) {
      final d = (h.px - px).distance;
      if (h.chair == null && d <= 10) return h;
      if (h.chair != null && chair == null && d <= chairDiameterCm / 2 * f.view.scale + 3) chair = h;
    }
    return chair;
  }

  MouseCursor _handleCursor(_Handle h) {
    if (h.chair != null || h.joint != null) return SystemMouseCursors.move;
    if (h.rotate) return SystemMouseCursors.grab;
    final key = _selectedKey;
    final item = key == null ? null : _itemByKey(key);
    if (item == null) return SystemMouseCursors.move;
    // Strzałka według kierunku uchwytu na ekranie, po obrocie kształtu.
    final dir = rotateOffset(h.resize!, PlanBox.of(item).rotation);
    final angle = ((math.atan2(dir.dy, dir.dx) * 180 / math.pi) % 180 + 180) % 180;
    if (angle < 22.5 || angle >= 157.5) return SystemMouseCursors.resizeLeftRight;
    if (angle < 67.5) return SystemMouseCursors.resizeUpLeftDownRight;
    if (angle < 112.5) return SystemMouseCursors.resizeUpDown;
    return SystemMouseCursors.resizeUpRightDownLeft;
  }

  void _onPointerDown(PointerDownEvent e) {
    final f = _frame;
    if (f == null) return;
    _canvasFocus.requestFocus();
    // Pole w panelu po prawej (np. długość ściany) traci fokus przy kliknięciu obok już po tym zdarzeniu i oddaje
    // go całemu ekranowi, więc plan prosi o fokus jeszcze raz po nim: inaczej skróty (P, W, Esc) przestają działać.
    scheduleMicrotask(() {
      if (mounted) _canvasFocus.requestFocus();
    });
    final touch = e.kind == PointerDeviceKind.touch;
    if (touch) {
      _touches[e.pointer] = e.localPosition;
      if (_touches.length == 2) {
        _startPinch();
        return;
      }
      if (_touches.length > 2) return;
    }
    final px = e.localPosition;
    final cm = f.view.toCm(px);
    _pointerPx = px;

    if (e.buttons & kSecondaryMouseButton != 0) {
      // Prawy przycisk kończy rysowanie ściany i ustawianie skali, a przy zaznaczaniu otwiera menu.
      if (_wallStart != null) {
        _finishWall();
      } else if (_calibrating || _movingPlan) {
        _stopPlanModes();
      } else if (f.editing && _tool == _Tool.select && _gesture == null) {
        _contextMenu(f, e.position, cm);
      }
      return;
    }
    if (e.buttons & kMiddleMouseButton != 0 || _spaceDown || (f.editing && _tool == _Tool.pan)) {
      _gesture = _PanGesture(e.pointer, px);
      _set(() => _cursor = SystemMouseCursors.grabbing);
      return;
    }
    if (!f.editing) {
      final hit = _hitItem(f, cm);
      _gesture = _Press(
        e.pointer,
        downPx: px,
        downCm: cm,
        hitKey: hit == null ? null : _keyOf(hit),
        additive: false,
        touch: touch,
      );
      return;
    }
    if (_calibrating) {
      _calibrateClick(f, cm);
      return;
    }
    if (_movingPlan) {
      if (_zoneNow(f).plan case final plan?) {
        _gesture = _PlanMoveGesture(e.pointer, cm, Offset(plan.xCm, plan.yCm));
        _set(() => _cursor = SystemMouseCursors.grabbing);
      }
      return;
    }

    switch (_tool) {
      case _Tool.wall:
        _wallClick(f, px, cm);
        return;
      case _Tool.room:
        _gesture = _RoomGesture(e.pointer, _wallPoint(f, cm, segments: false).point);
        return;
      case _Tool.element:
        _gesture = _DrawGesture(e.pointer, _snap(cm));
        return;
      case _Tool.table || _Tool.seat:
        _addTable(_zoneNow(f), seat: _tool == _Tool.seat, at: _snap(cm));
        _set(() => _tool = _Tool.select);
        return;
      case _Tool.select || _Tool.pan:
        break;
    }

    final additive = _shift || _ctrl;
    final handle = _hitObjectHandle(f, px);
    if (handle?.joint case final p?) {
      _startJoint(f, e.pointer, p, px, _selectedKey, touch);
      return;
    }
    final selectedKey = _selectedKey;
    final selected = selectedKey == null ? null : _itemByKey(selectedKey);
    if (handle != null && selected != null) {
      _gesture = switch (handle) {
        _Handle(chair: final chair?) => _ChairGesture(e.pointer, _keyOf(selected), chair),
        _Handle(rotate: true) => _RotateGesture(e.pointer, selected),
        _ => _ResizeGesture(e.pointer, selected, handle.resize!),
      };
      return;
    }
    final hit = _hitItem(f, cm);
    final key = hit == null ? null : _keyOf(hit);
    // Punkt ściany łapie się przed samą ścianą i elementem, ale nie przed stolikiem.
    if (hit is! DiningTable && !additive) {
      if (_hitJoint(f, px) case final p?) {
        _startJoint(f, e.pointer, p, px, key, touch);
        return;
      }
    }
    if (key != null && !additive && !_selection.contains(key)) _set(() => _select(key));
    _gesture = _Press(e.pointer, downPx: px, downCm: cm, hitKey: key, additive: additive, touch: touch);
  }

  void _startJoint(_PlanFrame f, int pointer, Offset point, Offset px, String? hitKey, bool touch) {
    _gesture = _JointGesture(
      pointer,
      point: point,
      walls: _zoneWalls(f),
      downPx: px,
      hitKey: hitKey,
      touch: touch,
    );
  }

  void _onPointerMove(PointerMoveEvent e) {
    final f = _frame;
    if (f == null) return;
    if (_touches.containsKey(e.pointer)) {
      _touches[e.pointer] = e.localPosition;
      if (_gesture case final _PinchGesture pinch) {
        _updatePinch(f, pinch);
        return;
      }
    }
    final g = _gesture;
    if (g == null || g.pointer != e.pointer) return;
    final px = e.localPosition;
    final cm = f.view.toCm(px);
    _pointerPx = px;
    if (g is _ResizeGesture || g is _RotateGesture || g is _ChairGesture || g is _PlanMoveGesture) {
      if (!g.remembered) _remember();
      g.remembered = true;
    }
    switch (g) {
      case _Press():
        if ((px - g.downPx).distance < (g.touch ? 8 : 4)) return;
        if (!f.editing || (g.hitKey == null && !g.additive)) {
          // Puste miejsce (i wszystko na żywo) przesuwa widok jak mapę; ramka zaznaczania tylko z Shift albo Ctrl.
          final pan = _PanGesture(g.pointer, g.downPx);
          _gesture = pan;
          _panTo(pan, px);
        } else if (g.hitKey case final key?) {
          if (g.additive) _selection.add(key);
          final move = _startMove(f, g, key);
          if (move == null) return;
          _gesture = move;
          _moveTo(f, move, cm);
        } else {
          final band = _BandGesture(g.pointer, g.downCm, g.additive ? {..._selection} : {});
          _gesture = band;
          _bandTo(f, band, cm);
        }
      case _PanGesture():
        _panTo(g, px);
      case _MoveGesture():
        _moveTo(f, g, cm);
      case _ResizeGesture():
        _resizeTo(f, g, cm);
      case _RotateGesture():
        _rotateTo(g, cm);
      case _ChairGesture():
        _chairTo(f, g, cm);
      case _BandGesture():
        _bandTo(f, g, cm);
      case _JointGesture():
        if (!g.moved && (px - g.downPx).distance < (g.touch ? 8 : 4)) return;
        if (!g.remembered) _remember();
        g
          ..remembered = true
          ..moved = true;
        _jointTo(f, g, cm);
      case _DrawGesture():
        _drawTo(g, cm);
      case _RoomGesture():
        _roomTo(f, g, cm);
      case _PlanMoveGesture():
        _planMoveTo(f, g, cm);
      case _PinchGesture():
        break;
    }
  }

  /// Początek przesuwania zaznaczenia: stoliki, elementy i ściany razem. Null: nic do przesunięcia.
  _MoveGesture? _startMove(_PlanFrame f, _Press g, String key) {
    final items = _selectedItems().where((item) => _inZone(item, f)).toList();
    final walls = _zoneWalls(f);
    final moving = [
      for (final w in walls)
        if (_selection.contains(w.key)) w,
    ];
    if (items.isEmpty && moving.isEmpty) return null;
    _remember();
    final starts = {
      for (final item in items) _keyOf(item): PlanBox.of(item).center,
      for (final w in moving) w.key: (w.a + w.b) / 2,
    };
    final bounds = [
      for (final item in items) PlanBox.of(item).bounds,
      for (final w in moving) wallBounds(w),
    ].reduce((a, b) => a.expandToInclude(b));
    final points = {for (final w in moving) ...[w.a, w.b]};
    final others = [
      for (final item in <Object>[..._zoneElements(f), ..._zoneTables(f)])
        if (!starts.containsKey(_keyOf(item))) PlanBox.of(item).bounds,
      for (final w in walls)
        if (!starts.containsKey(w.key) && !points.contains(w.a) && !points.contains(w.b)) wallBounds(w),
    ];
    Offset? axis;
    if (items.isEmpty && moving.length == 1 && moving.first.length > 0) {
      final w = moving.first;
      final connected = walls.any((o) => o.key != w.key && (points.contains(o.a) || points.contains(o.b)));
      if (connected) {
        final dir = (w.b - w.a) / w.length;
        axis = Offset(-dir.dy, dir.dx);
      }
    }
    return _MoveGesture(
      g.pointer,
      startCm: g.downCm,
      starts: starts,
      bounds: bounds,
      anchor: starts[key] ?? bounds.center,
      walls: walls,
      wallKeys: {for (final w in moving) w.key},
      others: others,
      axis: axis,
    );
  }

  void _onPointerUp(PointerUpEvent e) {
    _touches.remove(e.pointer);
    final f = _frame;
    final g = _gesture;
    if (g is _PinchGesture) {
      if (_touches.isEmpty) _gesture = null;
      return;
    }
    if (g == null || g.pointer != e.pointer || f == null) return;
    _gesture = null;
    switch (g) {
      case _Press():
        _clickKey(g.hitKey, additive: g.additive);
      case _JointGesture():
        if (g.moved) {
          _set(() => _tidyZoneWalls(f.zone.name));
        } else {
          _clickKey(g.hitKey, additive: false);
        }
      case _DrawGesture():
        _finishDraw(f, g);
      case _RoomGesture():
        _finishRoom(f);
      default:
        break;
    }
    _clearFeedback();
    if (e.kind == PointerDeviceKind.mouse) _hover(f, e.localPosition);
  }

  void _onPointerCancel(PointerCancelEvent e) {
    _touches.remove(e.pointer);
    final g = _gesture;
    if (g == null) return;
    if (g is _PinchGesture ? _touches.isNotEmpty : g.pointer != e.pointer) return;
    _gesture = null;
    if (g is _JointGesture && g.moved && _frame != null) _set(() => _tidyZoneWalls(_frame!.zone.name));
    _clearFeedback();
  }

  /// Po geście znikają ramka, linie prowadzące, wymiar przy kursorze i podpisy długości ścian.
  void _clearFeedback() => _set(() {
    _band = null;
    _draft = null;
    _measure = null;
    _guides = (x: null, y: null);
    _guideLines = const [];
    _labelWalls = const {};
  });

  void _clickKey(String? key, {required bool additive}) {
    _set(() {
      if (key == null) {
        if (!additive) _selection.clear();
      } else if (additive) {
        if (!_selection.remove(key)) _selection.add(key);
      } else {
        _select(key);
      }
    });
  }

  void _onPointerHover(PointerHoverEvent e) {
    final f = _frame;
    if (f != null) _hover(f, e.localPosition);
  }

  /// Kursor i podświetlenie obiektu albo punktu ściany pod myszą.
  void _hover(_PlanFrame f, Offset px) {
    final cm = f.view.toCm(px);
    String? key;
    Offset? joint;
    MouseCursor cursor;
    if (_spaceDown || (f.editing && _tool == _Tool.pan)) {
      cursor = SystemMouseCursors.grab;
    } else if (f.editing && _movingPlan) {
      cursor = SystemMouseCursors.grab;
    } else if (f.editing && (_calibrating || _tool != _Tool.select)) {
      cursor = SystemMouseCursors.precise;
    } else {
      final item = _hitItem(f, cm);
      final handle = f.editing ? _hitObjectHandle(f, px) : null;
      joint = f.editing && handle == null && item is! DiningTable ? _hitJoint(f, px) : null;
      if (handle != null) {
        cursor = _handleCursor(handle);
      } else if (joint != null) {
        cursor = SystemMouseCursors.move;
      } else {
        key = item == null ? null : _keyOf(item);
        // Puste miejsce: rączka, bo przeciąganie przesuwa widok (z Shift albo Ctrl ramka zaznaczania).
        cursor = item == null
            ? (f.editing && (_shift || _ctrl) ? SystemMouseCursors.precise : SystemMouseCursors.grab)
            : (f.editing ? SystemMouseCursors.move : SystemMouseCursors.click);
      }
    }
    _pointerPx = px;
    // Rysowana ściana, pokój i linia skali idą za kursorem, więc wtedy odświeżamy przy każdym ruchu.
    final follow = f.editing && (_tool == _Tool.wall || _tool == _Tool.room || _calibrating);
    if (key != _hoverKey || cursor != _cursor || joint != _hoverJoint || follow) {
      _set(() {
        _hoverKey = key;
        _hoverJoint = joint;
        _cursor = cursor;
      });
    }
  }

  void _onPointerSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(e, (event) {
      final f = _frame;
      final view = _view;
      if (f == null || view == null || event is! PointerScrollEvent) return;
      // Kółko myszy przybliża wokół kursora, jak w UniFi Design Center.
      final factor = math.pow(2, -event.scrollDelta.dy / 400).toDouble();
      _set(() {
        _view = view.zoomAt(event.localPosition, factor, min: f.minScale, max: f.maxScale);
        _viewTouched = true;
      });
    });
  }

  void _onPanZoomStart(PointerPanZoomStartEvent e) => _panZoomScale = 1;

  /// Gładzik: dwa palce przesuwają widok, rozsunięcie przybliża.
  void _onPanZoomUpdate(PointerPanZoomUpdateEvent e) {
    final f = _frame;
    final view = _view;
    if (f == null || view == null) return;
    var next = view.pannedBy(e.panDelta);
    if (e.scale != _panZoomScale && _panZoomScale > 0) {
      next = next.zoomAt(e.localPosition, e.scale / _panZoomScale, min: f.minScale, max: f.maxScale);
      _panZoomScale = e.scale;
    }
    _set(() {
      _view = next;
      _viewTouched = true;
    });
  }

  void _startPinch() {
    final points = _touches.values.take(2).toList();
    // Drugi palec przerywa rozpoczęty gest (to, co już przesunięte, zostaje) i zaczyna przybliżanie.
    _gesture = _PinchGesture((points[0] + points[1]) / 2, (points[0] - points[1]).distance);
    _clearFeedback();
  }

  void _updatePinch(_PlanFrame f, _PinchGesture g) {
    final view = _view;
    if (_touches.length < 2 || view == null) return;
    final points = _touches.values.take(2).toList();
    final focal = (points[0] + points[1]) / 2;
    final distance = (points[0] - points[1]).distance;
    var next = view.pannedBy(focal - g.lastFocal);
    if (g.lastDistance > 0 && distance > 0) {
      next = next.zoomAt(focal, distance / g.lastDistance, min: f.minScale, max: f.maxScale);
    }
    g
      ..lastFocal = focal
      ..lastDistance = distance;
    _set(() {
      _view = next;
      _viewTouched = true;
    });
  }

  void _panTo(_PanGesture g, Offset px) {
    final view = _view;
    if (view == null) return;
    final delta = px - g.lastPx;
    g.lastPx = px;
    _set(() {
      _view = view.pannedBy(delta);
      _viewTouched = true;
      _cursor = SystemMouseCursors.grabbing;
    });
  }

  /// Przesuwa zaznaczenie za kursorem: krawędzie i środki przyciągają się do innych obiektów (linie
  /// prowadzące), a bez nich złapany obiekt staje na kratce co 10 cm. Alt wyłącza przyciąganie.
  /// Jedna połączona ściana idzie tylko w poprzek, co 5 cm.
  void _moveTo(_PlanFrame f, _MoveGesture m, Offset cm) {
    var d = cm - m.startCm;
    double? guideX;
    double? guideY;
    if (m.axis case final axis?) {
      final along = d.dx * axis.dx + d.dy * axis.dy;
      d = axis * (_alt ? along.roundToDouble() : snapTo(along, 5));
    } else if (!_alt) {
      final s = snapToGuides(m.bounds.shift(d), m.others, 6 / f.view.scale);
      final a = m.anchor;
      d = Offset(
        s.dx == null ? snapTo(a.dx + d.dx, 10) - a.dx : d.dx + s.dx!,
        s.dy == null ? snapTo(a.dy + d.dy, 10) - a.dy : d.dy + s.dy!,
      );
      guideX = s.guideX;
      guideY = s.guideY;
    }
    _set(() {
      _tables = [
        for (final t in _tables)
          if (m.starts[FloorCanvas.keyOf(t)] case final s?)
            t.copyWith(xCm: planCm(s.dx + d.dx), yCm: planCm(s.dy + d.dy))
          else
            t,
      ];
      _elements = [
        for (final e in _elements)
          if (m.starts[e.key] case final s?) e.copyWith(xCm: planCm(s.dx + d.dx), yCm: planCm(s.dy + d.dy)) else e,
      ];
      if (m.wallKeys.isNotEmpty) {
        _setZoneWalls(f.zone.name, moveWalls(m.walls, m.wallKeys, d));
        if (m.axis != null) _measure = '${d.distance.round()} cm';
      }
      _guides = (x: guideX, y: guideY);
      _dirty = true;
    });
  }

  /// Zmiana wymiarów uchwytem co 5 cm (z Alt co 1 cm); przeciwna krawędź zostaje w miejscu.
  void _resizeTo(_PlanFrame f, _ResizeGesture g, Offset cm) {
    final start = g.start;
    final isTable = start is DiningTable;
    final box = PlanBox.of(start);
    final r = resizeBox(box, g.handle, cm, min: isTable ? 30 : 5, max: isTable ? 1000 : 5000, step: _alt ? 1 : 5);
    final w = r.size.width.round();
    final h = r.size.height.round();
    final x = planCm(r.center.dx);
    final y = planCm(r.center.dy);
    _set(() {
      switch (start) {
        case DiningTable():
          final key = FloorCanvas.keyOf(start);
          _tables = [
            for (final t in _tables)
              if (FloorCanvas.keyOf(t) == key) resizedTable(start, w, h).copyWith(xCm: x, yCm: y) else t,
          ];
        case FloorElement():
          _elements = [
            for (final e in _elements)
              if (e.key == start.key) e.copyWith(widthCm: w, heightCm: h, xCm: x, yCm: y) else e,
          ];
      }
      _measure = box.round ? 'Ø $w cm' : '$w × $h cm';
      _dirty = true;
    });
  }

  /// Obrót uchwytem co 15° (z Shift co 1°).
  void _rotateTo(_RotateGesture g, Offset cm) {
    final start = g.start;
    final degrees = rotationTowards(PlanBox.of(start).center, cm, step: _shift ? 1 : 15);
    _set(() {
      switch (start) {
        case DiningTable():
          final key = FloorCanvas.keyOf(start);
          _tables = [
            for (final t in _tables)
              if (FloorCanvas.keyOf(t) == key) t.copyWith(rotation: degrees) else t,
          ];
        case FloorElement():
          _elements = [
            for (final e in _elements)
              if (e.key == start.key) e.copyWith(rotation: degrees) else e,
          ];
      }
      _measure = '$degrees°';
      _dirty = true;
    });
  }

  /// Krzesło idzie za kursorem, ale zostaje w pasie wokół blatu. Przyciąga się (do 6 px) do osi stolika i do
  /// innych krzeseł tego stolika w pionie albo poziomie, z linią pomocniczą; Alt bez przyciągania.
  /// Przy pierwszej zmianie automatyczne rozstawienie staje się własnym.
  void _chairTo(_PlanFrame f, _ChairGesture g, Offset cm) {
    var lines = const <(Offset, Offset)>[];
    _set(() {
      _tables = [
        for (final t in _tables)
          if (FloorCanvas.keyOf(t) == g.tableKey)
            () {
              final chairs = [...chairsOf(t)];
              if (g.index >= chairs.length) return t;
              final box = PlanBox.of(t);
              final local = box.toLocal(cm);
              final snap = _alt
                  ? (chair: attachChair(t, ChairPos(local.dx, local.dy)), alignX: null, alignY: null)
                  : snapChair(t, g.index, local, tolerance: 6 / f.view.scale);
              chairs[g.index] = snap.chair;
              final moved = t.copyWith(chairs: chairs);
              lines = [
                for (final (a, b) in chairGuides(moved, g.index, snap)) (box.toPlan(a), box.toPlan(b)),
              ];
              return moved;
            }()
          else
            t,
      ];
      _guideLines = lines;
      _dirty = true;
    });
  }

  void _bandTo(_PlanFrame f, _BandGesture g, Offset cm) {
    final rect = Rect.fromPoints(g.startCm, cm);
    _set(() {
      _band = rect;
      _selection
        ..clear()
        ..addAll(g.base)
        ..addAll([
          for (final item in <Object>[..._zoneElements(f), ..._zoneTables(f)])
            if (PlanBox.of(item).bounds.overlaps(rect)) _keyOf(item),
          for (final w in _zoneWalls(f))
            if (wallBounds(w).overlaps(rect)) w.key,
        ]);
    });
  }

  /// Punkt połączenia idzie za kursorem razem z końcami wszystkich ścian w nim. Przyciąga się do innego
  /// punktu (do 10 px; ściany się wtedy łączą), do pionu i poziomu drugiego końca przyłączonych ścian
  /// i innych punktów (do 6 px), a poza tym co 5 cm (z Alt co 1 cm).
  void _jointTo(_PlanFrame f, _JointGesture g, Offset cm) {
    final scale = f.view.scale;
    final points = {for (final w in g.walls) ...[w.a, w.b]}..remove(g.point);
    final far = [
      for (final w in g.walls)
        if (w.a == g.point && w.b != g.point) w.b else if (w.b == g.point && w.a != g.point) w.a,
    ];
    Offset? merge;
    var best = 10 / scale;
    for (final p in points) {
      final d = (p - cm).distance;
      if (d <= best) {
        merge = p;
        best = d;
      }
    }
    var p = merge ?? (_alt ? Offset(cm.dx.roundToDouble(), cm.dy.roundToDouble()) : snapPoint(cm, 5));
    double? guideX;
    double? guideY;
    if (merge == null && !_alt) {
      final tolerance = 6 / scale;
      guideX = _nearest(far.map((o) => o.dx), cm.dx, tolerance) ?? _nearest(points.map((o) => o.dx), cm.dx, tolerance);
      guideY = _nearest(far.map((o) => o.dy), cm.dy, tolerance) ?? _nearest(points.map((o) => o.dy), cm.dy, tolerance);
      p = Offset(guideX ?? p.dx, guideY ?? p.dy);
    }
    p = planPoint(p);
    _set(() {
      final moved = [
        for (final w in g.walls)
          w.copyWith(a: w.a == g.point ? p : null, b: w.b == g.point ? p : null),
      ];
      _setZoneWalls(f.zone.name, moved);
      _labelWalls = {
        for (final w in g.walls)
          if (w.a == g.point || w.b == g.point) w.key,
      };
      _guides = (x: guideX, y: guideY);
      _dirty = true;
    });
  }

  void _drawTo(_DrawGesture g, Offset cm) {
    final rect = Rect.fromPoints(g.startCm, _snap(cm));
    _set(() {
      _draft = rect;
      _measure = '${rect.width.round()} × ${rect.height.round()} cm';
    });
  }

  /// Koniec rysowania prostokąta: nowy element stały. Samo kliknięcie wstawia 2 × 0,6 m.
  void _finishDraw(_PlanFrame f, _DrawGesture g) {
    final rect = _draft;
    final zone = _zoneNow(f);
    if (rect == null || (rect.width < 10 && rect.height < 10)) {
      _addElement(zone, at: g.startCm);
    } else {
      _addElement(
        zone,
        at: rect.center,
        width: rect.width.round().clamp(5, 5000),
        height: rect.height.round().clamp(5, 5000),
      );
    }
    _set(() => _tool = _Tool.select);
  }

  void _roomTo(_PlanFrame f, _RoomGesture g, Offset cm) {
    final s = _wallPoint(f, cm, segments: false);
    final rect = Rect.fromPoints(g.startCm, s.point);
    _set(() {
      _draft = rect;
      _measure = '${metersLabel(rect.width).replaceAll(' m', '')} × ${metersLabel(rect.height)}';
      _guides = (x: s.guideX, y: s.guideY);
    });
  }

  /// Koniec rysowania pokoju: cztery połączone ściany wzdłuż prostokąta (zaznaczone, więc pokój można od razu
  /// przesunąć). Narożnik na punkcie innej ściany łączy się z nią. Pokój mniejszy niż 30 cm się nie rysuje.
  void _finishRoom(_PlanFrame f) {
    final rect = _draft;
    if (rect == null || rect.width < 30 || rect.height < 30) return;
    _remember();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final corners = [
      for (final c in [rect.topLeft, rect.topRight, rect.bottomRight, rect.bottomLeft]) planPoint(c),
    ];
    final walls = [
      for (var i = 0; i < 4; i++)
        FloorWall(
          id: null,
          draftKey: 'pokoj-$stamp-$i',
          zone: f.zone.name,
          x1Cm: corners[i].dx.round(),
          y1Cm: corners[i].dy.round(),
          x2Cm: corners[(i + 1) % 4].dx.round(),
          y2Cm: corners[(i + 1) % 4].dy.round(),
        ),
    ];
    _set(() {
      _walls = [..._walls, ...walls];
      _tidyZoneWalls(f.zone.name);
      _selection
        ..clear()
        ..addAll([
          for (final w in walls)
            if (_wallByKey(w.key) != null) w.key,
        ]);
      _tool = _Tool.select;
      _dirty = true;
    });
  }

  /// Punkt ściany albo narożnika pod kursorem: punkt połączenia ścian (do 10 px), punkt na innej ścianie
  /// (do 8 px, gdy [segments]), a poza tym od [from] kąt co 15° i długość co 5 cm (Shift: dowolny kąt), bez
  /// [from] kratka co 10 cm. Poziomo i pionowo przyciąga się też do linii innych punktów (do 6 px).
  _WallSnap _wallPoint(_PlanFrame f, Offset cm, {Offset? from, bool segments = true}) {
    final scale = f.view.scale;
    final walls = _zoneWalls(f);
    final joints = wallJoints(walls).keys.toList();

    Offset? joint;
    var best = 10 / scale;
    for (final p in joints) {
      final d = (p - cm).distance;
      if (d <= best) {
        joint = p;
        best = d;
      }
    }
    if (joint != null) return _WallSnap(joint, joint: true);

    if (segments) {
      FloorWall? hit;
      Offset? onWall;
      var bestWall = 8 / scale;
      for (final w in walls) {
        final proj = projectOnSegment(w.a, w.b, cm);
        if (proj.distance <= bestWall && proj.t > 0 && proj.t < 1) {
          hit = w;
          onWall = proj.point;
          bestWall = proj.distance;
        }
      }
      if (hit != null && onWall != null) {
        final p = planPoint(onWall);
        if (p != hit.a && p != hit.b) return _WallSnap(p, splitKey: hit.key);
      }
    }

    final tolerance = 6 / scale;
    final targets = [...joints, ?from];
    if (from != null && !_shift) {
      var p = snapAngle(from, cm);
      final v = p - from;
      double? guideX;
      double? guideY;
      // Ściana pozioma kończy się na pionie innego punktu, pionowa na jego poziomie.
      if (v.dy.abs() < 0.5 && v.dx.abs() > 0.5) {
        guideX = _nearest([for (final t in targets) if ((t.dx - from.dx).abs() > 1) t.dx], p.dx, tolerance);
        if (guideX != null) p = Offset(guideX, from.dy);
      } else if (v.dx.abs() < 0.5 && v.dy.abs() > 0.5) {
        guideY = _nearest([for (final t in targets) if ((t.dy - from.dy).abs() > 1) t.dy], p.dy, tolerance);
        if (guideY != null) p = Offset(from.dx, guideY);
      }
      return _WallSnap(planPoint(p), guideX: guideX, guideY: guideY);
    }
    final guideX = _nearest(targets.map((t) => t.dx), cm.dx, tolerance);
    final guideY = _nearest(targets.map((t) => t.dy), cm.dy, tolerance);
    final grid = from != null ? Offset(cm.dx.roundToDouble(), cm.dy.roundToDouble()) : _snap(cm);
    return _WallSnap(planPoint(Offset(guideX ?? grid.dx, guideY ?? grid.dy)), guideX: guideX, guideY: guideY);
  }

  /// Koniec rysowania ściany (Enter, Esc, dwuklik, prawy przycisk albo zamknięty pokój): powrót do zaznaczania,
  /// żeby kolejne kliknięcie nie zaczynało przypadkiem nowej ściany. Następną zaczyna W.
  void _finishWall() => _set(() {
    _wallStart = null;
    _wallChainStart = null;
    _wallStartSplit = null;
    _wallTyped = '';
    if (_tool == _Tool.wall) _tool = _Tool.select;
  });

  /// Kolejny narożnik ściany. Dwuklik kończy ścianę.
  void _wallClick(_PlanFrame f, Offset px, Offset cm) {
    final now = DateTime.now();
    final doubleClick = (px - _lastWallClickPx).distance < 6 &&
        now.difference(_lastWallClick) < const Duration(milliseconds: 350);
    _lastWallClick = now;
    _lastWallClickPx = px;
    if (doubleClick) {
      _finishWall();
      return;
    }
    final start = _wallStart;
    final s = _wallPoint(f, cm, from: start);
    if (start == null) {
      _set(() {
        _wallStart = s.point;
        _wallChainStart = s.point;
        _wallStartSplit = s.splitKey;
        _wallTyped = '';
      });
      return;
    }
    _addWallTo(f, s.point, s.splitKey);
  }

  /// Ściana od bieżącego narożnika do [point]. Koniec na środku innej ściany dzieli ją w tym miejscu, więc
  /// ściany są połączone. Powrót do pierwszego narożnika zamyka pokój i kończy rysowanie.
  void _addWallTo(_PlanFrame f, Offset point, String? splitKey) {
    final start = _wallStart;
    if (start == null || (point - start).distance < 5) return;
    _remember();
    final zone = f.zone.name;
    final wall = FloorWall(
      id: null,
      draftKey: 'sciana-${DateTime.now().microsecondsSinceEpoch}',
      zone: zone,
      x1Cm: start.dx.round(),
      y1Cm: start.dy.round(),
      x2Cm: point.dx.round(),
      y2Cm: point.dy.round(),
    );
    final closed = point == _wallChainStart;
    _set(() {
      if (_wallStartSplit != null) _splitWallAt(zone, start);
      if (splitKey != null) _splitWallAt(zone, point);
      _wallStartSplit = null;
      _walls = [..._walls, wall];
      _tidyZoneWalls(zone);
      _wallStart = point;
      _wallTyped = '';
      _selection.clear();
      _dirty = true;
    });
    if (closed) _finishWall();
  }

  /// Ściana z wpisanej długości (cyfry i Enter podczas rysowania), w kierunku kursora.
  void _applyTypedLength(_PlanFrame f) {
    final start = _wallStart;
    final length = parseLengthCm(_wallTyped);
    if (start == null || length == null || length < 5 || length > 2 * planLimitCm) {
      _set(() => _wallTyped = '');
      return;
    }
    var dir = const Offset(1, 0);
    if (_pointerPx case final px?) {
      final v = _wallPoint(f, f.view.toCm(px), from: start, segments: false).point - start;
      if (v.distance > 0.5) dir = v / v.distance;
    }
    _addWallTo(f, planPoint(start + dir * length), null);
  }

  /// Dzieli ścianę strefy, na której leży [p] (nie na jej końcu): dwie ściany połączone w [p].
  void _splitWallAt(String zone, Offset p) {
    for (final w in _walls) {
      if (w.zone != zone || w.a == p || w.b == p) continue;
      final proj = projectOnSegment(w.a, w.b, p);
      if (proj.distance > 1.5 || proj.t <= 0 || proj.t >= 1) continue;
      final rest = FloorWall(
        id: null,
        draftKey: 'sciana-${DateTime.now().microsecondsSinceEpoch}-podzial',
        zone: zone,
        x1Cm: p.dx.round(),
        y1Cm: p.dy.round(),
        x2Cm: w.x2Cm,
        y2Cm: w.y2Cm,
        thicknessCm: w.thicknessCm,
      );
      _walls = [
        for (final o in _walls)
          if (o.key == w.key) o.copyWith(b: p) else o,
        rest,
      ];
      return;
    }
  }

  /// Ustawianie skali podkładu: dwa kliknięcia na odcinku o znanej długości (na przykład wzdłuż ściany na planie),
  /// potem jego prawdziwa długość. Podkład rośnie albo maleje wokół pierwszego punktu.
  Future<void> _calibrateClick(_PlanFrame f, Offset cm) async {
    final start = _calibrateStart;
    final p = _calibratePoint(cm);
    if (start == null) {
      _set(() => _calibrateStart = p);
      return;
    }
    final measured = (p - start).distance;
    if (measured < 1) return;
    _set(() => _calibrateEnd = p);
    final text = await _askText(
      context,
      title: 'Ustaw skalę planu',
      label: 'Prawdziwa długość odcinka, np. 350 cm albo 3,5 m',
      action: 'Ustaw skalę',
    );
    if (!mounted) return;
    _set(() {
      _calibrateStart = null;
      _calibrateEnd = null;
    });
    if (text == null) return;
    final length = parseLengthCm(text);
    final zone = _zoneNow(f);
    final plan = zone.plan;
    if (length == null || length < 10 || plan == null) {
      showMessage(context, 'Podaj długość odcinka, na przykład 350 cm albo 3,5 m.');
      return;
    }
    final k = length / measured;
    final scaled = plan.copyWith(
      xCm: start.dx + (plan.xCm - start.dx) * k,
      yCm: start.dy + (plan.yCm - start.dy) * k,
      widthCm: plan.widthCm * k,
      heightCm: plan.heightCm * k,
    );
    if (scaled.widthCm > 40000 || scaled.heightCm > 40000 || scaled.widthCm < 10 || scaled.heightCm < 10) {
      showMessage(context, 'Ten odcinek dałby plan większy niż 400 m albo mniejszy niż 10 cm. Zmierz inny odcinek.');
      return;
    }
    _updateZone(zone, zone.copyWith(plan: scaled));
    _set(() => _calibrating = false);
    showMessage(context, 'Skala ustawiona. Odcinek ma teraz ${metersLabel(length)}.');
  }

  /// Punkt odcinka skali: dowolny, z Shift poziomo albo pionowo od pierwszego punktu.
  Offset _calibratePoint(Offset cm) {
    final start = _calibrateStart;
    if (start == null || !_shift) return cm;
    final v = cm - start;
    return v.dx.abs() >= v.dy.abs() ? Offset(cm.dx, start.dy) : Offset(start.dx, cm.dy);
  }

  void _planMoveTo(_PlanFrame f, _PlanMoveGesture g, Offset cm) {
    final zone = _zoneNow(f);
    final plan = zone.plan;
    if (plan == null) return;
    final p = g.planStart + (cm - g.startCm);
    _set(() {
      _zones = [
        for (final z in _zones)
          if (z.name == zone.name)
            z.copyWith(
              plan: plan.copyWith(
                xCm: p.dx.roundToDouble().clamp(-20000, 20000),
                yCm: p.dy.roundToDouble().clamp(-20000, 20000),
              ),
            )
          else
            z,
      ];
      _cursor = SystemMouseCursors.grabbing;
      _dirty = true;
    });
  }

  /// Koniec ustawiania skali i przesuwania podkładu.
  void _stopPlanModes() => _set(() {
    _calibrating = false;
    _calibrateStart = null;
    _calibrateEnd = null;
    _movingPlan = false;
  });

  /// Menu pod prawym przyciskiem: na obiekcie (zaznacza go, jeśli nie był zaznaczony) duplikowanie, obrót
  /// o 90°, podział ściany, kopiowanie i usuwanie, a na pustym miejscu wklejanie, zaznaczanie wszystkiego
  /// i dopasowanie widoku.
  Future<void> _contextMenu(_PlanFrame f, Offset global, Offset cm) async {
    final hit = _hitItem(f, cm);
    if (hit != null && !_selection.contains(_keyOf(hit))) _set(() => _select(_keyOf(hit)));
    final onItems = hit != null && _selection.isNotEmpty;
    final onlyWalls = _selectedItems().isEmpty;
    final wall = hit is FloorWall && _selection.length == 1 ? hit : null;
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final at = overlay.globalToLocal(global);
    final text = Theme.of(context).textTheme;

    PopupMenuItem<_MenuAction> item(_MenuAction value, AppIconData icon, String label, String? shortcut,
        {bool enabled = true, bool danger = false}) {
      final color = !enabled ? AppColors.textDisabled : (danger ? AppColors.error : AppColors.text);
      return PopupMenuItem(
        value: value,
        enabled: enabled,
        height: 40,
        child: Row(
          children: [
            Glyph(icon, size: 16, color: color),
            const SizedBox(width: 12),
            Expanded(child: Text(label, style: text.labelLarge?.copyWith(color: color))),
            if (shortcut != null)
              Text(shortcut, style: text.labelMedium?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular)),
          ],
        ),
      );
    }

    final choice = await showMenu<_MenuAction>(
      context: context,
      position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
      color: AppColors.surface,
      constraints: const BoxConstraints(minWidth: 240),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: AppColors.ring),
      ),
      items: onItems
          ? [
              item(_MenuAction.duplicate, AppIcons.copy, 'Duplikuj', 'Ctrl+D'),
              if (!onlyWalls) item(_MenuAction.rotate, AppIcons.refresh, 'Obróć o 90°', null),
              if (wall != null) item(_MenuAction.split, AppIcons.arrowsSplit, 'Podziel ścianę tutaj', null),
              item(_MenuAction.copy, AppIcons.clipboardText, 'Kopiuj', 'Ctrl+C'),
              const PopupMenuDivider(),
              item(
                _MenuAction.delete,
                AppIcons.trash,
                _selection.length > 1 ? 'Usuń zaznaczone (${_selection.length})' : 'Usuń',
                'Delete',
                danger: true,
              ),
            ]
          : [
              item(_MenuAction.paste, AppIcons.clipboardText, 'Wklej', 'Ctrl+V', enabled: _clipboard.isNotEmpty),
              item(_MenuAction.selectAll, AppIcons.cursor, 'Zaznacz wszystko', 'Ctrl+A'),
              item(_MenuAction.fit, AppIcons.cornersOut, 'Dopasuj widok', 'Ctrl+0'),
            ],
    );
    if (choice == null || !mounted) return;
    final zone = _zoneNow(f);
    switch (choice) {
      case _MenuAction.duplicate:
        _paste(_selectedObjects(), zone);
      case _MenuAction.rotate:
        _rotateSelection(90);
      case _MenuAction.split:
        if (wall != null) {
          final p = planPoint(projectOnSegment(wall.a, wall.b, cm).point);
          _remember();
          _set(() {
            _splitWallAt(zone.name, p);
            _dirty = true;
          });
        }
      case _MenuAction.copy:
        _copy();
      case _MenuAction.delete:
        await _deleteSelection();
      case _MenuAction.paste:
        _paste(_clipboard, zone);
      case _MenuAction.selectAll:
        _selectAll();
      case _MenuAction.fit:
        _fit();
    }
    _canvasFocus.requestFocus();
  }

  void _setTool(_PlanFrame f, _Tool tool) {
    _set(() {
      _tool = tool;
      _wallStart = null;
      _wallChainStart = null;
      _wallStartSplit = null;
      _wallTyped = '';
      _calibrating = false;
      _calibrateStart = null;
      _movingPlan = false;
    });
    if (_pointerPx case final px?) _hover(f, px);
  }

  /// Esc: kasuje wpisaną długość, przerywa rysowanie (ściana wraca też do zaznaczania), ustawianie skali
  /// i przesuwanie podkładu, potem wraca do zaznaczania, a na końcu odznacza.
  void _escape() {
    _set(() {
      if (_wallTyped.isNotEmpty) {
        _wallTyped = '';
      } else if (_gesture is _DrawGesture || _gesture is _RoomGesture) {
        _gesture = null;
        _draft = null;
        _measure = null;
      } else if (_wallStart != null) {
        _wallStart = null;
        _wallChainStart = null;
        _wallStartSplit = null;
        _tool = _Tool.select;
      } else if (_calibrating || _movingPlan) {
        _calibrating = false;
        _calibrateStart = null;
        _calibrateEnd = null;
        _movingPlan = false;
      } else if (_tool != _Tool.select) {
        _tool = _Tool.select;
      } else {
        _selection.clear();
      }
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final f = _frame;
    if (f == null) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space) {
      // Przytrzymana spacja przesuwa widok jak rączka.
      final down = event is! KeyUpEvent;
      if (down != _spaceDown) {
        _set(() {
          _spaceDown = down;
          _cursor = down ? SystemMouseCursors.grab : MouseCursor.defer;
        });
        if (!down && _pointerPx != null) _hover(f, _pointerPx!);
      }
      return KeyEventResult.handled;
    }
    // Skróty z Ctrl obsługuje CallbackShortcuts nad planem.
    if (event is KeyUpEvent || _ctrl) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.escape) {
      _escape();
      return KeyEventResult.handled;
    }
    if (!f.editing) return KeyEventResult.ignored;
    // Podczas rysowania ściany cyfry wpisują jej długość (350 to centymetry, 3,5 to metry), Enter ją stawia.
    if (_wallStart != null) {
      final ch = event.character;
      if (ch != null && RegExp(r'^[0-9.,]$').hasMatch(ch)) {
        if (_wallTyped.length < 8) _set(() => _wallTyped += ch);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.backspace && _wallTyped.isNotEmpty) {
        _set(() => _wallTyped = _wallTyped.substring(0, _wallTyped.length - 1));
        return KeyEventResult.handled;
      }
      if ((key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) && _wallTyped.isNotEmpty) {
        _applyTypedLength(f);
        return KeyEventResult.handled;
      }
    }
    final zone = _zoneNow(f);
    final step = _shift ? 50.0 : (_alt ? 1.0 : 10.0);
    final first = event is KeyDownEvent;
    switch (key) {
      case LogicalKeyboardKey.arrowLeft:
        _nudge(zone, Offset(-step, 0));
      case LogicalKeyboardKey.arrowRight:
        _nudge(zone, Offset(step, 0));
      case LogicalKeyboardKey.arrowUp:
        _nudge(zone, Offset(0, -step));
      case LogicalKeyboardKey.arrowDown:
        _nudge(zone, Offset(0, step));
      case LogicalKeyboardKey.delete || LogicalKeyboardKey.backspace:
        if (first) _deleteSelection();
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        _finishWall();
      case LogicalKeyboardKey.keyV || LogicalKeyboardKey.keyS:
        _setTool(f, _Tool.select);
      case LogicalKeyboardKey.keyH:
        _setTool(f, _Tool.pan);
      case LogicalKeyboardKey.keyW:
        _setTool(f, _Tool.wall);
      case LogicalKeyboardKey.keyP:
        _setTool(f, _Tool.room);
      case LogicalKeyboardKey.keyR:
        _setTool(f, _Tool.element);
      case LogicalKeyboardKey.keyT:
        _setTool(f, _Tool.table);
      case LogicalKeyboardKey.keyM:
        _setTool(f, _Tool.seat);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Obiekt z panelu „Dodaj na plan” upuszczony na plan, na kratce co 10 cm.
  void _dropPreset(_Preset preset, Offset global) {
    final f = _frame;
    final box = _planKey.currentContext?.findRenderObject() as RenderBox?;
    if (f == null || box == null) return;
    final cm = _snap(f.view.toCm(box.globalToLocal(global)));
    _addPreset(preset, _zoneNow(f), at: cm);
  }

  _PlanOverlay _overlay(FloorZone zone, PlanView view, bool editing) {
    final f = _frame;
    final pointer = _pointerPx;
    final wallStart = editing && _tool == _Tool.wall ? _wallStart : null;
    final drawing = editing && _gesture == null && !_calibrating && !_movingPlan;
    // Podgląd przyciągania: rysowana ściana, a przed pierwszym kliknięciem ściany albo pokoju sam punkt.
    _WallSnap? snap;
    if (drawing && f != null && pointer != null && (_tool == _Tool.wall || _tool == _Tool.room)) {
      snap = _wallPoint(f, view.toCm(pointer), from: wallStart, segments: _tool == _Tool.wall);
    }
    if (_gesture is _RoomGesture && f != null && pointer != null) {
      snap = _wallPoint(f, view.toCm(pointer), segments: false);
    }
    final wallEnd = wallStart != null ? snap?.point : null;
    Rect? group;
    if (editing && _selection.length > 1) {
      final boxes = [
        for (final item in _selectedItems()) PlanBox.of(item).bounds,
        for (final w in _selectedWalls()) wallBounds(w),
      ];
      if (boxes.isNotEmpty) group = boxes.reduce((a, b) => a.expandToInclude(b));
    }
    final zoneWalls = f == null ? const <FloorWall>[] : _zoneWalls(f);
    final selectedWall = _selectedKey == null ? null : _wallByKey(_selectedKey!);
    final labels = [
      for (final w in zoneWalls)
        if (_labelWalls.contains(w.key) || (selectedWall?.key == w.key && _gesture is! _MoveGesture)) w,
    ];
    String? measure = _measure;
    if (wallStart != null && wallEnd != null) {
      measure = _wallTyped.isNotEmpty
          ? '${_wallTyped.replaceAll('.', ',')} ${_wallTyped.contains(RegExp('[.,]')) ? 'm' : 'cm'} · Enter'
          : metersLabel((wallEnd - wallStart).distance);
    }
    final calibrateFrom = editing && _calibrating ? _calibrateStart : null;
    final calibrateTo = calibrateFrom == null
        ? null
        : (_calibrateEnd ?? (pointer == null ? null : _calibratePoint(view.toCm(pointer))));
    if (calibrateFrom != null && calibrateTo != null) {
      measure = '${metersLabel((calibrateTo - calibrateFrom).distance)} na planie';
    }
    final guides = snap != null && _gesture is! _JointGesture ? (x: snap.guideX, y: snap.guideY) : _guides;
    return _PlanOverlay(
      view: view,
      handles: f == null ? const [] : _handles(f),
      group: group,
      band: _band,
      guides: guides,
      guideLines: _guideLines,
      draft: _draft,
      wallStart: wallStart,
      wallEnd: wallEnd,
      wallThickness: wallThicknessCm.toDouble(),
      joints: editing && (_tool == _Tool.wall || _tool == _Tool.room) ? wallJoints(zoneWalls).keys.toList() : const [],
      snapJoint: snap != null && snap.joint ? snap.point : null,
      snapWall: snap?.splitKey != null ? snap!.point : null,
      hoverJoint: editing && _tool == _Tool.select && _gesture == null ? _hoverJoint : null,
      labels: labels,
      calibrateFrom: calibrateFrom,
      calibrateTo: calibrateTo,
      measure: measure,
      pointer: pointer,
      accent: AppColors.accent,
      surface: AppColors.surface,
      muted: AppColors.textMuted,
      ring: AppColors.ring,
      label: Theme.of(context).textTheme.labelMedium!.copyWith(
        color: AppColors.text,
        fontFeatures: _tabular,
      ),
    );
  }
}

/// Wszystko, co edytor rysuje nad planem: uchwyty, punkty ścian, ramka zaznaczania, linie prowadzące,
/// rysowana ściana albo prostokąt, długości ścian, odcinek skali i wymiar przy kursorze.
class _PlanOverlay extends CustomPainter {
  _PlanOverlay({
    required this.view,
    required this.handles,
    required this.group,
    required this.band,
    required this.guides,
    required this.guideLines,
    required this.draft,
    required this.wallStart,
    required this.wallEnd,
    required this.wallThickness,
    required this.joints,
    required this.snapJoint,
    required this.snapWall,
    required this.hoverJoint,
    required this.labels,
    required this.calibrateFrom,
    required this.calibrateTo,
    required this.measure,
    required this.pointer,
    required this.accent,
    required this.surface,
    required this.muted,
    required this.ring,
    required this.label,
  });

  final PlanView view;
  final List<_Handle> handles;
  final Rect? group;
  final Rect? band;
  final ({double? x, double? y}) guides;

  /// Krótkie linie pomocnicze (cm), np. krzesło wyrównane do osi stolika albo do innego krzesła.
  final List<(Offset, Offset)> guideLines;
  final Rect? draft;
  final Offset? wallStart;
  final Offset? wallEnd;
  final double wallThickness;

  /// Punkty połączeń ścian strefy (cm), widoczne przy rysowaniu ścian i pokoi.
  final List<Offset> joints;

  /// Kursor przyciągnięty do punktu połączenia albo do środka innej ściany (cm).
  final Offset? snapJoint;
  final Offset? snapWall;

  /// Punkt ściany pod kursorem przy zaznaczaniu (można go przeciągnąć).
  final Offset? hoverJoint;

  /// Ściany z podpisem długości: zaznaczona i te przy przeciąganym punkcie.
  final List<FloorWall> labels;
  final Offset? calibrateFrom;
  final Offset? calibrateTo;
  final String? measure;
  final Offset? pointer;
  final Color accent;
  final Color surface;
  final Color muted;
  final Color ring;
  final TextStyle label;

  Rect _screen(Rect cm) => Rect.fromPoints(view.toScreen(cm.topLeft), view.toScreen(cm.bottomRight));

  /// Podpis w zaokrąglonej ramce na środku [center].
  void _tag(Canvas canvas, String text, Offset center, {Color? border}) {
    final tp = TextPainter(text: TextSpan(text: text, style: label), textDirection: TextDirection.ltr)..layout();
    final box = RRect.fromRectAndRadius(
      Rect.fromCenter(center: center, width: tp.width + 12, height: tp.height + 6),
      const Radius.circular(7),
    );
    canvas
      ..drawRRect(box, Paint()..color = surface)
      ..drawRRect(
        box,
        Paint()
          ..color = border ?? ring
          ..style = PaintingStyle.stroke,
      );
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = accent
      ..strokeWidth = 1;
    final stroke = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final fill = Paint()..color = surface;

    if (guides.x case final x?) {
      final sx = view.toScreen(Offset(x, 0)).dx;
      canvas.drawLine(Offset(sx, 0), Offset(sx, size.height), line);
    }
    if (guides.y case final y?) {
      final sy = view.toScreen(Offset(0, y)).dy;
      canvas.drawLine(Offset(0, sy), Offset(size.width, sy), line);
    }
    for (final (a, b) in guideLines) {
      final sa = view.toScreen(a);
      final sb = view.toScreen(b);
      canvas
        ..drawLine(sa, sb, line)
        ..drawCircle(sa, 2, Paint()..color = accent)
        ..drawCircle(sb, 2, Paint()..color = accent);
    }

    if (band case final b?) {
      final r = _screen(b);
      canvas
        ..drawRect(r, Paint()..color = accent.withValues(alpha: 0.08))
        ..drawRect(
          r,
          Paint()
            ..color = accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
    }

    if (group case final g?) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(_screen(g).inflate(8), const Radius.circular(6)),
        Paint()
          ..color = accent.withValues(alpha: 0.6)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }

    if (draft case final d?) {
      final r = _screen(d);
      canvas
        ..drawRect(r, Paint()..color = accent.withValues(alpha: 0.15))
        ..drawRect(r, stroke);
    }

    for (final j in joints) {
      final p = view.toScreen(j);
      canvas
        ..drawCircle(p, 3.5, fill)
        ..drawCircle(
          p,
          3.5,
          Paint()
            ..color = muted
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
    }

    if (wallStart case final start?) {
      final a = view.toScreen(start);
      if (wallEnd case final end?) {
        canvas.drawLine(
          a,
          view.toScreen(end),
          Paint()
            ..color = accent.withValues(alpha: 0.55)
            ..strokeWidth = math.max(3, wallThickness * view.scale)
            ..strokeCap = StrokeCap.butt,
        );
      }
      canvas.drawCircle(a, 4, Paint()..color = accent);
    }

    if (snapJoint case final j?) {
      canvas.drawCircle(view.toScreen(j), 7, stroke);
    } else if (snapWall case final w?) {
      final p = view.toScreen(w);
      canvas.drawRect(Rect.fromCenter(center: p, width: 9, height: 9), stroke);
    }

    if (hoverJoint case final j?) {
      final p = view.toScreen(j);
      canvas
        ..drawCircle(p, 6, fill)
        ..drawCircle(p, 6, stroke);
    }

    if ((calibrateFrom, calibrateTo) case (final from?, final to?)) {
      final a = view.toScreen(from);
      final b = view.toScreen(to);
      canvas
        ..drawLine(
          a,
          b,
          Paint()
            ..color = accent
            ..strokeWidth = 2,
        )
        ..drawCircle(a, 5, Paint()..color = accent)
        ..drawCircle(b, 5, Paint()..color = accent);
    } else if (calibrateFrom case final from?) {
      canvas.drawCircle(view.toScreen(from), 5, Paint()..color = accent);
    }

    for (final w in labels) {
      if (w.length < 1) continue;
      final mid = view.toScreen((w.a + w.b) / 2);
      final dir = (w.b - w.a) / w.length;
      // Podpis obok ściany, po jej lewej stronie na ekranie albo nad poziomą.
      var normal = Offset(-dir.dy, dir.dx);
      if (normal.dy > 0 || (normal.dy == 0 && normal.dx > 0)) normal = -normal;
      final offset = w.thicknessCm / 2 * view.scale + 14;
      _tag(canvas, metersLabel(w.length), mid + normal * offset);
    }

    for (final h in handles) {
      if (h.chair != null) continue; // Krzesła obrysowuje FloorCanvas.
      if (h.joint != null) {
        canvas
          ..drawCircle(h.px, 6, fill)
          ..drawCircle(h.px, 6, stroke);
        continue;
      }
      if (h.rotate) {
        if (h.from case final from?) canvas.drawLine(from, h.px, line);
        canvas
          ..drawCircle(h.px, 6, fill)
          ..drawCircle(h.px, 6, stroke);
        continue;
      }
      final r = Rect.fromCenter(center: h.px, width: 9, height: 9);
      canvas
        ..drawRect(r, fill)
        ..drawRect(r, stroke);
    }

    if ((measure, pointer) case (final text?, final at?)) {
      final tp = TextPainter(
        text: TextSpan(text: text, style: label),
        textDirection: TextDirection.ltr,
      )..layout();
      final box = RRect.fromRectAndRadius(
        Rect.fromLTWH(at.dx + 16, at.dy + 16, tp.width + 14, tp.height + 8),
        const Radius.circular(8),
      );
      canvas
        ..drawRRect(box, fill)
        ..drawRRect(
          box,
          Paint()
            ..color = ring
            ..style = PaintingStyle.stroke,
        );
      tp.paint(canvas, Offset(at.dx + 23, at.dy + 20));
    }
  }

  @override
  bool shouldRepaint(covariant _PlanOverlay old) => true;
}
