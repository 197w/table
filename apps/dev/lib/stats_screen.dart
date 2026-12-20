import 'dart:async';
import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/shared/panel_select.dart';
import 'package:table_panel/shared/panel_widgets.dart';
import 'package:table_panel/shared/side_panel.dart';

import 'data.dart';
import 'ui.dart';

/// Statystyki (0120, 17.12.2026, prośba użytkownika: „dodaj nową zakładkę »Statystyki« – główne statystyki mają opierać
/// się na całym Table, czyli bardzo obszerne informacje na temat pieniędzy, które wydajemy albo otrzymujemy, jakieś
/// średnie itd., druga zakładka będzie natomiast o lokalach: tam będziemy mogli sprawdzić np. ile dzisiaj wszystkie
/// lokale zarobiły, ile ich jest itd.”). Układ jak Statystyki w panelu: po lewej panel z zakładkami Table i Lokale.
///
/// Table (uprawnienie „Finanse Table”): Table nie ma jeszcze płatności online, więc pieniądze to księga wpisów
/// zespołu (`dev_finances`): przychody i koszty netto z VAT, jednorazowe albo stałe co miesiąc (abonamenty, pensje),
/// z kategorią i opcjonalnie lokalem. Do tego plan Pro z bazy: lokale z Pro × 1000 zł netto i czekające zamówienia.
/// Lokale (uprawnienie „Statystyki lokali”, `dev_restaurant_stats`): liczby lokali i obrót wszystkich lokali dziś,
/// w 7, 30 albo 90 dniach (opłacone zamówienia, suma pozycji bez anulowanych), rezerwacje, opinie, najlepsze lokale
/// i miasta. Lokale przykładowe liczą się tylko po zaznaczeniu.
class TableStatsScreen extends StatefulWidget {
  const TableStatsScreen({super.key, required this.repository});

  final DevRepository repository;

  @override
  State<TableStatsScreen> createState() => _TableStatsScreenState();
}

enum _View { table, restaurants }

/// Okres finansów; bieżące okresy kończą się dziś.
enum _Period {
  month('Ten miesiąc'),
  lastMonth('Zeszły miesiąc'),
  quarter('3 miesiące'),
  year('Ten rok'),
  last12('12 miesięcy');

  const _Period(this.label);

  final String label;

  (DateTime, DateTime) range(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    return switch (this) {
      _Period.month => (DateTime(now.year, now.month), today),
      _Period.lastMonth => (DateTime(now.year, now.month - 1), DateTime(now.year, now.month, 0)),
      _Period.quarter => (DateTime(now.year, now.month - 2), today),
      _Period.year => (DateTime(now.year), today),
      _Period.last12 => (DateTime(now.year, now.month - 11), today),
    };
  }
}

const _tabular = [FontFeature.tabularFigures()];
const _incomeColor = TileColors.green;
const _expenseColor = TileColors.rose;

String _money(int grosze) => Fmt.price(grosze);

/// Kwota ze znakiem: przychód „+”, koszt „−”.
String _signed(FinanceKind kind, int grosze) => '${kind == FinanceKind.income ? '+' : '−'}${_money(grosze)}';

/// Krótko na osi wykresu: „12 tys.”, „1,2 mln”.
String _short(int grosze) => NumberFormat.compact(locale: 'pl_PL').format(grosze / 100);

String _day(DateTime d) => DateFormat('d.MM.y', 'pl_PL').format(d);

String _percent(double v) => '${NumberFormat('0.#', 'pl_PL').format(v * 100)}%';

class _TableStatsScreenState extends State<TableStatsScreen> {
  final _search = TextEditingController();
  _View? _view;
  bool _panelOpen = true;

  // Table
  _Period _period = _Period.month;
  DevFinances? _fin;
  Object? _finError;
  int _finSeq = 0;
  final Set<FinanceKind> _kindFilter = {};
  final Set<bool> _recurringFilter = {};
  final Set<String> _categoryFilter = {};
  final Set<String> _closed = {};

  /// Okno wpisu: nowy ([_adding]) albo zmieniany ([_editId]).
  bool _adding = false;
  String? _editId;

  // Lokale
  int _days = 1;
  bool _examples = false;
  DevRestaurantStats? _stats;
  Object? _statsError;
  int _statsSeq = 0;

  DevRepository get _repo => widget.repository;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<_View> _views(BuildContext context) => [
    if (DevAccess.can(context, DevPermission.finances)) _View.table,
    if (DevAccess.can(context, DevPermission.stats)) _View.restaurants,
  ];

  Future<void> _loadFinances() async {
    final seq = ++_finSeq;
    setState(() => _finError = null);
    final (from, to) = _period.range(DateTime.now());
    try {
      final fin = await _repo.finances(from, to);
      if (mounted && seq == _finSeq) setState(() => _fin = fin);
    } catch (e) {
      if (mounted && seq == _finSeq) setState(() => _finError = e);
    }
  }

  Future<void> _loadStats() async {
    final seq = ++_statsSeq;
    setState(() => _statsError = null);
    try {
      final stats = await _repo.restaurantStats(_days, examples: _examples);
      if (mounted && seq == _statsSeq) setState(() => _stats = stats);
    } catch (e) {
      if (mounted && seq == _statsSeq) setState(() => _statsError = e);
    }
  }

  /// Pierwsze dane zakładki pobierają się przy pierwszym jej pokazaniu.
  void _ensureLoaded(_View view) {
    if (view == _View.table && _fin == null && _finError == null && _finSeq == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadFinances());
    }
    if (view == _View.restaurants && _stats == null && _statsError == null && _statsSeq == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadStats());
    }
  }

  void _toggle<T>(Set<T> set, T value, bool on) => setState(() => on ? set.add(value) : set.remove(value));

  void _toggleSection(String key) => setState(() => _closed.contains(key) ? _closed.remove(key) : _closed.add(key));

  bool _matches(FinanceEntry e) {
    final q = foldText(_search.text.trim());
    if (q.isNotEmpty && ![e.title, e.category, ?e.restaurant, ?e.note].any((v) => foldText(v).contains(q))) {
      return false;
    }
    if (_kindFilter.isNotEmpty && !_kindFilter.contains(e.kind)) return false;
    if (_recurringFilter.isNotEmpty && !_recurringFilter.contains(e.recurring)) return false;
    if (_categoryFilter.isNotEmpty && !_categoryFilter.contains(e.category)) return false;
    return true;
  }

  bool get _filtered =>
      _search.text.trim().isNotEmpty || _kindFilter.isNotEmpty || _recurringFilter.isNotEmpty || _categoryFilter.isNotEmpty;

  void _saved(String message) {
    showMessage(context, message, tone: ToastTone.success);
    setState(() {
      _adding = false;
      _editId = null;
    });
    _loadFinances();
  }

  @override
  Widget build(BuildContext context) {
    final views = _views(context);
    if (views.isEmpty) {
      return const MessageView(icon: AppIcons.lock, title: 'Brak dostępu', message: 'Twoje stanowisko nie ma statystyk.');
    }
    final view = views.contains(_view) ? _view! : views.first;
    _ensureLoaded(view);

    final fin = _fin;
    final entries = fin?.entries ?? const <FinanceEntry>[];
    final shown = [for (final e in entries) if (_matches(e)) e];
    int count(bool Function(FinanceEntry e) test) => entries.where(test).length;
    final categories = {for (final e in entries) e.category}.toList()..sort();

    final tableFilters = [
      FilterSection(
        title: 'Rodzaj',
        first: true,
        open: !_closed.contains('kind'),
        onToggle: () => _toggleSection('kind'),
        options: [
          for (final k in FinanceKind.values)
            (
              label: k == FinanceKind.income ? 'Przychody' : 'Koszty',
              count: count((e) => e.kind == k),
              checked: _kindFilter.contains(k),
              onChanged: (on) => _toggle(_kindFilter, k, on),
              dot: k == FinanceKind.income ? _incomeColor : _expenseColor,
            ),
        ],
      ),
      FilterSection(
        title: 'Powtarzanie',
        open: !_closed.contains('recurring'),
        onToggle: () => _toggleSection('recurring'),
        options: [
          for (final r in const [true, false])
            (
              label: r ? 'Co miesiąc' : 'Jednorazowe',
              count: count((e) => e.recurring == r),
              checked: _recurringFilter.contains(r),
              onChanged: (on) => _toggle(_recurringFilter, r, on),
              dot: null,
            ),
        ],
      ),
      if (categories.isNotEmpty)
        FilterSection(
          title: 'Kategoria',
          open: !_closed.contains('category'),
          onToggle: () => _toggleSection('category'),
          options: [
            for (final c in categories)
              (
                label: c,
                count: count((e) => e.category == c),
                checked: _categoryFilter.contains(c),
                onChanged: (on) => _toggle(_categoryFilter, c, on),
                dot: null,
              ),
          ],
        ),
    ];

    final options = [
      for (final v in views)
        switch (v) {
          _View.table => (v, 'Table', AppIcons.coins),
          _View.restaurants => (v, 'Lokale', AppIcons.storefront),
        },
    ];
    final panel = SidePanel(
      header: options.length > 1
          ? PanelTabs<_View>(
              options: options,
              selected: view,
              onChanged: (v) => setState(() {
                _view = v;
                _search.clear();
                _adding = false;
                _editId = null;
              }),
            )
          : PanelTitle(icon: options.first.$3, title: options.first.$2),
      search: view == _View.table ? _search : null,
      searchHint: 'Szukaj wpisu',
      onSearch: () => setState(() {}),
      actions: [
        if (view == _View.table)
          PanelAction(
            label: 'Dodaj wpis',
            active: _adding,
            onTap: () => setState(() {
              _adding = true;
              _editId = null;
            }),
          ),
      ],
      children: view == _View.table
          ? tableFilters
          : [
              FilterSection(
                title: 'Lokale',
                first: true,
                open: !_closed.contains('examples'),
                onToggle: () => _toggleSection('examples'),
                options: [
                  (
                    label: 'Licz lokale przykładowe',
                    count: _stats?.examples ?? 0,
                    checked: _examples,
                    onChanged: (on) {
                      setState(() => _examples = on);
                      _loadStats();
                    },
                    dot: null,
                  ),
                ],
              ),
            ],
    );

    final editing = entries.where((e) => e.id == _editId).firstOrNull;
    final sheet = view != _View.table || fin == null || (!_adding && editing == null)
        ? null
        : SizedBox(
            key: ValueKey('wpis ${editing?.id}'),
            width: sideSheetWidth,
            child: _EntrySheet(
              key: ValueKey('wpis ${editing?.id}'),
              repository: _repo,
              entry: editing,
              categories: fin.categoryNames,
              onClose: () => setState(() {
                _adding = false;
                _editId = null;
              }),
              onSaved: (draft) {
                final (from, to) = _period.range(DateTime.now());
                final outside = draft.occurredOn.isAfter(to) || (!draft.recurring && draft.occurredOn.isBefore(from));
                _saved(
                  outside
                      ? 'Wpis zapisany. Nie widać go w wybranym okresie (${_day(draft.occurredOn)}).'
                      : editing == null
                      ? 'Wpis dodany.'
                      : 'Wpis zapisany.',
                );
              },
              onDeleted: () => _saved('Wpis usunięty.'),
            ),
          );

    final content = switch (view) {
      _View.table => _tableView(fin, shown),
      _View.restaurants => _restaurantsView(),
    };

    return SidePanelLayout(
      open: _panelOpen,
      onToggle: () => setState(() => _panelOpen = !_panelOpen),
      panel: panel,
      sheet: sheet,
      // „Dodaj wpis” leży nad statystykami, a nie ściska ich w bok (20.12.2026, prośba użytkownika).
      sheetOverContent: true,
      content: TabContent(tab: view, child: content),
    );
  }

  /// Okres w prawym górnym rogu i odświeżenie, jak w Statystykach panelu.
  Widget _top({required Widget switcher, required VoidCallback onRefresh, String? note}) {
    final text = Theme.of(context).textTheme;
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(tooltip: 'Odśwież', onPressed: onRefresh, icon: const Glyph(AppIcons.arrowsClockwise, size: 18)),
        const SizedBox(width: 8),
        switcher,
      ],
    );
    final label = note == null
        ? null
        : Text(
            note,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: text.bodySmall?.copyWith(color: AppColors.textMuted),
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 32, 12),
      // W wąskim oknie (np. z otwartym oknem wpisu) opis idzie pod przełącznik, a przełącznik da się przewinąć.
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth >= 900
            ? Row(children: [Expanded(child: label ?? const SizedBox.shrink()), const SizedBox(width: 12), controls])
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: SingleChildScrollView(scrollDirection: Axis.horizontal, reverse: true, child: controls),
                  ),
                  if (label != null) ...[const SizedBox(height: 6), label],
                ],
              ),
      ),
    );
  }

  // ---------------------------------------------------------------
  // Table: pieniądze
  // ---------------------------------------------------------------

  Widget _tableView(DevFinances? all, List<FinanceEntry> shown) {
    final (from, to) = _period.range(DateTime.now());
    final top = _top(
      switcher: SegmentedTabs<_Period>(
        options: [for (final p in _Period.values) (p, p.label)],
        selected: _period,
        onChanged: (p) {
          setState(() => _period = p);
          _loadFinances();
        },
      ),
      onRefresh: _loadFinances,
      note: '${_day(from)} – ${_day(to)} · kwoty netto${_filtered ? ' · tylko wpisy z filtrów' : ''}',
    );
    final Widget body;
    if (all == null) {
      body = _finError != null ? ErrorView(error: _finError!, onRetry: _loadFinances) : const LoadingView();
    } else {
      final f = _filtered ? all.only(shown) : all;
      body = ListView(
        padding: const EdgeInsets.fromLTRB(24, 0, 32, 32),
        children: [
          _TileRow(
            tiles: [
              StatTile(
                label: 'Przychody',
                value: _money(f.income),
                icon: AppIcons.caretUp,
                color: _incomeColor,
                hint: '${f.incomeCount} ${_times(f.incomeCount)}',
              ),
              StatTile(
                label: 'Koszty',
                value: _money(f.expense),
                icon: AppIcons.caretDown,
                color: _expenseColor,
                hint: '${f.expenseCount} ${_times(f.expenseCount)}',
              ),
              StatTile(
                label: 'Wynik',
                value: _money(f.result),
                icon: AppIcons.chartLineUp,
                color: f.result >= 0 ? TileColors.green : TileColors.rose,
                accent: f.result > 0,
                hint: f.margin == null ? 'bez przychodów' : 'marża ${_percent(f.margin!)}',
              ),
              StatTile(
                label: f.vatDue >= 0 ? 'VAT do zapłaty' : 'VAT do zwrotu',
                value: _money(f.vatDue.abs()),
                icon: AppIcons.receipt,
                color: TileColors.amber,
                hint: 'z przychodów ${_money(f.vatIncome)} · z kosztów ${_money(f.vatExpense)}',
              ),
            ],
          ),
          const SizedBox(height: 12),
          _TileRow(
            tiles: [
              StatTile(
                label: 'Plan Pro co miesiąc',
                value: _money(f.proMonthly),
                icon: AppIcons.starFill,
                color: TileColors.violet,
                hint: '${f.proRestaurants} z ${f.restaurants} lokali × ${_money(f.proPrice)}',
              ),
              StatTile(
                label: 'Czekające zamówienia Pro',
                value: '${f.proPending}',
                icon: AppIcons.clock,
                color: TileColors.amber,
                hint: f.proPending == 0 ? 'nic nie czeka' : '${_money(f.proPendingValue)} netto miesięcznie',
              ),
              StatTile(
                label: 'Stałe koszty co miesiąc',
                value: _money(f.recurringExpense),
                icon: AppIcons.arrowsClockwise,
                color: _expenseColor,
                hint: 'stałe przychody ${_money(f.recurringIncome)}',
              ),
              StatTile(
                label: 'Średni wynik miesięcznie',
                value: _money(f.avgMonthResult),
                icon: AppIcons.chartBar,
                color: TileColors.blue,
                hint: f.months == 1 ? 'okres to 1 miesiąc' : 'z ${f.months} miesięcy',
              ),
            ],
          ),
          const SizedBox(height: 16),
          PanelCard(
            title: 'Ostatnie 12 miesięcy',
            icon: AppIcons.chartBar,
            trailing: const _Legend(items: [('Przychody', _incomeColor), ('Koszty', _expenseColor)]),
            child: SizedBox(
              height: 220,
              child: _Bars(
                colors: const [_incomeColor, _expenseColor],
                groups: [
                  for (final m in all.monthly)
                    (
                      label: DateFormat('LLL', 'pl_PL').format(m.month),
                      tooltip:
                          '${Fmt.capitalize(DateFormat('LLLL y', 'pl_PL').format(m.month))}\n'
                          'Przychody: ${_money(m.income)}\nKoszty: ${_money(m.expense)}\n'
                          'Wynik: ${_money(m.income - m.expense)}',
                      values: [m.income, m.expense],
                      highlight: m.month.year == to.year && m.month.month == to.month,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, box) {
              final income = _Breakdown(
                title: 'Przychody według kategorii',
                color: _incomeColor,
                rows: [
                  for (final c in f.categories)
                    if (c.kind == FinanceKind.income) (label: c.category, value: c.total, note: '${c.count}×'),
                ],
                empty: 'Brak przychodów w tym okresie.',
              );
              final expense = _Breakdown(
                title: 'Koszty według kategorii',
                color: _expenseColor,
                rows: [
                  for (final c in f.categories)
                    if (c.kind == FinanceKind.expense) (label: c.category, value: c.total, note: '${c.count}×'),
                ],
                empty: 'Brak kosztów w tym okresie.',
              );
              final averages = _Averages(f: f);
              if (box.maxWidth < 1000) {
                return Column(
                  children: [income, const SizedBox(height: 16), expense, const SizedBox(height: 16), averages],
                );
              }
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: income),
                    const SizedBox(width: 16),
                    Expanded(child: expense),
                    const SizedBox(width: 16),
                    Expanded(child: averages),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          PanelCard(
            title: 'Wpisy w okresie',
            icon: AppIcons.list,
            padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
            child: _EntriesTable(
              entries: shown,
              openId: _editId,
              empty: all.entries.isEmpty
                  ? 'Nie ma jeszcze wpisów w tym okresie. Dodaj przychód albo koszt przyciskiem „Dodaj wpis”.'
                  : 'Nic nie pasuje do wyszukiwania i filtrów.',
              onOpen: (e) => setState(() {
                _editId = _editId == e.id ? null : e.id;
                _adding = false;
              }),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [top, Expanded(child: body)],
    );
  }

  static String _times(int n) => n == 1
      ? 'wpis'
      : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14))
      ? 'wpisy'
      : 'wpisów';

  // ---------------------------------------------------------------
  // Lokale
  // ---------------------------------------------------------------

  Widget _restaurantsView() {
    final top = _top(
      switcher: SegmentedTabs<int>(
        options: const [(1, 'Dziś'), (7, '7 dni'), (30, '30 dni'), (90, '90 dni')],
        selected: _days,
        onChanged: (d) {
          setState(() => _days = d);
          _loadStats();
        },
      ),
      onRefresh: _loadStats,
      note: 'Obrót: opłacone zamówienia, suma dań bez anulowanych pozycji${_examples ? ' · z lokalami przykładowymi' : ''}',
    );
    final s = _stats;
    final Widget body;
    if (s == null) {
      body = _statsError != null ? ErrorView(error: _statsError!, onRetry: _loadStats) : const LoadingView();
    } else {
      final period = _days == 1 ? 'dziś' : 'w $_days dniach';
      body = ListView(
        padding: const EdgeInsets.fromLTRB(24, 0, 32, 32),
        children: [
          _TileRow(
            tiles: [
              StatTile(
                label: 'Lokale',
                value: '${s.restaurants}',
                icon: AppIcons.storefront,
                color: TileColors.blue,
                hint: 'widoczne ${s.listed} · do weryfikacji ${s.waiting}',
              ),
              StatTile(
                label: 'Plan Pro',
                value: '${s.pro}',
                icon: AppIcons.starFill,
                color: TileColors.violet,
                hint: 'Free ${s.free}${s.proPending > 0 ? ' · czeka na Pro ${s.proPending}' : ''}',
              ),
              StatTile(
                label: 'Obrót dziś',
                value: _money(s.todayRevenue),
                icon: AppIcons.coins,
                color: TileColors.green,
                accent: s.todayRevenue > 0,
                hint: '${s.todayOrders} zamówień',
              ),
              StatTile(
                label: _days == 1 ? 'Średni rachunek dziś' : 'Obrót $period',
                value: _days == 1 ? (s.avgBill == null ? '—' : _money(s.avgBill!)) : _money(s.revenue),
                icon: _days == 1 ? AppIcons.receipt : AppIcons.chartLineUp,
                color: TileColors.amber,
                hint: _days == 1 ? 'z ${s.orders} zamówień' : '${s.orders} zamówień',
              ),
            ],
          ),
          const SizedBox(height: 12),
          _TileRow(
            tiles: [
              StatTile(
                label: 'Średni rachunek',
                value: s.avgBill == null ? '—' : _money(s.avgBill!),
                icon: AppIcons.receipt,
                color: TileColors.amber,
                hint: period,
              ),
              StatTile(
                label: 'Średnio na lokal',
                value: s.perRestaurant == null ? '—' : _money(s.perRestaurant!),
                icon: AppIcons.storefront,
                color: TileColors.blue,
                hint: 'obrót $period / ${s.restaurants} lokali',
              ),
              StatTile(
                label: 'Średnio dziennie',
                value: _money(s.perDay),
                icon: AppIcons.calendar,
                color: TileColors.green,
                hint: 'wszystkie lokale razem',
              ),
              StatTile(
                label: 'Napiwki',
                value: _money(s.tips),
                icon: AppIcons.handCoins,
                color: TileColors.violet,
                hint: 'anulowane zamówienia: ${s.cancelled}',
              ),
            ],
          ),
          const SizedBox(height: 16),
          PanelCard(
            title: 'Obrót dzień po dniu',
            icon: AppIcons.chartBar,
            trailing: Text(
              'ostatnie ${s.daily.length} dni',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
            child: SizedBox(
              height: 220,
              child: _Bars(
                colors: const [TileColors.green],
                labelEvery: s.daily.length <= 7 ? 1 : (s.daily.length <= 30 ? 5 : 15),
                groups: [
                  for (final (i, d) in s.daily.indexed)
                    (
                      label: '${d.day.day}.${d.day.month.toString().padLeft(2, '0')}',
                      tooltip: '${Fmt.capitalize(Fmt.dayShort(d.day))}\n${_money(d.revenue)} · ${d.orders} zamówień',
                      values: [d.revenue],
                      highlight: i == s.daily.length - 1,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, box) {
              final orders = _Breakdown(
                title: 'Jak zamawiano ($period)',
                color: TileColors.green,
                rows: [
                  (label: 'Na miejscu', value: s.dineIn, note: '${s.dineInOrders}'),
                  (label: 'Dostawa', value: s.deliveryRevenue, note: '${s.deliveryOrders}'),
                  (label: 'Odbiór osobisty', value: s.pickupRevenue, note: '${s.pickupOrders}'),
                ],
                footer: 'Opłacone kartą online w aplikacji: ${_money(s.online)} (${s.onlineOrders} zamówień)',
                empty: 'Brak opłaconych zamówień w tym okresie.',
              );
              final guests = PanelCard(
                title: 'Rezerwacje i opinie',
                icon: AppIcons.calendarCheck,
                child: Column(
                  children: [
                    FactRow('Nowe rezerwacje', '${s.reservations}'),
                    FactRow('Goście w nich', '${s.reservationGuests}'),
                    FactRow('Odwołane', '${s.reservationsCancelled}'),
                    FactRow('Rezerwacje na dziś', '${s.reservationsToday}'),
                    FactRow('Nowe opinie', '${s.reviews}'),
                    FactRow('Średnia ocena kuchni', s.rating == null ? '—' : Fmt.rating(s.rating!)),
                  ],
                ),
              );
              final places = PanelCard(
                title: 'Lokale w Table',
                icon: AppIcons.storefront,
                child: Column(
                  children: [
                    FactRow('Widoczne w aplikacji', '${s.listed}'),
                    FactRow('Zweryfikowane', '${s.verified}'),
                    FactRow('Ukryte po weryfikacji', '${s.hidden}'),
                    FactRow('Czekają na weryfikację', '${s.waiting}'),
                    FactRow('Nowe $period', '${s.added}'),
                    FactRow('Z dostawą · z odbiorem', '${s.delivery} · ${s.pickup}'),
                    FactRow('Miasta', '${s.cities}'),
                    if (!_examples) FactRow('Przykładowe (nie liczą się)', '${s.examples}'),
                  ],
                ),
              );
              if (box.maxWidth < 1000) {
                return Column(
                  children: [orders, const SizedBox(height: 16), guests, const SizedBox(height: 16), places],
                );
              }
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: orders),
                    const SizedBox(width: 16),
                    Expanded(child: guests),
                    const SizedBox(width: 16),
                    Expanded(child: places),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, box) {
              final top = _Breakdown(
                title: 'Najlepsze lokale ($period)',
                color: TileColors.blue,
                rows: [
                  for (final t in s.top)
                    (
                      label: '${t.name}${t.city == null ? '' : ' · ${t.city}'}${t.pro ? ' · Pro' : ''}',
                      value: t.revenue,
                      note: '${t.orders}',
                    ),
                ],
                empty: 'Żaden lokal nie ma opłaconych zamówień w tym okresie.',
              );
              final cities = _Breakdown(
                title: 'Miasta',
                color: TileColors.violet,
                rows: [
                  for (final c in s.byCity) (label: '${c.city} · ${Fmt.restaurants(c.restaurants)}', value: c.revenue, note: null),
                ],
                empty: 'Brak lokali.',
                showZero: true,
              );
              if (box.maxWidth < 900) return Column(children: [top, const SizedBox(height: 16), cities]);
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 3, child: top),
                    const SizedBox(width: 16),
                    Expanded(flex: 2, child: cities),
                  ],
                ),
              );
            },
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [top, Expanded(child: body)],
    );
  }
}

/// Kafle w rzędzie równej wysokości, a w wąskim oknie po dwa.
class _TileRow extends StatelessWidget {
  const _TileRow({required this.tiles});

  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final perRow = box.maxWidth < 760 ? 2 : tiles.length;
        final rows = <Widget>[];
        for (var i = 0; i < tiles.length; i += perRow) {
          final part = tiles.sublist(i, math.min(i + perRow, tiles.length));
          if (rows.isNotEmpty) rows.add(const SizedBox(height: 12));
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (j, t) in part.indexed) ...[if (j > 0) const SizedBox(width: 12), Expanded(child: t)],
                ],
              ),
            ),
          );
        }
        return Column(children: rows);
      },
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.items});

  final List<(String, Color)> items;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, (label, color)) in items.indexed) ...[
          if (i > 0) const SizedBox(width: 14),
          Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 6),
          Text(label, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
        ],
      ],
    );
  }
}

typedef _BarGroup = ({String label, String tooltip, List<int> values, bool highlight});

/// Słupki jak w Statystykach panelu: oś z kwotami po lewej, w grupie po jednym słupku na serię ([colors]).
class _Bars extends StatelessWidget {
  const _Bars({required this.groups, required this.colors, this.labelEvery = 1});

  final List<_BarGroup> groups;
  final List<Color> colors;
  final int labelEvery;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final maxValue = groups.fold(0, (a, g) => math.max(a, g.values.fold(0, math.max)));
    final top = maxValue <= 0 ? 10000 : maxValue;
    final axis = text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 56,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final v in [top, top * 3 ~/ 4, top ~/ 2, top ~/ 4, 0]) ...[
                Text(_short(v), style: axis),
                if (v != 0) const Spacer(),
              ],
              const SizedBox(height: 22),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) {
                    final n = math.max(1, groups.length);
                    final gap = n > 60 ? 2.0 : 6.0;
                    final groupWidth = math.max(2.0, (c.maxWidth - gap * (n - 1)) / n);
                    final barWidth = math.max(2.0, math.min(28.0, (groupWidth - (colors.length - 1) * 2) / colors.length));
                    return Stack(
                      children: [
                        for (var i = 0; i <= 4; i++)
                          Positioned(
                            left: 0,
                            right: 0,
                            top: c.maxHeight * i / 4,
                            child: Container(height: 1, color: AppColors.ring),
                          ),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (final (i, g) in groups.indexed) ...[
                              if (i > 0) SizedBox(width: gap),
                              Tooltip(
                                message: g.tooltip,
                                child: SizedBox(
                                  width: groupWidth,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      for (final (j, v) in g.values.indexed) ...[
                                        if (j > 0) const SizedBox(width: 2),
                                        Container(
                                          width: barWidth,
                                          height: math.max(2, c.maxHeight * math.max(0, v) / top),
                                          decoration: BoxDecoration(
                                            color: v <= 0
                                                ? AppColors.ring
                                                : colors[j % colors.length].withValues(alpha: g.highlight ? 1 : 0.75),
                                            borderRadius: BorderRadius.vertical(
                                              top: Radius.circular(math.min(4, barWidth / 2)),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 16,
                child: Row(
                  children: [
                    for (final (i, g) in groups.indexed)
                      Expanded(
                        child: i % labelEvery == 0 || i == groups.length - 1
                            ? Text(
                                g.label,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.visible,
                                textAlign: TextAlign.center,
                                style: axis?.copyWith(color: g.highlight ? AppColors.accent : AppColors.textMuted),
                              )
                            : const SizedBox.shrink(),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

typedef _Row = ({String label, int value, String? note});

/// Kwoty w wierszach z paskiem udziału, np. koszty według kategorii albo najlepsze lokale.
class _Breakdown extends StatelessWidget {
  const _Breakdown({
    required this.title,
    required this.color,
    required this.rows,
    required this.empty,
    this.footer,
    this.showZero = false,
  });

  final String title;
  final Color color;
  final List<_Row> rows;
  final String empty;
  final String? footer;

  /// Wiersze z zerem też (np. miasta bez obrotu).
  final bool showZero;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final visible = [for (final r in rows) if (showZero || r.value > 0) r];
    final total = visible.fold(0, (a, r) => a + r.value);
    final maxValue = visible.fold(0, (a, r) => math.max(a, r.value));
    return PanelCard(
      title: title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (visible.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(empty, style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
            ),
          for (final r in visible)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(r.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyMedium),
                      ),
                      if (r.note != null) ...[
                        Text(r.note!, style: text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular)),
                        const SizedBox(width: 10),
                      ],
                      Text(
                        _money(r.value),
                        style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600, fontFeatures: _tabular),
                      ),
                      SizedBox(
                        width: 52,
                        child: Text(
                          total == 0 ? '' : _percent(r.value / total),
                          textAlign: TextAlign.right,
                          style: text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: maxValue == 0 ? 0 : r.value / maxValue,
                      minHeight: 6,
                      color: color,
                      backgroundColor: AppColors.ring,
                    ),
                  ),
                ],
              ),
            ),
          if (footer != null) ...[
            const SizedBox(height: 8),
            Text(footer!, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
          ],
        ],
      ),
    );
  }
}

class _Averages extends StatelessWidget {
  const _Averages({required this.f});

  final DevFinances f;

  @override
  Widget build(BuildContext context) {
    String opt(int? v) => v == null ? '—' : _money(v);
    return PanelCard(
      title: 'Średnie',
      child: Column(
        children: [
          FactRow('Przychód miesięcznie', _money(f.avgMonthIncome)),
          FactRow('Koszt miesięcznie', _money(f.avgMonthExpense)),
          FactRow('Wynik miesięcznie', _money(f.avgMonthResult)),
          FactRow('Koszt dziennie', _money(f.avgDayExpense)),
          FactRow('Średni przychód z wpisu', opt(f.avgIncomeEntry)),
          FactRow('Średni koszt z wpisu', opt(f.avgExpenseEntry)),
          FactRow('Przychód na lokal miesięcznie', opt(f.perRestaurant)),
        ],
      ),
    );
  }
}

class _EntriesTable extends StatelessWidget {
  const _EntriesTable({required this.entries, required this.openId, required this.empty, required this.onOpen});

  final List<FinanceEntry> entries;
  final String? openId;
  final String empty;
  final ValueChanged<FinanceEntry> onOpen;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) => _table(context, box.maxWidth));

  /// Kolumny według szerokości: od 820 px wszystkie, od 560 bez lokalu i VAT, węziej tylko kiedy, wpis i suma.
  Widget _table(BuildContext context, double width) {
    final text = Theme.of(context).textTheme;
    final cols = width >= 820 ? _Cols.all : (width >= 560 ? _Cols.medium : _Cols.narrow);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 36,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                tableHead(context, 'Kiedy', 0, width: cols.when),
                tableHead(context, 'Wpis', 3),
                if (cols == _Cols.all) ...[
                  tableHead(context, 'Lokal', 2),
                  tableHead(context, 'VAT', 0, width: 60),
                ],
                if (cols != _Cols.narrow) tableHead(context, 'Kwota netto', 0, align: TextAlign.right, width: 130),
                tableHead(context, 'W okresie', 0, align: TextAlign.right, width: cols.total),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: AppColors.ring),
        if (entries.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              empty,
              textAlign: TextAlign.center,
              style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
            ),
          ),
        for (final (i, e) in entries.indexed) ...[
          if (i > 0) Divider(height: 1, color: AppColors.ring),
          _EntryRow(entry: e, cols: cols, open: e.id == openId, onTap: () => onOpen(e)),
        ],
      ],
    );
  }
}

enum _Cols {
  all(150, 150),
  medium(130, 140),
  narrow(100, 110);

  const _Cols(this.when, this.total);

  final double when;
  final double total;
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry, required this.cols, required this.open, required this.onTap});

  final FinanceEntry entry;
  final _Cols cols;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final e = entry;
    final muted = text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular);
    final color = e.kind == FinanceKind.income ? _incomeColor : _expenseColor;
    return Material(
      color: open ? AppColors.accentTint : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 56,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                SizedBox(
                  width: cols.when,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        e.recurring ? 'co miesiąc' : _day(e.occurredOn),
                        style: text.bodyMedium?.copyWith(fontFeatures: _tabular),
                      ),
                      if (e.recurring)
                        Text(
                          'od ${_day(e.occurredOn)}${e.endsOn == null ? '' : ' do ${_day(e.endsOn!)}'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: muted,
                        ),
                    ],
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: Row(
                    children: [
                      Glyph(
                        e.kind == FinanceKind.income ? AppIcons.caretUp : AppIcons.caretDown,
                        size: 16,
                        color: color,
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              e.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                            ),
                            Text(
                              '${e.kind.label} · ${e.category}${e.note == null ? '' : ' · ${e.note}'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: muted,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                  ),
                ),
                if (cols == _Cols.all) ...[
                  Expanded(
                    flex: 2,
                    child: Text(
                      e.restaurant ?? '—',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium?.copyWith(color: e.restaurant == null ? AppColors.textMuted : null),
                    ),
                  ),
                  SizedBox(width: 60, child: Text(e.vatRate == null ? '—' : '${e.vatRate}%', style: muted)),
                ],
                if (cols != _Cols.narrow)
                  SizedBox(
                    width: 130,
                    child: Text(
                      _signed(e.kind, e.amount),
                      textAlign: TextAlign.right,
                      style: text.bodyMedium?.copyWith(color: color, fontFeatures: _tabular),
                    ),
                  ),
                SizedBox(
                  width: cols.total,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        _money(e.total),
                        style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600, fontFeatures: _tabular),
                      ),
                      if (e.times > 1) Text('${e.times} × ${_money(e.amount)}', style: muted),
                    ],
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

// ---------------------------------------------------------------
// Okno wpisu
// ---------------------------------------------------------------

/// Podpowiedzi kategorii, zanim zespół wpisze własne.
const _defaultCategories = {
  FinanceKind.income: ['Plan Pro', 'Wdrożenie', 'Inne'],
  FinanceKind.expense: ['Serwery i usługi', 'Marketing', 'Wynagrodzenia', 'Biuro', 'Sprzęt', 'Podatki i ZUS', 'Inne'],
};

/// Kwota wpisana po polsku („1 234,56”) w groszach; null, gdy to nie kwota.
int? parseAmount(String raw) {
  final s = raw.replaceAll(RegExp(r'[\s zł]'), '').replaceAll(',', '.');
  if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(s)) return null;
  return (double.parse(s) * 100).round();
}

/// Nowy albo zmieniany wpis do księgi Table: rodzaj, nazwa, kategoria, kwota netto i VAT, dzień albo co miesiąc,
/// lokal i notatka. Okno obok panelu jak „Nowy pracownik”.
class _EntrySheet extends StatefulWidget {
  const _EntrySheet({
    super.key,
    required this.repository,
    required this.categories,
    required this.onClose,
    required this.onSaved,
    required this.onDeleted,
    this.entry,
  });

  final DevRepository repository;
  final FinanceEntry? entry;
  final List<String> categories;
  final VoidCallback onClose;
  final ValueChanged<FinanceDraft> onSaved;
  final VoidCallback onDeleted;

  @override
  State<_EntrySheet> createState() => _EntrySheetState();
}

class _EntrySheetState extends State<_EntrySheet> {
  late FinanceKind _kind = widget.entry?.kind ?? FinanceKind.expense;
  late final _title = TextEditingController(text: widget.entry?.title ?? '');
  late final _category = TextEditingController(text: widget.entry?.category ?? '');
  late final _amount = TextEditingController(
    text: widget.entry == null ? '' : NumberFormat('0.00', 'pl_PL').format(widget.entry!.amount / 100),
  );
  late final _note = TextEditingController(text: widget.entry?.note ?? '');
  late int? _vat = widget.entry == null ? 23 : widget.entry!.vatRate;
  late DateTime _on = widget.entry?.occurredOn ?? DateUtils.dateOnly(DateTime.now());
  late bool _recurring = widget.entry?.recurring ?? false;
  late DateTime? _endsOn = widget.entry?.endsOn;
  late String? _restaurantId = widget.entry?.restaurantId;
  late String? _restaurantName = widget.entry?.restaurant;
  final _restaurantQuery = TextEditingController();
  List<DevRestaurant> _found = const [];
  Timer? _debounce;
  int _searchSeq = 0;
  bool _busy = false;
  String? _titleError;
  String? _categoryError;
  String? _amountError;

  @override
  void dispose() {
    _debounce?.cancel();
    _title.dispose();
    _category.dispose();
    _amount.dispose();
    _note.dispose();
    _restaurantQuery.dispose();
    super.dispose();
  }

  void _searchRestaurants(String q) {
    _debounce?.cancel();
    if (q.trim().length < 2) {
      setState(() => _found = const []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final seq = ++_searchSeq;
      try {
        final found = await widget.repository.searchRestaurants(q);
        if (mounted && seq == _searchSeq) setState(() => _found = found.take(5).toList());
      } catch (_) {}
    });
  }

  Future<DateTime?> _pick(DateTime initial) => showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(2020),
    lastDate: DateTime(DateTime.now().year + 5, 12, 31),
  );

  Future<void> _save() async {
    final title = _title.text.trim();
    final category = _category.text.trim();
    final amount = parseAmount(_amount.text);
    setState(() {
      _titleError = title.isEmpty ? 'Wpisz nazwę.' : null;
      _categoryError = category.isEmpty ? 'Wpisz albo wybierz kategorię.' : null;
      _amountError = amount == null || amount <= 0
          ? 'Wpisz kwotę większą od zera, np. 1200 albo 49,99.'
          : amount > 100000000000
          ? 'Za duża kwota.'
          : null;
    });
    if (_titleError != null || _categoryError != null || _amountError != null) return;
    final ends = _endsOn;
    if (_recurring && ends != null && ends.isBefore(_on)) {
      showMessage(context, 'Koniec nie może być przed początkiem.', tone: ToastTone.error);
      return;
    }
    final draft = FinanceDraft(
      id: widget.entry?.id,
      kind: _kind,
      category: category,
      title: title,
      amount: amount!,
      vatRate: _vat,
      occurredOn: _on,
      recurring: _recurring,
      endsOn: _recurring ? ends : null,
      restaurantId: _restaurantId,
      note: _note.text.trim().isEmpty ? null : _note.text.trim(),
    );
    setState(() => _busy = true);
    try {
      await widget.repository.saveFinanceEntry(draft);
      if (mounted) widget.onSaved(draft);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final entry = widget.entry!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Usunąć „${entry.title}”?'),
        content: Text(
          entry.recurring
              ? 'Wpis co miesiąc zniknie ze wszystkich miesięcy. Jeśli tylko się skończył, ustaw „Do kiedy”.'
              : 'Wpis zniknie ze statystyk. Tego nie da się cofnąć.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Anuluj')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Usuń'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.repository.deleteFinanceEntry(entry.id);
      if (mounted) widget.onDeleted();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final entry = widget.entry;
    final amount = parseAmount(_amount.text);
    final vat = amount == null || _vat == null ? null : (amount * _vat! / 100).round();
    final suggestions = {
      ...?_defaultCategories[_kind],
      ...widget.categories,
    }.where((c) => c != _category.text.trim()).take(10).toList();
    return SideSheetFrame(
      title: entry == null ? 'Nowy wpis' : entry.title,
      subtitle: entry == null ? null : '${entry.kind.label}${entry.addedBy == null ? '' : ' · dodał(a) ${entry.addedBy}'}',
      onClose: widget.onClose,
      footer: Row(
        children: [
          if (entry != null) ...[
            TextButton(
              onPressed: _busy ? null : _delete,
              style: TextButton.styleFrom(foregroundColor: AppColors.error),
              child: const Text('Usuń'),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: FilledButton(
              onPressed: _busy ? null : _save,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
              child: Text(entry == null ? 'Dodaj wpis' : 'Zapisz'),
            ),
          ),
        ],
      ),
      children: [
        CardGrid(
          children: [
            for (final k in FinanceKind.values)
              ChoiceCard(
                icon: k == FinanceKind.income ? AppIcons.caretUp : AppIcons.caretDown,
                title: k == FinanceKind.income ? 'Przychód' : 'Koszt',
                selected: _kind == k,
                onTap: () => setState(() => _kind = k),
              ),
          ],
        ),
        const SizedBox(height: 18),
        SheetField(
          label: 'Nazwa',
          child: TextField(
            controller: _title,
            enabled: !_busy,
            maxLength: 120,
            decoration: sheetInput(
              hint: _kind == FinanceKind.income ? 'np. Pro – REVE, grudzień' : 'np. Supabase Pro',
            ).copyWith(errorText: _titleError, counterText: ''),
          ),
        ),
        const SizedBox(height: 14),
        SheetField(
          label: 'Kategoria',
          child: TextField(
            controller: _category,
            enabled: !_busy,
            maxLength: 40,
            onChanged: (_) => setState(() {}),
            decoration: sheetInput(hint: 'np. Serwery i usługi').copyWith(errorText: _categoryError, counterText: ''),
          ),
        ),
        if (suggestions.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final c in suggestions)
                ActionChip(
                  label: Text(c),
                  onPressed: _busy ? null : () => setState(() => _category.text = c),
                ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SheetField(
                label: 'Kwota netto',
                child: TextField(
                  controller: _amount,
                  enabled: !_busy,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() {}),
                  decoration: sheetInput(hint: '0,00', suffix: 'zł').copyWith(errorText: _amountError),
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 120,
              child: SheetField(
                label: 'VAT',
                child: PanelSelect<int?>(
                  initialValue: _vat,
                  onChanged: _busy ? null : (v) => setState(() => _vat = v),
                  decoration: sheetInput(),
                  items: const [
                    DropdownMenuItem(value: 23, child: Text('23%')),
                    DropdownMenuItem(value: 8, child: Text('8%')),
                    DropdownMenuItem(value: 5, child: Text('5%')),
                    DropdownMenuItem(value: 0, child: Text('0%')),
                    DropdownMenuItem(value: null, child: Text('Bez VAT')),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          amount == null || amount <= 0
              ? 'Kwota bez VAT. VAT liczy się osobno ze stawki.'
              : vat == null
              ? 'Bez VAT: razem ${_money(amount)}.'
              : 'VAT ${_money(vat)} · brutto ${_money(amount + vat)}',
          style: text.bodySmall?.copyWith(color: AppColors.textMuted),
        ),
        const SizedBox(height: 18),
        const SheetHeading('Kiedy'),
        const SizedBox(height: 8),
        Row(
          children: [
            PanelCheck(value: _recurring, onChanged: _busy ? null : (v) => setState(() => _recurring = v ?? false)),
            const SizedBox(width: 6),
            Expanded(child: Text('Co miesiąc (abonament, pensja, Pro lokalu)', style: text.bodyMedium)),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: SheetField(
                label: _recurring ? 'Od' : 'Dzień',
                child: OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () async {
                          final d = await _pick(_on);
                          if (d != null) setState(() => _on = d);
                        },
                  icon: const Glyph(AppIcons.calendar, size: 16),
                  label: Text(_day(_on)),
                ),
              ),
            ),
            if (_recurring) ...[
              const SizedBox(width: 10),
              Expanded(
                child: SheetField(
                  label: 'Do kiedy',
                  child: OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () async {
                            final d = await _pick(_endsOn ?? _on);
                            if (d != null) setState(() => _endsOn = d);
                          },
                    icon: const Glyph(AppIcons.calendar, size: 16),
                    label: Text(_endsOn == null ? 'bez końca' : _day(_endsOn!)),
                  ),
                ),
              ),
              if (_endsOn != null)
                IconButton(
                  tooltip: 'Bez końca',
                  onPressed: _busy ? null : () => setState(() => _endsOn = null),
                  icon: const Glyph(AppIcons.close, size: 16),
                ),
            ],
          ],
        ),
        if (_recurring) ...[
          const SizedBox(height: 6),
          Text(
            'Liczy się co miesiąc tego samego dnia, najwyżej do dziś.',
            style: text.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
        ],
        const SizedBox(height: 18),
        SheetField(
          label: 'Lokal (opcjonalnie)',
          child: _restaurantId != null
              ? Row(
                  children: [
                    Expanded(
                      child: Text(
                        _restaurantName ?? 'Lokal',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                      ),
                    ),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                              _restaurantId = null;
                              _restaurantName = null;
                            }),
                      child: const Text('Zmień'),
                    ),
                  ],
                )
              : TextField(
                  controller: _restaurantQuery,
                  enabled: !_busy,
                  onChanged: _searchRestaurants,
                  decoration: sheetInput(hint: 'Szukaj lokalu, np. REVE'),
                ),
        ),
        if (_restaurantId == null)
          for (final r in _found)
            InkWell(
              onTap: () => setState(() {
                _restaurantId = r.id;
                _restaurantName = r.name;
                _found = const [];
                _restaurantQuery.clear();
              }),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                child: Row(
                  children: [
                    const Glyph(AppIcons.storefront, size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${r.name}${r.city == null ? '' : ' · ${r.city}'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        const SizedBox(height: 14),
        SheetField(
          label: 'Notatka (opcjonalnie)',
          child: TextField(
            controller: _note,
            enabled: !_busy,
            minLines: 2,
            maxLines: 4,
            maxLength: 500,
            decoration: sheetInput(hint: 'np. numer faktury').copyWith(counterText: ''),
          ),
        ),
      ],
    );
  }
}
