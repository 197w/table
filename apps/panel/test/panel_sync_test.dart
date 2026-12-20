import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_sync.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';

/// Kanał bez sieci: zapamiętuje otwarty lokal i wysłane sygnały, a [changed] udaje sygnał z TableDev.
class _FakeChannel implements PanelSyncChannel {
  String? restaurantId;
  void Function()? _onChanged;
  void Function()? _onRejoined;
  int announced = 0;
  final opened = <String>[];

  void changed() => _onChanged?.call();

  /// Kanał połączył się ponownie po przerwie w sieci.
  void rejoined() => _onRejoined?.call();

  @override
  void open(String restaurantId, void Function() onChanged, {void Function()? onRejoined}) {
    this.restaurantId = restaurantId;
    opened.add(restaurantId);
    _onChanged = onChanged;
    _onRejoined = onRejoined;
  }

  @override
  Future<void> announce() async => announced++;

  @override
  void close() {
    restaurantId = null;
    _onChanged = null;
    _onRejoined = null;
  }
}

var _menuLoads = 0;
final _menuLike = FutureProvider.autoDispose<int>((ref) async => ++_menuLoads);

class _Menu extends ConsumerWidget {
  const _Menu();

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      Text('Menu ${ref.watch(_menuLike).value ?? '-'}', textDirection: TextDirection.ltr);
}

Widget _app(_FakeChannel channel, {RemoteControl? remote, String? user = 'u1'}) => ProviderScope(
  observers: const [panelDataObserver],
  overrides: [
    panelSyncChannelProvider.overrideWithValue(channel),
    userIdProvider.overrideWithValue(user),
    currentRestaurantProvider.overrideWithValue(
      const PanelRestaurant(id: 'r1', name: 'REVE', city: 'Białystok', isPro: true, role: StaffRole.owner),
    ),
    if (remote != null) remoteControlProvider.overrideWithValue(remote),
  ],
  child: const MaterialApp(home: ToastHost(child: PanelSync(child: Scaffold(body: _Menu())))),
);

void main() {
  setUp(() => _menuLoads = 0);

  testWidgets('zmiana z TableDev: panel w lokalu pobiera otwarte dane od nowa i mówi o tym', (tester) async {
    final channel = _FakeChannel();
    await tester.pumpWidget(_app(channel));
    await tester.pumpAndSettle();
    expect(channel.opened, ['r1']);
    expect(find.text('Menu 1'), findsOneWidget);

    // Kilka sygnałów naraz to jedno odświeżenie.
    channel
      ..changed()
      ..changed()
      ..changed();
    await tester.pump(PanelSync.settle);
    await tester.pump();
    expect(find.text('Menu 2'), findsOneWidget);
    expect(find.textContaining('Zespół Table zmienił dane w panelu zdalnie'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    expect(channel.restaurantId, isNull);
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('po przerwie w połączeniu panel pobiera dane od nowa po cichu', (tester) async {
    final channel = _FakeChannel();
    await tester.pumpWidget(_app(channel));
    await tester.pumpAndSettle();
    expect(find.text('Menu 1'), findsOneWidget);

    channel.rejoined();
    await tester.pump(PanelSync.settle);
    await tester.pump();
    expect(find.text('Menu 2'), findsOneWidget);
    expect(find.textContaining('zdalnie'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  // Prawdziwy kanał Realtime, nie udawany: do 20.12.2026 sygnał szedł jako stała mapa, biblioteka dopisywała do niej
  // `type` i `event`, wysyłka rzucała wyjątek i panel w lokalu nigdy nic nie dostał. Kanał bez połączenia wysyła
  // wiadomość przez REST, więc widać ją w udawanym kliencie HTTP.
  test('sygnał z TableDev naprawdę wychodzi na prywatny kanał lokalu', () async {
    final sent = <http.Request>[];
    final realtime = RealtimeClient(
      'ws://localhost:54321/realtime/v1',
      params: const {'apikey': 'klucz'},
      httpClient: MockClient((request) async {
        sent.add(request);
        return http.Response('', 202);
      }),
    );
    final channel = realtime.channel(panelSyncTopic('r1'), const RealtimeChannelConfig(private: true));

    await sendPanelSyncSignal(channel);

    expect(sent, hasLength(1));
    expect(sent.single.url.path, '/realtime/v1/api/broadcast');
    final message = ((jsonDecode(sent.single.body) as Map)['messages'] as List).single as Map;
    expect(message['topic'], 'panel-sync:r1');
    expect(message['event'], panelSyncEvent);
    expect(message['private'], true);
    expect((message['payload'] as Map)['by'], 'tabledev');
  });

  test('odrzucony sygnał to błąd, a nie cisza', () async {
    final realtime = RealtimeClient(
      'ws://localhost:54321/realtime/v1',
      httpClient: MockClient((_) async => http.Response('', 403)),
    );
    final channel = realtime.channel(panelSyncTopic('r1'), const RealtimeChannelConfig(private: true));
    await expectLater(sendPanelSyncSignal(channel), throwsStateError);
  });

  testWidgets('bez zalogowanego konta panel nie słucha kanału', (tester) async {
    final channel = _FakeChannel();
    await tester.pumpWidget(_app(channel, user: null));
    await tester.pump();
    expect(channel.opened, isEmpty);
  });

  testWidgets('zdalny panel w TableDev nadaje po swoich zmianach i sam się nie odświeża', (tester) async {
    final channel = _FakeChannel();
    final changes = StreamController<void>.broadcast();
    addTearDown(changes.close);
    await tester.pumpWidget(
      _app(channel, remote: RemoteControl(restaurantName: 'REVE', exit: () {}, changes: changes.stream)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Menu 1'), findsOneWidget);

    changes
      ..add(null)
      ..add(null);
    await tester.pump(PanelSync.settle);
    await tester.pump();
    expect(channel.announced, 1);

    channel.changed();
    await tester.pump(PanelSync.settle);
    await tester.pump();
    expect(find.text('Menu 1'), findsOneWidget);
    expect(find.textContaining('zdalnie'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
