import 'package:shared_preferences/shared_preferences.dart';

/// Ostatni e-mail z logowania, zapamiętany na tym komputerze (23.12.2026, prośba użytkownika: „jeśli ktoś go tam
/// wpisał, to przy następnym logowaniu e-mail będzie tam od razu”). Hasła TableDev nie zapisuje.
class LoginEmailStore {
  const LoginEmailStore();

  static const _key = 'tabledev_email';

  Future<String?> load() async {
    try {
      final saved = (await SharedPreferencesAsync().getString(_key))?.trim();
      return saved == null || saved.isEmpty ? null : saved;
    } catch (_) {
      // Bez pamięci komputera logowanie działa dalej, tylko z pustym polem.
      return null;
    }
  }

  Future<void> save(String email) async {
    try {
      await SharedPreferencesAsync().setString(_key, email.trim());
    } catch (_) {}
  }
}
