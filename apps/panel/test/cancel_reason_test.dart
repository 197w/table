import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/cancel_reasons.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/data/repository.dart';
import 'package:table_panel/features/deliveries/deliveries_screen.dart';
import 'package:table_panel/features/orders/order_history_screen.dart';

// 30.12.2026, prośba użytkownika: „w aplikacji na komputerach niech pokazuje się powód, dlaczego zamówienie zostało
// niedostarczone”: karta w Dostawach, „Zakończone dziś” i Historia zamówień.

const _restaurant = PanelRestaurant(
  id: 'r1',
  name: 'Pierogarnia',
  city: 'Białystok',
  isPro: true,
  role: StaffRole.owner,
  listed: true,
);

class _Repo implements PanelRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _problem(String reason, {String? note}) => {
  'reason': reason,
  'note': note,
  'created_at': '2026-12-30T12:16:01Z',
  'resolved_at': '2026-12-30T12:16:01Z',
  'resolved_how': 'undelivered',
  'member': {'name': 'Wiktor'},
};

TakeawayOrder _delivery(String id, int number, Map<String, dynamic> problem, {bool returned = false}) =>
    TakeawayOrder.fromJson({
      'id': id,
      'kind': 'delivery',
      'number': number,
      'fulfillment': 'cancelled',
      'opened_at': '2026-12-30T11:30:00Z',
      'picked_up_at': '2026-12-30T12:00:00Z',
      'closed_at': '2026-12-30T12:16:01Z',
      'courier_returned_at': returned ? '2026-12-30T12:30:00Z' : null,
      'customer_name': 'Ola Nowak',
      'customer_phone': '+48 600 100 200',
      'delivery_address': 'Lipowa 12, Białystok',
      'courier_member': 'm1',
      'courier': {'name': 'Wiktor'},
      'reject_reason': 'Nie dostarczono: klient odmówił przyjęcia',
      'delivery_problems': [problem],
      'order_items': [
        {
          'id': 'i$id',
          'order_id': id,
          'name': 'Pizza',
          'quantity': 1,
          'unit_price_grosze': 3000,
          'status': 'served',
          'created_at': '2026-12-30T11:30:00Z',
        },
      ],
    });

PanelOrder _bill(String id, int number, {String status = 'cancelled'}) => PanelOrder.fromJson({
  'id': id,
  'kind': 'delivery',
  'number': number,
  'status': status,
  'opened_at': '2026-12-30T11:30:00Z',
  'closed_at': '2026-12-30T12:16:01Z',
  'customer_name': 'Ola Nowak',
  'delivery_address': 'Lipowa 12, Białystok',
  'order_items': [
    {
      'id': 'i$id',
      'order_id': id,
      'name': 'Pizza',
      'quantity': 1,
      'unit_price_grosze': 3000,
      'status': 'served',
      'created_at': '2026-12-30T11:30:00Z',
    },
  ],
});

Future<void> _open(
  WidgetTester tester,
  Widget screen, {
  List<TakeawayOrder> deliveries = const [],
  List<PanelOrder> bills = const [],
  Map<String, CancelReason> reasons = const {},
}) async {
  await tester.runAsync(() async {
    await initializeDateFormatting('pl_PL');
    final loader = FontLoader('packages/table_core/Geist');
    for (final weight in ['Regular', 'Medium', 'SemiBold']) {
      loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
    }
    await loader.load();
  });
  tester.view.physicalSize = const Size(1400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppColors.use(PanelPalette.dark);
  final day = DateTime(2026, 12, 30);
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('zdjecie'),
      child: ProviderScope(
        retry: (_, _) => null,
        overrides: [
          repositoryProvider.overrideWithValue(_Repo()),
          restaurantsProvider.overrideWith((ref) async => [_restaurant]),
          memberPermissionsProvider.overrideWithValue(const {'orders'}),
          businessDayProvider.overrideWith((ref, id) => BusinessDay(day: day, openDay: day, startsAt: day)),
          tablesProvider.overrideWith((ref, id) async => const <DiningTable>[]),
          orderHistoryProvider.overrideWith((ref, q) async => bills),
          cancelReasonsProvider.overrideWith((ref, ids) async {
            // Pyta tylko o anulowane dostawy i odbiory.
            expect(ids, reasons.keys.join(','));
            return reasons;
          }),
          takeawayOrdersProvider.overrideWith((ref, id) async => deliveries),
          couriersProvider.overrideWith((ref, id) async => const <Courier>[]),
          orderRisksProvider.overrideWith((ref, q) async => const <OrderRisk>[]),
          kitchenConfigProvider.overrideWith((ref, id) async => const KitchenConfig()),
          vehiclesProvider.overrideWith((ref, id) async => const <Vehicle>[]),
          todayVehicleDaysProvider.overrideWith((ref, id) async => const <VehicleDay>[]),
          profileProvider.overrideWith((ref, id) => throw const AppFailure('brak')),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: PanelTheme.build(PanelPalette.dark),
          home: Scaffold(body: screen),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['TABLE_SHOTS'];
  if (dir == null) return;
  final box = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('zdjecie')));
  await tester.runAsync(() async {
    final image = await box.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$dir/$name.png').writeAsBytes(data!.buffer.asUint8List());
  });
}

void main() {
  test('powód: od kierowcy, przy „Inny powód” jego opis, z panelu wpisany tekst, bez powodu nic', () {
    CancelReason? of(Map<String, dynamic> row) => CancelReason.fromOrder(row);
    expect(
      of({
        'reject_reason': 'Nie dostarczono: klient odmówił przyjęcia',
        'delivery_problems': [_problem('refused')],
      })!.label,
      'Nie dostarczono: Klient odmówił przyjęcia',
    );
    expect(
      of({
        'reject_reason': 'Nie dostarczono: inny powód',
        'delivery_problems': [_problem('other', note: 'Zamknięta droga')],
      })!.label,
      'Nie dostarczono: Zamknięta droga',
    );
    // Rozwiązany wcześniej problem z drogi to nie powód anulacji.
    final byPanel = of({
      'reject_reason': 'Brak składników',
      'delivery_problems': [
        {'reason': 'no_open', 'created_at': '2026-12-30T12:00:00Z', 'resolved_how': 'courier'},
      ],
    })!;
    expect(byPanel.undelivered, isFalse);
    expect(byPanel.label, 'Anulowany: Brak składników');
    expect(of({'reject_reason': ' ', 'delivery_problems': null}), isNull);
  });

  testWidgets('Dostawy: powód na karcie i w „Zakończone dziś”', (tester) async {
    await _open(
      tester,
      const DeliveriesScreen(),
      deliveries: [
        _delivery('a', 4, _problem('refused')),
        _delivery('b', 5, _problem('other', note: 'Zamknięta droga'), returned: true),
      ],
    );
    expect(find.text('NIEDOSTARCZONE'), findsOneWidget);
    expect(find.text('POWÓD: Klient odmówił przyjęcia'), findsOneWidget);
    await _shot(tester, 'dostawy_powod');

    await tester.tap(find.text('Zakończone dziś (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Nie dostarczono'), findsOneWidget);
    expect(find.text('Powód: Zamknięta droga'), findsOneWidget);
    await _shot(tester, 'zakonczone_powod');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Historia zamówień: powód w wierszu i w szczegółach', (tester) async {
    await _open(
      tester,
      const OrderHistoryScreen(),
      bills: [_bill('a', 4), _bill('b', 5, status: 'paid')],
      reasons: const {'a': CancelReason(undelivered: true, text: 'Klient odmówił przyjęcia')},
    );
    final row = find.text('1 pozycja · Nie dostarczono: Klient odmówił przyjęcia');
    expect(row, findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('NIEDOSTARCZONE'), findsOneWidget);
    expect(find.text('Powód: Klient odmówił przyjęcia'), findsOneWidget);
    await _shot(tester, 'historia_powod');
    await tester.pumpWidget(const SizedBox());
  });
}
