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
import 'package:table_panel/features/menu/menu_screen.dart';

// „Duplikuj” w Menu (03.12.2026, prośba użytkownika): kopia „Pizza” to „Pizza (1)”, kolejna „Pizza (2)” i tak dalej,
// zaraz pod oryginałem.

/// Menu w pamięci: `duplicateItem` wstawia kopię pod oryginałem tak jak baza.
class _MenuRepo implements PanelRepository {
  /// Dania sekcji A w kolejności.
  final items = <({String id, String name})>[(id: 'i1', name: 'Pizza'), (id: 'i2', name: 'Cola')];
  final copies = <({String from, String name, List<String> order})>[];

  @override
  Future<List<MenuSection>> menu(String restaurantId) async => [
    MenuSection.fromJson({
      'id': 'A',
      'name': 'Dania',
      'position': 0,
      'menu_items': [
        for (var i = 0; i < items.length; i++)
          {'id': items[i].id, 'section_id': 'A', 'name': items[i].name, 'price_grosze': 3200, 'position': i},
      ],
    }),
  ];

  @override
  Future<String> duplicateItem(MenuItem item, {required String name, required List<MenuItem> sectionItems}) async {
    copies.add((from: item.id, name: name, order: [for (final i in sectionItems) i.id]));
    final id = 'c${copies.length}';
    items.insert(items.indexWhere((i) => i.id == item.id) + 1, (id: id, name: name));
    return id;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('nazwa kopii: (1), potem kolejny wolny numer', () {
    expect(menuCopyName('Pizza', ['Pizza']), 'Pizza (1)');
    expect(menuCopyName('Pizza', ['Pizza', 'Pizza (1)']), 'Pizza (2)');
    expect(menuCopyName('Pizza', ['Pizza', 'Pizza (1)', 'Pizza (2)']), 'Pizza (3)');
    // Kopia kopii liczy od tej samej nazwy, a wolna dziura dostaje swój numer.
    expect(menuCopyName('Pizza (1)', ['Pizza', 'Pizza (1)']), 'Pizza (2)');
    expect(menuCopyName('Pizza', ['Pizza', 'Pizza (2)']), 'Pizza (1)');
    // Wielkość liter i spacje nie mają znaczenia.
    expect(menuCopyName('Pizza', ['pizza', ' PIZZA (1) ']), 'Pizza (2)');
    // Nawias bez samej liczby to część nazwy.
    expect(menuCopyName('Cola (0,5 l)', ['Cola (0,5 l)']), 'Cola (0,5 l) (1)');
    // Mieści się w 80 znakach pola nazwy.
    final long = 'a' * 80;
    final copy = menuCopyName(long, [long]);
    expect(copy.length, lessThanOrEqualTo(80));
    expect(copy, endsWith(' (1)'));
  });

  testWidgets('„Duplikuj” dodaje „Pizza (1)” pod oryginałem i otwiera kopię, druga kopia to „Pizza (2)”', (tester) async {
    await tester.runAsync(() async {
      await initializeDateFormatting('pl_PL');
      final loader = FontLoader('packages/table_core/Geist');
      for (final weight in ['Regular', 'Medium', 'SemiBold']) {
        loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
      }
      await loader.load();
    });
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppColors.use(PanelPalette.dark);
    final repo = _MenuRepo();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentRestaurantProvider.overrideWithValue(
            const PanelRestaurant(id: 'r1', name: 'Lokal', city: 'Białystok', isPro: true, role: StaffRole.owner),
          ),
          memberPermissionsProvider.overrideWithValue({'menu', 'menu_edit', 'menu_availability'}),
          repositoryProvider.overrideWithValue(repo),
          inventoryItemsProvider.overrideWith((ref, id) async => const <InventoryItem>[]),
        ],
        child: MaterialApp(
          theme: PanelTheme.build(PanelPalette.dark),
          home: const Scaffold(body: MenuScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> duplicate(String dish) async {
      final row = find.ancestor(of: find.text(dish), matching: find.byType(InkWell)).first;
      await tester.tap(find.descendant(of: row, matching: find.byTooltip('Więcej')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Duplikuj').last);
      await tester.pumpAndSettle();
    }

    // Napis w tabeli (bez pola nazwy w oknie kopii).
    double y(String name) => tester.getTopLeft(find.byWidgetPredicate((w) => w is Text && w.data == name)).dy;

    await duplicate('Pizza');
    expect(repo.copies.single.from, 'i1');
    expect(repo.copies.single.name, 'Pizza (1)');
    expect(repo.copies.single.order, ['i1', 'i2']);
    expect(find.text('Pizza (1)'), findsWidgets);
    expect(y('Pizza') < y('Pizza (1)') && y('Pizza (1)') < y('Cola'), isTrue, reason: 'kopia zaraz pod oryginałem');
    // Otwarte okno kopii z jej nazwą.
    expect(find.text('Edytuj pozycję'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Pizza (1)'), findsOneWidget);

    await duplicate('Pizza');
    expect(repo.copies.last.name, 'Pizza (2)');
    expect(repo.copies.last.order, ['i1', 'c1', 'i2']);
    expect(find.widgetWithText(TextField, 'Pizza (2)'), findsOneWidget);
  });
}
