; Instalator TableDev na Windows (Inno Setup 6), narzędzia zespołu Table.
; Buduje go GitHub Actions (.github/workflows/tabledev-windows-release.yml):
;   iscc /DAppVersion=0.2.0 /DSourceDir=<folder Release> /DOutputDir=<folder wyjścia> table_dev.iss
;
; Jak instalator panelu: folder użytkownika, bez uprawnień administratora, więc aktualizacja
; przy starcie TableDev instaluje się po cichu.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\build\installer"
#endif

[Setup]
; Stały identyfikator: każda nowa wersja nadpisuje poprzednią zamiast instalować się obok.
AppId={{2C6EBB6D-850C-4D53-AA88-2256DA55FD9C}
AppName=TableDev
AppVersion={#AppVersion}
AppVerName=TableDev {#AppVersion}
AppPublisher=Table
DefaultDirName={localappdata}\Programs\TableDev
DefaultGroupName=Table
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
OutputDir={#OutputDir}
OutputBaseFilename=TableDevSetup-{#AppVersion}
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\table_dev.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=force
RestartApplications=no

[Languages]
Name: "polish"; MessagesFile: "compiler:Languages\Polish.isl"

[Tasks]
Name: "desktopicon"; Description: "Skrót na pulpicie"; GroupDescription: "Skróty:"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\TableDev"; Filename: "{app}\table_dev.exe"
Name: "{userdesktop}\TableDev"; Filename: "{app}\table_dev.exe"; Tasks: desktopicon

[Run]
; Po instalacji, także cichej przy aktualizacji, TableDev uruchamia się sam.
Filename: "{app}\table_dev.exe"; Description: "Uruchom TableDev"; Flags: nowait postinstall
