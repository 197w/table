import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:table_core/table_core.dart';

import 'app.dart';
import 'remote_writes.dart';

/// TableDev: narzędzie zespołu Table (Windows i macOS), w wyglądzie panelu restauracji. Lokale (wyszukiwarka,
/// weryfikacja lokali i zamówienia Pro ze strony Table, 0112), zgłoszenia błędów i problemów ze wszystkich aplikacji
/// (panel, Table for employees, Table), ich stan i notatki, webhooki i tokeny API dla botów (np. OpenBot).
/// Otwiera je tylko konto dopisane do `private.table_devs` (0111).
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('pl_PL');
  Intl.defaultLocale = 'pl_PL';

  if (!Env.isConfigured) {
    runApp(const _MissingConfigApp());
    return;
  }
  // Klient z sygnałem po zapisach zdalnego panelu: panel w lokalu odświeża wtedy dane (0120).
  await Supabase.initialize(
    url: Env.supabaseUrl,
    publishableKey: Env.supabasePublishableKey,
    httpClient: RemoteWrites.client,
  );
  String? version;
  try {
    version = (await PackageInfo.fromPlatform()).version;
  } catch (_) {}
  AppReporter.install(app: 'dev', version: version);
  runApp(TableDevApp(repository: DevRepository.fromSupabase()));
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
