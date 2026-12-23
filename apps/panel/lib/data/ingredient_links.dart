import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'models.dart';
import 'panel_rpc.dart';

/// Pozycja w menu, która zużywa składnik: ile na jedną porcję (0127).
typedef IngredientLink = ({String menuItemId, double amount, InventoryUnit unit});

/// Receptury od strony składnika: z jakimi pozycjami w menu jest połączony. Te same dane co „Składniki” w oknie dania.
class IngredientLinksRepository {
  IngredientLinksRepository(this._db);

  final SupabaseClient _db;

  /// Zastępuje wszystkie połączenia składnika. Pozostałe składniki dań zostają bez zmian.
  Future<void> save(String itemId, List<IngredientLink> links) => panelCall(
    () => _db.rpc<void>(
      'panel_set_ingredient_menu_items',
      params: {
        'p_item_id': itemId,
        'p_lines': [
          for (final l in links) {'menu_item_id': l.menuItemId, 'amount': l.amount, 'unit': l.unit.key},
        ],
      },
    ),
  );
}

final ingredientLinksRepositoryProvider = Provider<IngredientLinksRepository>(
  (ref) => IngredientLinksRepository(Supabase.instance.client),
);
