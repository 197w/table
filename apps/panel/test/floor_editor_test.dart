import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/features/floor/floor_canvas.dart';
import 'package:table_panel/features/floor/floor_screen.dart';

DiningTable _table(String label, int x, int y) => DiningTable(
  id: 'id-$label',
  label: label,
  seats: 4,
  widthCm: 120,
  heightCm: 80,
  zone: 'sala',
  priority: 0,
  active: true,
  xCm: x,
  yCm: y,
  rotation: 0,
  shape: TableShape.rect,
);

FloorWall _wall(String id, int x1, int y1, int x2, int y2) =>
    FloorWall(id: id, zone: 'sala', x1Cm: x1, y1Cm: y1, x2Cm: x2, y2Cm: y2);

/// Geist zamiast testowej czcionki Ahem, żeby napisy w panelach miały prawdziwą szerokość.
Future<void> _loadFonts() async {
  final loader = FontLoader('packages/table_core/Geist');
  for (final weight in ['Regular', 'Medium', 'SemiBold']) {
    loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
  }
  await loader.load();
}

void main() {
  testWidgets('edytor sali: przeciąganie, przybliżanie, ściany, pokój, ramka, menu i cofanie', (tester) async {
    await tester.runAsync(_loadFonts);
    tester.view.physicalSize = const Size(1200, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppColors.use(PanelPalette.dark);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentRestaurantProvider.overrideWithValue(
            const PanelRestaurant(id: 'r1', name: 'Lokal', city: 'Kraków', isPro: true, role: StaffRole.owner),
          ),
          zonesProvider.overrideWith(
            (ref, id) async => const [FloorZone(id: 'z1', name: 'sala', widthCm: 1200, heightCm: 800, position: 0)],
          ),
          tablesProvider.overrideWith(
            (ref, id) async => [_table('S1', 200, 200), _table('S2', 420, 200), _table('S3', 640, 200)],
          ),
          elementsProvider.overrideWith((ref, id) async => const <FloorElement>[]),
          // Sala 12 × 8 m obrysowana czterema połączonymi ścianami.
          wallsProvider.overrideWith(
            (ref, id) async => [
              _wall('w-top', 0, 0, 1200, 0),
              _wall('w-right', 1200, 0, 1200, 800),
              _wall('w-bottom', 1200, 800, 0, 800),
              _wall('w-left', 0, 800, 0, 0),
            ],
          ),
          reservationsProvider.overrideWith((ref, q) async => const <PanelReservation>[]),
        ],
        child: MaterialApp(
          theme: PanelTheme.build(PanelPalette.dark),
          home: const Scaffold(body: FloorScreen()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    FloorCanvas canvas() => tester.widget<FloorCanvas>(find.byType(FloorCanvas));
    Offset at(double x, double y) => tester.getTopLeft(find.byType(FloorCanvas)) + canvas().view!.toScreen(Offset(x, y));
    DiningTable table(String label) => canvas().tables.firstWhere((t) => t.label == label);
    FloorWall wall(String id) => canvas().walls.firstWhere((w) => w.key == id);
    List<(Offset, Offset)> segments() => [for (final w in canvas().walls) (w.a, w.b)];

    // Kierownik edytuje od razu, bez „Edytuj układ”.
    expect(find.text('Edytuj układ'), findsNothing);
    expect(find.text('Zapisz układ'), findsOneWidget);

    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    Future<void> click(Offset p) async {
      await tester.sendEventToBinding(mouse.hover(p));
      await tester.sendEventToBinding(mouse.down(p));
      await tester.sendEventToBinding(mouse.up());
      await tester.pump();
    }

    Future<void> drag(Offset from, Offset to) async {
      await tester.sendEventToBinding(mouse.hover(from));
      await tester.sendEventToBinding(mouse.down(from));
      for (var i = 1; i <= 6; i++) {
        await tester.sendEventToBinding(mouse.move(Offset.lerp(from, to, i / 6)!));
        await tester.pump();
      }
      await tester.sendEventToBinding(mouse.up());
      await tester.pump();
    }

    // Stolik idzie za myszą co 10 cm.
    await drag(at(420, 200), at(423, 327));
    expect(table('S2').yCm, 330);
    expect(table('S2').xCm, 420);

    // Niezaznaczony stolik łapie się też za krzesło (krzesła stolika 120 × 80 stoją 65 cm nad i pod środkiem).
    // Krzesło zaznaczonego stolika ma uchwyt i przesuwa się samo, więc najpierw Esc odznacza.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await drag(at(390, 330 - 65), at(390, 330 - 65 + 150));
    expect((table('S2').xCm, table('S2').yCm), (420, 480));

    // Przeciąganie pustego miejsca przesuwa widok (zaznaczenie zostaje), a nie zaznacza ramką.
    final origin = canvas().view!.origin;
    await drag(at(1000, 650), at(1000, 650) + const Offset(40, 30));
    expect(canvas().view!.origin - origin, const Offset(40, 30));
    expect(canvas().selectedIds, {'id-S2'});
    await drag(at(1000, 650), at(1000, 650) - const Offset(40, 30));

    // Kółko myszy przybliża, Ctrl+0 wraca do całej strefy.
    final fitScale = canvas().view!.scale;
    await tester.sendEventToBinding(mouse.hover(at(600, 400)));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -400)));
    await tester.pump();
    expect(canvas().view!.scale, closeTo(fitScale * 2, 1e-9));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(canvas().view!.scale, closeTo(fitScale, 1e-9));

    // Plan nie ma ramki strefy: podłoga i kratka są na całej powierzchni, bez wymiarów strefy w panelu.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Nazwa strefy'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Szerokość'), findsNothing);

    // Ściana w kształcie litery L: dwa odcinki, pionowy i poziomy, połączone w narożniku.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await click(at(100, 700));
    await click(at(100, 500));
    await tester.pump(const Duration(milliseconds: 500));
    await click(at(500, 500));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    // Esc kończy ścianę i wraca do zaznaczania: kolejne kliknięcie nie zaczyna nowej ściany.
    await click(at(800, 600));
    expect(segments().skip(4), [
      (const Offset(100, 700), const Offset(100, 500)),
      (const Offset(100, 500), const Offset(500, 500)),
    ]);

    // Cofnięcie usuwa ostatni odcinek, ponowienie go przywraca.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.pump();
    expect(canvas().walls, hasLength(5));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyY);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(canvas().walls, hasLength(6));

    // Narożnik przeciąga się za punkt: obie ściany w nim idą za nim.
    await drag(at(100, 500), at(160, 460));
    expect(segments().skip(4), [
      (const Offset(100, 700), const Offset(160, 460)),
      (const Offset(160, 460), const Offset(500, 500)),
    ]);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(segments()[5], (const Offset(100, 500), const Offset(500, 500)));

    // Połączona ściana sali przesuwa się tylko w poprzek, a sąsiednie ściany się rozciągają.
    await drag(at(1200, 400), at(1100, 430));
    expect((wall('w-right').a, wall('w-right').b), (const Offset(1100, 0), const Offset(1100, 800)));
    expect(wall('w-top').b, const Offset(1100, 0));
    expect(wall('w-bottom').a, const Offset(1100, 800));

    // Zaznaczona ściana ma panel z długością: nowa długość przesuwa jej koniec wzdłuż ściany.
    await click(at(300, 500));
    expect(find.widgetWithText(TextField, 'Grubość'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Długość'), '300');
    await click(at(800, 650));
    expect(segments()[5], (const Offset(100, 500), const Offset(400, 500)));

    // Pokój: przeciągnięcie od narożnika do narożnika rysuje cztery połączone ściany, zaznaczone. Skrót P działa,
    // choć przed chwilą fokus miało pole „Długość”: kliknięcie planu oddaje mu klawiaturę.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await drag(at(700, 450), at(1000, 650));
    expect(segments().skip(6), [
      (const Offset(700, 450), const Offset(1000, 450)),
      (const Offset(1000, 450), const Offset(1000, 650)),
      (const Offset(1000, 650), const Offset(700, 650)),
      (const Offset(700, 650), const Offset(700, 450)),
    ]);
    expect(canvas().selectedIds, hasLength(4));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);

    // Wpisana długość: ściana 250 cm od klikniętego punktu.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await click(at(750, 720));
    for (final digit in ['2', '5', '0']) {
      await tester.sendKeyEvent(LogicalKeyboardKey(digit.codeUnitAt(0)), character: digit);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(segments().last, (const Offset(750, 720), const Offset(1000, 720)));

    // Ramka (z Shift) zaznacza stoliki, które przecina.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await drag(at(120, 120), at(720, 260));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(canvas().selectedIds, {'id-S1', 'id-S3'});
    expect(find.text('Zaznaczone: 2'), findsOneWidget);

    // Strzałka przesuwa całe zaznaczenie o 10 cm.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect((table('S1').xCm, table('S3').xCm), (210, 650));

    // Prawy przycisk na stoliku: menu z obrotem o 90°.
    final right = TestPointer(2, PointerDeviceKind.mouse, null, kSecondaryMouseButton);
    await tester.sendEventToBinding(right.hover(at(210, 200)));
    await tester.sendEventToBinding(right.down(at(210, 200)));
    await tester.sendEventToBinding(right.up());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Obróć o 90°'));
    await tester.pumpAndSettle();
    expect((table('S1').rotation, table('S3').rotation), (90, 90));

    // Szerokość z pola po prawej zapisuje się po wyjściu z pola (kliknięcie planu), bez „Zastosuj”.
    await click(at(650, 200));
    await tester.enterText(find.widgetWithText(TextField, 'Szerokość'), '150');
    await click(at(1000, 650));
    expect(table('S3').widthCm, 150);
    expect(find.text('Zastosuj wymiary'), findsNothing);

    // Krzesło zaznaczonego stolika przyciąga się do osi stolika: przesunięte prawie na środek boku staje na środku.
    await click(at(420, 480));
    await drag(at(420 - 20, 480 - 65), at(420 - 3, 480 - 66));
    expect(table('S2').chairs![0].x, 0);
    expect(table('S2').chairs![0].y, -65);

    await tester.pumpWidget(const SizedBox());
  });
}
