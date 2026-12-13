import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:table_core/table_core.dart';

import 'export_csv.dart';

/// Czcionki PDF: Geist z pakietu table_core (polskie znaki). Wczytane raz na uruchomienie panelu.
({pw.Font regular, pw.Font bold})? _fonts;

Future<({pw.Font regular, pw.Font bold})> _loadFonts() async {
  final cached = _fonts;
  if (cached != null) return cached;
  Future<pw.Font> font(String weight) async =>
      pw.Font.ttf(await rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
  final loaded = (regular: await font('Regular'), bold: await font('SemiBold'));
  _fonts = loaded;
  return loaded;
}

const _ink = PdfColor.fromInt(0xFF161616);
const _muted = PdfColor.fromInt(0xFF6B716D);
const _line = PdfColor.fromInt(0xFFE2E4E3);
const _headerFill = PdfColor.fromInt(0xFFF1F2F1);
const _accent = PdfColor.fromInt(0xFF007A5C);

/// Plik PDF z tabelą eksportu: nagłówek z nazwą lokalu i miesiącem, tabela z sumą na końcu i numery stron.
/// Szerokie tabele (sprzedaż z VAT) na stronie poziomej, mniejszą czcionką.
Future<Uint8List> exportPdf(ExportTable table, {required String restaurant, required String period}) =>
    exportPdfDocument(title: table.title, restaurant: restaurant, period: period, tables: [table]);

/// Dokument PDF z kilkoma tabelami (np. spis inwentaryzacji, dostawy i usunięcia). Przy kilku tabelach każda
/// ma swój tytuł; [notes] to akapity pod nagłówkiem dokumentu.
Future<Uint8List> exportPdfDocument({
  required String title,
  required String restaurant,
  required String period,
  required List<ExportTable> tables,
  List<String> notes = const [],
}) async {
  final fonts = await _loadFonts();
  final columns = tables.fold(0, (m, t) => t.header.length > m ? t.header.length : m);
  final wide = columns > 8;
  final size = columns > 14 ? 6.2 : (wide ? 7.0 : 8.5);
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final created = '${now.day}.${two(now.month)}.${now.year}, ${two(now.hour)}:${two(now.minute)}';

  final doc = pw.Document(
    title: '$title – $restaurant – $period',
    author: 'Table',
    creator: 'Panel Table',
    theme: pw.ThemeData.withFont(base: fonts.regular, bold: fonts.bold),
  );

  pw.Widget cell(ExportTable table, String text, int column, {bool bold = false, bool header = false}) {
    final right = table.numeric.contains(column);
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3.5),
      child: pw.Text(
        text,
        textAlign: right ? pw.TextAlign.right : pw.TextAlign.left,
        style: pw.TextStyle(
          fontSize: header ? size - 0.4 : size,
          font: bold || header ? fonts.bold : fonts.regular,
          color: header ? _muted : _ink,
        ),
      ),
    );
  }

  pw.Widget tableWidget(ExportTable table) {
    if (table.rows.isEmpty) {
      return pw.Text(
        tables.length == 1 ? 'Brak danych w tym miesiącu.' : 'Brak.',
        style: const pw.TextStyle(fontSize: 10, color: _muted),
      );
    }
    return pw.Table(
      border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: _line, width: 0.5)),
      columnWidths: {
        for (var i = 0; i < table.header.length; i++)
          i: table.numeric.contains(i) ? const pw.FlexColumnWidth(1) : const pw.FlexColumnWidth(1.4),
      },
      children: [
        // Nagłówek tabeli powtarza się na każdej stronie.
        pw.TableRow(
          repeat: true,
          decoration: const pw.BoxDecoration(color: _headerFill),
          children: [for (final (i, h) in table.header.indexed) cell(table, h, i, header: true)],
        ),
        for (final row in table.rows) pw.TableRow(children: [for (final (i, v) in row.indexed) cell(table, v, i)]),
        if (table.footer case final footer?)
          pw.TableRow(
            decoration: const pw.BoxDecoration(
              color: _headerFill,
              border: pw.Border(top: pw.BorderSide(color: _ink, width: 0.8)),
            ),
            children: [for (final (i, v) in footer.indexed) cell(table, v, i, bold: true)],
          ),
      ],
    );
  }

  doc.addPage(
    pw.MultiPage(
      pageFormat: wide ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(28, 28, 28, 32),
      header: (context) => context.pageNumber == 1
          ? pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 14),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(title, style: pw.TextStyle(font: fonts.bold, fontSize: 16, color: _ink)),
                        pw.SizedBox(height: 3),
                        pw.Text('$restaurant · $period', style: const pw.TextStyle(fontSize: 9.5, color: _muted)),
                      ],
                    ),
                  ),
                  pw.Text('Table', style: pw.TextStyle(font: fonts.bold, fontSize: 12, color: _accent)),
                ],
              ),
            )
          : pw.SizedBox(),
      footer: (context) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 8),
        child: pw.Row(
          children: [
            pw.Text('Utworzono $created', style: const pw.TextStyle(fontSize: 7.5, color: _muted)),
            pw.Spacer(),
            pw.Text(
              'Strona ${context.pageNumber} z ${context.pagesCount}',
              style: const pw.TextStyle(fontSize: 7.5, color: _muted),
            ),
          ],
        ),
      ),
      build: (context) => [
        for (final note in notes)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 6),
            child: pw.Text(note, style: const pw.TextStyle(fontSize: 9, color: _muted)),
          ),
        if (notes.isNotEmpty) pw.SizedBox(height: 6),
        for (final (i, table) in tables.indexed) ...[
          // Tytuł nie zostaje sam na dole strony: razem z nim mieści się nagłówek i początek tabeli.
          if (i > 0) pw.NewPage(freeSpace: 90),
          if (tables.length > 1)
            pw.Padding(
              padding: pw.EdgeInsets.only(top: i == 0 ? 0 : 16, bottom: 6),
              child: pw.Text(table.title, style: pw.TextStyle(font: fonts.bold, fontSize: 11.5, color: _ink)),
            ),
          tableWidget(table),
        ],
      ],
    ),
  );
  return doc.save();
}

/// Miesiąc po polsku do nagłówka PDF, np. „październik 2026”.
String exportPeriod(DateTime month) => Fmt.monthYear(month);
