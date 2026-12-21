import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/features/management/export_csv.dart';
import 'package:table_panel/features/management/export_day.dart';
import 'package:table_panel/features/management/export_pdf.dart';
import 'package:table_panel/features/management/export_screen.dart';

final _day = DateTime(2026, 12, 14);

InventoryLine _line(String name, {required double counted, double? expected}) => InventoryLine(
  itemId: name,
  name: name,
  unit: InventoryUnit.kg,
  capacity: 1,
  quantity: counted,
  expected: expected,
  location: 'Chłodnia',
);

InventoryCount _count(String id, DateTime finished, [List<InventoryLine> lines = const []]) =>
    InventoryCount(id: id, startedAt: finished, finishedAt: finished, finishedBy: 'Kasia', lines: lines);

final _full = _count('c1', DateTime(2026, 12, 15, 0, 40), [
  _line('Mąka', counted: 48, expected: 50),
  _line('Ser', counted: 4, expected: 8),
  _line('Szynka', counted: 5.5, expected: 5),
  _line('Oliwa', counted: 3, expected: 3),
  _line('Nowy', counted: 3),
]);

const _summary = DaySummary(
  revenueGrosze: 400000,
  orders: 50,
  dineIn: 30,
  takeaway: 20,
  cashGrosze: 90000,
  cardGrosze: 170000,
  cardOnlineGrosze: 140000,
  otherGrosze: 5000,
  cancelled: 0,
  pettyOutGrosze: 1200,
  pettyInGrosze: 10000,
  petty: [],
  ordersNet: 50,
  discountsGrosze: 7300,
  kaucjaGrosze: 500,
  report: DayReport(
    fiscalGrosze: 400000,
    fiscalTaxGrosze: 30000,
    terminals: [TerminalReport('Terminal 1', 90000), TerminalReport('Terminal 2', 80000)],
    onlineGrosze: 143800,
    platforms: [TerminalReport('Glovo', 100000), TerminalReport('Wolt', 40000)],
    salesCorrectionGrosze: 2500,
    cashCountedGrosze: 68000,
    note: 'Awaria pieca',
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => initializeDateFormatting('pl_PL'));

  test('podsumowanie dnia w eksporcie: te same wzory co na ekranie', () {
    final rows = {for (final r in daySummaryTable(_summary).rows) r.first: r.last};
    expect(rows['Netto (fiskalny)'], '3700,00');
    expect(rows['Średni rachunek'], '74,00');
    expect(rows['Łączna kwota użytych rabatów'], '73,00');
    expect(rows['Terminale razem'], '1700,00');
    expect(rows['Platformy dostaw razem'], '1400,00');
    expect(rows['Różnica (płatności online minus platformy)'], '38,00');
    // 4000 − 1700 − 1438 − 50 = 812; 812 − korekta 25 − zasilenie 100 − kaucja 5 = 682; tyle samo w kasie.
    expect(rows['Płatności gotówką'], '812,00');
    expect(rows['Do koperty'], '682,00');
    expect(rows['Powinno być w kasie'], '682,00');
    expect(rows.containsKey('Na następny dzień'), isFalse);
    expect(rows['Różnica w kasie'], '-2,00');

    // Dzień bez raportu: kwot, których nie da się policzyć, nie ma.
    final empty = {for (final r in daySummaryTable(DaySummary.fromJson({'revenue': 0})).rows) r.first: r.last};
    expect(empty['Do koperty'], '—');
    expect(empty['Platformy dostaw razem'], '—');
  });

  test('braki i nadwyżki: bez zgodnych i bez składników bez porównania, największy brak pierwszy', () {
    expect([for (final l in inventoryMissing(_full)) l.name], ['Ser', 'Mąka']);
    expect([for (final l in inventorySurplus(_full)) l.name], ['Szynka']);
    expect(inventoryUncompared(_full), 1);
    final tables = dayExportTables(_summary, _full);
    expect([for (final t in tables) t.title], [
      'Podsumowanie dnia',
      'Inwentaryzacja: brakuje',
      'Inwentaryzacja: nadwyżki',
    ]);
    expect(tables[1].rows.first, ['Ser', 'Chłodnia', '8 kg', '4 kg', '−4 kg']);
    expect(tables[2].rows.single.last, '+0,5 kg');
    expect(dayExportTables(_summary, null), hasLength(1));
    final notes = dayExportNotes(_day, _summary, _full);
    expect(notes.join(' '), contains('Inwentaryzacja zakończona 15.12.2026, 00:40 (Kasia).'));
    expect(notes.join(' '), isNot(contains('z innego dnia')));
    expect(notes.last, 'Notatka: Awaria pieca');
    expect(dayExportCsv(tables), contains('Inwentaryzacja: brakuje\r\nSkładnik;Lokalizacja;'));
  });

  test('inwentaryzacja do dnia: po północy należy do poprzedniego dnia, bez niej ostatnia wcześniejsza', () {
    final before = _count('c0', DateTime(2026, 12, 12, 23, 10));
    final next = _count('c2', DateTime(2026, 12, 15, 22));
    expect(inventoryCountDay(_full), _day);
    expect(inventoryCountFor(_day, [next, _full, before])?.id, 'c1');
    expect(inventoryCountFor(DateTime(2026, 12, 13), [next, _full, before])?.id, 'c0');
    expect(inventoryCountFor(DateTime(2026, 12, 11), [next, _full, before]), isNull);
    expect(dayExportNotes(DateTime(2026, 12, 13), _summary, before).join(' '), contains('z innego dnia'));
  });

  test('PDF dnia z inwentaryzacją', () async {
    final bytes = await exportPdfDocument(
      title: 'Podsumowanie dnia + Inwentaryzacja',
      restaurant: 'REVE Restaurant',
      period: Fmt.capitalize(Fmt.dayLong(_day)),
      notes: dayExportNotes(_day, _summary, _full),
      tables: dayExportTables(_summary, _full),
    );
    expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
  });

  testWidgets('Eksport: karta dnia z podpowiedzianą inwentaryzacją i wyborem bez niej', (tester) async {
    await tester.runAsync(() async {
      final loader = FontLoader('packages/table_core/Geist');
      for (final weight in ['Regular', 'Medium', 'SemiBold']) {
        loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
      }
      await loader.load();
    });
    tester.view.physicalSize = const Size(1400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppColors.use(PanelPalette.dark);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentRestaurantProvider.overrideWithValue(
            const PanelRestaurant(id: 'r1', name: 'Lokal', city: 'Białystok', isPro: true, role: StaffRole.owner),
          ),
          openBusinessDayProvider.overrideWith(
            (ref, id) async => BusinessDay(day: _day, openDay: _day, startsAt: DateTime(2026, 12, 13, 23, 10)),
          ),
          exportMonthProvider.overrideWith((ref, q) async => MonthExport.fromJson(const {})),
          exportDayProvider.overrideWith((ref, q) async => (summary: _summary, counts: [_full])),
        ],
        child: MaterialApp(
          theme: PanelTheme.build(PanelPalette.dark),
          home: const Scaffold(body: ExportScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Podsumowanie dnia + Inwentaryzacja'), findsOneWidget);
    expect(find.text('Sprzedaż: rachunki'), findsOneWidget);
    expect(find.textContaining('brakuje 2, nadwyżki 1'), findsOneWidget);
    await tester.tap(find.text('Inwentaryzacja 15.12.2026, 00:40'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bez inwentaryzacji'));
    await tester.pumpAndSettle();
    expect(find.textContaining('· bez inwentaryzacji'), findsOneWidget);
    expect(find.textContaining('brakuje 2'), findsNothing);
  });
}
