import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:table_core/table_core.dart';

/// Wywołanie funkcji bazy z błędem zamienionym na polski komunikat, tak samo jak w `PanelRepository`.
Future<T> panelCall<T>(Future<T> Function() action) async {
  try {
    return await action();
  } on AppFailure {
    rethrow;
  } on PostgrestException catch (e) {
    // Komunikaty z funkcji w bazie są już po polsku.
    if (e.code == 'P0001' && e.message.isNotEmpty) throw AppFailure(e.message);
    if (e.code == '42501') throw const AppFailure('Nie masz uprawnień do tej operacji.');
    throw const AppFailure('Nie udało się zapisać ani pobrać danych. Spróbuj ponownie.');
  } catch (_) {
    throw const AppFailure('Brak połączenia z serwerem. Sprawdź internet i spróbuj ponownie.');
  }
}
