import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_staff/data.dart';
import 'package:table_staff/vehicle_check.dart';

// 0131, 30.12.2026, prośba użytkownika: auto przypisane na komputerze jest w telefonie od razu i wystarczy licznik,
// a na liście nie ma aut, którymi jeździ dziś ktoś inny (tego pilnuje baza).

const _job = Job(
  memberId: 'm1',
  restaurantId: 'r1',
  restaurantName: 'Testowa',
  memberName: 'Kamil',
  weekSeconds: 0,
  isCourier: true,
);

const _fiat = CheckVehicle(id: 'v1', name: 'Fiat Punto', kind: 'car', plate: 'BI 12345', lastKm: 130);
const _ford = CheckVehicle(id: 'v2', name: 'Volkswagen Transporter T6 długi', kind: 'car', plate: 'BIA 99999');

Future<void> _open(WidgetTester tester, VehicleStatus status) async {
  await tester.runAsync(() async {
    final loader = FontLoader('packages/table_core/Geist');
    for (final weight in ['Regular', 'Medium', 'SemiBold']) {
      loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
    }
    await loader.load();
  });
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppColors.use(AppPalette.dark);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [vehicleStatusProvider.overrideWith((ref, id) async => status)],
      child: MaterialApp(
        theme: AppTheme.build(AppPalette.dark),
        builder: (_, child) => ToastHost(child: child!),
        home: const VehicleCheckScreen(job: _job, end: false),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('odpowiedź bazy: przypisane auto i nieobowiązkowe zdjęcia; starsza baza bez tych pól', () {
    final json = {
      'required': true,
      'on_shift': true,
      'start_done': false,
      'end_done': false,
      'vehicle_id': 'v1',
      'assigned': true,
      'photos_required': false,
      'vehicles': [
        {'id': 'v1', 'name': 'Fiat Punto', 'kind': 'car', 'plate': 'BI 12345', 'last_km': 130},
      ],
    };
    final status = VehicleStatus.fromJson(json);
    expect(status.assignedVehicle?.label, 'Fiat Punto · BI 12345');
    expect(status.photosRequired, isFalse);
    final old = VehicleStatus.fromJson({...json}..remove('assigned')..remove('photos_required'));
    expect(old.assignedVehicle, isNull);
    expect(old.photosRequired, isTrue);
  });

  testWidgets('auto przypisane: bez wyboru, zdjęcia opcjonalne, brakuje tylko licznika', (tester) async {
    await _open(
      tester,
      const VehicleStatus(
        required: true,
        onShift: true,
        startDone: false,
        endDone: false,
        vehicleId: 'v1',
        assigned: true,
        photosRequired: false,
        vehicles: [_fiat, _ford],
      ),
    );
    expect(find.text('Fiat Punto · BI 12345'), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    expect(find.text('Zdjęcia dookoła (opcjonalnie)'), findsOneWidget);

    await tester.tap(find.text('Zapisz kontrolę auta'));
    await tester.pump();
    expect(find.text('Wpisz przebieg z licznika.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('bez przypisania: wybór z listy, sama nazwa auta, zdjęcia wymagane', (tester) async {
    await _open(
      tester,
      const VehicleStatus(
        required: true,
        onShift: true,
        startDone: false,
        endDone: false,
        vehicles: [_fiat, _ford],
      ),
    );
    expect(find.text('Zdjęcia dookoła'), findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    expect(find.textContaining('dziś:'), findsNothing);
    await tester.tap(find.text('Volkswagen Transporter T6 długi · BIA 99999').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '500');
    await tester.tap(find.text('Zapisz kontrolę auta'));
    await tester.pump();
    expect(find.text('Zrób wszystkie cztery zdjęcia: przód, tył i oba boki.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('wszystkie auta zajęte przez innych', (tester) async {
    await _open(
      tester,
      const VehicleStatus(required: true, onShift: true, startDone: false, endDone: false, vehicles: []),
    );
    expect(find.text('Wszystkie auta są dziś zajęte'), findsOneWidget);
    expect(find.text('Zapisz kontrolę auta'), findsNothing);
  });
}
