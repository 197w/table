import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/ingredient_links.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/data/repository.dart';
import 'package:table_panel/features/inventory/ingredient_menu_items.dart';
import 'package:table_panel/features/inventory/inventory_screen.dart';
import 'package:table_panel/shared/side_panel.dart';

MenuItem _dish(String id, String name, [List<RecipeLine> recipe = const []]) => MenuItem(
  id: id,
  sectionId: 's',
  name: name,
  priceGrosze: 3000,
  allergens: const [],
  position: 0,
  ingredients: recipe,
);

final _menu = [
  MenuSection(
    id: 's1',
    name: 'Pizze',
    position: 0,
    items: [
      _dish('d1', 'Margherita', const [
        RecipeLine(itemId: 'maka', amount: 250, unit: InventoryUnit.g),
        RecipeLine(itemId: 'ser', amount: 0.12, unit: InventoryUnit.kg),
      ]),
      _dish('d2', 'Capricciosa', const [RecipeLine(itemId: 'maka', amount: 260, unit: InventoryUnit.g)]),
    ],
  ),
  MenuSection(id: 's2', name: 'Zupy', position: 1, items: [_dish('d3', 'Żurek')]),
];

InventoryItem _item(String id, String name, String unit) =>
    InventoryItem.fromJson({'id': id, 'name': name, 'unit': unit, 'capacity': 25, 'sort': 1});

class _Repo implements PanelRepository {
  final saved = <(String?, String, InventoryUnit)>[];
  bool menuFails = false;

  @override
  Future<List<MenuSection>> menu(String restaurantId) async =>
      menuFails ? throw const AppFailure('Brak połączenia z serwerem.') : _menu;

  @override
  Future<String> saveInventoryItem(
    String restaurantId, {
    String? id,
    required String name,
    required InventoryUnit unit,
    required double capacity,
    String? location,
    String? packName,
    String? containerId,
    int? depositGrosze,
    double? reorderAt,
    bool details = false,
  }) async {
    saved.add((id, name, unit));
    return id ?? 'nowy';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Links implements IngredientLinksRepository {
  final saved = <(String, List<IngredientLink>)>[];
  bool fails = false;

  @override
  Future<void> save(String itemId, List<IngredientLink> links) async {
    if (fails) throw const AppFailure('Brak połączenia z serwerem.');
    saved.add((itemId, links));
  }
}

String? _result;

Future<(_Repo, _Links)> _open(
  WidgetTester tester, {
  InventoryItem? item,
  Set<String> permissions = const {'inventory_edit', 'menu_edit'},
  bool menuFails = false,
}) async {
  await tester.runAsync(() async {
    await initializeDateFormatting('pl_PL');
    final loader = FontLoader('packages/table_core/Geist');
    for (final weight in ['Regular', 'Medium', 'SemiBold']) {
      loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
    }
    await loader.load();
  });
  // Najmniejsze okno panelu.
  tester.view.physicalSize = const Size(1100, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppColors.use(PanelPalette.dark);
  final repo = _Repo()..menuFails = menuFails;
  final links = _Links();
  _result = null;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        ingredientLinksRepositoryProvider.overrideWithValue(links),
        memberPermissionsProvider.overrideWithValue(permissions),
        inventoryContainersProvider.overrideWith((ref, id) async => const <InventoryContainer>[]),
        inventoryItemsProvider.overrideWith((ref, id) async => const <InventoryItem>[]),
      ],
      child: MaterialApp(
        theme: PanelTheme.build(PanelPalette.dark),
        builder: (_, child) => ToastHost(child: child!),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => _result = await showEndSheet<String>(
                context,
                builder: (_) => InventoryItemSheet(restaurantId: 'r1', item: item),
              ),
              child: const Text('Otwórz'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Otwórz'));
  await tester.pumpAndSettle();
  return (repo, links);
}

Finder _amount(String dish) => find.descendant(
  of: find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Ilość na porcję: $dish'),
  matching: find.byType(TextField),
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('nowy składnik od razu łączy się z kilkoma pozycjami', (tester) async {
    final (repo, links) = await _open(tester);
    await tester.enterText(find.byType(TextField).first, 'Mozzarella');
    await _tap(tester, find.text('Kilogramy').hitTestable().evaluate().isEmpty ? find.text('kg') : find.text('Kilogramy'));
    final capacity = find.byWidgetPredicate((w) => w is TextField && w.decoration?.suffixText == 'kg').first;
    await tester.ensureVisible(capacity);
    await tester.enterText(capacity, '5');

    await _tap(tester, find.text('Połącz'));
    // Wyszukiwanie bez polskich znaków.
    await tester.enterText(find.widgetWithText(TextField, 'Szukaj pozycji albo działu'), 'zurek');
    await tester.pumpAndSettle();
    expect(find.text('Margherita'), findsNothing);
    await tester.tap(find.text('Żurek'));
    await tester.enterText(find.byWidgetPredicate((w) => w is TextField && w.controller == null).last, '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Margherita'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gotowe (2)'));
    await tester.pumpAndSettle();

    // Bez ilości nic się nie zapisuje, a pozycje są zaznaczone.
    await tester.tap(find.widgetWithText(FilledButton, 'Dodaj'));
    await tester.pumpAndSettle();
    expect(repo.saved, isEmpty);
    expect(find.textContaining('Wpisz, ile składnika zużywa jedna porcja, albo'), findsNWidgets(2));

    await tester.ensureVisible(_amount('Margherita'));
    await tester.enterText(_amount('Margherita'), '120');
    await tester.ensureVisible(_amount('Żurek'));
    await tester.enterText(_amount('Żurek'), '0,5');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Dodaj'));
    await tester.pumpAndSettle();
    expect(repo.saved, [(null, 'Mozzarella', InventoryUnit.kg)]);
    expect(links.saved.single.$1, 'nowy');
    // Porcja w mniejszej jednostce składnika: gramach.
    expect(links.saved.single.$2, unorderedEquals([
      (menuItemId: 'd1', amount: 120.0, unit: InventoryUnit.g),
      (menuItemId: 'd3', amount: 0.5, unit: InventoryUnit.g),
    ]));
    expect(_result, 'nowy');
  });

  testWidgets('edycja: połączenia z receptur, odłączenie jednej i zapis tylko przy zmianie', (tester) async {
    var (_, links) = await _open(tester, item: _item('maka', 'Mąka', 'kg'));
    expect(tester.widget<TextField>(_amount('Margherita')).controller!.text, '250');
    expect(tester.widget<TextField>(_amount('Capricciosa')).controller!.text, '260');
    expect(find.text('Żurek'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Zapisz'));
    await tester.pumpAndSettle();
    expect(links.saved, isEmpty);

    (_, links) = await _open(tester, item: _item('maka', 'Mąka', 'kg'));
    await _tap(tester, find.byTooltip('Odłącz').first);
    expect(find.text('Margherita'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Zapisz'));
    await tester.pumpAndSettle();
    expect(links.saved.single.$1, 'maka');
    expect(links.saved.single.$2, [(menuItemId: 'd2', amount: 260.0, unit: InventoryUnit.g)]);
  });

  testWidgets('nieudany zapis połączeń nie dodaje składnika drugi raz', (tester) async {
    final (repo, links) = await _open(tester);
    links.fails = true;
    await tester.enterText(find.byType(TextField).first, 'Cola');
    final capacity = find.byWidgetPredicate((w) => w is TextField && w.decoration?.suffixText == 'l').first;
    await tester.ensureVisible(capacity);
    await tester.enterText(capacity, '1');
    await _tap(tester, find.text('Połącz'));
    await tester.tap(find.text('Żurek'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gotowe (1)'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(_amount('Żurek'));
    await tester.enterText(_amount('Żurek'), '200');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Dodaj'));
    await tester.pumpAndSettle();
    expect(find.byType(InventoryItemSheet), findsOneWidget);

    links.fails = false;
    await tester.tap(find.widgetWithText(FilledButton, 'Zapisz'));
    await tester.pumpAndSettle();
    expect([for (final s in repo.saved) s.$1], [null, 'nowy']);
    expect(links.saved.single.$1, 'nowy');
    expect(links.saved.single.$2, [(menuItemId: 'd3', amount: 200.0, unit: InventoryUnit.ml)]);
    expect(_result, 'nowy');
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('bez „Edycji menu” lista tylko do odczytu, bez menu składnik i tak się zapisze', (tester) async {
    var (repo, links) = await _open(tester, item: _item('maka', 'Mąka', 'kg'), permissions: {'inventory_edit'});
    expect(find.text('Połącz'), findsNothing);
    expect(find.byTooltip('Odłącz'), findsNothing);
    expect(find.text('250 g'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Zapisz'));
    await tester.pumpAndSettle();
    expect((repo.saved.length, links.saved.length), (1, 0));

    (repo, links) = await _open(tester, item: _item('maka', 'Mąka', 'kg'), menuFails: true);
    expect(find.textContaining('Nie udało się wczytać menu'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Zapisz'));
    await tester.pumpAndSettle();
    expect((repo.saved.length, links.saved.length), (1, 0));
  });

  test('zmiana jednostki składnika i powrót nie gubi jednostki porcji', () {
    final draft = IngredientLinksDraft.fromMenu(_menu, 'ser');
    addTearDown(draft.dispose);
    expect(draft.changed(InventoryUnit.kg), isFalse);
    expect(draft.links(InventoryUnit.l).single.unit, InventoryUnit.ml);
    expect(draft.changed(InventoryUnit.l), isTrue);
    expect(draft.links(InventoryUnit.kg).single, (menuItemId: 'd1', amount: 0.12, unit: InventoryUnit.kg));
    expect(draft.changed(InventoryUnit.kg), isFalse);
  });
}
