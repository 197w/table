import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/app/shell.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/data/repository.dart';
import 'package:table_panel/data/restaurant_location.dart';
import 'package:table_panel/features/profile/profile_screen.dart';

class _Repo implements PanelRepository {
  @override
  String? get email => 'a@b.pl';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Member extends PanelMemberNotifier {
  @override
  ActingMember? build() => ActingMember.account();
}

const _profile = RestaurantProfile(
  id: 'r1',
  name: 'Pierogarnia',
  cuisine: 'polish',
  address: 'Lipowa 1',
  city: 'Białystok',
  phone: '+48500600700',
  slotIntervalMin: 30,
  maxPartySize: 12,
  priceLevel: 2,
  hours: [OpeningHours(weekday: 1, opens: '12:00', closes: '22:00')],
  coverUrl: null,
  delivery: DeliverySettings(deliveryEnabled: true, pickupEnabled: true, feeGrosze: 800, feeTiers: []),
);

/// Prawdziwy górny i boczny pasek panelu z pustymi zakładkami i ekranem Ustawień.
Future<GoRouter> _shell(WidgetTester tester, Size size) async {
  await tester.runAsync(() async {
    final loader = FontLoader('packages/table_core/Geist');
    for (final weight in ['Regular', 'Medium', 'SemiBold']) {
      loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
    }
    await loader.load();
  });
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppColors.use(PanelPalette.dark);
  final router = GoRouter(
    initialLocation: '/rezerwacje',
    routes: [
      ShellRoute(
        builder: (_, state, child) => PanelShell(location: state.uri.path, child: child),
        routes: [
          for (final path in ['/rezerwacje', '/kuchnia', '/zamowienia', '/dostawy'])
            GoRoute(path: path, builder: (_, _) => Text('strona $path')),
          GoRoute(path: '/ustawienia', builder: (_, _) => const SettingsScreen()),
        ],
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(_Repo()),
        restaurantsProvider.overrideWith(
          (ref) async => const [
            PanelRestaurant(id: 'r1', name: 'P', city: 'B', isPro: false, role: StaffRole.owner, listed: true),
          ],
        ),
        myPermissionsProvider.overrideWith((ref, id) async => {for (final p in StaffPermission.values) p.key}),
        panelMemberProvider.overrideWith(_Member.new),
        profileProvider('r1').overrideWith((ref) async => _profile),
        exceptionsProvider('r1').overrideWith((ref) async => const []),
        ownerDetailsProvider('r1').overrideWith((ref) async => const OwnerDetails(ownerName: 'Anna Nowak')),
        restaurantLocationProvider('r1').overrideWith((ref) async => null),
      ],
      child: MaterialApp.router(
        theme: PanelTheme.build(PanelPalette.dark),
        routerConfig: router,
        builder: (_, child) => ToastHost(child: child!),
      ),
    ),
  );
  await _settle(tester);
  return router;
}

/// Pasek ma zegary i odświeżanie, więc zamiast `pumpAndSettle` stały czas.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  testWidgets('ikona zakładki nie zostaje jaśniejsza po kliknięciu i wyjściu do innej zakładki', (tester) async {
    final router = await _shell(tester, const Size(1900, 1000));
    final kitchen = find.byWidgetPredicate((w) => w is Glyph && w.icon.asset.endsWith('chef-hat.svg') && w.size == 26);
    Color? color() => tester.widget<Glyph>(kitchen).color;
    final plain = color();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(900, 500));
    addTearDown(mouse.removePointer);

    for (final dx in [0.0, 8.0, 14.0]) {
      final at = tester.getCenter(kitchen) + Offset(dx, 0);
      await mouse.moveTo(at);
      await _settle(tester);
      expect(color(), AppColors.text, reason: 'najechana');
      await mouse.down(at);
      await mouse.up();
      await _settle(tester);
      expect(color(), AppColors.accent, reason: 'wybrana');
      // Mysz odjeżdża, gdy zakładka jest wybrana, a potem ktoś przechodzi gdzie indziej.
      await mouse.moveTo(const Offset(900, 500));
      await _settle(tester);
      router.go('/rezerwacje');
      await _settle(tester);
      expect(color(), plain, reason: 'dx $dx, bez myszy ma być jak pozostałe');
    }
  });

  testWidgets('lewy panel ustawień: zwija się także obok uchwytu i zostaje zwinięty po powrocie', (tester) async {
    final router = await _shell(tester, const Size(1100, 720));
    router.go('/ustawienia');
    await _settle(tester);
    expect(find.text('Szukaj ustawienia'), findsOneWidget);

    // Róg pola kliknięcia, poza widocznym uchwytem 20 × 40.
    await tester.tapAt(tester.getCenter(find.byTooltip('Zwiń panel')) + const Offset(15, 25));
    await _settle(tester);
    expect(find.text('Szukaj ustawienia'), findsNothing);
    expect(find.byTooltip('Pokaż panel'), findsOneWidget);

    router.go('/rezerwacje');
    await _settle(tester);
    router.go('/ustawienia');
    await _settle(tester);
    expect(find.text('Szukaj ustawienia'), findsNothing);

    await tester.tap(find.byTooltip('Pokaż panel'));
    await _settle(tester);
    expect(find.text('Szukaj ustawienia'), findsOneWidget);
  });
}
