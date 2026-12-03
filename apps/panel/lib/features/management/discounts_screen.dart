import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/models.dart';
import '../../data/providers.dart';
import '../../shared/panel_widgets.dart';
import '../../shared/side_panel.dart';
import '../fleet/fleet_screen.dart' show UpperCaseFormatter;
import 'guest_code_rules.dart';

const _tabular = [FontFeature.tabularFigures()];

String _date(DateTime d) => '${d.day}.${d.month.toString().padLeft(2, '0')}.${d.year}';

String _validity(DiscountCode c) => switch ((c.validFrom, c.validUntil)) {
  (null, null) => 'bez terminu',
  (final from?, null) => 'od ${_date(from)}',
  (null, final until?) => 'do ${_date(until)}',
  (final from?, final until?) => '${_date(from)} – ${_date(until)}',
};

/// Warunki kodu w jednym napisie: „od 100 zł · 1× na gościa”. Null: bez warunków.
String? discountConditions(DiscountCode c) {
  final parts = [
    if (c.minGrosze != null) 'od ${discountMoney(c.minGrosze!)}',
    if (c.maxPerGuest != null) '${c.maxPerGuest}× na gościa',
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// Stan kodu do filtra i kolumny „Stan”.
enum _CodeState {
  on('Działa'),
  soon('Zaplanowany'),
  ended('Zakończony'),
  off('Wyłączony');

  const _CodeState(this.label);
  final String label;

  static _CodeState of(DiscountCode c) {
    if (!c.active) return off;
    if (c.expired) return ended;
    if (c.validFrom != null && c.validFrom!.isAfter(dateOnly(DateTime.now()))) return soon;
    return on;
  }

  Color? get dot => switch (this) {
    on => AppColors.accent,
    soon => TileColors.blue,
    ended => TileColors.rose,
    off => null,
  };
}

enum _View { codes, guests }

/// Szerokość okna kodu przy prawej krawędzi.
const discountSheetWidth = 440.0;

/// Stałe szerokości wąskich kolumn tabeli kodów.
const _valueWidth = 170.0;
const _usesWidth = 96.0;
const _stateWidth = 132.0;
const _switchWidth = 72.0;
const _detailsWidth = 112.0;

/// Management → Kody rabatowe: kierownik tworzy kod, gość wpisuje go przy rezerwacji w aplikacji Table,
/// a rabat odejmuje się od rachunku stolika przy zamknięciu. Kod może działać od minimalnej kwoty rachunku
/// i mieć limit użyć łącznie oraz na jednego gościa. Uprawnienie „Kody rabatowe”.
///
/// Od 03.12.2026 w nowym układzie jak Flota (prośba użytkownika: „Kody rabatowe zaktualizuj do nowego UI”): po lewej
/// panel z zakładkami Kody lokalu / Dla gości, wyszukiwaniem, „Nowy kod” i filtrami Stan i Rabat, po prawej tabela;
/// kliknięty kod (i nowy) otwiera okno przy prawej krawędzi zamiast okna na środku. „Dla gości” to automatyczne
/// kody za rezerwację i opinię (`guest_code_rules.dart`), też jako tabela z oknem z prawej.
class DiscountsScreen extends ConsumerStatefulWidget {
  const DiscountsScreen({super.key});

  @override
  ConsumerState<DiscountsScreen> createState() => _DiscountsScreenState();
}

class _DiscountsScreenState extends ConsumerState<DiscountsScreen> {
  final _search = TextEditingController();
  final _states = <_CodeState>{};
  final _kinds = <bool>{};
  final _closed = <String>{};
  bool _panelOpen = true;
  _View _view = _View.codes;

  /// Otwarte okno kodu po prawej: (code: null) to nowy kod.
  ({DiscountCode? code})? _details;

  /// Otwarta zasada kodów dla gości (`reservation` albo `review`).
  String? _rule;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggleSet<T>(Set<T> set, T value) => setState(() => set.contains(value) ? set.remove(value) : set.add(value));

  /// Ten sam kod drugi raz zamyka okno.
  void _open(DiscountCode c) => setState(() => _details = _details?.code?.id == c.id ? null : (code: c));

  Future<void> _setActive(String restaurantId, DiscountCode c, bool active) async {
    try {
      await ref.read(repositoryProvider).saveDiscountCode(
        restaurantId,
        id: c.id,
        code: c.code,
        percent: c.percent,
        value: c.value,
        validFrom: c.validFrom,
        validUntil: c.validUntil,
        maxUses: c.maxUses,
        active: active,
        note: c.note,
        minGrosze: c.minGrosze,
        maxPerGuest: c.maxPerGuest,
      );
      ref.invalidate(discountCodesProvider(restaurantId));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final restaurant = ref.watch(currentRestaurantProvider);
    if (restaurant == null) return const LoadingView();
    final canEdit = ref.watch(memberPermissionsProvider).contains('discounts');
    final async = ref.watch(discountCodesProvider(restaurant.id));
    final all = async.value ?? const <DiscountCode>[];
    final rulesAsync = ref.watch(guestCodeRulesProvider(restaurant.id));
    final rules = rulesAsync.value ?? const <GuestCodeRule>[];

    final query = _search.text.trim().toLowerCase();
    final codes = [
      for (final c in all)
        if ((_states.isEmpty || _states.contains(_CodeState.of(c))) &&
            (_kinds.isEmpty || _kinds.contains(c.percent)) &&
            (query.isEmpty || [c.code, ?c.note, ?c.createdBy].any((t) => t.toLowerCase().contains(query))))
          c,
    ];

    final tabs = PanelTabs<_View>(
      options: const [
        (_View.codes, 'Kody lokalu', AppIcons.sealPercent),
        (_View.guests, 'Dla gości', AppIcons.users),
      ],
      selected: _view,
      onChanged: (v) => setState(() {
        _view = v;
        _details = null;
        _rule = null;
      }),
    );

    final panel = _view == _View.codes
        ? SidePanel(
            header: tabs,
            search: _search,
            searchHint: 'Szukaj kodu',
            onSearch: () => setState(() {}),
            actions: [
              if (canEdit)
                PanelAction(
                  label: 'Nowy kod',
                  active: _details != null && _details!.code == null,
                  onTap: () => setState(() => _details = (code: null)),
                ),
            ],
            children: [
              FilterSection(
                title: 'Stan',
                first: true,
                open: !_closed.contains('state'),
                onToggle: () => _toggleSet(_closed, 'state'),
                options: [
                  for (final s in _CodeState.values)
                    (
                      label: s.label,
                      count: all.where((c) => _CodeState.of(c) == s).length,
                      checked: _states.contains(s),
                      onChanged: (_) => _toggleSet(_states, s),
                      dot: s.dot,
                    ),
                ],
              ),
              FilterSection(
                title: 'Rabat',
                open: !_closed.contains('kind'),
                onToggle: () => _toggleSet(_closed, 'kind'),
                options: [
                  for (final (percent, label) in const [(true, 'Procentowy'), (false, 'Kwotowy')])
                    (
                      label: label,
                      count: all.where((c) => c.percent == percent).length,
                      checked: _kinds.contains(percent),
                      onChanged: (_) => _toggleSet(_kinds, percent),
                      dot: null,
                    ),
                ],
              ),
            ],
          )
        : SidePanel(header: tabs);

    final Widget content = switch (_view) {
      _View.codes => async.when(
        skipLoadingOnReload: true,
        loading: () => const LoadingView(),
        error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(discountCodesProvider(restaurant.id))),
        data: (_) => all.isEmpty
            ? MessageView(
                icon: AppIcons.sealPercent,
                title: 'Brak kodów',
                message: 'Jeden kod dla wielu gości: gość wpisuje go przy rezerwacji w aplikacji Table '
                    'albo kelner przy rachunku.',
                actionLabel: canEdit ? 'Nowy kod' : null,
                onAction: canEdit ? () => setState(() => _details = (code: null)) : null,
              )
            : Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 32, 16),
                child: _CodeTable(
                  codes: codes,
                  openId: _details?.code?.id,
                  onOpen: _open,
                  onActive: canEdit ? (c, v) => _setActive(restaurant.id, c, v) : null,
                ),
              ),
      ),
      _View.guests => rulesAsync.when(
        skipLoadingOnReload: true,
        loading: () => const LoadingView(),
        error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(guestCodeRulesProvider(restaurant.id))),
        data: (_) => Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 32, 16),
          child: GuestCodeRulesTable(
            restaurantId: restaurant.id,
            rules: rules,
            canEdit: canEdit,
            openEvent: _rule,
            onOpen: (r) => setState(() => _rule = _rule == r.event ? null : r.event),
          ),
        ),
      ),
    };

    final openRule = rules.where((r) => r.event == _rule).firstOrNull;
    return SidePanelLayout(
      open: _panelOpen,
      onToggle: () => setState(() => _panelOpen = !_panelOpen),
      panel: panel,
      content: TabContent(tab: _view.name, child: content),
      endSheet: switch ((_view, _details, openRule)) {
        (_View.codes, (code: final c)?, _) => _CodeSheet(
          key: ValueKey(c?.id ?? 'nowy kod'),
          restaurantId: restaurant.id,
          code: c == null ? null : all.where((x) => x.id == c.id).firstOrNull ?? c,
          canEdit: canEdit,
          onClose: () => setState(() => _details = null),
        ),
        (_View.guests, _, final rule?) => GuestCodeRuleSheet(
          key: ValueKey('zasada ${rule.event}'),
          restaurantId: restaurant.id,
          rule: rule,
          canEdit: canEdit,
          onClose: () => setState(() => _rule = null),
        ),
        _ => null,
      },
    );
  }
}

/// Kody lokalu jako tabela jak Flota: kod z notatką, rabat z warunkami, ważność, użycia, stan, włącznik
/// i „Szczegóły” (to samo okno co kliknięcie wiersza).
class _CodeTable extends StatelessWidget {
  const _CodeTable({required this.codes, required this.onOpen, required this.onActive, this.openId});

  final List<DiscountCode> codes;
  final String? openId;
  final ValueChanged<DiscountCode> onOpen;

  /// Null: bez uprawnienia, włącznik tylko pokazuje stan.
  final void Function(DiscountCode code, bool active)? onActive;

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
                tableHead(context, 'Kod', 3),
                tableHead(context, 'Rabat', 0, width: _valueWidth),
                tableHead(context, 'Ważność', 2),
                tableHead(context, 'Użycia', 0, width: _usesWidth),
                tableHead(context, 'Stan', 0, width: _stateWidth),
                tableHead(context, 'Działa', 0, width: _switchWidth),
                const SizedBox(width: _detailsWidth),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: AppColors.ring),
        Expanded(
          child: codes.isEmpty
              ? Center(
                  child: Text(
                    'Nic nie znaleziono. Zmień wyszukiwanie albo filtry po lewej.',
                    style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                  ),
                )
              : ListView.separated(
                  itemCount: codes.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: AppColors.ring),
                  itemBuilder: (context, i) {
                    final c = codes[i];
                    return _CodeRow(
                      code: c,
                      open: openId == c.id,
                      onTap: () => onOpen(c),
                      onActive: onActive == null ? null : (v) => onActive!(c, v),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _CodeRow extends StatelessWidget {
  const _CodeRow({required this.code, required this.open, required this.onTap, required this.onActive});

  final DiscountCode code;
  final bool open;
  final VoidCallback onTap;
  final ValueChanged<bool>? onActive;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = code;
    final state = _CodeState.of(c);
    final dim = state == _CodeState.off || state == _CodeState.ended;
    final muted = text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular);
    final conditions = discountConditions(c);
    return Material(
      color: open ? AppColors.accentTint : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          c.code,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleSmall?.copyWith(
                            letterSpacing: 1.2,
                            fontFeatures: _tabular,
                            color: dim ? AppColors.textMuted : AppColors.text,
                          ),
                        ),
                        if (c.note != null) Text(c.note!, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
                      ],
                    ),
                  ),
                ),
                SizedBox(
                  width: _valueWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        c.valueText,
                        style: text.titleSmall?.copyWith(
                          color: dim ? AppColors.textMuted : AppColors.accent,
                          fontFeatures: _tabular,
                        ),
                      ),
                      if (conditions != null)
                        Text(conditions, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
                    ],
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    _validity(c),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium?.copyWith(fontFeatures: _tabular),
                  ),
                ),
                SizedBox(
                  width: _usesWidth,
                  child: Text(
                    c.maxUses == null ? '${c.uses}' : '${c.uses}/${c.maxUses}',
                    style: text.bodyMedium?.copyWith(fontFeatures: _tabular),
                  ),
                ),
                SizedBox(
                  width: _stateWidth,
                  child: Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: state.dot ?? AppColors.textDisabled,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          state.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodyMedium?.copyWith(color: dim ? AppColors.textMuted : AppColors.text),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: _switchWidth,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Tooltip(
                      message: c.active ? 'Wyłącz kod' : 'Włącz kod',
                      child: Switch(value: c.active, onChanged: onActive),
                    ),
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

/// Nowy albo zmieniany kod przy prawej krawędzi, nad tabelą (03.12.2026, wcześniej okno na środku): kod, rabat
/// procentowy albo kwotowy, ważność, minimalna kwota, limity użyć, notatka i włącznik; przy istniejącym kodzie też
/// użycia i kto go dodał. Bez uprawnienia tylko podgląd.
class _CodeSheet extends ConsumerStatefulWidget {
  const _CodeSheet({
    super.key,
    required this.restaurantId,
    required this.canEdit,
    required this.onClose,
    this.code,
  });

  final String restaurantId;

  /// Null: nowy kod.
  final DiscountCode? code;
  final bool canEdit;
  final VoidCallback onClose;

  @override
  ConsumerState<_CodeSheet> createState() => _CodeSheetState();
}

class _CodeSheetState extends ConsumerState<_CodeSheet> {
  late final _code = TextEditingController(text: widget.code?.code ?? '');
  late final _value = TextEditingController(
    text: widget.code == null ? '' : (widget.code!.percent ? '${widget.code!.value}' : groszeToText(widget.code!.value)),
  );
  late final _limit = TextEditingController(text: widget.code?.maxUses?.toString() ?? '');
  late final _perGuest = TextEditingController(text: widget.code?.maxPerGuest?.toString() ?? '');
  late final _min = TextEditingController(
    text: widget.code?.minGrosze == null ? '' : groszeToText(widget.code!.minGrosze!),
  );
  late final _note = TextEditingController(text: widget.code?.note ?? '');
  late bool _percent = widget.code?.percent ?? true;
  late DateTime? _from = widget.code?.validFrom;
  late DateTime? _until = widget.code?.validUntil;
  late bool _active = widget.code?.active ?? true;
  bool _busy = false;

  @override
  void didUpdateWidget(_CodeSheet old) {
    super.didUpdateWidget(old);
    // Włącznik w tabeli zmienia kod także przy otwartym oknie: okno pokazuje to samo, żeby „Zapisz” go nie cofnął.
    final active = widget.code?.active;
    if (active != null && active != old.code?.active) _active = active;
  }

  @override
  void dispose() {
    _code.dispose();
    _value.dispose();
    _limit.dispose();
    _perGuest.dispose();
    _min.dispose();
    _note.dispose();
    super.dispose();
  }

  void _generate() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final random = Random.secure();
    setState(() => _code.text = List.generate(8, (_) => chars[random.nextInt(chars.length)]).join());
  }

  Future<DateTime?> _pick(DateTime? initial) => showDatePicker(
    context: context,
    initialDate: initial ?? DateTime.now(),
    firstDate: DateTime.now().subtract(const Duration(days: 365)),
    lastDate: DateTime.now().add(const Duration(days: 730)),
  );

  Future<void> _save() async {
    final code = _code.text.trim().toUpperCase();
    final value = _percent ? int.tryParse(_value.text.trim()) : parseGrosze(_value.text);
    final limit = _limit.text.trim().isEmpty ? null : int.tryParse(_limit.text.trim());
    final perGuest = _perGuest.text.trim().isEmpty ? null : int.tryParse(_perGuest.text.trim());
    final min = _min.text.trim().isEmpty ? null : parseGrosze(_min.text);
    String? problem;
    if (!RegExp(r'^[A-Z0-9-]{3,20}$').hasMatch(code)) {
      problem = 'Kod ma od 3 do 20 znaków: litery bez polskich znaków, cyfry i myślnik.';
    } else if (value == null || value <= 0 || (_percent && value > 100)) {
      problem = _percent ? 'Wpisz procent od 1 do 100.' : 'Wpisz kwotę rabatu, na przykład 20.';
    } else if (_limit.text.trim().isNotEmpty && (limit == null || limit < 1)) {
      problem = 'Limit użyć to liczba od 1.';
    } else if (_perGuest.text.trim().isNotEmpty && (perGuest == null || perGuest < 1)) {
      problem = 'Limit na gościa to liczba od 1.';
    } else if (perGuest != null && limit != null && perGuest > limit) {
      problem = 'Limit na gościa nie może być większy niż limit użyć łącznie.';
    } else if (_min.text.trim().isNotEmpty && (min == null || min <= 0)) {
      problem = 'Wpisz minimalną kwotę rachunku, na przykład 100.';
    } else if (min != null && !_percent && min < value) {
      problem = 'Minimalna kwota rachunku nie może być mniejsza niż rabat.';
    } else if (_from != null && _until != null && _until!.isBefore(_from!)) {
      problem = 'Koniec ważności nie może być przed początkiem.';
    }
    if (problem != null) {
      showMessage(context, problem, tone: ToastTone.warning);
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).saveDiscountCode(
        widget.restaurantId,
        id: widget.code?.id,
        code: code,
        percent: _percent,
        value: value!,
        validFrom: _from,
        validUntil: _until,
        maxUses: limit,
        active: _active,
        note: _note.text,
        memberId: ref.read(panelMemberProvider)?.dbMemberId,
        minGrosze: min,
        maxPerGuest: perGuest,
      );
      ref.invalidate(discountCodesProvider(widget.restaurantId));
      if (!mounted) return;
      showMessage(context, widget.code == null ? 'Kod $code dodany.' : 'Kod $code zapisany.', tone: ToastTone.success);
      // Nowy kod: okno się zamyka (kod jest już w tabeli). Zmiana: okno zostaje otwarte.
      if (widget.code == null) widget.onClose();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final c = widget.code;
    if (c == null) return;
    final ok = await confirm(
      context,
      title: 'Usunąć kod ${c.code}?',
      message: 'Rezerwacje z tym kodem zachowają rabat.',
      action: 'Usuń',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).deleteDiscountCode(c.id);
      ref.invalidate(discountCodesProvider(widget.restaurantId));
      widget.onClose();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = widget.code;
    final edit = widget.canEdit;
    return SizedBox(
      width: discountSheetWidth,
      child: SideSheetFrame(
        end: true,
        title: c == null ? 'Nowy kod rabatowy' : c.code,
        subtitle: c == null ? null : [c.valueText, _CodeState.of(c).label].join(' · '),
        onClose: widget.onClose,
        footer: edit
            ? Row(
                children: [
                  if (c != null)
                    TextButton(
                      onPressed: _busy ? null : _delete,
                      style: TextButton.styleFrom(foregroundColor: AppColors.error),
                      child: const Text('Usuń'),
                    ),
                  const Spacer(),
                  FilledButton(onPressed: _busy ? null : _save, child: Text(c == null ? 'Dodaj kod' : 'Zapisz')),
                ],
              )
            : null,
        children: [
          SheetField(
            label: 'Kod',
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _code,
                    enabled: edit,
                    autofocus: c == null,
                    maxLength: 20,
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9-]')), UpperCaseFormatter()],
                    style: const TextStyle(letterSpacing: 1.2, fontFeatures: _tabular),
                    decoration: sheetInput(hint: 'Na przykład JESIEN10'),
                  ),
                ),
                if (edit) ...[
                  const SizedBox(width: 8),
                  TextButton(onPressed: _generate, child: const Text('Losuj')),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          SheetField(
            label: 'Rabat',
            child: Row(
              children: [
                IgnorePointer(
                  ignoring: !edit,
                  child: SegmentedTabs<bool>(
                    options: const [(true, 'Procent'), (false, 'Kwota')],
                    selected: _percent,
                    onChanged: (v) => setState(() {
                      _percent = v;
                      _value.clear();
                    }),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _value,
                    enabled: edit,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(_percent ? r'[0-9]' : r'[0-9,.]'))],
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontFeatures: _tabular),
                    decoration: sheetInput(suffix: _percent ? '%' : 'zł'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SheetField(
            label: 'Ważność',
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: edit
                        ? () async {
                            final d = await _pick(_from);
                            if (d != null) setState(() => _from = d);
                          }
                        : null,
                    icon: const Glyph(AppIcons.calendar, size: 16),
                    label: Text(_from == null ? 'Od: od razu' : 'Od ${_date(_from!)}'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: edit
                        ? () async {
                            final d = await _pick(_until);
                            if (d != null) setState(() => _until = d);
                          }
                        : null,
                    icon: const Glyph(AppIcons.calendar, size: 16),
                    label: Text(_until == null ? 'Do: bez terminu' : 'Do ${_date(_until!)}'),
                  ),
                ),
              ],
            ),
          ),
          if (edit && (_from != null || _until != null))
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() {
                  _from = null;
                  _until = null;
                }),
                child: const Text('Bez terminu'),
              ),
            ),
          const SizedBox(height: 14),
          SheetField(
            label: 'Minimalna kwota rachunku',
            child: TextField(
              controller: _min,
              enabled: edit,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
              textAlign: TextAlign.right,
              style: const TextStyle(fontFeatures: _tabular),
              decoration: sheetInput(hint: 'Puste: od każdej kwoty', suffix: 'zł').copyWith(
                helperText: 'Rabat działa dopiero od tej kwoty rachunku (przed rabatem).',
                helperMaxLines: 2,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SheetField(
                  label: 'Limit użyć łącznie',
                  child: TextField(
                    controller: _limit,
                    enabled: edit,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: sheetInput(hint: 'Bez limitu'),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SheetField(
                  label: 'Na jednego gościa',
                  child: TextField(
                    controller: _perGuest,
                    enabled: edit,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: sheetInput(hint: 'Bez limitu').copyWith(
                      helperText: 'Liczy rezerwacje z kontem w aplikacji.',
                      helperMaxLines: 2,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SheetField(
            label: 'Notatka',
            child: TextField(
              controller: _note,
              enabled: edit,
              maxLength: 200,
              decoration: sheetInput(hint: 'Na przykład dla stałych gości'),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: Text('Kod działa', style: text.titleSmall)),
              Switch(value: _active, onChanged: edit ? (v) => setState(() => _active = v) : null),
            ],
          ),
          if (c != null) ...[
            const SizedBox(height: 20),
            const SheetHeading('Użycie'),
            const SizedBox(height: 8),
            Text(
              c.maxUses == null ? 'Użyty ${c.uses}×, bez limitu.' : 'Użyty ${c.uses} z ${c.maxUses}.',
              style: text.bodyMedium?.copyWith(fontFeatures: _tabular),
            ),
            if (c.createdBy != null) ...[
              const SizedBox(height: 4),
              Text('Dodał: ${c.createdBy}', style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
            ],
          ],
        ],
      ),
    );
  }
}
