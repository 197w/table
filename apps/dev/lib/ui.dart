import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/shared/side_panel.dart';

import 'data.dart';

// Wspólne elementy TableDev w wyglądzie panelu restauracji (11.12.2026, prośba użytkownika: „zmień UI na to, co jest
// w Table”): tabele w kartach, odznaki stanu, okno przy prawej krawędzi.

/// Szerokość okna lokalu i zgłoszenia przy prawej krawędzi.
const devSheetWidth = 560.0;

/// Tekst do wyszukiwania bez wielkości liter i polskich znaków („Łódź” → „lodz”).
String foldText(String s) {
  const from = 'ąćęłńóśźżĄĆĘŁŃÓŚŹŻ';
  const to = 'acelnoszzACELNOSZZ';
  final b = StringBuffer();
  for (final ch in s.split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString().toLowerCase();
}

/// Kolor stanu lokalu: widoczny zielony, do weryfikacji żółty, odrzucony czerwony, ukryty szary.
Color restaurantStateColor(DevRestaurant r) => r.listed
    ? const Color(0xFF2FB673)
    : r.verified
    ? AppColors.textMuted
    : r.rejected
    ? AppColors.error
    : AppColors.warning;

Color requestStatusColor(SiteRequestStatus s) => switch (s) {
  SiteRequestStatus.pending => AppColors.warning,
  SiteRequestStatus.verified || SiteRequestStatus.active => const Color(0xFF2FB673),
  SiteRequestStatus.rejected => AppColors.error,
  SiteRequestStatus.cancelled => AppColors.textMuted,
};

/// Odznaka z kropką w kolorze stanu, np. „Do weryfikacji”.
class StateBadge extends StatelessWidget {
  const StateBadge(this.label, {super.key, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(6)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

/// Odznaki lokalu: stan, plan, dane testowe, czekające zamówienie Pro.
List<Widget> restaurantBadges(DevRestaurant r) => [
  StateBadge(r.stateLabel, color: restaurantStateColor(r)),
  RowBadge(r.isPro ? 'PRO' : 'FREE', accent: r.isPro),
  if (r.proPending) const RowBadge('Zamówił Pro', accent: true),
  if (r.isExample) const RowBadge('Dane testowe'),
];

/// Karta z tabelą: nagłówek kolumn i wiersze oddzielone linią, jak tabele panelu.
class DevTable extends StatelessWidget {
  const DevTable({super.key, required this.head, required this.rows, this.empty});

  final List<Widget> head;
  final List<Widget> rows;

  /// Napis, gdy nie ma wierszy.
  final String? empty;

  @override
  Widget build(BuildContext context) {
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
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
            child: Row(children: head),
          ),
          Divider(height: 1, color: AppColors.ring),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.all(28),
              child: Text(
                empty ?? 'Nic tu nie ma.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
              ),
            )
          else
            for (final (i, r) in rows.indexed) ...[if (i > 0) Divider(height: 1, color: AppColors.ring), r],
        ],
      ),
    );
  }
}

/// Wiersz tabeli: kliknięcie otwiera szczegóły, wybrany podświetlony.
class DevRow extends StatelessWidget {
  const DevRow({super.key, required this.children, required this.onTap, this.selected = false});

  final List<Widget> children;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.accentTint : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            child: Row(children: children),
          ),
        ),
      ),
    );
  }
}

/// Komórka tabeli: główny napis i drobny pod nim.
Widget devCell(BuildContext context, String title, {String? sub, int flex = 1, double? width, TextStyle? style}) {
  final text = Theme.of(context).textTheme;
  final child = Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: style ?? text.bodyMedium),
      if (sub != null && sub.isNotEmpty)
        Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
    ],
  );
  return width == null
      ? Expanded(flex: flex, child: child)
      : SizedBox(width: width, child: child);
}

/// Okno przy prawej krawędzi z własną przewijaną treścią (szczegóły zgłoszenia błędu).
class DevEndSheet extends StatelessWidget {
  const DevEndSheet({super.key, required this.child, this.width = 640});

  final Widget child;
  final double width;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: AppColors.ring)),
        boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 24, offset: Offset(-6, 0))],
      ),
      // Tło jako Material: rozwijane „Wszystkie szczegóły” (ListTile) rysuje na nim podświetlenie.
      child: Material(color: AppColors.surface, child: child),
    );
  }
}

/// Treść z oknem przy prawej krawędzi, które wysuwa się nad nią (jak `SidePanelLayout.endSheet`, bez panelu
/// po lewej).
class EndSheetStack extends StatelessWidget {
  const EndSheetStack({super.key, required this.content, this.sheet});

  final Widget content;
  final Widget? sheet;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(child: content),
        Positioned(
          top: 0,
          bottom: 0,
          right: 0,
          child: AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220),
            transitionBuilder: (child, animation) => SlideTransition(
              position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(
                CurvedAnimation(parent: animation, curve: AppMotion.easeOut),
              ),
              child: child,
            ),
            child: sheet ?? const SizedBox.shrink(key: ValueKey('bez okna')),
          ),
        ),
      ],
    );
  }
}

/// Wiersz faktu w oknie: napis po lewej, wartość do zaznaczenia po prawej.
class FactRow extends StatelessWidget {
  const FactRow(this.label, this.value, {super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 150, child: Text(label, style: text.bodySmall?.copyWith(color: AppColors.textMuted))),
          Expanded(child: SelectableText(value, style: text.bodyMedium)),
        ],
      ),
    );
  }
}

/// Grupa faktów w karcie z tytułem nad nią.
class FactGroup extends StatelessWidget {
  const FactGroup({super.key, required this.title, required this.children, this.trailing});

  final String title;
  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: text.titleSmall)),
              ?trailing,
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            decoration: BoxDecoration(
              color: AppColors.surfaceRaised,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.ring),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
        ],
      ),
    );
  }
}
