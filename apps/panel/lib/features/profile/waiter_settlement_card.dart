import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/waiter_settlements.dart';
import '../../shared/panel_widgets.dart';

/// Ustawienia lokalu → Rozliczenia (0126; 21.12.2026, prośba użytkownika: „opcja ma wybierać, czy kelner ma się
/// rozliczać na bieżąco, czy na koniec dnia”). Zapisuje się od razu.
class WaiterSettlementCard extends ConsumerStatefulWidget {
  const WaiterSettlementCard({super.key, required this.restaurantId, required this.editable});

  final String restaurantId;
  final bool editable;

  @override
  ConsumerState<WaiterSettlementCard> createState() => _WaiterSettlementCardState();
}

class _WaiterSettlementCardState extends ConsumerState<WaiterSettlementCard> {
  /// Wybrane przed chwilą, zanim baza potwierdzi zapis.
  WaiterSettlementMode? _saving;

  Future<void> _set(WaiterSettlementMode mode) async {
    if (_saving != null) return;
    setState(() => _saving = mode);
    try {
      await ref.read(waiterSettlementRepositoryProvider).setMode(widget.restaurantId, mode);
      ref
        ..invalidate(waiterSettlementModeProvider(widget.restaurantId))
        ..invalidate(waiterSettlementsProvider);
      await ref.read(waiterSettlementModeProvider(widget.restaurantId).future);
      if (mounted) {
        showMessage(context, 'Kelnerzy rozliczają się ${mode.label.toLowerCase()}.', tone: ToastTone.success);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final async = ref.watch(waiterSettlementModeProvider(widget.restaurantId));
    final mode = _saving ?? async.value;
    final Widget trailing;
    if (mode != null) {
      trailing = AbsorbPointer(
        absorbing: !widget.editable || _saving != null,
        child: SegmentedTabs<WaiterSettlementMode>(
          options: [for (final m in WaiterSettlementMode.values) (m, m.label)],
          selected: mode,
          onChanged: _set,
        ),
      );
    } else if (async.hasError) {
      trailing = Text('Brak dostępu', style: text.bodyMedium?.copyWith(color: AppColors.textMuted));
    } else {
      trailing = const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2));
    }
    return SettingsSection(
      title: 'Kelnerzy',
      children: [
        SettingsRow(
          title: 'Rozliczenie kelnerów',
          description: mode?.description ?? 'Kiedy kelner rozlicza się z kasą.',
          trailing: trailing,
        ),
      ],
    );
  }
}
