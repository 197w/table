import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/app/sections.dart';
import 'package:table_panel/app/app.dart';
import 'package:table_panel/data/invoices.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/features/invoices/invoice_text.dart';
import 'package:table_panel/features/invoices/invoices_screen.dart';
import 'package:table_panel/shared/panel_widgets.dart';

String _d(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

Invoice _invoice(
  String id,
  String supplier,
  String number, {
  required DateTime issued,
  DateTime? due,
  DateTime? paid,
  int gross = 100000,
  Map<String, dynamic> more = const {},
}) => Invoice.fromJson({
  'id': id,
  'source': 'manual',
  'supplier': supplier,
  'number': number,
  'issued_on': _d(issued),
  'due_on': due == null ? null : _d(due),
  'paid_on': paid == null ? null : _d(paid),
  'gross_grosze': gross,
  'currency': 'PLN',
  ...more,
});

/// Repozytorium w pamięci: zapamiętuje wywołania zamiast łączyć się z bazą.
class _FakeInvoices implements InvoiceRepository {
  _FakeInvoices(this.book);

  InvoiceBook book;
  final calls = <String>[];
  InvoiceDraft? saved;
  String? savedId;
  Object? connectError;

  @override
  Future<InvoiceBook> invoices(String restaurantId, {String? memberId}) async => book;

  @override
  Future<Invoice> invoice(String id, {String? memberId}) async => book.invoices.firstWhere((i) => i.id == id);

  @override
  Future<void> save(String restaurantId, InvoiceDraft draft, {String? id, String? memberId}) async {
    saved = draft;
    savedId = id;
  }

  @override
  Future<void> setPaid(String id, DateTime? paidOn, {String? memberId}) async =>
      calls.add('zapłata $id ${paidOn == null ? 'cofnięta' : _d(paidOn)}');

  @override
  Future<void> remove(String id, {String? memberId}) async => calls.add('usuń $id');

  @override
  Future<void> restore(String id, {String? memberId}) async => calls.add('przywróć $id');

  @override
  Future<KsefSync> connect(String restaurantId, {required String nip, required String token, String? memberId}) async {
    calls.add('połącz $nip');
    if (connectError case final e?) throw e;
    return (added: 3, wait: null);
  }

  @override
  Future<KsefSync> sync(String restaurantId, {String? memberId}) async {
    calls.add('pobierz');
    return (added: 2, wait: null);
  }

  @override
  Future<void> disconnect(String restaurantId) async => calls.add('rozłącz');
}

class _NoMember extends PanelMemberNotifier {
  @override
  ActingMember? build() => null;
}

/// Tekst z pominięciem rodzaju spacji (kwoty mają twarde).
Finder _text(String part) => find.byWidgetPredicate(
  (w) => w is Text && (w.data ?? '').replaceAll(RegExp(r'\s'), ' ').contains(part),
);

Finder _field(String label) => find.descendant(
  of: find.ancestor(of: find.text(label), matching: find.byType(Column)).first,
  matching: find.byType(TextField),
);

Future<_FakeInvoices> _open(
  WidgetTester tester,
  List<Invoice> invoices, {
  KsefStatus ksef = const KsefStatus(canManage: true),
  Size size = const Size(1500, 1000),
}) async {
  await tester.runAsync(() async {
    await initializeDateFormatting('pl_PL');
    final loader = FontLoader('packages/table_core/Geist');
    for (final weight in ['Regular', 'Medium', 'SemiBold']) {
      loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
    }
    await loader.load();
  });
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppColors.use(PanelPalette.dark);
  final repo = _FakeInvoices((invoices: invoices, ksef: ksef));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currentRestaurantProvider.overrideWithValue(
          const PanelRestaurant(id: 'r1', name: 'Mostek', city: 'Białystok', isPro: true, role: StaffRole.owner),
        ),
        panelMemberProvider.overrideWith(_NoMember.new),
        invoiceRepositoryProvider.overrideWithValue(repo),
        inventoryDocsProvider.overrideWith((ref, id) async => const <InventoryDoc>[]),
        ownerDetailsProvider.overrideWith((ref, id) async => const OwnerDetails(nip: '5423456788')),
      ],
      child: MaterialApp(
        theme: PanelTheme.build(PanelPalette.dark),
        builder: (context, child) => ToastHost(child: child!),
        home: const Scaffold(body: InvoicesScreen()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  final today = DateTime(2026, 11, 20);

  test('zakładka Faktury stoi w Zamówieniach zaraz pod Odbiorem', () {
    final tabs = [for (final t in PanelSection.orders.tabs) t.label];
    expect(tabs.indexOf('Faktury'), tabs.indexOf('Odbiór') + 1);
    expect(PanelSection.forRoute(PanelRoutes.invoices), PanelSection.orders);
  });

  test('stan i napis przy terminie', () {
    final late = _invoice('a', 'Makro', 'FV/1', issued: DateTime(2026, 11, 1), due: DateTime(2026, 11, 17));
    expect(late.state(today), InvoiceState.overdue);
    expect(invoiceDueText(late, today), 'po terminie 3 dni');
    final soon = _invoice('b', 'Makro', 'FV/2', issued: DateTime(2026, 11, 15), due: DateTime(2026, 11, 25));
    expect(soon.state(today), InvoiceState.due);
    expect(invoiceDueText(soon, today), 'za 5 dni');
    expect(invoiceDueText(_invoice('c', 'M', 'FV/3', issued: today, due: today), today), 'termin dziś');
    expect(invoiceDueText(_invoice('d', 'M', 'FV/4', issued: today), today), 'bez terminu');
    final waiting = _invoice('e', 'M', 'FV/5', issued: today, more: {'source': 'ksef', 'details_pending': true});
    expect(invoiceDueText(waiting, today), 'termin dojdzie z KSeF');
    // Opłacona nie jest po terminie, a korekta na minus to zwrot od dostawcy.
    final paid = _invoice('f', 'M', 'FV/6', issued: today, due: DateTime(2026, 11, 10), paid: DateTime(2026, 11, 9));
    expect(paid.state(today), InvoiceState.paid);
    expect(_invoice('g', 'M', 'KOR/1', issued: today, gross: -5000).state(today), InvoiceState.refund);
  });

  test('kafle: bez ukrytych i walut, korekta zmniejsza kwotę do zapłaty', () {
    final all = [
      _invoice('a', 'A', '1', issued: DateTime(2026, 11, 2), due: DateTime(2026, 11, 17), gross: 250000),
      _invoice('b', 'B', '2', issued: DateTime(2026, 11, 3), due: DateTime(2026, 11, 27), gross: 80050, more: {
        'net_grosze': 74120,
        'vat_grosze': 5930,
      }),
      _invoice('c', 'C', '3', issued: DateTime(2026, 10, 3), due: DateTime(2026, 12, 27), gross: 1000),
      _invoice('d', 'D', '4', issued: DateTime(2026, 11, 3), gross: -10000),
      _invoice('e', 'E', '5', issued: DateTime(2026, 11, 3), gross: 99900, more: {'hidden': true}),
      _invoice('f', 'F', '6', issued: DateTime(2026, 11, 3), gross: 5000, more: {'currency': 'EUR'}),
      _invoice('g', 'G', '7', issued: DateTime(2026, 11, 3), paid: DateTime(2026, 11, 4), gross: 40000),
    ];
    final t = invoiceTotals(all, today);
    expect(t.due, (grosze: 321050, count: 4));
    expect(t.overdue, (grosze: 250000, count: 1));
    expect(t.week, (grosze: 80050, count: 1));
    expect(t.month, (grosze: 360050, count: 4));
    // Faktury z samym brutto: sumy netto nie ma, zamiast udawać, że brutto to netto.
    expect(t.monthNet, isNull);
    expect(invoiceTotals([all[1]], today).monthNet, 74120);
    expect(t.foreign, 1);
  });

  test('filtry i wyszukiwanie po NIP-ie, numerze i nazwie', () {
    final all = [
      _invoice('a', 'Makro', 'FV/1', issued: DateTime(2026, 11, 2), due: DateTime(2026, 12, 20), more: {
        'seller_nip': '5260001246',
        'source': 'ksef',
      }),
      _invoice('b', 'Piekarnia', 'FV/2', issued: DateTime(2026, 10, 3), due: DateTime(2026, 11, 27)),
      _invoice('c', 'Rzeźnik', 'FV/3', issued: DateTime(2026, 8, 3), paid: DateTime(2026, 8, 5)),
      _invoice('d', 'Makro', 'FV/4', issued: DateTime(2026, 8, 3), more: {'hidden': true}),
    ];
    List<String> ids(List<Invoice> l) => [for (final i in l) i.id];
    expect(ids(filterInvoices(all, today: today)), ['a', 'b', 'c']);
    expect(ids(filterInvoices(all, today: today, hidden: true)), ['d']);
    expect(ids(filterInvoices(all, today: today, query: '526-000-12-46')), ['a']);
    expect(ids(filterInvoices(all, today: today, query: 'fv/2')), ['b']);
    expect(ids(filterInvoices(all, today: today, sources: {InvoiceSource.ksef})), ['a']);
    expect(ids(filterInvoices(all, today: today, months: {InvoiceMonth.previous})), ['b']);
    // Do zapłaty: najbliższy termin pierwszy.
    expect(ids(filterInvoices(all, today: today, states: {InvoiceState.due})), ['b', 'a']);
  });

  test('kwoty: VAT od sumy stawki, wpisywanie i liczby na pozycjach', () {
    const items = [
      InvoiceItem(name: 'Mąka', netGrosze: 1033, vat: '5%'),
      InvoiceItem(name: 'Cukier', netGrosze: 1033, vat: '5%'),
      InvoiceItem(name: 'Folia', netGrosze: 10000, vat: '23%'),
      InvoiceItem(name: 'Szkolenie', netGrosze: 5000, vat: 'zw'),
    ];
    // 5% od 20,66 zł to 1,03 zł, a liczone osobno na pozycjach dałoby 1,04 zł.
    expect(itemsTotals(items), (net: 17066, vat: 103 + 2300, gross: 17066 + 2403));
    expect(invoiceGrosze('1 250,50'), 125050);
    expect(invoiceGrosze('abc'), isNull);
    expect(invoiceAmountText(125050), '1250,50');
    expect(invoiceAmountText(-5), '-0,05');
    expect(quantityText(2), '2');
    expect(quantityText(2.5), '2,5');
    expect(quantityText(10), '10');
    expect(nipValid('5260001246'), isTrue);
    expect(nipValid('5260001247'), isFalse);
    expect(digitsOf('PL 526-000-12-46'), '5260001246');
    expect(invoicesText(1), '1 faktura');
    expect(invoicesText(3), '3 faktury');
    expect(invoicesText(12), '12 faktur');
    expect(invoicesText(22), '22 faktury');
  });

  testWidgets('lista: filtr, „Opłać” i szczegóły', (tester) async {
    final now = dateOnly(DateTime.now());
    final repo = await _open(tester, [
      _invoice(
        'a',
        'Makro Cash&Carry',
        'FV/11/45',
        issued: now.subtract(const Duration(days: 20)),
        due: now.subtract(const Duration(days: 3)),
        gross: 250000,
      ),
      _invoice(
        'b',
        'Hurtownia Owoców',
        'FV/12',
        issued: now.subtract(const Duration(days: 2)),
        due: now.add(const Duration(days: 12)),
        gross: 80050,
      ),
      _invoice(
        'c',
        'Piekarnia Zdrój',
        'FV/9',
        issued: now.subtract(const Duration(days: 30)),
        due: now.subtract(const Duration(days: 16)),
        paid: now.subtract(const Duration(days: 17)),
        gross: 40000,
      ),
    ]);
    // Kafel „Do zapłaty”: 2500,00 + 800,50 zł.
    expect(find.descendant(of: find.widgetWithText(StatTile, 'Do zapłaty'), matching: _text('3 300,50')), findsOneWidget);
    expect(find.textContaining('po terminie 3 dni'), findsOneWidget);

    await tester.tap(find.text('Opłacone (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Piekarnia Zdrój'), findsOneWidget);
    expect(find.text('Makro Cash&Carry'), findsNothing);
    await tester.tap(find.text('Opłacone (1)'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Opłać').first);
    await tester.pumpAndSettle();
    expect(repo.calls, ['zapłata a ${_d(now)}']);

    await tester.tap(find.text('Piekarnia Zdrój'));
    await tester.pumpAndSettle();
    expect(find.text('Faktura FV/9'), findsOneWidget);
    expect(find.text('Zapisz'), findsOneWidget);
    expect(find.text('Usuń'), findsOneWidget);
  });

  testWidgets('nowa faktura: braki, podpowiedź dostawcy, pozycje liczą kwoty, zapis', (tester) async {
    final now = dateOnly(DateTime.now());
    final repo = await _open(tester, [
      _invoice(
        'a',
        'Makro',
        'FV/1',
        issued: now.subtract(const Duration(days: 20)),
        due: now.subtract(const Duration(days: 6)),
        more: {'seller_nip': '5260001246', 'bank_account': '61109010140000071219812874'},
      ),
    ]);
    await tester.tap(find.text('Nowa faktura'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Dodaj fakturę'));
    for (var n = 0; n < 5; n++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Wpisz dostawcę.'), findsWidgets);
    expect(find.text('Wpisz kwotę brutto.'), findsOneWidget);
    expect(repo.saved, isNull);
    await tester.pumpAndSettle();

    // Znany dostawca: NIP, rachunek i termin (14 dni) jak na jego ostatniej fakturze.
    await tester.tap(find.widgetWithText(ActionChip, 'Makro'));
    await tester.pumpAndSettle();
    expect(find.text('5260001246'), findsOneWidget);
    await tester.enterText(_field('Numer faktury'), 'FV/77');

    await tester.tap(find.text('Dodaj pozycję'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Nazwa towaru'), 'Ser');
    await tester.enterText(_field('Cena netto'), '25,50');
    await tester.enterText(_field('Ilość'), '4');
    await tester.pumpAndSettle();
    // 4 × 25,50 = 102,00 zł netto, 8% VAT = 8,16 zł.
    expect(find.text('102,00'), findsOneWidget);
    expect(find.text('8,16'), findsOneWidget);
    expect(find.text('110,16'), findsOneWidget);

    await tester.tap(find.text('Dodaj fakturę'));
    await tester.pumpAndSettle();
    final d = repo.saved!;
    expect(repo.savedId, isNull);
    final json = d.toJson();
    expect(json['supplier'], 'Makro');
    expect(json['seller_nip'], '5260001246');
    expect(json['number'], 'FV/77');
    expect(json['due_on'], _d(DateTime(now.year, now.month, now.day + 14)));
    expect(json['net_grosze'], 10200);
    expect(json['vat_grosze'], 816);
    expect(json['gross_grosze'], 11016);
    expect(json['payment_method'], 'transfer');
    expect(json['bank_account'], '61109010140000071219812874');
    expect(json['items'], [
      {'name': 'Ser', 'unit': 'szt.', 'quantity': 4.0, 'price': 25.5, 'net_grosze': 10200, 'vat': '8%'},
    ]);
    // Okno zamyka się po zapisie.
    expect(find.text('Dodaj fakturę'), findsNothing);
  });

  testWidgets('kwoty bez pozycji: stawka liczy resztę, a brutto poprawia VAT', (tester) async {
    final repo = await _open(tester, const []);
    await tester.tap(find.text('Wpisz fakturę'));
    await tester.pumpAndSettle();
    await tester.enterText(_field('Dostawca'), 'Rzeźnik');
    await tester.enterText(_field('Numer faktury'), '1/2026');
    await tester.enterText(_field('Brutto'), '108');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(ActionChip, '8%'));
    await tester.tap(find.widgetWithText(ActionChip, '8%'));
    await tester.pumpAndSettle();
    expect(find.text('100,00'), findsOneWidget);
    expect(find.text('8,00'), findsOneWidget);
    await tester.enterText(_field('Brutto'), '108,01');
    await tester.pumpAndSettle();
    expect(find.text('8,01'), findsOneWidget);
    await tester.tap(find.text('Dodaj fakturę'));
    await tester.pumpAndSettle();
    expect(repo.saved!.toJson()['vat_grosze'], 801);
    expect(repo.saved!.toJson()['items'], isEmpty);
  });

  testWidgets('faktura z KSeF: dane do odczytu, zapisuje się tylko to, co prowadzi lokal', (tester) async {
    final now = dateOnly(DateTime.now());
    final repo = await _open(
      tester,
      [
        _invoice(
          'k',
          'Hurt Spożywczy Sp. z o.o.',
          'FS/88',
          issued: now,
          gross: 12300,
          more: {
            'source': 'ksef',
            'seller_nip': '5260001246',
            'net_grosze': 10000,
            'vat_grosze': 2300,
            'ksef_number': '5260001246-20261223-0100001AF629-AF',
            'payment_method': 'transfer',
            'bank_account': '61109010140000071219812874',
            'items': [
              {'name': 'Rękawice', 'unit': 'op.', 'quantity': 2, 'price': 50, 'net_grosze': 10000, 'vat': '23%'},
            ],
          },
        ),
      ],
      ksef: KsefStatus(connected: true, canManage: true, nip: '5423456789', lastSyncAt: DateTime.now()),
    );
    expect(find.textContaining('Pobrano dziś'), findsOneWidget);
    await tester.tap(find.text('Hurt Spożywczy Sp. z o.o.'));
    await tester.pumpAndSettle();
    expect(find.text('Rękawice'), findsOneWidget);
    expect(find.text('61 1090 1014 0000 0712 1981 2874'), findsOneWidget);
    expect(find.text('NIP dostawcy'), findsNothing);
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, '7 dni'));
    await tester.tap(find.widgetWithText(ChoiceChip, '7 dni'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zapisz'));
    await tester.pumpAndSettle();
    expect(repo.savedId, 'k');
    expect(repo.saved!.toJson(), {
      'due_on': _d(DateTime(now.year, now.month, now.day + 7)),
      'paid_on': null,
      'doc_id': null,
      'note': null,
    });

    // Faktury z KSeF nie da się usunąć, tylko ukryć.
    await tester.tap(find.text('Hurt Spożywczy Sp. z o.o.'));
    await tester.pumpAndSettle();
    expect(find.text('Usuń'), findsNothing);
    await tester.tap(find.text('Ukryj'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['usuń k']);
  });

  testWidgets('połączenie z KSeF: sprawdza NIP i token, pokazuje odpowiedź KSeF', (tester) async {
    final repo = await _open(tester, const []);
    await tester.tap(find.text('Połącz z KSeF').last);
    await tester.pumpAndSettle();
    expect(_text('przeglądanie faktur'), findsNothing); // tekst do zaznaczenia jest w SelectableText
    expect(find.textContaining('przeglądanie faktur', findRichText: true), findsWidgets);

    // NIP z danych właściciela lokalu jest już wpisany.
    expect(find.widgetWithText(TextField, '5423456788'), findsOneWidget);
    await tester.enterText(_field('NIP firmy'), '526-000-12-47');
    await tester.enterText(_field('Token KSeF'), 'za krótki');
    await tester.tap(find.text('Połącz i pobierz faktury'));
    await tester.pumpAndSettle();
    expect(find.textContaining('cyfra kontrolna'), findsOneWidget);
    expect(find.textContaining('Wklej cały token'), findsOneWidget);
    expect(repo.calls, isEmpty);

    repo.connectError = const AppFailure('KSeF nie zna tego tokenu.');
    await tester.enterText(_field('NIP firmy'), '526-000-12-46');
    await tester.enterText(_field('Token KSeF'), 'przykladowy-token-do-testu-0001');
    await tester.tap(find.text('Połącz i pobierz faktury'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['połącz 5260001246']);
    expect(find.text('KSeF nie zna tego tokenu.'), findsOneWidget);

    repo
      ..connectError = null
      ..book = (invoices: const [], ksef: const KsefStatus(connected: true, canManage: true, nip: '5260001246'));
    await tester.tap(find.text('Połącz i pobierz faktury'));
    await tester.pumpAndSettle();
    expect(find.text('Pobierz teraz'), findsOneWidget);
    expect(find.text('Rozłącz'), findsOneWidget);
    // Token nie zostaje na ekranie.
    expect(find.textContaining('przykladowy-token'), findsNothing);
  });

  testWidgets('pracownik bez roli kierownika nie połączy KSeF', (tester) async {
    await _open(tester, const [], ksef: const KsefStatus());
    await tester.tap(find.text('Połącz z KSeF').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('kierownik albo właściciel'), findsOneWidget);
    expect(find.text('Połącz i pobierz faktury'), findsNothing);
  });

  testWidgets('najmniejsze okno panelu mieści tabelę i formularz', (tester) async {
    final now = dateOnly(DateTime.now());
    await _open(tester, [
      _invoice(
        'a',
        'Przedsiębiorstwo Produkcyjno-Handlowo-Usługowe „Smaki Podlasia” Sp. z o.o. Sp. k.',
        'FV/2026/12/ODDZIAŁ-BIAŁYSTOK/000123456789',
        issued: now,
        due: now.subtract(const Duration(days: 400)),
        gross: 123456789,
        more: {'net_grosze': 100000000, 'vat_grosze': 23456789, 'currency': 'EUR', 'source': 'ksef'},
      ),
    ], size: const Size(1036, 664));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Nowa faktura'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
