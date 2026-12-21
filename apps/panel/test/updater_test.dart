import 'package:flutter_test/flutter_test.dart';
import 'package:table_panel/app/updater.dart';

void main() {
  test('nowsza wersja jest rozpoznana po każdej części numeru', () {
    expect(PanelUpdater.isNewer('0.2.0', '0.1.0'), isTrue);
    expect(PanelUpdater.isNewer('0.1.1', '0.1.0'), isTrue);
    expect(PanelUpdater.isNewer('1.0.0', '0.9.9'), isTrue);
    expect(PanelUpdater.isNewer('0.10.0', '0.9.0'), isTrue);
  });

  test('ta sama albo starsza wersja nie jest aktualizacją', () {
    expect(PanelUpdater.isNewer('0.1.0', '0.1.0'), isFalse);
    expect(PanelUpdater.isNewer('0.1.0', '0.2.0'), isFalse);
    // Numer kompilacji po plusie nie zmienia wersji.
    expect(PanelUpdater.isNewer('0.1.0+7', '0.1.0+3'), isFalse);
  });

  test('panel uruchomiony z folderu projektu się nie aktualizuje', () {
    expect(PanelUpdater.enabled, isFalse);
  });

  test('każdy program rozpoznaje tylko swój folder instalacji', () {
    const dev = WindowsAppUpdater(installFolder: 'TableDev', releasesFolder: 'tabledev', setupName: 'TableDevSetup');
    const panelExe = r'C:\Users\jan\AppData\Local\Programs\Table Panel\table_panel.exe';
    const devExe = r'C:\Users\jan\AppData\Local\Programs\TableDev\table_dev.exe';
    expect(PanelUpdater.windows.installedAt(panelExe), isTrue);
    expect(PanelUpdater.windows.installedAt(devExe), isFalse);
    expect(dev.installedAt(devExe), isTrue);
    expect(dev.installedAt(panelExe), isFalse);
    // Wielkość liter w ścieżce Windowsa nie ma znaczenia.
    expect(dev.installedAt(r'C:\USERS\JAN\APPDATA\LOCAL\PROGRAMS\TABLEDEV\TABLE_DEV.EXE'), isTrue);
    // TableDev zbudowany w folderze projektu się nie podmienia.
    expect(dev.installedAt(r'C:\projects\table\apps\dev\build\windows\x64\runner\Release\table_dev.exe'), isFalse);
  });
}
