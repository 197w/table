import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
// ignore: implementation_imports
import 'package:mobile_scanner/src/mobile_scanner_platform_interface.dart';
// ignore: implementation_imports
import 'package:mobile_scanner/src/mobile_scanner_view_attributes.dart';
// ignore: implementation_imports
import 'package:mobile_scanner/src/objects/start_options.dart';
import 'package:table_core/table_core.dart';
import 'package:table_staff/data.dart';
import 'package:table_staff/scan_screen.dart';

/// Aparat jak na iPhonie: ten sam kod przychodzi z każdą klatką obrazu, także po odczytaniu.
class _Camera extends MobileScannerPlatform {
  final _codes = StreamController<BarcodeCapture?>.broadcast();

  void frame(String code) => _codes.add(BarcodeCapture(barcodes: [Barcode(rawValue: code)]));

  @override
  Stream<BarcodeCapture?> get barcodesStream => _codes.stream;

  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();

  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();

  @override
  Widget buildCameraView() => const SizedBox.expand();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async => const MobileScannerViewAttributes(
    cameraDirection: CameraFacing.back,
    currentTorchMode: TorchState.unavailable,
    size: Size(1080, 1920),
  );

  @override
  Future<void> stop() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> updateScanWindow(Rect? window) async {}

  @override
  Future<void> dispose() async {}
}

class _Repo implements StaffRepository {
  _Repo({this.failures = 0});

  /// Tyle pierwszych skanów kończy się błędem.
  int failures;
  int scans = 0;

  @override
  Future<ScanResult> scan(String code) async {
    scans++;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (failures-- > 0) throw const AppFailure('Ten kod już wygasł. Zeskanuj nowy.');
    return const ScanResult(restaurant: 'REVE', member: 'Anna', startedNow: true, openedPanel: true);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Ekran główny: „Skanuj” otwiera aparat, a po odczycie pokazuje to samo okno co aplikacja.
Future<(_Camera, _Repo)> _open(WidgetTester tester, {int failures = 0}) async {
  final before = MobileScannerPlatform.instance;
  final camera = _Camera();
  final repo = _Repo(failures: failures);
  MobileScannerPlatform.instance = camera;
  addTearDown(() => MobileScannerPlatform.instance = before);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [staffRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(
        theme: AppTheme.build(AppPalette.dark),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  final result = await Navigator.push<ScanResult>(
                    context,
                    MaterialPageRoute(builder: (_) => const ScanScreen()),
                  );
                  if (result == null || !context.mounted) return;
                  await showMessageSheet(
                    context: context,
                    icon: AppIcons.checkCircle,
                    title: 'Zmiana rozpoczęta',
                    message: result.restaurant,
                  );
                },
                child: const Text('Skanuj'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Skanuj'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  return (camera, repo);
}

void main() {
  testWidgets('ten sam kod z kolejnych klatek nie zamyka ekranu głównego (czarny ekran na iPhonie)', (tester) async {
    final (camera, repo) = await _open(tester);
    expect(find.text('Zeskanuj kod'), findsOneWidget);

    // Sekunda obrazu z kodem w kadrze: skan, zamykanie aparatu i otwieranie okna.
    for (var i = 0; i < 60; i++) {
      camera.frame('table-praca:abc');
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();

    expect(find.text('Skanuj'), findsOneWidget, reason: 'ekran główny zostaje pod oknem');
    expect(find.text('Zmiana rozpoczęta'), findsOneWidget);
    expect(repo.scans, 1);
  });

  testWidgets('„Wstecz” w trakcie odczytu nie zamyka ekranu głównego', (tester) async {
    final (camera, repo) = await _open(tester);
    camera.frame('table-praca:abc');
    await tester.pump();
    Navigator.of(tester.element(find.byType(ScanScreen))).pop();
    await tester.pumpAndSettle();
    expect(repo.scans, 1);
    expect(find.text('Skanuj'), findsOneWidget);
  });

  testWidgets('błąd zostawia aparat otwarty, a następny kod działa', (tester) async {
    final (camera, repo) = await _open(tester, failures: 1);
    camera.frame('table-praca:stary');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Ten kod już wygasł. Zeskanuj nowy.'), findsOneWidget);

    // Ten sam, odrzucony kod w kadrze nie pyta bazy z każdą klatką.
    for (var i = 0; i < 20; i++) {
      camera.frame('table-praca:stary');
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(repo.scans, 1);

    camera.frame('table-praca:nowy');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(repo.scans, 2);
    expect(find.text('Zmiana rozpoczęta'), findsOneWidget);
  });
}
