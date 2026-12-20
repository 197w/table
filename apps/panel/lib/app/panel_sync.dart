import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderBase, ProviderOrFamily;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:table_core/table_core.dart';

import '../data/providers.dart';
import '../features/printing/label_printing.dart';
import 'updater.dart';

/// Kanał Realtime lokalu do zdalnego sterowania (0120): `panel-sync:<id lokalu>`, prywatny (RLS: obsługa lokalu
/// i TableDev w otwartej sesji zdalnego sterowania).
String panelSyncTopic(String restaurantId) => 'panel-sync:$restaurantId';

/// Sygnał na kanale: zespół Table zmienił coś w panelu lokalu.
const panelSyncEvent = 'changed';

/// Połączenie z kanałem lokalu. Domyślnie Supabase Realtime; testy podają własne.
abstract class PanelSyncChannel {
  /// Zaczyna słuchać kanału lokalu. [onChanged] dostaje sygnały od innych (własnych nie). [onRejoined] przychodzi,
  /// gdy kanał połączył się ponownie po przerwie (sygnały z tego czasu przepadły).
  void open(String restaurantId, void Function() onChanged, {void Function()? onRejoined});

  /// Wysyła sygnał „zmieniono” do innych paneli tego lokalu.
  Future<void> announce();

  void close();
}

/// Wysyła na kanale [channel] sygnał „zmieniono”.
///
/// Wiadomość musi być nową, zmienialną mapą: `sendBroadcastMessage` dopisuje do niej `type` i `event`. Do 20.12.2026
/// szła tu stała mapa (`const {…}`), zapis do niej rzucał wyjątek, który ginął w `catchError`, i panel w lokalu nigdy
/// nie dostawał sygnału (zgłoszenie użytkownika: „Zdalne sterowanie ma działać na bieżąco, a nie w momencie wyłączenia
/// i włączenia Table”). Błąd wysyłki leci dalej, żeby było go widać.
Future<void> sendPanelSyncSignal(RealtimeChannel channel) async {
  final response = await channel.sendBroadcastMessage(event: panelSyncEvent, payload: <String, dynamic>{'by': 'tabledev'});
  if (response != ChannelResponse.ok) throw StateError('Kanał panelu nie przyjął sygnału: ${response.name}.');
}

class SupabasePanelSyncChannel implements PanelSyncChannel {
  RealtimeChannel? _channel;

  SupabaseClient get _db => Supabase.instance.client;

  @override
  void open(String restaurantId, void Function() onChanged, {void Function()? onRejoined}) {
    close();
    var joined = false;
    late final RealtimeChannel channel;
    channel = _db
        .channel(panelSyncTopic(restaurantId), opts: const RealtimeChannelConfig(private: true))
        .onBroadcast(event: panelSyncEvent, callback: (_) => onChanged())
        .subscribe((status, _) {
          // Klient Realtime sam łączy się ponownie po zerwaniu połączenia i znów zgłasza `subscribed`.
          if (status != RealtimeSubscribeStatus.subscribed || !identical(channel, _channel)) return;
          if (joined) onRejoined?.call();
          joined = true;
        });
    _channel = channel;
  }

  @override
  Future<void> announce() async {
    final channel = _channel;
    if (channel == null) return;
    await sendPanelSyncSignal(channel);
  }

  @override
  void close() {
    final channel = _channel;
    _channel = null;
    if (channel != null) unawaited(_db.removeChannel(channel));
  }
}

final panelSyncChannelProvider = Provider<PanelSyncChannel>((ref) => SupabasePanelSyncChannel());

/// Dane, których odświeżenie nie ma sensu albo kosztuje bez potrzeby (wersja panelu, drukarki tego komputera,
/// obrazy). Reszta `FutureProvider` panelu to dane z bazy.
final Set<ProviderOrFamily> _keepOnRefresh = {
  panelVersionProvider,
  systemPrintersProvider,
  labelLogoProvider,
  floorPlanBytesProvider,
};

/// Działające `FutureProvider` panelu w każdym kontenerze (dane z bazy, które panel ma teraz otwarte). Riverpod 3
/// nie podaje listy działających providerów, więc liczy je obserwator dodany w `ProviderScope` panelu.
final class PanelDataObserver extends ProviderObserver {
  const PanelDataObserver();

  static final _alive = <ProviderContainer, Set<ProviderBase<Object?>>>{};

  static Iterable<ProviderBase<Object?>> alive(ProviderContainer container) => _alive[container] ?? const {};

  @override
  void didAddProvider(ProviderObserverContext context, Object? value) {
    if (context.provider is FutureProvider) (_alive[context.container] ??= {}).add(context.provider);
  }

  @override
  void didDisposeProvider(ProviderObserverContext context) => _alive[context.container]?.remove(context.provider);

  @override
  void didDisposeProviderContainer(ProviderContainer container) => _alive.remove(container);
}

/// Obserwator do `ProviderScope(observers: …)` panelu (komputer i tablet).
const panelDataObserver = PanelDataObserver();

/// Pobiera od nowa wszystkie dane z bazy, które panel ma teraz otwarte (każdy działający `FutureProvider` poza
/// [_keepOnRefresh]). Ekrany zostają, dane podmieniają się bez kółka ładowania (Riverpod trzyma poprzednie).
void refreshPanelData(ProviderContainer container) {
  for (final provider in PanelDataObserver.alive(container).toList()) {
    if (_keepOnRefresh.contains(provider) || _keepOnRefresh.contains(provider.from)) continue;
    container.invalidate(provider);
  }
}

/// Zdalne sterowanie z TableDev (0120, 17.12.2026, prośba użytkownika: „Zdalne sterowanie w TableDev nie działa, nie
/// zmienia nic a ma zmieniać”). Zmiany z TableDev trafiały do bazy, ale otwarty w lokalu panel ich nie pobierał
/// (menu i większość danych panel czyta raz). Panel słucha kanału lokalu: gdy zespół Table coś zmieni zdalnie,
/// pobiera od nowa dane, które ma otwarte, i pokazuje powiadomienie. Zdalny panel w TableDev nadaje na tym kanale
/// po każdej swojej zmianie (`RemoteControl.changes`); sam nic nie odświeża, bo jego zmiany już widzi.
class PanelSync extends ConsumerStatefulWidget {
  const PanelSync({super.key, required this.child});

  final Widget child;

  /// Kilka zmian w krótkim czasie (np. zapis i odczyt kilku rzeczy naraz) to jedno odświeżenie.
  static const settle = Duration(milliseconds: 600);

  /// Powiadomienie o zdalnej zmianie najwyżej raz na tyle czasu.
  static const noticeEvery = Duration(minutes: 1);

  @override
  ConsumerState<PanelSync> createState() => _PanelSyncState();
}

class _PanelSyncState extends ConsumerState<PanelSync> {
  late final PanelSyncChannel _channel;
  String? _restaurantId;
  StreamSubscription<void>? _remoteChanges;
  Timer? _refresh;
  Timer? _announce;
  DateTime? _noticeAt;

  @override
  void initState() {
    super.initState();
    _channel = ref.read(panelSyncChannelProvider);
    ref.listenManual<String?>(
      _syncRestaurantProvider,
      (_, id) => _open(id),
      fireImmediately: true,
    );
    ref.listenManual<RemoteControl?>(
      remoteControlProvider,
      (_, remote) {
        unawaited(_remoteChanges?.cancel());
        _remoteChanges = remote?.changes?.listen((_) => _scheduleAnnounce());
      },
      fireImmediately: true,
    );
  }

  void _open(String? restaurantId) {
    if (restaurantId == _restaurantId) return;
    _restaurantId = restaurantId;
    _channel.close();
    if (restaurantId != null) _channel.open(restaurantId, _onChanged, onRejoined: _onRejoined);
  }

  bool get _remote => ref.read(remoteControlProvider) != null;

  /// Kanał wrócił po przerwie w połączeniu: zmiany z TableDev z tego czasu nie przyszły, więc dane pobierają się od
  /// nowa po cichu (bez powiadomienia, bo nie wiadomo, czy coś się zmieniło).
  void _onRejoined() {
    if (!mounted || _remote) return;
    _refresh?.cancel();
    _refresh = Timer(PanelSync.settle, () {
      if (mounted) refreshPanelData(ProviderScope.containerOf(context, listen: false));
    });
  }

  void _onChanged() {
    if (!mounted || _remote) return;
    _refresh?.cancel();
    _refresh = Timer(PanelSync.settle, () {
      if (!mounted) return;
      refreshPanelData(ProviderScope.containerOf(context, listen: false));
      final now = DateTime.now();
      if (_noticeAt == null || now.difference(_noticeAt!) >= PanelSync.noticeEvery) {
        _noticeAt = now;
        Toasts.instance.show(
          'Zespół Table zmienił dane w panelu zdalnie. Panel pokazuje już aktualne.',
          title: 'Zdalne sterowanie',
          icon: AppIcons.arrowsClockwise,
        );
      }
    });
  }

  void _scheduleAnnounce() {
    _announce?.cancel();
    _announce = Timer(PanelSync.settle, () {
      unawaited(
        _channel.announce().catchError((Object e, StackTrace s) {
          // Panel w lokalu i tak dostanie dane przy następnej zmianie albo po ponownym połączeniu; błąd trafia do
          // dziennika i zgłoszeń, żeby nie ginął po cichu jak do 20.12.2026.
          AppLog.add('Zdalne sterowanie: sygnał do panelu w lokalu nie wyszedł ($e)');
        }),
      );
    });
  }

  @override
  void dispose() {
    _refresh?.cancel();
    _announce?.cancel();
    unawaited(_remoteChanges?.cancel());
    _channel.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Lokal, którego kanału słuchamy: wybrany lokal zalogowanego konta, inaczej żaden.
final _syncRestaurantProvider = Provider<String?>((ref) {
  if (ref.watch(userIdProvider) == null) return null;
  return ref.watch(currentRestaurantProvider.select((r) => r?.id));
});
