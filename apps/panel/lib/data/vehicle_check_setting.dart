import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'panel_rpc.dart';

/// „Kontrola auta dla dostawców” w Ustawieniach lokalu (0131, 30.12.2026, prośba użytkownika). Wyłączona: telefon nie
/// pyta o auto, a dostawcy dostają kursy od razu po wejściu na zmianę.
class VehicleCheckSettingRepository {
  VehicleCheckSettingRepository(this._db);

  final SupabaseClient _db;

  Future<bool> enabled(String restaurantId) => panelCall(() async {
    final json = await _db.rpc<Map<String, dynamic>>('panel_day_settings', params: {'p_restaurant_id': restaurantId});
    return json['vehicle_check'] != false;
  });

  Future<void> setEnabled(String restaurantId, {required bool enabled}) => panelCall(
    () => _db.rpc<void>(
      'panel_set_vehicle_check',
      params: {'p_restaurant_id': restaurantId, 'p_enabled': enabled},
    ),
  );
}

final vehicleCheckSettingRepositoryProvider = Provider<VehicleCheckSettingRepository>(
  (ref) => VehicleCheckSettingRepository(Supabase.instance.client),
);

final vehicleCheckSettingProvider = FutureProvider.autoDispose.family<bool, String>(
  (ref, id) => ref.watch(vehicleCheckSettingRepositoryProvider).enabled(id),
);
