import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/delivery_map.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/data/repository.dart';
import 'package:table_panel/features/orders/takeaway_form.dart';

/// Zamówienie z panelu przy strefach opłaty według odległości (0108): odległość i opłata pod adresem, położenie
/// idzie do bazy dopiero po sprawdzeniu adresu.
class _Repo implements PanelRepository {
  final quoted = <LatLng>[];

  @override
  Future<CustomerLookup> customerLookup(String restaurantId, String phone) async => const CustomerLookup();

  @override
  Future<DeliveryQuote> deliveryQuote(String restaurantId, double lat, double lng) async {
    quoted.add(LatLng(lat, lng));
    return lat < 53.15
        ? const DeliveryQuote(distanceM: 4210, feeGrosze: 800, inArea: true, tiers: true, maxKm: 10)
        : const DeliveryQuote(distanceM: 14500, inArea: false, tiers: true, maxKm: 10);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Mapbox extends MapboxClient {
  _Mapbox() : super('pk.test');

  @override
  Future<LatLng?> geocode(String address, {LatLng? near, String? city}) async => switch (address) {
    'Lipowa 10' => const LatLng(53.13, 23.16),
    'Daleka 1' => const LatLng(53.2, 23.3),
    _ => null,
  };
}

const _tiers = [
  DeliveryFeeTier(km: 3, feeGrosze: 500),
  DeliveryFeeTier(km: 6, feeGrosze: 800),
  DeliveryFeeTier(km: 10, feeGrosze: 1200),
];

RestaurantProfile _profile() => const RestaurantProfile(
  id: 'r1',
  name: 'Pierogarnia',
  cuisine: 'polish',
  address: 'Rynek 1',
  city: 'Białystok',
  phone: '+48500600700',
  slotIntervalMin: 30,
  maxPartySize: 12,
  priceLevel: 2,
  hours: [],
  delivery: DeliverySettings(deliveryEnabled: true, feeGrosze: 500, feeTiers: _tiers),
);

String _plain(String s) => s.replaceAll(' ', ' ');

Finder _text(String s) => find.byWidgetPredicate((w) => w is Text && w.data != null && _plain(w.data!) == s);

void main() {
  test('położenie idzie do bazy tylko po sprawdzeniu adresu', () {
    const waiting = TakeawayCustomer(street: 'Lipowa', house: '10', city: 'Białystok', locating: true);
    expect(waiting.toJson().containsKey('lat'), isFalse);
    expect(waiting.missing(OrderKind.delivery), contains('odległość od lokalu (sprawdzam adres)'));
    expect(waiting.missing(OrderKind.pickup), isNot(contains('odległość od lokalu (sprawdzam adres)')));
    const found = TakeawayCustomer(lat: 53.13, lng: 23.16, located: true);
    expect(found.toJson()['lat'], 53.13);
    expect(found.toJson()['lng'], 23.16);
    // Nie znaleziono: null idzie do bazy, która liczy wtedy pierwszą strefę.
    const notFound = TakeawayCustomer(located: true);
    expect(notFound.toJson().containsKey('lat'), isTrue);
    expect(notFound.toJson()['lat'], isNull);
  });

  testWidgets('formularz dostawy: odległość i opłata ze strefy pod adresem', (tester) async {
    await tester.runAsync(() async {
      final loader = FontLoader('packages/table_core/Geist');
      for (final weight in ['Regular', 'Medium', 'SemiBold']) {
        loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
      }
      await loader.load();
    });
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppColors.use(PanelPalette.dark);
    final repo = _Repo();
    TakeawayCustomer? last;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          mapboxProvider.overrideWithValue(_Mapbox()),
          profileProvider('r1').overrideWith((ref) async => _profile()),
        ],
        child: MaterialApp(
          theme: PanelTheme.build(PanelPalette.dark),
          home: Scaffold(
            body: SingleChildScrollView(
              child: TakeawayForm(
                restaurantId: 'r1',
                kind: OrderKind.delivery,
                initial: const TakeawayCustomer(city: 'Białystok'),
                onChanged: (c) => last = c,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_text('Opłata według odległości: do 3 km 5,00 zł · do 6 km 8,00 zł · do 10 km 12,00 zł.'), findsOneWidget);

    Finder field(String label) =>
        find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText ?? '').startsWith(label));
    await tester.enterText(field('Ulica'), 'Lipowa');
    await tester.enterText(field('Nr domu'), '10');
    await tester.pump();
    await tester.pump();
    expect(_text('Sprawdzam odległość od lokalu…'), findsOneWidget);
    expect(last?.locating, isTrue);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(_text('Dostawa: ok. 4,2 km od lokalu · 8,00 zł'), findsOneWidget);
    expect(last?.located, isTrue);
    expect(last?.locating, isFalse);
    expect(last?.toJson()['lat'], 53.13);

    await tester.enterText(field('Ulica'), 'Daleka');
    await tester.enterText(field('Nr domu'), '1');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(
      _text('Poza strefami dostawy (do 10 km): ok. 14,5 km od lokalu. Opłata jak w ostatniej strefie: 12,00 zł.'),
      findsOneWidget,
    );

    await tester.enterText(field('Ulica'), 'Nieznana');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(_text('Nie znaleziono adresu na mapie. Opłata z pierwszej strefy: 5,00 zł.'), findsOneWidget);
    expect(last?.located, isTrue);
    expect(last?.toJson()['lat'], isNull);
    expect(repo.quoted, hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });
}
