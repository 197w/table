import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/providers.dart';
import '../../data/vehicle_check_setting.dart';
import '../../shared/panel_widgets.dart';

/// Ustawienia lokalu → Dostawy → Dostawcy: kontrola auta włączona albo wyłączona (0131). Zapisuje się od razu.
class VehicleCheckCard extends ConsumerStatefulWidget {
  const VehicleCheckCard({super.key, required this.restaurantId, required this.editable});

  final String restaurantId;
  final bool editable;

  @override
  ConsumerState<VehicleCheckCard> createState() => _VehicleCheckCardState();
}

class _VehicleCheckCardState extends ConsumerState<VehicleCheckCard> {
  /// Wybrane przed chwilą, zanim baza potwierdzi zapis.
  bool? _saving;

  Future<void> _set(bool enabled) async {
    if (_saving != null) return;
    setState(() => _saving = enabled);
    try {
      await ref.read(vehicleCheckSettingRepositoryProvider).setEnabled(widget.restaurantId, enabled: enabled);
      ref
        ..invalidate(vehicleCheckSettingProvider(widget.restaurantId))
        // Bez kontroli dostawcy bez auta też mogą brać kursy.
        ..invalidate(couriersProvider(widget.restaurantId));
      await ref.read(vehicleCheckSettingProvider(widget.restaurantId).future);
      if (mounted) {
        showMessage(context, enabled ? 'Kontrola auta włączona.' : 'Kontrola auta wyłączona.', tone: ToastTone.success);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(vehicleCheckSettingProvider(widget.restaurantId));
    final enabled = _saving ?? async.value;
    return SettingsSection(
      title: 'Dostawcy',
      children: [
        SettingsRow(
          title: 'Kontrola auta',
          trailing: enabled == null && async.hasError
              ? Text(
                  'Brak dostępu',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
                )
              : Switch(
                  value: enabled ?? true,
                  onChanged: widget.editable && enabled != null && _saving == null ? _set : null,
                ),
        ),
      ],
    );
  }
}
