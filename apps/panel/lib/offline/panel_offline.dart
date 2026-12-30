import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:table_core/table_core.dart';

import 'offline_client.dart';
import 'offline_files.dart';

/// Tryb offline panelu na tym urządzeniu. [client] trafia do `Supabase.initialize`, a [load] włącza pliki tymczasowe
/// (na telefonie pracownika nikt go nie woła i klient tylko przepuszcza zapytania).
abstract final class PanelOffline {
  static final client = OfflineClient(url: Env.supabaseUrl, apiKey: Env.supabasePublishableKey);

  static Future<void> load() async {
    try {
      await client.start(await DiskOfflineFiles.open(await getApplicationSupportDirectory()));
    } catch (e) {
      // Bez dostępu do dysku panel działa jak dotąd, tylko z internetem.
      AppLog.add('Tryb offline: nie mogę otworzyć plików tymczasowych ($e)');
    }
  }

  /// Po `Supabase.initialize`.
  static void resume() => client.resume(_token);

  static Future<String?> _token({bool renew = false}) async {
    final auth = Supabase.instance.client.auth;
    final session = auth.currentSession;
    if (session == null) return null;
    if (!renew && !session.isExpired && !OfflineClient.isLocalToken(session.accessToken)) return session.accessToken;
    return (await auth.refreshSession()).session?.accessToken;
  }
}

/// Klient offline dla paska panelu. Null: panel bez trybu offline (zdalne sterowanie z TableDev).
final offlineClientProvider = Provider<OfflineClient?>((ref) => PanelOffline.client.enabled ? PanelOffline.client : null);
