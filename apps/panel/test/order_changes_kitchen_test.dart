import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/shared/prep_time.dart';

// 02.12.2026, prośby użytkownika: „Normalnie, Podwójnie, Potrójnie” zamiast „Bez” i „Więcej”, własny czas
// przygotowania bez „15 min”, komentarz dla pracowników niewidoczny na kuchni.

void main() {
  test('zmiany składników: podwójnie i potrójnie, dawne bez i więcej nadal czytelne', () {
    final changes = ItemChange.listFrom([
      const ItemChange('Ser', kind: ChangeKind.doubled, itemId: 'inv1').toJson(),
      {'name': 'Cebula', 'kind': 'normal'},
      {'name': 'Bekon', 'kind': 'triple'},
      {'name': 'Cebula', 'kind': 'without'},
      {'name': 'Sos', 'kind': 'extra'},
      {'name': 'Coś', 'kind': 'nieznane'},
    ]);
    expect(changes.map((c) => c.label), [
      'podwójnie: ser',
      'normalnie: cebula',
      'potrójnie: bekon',
      'bez: cebula',
      'więcej: sos',
    ]);
    expect(changes.map((c) => c.ticket), ['PODWÓJNIE ser', 'NORMALNIE cebula', 'POTRÓJNIE bekon', 'BEZ cebula', 'WIĘCEJ sos']);
    expect(changes.first.toJson(), {'name': 'Ser', 'kind': 'double', 'item_id': 'inv1'});
    expect(changes.map((c) => c.kind.adds), [true, true, true, false, true]);
    expect(ChangeKind.choices, [ChangeKind.doubled, ChangeKind.tripled]);
    // Inny, wpisany składnik może być też normalnie (02.12.2026).
    expect(ChangeKind.customChoices, [ChangeKind.normal, ChangeKind.doubled, ChangeKind.tripled]);
  });

  test('bilecik kuchni: komentarz dla pracowników tylko jako informacja, że jest', () {
    Map<String, dynamic> row(Map<String, dynamic> order) => {
      'id': 'i1',
      'order_id': 'o1',
      'name': 'Pizza',
      'quantity': 1,
      'unit_price_grosze': 3200,
      'status': 'sent',
      'created_at': '2026-12-02T18:00:00Z',
      'sent_at': '2026-12-02T18:01:00Z',
      'orders': order,
    };
    final both = KitchenTicket.fromRows([
      row({'kind': 'pickup', 'number': 3, 'delivery_note': 'Bez sztućców', 'staff_note': 'Stały klient, rabat'}),
    ]).single;
    expect(both.note, 'Bez sztućców');
    expect(both.hasStaffNote, isTrue);

    final staffOnly = KitchenTicket.fromRows([
      row({'kind': 'delivery', 'number': 4, 'staff_note': 'Zadzwonić przed'}),
    ]).single;
    expect(staffOnly.note, isNull);
    expect(staffOnly.hasStaffNote, isTrue);

    final none = KitchenTicket.fromRows([
      row({'kind': 'pickup', 'number': 5, 'staff_note': '  '}),
    ]).single;
    expect(none.hasStaffNote, isFalse);
  });

  group('czas przygotowania', () {
    Future<List<int>> open(WidgetTester tester, int minutes) async {
      AppColors.use(PanelPalette.dark);
      final picked = <int>[];
      var current = minutes;
      await tester.pumpWidget(
        MaterialApp(
          theme: PanelTheme.build(PanelPalette.dark),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Center(
                child: PrepTimePicker(
                  minutes: current,
                  onChanged: (m) => setState(() {
                    current = m;
                    picked.add(m);
                  }),
                ),
              ),
            ),
          ),
        ),
      );
      return picked;
    }

    testWidgets('bez 15 min, gotowe czasy i „Inny”', (tester) async {
      final picked = await open(tester, 30);
      expect(find.text('15 min'), findsNothing);
      for (final label in ['30 min', '45 min', '60 min', 'Inny']) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.tap(find.text('45 min'));
      await tester.pumpAndSettle();
      expect(picked, [45]);
    });

    testWidgets('własny czas: za mały odrzucony, 20 min ustawione i widoczne na przycisku', (tester) async {
      final picked = await open(tester, 30);
      await tester.tap(find.text('Inny'));
      await tester.pumpAndSettle();
      expect(find.text('Własny czas przygotowania'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '3');
      await tester.tap(find.text('Ustaw'));
      await tester.pumpAndSettle();
      expect(find.text('Wpisz od 5 do 240 minut.'), findsOneWidget);
      expect(picked, isEmpty);

      await tester.enterText(find.byType(TextField), '20');
      await tester.tap(find.text('Ustaw'));
      await tester.pumpAndSettle();
      expect(picked, [20]);
      expect(find.text('20 min'), findsOneWidget);
      expect(find.text('Inny'), findsNothing);

      // Stuknięcie w wybrany własny czas otwiera okno z poprzednią wartością.
      await tester.tap(find.text('20 min'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, '20'), findsOneWidget);
      await tester.tap(find.text('Anuluj'));
      await tester.pumpAndSettle();
      expect(picked, [20]);
    });
  });
}
