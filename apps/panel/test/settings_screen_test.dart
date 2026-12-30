import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/address_lookup.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/data/repository.dart';
import 'package:table_panel/data/restaurant_location.dart';
import 'package:table_panel/data/vehicle_check_setting.dart';
import 'package:table_panel/features/profile/delivery_fee_card.dart';
import 'package:table_panel/features/profile/profile_screen.dart';
import 'package:table_panel/shared/panel_widgets.dart';

class _Repo implements PanelRepository {
  final updates = <Map<String, dynamic>>[];

  @override
  Future<void> updateProfile(String restaurantId, Map<String, dynamic> values) async => updates.add(values);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// „Kontrola auta” w bazie.
class _VehicleCheck implements VehicleCheckSettingRepository {
  bool value = true;
  bool fail = false;

  @override
  Future<bool> enabled(String restaurantId) async => value;

  @override
  Future<void> setEnabled(String restaurantId, {required bool enabled}) async {
    if (fail) throw const AppFailure('Nie masz uprawnień do tej operacji.');
    value = enabled;
  }
}

/// Bez sieci: adresu nie ma w bazie adresów.
class _NoAddress extends AddressFinder {
  @override
  Future<AddressMatch?> find({required String address, required String city}) async => null;
}

const _restaurant = PanelRestaurant(
  id: 'r1',
  name: 'Pierogarnia',
  city: 'Białystok',
  isPro: true,
  role: StaffRole.owner,
  listed: true,
);

RestaurantProfile _profile({List<DeliveryFeeTier> tiers = const []}) => RestaurantProfile(
  id: 'r1',
  name: 'Pierogarnia',
  cuisine: 'polish',
  address: 'Lipowa 1',
  city: 'Białystok',
  phone: '+48500600700',
  slotIntervalMin: 30,
  maxPartySize: 12,
  priceLevel: 2,
  hours: const [OpeningHours(weekday: 1, opens: '12:00', closes: '22:00')],
  coverUrl: 'https://example.com/banner.jpg',
  delivery: DeliverySettings(deliveryEnabled: true, pickupEnabled: true, feeGrosze: 800, feeTiers: tiers),
);

Future<_Repo> _open(
  WidgetTester tester, {
  SettingsCategory? category,
  List<DeliveryFeeTier> tiers = const [],
  _VehicleCheck? vehicleCheck,
}) async {
  await tester.runAsync(() async {
    final loader = FontLoader('packages/table_core/Geist');
    for (final weight in ['Regular', 'Medium', 'SemiBold']) {
      loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
    }
    await loader.load();
  });
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppColors.use(PanelPalette.dark);
  final repo = _Repo();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        restaurantsProvider.overrideWith((ref) async => [_restaurant]),
        profileProvider('r1').overrideWith((ref) async => _profile(tiers: tiers)),
        exceptionsProvider('r1').overrideWith((ref) async => const []),
        restaurantLocationProvider('r1').overrideWith((ref) async => null),
        addressFinderProvider.overrideWithValue(_NoAddress()),
        vehicleCheckSettingRepositoryProvider.overrideWithValue(vehicleCheck ?? _VehicleCheck()),
        ownerDetailsProvider('r1').overrideWith((ref) async => const OwnerDetails(ownerName: 'Anna Nowak')),
      ],
      child: MaterialApp(
        theme: PanelTheme.build(PanelPalette.dark),
        home: Scaffold(body: SettingsScreen(category: category)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  test('kategorie: adres ?kategoria= i wyszukiwanie bez polskich znaków', () {
    expect(SettingsCategory.fromSlug('dostawy'), SettingsCategory.delivery);
    expect(SettingsCategory.fromSlug('nie-ma'), isNull);
    expect(SettingsCategory.delivery.match(''), '');
    expect(SettingsCategory.delivery.match('dost'), '');
    expect(SettingsCategory.delivery.match('oplata'), 'Opłata za dostawę');
    expect(SettingsCategory.reservations.match('zadatek'), 'Zadatek');
    expect(SettingsCategory.reservations.match('najwieksza'), 'Największa grupa');
    expect(SettingsCategory.delivery.match('glovo'), 'Glovo');
    expect(SettingsCategory.delivery.match('kontrola auta'), 'Kontrola auta');
    expect(SettingsCategory.venue.match('zadatek'), isNull);
  });

  testWidgets('dzień kończy tylko „Zakończ dzień”: w ustawieniach nie ma „Zamknięcia dnia”', (tester) async {
    for (final c in SettingsCategory.values) {
      expect(c.match('zamkniecie dnia'), isNull, reason: c.label);
    }
    await _open(tester, category: SettingsCategory.hours);
    expect(find.text('Dni wyjątkowe'), findsWidgets);
    expect(find.text('Zamknięcie dnia'), findsNothing);
  });

  test('strefy opłaty: te same zasady co w bazie', () {
    final (ok, error) = validateFeeTiers([('3', '5'), ('6,5', '8,50'), ('10', '12')]);
    expect(error, isNull);
    expect(ok, const [
      DeliveryFeeTier(km: 3, feeGrosze: 500),
      DeliveryFeeTier(km: 6.5, feeGrosze: 850),
      DeliveryFeeTier(km: 10, feeGrosze: 1200),
    ]);
    expect(ok!.map((t) => t.toJson()).toList(), [
      {'km': 3, 'fee_grosze': 500},
      {'km': 6.5, 'fee_grosze': 850},
      {'km': 10, 'fee_grosze': 1200},
    ]);
    expect(validateFeeTiers([('6', '5'), ('3', '8')]).$2, contains('każda następna dalej'));
    expect(validateFeeTiers([('2,25', '5')]).$2, contains('jednym miejscem'));
    expect(validateFeeTiers([('0', '5')]).$2, contains('od 0,1 do 100'));
    expect(validateFeeTiers([('3', 'abc')]).$2, contains('opłatę'));
    expect(validateFeeTiers([]).$2, contains('co najmniej jedną'));
  });

  test('opłata dla gości: jedna, gratis albo „od” przy strefach', () {
    expect(deliveryFeeText(0, const []), 'gratis');
    expect(deliveryFeeText(800, const []), Fmt.price(800));
    const tiers = [DeliveryFeeTier(km: 3, feeGrosze: 500), DeliveryFeeTier(km: 6, feeGrosze: 900)];
    expect(deliveryFeeText(800, tiers), 'od ${Fmt.price(500)}');
    expect(tierForDistance(tiers, 2999), tiers.first);
    expect(tierForDistance(tiers, 3000), tiers.first);
    expect(tierForDistance(tiers, 3001), tiers.last);
    expect(tierForDistance(tiers, 6001), isNull);
    expect(kmText(2.5), '2,5 km');
    expect(deliveryTiersText(tiers), 'do 3 km ${Fmt.price(500)} · do 6 km ${Fmt.price(900)}');
  });

  testWidgets('na start „Lokal” z danymi lokalu; kategoria „Dostawy” ma wszystkie ustawienia dostaw', (tester) async {
    await _open(tester);
    // Dawne „Dane lokalu” są w kategorii „Lokal”.
    expect(find.text('Widoczność w aplikacji'), findsOneWidget);
    expect(find.text('Banner lokalu'), findsOneWidget);
    expect(find.text('Dane lokalu'), findsOneWidget);
    expect(find.text('Dane właściciela'), findsOneWidget);
    for (final c in SettingsCategory.values) {
      expect(find.text(c.label), findsWidgets);
    }

    await tester.tap(find.text('Dostawy'));
    await tester.pumpAndSettle();
    for (final title in [
      'Dostawa i odbiór',
      'Płatność',
      'Opłata za dostawę',
      'Zamówienia z aplikacji',
      'Platformy dostaw',
    ]) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    expect(find.text('Widoczność w aplikacji'), findsNothing);
  });

  testWidgets('wyszukiwanie zostawia pasujące kategorie i pokazuje pasujący wiersz', (tester) async {
    await _open(tester);
    await tester.enterText(find.byType(TextField).first, 'zadatek');
    await tester.pumpAndSettle();
    expect(find.text('Rezerwacje'), findsOneWidget);
    expect(find.text('Dostawy'), findsNothing);
    // Pasujący wiersz zamiast opisu kategorii.
    await tester.enterText(find.byType(TextField).first, 'glovo');
    await tester.pumpAndSettle();
    expect(find.text('Glovo'), findsOneWidget);
    expect(find.text('Rezerwacje'), findsNothing);
  });

  // 0131, 30.12.2026, prośba użytkownika.
  testWidgets('kontrola auta dla dostawców: wyłączenie zapisuje się od razu, błąd wraca do poprzedniego', (tester) async {
    final check = _VehicleCheck();
    await _open(tester, category: SettingsCategory.delivery, vehicleCheck: check);
    final row = find.ancestor(of: find.text('Kontrola auta'), matching: find.byType(SettingsRow));
    final toggle = find.descendant(of: row, matching: find.byType(Switch));
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(check.value, isFalse);
    expect(tester.widget<Switch>(toggle).value, isFalse);

    check.fail = true;
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(check.value, isFalse);
    expect(tester.widget<Switch>(toggle).value, isFalse);
  });

  testWidgets('opłata według km: gotowe strefy, dodanie strefy i zapis', (tester) async {
    final repo = await _open(tester, category: SettingsCategory.delivery);
    expect(find.text('Jedna opłata'), findsOneWidget);
    await tester.tap(find.text('Według km'));
    await tester.pumpAndSettle();
    expect(find.text('Strefa 1 (najbliżej)'), findsOneWidget);
    expect(find.text('Strefa 3'), findsOneWidget);

    await tester.ensureVisible(find.text('Dodaj strefę'));
    await tester.tap(find.text('Dodaj strefę'));
    await tester.pumpAndSettle();
    expect(find.text('Strefa 4'), findsOneWidget);

    await tester.ensureVisible(find.text('Zapisz opłatę'));
    await tester.tap(find.text('Zapisz opłatę'));
    await tester.pumpAndSettle();
    expect(repo.updates.single, {
      'delivery_fee_tiers': [
        {'km': 3, 'fee_grosze': 800},
        {'km': 6, 'fee_grosze': 1100},
        {'km': 10, 'fee_grosze': 1400},
        {'km': 13, 'fee_grosze': 1700},
      ],
      'delivery_fee_grosze': 800,
    });
  });

  testWidgets('zapisane strefy wracają jako „Według km”, powrót do jednej opłaty czyści strefy', (tester) async {
    final repo = await _open(
      tester,
      category: SettingsCategory.delivery,
      tiers: const [DeliveryFeeTier(km: 2.5, feeGrosze: 500), DeliveryFeeTier(km: 7, feeGrosze: 900)],
    );
    expect(find.text('Strefa 2'), findsOneWidget);
    expect(find.textContaining('do 2,5 km'), findsOneWidget);
    await tester.tap(find.text('Jedna opłata'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Zapisz opłatę'));
    await tester.tap(find.text('Zapisz opłatę'));
    await tester.pumpAndSettle();
    expect(repo.updates.single, {'delivery_fee_tiers': <Object>[], 'delivery_fee_grosze': 800});
  });

  testWidgets('przełącznik dostawy zapisuje się od razu', (tester) async {
    final repo = await _open(tester, category: SettingsCategory.delivery);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(repo.updates.single, {'delivery_enabled': false});
  });
}
