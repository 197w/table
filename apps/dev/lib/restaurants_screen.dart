import 'dart:async';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/shared/panel_widgets.dart';
import 'package:table_panel/shared/side_panel.dart';

import 'data.dart';
import 'reports_screen.dart' show whenText;
import 'ui.dart';

/// Lokale → Wyszukiwarka (pierwsza zakładka TableDev, 11.12.2026, prośba użytkownika: „pierwsza zakładka (na niej się
/// otwiera) to wyszukiwarka restauracji, pod wyszukiwarką są widżety: jeden pokazuje »Ostatnio wyszukiwane«, a drugi
/// »Dodane przez ciebie«”). Wyszukiwarka szuka w bazie (`dev_search_restaurants`: nazwa, miasto, adres, firma, e-mail,
/// NIP, telefon, bez polskich znaków). Bez wpisanego tekstu pod nią liczby lokali i dwa widżety
/// (`dev_restaurants_home`): lokale otwarte ostatnio z wyszukiwarki i zweryfikowane przez zalogowaną osobę. Kliknięty
/// lokal otwiera okno przy prawej krawędzi ([RestaurantSheet]) i trafia na początek „Ostatnio wyszukiwane”.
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
  String? _openId;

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
    setState(() => _openId = _openId == r.id ? null : r.id);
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
                  selected: r.id == _openId,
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
              openId: _openId,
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
              openId: _openId,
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

    final openId = _openId;
    return EndSheetStack(
      content: ListView(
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
      sheet: openId == null
          ? null
          : RestaurantSheet(
              key: ValueKey(openId),
              repository: widget.repository,
              id: openId,
              onClose: () => setState(() => _openId = null),
              onChanged: _changed,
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
    this.openId,
    this.count,
  });

  final AppIconData icon;
  final String title;
  final List<(DevRestaurant, String?)> items;
  final String empty;
  final ValueChanged<DevRestaurant> onOpen;
  final String? openId;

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
                color: r.id == openId ? AppColors.accentTint : Colors.transparent,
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

const _ownerLabels = {
  'name': 'Imię i nazwisko',
  'phone': 'Telefon',
  'email': 'E-mail',
  'company': 'Firma',
  'nip': 'NIP',
  'company_address': 'Adres firmy',
};

const _extensionLabels = {
  'reservations': 'Rezerwacje',
  'orders': 'Zamówienia',
  'kitchen': 'Kuchnia',
  'deliveries': 'Dostawy',
  'staff': 'Pracownicy',
  'customers': 'Baza klientów',
};

String _role(String role) => switch (role) {
  'owner' => 'właściciel',
  'manager' => 'kierownik',
  'staff' => 'obsługa',
  _ => role,
};

String _date(DateTime d) => DateFormat('d MMM y, HH:mm', 'pl_PL').format(d);

/// Lokal dla zespołu przy prawej krawędzi (`dev_restaurant`): stan, dane, właściciel i konta, aktywność, zamówienia
/// Pro. Na dole decyzje: „Zweryfikuj” i „Odrzuć” lokal zgłoszony ze strony, „Włącz Pro” i „Odrzuć zamówienie”.
/// [request]: zgłoszenie ze strony, z którego otwarto lokal (dane do faktury przy Pro).
class RestaurantSheet extends StatefulWidget {
  const RestaurantSheet({
    super.key,
    required this.repository,
    required this.id,
    required this.onClose,
    this.onChanged,
    this.request,
  });

  final DevRepository repository;
  final String id;
  final VoidCallback onClose;
  final VoidCallback? onChanged;
  final SiteRequest? request;

  @override
  State<RestaurantSheet> createState() => _RestaurantSheetState();
}

class _RestaurantSheetState extends State<RestaurantSheet> {
  DevRestaurantDetails? _details;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await widget.repository.restaurant(widget.id);
      if (mounted) {
        setState(() {
          _details = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _decide(Future<void> Function(Decision d) action, Future<Decision?> ask, String done) async {
    final decision = await ask;
    if (decision == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await action(decision);
      if (!mounted) return;
      showMessage(context, done, tone: ToastTone.success);
      widget.onChanged?.call();
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify(DevRestaurantDetails d) => _decide(
    (x) => widget.repository.verifyRestaurant(widget.id, lat: x.lat, lng: x.lng, note: x.note),
    _ask(
      title: 'Zweryfikować ${d.restaurant.name}?',
      message:
          'Lokal przejdzie weryfikację Table. Widoczność w aplikacji włączy potem sam lokal, gdy doda banner. '
          'Wklej położenie z mapy, jeśli to z rejestracji jest niedokładne.',
      action: 'Zweryfikuj',
      coordinates: true,
      currentLat: d.lat,
      currentLng: d.lng,
    ),
    'Lokal zweryfikowany.',
  );

  Future<void> _reject(DevRestaurantDetails d) => _decide(
    (x) => widget.repository.rejectRestaurant(widget.id, note: x.note),
    _ask(
      title: 'Odrzucić ${d.restaurant.name}?',
      message: 'Lokal zostanie niezweryfikowany i niewidoczny dla gości. Napisz w notatce dlaczego.',
      action: 'Odrzuć',
      destructive: true,
    ),
    'Zgłoszenie lokalu odrzucone.',
  );

  Future<void> _activatePro(DevProOrder o) => _decide(
    (x) => widget.repository.activatePro(o.id, note: x.note),
    _ask(
      title: 'Włączyć plan Pro?',
      message: 'Włącz po wpłacie za fakturę. Lokal od razu dostanie rezerwacje, zamówienia i resztę planu Pro.',
      action: 'Włącz Pro',
    ),
    'Plan Pro włączony.',
  );

  Future<void> _rejectPro(DevProOrder o) => _decide(
    (x) => widget.repository.rejectPro(o.id, note: x.note),
    _ask(
      title: 'Odrzucić zamówienie Pro?',
      message: 'Lokal zostanie na planie Free. Napisz w notatce dlaczego.',
      action: 'Odrzuć zamówienie',
      destructive: true,
    ),
    'Zamówienie Pro odrzucone.',
  );

  Future<Decision?> _ask({
    required String title,
    required String message,
    required String action,
    bool destructive = false,
    bool coordinates = false,
    double? currentLat,
    double? currentLng,
  }) => showDialog<Decision>(
    context: context,
    builder: (_) => DecisionDialog(
      title: title,
      message: message,
      action: action,
      destructive: destructive,
      coordinates: coordinates,
      current: currentLat == null || currentLng == null ? null : '$currentLat, $currentLng',
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final d = _details;
    if (d == null) {
      return SizedBox(
        width: devSheetWidth,
        child: SideSheetFrame(
          end: true,
          title: widget.request?.restaurant.name ?? 'Lokal',
          onClose: widget.onClose,
          children: [
            const SizedBox(height: 40),
            if (_error != null) ErrorView(error: _error!, onRetry: _load) else const LoadingView(),
          ],
        ),
      );
    }
    final r = d.restaurant;
    final pendingPro = d.proOrders.where((o) => o.status == SiteRequestStatus.pending).firstOrNull;
    final req = widget.request;
    final canVerify = !r.verified;

    final footer = !canVerify && pendingPro == null
        ? null
        : Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              if (canVerify) ...[
                if (!r.rejected)
                  OutlinedButton(onPressed: _busy ? null : () => _reject(d), child: const Text('Odrzuć')),
                FilledButton.icon(
                  onPressed: _busy ? null : () => _verify(d),
                  icon: const Glyph(AppIcons.checkCircle, size: 16),
                  label: const Text('Zweryfikuj'),
                ),
              ],
              if (pendingPro != null) ...[
                OutlinedButton(
                  onPressed: _busy ? null : () => _rejectPro(pendingPro),
                  child: const Text('Odrzuć zamówienie'),
                ),
                FilledButton.icon(
                  onPressed: _busy ? null : () => _activatePro(pendingPro),
                  icon: const Glyph(AppIcons.starFill, size: 16),
                  label: const Text('Włącz Pro'),
                ),
              ],
            ],
          );

    return SizedBox(
      width: devSheetWidth,
      child: SideSheetFrame(
        end: true,
        title: r.name,
        subtitle: r.place.isEmpty ? null : r.place,
        onClose: widget.onClose,
        footer: footer,
        children: [
          Wrap(spacing: 6, runSpacing: 6, children: restaurantBadges(r)),
          if (req != null && req.kind == SiteRequestKind.pro)
            FactGroup(
              title: 'Zamówienie Pro ze strony',
              children: [
                FactRow('Stan', req.status.label),
                FactRow('Zamówione', _date(req.createdAt)),
                if (req.orderedBy != null) FactRow('Zamawia', req.orderedBy!),
                if (req.invoiceCompany != null) FactRow('Firma do faktury', req.invoiceCompany!),
                if (req.invoiceAddress != null) FactRow('Adres do faktury', req.invoiceAddress!),
                if (req.invoiceNip != null) FactRow('NIP do faktury', req.invoiceNip!),
                if (req.invoiceEmail != null) FactRow('E-mail do faktur', req.invoiceEmail!),
                if (req.priceNetGrosze > 0) FactRow('Cena', '${Fmt.price(req.priceNetGrosze)} netto miesięcznie'),
                if (req.handledBy != null) FactRow('Obsłużył', req.handledBy!),
                if (req.note != null) FactRow('Notatka', req.note!),
              ],
            ),
          FactGroup(
            title: 'Lokal',
            trailing: IconButton(
              tooltip: 'Kopiuj id lokalu',
              onPressed: () {
                Clipboard.setData(ClipboardData(text: r.id));
                showMessage(context, 'Id lokalu w schowku.');
              },
              icon: const Glyph(AppIcons.copy, size: 16),
            ),
            children: [
              if (r.cuisine != null) FactRow('Kuchnia', cuisineLabel(r.cuisine!)),
              if (r.phone != null) FactRow('Telefon', r.phone!),
              FactRow('Położenie', d.lat == null || d.lng == null ? 'brak' : '${d.lat}, ${d.lng}'),
              FactRow('Banner', r.hasCover ? 'jest' : 'brak (bez niego lokal nie włączy widoczności)'),
              FactRow(
                'Na wynos',
                [if (d.deliveryEnabled) 'dostawa', if (d.pickupEnabled) 'odbiór'].join(', ').ifEmpty('wyłączone'),
              ),
              if (d.removedExtensions.isNotEmpty)
                FactRow('Odinstalowane', [for (final e in d.removedExtensions) _extensionLabels[e] ?? e].join(', ')),
              FactRow('Dodany', _date(r.createdAt)),
              if (r.firstListedAt != null)
                FactRow(
                  'Zweryfikowany',
                  [_date(d.verifiedAt ?? r.firstListedAt!), if (d.verifiedBy != null) d.verifiedBy!].join(' · '),
                ),
              if (r.rejected && d.verifiedAt != null)
                FactRow('Odrzucony', [_date(d.verifiedAt!), if (d.verifiedBy != null) d.verifiedBy!].join(' · ')),
              if (d.verificationNote != null) FactRow('Notatka', d.verificationNote!),
              if (d.description != null) FactRow('Opis', d.description!),
            ],
          ),
          FactGroup(
            title: 'Właściciel',
            children: [
              if (d.owner.isEmpty && d.accounts.isEmpty)
                Text('Brak danych właściciela.', style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
              // Same pola właściciela, bez technicznych (np. `updated_at`).
              for (final e in d.owner.entries)
                if (_ownerLabels[e.key] case final label?) FactRow(label, e.value),
              for (final a in d.accounts)
                FactRow(
                  'Konto (${_role(a.role)})',
                  [a.email, if (a.since != null) 'od ${DateFormat('d MMM y', 'pl_PL').format(a.since!)}'].join(' · '),
                ),
            ],
          ),
          FactGroup(
            title: 'Aktywność',
            children: [
              FactRow('Pracownicy', '${d.staff}'),
              FactRow('Pozycje menu', '${d.menuItems}'),
              FactRow('Zamówienia (30 dni)', '${d.orders30d}'),
              FactRow('Rezerwacje (30 dni)', '${d.reservations30d}'),
              FactRow('Ostatnie zamówienie', d.lastOrderAt == null ? 'brak' : whenText(d.lastOrderAt!)),
            ],
          ),
          if (d.proOrders.isNotEmpty)
            FactGroup(
              title: 'Zamówienia Pro',
              children: [
                for (final o in d.proOrders)
                  FactRow(
                    whenText(o.createdAt),
                    [
                      o.status.label,
                      ?o.company,
                      if (o.priceNetGrosze > 0) '${Fmt.price(o.priceNetGrosze)} netto',
                      if (o.handledBy != null) o.handledBy!,
                      ?o.note,
                    ].join(' · '),
                  ),
              ],
            ),
          if (canVerify || pendingPro != null) ...[
            const SizedBox(height: 16),
            Text(
              canVerify
                  ? 'Sprawdź dane lokalu i właściciela, zanim zweryfikujesz.'
                  : 'Plan Pro włączaj dopiero po wpłacie za fakturę.',
              style: text.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
          ],
        ],
      ),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// Decyzja zespołu: notatka i (przy weryfikacji) położenie wklejone z mapy.
typedef Decision = ({String? note, double? lat, double? lng});

/// Okno decyzji: wyjaśnienie, opcjonalne położenie („53.1325, 23.1688”) i notatka.
class DecisionDialog extends StatefulWidget {
  const DecisionDialog({
    super.key,
    required this.title,
    required this.message,
    required this.action,
    this.destructive = false,
    this.coordinates = false,
    this.current,
  });

  final String title;
  final String message;
  final String action;
  final bool destructive;
  final bool coordinates;

  /// Obecne położenie lokalu (podpowiedź w polu).
  final String? current;

  @override
  State<DecisionDialog> createState() => _DecisionDialogState();
}

class _DecisionDialogState extends State<DecisionDialog> {
  final _coords = TextEditingController();
  final _note = TextEditingController();
  String? _coordsError;

  @override
  void dispose() {
    _coords.dispose();
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    double? lat;
    double? lng;
    if (widget.coordinates && _coords.text.trim().isNotEmpty) {
      final c = parseCoordinates(_coords.text);
      if (c == null || c.lat.abs() > 90 || c.lng.abs() > 180) {
        setState(() => _coordsError = 'Wklej dwie liczby, na przykład 53.1325, 23.1688.');
        return;
      }
      lat = c.lat;
      lng = c.lng;
    }
    final note = _note.text.trim();
    Navigator.pop<Decision>(context, (note: note.isEmpty ? null : note, lat: lat, lng: lng));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.message),
            if (widget.coordinates) ...[
              const SizedBox(height: 16),
              TextField(
                controller: _coords,
                onChanged: (_) => setState(() => _coordsError = null),
                decoration: InputDecoration(
                  labelText: 'Położenie (opcjonalnie)',
                  hintText: widget.current ?? '53.1325, 23.1688',
                  errorText: _coordsError,
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              minLines: 2,
              maxLines: 4,
              maxLength: 2000,
              decoration: const InputDecoration(labelText: 'Notatka (opcjonalnie)', counterText: ''),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          style: TextButton.styleFrom(foregroundColor: AppColors.textMuted),
          child: const Text('Anuluj'),
        ),
        FilledButton(
          onPressed: _submit,
          style: widget.destructive ? FilledButton.styleFrom(backgroundColor: AppColors.error) : null,
          child: Text(widget.action),
        ),
      ],
    );
  }
}
