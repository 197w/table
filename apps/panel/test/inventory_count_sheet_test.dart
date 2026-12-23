import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/features/inventory/inventory_screen.dart';

void main() {
  testWidgets('spis: luzem w dwóch kolumnach, kilogramy po lewej i gramy po prawej, sztuki tylko po prawej', (tester) async {
    await tester.runAsync(() async {
      await initializeDateFormatting('pl_PL');
      final loader = FontLoader('packages/table_core/Geist');
      for (final weight in ['Regular', 'Medium', 'SemiBold']) {
        loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
      }
      await loader.load();
    });
    tester.view.physicalSize = const Size(1500, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppColors.use(PanelPalette.dark);
    final items = [
      InventoryItem.fromJson({'id': 'm', 'name': 'Mąka', 'unit': 'kg', 'capacity': 50, 'sort': 1, 'pack_name': 'worek'}),
      InventoryItem.fromJson({'id': 'w', 'name': 'Woda', 'unit': 'l', 'capacity': 9, 'sort': 2, 'pack_name': 'zgrzewka'}),
      InventoryItem.fromJson({'id': 'j', 'name': 'Jajka', 'unit': 'szt', 'capacity': 30, 'sort': 3, 'pack_name': 'tacka'}),
    ];
    final count = InventoryCount.fromJson({
      'id': 'c1',
      'started_at': '2026-11-24T08:00:00Z',
      'lines': [
        {'item_id': 'm', 'name': 'Mąka', 'unit': 'kg', 'capacity': 50, 'quantity': 51.5, 'packages': 1, 'loose': 1500},
      ],
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentRestaurantProvider.overrideWithValue(
            const PanelRestaurant(id: 'r1', name: 'Lokal', city: 'Białystok', isPro: true, role: StaffRole.owner),
          ),
          memberPermissionsProvider.overrideWithValue({'inventory_edit', 'inventory_count'}),
          inventoryItemsProvider.overrideWith((ref, id) async => items),
          inventoryStockProvider.overrideWith((ref, id) async => const <InventoryStock>[]),
          inventoryContainersProvider.overrideWith((ref, id) async => const <InventoryContainer>[]),
          inventoryCountsProvider.overrideWith((ref, id) async => [count]),
          profileProvider.overrideWith((ref, id) async => throw StateError('bez profilu')),
        ],
        child: MaterialApp(
          theme: PanelTheme.build(PanelPalette.dark),
          home: const Scaffold(body: InventoryScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Dwie kolumny luzem w nagłówku.
    expect(find.text('Luzem: kg, l'), findsOneWidget);
    expect(find.text('Luzem: g, ml'), findsOneWidget);
    // Mąka z zapisanym 1500 g pokazuje 1 kg i 500 g.
    TextField field(String text) => tester.widget<TextField>(find.byWidgetPredicate((w) => w is TextField && w.controller?.text == text).first);
    expect(field('1').decoration?.suffixText, isNotNull);
    expect(find.byWidgetPredicate((w) => w is TextField && w.decoration?.suffixText == 'kg'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is TextField && w.decoration?.suffixText == 'l'), findsOneWidget);
    // Gramy, mililitry i sztuki są w prawej kolumnie.
    expect(find.byWidgetPredicate((w) => w is TextField && w.decoration?.suffixText == 'g'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is TextField && w.decoration?.suffixText == 'ml'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is TextField && w.decoration?.suffixText == 'szt.'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is TextField && w.controller?.text == '500'), findsOneWidget);
    // Wpisanie samych gramów i kilogramów liczy razem: 1 worek (50 kg) + 2 kg + 250 g.
    expect(find.text('51,5 kg'), findsOneWidget);
  });
  testWidgets('pojemnik: widoczny przycisk 40 px także w najmniejszym oknie', (tester) async {
    await tester.runAsync(() async {
      await initializeDateFormatting('pl_PL');
      final loader = FontLoader('packages/table_core/Geist');
      for (final weight in ['Regular', 'Medium', 'SemiBold']) {
        loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
      }
      await loader.load();
    });
    AppColors.use(PanelPalette.dark);
    addTearDown(tester.view.reset);
    final button = find.byTooltip('Ważone bez pojemnika. Kliknij, żeby wybrać pojemnik');
    // 1032: najmniejsze okno panelu (1100) bez bocznego paska.
    for (final size in const [Size(1032, 720), Size(1424, 860), Size(1920, 1009)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            currentRestaurantProvider.overrideWithValue(
              const PanelRestaurant(id: 'r1', name: 'Lokal', city: 'Białystok', isPro: true, role: StaffRole.owner),
            ),
            memberPermissionsProvider.overrideWithValue({'inventory_count'}),
            inventoryItemsProvider.overrideWith(
              (ref, id) async => [
                InventoryItem.fromJson({
                  'id': 'm',
                  'name': 'Mąka pszenna typ 00 do pizzy',
                  'unit': 'kg',
                  'capacity': 50,
                  'sort': 1,
                  'pack_name': 'worek',
                }),
              ],
            ),
            inventoryStockProvider.overrideWith((ref, id) async => const <InventoryStock>[]),
            inventoryContainersProvider.overrideWith(
              (ref, id) async => const [InventoryContainer(id: 'k', name: 'Kuweta', tareG: 1250)],
            ),
            inventoryCountsProvider.overrideWith(
              (ref, id) async => [
                InventoryCount.fromJson({'id': 'c1', 'started_at': '2026-11-24T08:00:00Z', 'lines': const []}),
              ],
            ),
            profileProvider.overrideWith((ref, id) async => throw StateError('bez profilu')),
          ],
          child: MaterialApp(
            theme: PanelTheme.build(PanelPalette.dark),
            home: const Scaffold(body: InventoryScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$size');
      expect(tester.getSize(button).height, 40);
      expect(tester.getSize(button).width, greaterThanOrEqualTo(40));
      if (size.width > 1400) {
        expect(find.descendant(of: button, matching: find.text('Bez pojemnika')), findsOneWidget, reason: '$size');
      }

      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('W pojemniku Kuweta'));
      await tester.pumpAndSettle();
      final weighed = find.byTooltip('Ważone w pojemniku Kuweta (${inventoryGrouped(1250)} g)');
      expect(weighed, findsOneWidget);
      expect(find.descendant(of: weighed, matching: find.text('−${inventoryGrouped(1250)} g')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '$size');
    }
  });
}
