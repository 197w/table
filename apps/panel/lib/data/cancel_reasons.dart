import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:table_core/table_core.dart';

import 'panel_rpc.dart';

/// Dlaczego zamówienie na wynos zostało anulowane (Historia zamówień; 30.12.2026, prośba użytkownika: „w aplikacji na
/// komputerach niech pokazuje się powód, dlaczego zamówienie zostało niedostarczone”).
class CancelReason {
  const CancelReason({required this.undelivered, required this.text});

  /// Kierowca nie dostarczył („Powód anulacji zamówienia” w Table for employees). Fałsz: anulował lokal.
  final bool undelivered;
  final String text;

  /// „Nie dostarczono: Klient odmówił przyjęcia” albo „Anulowany: brak składników”.
  String get label => '${undelivered ? 'Nie dostarczono' : 'Anulowany'}: $text';

  /// Null: anulowane bez powodu.
  static CancelReason? fromOrder(Map<String, dynamic> row) {
    final undelivered = [
      for (final p in row['delivery_problems'] as List? ?? const [])
        if (p is Map && p['resolved_how'] == 'undelivered') p,
    ]..sort((a, b) => '${b['created_at']}'.compareTo('${a['created_at']}'));
    if (undelivered.isNotEmpty) {
      return CancelReason(undelivered: true, text: DeliveryProblem.fromJson(undelivered.first)!.cancelText);
    }
    final written = (row['reject_reason'] as String?)?.trim() ?? '';
    return written.isEmpty ? null : CancelReason(undelivered: false, text: written);
  }
}

/// Powody anulowanych zamówień po ich numerach w bazie (po przecinku).
final cancelReasonsProvider = FutureProvider.autoDispose.family<Map<String, CancelReason>, String>(
  (ref, ids) => panelCall(() async {
    final rows = await Supabase.instance.client
        .from('orders')
        .select('id, reject_reason, delivery_problems(reason, note, created_at, resolved_how)')
        .inFilter('id', ids.split(','));
    return {
      for (final r in rows)
        r['id'] as String: ?CancelReason.fromOrder(r),
    };
  }),
);
