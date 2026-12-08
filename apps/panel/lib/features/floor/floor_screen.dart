import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/models.dart';
import '../../data/providers.dart';
import '../../shared/panel_select.dart';
import '../../shared/panel_widgets.dart';
import '../reservations/reservations_screen.dart' show StatusPill;
import 'floor_canvas.dart';
import 'floor_plan_file.dart';
import 'plan_geometry.dart';

part 'floor_plan_input.dart';

const _tabular = [FontFeature.tabularFigures()];

enum _Mode { live, edit }

/// Narzędzia edytora na pasku pod planem, jak w UniFi Design Center. Litera to skrót klawiszowy.
enum _Tool {
  select(AppIcons.cursor, 'Zaznacz', 'V'),
  pan(AppIcons.move, 'Przesuń widok', 'H'),
  wall(AppIcons.wall, 'Ściana', 'W'),
  room(AppIcons.blueprint, 'Pokój', 'P'),
  element(AppIcons.rectangle, 'Element stały', 'R'),
  table(AppIcons.diningTable, 'Stolik', 'T'),
  seat(AppIcons.circle, 'Miejsce', 'M');

  const _Tool(this.icon, this.label, this.shortcut);

  final AppIconData icon;
  final String label;
  final String shortcut;

  /// Podpowiedź nad paskiem, gdy narzędzie jest wybrane.
  String? get hint => switch (this) {
    _Tool.select =>
      'Przeciągnij puste miejsce, żeby przesunąć widok, z Shift: zaznacz kilka. Narożnik ściany przeciągasz za punkt.',
    _Tool.pan => 'Przeciągnij, żeby przesunąć widok. Kółko myszy przybliża.',
    _Tool.wall =>
      'Klikaj kolejne narożniki albo wpisz długość i Enter. Esc, dwuklik albo prawy przycisk kończy, Shift: dowolny kąt.',
    _Tool.room => 'Przeciągnij od narożnika do narożnika: pokój z czterech połączonych ścian.',
    _Tool.element => 'Przeciągnij, żeby narysować prostokąt. Samo kliknięcie wstawia 2 × 0,6 m.',
    _Tool.table => 'Kliknij na planie, żeby postawić stolik 4-osobowy.',
    _Tool.seat => 'Kliknij na planie, żeby postawić miejsce, na przykład hoker przy barze.',
  };
}

enum _PresetKind { table, seat, element }

/// Gotowy obiekt z panelu „Dodaj na plan”. Przeciąga się go na plan jak urządzenia w UniFi Design Center
/// albo klika, żeby stanął na środku widoku.
class _Preset {
  const _Preset(
    this.label, {
    this.kind = _PresetKind.table,
    this.width = 120,
    this.height = 80,
    this.seats = 4,
    this.shape = TableShape.rect,
  });

  final String label;
  final _PresetKind kind;
  final int width;
  final int height;
  final int seats;
  final TableShape shape;

  String get size => shape == TableShape.round ? 'Ø $width cm' : '$width × $height cm';

  /// Stolik do podglądu, z krzesłami w automatycznym rozstawieniu.
  DiningTable get sample => DiningTable(
    id: null,
    label: '',
    kind: kind == _PresetKind.seat ? TableKind.seat : TableKind.table,
    seats: seats,
    widthCm: width,
    heightCm: height,
    zone: '',
    priority: 0,
    active: true,
    xCm: 0,
    yCm: 0,
    rotation: 0,
    shape: shape,
  );
}

const _presets = [
  _Preset('Stolik 2-os.', width: 70, height: 70, seats: 2),
  _Preset('Stolik 4-os.'),
  _Preset('Stolik 6-os.', width: 180, height: 80, seats: 6),
  _Preset('Okrągły 4-os.', width: 100, height: 100, shape: TableShape.round),
  _Preset('Miejsce', kind: _PresetKind.seat, width: 45, height: 45, seats: 1, shape: TableShape.round),
  _Preset('Element stały', kind: _PresetKind.element, width: 200, height: 60),
];

/// Szerokość pływającego panelu po prawej stronie planu.
const _panelWidth = 320.0;

/// Wyrównanie zaznaczonych obiektów do krawędzi albo środka ich wspólnego obrysu.
enum _Align { left, centerX, right, top, centerY, bottom }

/// Czy w Edycji sali są niezapisane zmiany. Czyta to router przy wyjściu z sekcji.
bool _floorUnsaved = false;

/// Pyta o odrzucenie zmian, gdy obsługa wychodzi z Edycji sali bez zapisu.
Future<bool> confirmLeaveFloor(BuildContext context) async {
  if (!_floorUnsaved) return true;
  final ok = await confirm(
    context,
    title: 'Wyjść bez zapisu?',
    message: 'Układ sali ma niezapisane zmiany. Po wyjściu przepadną.',
    action: 'Wyjdź bez zapisu',
    destructive: true,
  );
  if (ok) _floorUnsaved = false;
  return ok;
}

class FloorScreen extends ConsumerStatefulWidget {
  const FloorScreen({super.key});

  @override
  ConsumerState<FloorScreen> createState() => _FloorScreenState();
}

class _FloorScreenState extends ConsumerState<FloorScreen> {
  _Mode _mode = _Mode.live;
  String? _zoneName;

  /// Zaznaczone stoliki i elementy (klucze). Na żywo najwyżej jeden stolik.
  final Set<String> _selection = {};

  /// Zaznaczony obiekt, gdy zaznaczony jest dokładnie jeden.
  String? get _selectedKey => _selection.length == 1 ? _selection.first : null;

  void _select(String? key) {
    _selection.clear();
    if (key != null) _selection.add(key);
  }

  // Podgląd na żywo: godzina, dla której pokazujemy zajętość.
  DateTime _now = DateTime.now();
  Timer? _clock;

  // Edycja: kopia robocza układu.
  List<FloorZone> _zones = [];
  List<DiningTable> _tables = [];
  List<FloorElement> _elements = [];
  List<FloorWall> _walls = [];
  final List<String> _deletedTables = [];
  final List<String> _deletedElements = [];
  final List<String> _deletedWalls = [];
  final List<String> _deletedZones = [];
  bool _dirty = false;
  bool _saving = false;

  /// Kopia robocza wczyta się z bazy, gdy dane skończą się ładować (po zapisie albo „Odrzuć zmiany”).
  bool _reload = false;

  // Schowek edytora: skopiowane stoliki, miejsca i elementy stałe.
  List<Object> _clipboard = const [];

  // Skróty działają, gdy fokus jest na planie, a nie w polu tekstowym.
  final _canvasFocus = FocusNode(debugLabel: 'plan sali');

  // Historia zmian do cofania (Ctrl+Z) i ponawiania (Ctrl+Shift+Z). Każdy wpis to stan układu sprzed zmiany.
  final List<_Snapshot> _history = [];
  final List<_Snapshot> _future = [];
  String? _lastAction;
  DateTime _lastActionAt = DateTime(0);

  // Zmienia się po cofnięciu, żeby panele boczne wczytały pola od nowa.
  int _undoGeneration = 0;

  // Widok planu i obsługa myszy, dotyku i klawiatury na planie (floor_plan_input.dart).
  final _planKey = GlobalKey(debugLabel: 'plan sali');
  PlanView? _view;
  String? _viewZone;
  Rect _viewArea = Rect.zero;

  /// Obsługa przybliżyła albo przesunęła widok: zmiana rozmiaru okna już go nie dopasowuje.
  bool _viewTouched = false;
  _PlanFrame? _frame;
  _Tool _tool = _Tool.select;
  bool _spaceDown = false;
  String? _hoverKey;
  MouseCursor _cursor = MouseCursor.defer;
  _Gesture? _gesture;
  Offset? _pointerPx;
  Offset? _wallStart;

  /// Pierwszy narożnik rysowanej ściany: powrót do niego zamyka pokój.
  Offset? _wallChainStart;

  /// Ściana, na której środku zaczęto rysować: dzieli się, gdy powstanie pierwsza nowa ściana.
  String? _wallStartSplit;

  /// Długość wpisywana z klawiatury podczas rysowania ściany.
  String _wallTyped = '';

  /// Punkt ściany pod kursorem (można go przeciągnąć) i ściany z podpisem długości.
  Offset? _hoverJoint;
  Set<String> _labelWalls = const {};

  /// Podkład: ustawianie skali (dwa punkty i długość), przesuwanie, ukrycie na czas pracy i wysyłanie pliku.
  bool _calibrating = false;
  Offset? _calibrateStart;
  Offset? _calibrateEnd;
  bool _movingPlan = false;
  bool _planHidden = false;
  bool _uploadingPlan = false;
  DateTime _lastWallClick = DateTime(0);
  Offset _lastWallClickPx = Offset.zero;
  final Map<int, Offset> _touches = {};
  double _panZoomScale = 1;
  ({double? x, double? y}) _guides = (x: null, y: null);

  /// Linie pomocnicze krzesła przestawianego przy stoliku (cm).
  List<(Offset, Offset)> _guideLines = const [];
  Rect? _band;
  Rect? _draft;
  String? _measure;

  /// setState dla obsługi planu w floor_plan_input.dart.
  void _set(VoidCallback fn) => setState(fn);

  _Snapshot _snapshot() => _Snapshot(
    zones: _zones,
    tables: _tables,
    elements: _elements,
    walls: _walls,
    deletedTables: [..._deletedTables],
    deletedElements: [..._deletedElements],
    deletedWalls: [..._deletedWalls],
    deletedZones: [..._deletedZones],
    dirty: _dirty,
    zoneName: _zoneName,
  );

  /// Zapamiętuje stan przed zmianą. Szybkie zmiany tego samego elementu,
  /// na przykład pisanie numeru albo strzałki, tworzą jeden krok. Nowa zmiana kasuje „Ponów”.
  void _remember([String? action]) {
    final now = DateTime.now();
    final sameGesture = action != null &&
        action == _lastAction &&
        now.difference(_lastActionAt) < const Duration(milliseconds: 800);
    _lastAction = action;
    _lastActionAt = now;
    _future.clear();
    if (sameGesture) return;
    _history.add(_snapshot());
    if (_history.length > 100) _history.removeAt(0);
  }

  void _restore(_Snapshot s) {
    _zones = s.zones;
    _tables = s.tables;
    _elements = s.elements;
    _walls = s.walls;
    _deletedTables
      ..clear()
      ..addAll(s.deletedTables);
    _deletedElements
      ..clear()
      ..addAll(s.deletedElements);
    _deletedWalls
      ..clear()
      ..addAll(s.deletedWalls);
    _deletedZones
      ..clear()
      ..addAll(s.deletedZones);
    _dirty = s.dirty;
    _zoneName = s.zoneName;
    _lastAction = null;
    _undoGeneration++;
    _selection.removeWhere(
      (key) =>
          !_tables.any((t) => FloorCanvas.keyOf(t) == key) &&
          !_elements.any((e) => e.key == key) &&
          !_walls.any((w) => w.key == key),
    );
  }

  void _undo() {
    if (_mode != _Mode.edit || _history.isEmpty) return;
    setState(() {
      _future.add(_snapshot());
      _restore(_history.removeLast());
    });
  }

  void _redo() {
    if (_mode != _Mode.edit || _future.isEmpty) return;
    setState(() {
      _history.add(_snapshot());
      _restore(_future.removeLast());
    });
  }

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _floorUnsaved = false;
    _clock?.cancel();
    _canvasFocus.dispose();
    super.dispose();
  }

  DateTime get _viewTime => _now;

  /// Powrót do zwykłego zaznaczania, bez rozpoczętej ściany i gestu.
  void _resetTools() {
    _tool = _Tool.select;
    _wallStart = null;
    _wallChainStart = null;
    _wallStartSplit = null;
    _wallTyped = '';
    _calibrating = false;
    _calibrateStart = null;
    _calibrateEnd = null;
    _movingPlan = false;
    _labelWalls = const {};
    _hoverJoint = null;
    _gesture = null;
    _band = null;
    _draft = null;
    _measure = null;
    _guides = (x: null, y: null);
    _guideLines = const [];
  }

  /// Kopia robocza układu z bazy. Kierownik edytuje od razu (od 2.11.2026, bez „Edytuj układ”), więc wczytuje
  /// się w build: na start, po zapisie i po „Odrzuć zmiany”. Widok i wybrana strefa zostają.
  void _loadDraft(
    List<FloorZone> zones,
    List<DiningTable> tables,
    List<FloorElement> elements,
    List<FloorWall> walls,
  ) {
    _zones = orderedZones(zones, tables);
    _tables = [...tables];
    _elements = [...elements];
    _walls = [...walls];
    _deletedTables.clear();
    _deletedElements.clear();
    _deletedWalls.clear();
    _deletedZones.clear();
    _history.clear();
    _future.clear();
    _lastAction = null;
    _dirty = false;
    _reload = false;
    _mode = _Mode.edit;
    _selection.clear();
    _resetTools();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _canvasFocus.requestFocus();
    });
  }

  /// „Odrzuć zmiany”: po potwierdzeniu kopia robocza wraca do układu z bazy.
  Future<void> _discard() async {
    if (!_dirty) return;
    final ok = await confirm(
      context,
      title: 'Odrzucić zmiany?',
      message: 'Niezapisane zmiany w układzie sali zostaną utracone.',
      action: 'Odrzuć',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _reload = true);
  }

  /// Zmiana stolika z panelu po prawej. Nie zmienia zaznaczenia: pole zatwierdzone przy wyjściu z niego
  /// (kliknięcie innego stolika) nie może zabrać zaznaczenia z powrotem.
  void _update(DiningTable table, DiningTable Function(DiningTable) change) {
    final key = FloorCanvas.keyOf(table);
    _remember('stolik-$key');
    setState(() {
      DiningTable? changed;
      _tables = [
        for (final t in _tables)
          if (FloorCanvas.keyOf(t) == key) changed = change(t) else t,
      ];
      // Stolik bez id i klucza szkicu ma klucz z numeru: zaznaczenie idzie za nowym numerem.
      if (changed != null && _selection.remove(key)) _selection.add(FloorCanvas.keyOf(changed));
      _dirty = true;
    });
  }

  /// Pierwszy wolny numer z przedrostkiem, od [start]: S5, M2.
  static String _freeLabel(String prefix, Set<String> taken, int start) {
    var n = start;
    while (taken.contains('$prefix$n')) {
      n++;
    }
    return '$prefix$n';
  }

  /// Miejsce nowego obiektu: wskazane albo środek widocznej części planu, na kratce co 10 cm.
  (int, int) _placeAt(FloorZone zone, Offset? at) {
    final frame = _frame;
    final p = at ??
        (frame != null && frame.zone.name == zone.name
            ? snapPoint(frame.view.toCm(frame.area.center), 10)
            : Offset(zone.widthCm / 2, zone.heightCm / 2));
    return (planCm(p.dx), planCm(p.dy));
  }

  void _addTable(
    FloorZone zone, {
    bool seat = false,
    Offset? at,
    int? width,
    int? height,
    int? seats,
    TableShape? shape,
  }) {
    final (x, y) = _placeAt(zone, at);
    final table = DiningTable(
      id: null,
      draftKey: 'nowy-${DateTime.now().microsecondsSinceEpoch}',
      label: _freeLabel(seat ? 'M' : 'S', {for (final t in _tables) t.label}, seat ? 1 : _tables.length + 1),
      kind: seat ? TableKind.seat : TableKind.table,
      seats: seats ?? (seat ? 1 : 4),
      widthCm: width ?? (seat ? 45 : 120),
      heightCm: height ?? (seat ? 45 : 80),
      zone: zone.name,
      priority: 0,
      active: true,
      xCm: x,
      yCm: y,
      rotation: 0,
      shape: shape ?? (seat ? TableShape.round : TableShape.rect),
    );
    _remember();
    setState(() {
      _tables = [..._tables, table];
      _select(FloorCanvas.keyOf(table));
      _dirty = true;
    });
  }

  void _addElement(FloorZone zone, {Offset? at, int width = 200, int height = 60}) {
    final (x, y) = _placeAt(zone, at);
    final element = FloorElement(
      id: null,
      draftKey: 'element-${DateTime.now().microsecondsSinceEpoch}',
      zone: zone.name,
      xCm: x,
      yCm: y,
      widthCm: width,
      heightCm: height,
      rotation: 0,
      shape: TableShape.rect,
    );
    _remember();
    setState(() {
      _elements = [..._elements, element];
      _select(element.key);
      _dirty = true;
    });
  }

  /// Obiekt z panelu „Dodaj na plan” w punkcie [at] albo na środku widoku.
  void _addPreset(_Preset preset, FloorZone zone, {Offset? at}) {
    switch (preset.kind) {
      case _PresetKind.element:
        _addElement(zone, at: at, width: preset.width, height: preset.height);
      case _PresetKind.seat:
        _addTable(zone, seat: true, at: at);
      case _PresetKind.table:
        _addTable(
          zone,
          at: at,
          width: preset.width,
          height: preset.height,
          seats: preset.seats,
          shape: preset.shape,
        );
    }
    _canvasFocus.requestFocus();
  }

  void _updateElement(FloorElement element, FloorElement Function(FloorElement) change) {
    _remember('element-${element.key}');
    setState(() {
      _elements = [
        for (final e in _elements)
          if (e.key == element.key) change(e) else e,
      ];
      _dirty = true;
    });
  }

  void _deleteElement(FloorElement element) {
    _remember();
    setState(() {
      _elements = _elements.where((e) => e.key != element.key).toList();
      if (element.id != null) _deletedElements.add(element.id!);
      _selection.clear();
      _dirty = true;
    });
  }

  /// Zaznaczone stoliki, miejsca i elementy, w kolejności rysowania (bez ścian, które mają [_selectedWalls]).
  List<Object> _selectedItems() => [
    for (final e in _elements)
      if (_selection.contains(e.key)) e,
    for (final t in _tables)
      if (_selection.contains(FloorCanvas.keyOf(t))) t,
  ];

  List<FloorWall> _selectedWalls() => [
    for (final w in _walls)
      if (_selection.contains(w.key)) w,
  ];

  /// Całe zaznaczenie: ściany, elementy i stoliki.
  List<Object> _selectedObjects() => [..._selectedWalls(), ..._selectedItems()];

  /// Ściany strefy [zone] zamienione na [walls]; ściany innych stref zostają.
  void _setZoneWalls(String zone, List<FloorWall> walls) {
    _walls = [
      for (final w in _walls)
        if (w.zone != zone) w,
      ...walls,
    ];
  }

  /// Porządek po zmianie ścian: bez zerowych odcinków i powtórzeń (zapisane trafiają do usunięcia).
  void _tidyZoneWalls(String zone) {
    final zoneWalls = [
      for (final w in _walls)
        if (w.zone == zone) w,
    ];
    final kept = tidyWalls(zoneWalls);
    if (kept.length == zoneWalls.length) return;
    final keys = {for (final w in kept) w.key};
    for (final w in zoneWalls) {
      if (keys.contains(w.key)) continue;
      if (w.id != null) _deletedWalls.add(w.id!);
      _selection.remove(w.key);
    }
    _setZoneWalls(zone, kept);
  }

  /// Przesuwa punkt połączenia ścian strefy z [from] do [to] (pole długości w panelu ściany).
  void _moveJoint(String zone, Offset from, Offset to) {
    _setZoneWalls(zone, [
      for (final w in _walls)
        if (w.zone == zone) w.copyWith(a: w.a == from ? to : null, b: w.b == from ? to : null),
    ]);
    _tidyZoneWalls(zone);
  }

  void _copy() {
    final items = _selectedObjects();
    if (items.isEmpty) return;
    _clipboard = items;
    showMessage(context, 'Skopiowano. Wklej skrótem Ctrl+V.');
  }

  /// Wstawia kopie stolików, miejsc, elementów i ścian 50 cm obok oryginałów, w tym samym układzie
  /// (skopiowane ściany są połączone między sobą tak jak oryginały).
  void _paste(List<Object> items, FloorZone zone) {
    if (items.isEmpty) return;
    _remember();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final taken = {for (final t in _tables) t.label};
    var tableCount = _tables.length;
    int cx(int x) => planCm(x + 50.0);
    int cy(int y) => planCm(y + 50.0);
    final tables = <DiningTable>[];
    final elements = <FloorElement>[];
    final walls = <FloorWall>[];
    for (final (i, item) in items.indexed) {
      if (item is DiningTable) {
        tableCount++;
        final label = _freeLabel(item.isSeat ? 'M' : 'S', taken, item.isSeat ? 1 : tableCount);
        taken.add(label);
        tables.add(DiningTable(
          id: null,
          draftKey: 'kopia-$stamp-$i',
          label: label,
          kind: item.kind,
          seats: item.seats,
          widthCm: item.widthCm,
          heightCm: item.heightCm,
          zone: zone.name,
          priority: item.priority,
          active: item.active,
          xCm: cx(item.xCm),
          yCm: cy(item.yCm),
          rotation: item.rotation,
          shape: item.shape,
          chairs: item.chairs,
          joinGroup: item.joinGroup,
        ));
      } else if (item is FloorElement) {
        elements.add(FloorElement(
          id: null,
          draftKey: 'element-$stamp-$i',
          zone: zone.name,
          xCm: cx(item.xCm),
          yCm: cy(item.yCm),
          widthCm: item.widthCm,
          heightCm: item.heightCm,
          rotation: item.rotation,
          shape: item.shape,
        ));
      } else if (item is FloorWall) {
        walls.add(FloorWall(
          id: null,
          draftKey: 'sciana-$stamp-$i',
          zone: zone.name,
          x1Cm: cx(item.x1Cm),
          y1Cm: cy(item.y1Cm),
          x2Cm: cx(item.x2Cm),
          y2Cm: cy(item.y2Cm),
          thicknessCm: item.thicknessCm,
        ));
      }
    }
    setState(() {
      _tables = [..._tables, ...tables];
      _elements = [..._elements, ...elements];
      _walls = [..._walls, ...walls];
      _tidyZoneWalls(zone.name);
      _selection
        ..clear()
        ..addAll([
          for (final t in tables) FloorCanvas.keyOf(t),
          for (final e in elements) e.key,
          for (final w in walls)
            if (_walls.any((x) => x.key == w.key)) w.key,
        ]);
      _clipboard = [...walls, ...elements, ...tables];
      _dirty = true;
    });
  }

  /// Przesuwa zaznaczone stoliki i elementy: każdy o swoje [delta] w cm.
  void _shiftSelection(FloorZone zone, Offset Function(Object item) delta) {
    int x(int v, double d) => planCm(v + d);
    int y(int v, double d) => planCm(v + d);
    _tables = [
      for (final t in _tables)
        if (_selection.contains(FloorCanvas.keyOf(t)))
          () {
            final d = delta(t);
            return t.copyWith(xCm: x(t.xCm, d.dx), yCm: y(t.yCm, d.dy));
          }()
        else
          t,
    ];
    _elements = [
      for (final e in _elements)
        if (_selection.contains(e.key))
          () {
            final d = delta(e);
            return e.copyWith(xCm: x(e.xCm, d.dx), yCm: y(e.yCm, d.dy));
          }()
        else
          e,
    ];
    _dirty = true;
  }

  /// Strzałki: przesunięcie zaznaczenia o 10 cm (z Shift o 50 cm, z Alt o 1 cm).
  void _nudge(FloorZone zone, Offset delta) {
    if (_selection.isEmpty) return;
    _remember('strzałki');
    setState(() {
      _shiftSelection(zone, (_) => delta);
      final walls = {for (final w in _selectedWalls()) w.key};
      if (walls.isNotEmpty) {
        _setZoneWalls(zone.name, moveWalls([for (final w in _walls) if (w.zone == zone.name) w], walls, delta));
        _tidyZoneWalls(zone.name);
      }
    });
  }

  /// Obraca każdy zaznaczony obiekt wokół jego środka (menu pod prawym przyciskiem myszy).
  void _rotateSelection(int degrees) {
    if (_selection.isEmpty) return;
    int turned(int r) => (r + degrees) % 360;
    _remember();
    setState(() {
      _tables = [
        for (final t in _tables)
          _selection.contains(FloorCanvas.keyOf(t)) ? t.copyWith(rotation: turned(t.rotation)) : t,
      ];
      _elements = [
        for (final e in _elements) _selection.contains(e.key) ? e.copyWith(rotation: turned(e.rotation)) : e,
      ];
      _dirty = true;
    });
  }

  /// Wyrównuje zaznaczone obiekty do krawędzi albo środka ich wspólnego obrysu.
  void _align(FloorZone zone, _Align align) {
    final items = _selectedItems();
    if (items.length < 2) return;
    final bounds = {for (final item in items) item: PlanBox.of(item).bounds};
    final all = bounds.values.reduce((a, b) => a.expandToInclude(b));
    _remember();
    setState(() => _shiftSelection(zone, (item) {
      final b = bounds[item]!;
      return switch (align) {
        _Align.left => Offset(all.left - b.left, 0),
        _Align.centerX => Offset(all.center.dx - b.center.dx, 0),
        _Align.right => Offset(all.right - b.right, 0),
        _Align.top => Offset(0, all.top - b.top),
        _Align.centerY => Offset(0, all.center.dy - b.center.dy),
        _Align.bottom => Offset(0, all.bottom - b.bottom),
      };
    }));
  }

  /// Rozkłada zaznaczone obiekty z równymi odstępami między skrajnymi (co najmniej trzy).
  void _distribute(FloorZone zone, Axis axis) {
    final items = _selectedItems();
    if (items.length < 3) return;
    final horizontal = axis == Axis.horizontal;
    final bounds = {for (final item in items) item: PlanBox.of(item).bounds};
    double start(Rect r) => horizontal ? r.left : r.top;
    double length(Rect r) => horizontal ? r.width : r.height;
    final sorted = [...items]
      ..sort((a, b) => (horizontal ? bounds[a]!.center.dx : bounds[a]!.center.dy)
          .compareTo(horizontal ? bounds[b]!.center.dx : bounds[b]!.center.dy));
    final first = bounds[sorted.first]!;
    final last = bounds[sorted.last]!;
    final span = start(last) + length(last) - start(first);
    final gap = (span - sorted.fold(0.0, (s, item) => s + length(bounds[item]!))) / (sorted.length - 1);
    final shifts = <Object, Offset>{};
    var position = start(first);
    for (final item in sorted) {
      final d = position - start(bounds[item]!);
      shifts[item] = horizontal ? Offset(d, 0) : Offset(0, d);
      position += length(bounds[item]!) + gap;
    }
    _remember();
    setState(() => _shiftSelection(zone, (item) => shifts[item] ?? Offset.zero));
  }

  Future<void> _deleteTable(DiningTable table) async {
    final ok = await confirm(
      context,
      title: 'Usunąć stolik ${table.label}?',
      message:
          'Jeśli stolik ma przyszłe rezerwacje, zapis się nie uda. Wtedy wyłącz stolik zamiast go usuwać.',
      action: 'Usuń',
      destructive: true,
    );
    if (!ok) return;
    _remember();
    setState(() {
      final key = FloorCanvas.keyOf(table);
      _tables = _tables.where((t) => FloorCanvas.keyOf(t) != key).toList();
      if (table.id != null) _deletedTables.add(table.id!);
      _selection.clear();
      _dirty = true;
    });
  }

  /// Usuwa zaznaczenie (Delete). Pyta tylko o zapisane już stoliki, resztę można cofnąć.
  Future<void> _deleteSelection() async {
    final tables = [
      for (final t in _tables)
        if (_selection.contains(FloorCanvas.keyOf(t))) t,
    ];
    final elements = [
      for (final e in _elements)
        if (_selection.contains(e.key)) e,
    ];
    final walls = _selectedWalls();
    if (tables.isEmpty && elements.isEmpty && walls.isEmpty) return;
    if (tables.any((t) => t.id != null)) {
      final single = tables.length == 1 && elements.isEmpty && walls.isEmpty;
      final ok = await confirm(
        context,
        title: single
            ? 'Usunąć ${tables.first.isSeat ? 'miejsce' : 'stolik'} ${tables.first.label}?'
            : 'Usunąć zaznaczone (${tables.length + elements.length + walls.length})?',
        message:
            'Jeśli stolik ma przyszłe rezerwacje, zapis się nie uda. Wtedy wyłącz stolik zamiast go usuwać.',
        action: 'Usuń',
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    _remember();
    setState(() {
      final keys = {..._selection};
      _tables = _tables.where((t) => !keys.contains(FloorCanvas.keyOf(t))).toList();
      _elements = _elements.where((e) => !keys.contains(e.key)).toList();
      _walls = _walls.where((w) => !keys.contains(w.key)).toList();
      _deletedTables.addAll([for (final t in tables) ?t.id]);
      _deletedElements.addAll([for (final e in elements) ?e.id]);
      _deletedWalls.addAll([for (final w in walls) ?w.id]);
      _selection.clear();
      _dirty = true;
    });
  }

  Future<void> _addZone() async {
    final name = await _askText(context, title: 'Nowa strefa', label: 'Nazwa, na przykład „ogródek”');
    if (name == null) return;
    if (_zones.any((z) => z.name.toLowerCase() == name.toLowerCase())) {
      if (mounted) showMessage(context, 'Strefa o tej nazwie już istnieje.');
      return;
    }
    _remember();
    setState(() {
      _zones = [
        ..._zones,
        FloorZone(id: null, name: name, widthCm: 800, heightCm: 500, position: _zones.length),
      ];
      _zoneName = name;
      _selection.clear();
      _resetTools();
      _dirty = true;
    });
  }

  void _updateZone(FloorZone zone, FloorZone updated) {
    _remember('strefa-${zone.name}');
    setState(() {
      _zones = [for (final z in _zones) if (z.name == zone.name) updated else z];
      if (updated.name != zone.name) {
        _tables = [
          for (final t in _tables) t.zone == zone.name ? t.copyWith(zone: updated.name) : t,
        ];
        _elements = [
          for (final e in _elements) e.zone == zone.name ? e.copyWith(zone: updated.name) : e,
        ];
        _walls = [
          for (final w in _walls) w.zone == zone.name ? w.copyWith(zone: updated.name) : w,
        ];
        _zoneName = updated.name;
        _viewZone = updated.name;
      }
      _dirty = true;
    });
  }

  Future<void> _deleteZone(FloorZone zone) async {
    if (_tables.any((t) => t.zone == zone.name)) {
      showMessage(context, 'Najpierw usuń albo przenieś stoliki z tej strefy.');
      return;
    }
    final ok = await confirm(
      context,
      title: 'Usunąć strefę „${zone.name}”?',
      message: 'Strefa nie ma stolików. Jej elementy stałe, ściany i podkład też znikną.',
      action: 'Usuń',
      destructive: true,
    );
    if (!ok) return;
    _remember();
    setState(() {
      _zones = _zones.where((z) => z.name != zone.name).toList();
      if (zone.id != null) _deletedZones.add(zone.id!);
      final gone = _elements.where((e) => e.zone == zone.name).toList();
      _elements = _elements.where((e) => e.zone != zone.name).toList();
      _deletedElements.addAll([for (final e in gone) ?e.id]);
      final goneWalls = _walls.where((w) => w.zone == zone.name).toList();
      _walls = _walls.where((w) => w.zone != zone.name).toList();
      _deletedWalls.addAll([for (final w in goneWalls) ?w.id]);
      _zoneName = null;
      _selection.clear();
      _dirty = true;
    });
  }

  Future<void> _save(String restaurantId) async {
    final labels = <String>{};
    for (final t in _tables) {
      if (!labels.add(t.label.trim().toLowerCase())) {
        showMessage(context, 'Numer stolika ${t.label} się powtarza. Każdy stolik potrzebuje innego numeru.');
        return;
      }
    }
    setState(() => _saving = true);
    try {
      await ref.read(repositoryProvider).saveFloor(
        restaurantId: restaurantId,
        zones: _zones,
        deletedZoneIds: _deletedZones,
        tables: _tables,
        deletedTableIds: _deletedTables,
        elements: _elements,
        deletedElementIds: _deletedElements,
        walls: _walls,
        deletedWallIds: _deletedWalls,
      );
      ref
        ..invalidate(zonesProvider(restaurantId))
        ..invalidate(tablesProvider(restaurantId))
        ..invalidate(elementsProvider(restaurantId))
        ..invalidate(wallsProvider(restaurantId));
      if (!mounted) return;
      // Edycja trwa dalej na świeżych danych z bazy (nowe stoliki mają już id).
      setState(() {
        _dirty = false;
        _reload = true;
      });
      showMessage(context, 'Układ sali zapisany.');
    } catch (e) {
      if (mounted) showError(context, e);
      // Część zmian mogła się zapisać, więc odświeżamy dane z bazy.
      ref
        ..invalidate(zonesProvider(restaurantId))
        ..invalidate(tablesProvider(restaurantId))
        ..invalidate(elementsProvider(restaurantId))
        ..invalidate(wallsProvider(restaurantId));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final restaurant = ref.watch(currentRestaurantProvider);
    if (restaurant == null) return const LoadingView();
    if (!restaurant.isPro) {
      return const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: ProGate(feature: 'Edycja sali')),
        ],
      );
    }

    final zonesAsync = ref.watch(zonesProvider(restaurant.id));
    final tablesAsync = ref.watch(tablesProvider(restaurant.id));
    final elementsAsync = ref.watch(elementsProvider(restaurant.id));
    final wallsAsync = ref.watch(wallsProvider(restaurant.id));
    final today = dateOnly(_now);
    final reservations =
        ref.watch(reservationsProvider((restaurantId: restaurant.id, day: today))).value ??
        const <PanelReservation>[];

    if (zonesAsync.hasError || tablesAsync.hasError) {
      return ErrorView(
        error: zonesAsync.error ?? tablesAsync.error!,
        onRetry: () => ref
          ..invalidate(zonesProvider(restaurant.id))
          ..invalidate(tablesProvider(restaurant.id)),
      );
    }
    if (!zonesAsync.hasValue || !tablesAsync.hasValue) return const LoadingView();

    // Kierownik edytuje od razu; reszta obsługi widzi salę na żywo z rezerwacjami.
    final loading =
        zonesAsync.isLoading || tablesAsync.isLoading || elementsAsync.isLoading || wallsAsync.isLoading;
    if (restaurant.canManage && (_mode == _Mode.live || _reload) && !loading) {
      _loadDraft(zonesAsync.value!, tablesAsync.value!, elementsAsync.value ?? const [], wallsAsync.value ?? const []);
    }
    final editing = _mode == _Mode.edit;
    if (restaurant.canManage && !editing) return const LoadingView();
    _floorUnsaved = editing && _dirty;
    final zones = editing ? _zones : zonesAsync.value!;
    final tables = editing ? _tables : tablesAsync.value!;
    final elements = editing ? _elements : (elementsAsync.value ?? const <FloorElement>[]);
    final walls = editing ? _walls : (wallsAsync.value ?? const <FloorWall>[]);

    // Stoliki ze strefą, której nie ma w tabeli stref, pokazujemy w strefie o domyślnych wymiarach.
    final zoneList = orderedZones(zones, tables);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          actions: [
            if (editing) ...[
              TextButton(
                onPressed: _saving || !_dirty ? null : _discard,
                style: TextButton.styleFrom(foregroundColor: AppColors.textMuted),
                child: const Text('Odrzuć zmiany'),
              ),
              FilledButton(
                onPressed: _saving || !_dirty ? null : () => _save(restaurant.id),
                child: const Text('Zapisz układ'),
              ),
            ],
          ],
        ),
        Expanded(
          child: zoneList.isEmpty
              ? MessageView(
                  icon: AppIcons.squaresFour,
                  title: 'Sala jest pusta',
                  message: editing
                      ? 'Dodaj strefę, na przykład „sala”, a potem rozstaw w niej stoliki.'
                      : 'Kierownik lokalu jeszcze nie narysował sali.',
                  actionLabel: editing ? 'Dodaj strefę' : null,
                  onAction: editing ? _addZone : null,
                )
              : Padding(
                  padding: const EdgeInsets.fromLTRB(32, 0, 32, 24),
                  child: _workspace(restaurant.id, zoneList, tables, elements, walls, reservations, editing),
                ),
        ),
      ],
    );
  }

  FloorZone _currentZone(List<FloorZone> zones) =>
      zones.firstWhere((z) => z.name == _zoneName, orElse: () => zones.first);

  void _switchZone(String name) => setState(() {
    _zoneName = name;
    _selection.clear();
    _resetTools();
    _hoverKey = null;
  });

  /// Część planu, w której mieści się wszystko ze strefy po „Dopasuj”: bez pływających paneli wokół.
  Rect _fitArea(Size size, bool editing) => Rect.fromLTRB(
    72,
    76,
    math.max(160, size.width - _panelWidth - 40),
    // W edycji pod planem jest pasek narzędzi i nad nim podpowiedź.
    math.max(140, size.height - (editing ? 124 : 32)),
  );

  /// Widok dla strefy: dopasowany do jej obiektów ([bounds]) przy pierwszym rysowaniu, po zmianie strefy
  /// i po zmianie rozmiaru okna, dopóki obsługa sama nie przybliżyła albo nie przesunęła planu.
  PlanView _viewFor(FloorZone zone, Rect bounds, Rect area) {
    if (_view == null || _viewZone != zone.name || (!_viewTouched && area != _viewArea)) {
      _view = PlanView.fit(bounds, area);
      _viewZone = zone.name;
      _viewTouched = false;
    }
    _viewArea = area;
    return _view!;
  }

  /// Plan na całą kartę, a nad nim pływające panele jak w UniFi Design Center: strefy w lewym górnym
  /// rogu, właściwości po prawej, przybliżanie w lewym dolnym rogu i narzędzia na dole.
  Widget _workspace(
    String restaurantId,
    List<FloorZone> zones,
    List<DiningTable> tables,
    List<FloorElement> elements,
    List<FloorWall> walls,
    List<PanelReservation> reservations,
    bool editing,
  ) {
    final zone = _currentZone(zones);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        // Podłoga planu na całej karcie: plan nie ma już ramki strefy (08.12.2026).
        color: planFloor,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.ring),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final size = box.biggest;
          final area = _fitArea(size, editing);
          final inZone = tables.where((t) => t.zone == zone.name).toList();
          final zoneElements = elements.where((e) => e.zone == zone.name).toList();
          final zoneWalls = walls.where((w) => w.zone == zone.name).toList();
          final bounds = floorBounds(
            zone,
            tables: inZone,
            elements: zoneElements,
            walls: zoneWalls,
            withImage: editing,
          );
          final view = _viewFor(zone, bounds, area);
          _frame = _PlanFrame(
            zone: zone,
            tables: inZone,
            elements: zoneElements,
            walls: zoneWalls,
            view: view,
            area: area,
            fitScale: PlanView.fit(bounds, area).scale,
            editing: editing,
          );
          // Podpowiedź zaznaczania tylko wtedy, gdy nic nie jest zaznaczone, żeby nie zasłaniała pracy.
          final tool = _spaceDown ? _Tool.pan : _tool;
          final hint = editing && !(tool == _Tool.select && _selection.isNotEmpty) ? tool.hint : null;
          return Stack(
            children: [
              // Plan rysuje się przy każdym ruchu myszy; osobna warstwa nie odrysowuje paneli z cieniem.
              Positioned.fill(
                child: RepaintBoundary(
                  child: _plan(zone, inZone, zoneElements, zoneWalls, reservations, editing, view),
                ),
              ),
              Positioned(
                left: 16,
                top: 16,
                right: _panelWidth + 32,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _Floating(
                    padding: const EdgeInsets.all(4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SegmentedTabs<String>(
                              options: [for (final z in zones) (z.name, Fmt.capitalize(z.name))],
                              selected: zone.name,
                              onChanged: _switchZone,
                            ),
                          ),
                        ),
                        if (editing)
                          IconButton(
                            tooltip: 'Nowa strefa',
                            onPressed: _addZone,
                            icon: const Glyph(AppIcons.plus, size: 16),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              // Panel po prawej przewija się, gdy jest wyższy od planu. Margines mieści cień.
              Positioned(
                top: 0,
                right: 0,
                bottom: 0,
                width: _panelWidth + 32,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: editing
                        ? _inspector(restaurantId, zone, tables, elements)
                        : _livePanel(tables, reservations),
                  ),
                ),
              ),
              Positioned(
                left: 16,
                bottom: 16,
                child: _ViewControls(
                  onUndo: editing && _history.isNotEmpty && !_saving ? _undo : null,
                  onRedo: editing && _future.isNotEmpty && !_saving ? _redo : null,
                  showHistory: editing,
                  onFit: _fit,
                  onZoomIn: () => _zoomBy(1.25),
                  onZoomOut: () => _zoomBy(0.8),
                ),
              ),
              Positioned(
                left: 72,
                bottom: 20,
                child: IgnorePointer(child: _ScaleBar(scale: view.scale)),
              ),
              if (editing)
                Positioned(
                  left: 0,
                  right: _panelWidth + 32,
                  bottom: 16,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (hint != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _Floating(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              child: Text(
                                hint,
                                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
                              ),
                            ),
                          ),
                        _Floating(
                          padding: const EdgeInsets.all(4),
                          child: IconTabs<_Tool>(
                            options: [for (final t in _Tool.values) (t, t.icon, t.label)],
                            tooltips: [for (final t in _Tool.values) '${t.label}  ${t.shortcut}'],
                            selected: _tool,
                            onChanged: (t) {
                              if (_frame case final f?) _setTool(f, t);
                              _canvasFocus.requestFocus();
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  /// Dopasowuje strefę do widoku (Ctrl+0).
  void _fit() => setState(() {
    _view = null;
    _viewTouched = false;
  });

  /// Przybliża albo oddala wokół środka widocznej części planu (Ctrl+plus, Ctrl+minus).
  void _zoomBy(double factor) {
    final frame = _frame;
    final view = _view;
    if (frame == null || view == null) return;
    setState(() {
      _view = view.zoomAt(frame.area.center, factor, min: frame.minScale, max: frame.maxScale);
      _viewTouched = true;
    });
  }

  Widget _plan(
    FloorZone zone,
    List<DiningTable> inZone,
    List<FloorElement> zoneElements,
    List<FloorWall> zoneWalls,
    List<PanelReservation> reservations,
    bool editing,
    PlanView view,
  ) {
    final overlapping = <String>{};
    if (editing) {
      for (var i = 0; i < inZone.length; i++) {
        for (var j = i + 1; j < inZone.length; j++) {
          if (tablesOverlap(inZone[i], inZone[j])) {
            overlapping
              ..add(FloorCanvas.keyOf(inZone[i]))
              ..add(FloorCanvas.keyOf(inZone[j]));
          }
        }
      }
    }

    final bindings = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.digit0, control: true): _fit,
      const SingleActivator(LogicalKeyboardKey.digit0, meta: true): _fit,
      const SingleActivator(LogicalKeyboardKey.equal, control: true): () => _zoomBy(1.25),
      const SingleActivator(LogicalKeyboardKey.equal, control: true, shift: true): () => _zoomBy(1.25),
      const SingleActivator(LogicalKeyboardKey.numpadAdd, control: true): () => _zoomBy(1.25),
      const SingleActivator(LogicalKeyboardKey.equal, meta: true): () => _zoomBy(1.25),
      const SingleActivator(LogicalKeyboardKey.minus, control: true): () => _zoomBy(0.8),
      const SingleActivator(LogicalKeyboardKey.numpadSubtract, control: true): () => _zoomBy(0.8),
      const SingleActivator(LogicalKeyboardKey.minus, meta: true): () => _zoomBy(0.8),
      if (editing) ...{
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undo,
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): _undo,
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true): _redo,
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true): _redo,
        const SingleActivator(LogicalKeyboardKey.keyY, control: true): _redo,
        const SingleActivator(LogicalKeyboardKey.keyC, control: true): _copy,
        const SingleActivator(LogicalKeyboardKey.keyC, meta: true): _copy,
        const SingleActivator(LogicalKeyboardKey.keyV, control: true): () => _paste(_clipboard, zone),
        const SingleActivator(LogicalKeyboardKey.keyV, meta: true): () => _paste(_clipboard, zone),
        const SingleActivator(LogicalKeyboardKey.keyD, control: true): () => _paste(_selectedObjects(), zone),
        const SingleActivator(LogicalKeyboardKey.keyD, meta: true): () => _paste(_selectedObjects(), zone),
        const SingleActivator(LogicalKeyboardKey.keyA, control: true): _selectAll,
        const SingleActivator(LogicalKeyboardKey.keyA, meta: true): _selectAll,
      },
    };

    // Podkład widać tylko w edycji (kierownik); plik przychodzi z prywatnego koszyka.
    final planPath = editing && !_planHidden ? zone.plan?.path : null;
    final planBytes = planPath == null ? null : ref.watch(floorPlanBytesProvider(planPath)).value;
    final canvas = FloorCanvas(
      view: view,
      interactive: false,
      zone: zone,
      tables: inZone,
      elements: zoneElements,
      walls: zoneWalls,
      planImage: planBytes == null ? null : MemoryImage(planBytes),
      selectedId: null,
      selectedIds: _selection,
      hoveredId: _gesture == null ? _hoverKey : null,
      chairEditKey: editing && _tool == _Tool.select ? _selectedKey : null,
      lookOf: (t) => editing
          ? _editLook(t, overlapping.contains(FloorCanvas.keyOf(t)))
          : _liveLook(t, reservations),
      onTapTable: (_) {},
    );

    return CallbackShortcuts(
      bindings: bindings,
      child: Focus(
        focusNode: _canvasFocus,
        onKeyEvent: _onKey,
        child: DragTarget<_Preset>(
          onWillAcceptWithDetails: (_) => editing,
          onAcceptWithDetails: (d) => _dropPreset(d.data, d.offset),
          builder: (context, _, _) => Listener(
            key: _planKey,
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: _onPointerUp,
            onPointerCancel: _onPointerCancel,
            onPointerHover: _onPointerHover,
            onPointerSignal: _onPointerSignal,
            onPointerPanZoomStart: _onPanZoomStart,
            onPointerPanZoomUpdate: _onPanZoomUpdate,
            child: MouseRegion(
              cursor: _cursor,
              onExit: (_) {
                if (_hoverKey != null || _pointerPx != null) {
                  setState(() {
                    _hoverKey = null;
                    _pointerPx = null;
                  });
                }
              },
              child: CustomPaint(
                foregroundPainter: _overlay(zone, view, editing),
                child: canvas,
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _selectAll() {
    final frame = _frame;
    if (frame == null) return;
    setState(() {
      _selection
        ..clear()
        ..addAll([
          for (final w in frame.walls) w.key,
          for (final e in frame.elements) e.key,
          for (final t in frame.tables) FloorCanvas.keyOf(t),
        ]);
    });
  }

  TableLook _editLook(DiningTable t, bool overlaps) {
    return TableLook(
      fill: overlaps ? AppColors.error.withValues(alpha: 0.12) : AppColors.surfaceRaised,
      stroke: overlaps ? AppColors.error : planLine,
      // Bez podpisu pod blatem: liczbę miejsc widać po krzesłach i w panelu obok.
      captionColor: overlaps ? AppColors.error : null,
      dimmed: !t.active,
    );
  }

  TableLook _liveLook(DiningTable t, List<PanelReservation> reservations) =>
      liveTableLook(t, reservations, _viewTime, seatedCountsNow: true);

  /// Długość ściany z panelu: koniec przesuwa się wzdłuż ściany razem z przyłączonymi do niego ścianami.
  void _setWallLength(FloorWall wall, int length) {
    if (wall.length < 0.5) return;
    final dir = (wall.b - wall.a) / wall.length;
    final to = planPoint(wall.a + dir * length.toDouble());
    if (to == wall.b) return;
    _remember('sciana-${wall.key}');
    setState(() {
      _moveJoint(wall.zone, wall.b, to);
      _dirty = true;
    });
  }

  void _setWallThickness(FloorWall wall, int thickness) {
    if (thickness == wall.thicknessCm) return;
    _remember('sciana-${wall.key}');
    setState(() {
      _walls = [
        for (final w in _walls)
          if (w.key == wall.key) w.copyWith(thicknessCm: thickness) else w,
      ];
      _dirty = true;
    });
  }

  /// Dzieli ścianę na pół: w środku powstaje punkt, który można przeciągnąć (na przykład pod wnękę).
  void _splitInHalf(FloorWall wall) {
    final mid = planPoint((wall.a + wall.b) / 2);
    if (mid == wall.a || mid == wall.b) return;
    _remember();
    setState(() {
      _splitWallAt(wall.zone, mid);
      _selection.clear();
      _dirty = true;
    });
  }

  /// Podkład strefy z dysku: obraz zmniejszony do 4096 px, wysłany do prywatnego koszyka. Na start podkład
  /// wypełnia widoczną część planu, a potem trzeba ustawić skalę (dwa punkty o znanej odległości).
  Future<void> _uploadPlan(String restaurantId, FloorZone zone) async {
    final PickedPlan? picked;
    try {
      picked = await pickFloorPlan();
    } on FormatException catch (e) {
      if (mounted) showMessage(context, e.message);
      return;
    }
    if (picked == null || !mounted) return;
    setState(() => _uploadingPlan = true);
    try {
      final path = await ref.read(repositoryProvider).uploadFloorPlan(
        restaurantId: restaurantId,
        bytes: picked.bytes,
        extension: picked.extension,
      );
      if (!mounted) return;
      final frame = _frame;
      final visible = frame == null
          ? Rect.fromLTWH(0, 0, zone.widthCm.toDouble(), zone.heightCm.toDouble())
          : Rect.fromPoints(frame.view.toCm(frame.area.topLeft), frame.view.toCm(frame.area.bottomRight));
      final aspect = picked.height / picked.width;
      var width = visible.width;
      if (width * aspect > visible.height) width = visible.height / aspect;
      width = width.clamp(100, 40000).toDouble();
      final current = _zones.firstWhere((z) => z.name == zone.name, orElse: () => zone);
      _updateZone(
        current,
        current.copyWith(
          plan: FloorPlanImage(
            path: path,
            xCm: (visible.center.dx - width / 2).roundToDouble(),
            yCm: (visible.center.dy - width * aspect / 2).roundToDouble(),
            widthCm: width.roundToDouble(),
            heightCm: (width * aspect).roundToDouble().clamp(10, 40000).toDouble(),
            opacity: current.plan?.opacity ?? 0.5,
          ),
        ),
      );
      setState(() {
        _resetTools();
        _selection.clear();
        _planHidden = false;
        _calibrating = true;
      });
      _canvasFocus.requestFocus();
      showMessage(
        context,
        'Plan wgrany. Ustaw skalę: kliknij dwa punkty o znanej odległości, na przykład końce ściany, i wpisz jej długość.',
      );
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _uploadingPlan = false);
    }
  }

  Widget _livePanel(List<DiningTable> tables, List<PanelReservation> reservations) {
    final text = Theme.of(context).textTheme;
    DiningTable? table;
    for (final t in tables) {
      if (FloorCanvas.keyOf(t) == _selectedKey) table = t;
    }

    if (table == null) {
      final active = tables.where((t) => t.active).toList();
      final tableCount = active.where((t) => !t.isSeat).length;
      final seats = active.fold(0, (sum, t) => sum + t.seats);
      return _Floating.card(
        child: PanelCard(
          title: 'Sala teraz',
          icon: AppIcons.squaresFour,
          iconColor: TileColors.blue,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: StatTile(
                      label: 'Stoliki',
                      value: '$tableCount',
                      icon: AppIcons.squaresFour,
                      color: TileColors.blue,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: StatTile(
                      label: 'Miejsca siedzące',
                      value: '$seats',
                      icon: AppIcons.users,
                      color: TileColors.green,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              const _Legend(),
              const SizedBox(height: 18),
              Text(
                'Kliknij stolik, żeby zobaczyć jego rezerwacje na dziś. Kółko myszy przybliża plan, '
                'a przeciąganie go przesuwa.',
                style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
              ),
            ],
          ),
        ),
      );
    }

    final forTable = reservations.where((r) => r.tableIds.contains(table!.id)).toList();
    return _Floating.card(
      child: PanelCard(
        title: 'Stolik ${table.label}',
        trailing: IconButton(
          tooltip: 'Zamknij',
          icon: const Glyph(AppIcons.close, size: 16),
          onPressed: () => setState(_selection.clear),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${table.seats} miejsc · ${table.widthCm}×${table.heightCm} cm · ${table.zone}'
              '${table.joinGroup == null ? '' : ' · łączenie: ${table.joinGroup}'}',
              style: text.bodyMedium?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
            ),
            const SizedBox(height: 16),
            Text('Dziś', style: text.titleSmall),
            const SizedBox(height: 8),
            if (forTable.isEmpty)
              Text('Brak rezerwacji na ten stolik.', style: text.bodyMedium?.copyWith(color: AppColors.textMuted))
            else
              for (final r in forTable)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 92,
                        child: Text(
                          '${Fmt.time(r.startsAt)}–${Fmt.time(r.endsAt)}',
                          style: text.bodyMedium?.copyWith(fontFeatures: _tabular),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(r.guestName, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.labelLarge),
                            Text(
                              [Fmt.people(r.partySize), if (r.occasion != null) r.occasion!.label].join(' · '),
                              style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                            ),
                          ],
                        ),
                      ),
                      StatusPill(status: r.status),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Widget _inspector(String restaurantId, FloorZone zone, List<DiningTable> tables, List<FloorElement> elements) {
    if (_selection.length > 1) {
      return _Floating.card(
        child: _SelectionInspector(
          count: _selection.length,
          onAlign: (a) => _align(zone, a),
          onDistribute: (axis) => _distribute(zone, axis),
          onDuplicate: () => _paste(_selectedObjects(), zone),
          onDelete: _deleteSelection,
          onClose: () => setState(_selection.clear),
        ),
      );
    }
    final wall = _selectedKey == null ? null : _wallByKey(_selectedKey!);
    if (wall != null) {
      return _Floating.card(
        child: _WallInspector(
          key: ValueKey('sciana-${wall.key}-$_undoGeneration'),
          wall: wall,
          onLength: (cm) => _setWallLength(wall, cm),
          onThickness: (cm) => _setWallThickness(wall, cm),
          onSplit: () => _splitInHalf(wall),
          onDuplicate: () => _paste([wall], zone),
          onDelete: _deleteSelection,
          onClose: () => setState(_selection.clear),
        ),
      );
    }
    DiningTable? table;
    for (final t in tables) {
      if (FloorCanvas.keyOf(t) == _selectedKey) table = t;
    }
    FloorElement? element;
    for (final e in elements) {
      if (e.key == _selectedKey) element = e;
    }
    if (element != null) {
      return _Floating.card(
        child: _ElementInspector(
          key: ValueKey('element-${element.key}-$_undoGeneration'),
          element: element,
          onChanged: (change) => _updateElement(element!, change),
          onDuplicate: () => _paste([element!], zone),
          onDelete: () => _deleteElement(element!),
          onClose: () => setState(_selection.clear),
        ),
      );
    }
    if (table == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Floating.card(
            child: _Library(
              scale: _view?.scale ?? 1,
              onAdd: (preset) => _addPreset(preset, zone),
            ),
          ),
          const SizedBox(height: 12),
          _Floating.card(
            child: _ZoneInspector(
              key: ValueKey('strefa-${zone.name}-$_undoGeneration'),
              zone: zone,
              tableCount: tables.where((t) => t.zone == zone.name).length,
              onChanged: (updated) => _updateZone(zone, updated),
              onDelete: () => _deleteZone(zone),
              uploading: _uploadingPlan,
              calibrating: _calibrating,
              moving: _movingPlan,
              hidden: _planHidden,
              onUpload: () => _uploadPlan(restaurantId, zone),
              onCalibrate: () => setState(() {
                _resetTools();
                _selection.clear();
                _calibrating = true;
                _planHidden = false;
                _canvasFocus.requestFocus();
              }),
              onMove: () => setState(() {
                final moving = !_movingPlan;
                _resetTools();
                _movingPlan = moving;
                _planHidden = false;
                _canvasFocus.requestFocus();
              }),
              onOpacity: (v) {
                final plan = zone.plan;
                if (plan != null) _updateZone(zone, zone.copyWith(plan: plan.copyWith(opacity: v)));
              },
              onToggleHidden: () => setState(() => _planHidden = !_planHidden),
              onRemove: () {
                _updateZone(zone, zone.copyWith(clearPlan: true));
                setState(_resetTools);
              },
            ),
          ),
        ],
      );
    }
    return _Floating.card(
      child: _TableInspector(
        key: ValueKey('stolik-${FloorCanvas.keyOf(table)}-$_undoGeneration'),
        table: table,
        zones: _zones.map((z) => z.name).toList(),
        onChanged: (change) => _update(table!, change),
        onDuplicate: () => _paste([table!], zone),
        onDelete: () => _deleteTable(table!),
        onClose: () => setState(_selection.clear),
      ),
    );
  }
}

/// Pływający panel nad planem: tło karty, cienka obwódka i miękki cień, jak panele w UniFi Design Center.
class _Floating extends StatelessWidget {
  const _Floating({required this.child, this.padding = EdgeInsets.zero}) : card = false;

  /// Karta (Card, PanelCard) dostaje tylko cień, bo tło i obwódkę ma swoje.
  const _Floating.card({required this.child}) : padding = EdgeInsets.zero, card = true;

  final Widget child;
  final EdgeInsets padding;
  final bool card;

  static List<BoxShadow> shadow(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return [
      BoxShadow(
        color: Colors.black.withValues(alpha: dark ? 0.45 : 0.08),
        blurRadius: 24,
        offset: const Offset(0, 8),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (card) {
      return RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), boxShadow: shadow(context)),
          child: child,
        ),
      );
    }
    return RepaintBoundary(
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: AppColors.ring),
          boxShadow: shadow(context),
        ),
        child: child,
      ),
    );
  }
}

/// Przyciski widoku w lewym dolnym rogu: cofnij i ponów (w edycji), dopasuj, przybliż i oddal.
class _ViewControls extends StatelessWidget {
  const _ViewControls({
    required this.showHistory,
    required this.onUndo,
    required this.onRedo,
    required this.onFit,
    required this.onZoomIn,
    required this.onZoomOut,
  });

  final bool showHistory;
  final VoidCallback? onUndo;
  final VoidCallback? onRedo;
  final VoidCallback onFit;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;

  @override
  Widget build(BuildContext context) {
    Widget button(String tooltip, AppIconData icon, VoidCallback? onPressed) => IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Glyph(icon, size: 18),
    );
    Widget divider() => Container(
      width: 24,
      height: 1,
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: AppColors.ring,
    );
    return _Floating(
      padding: const EdgeInsets.all(2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showHistory) ...[
            button('Cofnij  Ctrl+Z', AppIcons.undo, onUndo),
            button('Ponów  Ctrl+Shift+Z', AppIcons.redo, onRedo),
            divider(),
          ],
          button('Dopasuj do ekranu  Ctrl+0', AppIcons.cornersOut, onFit),
          button('Przybliż  Ctrl+plus', AppIcons.plus, onZoomIn),
          button('Oddal  Ctrl+minus', AppIcons.minus, onZoomOut),
        ],
      ),
    );
  }
}

/// Podziałka w lewym dolnym rogu: odcinek o okrągłej długości w bieżącym przybliżeniu.
class _ScaleBar extends StatelessWidget {
  const _ScaleBar({required this.scale});

  final double scale;

  @override
  Widget build(BuildContext context) {
    // Najdłuższy okrągły odcinek, który zmieści się w 120 pikselach.
    const steps = [10, 20, 50, 100, 200, 500, 1000, 2000, 5000];
    final cm = steps.lastWhere((s) => s * scale <= 120, orElse: () => steps.first);
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: AppColors.textMuted,
      fontFeatures: _tabular,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(cm >= 100 ? metersLabel(cm.toDouble()) : '$cm cm', style: style),
        const SizedBox(height: 3),
        Container(
          width: cm * scale,
          height: 6,
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: AppColors.textMuted, width: 1.5),
              right: BorderSide(color: AppColors.textMuted, width: 1.5),
              bottom: BorderSide(color: AppColors.textMuted, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}

/// „Dodaj na plan”: gotowe stoliki, miejsce i element stały do przeciągnięcia na plan.
class _Library extends StatelessWidget {
  const _Library({required this.scale, required this.onAdd});

  /// Bieżąca skala planu: przeciągany obiekt ma od razu swój rozmiar na planie.
  final double scale;
  final ValueChanged<_Preset> onAdd;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return PanelCard(
      title: 'Dodaj na plan',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Przeciągnij na plan albo kliknij, żeby dodać na środku widoku.',
            style: text.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, box) {
              final width = (box.maxWidth - 8) / 2;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final p in _presets)
                    SizedBox(width: width, child: _PresetTile(preset: p, scale: scale, onTap: () => onAdd(p))),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _PresetTile extends StatefulWidget {
  const _PresetTile({required this.preset, required this.scale, required this.onTap});

  final _Preset preset;
  final double scale;
  final VoidCallback onTap;

  @override
  State<_PresetTile> createState() => _PresetTileState();
}

class _PresetTileState extends State<_PresetTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = widget.preset;
    final reach = _presetReach(p);
    // Obiekt pod kursorem w skali planu, środkiem na kursorze.
    final ghost = Transform.translate(
      offset: Offset(-reach * widget.scale, -reach * widget.scale),
      child: Opacity(
        opacity: 0.85,
        child: CustomPaint(
          size: Size.square(reach * 2 * widget.scale),
          painter: _PresetPainter(p, scale: widget.scale, line: AppColors.accent),
        ),
      ),
    );
    return Draggable<_Preset>(
      data: p,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: ghost,
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
            decoration: BoxDecoration(
              color: _hovered ? AppColors.surfaceRaised : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _hovered ? AppColors.accent.withValues(alpha: 0.5) : AppColors.ring),
            ),
            child: Column(
              children: [
                SizedBox(
                  height: 44,
                  width: 44,
                  child: CustomPaint(
                    painter: _PresetPainter(p, scale: 44 / (reach * 2), line: planLine),
                  ),
                ),
                const SizedBox(height: 6),
                Text(p.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.labelMedium),
                Text(
                  p.size,
                  maxLines: 1,
                  style: text.labelSmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Promień obejmujący gotowy obiekt razem z krzesłami, w cm.
double _presetReach(_Preset p) {
  final table = p.sample;
  var reach = math.sqrt(p.width * p.width + p.height * p.height) / 2;
  if (p.kind == _PresetKind.table) {
    for (final c in autoChairs(table)) {
      reach = math.max(reach, math.sqrt(c.x * c.x + c.y * c.y) + chairDiameterCm / 2);
    }
  }
  return reach;
}

/// Gotowy obiekt narysowany w skali: blat z krzesłami albo szary element stały.
class _PresetPainter extends CustomPainter {
  _PresetPainter(this.preset, {required this.scale, required this.line});

  final _Preset preset;
  final double scale;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width / 2, size.height / 2);
    final p = preset;
    final rect = Rect.fromCenter(center: Offset.zero, width: p.width * scale, height: p.height * scale);
    if (p.kind == _PresetKind.element) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(2)),
        Paint()..color = AppColors.palette.brightness == Brightness.dark ? const Color(0xFF45454C) : const Color(0xFFD6D9D7),
      );
      return;
    }
    final chair = Paint()..color = planChair;
    if (p.kind == _PresetKind.table) {
      for (final c in autoChairs(p.sample)) {
        canvas.drawCircle(Offset(c.x, c.y) * scale, chairDiameterCm / 2 * scale, chair);
      }
    }
    final fill = Paint()..color = AppColors.surfaceRaised;
    final stroke = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    if (p.shape == TableShape.round) {
      canvas
        ..drawOval(rect, fill)
        ..drawOval(rect, stroke);
    } else {
      canvas
        ..drawRect(rect, fill)
        ..drawRect(rect, stroke);
    }
  }

  @override
  bool shouldRepaint(covariant _PresetPainter old) =>
      old.preset != preset || old.scale != scale || old.line != line;
}

/// Kilka zaznaczonych obiektów: wyrównanie, równe odstępy, duplikowanie i usuwanie naraz.
class _SelectionInspector extends StatelessWidget {
  const _SelectionInspector({
    required this.count,
    required this.onAlign,
    required this.onDistribute,
    required this.onDuplicate,
    required this.onDelete,
    required this.onClose,
  });

  final int count;
  final ValueChanged<_Align> onAlign;
  final ValueChanged<Axis> onDistribute;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget button(String label, VoidCallback? onPressed) => Expanded(
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 6),
        ),
        child: Text(label, maxLines: 1, overflow: TextOverflow.fade, softWrap: false),
      ),
    );
    Widget row(List<Widget> buttons) => Row(
      children: [
        for (final (i, b) in buttons.indexed) ...[if (i > 0) const SizedBox(width: 6), b],
      ],
    );
    return PanelCard(
      title: 'Zaznaczone: $count',
      trailing: IconButton(
        tooltip: 'Odznacz',
        icon: const Glyph(AppIcons.close, size: 16),
        onPressed: onClose,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Wyrównaj w poziomie', style: text.titleSmall),
          const SizedBox(height: 8),
          row([
            button('Do lewej', () => onAlign(_Align.left)),
            button('Środkiem', () => onAlign(_Align.centerX)),
            button('Do prawej', () => onAlign(_Align.right)),
          ]),
          const SizedBox(height: 14),
          Text('Wyrównaj w pionie', style: text.titleSmall),
          const SizedBox(height: 8),
          row([
            button('Do góry', () => onAlign(_Align.top)),
            button('Środkiem', () => onAlign(_Align.centerY)),
            button('Do dołu', () => onAlign(_Align.bottom)),
          ]),
          const SizedBox(height: 14),
          Text('Równe odstępy', style: text.titleSmall),
          const SizedBox(height: 8),
          row([
            button('W poziomie', count >= 3 ? () => onDistribute(Axis.horizontal) : null),
            button('W pionie', count >= 3 ? () => onDistribute(Axis.vertical) : null),
          ]),
          const SizedBox(height: 14),
          Text(
            'Przeciągnij jeden z nich, żeby przesunąć wszystkie. Shift albo Ctrl dodaje do zaznaczenia, '
            'strzałki przesuwają o 10 cm.',
            style: text.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: onDuplicate,
                icon: const Glyph(AppIcons.copy, size: 16),
                label: const Text('Duplikuj'),
              ),
              const Spacer(),
              TextButton(
                onPressed: onDelete,
                style: TextButton.styleFrom(foregroundColor: AppColors.error),
                child: const Text('Usuń'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget item(Color fill, Color stroke, String label) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Container(
            width: 16,
            height: 12,
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: stroke, width: 1.5),
            ),
          ),
          const SizedBox(width: 8),
          Text(label, style: text.bodySmall),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        item(AppColors.accentTint, AppColors.accent, 'Goście przy stoliku'),
        item(AppColors.warning.withValues(alpha: 0.14), AppColors.warning, 'Zarezerwowany na tę godzinę'),
        item(AppColors.surface, AppColors.warning, 'Wolny, rezerwacja w ciągu 90 minut'),
        item(AppColors.surface, planLine, 'Wolny'),
      ],
    );
  }
}

class _ZoneInspector extends StatefulWidget {
  const _ZoneInspector({
    super.key,
    required this.zone,
    required this.tableCount,
    required this.onChanged,
    required this.onDelete,
    required this.uploading,
    required this.calibrating,
    required this.moving,
    required this.hidden,
    required this.onUpload,
    required this.onCalibrate,
    required this.onMove,
    required this.onOpacity,
    required this.onToggleHidden,
    required this.onRemove,
  });

  final FloorZone zone;
  final int tableCount;
  final ValueChanged<FloorZone> onChanged;
  final VoidCallback onDelete;

  // Podkład: plan pomieszczenia pod rysunkiem, jak w UniFi Design Center.
  final bool uploading;
  final bool calibrating;
  final bool moving;
  final bool hidden;
  final VoidCallback onUpload;
  final VoidCallback onCalibrate;
  final VoidCallback onMove;
  final ValueChanged<double> onOpacity;
  final VoidCallback onToggleHidden;
  final VoidCallback onRemove;

  @override
  State<_ZoneInspector> createState() => _ZoneInspectorState();
}

class _ZoneInspectorState extends State<_ZoneInspector> {
  late final _name = TextEditingController(text: widget.zone.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// Zatwierdza nazwę po Enter albo wyjściu z pola. Pusta wraca do bieżącej.
  void _apply() {
    final z = widget.zone;
    final name = _name.text.trim();
    if (name.isEmpty || name.length > 40) {
      showMessage(context, 'Podaj nazwę strefy, do 40 znaków.');
      _name.text = z.name;
      return;
    }
    if (name == z.name) return;
    widget.onChanged(z.copyWith(name: name));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final plan = widget.zone.plan;
    final muted = text.bodySmall?.copyWith(color: AppColors.textMuted);
    return PanelCard(
      title: 'Strefa',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Commit(
            onCommit: _apply,
            child: TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Nazwa strefy'),
              onSubmitted: (_) => _apply(),
            ),
          ),
          const SizedBox(height: 18),
          Text('Plan pomieszczenia', style: text.titleSmall),
          const SizedBox(height: 4),
          if (plan == null) ...[
            Text(
              'Wgraj rzut lokalu (PNG albo JPG), ustaw jego skalę i odrysuj na nim ściany narzędziem Ściana albo Pokój. '
              'Plan widać tylko tutaj, w Edycji sali.',
              style: muted,
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: widget.uploading ? null : widget.onUpload,
              icon: const Glyph(AppIcons.image, size: 16),
              label: Text(widget.uploading ? 'Wysyłanie…' : 'Wgraj plan'),
            ),
          ] else ...[
            Text(
              widget.calibrating
                  ? 'Kliknij na planie dwa punkty o znanej odległości (z Shift poziomo albo pionowo), potem wpisz ją. '
                        'Esc przerywa.'
                  : widget.moving
                  ? 'Przeciągnij plan pod rysunkiem. Esc albo „Gotowe” kończy.'
                  : '${metersLabel(plan.widthCm).replaceAll(' m', '')} × ${metersLabel(plan.heightCm)} w skali planu.',
              style: muted?.copyWith(fontFeatures: _tabular),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    // Węższe wcięcie: „Ustaw skalę” mieści się wtedy w jednej linii w panelu 320 px.
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
                    onPressed: widget.onCalibrate,
                    icon: const Glyph(AppIcons.lineSegment, size: 16),
                    label: const Text('Ustaw skalę'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
                    onPressed: widget.onMove,
                    icon: Glyph(widget.moving ? AppIcons.check : AppIcons.move, size: 16),
                    label: Text(widget.moving ? 'Gotowe' : 'Przesuń'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Text('Widoczność', style: muted),
                Expanded(
                  child: Slider(
                    value: plan.opacity.clamp(0.1, 1),
                    min: 0.1,
                    divisions: 9,
                    label: '${(plan.opacity * 100).round()}%',
                    onChanged: widget.onOpacity,
                  ),
                ),
                IconButton(
                  tooltip: widget.hidden ? 'Pokaż plan' : 'Ukryj plan na czas pracy',
                  onPressed: widget.onToggleHidden,
                  icon: Glyph(widget.hidden ? AppIcons.eyeSlash : AppIcons.eye, size: 16),
                ),
              ],
            ),
            Row(
              children: [
                TextButton(
                  onPressed: widget.uploading ? null : widget.onUpload,
                  child: Text(widget.uploading ? 'Wysyłanie…' : 'Zmień plik'),
                ),
                const Spacer(),
                TextButton(
                  onPressed: widget.onRemove,
                  style: TextButton.styleFrom(foregroundColor: AppColors.error),
                  child: const Text('Usuń plan'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          Text(
            'Stolików w strefie: ${widget.tableCount}. Kliknij stolik albo ścianę na planie, żeby zmienić '
            'wymiary. Narożnik ściany przeciągasz za punkt, a połączone ściany idą za nim.',
            style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: widget.onDelete,
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Usuń strefę'),
          ),
        ],
      ),
    );
  }
}

/// Panel zaznaczonej ściany: długość (koniec przesuwa się wzdłuż ściany razem z przyłączonymi ścianami),
/// grubość, podział na pół i usuwanie.
class _WallInspector extends StatefulWidget {
  const _WallInspector({
    super.key,
    required this.wall,
    required this.onLength,
    required this.onThickness,
    required this.onSplit,
    required this.onDuplicate,
    required this.onDelete,
    required this.onClose,
  });

  final FloorWall wall;
  final ValueChanged<int> onLength;
  final ValueChanged<int> onThickness;
  final VoidCallback onSplit;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  final VoidCallback onClose;

  @override
  State<_WallInspector> createState() => _WallInspectorState();
}

class _WallInspectorState extends State<_WallInspector> {
  late final _length = TextEditingController(text: '${widget.wall.length.round()}');
  late final _thickness = TextEditingController(text: '${widget.wall.thicknessCm}');

  @override
  void didUpdateWidget(covariant _WallInspector old) {
    super.didUpdateWidget(old);
    // Długość zmieniona przeciąganiem punktu na planie.
    if (old.wall.length.round() != widget.wall.length.round()) _length.text = '${widget.wall.length.round()}';
    if (old.wall.thicknessCm != widget.wall.thicknessCm) _thickness.text = '${widget.wall.thicknessCm}';
  }

  @override
  void dispose() {
    _length.dispose();
    _thickness.dispose();
    super.dispose();
  }

  void _applyLength() {
    final w = widget.wall;
    final v = parseInt(_length.text);
    if (v == null || v < 5 || v > 20000) {
      showMessage(context, 'Długość ściany od 5 do 20 000 cm.');
      _length.text = '${w.length.round()}';
      return;
    }
    if (v != w.length.round()) widget.onLength(v);
  }

  void _applyThickness() {
    final w = widget.wall;
    final v = parseInt(_thickness.text);
    if (v == null || v < 4 || v > 100) {
      showMessage(context, 'Grubość ściany od 4 do 100 cm.');
      _thickness.text = '${w.thicknessCm}';
      return;
    }
    if (v != w.thicknessCm) widget.onThickness(v);
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.wall;
    final text = Theme.of(context).textTheme;
    final degrees = ((math.atan2(w.b.dy - w.a.dy, w.b.dx - w.a.dx) * 180 / math.pi).round() % 180 + 180) % 180;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(child: Text('Ściana', style: text.titleMedium)),
                IconButton(
                  tooltip: 'Zamknij',
                  icon: const Glyph(AppIcons.close, size: 16),
                  onPressed: widget.onClose,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Kąt $degrees°. Przeciągnij punkt na końcu ściany, żeby przesunąć narożnik razem z połączonymi ścianami, '
              'albo samą ścianę, żeby rozciągnąć pokój.',
              style: text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _NumberField(controller: _length, label: 'Długość', suffix: 'cm', onCommit: _applyLength),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _NumberField(
                    controller: _thickness,
                    label: 'Grubość',
                    suffix: 'cm',
                    onCommit: _applyThickness,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: widget.onSplit,
                    icon: const Glyph(AppIcons.arrowsSplit, size: 16),
                    label: const Text('Podziel'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: widget.onDuplicate,
                    icon: const Glyph(AppIcons.copy, size: 16),
                    label: const Text('Duplikuj'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: widget.onDelete,
                style: TextButton.styleFrom(foregroundColor: AppColors.error),
                child: const Text('Usuń ścianę'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TableInspector extends StatefulWidget {
  const _TableInspector({
    super.key,
    required this.table,
    required this.zones,
    required this.onChanged,
    required this.onDuplicate,
    required this.onDelete,
    required this.onClose,
  });

  final DiningTable table;
  final List<String> zones;
  final ValueChanged<DiningTable Function(DiningTable)> onChanged;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  final VoidCallback onClose;

  @override
  State<_TableInspector> createState() => _TableInspectorState();
}

class _TableInspectorState extends State<_TableInspector> {
  late final _label = TextEditingController(text: widget.table.label);
  late final _width = TextEditingController(text: '${widget.table.widthCm}');
  late final _height = TextEditingController(text: '${widget.table.heightCm}');
  late final _group = TextEditingController(text: widget.table.joinGroup ?? '');

  @override
  void didUpdateWidget(covariant _TableInspector old) {
    super.didUpdateWidget(old);
    // Po przeciągnięciu albo obrocie wymiary się nie zmieniają, ale po zamianie
    // szerokości z głębokością pola muszą pokazać nowe wartości.
    if (old.table.widthCm != widget.table.widthCm) _width.text = '${widget.table.widthCm}';
    if (old.table.heightCm != widget.table.heightCm) _height.text = '${widget.table.heightCm}';
  }

  @override
  void dispose() {
    _label.dispose();
    _width.dispose();
    _height.dispose();
    _group.dispose();
    super.dispose();
  }

  /// Wymiary po Enter albo wyjściu z pola. Zły wpis wraca do bieżących wymiarów.
  void _applySize() {
    final t = widget.table;
    final w = parseInt(_width.text);
    final h = t.shape == TableShape.round ? w : parseInt(_height.text);
    if (w == null || h == null || w < 30 || h < 30 || w > 1000 || h > 1000) {
      showMessage(context, 'Wymiary blatu od 30 do 1000 cm.');
      _width.text = '${t.widthCm}';
      _height.text = '${t.heightCm}';
      return;
    }
    if (w == t.widthCm && h == t.heightCm) return;
    widget.onChanged((t) => resizedTable(t, w, h));
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.table;
    final text = Theme.of(context).textTheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  t.isSeat ? 'Miejsce do rezerwacji' : 'Stolik',
                  style: text.titleMedium,
                ),
              ),
              IconButton(
                tooltip: 'Zamknij',
                icon: const Glyph(AppIcons.close, size: 16),
                onPressed: widget.onClose,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _label,
                  maxLength: 8,
                  decoration: const InputDecoration(labelText: 'Numer', counterText: ''),
                  onChanged: (v) {
                    if (v.trim().isNotEmpty) widget.onChanged((x) => x.copyWith(label: v.trim()));
                  },
                ),
              ),
              if (!t.isSeat) ...[
                const SizedBox(width: 10),
                _Stepper(
                  label: 'Miejsca',
                  value: t.seats,
                  min: 1,
                  max: 30,
                  // Nowa liczba miejsc rozstawia krzesła od nowa.
                  onChanged: (v) => widget.onChanged((x) => x.copyWith(seats: v, resetChairs: true)),
                ),
              ],
            ],
          ),
          if (t.isSeat) ...[
            const SizedBox(height: 12),
            Text(
              'Pojedyncze krzesło albo hoker, który gość rezerwuje dla jednej osoby, na przykład przy barze. '
              'Sąsiednie miejsca z tą samą grupą łączenia system zestawi dla większej grupy.',
              style: text.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
          ],
          if (!t.isSeat) ...[
          const SizedBox(height: 14),
          SegmentedTabs<TableShape>(
            options: [for (final s in TableShape.values) (s, s.label)],
            selected: t.shape,
            onChanged: (s) {
              widget.onChanged(
                (x) => x.copyWith(
                  shape: s,
                  heightCm: s == TableShape.round ? x.widthCm : x.heightCm,
                  resetChairs: true,
                ),
              );
              if (s == TableShape.round) _height.text = _width.text;
            },
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _NumberField(
                  controller: _width,
                  label: t.shape == TableShape.round ? 'Średnica' : 'Szerokość',
                  suffix: 'cm',
                  onCommit: _applySize,
                ),
              ),
              if (t.shape == TableShape.rect) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: _NumberField(controller: _height, label: 'Głębokość', suffix: 'cm', onCommit: _applySize),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          if (t.shape == TableShape.rect)
            _RotationField(
              value: t.rotation,
              onChanged: (v) => widget.onChanged((x) => x.copyWith(rotation: v)),
            ),
          const SizedBox(height: 12),
          Text('Krzesła', style: text.titleSmall),
          const SizedBox(height: 4),
          Text(
            t.chairs == null
                ? 'Rozstawione automatycznie wzdłuż szerokości. Przeciągnij krzesło, żeby ustawić je po swojemu.'
                : 'Ustawione ręcznie. Krzesła przesuwają się tylko wokół blatu.',
            style: text.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
          if (t.chairs != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => widget.onChanged((x) => x.copyWith(resetChairs: true)),
                child: const Text('Rozstaw automatycznie'),
              ),
            ),
          ],
          const SizedBox(height: 10),
          PanelSelect<String>(
            initialValue: widget.zones.contains(t.zone) ? t.zone : null,
            decoration: const InputDecoration(labelText: 'Strefa'),
            items: [for (final z in widget.zones) DropdownMenuItem(value: z, child: Text(Fmt.capitalize(z)))],
            onChanged: (z) {
              if (z != null) widget.onChanged((x) => x.copyWith(zone: z));
            },
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _group,
            maxLength: 20,
            decoration: const InputDecoration(
              labelText: 'Grupa łączenia (opcjonalnie)',
              helperText: 'Stoliki z tą samą grupą system może zestawić dla większej rezerwacji.',
              helperMaxLines: 2,
              counterText: '',
            ),
            onChanged: (v) => widget.onChanged(
              (x) => v.trim().isEmpty ? x.copyWith(clearJoinGroup: true) : x.copyWith(joinGroup: v.trim()),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Pierwszeństwo przy doborze', style: text.bodyMedium),
                    Text(
                      'Wyższe wybierane wcześniej przy tej samej liczbie miejsc',
                      style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
              _Stepper(
                value: t.priority,
                min: 0,
                max: 9,
                onChanged: (v) => widget.onChanged((x) => x.copyWith(priority: v)),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Przyjmuje rezerwacje', style: text.bodyMedium),
                    Text(
                      'Wyłączony stolik zostaje na planie, ale system go nie dobiera',
                      style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
              Switch(
                value: t.active,
                onChanged: (v) => widget.onChanged((x) => x.copyWith(active: v)),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: widget.onDuplicate,
                icon: const Glyph(AppIcons.copy, size: 16),
                label: const Text('Duplikuj'),
              ),
              const Spacer(),
              TextButton(
                onPressed: widget.onDelete,
                style: TextButton.styleFrom(foregroundColor: AppColors.error),
                child: Text(t.isSeat ? 'Usuń miejsce' : 'Usuń stolik'),
              ),
            ],
          ),
          ],
        ),
      ),
    );
  }
}

/// Zatwierdza wpis przy wyjściu z pola (kliknięcie planu, Tab), jak w UniFi Design Center: bez „Zastosuj”.
class _Commit extends StatelessWidget {
  const _Commit({required this.onCommit, required this.child});

  final VoidCallback onCommit;
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (focused) {
      if (!focused) onCommit();
    },
    child: child,
  );
}

/// Pole liczby z jednostką. Wartość zatwierdza Enter albo wyjście z pola.
class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.controller,
    required this.label,
    required this.suffix,
    required this.onCommit,
  });

  final TextEditingController controller;
  final String label;
  final String suffix;
  final VoidCallback onCommit;

  @override
  Widget build(BuildContext context) {
    return _Commit(
      onCommit: onCommit,
      child: TextField(
        controller: controller,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
        style: const TextStyle(fontFeatures: _tabular),
        decoration: InputDecoration(labelText: label, suffixText: suffix),
        onSubmitted: (_) => onCommit(),
      ),
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.label,
  });

  final String? label;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null)
          Text(label!, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Mniej',
              icon: const Glyph(AppIcons.minus, size: 14),
              onPressed: value > min ? () => onChanged(value - 1) : null,
            ),
            SizedBox(
              width: 28,
              child: Text('$value', textAlign: TextAlign.center, style: text.titleSmall?.copyWith(fontFeatures: _tabular)),
            ),
            IconButton(
              tooltip: 'Więcej',
              icon: const Glyph(AppIcons.plus, size: 14),
              onPressed: value < max ? () => onChanged(value + 1) : null,
            ),
          ],
        ),
      ],
    );
  }
}

Future<String?> _askText(
  BuildContext context, {
  required String title,
  required String label,
  String action = 'Dodaj',
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _TextDialog(title: title, label: label, action: action),
  );
}

/// Okno z jednym polem tekstowym. Kontroler żyje tak długo jak okno.
class _TextDialog extends StatefulWidget {
  const _TextDialog({required this.title, required this.label, required this.action});

  final String title;
  final String label;
  final String action;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    if (value.isNotEmpty) Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 360,
        child: TextField(
          controller: _controller,
          autofocus: true,
          maxLength: 40,
          decoration: InputDecoration(labelText: widget.label, counterText: ''),
          onSubmitted: (_) => _submit(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          style: TextButton.styleFrom(foregroundColor: AppColors.textMuted),
          child: const Text('Anuluj'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.action)),
      ],
    );
  }
}

class _ElementInspector extends StatefulWidget {
  const _ElementInspector({
    super.key,
    required this.element,
    required this.onChanged,
    required this.onDuplicate,
    required this.onDelete,
    required this.onClose,
  });

  final FloorElement element;
  final ValueChanged<FloorElement Function(FloorElement)> onChanged;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  final VoidCallback onClose;

  @override
  State<_ElementInspector> createState() => _ElementInspectorState();
}

class _ElementInspectorState extends State<_ElementInspector> {
  late final _width = TextEditingController(text: '${widget.element.widthCm}');
  late final _height = TextEditingController(text: '${widget.element.heightCm}');

  @override
  void didUpdateWidget(covariant _ElementInspector old) {
    super.didUpdateWidget(old);
    // Wymiary zmienione uchwytami na planie.
    if (old.element.widthCm != widget.element.widthCm) _width.text = '${widget.element.widthCm}';
    if (old.element.heightCm != widget.element.heightCm) _height.text = '${widget.element.heightCm}';
  }

  @override
  void dispose() {
    _width.dispose();
    _height.dispose();
    super.dispose();
  }

  /// Wymiary po Enter albo wyjściu z pola. Zły wpis wraca do bieżących wymiarów.
  void _applySize() {
    final e = widget.element;
    final w = parseInt(_width.text);
    final h = e.shape == TableShape.round ? w : parseInt(_height.text);
    if (w == null || h == null || w < 5 || h < 5 || w > 5000 || h > 5000) {
      showMessage(context, 'Wymiary elementu od 5 do 5000 cm.');
      _width.text = '${e.widthCm}';
      _height.text = '${e.heightCm}';
      return;
    }
    if (w == e.widthCm && h == e.heightCm) return;
    widget.onChanged((x) => x.copyWith(widthCm: w, heightCm: h));
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.element;
    final text = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
          Row(
            children: [
              Expanded(child: Text('Element stały', style: text.titleMedium)),
              IconButton(
                tooltip: 'Zamknij',
                icon: const Glyph(AppIcons.close, size: 16),
                onPressed: widget.onClose,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Bar, filar, lada albo donica. Na planie jest jasnoszary, bez napisu, i nie da się go zarezerwować. '
            'Wymiary i obrót zmienisz też uchwytami na planie. Ściany rysuj narzędziem Ściana albo Pokój.',
            style: text.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: 14),
          SegmentedTabs<TableShape>(
            options: const [(TableShape.rect, 'Prostokąt'), (TableShape.round, 'Koło')],
            selected: e.shape,
            onChanged: (shape) {
              widget.onChanged((x) => x.copyWith(
                shape: shape,
                heightCm: shape == TableShape.round ? x.widthCm : x.heightCm,
              ));
              if (shape == TableShape.round) _height.text = _width.text;
            },
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _NumberField(
                  controller: _width,
                  label: e.shape == TableShape.round ? 'Średnica' : 'Szerokość',
                  suffix: 'cm',
                  onCommit: _applySize,
                ),
              ),
              if (e.shape == TableShape.rect) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: _NumberField(controller: _height, label: 'Głębokość', suffix: 'cm', onCommit: _applySize),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          if (e.shape == TableShape.rect)
            _RotationField(
              value: e.rotation,
              onChanged: (v) => widget.onChanged((x) => x.copyWith(rotation: v)),
            ),
          const SizedBox(height: 18),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: widget.onDuplicate,
                icon: const Glyph(AppIcons.copy, size: 16),
                label: const Text('Duplikuj'),
              ),
              const Spacer(),
              TextButton(
                onPressed: widget.onDelete,
                style: TextButton.styleFrom(foregroundColor: AppColors.error),
                child: const Text('Usuń element'),
              ),
            ],
          ),
          ],
        ),
      ),
    );
  }
}

/// Obrót w stopniach: pole do wpisania kąta i przyciski co 15°.
class _RotationField extends StatefulWidget {
  const _RotationField({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  @override
  State<_RotationField> createState() => _RotationFieldState();
}

class _RotationFieldState extends State<_RotationField> {
  late final _controller = TextEditingController(text: '${widget.value}');

  @override
  void didUpdateWidget(covariant _RotationField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && parseInt(_controller.text) != widget.value) {
      _controller.text = '${widget.value}';
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _set(int degrees) => widget.onChanged(degrees % 360);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        Text('Obrót', style: text.bodyMedium),
        const Spacer(),
        IconButton(
          tooltip: 'Obróć o 15° w lewo',
          icon: const Glyph(AppIcons.undo, size: 16),
          onPressed: () => _set(widget.value - 15),
        ),
        const SizedBox(width: 6),
        // Liczba stoi na środku pola, a stopnie przy prawej krawędzi,
        // tak samo jak „cm” w polach wymiarów.
        SizedBox(
          width: 84,
          height: 40,
          child: Stack(
            alignment: Alignment.center,
            children: [
              TextField(
                controller: _controller,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                textAlignVertical: TextAlignVertical.center,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
                style: const TextStyle(fontFeatures: _tabular),
                decoration: const InputDecoration(
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
                onChanged: (v) {
                  final degrees = parseInt(v);
                  if (degrees != null) _set(degrees);
                },
              ),
              Positioned(
                right: 10,
                child: IgnorePointer(
                  child: Text(
                    '°',
                    style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        IconButton(
          tooltip: 'Obróć o 15° w prawo',
          icon: const Glyph(AppIcons.refresh, size: 16),
          onPressed: () => _set(widget.value + 15),
        ),
      ],
    );
  }
}

/// Stan układu sali zapamiętany przed zmianą.
class _Snapshot {
  const _Snapshot({
    required this.zones,
    required this.tables,
    required this.elements,
    required this.walls,
    required this.deletedTables,
    required this.deletedElements,
    required this.deletedWalls,
    required this.deletedZones,
    required this.dirty,
    required this.zoneName,
  });

  final List<FloorZone> zones;
  final List<DiningTable> tables;
  final List<FloorElement> elements;
  final List<FloorWall> walls;
  final List<String> deletedTables;
  final List<String> deletedElements;
  final List<String> deletedWalls;
  final List<String> deletedZones;
  final bool dirty;
  final String? zoneName;
}
