import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/models.dart';
import '../../data/providers.dart';
import '../../shared/notes_view.dart';
import '../../shared/panel_widgets.dart';
import '../../shared/side_panel.dart';

const _tabular = [FontFeature.tabularFigures()];

const _star = Color(0xFFE0A21B);

/// Szerokość okna klienta przy prawej krawędzi.
const customerSheetWidth = 560.0;

/// Stałe szerokości wąskich kolumn tabeli klientów; klient, telefon i rezerwacja dzielą resztę.
const _countWidth = 84.0;
const _spentWidth = 120.0;
const _detailsWidth = 112.0;

String _plural(int n, String one, String few, String many) {
  if (n == 1) return '1 $one';
  final isFew = n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14);
  return '$n ${isFew ? few : many}';
}

String _when(DateTime d) => '${Fmt.dayShort(d)}, ${Fmt.time(d)}';

/// Baza klientów: goście z rezerwacji i zamówień na wynos. Uprawnienie „Baza klientów”.
///
/// Od 03.12.2026 w nowym układzie jak Flota (prośba użytkownika: „Klienci zaktualizuj do nowego UI”): po lewej
/// panel z wyszukiwaniem (imię, telefon, firma, NIP, adres) i filtrami z liczbą klientów (W aplikacji Table,
/// Wizyty, Skąd, Rezerwacja), po prawej kafle z liczbami dla wybranych klientów i tabela w kolejności ostatniej
/// wizyty. Kliknięty klient otwiera okno przy prawej krawędzi (liczby, adres z aplikacji, notatki, historia);
/// wcześniej wąska lista po lewej i karta klienta w miejscu podsumowania.
class CustomersScreen extends ConsumerStatefulWidget {
  const CustomersScreen({super.key});

  @override
  ConsumerState<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends ConsumerState<CustomersScreen> {
  final _search = TextEditingController();
  final _app = <bool>{};
  final _returning = <bool>{};
  final _source = <String>{};
  final _booking = <String>{};
  final _closed = <String>{};
  bool _panelOpen = true;
  String? _selected;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggleSet<T>(Set<T> set, T value) => setState(() => set.contains(value) ? set.remove(value) : set.add(value));

  void _select(String? key) => setState(() => _selected = _selected == key ? null : key);

  static bool _hasSource(Customer c, String source) =>
      source == 'reservations' ? c.reservations > 0 || c.visits > 0 : c.orders > 0;

  static bool _hasBooking(Customer c, String booking) =>
      booking == 'upcoming' ? c.nextReservation != null : c.noShows > 0;

  bool _matches(Customer c, String query, String digits) =>
      query.isEmpty ||
      c.name.toLowerCase().contains(query) ||
      (c.company?.toLowerCase().contains(query) ?? false) ||
      (c.address?.toLowerCase().contains(query) ?? false) ||
      (digits.length >= 3 && (c.phone ?? '').replaceAll(RegExp(r'[^0-9]'), '').contains(digits)) ||
      (digits.length >= 3 && (c.nip ?? '').contains(digits));

  @override
  Widget build(BuildContext context) {
    final restaurant = ref.watch(currentRestaurantProvider);
    if (restaurant == null) return const LoadingView();
    final async = ref.watch(customersProvider(restaurant.id));
    final all = async.value ?? const <Customer>[];

    final query = _search.text.trim().toLowerCase();
    final digits = query.replaceAll(RegExp(r'[^0-9]'), '');
    // Kolejność z bazy: ostatnia wizyta pierwsza. Grupa filtrów bez zaznaczenia nie filtruje, a zaznaczone w jednej
    // grupie łączy „albo”.
    final visible = [
      for (final c in all)
        if ((_app.isEmpty || _app.contains(c.fromApp)) &&
            (_returning.isEmpty || _returning.contains(c.returning)) &&
            (_source.isEmpty || _source.any((s) => _hasSource(c, s))) &&
            (_booking.isEmpty || _booking.any((b) => _hasBooking(c, b))) &&
            _matches(c, query, digits))
          c,
    ];

    final panel = SidePanel(
      header: const PanelTitle(icon: AppIcons.userList, title: 'Klienci'),
      search: _search,
      searchHint: 'Imię, telefon, firma albo adres',
      onSearch: () => setState(() {}),
      children: [
        FilterSection(
          title: 'Aplikacja Table',
          first: true,
          open: !_closed.contains('app'),
          onToggle: () => _toggleSet(_closed, 'app'),
          options: [
            for (final (fromApp, label) in const [(true, 'Z kontem w aplikacji'), (false, 'Bez konta')])
              (
                label: label,
                count: all.where((c) => c.fromApp == fromApp).length,
                checked: _app.contains(fromApp),
                onChanged: (_) => _toggleSet(_app, fromApp),
                dot: fromApp ? AppColors.accent : null,
              ),
          ],
        ),
        FilterSection(
          title: 'Wizyty',
          open: !_closed.contains('returning'),
          onToggle: () => _toggleSet(_closed, 'returning'),
          options: [
            for (final (returning, label) in const [(true, 'Powracający'), (false, 'Jeden raz')])
              (
                label: label,
                count: all.where((c) => c.returning == returning).length,
                checked: _returning.contains(returning),
                onChanged: (_) => _toggleSet(_returning, returning),
                dot: returning ? _star : null,
              ),
          ],
        ),
        FilterSection(
          title: 'Skąd',
          open: !_closed.contains('source'),
          onToggle: () => _toggleSet(_closed, 'source'),
          options: [
            for (final (key, label) in const [('reservations', 'Rezerwacje'), ('takeaway', 'Na wynos')])
              (
                label: label,
                count: all.where((c) => _hasSource(c, key)).length,
                checked: _source.contains(key),
                onChanged: (_) => _toggleSet(_source, key),
                dot: key == 'reservations' ? TileColors.violet : TileColors.green,
              ),
          ],
        ),
        FilterSection(
          title: 'Rezerwacje',
          open: !_closed.contains('booking'),
          onToggle: () => _toggleSet(_closed, 'booking'),
          options: [
            for (final (key, label) in const [('upcoming', 'Ma najbliższą rezerwację'), ('no_show', 'Z nieobecnością')])
              (
                label: label,
                count: all.where((c) => _hasBooking(c, key)).length,
                checked: _booking.contains(key),
                onChanged: (_) => _toggleSet(_booking, key),
                dot: key == 'upcoming' ? TileColors.blue : TileColors.rose,
              ),
          ],
        ),
      ],
    );

    final content = async.when(
      skipLoadingOnReload: true,
      loading: () => const LoadingView(),
      error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(customersProvider(restaurant.id))),
      data: (_) => all.isEmpty
          ? const MessageView(
              icon: AppIcons.userList,
              title: 'Brak klientów',
              message: 'Goście z rezerwacji i zamówień na wynos pojawią się tutaj.',
            )
          : Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 32, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SummaryTiles(customers: visible),
                  const SizedBox(height: 16),
                  Expanded(
                    child: _CustomerTable(customers: visible, openKey: _selected, onOpen: (c) => _select(c.key)),
                  ),
                ],
              ),
            ),
    );

    final selected = all.where((c) => c.key == _selected).firstOrNull;
    return SidePanelLayout(
      open: _panelOpen,
      onToggle: () => setState(() => _panelOpen = !_panelOpen),
      panel: panel,
      content: content,
      endSheet: selected == null
          ? null
          : _CustomerSheet(
              key: ValueKey('klient ${selected.key}'),
              restaurantId: restaurant.id,
              customer: selected,
              onClose: () => _select(null),
            ),
    );
  }
}

/// Liczby dla klientów widocznych po filtrach: ilu ich jest, ilu wraca, wizyty i wydatki.
class _SummaryTiles extends StatelessWidget {
  const _SummaryTiles({required this.customers});

  final List<Customer> customers;

  @override
  Widget build(BuildContext context) {
    final all = customers;
    final returning = all.where((c) => c.returning).length;
    final fromApp = all.where((c) => c.fromApp).length;
    final visits = all.fold(0, (s, c) => s + c.visits);
    final noShows = all.fold(0, (s, c) => s + c.noShows);
    final orders = all.fold(0, (s, c) => s + c.orders);
    final spent = all.fold(0, (s, c) => s + c.spentGrosze);
    return Row(
      children: [
        Expanded(
          child: StatTile(
            label: 'Klienci',
            value: '${all.length}',
            hint: 'w aplikacji Table: $fromApp',
            icon: AppIcons.userList,
            color: TileColors.blue,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: StatTile(
            label: 'Powracający',
            value: '$returning',
            hint: all.isEmpty ? null : '${(returning * 100 / all.length).round()}% klientów',
            icon: AppIcons.arrowsClockwise,
            color: TileColors.green,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: StatTile(
            label: 'Wizyty',
            value: '$visits',
            hint: 'nieobecności: $noShows',
            icon: AppIcons.calendarCheck,
            color: TileColors.violet,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: StatTile(
            label: 'Wydatki',
            value: Fmt.price(spent),
            hint: 'na wynos: $orders',
            icon: AppIcons.money,
            color: TileColors.amber,
          ),
        ),
      ],
    );
  }
}

/// Klienci jako tabela jak Flota: klient (konto w aplikacji, powracający, firma albo adres), telefon, wizyty,
/// zamówienia na wynos, wydatki, najbliższa rezerwacja i „Szczegóły”.
class _CustomerTable extends StatelessWidget {
  const _CustomerTable({required this.customers, required this.onOpen, this.openKey});

  final List<Customer> customers;
  final String? openKey;
  final ValueChanged<Customer> onOpen;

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
                tableHead(context, 'Klient', 4),
                tableHead(context, 'Telefon', 2),
                tableHead(context, 'Wizyty', 0, width: _countWidth),
                tableHead(context, 'Na wynos', 0, width: _countWidth),
                tableHead(context, 'Wydatki', 0, width: _spentWidth, align: TextAlign.right),
                const SizedBox(width: 24),
                tableHead(context, 'Rezerwacja', 2),
                const SizedBox(width: _detailsWidth),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: AppColors.ring),
        Expanded(
          child: customers.isEmpty
              ? Center(
                  child: Text(
                    'Nikogo nie znaleziono. Zmień wyszukiwanie albo filtry po lewej.',
                    style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                  ),
                )
              : ListView.separated(
                  itemCount: customers.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: AppColors.ring),
                  itemBuilder: (context, i) {
                    final c = customers[i];
                    return _CustomerRow(customer: c, open: openKey == c.key, onTap: () => onOpen(c));
                  },
                ),
        ),
      ],
    );
  }
}

class _CustomerRow extends StatelessWidget {
  const _CustomerRow({required this.customer, required this.open, required this.onTap});

  final Customer customer;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = customer;
    final body = text.bodyMedium?.copyWith(fontFeatures: _tabular);
    final muted = text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular);
    final extra = [?c.company, if (c.nip != null) 'NIP ${c.nip}', ?c.address].join(' · ');
    return Material(
      color: open ? AppColors.accentTint : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              children: [
                Expanded(
                  flex: 4,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                c.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                              ),
                            ),
                            if (c.fromApp) ...[
                              const SizedBox(width: 8),
                              Tooltip(
                                message: 'Ma konto w aplikacji Table',
                                child: Glyph(AppIcons.deviceMobile, size: 14, color: AppColors.accent),
                              ),
                            ],
                            if (c.returning) ...[
                              const SizedBox(width: 6),
                              const Tooltip(
                                message: 'Wraca do lokalu',
                                child: Glyph(AppIcons.starFill, size: 13, color: _star),
                              ),
                            ],
                          ],
                        ),
                        if (extra.isNotEmpty) Text(extra, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    c.phone == null ? '—' : Fmt.phone(c.phone),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: c.phone == null ? body?.copyWith(color: AppColors.textMuted) : body,
                  ),
                ),
                SizedBox(
                  width: _countWidth,
                  child: Row(
                    children: [
                      Text('${c.visits}', style: body),
                      if (c.noShows > 0) ...[
                        const SizedBox(width: 6),
                        Tooltip(
                          message: 'Nieobecności: ${c.noShows}',
                          child: Text('−${c.noShows}', style: muted?.copyWith(color: TileColors.rose)),
                        ),
                      ],
                    ],
                  ),
                ),
                SizedBox(width: _countWidth, child: Text('${c.orders}', style: body)),
                SizedBox(
                  width: _spentWidth,
                  child: Text(
                    c.spentGrosze > 0 ? Fmt.price(c.spentGrosze) : '—',
                    textAlign: TextAlign.right,
                    style: c.spentGrosze > 0 ? body : body?.copyWith(color: AppColors.textMuted),
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  flex: 2,
                  child: c.nextReservation == null
                      ? Text('—', style: body?.copyWith(color: AppColors.textMuted))
                      : Row(
                          children: [
                            const Glyph(AppIcons.calendarDots, size: 14, color: TileColors.blue),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                _when(c.nextReservation!),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: body,
                              ),
                            ),
                          ],
                        ),
                ),
                SizedBox(
                  width: _detailsWidth,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: onTap,
                      style: TextButton.styleFrom(foregroundColor: AppColors.accent, minimumSize: const Size(0, 34)),
                      child: const Text('Szczegóły'),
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

/// Wybrany klient przy prawej krawędzi, nad tabelą (03.12.2026): dane (telefon, daty, firma, adres, najbliższa
/// rezerwacja), liczby, adres z aplikacji Table, notatki zespołu i historia wizyt i zamówień.
class _CustomerSheet extends ConsumerWidget {
  const _CustomerSheet({super.key, required this.restaurantId, required this.customer, required this.onClose});

  final String restaurantId;
  final Customer customer;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final c = customer;
    final query = (restaurantId: restaurantId, key: c.key);
    final history = ref.watch(customerHistoryProvider(query));
    final notes = ref.watch(customerNotesProvider(query));
    final appAddress = ref.watch(customerAppAddressProvider(query)).value;
    final muted = text.bodyMedium?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular);

    Widget info(AppIconData icon, Widget child) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Glyph(icon, size: 15, color: AppColors.textMuted),
          const SizedBox(width: 10),
          Expanded(child: child),
        ],
      ),
    );

    return SizedBox(
      width: customerSheetWidth,
      child: SideSheetFrame(
        end: true,
        title: c.name,
        subtitle: c.phone == null ? 'Bez telefonu' : Fmt.phone(c.phone),
        onClose: onClose,
        children: [
          if (c.fromApp || c.returning) ...[
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (c.fromApp) const RowBadge('Konto w aplikacji Table', accent: true),
                if (c.returning) const RowBadge('Wraca do lokalu'),
              ],
            ),
            const SizedBox(height: 12),
          ],
          if (c.phone != null)
            info(
              AppIcons.phone,
              SelectableText(Fmt.phone(c.phone), style: text.bodyMedium?.copyWith(fontFeatures: _tabular)),
            ),
          // NIP widać też bez nazwy firmy (klient podał tylko NIP przy zamówieniu).
          if (c.company != null || c.nip != null)
            info(
              AppIcons.briefcase,
              SelectableText([?c.company, if (c.nip != null) 'NIP ${c.nip}'].join(' · '), style: text.bodyMedium),
            ),
          if (c.address != null) info(AppIcons.mapPin, SelectableText(c.address!, style: text.bodyMedium)),
          if (c.firstSeen != null || c.lastVisit != null)
            info(
              AppIcons.clockBack,
              Text(
                [
                  if (c.firstSeen != null) 'Pierwszy raz ${Fmt.dayShort(c.firstSeen!)}',
                  if (c.lastVisit != null) 'ostatnio ${Fmt.dayShort(c.lastVisit!)}',
                ].join(', '),
                style: muted,
              ),
            ),
          if (c.nextReservation != null)
            info(
              AppIcons.calendarDots,
              Text(
                'Najbliższa rezerwacja: ${_when(c.nextReservation!)}',
                style: text.bodyMedium?.copyWith(color: TileColors.blue, fontFeatures: _tabular),
              ),
            ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: StatTile(
                  label: 'Wizyty',
                  value: '${c.visits}',
                  hint: _plural(c.reservations, 'rezerwacja', 'rezerwacje', 'rezerwacji'),
                  icon: AppIcons.calendarCheck,
                  color: TileColors.violet,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: StatTile(
                  label: 'Nieobecności',
                  value: '${c.noShows}',
                  hint: 'odwołane: ${c.cancelled}',
                  icon: AppIcons.calendarX,
                  color: TileColors.rose,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: StatTile(label: 'Na wynos', value: '${c.orders}', icon: AppIcons.shoppingBag, color: TileColors.green),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: StatTile(
                  label: 'Wydatki',
                  value: Fmt.price(c.spentGrosze),
                  hint: c.visits + c.orders == 0 ? null : 'średnio ${Fmt.price(c.spentGrosze ~/ (c.visits + c.orders))}',
                  icon: AppIcons.money,
                  color: TileColors.amber,
                ),
              ),
            ],
          ),
          // Adres, który gość sam wpisał w aplikacji Table (do dostaw), nad notatkami.
          if (appAddress != null) ...[
            const SizedBox(height: 22),
            const SheetHeading('Adres z aplikacji Table'),
            const SizedBox(height: 8),
            SelectableText(appAddress.line, style: text.titleSmall),
            if (appAddress.entryCode != null) ...[
              const SizedBox(height: 4),
              Text('Kod do klatki: ${appAddress.entryCode}', style: text.bodyMedium),
            ],
            if (appAddress.building != null) ...[
              const SizedBox(height: 4),
              Text(appAddress.building!, style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
            ],
            if (appAddress.updatedAt != null) ...[
              const SizedBox(height: 4),
              Text(
                'Zmieniony ${Fmt.dayShort(appAddress.updatedAt!)}',
                style: text.bodySmall?.copyWith(color: AppColors.textMuted),
              ),
            ],
          ],
          const SizedBox(height: 22),
          const SheetHeading('Notatki'),
          const SizedBox(height: 10),
          NotesView(
            scrollable: false,
            notes: notes,
            hint: 'Na przykład alergia na orzechy, ulubiony stolik',
            onAdd: (body) async {
              await ref
                  .read(repositoryProvider)
                  .addCustomerNote(restaurantId, c.key, body, memberId: ref.read(panelMemberProvider)?.dbMemberId);
              ref.invalidate(customerNotesProvider(query));
            },
            onDelete: (note) async {
              await ref.read(repositoryProvider).deleteCustomerNote(note.id);
              ref.invalidate(customerNotesProvider(query));
            },
          ),
          const SizedBox(height: 22),
          SheetHeading('Historia', trailing: history.value == null ? null : '${history.value!.length}'),
          const SizedBox(height: 6),
          history.when(
            skipLoadingOnReload: true,
            loading: () => const SizedBox(height: 120, child: LoadingView()),
            error: (e, _) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(errorText(e), style: text.bodyMedium?.copyWith(color: AppColors.error)),
            ),
            data: (events) => events.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text('Brak wizyt', style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, e) in events.indexed) ...[
                        if (i > 0) Divider(height: 1, color: AppColors.ring),
                        _EventRow(event: e),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// Wiersz historii: rezerwacja (z liczbą osób i stanem) albo zamówienie na wynos.
class _EventRow extends StatelessWidget {
  const _EventRow({required this.event});

  final CustomerEvent event;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final e = event;
    final (icon, title) = switch (e.kind) {
      'delivery' => (AppIcons.moped, 'Dostawa'),
      'pickup' => (AppIcons.shoppingBag, 'Odbiór osobisty'),
      _ => (AppIcons.calendarDots, e.partySize == null ? 'Rezerwacja' : 'Rezerwacja · ${Fmt.people(e.partySize!)}'),
    };
    final String status;
    final Color statusColor;
    if (e.kind == 'reservation') {
      final s = ReservationStatus.fromDb(e.status);
      status = s.label;
      statusColor = switch (s) {
        ReservationStatus.noShow => AppColors.error,
        ReservationStatus.cancelled => AppColors.textMuted,
        ReservationStatus.confirmed || ReservationStatus.seated => AppColors.accent,
        ReservationStatus.completed => AppColors.textMuted,
      };
    } else {
      status = e.kind == 'pickup' ? 'Odebrane' : 'Dostarczone';
      statusColor = AppColors.textMuted;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          Glyph(icon, size: 18, color: AppColors.textMuted),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.bodyMedium),
                Text(
                  _when(e.at),
                  style: text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
                ),
              ],
            ),
          ),
          Text(status, style: text.bodySmall?.copyWith(color: statusColor)),
          SizedBox(
            width: 96,
            child: Text(
              e.spentGrosze > 0 ? Fmt.price(e.spentGrosze) : '—',
              textAlign: TextAlign.end,
              style: text.bodyMedium?.copyWith(
                color: e.spentGrosze > 0 ? null : AppColors.textMuted,
                fontFeatures: _tabular,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
