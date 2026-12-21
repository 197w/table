import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'models.dart';
import 'panel_rpc.dart';

/// Stanowisko na trwającą zmianę (0126): zapisuje się raz, przy jej rozpoczęciu.
class ShiftPositionRepository {
  ShiftPositionRepository(this._db);

  final SupabaseClient _db;

  /// Zwraca pracownika z wybranym stanowiskiem.
  Future<ActingMember> choose({required String restaurantId, required String memberId, required String positionId}) =>
      panelCall(() async {
        final json = await _db.rpc<Map<String, dynamic>>(
          'panel_set_shift_position',
          params: {'p_restaurant_id': restaurantId, 'p_member_id': memberId, 'p_position_id': positionId},
        );
        return ActingMember.fromJson(json);
      });
}

final shiftPositionRepositoryProvider = Provider<ShiftPositionRepository>(
  (ref) => ShiftPositionRepository(Supabase.instance.client),
);
