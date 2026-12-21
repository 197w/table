import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_dev/updates.dart';
import 'package:table_panel/app/updater.dart';

const _release = PanelRelease(
  version: '0.3.0',
  url: 'https://example.test/TableDevSetup-0.3.0.exe',
  sha256: 'abc',
  notes: 'Zdalne sterowanie na bieżąco.',
);

void main() {
  test('TableDev aktualizuje się tylko z własnego folderu i z własnych wydań', () {
    expect(tableDevUpdater.releasesFolder, 'tabledev');
    expect(tableDevUpdater.setupName, 'TableDevSetup');
    expect(tableDevUpdater.installedAt(r'C:\Users\jan\AppData\Local\Programs\TableDev\table_dev.exe'), isTrue);
    expect(tableDevUpdater.installedAt(r'C:\Users\jan\AppData\Local\Programs\Table Panel\table_panel.exe'), isFalse);
    // Testy i TableDev z folderu projektu nigdy się nie podmieniają.
    expect(tableDevUpdater.enabled, isFalse);
  });

  testWidgets('aktualizacja przy starcie: postęp, a po błędzie ponowienie albo start bez aktualizacji', (tester) async {
    var attempts = 0;
    var skipped = false;
    await tester.pumpWidget(
      UpdatingApp(
        release: _release,
        onSkip: () => skipped = true,
        install: (release, {onProgress}) async {
          attempts++;
          onProgress?.call(0.5);
          throw const AppFailure('Nie udało się pobrać nowej wersji. Spróbuj później.');
        },
      ),
    );
    await tester.pump();
    expect(attempts, 1);
    expect(find.text('Aktualizacja się nie udała'), findsOneWidget);
    expect(find.text('Nie udało się pobrać nowej wersji. Spróbuj później.'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Spróbuj ponownie'));
    await tester.pump();
    expect(attempts, 2);
    await tester.tap(find.widgetWithText(TextButton, 'Uruchom bez aktualizacji'));
    expect(skipped, isTrue);
  });

  testWidgets('w trakcie pobierania: wersja, co nowego i pasek postępu', (tester) async {
    await tester.pumpWidget(
      UpdatingApp(
        release: _release,
        onSkip: () {},
        install: (release, {onProgress}) async => onProgress?.call(0.25),
      ),
    );
    await tester.pump();
    expect(find.text('Aktualizuję TableDev do wersji 0.3.0'), findsOneWidget);
    expect(find.text('Zdalne sterowanie na bieżąco.'), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, 0.25);
  });
}
