import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/features/staff/staff_screen.dart';
import 'package:table_panel/shared/panel_widgets.dart';
import 'package:table_panel/shared/side_panel.dart';

// Stanowiska (03.12.2026, prośby użytkownika): szczegóły w oknie przy prawej krawędzi jak w reszcie panelu,
// systemowych nie da się usunąć ani przemianować, ale można im dodać uprawnienia (z systemu zablokowane).
// Zakładki w panelu na całą szerokość, przy trzech wybrana szersza.

const _restaurant = PanelRestaurant(id: 'r1', name: 'Lokal', city: 'Białystok', isPro: true, role: StaffRole.owner);

Future<void> _fonts(WidgetTester tester) async {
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
}

/// Pole wyboru w wierszu uprawnienia o nazwie [label].
PanelCheck _check(WidgetTester tester, String label) => tester.widget<PanelCheck>(
  find.descendant(
    of: find.ancestor(of: find.text(label), matching: find.byType(InkWell)).first,
    matching: find.byType(PanelCheck),
  ),
);

void main() {
  testWidgets('Stanowiska: okno z prawej, systemowe bez Usuń, z uprawnieniami do dodania', (tester) async {
    await _fonts(tester);
    final positions = [
      StaffPosition.fromJson({
        'id': 'kelner',
        'system_key': 'waiter',
        'name': 'Kelner',
        'permissions': ['floor', 'orders'],
      }).withExtras(const [StaffPermission.stats]),
      StaffPosition.fromJson({'id': 'all', 'system_key': 'all', 'name': 'ALL', 'permissions': <String>[]}),
      StaffPosition.fromJson({
        'id': 'barman',
        'restaurant_id': 'r1',
        'name': 'Barman',
        'permissions': ['orders'],
      }),
    ];
    final members = [
      StaffMember.fromJson({'id': 'm1', 'name': 'Anna Nowak', 'position_id': 'kelner', 'position': 'Kelner'}),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentRestaurantProvider.overrideWithValue(_restaurant),
          memberPermissionsProvider.overrideWithValue(const {'staff', 'positions'}),
          staffProvider.overrideWith((ref, id) async => members),
          positionsProvider.overrideWith((ref, id) async => positions),
          shiftsProvider.overrideWith((ref, q) async => const <StaffShift>[]),
        ],
        child: MaterialApp(
          theme: PanelTheme.build(PanelPalette.dark),
          home: const Scaffold(body: StaffScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Dwie zakładki na całą szerokość panelu.
    final pill = tester.getRect(find.byWidgetPredicate((w) => w is SegmentedTabs).first);
    expect(pill.width, greaterThan(sidePanelWidth - 60));

    await tester.tap(find.text('Stanowiska'));
    await tester.pumpAndSettle();
    expect(find.text('Kelner'), findsOneWidget);
    expect(find.text('Barman'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Szczegóły'), findsNWidgets(3));

    // Systemowe: okno z prawej, bez nazwy do zmiany i bez „Usuń”; uprawnienia z systemu zablokowane,
    // dodane przez lokal i pozostałe do zmiany.
    await tester.tap(find.text('Kelner'));
    await tester.pumpAndSettle();
    final frame = tester.getRect(find.byType(SideSheetFrame));
    expect(frame.right, 1600);
    expect(frame.width, positionSheetWidth);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.descendant(of: find.byType(SideSheetFrame), matching: find.text('Nazwa')), findsNothing);
    expect(find.widgetWithText(TextButton, 'Usuń'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Zapisz'), findsOneWidget);
    expect(find.text('Dodane przez system · dodane uprawnienia: 1'), findsOneWidget);
    expect(_check(tester, 'Plan sali').onChanged, isNull);
    expect(_check(tester, 'Plan sali').value, isTrue);
    expect(_check(tester, 'Rezerwacje').onChanged, isNotNull);
    expect(_check(tester, 'Rezerwacje').value, isFalse);
    final sheetList = find.descendant(of: find.byType(SideSheetFrame), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text('Statystyki'), 200, scrollable: sheetList);
    expect(_check(tester, 'Statystyki').onChanged, isNotNull);
    expect(_check(tester, 'Statystyki').value, isTrue);
    // Na dole okna: kto ma to stanowisko.
    final inSheet = find.descendant(of: find.byType(SideSheetFrame), matching: find.text('Anna Nowak'));
    await tester.scrollUntilVisible(inSheet, 200, scrollable: sheetList);
    expect(inSheet, findsOneWidget);
    await tester.scrollUntilVisible(find.text('Uprawnienia'), -400, scrollable: sheetList);

    // Ten sam wiersz drugi raz zamyka okno.
    await tester.tap(find.text('Kelner').first);
    await tester.pumpAndSettle();
    expect(find.byType(SideSheetFrame), findsNothing);

    // ALL: wszystko zablokowane, bez przycisków na dole.
    await tester.tap(find.text('ALL'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Zapisz'), findsNothing);
    expect(_check(tester, 'Rezerwacje').onChanged, isNull);

    // Własne: nazwa, „Usuń” i „Zapisz”.
    // Otwarte okno zasłania prawą część tabeli, więc klik w nazwę (inne stanowisko od razu zastępuje okno).
    await tester.tap(find.text('Barman'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(SideSheetFrame), matching: find.text('Nazwa')), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Usuń'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Zapisz'), findsOneWidget);
  });

  testWidgets('Trzy zakładki na całą szerokość: wybrana szersza, ikony dzielą resztę', (tester) async {
    await _fonts(tester);
    var selected = 1;
    await tester.pumpWidget(
      MaterialApp(
        theme: PanelTheme.build(PanelPalette.dark),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 256,
              child: StatefulBuilder(
                builder: (context, setState) => PanelTabs<int>(
                  options: const [
                    (1, 'Kursy', AppIcons.list),
                    (2, 'Dostawcy', AppIcons.users),
                    (3, 'Historia', AppIcons.clock),
                  ],
                  selected: selected,
                  onChanged: (v) => setState(() => selected = v),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final pill = tester.getRect(find.byType(SegmentedTabs<int>));
    expect(pill.width, 256);
    final kursy = tester.getRect(find.text('Kursy'));
    final dostawcy = tester.getRect(find.byTooltip('Dostawcy'));
    final historia = tester.getRect(find.byTooltip('Historia'));
    // Wybrana zajmuje około połowy, dwie ikony po ćwierć.
    expect(dostawcy.width, moreOrLessEquals(historia.width, epsilon: 0.5));
    expect(dostawcy.width, moreOrLessEquals((256 - 6) / 4, epsilon: 1));
    expect(kursy.left, lessThan(dostawcy.left));

    await tester.tap(find.byTooltip('Historia'));
    await tester.pumpAndSettle();
    expect(find.text('Historia'), findsOneWidget);
    expect(tester.getRect(find.byTooltip('Dostawcy')).width, moreOrLessEquals((256 - 6) / 4, epsilon: 1));
    expect(tester.getRect(find.byTooltip('Kursy')).width, moreOrLessEquals((256 - 6) / 4, epsilon: 1));
  });
}
