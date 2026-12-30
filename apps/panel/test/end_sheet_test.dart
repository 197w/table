import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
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
import 'package:table_panel/features/inventory/inventory_docs.dart';
import 'package:table_panel/features/inventory/inventory_screen.dart';
import 'package:table_panel/features/reservations/waitlist_dialog.dart';
import 'package:table_panel/features/staff/timesheet.dart';
import 'package:table_panel/shared/side_panel.dart';

const _window = Size(1280, 760);
const _anna = StaffMember(id: 'm1', name: 'Anna Kowalska', color: 0, active: true);

final _flour = InventoryItem.fromJson({
  'id': 'maka',
  'name': 'Mąka',
  'unit': 'kg',
  'capacity': 25,
  'sort': 1,
  'pack_name': 'worek',
  'location': 'Magazyn suchy',
  'reorder_at': 50,
});

class _Repo implements PanelRepository {
  @override
  Future<List<MenuSection>> menu(String restaurantId) async => const [
    MenuSection(
      id: 's1',
      name: 'Pizze',
      position: 0,
      items: [
        MenuItem(
          id: 'd1',
          sectionId: 's1',
          name: 'Margherita',
          priceGrosze: 3000,
          allergens: [],
          position: 0,
          ingredients: [RecipeLine(itemId: 'maka', amount: 250, unit: InventoryUnit.g)],
        ),
      ],
    ),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(
  WidgetTester tester,
  void Function(BuildContext context) open, {
  Widget? button,
  List<InventoryContainer> containers = const [],
}) async {
  await tester.runAsync(() async {
    await initializeDateFormatting('pl_PL');
    final loader = FontLoader('packages/table_core/Geist');
    for (final weight in ['Regular', 'Medium', 'SemiBold']) {
      loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
    }
    await loader.load();
  });
  tester.view.physicalSize = _window;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppColors.use(PanelPalette.dark);
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('zdjecie'),
      child: ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(_Repo()),
          memberPermissionsProvider.overrideWithValue(const {'inventory_edit', 'menu_edit'}),
          inventoryContainersProvider.overrideWith((ref, id) async => containers),
          waitlistProvider.overrideWith(
            (ref, q) async => [
              WaitlistEntry.fromJson(const {
                'id': 'w1',
                'guest_name': 'Jan Nowak',
                'guest_phone': '+48500600700',
                'party_size': 4,
                'time_from': '18:00:00',
                'time_to': '20:30:00',
                'note': 'Najlepiej przy oknie',
                'guest_visits': 3,
                'status': 'waiting',
                'created_at': '2026-12-30T10:00:00Z',
              }),
              WaitlistEntry.fromJson(const {
                'id': 'w2',
                'guest_name': 'Małgorzata Wiśniewska-Kowalczyk',
                'party_size': 2,
                'time_from': '19:00:00',
                'time_to': '21:00:00',
                'status': 'offered',
                'offered_time': '19:30:00',
                'guest_visits': 0,
                'created_at': '2026-12-30T11:00:00Z',
              }),
            ],
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: PanelTheme.build(PanelPalette.dark),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child:
                  button ??
                  Builder(
                    builder: (context) => TextButton(onPressed: () => open(context), child: const Text('Otwórz')),
                  ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['TABLE_SHOTS'];
  if (dir == null) return;
  final box = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('zdjecie')));
  await tester.runAsync(() async {
    final image = await box.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$dir/$name.png').writeAsBytes(data!.buffer.asUint8List());
  });
}

/// Okno stoi przy prawej krawędzi, na całej wysokości i nad ekranem, a zamyka je kliknięcie obok.
Future<void> _check(WidgetTester tester, String name) async {
  final sheet = tester.getRect(find.byType(SideSheetFrame));
  expect(sheet.right, _window.width);
  expect(sheet.top, 0);
  expect(sheet.bottom, _window.height);
  expect(sheet.left, greaterThan(_window.width / 2));
  expect(find.byType(AlertDialog), findsNothing);
  await _shot(tester, name);
  await tester.tapAt(const Offset(300, 400));
  await tester.pumpAndSettle();
  expect(find.byType(SideSheetFrame), findsNothing);
}

void main() {
  testWidgets('składnik otwiera się z prawej, nad listą', (tester) async {
    await _pump(
      tester,
      (context) => showEndSheet<String>(context, builder: (_) => InventoryItemSheet(restaurantId: 'r1', item: _flour)),
    );
    await tester.tap(find.text('Otwórz'));
    await tester.pumpAndSettle();
    expect(find.text('Składnik'), findsOneWidget);
    expect(find.text('Margherita'), findsOneWidget);
    await _check(tester, 'skladnik');
  });

  testWidgets('„Popraw zmianę” i „Dopisz zmianę” otwierają się z prawej', (tester) async {
    final shift = StaffShift(
      id: 'x',
      memberId: 'm1',
      startedAt: DateTime(2026, 12, 29, 9, 58),
      endedAt: DateTime(2026, 12, 29, 18, 4),
    );
    await _pump(tester, (context) => openShiftSheet(context, const [_anna], shift: shift));
    await tester.tap(find.text('Otwórz'));
    await tester.pumpAndSettle();
    expect(find.text('Popraw zmianę'), findsOneWidget);
    expect(find.text('Czas zmiany: 8:06 h'), findsOneWidget);
    await _check(tester, 'zmiana');

    await _pump(tester, (context) => openShiftSheet(context, const [_anna]));
    await tester.tap(find.text('Otwórz'));
    await tester.pumpAndSettle();
    expect(find.text('Dopisz zmianę'), findsOneWidget);
    await tester.tap(find.byTooltip('Zamknij'));
    await tester.pumpAndSettle();
    expect(find.byType(SideSheetFrame), findsNothing);
  });

  testWidgets('lista oczekujących otwiera się z prawej', (tester) async {
    await _pump(tester, (_) {}, button: WaitlistButton(restaurantId: 'r1', day: DateTime(2026, 12, 30)));
    await tester.tap(find.byType(WaitlistButton));
    await tester.pumpAndSettle();
    expect(find.text('Lista oczekujących'), findsOneWidget);
    expect(find.text('Jan Nowak'), findsOneWidget);
    expect(find.text('Zmień godzinę'), findsOneWidget);
    await _check(tester, 'oczekujacy');
  });

  testWidgets('dostawa: puste pola pokazują same jednostki', (tester) async {
    await _pump(
      tester,
      (context) => showDialog<void>(
        context: context,
        builder: (_) => InventoryDocDialog(restaurantId: 'r1', delivery: true, items: [_flour], memberId: null),
      ),
    );
    await tester.tap(find.text('Otwórz'));
    await tester.pumpAndSettle();
    expect(find.text('luzem'), findsNothing);
    expect(find.text('pełne op.'), findsNothing);
    // Opakowanie widać, zanim ktoś coś wpisze.
    final shown = tester.widget<AnimatedOpacity>(
      find.ancestor(of: find.text('\u00a0op.'), matching: find.byType(AnimatedOpacity)).first,
    );
    expect(shown.opacity, 1);
    await tester.tap(find.byType(DropdownMenu<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mąka').last);
    await tester.pumpAndSettle();
    await _shot(tester, 'dostawa');
  });

  testWidgets('dostawa: liczba mieści się obok najdłuższego opakowania', (tester) async {
    final box = InventoryItem.fromJson(const {
      'id': 'x',
      'name': 'Oliwki',
      'unit': 'kg',
      'capacity': 25,
      'sort': 1,
      'pack_name': 'opakowanie',
    });
    await _pump(
      tester,
      (context) => showDialog<void>(
        context: context,
        builder: (_) => InventoryDocDialog(restaurantId: 'r1', delivery: true, items: [box], memberId: null),
      ),
    );
    await tester.tap(find.text('Otwórz'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownMenu<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Oliwki').last);
    await tester.pumpAndSettle();
    final field = find.byWidgetPredicate((w) => w is TextField && w.decoration?.suffixText == '\u00a0opakowań');
    await tester.enterText(field, '1250');
    await tester.pumpAndSettle();
    // Wcześniej z „125” widać było samo „5”.
    final editable = tester.renderObject<RenderEditable>(
      find.descendant(of: field, matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_Editable')),
    );
    expect(editable.maxScrollExtent, 0);
    await _shot(tester, 'dostawa_dluga');
  });

  testWidgets('„Pojemniki” otwierają się z prawej, a dodawanie i zmiana nad nimi', (tester) async {
    await _pump(
      tester,
      (context) => showEndSheet<void>(context, builder: (_) => const InventoryContainersSheet(restaurantId: 'r1')),
      containers: const [
        InventoryContainer(id: 'c1', name: 'Mały GN 1/6', tareG: 320),
        InventoryContainer(id: 'c2', name: 'Średni GN 1/2', tareG: 1150),
      ],
    );
    await tester.tap(find.text('Otwórz'));
    await tester.pumpAndSettle();
    expect(find.text('Pojemniki do ważenia'), findsOneWidget);
    expect(find.text('Średni GN 1/2'), findsOneWidget);

    await tester.tap(find.byTooltip('Zmień').last);
    await tester.pumpAndSettle();
    expect(find.text('Pojemnik'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Średni GN 1/2'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.getRect(find.byType(SideSheetFrame).last).right, _window.width);
    await _shot(tester, 'pojemnik');
    await tester.tap(find.text('Anuluj'));
    await tester.pumpAndSettle();
    await _check(tester, 'pojemniki');
  });
}
