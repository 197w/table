import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/models.dart';
import '../../data/providers.dart';
import '../../shared/menu_photo.dart';
import '../../shared/panel_select.dart';
import '../../shared/panel_widgets.dart';
import '../../shared/side_panel.dart';
import 'delivery_fee_card.dart';
import 'extensions_section.dart';
import 'schedule_conflicts.dart';
import 'settings_categories.dart';
import 'waiter_settlement_card.dart';

export 'settings_categories.dart';

const _weekdays = ['Poniedziałek', 'Wtorek', 'Środa', 'Czwartek', 'Piątek', 'Sobota', 'Niedziela'];

/// Ostatnio otwarta kategoria ustawień: wraca po przejściu do innej zakładki.
class SettingsCategoryNotifier extends Notifier<SettingsCategory> {
  @override
  SettingsCategory build() => SettingsCategory.venue;

  void set(SettingsCategory category) => state = category;
}

final settingsCategoryProvider = NotifierProvider<SettingsCategoryNotifier, SettingsCategory>(
  SettingsCategoryNotifier.new,
);

/// „Ustawienia lokalu” (od 08.12.2026 z kategoriami, prośba użytkownika: „zmień UI Ustawienia, posegreguj je
/// dokładnie, dodaj przyciski np. Dostawy”; „Dane lokalu przenieś do Ustawienia”). Układ jak ustawienia w UniFi:
/// po lewej zwijany panel z wyszukiwaniem i przyciskami kategorii ([SettingsCategory]), po prawej sekcje wybranej
/// kategorii w jednej kolumnie (`SettingsSection` i `SettingsRow`). Dawna zakładka „Dane lokalu” (`/lokal`) to
/// kategoria „Lokal” i „Godziny otwarcia”; stary adres przekierowuje tutaj.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, this.category});

  /// Kategoria z adresu (`/ustawienia?kategoria=dostawy`). Null: ostatnio otwarta.
  final SettingsCategory? category;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _search = TextEditingController();
  bool _panelOpen = true;
  late SettingsCategory _category = widget.category ?? ref.read(settingsCategoryProvider);

  @override
  void initState() {
    super.initState();
    // Kategoria z adresu zostaje zapamiętana (po zbudowaniu: provider zmienia się poza budowaniem drzewa).
    if (widget.category case final c?) Future.microtask(() => ref.read(settingsCategoryProvider.notifier).set(c));
  }

  @override
  void didUpdateWidget(SettingsScreen old) {
    super.didUpdateWidget(old);
    if (widget.category case final c? when c != old.category) _open(c);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _open(SettingsCategory c) {
    setState(() => _category = c);
    Future.microtask(() => ref.read(settingsCategoryProvider.notifier).set(c));
  }

  @override
  Widget build(BuildContext context) {
    final restaurant = ref.watch(currentRestaurantProvider);
    if (restaurant == null) return const LoadingView();
    // Kategorie odinstalowanych rozszerzeń znikają (np. „Rezerwacje” bez rozszerzenia Rezerwacje).
    final visible = [
      for (final c in SettingsCategory.values)
        if (c.visibleWith(restaurant.removedExtensions)) c,
    ];
    final category = visible.contains(_category) ? _category : SettingsCategory.extensions;
    final async = ref.watch(profileProvider(restaurant.id));
    final query = _search.text;
    final matches = [
      for (final c in visible)
        if (c.match(query) case final hit?) (c, hit),
    ];

    final panel = SidePanel(
      header: const PanelTitle(icon: AppIcons.gear, title: 'Ustawienia lokalu'),
      search: _search,
      searchHint: 'Szukaj ustawienia',
      onSearch: () => setState(() {}),
      children: [
        if (matches.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
            child: Text(
              'Nic nie pasuje do „${query.trim()}”.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
          ),
        for (final (c, hit) in matches)
          _CategoryButton(category: c, hint: hit.isEmpty ? null : hit, selected: c == category, onTap: () => _open(c)),
      ],
    );

    final content = async.when(
      loading: () => const LoadingView(),
      error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(profileProvider(restaurant.id))),
      data: (profile) {
        final sections = _sections(category, profile, restaurant);
        // Każda kategoria ma własne przewijanie od góry; zmiana kategorii jak zmiana zakładki.
        return TabContent(
          tab: category,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(32, 24, 32, 40),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 860),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _CategoryHeader(category: category),
                    if (!restaurant.canManage && category != SettingsCategory.computer) ...[
                      const SizedBox(height: 16),
                      _ReadOnlyNote(
                        message: category == SettingsCategory.inventory
                            ? 'Okres inwentaryzacji zmienia osoba z uprawnieniem do składników.'
                            : 'Ustawienia lokalu zmienia kierownik albo właściciel.',
                      ),
                    ],
                    for (final section in sections) ...[const SizedBox(height: 28), section],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    return SidePanelLayout(
      open: _panelOpen,
      onToggle: () => setState(() => _panelOpen = !_panelOpen),
      panel: panel,
      content: content,
    );
  }

  /// Sekcje kategorii, od góry do dołu.
  List<Widget> _sections(SettingsCategory category, RestaurantProfile profile, PanelRestaurant restaurant) {
    final manage = restaurant.canManage;
    return switch (category) {
      SettingsCategory.venue => [
        // Widoczność i banner na górze (27.11.2026, prośba użytkownika: „Widoczność w aplikacji przenieś do Dane
        // lokalu”; od 08.12.2026 kategoria „Lokal” w Ustawieniach).
        RestaurantVisibilityCard(restaurant: restaurant, editable: manage, hasBanner: profile.coverUrl != null),
        _BannerCard(profile: profile, listed: restaurant.listed, editable: manage),
        _DetailsForm(key: ValueKey('dane-${profile.id}'), profile: profile, editable: manage),
        // Dane właściciela czyta i zmienia tylko kierownik i właściciel.
        if (manage) _OwnerCard(restaurantId: profile.id),
      ],
      SettingsCategory.hours => [
        _HoursForm(key: ValueKey('godziny-${profile.id}'), profile: profile, editable: manage),
        _ExceptionsCard(profile: profile, editable: manage),
        _DayCloseCard(profile: profile, editable: manage),
      ],
      SettingsCategory.settlements => [WaiterSettlementCard(restaurantId: profile.id, editable: manage)],
      SettingsCategory.reservations => [
        _ReservationSettingsCard(key: ValueKey('rezerwacje-${profile.id}'), profile: profile, editable: manage),
        _DepositCard(key: ValueKey('zadatek-${profile.id}'), profile: profile, editable: manage),
      ],
      SettingsCategory.delivery => [
        _DeliveryCard(
          key: ValueKey('dostawa-${profile.id}'),
          profile: profile,
          editable: manage,
          pro: restaurant.isPro,
        ),
        DeliveryFeeCard(
          key: ValueKey('oplata-${profile.id}-${profile.delivery.feeGrosze}-${profile.delivery.feeTiers.length}'),
          profile: profile,
          editable: manage && restaurant.isPro,
        ),
        _DeliveryRulesCard(
          key: ValueKey('zasady-${profile.id}'),
          profile: profile,
          editable: manage,
          pro: restaurant.isPro,
        ),
        _PlatformsCard(profile: profile, editable: manage),
      ],
      SettingsCategory.staff => [_SchedulePeriodCard(profile: profile, editable: manage)],
      SettingsCategory.inventory => [
        _InventoryPeriodCard(
          profile: profile,
          editable: ref.watch(memberPermissionsProvider).contains('inventory_edit'),
        ),
      ],
      SettingsCategory.extensions => [ExtensionsSection(restaurant: restaurant)],
      SettingsCategory.computer => [const _ThisComputerCard()],
    };
  }
}

/// Przycisk kategorii w panelu: ikona, nazwa i opis (przy wyszukiwaniu pasujący wiersz). Wybrana w kolorze akcentu
/// na jasnym tle, jak zakładki w ustawieniach UniFi.
class _CategoryButton extends StatefulWidget {
  const _CategoryButton({required this.category, required this.selected, required this.onTap, this.hint});

  final SettingsCategory category;
  final bool selected;
  final VoidCallback onTap;

  /// Pasujący wiersz przy wyszukiwaniu, zamiast opisu.
  final String? hint;

  @override
  State<_CategoryButton> createState() => _CategoryButtonState();
}

class _CategoryButtonState extends State<_CategoryButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final selected = widget.selected;
    final color = selected ? AppColors.accent : AppColors.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Semantics(
        button: true,
        selected: selected,
        label: widget.category.label,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: selected
                    ? AppColors.accentTint
                    : _hover
                    ? AppColors.surfaceRaised
                    : null,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Glyph(
                      selected ? widget.category.icon.duotone : widget.category.icon,
                      size: 20,
                      color: selected ? AppColors.accent : AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.category.label,
                          style: text.bodyMedium?.copyWith(color: color, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.hint ?? widget.category.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall?.copyWith(
                            color: widget.hint != null ? AppColors.accent : AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Nazwa i opis kategorii nad jej sekcjami.
class _CategoryHeader extends StatelessWidget {
  const _CategoryHeader({required this.category});

  final SettingsCategory category;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          Glyph(category.icon.duotone, size: 28, color: AppColors.accent),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(category.label, style: text.headlineSmall),
                const SizedBox(height: 2),
                Text(category.description, style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Informacja o podglądzie bez prawa do zmian, nad sekcjami kategorii.
class _ReadOnlyNote extends StatelessWidget {
  const _ReadOnlyNote({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceRaised,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.ring),
      ),
      child: Row(
        children: [
          Glyph(AppIcons.lock, size: 16, color: AppColors.textMuted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(message, style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
          ),
        ],
      ),
    );
  }
}

/// Widoczność lokalu w aplikacji dla klientów (24.11.2026, prośba użytkownika; od 27.11.2026 na górze „Dane lokalu”,
/// wcześniej w Ustawieniach lokalu). Wyłączony lokal znika w aplikacji Table (wyszukiwarka, strona lokalu, rezerwacje
/// i zamówienia), a złożone rezerwacje i zamówienia zostają. Włączyć może tylko lokal już zweryfikowany przez Table
/// (0096) i tylko z bannerem (0099, 27.11.2026, prośba użytkownika).
class RestaurantVisibilityCard extends ConsumerStatefulWidget {
  const RestaurantVisibilityCard({
    super.key,
    required this.restaurant,
    required this.editable,
    required this.hasBanner,
  });

  final PanelRestaurant restaurant;
  final bool editable;

  /// Lokal ma banner w „Dane lokalu”. Bez niego widoczności nie da się włączyć.
  final bool hasBanner;

  @override
  ConsumerState<RestaurantVisibilityCard> createState() => _RestaurantVisibilityCardState();
}

class _RestaurantVisibilityCardState extends ConsumerState<RestaurantVisibilityCard> {
  bool _busy = false;

  Future<void> _set(bool listed) async {
    if (!listed) {
      final ok = await confirm(
        context,
        title: 'Ukryć lokal w aplikacji?',
        message:
            'Klienci przestaną widzieć lokal w aplikacji Table: nie znajdą go w wyszukiwarce, nie zarezerwują '
            'stolika i nie złożą zamówienia. Złożone rezerwacje i zamówienia zostają. Włączysz to tutaj w każdej chwili.',
        action: 'Ukryj lokal',
        destructive: true,
      );
      if (!ok) return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).setListed(widget.restaurant.id, listed);
      ref.invalidate(restaurantsProvider);
      if (mounted) {
        showMessage(
          context,
          listed ? 'Lokal jest znowu widoczny w aplikacji.' : 'Lokal jest ukryty w aplikacji.',
          tone: ToastTone.success,
        );
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final listed = widget.restaurant.listed;
    // Ukryty lokal bez banneru: przełącznik wyłączony, z powodem (baza i tak by odmówiła).
    final blocked = !listed && !widget.hasBanner;
    return SettingsSection(
      title: 'Widoczność w aplikacji',
      children: [
        SettingsRow(
          title: 'Lokal widoczny dla klientów',
          description: listed
              ? 'Klienci znajdą lokal w aplikacji Table i mogą rezerwować stolik oraz zamawiać.'
              : blocked
              ? 'Lokal jest ukryty. Żeby go włączyć, dodaj najpierw banner poniżej.'
              : 'Lokal jest ukryty: nie ma go w wyszukiwarce i nie przyjmuje rezerwacji ani zamówień z aplikacji.',
          descriptionColor: blocked ? AppColors.warning : null,
          trailing: Switch(value: listed, onChanged: widget.editable && !_busy && !blocked ? _set : null),
        ),
      ],
    );
  }
}

/// Platformy dostaw (Glovo, Uber Eats, Wolt…): w podsumowaniu dnia przy każdej wpisuje się kwotę sprzedaży.
/// Liczone osobno, poza kasą fiskalną i obrotem w panelu.
class _PlatformsCard extends ConsumerStatefulWidget {
  const _PlatformsCard({required this.profile, required this.editable});

  final RestaurantProfile profile;
  final bool editable;

  @override
  ConsumerState<_PlatformsCard> createState() => _PlatformsCardState();
}

class _PlatformsCardState extends ConsumerState<_PlatformsCard> {
  static const _suggestions = ['Glovo', 'Uber Eats', 'Wolt', 'Pyszne.pl', 'Bolt Food'];
  final _name = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save(List<String> names) async {
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).setDeliveryPlatforms(widget.profile.id, names);
      ref.invalidate(profileProvider(widget.profile.id));
      _name.clear();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _add(String name) {
    final clean = name.trim();
    if (clean.isEmpty) return;
    final names = widget.profile.delivery.deliveryPlatforms;
    if (names.any((n) => n.toLowerCase() == clean.toLowerCase())) {
      _name.clear();
      return;
    }
    _save([...names, clean]);
  }

  @override
  Widget build(BuildContext context) {
    final names = widget.profile.delivery.deliveryPlatforms;
    final missing = [
      for (final s in _suggestions)
        if (!names.any((n) => n.toLowerCase() == s.toLowerCase())) s,
    ];
    return SettingsSection(
      title: 'Platformy dostaw',
      description:
          'W podsumowaniu dnia przy każdej platformie wpiszesz kwotę sprzedaży. Liczy się osobno, '
          'poza kasą fiskalną i obrotem w panelu.',
      children: [
        if (names.isEmpty) const SettingsRow(title: 'Brak platform', muted: true),
        for (final n in names)
          SettingsRow(
            title: n,
            trailing: widget.editable
                ? DeleteButton(
                    tooltip: 'Usuń $n',
                    onPressed: _busy ? null : () => _save([...names]..remove(n)),
                    size: 18,
                  )
                : null,
          ),
        if (widget.editable)
          SettingsRow(
            title: 'Dodaj platformę',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 220,
                  child: TextField(
                    controller: _name,
                    enabled: !_busy,
                    maxLength: 40,
                    onSubmitted: _add,
                    decoration: const InputDecoration(hintText: 'Nazwa platformy', counterText: ''),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(onPressed: _busy ? null : () => _add(_name.text), child: const Text('Dodaj')),
              ],
            ),
            below: missing.isEmpty
                ? null
                : Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final m in missing)
                        ActionChip(
                          avatar: const Glyph(AppIcons.plus, size: 14),
                          label: Text(m),
                          onPressed: _busy ? null : () => _add(m),
                        ),
                    ],
                  ),
          ),
      ],
    );
  }
}

/// Ustawienia tylko tego komputera (nie całego lokalu): uruchamianie panelu na pełnym ekranie.
class _ThisComputerCard extends ConsumerWidget {
  const _ThisComputerCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fullscreen = ref.watch(startFullscreenProvider);
    return SettingsSection(
      title: 'Ten komputer',
      children: [
        SettingsRow(
          title: 'Automatyczne uruchamianie w pełnym ekranie',
          description: fullscreen
              ? 'Panel startuje bez ramki okna i paska zadań. Wyłącz, żeby wrócić do okna.'
              : 'Panel otwiera się na całe okno. Włącz, żeby startował na pełnym ekranie, bez paska zadań.',
          trailing: Switch(value: fullscreen, onChanged: (v) => ref.read(startFullscreenProvider.notifier).set(v)),
        ),
      ],
    );
  }
}

/// Rezerwacje w aplikacji Table: co ile minut goście wybierają godzinę i największa grupa w jednej rezerwacji.
class _ReservationSettingsCard extends ConsumerStatefulWidget {
  const _ReservationSettingsCard({super.key, required this.profile, required this.editable});

  final RestaurantProfile profile;
  final bool editable;

  @override
  ConsumerState<_ReservationSettingsCard> createState() => _ReservationSettingsCardState();
}

class _ReservationSettingsCardState extends ConsumerState<_ReservationSettingsCard> {
  late int _interval = widget.profile.slotIntervalMin;
  late int _maxParty = widget.profile.maxPartySize;
  bool _busy = false;

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).updateProfile(widget.profile.id, {
        'slot_interval_min': _interval,
        'max_party_size': _maxParty,
      });
      ref.invalidate(profileProvider(widget.profile.id));
      if (mounted) showMessage(context, 'Ustawienia rezerwacji zapisane.', tone: ToastTone.success);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final enabled = widget.editable && !_busy;
    return SettingsSection(
      title: 'Rezerwacje w aplikacji',
      footer: widget.editable ? FilledButton(onPressed: _busy ? null : _save, child: const Text('Zapisz')) : null,
      children: [
        SettingsRow(
          title: 'Co ile minut goście wybierają godzinę',
          trailing: IgnorePointer(
            ignoring: !enabled,
            child: SegmentedTabs<int>(
              options: const [(15, '15 min'), (30, '30 min')],
              selected: _interval,
              onChanged: (v) => setState(() => _interval = v),
            ),
          ),
        ),
        SettingsRow(
          title: 'Największa grupa w jednej rezerwacji',
          trailing: _PeopleStepper(
            value: _maxParty,
            min: 1,
            enabled: enabled,
            onChanged: (v) => setState(() => _maxParty = v),
            style: text.labelLarge,
          ),
        ),
      ],
    );
  }
}

/// Liczba osób z przyciskami „mniej” i „więcej” (1–30).
class _PeopleStepper extends StatelessWidget {
  const _PeopleStepper({
    required this.value,
    required this.min,
    required this.enabled,
    required this.onChanged,
    required this.style,
  });

  final int value;
  final int min;
  final bool enabled;
  final ValueChanged<int> onChanged;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Mniej osób',
          icon: const Glyph(AppIcons.minus, size: 18),
          onPressed: enabled && value > min ? () => onChanged(value - 1) : null,
        ),
        SizedBox(
          width: 72,
          child: Text(
            Fmt.people(value),
            textAlign: TextAlign.center,
            style: style?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
          ),
        ),
        IconButton(
          tooltip: 'Więcej osób',
          icon: const Glyph(AppIcons.plus, size: 18),
          onPressed: enabled && value < 30 ? () => onChanged(value + 1) : null,
        ),
      ],
    );
  }
}

/// Zadatek przy rezerwacji w aplikacji: od ilu osób i ile za osobę. Gość płaci przy rezerwacji,
/// zadatek odejmuje się od rachunku, odwołanie go zwraca, a nieobecność nie.
class _DepositCard extends ConsumerStatefulWidget {
  const _DepositCard({super.key, required this.profile, required this.editable});

  final RestaurantProfile profile;
  final bool editable;

  @override
  ConsumerState<_DepositCard> createState() => _DepositCardState();
}

class _DepositCardState extends ConsumerState<_DepositCard> {
  late bool _on = widget.profile.depositMinParty != null;
  late int _minParty = widget.profile.depositMinParty ?? 6;
  late final _amount = TextEditingController(
    text: widget.profile.depositPerPersonGrosze == null ? '50' : groszeToText(widget.profile.depositPerPersonGrosze!),
  );
  bool _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final perPerson = parseGrosze(_amount.text);
    if (_on && (perPerson == null || perPerson < 100)) {
      showMessage(context, 'Wpisz kwotę za osobę, od 1 zł.', tone: ToastTone.warning);
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(repositoryProvider)
          .setDeposit(widget.profile.id, minParty: _on ? _minParty : null, perPersonGrosze: _on ? perPerson : null);
      ref.invalidate(profileProvider(widget.profile.id));
      if (mounted) showMessage(context, _on ? 'Zadatek zapisany.' : 'Zadatek wyłączony.', tone: ToastTone.success);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final enabled = widget.editable && !_busy;
    final perPerson = parseGrosze(_amount.text);
    return SettingsSection(
      title: 'Zadatek przy rezerwacji',
      footer: widget.editable ? FilledButton(onPressed: _busy ? null : _save, child: const Text('Zapisz')) : null,
      children: [
        SettingsRow(
          title: 'Gość płaci zadatek w aplikacji Table',
          trailing: Switch(value: _on, onChanged: enabled ? (v) => setState(() => _on = v) : null),
        ),
        if (_on) ...[
          SettingsRow(
            title: 'Od ilu osób',
            trailing: _PeopleStepper(
              value: _minParty,
              min: 1,
              enabled: enabled,
              onChanged: (v) => setState(() => _minParty = v),
              style: text.labelLarge,
            ),
          ),
          SettingsRow(
            title: 'Kwota za osobę',
            description: perPerson == null
                ? null
                : 'Na przykład ${Fmt.people(_minParty)}: ${Fmt.price(perPerson * _minParty)}. '
                      'Odwołanie zwraca zadatek, nieobecność nie.',
            trailing: SizedBox(
              width: 140,
              child: TextField(
                controller: _amount,
                enabled: enabled,
                onChanged: (_) => setState(() {}),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
                textAlign: TextAlign.right,
                decoration: const InputDecoration(suffixText: 'zł'),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Co ile lokal robi inwentaryzację. Zmiana z uprawnieniem „Edytowanie składników”.
/// Zamknięcie dnia (0079, 8.11.2026, prośba użytkownika): lokal otwarty po północy ustawia godzinę, do której
/// sprzedaż liczy się do poprzedniego dnia (podsumowanie dnia, statystyki, Historia zamówień, eksport). Od 0114
/// dzień kończy „Zakończ dzień” w Podsumowaniu dnia; ta godzina liczy dni sprzed pierwszego zakończenia
/// i statystyki dzień po dniu.
class _DayCloseCard extends ConsumerStatefulWidget {
  const _DayCloseCard({required this.profile, required this.editable});

  final RestaurantProfile profile;
  final bool editable;

  @override
  ConsumerState<_DayCloseCard> createState() => _DayCloseCardState();
}

class _DayCloseCardState extends ConsumerState<_DayCloseCard> {
  bool _busy = false;

  static final _options = [
    for (var m = 0; m <= 6 * 60; m += 30)
      '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}',
  ];

  Future<void> _set(String value) async {
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).updateProfile(widget.profile.id, {'day_close': value});
      ref
        ..invalidate(profileProvider(widget.profile.id))
        ..invalidate(restaurantsProvider);
      if (mounted) {
        showMessage(
          context,
          value == '00:00'
              ? 'Dzień kończy się o północy.'
              : 'Dzień kończy się o $value: sprzedaż po północy liczy się do poprzedniego dnia.',
        );
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.profile.dayClose;
    return SettingsSection(
      title: 'Zamknięcie dnia',
      children: [
        SettingsRow(
          title: 'Dzień kończy się o',
          description:
              'Dzień kończy przycisk „Zakończ dzień” w Podsumowaniu dnia. Ta godzina liczy dni sprzed pierwszego '
              'zakończenia i statystyki dzień po dniu: lokal otwarty do 2 w nocy ustawia 02:00.',
          trailing: SizedBox(
            width: 190,
            child: PanelSelect<String>(
              key: ValueKey(current),
              initialValue: _options.contains(current) ? current : null,
              items: [
                for (final o in _options) DropdownMenuItem(value: o, child: Text(o == '00:00' ? '00:00 (północ)' : o)),
              ],
              onChanged: !widget.editable || _busy
                  ? null
                  : (v) {
                      if (v != null && v != current) _set(v);
                    },
            ),
          ),
        ),
      ],
    );
  }
}

class _InventoryPeriodCard extends ConsumerStatefulWidget {
  const _InventoryPeriodCard({required this.profile, required this.editable});

  final RestaurantProfile profile;
  final bool editable;

  @override
  ConsumerState<_InventoryPeriodCard> createState() => _InventoryPeriodCardState();
}

class _InventoryPeriodCardState extends ConsumerState<_InventoryPeriodCard> {
  bool _busy = false;

  Future<void> _set(String period) async {
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).setInventoryPeriod(widget.profile.id, period);
      ref.invalidate(profileProvider(widget.profile.id));
      if (mounted) showMessage(context, 'Inwentaryzacja: ${inventoryPeriodLabel(period).toLowerCase()}.');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SettingsSection(
      title: 'Inwentaryzacja',
      children: [
        SettingsRow(
          title: 'Co ile lokal robi inwentaryzację',
          trailing: IgnorePointer(
            ignoring: !widget.editable || _busy,
            child: SegmentedTabs<String>(
              options: inventoryPeriods,
              selected: widget.profile.inventoryPeriod,
              onChanged: _set,
            ),
          ),
        ),
      ],
    );
  }
}

class _DetailsForm extends ConsumerStatefulWidget {
  const _DetailsForm({super.key, required this.profile, required this.editable});

  final RestaurantProfile profile;
  final bool editable;

  @override
  ConsumerState<_DetailsForm> createState() => _DetailsFormState();
}

class _DetailsFormState extends ConsumerState<_DetailsForm> {
  late final _name = TextEditingController(text: widget.profile.name);
  late final _description = TextEditingController(text: widget.profile.description ?? '');
  late final _address = TextEditingController(text: widget.profile.address);
  late final _city = TextEditingController(text: widget.profile.city);
  late final _phone = TextEditingController(text: widget.profile.phone);
  late String _cuisine = widget.profile.cuisine;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _description, _address, _city, _phone]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty ||
        _address.text.trim().isEmpty ||
        _city.text.trim().isEmpty ||
        _phone.text.trim().isEmpty) {
      showMessage(context, 'Uzupełnij nazwę, adres, miasto i telefon.');
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).updateProfile(widget.profile.id, {
        'name': _name.text.trim(),
        'description': _description.text.trim().isEmpty ? null : _description.text.trim(),
        'address': _address.text.trim(),
        'city': _city.text.trim(),
        'phone': _phone.text.replaceAll(' ', ''),
        'cuisine': _cuisine,
      });
      ref
        ..invalidate(profileProvider(widget.profile.id))
        ..invalidate(restaurantsProvider);
      if (mounted) showMessage(context, 'Dane lokalu zapisane.');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final enabled = widget.editable;
    final cuisines = {...cuisineNames};
    cuisines.putIfAbsent(_cuisine, () => cuisineLabel(_cuisine));

    Widget input(TextEditingController c, {int? maxLength, List<TextInputFormatter>? formatters}) => SizedBox(
      width: 320,
      child: TextField(
        controller: c,
        enabled: enabled,
        maxLength: maxLength,
        inputFormatters: formatters,
        decoration: const InputDecoration(counterText: ''),
      ),
    );

    return SettingsSection(
      title: 'Dane lokalu',
      description: 'Tak lokal widzą goście w aplikacji Table.',
      footer: enabled ? FilledButton(onPressed: _busy ? null : _save, child: const Text('Zapisz dane')) : null,
      children: [
        SettingsRow(title: 'Nazwa', trailing: input(_name, maxLength: 80)),
        SettingsRow(
          title: 'Kuchnia',
          trailing: SizedBox(
            width: 320,
            child: PanelSelect<String>(
              initialValue: _cuisine,
              items: [for (final e in cuisines.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: enabled ? (v) => setState(() => _cuisine = v!) : null,
            ),
          ),
        ),
        SettingsRow(
          title: 'Telefon do rezerwacji',
          trailing: input(_phone, formatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]'))]),
        ),
        SettingsRow(title: 'Adres', description: 'Ulica i numer.', trailing: input(_address, maxLength: 120)),
        SettingsRow(title: 'Miasto', trailing: input(_city, maxLength: 80)),
        SettingsRow(
          title: 'Opis',
          description: 'Czym wyróżnia się kuchnia, co warto zamówić. Widać go na stronie lokalu.',
          below: TextField(
            controller: _description,
            enabled: enabled,
            minLines: 3,
            maxLines: 6,
            maxLength: 600,
            decoration: const InputDecoration(hintText: 'Na przykład: pierogi lepione na miejscu, sezonowe nadzienia.'),
          ),
        ),
        SettingsRow(
          title: 'Poziom cen',
          description: 'Liczony z cen podanych w zweryfikowanych opiniach.',
          trailing: Text(Fmt.priceLevel(widget.profile.priceLevel), style: text.titleMedium),
        ),
      ],
    );
  }
}

/// Zamknięcie nie później niż otwarcie (12:00–02:00) to zamknięcie następnego dnia, po północy (24.11.2026, prośba
/// użytkownika). Zamknięcie o 24:00 to północ tego samego dnia.
bool closesNextDay(TimeOfDay opens, TimeOfDay closes) =>
    closes.hour * 60 + closes.minute <= opens.hour * 60 + opens.minute;

class _DayHours {
  _DayHours({required this.open, required this.opens, required this.closes});

  bool open;
  TimeOfDay opens;
  TimeOfDay closes;
}

class _HoursForm extends ConsumerStatefulWidget {
  const _HoursForm({super.key, required this.profile, required this.editable});

  final RestaurantProfile profile;
  final bool editable;

  @override
  ConsumerState<_HoursForm> createState() => _HoursFormState();
}

class _HoursFormState extends ConsumerState<_HoursForm> {
  late final List<_DayHours> _days = List.generate(7, (i) {
    OpeningHours? h;
    for (final x in widget.profile.hours) {
      if (x.weekday == i + 1) h = x;
    }
    return _DayHours(open: h != null, opens: _parse(h?.opens ?? '12:00'), closes: _parse(h?.closes ?? '22:00'));
  });
  bool _busy = false;

  static TimeOfDay _parse(String hm) {
    final parts = hm.split(':');
    return TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1]));
  }

  static String _format(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _pick(int day, bool opens) async {
    final d = _days[day];
    final picked = await pickTime(
      context,
      initial: opens ? d.opens : d.closes,
      allowEndOfDay: !opens,
      title: opens ? 'Otwarcie' : 'Zamknięcie',
    );
    if (picked == null) return;
    setState(() => opens ? d.opens = picked : d.closes = picked);
  }

  void _copyMondayToAll() {
    final m = _days.first;
    setState(() {
      for (final d in _days.skip(1)) {
        d
          ..open = m.open
          ..opens = m.opens
          ..closes = m.closes;
      }
    });
  }

  Future<void> _save() async {
    final hours = <OpeningHours>[];
    for (var i = 0; i < 7; i++) {
      final d = _days[i];
      if (!d.open) continue;
      final opensMin = d.opens.hour * 60 + d.opens.minute;
      final closesMin = d.closes.hour * 60 + d.closes.minute;
      if (closesMin == opensMin) {
        showMessage(
          context,
          '${_weekdays[i]}: zamknięcie musi być o innej godzinie niż otwarcie. Wcześniejsze niż otwarcie to zamknięcie '
          'po północy.',
        );
        return;
      }
      hours.add(OpeningHours(weekday: i + 1, opens: _format(d.opens), closes: _format(d.closes)));
    }
    setState(() => _busy = true);
    try {
      final repo = ref.read(repositoryProvider);
      await repo.setHours(widget.profile.id, hours);
      ref.invalidate(profileProvider(widget.profile.id));
      if (!mounted) return;
      showMessage(context, 'Godziny otwarcia zapisane.');

      // Rezerwacje przyjęte według starych godzin mogą teraz wypadać poza nimi.
      final conflicts = await findScheduleConflicts(
        ref,
        widget.profile.id,
        weekly: hours,
        exceptions: await repo.exceptions(widget.profile.id),
      );
      if (!mounted) return;
      await resolveScheduleConflicts(
        context,
        ref,
        widget.profile.id,
        conflicts,
        reason: 'Odwołana przez lokal: zmiana godzin otwarcia',
      );
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final enabled = widget.editable;
    return SettingsSection(
      title: 'Godziny otwarcia',
      description: 'Zamknięcie wcześniej niż otwarcie (np. 12:00–02:00) to zamknięcie po północy, następnego dnia.',
      footer: enabled
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(onPressed: _copyMondayToAll, child: const Text('Jak w poniedziałek')),
                const SizedBox(width: 8),
                FilledButton(onPressed: _busy ? null : _save, child: const Text('Zapisz godziny')),
              ],
            )
          : null,
      children: [
        for (var i = 0; i < 7; i++)
          SettingsRow(
            title: _weekdays[i],
            description: _days[i].open && closesNextDay(_days[i].opens, _days[i].closes)
                ? 'Zamknięcie następnego dnia'
                : null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_days[i].open) ...[
                  _TimeButton(value: _format(_days[i].opens), onTap: enabled ? () => _pick(i, true) : null),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text('–', style: text.bodyMedium),
                  ),
                  _TimeButton(value: _format(_days[i].closes), onTap: enabled ? () => _pick(i, false) : null),
                ] else
                  Text('Zamknięte', style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
                const SizedBox(width: 16),
                Switch(value: _days[i].open, onChanged: enabled ? (v) => setState(() => _days[i].open = v) : null),
              ],
            ),
          ),
      ],
    );
  }
}

/// Dni, w których lokal jest zamknięty albo pracuje w innych godzinach niż zwykle.
/// W te dni aplikacja pokazuje gościom tylko pasujące terminy.
class _ExceptionsCard extends ConsumerWidget {
  const _ExceptionsCard({required this.profile, required this.editable});

  final RestaurantProfile profile;
  final bool editable;

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final saved = await showDialog<OpeningException>(context: context, builder: (_) => const _ExceptionDialog());
    if (saved == null || !context.mounted) return;
    final repo = ref.read(repositoryProvider);
    try {
      await repo.saveException(profile.id, saved);
      ref.invalidate(exceptionsProvider(profile.id));
      if (!context.mounted) return;
      showMessage(context, 'Dzień wyjątkowy zapisany.');

      final conflicts = await findScheduleConflicts(
        ref,
        profile.id,
        weekly: profile.hours,
        exceptions: await repo.exceptions(profile.id),
      );
      if (!context.mounted) return;
      final day = Fmt.dayShort(saved.day);
      final note = saved.note?.trim();
      await resolveScheduleConflicts(
        context,
        ref,
        profile.id,
        [
          for (final r in conflicts)
            if (_sameDay(r.startsAt.toLocal(), saved.day)) r,
        ],
        reason: saved.closed
            ? 'Odwołana przez lokal: zamknięte $day${note == null || note.isEmpty ? '' : ' ($note)'}'
            : 'Odwołana przez lokal: zmiana godzin $day',
      );
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, OpeningException e) async {
    try {
      await ref.read(repositoryProvider).deleteException(profile.id, e.day);
      ref.invalidate(exceptionsProvider(profile.id));
    } catch (err) {
      if (context.mounted) showError(context, err);
    }
  }

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(exceptionsProvider(profile.id));

    final add = editable
        ? OutlinedButton.icon(
            onPressed: () => _add(context, ref),
            icon: const Glyph(AppIcons.plus, size: 16),
            label: const Text('Dodaj dzień'),
          )
        : null;
    return SettingsSection(
      title: 'Dni wyjątkowe',
      description:
          'Święto, remont, impreza zamknięta albo inne godziny w jeden dzień. W te dni goście widzą tylko '
          'pasujące terminy.',
      footer: add,
      children: async.when(
        loading: () => [const SizedBox(height: 60, child: LoadingView())],
        error: (e, _) => [SettingsRow(title: errorText(e), muted: true)],
        data: (items) => [
          if (items.isEmpty) const SettingsRow(title: 'Brak dni wyjątkowych', muted: true),
          for (final e in items)
            SettingsRow(
              title: Fmt.capitalize(Fmt.dayLong(e.day)),
              description: [
                e.closed ? 'Zamknięte' : '${e.opens}–${e.closes}',
                if (e.note != null && e.note!.isNotEmpty) e.note!,
              ].join(' · '),
              descriptionColor: e.closed ? AppColors.error : null,
              trailing: editable
                  ? DeleteButton(tooltip: 'Usuń dzień wyjątkowy', onPressed: () => _delete(context, ref, e), size: 18)
                  : null,
            ),
        ],
      ),
    );
  }
}

/// Wybór dnia, zamknięcia albo innych godzin i krótkiej notatki.
class _ExceptionDialog extends StatefulWidget {
  const _ExceptionDialog();

  @override
  State<_ExceptionDialog> createState() => _ExceptionDialogState();
}

class _ExceptionDialogState extends State<_ExceptionDialog> {
  DateTime? _day;
  bool _closed = true;
  TimeOfDay _opens = const TimeOfDay(hour: 12, minute: 0);
  TimeOfDay _closes = const TimeOfDay(hour: 18, minute: 0);
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  static String _format(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _day ?? now,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null) setState(() => _day = picked);
  }

  void _save() {
    final day = _day;
    if (day == null) {
      showMessage(context, 'Wybierz dzień.');
      return;
    }
    if (!_closed && _closes.hour * 60 + _closes.minute == _opens.hour * 60 + _opens.minute) {
      showMessage(context, 'Zamknięcie musi być o innej godzinie niż otwarcie. Wcześniejsze to zamknięcie po północy.');
      return;
    }
    Navigator.pop(
      context,
      OpeningException(
        day: day,
        closed: _closed,
        opens: _closed ? null : _format(_opens),
        closes: _closed ? null : _format(_closes),
        note: _note.text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AlertDialog(
      title: const Text('Dzień wyjątkowy'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutlinedButton.icon(
              onPressed: _pickDay,
              icon: const Glyph(AppIcons.calendar, size: 16),
              label: Text(_day == null ? 'Wybierz dzień' : Fmt.capitalize(Fmt.dayLong(_day!))),
            ),
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerLeft,
              child: SegmentedTabs<bool>(
                options: const [(true, 'Zamknięte'), (false, 'Inne godziny')],
                selected: _closed,
                onChanged: (v) => setState(() => _closed = v),
              ),
            ),
            if (!_closed) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  _TimeButton(
                    value: _format(_opens),
                    onTap: () async {
                      final t = await pickTime(context, initial: _opens);
                      if (t != null) setState(() => _opens = t);
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text('–', style: text.bodyMedium),
                  ),
                  _TimeButton(
                    value: _format(_closes),
                    onTap: () async {
                      final t = await pickTime(context, initial: _closes, allowEndOfDay: true, title: 'Zamknięcie');
                      if (t != null) setState(() => _closes = t);
                    },
                  ),
                  if (closesNextDay(_opens, _closes))
                    Padding(
                      padding: const EdgeInsets.only(left: 10),
                      child: Text('następnego dnia', style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            TextField(
              controller: _note,
              maxLength: 120,
              decoration: const InputDecoration(
                labelText: 'Notatka (opcjonalnie)',
                hintText: 'Wigilia, remont kuchni, impreza zamknięta',
              ),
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
        FilledButton(onPressed: _save, child: const Text('Zapisz')),
      ],
    );
  }
}

class _TimeButton extends StatelessWidget {
  const _TimeButton({required this.value, required this.onTap});

  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(74, 40),
        padding: const EdgeInsets.symmetric(horizontal: 10),
      ),
      child: Text(value, style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
    );
  }
}

/// Banner lokalu (`restaurants.cover_url`): na liście lokali w aplikacji Table (na całą szerokość karty) i na górze
/// strony lokalu, zawsze 16:9. Jeden plik 1920 × 1080 px (27.11.2026, prośba użytkownika: dokładny rozmiar dla
/// urządzenia, na którym banner jest największy, na mniejszych tylko pomniejszony). Bez banneru lokal nie może być
/// widoczny w aplikacji (0099); widoczny lokal może banner tylko zmienić.
class _BannerCard extends ConsumerStatefulWidget {
  const _BannerCard({required this.profile, required this.listed, required this.editable});

  final RestaurantProfile profile;
  final bool listed;
  final bool editable;

  @override
  ConsumerState<_BannerCard> createState() => _BannerCardState();
}

class _BannerCardState extends ConsumerState<_BannerCard> {
  bool _busy = false;

  Future<void> _pick() async {
    final PickedImage? picked;
    try {
      picked = await pickImage(ImageSpec.banner);
    } on FormatException {
      if (mounted) showMessage(context, 'To nie jest zdjęcie. Wybierz plik JPG, PNG albo WEBP.');
      return;
    }
    if (picked == null) return;
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).uploadCover(restaurantId: widget.profile.id, jpeg: picked.jpeg);
      ref.invalidate(profileProvider(widget.profile.id));
      final note = imageNote(picked, ImageSpec.banner);
      if (mounted) {
        showMessage(
          context,
          ['Banner zapisany. Goście zobaczą go na liście lokali i na stronie lokalu.', ?note].join(' '),
          tone: note == null ? ToastTone.success : ToastTone.warning,
        );
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    final ok = await confirm(
      context,
      title: 'Usunąć banner?',
      message: 'Bez banneru lokalu nie da się włączyć w aplikacji, dopóki nie dodasz nowego.',
      action: 'Usuń',
      destructive: true,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).removeCover(widget.profile.id);
      ref.invalidate(profileProvider(widget.profile.id));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final url = widget.profile.coverUrl;
    return SettingsSection(
      title: 'Banner lokalu',
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  width: 192,
                  height: 108,
                  child: url == null
                      ? ColoredBox(
                          color: AppColors.surfaceRaised,
                          child: Center(child: Glyph(AppIcons.forkKnife, size: 28, color: AppColors.textMuted)),
                        )
                      : Image.network(
                          url,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => ColoredBox(color: AppColors.surfaceRaised),
                        ),
                ),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Wymiary: ${ImageSpec.banner.label}, JPG, PNG albo WEBP.',
                      style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Zdjęcie jedzenia albo wnętrza na liście lokali i na górze strony lokalu w aplikacji Table. Tak duży '
                      'jest banner na tablecie; na telefonach aplikacja pokazuje cały obraz, tylko mniejszy. Plik '
                      'o innych wymiarach panel przytnie od środka do 16:9 i dopasuje rozmiar. Bez banneru lokal nie może '
                      'być widoczny w aplikacji.',
                      style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                    ),
                    if (widget.editable) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          FilledButton.icon(
                            onPressed: _busy ? null : _pick,
                            icon: const Glyph(AppIcons.plus, size: 16),
                            label: Text(url == null ? 'Wgraj banner' : 'Zmień banner'),
                          ),
                          // Widoczny lokal nie może zostać bez banneru (0099): najpierw trzeba go ukryć.
                          if (url != null && !widget.listed) ...[
                            const SizedBox(width: 8),
                            TextButton(
                              onPressed: _busy ? null : _remove,
                              style: TextButton.styleFrom(foregroundColor: AppColors.error),
                              child: const Text('Usuń'),
                            ),
                          ],
                        ],
                      ),
                    ],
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

/// Okres grafiku: na tydzień, 2 tygodnie albo miesiąc pracownicy zgłaszają godziny
/// w aplikacji Table for employees.
class _SchedulePeriodCard extends ConsumerStatefulWidget {
  const _SchedulePeriodCard({required this.profile, required this.editable});

  final RestaurantProfile profile;
  final bool editable;

  @override
  ConsumerState<_SchedulePeriodCard> createState() => _SchedulePeriodCardState();
}

class _SchedulePeriodCardState extends ConsumerState<_SchedulePeriodCard> {
  bool _busy = false;

  Future<void> _set(String period) => _save({'schedule_period': period}, 'Okres grafiku zapisany.');

  Future<void> _save(Map<String, dynamic> values, String done) async {
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).updateProfile(widget.profile.id, values);
      ref.invalidate(profileProvider(widget.profile.id));
      if (mounted) showMessage(context, done);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static const _weekdays = ['poniedziałek', 'wtorek', 'środa', 'czwartek', 'piątek', 'sobota', 'niedziela'];

  Future<void> _pickDeadlineTime() async {
    final parts = widget.profile.scheduleDeadlineTime.split(':');
    final picked = await pickTime(
      context,
      initial: TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])),
      title: 'Godzina terminu',
    );
    if (picked == null) return;
    final hm = '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    await _save({'schedule_deadline_time': hm}, 'Termin zgłaszania zapisany.');
  }

  @override
  Widget build(BuildContext context) {
    return SettingsSection(
      title: 'Grafik pracowników',
      children: [
        SettingsRow(
          title: 'Okres zgłaszania',
          description:
              'Na jaki okres pracownicy zgłaszają w aplikacji Table for employees, od której do której '
              'mogą pracować. Zgłaszają jeden okres naraz: najbliższy następny, którego termin jeszcze nie minął '
              '(w aplikacji te dni są zielone). Wcześniej ani później się nie da.',
          trailing: IgnorePointer(
            ignoring: !widget.editable || _busy,
            child: SegmentedTabs<String>(
              options: const [('week', 'Tydzień'), ('two_weeks', '2 tygodnie'), ('month', 'Miesiąc')],
              selected: widget.profile.schedulePeriod,
              onChanged: (v) {
                if (v != widget.profile.schedulePeriod) _set(v);
              },
            ),
          ),
        ),
        SettingsRow(
          title: 'Termin zgłaszania dyspozycyjności',
          description:
              'Do kiedy pracownicy wpisują godziny na następny okres. Po terminie wpisywanie w aplikacji '
              'się wyłącza, a dni bez zgłoszenia są „Niedostępny”.',
          trailing: IgnorePointer(
            ignoring: !widget.editable || _busy,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 210,
                  child: PanelSelect<int?>(
                    initialValue: widget.profile.scheduleDeadlineDow,
                    items: [
                      const DropdownMenuItem(value: null, child: Text('Bez terminu')),
                      for (var d = 1; d <= 7; d++)
                        DropdownMenuItem(value: d, child: Text('${Fmt.capitalize(_weekdays[d - 1])} przed')),
                    ],
                    onChanged: (v) => _save({'schedule_deadline_dow': v}, 'Termin zgłaszania zapisany.'),
                  ),
                ),
                if (widget.profile.scheduleDeadlineDow != null) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _pickDeadlineTime,
                    icon: const Glyph(AppIcons.clock, size: 16),
                    label: Text('do ${widget.profile.scheduleDeadlineTime}'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Dane właściciela lokalu: osoba, kontakt i firma. Widać je tylko w panelu, u kierownika i właściciela,
/// tylko do odczytu (zmiana w Table Dev). Nie ma ich w aplikacji Table ani w Table for employees.
class _OwnerCard extends ConsumerWidget {
  const _OwnerCard({required this.restaurantId});

  final String restaurantId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(ownerDetailsProvider(restaurantId));
    return async.when(
      loading: () => const SettingsSection(
        title: 'Dane właściciela',
        children: [SizedBox(height: 120, child: LoadingView())],
      ),
      error: (e, _) => SettingsSection(
        title: 'Dane właściciela',
        children: [
          SizedBox(
            height: 200,
            child: ErrorView(error: e, onRetry: () => ref.invalidate(ownerDetailsProvider(restaurantId))),
          ),
        ],
      ),
      data: (details) => _OwnerView(details: details),
    );
  }
}

/// Dane właściciela tylko do odczytu. Zmienia je zespół Table w Table Dev.
class _OwnerView extends StatelessWidget {
  const _OwnerView({required this.details});

  final OwnerDetails details;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final nip = details.nip;

    return SettingsSection(
      title: 'Dane właściciela',
      description: 'Tylko do odczytu. Zmienia je zespół Table.',
      children: [
        for (final (label, value) in [
          ('Imię i nazwisko', details.ownerName),
          ('Telefon', details.ownerPhone),
          ('E-mail', details.ownerEmail),
          ('Nazwa firmy', details.companyName),
          ('NIP', nip == null ? null : _formatNip(nip)),
          ('Adres firmy', details.companyAddress),
        ])
          SettingsRow(
            title: label,
            trailing: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: SelectableText(
                value == null || value.isEmpty ? '—' : value,
                textAlign: TextAlign.right,
                style: text.bodyMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ),
          ),
      ],
    );
  }

  /// NIP w grupach, np. 542-345-67-89.
  static String _formatNip(String nip) => nip.length == 10
      ? '${nip.substring(0, 3)}-${nip.substring(3, 6)}-${nip.substring(6, 8)}-${nip.substring(8)}'
      : nip;
}

/// Dostawa i odbiór osobisty: goście zamawiają w aplikacji Table, płacą kartą online albo (jeśli lokal
/// pozwoli) gotówką albo kartą przy odbiorze. Dostawy rozwożą dostawcy z kolejki w Table for employees.
/// Przełączniki zapisują się od razu (od 08.12.2026, kategoria „Dostawy”); opłata jest w [DeliveryFeeCard],
/// minimalne zamówienie, obszar i limity w [_DeliveryRulesCard].
class _DeliveryCard extends ConsumerStatefulWidget {
  const _DeliveryCard({super.key, required this.profile, required this.editable, required this.pro});

  final RestaurantProfile profile;
  final bool editable;
  final bool pro;

  @override
  ConsumerState<_DeliveryCard> createState() => _DeliveryCardState();
}

class _DeliveryCardState extends ConsumerState<_DeliveryCard> {
  late DeliverySettings _s = widget.profile.delivery;
  bool _busy = false;

  @override
  void didUpdateWidget(_DeliveryCard old) {
    super.didUpdateWidget(old);
    if (!_busy) _s = widget.profile.delivery;
  }

  Future<void> _set(String column, bool value, DeliverySettings next, String done) async {
    final before = _s;
    setState(() {
      _s = next;
      _busy = true;
    });
    try {
      await ref.read(repositoryProvider).updateProfile(widget.profile.id, {column: value});
      ref.invalidate(profileProvider(widget.profile.id));
      if (mounted) showMessage(context, done, tone: ToastTone.success);
    } catch (e) {
      if (mounted) {
        setState(() => _s = before);
        showError(context, e);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.editable && widget.pro && !_busy;
    // Bez rozszerzenia Dostawy (albo Zamówienia dla odbioru) przełącznik stoi wyłączony: baza i tak go wyłącza (0110).
    final removed = ref.watch(currentRestaurantProvider)?.removedExtensions ?? const <String>{};
    SettingsRow toggle(
      String title,
      String description,
      bool value,
      ValueChanged<bool> onChanged, {
      String? missing,
    }) => SettingsRow(
      title: title,
      description: missing == null ? description : 'Zainstaluj rozszerzenie $missing w kategorii „Rozszerzenia”.',
      descriptionColor: missing == null ? null : AppColors.warning,
      trailing: Switch(value: value && missing == null, onChanged: enabled && missing == null ? onChanged : null),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          title: 'Dostawa i odbiór',
          description: widget.pro
              ? 'Goście zamawiają w aplikacji Table. Zamówienia trafiają do zakładek Dostawy i Odbiór.'
              : 'Zamówienia z dostawą i na wynos są w planie Pro.',
          children: [
            toggle(
              'Dostawa',
              'Dowozicie zamówienia pod adres gościa.',
              _s.deliveryEnabled,
              (v) => _set('delivery_enabled', v, _copy(delivery: v), v ? 'Dostawa włączona.' : 'Dostawa wyłączona.'),
              missing: removed.contains('deliveries') ? 'Dostawy' : null,
            ),
            toggle(
              'Odbiór osobisty',
              'Gość odbiera zamówienie w lokalu.',
              _s.pickupEnabled,
              (v) => _set(
                'pickup_enabled',
                v,
                _copy(pickup: v),
                v ? 'Odbiór osobisty włączony.' : 'Odbiór osobisty wyłączony.',
              ),
              missing: removed.contains('orders') ? 'Zamówienia' : null,
            ),
          ],
        ),
        const SizedBox(height: 28),
        SettingsSection(
          title: 'Płatność',
          description: 'Kartą online gość płaci zawsze. Poniżej płatności przy drzwiach albo w lokalu.',
          children: [
            toggle(
              'Gotówka',
              'Dostawca albo obsługa przyjmuje gotówkę.',
              _s.cash,
              (v) => _set('takeaway_cash', v, _copy(cash: v), v ? 'Gotówka włączona.' : 'Gotówka wyłączona.'),
            ),
            toggle(
              'Karta przy odbiorze',
              'Płatność terminalem u dostawcy albo w lokalu.',
              _s.card,
              (v) => _set(
                'takeaway_card',
                v,
                _copy(card: v),
                v ? 'Karta przy odbiorze włączona.' : 'Karta przy odbiorze wyłączona.',
              ),
            ),
          ],
        ),
      ],
    );
  }

  DeliverySettings _copy({bool? delivery, bool? pickup, bool? cash, bool? card}) => DeliverySettings(
    deliveryEnabled: delivery ?? _s.deliveryEnabled,
    pickupEnabled: pickup ?? _s.pickupEnabled,
    cash: cash ?? _s.cash,
    card: card ?? _s.card,
    feeGrosze: _s.feeGrosze,
    feeTiers: _s.feeTiers,
    minGrosze: _s.minGrosze,
    area: _s.area,
    deliveryPlatforms: _s.deliveryPlatforms,
    maxItems: _s.maxItems,
    maxPerItem: _s.maxPerItem,
  );
}

/// Zamówienia z aplikacji: minimalne zamówienie z dostawą, opis obszaru dla gości i limity sztuk (analiza oszustw,
/// 0070; puste = bez limitu).
class _DeliveryRulesCard extends ConsumerStatefulWidget {
  const _DeliveryRulesCard({super.key, required this.profile, required this.editable, required this.pro});

  final RestaurantProfile profile;
  final bool editable;
  final bool pro;

  @override
  ConsumerState<_DeliveryRulesCard> createState() => _DeliveryRulesCardState();
}

class _DeliveryRulesCardState extends ConsumerState<_DeliveryRulesCard> {
  late final _min = TextEditingController(text: groszeToText(widget.profile.delivery.minGrosze));
  late final _area = TextEditingController(text: widget.profile.delivery.area ?? '');
  late final _maxItems = TextEditingController(text: '${widget.profile.delivery.maxItems ?? ''}');
  late final _maxPerItem = TextEditingController(text: '${widget.profile.delivery.maxPerItem ?? ''}');
  bool _busy = false;

  @override
  void dispose() {
    _min.dispose();
    _area.dispose();
    _maxItems.dispose();
    _maxPerItem.dispose();
    super.dispose();
  }

  /// Puste: bez limitu. Inaczej liczba z zakresu albo błąd (false w drugim polu).
  (int?, bool) _limit(TextEditingController c, int max) {
    final t = c.text.trim();
    if (t.isEmpty) return (null, true);
    final n = int.tryParse(t);
    return (n, n != null && n >= 1 && n <= max);
  }

  Future<void> _save() async {
    final min = _min.text.trim().isEmpty ? 0 : parseGrosze(_min.text);
    if (min == null) {
      showMessage(context, 'Wpisz kwotę, na przykład 40 albo 39,90.', tone: ToastTone.warning);
      return;
    }
    final (maxItems, itemsOk) = _limit(_maxItems, 999);
    final (maxPerItem, perItemOk) = _limit(_maxPerItem, 99);
    if (!itemsOk || !perItemOk) {
      showMessage(
        context,
        'Limity: liczba sztuk (w zamówieniu 1–999, jednego dania 1–99) albo puste pole bez limitu.',
        tone: ToastTone.warning,
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).updateProfile(widget.profile.id, {
        'delivery_min_grosze': min,
        'delivery_area': _area.text.trim().isEmpty ? null : _area.text.trim(),
        'takeaway_max_items': maxItems,
        'takeaway_max_per_item': maxPerItem,
      });
      ref.invalidate(profileProvider(widget.profile.id));
      if (mounted) showMessage(context, 'Zasady zamówień zapisane.', tone: ToastTone.success);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.editable && widget.pro && !_busy;
    SettingsRow field(
      String title,
      TextEditingController controller, {
      String? suffix,
      String? hint,
      String? description,
      double width = 160,
      int? maxLength,
      bool number = false,
    }) => SettingsRow(
      title: title,
      description: description,
      trailing: SizedBox(
        width: width,
        child: TextField(
          controller: controller,
          enabled: enabled,
          maxLength: maxLength,
          keyboardType: number ? TextInputType.number : null,
          textAlign: suffix == null ? TextAlign.start : TextAlign.right,
          decoration: InputDecoration(suffixText: suffix, hintText: hint, counterText: ''),
        ),
      ),
    );
    return SettingsSection(
      title: 'Zamówienia z aplikacji',
      description: 'Dotyczą zamówień gości w aplikacji Table. Zamówienia wpisane w panelu ich nie mają.',
      footer: widget.editable && widget.pro
          ? FilledButton(onPressed: _busy ? null : _save, child: const Text('Zapisz'))
          : null,
      children: [
        field('Minimalne zamówienie z dostawą', _min, suffix: 'zł', description: 'Bez opłaty za dostawę.'),
        field(
          'Obszar dostawy dla gości',
          _area,
          hint: 'Na przykład: Białystok i okolice',
          description: 'Krótki opis na stronie lokalu w aplikacji.',
          width: 300,
          maxLength: 120,
        ),
        field('Najwięcej sztuk w zamówieniu', _maxItems, suffix: 'szt.', hint: 'bez limitu', number: true),
        field('Najwięcej sztuk jednego dania', _maxPerItem, suffix: 'szt.', hint: 'bez limitu', number: true),
      ],
    );
  }
}
