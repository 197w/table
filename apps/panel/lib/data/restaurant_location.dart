import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'panel_rpc.dart';

/// Położenie lokalu na mapie (0128, 23.12.2026): od niego liczą się odległości dostaw, opłata według km i „W pobliżu”
/// w aplikacji Table. Zmienia je kierownik albo właściciel, tylko w granicach Polski (pilnuje baza).
class RestaurantLocationRepository {
  RestaurantLocationRepository(this._db);

  final SupabaseClient _db;

  Future<LatLng?> location(String restaurantId) => panelCall(() async {
    final json = await _db.rpc<Map<String, dynamic>?>(
      'panel_restaurant_location',
      params: {'p_restaurant_id': restaurantId},
    );
    final lat = (json?['lat'] as num?)?.toDouble();
    final lng = (json?['lng'] as num?)?.toDouble();
    return lat == null || lng == null ? null : LatLng(lat, lng);
  });

  Future<void> setLocation(String restaurantId, LatLng point) => panelCall(
    () => _db.rpc<void>(
      'panel_set_restaurant_location',
      params: {'p_restaurant_id': restaurantId, 'p_lat': point.latitude, 'p_lng': point.longitude},
    ),
  );
}

final restaurantLocationRepositoryProvider = Provider<RestaurantLocationRepository>(
  (ref) => RestaurantLocationRepository(Supabase.instance.client),
);

final restaurantLocationProvider = FutureProvider.autoDispose.family<LatLng?, String>(
  (ref, id) => ref.watch(restaurantLocationRepositoryProvider).location(id),
);
