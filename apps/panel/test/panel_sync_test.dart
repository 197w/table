import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_sync.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';

/// Kanał bez sieci: zapamiętuje otwarty lokal i wysłane sygnały, a [changed] udaje sygnał z TableDev.
class _FakeChannel implements PanelSyncChannel {
  String? restaurantId;
  void Function()? _onChanged;
  int announced = 0;
  final opened = <String>[];

  void changed() => _onChanged?.call();

  @override
  void open(String restaurantId, void Function() onChanged) {
    this.restaurantId = restaurantId;
    opened.add(restaurantId);
    _onChanged = onChanged;
  }

  @override
  Future<void> announce() async => announced++;

  @override
  void close() {
    restaurantId = null;
    _onChanged = null;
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
