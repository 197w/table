import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/shared/panel_widgets.dart';
import 'package:table_panel/shared/side_panel.dart';

import 'data.dart';
import 'reports_screen.dart' show whenText;
import 'restaurant_page.dart';
import 'ui.dart';

/// Lokale → Zgłoszenia (11.12.2026, prośba użytkownika: „pod zakładką będą »Zgłoszenia«, które są wysyłane ze strony
/// internetowej”): lokale zgłoszone do weryfikacji na stronie Table (`panel_create_restaurant`) i zamówienia planu Pro
/// (`site_order_pro`), z `dev_site_requests`. Układ jak listy panelu: po lewej panel z wyszukiwaniem i filtrami Rodzaj
/// i Stan (na start „Do sprawdzenia”), po prawej kafle i tabela, kliknięte zgłoszenie otwiera lokal na całym ekranie
/// z decyzjami ([RestaurantPage], „‹ Zgłoszenia” wraca z tymi samymi filtrami).
class SiteRequestsScreen extends StatefulWidget {
  const SiteRequestsScreen({super.key, required this.repository, this.onChanged});

  final DevRepository repository;

  /// Po decyzji (kropki w pasku).
  final VoidCallback? onChanged;

  @override
  State<SiteRequestsScreen> createState() => _SiteRequestsScreenState();
}

class _SiteRequestsScreenState extends State<SiteRequestsScreen> {
  final _search = TextEditingController();
  List<SiteRequest>? _requests;
  Object? _error;
  Timer? _timer;
  bool _panelOpen = true;
  final _kinds = <SiteRequestKind>{};
  final _statuses = <SiteRequestStatus>{SiteRequestStatus.pending};
  final _closed = <String>{};
  SiteRequest? _open;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _load(quiet: true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    try {
      final list = await widget.repository.siteRequests();
      if (!mounted) return;
      setState(() {
        _requests = list;
        _error = null;
        // Otwarte zgłoszenie dostaje świeży stan po decyzji.
        final open = _open;
        if (open != null) _open = list.where((r) => r.id == open.id && r.kind == open.kind).firstOrNull ?? open;
      });
    } catch (e) {
      if (!mounted || (quiet && _requests != null)) return;
      setState(() => _error = e);
    }
  }

  bool _matches(SiteRequest r) {
    final q = foldText(_search.text.trim());
    if (q.isEmpty) return true;
    final x = r.restaurant;
    return [x.name, x.place, ?x.nip, ?r.sender, ?r.invoiceCompany, ?r.invoiceNip, ?x.phone]
        .any((v) => foldText(v).contains(q));
  }

  void _toggle<T>(Set<T> set, T value, bool on) => setState(() => on ? set.add(value) : set.remove(value));

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final all = _requests;
    final searched = [for (final r in all ?? const <SiteRequest>[]) if (_matches(r)) r];
    bool kindOk(SiteRequest r) => _kinds.isEmpty || _kinds.contains(r.kind);
    bool statusOk(SiteRequest r) => _statuses.isEmpty || _statuses.contains(r.status);
    final shown = [for (final r in searched) if (kindOk(r) && statusOk(r)) r];
    final pendingRestaurants = (all ?? const []).where((r) => r.kind == SiteRequestKind.restaurant && !r.status.done).length;
    final pendingPro = (all ?? const []).where((r) => r.kind == SiteRequestKind.pro && !r.status.done).length;

    final panel = SidePanel(
      header: const PanelTitle(icon: AppIcons.envelope, title: 'Zgłoszenia ze strony'),
      search: _search,
      searchHint: 'Szukaj: lokal, miasto, NIP, e-mail',
      onSearch: () => setState(() {}),
      children: [
        FilterSection(
          first: true,
          title: 'Rodzaj',
          open: !_closed.contains('kind'),
          onToggle: () => setState(() => _closed.contains('kind') ? _closed.remove('kind') : _closed.add('kind')),
          options: [
            for (final k in SiteRequestKind.values)
              (
                label: k.label,
                count: searched.where((r) => r.kind == k && statusOk(r)).length,
                checked: _kinds.contains(k),
                onChanged: (on) => _toggle(_kinds, k, on),
                dot: null,
              ),
          ],
        ),
        FilterSection(
          title: 'Stan',
          open: !_closed.contains('status'),
          onToggle: () => setState(() => _closed.contains('status') ? _closed.remove('status') : _closed.add('status')),
          options: [
            for (final s in SiteRequestStatus.values)
              (
                label: s.label,
                count: searched.where((r) => r.status == s && kindOk(r)).length,
                checked: _statuses.contains(s),
                onChanged: (on) => _toggle(_statuses, s, on),
                dot: requestStatusColor(s),
              ),
          ],
        ),
      ],
    );

    final Widget content;
    if (_error != null && all == null) {
      content = ErrorView(error: _error!, onRetry: _load);
    } else if (all == null) {
      content = const LoadingView();
    } else {
      content = ListView(
        padding: const EdgeInsets.fromLTRB(28, 20, 28, 28),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Lokale zgłoszone na stronie Table czekają na weryfikację, a zamówienia Pro na fakturę i włączenie.',
                  style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                ),
              ),
              IconButton(
                tooltip: 'Odśwież',
                onPressed: () {
                  _load();
                  widget.onChanged?.call();
                },
                icon: const Glyph(AppIcons.arrowsClockwise, size: 18),
              ),
            ],
          ),
          const SizedBox(height: 14),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: StatTile(
                    label: 'Lokale do weryfikacji',
                    value: '$pendingRestaurants',
                    icon: AppIcons.storefront,
                    color: TileColors.amber,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: StatTile(
                    label: 'Zamówienia Pro do włączenia',
                    value: '$pendingPro',
                    icon: AppIcons.starFill,
                    color: TileColors.violet,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: StatTile(
                    label: 'Wszystkie zgłoszenia',
                    value: '${all.length}',
                    icon: AppIcons.envelope,
                    color: TileColors.blue,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          DevTable(
            empty: all.isEmpty ? 'Ze strony nie przyszło jeszcze żadne zgłoszenie.' : 'Żadne zgłoszenie nie pasuje do filtrów.',
            head: [
              tableHead(context, 'Lokal', 4),
              tableHead(context, 'Rodzaj', 2),
              tableHead(context, 'Zgłasza', 3),
              tableHead(context, 'Wysłane', 2),
              tableHead(context, 'Stan', 3),
            ],
            rows: [
              for (final r in shown)
                DevRow(
                  onTap: () => setState(() => _open = r),
                  children: [
                    devCell(context, r.restaurant.name, sub: r.restaurant.place, flex: 4, style: text.titleSmall),
                    Expanded(
                      flex: 2,
                      child: Row(
                        children: [
                          Glyph(
                            r.kind == SiteRequestKind.pro ? AppIcons.starFill : AppIcons.storefront,
                            size: 16,
                            color: r.kind == SiteRequestKind.pro ? TileColors.violet : AppColors.textMuted,
                          ),
                          const SizedBox(width: 8),
                          Flexible(child: Text(r.kind.label, maxLines: 1, overflow: TextOverflow.ellipsis)),
                        ],
                      ),
                    ),
                    devCell(
                      context,
                      r.sender ?? '—',
                      sub: r.kind == SiteRequestKind.pro
                          ? [?r.invoiceCompany, if (r.priceNetGrosze > 0) '${Fmt.price(r.priceNetGrosze)} netto'].join(' · ')
                          : r.restaurant.nip == null
                          ? null
                          : 'NIP ${r.restaurant.nip}',
                      flex: 3,
                    ),
                    devCell(context, whenText(r.createdAt), flex: 2),
                    Expanded(
                      flex: 3,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          StateBadge(r.status.label, color: requestStatusColor(r.status)),
                          if (r.handledBy != null && r.status.done)
                            Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text(
                                r.handledBy!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ],
      );
    }

    final open = _open;
    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : PanelMotion.tab,
      transitionBuilder: PanelMotion.tabTransition,
      child: open != null
          ? RestaurantPage(
              key: ValueKey('${open.kind.key}-${open.id}'),
              repository: widget.repository,
              id: open.restaurant.id,
              request: open,
              initial: open.restaurant,
              backLabel: 'Zgłoszenia',
              onClose: () => setState(() => _open = null),
              onChanged: () {
                _load(quiet: true);
                widget.onChanged?.call();
              },
            )
          : SidePanelLayout(
              key: const ValueKey('list'),
              open: _panelOpen,
              onToggle: () => setState(() => _panelOpen = !_panelOpen),
              panel: panel,
              content: content,
            ),
    );
  }
}
