import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/app.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/app/updater.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';

import 'data.dart';
import 'remote_writes.dart';

/// Zdalne sterowanie (16.12.2026, prośba użytkownika: „w tabledev w restauracjach dodaj przycisk »Zdalne sterowanie«
/// po wciśnięciu pokazuje panel który jest w Table dodaj też jakiś przycisk żeby można było wyjść z tego panelu”).
///
/// Na całe okno TableDev otwiera się prawdziwy panel restauracji (`PanelApp`) dla jednego lokalu, nad nim pasek
/// z nazwą lokalu i „Wyjdź z panelu”. Baza wpuszcza konto z zespołu jak właściciela tylko w czasie sesji
/// (`dev_remote_start`, 0118): sesja trwa 30 minut od ostatniego sygnału, TableDev wysyła go co 5 minut, a wyjście ją
/// kończy. Panel działa na koncie TableDev bez pracownika („Zespół Table”, pełny dostęp, bez wylogowania po bezczynności),
/// bez aktualizacji panelu, z wyciszonym dźwiękiem nowych zamówień i zawsze w ciemnym motywie.
/// Od 0120 każda zmiana zapisana tutaj ([RemoteWrites]) odświeża dane panelu otwartego w lokalu (`PanelSync`).
class RemoteControlScreen extends StatefulWidget {
  const RemoteControlScreen({
    super.key,
    required this.repository,
    required this.restaurantId,
    required this.restaurantName,
  });

  final DevRepository repository;
  final String restaurantId;
  final String restaurantName;

  /// Na testy: zamiast panelu (`PanelApp` potrzebuje połączenia z Supabase).
  @visibleForTesting
  static Widget Function(PanelRestaurant restaurant)? panelForTests;

  /// Co ile TableDev przedłuża sesję.
  static const keepAliveEvery = Duration(minutes: 5);

  static Future<void> open(
    BuildContext context, {
    required DevRepository repository,
    required String restaurantId,
    required String restaurantName,
  }) => Navigator.of(context).push(
    PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (_, _, _) =>
          RemoteControlScreen(repository: repository, restaurantId: restaurantId, restaurantName: restaurantName),
      transitionsBuilder: (context, animation, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        child: child,
      ),
    ),
  );

  @override
  State<RemoteControlScreen> createState() => _RemoteControlScreenState();
}

class _RemoteControlScreenState extends State<RemoteControlScreen> {
  RemoteSession? _session;
  PanelRestaurant? _restaurant;
  Object? _error;
  Timer? _keepAlive;
  bool _ended = false;
  late List<Override> _overrides;

  DevRepository get _repo => widget.repository;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    setState(() => _error = null);
    try {
      final session = await _repo.startRemote(widget.restaurantId);
      // Lista funkcji, które coś zmieniają; bez niej sygnał dają tylko zapisy do tabel i plików.
      try {
        RemoteWrites.writeFunctions = await _repo.panelWriteFunctions();
      } catch (_) {}
      if (!mounted) {
        unawaited(_repo.endRemote(session.id).catchError((_) {}));
        return;
      }
      final restaurant = PanelRestaurant.fromJson(session.restaurant);
      setState(() {
        _session = session;
        _restaurant = restaurant;
        // Jeden zestaw nadpisań na całą sesję: nowy przebudowałby panel od zera.
        _overrides = remotePanelOverrides(
          restaurant,
          onExit: _exit,
          reload: () async => PanelRestaurant.fromJson(await _repo.remoteRestaurant(widget.restaurantId)),
          changes: RemoteWrites.stream,
        );
      });
      RemoteWrites.active = true;
      _keepAlive = Timer.periodic(RemoteControlScreen.keepAliveEvery, (_) => _ping());
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _ping() async {
    final session = _session;
    if (session == null || _ended) return;
    try {
      final expires = await _repo.keepRemote(session.id);
      if (mounted) {
        setState(() => _session = RemoteSession(id: session.id, expiresAt: expires, restaurant: session.restaurant));
      }
    } catch (e) {
      // Sesja skończyła się w bazie (np. osobę usunięto z zespołu): panel bez praw nie ma sensu.
      if (!mounted) return;
      _ended = true;
      _keepAlive?.cancel();
      showError(context, e);
      Navigator.of(context).maybePop();
    }
  }

  /// „Wyjdź z panelu”: koniec sesji w bazie i powrót do strony lokalu.
  Future<void> _exit() async {
    if (!mounted) return;
    await _end();
    if (mounted) Navigator.of(context).maybePop();
  }

  Future<void> _end() async {
    _keepAlive?.cancel();
    RemoteWrites.active = false;
    final session = _session;
    if (session == null || _ended) return;
    _ended = true;
    try {
      await _repo.endRemote(session.id).timeout(const Duration(seconds: 5));
    } catch (_) {
      // Bez połączenia sesja i tak wygaśnie po 30 minutach od ostatniego sygnału.
    }
  }

  @override
  void dispose() {
    unawaited(_end());
    // Panel ustawia kolory `AppColors`; TableDev ma zawsze ciemną paletę panelu.
    AppColors.use(PanelPalette.dark);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final restaurant = _restaurant;
    final Widget body;
    if (restaurant != null) {
      body = ProviderScope(
        overrides: _overrides,
        child: RemoteControlScreen.panelForTests?.call(restaurant) ?? const PanelApp(),
      );
    } else if (_error != null) {
      body = ErrorView(error: _error!, onRetry: _start);
    } else {
      body = const LoadingView();
    }
    return Scaffold(
      backgroundColor: PanelDepth.content,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RemoteBar(name: restaurant?.name ?? widget.restaurantName, onExit: _exit),
          Expanded(child: body),
        ],
      ),
    );
  }
}

/// Pasek nad panelem: wyraźnie widać, że to panel cudzego lokalu, i zawsze jest „Wyjdź z panelu”.
class RemoteBar extends StatelessWidget {
  const RemoteBar({super.key, required this.name, required this.onExit});

  final String name;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      height: 48,
      padding: const EdgeInsets.fromLTRB(16, 0, 10, 0),
      decoration: BoxDecoration(
        color: AppColors.accentTint,
        border: Border(bottom: BorderSide(color: AppColors.accent.withValues(alpha: 0.45))),
      ),
      child: Row(
        children: [
          Glyph(AppIcons.monitor.duotone, size: 20, color: AppColors.accent),
          const SizedBox(width: 10),
          Text(
            'Zdalne sterowanie',
            style: text.labelLarge?.copyWith(color: AppColors.accent, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.labelLarge?.copyWith(color: AppColors.text, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              'Działasz w panelu lokalu jako zespół Table. Każda zmiana od razu zapisuje się w lokalu.',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: onExit,
            icon: const Glyph(AppIcons.signOut, size: 16),
            label: const Text('Wyjdź z panelu'),
          ),
        ],
      ),
    );
  }
}

/// Pracownik panelu w zdalnym sterowaniu: konto (bez pracownika lokalu), pełny dostęp, nazwa „Zespół Table”.
/// Zamówienia i notatki zapisują się bez pracownika, jak z konta restauracji.
final remoteActingMember = ActingMember(
  memberId: '',
  name: 'Zespół Table',
  position: 'zdalne sterowanie',
  permissions: {for (final p in StaffPermission.values) p.key},
);

/// Nadpisania panelu w zdalnym sterowaniu: jeden lokal z rolą właściciela, „Zespół Table” zalogowany na stałe,
/// bez aktualizacji panelu, wyciszone dźwięki, ciemny motyw i wyjście z panelu w menu konta.
/// Pierwszy raz lokal jest ten z otwarcia sesji; panel wczytuje go ponownie po zmianie ustawień (rozszerzenia,
/// zamknięcie dnia, widoczność) i wtedy [reload] bierze go na nowo z bazy.
List<Override> remotePanelOverrides(
  PanelRestaurant restaurant, {
  required void Function() onExit,
  Future<PanelRestaurant> Function()? reload,
  Stream<void>? changes,
}) {
  var first = true;
  return [
    restaurantsProvider.overrideWith((ref) async {
      if (first || reload == null) {
        first = false;
        return [restaurant];
      }
      return [await reload()];
    }),
    panelMemberProvider.overrideWith(_RemoteMember.new),
    availableUpdateProvider.overrideWith(_NoUpdates.new),
    alertsMutedProvider.overrideWith(_MutedAlerts.new),
    themeSettingProvider.overrideWith(_DarkTheme.new),
    remoteControlProvider.overrideWithValue(
      RemoteControl(restaurantName: restaurant.name, exit: onExit, changes: changes),
    ),
  ];
}

class _RemoteMember extends PanelMemberNotifier {
  @override
  ActingMember? build() => remoteActingMember;

  // Wylogowanie pracownika (przycisk, zmiana lokalu) wraca do zespołu Table: panel nie prosi o kod pracownika.
  @override
  void signOut() => state = remoteActingMember;
}

/// TableDev nie aktualizuje panelu: to nie jest zainstalowany panel lokalu.
class _NoUpdates extends AvailableUpdateNotifier {
  @override
  PanelRelease? build() => null;
}

/// Dźwięk nowych rezerwacji i zamówień grałby u osoby z zespołu: domyślnie wyciszony (można włączyć w panelu).
class _MutedAlerts extends AlertsMutedNotifier {
  @override
  bool build() => true;
}

/// TableDev ma zawsze ciemny motyw panelu; przełącznik motywu w panelu go nie zmienia.
class _DarkTheme extends ThemeSettingNotifier {
  _DarkTheme() : super(AppThemeSetting.dark);

  @override
  Future<void> set(AppThemeSetting value) async {}
}
