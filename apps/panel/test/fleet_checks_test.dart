import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/data/repository.dart';
import 'package:table_panel/features/fleet/fleet_screen.dart';
import 'package:table_panel/features/fleet/vehicle_days.dart';

class _Repo implements PanelRepository {
  @override
  Future<Map<String, String>> vehiclePhotoUrls(List<String> paths) async => const {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// Flota → aparat (25.11.2026, prośba użytkownika): „Przebieg i zdjęcia” w oknie przy prawej krawędzi zamiast okna na
// środku, aparat w kolorze aplikacji.
void main() {
  testWidgets('Szczegóły i kliknięcie pojazdu otwierają okno z prawej: auto, notatki, przebieg i zdjęcia', (tester) async {
    await tester.runAsync(() async {
      await initializeDateFormatting('pl_PL');
      final loader = FontLoader('packages/table_core/Geist');
      for (final weight in ['Regular', 'Medium', 'SemiBold']) {
        loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
      }
      await loader.load();
    });
    // Wysoko, żeby całe okno szczegółów (z przebiegiem na dole) było zbudowane.
    tester.view.physicalSize = const Size(1500, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppColors.use(PanelPalette.dark);

    const car = Vehicle(id: 'v1', kind: VehicleKind.car, name: 'Fiat Punto', active: true, plate: 'BI 12345');
    final day = DateTime(2026, 11, 24);
    final checks = [
      VehicleCheck(
        id: 'c2',
        vehicleId: 'v1',
        day: day,
        start: false,
        createdAt: DateTime(2026, 11, 24, 22, 10),
        memberName: 'Marek',
        odometerKm: 130180,
        photos: const ['a', 'b', 'c', 'd'],
      ),
      VehicleCheck(
        id: 'c1',
        vehicleId: 'v1',
        day: day,
        start: true,
        createdAt: DateTime(2026, 11, 24, 16, 2),
        memberName: 'Marek',
        odometerKm: 130042,
        photos: const ['e', 'f', 'g', 'h'],
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentRestaurantProvider.overrideWithValue(
            const PanelRestaurant(id: 'r1', name: 'Lokal', city: 'Białystok', isPro: true, role: StaffRole.owner),
          ),
          repositoryProvider.overrideWithValue(_Repo()),
          memberPermissionsProvider.overrideWithValue(const {'fleet'}),
          vehiclesProvider.overrideWith((ref, id) async => const [car]),
          staffProvider.overrideWith((ref, id) async => const <StaffMember>[]),
          todayVehicleDaysProvider.overrideWith((ref, id) async => const <VehicleDay>[]),
          vehicleNotesProvider.overrideWith((ref, id) async => const <String, List<Note>>{}),
          vehicleChecksProvider.overrideWith((ref, q) async => checks),
        ],
        child: MaterialApp(
          theme: PanelTheme.build(PanelPalette.dark),
          home: const Scaffold(body: FleetScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Przebieg i zdjęcia'), findsNothing);

    // „Szczegóły” (03.12.2026, zamiast aparatu): u góry dane auta, pod nimi notatki, na dole przebieg i zdjęcia.
    await tester.tap(find.widgetWithText(TextButton, 'Szczegóły'));
    await tester.pumpAndSettle();
    expect(find.text('Szczegóły auta'), findsOneWidget);
    expect(find.text('Notatki'), findsOneWidget);
    expect(find.text('Przebieg i zdjęcia'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Fiat Punto'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Zapisz'), findsOneWidget);
    expect(find.text('130 180 km'), findsOneWidget);
    expect(find.text('130 042 km'), findsOneWidget);
    expect(find.text('Przejechane: 138 km'), findsOneWidget);
    // Okno stoi przy prawej krawędzi, nad tabelą (nie na środku).
    final sheet = tester.getRect(find.byType(VehicleDetailsSheet));
    expect(sheet.right, 1500);
    expect(sheet.width, vehicleDetailsSheetWidth);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(find.byTooltip('Zamknij'));
    await tester.pumpAndSettle();
    expect(find.byType(VehicleDetailsSheet), findsNothing);

    // Kliknięcie wiersza otwiera to samo okno (bez okna na środku).
    await tester.tap(find.text('BI 12345').first);
    await tester.pumpAndSettle();
    expect(find.byType(VehicleDetailsSheet), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });
}
