import 'dart:async';
import 'dart:io' show Platform;

import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/platform.dart' show openPanelWindow;
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'remote_writes.dart';
import 'updates.dart';

/// TableDev: narzędzie zespołu Table (Windows i macOS), w wyglądzie panelu restauracji. Lokale (wyszukiwarka,
/// weryfikacja lokali i zamówienia Pro ze strony Table, 0112), zgłoszenia błędów i problemów ze wszystkich aplikacji
/// (panel, Table for employees, Table), ich stan i notatki, webhooki i tokeny API dla botów (np. OpenBot).
/// Otwiera je tylko konto dopisane do `private.table_devs` (0111).
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('pl_PL');
  Intl.defaultLocale = 'pl_PL';

  // Okno otwiera się od razu na cały ekran, tak samo jak panel restauracji (23.12.2026, prośba użytkownika: „zrób takie
  // samo otwieranie TableDev, co poprzednio robiliśmy z Table”; wcześniej małe okno w lewym górnym rogu).
  if (Platform.isWindows || Platform.isMacOS) {
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(size: Size(1440, 900), minimumSize: Size(1100, 720), center: true, title: 'TableDev'),
      () => openPanelWindow(fullscreen: false),
    );
  }

  if (!Env.isConfigured) {
    runApp(const _MissingConfigApp());
    return;
  }
  // Sesja logowania tylko w pamięci (20.12.2026, prośba użytkownika: zamknięcie TableDev wylogowuje z konta, a czas
  // pracy liczy się od zalogowania do wylogowania, 0123). Sesja zapisana w komputerze przez starsze wersje znika.
  try {
    final saved = SharedPreferencesLocalStorage(
      persistSessionKey: 'sb-${Uri.parse(Env.supabaseUrl).host.split('.').first}-auth-token',
    );
    await saved.initialize();
    await saved.removePersistedSession();
  } catch (_) {}
  // Klient z sygnałem po zapisach zdalnego panelu: panel w lokalu odświeża wtedy dane (0120).
  await Supabase.initialize(
    url: Env.supabaseUrl,
    publishableKey: Env.supabasePublishableKey,
    httpClient: RemoteWrites.client,
    authOptions: const FlutterAuthClientOptions(persistSession: false),
  );
  String? version;
  try {
    version = (await PackageInfo.fromPlatform()).version;
  } catch (_) {}
  AppReporter.install(app: 'dev', version: version);
  final repository = DevRepository.fromSupabase();
  Future<void> start() async {
    // Zamknięcie okna najpierw kończy sesję pracy i wylogowuje, potem zamyka TableDev.
    if (Platform.isWindows || Platform.isMacOS) {
      await windowManager.setPreventClose(true);
      windowManager.addListener(_SignOutOnClose(repository));
    }
    runApp(TableDevApp(repository: repository));
  }

  // Zainstalowany TableDev (Windows) przy starcie sprawdza nową wersję i od razu ją instaluje: nikt nie jest jeszcze
  // zalogowany, więc nie przerywa pracy ani sesji czasu pracy.
  final pending = await tableDevUpdater.check(timeout: const Duration(seconds: 4));
  if (pending != null) {
    runApp(UpdatingApp(release: pending, onSkip: () => unawaited(start())));
    return;
  }
  await start();
}

class _SignOutOnClose with WindowListener {
  _SignOutOnClose(this.repository);

  final DevRepository repository;
  bool _closing = false;

  @override
  Future<void> onWindowClose() async {
    if (_closing) return;
    _closing = true;
    try {
      await repository.closeApp().timeout(const Duration(seconds: 7));
    } catch (_) {}
    await windowManager.destroy();
  }
}

class _MissingConfigApp extends StatelessWidget {
  const _MissingConfigApp();

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: devTheme(),
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Brakuje konfiguracji Supabase', style: Theme.of(context).textTheme.headlineMedium),
                const SizedBox(height: 12),
                const Text('Uruchom TableDev z pliku env.json w katalogu głównym repozytorium:'),
                const SizedBox(height: 12),
                SelectableText(
                  'flutter run -d windows --dart-define-from-file=../../env.json',
                  style: TextStyle(color: AppColors.accent),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
