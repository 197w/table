import 'package:table_core/table_core.dart';

import '../../data/models.dart';
import 'export_csv.dart';

/// Jeden dzień do eksportu „Podsumowanie dnia + Inwentaryzacja” (14.12.2026, prośba użytkownika): podsumowanie dnia
/// i zakończone inwentaryzacje z okolic tego dnia (`panel_export_day`).
typedef DayExport = ({DaySummary summary, List<InventoryCount> counts});

/// Spis zakończony do tej godziny rano należy jeszcze do poprzedniego dnia (liczenie po zamknięciu lokalu).
const _countNightHours = 6;

/// Dzień, do którego należy spis: dzień jego zakończenia, a w nocy do 6:00 poprzedni.
DateTime inventoryCountDay(InventoryCount c) {
  final t = (c.finishedAt ?? c.startedAt).subtract(const Duration(hours: _countNightHours));
  return DateTime(t.year, t.month, t.day);
}

/// Inwentaryzacja podpowiadana do dnia: ostatnia z tego dnia, a bez niej ostatnia wcześniejsza. Null: nie ma żadnej.
InventoryCount? inventoryCountFor(DateTime day, List<InventoryCount> counts) {
  InventoryCount? best;
  for (final c in counts) {
    if (c.finishedAt == null || inventoryCountDay(c).isAfter(day)) continue;
    if (best == null || c.finishedAt!.isAfter(best.finishedAt!)) best = c;
  }
  return best;
}

/// „14.12.2026, 23:40”.
String inventoryCountWhen(InventoryCount c) {
  final t = c.finishedAt ?? c.startedAt;
  return '${t.day}.${t.month.toString().padLeft(2, '0')}.${t.year}, ${Fmt.time(t)}';
}

/// Różnica, która nie jest samym zaokrągleniem.
bool _counts(InventoryLine l) => (l.difference ?? 0).abs() >= 0.0005;

/// Brakujące składniki (policzono mniej, niż powinno być), od największego braku w procentach stanu.
List<InventoryLine> inventoryMissing(InventoryCount c) => _sorted(c, (d) => d < 0);

/// Nadwyżki (policzono więcej, niż powinno być).
List<InventoryLine> inventorySurplus(InventoryCount c) => _sorted(c, (d) => d > 0);

/// Składniki bez poprzedniego spisu: nie ma z czym ich porównać.
int inventoryUncompared(InventoryCount c) => c.lines.where((l) => l.difference == null).length;

List<InventoryLine> _sorted(InventoryCount c, bool Function(double) pick) {
  double share(InventoryLine l) {
    final base = l.expected!.abs() < 0.0005 ? l.total.abs() : l.expected!.abs();
    return base == 0 ? 0 : l.difference!.abs() / base;
  }

  return [
    for (final l in c.lines)
      if (_counts(l) && pick(l.difference!)) l,
  ]..sort((a, b) {
    final byShare = share(b).compareTo(share(a));
    return byShare != 0 ? byShare : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
}

/// Podsumowanie dnia z tymi samymi nazwami i wzorami co na ekranie.
ExportTable daySummaryTable(DaySummary s) {
  final r = s.report;
  final fiscal = r?.fiscalGrosze;
  final tax = r?.fiscalTaxGrosze;
  final entered = r == null || r.terminals.isEmpty ? null : r.terminalsGrosze;
  final envelope = envelopeCash(
    s,
    fiscalGrosze: fiscal,
    terminalsGrosze: entered,
    onlineGrosze: r?.onlineGrosze,
    correctionGrosze: r?.salesCorrectionGrosze,
  );
  final net = fiscalNet(fiscal, tax);
  final avg = averageBill(s, fiscalNetGrosze: net);
  final online = r?.onlineGrosze ?? s.cardOnlineGrosze;
  final platforms = r == null || r.platforms.isEmpty ? null : r.platformsGrosze;
  final shouldBe = cashShouldBe(s, envelope);
  final counted = r?.cashCountedGrosze;
  String money(int? v) => v == null ? '—' : csvMoney(v);
  return ExportTable(
    title: 'Podsumowanie dnia',
    header: const ['Pozycja', 'Kwota (zł)'],
    numeric: const {1},
    rows: [
      ['Obrót w panelu', money(s.revenueGrosze)],
      ['Zamówienia', '${s.orders}'],
      ['Średni rachunek', money(avg?.grosze)],
      ['Łączna kwota użytych rabatów', money(s.discountsGrosze)],
      ['Raport dobowy (brutto)', money(fiscal)],
      ['Netto z raportu (podatek fiskalny)', money(tax)],
      ['Netto (fiskalny)', money(net)],
      for (final t in r?.terminals ?? const <TerminalReport>[]) ['Terminal: ${t.name}', money(t.grosze)],
      [entered == null ? 'Terminale (karty z panelu)' : 'Terminale razem', money(entered ?? s.expectedCardGrosze)],
      [r?.onlineGrosze == null ? 'Płatności online (z panelu)' : 'Płatności online', money(online)],
      for (final p in r?.platforms ?? const <TerminalReport>[]) ['Platforma: ${p.name}', money(p.grosze)],
      ['Platformy dostaw razem', money(platforms)],
      ['Różnica (płatności online minus platformy)', money(platforms == null ? null : online - platforms)],
      ['Przelewy i inne', money(s.otherGrosze)],
      ['Płatności gotówką', money(envelope?.cash)],
      ['Korekta sprzedaży', money(r?.salesCorrectionGrosze ?? 0)],
      ['Zasilenie petty cash', money(s.pettyInGrosze)],
      ['Wydatki z petty cash', money(s.pettyOutGrosze)],
      ['Kaucja', money(s.kaucjaGrosze)],
      ['Do koperty', money(envelope?.total)],
      ['Na następny dzień', money(s.cashFloatGrosze)],
      ['Powinno być w kasie', money(shouldBe)],
      ['Policzona gotówka', money(counted)],
      ['Różnica w kasie', money(counted == null || shouldBe == null ? null : counted - shouldBe)],
    ],
  );
}

String _qty(double v, InventoryUnit unit) => '${inventoryNumber(v)} ${unit.label}';

ExportTable _linesTable(String title, List<InventoryLine> lines) => ExportTable(
  title: title,
  header: const ['Składnik', 'Lokalizacja', 'Powinno być', 'Policzono', 'Różnica'],
  numeric: const {2, 3, 4},
  rows: [
    for (final l in lines)
      [
        l.name,
        l.location ?? '',
        _qty(l.expected!, l.unit),
        _qty(l.total, l.unit),
        '${l.difference! > 0 ? '+' : '−'}${_qty(l.difference!.abs(), l.unit)}',
      ],
  ],
);

/// Tabele dokumentu: podsumowanie dnia, a z [count] też braki i nadwyżki z tej inwentaryzacji.
List<ExportTable> dayExportTables(DaySummary summary, InventoryCount? count) => [
  daySummaryTable(summary),
  if (count != null) ...[
    _linesTable('Inwentaryzacja: brakuje', inventoryMissing(count)),
    _linesTable('Inwentaryzacja: nadwyżki', inventorySurplus(count)),
  ],
];

/// Zdania pod nagłówkiem dokumentu: czy dzień jest zakończony, z której inwentaryzacji są różnice i notatka z dnia.
List<String> dayExportNotes(DateTime day, DaySummary summary, InventoryCount? count) {
  final r = summary.report;
  final closedAt = r?.closedAt;
  final uncompared = count == null ? 0 : inventoryUncompared(count);
  return [
    closedAt == null
        ? 'Dzień nie jest jeszcze zakończony, kwoty mogą się zmienić.'
        : 'Dzień zakończony ${Fmt.dayShort(closedAt)}, ${Fmt.time(closedAt)}${r?.closedBy == null ? '' : ' (${r!.closedBy})'}.',
    if (count == null)
      'Bez inwentaryzacji.'
    else
      'Inwentaryzacja zakończona ${inventoryCountWhen(count)}${count.finishedBy == null ? '' : ' (${count.finishedBy})'}'
          '${inventoryCountDay(count) == day ? '' : ', z innego dnia'}.',
    if (uncompared > 0) 'Składniki policzone pierwszy raz, bez porównania: $uncompared.',
    if ((r?.note ?? '').trim().isNotEmpty) 'Notatka: ${r!.note!.trim()}',
  ];
}

/// CSV z kilkoma tabelami pod sobą, każda z tytułem.
String dayExportCsv(List<ExportTable> tables) => csv([
  for (final (i, t) in tables.indexed) ...[
    if (i > 0) <String>[],
    [t.title],
    t.header,
    if (t.rows.isEmpty) ['Brak'],
    ...t.rows,
  ],
]);
