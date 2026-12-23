import 'package:table_core/table_core.dart';

import '../../data/invoices.dart';

/// Kwota faktury: w złotych jak wszędzie, w innej walucie z jej skrótem („120,00 EUR”).
String invoiceMoney(int grosze, [String currency = 'PLN']) {
  final zloty = Fmt.price(grosze);
  return currency == 'PLN' ? zloty : zloty.replaceFirst('zł', currency);
}

/// Dzień jako „pt 20 lis”, a z innego roku niż [today] „20.11.2025”.
String invoiceDay(DateTime day, DateTime today) => day.year == today.year
    ? Fmt.dayShort(day)
    : '${day.day.toString().padLeft(2, '0')}.${day.month.toString().padLeft(2, '0')}.${day.year}';

String _days(int n) => n == 1 ? '1 dzień' : '$n dni';

/// Napis przy terminie: „po terminie 3 dni”, „termin dziś”, „za 5 dni”, „zapłacona pt 20 lis”.
String invoiceDueText(Invoice i, DateTime today) {
  if (i.paidOn != null) return 'zapłacona ${invoiceDay(i.paidOn!, today)}';
  final days = i.daysToDue(today);
  if (days == null) return i.detailsPending ? 'termin dojdzie z KSeF' : 'bez terminu';
  if (days < 0) return 'po terminie ${_days(-days)}';
  if (days == 0) return 'termin dziś';
  return 'za ${_days(days)}';
}

/// 1 faktura, 2–4 faktury, 5+ faktur (12–14 faktur).
String invoicesText(int n) {
  final last = n % 10;
  final lastTwo = n % 100;
  if (n == 1) return '1 faktura';
  if (last >= 2 && last <= 4 && (lastTwo < 12 || lastTwo > 14)) return '$n faktury';
  return '$n faktur';
}

/// Kiedy wystawiona.
enum InvoiceMonth {
  current('Ten miesiąc'),
  previous('Zeszły miesiąc'),
  older('Wcześniej');

  const InvoiceMonth(this.label);
  final String label;

  static InvoiceMonth of(DateTime day, DateTime today) {
    final months = (today.year - day.year) * 12 + today.month - day.month;
    return months <= 0 ? current : (months == 1 ? previous : older);
  }
}

/// Faktury po filtrach i wyszukiwaniu (dostawca, NIP, numer, numer KSeF, notatka). Puste grupy nie filtrują. Same
/// nieopłacone układają się od najbliższego terminu, reszta zostaje od najnowszych.
List<Invoice> filterInvoices(
  List<Invoice> all, {
  required DateTime today,
  Set<InvoiceState> states = const {},
  Set<InvoiceSource> sources = const {},
  Set<InvoiceMonth> months = const {},
  bool hidden = false,
  String query = '',
}) {
  final q = query.trim().toLowerCase();
  final digits = digitsOf(q);
  bool hit(Invoice i) =>
      q.isEmpty ||
      i.supplier.toLowerCase().contains(q) ||
      i.number.toLowerCase().contains(q) ||
      (i.note?.toLowerCase().contains(q) ?? false) ||
      (i.ksefNumber?.toLowerCase().contains(q) ?? false) ||
      (digits.length >= 4 && (i.sellerNip?.contains(digits) ?? false));
  final shown = [
    for (final i in all)
      if (i.hidden == hidden &&
          (states.isEmpty || states.contains(i.state(today))) &&
          (sources.isEmpty || sources.contains(i.source)) &&
          (months.isEmpty || months.contains(InvoiceMonth.of(i.issuedOn, today))) &&
          hit(i))
        i,
  ];
  if (states.isNotEmpty && !states.contains(InvoiceState.paid)) {
    shown.sort((a, b) {
      if (a.dueOn == null || b.dueOn == null) return a.dueOn == b.dueOn ? 0 : (a.dueOn == null ? 1 : -1);
      return a.dueOn!.compareTo(b.dueOn!);
    });
  }
  return shown;
}

/// Suma i liczba faktur w kaflu.
typedef InvoiceSum = ({int grosze, int count});

/// Kafle nad listą, tylko złotówki ([foreign]: ile faktur w innej walucie zostało poza sumami). Korekta na minus
/// zmniejsza „Do zapłaty”. [monthNet] null, gdy któraś faktura z tego miesiąca ma samą kwotę brutto.
typedef InvoiceTotals = ({
  InvoiceSum due,
  InvoiceSum overdue,
  InvoiceSum week,
  InvoiceSum month,
  int? monthNet,
  int foreign,
});

InvoiceTotals invoiceTotals(List<Invoice> invoices, DateTime today) {
  var due = 0, dueCount = 0, late = 0, lateCount = 0, week = 0, weekCount = 0, month = 0, monthCount = 0;
  int? net = 0;
  var foreign = 0;
  for (final i in invoices) {
    if (i.hidden) continue;
    if (i.currency != 'PLN') {
      foreign++;
      continue;
    }
    if (InvoiceMonth.of(i.issuedOn, today) == InvoiceMonth.current) {
      month += i.grossGrosze;
      monthCount++;
      net = net == null || i.netGrosze == null ? null : net + i.netGrosze!;
    }
    if (i.paid) continue;
    due += i.grossGrosze;
    dueCount++;
    if (i.state(today) == InvoiceState.overdue) {
      late += i.grossGrosze;
      lateCount++;
    } else if (i.daysToDue(today) case final days? when days >= 0 && days <= 7) {
      week += i.grossGrosze;
      weekCount++;
    }
  }
  return (
    due: (grosze: due, count: dueCount),
    overdue: (grosze: late, count: lateCount),
    week: (grosze: week, count: weekCount),
    month: (grosze: month, count: monthCount),
    monthNet: net,
    foreign: foreign,
  );
}

/// Kwota z pola („1 250,50”); null: puste albo nie kwota.
int? invoiceGrosze(String text) {
  final value = double.tryParse(text.replaceAll(RegExp(r'\s'), '').replaceAll(',', '.'));
  return value == null || !value.isFinite ? null : (value * 100).round();
}

/// Kwota do pola: zawsze z groszami, bez „zł” („1250,50”).
String invoiceAmountText(int grosze) =>
    '${grosze < 0 ? '-' : ''}${grosze.abs() ~/ 100},${(grosze.abs() % 100).toString().padLeft(2, '0')}';

/// Stawki VAT do wyboru przy wpisywaniu.
const vatRates = ['23%', '8%', '5%', '0%', 'zw'];

/// Stawka w procentach („8%” → 8); „zw”, „np” i nieznane: 0.
int vatPercent(String? rate) => int.tryParse((rate ?? '').replaceAll('%', '').trim()) ?? 0;

/// Netto, VAT i brutto z pozycji: VAT liczony od sumy netto każdej stawki, jak na fakturach.
({int net, int vat, int gross}) itemsTotals(Iterable<InvoiceItem> items) {
  final byRate = <int, int>{};
  for (final i in items) {
    byRate.update(vatPercent(i.vat), (s) => s + (i.netGrosze ?? 0), ifAbsent: () => i.netGrosze ?? 0);
  }
  var net = 0, vat = 0;
  byRate.forEach((rate, sum) {
    net += sum;
    vat += (sum * rate / 100).round();
  });
  return (net: net, vat: vat, gross: net + vat);
}

/// Liczba na fakturze bez zbędnych zer: „2”, „2,5”, „12,125”.
String quantityText(double value) {
  final s = value.toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), '');
  return s.replaceAll('.', ',');
}

/// Kiedy ostatnio pobrano: „dziś 14:20”, „wczoraj 03:15”, „pt 20 lis 03:15”.
String syncedText(DateTime at, DateTime now) {
  final days = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(at.year, at.month, at.day)).inDays;
  return switch (days) {
    0 => 'dziś ${Fmt.time(at)}',
    1 => 'wczoraj ${Fmt.time(at)}',
    _ => '${invoiceDay(DateTime(at.year, at.month, at.day), now)} ${Fmt.time(at)}',
  };
}
