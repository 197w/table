import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../app/app.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../shared/panel_widgets.dart';

const _tabular = [FontFeature.tabularFigures()];
const _ok = Color(0xFF2FB673);
const _warn = Color(0xFFE0A21B);

/// Kolory form płatności na pasku „Jak zapłacono” (gotówka, karta z terminala, karta online, inne).
const _cashColor = Color(0xFF2FB673);
const _terminalColor = Color(0xFF3B82F6);
const _onlineColor = Color(0xFF7C5CFF);
const _otherColor = Color(0xFFD99A15);

/// Przerwa po ostatniej zmianie, po której podsumowanie zapisuje się samo.
const daySaveDelay = Duration(milliseconds: 800);

String? _money(int? grosze) => grosze == null ? null : groszeToText(grosze);

/// „11.12”.
String _dm(DateTime d) => '${d.day}.${d.month.toString().padLeft(2, '0')}';

/// „+12,50 zł”, „−3,00 zł”, „0,00 zł”.
String _signed(int grosze) => grosze == 0 ? Fmt.price(0) : '${grosze > 0 ? '+' : '−'}${Fmt.price(grosze.abs())}';

/// „12,50 zł”, „−3,00 zł”.
String _plain(int grosze) => grosze < 0 ? '−${Fmt.price(-grosze)}' : Fmt.price(grosze);

/// „1 opakowanie”, „3 opakowania”, „5 opakowań”.
String _packs(int n) {
  final ones = n % 10;
  final tens = n % 100;
  if (n == 1) return '1 opakowanie';
  if (ones >= 2 && ones <= 4 && (tens < 12 || tens > 14)) return '$n opakowania';
  return '$n opakowań';
}

/// „1 zamówienie”, „3 zamówienia”, „5 zamówień”.
String ordersWord(int n) {
  final ones = n % 10;
  final tens = n % 100;
  if (n == 1) return '1 zamówienie';
  if (ones >= 2 && ones <= 4 && (tens < 12 || tens > 14)) return '$n zamówienia';
  return '$n zamówień';
}

/// Management → Podsumowanie dnia. Przebudowane 20.11.2026 (prośba użytkownika: „strasznie nieczytelne”; wcześniej
/// jedna kolumna dziewięciu sekcji z długimi opisami formuł). Od góry: niezamknięte zamówienia, cztery liczby dnia
/// (obrót ze wszystkimi zamówieniami razem: w lokalu i na wynos, średni rachunek, gotówka do koperty, różnica
/// gotówki w kasie), po lewej „Jak zapłacono” z paskiem i petty cash, po prawej rozliczenie krok po kroku (kasa
/// fiskalna, terminale, płatności online, platformy dostaw, koperta, gotówka w kasie) z jedną kontrolą „Zgadza się”
/// albo różnicą w każdym bloku i notatka. Formuły są w podpowiedziach przy ikonie „i”. Uprawnienie „Podsumowanie
/// dnia”.
///
/// Od 11.12.2026 (0114, prośba użytkownika): podsumowanie zapisuje się samo, a zamiast „Zapisz podsumowanie” jest
/// „Zakończ dzień” z dwoma potwierdzeniami. Zakończony dzień jest tylko do odczytu, a bieżący dzień lokalu
/// przechodzi na następny (dzień fiskalny nie zależy od zegara: o 23:00 po zakończeniu jest już jutro, a o 01:00
/// bez zakończenia jeszcze wczoraj). Zakończyć nie da się przy otwartych zamówieniach.
///
/// Od 14.12.2026 rozliczenie liczy się według wzorów użytkownika ([envelopeCash]): „Płatności gotówką”, „Korekta
/// sprzedaży” i zasilenie petty cash w kopercie, „Różnica” między płatnościami online a platformami dostaw.
class DaySummaryScreen extends ConsumerStatefulWidget {
  const DaySummaryScreen({super.key});

  @override
  ConsumerState<DaySummaryScreen> createState() => _DaySummaryScreenState();
}

class _DaySummaryScreenState extends ConsumerState<DaySummaryScreen> {
  /// Wybrany dzień; null: bieżący dzień lokalu (przesuwa go „Zakończ dzień”).
  DateTime? _picked;

  Future<void> _pickDay(DateTime day, DateTime today) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: day,
      firstDate: today.subtract(const Duration(days: 730)),
      lastDate: today,
    );
    if (picked != null) setState(() => _picked = dateOnly(picked) == today ? null : dateOnly(picked));
  }

  void _show(DateTime day, DateTime today) => setState(() => _picked = day == today ? null : day);

  @override
  Widget build(BuildContext context) {
    final restaurant = ref.watch(currentRestaurantProvider);
    if (restaurant == null) return const LoadingView();
    final close = ref.watch(dayCloseProvider);
    final today = ref.watch(businessDayProvider(restaurant.id).select((d) => d.openDay));
    final picked = _picked;
    final day = picked != null && picked.isBefore(today) ? picked : today;
    final query = (restaurantId: restaurant.id, day: day);
    final async = ref.watch(daySummaryProvider(query));
    // Bieżący dzień: wszystkie otwarte zamówienia (trzeba je zamknąć przed „Zakończ dzień”). Wcześniejszy dzień:
    // otwarte przed jego końcem według zegara.
    final dayEnd = businessDayStart(DateTime(day.year, day.month, day.day + 1), close);
    final unclosed = [
      for (final o in ref.watch(unclosedOrdersProvider(restaurant.id)).value ?? const <UnclosedOrder>[])
        if (day == today || o.order.openedAt.isBefore(dayEnd)) o,
    ];
    final now = DateTime.now();
    final blocking = day == today ? unclosed.where((o) => o.blocksDayEnd(now)).length : 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          actions: [
            StepSwitcher(
              label: '${Fmt.capitalize(Fmt.dayShort(day))}${day == today ? ' · dziś' : ''}',
              labelWidth: 150,
              previousTooltip: 'Poprzedni dzień',
              nextTooltip: 'Następny dzień',
              onPrevious: () => _show(DateTime(day.year, day.month, day.day - 1), today),
              onNext: day == today ? null : () => _show(DateTime(day.year, day.month, day.day + 1), today),
              resetTooltip: 'Wróć do bieżącego dnia',
              onReset: day == today ? null : () => _show(today, today),
              extras: [(AppIcons.calendar, 'Wybierz dzień', () => _pickDay(day, today))],
            ),
          ],
        ),
        Expanded(
          child: async.when(
            skipLoadingOnReload: true,
            skipError: true,
            loading: () => const LoadingView(),
            error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(daySummaryProvider(query))),
            data: (s) => _DayReport(
              key: ValueKey(day),
              restaurantId: restaurant.id,
              day: day,
              openDay: today,
              summary: s,
              unclosed: unclosed,
              blocking: blocking,
              onClosed: () => setState(() => _picked = null),
            ),
          ),
        ),
      ],
    );
  }
}

/// Niezamknięte zamówienia z wybranego dnia albo wcześniejszych: nie ma ich w obrocie, dopóki są otwarte,
/// a w bieżącym dniu wstrzymują „Zakończ dzień”.
class _UnclosedBanner extends ConsumerWidget {
  const _UnclosedBanner({required this.orders, required this.blocking});

  final List<UnclosedOrder> orders;
  final int blocking;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final sum = orders.fold(0, (s, o) => s + o.order.netBillGrosze);
    final canOpen = canOpenRoute(PanelRoutes.unclosed, ref.watch(memberPermissionsProvider));
    final n = orders.length;
    final word = n == 1
        ? 'niezamknięte zamówienie'
        : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14))
        ? 'niezamknięte zamówienia'
        : 'niezamkniętych zamówień';
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(
        color: _warn.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _warn.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          const Glyph(AppIcons.warning, size: 22, color: _warn),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '$n $word na ${Fmt.price(sum)}. Nie ma ich w obrocie, dopóki ktoś ich nie zamknie'
              '${blocking > 0 ? ', a do tego czasu nie da się zakończyć dnia' : ''}.',
              style: text.titleSmall?.copyWith(fontFeatures: _tabular),
            ),
          ),
          if (canOpen)
            TextButton(onPressed: () => context.go(PanelRoutes.unclosed), child: const Text('Sprawdź')),
        ],
      ),
    );
  }
}

/// Zakończony dzień: kiedy i kto, i że nic już się nie zmieni.
class _ClosedBanner extends StatelessWidget {
  const _ClosedBanner({required this.closedAt, required this.by});

  final DateTime closedAt;
  final String? by;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: _ok.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _ok.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          const Glyph(AppIcons.lock, size: 22, color: _ok),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Dzień zakończony ${Fmt.dayShort(closedAt)}, ${Fmt.time(closedAt)}${by == null ? '' : ' · $by'}. '
              'Kwot, notatki i petty cash nie da się już zmienić.',
              style: text.titleSmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// Kwota po prawej stronie wiersza (liczby tabelaryczne, większe przy ważnych kwotach).
class _Amount extends StatelessWidget {
  const _Amount(this.value, {this.big = false, this.color});

  final String value;
  final bool big;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Text(
      value,
      style: (big ? text.titleLarge : text.titleSmall)?.copyWith(
        fontWeight: FontWeight.w600,
        color: color,
        fontFeatures: _tabular,
      ),
    );
  }
}

class _MoneyField extends StatelessWidget {
  const _MoneyField({required this.controller, this.onChanged, this.width = 180, this.enabled = true});

  final TextEditingController controller;
  final VoidCallback? onChanged;
  final double width;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: TextField(
        controller: controller,
        enabled: enabled,
        onChanged: (_) => onChanged?.call(),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
        textAlign: TextAlign.right,
        style: const TextStyle(fontFeatures: _tabular),
        decoration: const InputDecoration(hintText: '0,00', suffixText: 'zł', isDense: true),
      ),
    );
  }
}

/// Kontrola kwoty wpisanej z kwotą z panelu: zielone „Zgadza się”, żółta różnica albo szare „Wpisz kwotę”.
class _DiffChip extends StatelessWidget {
  const _DiffChip({required this.expected, required this.actual, this.empty = 'Wpisz kwotę'});

  /// Null: nie ma z czym porównać (szary napis [empty]).
  final int? expected;
  final int? actual;
  final String empty;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final a = actual;
    final e = expected;
    final diff = a == null || e == null ? null : a - e;
    final color = diff == null ? AppColors.textMuted : (diff == 0 ? _ok : _warn);
    final label = diff == null ? empty : (diff == 0 ? 'Zgadza się' : 'Różnica ${_signed(diff)}');
    final icon = diff == null ? AppIcons.hourglass : (diff == 0 ? AppIcons.checkCircle : AppIcons.warning);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Glyph(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: text.labelMedium?.copyWith(color: color, fontWeight: FontWeight.w600, fontFeatures: _tabular),
          ),
        ],
      ),
    );
  }
}

/// Ikona „i” z podpowiedzią: formuły i wyjaśnienia, które wcześniej wisiały jako długie szare opisy.
class _Info extends StatelessWidget {
  const _Info(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: message,
      waitDuration: const Duration(milliseconds: 150),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Glyph(AppIcons.info, size: 16, color: AppColors.textMuted),
      ),
    );
  }
}

/// Cztery liczby dnia obok siebie (przy wąskim oknie po dwie w rzędzie).
class _Tiles extends StatelessWidget {
  const _Tiles(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        Widget row(List<Widget> items) => IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, w) in items.indexed) ...[if (i > 0) const SizedBox(width: 14), Expanded(child: w)],
            ],
          ),
        );
        if (c.maxWidth >= 900) return row(children);
        return Column(
          children: [
            for (var i = 0; i < children.length; i += 2) ...[
              if (i > 0) const SizedBox(height: 14),
              row(children.sublist(i, (i + 2).clamp(0, children.length))),
            ],
          ],
        );
      },
    );
  }
}

/// Karta z tytułem nad zawartością (jak sekcje Ustawień, ale z własną treścią).
class _TitledCard extends StatelessWidget {
  const _TitledCard({required this.title, required this.child, this.description});

  final String title;
  final String? description;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: text.titleMedium),
              if (description != null) ...[
                const SizedBox(height: 2),
                Text(description!, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
              ],
            ],
          ),
        ),
        Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: child),
      ],
    );
  }
}

/// „Jak zapłacono”: pasek z udziałami form płatności i wiersze z kwotą i procentem, pod spodem rabaty, kaucja
/// i anulowane.
class _PaymentsCard extends StatelessWidget {
  const _PaymentsCard({required this.summary});

  final DaySummary summary;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final s = summary;
    final parts = [
      ('Gotówka', s.cashGrosze, _cashColor),
      ('Karta (terminal)', s.cardGrosze, _terminalColor),
      ('Karta online', s.cardOnlineGrosze, _onlineColor),
      if (s.otherGrosze > 0) ('Przelewy i inne', s.otherGrosze, _otherColor),
    ];
    final total = parts.fold(0, (sum, p) => sum + p.$2);
    String share(int v) => total == 0 ? '' : '${(v * 100 / total).round()}%';
    Widget detail(String label, String value, {String? hint}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                text: label,
                style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                children: [
                  if (hint != null) TextSpan(text: '  $hint', style: text.bodySmall?.copyWith(color: AppColors.textDisabled)),
                ],
              ),
            ),
          ),
          Text(value, style: text.bodyMedium?.copyWith(fontFeatures: _tabular)),
        ],
      ),
    );
    return _TitledCard(
      title: 'Jak zapłacono',
      description: 'Rachunki zamknięte w tym dniu lokalu, do „Zakończ dzień”.',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (total == 0)
              Text('Brak płatności w tym dniu.', style: text.bodyMedium?.copyWith(color: AppColors.textMuted))
            else ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  height: 10,
                  child: Row(
                    children: [
                      for (final p in parts)
                        if (p.$2 > 0)
                          Expanded(
                            flex: p.$2,
                            child: Container(
                              height: 10,
                              margin: const EdgeInsets.only(right: 2),
                              decoration: BoxDecoration(color: p.$3, borderRadius: BorderRadius.circular(3)),
                            ),
                          ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              for (final p in parts)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Container(width: 9, height: 9, decoration: BoxDecoration(color: p.$3, shape: BoxShape.circle)),
                      const SizedBox(width: 10),
                      Expanded(child: Text(p.$1, style: text.bodyMedium)),
                      Text(
                        Fmt.price(p.$2),
                        style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600, fontFeatures: _tabular),
                      ),
                      SizedBox(
                        width: 48,
                        child: Text(
                          share(p.$2),
                          textAlign: TextAlign.right,
                          style: text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: 6),
            Divider(height: 1, color: AppColors.ring),
            const SizedBox(height: 8),
            detail(
              'Łączna kwota użytych rabatów',
              Fmt.price(s.discountsGrosze),
              hint: s.discountsCount == 0 ? null : ordersWord(s.discountsCount),
            ),
            if (s.depositsGrosze > 0) detail('Zadatki w karcie online', Fmt.price(s.depositsGrosze)),
            detail(
              'Kaucja',
              Fmt.price(s.kaucjaGrosze),
              hint: s.kaucjaCount > 0 ? _packs(s.kaucjaCount) : 'składniki z kaucją: Inwentaryzacja → Składniki',
            ),
            if (s.cancelled > 0) detail('Anulowane i puste', '${s.cancelled}'),
          ],
        ),
      ),
    );
  }
}

/// Jeden krok rozliczenia: ikona i tytuł, kontrola (chip) i informacja po prawej, pod spodem wiersze.
class _Block extends StatelessWidget {
  const _Block({required this.icon, required this.title, required this.children, this.chip, this.help});

  final AppIconData icon;
  final String title;
  final Widget? chip;
  final String? help;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Glyph(icon.duotone, size: 20, color: AppColors.textMuted),
              const SizedBox(width: 10),
              Text(title, style: text.titleSmall),
              if (help != null) _Info(help!),
              const Spacer(),
              ?chip,
            ],
          ),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }
}

/// Wiersz w bloku: napis (z opcjonalnym drobnym opisem) i wartość albo pole po prawej.
class _Line extends StatelessWidget {
  const _Line(this.label, this.trailing, {this.sub, this.subColor});

  final String label;
  final String? sub;

  /// Kolor opisu (ostrzeżenie); bez niego szary.
  final Color? subColor;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // Wiersz z samą kwotą jest niższy niż wiersz z polem do wpisania.
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: trailing is _Amount && !(trailing as _Amount).big ? 34 : 44),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, style: text.bodyMedium),
                if (sub != null) Text(sub!, style: text.bodySmall?.copyWith(color: subColor ?? AppColors.textMuted)),
              ],
            ),
          ),
          trailing,
        ],
      ),
    );
  }
}

/// Raport dnia: liczby dnia, „Jak zapłacono” i petty cash po lewej, rozliczenie krok po kroku po prawej. Zmiany
/// zapisują się same (po [daySaveDelay] bez pisania i przy wyjściu z dnia), a pasek na dole ma stan zapisu
/// i „Zakończ dzień”.
class _DayReport extends ConsumerStatefulWidget {
  const _DayReport({
    super.key,
    required this.restaurantId,
    required this.day,
    required this.openDay,
    required this.summary,
    required this.unclosed,
    required this.blocking,
    required this.onClosed,
  });

  final String restaurantId;
  final DateTime day;

  /// Bieżący dzień lokalu: tylko jego da się zakończyć.
  final DateTime openDay;
  final DaySummary summary;
  final List<UnclosedOrder> unclosed;

  /// Otwarte zamówienia, które wstrzymują „Zakończ dzień”.
  final int blocking;

  /// Po „Zakończ dzień”: ekran wraca do bieżącego dnia lokalu (już następnego).
  final VoidCallback onClosed;

  @override
  ConsumerState<_DayReport> createState() => _DayReportState();
}

class _DayReportState extends ConsumerState<_DayReport> {
  late final DayReport? _report = widget.summary.report;

  /// Repozytorium zapamiętane na zapis przy zamknięciu ekranu (wtedy `ref` już nie działa).
  late final _repo = ref.read(repositoryProvider);
  late final _fiscal = TextEditingController(text: _money(_report?.fiscalGrosze) ?? '');
  late final _fiscalTax = TextEditingController(text: _money(_report?.fiscalTaxGrosze) ?? '');
  late final _correction = TextEditingController(text: _money(_report?.salesCorrectionGrosze) ?? '');
  late final _online = TextEditingController(text: _money(_report?.onlineGrosze) ?? '');
  late final _cash = TextEditingController(text: _money(_report?.cashCountedGrosze) ?? '');
  late final _note = TextEditingController(text: _report?.note ?? '');

  /// Policzone nominały (grosze nominału → sztuki).
  late Map<int, int> _counts = {...?_report?.cashCounts};

  /// Kwoty z platform dostaw według nazwy (lista platform z „Ustawienia lokalu” i te zapisane w raporcie).
  late final Map<String, TextEditingController> _platforms = {
    for (final p in _report?.platforms ?? const <TerminalReport>[]) p.name: TextEditingController(text: groszeToText(p.grosze)),
  };

  late final List<(TextEditingController, TextEditingController)> _terminals = [
    for (final t in _report?.terminals ?? const <TerminalReport>[])
      (TextEditingController(text: t.name), TextEditingController(text: groszeToText(t.grosze))),
    if ((_report?.terminals ?? const []).isEmpty) (TextEditingController(text: 'Terminal 1'), TextEditingController()),
  ];

  // Autozapis: każda zmiana podbija [_version]; zapisane jest to, co było przy [_savedVersion].
  Timer? _timer;
  int _version = 0;
  int _savedVersion = 0;
  Future<void>? _inFlight;
  bool _saving = false;
  Object? _error;

  /// Kwota w polu, której nie da się odczytać: do poprawki nic się nie zapisuje.
  bool _invalid = false;
  DateTime? _savedAt;
  String? _savedBy;

  /// Zalogowany pracownik (autor zapisu i zakończenia), czytany w build.
  String? _memberId;
  String? _memberName;

  bool _closing = false;

  /// Zakończony tu przed odświeżeniem podsumowania z bazy.
  DateTime? _closedHere;

  bool get _dirty => _version != _savedVersion;
  DateTime? get _closedAt => _closedHere ?? widget.summary.report?.closedAt;
  bool get _closed => _closedAt != null;

  @override
  void dispose() {
    _timer?.cancel();
    // Niezapisane zmiany przy wyjściu z dnia albo z zakładki: zapis po tym, który właśnie trwa.
    if (_dirty && !_closed && !_invalidField()) {
      final send = _snapshot();
      final previous = _inFlight ?? Future<void>.value();
      unawaited(previous.then((_) => send()).catchError((Object _) {}));
    }
    _fiscal.dispose();
    _fiscalTax.dispose();
    _correction.dispose();
    _online.dispose();
    _cash.dispose();
    _note.dispose();
    for (final (a, b) in _terminals) {
      a.dispose();
      b.dispose();
    }
    for (final c in _platforms.values) {
      c.dispose();
    }
    super.dispose();
  }

  int? _parse(TextEditingController c) => c.text.trim().isEmpty ? null : parseGrosze(c.text);

  bool _invalidField() => [
    _fiscal,
    _fiscalTax,
    _correction,
    _online,
    _cash,
    for (final (_, amount) in _terminals) amount,
    ..._platforms.values,
  ].any((c) => c.text.trim().isNotEmpty && parseGrosze(c.text) == null);

  /// Suma wpisanych kwot. Null: nic nie wpisano.
  int? _sum(Iterable<TextEditingController> fields) {
    final values = [for (final c in fields) _parse(c)];
    if (values.every((v) => v == null)) return null;
    return values.fold<int>(0, (s, v) => s + (v ?? 0));
  }

  /// Zapis obecnych wartości (odczytanych teraz, wysłanych później).
  Future<void> Function() _snapshot() {
    final repo = _repo;
    final restaurantId = widget.restaurantId;
    final day = widget.day;
    final fiscal = _parse(_fiscal);
    final fiscalTax = _parse(_fiscalTax);
    final correction = _parse(_correction);
    final terminals = [
      for (final (name, amount) in _terminals)
        if (_parse(amount) case final grosze?) TerminalReport(name.text.trim(), grosze),
    ];
    final cash = _parse(_cash);
    final note = _note.text;
    final memberId = _memberId;
    final platforms = [
      for (final e in _platforms.entries)
        if (_parse(e.value) case final grosze?) TerminalReport(e.key, grosze),
    ];
    final online = _parse(_online);
    final counts = Map<int, int>.of(_counts);
    return () => repo.saveDayReport(
      restaurantId,
      day,
      fiscalGrosze: fiscal,
      fiscalTaxGrosze: fiscalTax,
      terminals: terminals,
      cashCountedGrosze: cash,
      note: note,
      memberId: memberId,
      platforms: platforms,
      onlineGrosze: online,
      salesCorrectionGrosze: correction,
      cashCounts: counts,
    );
  }

  void _changed() {
    if (_closed) return;
    setState(() {
      _version++;
      _error = null;
      _invalid = false;
    });
    _timer?.cancel();
    _timer = Timer(daySaveDelay, () => unawaited(_flush()));
  }

  /// Zapisuje wszystko, co niezapisane (także zmiany zrobione w trakcie zapisu). False: zapis się nie udał.
  Future<bool> _flush() async {
    _timer?.cancel();
    while (mounted && _dirty && _error == null && !_invalid) {
      if (_inFlight case final running?) {
        await running;
        continue;
      }
      final run = _saveOnce();
      _inFlight = run;
      await run;
      _inFlight = null;
    }
    return !_dirty;
  }

  Future<void> _saveOnce() async {
    if (_invalidField()) {
      setState(() => _invalid = true);
      return;
    }
    final version = _version;
    final send = _snapshot();
    setState(() => _saving = true);
    try {
      await send();
      if (!mounted) return;
      setState(() {
        _savedVersion = version;
        _savedAt = DateTime.now();
        _savedBy = _memberName;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = e);
        showError(context, e);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _retry() {
    setState(() => _error = null);
    unawaited(_flush());
  }

  Future<void> _countCash() async {
    final result = await showDialog<Map<int, int>>(
      context: context,
      builder: (_) => CashCountDialog(initial: _counts, readOnly: _closed),
    );
    if (result == null || !mounted || _closed) return;
    _counts = result;
    _cash.text = result.isEmpty ? '' : groszeToText(cashCountsTotal(result));
    _changed();
  }

  Future<void> _closeDay({
    required EnvelopeCash? envelope,
    required int? shouldBe,
    required int? counted,
    required int? terminals,
  }) async {
    if (_closing) return;
    setState(() => _closing = true);
    try {
      if (!await _flush()) {
        if (mounted) {
          showMessage(
            context,
            _invalid
                ? 'Popraw kwotę w rozliczeniu, na przykład 1250 albo 1250,50.'
                : 'Podsumowanie się nie zapisało. Spróbuj jeszcze raz.',
            tone: ToastTone.warning,
          );
        }
        return;
      }
      if (!mounted) return;
      final s = widget.summary;
      final online = _parse(_online);
      final first = await showDialog<bool>(
        context: context,
        builder: (_) => _CloseDayDialog(
          day: widget.day,
          summary: s,
          fiscal: _parse(_fiscal),
          envelope: envelope,
          shouldBe: shouldBe,
          counted: counted,
          warnings: [
            if (_parse(_fiscal) == null) 'Nie wpisano raportu dobowego z kasy fiskalnej.',
            if (counted == null) 'Nie wpisano policzonej gotówki.',
            if (counted != null && shouldBe != null && counted != shouldBe)
              'Gotówka w kasie się nie zgadza: różnica ${_signed(counted - shouldBe)}.',
            if (terminals == null && s.expectedCardGrosze > 0) 'Nie wpisano kwot z terminali płatniczych.',
            if (online == null && s.cardOnlineGrosze > 0) 'Nie wpisano płatności online z raportu operatora.',
          ],
        ),
      );
      if (first != true || !mounted) return;
      final sure = await confirm(
        context,
        title: 'Na pewno zakończyć dzień ${_dm(widget.day)}?',
        message:
            'Tego nie da się cofnąć. Kwot, notatki i petty cash z tego dnia nie zmienisz już na żadnym komputerze, '
            'a sprzedaż od teraz liczy się do następnego dnia.',
        action: 'Zakończ dzień',
        destructive: true,
      );
      if (!sure || !mounted) return;
      final next = await _repo.closeDay(widget.restaurantId, widget.day, memberId: _memberId);
      if (!mounted) return;
      setState(() => _closedHere = DateTime.now());
      ref
        ..invalidate(openBusinessDayProvider(widget.restaurantId))
        ..invalidate(daySummaryProvider((restaurantId: widget.restaurantId, day: widget.day)));
      showMessage(
        context,
        'Dzień ${_dm(widget.day)} zakończony. Sprzedaż liczy się teraz do ${_dm(next)}.',
        tone: ToastTone.success,
      );
      widget.onClosed();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _closing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.summary;
    final member = ref.watch(panelMemberProvider);
    _memberId = member?.dbMemberId;
    _memberName = member?.name;
    final editable = !_closed;
    final terminals = _sum([for (final (_, amount) in _terminals) amount]);
    // Platformy z ustawień lokalu: pole na kwotę dla każdej (zapisane wcześniej zostają, nawet po usunięciu z listy).
    final platformNames = ref.watch(profileProvider(widget.restaurantId)).value?.delivery.deliveryPlatforms ?? const <String>[];
    if (editable) {
      for (final n in platformNames) {
        _platforms.putIfAbsent(n, TextEditingController.new);
      }
    }
    final platforms = _sum(_platforms.values);
    final fiscal = _parse(_fiscal);
    final fiscalTax = _parse(_fiscalTax);
    final online = _parse(_online);
    final netFiscal = fiscalNet(fiscal, fiscalTax);
    final taxTooHigh = fiscalTaxTooHigh(fiscal, fiscalTax);
    final avg = averageBill(s, fiscalNetGrosze: netFiscal);
    final envelope = envelopeCash(
      s,
      fiscalGrosze: fiscal,
      terminalsGrosze: terminals,
      onlineGrosze: online,
      correctionGrosze: _parse(_correction),
    );
    // Płatności online z raportu operatora, a bez niego z panelu (tak samo w kopercie).
    final onlineUsed = online ?? s.cardOnlineGrosze;
    final shouldBe = cashShouldBe(s, envelope);
    final countedCash = _parse(_cash);
    final cashDiff = countedCash == null || shouldBe == null ? null : countedCash - shouldBe;
    final fromCounts = _counts.isNotEmpty && cashCountsTotal(_counts) == countedCash;

    final cashHelp = [
      'Powinno być = Do koperty + gotówka na następny dzień (Ustawienia lokalu → Podsumowanie dnia). '
          'Petty cash licz osobno.',
      if (s.tipsCashGrosze > 0)
        'Napiwki gotówką (${Fmt.price(s.tipsCashGrosze)}) nie są wliczone: wyjmij je z kasy przed liczeniem.',
    ].join('\n');
    final envelopeHelp = [
      'Płatności gotówką = raport dobowy minus terminale, płatności online oraz przelewy i inne.',
      'Do koperty = płatności gotówką minus korekta sprzedaży, zasilenie petty cash i kaucja.',
      if (terminals == null || online == null) 'Bez wpisanych terminali i płatności online liczą się kwoty z panelu.',
      if (s.tipsCardGrosze > 0)
        'W terminalach są napiwki kartą (${Fmt.price(s.tipsCardGrosze)}), więc o tyle mniej jest do koperty.',
    ].join('\n');

    final tiles = _Tiles([
      StatTile(
        label: 'Obrót',
        value: Fmt.price(s.revenueGrosze),
        icon: AppIcons.receipt,
        color: TileColors.green,
        hint: [
          ordersWord(s.orders),
          if (s.takeaway > 0) 'w lokalu ${s.dineIn} · na wynos ${s.takeaway}',
        ].join(' · '),
      ),
      StatTile(
        label: 'Średni rachunek',
        value: avg == null ? '—' : Fmt.price(avg.grosze),
        icon: AppIcons.chartPie,
        color: TileColors.blue,
        hint: avg == null
            ? 'Brak zamówień'
            : (avg.fromReport ? 'z netto fiskalnego' : 'szacunek z panelu, uzupełnij kasę fiskalną'),
      ),
      Tooltip(
        message: envelopeHelp,
        child: StatTile(
          label: 'Do koperty',
          value: envelope == null ? '—' : _plain(envelope.total),
          icon: AppIcons.envelope,
          color: envelope != null && envelope.total < 0 ? TileColors.rose : TileColors.violet,
          hint: envelope == null ? 'wpisz raport dobowy' : 'gotówka do odłożenia',
        ),
      ),
      // Różnica gotówki w kasie (11.12.2026, prośba użytkownika: „w górnym widżecie powinna się wyświetlać różnica”).
      Tooltip(
        message: cashHelp,
        child: StatTile(
          label: 'Gotówka w kasie',
          value: cashDiff == null ? '—' : _signed(cashDiff),
          icon: AppIcons.money,
          color: cashDiff == null ? TileColors.amber : (cashDiff == 0 ? TileColors.green : TileColors.rose),
          hint: shouldBe == null
              ? 'różnica: najpierw wpisz raport dobowy'
              : countedCash == null
              ? 'różnica: wpisz policzoną gotówkę'
              : cashDiff == 0
              ? 'różnica: zgadza się z „Powinno być”'
              : 'różnica: policzona ${Fmt.price(countedCash)}, powinno ${Fmt.price(shouldBe)}',
        ),
      ),
    ]);

    final left = <Widget>[
      _PaymentsCard(summary: s),
      const SizedBox(height: 28),
      _PettySection(restaurantId: widget.restaurantId, day: widget.day, summary: s, editable: editable),
    ];

    Widget divider() => Divider(height: 1, color: AppColors.ring);
    final right = <Widget>[
      _TitledCard(
        title: 'Rozliczenie dnia',
        description: editable
            ? 'Wpisz kwoty z raportów i z kasy. Zmiany zapisują się same, a przy każdym kroku widać, czy się zgadza.'
            : 'Dzień zakończony: kwoty tylko do odczytu.',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Block(
              icon: AppIcons.cashRegister,
              title: 'Kasa fiskalna',
              chip: _DiffChip(expected: s.revenueGrosze, actual: fiscal, empty: 'Wpisz raport'),
              help: 'Raport dobowy wydrukowany na koniec dnia porównujemy z obrotem w panelu.',
              children: [
                _Line('Obrót w panelu', _Amount(Fmt.price(s.revenueGrosze))),
                _Line('Raport dobowy (brutto)', _MoneyField(controller: _fiscal, onChanged: _changed, enabled: editable)),
                // Nazwa pola zostaje na prośbę użytkownika (14.12.2026), a wpisuje się w nie podatek z raportu.
                _Line(
                  'Netto z raportu',
                  _MoneyField(controller: _fiscalTax, onChanged: _changed, enabled: editable),
                  sub: taxTooHigh
                      ? 'Za dużo jak na podatek. Wpisz sam podatek, nie kwotę netto.'
                      : 'Wpisz podatek fiskalny z raportu dobowego.',
                  subColor: taxTooHigh ? _warn : null,
                ),
                _Line(
                  'Netto (fiskalny)',
                  _Amount(netFiscal == null ? '—' : Fmt.price(netFiscal)),
                  sub: 'Raport dobowy minus podatek. Do średniego rachunku.',
                ),
              ],
            ),
            divider(),
            _Block(
              icon: AppIcons.creditCard,
              title: 'Terminale płatnicze',
              chip: _DiffChip(expected: s.expectedCardGrosze, actual: terminals, empty: 'Wpisz terminale'),
              help: 'Płatności kartą z napiwkami. Do koperty liczy się kwota z terminali, a bez niej karty z panelu.',
              children: [
                for (final (i, (name, amount)) in _terminals.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: name,
                            enabled: editable,
                            maxLength: 60,
                            onChanged: (_) => _changed(),
                            decoration: const InputDecoration(hintText: 'Nazwa terminala', isDense: true, counterText: ''),
                          ),
                        ),
                        const SizedBox(width: 12),
                        _MoneyField(controller: amount, onChanged: _changed, enabled: editable),
                        if (editable)
                          DeleteButton(
                            tooltip: 'Usuń terminal',
                            onPressed: _terminals.length == 1
                                ? null
                                : () {
                                    final removed = _terminals.removeAt(i);
                                    removed.$1.dispose();
                                    removed.$2.dispose();
                                    _changed();
                                  },
                          ),
                      ],
                    ),
                  ),
                if (editable)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () {
                        _terminals.add((TextEditingController(text: 'Terminal ${_terminals.length + 1}'), TextEditingController()));
                        _changed();
                      },
                      icon: const Glyph(AppIcons.plus, size: 16),
                      label: const Text('Dodaj terminal'),
                    ),
                  ),
                _Line('Karty w panelu', _Amount(Fmt.price(s.expectedCardGrosze))),
              ],
            ),
            divider(),
            // Płatności online do wpisania i kwota z zamówień na wynos opłaconych online (11.12.2026, prośba
            // użytkownika).
            _Block(
              icon: AppIcons.deviceMobile,
              title: 'Płatności online',
              chip: _DiffChip(expected: s.cardOnlineGrosze, actual: online, empty: 'Wpisz online'),
              help:
                  'Karta w aplikacji Table i zadatki z rezerwacji. Wpisz kwotę z raportu operatora płatności: '
                  'do koperty liczy się wtedy ona zamiast kwoty z panelu.',
              children: [
                _Line('Online w panelu', _Amount(Fmt.price(s.cardOnlineGrosze))),
                _Line(
                  'Na wynos opłacone online',
                  _Amount(Fmt.price(s.takeawayOnlineGrosze)),
                  sub: s.takeawayOnlineCount == 0 ? 'Brak takich zamówień.' : ordersWord(s.takeawayOnlineCount),
                ),
                if (s.depositsGrosze > 0) _Line('Zadatki z rezerwacji', _Amount(Fmt.price(s.depositsGrosze))),
                _Line(
                  'Płatności online z raportu',
                  _MoneyField(controller: _online, onChanged: _changed, enabled: editable),
                  sub: 'Z raportu operatora płatności.',
                ),
              ],
            ),
            if (_platforms.isNotEmpty) ...[
              divider(),
              _Block(
                icon: AppIcons.moped,
                title: 'Platformy dostaw',
                chip: _DiffChip(expected: platforms, actual: onlineUsed, empty: 'Wpisz kwoty'),
                help: 'Różnica = płatności online minus suma platform dostaw.',
                children: [
                  for (final e in _platforms.entries)
                    _Line(e.key, _MoneyField(controller: e.value, onChanged: _changed, enabled: editable)),
                  _Line('Razem', _Amount(Fmt.price(platforms ?? 0))),
                  _Line(
                    'Różnica',
                    _Amount(platforms == null ? '—' : _signed(onlineUsed - platforms)),
                    sub: 'Płatności online minus razem.',
                  ),
                ],
              ),
            ],
            divider(),
            _Block(
              icon: AppIcons.envelope,
              title: 'Gotówka do koperty',
              help: envelopeHelp,
              children: [
                _Line('Raport dobowy', _Amount(envelope == null ? '—' : Fmt.price(envelope.fiscal))),
                _Line('− Terminale', _Amount('−${Fmt.price(terminals ?? s.expectedCardGrosze)}')),
                _Line(
                  '− Płatności online',
                  _Amount('−${Fmt.price(onlineUsed)}'),
                  sub: online == null ? 'z panelu' : 'z raportu operatora',
                ),
                _Line('− Przelewy i inne', _Amount('−${Fmt.price(s.otherGrosze)}')),
                const SizedBox(height: 4),
                Divider(height: 1, color: AppColors.ring),
                _Line('Płatności gotówką', _Amount(envelope == null ? '—' : _plain(envelope.cash))),
                _Line('− Korekta sprzedaży', _MoneyField(controller: _correction, onChanged: _changed, enabled: editable)),
                _Line(
                  '− Zasilenie petty cash',
                  _Amount('−${Fmt.price(s.pettyInGrosze)}'),
                  sub: 'Wpłaty w Petty cash z tego dnia.',
                ),
                _Line('− Kaucja', _Amount('−${Fmt.price(s.kaucjaGrosze)}')),
                const SizedBox(height: 4),
                Divider(height: 1, color: AppColors.ring),
                _Line(
                  'Do koperty',
                  _Amount(
                    envelope == null ? '—' : _plain(envelope.total),
                    big: true,
                    color: envelope != null && envelope.total < 0 ? _warn : null,
                  ),
                  sub: envelope == null ? 'Najpierw wpisz raport dobowy.' : null,
                ),
              ],
            ),
            divider(),
            _Block(
              icon: AppIcons.money,
              title: 'Gotówka w kasie',
              chip: _DiffChip(
                expected: shouldBe,
                actual: countedCash,
                empty: shouldBe == null ? 'Wpisz raport' : 'Wpisz gotówkę',
              ),
              help: cashHelp,
              children: [
                _Line('Do koperty', _Amount(envelope == null ? '—' : _plain(envelope.total))),
                _Line(
                  '+ Na następny dzień',
                  _Amount(Fmt.price(s.cashFloatGrosze)),
                  sub: 'Ustawienia lokalu → Podsumowanie dnia.',
                ),
                const SizedBox(height: 4),
                Divider(height: 1, color: AppColors.ring),
                _Line('Powinno być', _Amount(shouldBe == null ? '—' : _plain(shouldBe), big: true)),
                _Line(
                  'Policzona gotówka',
                  _MoneyField(controller: _cash, onChanged: _changed, enabled: editable),
                  sub: fromCounts ? 'Z nominałów.' : null,
                ),
                if (s.tipsCashGrosze > 0)
                  _Line(
                    'Napiwki gotówką',
                    _Amount(Fmt.price(s.tipsCashGrosze)),
                    sub: 'Poza „Powinno być”: wyjmij je przed liczeniem.',
                  ),
                if (editable || _counts.isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _countCash,
                      icon: const Glyph(AppIcons.coins, size: 16),
                      label: Text(editable ? 'Policz nominały' : 'Pokaż nominały'),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 28),
      _TitledCard(
        title: 'Notatka',
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
          child: TextField(
            controller: _note,
            enabled: editable,
            minLines: 2,
            maxLines: 5,
            maxLength: 2000,
            onChanged: (_) => _changed(),
            decoration: const InputDecoration(hintText: 'Coś do zapamiętania z tego dnia', counterText: ''),
          ),
        ),
      ),
    ];

    final closedAt = _closedAt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(32, 0, 32, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1180),
                child: LayoutBuilder(
                  builder: (context, c) {
                    final wide = c.maxWidth >= 940;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (closedAt != null) ...[
                          _ClosedBanner(
                            closedAt: closedAt,
                            by: _closedHere != null ? _memberName : widget.summary.report?.closedBy,
                          ),
                          const SizedBox(height: 20),
                        ],
                        if (widget.unclosed.isNotEmpty) ...[
                          _UnclosedBanner(orders: widget.unclosed, blocking: widget.blocking),
                          const SizedBox(height: 20),
                        ],
                        tiles,
                        const SizedBox(height: 28),
                        if (wide)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 5, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: left)),
                              const SizedBox(width: 24),
                              Expanded(flex: 6, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: right)),
                            ],
                          )
                        else
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [...left, const SizedBox(height: 28), ...right],
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
        _bar(
          context,
          onClose: () => _closeDay(envelope: envelope, shouldBe: shouldBe, counted: countedCash, terminals: terminals),
        ),
      ],
    );
  }

  /// Pasek na dole: stan autozapisu po lewej, „Zakończ dzień” po prawej.
  Widget _bar(BuildContext context, {required VoidCallback onClose}) {
    final text = Theme.of(context).textTheme;
    final savedAt = _savedAt ?? _report?.updatedAt;
    final savedBy = _savedAt != null ? _savedBy : _report?.updatedBy;
    final closedAt = _closedAt;
    final (String status, Color dot) = closedAt != null
        ? ('Dzień zakończony ${Fmt.time(closedAt)}', _ok)
        : _invalid
        ? ('Popraw kwotę, na przykład 1250 albo 1250,50. Do tego czasu zmiany się nie zapisują.', _warn)
        : _error != null
        ? ('Nie zapisano zmian.', AppColors.error)
        : (_saving || _dirty)
        ? ('Zapisywanie…', AppColors.textDisabled)
        : savedAt != null
        ? ('Zapisano automatycznie ${Fmt.time(savedAt)}${savedBy == null ? '' : ' · $savedBy'}', _ok)
        : ('Zmiany zapisują się automatycznie.', AppColors.textDisabled);

    final isOpenDay = widget.day == widget.openDay;
    final Widget? action = closedAt != null
        ? null
        : !isOpenDay
        ? Text(
            'Zakończyć można tylko bieżący dzień lokalu (${_dm(widget.openDay)}).',
            style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.blocking > 0) ...[
                Text(
                  'Najpierw zamknij ${ordersWord(widget.blocking)}',
                  style: text.bodyMedium?.copyWith(color: _warn, fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 14),
              ],
              FilledButton.icon(
                onPressed: widget.blocking > 0 || _closing ? null : onClose,
                icon: const Glyph(AppIcons.lock, size: 18),
                label: const Text('Zakończ dzień'),
              ),
            ],
          );

    return Container(
      padding: const EdgeInsets.fromLTRB(32, 12, 32, 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.ringStrong)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Row(
          children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                status,
                style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (_error != null && closedAt == null)
              TextButton(onPressed: _retry, child: const Text('Spróbuj ponownie')),
            const Spacer(),
            ?action,
          ],
        ),
      ),
    );
  }
}

/// Pierwsze potwierdzenie „Zakończ dzień”: najważniejsze kwoty dnia i czego brakuje. Drugie (nie da się cofnąć)
/// to zwykłe okno potwierdzenia.
class _CloseDayDialog extends StatelessWidget {
  const _CloseDayDialog({
    required this.day,
    required this.summary,
    required this.fiscal,
    required this.envelope,
    required this.shouldBe,
    required this.counted,
    required this.warnings,
  });

  final DateTime day;
  final DaySummary summary;
  final int? fiscal;
  final EnvelopeCash? envelope;
  final int? shouldBe;
  final int? counted;
  final List<String> warnings;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final s = summary;
    Widget row(String label, String value, {Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(child: Text(label, style: text.bodyMedium?.copyWith(color: AppColors.textMuted))),
          Text(
            value,
            style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600, color: color, fontFeatures: _tabular),
          ),
        ],
      ),
    );
    final e = envelope;
    final c = counted;
    final should = shouldBe;
    return AlertDialog(
      title: Text('Zakończyć dzień ${Fmt.dayShort(day)}?'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            row('Obrót', '${Fmt.price(s.revenueGrosze)} · ${ordersWord(s.orders)}'),
            row('Raport dobowy', fiscal == null ? 'nie wpisano' : Fmt.price(fiscal!), color: fiscal == null ? _warn : null),
            row('Do koperty', e == null ? '—' : _plain(e.total)),
            row('Powinno być w kasie', should == null ? '—' : _plain(should)),
            row(
              'Policzona gotówka',
              c == null ? 'nie wpisano' : Fmt.price(c),
              color: c == null || (should != null && c != should) ? _warn : null,
            ),
            if (warnings.isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                decoration: BoxDecoration(
                  color: _warn.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _warn.withValues(alpha: 0.45)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final w in warnings)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Padding(
                              padding: EdgeInsets.only(top: 2),
                              child: Glyph(AppIcons.warning, size: 15, color: _warn),
                            ),
                            const SizedBox(width: 8),
                            Expanded(child: Text(w, style: text.bodyMedium)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            Text(
              'Sprawdź kwoty. W następnym kroku potwierdzisz zakończenie dnia.',
              style: text.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          style: TextButton.styleFrom(foregroundColor: AppColors.textMuted),
          child: const Text('Anuluj'),
        ),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Dalej')),
      ],
    );
  }
}

/// Liczenie gotówki nominałami (11.12.2026, prośba użytkownika: „po kliknięciu mają się wyświetlać wszystkie
/// nominały i ile ich masz, ma to pomóc liczyć »Policzona gotówka«”): banknoty po lewej, monety po prawej, przy każdym
/// liczba sztuk z − i + oraz kwota, na dole suma. „Wpisz” wpisuje sumę do „Policzona gotówka” i zapamiętuje
/// nominały w podsumowaniu dnia. Zwraca nominały (grosze → sztuki) albo null.
class CashCountDialog extends StatefulWidget {
  const CashCountDialog({super.key, required this.initial, this.readOnly = false});

  final Map<int, int> initial;

  /// Zakończony dzień: tylko podgląd.
  final bool readOnly;

  @override
  State<CashCountDialog> createState() => _CashCountDialogState();
}

class _CashCountDialogState extends State<CashCountDialog> {
  late final Map<int, TextEditingController> _fields = {
    for (final d in cashDenominations)
      d: TextEditingController(text: (widget.initial[d] ?? 0) > 0 ? '${widget.initial[d]}' : ''),
  };

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  int _count(int d) => int.tryParse(_fields[d]!.text.trim()) ?? 0;

  Map<int, int> get _counts => {
    for (final d in cashDenominations)
      if (_count(d) > 0) d: _count(d),
  };

  void _step(int d, int by) {
    final value = (_count(d) + by).clamp(0, 99999);
    _fields[d]!.text = value == 0 ? '' : '$value';
    setState(() {});
  }

  Widget _row(BuildContext context, int d) {
    final text = Theme.of(context).textTheme;
    final count = _count(d);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 60,
            child: Text(denominationLabel(d), style: text.titleSmall?.copyWith(fontFeatures: _tabular)),
          ),
          IconButton(
            tooltip: 'Mniej',
            onPressed: widget.readOnly || count == 0 ? null : () => _step(d, -1),
            icon: const Glyph(AppIcons.minus, size: 16),
          ),
          SizedBox(
            width: 64,
            child: TextField(
              key: ValueKey('nominal-$d'),
              controller: _fields[d],
              enabled: !widget.readOnly,
              onChanged: (_) => setState(() {}),
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
              textAlign: TextAlign.center,
              style: const TextStyle(fontFeatures: _tabular),
              decoration: const InputDecoration(hintText: '0', isDense: true),
            ),
          ),
          IconButton(
            tooltip: 'Więcej',
            onPressed: widget.readOnly ? null : () => _step(d, 1),
            icon: const Glyph(AppIcons.plus, size: 16),
          ),
          Expanded(
            child: Text(
              count == 0 ? '' : Fmt.price(d * count),
              textAlign: TextAlign.right,
              style: text.bodyMedium?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final total = cashCountsTotal(_counts);
    Widget column(String title, Iterable<int> values) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(title, style: text.labelLarge?.copyWith(color: AppColors.textMuted)),
        ),
        for (final d in values) _row(context, d),
      ],
    );
    return AlertDialog(
      title: const Text('Policz gotówkę'),
      content: SizedBox(
        width: 700,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: column('Banknoty', cashDenominations.where((d) => d >= 1000))),
                  const SizedBox(width: 28),
                  Expanded(child: column('Monety', cashDenominations.where((d) => d < 1000))),
                ],
              ),
              const SizedBox(height: 12),
              Divider(height: 1, color: AppColors.ring),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text('Razem', style: text.titleMedium),
                  const Spacer(),
                  Text(
                    Fmt.price(total),
                    style: text.titleLarge?.copyWith(fontWeight: FontWeight.w600, fontFeatures: _tabular),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: widget.readOnly
          ? [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Zamknij'))]
          : [
              TextButton(
                onPressed: total == 0
                    ? null
                    : () {
                        for (final c in _fields.values) {
                          c.clear();
                        }
                        setState(() {});
                      },
                child: const Text('Wyczyść'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                style: TextButton.styleFrom(foregroundColor: AppColors.textMuted),
                child: const Text('Anuluj'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, _counts),
                child: Text('Wpisz ${Fmt.price(total)}'),
              ),
            ],
    );
  }
}

/// Petty cash: zasilenia z utargu (wpłaty) i drobne wydatki (np. cytryny, taksówka). Od 14.12.2026 według wzoru
/// użytkownika: zasilenie zmniejsza „Do koperty”, a wydatki idą z petty cash i koperty nie zmieniają.
class _PettySection extends ConsumerStatefulWidget {
  const _PettySection({required this.restaurantId, required this.day, required this.summary, required this.editable});

  final String restaurantId;
  final DateTime day;
  final DaySummary summary;

  /// Zakończony dzień: bez dodawania i usuwania.
  final bool editable;

  @override
  ConsumerState<_PettySection> createState() => _PettySectionState();
}

class _PettySectionState extends ConsumerState<_PettySection> {
  final _description = TextEditingController();
  final _amount = TextEditingController();
  bool _out = true;
  bool _busy = false;

  @override
  void dispose() {
    _description.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _refresh() => ref.invalidate(daySummaryProvider((restaurantId: widget.restaurantId, day: widget.day)));

  Future<void> _add() async {
    final amount = parseGrosze(_amount.text);
    if (_description.text.trim().isEmpty) {
      showMessage(context, 'Wpisz, na co poszły pieniądze.', tone: ToastTone.warning);
      return;
    }
    if (amount == null || amount <= 0) {
      showMessage(context, 'Wpisz kwotę, na przykład 12,50.', tone: ToastTone.warning);
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).addPetty(
        widget.restaurantId,
        widget.day,
        out: _out,
        description: _description.text.trim(),
        amountGrosze: amount,
        memberId: ref.read(panelMemberProvider)?.dbMemberId,
      );
      _description.clear();
      _amount.clear();
      _refresh();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(PettyEntry e) async {
    final ok = await confirm(
      context,
      title: 'Usunąć wpis?',
      message: '${e.description}, ${Fmt.price(e.amountGrosze)}.',
      action: 'Usuń',
      destructive: true,
    );
    if (!ok) return;
    try {
      await ref.read(repositoryProvider).deletePetty(e.id);
      _refresh();
    } catch (err) {
      if (mounted) showError(context, err);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final s = widget.summary;
    final balance = s.pettyInGrosze - s.pettyOutGrosze;
    return SettingsSection(
      title: 'Petty cash',
      description: s.petty.isEmpty
          ? 'Wpłata to zasilenie petty cash z utargu (odejmuje się od „Do koperty”), wydatek idzie z petty cash.'
          : 'Bilans dnia ${_signed(balance)}. Wpłaty (${Fmt.price(s.pettyInGrosze)}) odejmują się od „Do koperty”.',
      children: [
        if (widget.editable)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Row(
              children: [
                SegmentedTabs<bool>(
                  options: const [(true, 'Wydatek'), (false, 'Wpłata')],
                  selected: _out,
                  onChanged: (v) => setState(() => _out = v),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _description,
                    maxLength: 200,
                    onSubmitted: (_) => _add(),
                    decoration: InputDecoration(
                      hintText: _out ? 'Na co, np. cytryny' : 'Skąd, np. z utargu',
                      isDense: true,
                      counterText: '',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                _MoneyField(controller: _amount, width: 130),
                const SizedBox(width: 6),
                IconButton.filled(
                  tooltip: 'Dodaj',
                  onPressed: _busy ? null : _add,
                  icon: const Glyph(AppIcons.plus, size: 18),
                ),
              ],
            ),
          )
        else if (s.petty.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Text('Brak wpisów.', style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
          ),
        for (final e in s.petty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 12, 10),
            child: Row(
              children: [
                Glyph(e.out ? AppIcons.minus : AppIcons.plus, size: 14, color: e.out ? _warn : _ok),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.description, style: text.bodyMedium),
                      Text(
                        '${e.author ?? 'Pracownik'} · ${Fmt.time(e.createdAt)}',
                        style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                      ),
                    ],
                  ),
                ),
                _Amount('${e.out ? '−' : '+'}${Fmt.price(e.amountGrosze)}'),
                if (widget.editable) DeleteButton(tooltip: 'Usuń', compact: true, onPressed: () => _delete(e), size: 15),
              ],
            ),
          ),
      ],
    );
  }
}
