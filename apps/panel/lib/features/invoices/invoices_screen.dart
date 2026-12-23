import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/invoices.dart';
import '../../data/providers.dart';
import '../../shared/panel_widgets.dart';
import '../../shared/side_panel.dart';
import 'invoice_sheet.dart';
import 'invoice_text.dart';
import 'ksef_sheet.dart';

const _tabular = [FontFeature.tabularFigures()];

/// Stałe szerokości kolumn; dostawca i numer dzielą resztę.
const _issuedWidth = 96.0;
const _stateWidth = 172.0;
const _amountWidth = 128.0;
const _actionWidth = 88.0;

/// Węższa tabela (najmniejsze okno panelu) nie ma kolumny „Wystawiona”, dzień jest wtedy pod numerem.
const _wideTable = 860.0;

Color invoiceStateColor(InvoiceState state) => switch (state) {
  InvoiceState.paid => TileColors.green,
  InvoiceState.overdue => AppColors.error,
  InvoiceState.refund => TileColors.blue,
  InvoiceState.due => TileColors.amber,
};

AppIconData invoiceStateIcon(InvoiceState state) => switch (state) {
  InvoiceState.paid => AppIcons.checkCircle,
  InvoiceState.overdue => AppIcons.warning,
  InvoiceState.refund => AppIcons.undo,
  InvoiceState.due => AppIcons.hourglass,
};

/// Zamówienia → Faktury (23.12.2026, prośba użytkownika: „»Faktury« z »Inwentaryzacja« przenieś do »Zamówienia« pod
/// »Odbiór«, zrób nowy ekran, gdzie można wpisywać dane (najlepiej, jakbyś od razu to mogła połączyć z KSeF)”; od
/// 20.11.2026 do 23.12.2026 zakładka w Inwentaryzacji). Faktury zakupu od dostawców w układzie jak Pracownicy: po lewej
/// wyszukiwanie, „Nowa faktura”, KSeF i filtry, po prawej kafle i tabela, a faktura (wpisywanie i szczegóły) i połączenie
/// z KSeF w oknie przy prawej krawędzi. Uprawnienie „Edytowanie składników” (`inventory_edit`).
class InvoicesScreen extends ConsumerStatefulWidget {
  const InvoicesScreen({super.key});

  @override
  ConsumerState<InvoicesScreen> createState() => _InvoicesScreenState();
}

class _InvoicesScreenState extends ConsumerState<InvoicesScreen> {
  /// Co jest w oknie z prawej: nowa faktura, KSeF albo numer (id) faktury.
  static const _new = 'nowa';
  static const _ksef = 'ksef';

  final _search = TextEditingController();
  final _states = <InvoiceState>{};
  final _sources = <InvoiceSource>{};
  final _months = <InvoiceMonth>{};
  final _closed = <String>{};
  bool _hidden = false;
  bool _panelOpen = true;
  bool _busy = false;
  bool _syncing = false;
  String? _open;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggle<T>(Set<T> set, T value) => setState(() => set.contains(value) ? set.remove(value) : set.add(value));

  void _show(String? sheet) => setState(() => _open = _open == sheet ? null : sheet);

  Future<void> _togglePaid(InvoicesQuery query, Invoice invoice) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(invoiceRepositoryProvider)
          .setPaid(invoice.id, invoice.paid ? null : dateOnly(DateTime.now()), memberId: query.memberId);
      ref
        ..invalidate(invoicesProvider(query))
        ..invalidate(invoiceDetailsProvider);
      if (mounted) {
        showMessage(
          context,
          invoice.paid ? 'Faktura ${invoice.number} znów jest do zapłaty.' : 'Faktura ${invoice.number} opłacona.',
          tone: invoice.paid ? ToastTone.info : ToastTone.success,
        );
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sync(InvoicesQuery query) async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final result = await ref.read(invoiceRepositoryProvider).sync(query.restaurantId, memberId: query.memberId);
      if (mounted) showMessage(context, ksefSyncText(result), tone: ToastTone.success);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      // Także po błędzie: w bazie jest już jego opis i ewentualna część faktur.
      ref.invalidate(invoicesProvider(query));
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final restaurant = ref.watch(currentRestaurantProvider);
    if (restaurant == null) return const LoadingView();
    final query = (
      restaurantId: restaurant.id,
      memberId: ref.watch(panelMemberProvider.select((m) => m?.dbMemberId)),
    );
    final async = ref.watch(invoicesProvider(query));
    final all = async.value?.invoices ?? const <Invoice>[];
    final ksef = async.value?.ksef ?? const KsefStatus();
    final today = dateOnly(DateTime.now());
    final visible = all.where((i) => !i.hidden).toList();
    final hiddenCount = all.length - visible.length;
    final showHidden = _hidden && hiddenCount > 0;
    final shown = filterInvoices(
      all,
      today: today,
      states: _states,
      sources: _sources,
      months: _months,
      hidden: showHidden,
      query: _search.text,
    );

    final panel = SidePanel(
      header: const PanelTitle(icon: AppIcons.fileText, title: 'Faktury'),
      search: _search,
      searchHint: 'Szukaj faktury',
      onSearch: () => setState(() {}),
      actions: [
        PanelAction(label: 'Nowa faktura', active: _open == _new, onTap: () => _show(_new)),
        if (async.hasValue)
          KsefPanelRow(
            status: ksef,
            syncing: _syncing,
            active: _open == _ksef,
            onOpen: () => _show(_ksef),
            onSync: () => _sync(query),
          ),
      ],
      children: [
        FilterSection(
          title: 'Stan',
          first: true,
          open: !_closed.contains('state'),
          onToggle: () => _toggle(_closed, 'state'),
          options: [
            for (final s in InvoiceState.values)
              if (s != InvoiceState.refund || visible.any((i) => i.state(today) == s))
                (
                  label: switch (s) {
                    InvoiceState.paid => 'Opłacone',
                    _ => s.label,
                  },
                  count: visible.where((i) => i.state(today) == s).length,
                  checked: _states.contains(s),
                  onChanged: (_) => _toggle(_states, s),
                  dot: invoiceStateColor(s),
                ),
          ],
        ),
        FilterSection(
          title: 'Wystawiona',
          open: !_closed.contains('month'),
          onToggle: () => _toggle(_closed, 'month'),
          options: [
            for (final m in InvoiceMonth.values)
              (
                label: m.label,
                count: visible.where((i) => InvoiceMonth.of(i.issuedOn, today) == m).length,
                checked: _months.contains(m),
                onChanged: (_) => _toggle(_months, m),
                dot: null,
              ),
          ],
        ),
        FilterSection(
          title: 'Źródło',
          open: !_closed.contains('source'),
          onToggle: () => _toggle(_closed, 'source'),
          options: [
            for (final s in InvoiceSource.values)
              (
                label: s.label,
                count: visible.where((i) => i.source == s).length,
                checked: _sources.contains(s),
                onChanged: (_) => _toggle(_sources, s),
                dot: null,
              ),
            if (hiddenCount > 0)
              (
                label: 'Ukryte',
                count: hiddenCount,
                checked: showHidden,
                onChanged: (v) => setState(() => _hidden = v),
                dot: null,
              ),
          ],
        ),
      ],
    );

    final content = async.when(
      skipLoadingOnReload: true,
      loading: () => const LoadingView(),
      error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(invoicesProvider(query))),
      data: (_) => all.isEmpty
          ? _Empty(ksef: ksef, onAdd: () => _show(_new), onKsef: () => _show(_ksef))
          : Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 32, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Tiles(totals: invoiceTotals(all, today)),
                  const SizedBox(height: 12),
                  Expanded(
                    child: _InvoicesTable(
                      invoices: shown,
                      today: today,
                      busy: _busy,
                      open: _open,
                      onOpen: (i) => _show(i.id),
                      onTogglePaid: (i) => _togglePaid(query, i),
                    ),
                  ),
                ],
              ),
            ),
    );

    final selected = all.where((i) => i.id == _open).firstOrNull;
    void close() => setState(() => _open = null);
    return SidePanelLayout(
      open: _panelOpen,
      onToggle: () => setState(() => _panelOpen = !_panelOpen),
      panel: panel,
      content: content,
      endSheet: switch (_open) {
        _ksef => KsefSheet(
          key: const ValueKey('ksef'),
          query: query,
          status: ksef,
          syncing: _syncing,
          onSync: () => _sync(query),
          onClose: close,
        ),
        _new => InvoiceSheet(key: const ValueKey('nowa faktura'), query: query, known: all, onClose: close),
        _ when selected != null => InvoiceSheet(
          key: ValueKey('faktura ${selected.id}'),
          query: query,
          known: all,
          invoice: selected,
          onClose: close,
        ),
        _ => null,
      },
    );
  }
}

/// Lokal bez żadnej faktury: wpisać pierwszą albo połączyć KSeF.
class _Empty extends StatelessWidget {
  const _Empty({required this.ksef, required this.onAdd, required this.onKsef});

  final KsefStatus ksef;
  final VoidCallback onAdd;
  final VoidCallback onKsef;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            children: [
              Glyph(AppIcons.fileText.duotone, size: 44, color: AppColors.textMuted),
              const SizedBox(height: 16),
              Text('Nie ma jeszcze faktur', style: text.titleMedium, textAlign: TextAlign.center),
              const SizedBox(height: 6),
              Text(
                ksef.connected
                    ? 'KSeF jest połączony i nowe faktury od dostawców pojawią się tutaj same. Możesz też wpisać fakturę '
                          'ręcznie.'
                    : 'Połącz KSeF, a faktury od dostawców pojawią się tutaj same, albo wpisz fakturę ręcznie. Panel '
                          'pokaże, które są do zapłaty i które po terminie.',
                style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  if (!ksef.connected) FilledButton(onPressed: onKsef, child: const Text('Połącz z KSeF')),
                  if (ksef.connected)
                    FilledButton(onPressed: onAdd, child: const Text('Wpisz fakturę'))
                  else
                    OutlinedButton(onPressed: onAdd, child: const Text('Wpisz fakturę')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tiles extends StatelessWidget {
  const _Tiles({required this.totals});

  final InvoiceTotals totals;

  @override
  Widget build(BuildContext context) {
    final t = totals;
    String hint(InvoiceSum s) => s.count == 0 ? 'brak' : invoicesText(s.count);
    return Row(
      spacing: 14,
      children: [
        Expanded(
          child: StatTile(
            label: 'Do zapłaty',
            value: Fmt.price(t.due.grosze),
            hint: [hint(t.due), if (t.foreign > 0) 'bez ${t.foreign} w walucie'].join(' · '),
            icon: AppIcons.hourglass,
            color: TileColors.amber,
          ),
        ),
        Expanded(
          child: StatTile(
            label: 'Po terminie',
            value: Fmt.price(t.overdue.grosze),
            hint: hint(t.overdue),
            icon: AppIcons.warning,
            color: AppColors.error,
          ),
        ),
        Expanded(
          child: StatTile(
            label: 'W ciągu 7 dni',
            value: Fmt.price(t.week.grosze),
            hint: hint(t.week),
            icon: AppIcons.calendar,
            color: TileColors.blue,
          ),
        ),
        Expanded(
          child: StatTile(
            label: 'Ten miesiąc',
            value: Fmt.price(t.month.grosze),
            hint: t.month.count == 0 || t.monthNet == null ? hint(t.month) : 'netto ${Fmt.price(t.monthNet!)}',
            icon: AppIcons.fileText,
            color: TileColors.green,
          ),
        ),
      ],
    );
  }
}

class _InvoicesTable extends StatelessWidget {
  const _InvoicesTable({
    required this.invoices,
    required this.today,
    required this.busy,
    required this.open,
    required this.onOpen,
    required this.onTogglePaid,
  });

  final List<Invoice> invoices;
  final DateTime today;
  final bool busy;
  final String? open;
  final ValueChanged<Invoice> onOpen;
  final ValueChanged<Invoice> onTogglePaid;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) => _table(context, box.maxWidth >= _wideTable));
  }

  Widget _table(BuildContext context, bool wide) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 40,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                tableHead(context, 'Dostawca', 5),
                tableHead(context, 'Numer', 4),
                if (wide) tableHead(context, 'Wystawiona', 0, width: _issuedWidth),
                tableHead(context, 'Stan i termin', 0, width: _stateWidth),
                tableHead(context, 'Brutto', 0, width: _amountWidth, align: TextAlign.right),
                const SizedBox(width: _actionWidth),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: AppColors.ring),
        Expanded(
          child: invoices.isEmpty
              ? Center(
                  child: Text(
                    'Żadna faktura nie pasuje do filtrów.',
                    style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: invoices.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: AppColors.ring),
                  itemBuilder: (_, i) => _InvoiceRow(
                    invoice: invoices[i],
                    today: today,
                    busy: busy,
                    wide: wide,
                    selected: invoices[i].id == open,
                    onTap: () => onOpen(invoices[i]),
                    onTogglePaid: () => onTogglePaid(invoices[i]),
                  ),
                ),
        ),
      ],
    );
  }
}

class _InvoiceRow extends StatelessWidget {
  const _InvoiceRow({
    required this.invoice,
    required this.today,
    required this.busy,
    required this.wide,
    required this.selected,
    required this.onTap,
    required this.onTogglePaid,
  });

  final Invoice invoice;
  final DateTime today;
  final bool busy;
  final bool wide;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onTogglePaid;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular);
    final i = invoice;
    final state = i.state(today);
    // Druga linia pod dostawcą: notatka, a bez niej dostawa albo NIP.
    final under =
        i.note ??
        (i.docAt != null ? 'dostawa ${invoiceDay(dateOnly(i.docAt!), today)}' : null) ??
        (i.sellerNip == null ? null : 'NIP ${i.sellerNip}');
    return Material(
      color: selected ? AppColors.accentTint : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        hoverColor: AppColors.surfaceRaised,
        splashColor: Colors.transparent,
        child: SizedBox(
          height: 60,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(i.supplier, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleSmall),
                        if (under != null)
                          Text(under, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  flex: 4,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Tooltip(
                          message: i.number,
                          child: Text(i.number, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyMedium),
                        ),
                        if (i.fromKsef || !wide)
                          Text.rich(
                            TextSpan(
                              children: [
                                if (i.fromKsef)
                                  TextSpan(
                                    text: ['KSeF', ?i.kindLabel].join(' · '),
                                    style: TextStyle(color: AppColors.accent),
                                  ),
                                if (i.fromKsef && !wide) const TextSpan(text: ' · '),
                                if (!wide) TextSpan(text: invoiceDay(i.issuedOn, today)),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: muted,
                          ),
                      ],
                    ),
                  ),
                ),
                if (wide)
                  SizedBox(
                    width: _issuedWidth,
                    child: Text(
                      invoiceDay(i.issuedOn, today),
                      style: text.bodyMedium?.copyWith(fontFeatures: _tabular),
                    ),
                  ),
                SizedBox(
                  width: _stateWidth,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 3,
                    children: [
                      StatusChip(
                        label: state.label,
                        icon: invoiceStateIcon(state),
                        color: invoiceStateColor(state),
                      ),
                      Text(
                        [
                          if (!i.paid && i.dueOn != null) invoiceDay(i.dueOn!, today),
                          invoiceDueText(i, today),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: muted?.copyWith(color: state == InvoiceState.overdue ? AppColors.error : null),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: _amountWidth,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        invoiceMoney(i.grossGrosze, i.currency),
                        maxLines: 1,
                        style: text.titleSmall?.copyWith(fontFeatures: _tabular),
                      ),
                      if (i.netGrosze != null)
                        Text('netto ${invoiceMoney(i.netGrosze!, i.currency)}', maxLines: 1, style: muted),
                    ],
                  ),
                ),
                SizedBox(
                  width: _actionWidth,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: i.hidden
                        ? Text('Ukryta', style: muted)
                        : TextButton(
                            onPressed: busy ? null : onTogglePaid,
                            child: Text(i.paid ? 'Cofnij' : (state == InvoiceState.refund ? 'Rozlicz' : 'Opłać')),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
