import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/data/address_lookup.dart' show AddressMatch;
import 'package:table_panel/data/models.dart' show PanelRestaurant;
import 'package:table_panel/features/staff/team_stats_screen.dart' show TeamStatsScreen;
import 'package:table_panel/features/stats/stats_screen.dart' show StatsScreen;
import 'package:table_panel/shared/panel_widgets.dart';
import 'package:table_panel/shared/side_panel.dart';

import 'data.dart';
import 'remote_control.dart';
import 'reports_screen.dart' show whenText;
import 'restaurant_stats.dart';
import 'ui.dart';

/// Pola danych właściciela (`restaurant_owner_details`) w kolejności formularza, z polskimi nazwami.
const ownerFields = [
  ('name', 'Imię i nazwisko'),
  ('phone', 'Telefon'),
  ('email', 'E-mail'),
  ('company', 'Firma'),
  ('nip', 'NIP'),
  ('company_address', 'Adres firmy'),
];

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

/// Sesja zdalnego sterowania: kto i jak długo, np. „ola@table.pl · do 14:35 (25 min)” albo „… · trwa”.
String _visitText(RemoteVisit v) {
  final end = v.endedAt;
  if (v.active || end == null) return '${v.email} · trwa';
  final minutes = end.difference(v.startedAt).inMinutes;
  return '${v.email} · do ${DateFormat('HH:mm', 'pl_PL').format(end)} (${minutes < 1 ? 'poniżej minuty' : '$minutes min'})';
}

/// Zakładki strony lokalu.
enum RestaurantTab {
  info('Informacje'),
  stats('Statystyki'),
  team('Statystyki zespołu');

  const RestaurantTab(this.label);
  final String label;
}

/// Lokal dla zespołu na całym ekranie (11.12.2026, prośba użytkownika: „informacje o restauracjach niech pojawiają się
/// na całym ekranie, a nie po prawej stronie”; wcześniej okno przy prawej krawędzi). U góry „‹ Wróć” do listy, nazwa,
/// stan i decyzje („Zweryfikuj” i „Odrzuć” lokal zgłoszony ze strony, „Włącz Pro” i „Odrzuć zamówienie”), pod nimi
/// zakładki: Informacje (`dev_restaurant`: lokal, aktywność, dane właściciela do zmiany, konta, zamówienia Pro),
/// Statystyki i Statystyki zespołu (ekrany panelu z danymi z `dev_*`, [devStatsOverrides]). „Zdalne sterowanie”
/// (0118) otwiera na całe okno panel tego lokalu ([RemoteControlScreen]); historia sesji jest w Informacjach.
/// [request]: zgłoszenie ze strony, z którego otwarto lokal (dane do faktury przy Pro).
class RestaurantPage extends StatefulWidget {
  const RestaurantPage({
    super.key,
    required this.repository,
    required this.id,
    required this.onClose,
    required this.backLabel,
    this.onChanged,
    this.request,
    this.initial,
  });

  final DevRepository repository;
  final String id;
  final VoidCallback onClose;

  /// Dokąd wraca „‹”, np. „Wyszukiwarka”.
  final String backLabel;
  final VoidCallback? onChanged;
  final SiteRequest? request;

  /// Karta lokalu z listy: nazwa i stan od razu, zanim przyjdą szczegóły.
  final DevRestaurant? initial;

  @override
  State<RestaurantPage> createState() => _RestaurantPageState();
}

class _RestaurantPageState extends State<RestaurantPage> {
  DevRestaurantDetails? _details;
  Object? _error;
  bool _busy = false;

  /// Ostatnie sesje zdalnego sterowania (null: jeszcze się wczytują albo baza ich nie dała).
  List<RemoteVisit>? _remote;
  RestaurantTab _tab = RestaurantTab.info;
  late final _statsRepository = DevStatsRepository(widget.repository);
  PanelRestaurant? _panelRestaurant;

  /// „Odśwież” daje statystykom nowy [ProviderScope], więc pobierają się od nowa.
  int _statsVersion = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    unawaited(_loadRemote());
    try {
      final d = await widget.repository.restaurant(widget.id);
      if (mounted) {
        setState(() {
          _details = d;
          _error = null;
          // Jeden lokal panelu na całą stronę: nowy pobrałby statystyki od nowa.
          _panelRestaurant ??= panelRestaurantOf(d.restaurant);
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _loadRemote() async {
    // Bez uprawnienia „Zdalne sterowanie” historii nie ma (baza i tak jej nie da). Bez zależności od [DevAccess]:
    // woła to też initState.
    final access = context.getInheritedWidgetOfExactType<DevAccess>();
    if (access != null && !access.permissions.contains(DevPermission.remote.key)) return;
    try {
      final visits = await widget.repository.remoteHistory(widget.id);
      if (mounted) setState(() => _remote = visits);
    } catch (_) {
      // Historia jest dodatkiem do strony lokalu.
    }
  }

  /// Panel lokalu na całe okno; po wyjściu strona wczytuje się od nowa (zmiany z panelu, historia sesji).
  Future<void> _openRemote(String name) async {
    await RemoteControlScreen.open(
      context,
      repository: widget.repository,
      restaurantId: widget.id,
      restaurantName: name,
    );
    if (!mounted) return;
    await _load();
    if (mounted) setState(() => _statsVersion++);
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
          'Położenie bierzemy z bazy adresów; popraw je, jeśli lokal jest gdzie indziej.',
      action: 'Zweryfikuj',
      coordinates: true,
      address: widget.repository.findAddress(d.restaurant.address ?? '', d.restaurant.city ?? ''),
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
    Future<AddressMatch?>? address,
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
      address: address,
      current: currentLat == null || currentLng == null ? null : '$currentLat, $currentLng',
    ),
  );

  Future<void> _saveOwner(Map<String, String> owner) async {
    await widget.repository.setOwnerDetails(widget.id, owner);
    if (!mounted) return;
    showMessage(context, 'Dane właściciela zapisane.', tone: ToastTone.success);
    widget.onChanged?.call();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final d = _details;
    final r = d?.restaurant ?? widget.initial ?? widget.request?.restaurant;
    final pendingPro = d?.proOrders.where((o) => o.status == SiteRequestStatus.pending).firstOrNull;
    final canVerify = d != null && !d.restaurant.verified;
    // Uprawnienia stanowiska (0119): bez nich przycisków nie ma (baza i tak by odmówiła).
    final canDecide = DevAccess.can(context, DevPermission.requests);
    final canRemote = DevAccess.can(context, DevPermission.remote);
    final canOwner = DevAccess.can(context, DevPermission.ownerDetails);

    final decisions = [
      if (canDecide && d != null && !d.restaurant.verified) ...[
        if (!d.restaurant.rejected)
          OutlinedButton(onPressed: _busy ? null : () => _reject(d), child: const Text('Odrzuć')),
        FilledButton.icon(
          onPressed: _busy ? null : () => _verify(d),
          icon: const Glyph(AppIcons.checkCircle, size: 16),
          label: const Text('Zweryfikuj'),
        ),
      ],
      if (canDecide && pendingPro != null) ...[
        OutlinedButton(onPressed: _busy ? null : () => _rejectPro(pendingPro), child: const Text('Odrzuć zamówienie')),
        FilledButton.icon(
          onPressed: _busy ? null : () => _activatePro(pendingPro),
          icon: const Glyph(AppIcons.starFill, size: 16),
          label: const Text('Włącz Pro'),
        ),
      ],
    ];

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 28, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              TextButton.icon(
                onPressed: widget.onClose,
                style: TextButton.styleFrom(foregroundColor: AppColors.textMuted),
                icon: const Glyph(AppIcons.caretLeft, size: 16),
                label: Text(widget.backLabel),
              ),
              const Spacer(),
              if (r != null)
                IconButton(
                  tooltip: 'Kopiuj id lokalu',
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: r.id));
                    showMessage(context, 'Id lokalu w schowku.');
                  },
                  icon: const Glyph(AppIcons.copy, size: 18),
                ),
              IconButton(
                tooltip: 'Odśwież',
                onPressed: () {
                  _load();
                  setState(() => _statsVersion++);
                },
                icon: const Glyph(AppIcons.arrowsClockwise, size: 18),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 0, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(r?.name ?? 'Lokal', style: text.headlineSmall, maxLines: 2, overflow: TextOverflow.ellipsis),
                      if (r != null && r.place.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(r.place, style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
                      ],
                      if (r != null) ...[
                        const SizedBox(height: 10),
                        Wrap(spacing: 6, runSpacing: 6, children: restaurantBadges(r)),
                      ],
                    ],
                  ),
                ),
                if (r != null && (canRemote || decisions.isNotEmpty)) ...[
                  const SizedBox(width: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (canRemote)
                        OutlinedButton.icon(
                          onPressed: _busy ? null : () => _openRemote(r.name),
                          icon: const Glyph(AppIcons.monitor, size: 16),
                          label: const Text('Zdalne sterowanie'),
                        ),
                      ...decisions,
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SegmentedTabs<RestaurantTab>(
                options: [for (final t in RestaurantTab.values) (t, t.label)],
                selected: _tab,
                onChanged: (t) => setState(() => _tab = t),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );

    final Widget body;
    if (d == null) {
      body = _error != null ? ErrorView(error: _error!, onRetry: _load) : const LoadingView();
    } else {
      body = ProviderScope(
        key: ValueKey(_statsVersion),
        overrides: devStatsOverrides(_statsRepository, _panelRestaurant!),
        child: TabContent(
          tab: _tab,
          child: switch (_tab) {
            RestaurantTab.info => _InfoTab(
              details: d,
              request: widget.request,
              hint: !canDecide
                  ? null
                  : canVerify
                  ? 'Sprawdź dane lokalu i właściciela, zanim zweryfikujesz.'
                  : pendingPro != null
                  ? 'Plan Pro włączaj dopiero po wpłacie za fakturę.'
                  : null,
              onSaveOwner: canOwner ? _saveOwner : null,
              remote: canRemote ? _remote : null,
            ),
            RestaurantTab.stats => const StatsScreen(),
            RestaurantTab.team => const TeamStatsScreen(),
          },
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [header, Expanded(child: body)],
    );
  }
}

/// Informacje o lokalu: po lewej lokal i aktywność, po prawej dane właściciela, konta i zamówienia Pro (na wąskim
/// oknie jedno pod drugim).
class _InfoTab extends StatelessWidget {
  const _InfoTab({
    required this.details,
    required this.request,
    required this.hint,
    required this.onSaveOwner,
    this.remote,
  });

  final DevRestaurantDetails details;
  final SiteRequest? request;
  final String? hint;

  /// Null: stanowisko bez uprawnienia „Dane właściciela” (bez „Edytuj”).
  final Future<void> Function(Map<String, String> owner)? onSaveOwner;

  /// Ostatnie sesje zdalnego sterowania lokalu.
  final List<RemoteVisit>? remote;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final d = details;
    final r = d.restaurant;
    final req = request;

    final left = [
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
        children: [
          if (r.cuisine != null) FactRow('Kuchnia', cuisineLabel(r.cuisine!)),
          if (r.address != null) FactRow('Adres', [r.address!, ?r.city].join(', ')),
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
          if (r.addedBy != null) FactRow('Kto dodał', r.addedBy!.description),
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
        title: 'Aktywność',
        children: [
          FactRow('Pracownicy', '${d.staff}'),
          FactRow('Pozycje menu', '${d.menuItems}'),
          FactRow('Zamówienia (30 dni)', '${d.orders30d}'),
          FactRow('Rezerwacje (30 dni)', '${d.reservations30d}'),
          FactRow('Ostatnie zamówienie', d.lastOrderAt == null ? 'brak' : whenText(d.lastOrderAt!)),
        ],
      ),
    ];

    final right = [
      OwnerDetailsGroup(key: ValueKey(d.owner), owner: d.owner, onSave: onSaveOwner),
      FactGroup(
        title: 'Konta w panelu',
        children: [
          if (d.accounts.isEmpty)
            Text('Lokal nie ma jeszcze kont.', style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
          for (final a in d.accounts)
            FactRow(
              'Konto (${_role(a.role)})',
              [a.email, if (a.since != null) 'od ${DateFormat('d MMM y', 'pl_PL').format(a.since!)}'].join(' · '),
            ),
        ],
      ),
      if (remote case final visits?)
        FactGroup(
          title: 'Zdalne sterowanie',
          children: [
            if (visits.isEmpty)
              Text(
                'Nikt z zespołu nie otwierał jeszcze panelu tego lokalu.',
                style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
              ),
            for (final v in visits) FactRow(whenText(v.startedAt), _visitText(v)),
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
      if (hint != null) ...[
        const SizedBox(height: 16),
        Text(hint!, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
      ],
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 0, 28, 32),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1240),
            child: LayoutBuilder(
              builder: (context, c) {
                if (c.maxWidth < 900) {
                  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [...left, ...right]);
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: left)),
                    const SizedBox(width: 24),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: right)),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// „Dane właściciela” (11.12.2026, prośba użytkownika: „w TableDev daj możliwość wpisywania »Dane właściciela«”):
/// pola z `restaurant_owner_details`, „Edytuj” zamienia je w formularz, „Zapisz” wysyła wszystkie naraz
/// (`dev_set_owner_details`, 0115). Panel lokalu pokazuje je tylko do odczytu.
class OwnerDetailsGroup extends StatefulWidget {
  const OwnerDetailsGroup({super.key, required this.owner, this.onSave});

  final Map<String, String> owner;
  /// Null: tylko do odczytu (stanowisko bez uprawnienia „Dane właściciela”).
  final Future<void> Function(Map<String, String> owner)? onSave;

  @override
  State<OwnerDetailsGroup> createState() => _OwnerDetailsGroupState();
}

class _OwnerDetailsGroupState extends State<OwnerDetailsGroup> {
  bool _editing = false;
  bool _saving = false;
  final _controllers = {for (final (key, _) in ownerFields) key: TextEditingController()};
  final _errors = <String, String>{};

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _edit() {
    for (final (key, _) in ownerFields) {
      _controllers[key]!.text = widget.owner[key] ?? '';
    }
    setState(() {
      _errors.clear();
      _editing = true;
    });
  }

  /// Te same zasady co w bazie, żeby błąd był od razu przy polu.
  Map<String, String> _validate(Map<String, String> v) {
    final errors = <String, String>{};
    final nip = (v['nip'] ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    if (nip.isNotEmpty && nip.length != 10) errors['nip'] = 'NIP ma 10 cyfr.';
    final email = (v['email'] ?? '').trim();
    if (email.isNotEmpty && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      errors['email'] = 'Sprawdź adres e-mail.';
    }
    final phone = (v['phone'] ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    if (phone.isNotEmpty && phone.length < 9) errors['phone'] = 'Telefon ma co najmniej 9 cyfr.';
    return errors;
  }

  Future<void> _save() async {
    final values = {for (final (key, _) in ownerFields) key: _controllers[key]!.text.trim()};
    final errors = _validate(values);
    setState(() {
      _errors
        ..clear()
        ..addAll(errors);
    });
    if (errors.isNotEmpty) return;
    setState(() => _saving = true);
    try {
      await widget.onSave!(values);
      if (mounted) setState(() => _editing = false);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final owner = widget.owner;
    final updated = DateTime.tryParse(owner['updated_at'] ?? '')?.toLocal();

    if (!_editing) {
      final filled = [for (final (key, label) in ownerFields) if (owner[key] case final v?) FactRow(label, v)];
      return FactGroup(
        title: 'Dane właściciela',
        trailing: widget.onSave == null ? null : TextButton.icon(
          onPressed: _edit,
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 32),
            fixedSize: const Size.fromHeight(32),
            padding: const EdgeInsets.symmetric(horizontal: 10),
          ),
          icon: const Glyph(AppIcons.pencil, size: 16),
          label: Text(filled.isEmpty ? 'Uzupełnij' : 'Edytuj'),
        ),
        children: [
          if (filled.isEmpty)
            Text('Brak danych właściciela.', style: text.bodyMedium?.copyWith(color: AppColors.textMuted))
          else ...[
            ...filled,
            if (updated != null) FactRow('Zmienione', _date(updated)),
          ],
        ],
      );
    }

    return FactGroup(
      title: 'Dane właściciela',
      children: [
        for (final (key, label) in ownerFields)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: SheetField(
              label: label,
              child: TextField(
                controller: _controllers[key],
                enabled: !_saving,
                keyboardType: switch (key) {
                  'phone' => TextInputType.phone,
                  'email' => TextInputType.emailAddress,
                  'nip' => TextInputType.number,
                  _ => TextInputType.text,
                },
                minLines: 1,
                maxLines: key == 'company_address' ? 2 : 1,
                onChanged: (_) {
                  if (_errors.remove(key) != null) setState(() {});
                },
                decoration: sheetInput(
                  hint: switch (key) {
                    'phone' => '+48 600 100 200',
                    'nip' => '10 cyfr',
                    _ => null,
                  },
                ).copyWith(errorText: _errors[key]),
              ),
            ),
          ),
        const SizedBox(height: 8),
        Text(
          'Puste pole usuwa wartość. Lokal widzi te dane w panelu (Ustawienia lokalu → Lokal) tylko do odczytu.',
          style: text.bodySmall?.copyWith(color: AppColors.textMuted),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: _saving ? null : () => setState(() => _editing = false),
              style: TextButton.styleFrom(foregroundColor: AppColors.textMuted),
              child: const Text('Anuluj'),
            ),
            const SizedBox(width: 8),
            FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Zapisywanie…' : 'Zapisz')),
          ],
        ),
      ],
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
    this.address,
    this.current,
  });

  final String title;
  final String message;
  final String action;
  final bool destructive;
  final bool coordinates;

  /// Położenie z bazy adresów (0128): wpisuje się samo, jeśli nikt nie zdążył wkleić innego.
  final Future<AddressMatch?>? address;

  /// Obecne położenie lokalu (podpowiedź w polu).
  final String? current;

  @override
  State<DecisionDialog> createState() => _DecisionDialogState();
}

class _DecisionDialogState extends State<DecisionDialog> {
  final _coords = TextEditingController();
  final _note = TextEditingController();
  String? _coordsError;
  AddressMatch? _match;

  @override
  void initState() {
    super.initState();
    widget.address?.then((match) {
      if (!mounted || match == null || _coords.text.isNotEmpty) return;
      setState(() => _match = match);
      _coords.text =
          '${match.point.latitude.toStringAsFixed(6)}, ${match.point.longitude.toStringAsFixed(6)}';
    });
  }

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
                  helperText: _match == null ? null : 'Według adresu: ${_match!.label}',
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
