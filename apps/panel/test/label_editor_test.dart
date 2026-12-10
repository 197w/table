import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/data/repository.dart';
import 'package:table_panel/features/printing/label_printing.dart';
import 'package:table_panel/features/printing/printers_screen.dart';

// Edytor etykiet (10.12.2026, prośby użytkownika: „napraw powiększanie i zmniejszanie obiektów w etykietach”,
// „dodaj możliwość obracania obiektów w etykietach”, „Dane dla dostawcy”). Wcześniej dolny uchwyt elementu leżał
// pod elementem dodanym później i przeciągał tamten zamiast zmieniać rozmiar.

const _restaurant = PanelRestaurant(id: 'r1', name: 'Lokal', city: 'Białystok', isPro: true, role: StaffRole.owner);

class _Repo implements PanelRepository {
  _Repo(this.stored);

  Map<String, dynamic>? stored;
  final saved = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>?> labelTemplateJson(String restaurantId) async => stored;

  @override
  Future<void> saveLabelTemplate(Map<String, dynamic> params) async {
    saved.add(params);
    stored = {
      'width_mm': params['p_width_mm'],
      'height_mm': params['p_height_mm'],
      'per': params['p_per'],
      'kinds': params['p_kinds'],
      'sections': params['p_sections'],
      'elements': params['p_elements'],
      'driver_enabled': params['p_driver_enabled'],
      'driver': params['p_driver'],
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Wzór 100 × 50 mm: tekst „a”, a zaraz pod nim ramka „b” (dodana później, więc wyżej w stosie).
Map<String, dynamic> _template() => {
  'width_mm': 100,
  'height_mm': 50,
  'per': 'item',
  'kinds': ['delivery', 'pickup'],
  'sections': <String>[],
  'elements': [
    {'id': 'a', 'type': 'text', 'x': 10, 'y': 10, 'w': 40, 'h': 10, 'text': 'Smacznego', 'size': 12},
    {'id': 'b', 'type': 'box', 'x': 10, 'y': 20, 'w': 40, 'h': 10, 'stroke': 0.5},
  ],
};

Future<_Repo> _boot(WidgetTester tester) async {
  await tester.runAsync(() async {
    await initializeDateFormatting('pl_PL');
    final loader = FontLoader('packages/table_core/Geist');
    for (final weight in ['Regular', 'Medium', 'SemiBold']) {
      loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
    }
    await loader.load();
  });
  tester.view.physicalSize = const Size(1600, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppColors.use(PanelPalette.dark);
  final repo = _Repo(_template());
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currentRestaurantProvider.overrideWithValue(_restaurant),
        memberPermissionsProvider.overrideWithValue(const {'profile', 'orders'}),
        repositoryProvider.overrideWithValue(repo),
        menuProvider.overrideWith((ref, id) async => const <MenuSection>[]),
        systemPrintersProvider.overrideWith((ref) async => const <String>[]),
      ],
      child: MaterialApp(
        theme: PanelTheme.build(PanelPalette.dark),
        home: const Scaffold(body: PrintersScreen()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

/// Punkt etykiety (mm) na ekranie: ten sam układ co w płótnie edytora (40 px marginesu, najwyżej 9 px na mm).
Offset Function(double x, double y) _mapper(WidgetTester tester) {
  final canvas = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_LabelCanvas');
  expect(canvas, findsOneWidget);
  final box = tester.getRect(canvas);
  final scale = math.min(math.min((box.width - 80) / 100, (box.height - 80) / 50), 9.0).clamp(1.0, 9.0);
  final origin = box.topLeft + Offset((box.width - 100 * scale) / 2, (box.height - 50 * scale) / 2);
  return (x, y) => origin + Offset(x, y) * scale;
}

Future<void> _save(WidgetTester tester) async {
  await tester.ensureVisible(find.text('Zapisz etykietę'));
  await tester.tap(find.text('Zapisz etykietę'));
  await tester.pumpAndSettle();
}

Future<void> _drag(WidgetTester tester, Offset from, Offset to) async {
  final g = await tester.startGesture(from, kind: PointerDeviceKind.mouse, buttons: kPrimaryButton);
  await tester.pump(const Duration(milliseconds: 150));
  const steps = 6;
  for (var i = 1; i <= steps; i++) {
    await g.moveTo(Offset.lerp(from, to, i / steps)!);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await g.up();
  await tester.pump();
}

Map<String, dynamic> _element(Map<String, dynamic> params, String id) =>
    (params['p_elements'] as List).cast<Map<String, dynamic>>().firstWhere((e) => e['id'] == id);

void main() {
  testWidgets('uchwyt nad sąsiednim elementem zmienia rozmiar, kółko obraca, R obraca o 90°', (tester) async {
    final repo = await _boot(tester);
    final at = _mapper(tester);

    // Zaznaczenie „a” i przeciągnięcie dolnego uchwytu (leży na górnej krawędzi „b”) o 5 mm w dół.
    await tester.tapAt(at(30, 15));
    await tester.pump();
    await _drag(tester, at(30, 20), at(30, 25));

    // Prawy dolny róg tekstu: powiększenie z zachowaniem proporcji razem z czcionką (po przekątnej o połowę).
    await _drag(tester, at(50, 25), at(70, 32.5));

    await _save(tester);
    expect(repo.saved, hasLength(1));
    var a = _element(repo.saved.last, 'a');
    final b = _element(repo.saved.last, 'b');
    expect(a['x'], 10);
    expect(a['y'], 10);
    expect(a['w'], 60);
    expect(a['h'], closeTo(22.5, 0.01));
    expect(a['size'], 18);
    // Ramka pod spodem bez zmian.
    expect([b['x'], b['y'], b['w'], b['h']], [10, 20, 40, 10]);

    // Kółko obrotu nad środkiem górnej krawędzi; ruch w prawo od środka to obrót o 90°.
    final knob = at(40, 10) + const Offset(0, -22);
    final center = at(40, 21.25);
    await _drag(tester, knob, center + const Offset(200, 0));
    await _save(tester);
    a = _element(repo.saved.last, 'a');
    expect(a['rot'], 90);
    // Obrócony element zostaje na etykiecie (60 mm wysokości nie mieści się w 50, więc stoi od góry).
    expect(a['y'] as num, greaterThan(10));

    // R obraca zaznaczony element o kolejne 90°, Shift+R wraca.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pump();
    await _save(tester);
    expect(_element(repo.saved.last, 'a')['rot'], 180);
  });

  testWidgets('Dane dla dostawcy: przełącznik i osobny wzór w edytorze, zapis razem z etykietą dań', (tester) async {
    final repo = await _boot(tester);

    expect(find.text('Dane dla dostawcy'), findsWidgets);
    final row = find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_SwitchRow' && (w as dynamic).title == 'Drukuj przy dostawach',
    );
    await tester.ensureVisible(row);
    await tester.tap(find.descendant(of: row, matching: find.byType(Switch)));
    await tester.pump();
    await tester.ensureVisible(find.text('Wygląd danych dla dostawcy'));
    await tester.tap(find.text('Wygląd danych dla dostawcy'));
    await tester.pumpAndSettle();
    // Wzór dla dostawcy ma kod QR z nawigacją i adres.
    expect(find.text('Dla dostawcy'), findsWidgets);

    await _save(tester);
    final params = repo.saved.single;
    expect(params['p_driver_enabled'], isTrue);
    final driver = params['p_driver'] as Map<String, dynamic>;
    final texts = [for (final e in driver['elements'] as List) (e as Map)['text']];
    expect(texts, contains('{nawigacja}'));
    expect(texts, contains('{adres}'));
    // Etykieta dań bez zmian.
    expect((params['p_elements'] as List), hasLength(2));
  });
}
