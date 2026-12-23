import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/address_lookup.dart';
import 'package:table_panel/data/delivery_map.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/data/repository.dart';
import 'package:table_panel/data/restaurant_location.dart';
import 'package:table_panel/features/deliveries/delivery_map_screen.dart' show RestaurantPin;
import 'package:table_panel/features/profile/profile_screen.dart';
import 'package:table_panel/features/profile/restaurant_location_card.dart';

/// Wiersz odpowiedzi usługi GUGiK (`GetAddress`): `x` to długość, `y` szerokość geograficzna.
Map<String, dynamic> _row(String city, String? street, String number, double lat, double lng, {String? code}) => {
  'city': city,
  'street': street,
  'number': number,
  'code': code,
  'x': '$lng',
  'y': '$lat',
};

/// Udawana usługa: zapytanie → wiersze; [asked] zbiera zapytania.
AddressFinder _finder(Map<String, List<Map<String, dynamic>>> answers, [List<String>? asked]) => AddressFinder(
  client: MockClient((request) async {
    final address = request.url.queryParameters['address']!;
    asked?.add(address);
    final rows = answers[address];
    return http.Response.bytes(
      utf8.encode(
        jsonEncode({
          'type': 'address',
          'results': rows == null ? null : {for (final (i, r) in rows.indexed) '${i + 1}': r},
        }),
      ),
      200,
    );
  }),
);

class _Locations implements RestaurantLocationRepository {
  _Locations(this.point);

  LatLng? point;
  final saved = <LatLng>[];

  @override
  Future<LatLng?> location(String restaurantId) async => point;

  @override
  Future<void> setLocation(String restaurantId, LatLng p) async {
    saved.add(p);
    point = p;
  }
}

class _Repo implements PanelRepository {
  final updates = <Map<String, dynamic>>[];

  @override
  Future<void> updateProfile(String restaurantId, Map<String, dynamic> values) async => updates.add(values);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BlankTiles extends TileProvider {
  static final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
  );

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) => MemoryImage(Uint8List.fromList(_png));
}

const _restaurant = PanelRestaurant(
  id: 'r1',
  name: 'REVE',
  city: 'Białystok',
  isPro: true,
  role: StaffRole.owner,
  listed: true,
);

const _lodowa = LatLng(53.1688436, 23.1151171);

const _profile = RestaurantProfile(
  id: 'r1',
  name: 'REVE',
  cuisine: 'polish',
  address: 'Lodowa 71a/6',
  city: 'Białystok',
  phone: '+48500600700',
  slotIntervalMin: 30,
  maxPartySize: 12,
  priceLevel: 2,
  hours: [],
  coverUrl: null,
);

final _known = {
  'Białystok, Lodowa 71a': [_row('Białystok', 'Lodowa', '71A', 53.1688436, 23.1151171, code: '15-698')],
  'Białystok, Lipowa 12': [
    _row('Białystok', 'Lipowa', '12', 53.1320, 23.1550, code: '15-427'),
    _row('Białystok', 'Liniowa', '12', 53.2, 23.3, code: '15-587'),
  ],
};

Future<({_Locations locations, _Repo repo})> _open(WidgetTester tester, {LatLng? point}) async {
  await tester.runAsync(() async {
    final loader = FontLoader('packages/table_core/Geist');
    for (final weight in ['Regular', 'Medium', 'SemiBold']) {
      loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
    }
    await loader.load();
  });
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppColors.use(PanelPalette.dark);
  final locations = _Locations(point);
  final repo = _Repo();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        restaurantsProvider.overrideWith((ref) async => [_restaurant]),
        profileProvider('r1').overrideWith((ref) async => _profile),
        ownerDetailsProvider('r1').overrideWith((ref) async => const OwnerDetails()),
        restaurantLocationRepositoryProvider.overrideWithValue(locations),
        addressFinderProvider.overrideWithValue(_finder(_known)),
        mapboxProvider.overrideWithValue(MapboxClient('pk.test')),
        locationTilesProvider.overrideWithValue(_BlankTiles()),
      ],
      child: MaterialApp(
        theme: PanelTheme.build(PanelPalette.dark),
        builder: (context, child) => ToastHost(child: child!),
        home: const Scaffold(body: SettingsScreen(category: SettingsCategory.venue)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (locations: locations, repo: repo);
}

void main() {
  group('adres z danych lokalu', () {
    test('ulica, numer, lokal i miasto z różnych zapisów', () {
      expect(AddressQuery.parse('Lodowa 71a/6', 'Białystok')!.numbers, ['71a/6', '71a']);
      expect(AddressQuery.parse('ul. Lodowa 71 a m. 6', 'Białystok')!.numbers, ['71a']);
      expect(AddressQuery.parse('Generała Józefa Hallera 4, 15-814', 'Białystok')!.postcode, '15-814');
      expect(AddressQuery.parse('Lipowa 12, Białystok', 'Białystok')!.street, 'Lipowa');
      expect(AddressQuery.parse('al. Jana Pawła II 59 lok. 3', 'Białystok')!.street, 'al. Jana Pawła II');
      expect(AddressQuery.parse('3 Maja 7', 'Białystok')!.street, '3 Maja');
      expect(AddressQuery.parse('Nowodworce 12', 'Nowodworce')!.street, '');
      expect(AddressQuery.parse('12', 'Nowodworce')!.numbers, ['12']);
      expect(AddressQuery.parse('Rynek', 'Białystok'), isNull);
      expect(AddressQuery.parse('Lipowa 12', ' '), isNull);
    });

    test('szuka bez numeru lokalu i przyjmuje tylko zgodną ulicę', () async {
      final asked = <String>[];
      final finder = _finder(_known, asked);
      final match = await finder.find(address: 'Lodowa 71a/6', city: 'Białystok');
      expect(match!.point, _lodowa);
      expect(match.label, 'Lodowa 71A, 15-698 Białystok');
      expect(asked, ['Białystok, Lodowa 71a/6', 'Białystok, Lodowa 71a']);

      final lipowa = await finder.find(address: 'ul. Lipowa 12', city: 'Białystok');
      expect(lipowa!.point, const LatLng(53.1320, 23.1550));
      expect(await finder.find(address: 'Nieznana 1', city: 'Białystok'), isNull);
    });

    test('podobna nazwa, inne miasto i kilka miejscowości nie wystarczą', () async {
      final finder = _finder({
        'Białystok, Kościuszki 11': [
          _row('Białystok', 'Rynek Kościuszki', '11', 53.1326, 23.1602),
          _row('Białystok', 'Kopciuszka', '11', 53.1, 23.2),
        ],
        'Białystok, Kopernika 5': [_row('Suwałki', 'Mikołaja Kopernika', '5', 54.1, 22.9)],
        'Izabelin, 5': [_row('Izabelin', null, '5', 52.2, 19.9), _row('Izabelin', null, '5', 52.1, 18.3)],
        'Kraków, Rynek 1': [
          _row('Kraków', 'Rynek Główny', '1', 50.0615, 19.9372),
          _row('Kraków', 'Mały Rynek', '1', 50.0612, 19.9402),
        ],
        'Kraków, gen. Hallera 4': [_row('Kraków', 'Generała Józefa Hallera', '4', 50.0, 19.9)],
        'Kraków, Świętego Jana 3': [_row('Kraków', 'św. Jana', '3', 50.0634, 19.9395)],
        'Warszawa, Marszałkowska 104/122': [_row('Warszawa', 'ulica Marszałkowska', '104/122', 52.23, 21.01)],
      });
      Future<String?> street(String address, String city) async =>
          (await finder.find(address: address, city: city))?.label;
      expect(await street('Kościuszki 11', 'Białystok'), 'Rynek Kościuszki 11, Białystok');
      expect(await street('Kopernika 5', 'Białystok'), isNull);
      expect(await street('5', 'Izabelin'), isNull);
      expect(await street('Rynek 1', 'Kraków'), isNull);
      expect(await street('gen. Hallera 4', 'Kraków'), 'Generała Józefa Hallera 4, Kraków');
      expect(await street('Świętego Jana 3', 'Kraków'), 'św. Jana 3, Kraków');
      expect(await street('Marszałkowska 104/122', 'Warszawa'), 'Marszałkowska 104/122, Warszawa');
    });

    test('bez odpowiedzi usługi osobny błąd, a nie „nie ma adresu”', () async {
      final finder = AddressFinder(client: MockClient((_) async => http.Response('', 503)));
      await expectLater(
        finder.find(address: 'Lipowa 12', city: 'Białystok'),
        throwsA(isA<AddressLookupUnavailable>()),
      );
    });
  });

  testWidgets('pinezka daleko od adresu: ostrzeżenie i „Ustaw według adresu”', (tester) async {
    final app = await _open(tester, point: const LatLng(53.1325, 23.1688));
    expect(find.textContaining('Pinezka stoi 5,4 km od adresu z danych lokalu'), findsOneWidget);
    expect(find.byType(RestaurantPin), findsOneWidget);

    await tester.tap(find.text('Ustaw według adresu'));
    await tester.pumpAndSettle();
    expect(app.locations.saved, [_lodowa]);
    expect(find.text('Zgadza się z adresem: Lodowa 71A, 15-698 Białystok.'), findsOneWidget);
    expect(find.text('Ustaw według adresu'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('„Wskaż na mapie”: kliknięcie stawia pinezkę, zapis dopiero przyciskiem', (tester) async {
    final app = await _open(tester, point: _lodowa);
    await tester.tap(find.text('Wskaż na mapie'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Zapisz położenie')).onPressed, isNull);
    final map = tester.getCenter(find.byType(FlutterMap));
    await tester.tapAt(map + const Offset(120, 40));
    // flutter_map czeka chwilę, czy to nie dwuklik.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(app.locations.saved, isEmpty);
    await tester.tap(find.text('Zapisz położenie'));
    await tester.pumpAndSettle();
    final saved = app.locations.saved.single;
    expect(saved.longitude, greaterThan(_lodowa.longitude));
    expect(saved.latitude, lessThan(_lodowa.latitude));
    expect(const Distance()(saved, _lodowa), lessThan(300));
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('nowy adres w danych lokalu od razu przesuwa pinezkę, nieznany zostawia ją i mówi co zrobić', (
    tester,
  ) async {
    final app = await _open(tester, point: _lodowa);
    await tester.enterText(find.widgetWithText(TextField, 'Lodowa 71a/6'), 'Lipowa 12');
    await tester.tap(find.text('Zapisz dane'));
    // Bez pumpAndSettle: powiadomienie zdążyłoby zniknąć.
    for (var n = 0; n < 5; n++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(app.repo.updates.single['address'], 'Lipowa 12');
    expect(app.locations.saved, [const LatLng(53.1320, 23.1550)]);
    expect(find.textContaining('Położenie na mapie: Lipowa 12, 15-427 Białystok.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'Lipowa 12'), 'Nieznana 1');
    await tester.tap(find.text('Zapisz dane'));
    // Bez pumpAndSettle: powiadomienie zdążyłoby zniknąć.
    for (var n = 0; n < 5; n++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(app.locations.saved, hasLength(1));
    expect(find.textContaining('Nie znaleźliśmy tego adresu na mapie'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });
}
