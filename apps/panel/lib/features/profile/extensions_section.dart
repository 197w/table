import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../app/sections.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../shared/panel_widgets.dart';

/// Ustawienia → Rozszerzenia (10.12.2026, prośba użytkownika: „wszystkie zakładki, które są w górnym panelu, mają
/// dostać możliwość pobrania w Ustawienia, czyli np. restauracja wykupiła plan, ale nie potrzebuje dostaw, więc może
/// je sobie odinstalować; te zakładki mają działać w stylu rozszerzeń. Management nie da się odinstalować”).
///
/// Każda grupa górnego paska to karta: ikona, nazwa, opis, zakładki i „Zainstaluj” albo „Odinstaluj”.
/// Zapis w bazie (`panel_set_extension`, tylko kierownik i właściciel): odinstalowane zakładki znikają u wszystkich
/// w panelu, a baza wyłącza to, czego goście bez nich nie obsłużą (dostawa, odbiór, rezerwacje w aplikacji).
class ExtensionsSection extends ConsumerStatefulWidget {
  const ExtensionsSection({super.key, required this.restaurant});

  final PanelRestaurant restaurant;

  @override
  ConsumerState<ExtensionsSection> createState() => _ExtensionsSectionState();
}

class _ExtensionsSectionState extends ConsumerState<ExtensionsSection> {
  /// Rozszerzenie w trakcie zmiany (kółko na przycisku).
  PanelSection? _busy;

  Future<void> _set(PanelSection section, {required bool install}) async {
    if (_busy != null) return;
    if (!install) {
      final ok = await confirm(
        context,
        title: 'Odinstalować ${section.label}?',
        message: '${section.uninstallEffects}\n\nRozszerzenie zainstalujesz z powrotem w każdej chwili.',
        action: 'Odinstaluj',
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    setState(() => _busy = section);
    try {
      await ref.read(repositoryProvider).setExtension(widget.restaurant.id, section.name, installed: install);
      ref.invalidate(restaurantsProvider);
      if (mounted) {
        showMessage(
          context,
          install
              ? '${section.label}: zakładki są z powrotem w górnym pasku.'
              : '${section.label}: zakładki zniknęły z górnego paska.',
          title: install ? 'Zainstalowano' : 'Odinstalowano',
          tone: ToastTone.success,
          icon: AppIcons.puzzlePiece,
        );
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.restaurant;
    final installed = [
      for (final s in PanelSection.values)
        if (!s.removable || r.hasExtension(s.name)) s,
    ];
    final available = [
      for (final s in PanelSection.values)
        if (s.removable && !r.hasExtension(s.name)) s,
    ];
    Widget grid(List<PanelSection> sections) => LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth >= 640 ? 2 : 1;
        final width = (box.maxWidth - 16 * (columns - 1)) / columns;
        return Wrap(
          spacing: 16,
          runSpacing: 16,
          children: [
            for (final s in sections)
              SizedBox(
                width: width,
                child: _ExtensionCard(
                  section: s,
                  installed: !s.removable || r.hasExtension(s.name),
                  busy: _busy == s,
                  enabled: r.canManage && _busy == null,
                  onInstall: () => _set(s, install: true),
                  onUninstall: () => _set(s, install: false),
                ),
              ),
          ],
        );
      },
    );
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading(title: 'Zainstalowane', count: installed.length),
        const SizedBox(height: 10),
        grid(installed),
        const SizedBox(height: 28),
        _Heading(title: 'Do zainstalowania', count: available.length),
        const SizedBox(height: 10),
        if (available.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'Wszystkie rozszerzenia są zainstalowane. Niepotrzebne odinstalujesz powyżej, np. Dostawy w lokalu '
              'bez dowozu.',
              style: text.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
          )
        else
          grid(available),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({required this.title, required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          Text(title, style: text.titleSmall),
          const SizedBox(width: 8),
          Text('$count', style: text.titleSmall?.copyWith(color: AppColors.textMuted)),
        ],
      ),
    );
  }
}

/// Karta rozszerzenia: ikona i nazwa, stan, opis, zakładki i przycisk.
class _ExtensionCard extends StatelessWidget {
  const _ExtensionCard({
    required this.section,
    required this.installed,
    required this.busy,
    required this.enabled,
    required this.onInstall,
    required this.onUninstall,
  });

  final PanelSection section;
  final bool installed;
  final bool busy;
  final bool enabled;
  final VoidCallback onInstall;
  final VoidCallback onUninstall;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final builtIn = !section.removable;
    final spinner = SizedBox.square(
      dimension: 16,
      child: CircularProgressIndicator(strokeWidth: 2, color: installed ? AppColors.error : AppColors.onAccent),
    );
    final Widget action;
    if (builtIn) {
      action = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Glyph(AppIcons.lock, size: 14, color: AppColors.textMuted),
          const SizedBox(width: 6),
          Text('Nie da się odinstalować', style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
        ],
      );
    } else if (installed) {
      action = OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.error,
          side: BorderSide(color: AppColors.error.withValues(alpha: 0.5)),
        ),
        onPressed: enabled ? onUninstall : null,
        icon: busy ? spinner : const Glyph(AppIcons.trash, size: 16),
        label: const Text('Odinstaluj'),
      );
    } else {
      action = FilledButton.icon(
        onPressed: enabled ? onInstall : null,
        icon: busy ? spinner : const Glyph(AppIcons.downloadSimple, size: 16),
        label: const Text('Zainstaluj'),
      );
    }
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Glyph(
                  section.icon.duotone,
                  size: 28,
                  color: installed ? AppColors.accent : AppColors.textMuted,
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(section.label, style: text.titleMedium)),
                if (builtIn)
                  Tag('WBUDOWANE', color: AppColors.textMuted)
                else if (installed)
                  Tag('ZAINSTALOWANE', color: AppColors.accent),
              ],
            ),
            const SizedBox(height: 10),
            Text(section.extensionDescription, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in section.tabs)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Glyph(t.icon, size: 13, color: AppColors.textMuted),
                        const SizedBox(width: 5),
                        Text(t.label, style: text.labelSmall?.copyWith(color: AppColors.textMuted)),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Align(alignment: AlignmentDirectional.centerEnd, child: action),
          ],
        ),
      ),
    );
  }
}
