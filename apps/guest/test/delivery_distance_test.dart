import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table/data/geocoding.dart';
import 'package:table/data/models.dart';
import 'package:table/data/providers.dart';
import 'package:table/data/repository.dart';
import 'package:table/features/ordering/order_screens.dart';
import 'package:table_core/table_core.dart';

/// Opłata za dostawę według odległości (0108): strefy lokalu, położenie adresu z Mapbox i koszyk.
/// Kwoty z `Fmt.price` mają twardą spację przed „zł”.
String _plain(String s) => s.replaceAll(' ', ' ');

Finder _text(String s) => find.byWidgetPredicate((w) => w is Text && w.data != null && _plain(w.data!) == s);

void main() {
  setUpAll(() => initializeDateFormatting('pl_PL'));

  RestaurantDetail restaurant({List<Map<String, Object>> tiers = const []}) => RestaurantDetail.fromJson({
    'id': 'r1', 'name': 'Pierogarnia', 'cuisine': 'polska', 'price_level': 2, 'address': 'Rynek 1',
    'city': 'Białystok', 'phone': '600', 'plan': 'pro', 'max_party_size': 12, 'delivery_enabled': true,
    'pickup_enabled': true, 'delivery_fee_grosze': 500, 'delivery_fee_tiers': tiers,
  }, Rating.empty);

  const zones = [
    {'km': 3, 'fee_grosze': 500},
    {'km': 6, 'fee_grosze': 800},
    {'km': 10, 'fee_grosze': 1200},
  ];

  test('lokal ze strefami: opłata „od” i strefy jednym zdaniem', () {
    final flat = restaurant();
    expect(flat.feeByDistance, isFalse);
    expect(_plainFee(flat.deliveryFeeGrosze, flat.deliveryFeeTiers), '5,00 zł');
    final r = restaurant(tiers: zones);
    expect(r.feeByDistance, isTrue);
    expect(_plainFee(r.deliveryFeeGrosze, r.deliveryFeeTiers), 'od 5,00 zł');
    expect(_plain(deliveryTiersText(r.deliveryFeeTiers)), 'do 3 km 5,00 zł · do 6 km 8,00 zł · do 10 km 12,00 zł');
  });

  group('położenie adresu', () {
    test('pierwszy wynik, Polska, w pamięci bez drugiego zapytania', () async {
      final asked = <Uri>[];
      final geocoder = AddressGeocoder('pk.test', client: MockClient((req) async {
        asked.add(req.url);
        return http.Response.bytes(utf8.encode(jsonEncode({
          'features': [
            {'geometry': {'type': 'Point', 'coordinates': [23.1688, 53.1325]}},
          ],
        })), 200);
      }));
      final p = await geocoder.locate('Lipowa 10', 'Białystok');
      expect(p!.lat, 53.1325);
      expect(p.lng, 23.1688);
      expect(asked.single.queryParameters['q'], 'Lipowa 10, Białystok');
      expect(asked.single.queryParameters['country'], 'pl');
      await geocoder.locate(' lipowa 10 ', 'BIAŁYSTOK');
      expect(asked, hasLength(1));
    });

    test('brak wyniku to null, błąd Mapbox to GeocodingUnavailable', () async {
      final none = AddressGeocoder('pk.test', client: MockClient((_) async => http.Response('{"features":[]}', 200)));
      expect(await none.locate('Nieznana 1', 'Białystok'), isNull);
      final down = AddressGeocoder('pk.test', client: MockClient((_) async => http.Response('', 401)));
      expect(down.locate('Lipowa 10', 'Białystok'), throwsA(isA<GeocodingUnavailable>()));
      expect(await AddressGeocoder('').locate('Lipowa 10', 'Białystok'), isNull);
    });
  });

  testWidgets('koszyk: opłata ze strefy pod adres, poza obszarem nie da się zamówić', (tester) async {
    tester.view.physicalSize = const Size(1179, 9000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repo = _FakeRepo();
    final container = ProviderContainer(
      overrides: [
        restaurantProvider('r1').overrideWith((ref) async => restaurant(tiers: zones)),
        profileProvider.overrideWith((ref) async => null),
        repositoryProvider.overrideWithValue(repo),
        geocoderProvider.overrideWithValue(_FakeGeocoder()),
      ],
    );
    addTearDown(container.dispose);
    container.read(cartProvider('r1').notifier).add(
      const CartLine(menuItemId: 'm1', name: 'Pierogi', unitPriceGrosze: 3000, quantity: 2),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: AppTheme.build(AppPalette.dark), home: const CheckoutScreen(restaurantId: 'r1')),
      ),
    );
    await tester.pumpAndSettle();
    expect(_text('Opłata zależy od odległości: do 3 km 5,00 zł · do 6 km 8,00 zł · do 10 km 12,00 zł.'), findsOneWidget);
    expect(_text('po sprawdzeniu adresu'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);

    final street = find.widgetWithText(TextField, 'Ulica, numer domu i mieszkania');
    await tester.enterText(street, 'Lipowa 10');
    await tester.pump();
    expect(_text('Sprawdzamy odległość od lokalu…'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(_text('Dostawa 8,00 zł · ok. 4,2 km od lokalu'), findsOneWidget);
    expect(_text('Zamawiam i płacę 68,00 zł'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
    expect(repo.quotedAt!.lat, 53.1);

    await tester.enterText(street, 'Daleka 1');
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(
      _text('Ten adres jest poza obszarem dostawy lokalu (do 10 km, a adres jest ok. 14,5 km od lokalu). '
          'Wybierz inny adres albo odbiór osobisty.'),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);

    await tester.enterText(street, 'Nieznana 1');
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(_text('Nie znaleźliśmy tego adresu na mapie. Sprawdź ulicę, numer domu i miasto.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

String _plainFee(int flat, List<DeliveryFeeTier> tiers) => _plain(deliveryFeeText(flat, tiers));

class _FakeGeocoder extends AddressGeocoder {
  _FakeGeocoder() : super('pk.test');

  @override
  Future<GeoPoint?> locate(String street, String city) async => switch (street.trim()) {
    'Lipowa 10' => const GeoPoint(53.1, 23.1),
    'Daleka 1' => const GeoPoint(53.2, 23.3),
    _ => null,
  };
}

class _FakeRepo implements Repository {
  GeoPoint? quotedAt;

  @override
  Future<DeliveryQuote> deliveryQuote(String restaurantId, GeoPoint point) async {
    quotedAt = point;
    return point.lat == 53.1
        ? const DeliveryQuote(distanceM: 4210, feeGrosze: 800, inArea: true, tiers: true, maxKm: 10)
        : const DeliveryQuote(distanceM: 14500, inArea: false, tiers: true, maxKm: 10);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
