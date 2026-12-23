import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/invoices.dart';
import '../../data/models.dart' show InventoryDoc;
import '../../data/providers.dart';
import '../../shared/panel_select.dart';
import '../../shared/panel_widgets.dart';
import '../../shared/side_panel.dart';
import 'invoice_text.dart';

const invoiceSheetWidth = 560.0;
const _tabular = [FontFeature.tabularFigures()];

typedef InvoiceDetailsQuery = ({String id, String? memberId});

/// Faktura z pozycjami, dla otwartego okna.
final invoiceDetailsProvider = FutureProvider.autoDispose.family<Invoice, InvoiceDetailsQuery>(
  (ref, q) => ref.watch(invoiceRepositoryProvider).invoice(q.id, memberId: q.memberId),
);

/// Okno faktury przy prawej krawędzi. Bez [invoice]: pusty formularz nowej. Wpisaną ręcznie zmienia się w całości,
/// a przy fakturze z KSeF dane i pozycje są tylko do odczytu, lokal ustala termin, zapłatę, dostawę i notatkę.
class InvoiceSheet extends ConsumerWidget {
  const InvoiceSheet({super.key, required this.query, required this.known, required this.onClose, this.invoice});

  final InvoicesQuery query;

  /// Faktury lokalu: podpowiedzi dostawców z ich NIP-em, rachunkiem i zwykłym terminem.
  final List<Invoice> known;
  final Invoice? invoice;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final listed = invoice;
    if (listed == null) return _InvoiceForm(query: query, known: known, onClose: onClose);
    final details = invoiceDetailsProvider((id: listed.id, memberId: query.memberId));
    final async = ref.watch(details);
    if (async.value case final full?) {
      return _InvoiceForm(query: query, known: known, invoice: full, onClose: onClose);
    }
    return SizedBox(
      width: invoiceSheetWidth,
      child: SideSheetFrame(
        end: true,
        title: listed.supplier,
        subtitle: 'Faktura ${listed.number}',
        onClose: onClose,
        children: [
          SizedBox(
            height: 240,
            child: async.hasError
                ? ErrorView(error: async.error!, onRetry: () => ref.invalidate(details))
                : const LoadingView(),
          ),
        ],
      ),
    );
  }
}

/// Pola jednej pozycji w formularzu.
class _ItemFields {
  _ItemFields([InvoiceItem? item])
    : name = TextEditingController(text: item?.name ?? ''),
      quantity = TextEditingController(text: item?.quantity == null ? '1' : quantityText(item!.quantity!)),
      unit = TextEditingController(text: item?.unit ?? 'szt.'),
      price = TextEditingController(text: item?.price == null ? '' : quantityText(item!.price!)),
      vat = item?.vat ?? '8%';

  final TextEditingController name;
  final TextEditingController quantity;
  final TextEditingController unit;
  final TextEditingController price;
  String vat;

  static double? _number(TextEditingController c) =>
      double.tryParse(c.text.replaceAll(RegExp(r'\s'), '').replaceAll(',', '.'));

  bool get empty => name.text.trim().isEmpty && price.text.trim().isEmpty;

  bool get valid =>
      name.text.trim().isNotEmpty && (_number(quantity) ?? 0) > 0 && _number(price) != null && _number(price)! >= 0;

  int get netGrosze => ((_number(quantity) ?? 0) * (_number(price) ?? 0) * 100).round();

  InvoiceItem get item => InvoiceItem(
    name: name.text.trim(),
    unit: unit.text.trim().isEmpty ? null : unit.text.trim(),
    quantity: _number(quantity),
    price: _number(price),
    netGrosze: netGrosze,
    vat: vat,
  );

  void dispose() {
    name.dispose();
    quantity.dispose();
    unit.dispose();
    price.dispose();
  }
}

class _InvoiceForm extends ConsumerStatefulWidget {
  const _InvoiceForm({required this.query, required this.known, required this.onClose, this.invoice});

  final InvoicesQuery query;
  final List<Invoice> known;
  final Invoice? invoice;
  final VoidCallback onClose;

  @override
  ConsumerState<_InvoiceForm> createState() => _InvoiceFormState();
}

class _InvoiceFormState extends ConsumerState<_InvoiceForm> {
  late final Invoice? _initial = widget.invoice;
  late final _supplier = TextEditingController(text: _initial?.supplier ?? '');
  late final _nip = TextEditingController(text: _initial?.sellerNip ?? '');
  late final _number = TextEditingController(text: _initial?.number ?? '');
  late final _net = TextEditingController(text: _amount(_initial?.netGrosze));
  late final _vat = TextEditingController(text: _amount(_initial?.vatGrosze));
  late final _gross = TextEditingController(text: _amount(_initial?.grossGrosze));
  late final _account = TextEditingController(text: _initial?.bankAccount ?? '');
  late final _note = TextEditingController(text: _initial?.note ?? '');
  late final List<_ItemFields> _items = [
    if (!_ksef)
      for (final i in _initial?.items ?? const <InvoiceItem>[]) _ItemFields(i),
  ];
  late DateTime _issued = _initial?.issuedOn ?? dateOnly(DateTime.now());
  late DateTime? _sold = _initial?.soldOn;
  late DateTime? _due = _initial?.dueOn;
  late DateTime? _paidOn = _initial?.paidOn;
  late String? _docId = _initial?.docId;
  late InvoicePayment? _payment = _initial == null ? InvoicePayment.transfer : _initial.payment;
  final _errors = <String, String>{};
  bool _busy = false;

  bool get _ksef => widget.invoice?.fromKsef ?? false;
  bool get _isNew => widget.invoice == null;

  static String _amount(int? grosze) => grosze == null ? '' : invoiceAmountText(grosze);

  @override
  void didUpdateWidget(_InvoiceForm old) {
    super.didUpdateWidget(old);
    // „Opłać” kliknięte w tabeli przy otwartym oknie i termin, który doszedł z KSeF.
    if (old.invoice?.paidOn != widget.invoice?.paidOn) _paidOn = widget.invoice?.paidOn;
    if (old.invoice?.dueOn != widget.invoice?.dueOn) _due = widget.invoice?.dueOn;
  }

  @override
  void dispose() {
    for (final c in [_supplier, _nip, _number, _net, _vat, _gross, _account, _note]) {
      c.dispose();
    }
    for (final i in _items) {
      i.dispose();
    }
    super.dispose();
  }

  // --- Kwoty -----------------------------------------------------------------------------------------------------

  void _set(TextEditingController c, int? grosze) => c.text = _amount(grosze);

  /// Netto albo VAT wpisane: brutto liczy się samo.
  void _netOrVatChanged() => setState(() {
    _errors.remove('gross');
    final net = invoiceGrosze(_net.text);
    final vat = invoiceGrosze(_vat.text);
    if (net != null && vat != null) _set(_gross, net + vat);
  });

  /// Brutto wpisane przy znanym netto: zmienia się VAT.
  void _grossChanged() => setState(() {
    _errors.remove('gross');
    final net = invoiceGrosze(_net.text);
    final gross = invoiceGrosze(_gross.text);
    if (net != null && gross != null && gross >= net) _set(_vat, gross - net);
  });

  /// Jedna stawka na całej fakturze: VAT i brutto od netto, a bez netto wszystko od brutto.
  void _applyRate(int percent) => setState(() {
    _errors.remove('gross');
    final net = invoiceGrosze(_net.text);
    final gross = invoiceGrosze(_gross.text);
    if (net != null) {
      final vat = (net * percent / 100).round();
      _set(_vat, vat);
      _set(_gross, net + vat);
    } else if (gross != null) {
      final vat = (gross * percent / (100 + percent)).round();
      _set(_net, gross - vat);
      _set(_vat, vat);
    }
  });

  /// Pozycja zmieniona: kwoty faktury liczą się z pozycji. Potem można je poprawić, gdy dostawca zaokrąglił inaczej.
  void _itemsChanged() => setState(() {
    _errors
      ..remove('items')
      ..remove('gross');
    final filled = _items.where((i) => !i.empty).toList();
    if (filled.isEmpty) return;
    final sum = itemsTotals(filled.map((i) => i.item));
    _set(_net, sum.net);
    _set(_vat, sum.vat);
    _set(_gross, sum.gross);
  });

  // --- Dostawca --------------------------------------------------------------------------------------------------

  /// Podpowiedź dostawcy: uzupełnia też puste pola NIP, rachunek i termin taki jak na jego ostatniej fakturze.
  void _pickSupplier(String name) {
    final last = widget.known.where((i) => i.supplier == name).firstOrNull;
    final withNip = widget.known.where((i) => i.supplier == name && i.sellerNip != null).firstOrNull;
    final withAccount = widget.known.where((i) => i.supplier == name && i.bankAccount != null).firstOrNull;
    setState(() {
      _errors.remove('supplier');
      _supplier.text = name;
      if (_nip.text.trim().isEmpty) _nip.text = withNip?.sellerNip ?? '';
      if (_account.text.trim().isEmpty) _account.text = withAccount?.bankAccount ?? '';
      if (_due == null && last?.dueOn != null) {
        final days = DateTime.utc(last!.dueOn!.year, last.dueOn!.month, last.dueOn!.day)
            .difference(DateTime.utc(last.issuedOn.year, last.issuedOn.month, last.issuedOn.day))
            .inDays;
        if (days >= 0) _due = DateTime(_issued.year, _issued.month, _issued.day + days);
      }
    });
  }

  // --- Zapis -----------------------------------------------------------------------------------------------------

  Map<String, String> _check() {
    final net = invoiceGrosze(_net.text);
    final vat = invoiceGrosze(_vat.text);
    final gross = invoiceGrosze(_gross.text);
    final nip = digitsOf(_nip.text);
    return {
      if (!_ksef) ...{
        if (_supplier.text.trim().isEmpty) 'supplier': 'Wpisz dostawcę.',
        if (_nip.text.trim().isNotEmpty && nip.length != 10)
          'nip': 'NIP ma 10 cyfr.'
        else if (nip.isNotEmpty && !nipValid(nip))
          'nip': 'Sprawdź NIP: cyfra kontrolna się nie zgadza.',
        if (_number.text.trim().isEmpty) 'number': 'Wpisz numer faktury.',
        if (gross == null || gross <= 0)
          'gross': 'Wpisz kwotę brutto.'
        else if ((net == null) != (vat == null))
          'gross': 'Wpisz netto i VAT albo samą kwotę brutto.'
        else if (net != null && net + vat! != gross)
          'gross': 'Netto i VAT nie dają razem brutto.',
        if (_items.any((i) => !i.empty && !i.valid)) 'items': 'Każda pozycja potrzebuje nazwy, ilości i ceny.',
        if (_due != null && _due!.isBefore(_issued)) 'due': 'Termin nie może być przed datą wystawienia.',
      },
    };
  }

  Future<void> _save() async {
    if (_busy) return;
    final problems = _check();
    setState(
      () => _errors
        ..clear()
        ..addAll(problems),
    );
    if (problems.isNotEmpty) {
      showMessage(context, problems.values.first, tone: ToastTone.warning);
      return;
    }
    final nip = digitsOf(_nip.text);
    final note = _note.text.trim();
    final account = _account.text.replaceAll(RegExp(r'\s'), '');
    final draft = InvoiceDraft(
      onlyOwn: _ksef,
      supplier: _supplier.text.trim(),
      sellerNip: nip.isEmpty ? null : nip,
      number: _number.text.trim(),
      issuedOn: _issued,
      soldOn: _sold,
      dueOn: _due,
      paidOn: _paidOn,
      netGrosze: invoiceGrosze(_net.text),
      vatGrosze: invoiceGrosze(_vat.text),
      grossGrosze: invoiceGrosze(_gross.text),
      payment: _payment,
      bankAccount: account.isEmpty ? null : account,
      items: [
        for (final i in _items)
          if (!i.empty) i.item,
      ],
      docId: _docId,
      note: note.isEmpty ? null : note,
    );
    await _run(
      () => ref
          .read(invoiceRepositoryProvider)
          .save(widget.query.restaurantId, draft, id: widget.invoice?.id, memberId: widget.query.memberId),
      _isNew ? 'Faktura dodana.' : 'Faktura zapisana.',
    );
  }

  /// Wpisana ręcznie znika na dobre, a z KSeF tylko z listy (wróciłaby przy pobieraniu).
  Future<void> _remove() async {
    final invoice = widget.invoice!;
    if (!_ksef) {
      final ok = await confirm(
        context,
        title: 'Usunąć fakturę ${invoice.number}?',
        message: '${invoice.supplier}, ${invoiceMoney(invoice.grossGrosze, invoice.currency)}. Tego nie da się cofnąć.',
        action: 'Usuń fakturę',
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    await _run(
      () => ref.read(invoiceRepositoryProvider).remove(invoice.id, memberId: widget.query.memberId),
      _ksef ? 'Faktura ukryta. Znajdziesz ją w filtrze „Ukryte”.' : 'Faktura usunięta.',
    );
  }

  Future<void> _restore() => _run(
    () => ref.read(invoiceRepositoryProvider).restore(widget.invoice!.id, memberId: widget.query.memberId),
    'Faktura wróciła na listę.',
  );

  Future<void> _run(Future<void> Function() action, String done) async {
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      ref
        ..invalidate(invoicesProvider(widget.query))
        ..invalidate(invoiceDetailsProvider);
      showMessage(context, done, tone: ToastTone.success);
      widget.onClose();
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showError(context, e);
      }
    }
  }

  // --- Pola ------------------------------------------------------------------------------------------------------

  Future<DateTime?> _pickDay(DateTime initial) async {
    final now = DateTime.now();
    final first = DateTime(now.year - 5);
    final last = DateTime(now.year + 3, 12, 31);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(first) ? first : (initial.isAfter(last) ? last : initial),
      firstDate: first,
      lastDate: last,
    );
    return picked == null ? null : dateOnly(picked);
  }

  Widget _day(String label, DateTime? value, ValueChanged<DateTime?> onChanged, {bool clearable = true, String? error}) {
    return SheetField(
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: _busy
            ? null
            : () async {
                final picked = await _pickDay(value ?? _issued);
                if (picked != null && mounted) onChanged(picked);
              },
        child: InputDecorator(
          isEmpty: value == null,
          decoration: sheetInput(hint: 'Wybierz dzień').copyWith(
            errorText: error,
            errorMaxLines: 2,
            suffixIcon: clearable && value != null
                ? IconButton(
                    tooltip: 'Wyczyść',
                    onPressed: () => onChanged(null),
                    icon: const Glyph(AppIcons.close, size: 14),
                  )
                : Padding(
                    padding: const EdgeInsets.all(11),
                    child: Glyph(AppIcons.calendar, size: 16, color: AppColors.textMuted),
                  ),
            suffixIconConstraints: const BoxConstraints(minWidth: 38, minHeight: 38),
          ),
          child: value == null
              ? null
              : Text(
                  '${value.day.toString().padLeft(2, '0')}.${value.month.toString().padLeft(2, '0')}.${value.year}',
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontFeatures: _tabular),
                ),
        ),
      ),
    );
  }

  Widget _money(String label, TextEditingController c, VoidCallback onChanged, {String? error}) => SheetField(
    label: label,
    child: TextField(
      controller: c,
      enabled: !_busy,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,. ]'))],
      style: const TextStyle(fontFeatures: _tabular),
      decoration: sheetInput(hint: '0,00', suffix: 'zł').copyWith(errorText: error, errorMaxLines: 3),
      onChanged: (_) => onChanged(),
    ),
  );

  Widget _pair(Widget a, Widget b) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 12,
    children: [
      Expanded(child: a),
      Expanded(child: b),
    ],
  );

  List<Widget> _supplierFields() {
    final docs = ref.watch(inventoryDocsProvider(widget.query.restaurantId)).value ?? const <InventoryDoc>[];
    final typed = _supplier.text.trim().toLowerCase();
    final names = <String>{
      for (final i in widget.known) i.supplier,
      for (final d in docs)
        if (d.delivery) ?d.supplier,
    };
    // Przy zmianie istniejącej faktury podpowiedzi dopiero po ruszeniu pola.
    final untouched = !_isNew && _supplier.text == _initial?.supplier;
    final suggestions = untouched || names.any((s) => s.toLowerCase() == typed)
        ? const <String>[]
        : names.where((s) => typed.isEmpty || s.toLowerCase().contains(typed)).take(5).toList();
    return [
      SheetField(
        label: 'Dostawca',
        child: TextField(
          controller: _supplier,
          enabled: !_busy,
          autofocus: _isNew,
          maxLength: 300,
          decoration: sheetInput(hint: 'Nazwa firmy').copyWith(errorText: _errors['supplier']),
          onChanged: (_) => setState(() => _errors.remove('supplier')),
        ),
      ),
      if (suggestions.isNotEmpty) ...[
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final s in suggestions)
              ActionChip(
                label: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 220),
                  child: Text(s, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                onPressed: () => _pickSupplier(s),
              ),
          ],
        ),
      ],
      const SizedBox(height: 14),
      _pair(
        SheetField(
          label: 'NIP dostawcy',
          child: TextField(
            controller: _nip,
            enabled: !_busy,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9A-Za-z -]'))],
            decoration: sheetInput(hint: 'Opcjonalnie').copyWith(errorText: _errors['nip'], errorMaxLines: 3),
            onChanged: (_) => setState(() => _errors.remove('nip')),
          ),
        ),
        SheetField(
          label: 'Numer faktury',
          child: TextField(
            controller: _number,
            enabled: !_busy,
            maxLength: 256,
            decoration: sheetInput(hint: 'Np. FV/12/2026').copyWith(errorText: _errors['number']),
            onChanged: (_) => setState(() => _errors.remove('number')),
          ),
        ),
      ),
      const SizedBox(height: 14),
      _pair(
        _day('Data wystawienia', _issued, (d) => setState(() => _issued = d ?? _issued), clearable: false),
        _day('Data sprzedaży', _sold, (d) => setState(() => _sold = d)),
      ),
    ];
  }

  Widget _dueField() =>
      _day('Termin płatności', _due, (d) => setState(() => _due = d), error: _errors['due']);

  /// Najczęstsze terminy, liczone od dnia wystawienia.
  Widget _dueChips() => Wrap(
    spacing: 6,
    runSpacing: 6,
    children: [
      for (final days in const [0, 7, 14, 30])
        ChoiceChip(
          label: Text(days == 0 ? 'Od razu' : '$days dni'),
          selected: _due == DateTime(_issued.year, _issued.month, _issued.day + days),
          onSelected: _busy
              ? null
              : (_) => setState(() {
                  _errors.remove('due');
                  _due = DateTime(_issued.year, _issued.month, _issued.day + days);
                }),
        ),
    ],
  );

  List<Widget> _itemFields() {
    final text = Theme.of(context).textTheme;
    return [
      SheetHeading(
        'Pozycje',
        optional: _items.isEmpty,
        trailing: _items.isEmpty ? null : 'netto ${Fmt.price(_items.fold(0, (s, i) => s + i.netGrosze))}',
      ),
      const SizedBox(height: 10),
      for (final (n, i) in _items.indexed)
        Padding(
          key: ObjectKey(i),
          padding: const EdgeInsets.only(bottom: 10),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 6, 12),
            decoration: BoxDecoration(
              color: AppColors.surfaceRaised,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.ring),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: i.name,
                        enabled: !_busy,
                        maxLength: 500,
                        autofocus: i.empty,
                        decoration: sheetInput(hint: 'Nazwa towaru'),
                        onChanged: (_) => _itemsChanged(),
                      ),
                    ),
                    DeleteButton(
                      tooltip: 'Usuń pozycję ${n + 1}',
                      compact: true,
                      onPressed: _busy
                          ? null
                          : () {
                              final removed = _items.removeAt(n);
                              _itemsChanged();
                              WidgetsBinding.instance.addPostFrameCallback((_) => removed.dispose());
                            },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  spacing: 8,
                  children: [
                    Expanded(flex: 3, child: _itemField(i.quantity, 'Ilość', number: true)),
                    Expanded(flex: 3, child: _itemField(i.unit, 'Jedn.')),
                    Expanded(flex: 4, child: _itemField(i.price, 'Cena netto', number: true)),
                    SizedBox(
                      width: 92,
                      child: SheetField(
                        label: 'VAT',
                        child: PanelSelect<String>(
                          initialValue: i.vat,
                          decoration: sheetInput(),
                          items: [
                            for (final r in {...vatRates, i.vat}) DropdownMenuItem(value: r, child: Text(r)),
                          ],
                          onChanged: _busy
                              ? null
                              : (v) {
                                  i.vat = v ?? i.vat;
                                  _itemsChanged();
                                },
                        ),
                      ),
                    ),
                    Container(
                      width: 92,
                      height: 40,
                      alignment: Alignment.centerRight,
                      child: Text(
                        Fmt.price(i.netGrosze),
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodyMedium?.copyWith(fontFeatures: _tabular),
                      ),
                    ),
                    const SizedBox(width: 0),
                  ],
                ),
              ],
            ),
          ),
        ),
      if (_errors['items'] case final error?)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(error, style: text.bodySmall?.copyWith(color: AppColors.error)),
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: _busy ? null : () => setState(() => _items.add(_ItemFields())),
          icon: const Glyph(AppIcons.plus, size: 16),
          label: const Text('Dodaj pozycję'),
        ),
      ),
    ];
  }

  Widget _itemField(TextEditingController c, String label, {bool number = false}) => SheetField(
    label: label,
    child: TextField(
      controller: c,
      enabled: !_busy,
      keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : null,
      inputFormatters: [
        if (number) FilteringTextInputFormatter.allow(RegExp('[0-9,. ]')) else LengthLimitingTextInputFormatter(20),
      ],
      style: number ? const TextStyle(fontFeatures: _tabular) : null,
      decoration: sheetInput(),
      onChanged: (_) => _itemsChanged(),
    ),
  );

  List<Widget> _amountFields() => [
    const SheetHeading('Kwoty'),
    const SizedBox(height: 10),
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Expanded(child: _money('Netto', _net, _netOrVatChanged)),
        Expanded(child: _money('VAT', _vat, _netOrVatChanged)),
        Expanded(child: _money('Brutto', _gross, _grossChanged, error: _errors['gross'])),
      ],
    ),
    if (_items.every((i) => i.empty)) ...[
      const SizedBox(height: 8),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            'Policz ze stawki',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
          for (final percent in const [23, 8, 5])
            ActionChip(label: Text('$percent%'), onPressed: _busy ? null : () => _applyRate(percent)),
        ],
      ),
    ],
  ];

  List<Widget> _paymentFields() => [
    _pair(
      SheetField(
        label: 'Sposób płatności',
        child: PanelSelect<InvoicePayment?>(
          initialValue: _payment,
          decoration: sheetInput(),
          items: [
            const DropdownMenuItem(value: null, child: Text('Nie podano')),
            for (final p in InvoicePayment.values) DropdownMenuItem(value: p, child: Text(p.label)),
          ],
          onChanged: _busy ? null : (v) => setState(() => _payment = v),
        ),
      ),
      _dueField(),
    ),
    const SizedBox(height: 8),
    Align(alignment: Alignment.centerRight, child: _dueChips()),
    if (_payment == InvoicePayment.transfer || _account.text.isNotEmpty) ...[
      const SizedBox(height: 14),
      SheetField(
        label: 'Rachunek do przelewu',
        child: TextField(
          controller: _account,
          enabled: !_busy,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp('[0-9A-Za-z ]')),
            LengthLimitingTextInputFormatter(50),
          ],
          style: const TextStyle(fontFeatures: _tabular),
          decoration: sheetInput(hint: 'Opcjonalnie'),
        ),
      ),
    ],
  ];

  /// Pola, które lokal prowadzi sam także przy fakturze z KSeF: dostawa, notatka i zapłata.
  List<Widget> _ownFields() {
    final text = Theme.of(context).textTheme;
    final docs = [
      for (final d in ref.watch(inventoryDocsProvider(widget.query.restaurantId)).value ?? const <InventoryDoc>[])
        if (d.delivery) d,
    ];
    final today = dateOnly(DateTime.now());
    return [
      if (docs.isNotEmpty) ...[
        SheetField(
          label: 'Dostawa z Inwentaryzacji',
          child: PanelSelect<String?>(
            // Dostawa usunięta z listy albo starsza niż lista: pole pokazuje „Bez dostawy”, a zapis zostawia wybór.
            initialValue: _docId,
            decoration: sheetInput(),
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('Bez dostawy')),
              for (final d in docs)
                DropdownMenuItem<String?>(
                  value: d.id,
                  child: Text(d.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              if (_docId != null && docs.every((d) => d.id != _docId))
                DropdownMenuItem<String?>(
                  value: _docId,
                  child: Text(
                    widget.invoice?.docAt == null
                        ? 'Wybrana dostawa'
                        : 'Dostawa ${invoiceDay(dateOnly(widget.invoice!.docAt!), today)}',
                  ),
                ),
            ],
            onChanged: _busy ? null : (v) => setState(() => _docId = v),
          ),
        ),
        const SizedBox(height: 14),
      ],
      SheetField(
        label: 'Notatka',
        child: TextField(
          controller: _note,
          enabled: !_busy,
          maxLength: 300,
          minLines: 1,
          maxLines: 3,
          decoration: sheetInput(hint: 'Opcjonalnie'),
        ),
      ),
      const SizedBox(height: 14),
      Row(
        children: [
          Switch(
            value: _paidOn != null,
            onChanged: _busy ? null : (v) => setState(() => _paidOn = v ? today : null),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _paidOn == null ? 'Nieopłacona' : 'Opłacona ${invoiceDay(_paidOn!, today)}',
              style: text.titleSmall,
            ),
          ),
          if (_paidOn != null)
            TextButton(
              onPressed: _busy
                  ? null
                  : () async {
                      final picked = await _pickDay(_paidOn!);
                      if (picked != null && mounted) setState(() => _paidOn = picked);
                    },
              child: const Text('Zmień dzień'),
            ),
        ],
      ),
    ];
  }

  // --- Faktura z KSeF --------------------------------------------------------------------------------------------

  Widget _fact(String label, String value, {bool copy = false}) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: copy ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          SizedBox(width: 136, child: Text(label, style: text.bodyMedium?.copyWith(color: AppColors.textMuted))),
          Expanded(
            child: SelectableText(value, style: text.bodyMedium?.copyWith(fontFeatures: _tabular)),
          ),
          if (copy)
            IconButton(
              tooltip: 'Kopiuj',
              visualDensity: VisualDensity.compact,
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: value.replaceAll(' ', '')));
                if (mounted) showMessage(context, 'Skopiowano.');
              },
              icon: const Glyph(AppIcons.copy, size: 16),
            ),
        ],
      ),
    );
  }

  /// „12 3456 7890 …” do czytania i przepisania.
  static String _grouped(String account) {
    final body = account.replaceAll(RegExp(r'\s'), '');
    final letters = RegExp('^[A-Za-z]{2}').stringMatch(body) ?? '';
    final digits = body.substring(letters.length);
    if (digits.length < 6) return body;
    final parts = [digits.substring(0, 2)];
    for (var i = 2; i < digits.length; i += 4) {
      parts.add(digits.substring(i, (i + 4).clamp(0, digits.length)));
    }
    return '${letters.isEmpty ? '' : '$letters '}${parts.join(' ')}';
  }

  Widget _amounts(Invoice i) {
    final text = Theme.of(context).textTheme;
    Widget part(String label, int? grosze, {bool strong = false}) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: text.labelMedium?.copyWith(color: AppColors.textMuted)),
          const SizedBox(height: 2),
          Text(
            grosze == null ? '—' : invoiceMoney(grosze, i.currency),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: (strong ? text.titleMedium : text.bodyLarge)?.copyWith(fontFeatures: _tabular),
          ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.surfaceRaised,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.ring),
      ),
      child: Row(
        children: [part('Netto', i.netGrosze), part('VAT', i.vatGrosze), part('Brutto', i.grossGrosze, strong: true)],
      ),
    );
  }

  List<Widget> _ksefDetails(Invoice i) {
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular);
    final today = dateOnly(DateTime.now());
    return [
      _amounts(i),
      const SizedBox(height: 12),
      _fact('Dostawca', i.supplier),
      if (i.sellerNip != null) _fact('NIP', i.sellerNip!),
      _fact('Numer', i.number),
      if (i.kindLabel != null) _fact('Rodzaj', i.kindLabel!),
      if (i.correctsNumber != null) _fact('Do faktury', i.correctsNumber!),
      _fact('Wystawiona', invoiceDay(i.issuedOn, today)),
      if (i.soldOn != null) _fact('Sprzedaż', invoiceDay(i.soldOn!, today)),
      if (i.payment != null) _fact('Płatność', i.payment!.label),
      if (i.bankAccount != null) _fact('Rachunek', _grouped(i.bankAccount!), copy: true),
      if (i.ksefNumber != null) _fact('Numer KSeF', i.ksefNumber!, copy: true),
      const SizedBox(height: 18),
      SheetHeading('Pozycje', trailing: i.items.isEmpty ? null : '${i.items.length}'),
      const SizedBox(height: 6),
      if (i.items.isEmpty)
        Text(
          i.detailsPending
              ? 'Pozycje dojdą z KSeF przy następnym pobraniu.'
              : 'Na tej fakturze nie ma pozycji do odczytania.',
          style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
        )
      else
        for (final item in i.items)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.ring))),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.name, style: text.bodyMedium),
                      Text(
                        [
                          if (item.before) 'przed korektą',
                          if (item.quantity != null)
                            '${quantityText(item.quantity!)} ${item.unit ?? ''}'.trim(),
                          if (item.price != null) '× ${_unitPrice(item.price!, i.currency)}',
                          if (item.vat != null) 'VAT ${item.vat}',
                        ].join('  '),
                        style: muted,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                if (item.netGrosze ?? item.grossGrosze case final grosze?)
                  Text(
                    invoiceMoney(grosze, i.currency),
                    style: text.bodyMedium?.copyWith(fontFeatures: _tabular),
                  ),
              ],
            ),
          ),
      const SizedBox(height: 18),
      const SheetHeading('Termin i zapłata'),
      const SizedBox(height: 10),
      _dueField(),
      const SizedBox(height: 8),
      _dueChips(),
      const SizedBox(height: 14),
    ];
  }

  /// Cena jednostkowa; w hurcie bywa z ułamkami grosza („0,0375 zł”).
  static String _unitPrice(double price, String currency) {
    final grosze = (price * 100).round();
    return (price * 100 - grosze).abs() < 0.001
        ? invoiceMoney(grosze, currency)
        : '${quantityText(price)} ${currency == 'PLN' ? 'zł' : currency}';
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.invoice;
    return SizedBox(
      width: invoiceSheetWidth,
      child: SideSheetFrame(
        end: true,
        title: i == null ? 'Nowa faktura' : i.supplier,
        subtitle: i == null ? null : ['Faktura ${i.number}', if (_ksef) 'z KSeF', if (i.hidden) 'ukryta'].join(' · '),
        onClose: widget.onClose,
        footer: Row(
          spacing: 8,
          children: [
            if (i != null && i.hidden)
              OutlinedButton(onPressed: _busy ? null : _restore, child: const Text('Przywróć na listę'))
            else if (i != null)
              TextButton(
                onPressed: _busy ? null : _remove,
                style: _ksef ? null : TextButton.styleFrom(foregroundColor: AppColors.error),
                child: Text(_ksef ? 'Ukryj' : 'Usuń'),
              ),
            const Spacer(),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: Text(_busy ? 'Zapisywanie…' : (i == null ? 'Dodaj fakturę' : 'Zapisz')),
            ),
          ],
        ),
        children: [
          if (_ksef) ...[
            ..._ksefDetails(i!),
          ] else ...[
            ..._supplierFields(),
            const SizedBox(height: 22),
            ..._itemFields(),
            const SizedBox(height: 18),
            ..._amountFields(),
            const SizedBox(height: 22),
            const SheetHeading('Płatność'),
            const SizedBox(height: 10),
            ..._paymentFields(),
            const SizedBox(height: 14),
          ],
          ..._ownFields(),
        ],
      ),
    );
  }
}
