import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:table_core/table_core.dart';

import 'panel_rpc.dart';

/// Skąd jest faktura.
enum InvoiceSource {
  manual('manual', 'Wpisane ręcznie'),
  ksef('ksef', 'Z KSeF');

  const InvoiceSource(this.db, this.label);
  final String db;
  final String label;
}

/// Sposób płatności na fakturze.
enum InvoicePayment {
  transfer('transfer', 'Przelew'),
  cash('cash', 'Gotówka'),
  card('card', 'Karta'),
  other('other', 'Inny');

  const InvoicePayment(this.db, this.label);
  final String db;
  final String label;

  static InvoicePayment? fromDb(Object? value) => values.where((p) => p.db == value).firstOrNull;
}

/// Stan faktury względem dzisiejszego dnia.
enum InvoiceState {
  due('Do zapłaty'),
  overdue('Po terminie'),

  /// Korekta na minus z KSeF: to dostawca oddaje pieniądze.
  refund('Do zwrotu'),
  paid('Opłacona');

  const InvoiceState(this.label);
  final String label;
}

DateTime? _day(Object? value) {
  if (value is! String) return null;
  final d = DateTime.parse(value);
  return DateTime(d.year, d.month, d.day);
}

String? _dayText(DateTime? d) =>
    d == null ? null : '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String? _text(Object? value) => value is String && value.trim().isNotEmpty ? value : null;

/// Pozycja faktury. [price] to cena jednostkowa netto w złotych (na fakturze liczonej od brutto: brutto).
class InvoiceItem {
  const InvoiceItem({
    required this.name,
    this.unit,
    this.quantity,
    this.price,
    this.netGrosze,
    this.grossGrosze,
    this.vat,
    this.before = false,
  });

  final String name;
  final String? unit;
  final double? quantity;
  final double? price;
  final int? netGrosze;
  final int? grossGrosze;

  /// „23%”, „8%”, „zw”, „np” z faktury.
  final String? vat;

  /// Na korekcie: stan przed korektą.
  final bool before;

  factory InvoiceItem.fromJson(Map<String, dynamic> j) => InvoiceItem(
    name: j['name'] as String? ?? '',
    unit: _text(j['unit']),
    quantity: (j['quantity'] as num?)?.toDouble(),
    price: (j['price'] as num?)?.toDouble(),
    netGrosze: (j['net_grosze'] as num?)?.toInt(),
    grossGrosze: (j['gross_grosze'] as num?)?.toInt(),
    vat: _text(j['vat']),
    before: j['before'] == true,
  );

  Map<String, dynamic> toJson() => {
    'name': name,
    'unit': ?unit,
    'quantity': ?quantity,
    'price': ?price,
    'net_grosze': ?netGrosze,
    'gross_grosze': ?grossGrosze,
    'vat': ?vat,
  };
}

/// Faktura zakupu lokalu (Zamówienia → Faktury, 0128): wpisana ręcznie albo pobrana z KSeF. Kwoty i pozycje z KSeF są
/// tylko do odczytu, a termin, zapłatę, dostawę i notatkę lokal prowadzi sam. Daty to dni bez godziny.
class Invoice {
  const Invoice({
    required this.id,
    required this.supplier,
    required this.number,
    required this.issuedOn,
    required this.grossGrosze,
    this.source = InvoiceSource.manual,
    this.sellerNip,
    this.soldOn,
    this.dueOn,
    this.paidOn,
    this.netGrosze,
    this.vatGrosze,
    this.currency = 'PLN',
    this.payment,
    this.bankAccount,
    this.itemsCount = 0,
    this.items = const [],
    this.docId,
    this.docAt,
    this.note,
    this.ksefNumber,
    this.ksefType,
    this.ksefReceivedAt,
    this.correctsNumber,
    this.detailsPending = false,
    this.hidden = false,
    this.createdBy,
  });

  final String id;
  final InvoiceSource source;
  final String supplier;
  final String? sellerNip;
  final String number;
  final DateTime issuedOn;
  final DateTime? soldOn;
  final DateTime? dueOn;
  final DateTime? paidOn;
  final int grossGrosze;
  final int? netGrosze;
  final int? vatGrosze;
  final String currency;
  final InvoicePayment? payment;
  final String? bankAccount;
  final int itemsCount;

  /// Pozycje tylko w szczegółach (`panel_invoice`), na liście sama liczba.
  final List<InvoiceItem> items;

  /// Dostawa z Inwentaryzacji, której dotyczy faktura, i kiedy przyjechała.
  final String? docId;
  final DateTime? docAt;
  final String? note;

  final String? ksefNumber;
  final String? ksefType;
  final DateTime? ksefReceivedAt;
  final String? correctsNumber;

  /// Z KSeF jest na razie sama lista: pozycje i termin dojdą przy następnym pobraniu.
  final bool detailsPending;

  /// Faktura z KSeF schowana z listy (usunąć jej nie można, bo wróciłaby przy pobieraniu).
  final bool hidden;
  final String? createdBy;

  bool get fromKsef => source == InvoiceSource.ksef;
  bool get paid => paidOn != null;

  /// [today]: dzień bez godziny.
  InvoiceState state(DateTime today) => paid
      ? InvoiceState.paid
      : grossGrosze < 0
      ? InvoiceState.refund
      : dueOn != null && dueOn!.isBefore(today)
      ? InvoiceState.overdue
      : InvoiceState.due;

  /// Ile dni do terminu (ujemna: po terminie). Null: bez terminu albo opłacona.
  int? daysToDue(DateTime today) => paid || dueOn == null
      ? null
      // W UTC, bo doba zmiany czasu ma 23 albo 25 godzin.
      : DateTime.utc(dueOn!.year, dueOn!.month, dueOn!.day)
            .difference(DateTime.utc(today.year, today.month, today.day))
            .inDays;

  /// Rodzaj dokumentu z KSeF, gdy nie jest zwykłą fakturą.
  String? get kindLabel => switch (ksefType?.toLowerCase()) {
    'kor' || 'korzal' || 'korroz' || 'korpef' || 'korvatrr' => 'Korekta',
    'zal' => 'Zaliczkowa',
    'roz' => 'Rozliczeniowa',
    'upr' => 'Uproszczona',
    _ => null,
  };

  factory Invoice.fromJson(Map<String, dynamic> j) => Invoice(
    id: j['id'] as String,
    source: j['source'] == 'ksef' ? InvoiceSource.ksef : InvoiceSource.manual,
    supplier: j['supplier'] as String? ?? '',
    sellerNip: _text(j['seller_nip']),
    number: j['number'] as String? ?? '',
    issuedOn: _day(j['issued_on'])!,
    soldOn: _day(j['sold_on']),
    dueOn: _day(j['due_on']),
    paidOn: _day(j['paid_on']),
    grossGrosze: (j['gross_grosze'] as num?)?.toInt() ?? 0,
    netGrosze: (j['net_grosze'] as num?)?.toInt(),
    vatGrosze: (j['vat_grosze'] as num?)?.toInt(),
    currency: j['currency'] as String? ?? 'PLN',
    payment: InvoicePayment.fromDb(j['payment_method']),
    bankAccount: _text(j['bank_account']),
    itemsCount: (j['items_count'] as num?)?.toInt() ?? 0,
    items: [
      for (final i in (j['items'] as List? ?? const []).cast<Map<String, dynamic>>()) InvoiceItem.fromJson(i),
    ],
    docId: j['doc_id'] as String?,
    docAt: j['doc_at'] == null ? null : DateTime.parse(j['doc_at'] as String).toLocal(),
    note: _text(j['note']),
    ksefNumber: _text(j['ksef_number']),
    ksefType: _text(j['ksef_type']),
    ksefReceivedAt: j['ksef_received_at'] == null ? null : DateTime.parse(j['ksef_received_at'] as String).toLocal(),
    correctsNumber: _text(j['corrects_number']),
    detailsPending: j['details_pending'] == true,
    hidden: j['hidden'] == true,
    createdBy: _text(j['created_by']),
  );
}

/// Dane faktury do zapisania. Przy fakturze z KSeF idą tylko pola, które prowadzi lokal ([onlyOwn]).
class InvoiceDraft {
  const InvoiceDraft({
    this.supplier = '',
    this.sellerNip,
    this.number = '',
    this.issuedOn,
    this.soldOn,
    this.dueOn,
    this.paidOn,
    this.grossGrosze,
    this.netGrosze,
    this.vatGrosze,
    this.payment,
    this.bankAccount,
    this.items = const [],
    this.docId,
    this.note,
    this.onlyOwn = false,
  });

  final String supplier;
  final String? sellerNip;
  final String number;
  final DateTime? issuedOn;
  final DateTime? soldOn;
  final DateTime? dueOn;
  final DateTime? paidOn;
  final int? grossGrosze;
  final int? netGrosze;
  final int? vatGrosze;
  final InvoicePayment? payment;
  final String? bankAccount;
  final List<InvoiceItem> items;
  final String? docId;
  final String? note;
  final bool onlyOwn;

  Map<String, dynamic> toJson() => {
    'due_on': _dayText(dueOn),
    'paid_on': _dayText(paidOn),
    'doc_id': docId,
    'note': note,
    if (!onlyOwn) ...{
      'supplier': supplier,
      'seller_nip': sellerNip,
      'number': number,
      'issued_on': _dayText(issuedOn),
      'sold_on': _dayText(soldOn),
      'net_grosze': netGrosze,
      'vat_grosze': vatGrosze,
      'gross_grosze': grossGrosze,
      'payment_method': payment?.db,
      'bank_account': bankAccount,
      'items': [for (final i in items) i.toJson()],
    },
  };
}

/// Połączenie lokalu z KSeF.
class KsefStatus {
  const KsefStatus({
    this.connected = false,
    this.canManage = false,
    this.nip,
    this.env = 'prod',
    this.connectedAt,
    this.lastSyncAt,
    this.lastError,
    this.broken = false,
    this.pendingDetails = 0,
  });

  final bool connected;

  /// Połączyć i rozłączyć może tylko kierownik albo właściciel.
  final bool canManage;
  final String? nip;

  /// prod, demo albo test (środowiska Ministerstwa Finansów).
  final String env;
  final DateTime? connectedAt;
  final DateTime? lastSyncAt;
  final String? lastError;

  /// Token wygasł albo został unieważniony: pobieranie stoi, dopóki ktoś nie poda nowego.
  final bool broken;

  /// Ile faktur czeka na pozycje i termin.
  final int pendingDetails;

  factory KsefStatus.fromJson(Map<String, dynamic>? j) => KsefStatus(
    connected: j?['connected'] == true,
    canManage: j?['can_manage'] == true,
    nip: _text(j?['nip']),
    env: j?['env'] as String? ?? 'prod',
    connectedAt: j?['connected_at'] == null ? null : DateTime.parse(j!['connected_at'] as String).toLocal(),
    lastSyncAt: j?['last_sync_at'] == null ? null : DateTime.parse(j!['last_sync_at'] as String).toLocal(),
    lastError: _text(j?['last_error']),
    broken: j?['broken'] == true,
    pendingDetails: (j?['pending_details'] as num?)?.toInt() ?? 0,
  );
}

typedef InvoiceBook = ({List<Invoice> invoices, KsefStatus ksef});

/// Wynik pobrania z KSeF: ile nowych faktur, a [wait], gdy trzeba poczekać (sekundy).
typedef KsefSync = ({int added, int? wait});

class InvoiceRepository {
  InvoiceRepository(this._db);

  final SupabaseClient _db;

  Future<InvoiceBook> invoices(String restaurantId, {String? memberId}) => panelCall(() async {
    final j = await _db.rpc<Map<String, dynamic>>(
      'panel_invoices',
      params: {'p_restaurant_id': restaurantId, 'p_member_id': memberId},
    );
    return (
      invoices: [
        for (final i in (j['invoices'] as List? ?? const []).cast<Map<String, dynamic>>()) Invoice.fromJson(i),
      ],
      ksef: KsefStatus.fromJson(j['ksef'] as Map<String, dynamic>?),
    );
  });

  /// Faktura z pozycjami.
  Future<Invoice> invoice(String id, {String? memberId}) => panelCall(
    () async => Invoice.fromJson(
      await _db.rpc<Map<String, dynamic>>('panel_invoice', params: {'p_id': id, 'p_member_id': memberId}),
    ),
  );

  Future<void> save(String restaurantId, InvoiceDraft draft, {String? id, String? memberId}) => panelCall(
    () => _db.rpc<dynamic>(
      'panel_save_invoice',
      params: {'p_restaurant_id': restaurantId, 'p_id': id, 'p_data': draft.toJson(), 'p_member_id': memberId},
    ),
  );

  Future<void> setPaid(String id, DateTime? paidOn, {String? memberId}) => panelCall(
    () => _db.rpc<void>(
      'panel_set_inventory_invoice_paid',
      params: {'p_id': id, 'p_paid_on': _dayText(paidOn), 'p_member_id': memberId},
    ),
  );

  /// Wpisaną ręcznie usuwa, a z KSeF chowa z listy.
  Future<void> remove(String id, {String? memberId}) => panelCall(
    () => _db.rpc<void>('panel_delete_inventory_invoice', params: {'p_id': id, 'p_member_id': memberId}),
  );

  Future<void> restore(String id, {String? memberId}) => panelCall(
    () => _db.rpc<void>('panel_restore_invoice', params: {'p_id': id, 'p_member_id': memberId}),
  );

  /// Sprawdza token w KSeF, zapisuje połączenie (token zaszyfrowany na serwerze, panel go nie pamięta) i pobiera
  /// faktury.
  Future<KsefSync> connect(String restaurantId, {required String nip, required String token, String? memberId}) =>
      _ksef({'action': 'connect', 'restaurant_id': restaurantId, 'member_id': memberId, 'nip': nip, 'token': token});

  Future<KsefSync> sync(String restaurantId, {String? memberId}) =>
      _ksef({'action': 'sync', 'restaurant_id': restaurantId, 'member_id': memberId});

  Future<void> disconnect(String restaurantId) =>
      panelCall(() => _db.rpc<void>('panel_ksef_disconnect', params: {'p_restaurant_id': restaurantId}));

  Future<KsefSync> _ksef(Map<String, dynamic> body) => panelCall(() async {
    try {
      final res = await _db.functions.invoke('ksef', body: body);
      final data = res.data as Map<String, dynamic>;
      return (added: (data['added'] as num?)?.toInt() ?? 0, wait: (data['wait'] as num?)?.toInt());
    } on FunctionException catch (e) {
      // Funkcja odpowiada po polsku: `{"error": "…"}`.
      final details = e.details;
      final message = details is Map ? details['error'] : null;
      throw AppFailure(message is String ? message : 'Nie udało się połączyć z KSeF. Spróbuj ponownie.');
    }
  });
}

final invoiceRepositoryProvider = Provider<InvoiceRepository>((ref) => InvoiceRepository(Supabase.instance.client));

typedef InvoicesQuery = ({String restaurantId, String? memberId});

/// Faktury lokalu i stan połączenia z KSeF.
final invoicesProvider = FutureProvider.autoDispose.family<InvoiceBook, InvoicesQuery>(
  (ref, q) => ref.watch(invoiceRepositoryProvider).invoices(q.restaurantId, memberId: q.memberId),
);

/// Sprawdza cyfrę kontrolną NIP (10 cyfr).
bool nipValid(String nip) {
  if (!RegExp(r'^\d{10}$').hasMatch(nip)) return false;
  const weights = [6, 5, 7, 2, 3, 4, 5, 6, 7];
  var sum = 0;
  for (var i = 0; i < 9; i++) {
    sum += weights[i] * (nip.codeUnitAt(i) - 48);
  }
  return sum % 11 == nip.codeUnitAt(9) - 48;
}

/// Same cyfry z wpisanego NIP-u („542-00-00-000”, „PL5420000000”).
String digitsOf(String text) => text.replaceAll(RegExp('[^0-9]'), '');
