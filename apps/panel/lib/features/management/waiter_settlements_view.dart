import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/models.dart';
import '../../data/waiter_settlements.dart';
import '../../shared/panel_widgets.dart';
import '../../shared/side_panel.dart';
import '../../shared/staff_avatar.dart';

const _tabular = [FontFeature.tabularFigures()];
const _tipColor = Color(0xFF2FB673);

/// Szerokość okna z rachunkami kelnera.
const waiterSheetWidth = 640.0;

/// „1 rachunek”, „3 rachunki”, „12 rachunków”.
String billsText(int n) {
  if (n == 1) return '1 rachunek';
  final mod10 = n % 10;
  final mod100 = n % 100;
  return mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14) ? '$n rachunki' : '$n rachunków';
}

/// Rachunki po filtrach: osoby (klucz '-' to bez pracownika) i wyszukiwanie po imieniu, stoliku i numerze odbioru.
List<WaiterBill> filterWaiterBills(List<WaiterBill> bills, {Set<String> members = const {}, String query = ''}) {
  final q = query.trim().toLowerCase();
  return [
    for (final b in bills)
      if ((members.isEmpty || members.contains(b.memberId ?? '-')) &&
          (q.isEmpty ||
              (b.memberName ?? 'Bez pracownika').toLowerCase().contains(q) ||
              b.title.toLowerCase().contains(q)))
        b,
  ];
}

/// Jedna kwota na pasku sum.
typedef SettlementSum = ({String label, int grosze, String hint, Color? color});

/// Pasek sum na dole Rozliczeń: po lewej liczba, po prawej kwoty z podpisami. Ten sam pasek stoi pod Dostawcami
/// i Kelnerami (22.12.2026, zgłoszenie: „dolny panel, gdzie są sumy, dziwnie przeskakuje”): zawsze ma trzy miejsca tej
/// samej szerokości, liczone od prawej, i tę samą wysokość, także zanim dane przyjdą, a przy zmianie zakładki stare
/// kwoty przechodzą w nowe bez przesuwania.
class SettlementBar extends StatelessWidget {
  const SettlementBar({super.key, required this.view, required this.summary, required this.sums});

  /// Co pokazuje pasek (zakładka i sposób rozliczenia). Zmiana przenika, nowe kwoty w tym samym widoku nie.
  final Object view;
  final String summary;

  /// Najwyżej trzy kwoty, najważniejsza na końcu. Null: dane się ładują, pasek jest pusty.
  final List<SettlementSum>? sums;

  static const _slots = 3;
  static const _slotWidth = 232.0;
  static const _gap = 20.0;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final sums = this.sums;
    final muted = text.labelMedium?.copyWith(color: AppColors.textMuted);
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 14, 32, 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.ringStrong)),
      ),
      child: AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : PanelMotion.tab,
        layoutBuilder: (current, previous) => Stack(alignment: Alignment.center, children: [...previous, ?current]),
        child: LayoutBuilder(
          key: ValueKey((view, sums != null)),
          builder: (context, box) {
            // W wąskim oknie miejsca maleją po równo, a liczba po lewej zostaje.
            final slot = math.min(_slotWidth, (box.maxWidth - 120) / _slots - _gap);
            // Kwoty stoją przy prawej krawędzi: gdy są dwie, puste jest pierwsze miejsce.
            final empty = _slots - (sums?.length ?? 0);
            return Row(
              children: [
                Expanded(
                  child: Text(
                    sums == null ? '' : summary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
                  ),
                ),
                for (var i = 0; i < _slots; i++) ...[
                  const SizedBox(width: _gap),
                  SizedBox(
                    width: slot,
                    child: _Sum(sum: i < empty ? null : sums![i - empty], muted: muted),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Miejsce na kwotę. Puste zajmuje tyle samo.
class _Sum extends StatelessWidget {
  const _Sum({required this.sum, required this.muted});

  final SettlementSum? sum;
  final TextStyle? muted;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // Długi podpis („Suma kursów opłaconych gotówką”) w wąskim oknie maleje, zamiast tracić końcówkę.
    Widget line(String value, TextStyle? style) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: Text(value, maxLines: 1, style: style),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        line(sum?.label ?? ' ', muted),
        line(
          sum == null ? ' ' : Fmt.price(sum!.grosze),
          text.titleLarge?.copyWith(fontWeight: FontWeight.w600, color: sum?.color, fontFeatures: _tabular),
        ),
        line(sum?.hint ?? ' ', text.bodySmall?.copyWith(color: AppColors.textMuted)),
      ],
    );
  }
}

/// Pasek sum pod Kelnerami. [waiters] null: dane się ładują.
SettlementBar waiterTotalsBar({required WaiterSettlementMode mode, required List<WaiterSettlement>? waiters}) {
  int sum(int Function(WaiterSettlement) of) => (waiters ?? const []).fold(0, (s, w) => s + of(w));
  final bills = sum((w) => w.bills.length);
  final due = sum((w) => w.dueGrosze);
  final tips = sum((w) => w.tipGrosze);
  final cash = sum((w) => w.amountBy(PaymentMethod.cash));
  return SettlementBar(
    view: mode,
    summary: billsText(bills),
    sums: waiters == null
        ? null
        : switch (mode) {
            WaiterSettlementMode.live => [
              (label: 'Suma rachunków', grosze: due, hint: billsText(bills), color: null),
              (label: 'Napiwki do wzięcia z kasy', grosze: tips, hint: 'razem dla kelnerów', color: _tipColor),
            ],
            WaiterSettlementMode.dayEnd => [
              (label: 'Napiwki', grosze: tips, hint: 'zostają u kelnerów', color: null),
              (label: 'Gotówka do oddania', grosze: cash, hint: 'z rachunków', color: null),
              (label: 'Suma rachunków', grosze: due, hint: billsText(bills), color: _tipColor),
            ],
          },
  );
}

/// Kelnerzy jako tabela. Ostatnia kolumna to wynik rozliczenia według ustawienia lokalu. Kliknięcie otwiera rachunki.
class WaitersTable extends StatelessWidget {
  const WaitersTable({
    super.key,
    required this.mode,
    required this.waiters,
    required this.empty,
    required this.openKey,
    required this.onOpen,
  });

  final WaiterSettlementMode mode;
  final List<WaiterSettlement> waiters;

  /// W okresie nie zamknięto żadnego rachunku (inaczej filtry nic nie zostawiły).
  final bool empty;
  final String? openKey;
  final ValueChanged<WaiterSettlement> onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final live = mode == WaiterSettlementMode.live;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 40,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                tableHead(context, 'Kelner', 6),
                tableHead(context, 'Rachunki', 2, align: TextAlign.right),
                tableHead(context, 'Gotówka', 3, align: TextAlign.right),
                tableHead(context, 'Karta', 3, align: TextAlign.right),
                tableHead(context, 'Inne', 3, align: TextAlign.right),
                tableHead(context, live ? 'Suma' : 'Napiwki', 3, align: TextAlign.right),
                tableHead(context, live ? 'Napiwki z kasy' : 'Suma', 4, align: TextAlign.right),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: AppColors.ring),
        Expanded(
          child: waiters.isEmpty
              ? Center(
                  child: Text(
                    empty
                        ? 'W tym okresie nie zamknięto żadnego rachunku.'
                        : 'Nic nie znaleziono. Zmień wyszukiwanie albo filtry po lewej.',
                    style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                  ),
                )
              : ListView.separated(
                  itemCount: waiters.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: AppColors.ring),
                  itemBuilder: (_, i) => _row(context, waiters[i], live),
                ),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, WaiterSettlement w, bool live) {
    final text = Theme.of(context).textTheme;
    final muted = text.bodyMedium?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular);
    final body = text.bodyMedium?.copyWith(fontFeatures: _tabular);
    Widget cell(String value, int flex, TextStyle? style) => Expanded(
      flex: flex,
      child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: style),
    );
    Widget money(int grosze, int flex) => cell(grosze == 0 ? '—' : Fmt.price(grosze), flex, grosze == 0 ? muted : body);
    return Material(
      color: w.key == openKey ? AppColors.accentTint : Colors.transparent,
      child: InkWell(
        onTap: () => onOpen(w),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Expanded(
                flex: 6,
                child: Row(
                  children: [
                    StaffAvatar(
                      name: w.name,
                      color: staffColors[w.color % staffColors.length],
                      size: 32,
                      dimmed: w.key == '-',
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(w.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleSmall),
                    ),
                  ],
                ),
              ),
              cell('${w.bills.length}', 2, muted),
              money(w.amountBy(PaymentMethod.cash), 3),
              money(w.amountBy(PaymentMethod.card), 3),
              money(w.amountBy(PaymentMethod.other) + w.amountBy(PaymentMethod.giftCard), 3),
              money(live ? w.dueGrosze : w.tipGrosze, 3),
              cell(
                Fmt.price(live ? w.tipGrosze : w.dueGrosze),
                4,
                text.titleSmall?.copyWith(color: _tipColor, fontFeatures: _tabular),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Okno kelnera przy prawej krawędzi: wynik rozliczenia i każdy zamknięty rachunek z kwotą do zapłaty, otrzymaną
/// i napiwkiem (21.12.2026, prośba użytkownika).
class WaiterSheet extends StatelessWidget {
  const WaiterSheet({
    super.key,
    required this.mode,
    required this.waiter,
    required this.period,
    required this.onClose,
  });

  final WaiterSettlementMode mode;
  final WaiterSettlement waiter;
  final String period;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final w = waiter;
    final live = mode == WaiterSettlementMode.live;
    final cashTips = w.bills.fold(
      0,
      (s, b) => s + b.payments.fold(0, (t, p) => t + (p.method == PaymentMethod.cash ? p.tipGrosze : 0)),
    );
    final otherTips = w.tipGrosze - cashTips;
    final muted = text.bodyMedium?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular);
    final body = text.bodyMedium?.copyWith(fontFeatures: _tabular);

    Widget line(String label, int grosze) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Expanded(child: Text(label, style: text.bodyMedium?.copyWith(color: AppColors.textMuted))),
          Text(Fmt.price(grosze), style: body),
        ],
      ),
    );

    return SizedBox(
      width: waiterSheetWidth,
      child: SideSheetFrame(
        end: true,
        title: w.name,
        subtitle: '$period · ${billsText(w.bills.length)}',
        onClose: onClose,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            decoration: BoxDecoration(
              color: AppColors.surfaceRaised,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.ring),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  live ? 'Napiwki do wzięcia z kasy' : 'Suma zamkniętych rachunków',
                  style: text.labelLarge?.copyWith(color: AppColors.textMuted),
                ),
                const SizedBox(height: 2),
                Text(
                  Fmt.price(live ? w.tipGrosze : w.dueGrosze),
                  style: text.headlineSmall?.copyWith(
                    color: _tipColor,
                    fontWeight: FontWeight.w600,
                    fontFeatures: _tabular,
                  ),
                ),
                if (!live) ...[
                  const SizedBox(height: 6),
                  line('Gotówka do oddania', w.amountBy(PaymentMethod.cash)),
                  line('Karta', w.amountBy(PaymentMethod.card)),
                  if (w.amountBy(PaymentMethod.other) + w.amountBy(PaymentMethod.giftCard) case final other when other > 0)
                    line('Inne', other),
                  if (otherTips > 0) line('Napiwki poza gotówką, do wypłaty z kasy', otherTips),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: StatTile(
                  label: 'Do zapłaty',
                  value: Fmt.price(w.dueGrosze),
                  icon: AppIcons.receipt,
                  color: TileColors.blue,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: StatTile(
                  label: 'Otrzymano',
                  value: Fmt.price(w.receivedGrosze),
                  hint: w.unknownReceived == 0 ? null : 'bez ${w.unknownReceived} starszych',
                  icon: AppIcons.money,
                  color: TileColors.violet,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: StatTile(
                  label: 'Napiwki',
                  value: Fmt.price(w.tipGrosze),
                  icon: AppIcons.handCoins,
                  color: TileColors.green,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              tableHead(context, 'Zamknięty', 0, width: 92),
              tableHead(context, 'Rachunek', 4),
              tableHead(context, 'Do zapłaty', 3, align: TextAlign.right),
              tableHead(context, 'Otrzymano', 3, align: TextAlign.right),
              tableHead(context, 'Napiwek', 3, align: TextAlign.right),
            ],
          ),
          const SizedBox(height: 8),
          for (final b in w.bills) ...[
            Divider(height: 1, color: AppColors.ring),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 92,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(Fmt.time(b.closedAt), style: body),
                        Text(
                          Fmt.dayShort(b.closedAt),
                          style: text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    flex: 4,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(b.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: body),
                        Text(
                          b.methodText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                  Expanded(flex: 3, child: Text(Fmt.price(b.dueGrosze), textAlign: TextAlign.right, style: body)),
                  Expanded(
                    flex: 3,
                    child: b.receivedGrosze == null
                        ? Tooltip(
                            message: 'Starszy rachunek: panel nie zapisywał jeszcze otrzymanej kwoty.',
                            child: Text('—', textAlign: TextAlign.right, style: muted),
                          )
                        : Text(Fmt.price(b.receivedGrosze!), textAlign: TextAlign.right, style: body),
                  ),
                  Expanded(
                    flex: 3,
                    child: Text(
                      b.tipGrosze == 0 ? '—' : Fmt.price(b.tipGrosze),
                      textAlign: TextAlign.right,
                      style: b.tipGrosze == 0 ? muted : body?.copyWith(color: _tipColor, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
