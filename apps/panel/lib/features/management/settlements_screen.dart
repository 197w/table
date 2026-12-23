import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/waiter_settlements.dart';
import '../../shared/panel_widgets.dart';
import '../../shared/side_panel.dart';
import 'waiter_settlements_view.dart';

const _tabular = [FontFeature.tabularFigures()];
const _paidColor = Color(0xFF2FB673);
const _unpaidColor = Color(0xFFE0A21B);

/// Stałe szerokości wąskich kolumn; zamówienia, adresy, dostawca, auto i płatność dzielą resztę.
const _whenWidth = 96.0;
const _amountWidth = 104.0;

/// Wysokość jednej linii w komórce: zamówienia kursu stoją w kolumnach równo pod sobą.
const _lineHeight = 24.0;

/// Kto się rozlicza (21.12.2026, prośba użytkownika: „Rozliczenia dostawców zmień na Rozliczenia i mają tam być
/// Dostawcy i Kelnerzy”).
enum SettlementTab { couriers, waiters }

/// Okres rozliczeń.
enum SettlementPeriod {
  today('Dziś'),
  yesterday('Wczoraj'),
  week('7 dni'),
  month('Ten miesiąc'),
  lastMonth('Zeszły miesiąc');

  const SettlementPeriod(this.label);
  final String label;

  /// Dni lokalu od–do włącznie, licząc od [today] (dzień lokalu z godziną zamknięcia dnia).
  (DateTime, DateTime) range(DateTime today) => switch (this) {
    SettlementPeriod.today => (today, today),
    SettlementPeriod.yesterday => (
      DateTime(today.year, today.month, today.day - 1),
      DateTime(today.year, today.month, today.day - 1),
    ),
    SettlementPeriod.week => (DateTime(today.year, today.month, today.day - 6), today),
    SettlementPeriod.month => (DateTime(today.year, today.month), today),
    // Dzień 0 miesiąca to ostatni dzień poprzedniego.
    SettlementPeriod.lastMonth => (DateTime(today.year, today.month - 1), DateTime(today.year, today.month, 0)),
  };
}

/// Kursy po filtrach: dostawcy (klucz '-' to kurs bez dostawcy), opłacenie i wyszukiwanie.
List<CourierRun> filterRuns(
  List<CourierRun> runs, {
  Set<String> couriers = const {},
  Set<bool> paid = const {},
  String query = '',
}) {
  final q = query.trim().toLowerCase();
  bool hit(CourierRun r) =>
      q.isEmpty ||
      (r.courierName?.toLowerCase().contains(q) ?? false) ||
      (r.vehicleLabel?.toLowerCase().contains(q) ?? false) ||
      r.orders.any(
        (o) =>
            '#${o.number}'.contains(q) ||
            '${o.number}' == q ||
            (o.address?.toLowerCase().contains(q) ?? false) ||
            (o.customer?.toLowerCase().contains(q) ?? false),
      );
  return [
    for (final r in runs)
      if ((couriers.isEmpty || couriers.contains(r.courierId ?? '-')) &&
          (paid.isEmpty || paid.contains(r.paid)) &&
          hit(r))
        r,
  ];
}

/// Sumy kursów po filtrach.
typedef SettlementTotals = ({
  int paidGrosze,
  int paidRuns,
  int unpaidGrosze,
  int unpaidRuns,
  int cashGrosze,
  int cashRuns,
  int cardGrosze,
  int cardRuns,
  int orders,
});

/// Opłacone z góry i nieopłacone, a nieopłacone osobno: gotówką i kartą u dostawcy (02.12.2026, prośba
/// użytkownika: „obok sumy opłaconych z góry suma opłaconych gotówką i suma opłaconych kartą osobno”).
SettlementTotals settlementTotals(List<CourierRun> runs) {
  var paid = 0, paidRuns = 0, unpaid = 0, unpaidRuns = 0, cash = 0, cashRuns = 0, card = 0, cardRuns = 0, orders = 0;
  for (final r in runs) {
    orders += r.orders.length;
    if (r.paid) {
      paid += r.totalGrosze;
      paidRuns++;
    } else {
      unpaid += r.totalGrosze;
      unpaidRuns++;
    }
    for (final o in r.orders) {
      if (o.paid) continue;
      if (o.paymentChoice == 'cash') {
        cash += o.totalGrosze;
        cashRuns++;
      } else if (o.paymentChoice == 'card_on_delivery') {
        card += o.totalGrosze;
        cardRuns++;
      }
    }
  }
  return (
    paidGrosze: paid,
    paidRuns: paidRuns,
    unpaidGrosze: unpaid,
    unpaidRuns: unpaidRuns,
    cashGrosze: cash,
    cashRuns: cashRuns,
    cardGrosze: card,
    cardRuns: cardRuns,
    orders: orders,
  );
}

/// Management → Rozliczenia z zakładkami Dostawcy i Kelnerzy (21.12.2026; wcześniej same Rozliczenia dostawców).
/// Kelnerzy: zamknięte rachunki każdej osoby ([WaitersTable], [WaiterSheet]) według ustawienia „Rozliczenie kelnerów”.
/// Dostawcy (20.11.2026, prośba użytkownika): wszystkie kursy dostawców z numerami
/// zamówień, opłaceniem, adresami, dostawcą i autem, w układzie jak Pracownicy: po lewej panel z wyszukiwaniem
/// i filtrami (dostawcy, opłacone / nieopłacone), po prawej tabela, na dole suma kursów opłaconych. Opłacone to
/// zamówienia opłacone z góry (karta online, opłacone wcześniej); gotówka i karta u dostawcy są nieopłacone
/// z napisem „gotówka” albo „karta”, a suma opłaconych liczy tylko opłacone z góry (02.12.2026).
/// Uprawnienie „Podsumowanie dnia”.
class SettlementsScreen extends ConsumerStatefulWidget {
  const SettlementsScreen({super.key});

  @override
  ConsumerState<SettlementsScreen> createState() => _SettlementsScreenState();
}

class _SettlementsScreenState extends ConsumerState<SettlementsScreen> {
  final _search = TextEditingController();
  final _couriers = <String>{};
  final _paid = <bool>{};
  final _closed = <String>{};
  // Domyślnie dziś (02.12.2026, prośba użytkownika).
  SettlementPeriod _period = SettlementPeriod.today;
  bool _panelOpen = true;
  SettlementTab _tab = SettlementTab.couriers;

  /// Kelnerzy: filtr osób i osoba w oknie z prawej (`WaiterSettlement.key`).
  final _waiters = <String>{};
  String? _openWaiter;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggle<T>(Set<T> set, T value) => setState(() => set.contains(value) ? set.remove(value) : set.add(value));

  void _setTab(SettlementTab tab) {
    if (tab == _tab) return;
    setState(() {
      _tab = tab;
      _openWaiter = null;
      _search.clear();
    });
  }

  Widget get _tabs => PanelTabs<SettlementTab>(
    options: const [
      (SettlementTab.couriers, 'Dostawcy', AppIcons.moped),
      (SettlementTab.waiters, 'Kelnerzy', AppIcons.callBell),
    ],
    selected: _tab,
    onChanged: _setTab,
  );

  String _periodText(DateTime from, DateTime to) =>
      from == to ? Fmt.dayShort(from) : '${Fmt.dayShort(from)} – ${Fmt.dayShort(to)}';

  /// Okres nad tabelą i dni po prawej, wspólne dla obu zakładek.
  Widget _periodRow(DateTime from, DateTime to, {String? note}) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 16, 32, 0),
    child: Row(
      children: [
        SegmentedTabs<SettlementPeriod>(
          options: [for (final p in SettlementPeriod.values) (p, p.label)],
          selected: _period,
          onChanged: (p) => setState(() => _period = p),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Text(
            [?note, _periodText(from, to)].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final restaurant = ref.watch(currentRestaurantProvider);
    if (restaurant == null) return const LoadingView();
    final (from, to) = _period.range(ref.watch(businessDayProvider(restaurant.id).select((d) => d.openDay)));
    final query = (restaurantId: restaurant.id, from: from, to: to);
    return _tab == SettlementTab.couriers ? _couriersView(query) : _waitersView(query);
  }

  Widget _waitersView(SettlementQuery query) {
    final async = ref.watch(waiterSettlementsProvider(query));
    final bills = async.value?.bills ?? const <WaiterBill>[];
    final mode = async.value?.mode ?? WaiterSettlementMode.live;
    final everyone = WaiterSettlement.group(bills);
    final shown = WaiterSettlement.group(filterWaiterBills(bills, members: _waiters, query: _search.text));
    final open = shown.where((w) => w.key == _openWaiter).firstOrNull;
    return SidePanelLayout(
      open: _panelOpen,
      onToggle: () => setState(() => _panelOpen = !_panelOpen),
      panel: SidePanel(
        header: _tabs,
        search: _search,
        searchHint: 'Szukaj kelnera albo stolika',
        onSearch: () => setState(() {}),
        children: [
          FilterSection(
            title: 'Kelner',
            first: true,
            open: !_closed.contains('waiter'),
            onToggle: () => _toggle(_closed, 'waiter'),
            options: [
              for (final w in everyone)
                (
                  label: w.name,
                  count: w.bills.length,
                  checked: _waiters.contains(w.key),
                  onChanged: (_) => _toggle(_waiters, w.key),
                  dot: null,
                ),
            ],
          ),
        ],
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _periodRow(
            query.from,
            query.to,
            note: async.hasValue ? 'Rozliczenie ${mode.label.toLowerCase()}' : null,
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 32, 0),
              child: async.when(
                skipLoadingOnReload: true,
                loading: () => const LoadingView(),
                error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(waiterSettlementsProvider(query))),
                data: (_) => WaitersTable(
                  mode: mode,
                  waiters: shown,
                  empty: bills.isEmpty,
                  openKey: open?.key,
                  onOpen: (w) => setState(() => _openWaiter = w.key == _openWaiter ? null : w.key),
                ),
              ),
            ),
          ),
          waiterTotalsBar(mode: mode, waiters: async.hasValue ? shown : null),
        ],
      ),
      endSheet: open == null
          ? null
          : WaiterSheet(
              key: ValueKey('kelner ${open.key}'),
              mode: mode,
              waiter: open,
              period: _periodText(query.from, query.to),
              onClose: () => setState(() => _openWaiter = null),
            ),
    );
  }

  Widget _couriersView(SettlementQuery query) {
    final async = ref.watch(courierSettlementsProvider(query));
    final runs = CourierRun.group(async.value ?? const <SettlementOrder>[]);
    final shown = filterRuns(runs, couriers: _couriers, paid: _paid, query: _search.text);
    final totals = settlementTotals(shown);

    // Dostawcy z kursów okresu (kurs bez dostawcy czeka na wolnego), z liczbą kursów.
    final names = <String, String>{};
    final counts = <String, int>{};
    for (final r in runs) {
      final id = r.courierId ?? '-';
      names[id] = r.courierName ?? 'Bez dostawcy';
      counts[id] = (counts[id] ?? 0) + 1;
    }
    final courierIds = names.keys.toList()
      ..sort((a, b) {
        if (a == '-') return 1;
        if (b == '-') return -1;
        return names[a]!.toLowerCase().compareTo(names[b]!.toLowerCase());
      });

    final panel = SidePanel(
      header: _tabs,
      search: _search,
      searchHint: 'Szukaj kursu',
      onSearch: () => setState(() {}),
      children: [
        FilterSection(
          title: 'Dostawca',
          first: true,
          open: !_closed.contains('courier'),
          onToggle: () => _toggle(_closed, 'courier'),
          options: [
            for (final id in courierIds)
              (
                label: names[id]!,
                count: counts[id]!,
                checked: _couriers.contains(id),
                onChanged: (_) => _toggle(_couriers, id),
                dot: null,
              ),
          ],
        ),
        FilterSection(
          title: 'Opłacenie',
          open: !_closed.contains('paid'),
          onToggle: () => _toggle(_closed, 'paid'),
          options: [
            (
              label: 'Opłacone',
              count: runs.where((r) => r.paid).length,
              checked: _paid.contains(true),
              onChanged: (_) => _toggle(_paid, true),
              dot: _paidColor,
            ),
            (
              label: 'Nieopłacone',
              count: runs.where((r) => !r.paid).length,
              checked: _paid.contains(false),
              onChanged: (_) => _toggle(_paid, false),
              dot: _unpaidColor,
            ),
          ],
        ),
      ],
    );

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _periodRow(query.from, query.to),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 32, 0),
            child: async.when(
              skipLoadingOnReload: true,
              loading: () => const LoadingView(),
              error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(courierSettlementsProvider(query))),
              data: (_) => _RunsTable(runs: shown, empty: runs.isEmpty),
            ),
          ),
        ),
        _totalsBar(async.hasValue ? totals : null),
      ],
    );

    return SidePanelLayout(
      open: _panelOpen,
      onToggle: () => setState(() => _panelOpen = !_panelOpen),
      panel: panel,
      content: content,
    );
  }
}

/// Kursy jako tabela: kiedy, zamówienia, adresy, dostawca, auto, płatność i kwota.
class _RunsTable extends StatelessWidget {
  const _RunsTable({required this.runs, required this.empty});

  final List<CourierRun> runs;

  /// W okresie nie było żadnego kursu (inaczej filtry nic nie zostawiły).
  final bool empty;

  @override
  Widget build(BuildContext context) {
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
                tableHead(context, 'Kiedy', 0, width: _whenWidth),
                tableHead(context, 'Zamówienia', 3),
                tableHead(context, 'Adres', 4),
                tableHead(context, 'Dostawca', 3),
                tableHead(context, 'Auto', 4),
                tableHead(context, 'Płatność', 4),
                tableHead(context, 'Kwota', 0, width: _amountWidth, align: TextAlign.right),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: AppColors.ring),
        Expanded(
          child: runs.isEmpty
              ? Center(
                  child: Text(
                    empty
                        ? 'W tym okresie nie było kursów dostawców.'
                        : 'Nic nie znaleziono. Zmień wyszukiwanie albo filtry po lewej.',
                    style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                  ),
                )
              : ListView.separated(
                  itemCount: runs.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: AppColors.ring),
                  itemBuilder: (_, i) => _RunRow(run: runs[i]),
                ),
        ),
      ],
    );
  }
}

/// Jedna linia komórki: stała wysokość, żeby zamówienia kursu stały równo w kolumnach.
Widget _line(Widget child) => SizedBox(height: _lineHeight, child: Align(alignment: Alignment.centerLeft, child: child));

class _RunRow extends StatelessWidget {
  const _RunRow({required this.run});

  final CourierRun run;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular);
    final body = text.bodyMedium?.copyWith(fontFeatures: _tabular);
    final at = run.at.toLocal();

    Widget lines(List<Widget> children, {CrossAxisAlignment align = CrossAxisAlignment.start}) =>
        Column(crossAxisAlignment: align, children: children);
    Text one(String value, {TextStyle? style, TextAlign align = TextAlign.left}) =>
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: align, style: style ?? body);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: _whenWidth,
            child: lines([
              _line(one(Fmt.dayShort(at))),
              _line(one(Fmt.time(at), style: muted)),
            ]),
          ),
          Expanded(
            flex: 3,
            child: lines([
              for (final o in run.orders)
                _line(
                  one(
                    [
                      '#${o.number}',
                      ?o.customer,
                      if (run.joinedWith.isNotEmpty) 'kurs z ${run.joinedWith.map((n) => '#$n').join(', ')}',
                    ].join(' · '),
                  ),
                ),
            ]),
          ),
          Expanded(
            flex: 4,
            child: lines([
              for (final o in run.orders) _line(Tooltip(message: o.address ?? '', child: one(o.address ?? '—'))),
            ]),
          ),
          Expanded(
            flex: 3,
            child: lines([
              _line(one(run.courierName ?? 'Bez dostawcy', style: run.courierName == null ? muted : body)),
              if (!run.delivered) _line(one('Jeszcze w drodze', style: muted?.copyWith(color: _unpaidColor))),
            ]),
          ),
          Expanded(
            flex: 4,
            child: lines([_line(one(run.vehicleLabel ?? '—', style: run.vehicleLabel == null ? muted : body))]),
          ),
          Expanded(
            flex: 4,
            child: lines([
              for (final o in run.orders)
                _line(
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(color: o.paid ? _paidColor : _unpaidColor, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        o.paid ? 'Opłacone' : 'Nieopłacone · ${o.unpaidMethod ?? '—'}',
                        style: text.bodyMedium?.copyWith(
                          color: o.paid ? _paidColor : _unpaidColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (o.paid) ...[
                        const SizedBox(width: 6),
                        Flexible(child: one(o.paymentShort, style: muted)),
                      ],
                    ],
                  ),
                ),
            ]),
          ),
          SizedBox(
            width: _amountWidth,
            child: lines(
              [
                for (final o in run.orders)
                  _line(one(Fmt.price(o.totalGrosze), style: run.orders.length > 1 ? muted : body, align: TextAlign.right)),
                if (run.orders.length > 1)
                  _line(
                    one(
                      Fmt.price(run.totalGrosze),
                      style: body?.copyWith(fontWeight: FontWeight.w600),
                      align: TextAlign.right,
                    ),
                  ),
              ],
              align: CrossAxisAlignment.end,
            ),
          ),
        ],
      ),
    );
  }
}

/// Na dole: sumy kursów po filtrach: opłaconych gotówką i kartą u dostawców (do rozliczenia z nimi) oraz opłaconych
/// z góry.
SettlementBar _totalsBar(SettlementTotals? totals) {
  String runs(int n) {
    if (n == 1) return '1 kurs';
    final mod10 = n % 10;
    final mod100 = n % 100;
    if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) return '$n kursy';
    return '$n kursów';
  }

  return SettlementBar(
    view: SettlementTab.couriers,
    summary: totals == null ? '' : '${runs(totals.paidRuns + totals.unpaidRuns)} · ${totals.orders} zam.',
    sums: totals == null
        ? null
        : [
            (
              label: 'Suma kursów opłaconych gotówką',
              grosze: totals.cashGrosze,
              hint: runs(totals.cashRuns),
              color: _unpaidColor,
            ),
            (
              label: 'Suma kursów opłaconych kartą',
              grosze: totals.cardGrosze,
              hint: runs(totals.cardRuns),
              color: _unpaidColor,
            ),
            (
              label: 'Suma kursów opłaconych z góry',
              grosze: totals.paidGrosze,
              hint: runs(totals.paidRuns),
              color: _paidColor,
            ),
          ],
  );
}
