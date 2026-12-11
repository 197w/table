import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/shared/panel_widgets.dart';
import 'package:table_panel/shared/side_panel.dart';

import 'data.dart';
import 'reports_screen.dart' show whenText;
import 'restaurant_page.dart';
import 'ui.dart';

/// Lokale → Wyszukiwarka (pierwsza zakładka TableDev, 11.12.2026, prośba użytkownika: „pierwsza zakładka (na niej się
/// otwiera) to wyszukiwarka restauracji, pod wyszukiwarką są widżety: jeden pokazuje »Ostatnio wyszukiwane«, a drugi
/// »Dodane przez ciebie«”). Wyszukiwarka szuka w bazie (`dev_search_restaurants`: nazwa, miasto, adres, firma, e-mail,
/// NIP, telefon, bez polskich znaków). Bez wpisanego tekstu pod nią liczby lokali i dwa widżety
/// (`dev_restaurants_home`): lokale otwarte ostatnio z wyszukiwarki i zweryfikowane przez zalogowaną osobę. Kliknięty
/// lokal otwiera się na całym ekranie ([RestaurantPage], „‹ Wyszukiwarka” wraca z wpisanym tekstem) i trafia na
/// początek „Ostatnio wyszukiwane”.
class RestaurantsScreen extends StatefulWidget {
  const RestaurantsScreen({super.key, required this.repository, this.onChanged});

  final DevRepository repository;

  /// Po weryfikacji, odrzuceniu albo włączeniu Pro (kropki w pasku).
  final VoidCallback? onChanged;

  @override
  State<RestaurantsScreen> createState() => _RestaurantsScreenState();
}

class _RestaurantsScreenState extends State<RestaurantsScreen> {
  final _query = TextEditingController();
  Timer? _debounce;
  int _seq = 0;
  List<DevRestaurant>? _results;
  bool _searching = false;
  RestaurantsHome? _home;
  Object? _homeError;
  Object? _searchError;
  DevRestaurant? _openRestaurant;

  @override
  void initState() {
    super.initState();
    _loadHome();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _loadHome() async {
    try {
      final home = await widget.repository.restaurantsHome();
      if (mounted) {
        setState(() {
          _home = home;
          _homeError = null;
        });
      }
    } catch (e) {
      if (mounted && _home == null) setState(() => _homeError = e);
    }
  }

  void _onQuery() {
    _debounce?.cancel();
    if (_query.text.trim().isEmpty) {
      _seq++;
      setState(() {
        _results = null;
        _searching = false;
        _searchError = null;
      });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 300), _search);
  }

  Future<void> _search() async {
    final seq = ++_seq;
    try {
      final list = await widget.repository.searchRestaurants(_query.text);
      if (!mounted || seq != _seq) return;
      setState(() {
        _results = list;
        _searching = false;
        _searchError = null;
      });
    } catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _searching = false;
        _searchError = e;
      });
    }
  }

  Future<void> _open(DevRestaurant r) async {
    setState(() => _openRestaurant = r);
    try {
      await widget.repository.rememberRestaurant(r.id);
      await _loadHome();
    } catch (_) {
      // „Ostatnio wyszukiwane” to dodatek: lokal i tak się otwiera.
    }
  }

  void _changed() {
    _loadHome();
    if (_query.text.trim().isNotEmpty) _search();
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final home = _home;
    final searching = _query.text.trim().isNotEmpty;

    final search = SizedBox(
      height: 52,
      child: TextField(
        controller: _query,
        autofocus: true,
        onChanged: (_) => _onQuery(),
        style: text.titleMedium,
        decoration: InputDecoration(
          hintText: 'Szukaj lokalu: nazwa, miasto, adres, NIP, telefon albo e-mail właściciela',
          prefixIcon: Padding(
            padding: const EdgeInsets.all(14),
            child: Glyph(AppIcons.search, size: 20, color: AppColors.textMuted),
          ),
          suffixIcon: searching
              ? IconButton(
                  tooltip: 'Wyczyść',
                  onPressed: () {
                    _query.clear();
                    _onQuery();
                  },
                  icon: const Glyph(AppIcons.close, size: 16),
                )
              : null,
        ),
      ),
    );

    final List<Widget> below;
    if (searching) {
      final results = _results;
      below = [
        Row(
          children: [
            Text(
              results == null ? 'Szukam…' : '${results.length} ${_lokale(results.length)}',
              style: text.labelLarge?.copyWith(color: AppColors.textMuted),
            ),
            if (_searching && results != null) ...[
              const SizedBox(width: 10),
              const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ],
        ),
        const SizedBox(height: 10),
        if (_searchError != null)
          ErrorView(error: _searchError!, onRetry: _search)
        else if (results != null)
          DevTable(
            empty: 'Żaden lokal nie pasuje do „${_query.text.trim()}”.',
            head: [
              tableHead(context, 'Lokal', 4),
              tableHead(context, 'Stan', 3),
              tableHead(context, 'Właściciel', 3),
              tableHead(context, 'Dodany', 2),
            ],
            rows: [
              for (final r in results)
                DevRow(
                  onTap: () => _open(r),
                  children: [
                    devCell(context, r.name, sub: r.place, flex: 4, style: text.titleSmall),
                    Expanded(
                      flex: 3,
                      child: Wrap(spacing: 6, runSpacing: 4, children: restaurantBadges(r)),
                    ),
                    devCell(context, r.ownerEmail ?? '—', sub: r.nip == null ? null : 'NIP ${r.nip}', flex: 3),
                    devCell(context, DateFormat('d MMM y', 'pl_PL').format(r.createdAt), flex: 2),
                  ],
                ),
            ],
          ),
      ];
    } else if (_homeError != null && home == null) {
      below = [ErrorView(error: _homeError!, onRetry: _loadHome)];
    } else if (home == null) {
      below = [const Padding(padding: EdgeInsets.all(40), child: LoadingView())];
    } else {
      below = [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: StatTile(label: 'Lokale', value: '${home.restaurants}', icon: AppIcons.storefront, color: TileColors.blue),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: StatTile(
                  label: 'Widoczne w aplikacji',
                  value: '${home.listed}',
                  icon: AppIcons.eye,
                  color: TileColors.green,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: StatTile(label: 'Plan Pro', value: '${home.pro}', icon: AppIcons.starFill, color: TileColors.violet),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        LayoutBuilder(
          builder: (context, c) {
            final recent = _RestaurantWidget(
              icon: AppIcons.clockCounterClockwise,
              title: 'Ostatnio wyszukiwane',
              empty: 'Lokale otwarte z wyszukiwarki pojawią się tutaj.',
              items: [
                for (final r in home.recent) (r, r.at == null ? null : whenText(r.at!)),
              ],
              onOpen: _open,
            );
            final added = _RestaurantWidget(
              icon: AppIcons.userCheck,
              title: 'Dodane przez ciebie',
              count: home.addedCount,
              empty: 'Lokale, które zweryfikujesz w „Zgłoszenia ze strony”, pojawią się tutaj.',
              items: [
                for (final r in home.added) (r, r.at == null ? null : 'zweryfikowany ${whenText(r.at!)}'),
              ],
              onOpen: _open,
            );
            if (c.maxWidth < 760) return Column(children: [recent, const SizedBox(height: 14), added]);
            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [Expanded(child: recent), const SizedBox(width: 14), Expanded(child: added)],
              ),
            );
          },
        ),
      ];
    }

    final open = _openRestaurant;
    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : PanelMotion.tab,
      transitionBuilder: PanelMotion.tabTransition,
      child: open != null
          ? RestaurantPage(
              key: ValueKey(open.id),
              repository: widget.repository,
              id: open.id,
              initial: open,
              backLabel: 'Wyszukiwarka',
              onClose: () => setState(() => _openRestaurant = null),
              onChanged: _changed,
            )
          : ListView(
              key: const ValueKey('search'),
              padding: const EdgeInsets.fromLTRB(32, 28, 32, 32),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1040),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [search, const SizedBox(height: 18), ...below],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

String _lokale(int n) {
  if (n == 1) return 'lokal';
  final ones = n % 10;
  final tens = n % 100;
  if (ones >= 2 && ones <= 4 && (tens < 12 || tens > 14)) return 'lokale';
  return 'lokali';
}

/// Widżet pod wyszukiwarką: tytuł z ikoną, lista lokali z chwilą, kliknięcie otwiera lokal.
class _RestaurantWidget extends StatelessWidget {
  const _RestaurantWidget({
    required this.icon,
    required this.title,
    required this.items,
    required this.empty,
    required this.onOpen,
    this.count,
  });

  final AppIconData icon;
  final String title;
  final List<(DevRestaurant, String?)> items;
  final String empty;
  final ValueChanged<DevRestaurant> onOpen;

  /// Wszystkich (lista pokazuje tylko ostatnie).
  final int? count;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.ring),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
            child: Row(
              children: [
                Glyph(icon.duotone, size: 20, color: AppColors.accent),
                const SizedBox(width: 10),
                Expanded(child: Text(title, style: text.titleSmall)),
                if (count != null && count! > 0)
                  Text('$count', style: text.labelLarge?.copyWith(color: AppColors.textMuted)),
              ],
            ),
          ),
          Divider(height: 1, color: AppColors.ring),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 22),
              child: Text(empty, style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
            )
          else
            for (final (i, (r, at)) in items.indexed) ...[
              if (i > 0) Divider(height: 1, indent: 18, endIndent: 18, color: AppColors.ring),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => onOpen(r),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(color: restaurantStateColor(r), shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(r.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyMedium),
                              Text(
                                [?(r.place.isEmpty ? null : r.place), r.stateLabel].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                              ),
                            ],
                          ),
                        ),
                        if (at != null) ...[
                          const SizedBox(width: 10),
                          Text(at, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
        ],
      ),
    );
  }
}
