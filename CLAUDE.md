# Table

Rezerwacje stolików i ranking kuchni. Repozytorium ma cztery aplikacje Flutter i wspólne pakiety:

- `apps/guest`: aplikacja dla gości na telefony (Android i iOS), identyfikator `pl.table.app`.
- `apps/panel`: panel restauracji na komputery (Windows i macOS), identyfikator macOS `pl.table.panel`.
  Na tabletach pełny panel uruchamia Table for employees (`lib/tablet.dart`, `runPanelOnTablet`, od 10.2026):
  poziomo, dźwięki z pakietu (`AudioCache` z prefiksem `packages/table_panel/assets/`), pełny ekran przez
  `SystemChrome` (`setPanelFullscreen` w `app/platform.dart`), bez okna, powiadomień Windows i aktualizatora;
  zapis plików (eksport, PDF) tylko na komputerze (`panelOnDesktop`). Nigdy na telefony.
- `apps/staff`: Table for employees, aplikacja dla pracowników lokalu na telefony (Android `pl.table.table_staff`,
  iOS `pl.table.tableStaff`). Na tablecie (krótszy bok co najmniej 600 punktów, `isTabletScreen`) aplikacja zamiast
  siebie uruchamia pełny panel restauracji jak na komputerze (zależność `table_panel`, zadanie z Todoist: „na tabletach
  identycznie jak na komputerach”): konto lokalu, pracownicy kodem albo QR. Logowanie e-mailem jak w Table (0069; numer konta = numer u pracownika w panelu), skan wspólnego kodu QR z panelu
  zaczyna zmianę i loguje w panelu. Dolne menu: Zamówienia, Dostawy, Zeskanuj, Kalendarz (dawniej Grafik, 8.11.2026), Konto (dawniej Ustawienia).
  Kalendarz (`schedule_screen.dart`, `ScheduleScreen`) to miesiąc jak w Apple Calendar z grafikiem i wydarzeniami lokali:
  zielone pola to dni okna zgłaszania (0081: jedyny okres lokalu, na który pracownik zgłasza teraz dyspozycyjność;
  tydzień, 2 tygodnie albo miesiąc, `restaurants.schedule_period`, ustawia „Ustawienia lokalu”), zgłaszanie godzin na
  ten okres. „Moje godziny”, legenda, wiersz okna i „Zgłoś godziny na …” usunięte 9.11.2026 na prośbę: w zakładce
  jest tylko kalendarz i uwaga na tydzień.
  Napisy dolnego menu: 11 px, bez powiększania czcionki z ustawień telefonu (S23 ma 1,15), żeby się nie zawijały. Kelner nabija zamówienia (stoliki, menu, wysyłka na kuchnię, wydanie,
  zamknięcie rachunku; niewysłaną pozycję usuwa się przesunięciem w lewo, minus tylko zmniejsza ilość; w wyborze dań
  „Przejdź dalej” na dole wraca do rachunku stolika; zamknięcie z rabatem, zadatkiem, napiwkiem i podziałem), mój grafik
  (zgłaszanie godzin), mój kod do panelu. Każda aktualizacja na S23 i iPhone'a, tak jak aplikacja dla gości.
  Wygląd (10.2026) jak w aplikacji dla gości, z tymi samymi zasadami dostępności (skill ui-ux-pro-max); wspólne
  elementy w `apps/staff/lib/ui.dart`: `StaffColors` (niebieski, fioletowy i pomarańczowy stanów z kontrastem
  co najmniej 4,5:1 w obu motywach, zamiast stałych kolorów), `IconTile`, `StatTile`, `SectionHeader`,
  `CardsSkeleton`, `BottomActionBar`, `ContentWidth` (720 px na tablecie), `hm`, `hoursText`, `hoursSpoken`.
  „Zeskanuj”: powitanie ze stanem, karta lokalu (stan „W pracy” z ikoną, kafle „Ta zmiana” i „Ten tydzień”, kod do
  panelu), „Zeskanuj kod” na stałe na dole. Zamówienia: podsumowanie sali (otwarte rachunki, do wydania, do wysłania),
  kafle stolików z liczbami i ikonami (dzwonek = do wydania, samolocik = do wysłania), rachunek z grupami „Do wydania /
  Do wysłania / Na kuchni / Wydane” i podpowiedzią o przesuwaniu w lewo, niedostępne dania z chipem zamiast
  przezroczystości. Dostawy: etap kursu i „na 19:30” jako chipy, „Trasa” z pinezką i obrysem (pełny kolor ma tylko
  „Odebrałem” albo „Dostarczone”; trasy i wymuszona lokalizacja dostawcy niżej przy mapie dostawców), kolejka z „Wolny / W kursie”, kafle „Kursy” i „Gotówka”, pulsowanie stoi przy
  „Ogranicz ruch”. Kalendarz (jak Apple Calendar, 9.11.2026 według zrzutu i nagrania użytkownika): w pasku po lewej
  „‹ 2026” (natywna szklana pigułka ze strzałką i rokiem rysowanymi przez Fluttera, `GlassTextButton(icon:)`; znak
  symbolu SF w napisie UIKit dawał „?”; poza iOS 26 `_YearPill`),
  wraca do całego roku `_YearView` (12 małych miesięcy, dziś w kółku w kolorze aplikacji, dni okna na zielono, stuknięcie
  otwiera miesiąc, przesunięcie zmienia rok). Po prawej „Dzisiaj” i jedna szklana kapsuła (`GlassMenuCapsule`): po lewej widok z natywnym menu (ptaszek
  przy wybranym), po prawej „+” (nowe wydarzenie; bez uprawnienia sam widok, `GlassMenuButton`): Kompaktowy (kropki), Skumulowany (paski), Szczegóły (wysokie dni z etykietami godzin i wydarzeń,
  domyślny), Lista (mały miesiąc i wybrany dzień pod spodem); widok zapisany w telefonie (`staff_calendar_view`).
  Wszystko na Liquid Glass. Miesiąc ze strzałkami i przesuwaniem palcem,
  tyle tygodni, ile ma miesiąc, cienka kreska nad tygodniem (`_DayCell`: dziś w kolorze aplikacji (od 9.11.2026,
  wcześniej czerwone), w Szczegółach pod numerem godziny lokalu „12–22”, zielone pole = dzień okna
  zgłaszania bez zgłoszenia, kolory stanu z `_dayStatus`). Stuknięcie w dzień: zielony bez wydarzeń od razu otwiera
  zgłoszenie godzin, inny okno dnia (`_openDay`: karta godzin `_DayRow` i wydarzenia `CalendarEventTile`); w Liście
  pierwsze stuknięcie zaznacza, drugie otwiera. Godziny otwarcia lokalu z „Dane lokalu” (`opening_hours`,
  `staffOpeningHoursProvider`, `openingText`) w oknie dnia i pod wybranym dniem w Liście („Lokal otwarty: 12:00–22:00”).
  „Nowe wydarzenie”: od dnia do dnia (`_startDate`, `_endDate`) i od godziny do godziny albo cały dzień.
  Pod siatką uwaga na tydzień wybranego dnia. Zgłaszania na cały okres
  naraz już nie ma. Bez przygaszania przezroczystością.
  Ustawienia jak u gościa; Konto (10.11.2026, prośba użytkownika: motyw „jak w aplikacji dla klientów,
  identycznie posegregowany”, bez zbędnych opisów): karta konta, „Moje lokale” z kodami, osobna grupa „Motyw”
  (strona `ThemeSettingsScreen` z `package:table_core/settings_list.dart`, ta sama co w Table; po zmianie motywu
  aplikacja buduje się od nowa, więc Konto otwiera stronę z powrotem, `_themeOpen`; zmiana z `ThemeFade` jak w Table),
  grupa „Odśwież dane” i „Wyloguj się”. Wiersze z `settings_list.dart` (`SettingsGroup`, `SettingsRow`,
  `SettingsChoiceRow`, `SettingsSwitchRow`; osobna biblioteka, bo panel ma własne `SettingsRow`). Zakładka zostaje ta
  sama po zmianie motywu. Inwentaryzacja z telefonu tylko na zmianie (0084, przycisk tylko przy `job.working`).
  Dotknięcie poza polem tekstowym chowa klawiaturę na każdym ekranie (`TapToDismissKeyboard` w `ui.dart`,
  w `MaterialApp.builder`; 25.11.2026, prośba użytkownika: przy przebiegu auta i wyszukiwaniu składnika nie dało się
  zamknąć klawiatury). Tylko `Listener` z trafieniem w `TextFieldTapRegion` (`dismissKeyboardOutsideField`), bez
  rozpoznawania gestów: pierwsza wersja z `GestureDetector(onTap:)` nad aplikacją wstrzymywała rozstrzygnięcie dotyku
  do podniesienia palca i na iPhonie natywne dolne menu (UITabBar) przestało reagować na stuknięcia, działało tylko
  przesunięcie (26.11.2026; test `keyboard_odometer_test.dart`). Nie stawiać rozpoznawania gestów nad natywnymi
  kontrolkami. Pod pływającym dolnym menu iOS 26 (`extendBody`) listy zakładek mają u dołu dodane
  `MediaQuery.paddingOf(context).bottom` (9.11.2026: uwaga na tydzień chowała się pod menu). Podgląd ekranów: test
  golden poza repozytorium, jak przy panelu.
  „Zakończ zmianę” (31.10.2026, wzór od użytkownika: okno wyboru sposobu zamówienia z aplikacji McDonald's) otwiera
  okno od dołu (`showOptionSheet` w `table_core/src/option_sheet.dart`: karta na całą szerokość telefonu aż do
  dołu ekranu, zaokrąglona u góry, treść nad paskiem systemu (od 1.11.2026, prośba użytkownika; wcześniej karta
  odsunięta od krawędzi), okrągłe „Zamknij” w lewym górnym rogu, duży tytuł, opcje jako wiersze z ikoną i strzałką): „Zakończ w aplikacji”
  albo „Zeskanuj kod z panelu”; potem „Zmiana zakończona” z godzinami w tym samym oknie (`showMessageSheet`, też
  po zeskanowaniu kodu startu albo końca zmiany).
  Skanowanie (`scan_screen.dart`, 21.12.2026, zgłoszenie: „po zeskanowaniu wywala czarny ekran i trzeba zrestartować
  aplikację”): aparat oddaje ten sam kod z każdą klatką, więc odczytany kod liczy się raz, a ekran zamyka się tylko
  raz i tylko siebie; wcześniej kolejne odczyty zamykały też ekran główny pod spodem. Test: `test/scan_screen_test.dart`.
  Wszystkie okna w Table i Table for employees mają ten styl (od 31.10.2026, prośba użytkownika): wspólna ramka
  `TableSheet` w `option_sheet.dart`. Pytania przed działaniem to `showConfirmSheet` (np. „Odwołać rezerwację?”,
  „Wylogować się?”, „Dostarczone #12?”: jedna opcja z ikoną, zamknięcie = nie), wybór `showOptionSheet`, komunikat
  `showMessageSheet`, wpisanie tekstu `showTextSheet` (uwaga na tydzień), a większe okna z własną treścią (filtry,
  warianty dania, płatność kartą, zadatek, lista oczekujących, godziny w grafiku, zamknięcie rachunku, rabat, goście,
  oddanie kursu, zdjęcie dania, kółka godzin na telefonie) `showTableSheet`. Nie używać `showDialog`, `AlertDialog`
  ani gołego `showModalBottomSheet` w aplikacjach mobilnych. Panel na komputerze zostaje przy swoich oknach.
  Informacje od kierownika (0062, `announcements_screen.dart`): karta na „Zeskanuj” (nowe wyróżnione, najnowsza),
  lista z ostatnich 60 dni ze wszystkich lokali pracownika (`staff_announcements`, `announcementsProvider` co 2 min)
  i cała informacja; otwarcie oznacza ją jako przeczytaną (`staff_read_announcement`). Dyspozycyjność może trwać przez
  północ: koniec wcześniej niż początek to następny dzień („02:00+1”, „Do 02:00 następnego dnia”), odrzucane są tylko
  równe godziny.
- `apps/dev`: TableDev, narzędzie zespołu Table na komputery (Windows i macOS, identyfikator macOS `pl.table.dev`,
  od 10.12.2026), w wyglądzie panelu (zależność `table_panel`): lokale (wyszukiwarka, strona lokalu z danymi
  właściciela do zmiany i statystykami jak w panelu, zdalne sterowanie panelem lokalu, weryfikacja lokali
  i zamówienia Pro ze strony Table), zgłoszenia błędów i problemów ze wszystkich aplikacji, webhooki i tokeny API
  dla botów, pracownicy zespołu Table z hasłem tymczasowym i stanowiskami, statystyki całego Table (finanse
  i wszystkie lokale). Opis niżej w „TableDev i zgłoszenia błędów”.
- `packages/table_core`: wspólny motyw, czcionka Geist, ikony Phosphor, formatery, widżety i konfiguracja.
- `packages/table_glass`: wtyczka Flutter tylko na iOS (Swift, `TableGlassPlugin`, CocoaPods i Swift Package jak
  `table_car`): natywne przyciski Liquid Glass (`UIButton.Configuration.glass()`, iOS 26) w UIWindow nad widokiem
  Fluttera, bez widoków platformy. Używa jej `table_core` (`OverlayGlassButton`, „Zamknij” w oknach od dołu).
- `packages/table_car`: wtyczka Flutter tylko dla Table for employees: kurs dostawcy w Android Auto (Kotlin, Car App
  Library 1.8, kategoria POI) i CarPlay (Swift, scena `TableCarSceneDelegate`
  w Info.plist) oraz rozpoznanie podłączenia do auta (`TableCar.connection`: aplikacja sama przechodzi na „Dostawy”).
  Nowy wygląd od 28.12.2026 (prośba użytkownika: „zaktualizuj ui android auto i carplay”): teksty, ikony i kolory obu
  systemów układa jedno miejsce, `carViewOf` w `apps/staff/lib/car_view.dart` (test `car_view_test.dart`), a wtyczka
  tylko rysuje opis (`CarView`, `CarStop`, `CarRow`). Pierwszy ekran to najbliższa dostawa (kolejność `routeStops`):
  adres z uwagami, „#12 · na 19:30” z etapem, płatność („Pobierz 86,00 zł gotówką” na pomarańczowo, „Opłacone” na
  zielono), klient, na dole „Nawiguj” i „Zadzwoń”; przy kilku u góry „Wszystkie (3)” z listą i wejściem w każdą.
  Bez kursu miejsce w kolejce i dzisiejsze kursy, po dostarczeniu „Wracasz do lokalu” z „Nawiguj do lokalu”, po końcu
  zmiany i po wylogowaniu bez danych gości (`carViewOffShift`). Etap kursu zmienia się tylko w telefonie.
  Tytuł pierwszego ekranu jest stały („Dostawy”) i zawsze to ten sam szablon (Pane): Android Auto liczy nowy tytuł albo
  szablon jako krok kierowcy, a po piątym zamyka aplikację. Ikony: `python tool/generate_car_icons.py` (Phosphor
  duotone), w CarPlay symbole SF (tylko na liście, `CPInformationTemplate` nie ma ikon ani kolorów).
  CarPlay na iPhonie wymaga uprawnienia Apple (`com.apple.developer.carplay-driving-task`, płatne konto), więc
  uprawnienie jest tylko dla symulatora (`CODE_SIGN_ENTITLEMENTS[sdk=iphonesimulator*]` w `ios/Flutter/Debug.xcconfig`).
  Test: Android Auto w emulatorze DHU (telefon przez USB, tryb dewelopera Android Auto, „Nieznane źródła”),
  CarPlay w symulatorze Xcode (I/O → External Displays → CarPlay). Nie edytujemy `.pbxproj`.

Z użytkownikiem rozmawiamy po polsku. Teksty w aplikacjach i komentarze w kodzie też są po polsku.

## Stan na 17.09.2026

- Aplikacja zmieniła nazwę z „Rarytka” na „Table”. Repozytorium: github.com/197w/table (prywatne).
- Logo w `design/logo`: `table-1024px` (zielone) to ikona aplikacji dla gości, `table-b-1024px` (niebieskie) to ikona panelu,
  `tabledev-1024px` (pomarańczowe, od 23.12.2026; wcześniej domyślna ikona Fluttera) to ikona TableDev.
  Ikony gościa: `python tool/generate_icons.py`, potem w `apps/guest`: `dart run flutter_launcher_icons`.
  Ikony panelu na Windows i TableDev (Windows i macOS): `python tool/generate_desktop_icons.py` (rozmiary do
  512 px rysowane równo do pikseli, prawa strona to odbicie lewej; 23.12.2026, zgłoszenie: „prawa stópka od stolika jest
  grubsza niż lewa”, bo Windows sam zmniejszał ikonę 256 px). Ikony panelu na macOS: w `apps/panel`:
  `dart run flutter_launcher_icons`.
- **Aplikacja dla gości: każda aktualizacja na oba systemy:**
  - Android: Galaxy S23 podłączony do Windowsa.
  - iOS: iPhone 14 użytkownika przez MacBooka Air M2 (od 19.09.2026 na jego prośbę). Darmowe konto Apple,
    więc wersja na telefonie działa 7 dni od podpisu.
    Bez Maca (30.12.2026, prośba użytkownika o plik obu aplikacji): ręczny workflow „Pliki na iPhone'a”
    (`.github/workflows/ios-ipa.yml`) buduje `Table.ipa` i `Table-for-employees.ipa` bez podpisu, z konfiguracją
    z sekretów; pliki są tylko w artefaktach uruchomienia (14 dni). Podpisuje je i wgrywa Sideloadly na Windowsie
    kontem Apple użytkownika, więc limity są te same: 7 dni i 3 aplikacje.
  - Projekt Xcode gościa ma `DEVELOPMENT_TEAM = KHS3GJSPNL` (Personal Team użytkownika). Nie usuwać tej linii.
- **Panel restauracji: każda aktualizacja na oba systemy:** Windows na tym komputerze, macOS na MacBooku.
- Sesja Claude na Macu robi `git pull` i uruchamia aplikacje. Flutter na obu komputerach w wersji 3.47.4.
- Konto testowe panelu: `panel@table.test`, właściciel Pierogarni Na Mostku (Pro) i Gruzińskiej Chaty (Free).
  Drugie konto: `reve@table.test`, właściciel REVE Restaurant (Pro, Białystok, dane adresowe do uzupełnienia).
  Właściciele REVE z prawdziwymi kontami: `wiktorgodlewski977@gmail.com` (użytkownik) i
  `krystian.pryszczepko@gmail.com` (wspólnik). Konta zakłada użytkownik w Supabase (Authentication → Users),
  a do lokalu przypisujemy je wierszem w `restaurant_staff`.
  Hasła zna użytkownik. Nie zapisujemy ich w repozytorium i nie podajemy w rozmowie.

## Wydawanie panelu na Windows

- Wspólnik dostaje panel przez instalator i aktualizuje go automatycznie.
- Wydanie: tag `panel-vX.Y.Z` albo ręcznie workflow „Wydanie panelu na Windows” w GitHub Actions.
  Buduje instalator (Inno Setup, `apps/panel/windows/installer/table_panel.iss`) i wrzuca go z `latest.json`
  do publicznego katalogu `panel-releases/windows` w Supabase.
- Panel zainstalowany w `%LOCALAPPDATA%\Programs\Table Panel` sprawdza `latest.json` przy starcie
  (aktualizuje się od razu) i co 4 godziny (wiersz „Nowa wersja” w menu). Uruchomiony z folderu projektu
  nigdy się nie aktualizuje.
- Sekrety repozytorium: `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` i `SUPABASE_SERVICE_ROLE_KEY` (ten ostatni wpisuje użytkownik),
  `MAPBOX_TOKEN` (publiczny klucz Mapbox do mapy dostawców; dodany 14.11.2026 na prośbę użytkownika, ten sam co
  w env.json; bez niego mapa jest bez kafelków).
- Link do pierwszej instalacji: `<SUPABASE_URL>/storage/v1/object/public/panel-releases/windows/TablePanelSetup.exe`.
- W `panel-releases/windows` zostają tylko dwa najnowsze instalatory (16.12.2026, prośba użytkownika: „usuń poprzednie
  wersje aplikacji i zostaw ostatnie dwie najnowsze”, brakowało miejsca w Supabase; usunięte 0.2.0–0.59.0, 1,06 GB).
  Wydanie po publikacji samo kasuje starsze (`.github/scripts/prune-panel-releases.ps1`, Storage API kluczem
  serwisowym; baza nie pozwala usuwać plików SQL-em, trigger `storage.protect_delete`), a ręcznie robi to workflow
  „Sprzątanie wydań panelu” (z próbą bez kasowania). Wrócić da się więc najwyżej do poprzedniej wersji.

## Wydawanie TableDev na Windows

- Od 21.12.2026 (prośba użytkownika: instalator TableDev z linkiem do pobrania, jak dla panelu; powód: poprawka
  zdalnego sterowania siedzi w TableDev, więc musi trafić do każdego komputera zespołu). Tak samo jak panel:
  tag `tabledev-vX.Y.Z` albo ręcznie workflow „Wydanie TableDev na Windows”
  (`.github/workflows/tabledev-windows-release.yml`), instalator Inno Setup `apps/dev/windows/installer/table_dev.iss`
  (instalacja w `%LOCALAPPDATA%\Programs\TableDev`, bez administratora), pliki w tym samym publicznym zasobniku
  w folderze `panel-releases/tabledev` (`TableDevSetup-X.Y.Z.exe`, `TableDevSetup.exe`, `latest.json`), zostają dwa
  najnowsze (ten sam skrypt sprzątania z `FOLDER=tabledev`, `SETUP=TableDevSetup`).
- Link do pierwszej instalacji: `<SUPABASE_URL>/storage/v1/object/public/panel-releases/tabledev/TableDevSetup.exe`.
  Link jest publiczny jak link panelu; TableDev i tak wpuszcza tylko konta z `private.table_devs`.
- Zainstalowany TableDev sprawdza `latest.json` przy starcie (przed logowaniem, więc bez przerywania pracy i sesji
  czasu pracy) i od razu instaluje nową wersję (`apps/dev/lib/updates.dart`: `tableDevUpdater`, ekran `UpdatingApp`
  z „Spróbuj ponownie” i „Uruchom bez aktualizacji”). W trakcie pracy nie sprawdza (logowanie i tak jest tylko do
  zamknięcia). Wspólny kod aktualizacji panelu i TableDev: `WindowsAppUpdater` w `apps/panel/lib/app/updater.dart`
  (folder instalacji, folder wydań, nazwa instalatora; `PanelUpdater` to panel). TableDev zbudowany w folderze
  projektu nigdy się sam nie podmienia. Testy: `apps/dev/test/updates_test.dart`, `apps/panel/test/updater_test.dart`.
- Wydanie TableDev tylko na prośbę użytkownika, jak wydanie panelu.

## Uruchamianie

`env.json` leży w katalogu głównym repozytorium i nie trafia do Gita. Poza `SUPABASE_URL` i `SUPABASE_PUBLISHABLE_KEY`
ma `MAPBOX_TOKEN` (publiczny klucz „pk.…” z konta Mapbox użytkownika, do mapy dostawców w panelu; wpisany 14.11.2026
na prośbę użytkownika, na Macu trzeba go dopisać do env.json tak samo) oraz `MAPBOX_STYLE_DARK` / `MAPBOX_STYLE_LIGHT` (własne style z Mapbox Studio, domyślnie
`mapbox/dark-v11` i `mapbox/light-v11`).

```bash
cd apps/guest && flutter run -d <telefon albo symulator> --dart-define-from-file=../../env.json
cd apps/panel && flutter run -d windows --dart-define-from-file=../../env.json
cd apps/panel && flutter run -d macos --dart-define-from-file=../../env.json
cd apps/staff && flutter run -d <telefon> --dart-define-from-file=../../env.json
cd apps/dev && flutter run -d windows --dart-define-from-file=../../env.json
```

Windows wymaga Visual Studio Build Tools z modułem C++ i włączonego trybu dewelopera. macOS wymaga Xcode.
`flutter pub get` w dowolnym miejscu rozwiązuje zależności całego workspace (jeden `pubspec.lock` w katalogu głównym).

## Stos

- Flutter 3.47.4 / Dart 3.13, pub workspace. Importuj `package:material_ui/material_ui.dart`, nie `flutter/material`.
- go_router 18, flutter_riverpod 3 (Notifier), supabase_flutter 2 (`publishableKey`), shared_preferences
  (SharedPreferencesAsync), flutter_svg. Gość: geolocator, url_launcher, add_2_calendar, package_info_plus, http (adres dostawy w Mapbox, 0108).
  Panel: window_manager (minimalny rozmiar okna 1100×720), file_selector (logo, zdjęcia, zapis plików eksportu), pdf (eksport do PDF).
  Gość i pracownik: adaptive_platform_ui (Liquid Glass na iOS 26). Pracownik: image_picker (zdjęcia auta),
  geolocator (pozycja dostawcy na zmianie, od 24.11.2026, 0097).
  Panel: flutter_map i latlong2 (mapa dostawców na kafelkach Mapbox, od 14.11.2026). Mapy u gościa nie ma.
- Supabase: projekt `slcxxvcxheuxqajliuil` („Aplikacja”, eu-west-1). Migracje w `supabase/migrations`
  (0001–0131, wszystkie wdrożone). Funkcje Edge w `supabase/functions` (wdrażane przez MCP Supabase). Dane testowe: `supabase/seed.sql` (Białystok), `supabase/seed_krakow.sql` (Kraków)
  i `supabase/seed_panel.sql` (strefy i rozstawienie stolików), wszystkie wgrane.
- Nowa kolumna `restaurants` zmieniana wprost z panelu (`updateProfile`) potrzebuje `grant update (kolumna) on public.restaurants to authenticated`: tabela ma zgody tylko na wybrane kolumny (0012, 0041).
- Kody SMS w trybie testowym trafiają do tabeli `private.dev_sms_outbox` (hook `dev_send_sms_hook`).
  Gdy użytkownik napisze „kod”, podaj najnowszy `otp` z tej tabeli (jego numer kończy się na 098).
- Logowanie w Table i Table for employees (0069, `package:table_core/email_auth.dart`: `EmailAuthFlow`, `EmailAuth`,
  `AuthPending`, `AddEmailFlow`): rejestracja numer telefonu → e-mail → kod z e-maila → hasło, logowanie e-mail →
  kod z e-maila → (numer, gdy konto go nie ma) → hasło („Nie pamiętasz hasła?” ustawia nowe, bo e-mail jest już
  potwierdzony kodem). Kod to `signInWithOtp(email)` + `verifyOTP(type: email)`; sesja z kodu liczy się dopiero po
  haśle (`AuthPending`, router gościa i `main.dart` pracownika; wyjście z ekranu albo zamknięcie aplikacji przed hasłem
  wylogowuje, `AuthPending.restore` przy starcie). Numer konta w `profiles.phone` (48 i 9 cyfr, trigger
  `profiles_phone_check`, unikalny `profiles_phone_unique`; stare konta przepisane z `auth.users.phone`), czyta go
  `private.account_phone` (pracownik po numerze `private.my_members`, baza klientów `customer_key`, rezerwacje).
  `auth_signup_check` (bez logowania: `phone_taken` / `email_taken`), `account_status`, `account_set_phone`.
  Stare konta bez e-maila: „Konto bez e-maila? Zaloguj się kodem SMS” (bez zakładania nowych kont SMS-em),
  potem „Dodaj e-mail” w ustawieniach (`updateUser(email)` + `verifyOTP(type: emailChange)`). Zmiana numeru
  w Table: hasło i `account_set_phone`, bez SMS-a. E-maile wysyła na razie poczta Supabase (tylko adresy osób
  z zespołu projektu, kilka na godzinę); szablony „Confirm signup”, „Magic Link” i „Change Email Address” muszą
  mieć `{{ .Token }}` (ustawia użytkownik w Supabase → Authentication → Emails).

## Struktura

- `packages/table_core/lib/src`: `theme.dart` (`AppPalette`, `AppColors`, `AppTheme`), `theme_setting.dart`,
  `toasts.dart` (powiadomienia w stylu Table: `showMessage` z `tone`, `showError`, `Toasts`, `ToastHost` w
  `MaterialApp.builder` każdej aplikacji; komputer: prawy dolny róg, telefon: góra ekranu),
  `formatters.dart` (`Fmt`), `units.dart`, `env.dart`, `failure.dart` (`AppFailure`), `widgets.dart`
  (`PressScale`, `LoadingView`, `MessageView`, `ErrorView`, `Tag`, `DropdownPill`, `StatusChip` (stan: ikona i słowo),
  `ButtonPair` (dwa przyciski, przy dużej czcionce jeden pod drugim)...), `app_icons.dart`
  (`Glyph` zamiast `Icon`, stałe `AppIcons`, SVG w `assets/icons`, nowe: `npx better-icons get ph:<nazwa>`;
  każda ikona ma też wersję duotone w `assets/icons/duotone` (`ph:<nazwa>-duotone`, `AppIcons.x.duotone`):
  wybrane zakładki i dolne menu, powiadomienia, puste ekrany, kafle `IconBadge`). Własne ikony w stylu Phosphor
  (obrys 16 na 256, też w duotone): `cursor`, `corners-out`, `dining-table`, `wall` (pasek edytora sali),
  `circle-half-inset` (pierścień z wypełnioną prawą połową w środku jak w UniFi: motyw systemowy,
  `AppThemeSetting.system`, od 2.11.2026; wcześniej przełączniki `toggles` i monitor).
  Duotone `plus`, `minus` i `x` to te same kształty bez kwadratu w tle (4.11.2026: zielony „+” w Rezerwacjach,
  `GlowButton(primary)`, wyglądał jak kafelek; nie pobierać ich od nowa z better-icons). Tak samo duotone
  `clock-counter-clockwise` (Logi w pasku bocznym, 5.11.2026): bez zielonego koła w środku, sama linia.
  Tak samo duotone `arrows-clockwise` (kafel „Powracający” w Klientach, 8.11.2026): sam zielony obrys, bez tła.
  Duotone `chart-line-up` (Statystyki w TableDev, 20.12.2026, „ta ikonka jest zepsuta”): wypełnienie pod linią
  wykresu zamiast kwadratu w tle.
  Własne ikony do drukarek i edytora etykiet (6.11.2026, rysowane ręcznie w stylu Phosphor): `printer`, `text-t`,
  `text-b`, `text-align-left/center/right`, `line-segment`, `image`.
  Faktury mają `file-text`, bo ikona `invoice` z Phosphor ma znak dolara.
- `apps/guest/lib`: `app` (router, dolne menu, preferencje), `core` (mapy, lokalizacja), `data`, `features`
  (m.in. `ordering`: zamawianie z dostawą i na wynos).
  Odkrywaj (`features/discover`, nowy wygląd z 10.2026): powitanie na całą szerokość, wyszukiwarka
  „Szukaj lokali, dań albo kuchni” (`search_restaurants` od 0060 szuka też po kuchni i nazwach dań, `matched_dish`
  = „W menu: …”), kategorie kuchni z ilustracjami (od 27.11.2026, prośba użytkownika ze zrzutami kategorii z Uber Eats:
  „przy użyciu skilla higgsfield zmień wybór kuchni na coś w tym stylu, wszystkie kuchnie świata, ale tylko te z twojego
  miasta”): `CuisineArt` w `restaurant_cards.dart`, pliki `apps/guest/assets/cuisines/<klucz>.webp` (od 29.11.2026
  512 px, prośba: „wszystkie mają być w wysokiej rozdzielczości i PNG żeby nie było problemów”; od 30.11.2026
  bezstratny WebP, piksel w piksel jak PNG, 9 MB zamiast 13,6 MB, po pytaniu „da się zoptymalizować bez utraty wymiarów
  i jakości?” i wyborze „webp”; oxipng na PNG dawał tylko 2%, paleta 256 kolorów psuła gradienty; przezroczyste tło,
  54 kuchnie). Ilustracje z Higgsfield Nano Banana 2.1, trzy arkusze 4K (5 kolumn, ok. 700 px na
  potrawę) na jednolitym niebieskim tle (#1F4FFF), pocięte po barwie tła (białe talerze zostają całe, dziury jak oczka
  precla są przezroczyste, niebieskie odbicia przez szkło odbarwione); „Inna” to klosz, „Śródziemnomorska” butelka
  oliwy. Nowe konto Higgsfield na okresie próbnym generuje tylko przez łącznik MCP (`https://mcp.higgsfield.ai/mcp`),
  program `higgsfield` w terminalu zwraca wtedy `only_mcp_usage_on_trial_is_available`. Wcześniej (27.11.2026)
  Z Image, arkusze 4×4 na szarym tle, 192 px, potem 384 px WebP; szare obwódki, plamy cienia i ucięte potrawy były
  powodem zgłoszenia „zdjęcia wyboru kuchni są w słabej jakości”), ilustracja 68 px bez ramki, wybrana na kole w kolorze akcentu, „Wszystkie” jako ikona w kole;
  pokazane są tylko kuchnie lokali w oglądanym mieście albo w pobliżu (`cuisinesProvider`), w kolejności listy.
  Lista kuchni świata jest jedna w `table_core/src/cuisines.dart` (`cuisineNames`: klucz w `restaurants.cuisine`
  i nazwa, alfabetycznie po polsku, „Inna” na końcu; `cuisineLabel`, `cuisinePhrase` „kuchnia polska” / „kawiarnia”,
  `cuisineOrder`); używa jej też panel (wybór w „Dane lokalu” i przy zakładaniu lokalu). Nowa kuchnia potrzebuje
  ilustracji (bez niej pokazuje się „Inna”). Karta lokalu bez banneru ma ilustrację kuchni zamiast ikony,
  w rzędzie filtrów „W pobliżu” albo miasto, „Filtry” (okno: ceny, ocena, odległość, rezerwacja w aplikacji, dostawa,
  na wynos; licznik „Pokaż N lokali”),
  „Sortuj” (Polecane / Najlepsza kuchnia / Najbliżej) i szybkie filtry, liczba lokali i przełącznik widoku
  (`DiscoverLayout`: karty ze zdjęciem albo zwarte wiersze, zapamiętany). Karta: banner 16:9 na całą szerokość
  (`restaurants.cover_url` z „Dane lokalu” w panelu, inaczej pierwsze zdjęcie dania, inaczej karta w kolorze kuchni
  z ilustracją, `RestaurantCover`), nazwa i szczegóły pod zdjęciem. Banner na stronie lokalu też zawsze 16:9 z
  prawdziwej szerokości strony (`SliverLayoutBuilder`; na tablecie strona ma 820 punktów, wcześniej wysokość liczona
  z szerokości ekranu ucinała banner), więc plik 1920 × 1080 widać na każdym urządzeniu w całości, tylko mniejszy.
  Zdjęcia dań kwadratowe (miniatury w menu i koszyku, pasek dań na stronie lokalu od 27.11.2026 1:1 zamiast 4:3,
  powiększenie najwyżej 600 punktów i całe zdjęcie, bo starsze nie są kwadratowe). Górna karta przy „Polecane” ma „Najlepsze
  dopasowanie” (`bestMatch`: ocena, odległość, kuchnie lokali z rezerwacji i zamówień gościa). Filtry z okna działają
  na gotowej liście (`applyDiscoverFilter`, `discoverResultsProvider`). To samo zdjęcie jest na górze strony lokalu.
  Dostępność (zasady skilla ui-ux-pro-max): pola dotyku co najmniej 48 dp (`DropdownPill.tapHeight`, pigułki 40 px
  w rzędzie 48), karta czytana jako jedno zdanie (`restaurantSemantics`), bez rezerwacji w aplikacji ikona telefonu
  (nie tylko szary kolor), rzędy rosną z czcionką systemu, nazwy kuchni bez ucinania, „Ogranicz ruch” wyłącza
  animacje, szkielety kart przy ładowaniu, zdjęcia dekodowane w rozmiarze karty (`cacheWidth`), tablet: dwie kolumny.
  Strona lokalu (`features/restaurant/restaurant_screen.dart`, w tym samym stylu): zdjęcie na całą szerokość chowa się
  przy przewijaniu w pasek z nazwą (`SliverAppBar`, przyciemnienie u góry pod przycisk „Wróć”), pod nim logo, nazwa,
  ocena, „Otwarte do 22:00” / „Zamknięte · otwiera jutro o 12:00” (`RestaurantDetail.openStatusAt`), adres do mapy,
  szybkie akcje Menu / Zadzwoń / Mapa / Opinie, cechy (rezerwacja, dostawa z opłatą, na wynos, zadatek), opis z „Pokaż
  więcej” tylko gdy się nie mieści, pasek dań (najpierw ze zdjęciem), oceny z dużą liczbą, godziny z „DZIŚ”, trzy
  opinie i „Pokaż wszystkie”. Na dole jedno główne działanie „Zarezerwuj stolik” (Free: „Zadzwoń”), obok „Zamów”;
  przy dużej czcionce jeden pod drugim. Menu: pasek działów podświetla dział widoczny u góry listy.
  Pozostałe zakładki w tym samym stylu (te same zasady dostępności): „Moje” → Rezerwacje ma sekcje Najbliższa
  (duża karta: kafelek z datą `DateTile`, „Jutro, 19:00” z `relativeVisit`, stan z ikoną `StatusChip`
  i `reservationStatus`, okazja, Odwołaj / Zadzwoń), Lista oczekujących, Nadchodzące i Archiwum („Oceń wizytę”);
  `DateTile`, `relativeVisit` i `reservationStatus` w `features/reservations/booking_widgets.dart`, `StatusChip`
  i `ButtonPair` w `table_core`. „Moje” → Zamówienia: „W trakcie” i „Zakończone”,
  wiersz z kafelkiem rodzaju (dostawa / odbiór), numerem, kwotą i etapem z ikoną; szkielety zamiast kółka ładowania.
  Konto → Polubione (0063, `features/likes/likes.dart`, od 10.2026 w Koncie pod kafelkiem konta jako jeden z dwóch kafelków obok siebie, `_AccountTile`, `LikedScreen`): serce na karcie lokalu w Odkrywaj (osobny przycisk nad
  kartą, poza jej opisem dla czytnika) i w pasku strony lokalu (`LikeButton`), w zwartych wierszach tylko znak
  polubienia (`LikedMark`); lista polubionych jako karty, ostatnio polubione pierwsze (`guest_liked_restaurants`,
  `likedRestaurantsProvider`). Polubienie od razu na ekranie (`LikedIdsNotifier`, przy błędzie wraca), w bazie
  `guest_set_like`; bez konta toast z „Zaloguj się”. Tabela `restaurant_likes` (gość czyta tylko swoje, lokal widzi
  same liczby w statystykach).
  Konto → Kody (0066, `features/codes/codes.dart`, `CodesScreen`): kody od lokali za zakończoną rezerwację albo zweryfikowaną opinię
  (zasady lokalu `guest_code_rules`, event `reservation`/`review`; triggery `reservations_guest_code`,
  `reviews_guest_code`, `private.issue_guest_code`). Kod jest osobisty, nie do udostępniania: widać go dopiero po
  „Aktywuj” (`guest_activate_code`), wtedy dostaje nowy tekst `T-XXXXXX` ważny 15 minut do pokazania kelnerowi
  (odliczanie na karcie; ponowna aktywacja w tym czasie daje ten sam kod). Kelner wpisuje go przy rachunku
  (`panel_order_set_discount` sprawdza najpierw `guest_codes`, `orders.guest_code_id`), zamknięcie oznacza go jako
  użyty (`orders_guest_code_used`). Od 0116 gość może go też wpisać w koszyku. Lista: `guest_my_codes`. Panel: Kody rabatowe → „Kody dla gości z aplikacji”
  (`guest_code_rules.dart`, `panel_guest_code_rules`, `panel_save_guest_code_rule`).
  Konto → „Adresy dostawy” (0065, drugi adres i domyślny od 0083, 10.11.2026; `features/settings/address_screen.dart`:
  lista `AddressScreen` na `/ustawienia/adres` i edycja `AddressEditScreen` na `/ustawienia/adres/1` albo `/2`): najwyżej
  dwa adresy (ulica, numer domu/lokalu, opis budynku i kod do wejścia opcjonalnie, miasto, kod pocztowy;
  `profiles.address_*` i `address2_*`, `SavedAddress`, `Repository.updateAddress(slot:)`) i „Domyślny adres”
  (`profiles.address_default` 1 albo 2, `setDefaultAddress`, `Profile.defaultAddress`). Koszyk dostawy uzupełnia się
  z domyślnego, a przy dwóch adresach nad polami jest wybór (`_fillAddress`; opis budynku i kod wejścia trafiają do
  uwag do adresu). Lokal widzi domyślny w Bazie klientów nad notatkami („Adres z aplikacji Table”,
  `panel_customer_app_address`). W Koncie „Ogólne”, „Motyw”, „Powiadomienia” i reszta to wspólne wiersze
  z `package:table_core/settings_list.dart`; wybór bez ikony (język, jednostki) zaczyna się przy lewej krawędzi,
  z kreską od napisu (`dividerIndent: 14`); w „Powiadomienia” przy „Nowości w Table” bez opisów (10.11.2026).
  Lista Konta kończy się nad pływającym dolnym menu (menu zasłaniało „Zaawansowane”). Na stronie lokalu „Zamów”
  w kolorach odwrotnych do tła: w ciemnym motywie białe z czarnym napisem, w jasnym czarne z białym (`_orderColors`).
  Opinie (0082, 10.11.2026): zweryfikowana tylko przez 48 godzin po wizycie z rezerwacji (`ends_at`), dostawie albo
  odbiorze (`delivered_at`; `verification = 'order'`, `reviews.order_id`, „Oceń zamówienie do …” w szczegółach
  zamówienia, `my_reviewed_orders`); później `submit_review` zapisuje opinię jako niezweryfikowaną bez powiązania.
  „Oceń wizytę do …” tylko w tym oknie (`reviewWindow` w `models.dart` = `private.review_window`). Rezerwacja
  telefoniczna wpisana w panelu z numerem gościa (bez konta) należy do konta Table z tym samym numerem
  (`private.guest_owns_reservation`, ostatnie 9 cyfr): „Moje” → Rezerwacje czyta `guest_my_reservations` (z `by_phone`),
  szczegóły `reservation_details` też dla niej (bez wiadomości, diety i odwołania w aplikacji, wiersz „Rezerwacja:
  przez telefon”), opinia o niej jest zweryfikowana w tych samych 48 godzinach. Numer konta nie jest potwierdzany SMS-em,
  więc ktoś, kto wpisze cudzy numer, zobaczy telefoniczne rezerwacje tego numeru (powiedziane użytkownikowi).
  Stan otwarcia na kafelkach lokali (0064, `search_restaurants` i `guest_liked_restaurants` zwracają `hours`):
  `openingStatus` w `models.dart` („Otwarte do 22:00”, „Wkrótce zamknięcie – 22:00” i „Wkrótce otwarcie – 12:00”
  na godzinę przed, „Zamknięte · otwiera …”), `OpenStatusLine` w `restaurant_cards.dart`.
  Tablet (10.2026): przy szerokości od 840 punktów menu z boku (`NavigationRail` w `shell.dart`, poza iOS 26 z natywnym
  paskiem), a ekrany z treścią (lokal, menu, rezerwacja, koszyk, zamówienie, ustawienia, logowanie) mają szerokość
  do 820 punktów na środku (`TabletWidth` w `app/tablet_width.dart`, owija trasy w `app.dart`).
  Dolne menu Table: Odkrywaj, Rezerwacje („Moje”: rezerwacje i zamówienia), Konto (dawniej Ustawienia; pod kafelkiem
  konta dwa kafelki obok siebie: Polubione z liczbą lokali i Kody z liczbą do wykorzystania, 8.11.2026).
  Liquid Glass (wspólny moduł `table_core/src/liquid_glass.dart`, eksportowany z `table_core`), tylko iOS 26 i nowszy
  (iPhone 14 użytkownika ma iOS 27; `PlatformInfo.isIOS26OrHigher` to „co najmniej 26”). Od 9.11.2026 (prośba: „ma
  wyglądać tak jak dolne menu”) natywne są też: przełącznik kart i listy w Odkrywaj (`GlassSegmentedIcons`, natywny
  UISegmentedControl z symbolami SF i kolorami podanymi wprost, bo przy jasnym trybie telefonu i ciemnej aplikacji
  wybrany segment był biały z białą ikoną) i przyciski w pasku Kalendarza pracownika (`GlassTextButton`,
  `GlassMenuCapsule`, `GlassMenuButton`), serca na kartach w Odkrywaj (`LikeButton(nativeGlass: true)`, od
  9.11.2026). Zostają natywne także pod otwartym oknem (podmiana na szkło Fluttera wyglądała, jakby przyciski w tle
  „dziwnie się zmieniały”). „Zamknij” w oknie od dołu (`_SheetClose` w `option_sheet.dart`) to prawdziwy przycisk
  Liquid Glass, ale NIE widok platformy: `OverlayGlassButton` (`overlay_glass_button.dart`) pokazuje przycisk UIKit
  w oknie aplikacji nad widokiem Fluttera przez wtyczkę `packages/table_glass` (kanał `pl.table.glass`: `show` z
  położeniem w punktach, `move`, `hide`, `remove`, `reset`; stuknięcie wraca jako `pressed`). Flutter go nie składa
  i nie przechwytuje jego dotyku. Natywny jest cały czas (prośba użytkownika 9.11.2026: „non stop ma być liquid
  glass”, bez podmiany na szkło Fluttera w ruchu): od pierwszej klatki okna, a po każdej klatce, w której jego
  miejsce się ruszyło (wjazd, zjazd, przeciąganie, klawiatura), dostaje nowe położenie (`move`). Szkło Fluttera
  (`GlassSurface`) tylko pod drugim oknem (natywny leżałby nad nim) i gdy natywnego nie da się pokazać.
  Test: `apps/staff/test/sheet_close_test.dart`.
  Powód (9.11.2026): natywny widok platformy (`AdaptiveButton`) w oknie od dołu blokował na iPhonie całe okno, nie
  dało się nic wpisać ani stuknąć (trzy próby: od pierwszej klatki, dopiero po wjechaniu okna, bez zaokrąglonego
  przycięcia karty), a w przykrytym oknie dawał puste kółka godzin (1.11.2026). Symulator iOS 27 tego nie odtwarza.
  Nie wstawiać widoków platformy (`AdaptiveButton`, `UiKitView`) do okien od dołu.
  Kolor zaznaczenia w szkle (dolne menu, przełącznik) to firmowy zielony `accentFill` w obu motywach. Natywne szkło bierze
  jasność z `MediaQuery.platformBrightness`, więc obie aplikacje w `MaterialApp.builder` podają tam jasność motywu
  aplikacji (jasny motyw przy ciemnym telefonie miał ciemne szkło). Okna od dołu (`TableSheet`): tło karty sięga
  pod klawiaturę (bez czarnych rogów przy zaokrąglonej klawiaturze iOS 26), stuknięcie obok pola i przeciągnięcie
  chowają klawiaturę, pola jednowierszowe mają „Gotowe”.
  Natywne kontrolki UIKit tylko tam, gdzie stoją w miejscu i nic z Fluttera ich nie przykrywa: dolne menu
  (`NativeGlassTabBar`, natywny UITabBar), „Wstecz” i „Zamknij” w każdym pasku u góry
  (`AppBar(leading: glassLeading(context))`; poza iOS 26 null, czyli zwykły przycisk), „Wróć” i serce w pasku strony
  lokalu. Reszta to szkło rysowane przez Fluttera
  w tym samym stylu (`GlassSurface`: półprzezroczysta warstwa, jasna krawędź, cień; `frosted` gęstsze na zdjęciu,
  `blur` z rozmyciem nad przewijaną treścią; filtry w Odkrywaj, czyli pigułki i `DropdownPill` „Gdzie szukać” /
  „Sortuj”, wróciły 8.11.2026 na prośbę do wyglądu sprzed Liquid Glass i nie są na szkle): serca na kartach
  (`LikeButton(glass: true)`, od 9.11.2026 przejrzyste szkło z prawdziwym rozmyciem i nasyceniem zdjęcia pod spodem,
  `GlassIconButton(blur: true)`), „Zarezerwuj stolik”, „Zadzwoń, żeby zarezerwować” i „Zamów” (z rozmyciem, bez paska
  pod spodem), u kelnera filtry działów menu, „Zamknij” w oknie od dołu pod drugim oknem
  (wyżej: `OverlayGlassButton`). Powód (31.10.2026, „aplikacje są zlagowane”): we Flutterze 3.47 na iOS
  każda klatka z natywnym widokiem czeka na wątek główny, a każdy napis Fluttera na natywnym szkle to osobna warstwa
  wielkości ekranu rysowana w każdej klatce; kilkanaście pigułek i serc w przewijanej liście zacinało obie aplikacje.
  Nie dodawać natywnych kontrolek powtarzanych w wierszach i kartach list ani pod treścią Fluttera (pojedynczy
  przełącznik nad listą jest natywny). Wybrane: kolor akcentu z treścią
  `AppColors.onAccent`. Natywny przycisk nie zmienia stylu po utworzeniu, więc klucz zawiera stan. Natywny pasek
  chowa się, gdy nad zakładką jest inny ekran. Android zostaje przy Material. Dolne menu nie ma podpowiedzi po przytrzymaniu (`NavigationDestination(tooltip: '')`); podpowiedzi są
  tylko w lewym pasku panelu. Sprawdzić da się tylko na iPhonie z iOS 26 (Xcode 26).
  Szczegóły rezerwacji: kafelek z datą i stan na górze. Konto: przy „Ogólne” i „Motyw” widać bieżący wybór,
  wiersze co najmniej 56 px, nazwy w dwóch liniach zamiast ucinania. Pary przycisków przy dużej czcionce
  (`textScaler.scale(16) > 20`) stają jeden pod drugim. `textDisabled` (kontrast ok. 3:1) tylko na ozdoby,
  tekst i ikony z informacją w `textMuted`.
- `apps/staff/lib`: `data.dart` (repozytorium i providery), `orders_data.dart`, `login_screen.dart`, `home_screen.dart`,
  `scan_screen.dart`, `schedule_screen.dart`, `settings_screen.dart`, `shell.dart`, `waiter_screens.dart`,
  `deliveries_data.dart`, `deliveries_screen.dart`, `ui.dart` (kolory stanów i wspólne elementy wyglądu)
  (mobile_scanner). Podpis iOS: `DEVELOPMENT_TEAM` w `ios/Flutter/*.xcconfig`, nie w pbxproj.
- `apps/panel/lib`: `app` (router, `shell.dart` z górnym i bocznym paskiem, `sections.dart` z grupami zakładek,
  motyw na komputer), `data` (modele, `PanelRepository`, providery), `features` (auth, onboarding, kiosk,
  reservations, orders, deliveries, fleet, kitchen, serving, floor, menu, inventory, profile (też „Ustawienia lokalu”),
  customers, reviews, staff (też statystyki zespołu), stats),
  `shared/panel_widgets.dart`.

## Panel restauracji

- Logowanie e-mailem i hasłem. Obowiązkowe 2FA dodajemy przed wydaniem.
- Układ jak w UniFi (`shell.dart`, `sections.dart`, 0.11.0). Górny pasek: w lewym rogu sam biały stół ze znaku Table,
  bez tła i bez napisu (`TableMark` z ekranu logowania, na środku nad ikonami bocznego paska; od 0.27.0 na prośbę
  użytkownika, wcześniej był tu lokal), grupy zakładek (`PanelSection`, `_SectionTab`: same ikony bez ramek, wybrana w kolorze akcentu z nazwą;
  `MouseRegion` jest zawsze na zewnątrz, bo gdy po wybraniu znikał razem z podpowiedzią, ikona, np. Kuchnia, zostawała
  jaśniejsza bez myszy, 22.12.2026):
  Rezerwacje (Rezerwacje), Zamówienia (Zamówienia, Historia zamówień `/historia`, Kompletowanie `/wydanie`,
  Odbiór `/odbior`, Faktury `/faktury` od 23.12.2026), Kuchnia (Kuchnia), Dostawy (Dostawy, Mapa `/mapa` od 14.11.2026, Flota),
  Pracownicy (Pracownicy: Zespół i Stanowiska, Grafik `/grafik`, Statystyki zespołu `/zespol`, Informacje dla
  pracowników `/informacje`),
  Baza klientów (Klienci `/klienci`, Opinie),
  Management (Podsumowanie dnia `/podsumowanie`, Kalendarz `/kalendarz`, Niezamknięte zamówienia `/niezamkniete`, Godziny pracy `/godziny` (od 24.11.2026 w układzie jak Pracownicy: panel z przełącznikiem Miesiąc / Tydzień, wyszukiwaniem, okresem, „Dopisz zmianę” i filtrami Pracownik i Zmiany, po prawej tabela godzin),
  Menu, Inwentaryzacja, Statystyki,
  Kody rabatowe `/rabaty`, Eksport `/eksport`);
  Kropki nowości (`tabNewsProvider`, `TabNews`, `_NewsDot`): nowa rezerwacja z aplikacji, nowe zamówienie na dostawę
  albo odbiór, nowe danie do wydania; kropka na zakładce i jej grupie znika po wejściu do zakładki.
  „Table” na środku (szary napis, od 1400 px szerokości; zostaje, użytkownik go nie zmieniał). Po prawej nowa
  wersja, odliczanie do wylogowania, motyw (systemowy: pierścień z połową `AppIcons.circleHalfInset` jak w UniFi, od 2.11.2026; wcześniej przełączniki i monitor), obok niego ikona „Wyloguj”
  (gdy ktoś jest zalogowany, od 0.21.0), kółko pracownika (inicjały; menu: kod pracownika, „Zakończ zmianę”,
  „Wejdź na zmianę”, e-mail i wersja, wylogowanie konta restauracji), a w samym prawym rogu lokal
  (`_RestaurantSwitcher`: logo, kropka połączenia na żywo, plan; strzałka i lista tylko przy kilku lokalach konta).
  Kropka na „Informacje dla pracowników”, dopóki zalogowany pracownik ma nieprzeczytane informacje.
  Wąski pasek boczny: zakładki wybranej grupy (same ikony bez ramek, 30 px, nazwy w podpowiedziach po prawej, `tooltipOnRight`), na dole Ustawienia lokalu
  (`/ustawienia`), Drukarki i terminal (`/drukarki`, od 6.11.2026), pod nimi Logi (`/logi`, od 31.10.2026) i Edycja sali (`placeTabs`; „Dane lokalu” od 9.12.2026 w Ustawieniach lokalu → Lokal). Grupa i zakładki według uprawnień zalogowanego pracownika;
  ostatnia grupa zostaje wybrana na stronach lokalu (`panelSectionProvider`). Bez hamburgera i bez paska nad zakładką.
  Pod nagłówkiem zakładki (`PageHeader`) i pod paskiem Kuchni i Kompletowania nie ma linii (31.10.2026, prośba
  użytkownika): treść zaczyna się zaraz pod zakładkami.
  Ikony bez tła (1.11.2026, prośba użytkownika): przycisk z ikoną (`IconButton`, motyw w `panel_theme.dart`) to sama
  ikona bez tła, obwódki i podświetlenia po kliknięciu, najechana jaśnieje (w przyciskach nie ustawiamy koloru ikony,
  żeby działało); kosz to zawsze `DeleteButton` (czerwony, wyłączony bladoczerwony, od 4.11.2026, bo szary wyłączony kosz przy
  jedynym terminalu w Podsumowaniu dnia wyglądał na nieczerwony; w notatkach na środku wysokości); `GlowButton` w nagłówkach też sama ikona (główna akcja w kolorze akcentu, duotone); `IconBadge`
  w kaflach liczb i nagłówkach kart to kolorowa ikona bez kostki; `IconTabs` bez pigułki: wybrana ikona w kolorze
  akcentu z nazwą obok, jak grupy w górnym pasku. Jedna wysokość kontrolek 40 px (`PanelTheme.controlHeight`):
  przyciski wszystkich rodzajów, przyciski z ikoną, pola w jednej linii (padding 8 + 24 + 8), ikony w polach,
  `PanelPill`; bez powiększania pola dotyku do 48 px (`materialTapTargetSize: shrinkWrap`). Wyjątki: duże przyciski
  dotykowe Kompletowania (48) i małe przyciski tekstowe w wierszach (32).
- Widoczność lokalu w aplikacji dla klientów (0096, 24.11.2026, prośba użytkownika): od 27.11.2026 pierwsza karta
  „Widoczność w aplikacji” na górze „Dane lokalu” (prośba: „przenieś do Dane lokalu”; wcześniej w Ustawieniach
  lokalu; `RestaurantVisibilityCard`; od 9.12.2026 „Dane lokalu” to kategoria „Lokal” w Ustawieniach lokalu), przełącznik `restaurants.listed` przez
  `panel_set_listed` (kierownik albo właściciel). Wyłączenie pyta o potwierdzenie; wyłączony lokal znika dla gości
  (wyszukiwarka, strona lokalu, rezerwacje, zamówienia), złożone rezerwacje i zamówienia zostają, obsługa dalej go
  widzi. Włączyć można tylko lokal już zweryfikowany przez Table (`first_listed_at`, ustawiane triggerem przy
  pierwszym `listed = true`; nowy lokal czeka na weryfikację ręcznie jak dotąd) i tylko z bannerem (0099, 27.11.2026,
  prośba: „restauracja może włączyć widoczność tylko, kiedy w Dane lokalu jest ustawiony banner”; trigger
  `restaurants_listed_cover` na zmianie `listed` albo `cover_url`: bez banneru nie włączy, widoczny lokal nie usunie
  banneru, tylko go zmieni; panel wyłącza przełącznik z „dodaj najpierw banner poniżej” i chowa „Usuń” przy
  widocznym lokalu). Lokale widoczne bez banneru sprzed 0099 (dane testowe w Białymstoku i Krakowie) zostają
  widoczne, dopóki ich ktoś nie ukryje; wpisy z plików seed (insert) nie są sprawdzane.
- Obrazy z panelu mają jeden stały rozmiar (27.11.2026, prośba użytkownika: „w opisach dokładne rozmiary, jeden
  rozmiar, najlepiej dla urządzenia, gdzie obraz jest największy; na mniejszych skalowany”; `shared/menu_photo.dart`:
  `ImageSpec`, `pickImage`, `PickedImage`, `imageNote`): panel przycina plik od środka do proporcji i zmienia rozmiar
  dokładnie na banner 1920 × 1080 px (16:9; strona lokalu na tablecie 820 punktów × 2 px ≈ 1640 px, telefon do
  440 × 3 = 1320 px) albo zdjęcie dania 1200 × 1200 px (kwadrat; powiększenie w menu do 600 punktów × 2), JPG 82.
  Wymiary stoją w opisie przy wgrywaniu, a powiadomienie po zapisie mówi, gdy plik został przycięty albo był mniejszy
  (może być nieostry). Logo lokalu nie da się już wgrać ani usunąć (27.11.2026, prośba: „usuń możliwość dodania
  logo”; karta Logo i `uploadLogo` usunięte); istniejące `logo_url` (tylko REVE) dalej się wyświetla tam, gdzie
  dotąd (lista i strona lokalu, przełącznik lokalu w panelu, etykiety). Bez logo panel pokazuje inicjały, a Table
  nic (04.12.2026, prośba użytkownika: „usuń logo w postaci pierwszej litery nazwy, przesuń te rzeczy w lewo”):
  strona lokalu, karta w Odkrywaj i Kody pokazują `RestaurantLogo` tylko przy `logo_url`. Banner leży
  w zasobniku `restaurant-logos` (`PanelRepository.coverBucket`).
- Godziny otwarcia po północy (0095, 24.11.2026, prośba użytkownika „dalej nie da się ustawić godziny zamknięcia
  lokalu po północy”): zamknięcie nie później niż otwarcie (12:00–02:00) to zamknięcie następnego dnia, w edytorze
  godzin i w dniach wyjątkowych z podpisem „następnego dnia” (`closesNextDay`); zamknięcie o 24:00 to północ jak
  dotąd. Baza: `opening_hours` i `opening_exceptions` mają `closes <> opens`, `private.open_window(lokal, dzień)`
  daje początek i koniec okna jako chwile lokalne (koniec po północy), a na nim liczą `available_slots` (wolne
  godziny stolika sięgają przez północ), `book_table` (wizyta po północy należy do okna poprzedniego dnia),
  `private.check_scheduled` (zamówienie na godzinę; liczy też dni wyjątkowe) i panel
  (`reservationFitsHours`, kolizje rezerwacji po zmianie godzin). Aplikacja gościa: `openingStatus` (otwarte także
  w nocnej końcówce), `orderSlots` (godziny po północy następnego dnia); lista oczekujących sięga do północy.
- Ustawienia lokalu (`/ustawienia`, `SettingsScreen` w `features/profile/profile_screen.dart`; od 9.12.2026, prośba
  użytkownika: „zmień UI Ustawienia, posegreguj je dokładnie, dodaj przyciski np. Dostawy i w nim są wszystkie
  ustawienia” oraz „Dane lokalu przenieś do Ustawienia”) w układzie jak Pracownicy: po lewej `SidePanel`
  z wyszukiwaniem („Szukaj ustawienia”, bez polskich znaków, `SettingsCategory.match` po nazwie i słowach
  kluczowych) i przyciskami kategorii (`SettingsCategory` w `settings_categories.dart`, adres
  `/ustawienia?kategoria=<slug>`, `PanelRoutes.settingsCategory`, ostatnio otwarta w `settingsCategoryProvider`):
  Lokal (`lokal`: widoczność w aplikacji, banner, „Dane lokalu” z kuchnią, opisem i poziomem cen, dane właściciela),
  Godziny otwarcia (`godziny`: dzień po dniu z przełącznikiem, „Jak w poniedziałek”, dni wyjątkowe),
  Rozliczenia (`rozliczenia`, od 21.12.2026: „Rozliczenie kelnerów”, `WaiterSettlementCard`; wcześniej
  „Podsumowanie dnia” z gotówką na następny dzień), Rezerwacje (`rezerwacje`:
  rezerwacje w aplikacji, zadatek), Dostawy (`dostawy`: dostawa i odbiór, płatność,
  opłata za dostawę, zamówienia z aplikacji: minimalne zamówienie, obszar, limity; Dostawcy: „Kontrola auta” (0131);
  platformy dostaw), Pracownicy
  (`pracownicy`: grafik), Inwentaryzacja (`inwentaryzacja`, tylko z `inventory_edit`) i Ten komputer (`komputer`).
  Dawna zakładka „Dane lokalu” (`/lokal`) przekierowuje do kategorii Lokal, a pusty ekran Dostaw prowadzi do kategorii
  Dostawy. Po prawej jedna kolumna sekcji wybranej kategorii (do 860 px, na środku; `SettingsSection`
  i `SettingsRow` w `panel_widgets.dart`, jak w UniFi od 1.11.2026): tytuł sekcji nad kartą, w karcie wiersze
  oddzielone linią: nazwa (i opis) po lewej, przełącznik, pole albo wybór po prawej, „Zapisz” pod ostatnim wierszem.
  Przełączniki dostawy, odbioru i form płatności zapisują się od razu. „Ten komputer” (preferencje tego komputera):
  „Automatyczne uruchamianie w pełnym ekranie” (`StartFullscreenNotifier`, klucz `panel_pelny_ekran_przy_starcie`).
  Bez niej panel startuje zmaksymalizowany (`main.dart`), nie w małym oknie; wyjście z pełnego ekranu kuchni wraca
  do pełnego ekranu, gdy ta opcja jest włączona. Test: `test/settings_screen_test.dart`.
  Pełny ekran na Windows (22.12.2026, zgłoszenia ze zrzutami: „to nie jest tak zwany fullscreen”, „aplikacja otwiera
  się w małym oknie”) robi `WindowsFullscreen` (`app/windows_fullscreen.dart`, user32 przez FFI): zdejmuje ramkę, pasek
  tytułu i maksymalizację i rozciąga okno na cały monitor razem z paskiem zadań, a wyjście wraca do okna
  zmaksymalizowanego. `windowManager.setFullScreen` (0.5.2) nie zdejmuje ramki oknu, które było zmaksymalizowane, więc
  na Windows go nie używać (`setPanelFullscreen`, start: `openPanelWindow` w `platform.dart`). Małe okno na starcie
  brało się z `Show()` w runnerze po pierwszej klatce (SW_SHOWNORMAL cofa maksymalizację): `flutter_window.cpp`
  pokazuje okno tylko wtedy, gdy jeszcze nie jest widoczne. W pełnym ekranie panel zamyka się Alt + F4.
  Zwinięty lewy panel ustawień zostaje zwinięty do zamknięcia programu (`settingsPanelOpenProvider`).
- Rozszerzenia (0110, 10.12.2026, prośba użytkownika: „wszystkie zakładki z górnego panelu mają dostać możliwość
  pobrania w Ustawieniach … w stylu rozszerzeń; Management nie da się odinstalować”): Ustawienia lokalu →
  Rozszerzenia (`rozszerzenia`, `ExtensionsSection` w `features/profile/extensions_section.dart`): karty
  „Zainstalowane” i „Do zainstalowania” (zakładki, „Odinstaluj” z oknem skutków `uninstallEffects`
  albo „Zainstaluj”; tylko kierownik i właściciel). Klucze to nazwy `PanelSection` (reservations, orders, kitchen,
  deliveries, staff, customers); Management jest wbudowany (`removable`). Odinstalowane leżą w
  `restaurants.removed_extensions` (zapis `panel_set_extension`, `panel_my_restaurants` je zwraca,
  `PanelRestaurant.removedExtensions`); grupa i jej zakładki znikają dla wszystkich (`routeInstalled` w
  `sections.dart`, filtr w `shell.dart` i `_RouteGuard`), a kategorie ustawień bez nich też (`visibleWith`).
  Baza pilnuje skutków: bez Dostaw `delivery_enabled = false`, bez Zamówień `pickup_enabled = false` (przełączniki
  w kategorii Dostawy są wtedy wyłączone z podpowiedzią), bez Kuchni wysłane pozycje od razu są gotowe, bez
  Rezerwacji aplikacja gościa nie przyjmie rezerwacji ani listy oczekujących. Table pokazuje wtedy „Zadzwoń”
  zamiast „Zarezerwuj stolik” (`RestaurantDetail.bookingEnabled`). Zakładki Table for employees zostają.
- Management (0048–0050): Podsumowanie dnia (`panel_day_summary`, uprawnienie `day_close`): sprzedaż według płatności
  (gotówka, karta z terminala, karta online z aplikacji i zadatki, inne), rabaty, raport dobowy z kasy fiskalnej
  (napiwków tu nie pokazujemy; od 30.12.2026, prośba użytkownika: „napiwki mają nie być w ogóle widoczne oprócz
  rozliczenia kelnerów”, widać je tylko w Rozliczenia → Kelnerzy i przy przyjmowaniu płatności. Zniknęły
  z Podsumowania dnia, Historii zamówień, statystyk zespołu, Logów, Eksportu i statystyk TableDev. Obrót i średni
  rachunek nigdy ich nie zawierały (`private.day_summary`: pozycje + dostawa − rabat);
  różnica między kartami z terminali a kartami w panelu przechodzi na gotówkę: mniej na terminalach = „Powinno być”
  więcej o tę kwotę i odwrotnie, z wyjaśnieniem; na górze baner z niezamkniętymi zamówieniami z tego dnia
  albo wcześniejszych i „Sprawdź”). Od 8.11.2026 (prośba użytkownika: „Prostszy, jedna kolumna”, `day_screen.dart`)
  bez kafli: jedna kolumna sekcji jak Ustawienia lokalu (`SettingsSection`/`SettingsRow`, do 860 px na środku):
  Sprzedaż (obrót, zamówienia netto, średni rachunek, formy płatności, kaucja), Kasa fiskalna (raport dobowy, netto
  z raportu, „Obrót w panelu” ze znaczkiem „Zgadza się” / „Różnica”, `_Match`), Terminale płatnicze („Karty
  w panelu”), Gotówka do koperty z rozbiciem, Gotówka w kasie (policzona, „Powinno być”), Platformy dostaw,
  Notatka z „Zapisz podsumowanie”, Petty cash. Od 20.11.2026 przebudowane (prośba użytkownika: „strasznie
  nieczytelne”; jedna kolumna dziewięciu kart z długimi opisami formuł): na górze baner z niezamkniętymi i cztery
  kafle (`StatTile`): Obrót ze wszystkimi zamówieniami razem („57 zamówień · w lokalu 40 · na wynos 17”: lokal
  i dostawy w jednym), Średni rachunek, Do koperty, Gotówka w kasie (policzona i różnica). Poniżej dwie kolumny (od
  940 px, inaczej jedna): po lewej „Jak zapłacono” (pasek z udziałami gotówki, karty z terminala, karty online
  i przelewów, wiersze z kwotą i procentem, rabaty, zadatki, kaucja, anulowane) i Petty cash, po prawej „Rozliczenie
  dnia” krok po kroku: Kasa fiskalna, Terminale płatnicze, Gotówka w kasie, Platformy dostaw (gdy są), Gotówka do
  koperty (rozbite na wiersze: raport − online − terminale − przelewy − kaucja) i Notatka; każdy blok ma jedną
  kontrolę `_DiffChip` („Zgadza się” zielona, żółta „Różnica ±”, szara „Wpisz …”). Bez formuł i opisów pod
  blokami (od 30.12.2026). Zapis w stałym pasku na dole z „Niezapisane zmiany” albo „Zapisano 23:40 ·
  Kasia” (od 0114 autozapis i „Zakończ dzień”, niżej). Dane i logika zapisu bez zmian (`daySummaryProvider`, `saveDayReport`):
  terminale (kilka, nazwa i kwota), policzona gotówka i notatka (`day_reports`, `panel_save_day_report`), petty cash
  (wydatki i wpłaty z kasy, `petty_cash`, `panel_add_petty`, `panel_delete_petty`); zgodność kwot zielona albo żółta różnica.
  Od 0079 (8.11.2026, prośby użytkownika): „Zamówienia netto” (opłacone bez anulowanych i pustych;
  „Część rachunku” ma ten sam stolik i chwilę otwarcia, więc liczy się raz z resztą rachunku, `orders_net`),
  „Średni rachunek” (netto z raportu dobowego, nowe pole „Netto z raportu”, `day_reports.fiscal_net_grosze`,
  `panel_save_day_report(p_fiscal_net)`; bez niego netto z panelu ze stawek menu, `revenue_net`, dostawa jak 8%;
  `averageBill`), „Kaucja” (składniki z kaucją w Inwentaryzacji, `kaucja_grosze`, `kaucja_count`) i „Gotówka do
  koperty” (`envelopeCash`: raport dobowy minus karta online i zadatki, minus terminale (suma wpisanych, bez nich
  karty z panelu; bez napiwków kartą, których nie ma w raporcie), minus przelewy i inne, minus kaucja; liczona na
  żywo z rozbiciem).
  „Zakończ dzień” i dzień lokalu (0114, 11.12.2026, prośba użytkownika: „dodaj automatyczne zapisywanie w
  podsumowanie dnia, usuń przycisk »Zapisz podsumowanie« i zastąp go przyciskiem »Zakończ dzień«, dodaj dwa
  potwierdzenia”; „lokal otwarty do 23, o 23 po zakończeniu dnia mimo 10 grudnia przeskakujemy na dzień fiskalny
  11 grudnia; lokal otwarty do 2 w nocy to dalej 10 grudnia do zakończenia dnia w systemie; nie można zakończyć dnia
  bez zamkniętych zamówień”). Podsumowanie zapisuje się samo (`daySaveDelay` 800 ms po ostatniej zmianie i przy
  wyjściu z dnia; pasek na dole „Zapisywanie…”, „Zapisano automatycznie 23:40 · Kasia”, „Nie zapisano zmian” ze
  „Spróbuj ponownie”, zła kwota wstrzymuje zapis). Po prawej na pasku „Zakończ dzień” (tylko bieżący dzień lokalu;
  wyłączony z „Najpierw zamknij N zamówień”): najpierw okno z obrotem, raportem dobowym, „Do koperty”, „Powinno być”,
  policzoną gotówką i brakami (`_CloseDayDialog`, „Dalej”), potem „Na pewno zakończyć dzień 20.11?” (nie da się
  cofnąć). `panel_close_day(lokal, dzień, member)` (uprawnienie `day_close`, blokada doradcza): tylko bieżący dzień,
  bez otwartych zamówień (`private.day_blocking_orders`: każde otwarte poza czekającym na płatność kartą online
  i zamówieniem na późniejszą godzinę), zapisuje `day_reports.closed_at`, `closed_by_member`, `closed_by_name`
  i gotówkę na następny dzień z tej chwili (`cash_float_grosze`), zwraca następny dzień. Zakończony dzień jest tylko
  do odczytu (baner, pola wyłączone; `panel_save_day_report`, `panel_add_petty` i `panel_delete_petty` odmawiają,
  `private.require_editable_day`, przyszłego dnia też). Cofnięcia zakończenia nie ma.
  Dzień lokalu trwa od zakończenia poprzedniego do własnego zakończenia (`private.day_range`), a nie od zegara:
  bieżący (`private.open_day`) to ostatni zakończony + 1, a po przerwie w pracy dzień pierwszej sprzedaży albo petty
  cash po zakończeniu. Dni sprzed pierwszego zakończenia liczą się jak dawniej z godziny zamknięcia dnia, a przed
  pierwszym zakończeniem noc po godzinach otwarcia wczoraj (do 2 h po zamknięciu z `private.open_window`) należy
  jeszcze do wczoraj, więc pierwsze „Zakończ dzień” o 01:30 kończy właściwy dzień. `private.business_day`
  i `private.month_range` też liczą z zakończeń (statystyki dzień po dniu, eksport). Panel: `panel_business_day(lokal,
  dzień)` → `BusinessDay` (dzień, bieżący dzień, początek, koniec, zakończenie), `openBusinessDayProvider` (co minutę,
  bo dzień może zakończyć inny komputer), `businessDayProvider` (zanim baza odpowie: `BusinessDay.clock` z zegara);
  „dziś” w Podsumowaniu dnia, Historii zamówień (zakres od początku do końca dnia z bazy), Rozliczeniach
  i Historii tras, początek dnia w Niezamkniętych, Dostawach i statystykach zespołu.
  Nowe wiersze (ta sama prośba): „Netto (fiskalny)” w Kasie fiskalnej (raport dobowy minus netto z raportu,
  `fiscalNetDifference`), blok „Płatności online” (online w panelu, „Na wynos opłacone online” z liczbą zamówień:
  opłacone zamówienia na wynos z `payment_choice = card_online`, `takeaway_online`, `takeaway_online_count`; zadatki;
  pole „Płatności online z raportu” operatora płatności, `day_reports.online_grosze`, w kopercie zamiast kwoty
  z panelu). Petty cash wchodzi do „Do koperty” (− wydatki z kasy, + wpłaty do kasy). „Gotówka w kasie”: Do koperty
  + „Na następny dzień” (Ustawienia lokalu → Podsumowanie dnia, `restaurant_day_settings.cash_float_grosze`, osobna
  tabela, bo kolumny `restaurants` czytają goście; `panel_day_settings`, `panel_set_cash_float` tylko kierownik
  i właściciel; zakończony dzień pamięta swoją) = „Powinno być” (`cashShouldBe`). Górny kafel „Gotówka w kasie” pokazuje różnicę (policzona − powinno być).
  Od 21.12.2026 (prośba użytkownika: „usuń opcję zostawienie gotówki w kasie na następny dzień”) nie ma gotówki na
  następny dzień: „Powinno być” = „Do koperty” (`EnvelopeCash.total`), bez `cashShouldBe`, wiersza „+ Na następny
  dzień”, ustawienia i wiersza w Eksporcie. `cash_float_grosze`, `panel_set_cash_float` i `cash_float` w odpowiedziach
  bazy zostały tylko dla starszych wersji panelu.
  „Policz nominały” otwiera `CashCountDialog` (banknoty 500–10 zł i monety 5 zł–1 gr, liczba sztuk z − i +, suma;
  „Wpisz X zł” wpisuje sumę do „Policzona gotówka”), nominały zapisują się w `day_reports.cash_counts` (grosze
  nominału → sztuki, `panel_save_day_report(p_extra)` z `online_grosze` i `cash_counts`). Testy:
  `test/day_summary_screen_test.dart`, `test/day_close_test.dart`.
  Wzory rozliczenia od 14.12.2026 (0117, prośba użytkownika z listą komórek z jego arkusza: „tak powinna działać
  Podsumowanie dnia (nie zastępuj aktualnych nazw)”; zastępują formuły z 0079 i 0114 opisane wyżej; `envelopeCash`,
  `fiscalNet`): netto (fiskalny) = raport dobowy − podatek; płatności gotówką = raport dobowy − terminale − płatności
  online − przelewy i inne; do koperty = płatności gotówką − korekta sprzedaży − zasilenie petty cash − kaucja;
  razem = suma platform dostaw; różnica = płatności online − razem. Terminale liczą się w całości (z napiwkami kartą),
  bez wpisanych terminali i płatności online wchodzą kwoty z panelu. Zasilenie petty cash to wpłaty w Petty cash,
  a wydatki idą z petty cash i koperty nie zmieniają. Pole „Netto z raportu” ma starą nazwę, ale wpisuje się w nie
  podatek z raportu dobowego (tak lokal robił od początku; kolumna `day_reports.fiscal_net_grosze`, w panelu
  `fiscalTaxGrosze`, ostrzeżenie `fiscalTaxTooHigh` od 19% raportu dobowego); średni rachunek liczy się z „Netto
  (fiskalny)”. Nowe pole „Korekta sprzedaży” (`sales_correction_grosze`, w `p_extra`; starszy panel jej nie wysyła
  i zapisana zostaje), w „Jak zapłacono” zawsze „Łączna kwota użytych rabatów” z liczbą zamówień (`discounts_count`).
  Kalendarz (0080, Management → `/kalendarz`, uprawnienie `calendar`, w 0080 dostały je stanowiska ze `staff`,
  `day_close` albo `schedule`; `features/calendar/calendar_screen.dart`; zadanie „Kalendarz” z Todoist, wygląd jak
  Notion Calendar): po lewej `SidePanel` z „Nowe wydarzenie”, małym miesiącem (dziś na czerwono, zaznaczony zakres)
  i przełącznikami rodzajów; u góry miesiąc, „Dziś”, strzałki i widok Dzień / Tydzień / Miesiąc. Tydzień i dzień:
  siatka godzin (48 px na godzinę, co 15 min), pas „cały dzień”, czerwona kreska teraz; przeciąganie pustego miejsca
  tworzy wydarzenie, przeciąganie wydarzenia je przesuwa, dolna krawędź zmienia koniec; nakładające się stoją obok
  siebie (`layoutDay`, `PlacedEvent`). Miesiąc: wydarzenia w dniach, „+N więcej”, kliknięcie dnia otwiera dzień.
  Nowe albo kliknięte wydarzenie otwiera okno obok panelu jak „Nowy pracownik” w Pracownikach (10.11.2026, prośba
  użytkownika; `_EventPanel` w `SideSheetFrame` jako `sheet` w `SidePanelLayout`; wcześniej karta po prawej siatki):
  Nazwa, „Dla kogo” jako dwie karty (`ChoiceCard`: Dla gości, Dla pracowników), Kiedy (cały dzień, początek, koniec),
  Kolor (gotowe kółka i własny RGB: `CalendarColorSwatches`, `RgbColorPicker` z `table_core/calendar_color.dart`,
  w bazie „#RRGGBB” od 0085), Opis, działy „Menu na wydarzenie”, kto dodał; na dole „Usuń” i „Dodaj wydarzenie” /
  „Zapisz”. Ramka, pola, nagłówki i karty okna (`SideSheetFrame`, `SheetField`, `SheetHeading`, `sheetInput`,
  `CardGrid`, `ChoiceCard`, `sideSheetWidth`) są wspólne w `shared/side_panel.dart`. W Table for employees „Nowe
  wydarzenie” też ma kolor z RGB (drugie okno od dołu). Klawisze T, D, W, M, J/K i strzałki, Esc (nie w polach tekstowych). Rodzaje
  (`calendar_events.kind`): `special` (wydarzenie specjalne: promocja, zimowe menu; widzą goście, RLS
  `calendar_events_public` dla anon) i `staff` (spotkanie, szkolenie; tylko obsługa lokalu,
  `has_staff_role(..., 'staff')`). Zapis `panel_save_calendar_event` (najwyżej 400 dni, autor `private.note_author`),
  `panel_delete_calendar_event` (nie, gdy jest dział menu na wydarzenie). Menu tylko na wydarzenie
  (`menu_sections.event_id`, podpis „Tylko na: …”): z okna wydarzenia w Kalendarzu (16.11.2026, prośba użytkownika:
  „w Kalendarz dodaj możliwość przypisania menu do danego wydarzenia”; sekcja „Menu na wydarzenie”, tylko dla rodzaju
  „Dla gości”: lista przypiętych działów z „odepnij”, „Dodaj dział z menu” z wolnych działów (zwykłych, bez
  wydarzenia i sezonu) i „Nowy dział” z nazwą; zmiana idzie po zapisie wydarzenia przez `panel_set_event_menu`
  (0088, wymaga `calendar` i `menu_edit`, odpięty dział wraca do zwykłego menu, panel to pokazuje), a gdy zapis menu
  się nie uda, okno zostaje z numerem wydarzenia) albo z Menu → sekcja → „Kiedy w menu” → „Wydarzenie”; poza czasem
  wydarzenia dział znika u gościa, w Zamówieniach panelu i u kelnera (`MenuSection.visibleAt`), a baza nie przyjmuje
  takiej pozycji (trigger `order_items_event_menu`, `private.event_menu_check`, liczy `scheduled_for` albo teraz).
  Zmiana rodzaju na „Dla pracowników” jest zablokowana, dopóki wydarzenie ma menu albo zniżki.
  Zniżki na sekcje w wydarzeniu (0092, 20.11.2026, prośba: „w wydarzeniach dodaj też możliwość, dla gości oczywiście,
  dodawania zniżek na daną sekcję”): w oknie wydarzenia „Dla gości” pod menu blok „Zniżki na sekcje” (dowolny dział
  menu lokalu, nie tylko przypięty do wydarzenia; procent 1–90, domyślnie 10; „Dodaj zniżkę na sekcję”, usunięcie;
  zapis po zapisie wydarzenia przez `panel_set_event_discounts(event, [{section_id, percent}])`, lista zastępuje
  poprzednią, wymaga `calendar` i `menu_edit`; tabela `event_section_discounts`, goście czytają zniżki wydarzeń
  specjalnych). W czasie wydarzenia (od początku do końca) goście zamawiający w aplikacji Table (dostawa, odbiór)
  płacą o ten procent mniej: cenę liczy baza w `guest_place_order` (`private.section_discount_percent(dział, chwila)`,
  największa z trwających zniżek, od ceny dania z wariantem i dodatkami, zaokrąglenie do grosza; liczy się chwila
  złożenia zamówienia, także przy zamówieniu na godzinę, 0094), a aplikacja gościa pokazuje to samo
  (`SectionDiscount`, `MenuItem.discountAt` / `priceAfterDiscount`, `DiscountedPrice` z przekreśloną dawną ceną
  i „−20%”; `CartLine` trzyma cenę bez zniżki i listę zniżek, a cenę po zniżce liczy w chwili wyświetlania, więc koszyk
  zostawiony na dłużej pokazuje aktualną). Tabela `event_section_discounts` ma własny `id` (0093), bo klucz główny
  z dwóch kluczy obcych PostgREST traktuje jak tabelę łączącą wiele-do-wielu i każde zapytanie o `menu_sections`
  z osadzonym `calendar_events` bez wskazanego klucza dawało PGRST201 (tak pyta panel w Menu); nowe tabele z dwoma
  kluczami obcymi do tych samych dwóch tabel dostają surogat `id`. Zamówienia
  obsługi (Zamówienia w panelu, kelner) są bez zniżki. Starsza aplikacja gościa pokazuje pełną cenę, a zamówienie
  dostaje cenę ze zniżką.
  Table: wydarzenia „krzykliwie” (26.11.2026, prośba użytkownika: „wydarzenia nie są za bardzo widoczne i krzykliwe”;
  wcześniej blady wiersz pod ocenami; `features/restaurant/event_widgets.dart`): na stronie lokalu zaraz pod szybkimi
  akcjami duże karty w kolorze wydarzenia (`EventCard`: gradient i poświata w kolorze z panelu, `calendarColorFromDb`,
  napis biały albo ciemny według jasności, konfetti w tle, pigułka „TRWA TERAZ” z pulsującą kropką albo „DZIŚ 18:00” /
  „JUTRO” / „SOB 18:00”, `eventBadgeWhen`; nazwa, godziny `restaurantEventWhen`, opis, znaczki zniżek i specjalnego
  menu wydarzenia i „Zobacz menu”), najwyżej 6 trwających albo przyszłych, tylko `kind = special`. Zniżki i menu
  wydarzenia liczy `eventPerksFrom` (zniżka działu należy do wydarzenia o tych samych godzinach: „−20% · Pizze”,
  „Specjalne menu · Zimowe dania”, `RestaurantDetail.eventPerks`). Na zdjęciu lokalu znaczek najbliższego wydarzenia
  (`EventBadge`, stuknięcie przewija do kart). W Odkrywaj znaczek na zdjęciu karty i linia w zwartym wierszu
  (`EventLine`) dla lokali z wydarzeniem trwającym albo w ciągu 7 dni (`upcomingEventsProvider`, `featuredEvents`:
  trwające przed najbliższym; `Repository.upcomingEvents` czyta `calendar_events` wprost, RLS
  `calendar_events_public`); test `apps/guest/test/events_test.dart`. Table for employees: zakładka
  Kalendarz (dawniej Grafik, `schedule_screen.dart`) pokazuje wydarzenia ze wszystkich lokali pracownika jako kropki
  w siatce i karty pod wybranym dniem (`calendar_screen.dart`: `StaffEvent`, `staffCalendarProvider`,
  `CalendarEventTile`, `eventColor`); „+” przy uprawnieniu `calendar` dodaje wydarzenie (`AddEventSheet`,
  `panel_save_calendar_event` z `p_member_id`).
  Zamknięcie dnia (0079, `restaurants.day_close` 00:00–08:00; ustawienie „Zamknięcie dnia” usunięte z panelu
  22.12.2026, prośba użytkownika: „kiedy klikniesz »Zakończ dzień«, wtedy ma się zakończyć dzień, a nie wtedy, kiedy
  ustawisz to w ustawieniach”; kolumna i liczenie zostały, wszystkie lokale mają 00:00): lokal otwarty do 2 w nocy ustawia 02:00 i sprzedaż do tej godziny liczy się do poprzedniego dnia.
  Baza: `private.day_close`, `private.business_day`, przesunięte `private.day_range` (podsumowanie dnia) i
  `private.month_range` (eksport, godziny i statystyki pracowników), `panel_sales_stats` i `panel_stats` dzień po
  dniu (godziny w „Sprzedaży w godzinach” zostają prawdziwe), „dziś” w `panel_kitchen_stats`; `panel_my_restaurants`
  zwraca `day_close`. Panel: `PanelRestaurant.dayClose`, `dayCloseProvider`, `businessDayOf`, `businessDayStart`,
  `businessToday`: „dziś” w Podsumowaniu dnia i Historii zamówień, zakres Historii zamówień, „Zakończone dziś”
  w Dostawach, „Dzisiaj” w statystykach zespołu, wcześniejsze dni w Niezamkniętych. Logi zostają od północy.
  Od 0114 dzień kończy „Zakończ dzień” w Podsumowaniu dnia (wyżej); godzina zamknięcia dnia liczy już tylko dni
  sprzed pierwszego zakończenia i dzień, zanim panel dostanie odpowiedź z bazy.
  Platformy dostaw (0067): lokal wpisuje je w „Ustawienia lokalu” → „Platformy dostaw” (np. Glovo, Uber Eats, Wolt;
  `restaurants.delivery_platforms`, `panel_set_delivery_platforms`), a w podsumowaniu dnia kwotę każdej platformy
  (`day_reports.platforms` jsonb, `panel_save_day_report(p_platforms)`); suma osobno, poza kasą fiskalną i „Powinno być”.
  Godziny pracy (uprawnienie `timesheet`; wcześniej „Czas pracy” w Pracownikach): miesiąc z sumą godzin każdego pracownika
  (rozwijane zmiany) albo tydzień dzień po dniu; poprawka zmiany co do minuty (`panel_save_shift` z `p_editor_id`)
  zapamiętuje godziny sprzed niej (`staff_shifts.original_*`, `edited_at`), poprawione są żółte z różnicą („+0:15”).
  Okno poprawki ma osobny dzień początku i końca (zmiana może trwać przez północ albo dłużej niż dobę; koniec innego
  dnia na liście jako „18:09 (2.10)”). Zmiany i grafik odświeżają się na żywo (`TableLive`: kanał zakłada się od nowa
  po zerwaniu połączenia, a dane i tak co minutę), czas trwającej zmiany rośnie co 30 s (`clockProvider`).
  Kody rabatowe (uprawnienie `discounts`, `discount_codes`; od 03.12.2026 w nowym układzie, prośba użytkownika:
  `SidePanel` z zakładkami Kody lokalu / Dla gości, wyszukiwaniem, „Nowy kod” i filtrami Stan (Działa, Zaplanowany,
  Zakończony, Wyłączony) i Rabat, tabela kodów z włącznikiem w wierszu, a kod i nowy kod w oknie przy prawej krawędzi
  (`_CodeSheet`, z użyciem i autorem, „Usuń” i „Zapisz”); „Dla gości” to zasady kodów za rezerwację i opinię jako
  tabela z oknem z prawej, `GuestCodeRulesTable` i `GuestCodeRuleSheet`; wcześniej karty i okna na środku): procent albo kwota, ważność od–do, limit użyć łącznie,
  włączanie; od 0063 minimalna kwota rachunku (`min_total_grosze`; rabat dopiero od niej, liczona od całego rachunku
  przed rabatem, także przy płatności za część; kopiowana do `reservations`/`orders.discount_min_grosze` przy użyciu
  kodu; poniżej progu `panel_order_due` zwraca `discount_missing`, a zamknięcie pokazuje „Brakuje …” i nie liczy
  użycia) i limit na jednego gościa (`max_uses_per_guest`, liczy rezerwacje konta w aplikacji bez odwołanych,
  trigger `reservations_discount_guard` i `guest_check_discount`);
  gość wpisuje kod przy rezerwacji w aplikacji (`guest_check_discount`, `book_table(p_discount_code)`), rabat odejmuje się
  od rachunku stolika (procent od każdej części, kwota raz; odwołanie rezerwacji oddaje użycie). Od 0116 (13.12.2026,
  prośba: „nie ma kodów rabatowych przy składaniu zamówień na wynos”) kod działa też w koszyku dostawy i odbioru
  (`guest_place_order(p_discount_code)`, `guest_check_discount(p_takeaway)`): kod lokalu albo własny osobisty
  `T-XXXXXX`. Rabat liczy się od dań bez opłaty za dostawę, minimalne zamówienie z dostawą od kwoty przed rabatem,
  a wynik leży w `orders.discount_grosze` i `discount_label`, więc tę samą kwotę po rabacie widzą gość, dostawca,
  Dostawy, etykiety, rozliczenia i paragon (`TakeawayOrder.totalGrosze`, `PanelOrder.netBillGrosze`). Użycie liczy się,
  gdy zamówienie trafi do lokalu (karta online: po zapłacie), a wraca po odwołaniu, odrzuceniu albo anulowaniu (trigger
  `orders_takeaway_code_usage`); po anulowaniu pozycji rabat liczy się od nowa (`order_items_takeaway_discount`).
  Pole kodu w rezerwacji i koszyku jest jedno: `apps/guest/lib/shared/discount_code.dart` (`DiscountCodeController`,
  `DiscountCodeField`); niesprawdzony kod sprawdza się przed wysłaniem, a zły zatrzymuje wysłanie. Przycisk obok pola
  potrzebuje własnego `minimumSize`: motyw daje przyciskom nieskończoną szerokość (`Size.fromHeight`), co w `Row`
  psuło całą sekcję i kod przy rezerwacji nie działał. Eksport (uprawnienie
  `export`, `panel_export_month`): za miesiąc rachunki z VAT (rabat rozłożony proporcjonalnie na stawki), zestawienie
  dzienne, czas pracy z wynagrodzeniem brutto i netto, petty cash. Od 0.21.0 „Zapisz PDF” (`export_pdf.dart`: A4,
  szerokie tabele poziomo, Geist z `table_core`, nagłówek tabeli na każdej stronie, suma pogrubiona, numery stron),
  obok mała ikona CSV dla Excela (średnik, przecinek, UTF-8 z BOM). Obie postaci z tej samej `ExportTable`
  (`export_csv.dart`: `salesTable`, `dailyTable`, `hoursTable`, `pettyTable`; CSV bez wiersza sumy jak dotąd poza
  rachunkami). Na górze Eksportu karta „Podsumowanie dnia + Inwentaryzacja” (14.12.2026, prośba użytkownika;
  `DayExportCard`, `export_day.dart`): dzień (`StepSwitcher`), inwentaryzacja (podpowiada się zakończona tego dnia,
  w nocy do 6:00 liczy się do poprzedniego, a bez niej ostatnia z tygodnia wstecz; można wybrać inną albo „Bez
  inwentaryzacji”) i jeden PDF albo CSV: podsumowanie dnia z nazwami i wzorami z ekranu, potem „brakuje” i „nadwyżki”
  od największej różnicy w procentach. Dane: `panel_export_day` (0117, uprawnienie `export`; podsumowanie ze wspólnego
  `private.day_summary`, inwentaryzacje z `private.inventory_counts_json`), więc osoba z samym eksportem nie potrzebuje
  uprawnień do Podsumowania dnia i Inwentaryzacji. Test: `test/export_day_test.dart`.
  Historia zamówień pokazuje obrót tylko z uprawnieniem `revenue`; wyszukiwanie w panelu po lewej
  szuka po imieniu, firmie, telefonie (ostatnie 9 cyfr) i adresie ze wszystkich dni (`panel_order_search`,
  najwyżej 100 zamkniętych i anulowanych, wiersz z dniem, telefonem i adresem).
  Niezamknięte zamówienia (`/niezamkniete`, uprawnienie `day_close`, `unclosed_screen.dart`, `unclosedOrdersProvider`
  na żywo): otwarte rachunki i niezakończone zamówienia na wynos ze wszystkich dni, z poprzednich dni osobno na górze
  (czerwone tło wiersza), kto otworzył, pozycje (niewysłane, na kuchni, do wydania), kwota. Od 03.12.2026 w nowym
  układzie (prośba użytkownika: „Niezamknięte zamówienia zaktualizuj do nowego UI”): `SidePanel` z wyszukiwaniem
  (numer, klient, firma, telefon, adres, kto otworzył, dostawca) i filtrami Rodzaj (Na sali, Na wynos, Dostawy;
  odbiór i dostawy osobno od 02.12.2026, prośba: „oddziel Na wynos i Dostawy”) i Kiedy (Z poprzednich dni,
  Dzisiaj), po prawej trzy kafle (niezamknięte, z poprzednich dni, do rozliczenia) i tabela (zamówienie z etapem
  i płatnością, klient i pozycje, otwarte z czasem, kwota, przyciski);
  „Otwórz rachunek” (`/zamowienia?stolik=`), „Otwórz” (Dostawy, Odbiór albo szkic w Zamówieniach), „Zamknij”
  (`SettleDialog`, z `orders_close`). Od 20.11.2026 (0089, prośba użytkownika: „nie da się zamknąć albo anulować
  dostawy”) wszystkie rodzaje są w jednej liście i mają te same akcje: „Zamknij” i „Anuluj” (`orders_close`). Dostawa
  i odbiór w dowolnym etapie, także „w drodze”, zamyka `panel_takeaway_finish(order, metoda, member)` (od 0103 przy
  dostawie też z powrotem kierowcy: `courier_returned_at` tej i jego innych dostarczonych, wraca do kolejki; prośba:
  „jeśli zamkniesz zamówienie w Niezamkniętych przy dostawach, kierowca automatycznie jest w lokalu”; dostarczone
  i opłacone; przy gotówce i karcie przy odbiorze osoba wybiera formę, karta online i „opłacone wcześniej” wynikają
  z zamówienia; dostawca zostaje przy zamówieniu do rozliczeń, jeśli był w drodze wraca do kolejki) a anuluje
  `panel_takeaway_cancel(order, powód, member)` (też szkic i czekające na płatność, zwalnia dostawcę); rachunek na
  sali anuluje `panel_cancel_order`. Kafel pokazuje napis „NIEOPŁACONE · gotówka u dostawcy” / „Opłacone”, adres
  i dostawcę (`UnclosedOrder.paymentNotice`). Nieopłacone: gotówka albo karta przy odbiorze (`payOnDelivery`);
  tak samo pisze etykieta (`{platnosc}`: „NIEOPŁACONE · Gotówka: 86,00 zł”), karta w Dostawach
  (`TakeawayOrder.paymentNotice`), powiadomienie o nowym zamówieniu, formularz zamówienia z panelu oraz bilecik
  karta w Kompletowaniu (żółty pasek „NIEOPŁACONE · gotówka u dostawcy”, `takeawayPayNotice`, `payment_choice`
  w zapytaniu). Bilecik Kuchni od 02.12.2026 bez stanu opłacenia (prośba: „usuń stan opłacenia zamówienia w kuchni”),
  za to z czerwonym paskiem „DUPLIKAT · ten sam telefon co #12”, gdy dziś było już zamówienie na wynos na ten sam
  numer (ostatnie 9 cyfr jak `private.phone_key`, `phoneKey`; `KitchenTicket.duplicateOf`, osobne zapytanie
  o dzisiejsze zamówienia bez szkiców, czekających na płatność, odrzuconych i odwołanych; oznaczone są drugie
  i dalsze, pierwsze nie).
  Rozliczenia (21.12.2026, prośba użytkownika: „»Rozliczenia dostawców« zmień na »Rozliczenia« i mają tam być
  Dostawcy i Kelnerzy”; adres `/rozliczenia-dostawcow` i uprawnienie `day_close` bez zmian) mają u góry panelu po
  lewej zakładki Dostawcy i Kelnerzy (`SettlementTab`, `PanelTabs`) ze wspólnym okresem.
  Kelnerzy (0126, `waiter_settlements_view.dart`, dane `data/waiter_settlements.dart`, `panel_waiter_settlements(lokal,
  od, do)`): zamknięte rachunki z sali i odbiory opłacone w lokalu (bez karty online i opłaconych wcześniej) według
  osoby, która przyjęła płatność; rachunki bez pracownika na końcu. Tabela kelnerów (rachunki, gotówka, karta, inne),
  a po kliknięciu okno przy prawej krawędzi (`WaiterSheet`) z każdym rachunkiem: Do zapłaty, Otrzymano, Napiwek.
  Wynik zależy od „Rozliczenie kelnerów” (Ustawienia lokalu → Rozliczenia, zapis od razu, tylko kierownik
  i właściciel; `restaurant_day_settings.waiter_settlement`, `panel_set_waiter_settlement`, `WaiterSettlementMode`):
  „Na bieżąco” (domyślne) sumuje napiwki i pokazuje „Napiwki do wzięcia z kasy”, „Na koniec dnia” sumuje kwoty
  zamkniętych rachunków i pokazuje gotówkę do oddania. „Otrzymano” przy gotówce zapisuje się dopiero od 0126
  (`order_payments.received_grosze`), starsze rachunki mają „—”; karta i inne: kwota z napiwkiem. Test:
  `test/waiter_settlements_test.dart`. Nowe funkcje panelu wołają bazę przez `panelCall` (`data/panel_rpc.dart`,
  polskie komunikaty błędów jak `_guard` w `repository.dart`).
  Dostawcy (0090, `settlements_screen.dart`, uprawnienie `day_close` jak
  Podsumowanie dnia; 20.11.2026, prośba użytkownika): wszystkie kursy dostawców (`panel_courier_settlements(lokal, od,
  do)`: dostawy gotowe, w drodze i dowiezione w dniach lokalu z godziną zamknięcia dnia) w układzie jak Pracownicy: po
  lewej panel (wyszukiwanie po numerze, adresie, kliencie, dostawcy, aucie; filtry Dostawca z liczbą kursów i „Bez
  dostawcy”, Opłacenie), nad tabelą okres (Dziś, Wczoraj, 7 dni, Ten miesiąc, Zeszły miesiąc), tabela Kiedy,
  Zamówienia, Adres, Dostawca, Auto (z dnia z Floty: `vehicle_days`), Płatność, Kwota; na dole suma kursów opłaconych
  (po filtrach) i mniejszą czcionką nieopłaconych. Zamówienia z jednym `course_id` to jeden kurs
  (`CourierRun.group`), jego linie stoją równo w kolumnach. Od 02.12.2026 opłacone to tylko opłacone z góry (karta
  online zapłacona i „opłacone wcześniej”; `SettlementOrder.paid`), a gotówka i karta u dostawcy są „Nieopłacone ·
  gotówka” / „Nieopłacone · karta” (`unpaidMethod`) także po dowiezieniu; suma na dole to „Suma kursów opłaconych
  z góry” (prośba: „jako opłacone tylko opłacone z góry, gotówka i karta jako nieopłacone z zaznaczeniem; suma tylko
  z góry”). Od 24.11.2026 do 02.12.2026 opłacone było wszystko z `payment_status = paid`. Od 02.12.2026 kursy łączone
  są rozdzielone: każde zamówienie to osobny wiersz z dopiskiem „kurs z #11” (`CourierRun.group`, `joinedWith`;
  prośba: „kursy łączone rozdzielić, bo opłacone nie wchodziły do sumy”), na dole obok „Suma kursów opłaconych
  z góry” też „Suma kursów opłaconych gotówką” i „… kartą” (gotówka i karta u dostawców, `settlementTotals`),
  domyślny okres „Dziś”. Pasek sum na dole jest jeden dla obu zakładek (`SettlementBar`, 22.12.2026, zgłoszenie:
  „dolny panel, gdzie są sumy, dziwnie przeskakuje”): trzy miejsca stałej szerokości od prawej, ta sama wysokość także
  przy ładowaniu (pusty), nowe kwoty przenikają bez przesuwania.
- Faktury (Zamówienia → Faktury `/faktury`, uprawnienie `inventory_edit`; 23.12.2026, prośba użytkownika: „»Faktury«
  z »Inwentaryzacja« przenieś do »Zamówienia« pod »Odbiór«, zrób nowy ekran, gdzie można wpisywać dane (najlepiej,
  jakbyś od razu to mogła połączyć z KSeF)”; migracja 0128; od 20.11.2026, 0091, były zakładką w Inwentaryzacji).
  Faktury zakupu od dostawców: wpisane ręcznie albo pobrane z KSeF. Ekran `features/invoices/invoices_screen.dart`:
  `SidePanel` z wyszukiwaniem, „Nowa faktura”, wierszem KSeF (`KsefPanelRow`) i filtrami Stan, Wystawiona, Źródło
  (i Ukryte), cztery kafle i tabela z „Opłać” / „Cofnij”. Faktura otwiera się przy prawej krawędzi (`InvoiceSheet`,
  560 px): dostawca z podpowiedziami (wypełniają NIP, rachunek i termin), daty, pozycje liczące kwoty, netto i VAT
  („Policz ze stawki” 23 / 8 / 5%) albo samo brutto, forma płatności, rachunek, dostawa z magazynu, notatka, zapłata.
  Na fakturze z KSeF dane sprzedawcy są tylko do odczytu, lokal dopisuje termin, dostawę, notatkę i zapłatę; „Usuń”
  chowa ją z listy (`hidden_at`, „Przywróć na listę”), bo w KSeF zostaje. Teksty i liczenie: `invoice_text.dart`,
  dane: `data/invoices.dart` (`InvoiceRepository`). Tabela `inventory_invoices` bez zasad RLS (tylko funkcje):
  `panel_invoices` (faktury i stan KSeF), `panel_invoice` (z pozycjami), `panel_save_invoice(lokal, id, dane jsonb)`,
  `panel_set_inventory_invoice_paid`, `panel_delete_inventory_invoice`, `panel_restore_invoice`. Funkcje
  `panel_inventory_invoices` i `panel_save_inventory_invoice` oraz model `InventoryInvoice` zostały dla paneli do 0.65.0.
  KSeF (`KsefSheet`): kierownik albo właściciel wpisuje NIP firmy i token z Aplikacji Podatnika KSeF z prawem
  „przeglądanie faktur”. Token leży zaszyfrowany w Vault (`private.ksef_connections.token_secret`), panel go nie
  odczyta; „Rozłącz” (`panel_ksef_disconnect`) kasuje token, a faktury zostawia. Z KSeF rozmawia funkcja Edge `ksef`
  (`supabase/functions/ksef`, wdrożona bez sprawdzania JWT: osobę sprawdza `panel_ksef_check` jej tokenem, a zadanie
  w tle sekret `ksef_cron_secret` z Vault w nagłówku `X-Ksef-Cron`): API 2.0 `https://api.ksef.mf.gov.pl/v2`,
  logowanie tokenem (`client.ts`), lista faktur, na których lokal jest nabywcą (`sync.ts`, od `synced_to`, czyli High
  Water Mark), potem treść XML po kolei (`invoice_xml.ts`: pozycje, termin, rachunek, zapłata; schematy FA(2) i FA(3)).
  Limity KSeF: lista 20 na godzinę, treść 64 na godzinę, więc reszta treści dochodzi sama. Zadanie pg_cron
  `table_ksef` co 15 minut (`private.ksef_tick`): nowe faktury raz na dobę między 3:00 a 6:00, dokańczanie treści
  i ponowienie po błędzie co 2 godziny; odrzucony token (`broken`) czeka na nowy. Ta sama faktura wpisana wcześniej
  ręcznie (numer bez odstępów i NIP, a bez NIP-u ta sama kwota) staje się fakturą z KSeF i zachowuje zapłatę, dostawę i
  notatkę. Wystawiania faktur nie ma. Prawdziwym tokenem nic nie było sprawdzone (23.12.2026, użytkownik: „na razie
  sami nie mamy KSeF-u, więc tego nie sprawdzimy, ogarniemy to później”): przy pierwszym połączeniu przejść logowanie,
  listę i treść faktur. Tokeny wydane do 31.12.2026 działają najdłużej do 30.11.2027, od 1.01.2027 nowe tokeny są ważne
  1–365 dni (zapowiedź zespołu KSeF), wtedy lokal wpisuje nowy przez „Zmień token”. Tokenów i haseł nie wpisujemy za
  lokal i nie prosimy o nie w rozmowie. Testy: `apps/panel/test/invoices_test.dart`,
  `supabase/functions/ksef/ksef_test.mjs` (`node --test`, `NPM_DIR` z `fast-xml-parser`, `KSEF_LIVE=1` sprawdza też
  serwer testowy KSeF).
- Informacje dla pracowników (0062, Pracownicy → `/informacje`, `features/staff/announcements_screen.dart`):
  osoba z uprawnieniem `announcements` (w 0062 dostały je stanowiska z `staff`, ALL ma zawsze, właściciel hasłem konta)
  pisze tytuł i treść, wybiera odbiorców (Wszyscy / Pracujący tego dnia: przyjęte godziny w grafiku albo zmiana w dniu
  wysłania / Stanowiska / Osoby) i „Teraz” albo „Zaplanuj” (dzień i godzina); zmienia, usuwa, widzi „Przeczytało 3 z 8”
  i filtr Wszystkie / Wysłane / Zaplanowane. Reszta widzi tylko wysłane do siebie i „Przeczytane”. Tabele
  `staff_announcements`, `staff_announcement_reads` (RLS bez zasad, tylko funkcje): `panel_announcements`,
  `panel_save_announcement`, `panel_delete_announcement`, `panel_read_announcement`, `staff_announcements`,
  `staff_read_announcement`; odbiorcy liczone w `private.announcement_for`.
  Nowe uprawnienia `revenue`, `day_close`, `discounts`, `export` dostały w 0048 stanowiska z `staff` albo `stats`.
- Analiza oszustw (0070) działa w tle, bez zakładki (zakładkę „Analiza oszustw” `/oszustwa` usunęliśmy 31.10.2026
  na prośbę użytkownika; uprawnienie `fraud` zostało w bazie, w oknie stanowiska go nie ma). Ryzyko widać przy
  zamówieniu w Dostawach i Odbiorze (`features/deliveries/order_risk.dart`). Każde zamówienie gościa z aplikacji
  (dostawa, odbiór) dostaje
  ocenę 0–100 w `order_risks` (RLS bez zasad, tylko funkcje; trigger `orders_risk` na końcu transakcji zapisuje IP
  z nagłówków `private.request_ip` i liczy `private.fraud_assess`). Sygnały z punktami: ten sam gość (konto albo
  numer) w całym Table z kilkoma zamówieniami po co najmniej 5 sztuk jednego dania, dużo zamówień w 24 h, duża
  ilość w zamówieniu, kwota 3× wyższa niż zwykle w lokalu, nowe konto z dużą kwotą, nieudane płatności kartą,
  odrzucone zamówienia, ten sam numer albo IP na kilku kontach, IP z ipinfo.io (inny kraj, VPN/proxy/Tor/serwer,
  odległość od lokalu). Średnie ryzyko od 25, wysokie od 50. IP sprawdza funkcja Edge `fraud-ip`
  (`supabase/functions/fraud-ip`, token użytkownika, `panel_fraud_ip_input`, `panel_fraud_apply_ip`; sekret
  `IPINFO_TOKEN` wpisuje użytkownik), wywoływana przez panel raz na sesję dla niesprawdzonych zamówień
  (`orderRisksProvider`, który panel trzyma włączony na każdej zakładce w `shell.dart`, odświeża się przy nowym
  zamówieniu na wynos). Dostawy i Odbiór: znaczek „Ryzyko N” na karcie każdego zamówienia z aplikacji, także
  niskie (`RiskChip`, okno `showRiskDialog` z sygnałami i IP). AVS i CVV dojdą z operatorem płatności. Limity zamówień z aplikacji:
  „Ustawienia lokalu” → „Dostawa i odbiór” (`restaurants.takeaway_max_items`, `takeaway_max_per_item`; trigger
  `order_items_takeaway_limits` tylko dla pozycji dodanych przez gościa), w Table koszyk blokuje „+” i pokazuje
  przekroczenie (`RestaurantDetail.cartLimitProblem`, `canAddMore`).
- Logi i Time Machine (0072, pasek boczny pod „Ustawienia lokalu” → `/logi`, uprawnienie `activity` w grupie Lokal,
  w 0072 dostały je stanowiska z `day_close` albo `staff`; `features/activity/activity_screen.dart`). Układ jak
  Pracownicy (`SidePanelLayout`, `SidePanel`, od 2.11.2026): po lewej zwijany panel z jedną zakładką „Lista” (od
  4.11.2026, prośba użytkownika; wcześniej „Zdarzenia” i zakładka „Time Machine” z planem sali w chwili, stolikami,
  na wynos i osobami na zmianie: usunięta), wyszukiwaniem (tytuł, szczegóły, osoba), dniem (`StepSwitcher`
  z kalendarzem), wierszem „Time Machine” z przełącznikiem (`_MachineSwitch`, jak w UniFi) i filtrami z liczbą zdarzeń
  dnia (`FilterSection`: Rodzaj z kropką w kolorze grupy, `activityGroupLabel`; Osoba, w tym „Bez osoby”; puste grupy
  nie filtrują). Po prawej tabela jak Zespół (`_EventTable`: godzina z sekundami, zdarzenie z ikoną w kolorze grupy,
  szczegóły, osoba, kwota), najnowsze u góry. Time Machine działa na liście, wzór: film z UniFi (porty w tabeli
  zmieniają się razem z osią): włączony wysuwa zza panelu oś czasu (`sheet` w `SidePanelLayout`, jak okno dodawania
  w Pracownikach; nad osią „Na żywo / Historia”), a lista pokazuje dzień w wybranej chwili: kreska z godziną między
  wierszami (`_TimeMark`), zdarzenia do niej zwykłe, ostatnie przed nią zaznaczone (tło i kreska akcentu),
  późniejsze zamglone (przezroczystość 0,35 i lekkie rozmycie, jak odłączone porty w UniFi). Lista przewija się do
  kreski tylko wtedy, gdy kreska przeskoczy zdarzenie i wyjdzie poza widok (stała wysokość wiersza `_rowExtent`; na
  żywo nowe zdarzenia nie zabierają czytanego miejsca). Kliknięcie wiersza przewija oś do jego chwili co do
  mikrosekundy (czasy z bazy mają mikrosekundy) i zaznacza wiersze jego rachunku; przy wyłączonym Time Machine
  najpierw go włącza (`_openEvent`). Filtry działają też na oś. Oś (`_TimeRail`, kolumna `_railWidth`): godziny
  18 px od lewej krawędzi, równo z godziną na kresce (godziny pod pigułką z sekundami się nie rysują), przycięta do
  swojej karty (godziny nie wchodzą na przyciski skali). Oś przesuwa się pod stałą kreską z godziną i sekundami
  u góry (wcześniejsze chwile niżej; przeciąganie z bezwładnością, kółko myszy, Ctrl + kółko albo suwak −/+ zmienia
  skalę, kliknięcie wybiera chwilę), na osi ikony zdarzeń w kolorach grup (bliskie razem z liczbą, podpowiedź
  z listą, kliknięcie płynnie przewija oś do zdarzenia: `_jump`, 360–800 ms według odległości, przy „Ogranicz ruch”
  od razu; przeciąganie przerywa przewijanie). „Na żywo” trzyma chwilę na teraz (co sekundę, tylko przy włączonym
  Time Machine; dziś dane odświeżają się z zamówieniami), „Historia” ma dzień. Nic nowego się nie zapisuje:
  `panel_activity` składa zdarzenia z chwil przy zamówieniach, pozycjach (dodane, na kuchnię, gotowe, wydane,
  anulowane; to samo danie łączy `private.merge_item_names`), płatnościach, dostawach, rezerwacjach, zmianach
  i inwentaryzacji. Stan sali w chwili (`panel_time_machine_day`, 0073, model `TimeMachineDay.at`,
  `timeMachineDayProvider`) został w bazie i w modelach z testami, ale ekran go już nie pokazuje (stare
  `panel_time_machine` dla jednej chwili zostało dla starszych wersji panelu).
  Doszła tylko chwila anulowania pozycji (`order_items.cancelled_at`, trigger). Model zdarzenia z polskimi tytułami
  jest w `table_core` (`ActivityEvent`). Logów nie ma w aplikacji mobilnej (usunięte na prośbę użytkownika);
  `panel_activity(p_member_id)` zostało w bazie.
- Dane lokalu (od 9.12.2026 w Ustawieniach lokalu, kategorie Lokal i Godziny otwarcia): widoczność w aplikacji,
  banner, dane, poziom cen, dane właściciela, godziny, dni wyjątkowe.
- Flota (`/flota`, uprawnienie `fleet`, 0045) w układzie jak Pracownicy (4.11.2026, prośba użytkownika: lista zamiast
  kafli; `SidePanel` z „Dodaj pojazd” i filtrami Rodzaj / Stan / Dziś, tabela `_VehicleTable`: pojazd z ikoną
  w kolorze rodzaju i odznaką „Nieużywany”, rejestracja, VIN, dzisiejszy dostawca z zieloną kropką, ostatnia
  notatka z „+N”, „Szczegóły”; kliknięcie wiersza albo „Szczegóły” otwiera okno pojazdu z prawej): `vehicles` (auto, skuter,
  rower, inny; nazwa, rejestracja unikalna
  w lokalu, VIN 17 znaków bez I/O/Q unikalny w lokalu (0046), w użyciu), `panel_save_vehicle`,
  `panel_delete_vehicle`. Od 0068 auto nie ma stałego dostawcy (`vehicles.member_id` zawsze puste): auto przypisuje się
  na dzień (`vehicle_days`, jedno auto i jeden dostawca na dzień, `panel_set_vehicle_day`, `panel_vehicle_days`) w oknie
  dnia Grafiku (`VehicleDayPicker`, zapisuje się od razu, poza szkicem) albo w Dostawach (stuknięcie dostawcy w pasku
  „na zmianie”); dostawca może też sam wybrać auto przy kontroli. Kontrola auta (`vehicle_checks`): w lokalu
  z aktywnymi pojazdami (`private.vehicle_check_required`) dostawca przed pierwszym kursem wpisuje przebieg i robi
  cztery zdjęcia dookoła (przód, tył, boki), a przed końcem zmiany to samo jeszcze raz (`staff_vehicle_status`,
  `staff_vehicle_check`; przebieg nie mniejszy niż ostatni, wymagany dla auta i skutera; od 25.11.2026 telefon
  pokazuje to od razu pod polem „Mniej niż ostatnio (130 km)”). Kontrolę robi tylko dostawca danego dnia (0098, niżej
  przy Grafiku). Bez kontroli początku
  kolejka nie daje mu kursów (`private.vehicle_ready` w `private.courier_queue`). Od 0101 (02.12.2026, prośba: „dopóki
  nie masz wybranego auta, nie można brać kursów”) bez auta nie dostaje kursu też ręcznie: przypisanie
  (`panel_takeaway_assign`) i łączenie w kurs (`panel_takeaway_merge`) z panelu, oddanie od innego dostawcy
  (`staff_delivery_handover`, automatycznie tylko do dostawcy z autem), a odebrać kursu nie może
  (`staff_delivery_pickup`; w telefonie „Odebrałem” wyłączone z „Najpierw wybierz auto”). `panel_couriers` zwraca
  `has_vehicle`: w Dostawach dostawca bez auta jest na czerwono „bez auta” i nie da się go wybrać.
  „Bez zdjęć” (0129, 30.12.2026, prośba użytkownika: „dodaj nowy status w dostawach Bez zdjęć, jeśli pracownik ma taki
  status, to możesz przydzielić go do kursu”): dostawca z autem przypisanym na dziś (`vehicle_days`), który nie zrobił
  jeszcze kontroli. `private.vehicle_assigned` (kontrola albo auto na dziś) decyduje o ręcznym przypisaniu, łączeniu,
  oddaniu kursu i „Odebrałem”; automatyczna kolejka dalej bierze tylko osoby z kontrolą (`vehicle_ready`).
  `panel_couriers.photos` i `Courier.photos`, w telefonie `VehicleStatus.canTake` (`can_take`), a karta kontroli
  zostaje jako przypomnienie. Od 0131 (30.12.2026, prośby użytkownika) kontrolę auta włącza i wyłącza Ustawienia
  lokalu → Dostawy → Dostawcy → „Kontrola auta” (`VehicleCheckCard`, zapis od razu, kierownik i właściciel;
  `restaurant_day_settings.vehicle_check`, `panel_set_vehicle_check`, domyślnie włączona; wyłączona: telefon nie pyta
  o auto, a dostawcy dostają kursy od razu). Telefon pokazuje tylko wolne auta: auto, które ma dziś ktoś inny, znika
  z listy do końca jego zmiany (`private.vehicle_taken`), a baza go nie przyjmie. Auto przypisane w panelu
  (`vehicle_days.from_panel`) jest w telefonie od razu, bez wyboru (`VehicleStatus.assignedVehicle`, odświeżane co
  15 s): wystarczy licznik, zdjęcia są nieobowiązkowe, także na koniec zmiany, gdy na początku ich nie było
  (`photos_required`). Test: `apps/staff/test/vehicle_assigned_test.dart`. Zdjęcia: image_picker 1280 px,
  jakość 72, prywatny zasobnik `vehicle-photos` (`{lokal}/{auto}/{dzień}/...jpg`, `private.can_use_vehicle_photos`).
  Telefon: `vehicle_check.dart` (`VehicleCheckScreen`), otwiera się po zeskanowaniu kodu i przy „Zakończ zmianę”,
  karta przypomnienia w Dostawach. Panel: „Szczegóły” w wierszu pojazdu i kliknięcie wiersza otwierają jedno okno
  przy prawej krawędzi nad tabelą (`VehicleDetailsSheet` w `fleet_screen.dart`, `SidePanelLayout.endSheet`,
  `SideSheetFrame(end: true)`, `vehicleDetailsSheetWidth` 600 px; 03.12.2026, prośba użytkownika: „Przebieg i zdjęcia
  zamień na Szczegóły, tam wszystkie informacje o pojeździe: na górze szczegóły auta, na dole przebieg i zdjęcia; okno
  po kliknięciu pojazdu usuń i zastąp tym”; wcześniej aparat „Przebieg i zdjęcia” z prawej od 25.11.2026 i okno
  pojazdu na środku): u góry „Szczegóły auta” (rodzaj, nazwa, rejestracja i VIN, „Pojazd w użyciu”; zmiana
  z uprawnieniem „Flota”, na dole „Usuń” i „Zapisz”), pod nimi Notatki, na dole „Przebieg i zdjęcia”
  (`VehicleChecksList` w `vehicle_days.dart`): 30 dni, dzień po dniu z przejechanymi km, w każdej kontroli wiersz
  z rodzajem, osobą, godziną i przebiegiem, pod nim zdjęcia z podpisanych adresów, kliknięcie powiększa. „Dodaj pojazd”
  otwiera to samo okno z samym formularzem. Ten sam pojazd drugi raz zamyka okno. Notatki o pojeździe (0047):
  `vehicle_notes` (autor z zalogowanego pracownika albo „Konto restauracji”, `private.note_author`),
  `panel_add_vehicle_note`, `panel_delete_vehicle_note`; w oknie „Szczegóły”, tabela pokazuje ostatnią. Stare „Uwagi” (`vehicles.note`) przeszły do notatek z autorem „Uwagi”.
- Stawki i zarobki (0046, 0047): w oknie pracownika rodzaj umowy („Umowa”: zlecenie, zlecenie – student do 26 lat,
  umowa o pracę; `staff_rates.contract`) oraz stawka brutto i netto za godzinę: wpisanie jednej liczy drugą
  (`Payroll` w `models.dart`, 2026 w przybliżeniu: składki 13,71%, zdrowotna 9%, PIT 12%; zlecenie koszty 20%;
  umowa o pracę koszty 250 zł i kwota zmniejszająca 300 zł miesięcznie, stawka liczona dla 168 h; student netto = brutto).
  W bazie tylko brutto: tabela `staff_rates` (czyta tylko uprawnienie `staff`, bo `staff_members` widzą wszyscy
  pracownicy), zapis `panel_set_staff_rate(member, grosze, contract)`. Netto zarobku liczy panel z umowy (szczegóły
  pracownika, kolumna „Zarobek” i kafel „Wynagrodzenia brutto” w statystykach zespołu).
  Statystyki pracownika (szczegóły w Zespole) i zespołu liczone za miesiąc kalendarzowy od 1. do ostatniego dnia
  w strefie czasowej lokalu (`private.month_range`, `p_month`; zmiana przez północ dzieli się między miesiące),
  przełącznik `MonthSwitcher`; zarobek = godziny × obecna stawka, w zespole tylko z uprawnieniem `staff`.
  Okresy przełącza jedna pigułka `StepSwitcher` („‹ 5–11 paź ›”, `weekLabel`; stuknięcie w napis wraca do bieżącego):
  tydzień w Grafiku i Czasie pracy, miesiąc (`MonthSwitcher`), dzień w Historii zamówień (z kalendarzem w pigułce).
- Godziny wybiera się kółkami jak w iOS (`showTimeWheel` w `table_core`, w panelu `pickTime`): zapętlone kółka,
  przeciąganie myszą, na telefonie od dołu. Zamknięcie lokalu, koniec zmiany i „do” w grafiku mogą być 24:00
  (`allowEndOfDay`, `TimeOfDay(hour: 24)`, w bazie `time '24:00'`, kolumny i sprawdzenia `closes > opens` to przyjmują).
  `min` i `max` zawężają kółka (np. do godzin otwarcia). Na iPhonie (iOS 16 i nowszy, od 13.12.2026, prośba
  użytkownika: „na iphone spróbujmy zastąpić ją oryginalnym wyborem godzin, który daje apple”) ten sam `showTimeWheel`
  otwiera w Table i Table for employees systemowy `UIDatePicker` w systemowym oknie od dołu (`TableGlass.pickTime`,
  metoda `pickTime` we wtyczce `table_glass`, `TimePickerSession`; kontroler UIKit nad Flutterem, bez widoku platformy;
  24:00 to 00:00 na kółkach), a gdy go nie ma, kółka Fluttera. Nie używać rozwijanych list do godzin na telefonie:
  `DropdownButtonFormField` na Androidzie otwierał listę na całą wysokość ekranu.
- Klienci (`/klienci`, uprawnienie `customers`, 0045): `panel_customers` łączy rezerwacje (bez blokad) i dostarczone
  zamówienia na wynos po koncie w aplikacji, telefonie (ostatnie 9 cyfr) albo imieniu: wizyty, nieobecności,
  zamówienia, wydatki, ostatnia wizyta, najbliższa rezerwacja. Od 03.12.2026 w nowym układzie (prośba użytkownika:
  „Klienci zaktualizuj do nowego UI”; wcześniej wąska lista po lewej bez liczb, 31.10.2026, i karta klienta w miejscu
  podsumowania): `SidePanel` z wyszukiwaniem (imię, telefon, firma, NIP, adres) i filtrami z liczbą klientów
  (Aplikacja Table, Wizyty: powracający / jeden raz, Skąd: rezerwacje / na wynos, Rezerwacje: najbliższa /
  z nieobecnością), po prawej kafle dla klientów po filtrach i tabela w kolejności ostatniej wizyty (klient z ikoną
  aplikacji i gwiazdką powracającego, firma albo adres, telefon, wizyty z nieobecnościami, na wynos, wydatki,
  najbliższa rezerwacja, „Szczegóły”). Kliknięty klient otwiera okno przy prawej krawędzi (`_CustomerSheet`,
  560 px): dane, cztery kafle, adres z aplikacji, notatki i historia (`panel_customer_history`). Klucz klienta
  liczy `private.customer_key` (0047; od 0059 najpierw telefon: numer z konta w aplikacji albo wpisany, ostatnie
  9 cyfr `private.customer_phone_key`, potem konto, potem imię, więc ten sam numer z aplikacji, panelu i rezerwacji
  to jeden klient). Klient z zamówienia na wynos dopisuje się sam do `restaurant_customers` (trigger
  `orders_remember_customer` przy przyjęciu i zmianie danych: imię, firma, NIP, ostatni adres), jest na liście od razu,
  a w karcie klienta widać firmę z NIP-em i adres (`panel_customers` zwraca `company`, `nip`, `address`). Notatki o kliencie: `customer_notes` (RLS: tylko obsługa lokalu,
  `has_staff_role`; goście ich nie widzą), `panel_add_customer_note`, `panel_delete_customer_note`, wspólny widżet
  `NotesView` (`shared/notes_view.dart`, Enter dodaje). Statystyki zespołu (`/zespol`, uprawnienie `stats`):
  `panel_team_stats` (godziny, zmiany, rachunki, pozycje, kursy, goście i pominięcia liczby gości, zarobek ze stawką widoczną od razu, sprzedaż na osobę) i `panel_team_summary`
  (obrót lokalu, goście, pominięcia; kafel „Wypłaty z obrotu” = wynagrodzenia brutto / obrót); okres
  Dzisiaj / 7 dni / 14 dni / W tym miesiącu (`TeamPeriod`, `p_from` albo `p_days` albo `p_month`).
- Opinie (Baza klientów → Opinie, `reviews_screen.dart`; od 03.12.2026 w nowym układzie, prośba użytkownika):
  `SidePanel` z wyszukiwaniem (gość, treść, odpowiedź) i filtrami Odpowiedź, Weryfikacja i Ocena kuchni zamiast
  przełącznika Wszystkie / Bez odpowiedzi / Zweryfikowane, kafle ze średnimi ze zweryfikowanych opinii, tabela (gość
  z weryfikacją, trzy oceny, początek treści, data, odpowiedź, „Odpowiedz” albo „Szczegóły”), a opinia w oknie przy
  prawej krawędzi (`_ReviewSheet`: oceny, cała treść, pole odpowiedzi z „Opublikuj odpowiedź” i „Usuń odpowiedź”,
  tylko kierownik i właściciel). Test trzech nowych ekranów: `test/side_sheet_screens_test.dart`.
- Okna z prawej nad całym panelem (30.12.2026, prośba użytkownika: „wyświetlanie szczegółów w Składniki i Popraw zmianę,
  lista oczekujących w rezerwacjach niech otwierają się z prawej i niech nakładają się na pozostałe elementy”):
  `showEndSheet` w `shared/side_panel.dart` (treść to `SideSheetFrame(end: true)`, zamyka „Zamknij”, Esc albo
  kliknięcie obok, `Navigator.pop` zwraca wynik jak w `showDialog`). Tak otwierają się składnik (`InventoryItemSheet`,
  też „Nowy składnik” w Menu), „Popraw zmianę” i „Dopisz zmianę” (`ShiftSheet`), Lista oczekujących
  (`WaitlistSheet`) i Pojemniki do ważenia (`InventoryContainersSheet`, edycja pojemnika nad nimi); wcześniej okna na środku. Nowe okno ze szczegółami albo edycją robimy tak samo, na środku zostają
  krótkie pytania i potwierdzenia. Test: `test/end_sheet_test.dart`.
- Bez zbędnych opisów, we wszystkich aplikacjach (30.12.2026, prośba użytkownika: „usuń niepotrzebne opisy
  WSZĘDZIE”; wcześniej to samo prosił dla pojedynczych ekranów): nie piszemy pod tytułem ani polem zdania, które
  powtarza nazwę, tłumaczy, jak działa funkcja, albo zapowiada „pojawi się tutaj”. `MessageView.message` jest
  opcjonalne: sam tytuł wystarcza, `message` tylko z powodem albo następnym krokiem. Zostają: skutki nieodwracalnych
  działań w oknach potwierdzenia, powód blokady albo braku uprawnień, błędy pól, dane i stany, zgody i prywatność
  (np. co widzi lokal po włączeniu lokalizacji), tryb testowy, sekrety pokazywane raz oraz to, gdzie znaleźć dane
  w obcym serwisie (Viva, Adyen, KSeF). Uprawnienia mają `note` tylko tam, gdzie sama nazwa nie mówi zakresu
  (`StaffPermission.note`); w TableDev bez opisów.
- Zakładki nie mają tytułów ani opisów (`PageHeader`: tylko akcje i rząd zakładek); nazwę widać w menu bocznym.
  Przyciski (`actions`) stoją po prawej w tym samym rzędzie co zakładki i filtry (`below`); osobny rząd nad nimi
  tylko z `actionsInRow: false`. Edycja sali ma same akcje (strefy są na planie).
  Przejście między zakładkami menu (`_tabPage` w `app.dart`) i zakładkami w ekranie (`TabContent`) ma ten sam ruch:
  wygaszenie i wjazd o kilka pikseli z dołu (`PanelMotion`, 220 ms). W Rezerwacjach wybór dnia, „Gość z ulicy”
  i „Nowa rezerwacja” są nad listą po prawej (z liczbą rezerwacji i gości), a „Na żywo”, odświeżanie i dźwięk
  na końcu rzędu filtrów.
- Restauracja zakłada konto w panelu mailem firmowym („Nowa restauracja? Załóż konto”), potwierdza mail
  i tworzy lokal (`panel_create_restaurant`: nazwa, NIP, miasto, adres, telefon, kuchnia; plan Free).
  Nowy lokal ma `restaurants.listed = false`: działa w panelu, ale goście go nie widzą, dopóki Table go
  nie zweryfikuje (weryfikacja: `update restaurants set listed = true`, poprawić też położenie `location`).
  Położenie na mapie (23.12.2026, zgłoszenie: „lokalizacja restauracji na mapie nie zgadza się z tą, która jest
  wpisana w danych lokalu”; `restaurants.location` było środkiem miasta i nikt go nie zmieniał razem z adresem):
  Ustawienia lokalu → Lokal → „Położenie na mapie” (`restaurant_location_card.dart`; kierownik i właściciel). Zapis
  „Dane lokalu” z nowym adresem sam szuka go i przestawia pinezkę; gdy pinezka stoi ponad 150 m od adresu, karta
  ostrzega i ma „Ustaw według adresu”, a „Wskaż na mapie” stawia ją ręcznie. Adres znajduje państwowa wyszukiwarka GUGiK (`AddressFinder`
  w `data/address_lookup.dart`, `services.gugik.gov.pl/uug`, bez klucza; jej wyniki wolno przechowywać, wyników Mapbox
  nie). Baza: `panel_restaurant_location`, `panel_set_restaurant_location`, `dev_set_restaurant_location` (0128, tylko
  punkty w Polsce, `private.poland_point`). TableDev ustawia położenie z adresu przy „Dodaj lokal” i podpowiada je przy
  „Zweryfikuj”. Wspólne elementy map: `MapButton`, `MapAttribution`, `RestaurantPin` w `delivery_map_screen.dart`.
  REVE i Domino's poprawione w bazie 23.12.2026, reszta to dane przykładowe. Test: `test/restaurant_location_test.dart`.
  Ja nadal nie zakładam kont ani nie wymyślam haseł: konto zakłada sama restauracja albo użytkownik.
- Pracownicy nie mają kont w panelu. Dodaje ich osoba z uprawnieniem `staff` w „Pracownicy” → „Zespół”
  (szczegóły ze statystykami `panel_member_stats`). Zakładka „Pracownicy” wygląda jak „People” w UniFi (od 0.28.0,
  wzory od użytkownika; `staff_screen.dart`; panel, filtry, uchwyt, `PanelAction` i `RowBadge` są wspólne z Logami,
  Flotą i Statystykami w `shared/side_panel.dart`).
  Po lewej panel (`SidePanel`, 288 px) z zakładkami Zespół / Stanowiska
  z ikonami jak w UniFi (`PanelTabs`, `AppIcons.list` i `AppIcons.userGear`; według uprawnień
  `staff`/`staff_logins` i `positions`), wyszukiwaniem (imię albo telefon), wyborem lokalu pod wyszukiwaniem
  (`_RestaurantPicker`, jak wybór firmy w UniFi; widzi go tylko osoba ze stanowiskiem ALL albo pełny dostęp
  właściciela, zmienia lokal całego panelu), „Dodaj pracownika” („Dodaj stanowisko” w Stanowiskach) i filtrami
  z liczbą osób (`FilterSection`: Stanowisko; Stan: Na zmianie / Aktywni / Nieaktywni / Zwolnieni, na start
  zaznaczeni Aktywni; pusta grupa nie filtruje; pola wyboru `PanelCheck` bez okrągłej poświaty po najechaniu). Panel
  zwija uchwyt na kresce między panelem a treścią (`_EdgeButton` w `SidePanelLayout`: prostokąt 20×40 z zaokrąglonymi
  rogami, od 1.11.2026 na prośbę użytkownika, wcześniej kółko; od 22.12.2026 klika się w polu 34×56 wokół niego,
  a strzałka i ramka są jaśniejsze), z animacją: panel
  odjeżdża w lewo i gaśnie, przycisk jedzie z kreską (280 ms, przy „Ogranicz ruch” od razu). Filtry, zwinięte grupy i zwinięcie panelu są wspólne dla Pracowników i Grafiku
  (`_panelProvider`). Grafik to osobna podzakładka (`ScheduleScreen`, `/grafik`) z tym samym panelem: wybór okresu
  i „Edytuj” / „Anuluj” / „Zapisz” są w panelu zamiast „Dodaj pracownika”, siatka bez zmian. Po prawej Zespół jako
  tabela (`_TeamTable`: pole wyboru, imię z odznakami ALL / Ty / Nieaktywny / Zwolniony, telefon, stanowisko jako
  znaczek z „+1” za dodatkowe, Teraz: zielona kropka „od 18:50”, godziny w tym tygodniu, kod). Zaznaczeni (tylko
  z uprawnieniem `staff`) dostają pasek nad tabelą (`_SelectionBar`: „Aktywny”, „Nieaktywny”, „Zwolnij”;
  `panel_set_staff_status`, 0075). Zwolniony (`staff_members.dismissed_at`) jest nieaktywny, kończy trwającą zmianę
  i znika z przyszłego grafiku, a jego godziny pracy zostają (usunięcie pracownika kasowałoby jego zmiany);
  „Aktywny” przywraca go. Siebie nie da się wyłączyć ani zwolnić. Kliknięty pracownik pokazuje szczegóły w oknie
  przy prawej krawędzi nad tabelą, jak we Flocie (03.12.2026, prośba użytkownika: „po kliknięciu na pracownika zamiast
  nowego okna niech pojawia się po prawej stronie w ten sam sposób”; wcześniej w miejscu tabeli z „‹ Zespół”):
  `_MemberDetails` jako `endSheet` (`SideSheetFrame(end: true)`, 640 px): dane, uprawnienia, kod i „Zmień kod”,
  statystyki z miesiąca; tak samo w Grafiku po kliknięciu nazwiska, nad grafikiem. Ten sam pracownik drugi raz
  zamyka okno. Nowego pracownika dodaje, a istniejącego
  zmienia („Edytuj” w szczegółach) okno obok panelu jak „Add New Person” w UniFi (`_MemberSheet` w `_SheetFrame`:
  imię i nazwisko, telefon, stanowisko jako karty po dwie z samą nazwą, bez opisów, i kartą „Nowe stanowisko”,
  dodatkowe stanowiska przyciskiem „+ Dodaj stanowisko”, umowa i stawka, kolor, przy zmianie „Aktywny” i „Usuń”;
  zapis `_persistMember`). Nowe stanowisko to to samo okno dla roli (`_RoleEditor`: nazwa, uprawnienia w grupach
  z „Zaznacz wszystkie”). „Nowe stanowisko” z okna pracownika otwiera okno stanowiska nad nim, a po zapisie wraca
  z nowym stanowiskiem zaznaczonym. Stanowiska jako tabela (`_PositionsTable`: nazwa, systemowe z kłódką,
  uprawnienia, liczba pracowników, „Szczegóły”). Kliknięte stanowisko otwiera okno przy prawej krawędzi nad tabelą,
  jak pracownik (03.12.2026, prośba użytkownika: „szczegóły stanowisk zrób tak jak resztę, czyli panel po prawej
  stronie”; wcześniej w miejscu tabeli z „‹ Stanowiska”): `_RoleEditor(end: true)` jako `endSheet`,
  `positionSheetWidth` 560 px: nazwa, uprawnienia w grupach, na dole kto ma to stanowisko, „Usuń” i „Zapisz”;
  ten sam wiersz drugi raz zamyka okno, „Dodaj stanowisko” je zamyka. Stanowiska systemowe (Kelner, Kucharz,
  Dostawca) nie mają „Usuń” ani pola nazwy, ale można im dodać uprawnienia (03.12.2026, prośba użytkownika:
  „w stanowiskach dodanych przez system nie da się usuwać, ale da się dodawać nowe uprawnienia”; wcześniej tylko
  podgląd): uprawnienia z systemu są zaznaczone z kłódką i nie da się ich odebrać (`StaffPosition.systemPermissions`),
  dodane przez lokal leżą w `staff_position_extras` (0106; wiersz systemowy jest wspólny dla wszystkich lokali),
  zapis `panel_set_position_extras` (uprawnienie `positions`, zapisuje tylko znane i nie z systemu, pusta lista
  usuwa wiersz), a `private.member_permissions` je dolicza, więc działają w panelu, w `has_permission` i w Table
  for employees. `Repository.positions` łączy je w `StaffPosition.permissions` (`withExtras`). ALL ma zawsze
  wszystkie, więc w oknie wszystko z kłódką i bez przycisków. Test: `test/staff_positions_test.dart`.
  `SegmentedTabs` ma podświetlenie (`_SlidingSegments`), które przesuwa się do wybranej opcji (`IconTabs` od 1.11.2026 bez pigułki).
  Od 16.11.2026 (prośba użytkownika, według zrzutu „Sprzedaż / Goście / Inwentaryzacja”) wszystkie opcje mają tę samą
  szerokość (najdłuższego napisu, a z `expand` równa część całej szerokości; `_RenderIndicatorRow._childConstraints`),
  a wybór można zrobić też przeciągnięciem po pigułce (`onSelect`, opcje pod myszą albo palcem).
  Zakładki w nagłówku panelu po lewej to `PanelTabs` (`shared/side_panel.dart`; 03.12.2026, prośba użytkownika ze
  zrzutami „Zespół | Stanowiska” i „Main” z dwiema ikonami): dwie strony to ikona i nazwa w obu, równej szerokości;
  trzy i więcej to wybrana z ikoną i nazwą, a pozostałe same ikony z nazwą w podpowiedzi (`SegmentedTabs(compact:
  true, expand: true)`, napis wjeżdża `AnimatedSize`, bez przeciągania po pigułce). Zawsze na całą szerokość panelu
  (03.12.2026, prośba użytkownika: „te zakładki mają być rozszerzone po całości”; wcześniej przy trzech pigułka
  miała szerokość treści): przy trzech wybrana ma dwie części szerokości (więcej, gdy nazwa się nie mieści), ikony
  dzielą resztę po równo, a szerokości przechodzą płynnie razem z podświetleniem (`_compactWidths`,
  `_RenderIndicatorRow.widths`). Trzy zakładki
  mają Statystyki (Sprzedaż, Goście, Inwentaryzacja), Drukarki i terminal (Etykiety, Paragony, Terminal) i Mapa
  (Kursy, Dostawcy, Historia); dwie: Pracownicy (Zespół, Stanowiska), Godziny pracy (Miesiąc, Tydzień) i Kody
  rabatowe (Kody lokalu, Dla gości). W testach niewybraną z trzech klika się `find.byTooltip`.
  Rozwijane listy wyboru (od 16.11.2026, prośba: „wszystkie menu takiego wyboru zmieniamy na podobny wygląd”, zrzut
  z UniFi) to `PanelSelect<T>` z `shared/panel_select.dart` zamiast `DropdownButtonFormField` (te same pozycje
  `DropdownMenuItem`, pole pamięta wybór samo i nie reaguje na zmianę `initialValue`, więc inna wartość początkowa
  wymaga nowego klucza): pole z ramką akcentu przy otwartej liście i strzałką w górę, pod nim ciemny panel o szerokości
  pola (`MenuAnchor` z `crossAxisUnconstrained: false`), wiersze 40 px, najechany jaśniejszy, wybrany z haczykiem
  i pogrubiony. Wspólny styl: `panelMenuStyle`, `panelMenuItemStyle`, `panelMenuCheck`; `PanelTheme` daje ten wygląd
  też menu „⋯” (`popupMenuTheme`) i liście ze wpisywaniem (`dropdownMenuTheme`, składniki w Dokumentach
  inwentaryzacji). Tylko panel; aplikacje na telefony zostają przy swoich wyborach. Wszystkie rozwijane menu
  (`PopupMenuButton`: „⋯”, wybór pojemnika, dodawanie działu i zniżki) otwierają się pod przyciskiem, nie na nim od
  środka (24.11.2026, prośba użytkownika: „wszędzie od dołu”): `popupMenuTheme.position = PopupMenuPosition.under`.
  Od 10.12.2026 (prośba użytkownika: „przyciski wyboru niech mają animację otwierania od środka, a nie od lewego
  dolnego rogu”) menu panelu otwierają się od środka: `PanelMenuPanel` w `shared/panel_menu.dart` (tło, ramka i cień
  w samym panelu, rośnie 0,92 → 1 od swojego środka i pojawia się z przezroczystości w 160 ms, przy „Ogranicz
  ruch” od razu). Używa go `PanelSelect` (`MenuAnchor` z przezroczystym `panelMenuAnchorStyle`, `clipBehavior:
  Clip.none` dla cienia) i `PanelPopupMenu` zamiast każdego `PopupMenuButton` w panelu (te same `PopupMenuItem`
  i `PopupMenuDivider`, `onSelected`, `child` albo `icon`; wyłączona pozycja bez wartości to nagłówek, np. imię
  i kod w menu pracownika). `DropdownPill` w `table_core` (Table: „Gdzie szukać”, „Sortuj”) też rośnie od środka.
  Test: `test/panel_select_test.dart`.
  Zaokrąglenie (16.11.2026, prośba użytkownika, według zrzutów „Nowe wydarzenie” i „Zespół / Stanowiska”): przyciski
  z obrysem i tekstowe (`outlinedButtonTheme`, `textButtonTheme`, więc też `PanelAction`) mają promień 10 jak
  przyciski wypełnione i pola, a nie kształt pigułki (`StadiumBorder`). Tak samo wybór daty: `StepSwitcher`
  (też `MonthSwitcher` i dzień w Historii zamówień) ma promień 10 i prostokątne strzałki (7), mini kalendarz
  w Kalendarzu zaznacza „dziś” prostokątem (6), a okno `showDatePicker` zaznacza dzień i rok prostokątem 10
  (`datePickerTheme`). Widok Kalendarza przełącza „D / T / M” (skróty klawiszowe bez zmian: D, W, M; T to „dziś”).
  Każdy pracownik ma czterocyfrowy kod, unikalny w lokalu
  (nadaje go baza przy dodaniu, trigger `staff_members_code`; zmiana: `panel_set_staff_code`, wpisany albo losowy).
  Kod widać stale w szczegółach (uprawnienie `staff_logins`, „Kody pracowników”, `panel_staff_codes`) i w aplikacji
  pracownika (`staff_my_codes`). Kod leży zaszyfrowany w Supabase Vault (`staff_codes.code_secret`), logowanie szuka
  po skrócie sha256 z lokalem. Po 10 błędnych kodach w 5 minut lokal wstrzymuje logowanie kodem
  (`station_login_failures`). Kod nie jest kontem Supabase Auth. Głównego stanowiska nie ma (usunięte w 0032):
  pracownicy logują się na każdym komputerze z panelem lokalu.
- Stanowisko systemowe „ALL” (`system_key = 'all'`): zawsze wszystkie uprawnienia, także przyszłe
  (`private.all_permissions()`, `private.position_permissions`). Nowe uprawnienie dopisujemy w `private.all_permissions()`
  i w `StaffPermission`. „ALL” ma Wiktor Godlewski (REVE); nadaje je tylko osoba z uprawnieniem `positions`.
- Logowanie pracownika w panelu jest jedno dla wszystkich zakładek (`panelMemberProvider`): kod QR z aplikacji
  Table for employees (`staff_scan`) albo czterocyfrowy kod na klawiaturze (`panel_member_login`). Bez zalogowanego
  pracownika każda zakładka pokazuje logowanie (`TabLoginGate`, bez opisu; „Właściciel: otwórz hasłem konta” pod kodem QR). Zalogować się może każdy pracownik w dowolnej zakładce: bez uprawnienia do niej `_RouteGuard` od razu przenosi go do pierwszej jego zakładki (kolejność `allPanelTabs`, zwykle Rezerwacje), z uprawnieniem zostaje. Nie loguje się tylko ktoś bez żadnej zakładki.
  Pasek boczny pokazuje zakładki zalogowanego pracownika; „Wyloguj” jest ikoną obok motywu, a „Zakończ zmianę”
  w menu pod jego kółkiem. Zakładka z pustym zbiorem w `_routePermissions` jest dla każdego (`canOpenRoute`):
  tak jest z „Informacje dla pracowników”. Właściciel otwiera panel hasłem konta restauracji (`ActingMember.account()`).
  „Wejdź na zmianę” (menu boczne, `ShiftScreen`) zaczyna zmianę i loguje pracownika. „Zakończ zmianę” jest w menu
  pracownika w górnym pasku (`EndShiftDialog`): pracownik potwierdza swoim kodem (`panel_member_end_shift` z `p_member_id`,
  kod innej osoby nie działa) albo kodem QR, który może zeskanować tylko on (`panel_login_tokens.purpose = 'end_shift'`,
  `for_member`; `staff_scan` kończy wtedy zmianę).
  Stanowisko na zmianę (0126, 21.12.2026, prośba użytkownika: „możliwość wybrania stanowiska, kiedy masz kilka; tylko
  przy rozpoczęciu zmiany, przy każdym następnym logowaniu ma się to nie pokazywać”): pracownik z kilkoma stanowiskami
  po kodzie na klawiaturze wybiera stanowisko w panelu (`ShiftPositionDialog`, „Anuluj” nie loguje), a po zeskanowaniu
  kodu QR w telefonie (`apps/staff/lib/shift_position.dart`). To z Grafiku na ten dzień jest pierwsze. Baza prosi
  o wybór (`choose_position` w `private.member_session` i `staff_scan`), dopóki trwająca zmiana nie ma
  `staff_shifts.position_id`; zapis raz na zmianę (`panel_set_shift_position`, `staff_set_shift_position`). Wybrane
  stanowisko widać w Godzinach pracy i w telefonie; uprawnienia to dalej suma wszystkich stanowisk. Testy:
  `test/shift_position_test.dart` w obu aplikacjach.
  Po 30 sekundach bez ruchu myszy i klawiatury panel sam wylogowuje pracownika i zamyka otwarte okna
  (`IdleLogout` w `MaterialApp.builder`, `kIdleLogoutSeconds`; ostatnie 10 s odlicza górny pasek).
  Kuchnia i Kompletowanie nie wylogowują pracownika. Pełny dostęp właściciela (`ActingMember.account()`, hasło konta)
  nie wylogowuje się sam: trwa do „Wyloguj” (tak chce użytkownik; bez odliczania w górnym pasku).
  Klawisze tylko liczą ruch, handler zwraca false (nic nie połyka).
  Wylogowanie konta restauracji (menu pracownika, ekran bez uprawnień) wymaga hasła konta (`signOutRestaurantAccount`).
- Uprawnienia (`StaffPermission`, grupy Sala, Zamówienia, Kuchnia, Zespół, Lokal, Wyniki): m.in. `orders_close`
  (zamykanie rachunków), `orders_cancel` (anulowanie pozycji z kuchni), `kitchen_settings`, `staff_logins`,
  `schedule`, `timesheet`, `positions`. Menu boczne pokazuje zakładki według uprawnień konta,
  w zakładce przyciski według uprawnień zalogowanego pracownika (`memberPermissionsProvider`).
  Konto telefonu pracownika dostaje rolę obsługi (`restaurant_staff`, trigger `staff_members_account`), więc
  zamówienia w aplikacji używają funkcji `panel_*` z `p_member_id` (wymagana trwająca zmiana). Zamówienia zapisują
  pracownika (`opened_by_member`, `created_by_member`), kuchnia pokazuje jego imię na bileciku.
- Grafik (podzakładka „Grafik” `/grafik` w grupie Pracownicy, `ScheduleScreen`, uprawnienie `schedule`): pracownik zgłasza w aplikacji, od której do której może
  pracować (`staff_submit_hours`, `staff_delete_hours`, `staff_my_schedule`), przełożony przyjmuje (także ze
  zmienionymi godzinami), odrzuca albo sam wpisuje godziny (`panel_decide_hours`, `panel_add_hours`,
  `panel_delete_hours`) albo daje wolne (`panel_set_day_off`, stan `off` bez godzin, niebieski, ikona słońca).
  Po decyzji pracownik nie może zmienić tego dnia. Grafik w panelu jest tylko do odczytu, dopóki ktoś nie kliknie
  „Edytuj”: wtedy decyzje zbierają się jako niezapisane zmiany (`scheduleDraftProvider`, kropka w dniu, „Cofnij zmianę”)
  i trafiają do bazy naraz po „Zapisz” (`panel_save_schedule`, 0054, wszystkie albo żadna); pracownicy widzą je dopiero
  wtedy. Szkic przeżywa przejście do innej zakładki i automatyczne wylogowanie, znika, gdy zaloguje się ktoś inny.
  Panel pokazuje cały okres lokalu (tydzień, 2 tygodnie albo cały miesiąc tydzień pod tygodniem, `schedulePeriod`,
  `periodWeeks`), aplikacja Table for employees ten sam okres (okres pobiera od nowa przy otwarciu Grafiku). Okres, na który pracownicy zgłaszają
  godziny, ustawia lokal w „Ustawienia lokalu” → „Grafik pracowników” (`schedule_period`: week, two_weeks, month;
  pary tygodni liczone od poniedziałku 5.01.2026, `staff_my_jobs` zwraca okres). Czas pracy: Management → „Godziny pracy”.
  Od 0056: dzień bez zgłoszenia to „Niedostępny” (pracownik może też sam zgłosić „Nie mogę”, `staff_mark_unavailable`,
  stan `unavailable`); takiej osobie nie da się wpisać zmiany (`panel_add_hours`/`panel_decide_hours` odmawiają), tylko
  wysłać propozycję (`panel_propose_hours`, stan `proposed`, fioletowy), którą pracownik przyjmuje albo odrzuca w aplikacji
  (`staff_answer_proposal`; odrzucenie = niedostępny). Termin zgłaszania: „Ustawienia lokalu” → „Grafik pracowników”
  (`schedule_deadline_dow`, `schedule_deadline_time`: ostatni wybrany dzień tygodnia przed początkiem okresu o godzinie,
  `private.schedule_deadline`); po nim aplikacja nie przyjmuje zgłoszeń (`check_schedule_deadline`). Okno zgłaszania
  (0081, 9.11.2026, prośba użytkownika): pracownik zgłasza godziny i „Nie mogę” tylko na jeden okres, pierwszy po
  bieżącym, którego termin jeszcze nie minął (bez terminu: następny okres); ani wcześniej, ani później
  (`private.schedule_window`, `private.schedule_period_end`, `check_schedule_window` w `staff_submit_hours`
  i `staff_mark_unavailable`; wycofanie `staff_delete_hours` bez zmian). Aplikacja: `staff_schedule_window`
  (`scheduleWindowProvider`, okno i termin). Od 0062 godziny
  mogą iść przez północ (koniec wcześniej niż początek = następny dzień, np. 18:00–02:00 to 8 h; w bazie
  `ends <> starts`), w panelu „następnego dnia” przy godzinach i suma godzin z doliczoną dobą. Uwaga pracownika
  na tydzień (`staff_week_notes`, `staff_set_week_note`; w panelu ikona przy nazwisku). Pracownik może mieć kilka
  stanowisk (`staff_member_positions`, `panel_set_member_positions`, okno pracownika „Dodatkowe stanowiska”; uprawnienia
  to suma, `private.member_permissions`, dostawca: `private.is_courier`), w grafiku stanowisko na dzień
  (`staff_schedule.position_id`, wybór w oknie dnia, widać w aplikacji). Dostawca danego dnia (0098, 25.11.2026,
  prośba użytkownika: „jeśli pracownik danego dnia nie pracuje jako Dostawca, nie musi wpisywać licznika i robić
  zdjęć”; `private.courier_today`, `private.position_is_courier`): najpierw stanowisko wybrane przy rozpoczęciu
  zmiany (0126), a gdy go nie ma, przyjęte godziny w Grafiku na ten dzień ze
  stanowiskiem decydują (stanowisko z „deliveries” = dostawca, inne = nie); bez stanowiska w Grafiku na ten dzień
  decyduje główne stanowisko (bez głównego: dowolne, jak dawniej). Dzień = początek trwającej zmiany (zmiana otwarta
  ponad 20 h liczy się do dziś). Na tym stoją kolejka kursów (`private.courier_queue`, więc też mapa, przydział
  i oddanie kursu), kontrola auta (`staff_vehicle_status.required`), `is_courier` w `staff_my_jobs`
  i `staff_deliveries` (wymuszona lokalizacja i zakładka Dostawy w telefonie) oraz `staff_share_locations`.
  W REVE stanowiska „Właściciel” i „Menadzer” mają zaznaczone „Dostawy (kurier)”, więc bez Grafiku ich osoby są
  dostawcami; Wiktor (ALL + Dostawca) jest dostawcą tylko w dni z Grafikiem jako Dostawca. Pod siatką: przyjętych osób, godziny pracy dnia
  i ile osób na jakim stanowisku; kolumna „Tydzień” z godzinami pracownika.
- Statystyki (Management) w układzie jak Pracownicy (4.11.2026, prośba użytkownika; kafle i wykresy zostały): po
  lewej zwijany panel (bez wyszukiwania) z zakładkami Sprzedaż (`panel_sales_stats`), Goście (dawniej „Rezerwacje
  i goście”, krótsza nazwa od 11.11.2026, żeby zmieściły się trzy zakładki) i Inwentaryzacja (niżej)
  i w Sprzedaży filtrami z liczbą rachunków w okresie: Rodzaj zamówienia (Na miejscu, Dostawa, Odbiór
  osobisty) i Obsługa (kto otworzył rachunek, „Bez przypisania” na końcu). Filtry liczy baza (0076:
  `panel_sales_stats(p_kinds, p_members)`, `''` = bez przypisania, liczby bez filtrów w `facets`; stara wersja bez
  filtrów usunięta, bo domyślne parametry obsługują starsze panele); w panelu `SalesQuery` z filtrami po przecinku.
  Okres 7D / 30D / 90D stoi w prawym górnym rogu treści, nad kaflami (5.11.2026, prośba użytkownika; wcześniej
  w panelu jako „7 dni”). W „Goście” kafel „Polubienia” (wszystkie i „+N w tym okresie”, także plan Free)
  i wykres nowych polubień dzień po dniu (`panel_stats` od 0063: `likes`, `likes_total`); kafle mają równą wysokość. W Sprzedaży tabela „Sprzedaż w godzinach” (godziny z zamówieniami: liczba, kwota, na miejscu,
  dostawa, odbiór osobisty, wiersz „Razem”; `hourly` z `dine_in`, `delivery`, `pickup` od 0062). Historia zamówień jest osobną zakładką w grupie Rezerwacje.
  Inwentaryzacja (0086, 11.11.2026, prośba użytkownika: „średnie zużycie dziennie i prognoza »wystarczy na ok. X
  dni«”; `features/stats/inventory_stats_view.dart`, `panel_inventory_usage`, `InventoryUsageReport`): zużycie to
  sprzedaż z receptur oraz usunięcia ze stratą albo posiłkiem pracowniczym (bez przekazań i zwrotów), dzień po dniu
  w dniach lokalu (z zamknięciem dnia). Średnio dziennie = zużycie w okresie 7D / 30D / 90D podzielone przez dni
  okresu albo dni od dodania składnika; „Wystarczy na” = stan teraz / średnia („ok. 4 dni”, `inventoryDaysText`;
  „Brak” przy stanie zero); „Zamówić” = kiedy stan dojdzie do progu „Powiadom o zamówieniu przy” („Teraz”, „za ok.
  3 dni”). Kafle (do zamówienia, wystarczy na mniej niż tydzień, najszybciej się skończy, składniki ze zużyciem),
  tabela od składnika, który skończy się najszybciej, i wykres zużycia dzień po dniu klikniętego składnika. Filtry
  w panelu: Stan (do zamówienia, mniej niż tydzień, bez zużycia) i Lokalizacja. Baza wpuszcza z `stats` albo
  uprawnieniem inwentaryzacji; stan teraz liczy wspólne `private.inventory_stock` (też `panel_inventory_stock`
  i `staff_inventory`).
- Role w `restaurant_staff`: owner, manager, staff. Kierownik i właściciel zmieniają salę, menu, dane lokalu
  i odpowiadają na opinie. Obsługa prowadzi rezerwacje. Uprawnień pilnuje baza (RLS i funkcje `panel_*`).
- Rezerwacje i plan sali tylko w planie Pro. Plan Free widzi opinie, menu, lokal i statystyki wyświetleń.
- Dane właściciela („Ustawienia lokalu” → „Lokal” → „Dane właściciela”, 0043): tabela `restaurant_owner_details` (imię i nazwisko,
  telefon, e-mail, nazwa firmy, NIP, adres firmy), RLS: czyta tylko kierownik i właściciel (`has_staff_role manager`).
  W panelu tylko do odczytu; zmienia je zespół Table w TableDev (strona lokalu → „Dane właściciela” → „Edytuj”,
  `dev_set_owner_details`, 0115, od 11.12.2026; te same sprawdzenia NIP, e-maila i telefonu).
  `panel_set_owner_details` ma tylko rola serwisowa (0044). Nie ma ich w aplikacji Table ani w Table for employees. NIP z rejestracji lokalu
  trafia tutaj (`restaurants.nip` jest puste, bo kolumny `restaurants` są publiczne dla gości).
- Limit osób w jednej rezerwacji z aplikacji ustawia lokal (`restaurants.max_party_size`, 1–30, domyślnie 12).
- Zadatek (0051): lokal ustawia, od ilu osób i ile za osobę (`deposit_min_party`, `deposit_per_person_grosze`,
  `panel_set_deposit`). Gość płaci zaraz po rezerwacji (`guest_pay_deposit_test`, tryb testowy); anulowanie płatności
  odwołuje rezerwację. Zadatek odejmuje się od rachunku (`orders.deposit_grosze`), w podsumowaniu dnia jako karta online.
  Odwołanie zwraca zadatek (`refunded`), nieobecność nie. Panel pokazuje KOD i ZADATEK przy rezerwacji.
- Lista oczekujących (0052, `waitlist_entries`): gość zapisuje się, gdy nie ma wolnych godzin (przedział godzin,
  notatka; najwyżej 3 miejsca naraz; okno `features/booking/waitlist_sheet.dart`, godziny „Od” i „Do” kółkami co pół
  godziny w godzinach otwarcia), w „Moje” widzi wpis i propozycję lokalu. Panel → Rezerwacje: przycisk z liczbą
  oczekujących, okno z prawej z gośćmi, „Zaproponuj godzinę” (`panel_offer_waitlist`) i usuwanie; rezerwacja gościa w tym lokalu
  tego dnia zamyka wpis (trigger).
- Rezerwacje odświeżają się na żywo (Supabase Realtime na tabeli `reservations`).
  Nowa rezerwacja z aplikacji: dźwięk i powiadomienie Table z przyciskiem „Pokaż” (`ReservationAlerts`), systemowe
  powiadomienie Windows tylko, gdy okno panelu jest w tle.
- Plan sali: strefy w `floor_zones`, stoliki w `dining_tables` z pozycją środka w cm (`x_cm`, `y_cm`),
  obrotem i kształtem, ściany w `floor_walls` (0107). Stolika z przyszłymi rezerwacjami nie da się usunąć
  (trigger), trzeba go wyłączyć.
- Edycja sali działa jak UniFi Design Center (od 1.11.2026, prośba użytkownika; `floor_screen.dart`, obsługa myszy,
  dotyku i klawiatury w `floor_plan_input.dart`, geometria w `plan_geometry.dart`). Plan na całą kartę, nad nim
  pływające panele: strefy i „+” w lewym górnym rogu, po prawej właściwości (nic nie zaznaczone: „Dodaj na plan”
  z gotowymi stolikami 2-, 4-, 6-osobowym, okrągłym, miejscem i elementem stałym do przeciągnięcia albo kliknięcia,
  pod nim Strefa; jedna ściana: „Ściana”; kilka zaznaczonych: wyrównanie, równe odstępy, Duplikuj, Usuń), w lewym
  dolnym rogu Cofnij, Ponów, Dopasuj, Przybliż, Oddal i podziałka, na dole pasek narzędzi (`IconTabs`): Zaznacz V,
  Przesuń widok H, Ściana W, Pokój P, Element stały R, Stolik T, Miejsce M, z podpowiedzią nad paskiem (przy
  zaznaczaniu tylko wtedy, gdy nic nie jest zaznaczone). Od 2.11.2026 (użytkownik: „tragiczna pod względem
  działania”): kierownik (`canManage`) edytuje od razu, bez „Edytuj układ” (`_loadDraft` w build: na start, po
  zapisie na świeżych danych z id i po „Odrzuć zmiany”; nagłówek „Odrzuć zmiany” i „Zapisz układ”, oba tylko przy
  zmianach); reszta obsługi widzi salę na żywo. Pola w panelu po prawej zapisują się po Enter albo wyjściu z pola
  (`_Commit`, bez „Zastosuj”; zły wpis wraca do bieżącej wartości), a zmiana z panelu nie zabiera zaznaczenia
  (`_update`); kliknięcie planu po wpisie oddaje planowi klawiaturę (plan prosi o fokus jeszcze raz po zdarzeniu,
  bo pole oddaje go całemu ekranowi). Widok (`PlanView`: skala px/cm i przesunięcie) zmienia tylko obraz: kółko
  myszy przybliża wokół kursora, gładzik i dwa palce przesuwają i przybliżają, przeciąganie pustego miejsca,
  spacja, środkowy przycisk albo „Przesuń widok” przesuwa, Ctrl+0 dopasowuje, Ctrl+plus/minus. Zaznaczanie: klik
  (stolik także za krzesło, ściana za odcinek), Shift albo Ctrl dodaje, ramka tylko z Shift albo Ctrl po pustym
  miejscu (obiekty, które przecina, też ściany), Ctrl+A. Prawy przycisk: menu (`_contextMenu`; na obiekcie
  Duplikuj, Obróć o 90° (bez niego przy samych ścianach), Kopiuj, Usuń, na ścianie „Podziel ścianę tutaj”, na
  pustym miejscu Wklej, Zaznacz wszystko, Dopasuj widok). Przeciąganie przesuwa całe zaznaczenie, a złapany obiekt
  staje na kratce co 10 cm (linie prowadzące do krawędzi i środków innych obiektów mają pierwszeństwo, Alt bez
  przyciągania), strzałki o 10 cm (Shift 50, Alt 1). Jeden zaznaczony stolik albo element ma uchwyty: rogi i boki
  (wymiary co 5 cm, przeciwna krawędź stoi), kółko obrotu nad krzesłami (co 15°, Shift co 1°), krzesła (krzesło
  zaznaczonego stolika przesuwa samo krzesło, niezaznaczonego łapie cały stolik). Przestawiane krzesło przyciąga
  się (do 6 px, Alt bez przyciągania) do osi stolika (środek boku) i do innych krzeseł tego stolika w pionie albo
  poziomie, z krótką linią pomocniczą przez blat albo od krzesła do krzesła (08.12.2026, prośba użytkownika;
  `snapChair`, `chairGuides` w `floor_canvas.dart`, `_guideLines`; na okrągłym stoliku zostaje w tej samej
  odległości od środka). Nazwa stolika i miejsca stoi na środku blatu (08.12.2026, prośba; wcześniej `OverflowBox`
  dawał kolumnie wysokość pola klikania i nazwa stała u góry blatu).
  Ściany od 8.12.2026 (prośba użytkownika: „ściany działają tragicznie, nie łączą się w punktach, nie tak jak
  w UniFi Design Center”; wcześniej obrócone prostokąty 12 cm w `floor_elements`, których końce po zaokrągleniu
  kąta rozjeżdżały się o kilka cm): ściana to odcinek od punktu do punktu w pełnych cm z grubością
  (`floor_walls`: `x1_cm`, `y1_cm`, `x2_cm`, `y2_cm`, `thickness_cm` 4–100, domyślnie 12; model `FloorWall`,
  `wallsProvider`, zapis razem z układem w `saveFloor`). Ściany o dokładnie tym samym końcu są połączone
  (`wallJoints`): rysunek (`wallOutlines`, `_WallPainter` w `floor_canvas.dart`) domyka narożniki skosem, a gdzie
  schodzą się trzy ściany albo kąt jest bardzo ostry, dokłada wielokąt środka. Przeciągnięcie punktu (kropka na
  końcu ściany; zaznaczona ściana ma uchwyty na obu końcach) przesuwa koniec wszystkich ścian w tym punkcie
  (`_JointGesture`, `_moveJoint`): łączy się z innym punktem do 10 px, wyrównuje poziomo albo pionowo do drugiego
  końca i do innych punktów (6 px), poza tym kratka co 5 cm (Alt co 1 cm). Przeciągnięcie samej ściany połączonej
  z innymi przesuwa ją tylko w poprzek (co 5 cm), a sąsiednie ściany się rozciągają (`moveWalls`); przesunięcie
  kilku obiektów naraz przesuwa też ich punkty. Rysowanie (W): klik w kolejne narożniki, punkt łączy się
  z punktem innej ściany (10 px), a kliknięty środek innej ściany dzieli ją w tym miejscu (8 px,
  `_splitWallAt`); poza tym kąt co 15° z wyrównaniem do innych punktów (Shift dowolny). Wpisane cyfry podczas
  rysowania to długość („350” cm, „3,5” albo „4 m” metry, `parseLengthCm`), Enter stawia ścianę w kierunku
  kursora. Zamknięcie obrysu w punkcie startu, Enter, Esc, dwuklik albo prawy przycisk kończy i wraca do
  zaznaczania (`_finishWall`). Pokój (P): przeciągnięcie od narożnika do narożnika daje cztery połączone ściany,
  zaznaczone (`_finishRoom`, najmniej 30 cm). `tidyWalls` usuwa ściany zerowej długości i powtórzone. Panel
  „Ściana” (`_WallInspector`): kąt, Długość (przesuwa drugi koniec wzdłuż ściany razem z połączonymi), Grubość,
  „Podziel” (na pół, punkt w środku do przeciągnięcia, np. pod wnękę), Duplikuj, „Usuń ścianę”. Na planie
  długości ścian (zaznaczonych, pod kursorem, rysowanej), kropki punktów przy rysowaniu i kółko przyciągnięcia.
  Migracja 0107 przepisała dawne ściany (prostokąty o krótszym boku 12 cm) na odcinki i złączyła końce bliżej
  niż 8 cm. Panel sprzed 0107 (0.55.0 i starsze) ich nie pokazuje.
  Plan nie ma ramki strefy (8.12.2026, prośba: „usuń kwadrat w Edycja sali i w Rezerwacje, w którym jest plan
  sali”): kratka i podłoga na całej karcie (`_GridPainter`, `planFloor`), obiekty mogą stać w dowolnym miejscu
  ±200 m (`planLimitCm`, sprawdzenia `x_cm`/`y_cm` w bazie od 0107), a widok dopasowuje się do obiektów, ścian
  i podkładu (`floorBounds`, `PlanView.fit`; pusta strefa pokazuje dawne wymiary `floor_zones.width_cm`
  × `height_cm`, których panel już nie zmienia). Panel Strefa ma tylko nazwę.
  Podkład (8.12.2026, prośba: „dodaj możliwość wgrania planu pomieszczenia, żeby precyzyjnie odwzorować
  pomieszczenie jak w UniFi Design Center”): Strefa → „Plan pomieszczenia” → „Wgraj plan” (PNG, JPG albo WebP,
  `floor_plan_file.dart`: dłuższy bok najwyżej 4096 px, PNG zostaje PNG do 12 MB, reszta JPG 90 na białym tle;
  PDF nie). Plik w prywatnym zasobniku `floor-plans` (`<lokal>/plan-<ms>.png|jpg`, tylko kierownik i właściciel,
  `private.can_manage_floor_plan`; panel pobiera go `download`, `floorPlanBytesProvider`), położenie i wymiary
  w cm w `floor_zones.plan_path`, `plan_x_cm`, `plan_y_cm`, `plan_width_cm`, `plan_height_cm`, `plan_opacity`
  (`FloorPlanImage`), zapis z układem. Po wgraniu plan wypełnia widok i od razu włącza się „Ustaw skalę”: dwa
  kliknięcia na planie w punktach o znanej odległości (Shift poziomo albo pionowo), potem wpisana długość, a plan
  skaluje się wokół pierwszego punktu. „Przesuń” przeciąga plan, suwak „Widoczność” 10–100%, oko chowa go na
  czas pracy, „Zmień plik”, „Usuń plan”. Podkład widać tylko w Edycji sali, pod stolikami i ścianami;
  Rezerwacje go nie pokazują. Plan i pływające panele mają osobne warstwy (`RepaintBoundary`), żeby ruch myszy
  nie odrysowywał cieni paneli. Delete usuwa zaznaczenie (pyta tylko o zapisane stoliki), Ctrl+C/V/D kopiuje
  kilka obiektów naraz (ściany też), Ctrl+Z i Ctrl+Shift+Z albo Ctrl+Y.
  Na żywo ten sam plan: klik stolika pokazuje jego rezerwacje, przeciąganie przesuwa widok. Rezerwacje używają
  `FloorCanvas` bez widoku (plan dopasowany do stolików i ścian strefy; podpis stolika może wystawać poza mały
  blat, `OverflowBox`). Zmiana nazwy strefy przenosi też jej elementy i ściany, a usunięcie pustej strefy usuwa
  jej elementy stałe i ściany.
- Kliknięcie stolika na planie w „Rezerwacjach” otwiera menu tylko w obszarze planu, obok stolika i jego krzeseł.
  W menu „Nowa rezerwacja” otwiera okno z tym stolikiem. W „Nowej rezerwacji” stolik: „Dobierz automatycznie”
  albo „Wybierz stolik”. „Edycja sali” pokazuje zajętość stolików tylko teraz (bez innej godziny).
- Stanowiska (`staff_positions`) mają uprawnienia, np. Kelner: rezerwacje, plan, zamówienia. Pracownika łączy się
  z kontem w oknie pracownika („Konto w panelu”, `panel_link_staff_account`). Konto obsługi ma wtedy uprawnienia
  stanowiska (`private.has_permission`, `panel_my_permissions`). Kierownik i właściciel mają wszystkie.
- Zamówienia (`orders`, `order_items`, tylko Pro): zakładka „Zamówienia” widoczna z uprawnieniem `orders`.
  Rachunek otwiera się przy pierwszej pozycji, jeden otwarty na stolik; przed nim pytanie o liczbę gości (0056,
  `orders.guests`, „Pomiń” = `guests_skipped`, liczy się w statystykach; z rezerwacji liczba osób z niej; zmiana w nagłówku
  rachunku, `panel_set_order_guests`; u kelnera `_GuestsSheet`). Przy zamykaniu gotówką „Bez reszty”: reszta idzie do
  napiwku pracownika, który przyjmuje płatność. Nagłówek Zamówień: zegar, „W kuchni: N” (zamówienia z pozycjami
  na kuchni) i „Średnio” (`panel_kitchen_stats`, ostatnia godzina albo dziś). Stolik z rachunkiem jest podświetlony
  na zielono, a gdy ktoś nabija pozycje (panel albo aplikacja kelnera, stan new) na żółto z „Nabijane…”.
  Podział rachunku już przy nabijaniu (0058): pasek „Dla: Wspólne / Osoba 1 / Osoba 2 / +” nad pozycjami, nowe
  pozycje idą do wybranej osoby (`order_items.guest_no`, `p_guest` w `panel_add_order_item`), przeniesienie w menu
  pozycji (`panel_set_items_guest`), kwoty osób w pasku; przy zamykaniu „Po pozycjach” jednym kliknięciem wybiera
  pozycje osoby (`PersonBadge`, `person_badge.dart`). Telefon w „Nowe zamówienie” zaczyna się od „+48 ”.
  Przy stoliku i w nagłówku rachunku czas
  oczekiwania na danie (od najstarszej pozycji wysłanej na kuchnię, a niewydanej; `PanelOrder.waitingSince`, kolory
  według progów kuchni). Lista stolików ma na górze „Nowe zamówienie” (`NewOrderDialog`, `takeaway_form.dart`):
  w lokalu (wybór stolika), na dostawę albo na odbiór. Dostawa i odbiór (0055) wymagają imienia i nazwiska albo nazwy
  lokalu, telefonu, „opłacone” albo „do opłacenia”, a dostawa też ulicy, numeru domu/lokalu i miasta; NIP i komentarze
  (do zamówienia oraz tylko dla pracowników, `staff_note`) są opcjonalne. Kuchnia nie widzi treści komentarza dla
  pracowników, tylko „Jest komentarz dla pracowników” (`KitchenTicket.hasStaffNote`, 02.12.2026, prośba: „komentarz
  od pracowników nie może wyświetlać się na kuchni, zastąp to informacją, że taki komentarz istnieje”). Po telefonie widać liczbę i kwotę wcześniejszych
  zamówień (`panel_customer_lookup`, ostatnie 9 cyfr `private.phone_key`); od 02.12.2026 dane znanego klienta
  uzupełniają się same po wpisaniu numeru (prośba: „automatycznie ma uzupełniać dane po wpisaniu numeru telefonu,
  uzupełnione dane mają obramówkę w kolorze firmy”): tylko puste pola (miasto nadpisuje), z obramówką w kolorze
  akcentu, dopóki ktoś ich nie zmieni, i napisem „Dane uzupełnione z ostatniego zamówienia”; inny numer cofa pola
  uzupełnione dla poprzedniego, a nieruszane. Przy edycji zamówienia nic się samo nie dopisuje, dopóki numer się
  nie zmieni („Uzupełnij dane” robi to ręcznie). Pod telefonem od razu żółta ramka z komentarzami tylko dla
  pracowników z wcześniejszych zamówień tego numeru (różne, najnowsze pierwsze, do 10; `panel_customer_lookup.staff_notes`,
  0102, prośba: „wszystkie komentarze tylko dla pracowników mają się wyświetlać automatycznie po wpisaniu numeru”).
  Zamówienie powstaje jako szkic (`fulfillment = 'draft'`, `panel_takeaway_create`, sekcja „Na wynos · do przyjęcia”
  na liście stolików), dania dokłada się z menu, „Przyjmij” z czasem przygotowania (`PrepTimePicker`,
  `shared/prep_time.dart`, też w Dostawach: 30, 45, 60 min albo „Inny” z oknem na własny czas 5–240 min; od 02.12.2026
  bez 15 min, prośba: „możliwość wpisania niestandardowego czasu oczekiwania i usuń 15 min”) wysyła je na kuchnię i do Dostaw
  (`panel_takeaway_submit`), „Porzuć” je usuwa (`panel_takeaway_discard`), dane zmienia `panel_takeaway_update`.
  Opłacone z panelu to `payment_choice = 'prepaid'` (dostawca nic nie pobiera, w zamknięciu płatność „inne”).
  Zamówienie na godzinę (0057, tylko dostawa i odbiór; w panelu „Na kiedy” w formularzu, w aplikacji gościa „Kiedy”
  w koszyku z dniami i godzinami co 15 min w godzinach otwarcia, `RestaurantDetail.orderSlots`): `orders.scheduled_for`,
  sprawdza `private.check_scheduled` (gość: nie wcześniej niż wyprzedzenie kuchni, min. 15 min, w godzinach otwarcia;
  oba do 7 dni). Przyjęcie (`private.takeaway_plan`) daje `promised_at = scheduled_for`, a pozycjom `sent_at` równe
  godzinie minus wyprzedzenie z ustawień kuchni (`restaurants.kitchen_lead_pickup_min` 20 / `kitchen_lead_delivery_min`
  40); do tego czasu `orders.kitchen_at` jest ustawione, dostawca nie jest przydzielany (`dispatch_deliveries`),
  a pg_cron co minutę (`table_release_scheduled`, `private.release_scheduled`) czyści je po czasie, co przez trigger
  `orders_dispatch` przydziela dostawcę. Godzinę zmienia się (`panel_takeaway_update`, klucz `scheduled_for`),
  dopóki zamówienie nie weszło do kuchni.
  Przy daniu (przycisk ołówka na kafelku albo okno wariantów) zmiana składników: od 02.12.2026 „Normalnie / Podwójnie /
  Potrójnie” (prośba: „Bez i Więcej przy zamawianiu zastąp Normalnie, Podwójnie, Potrójnie”; wcześniej „Bez / Normalnie /
  Więcej”) dla składników receptury, a dowolny inny składnik „Normalnie”, „Podwójnie” albo „Potrójnie” (od 0101 też
  `normal`, prośba: „jak chcesz dodać składnik, niech też będzie Normalnie”; `ChangeKind.customChoices`;
  `order_items.changes`, `kind` `normal`/`double`/`triple`, `p_changes` w `panel_add_order_item`; wspólne `ChangeKind` w `table_core`). Dawne `without`
  i `extra` zostają w starych zamówieniach i baza je dalej przyjmuje (0100, `private.item_changes`), bo starsza wersja
  aplikacji na telefonie może je wysłać. Kuchnia i etykiety pokazują „PODWÓJNIE …”, „POTRÓJNIE …” (dawne „BEZ …”,
  „WIĘCEJ …”), magazyn zdejmuje składnik 2 albo 3 razy (bez: 0, więcej: 2; `private.order_item_inventory`). To samo
  u kelnera w Table for employees (wybór pod nazwą składnika, bo trzy obok nie mieszczą się na telefonie). Suwaki list mają odstęp od rogów kart (`scrollbarTheme` w `PanelTheme`). Cenę, nazwę i VAT liczy baza z menu
  (`panel_add_order_item`), zapis tylko przez funkcje `panel_*`. Stany pozycji: new → sent (kuchnia) → ready
  (kuchnia zbiła, „do wydania”) → served (kelner zaniósł). Pozycje z `menu_items.show_in_kitchen = false`
  (np. napoje) po wysłaniu od razu są „do wydania”.
  Pozycję wysłaną na kuchnię anuluje tylko kierownik. Zamknięcie rachunku kończy rezerwację gości przy stoliku.
  Zamknięcie rachunku (0049, `SettleDialog` w panelu, `SettleSheet` u kelnera): rabat z kodu rezerwacji albo kodu
  wpisanego przy rachunku (0054, `panel_order_set_discount`, zastępuje kod z rezerwacji, użycie liczy się przy zamknięciu;
  podpowiedzi kodów działających dziś: `panel_discount_suggestions`, `DiscountCodeField`, u kelnera `_DiscountSheet`), zadatek,
  napiwek (kwota albo 5/10/15%), całość jedną formą, równy podział na osoby (każda z formą płatności i napiwkiem) albo
  płatność za wybrane pozycje, które przechodzą na osobny opłacony rachunek „Część rachunku” (`panel_pay_items`);
  `panel_settle_order` zapisuje płatności w `order_payments` (method, amount, tip), `panel_order_due` liczy kwotę do zapłaty.
  Od 21.12.2026 (prośby użytkownika: „zamień Otrzymano z Napiwek, nie można zamknąć rachunku bez wpisania kwoty”,
  „komunikat, jeśli kwota jest niższa niż powinna być”, „usuń w płatności kartą opcję dodania napiwku”) przy gotówce
  pierwsze jest „Otrzymano”, pod nim „Napiwek”; bez kwoty albo z kwotą niższą niż rachunek z napiwkiem rachunek się nie
  zamknie (`receivedProblem` w `table_core/src/settle.dart`: „Za mało: brakuje 10,00 zł. Powinno być co najmniej …”,
  tak samo przy podziale na osoby i pozycje). Karta nie ma napiwku ani kwoty do wpisania, „Inne” ma sam napiwek.
  Kwota leży w `received` płatności (0126), a baza odrzuca za niską. Testy: `test/settle_dialog_test.dart`,
  `apps/staff/test/settle_sheet_test.dart`.
  Stare `panel_close_order` zostało dla starszych wersji: gotówka, karta albo inne. Karty podarunkowe usunięte (0038): nie ma ich
  w panelu ani w aplikacji Table, `purchase_gift_card` zwraca błąd, dane kart i stare płatności kartą zostają w bazie
  (historia zamówień i sprzedaż je pokazują). Historia zamkniętych rachunków: „Zamówienia” → „Historia zamówień”,
  w układzie jak Statystyki (5.11.2026, prośba użytkownika; `order_history_screen.dart`): po lewej zwijany panel
  z wyszukiwaniem i filtrami z liczbą rachunków dnia (Rodzaj: W restauracji / Dostawy / Odbiór osobisty,
  `HistoryKind`; Stan: Opłacone / Anulowane; puste grupy nie filtrują), dzień (`StepSwitcher`) w prawym górnym
  rogu, pod nim kafle (liczą wybrane rodzaje bez filtra stanu), lista z kwotą z dostawą i szczegóły rachunku.
  Paragon fiskalny i terminal płatniczy: „Drukarki i terminal” → „Paragony” i „Terminal” (niżej).
- Drukarki i terminal (pasek boczny → „Drukarki i terminal”, `/drukarki`, uprawnienie `profile` albo `orders`;
  `features/printing`, 6.11.2026, prośby użytkownika). W panelu po lewej zakładki Etykiety / Paragony / Terminal.
  Paragony (0078, `fiscal_printing.dart`, `novitus_xml.dart`, `fiscal_receipt.dart`, `cp1250.dart`): drukarka fiskalna
  albo kasoterminal na tym komputerze (`panel_drukarka_fiskalna`), na razie tylko protokół XML Novitus przez sieć
  (publiczny opis „Description of XML communication protocol” 1.0.2, novitus.pl/file/get/701; nazwy atrybutów jak
  w działającej bibliotece litex.novitus_xml: `ptu`, `quantityunit`, bo angielski opis myli je z „rate”): pakiety
  `<packet>` w Windows-1250, port domyślnie 6001, po każdej komendzie `<enq/>` (`lastcommanderror`) i numer błędu
  z `<error action="get"/>`; stawki PTU czytane z drukarki (`<taxrates action="get">`) i dopasowane do VAT z menu;
  paragon = aktywne pozycje (nazwa z wariantem, ilość, cena z dodatkami), dostawa (stawka do wyboru, domyślnie 8%),
  rabat do sumy, formy płatności (tylko gdy suma się zgadza; zadatek jako przelew), NIP firmy, numer systemowy
  („D12”, „O12”, „R” + początek id); otwarty paragon po przerwie anulowany przed nowym. Jeden paragon na rachunek:
  `fiscal_receipts` (RLS: czyta obsługa, zapis tylko funkcjami) i `panel_fiscal_claim` (rezerwacja przed wydrukiem,
  `p_force` po przerwanym wydruku), `panel_fiscal_done` (numer z drukarki), `panel_fiscal_release` (błąd),
  `panel_fiscal_pending` (kolejka). „Kasa główna” (`fiscalAutoPrintProvider` w `shell.dart`): ten komputer drukuje
  paragon za każdy opłacony rachunek lokalu zamknięty od włączenia (panel, telefon kelnera, wydanie na wynos),
  przy błędzie pauza minuta. Ręcznie: Historia zamówień → rachunek → „Wydrukuj paragon” (`FiscalReceiptRow`, numer
  i godzina wydrukowanego). „Wydruk niefiskalny” i „Sprawdź połączenie” (stan, tryb fiskalny/szkoleniowy, stawki).
  Posnet i Elzab nie mają publicznej dokumentacji protokołu (do zrobienia po dokumentacji od producenta).
  Terminal (`payment_terminal.dart`, `panel_terminal_platniczy`, klucze tylko na tym komputerze): Viva.com Cloud
  Terminal API (token `connect/token` z danymi „POS APIs”, `ecr/v1/transactions:sale` w groszach i walucie 985,
  odpytywanie `ecr/v1/sessions/{id}` co 2 s do 4 min, przerwanie DELETE sesji; demo albo produkcja) i Adyen
  Terminal API w chmurze (`device-api-test`/`device-api-live.adyen.com/v1/merchants/{konto}/devices/{POIID}/sync`,
  nagłówek `x-API-key`, nexo `PaymentRequest` w PLN, po 170 s `TransactionStatusRequest`, przerwanie
  `AbortRequest` na `/async`, „Sprawdź połączenie” przez `DiagnosisRequest`). Zamknięcie rachunku kartą (całość
  albo wybrane pozycje, `SettleDialog._terminal`) otwiera okno płatności (`showTerminalPayment`: kwota z napiwkiem,
  „Przerwij”), rachunek zamyka się dopiero po udanej płatności; podział „Równo” bez terminala. Polscy operatorzy
  (eService, Polcard, Elavon, PeP, PayTel) bez publicznej dokumentacji. Nic z tego nie było sprawdzone na prawdziwym
  urządzeniu (testy: udawana drukarka TCP i udawane API, `test/fiscal_terminal_test.dart`).
  Etykiety (0077, prośba użytkownika: etykiety na pudełka pizzy na wynos, edytor, wydruk testowy).
  Drukarka etykiet jest na tym komputerze (preferencje lokalne `panel_drukarka_etykiet`, `LabelPrinterSettings`):
  drukarka systemowa albo w sieci (IP, port 9100), język TSPL (Xprinter, TSC) albo ZPL (Zebra), ciemność, przerwa
  między etykietami, obrót o 180°, „Wydruk testowy” (wzór z edytora, także niezapisany, z przykładowym zamówieniem)
  i „Sam po przyjęciu zamówienia” (`labelAutoPrintProvider`, trzyma go `shell.dart`: drukuje zamówienia przyjęte
  po włączeniu, na tym komputerze, pamięta wydrukowane 3 dni w `panel_etykiety_wydrukowane`; błąd tylko w
  powiadomieniu, bez ponawiania). Ręcznie: ikona drukarki na karcie zamówienia w Dostawach i Odbiorze. Na tym
  komputerze: Xprinter XP-410B (USB, sterownik z typem danych RAW), etykiety 100 × 50 mm (od użytkownika).
  Wygląd etykiety jest wspólny dla lokalu (`label_templates`, RLS bez zasad: `panel_label_template` czyta obsługa,
  `panel_save_label_template` zapisuje `profile`; bez zapisu domyślny wzór 100 × 50 mm `LabelTemplate.standard`):
  rozmiar w mm, „Jedna etykieta na” każde danie (każda sztuka z „1/3”) albo całe zamówienie, rodzaje zamówień,
  działy menu (puste: wszystko, co robi kuchnia, bez napojów `show_in_kitchen = false`) i elementy (tekst, linia,
  ramka, kod QR, logo lokalu) z polami w klamrach (`labelFields`: {numer}, {sztuka}, {danie}, {dodatki},
  {pozycje}, {rodzaj}, {godzina}, {data}, {klient}, {telefon}, {adres}, {uwagi}, {platnosc}, {kwota}, {lokal});
  element ze wszystkimi polami pustymi znika w całości (`resolveLabelText`). Edytor (`printers_screen.dart`):
  panel po lewej (drukarka, kiedy drukować, zasady), etykieta na białym tle (przeciąganie co 0,5 mm, z Alt co 0,1,
  uchwyty rozmiaru, strzałki, Delete, Ctrl+D, Ctrl+Z / Ctrl+Shift+Z), przykład Dostawa / Odbiór, „Wydruk” pokazuje
  punkty drukarki, po prawej rozmiar etykiety z gotowymi rozmiarami albo właściwości elementu (tekst z „Wstaw pole”,
  czcionka w pt, pogrubienie, wyrównanie, biały na czarnym, „Zmniejsz, gdy się nie mieści”, położenie i rozmiar).
  Szkic przeżywa zmianę zakładki. Druk: ten sam kod rysuje edytor i etykietę w 8 punktach na mm (203 dpi,
  `rasterizeLabel`, Geist z polskimi znakami, logo rastrowane Floyd–Steinbergiem), potem BITMAP w TSPL (bit 0 =
  punkt wydrukowany) albo ^GFA w ZPL (`printer_commands.dart`). Wysyłka bez sterownika rysującego
  (`printer_transport.dart`): Windows winspool przez FFI (`ffi`, zadanie „RAW”), macOS `lp -o raw` (uprawnienie
  piaskownicy `com.apple.security.print`), sieć przez gniazdo; na tablecie tylko drukarka w sieci. Drukarka
  odłączona od USB nie zgłasza błędu: Windows trzyma zadanie w kolejce i drukuje po podłączeniu.
  Obrót, zmiana rozmiaru i dane dla dostawcy (0113, 10.12.2026, prośby użytkownika: „dodaj możliwość obracania
  obiektów w etykietach”, „napraw powiększanie i zmniejszanie obiektów w etykietach”, „dodaj Dane dla dostawcy do
  konfiguracji w etykietach (ma się automatycznie drukować tylko przy dostawach)”). Element ma obrót w stopniach
  wokół swojego środka (`LabelElement.rotation`, w JSON `rot` tylko przy obrocie różnym od zera, więc stare wzory
  mają ten sam zapis; położenie i rozmiar to element przed obrotem, `bounds` to obrys po obrocie, `keepOnLabel`
  trzyma go na etykiecie, `paintLabelElement` obraca rysunek i druk). Obraca się kółkiem nad zaznaczonym elementem
  (co 15°, z Shift co 1°), polem „Obrót” i przyciskami ±90° w panelu elementu albo klawiszem R (Shift+R w lewo).
  Płótno edytora (`_LabelCanvas`) obsługuje mysz jednym `Listener` z trafianiem w mm (najpierw kółko obrotu
  i uchwyty zaznaczonego, potem elementy od wierzchu; cienkie co najmniej 10 px) i rysuje zaznaczenie, uchwyty
  i obrysy osobną warstwą nad etykietą, z marginesem 40 px dookoła. Wcześniej uchwyty były osobnymi
  `GestureDetector`ami: leżały pod elementami dodanymi później (dolny uchwyt „{danie}” łapał „{dodatki}”), przy
  krawędzi etykiety wystawały poza pole kliknięcia, a przytrzymanie przed ruchem odznaczało element. Rogi tekstu,
  kodu QR i logo zmieniają rozmiar z zachowaniem proporcji (tekst razem z czcionką; Shift bez proporcji), rogi
  ramki odwrotnie, boki jeden wymiar, linia ma uchwyty tylko na końcach; przeciwna krawędź stoi także przy obrocie,
  a element nie wychodzi poza etykietę (`_resize`). Test: `test/label_editor_test.dart`.
  Dane dla dostawcy: drugi wzór lokalu (`label_templates.driver` jsonb z `width_mm`, `height_mm`, `elements`
  i `driver_enabled`; `LabelSetup` z `items` i `driver`, `labelSetupProvider`, `LabelKind`). Panel po lewej:
  „Dane dla dostawcy” z przełącznikiem „Drukuj przy dostawach” i „Wygląd danych dla dostawcy”, a nad etykietą
  przełącznik „Dania / Dla dostawcy” edytuje jeden albo drugi wzór (cofanie obejmuje oba). Domyślny wzór 100 × 50 mm:
  numer, DOSTAWA, godzina, klient, duży telefon i adres, uwagi, płatność i kod QR z nawigacją do adresu (nowe pole
  {nawigacja}: link Google Maps `dir/?api=1&destination=…`, `navigationLink`; puste przy odbiorze). Drukuje się jedna
  etykieta na dostawę, tylko przy dostawie i włączonym przełączniku (`driverLabelValues`), osobnym zadaniem razem
  z etykietami dań: samo po przyjęciu (gdy „Sam po przyjęciu zamówienia” jest włączone na tym komputerze) albo
  ikoną drukarki na karcie (`printOrder`). Zapis: `panel_save_label_template` z `p_driver_enabled` i `p_driver`
  (domyślnie null: starszy panel zapisuje wzór dań i zostawia dane dla dostawcy bez zmian).
- Dostawy i odbiór osobisty (0039, 0040, tylko Pro): lokal włącza je w „Ustawienia lokalu” → „Dostawa i odbiór”
  (`delivery_enabled`, `pickup_enabled`, `takeaway_cash` = gotówka, `takeaway_card` = karta przy odbiorze (0074,
  domyślnie włączona), opłata, minimalne zamówienie, obszar; od 9.12.2026 kategoria „Dostawy”).
  Opłata według odległości (0108, 9.12.2026, prośba użytkownika: „dodaj możliwość ustawienia innej ceny dostawy
  w zależności od KM”): „Opłata za dostawę” → „Sposób liczenia”: „Jedna opłata” albo „Według km” (`DeliveryFeeCard`
  w `delivery_fee_card.dart`, `validateFeeTiers`): do 10 stref „do N km” z opłatą, rosnąco, km z jednym miejscem po
  przecinku (`restaurants.delivery_fee_tiers` jsonb `[{km, fee_grosze}]`, sprawdza `private.delivery_fee_tiers_ok`;
  `DeliveryFeeTier`, `deliveryFeeText`, `deliveryTiersText`, `DeliveryQuote` w `table_core/src/delivery_fee.dart`).
  Przy strefach `delivery_fee_grosze` = pierwsza strefa (dla starszych wersji). Odległość to linia prosta od
  `restaurants.location`, bez dróg. Koszyk gościa szuka wpisanego adresu w Mapbox (Geocoding v6 z `Env.mapboxToken`,
  `AddressGeocoder` w `apps/guest/lib/data/geocoding.dart`, wynik tylko w pamięci) i pyta bazę
  `delivery_quote(lokal, lat, lng)` (odległość, opłata, czy w obszarze): „Dostawa 8,00 zł · ok. 4,2 km od lokalu”;
  poza ostatnią strefą albo bez znalezionego adresu zamówić się nie da. `guest_place_order(…, p_lat, p_lng)` liczy
  opłatę sam, odrzuca adres poza strefami i bez położenia (starsza aplikacja bez `p_lat` dostaje ten komunikat)
  i zapisuje tylko `orders.delivery_distance_m` (bez współrzędnych: wyników Mapbox nie wolno przechowywać). Panel
  w „Nowe zamówienie” (`takeaway_form.dart`, `MapboxClient.geocode`, `PanelRepository.deliveryQuote`) pokazuje
  odległość i opłatę, ale nie odrzuca: poza strefami opłata z ostatniej strefy, bez położenia z pierwszej
  (`private.panel_delivery_fee`; `lat`/`lng` w danych klienta dopiero po sprawdzeniu adresu, do tego czasu „Dalej”
  czeka). Testy: `apps/panel/test/takeaway_distance_test.dart`, `apps/guest/test/delivery_distance_test.dart`.
  Gość zamawia w aplikacji Table (przycisk „Zamów”
  w lokalu, koszyk, `guest_place_order`; ceny liczy baza z menu), płaci kartą online, kartą przy odbiorze
  (`payment_choice = 'card_on_delivery'`: dostawcy przy drzwiach albo w lokalu; wydanie i dostarczenie zapisują
  płatność jako kartę, więc podsumowanie dnia liczy ją z terminalami) albo gotówką. Panel w „Nowe zamówienie”: Opłacone,
  Gotówka albo Karta przy odbiorze (`payment` w danych klienta). Uwagi do adresu (kod do klatki, piętro; z „Adres
  dostawy” w Koncie) to osobne pole tylko przy dostawie (`orders.address_note`, `p_address_note`), a „Uwagi do
  zamówienia” (`delivery_note`) są przy dostawie i odbiorze; dostawca i panel widzą je osobno. Operatora płatności jeszcze nie ma: `private.app_settings.payments_mode = 'test'`, karta opłaca się
  w trybie testowym (`guest_pay_order_test`, `payment_test`). Zamówienie: `orders.kind` delivery/pickup,
  `fulfillment`: awaiting_payment → placed → accepted → ready → on_the_way → delivered (albo rejected/cancelled),
  numer dnia `number`. Panel „Dostawy” (`/dostawy`, uprawnienie `orders`, dźwięk i powiadomienie przy nowym):
  przyjęcie z czasem (`panel_takeaway_accept`, pozycje idą na kuchnię), gotowe, wydanie odbioru, odrzucenie, ręczna
  zmiana dostawcy (`panel_takeaway_assign`, `panel_couriers`). Kolumny od 02.12.2026 (prośba: „zamówienie, które wisi
  jeszcze na kuchni, ma być w Nowe”, „w Nowe czas z kuchni, w W przygotowaniu czas od zbicia”): „Nowe” to do
  przyjęcia i przyjęte, które kuchnia jeszcze robi (`TakeawayOrder.inNewColumn`, z czasem „Na kuchni 5 min” od
  pierwszego wysłania), „W przygotowaniu” to przyjęte, które kuchnia zbiła (`inPreparingColumn`, „Zbite na kuchni
  1 min temu” od ostatniego `ready_at`), dalej gotowe i w drodze; kolory według progów kuchni (`kitchenClock`),
  odświeżanie co 30 s. W „Nowe” przyjęte zamówienie nie ma przycisków „Gotowe”, „Połącz z inną dostawą” ani wyboru
  kierowcy (02.12.2026, prośba: „w Nowe usuń Usuń, Gotowe, Połącz i wybranie kierowcy”). „Odrzuć” w Dostawach nie ma
  wcale (02.12.2026, prośba: „przycisk Odrzuć w Dostawy ma zostać wyeliminowany”; anuluje się w Niezamkniętych
  zamówieniach), do przyjęcia jest sam „Przyjmij”. „Połącz z inną dostawą” tylko w edycji kursu. „Gotowe” przy
  dostawie wymaga kierowcy („Najpierw wybierz kierowcę”, `panel_takeaway_ready` od 0103). Kierowcę zmienia się tylko
  w edycji (02.12.2026, prośba: „nie możesz edytować kierowców bez kliknięcia Edytuj”): bez edycji pole jest tylko do
  odczytu, a w „W przygotowaniu” obok „Gotowe” jest „Edytuj” bez limitu czasu (`canEditInPreparation`,
  `panel_takeaway_edit` od 0104 też dla `accepted`: tylko `editing_since`). Lista kierowców (przy karcie i w łączeniu)
  to osoby ze stanowiskiem dostawcy, które są w pracy (kolejka `courier_queue`; 0104 cofa dopisanie dostawców spoza
  zmiany z 0103, prośba: „tylko osoby, które są aktualnie w pracy”): obecny zaznaczony, „bez auta” wyszarzone
  (`Courier.selectable`). W „Gotowe i w drodze” czas „Na kursie 12 min” od odebrania z lokalu (`courseClock`,
  prośba: „czas od kiedy kierowca jest na kursie”). Dostarczona dostawa nie znika (0102, prośba: „kurs dostarczony
  zapala się na zielono; żeby zakończyć realizację, trzeba zaznaczyć na komputerze, że kierowca jest w lokalu”): cała
  karta na zielono z „DOSTARCZONE” i przyciskiem „{kierowca} w lokalu” (`panel_courier_returned`: zamyka wszystkie
  jego dostarczone, `orders.courier_returned_at`, wraca do kolejki); do tego czasu kolejka liczy go jako zajętego
  (`courier_queue.busy`, tylko dostawy z bieżącej zmiany), a Table for employees pokazuje „Wracasz do lokalu”
  (`staff_deliveries.returning`). Zakończone dziś (`TakeawayOrder.done`) to dostawa po powrocie kierowcy.
  Od 30.12.2026 (0129, prośba użytkownika: „zmień nazwę z W przygotowaniu na Oczekujące; w Oczekujące nie możesz użyć
  Edytuj; kliknięcie Edytuj w Gotowe i w drodze cofa kurs do Oczekujące, po zaakceptowaniu edycji wraca”): kolumna
  nazywa się „Oczekujące” (`TakeawayStage.accepted`), nie ma w niej „Edytuj”, a kierowcę wybiera się od razu
  (`canChooseCourier`, zastępuje `canEditInPreparation` i zasadę „tylko w edycji” wyżej): przycisk „Wybierz kierowcę”
  z napisem „Czeka na wolnego dostawcę” obok, na liście tylko osoby na zmianie i z autem (`Courier.selectable`),
  „Połącz z inną dostawą” też tutaj. `panel_takeaway_edit` zapamiętuje skąd (`orders.edit_restore`: etap, godzina
  odebrania, kierowca), a „Zatwierdź” (`panel_takeaway_ready`) oddaje cały kurs na miejsce: „w drodze” z tą samą
  godziną, gdy kierowca się nie zmienił, inaczej „gotowe” do odebrania od nowa.
  „Edytuj · jeszcze 3 min” na kursie gotowym albo w drodze przez 5 minut od „Gotowe” (`ready_at`,
  `TakeawayOrder.editableUntil`, prośba: „Edytuj z limitem 5 minut: zmiana kierowcy i dołączenie dostawy, zamówienie
  wraca do W przygotowaniu i jest żółte”): `panel_takeaway_edit` cofa kurs (z innymi z kursu) do `accepted`
  z `orders.editing_since`, karta na żółto „EDYTOWANE” w „W przygotowaniu”, „Gotowe” kończy edycję. Gość śledzi zamówienie na żywo („Moje” → „Zamówienia”).
  Problem z dostawą (0109, 10.12.2026, prośba użytkownika: „przycisk Problem pod statusem dowozu, gdy kierowca
  wyjechał; powody typu Brak kontaktu z klientem”): w Table for employees pod etapem kursu „W drodze” czerwony
  przycisk „Problem” (`showOptionSheet` z powodami `DeliveryProblemReason` w `table_core/delivery_problem.dart`:
  brak kontaktu z klientem, nie mogę znaleźć adresu, nie mogę wejść do budynku, klient odmówił, płatność,
  zamówienie uszkodzone, awaria auta albo wypadek, duże opóźnienie, inny z opisem) zapisuje `delivery_problems`
  (`staff_delivery_problem`, `orders.problem_at`); potem na karcie czerwona ramka z powodem i „Problem
  rozwiązany” (`staff_delivery_problem_clear`). Panel: dźwięk, powiadomienie na 30 s z „Pokaż” i systemowe w tle
  (`ReservationAlerts.onDeliveryProblem`), kropka na Dostawach, na karcie czerwony pasek „PROBLEM: …” z dostawcą,
  godziną i opisem oraz „Rozwiązane” (`panel_delivery_problem_resolve`).
  „Powód anulacji zamówienia” (0129, 30.12.2026, prośba użytkownika: „przycisk czerwony, tam wybierasz powód, dlaczego
  nie dostarczyłeś dostawy, np. wypadek, klient nie otworzył drzwi, brak kontaktu”): w Table for employees przy kursie
  „W drodze” pod „Dostarczone”. Otwiera osobny ekran (`CancelDeliveryScreen`, 30.12.2026, prośba użytkownika: „nowe okno,
  a nie wyskakuje z dołu” i „tak czy nie, bo ktoś może przypadkowo kliknąć”): pytanie „Czy na pewno jest powód anulacji
  zamówienia #12?” z „Nie” i „Tak”, potem powody `DeliveryProblemReason.cancelReasons` (wszystkie poza opóźnieniem; „Inny
  powód” wymaga opisu) i „Anuluj zamówienie”, wyłączone bez powodu. `staff_delivery_cancel` anuluje zamówienie (`reject_reason` „Nie dostarczono: …”
  widzi też gość), zapisuje `delivery_problems` z `resolved_how = 'undelivered'` i zostawia dostawcę przy zamówieniu:
  w panelu czerwona karta „NIEDOSTARCZONE” z powodem i „{kierowca} w lokalu” (`TakeawayOrder.undelivered`), a kolejka
  liczy go jako zajętego do powrotu. Dania zostają wydane (jedzenie zrobione), rachunek nie wchodzi do obrotu. Powód widać
  też po powrocie kierowcy: w „Zakończone dziś” i w Historii zamówień (wiersz i szczegóły; `data/cancel_reasons.dart`,
  `cancelReasonsProvider`, tak samo powód wpisany w panelu). Test: `test/cancel_reason_test.dart`.
  Od paczki 3 „Dostawy” pokazują tylko dostawy, a odbiór osobisty ma zakładkę „Odbiór” w grupie Zamówienia (ten sam
  `DeliveriesScreen(kind: OrderKind.pickup)`: telefon, imię, godzina złożenia albo na którą, dania, kwota, opłacone;
  „Pokaż” w powiadomieniu otwiera właściwą zakładkę).
  Dostawcy (stanowisko z `deliveries` wpisanym wprost, bez „ALL”): kolejka `private.courier_queue`: kto pierwszy zaczął
  zmianę albo najdawniej skończył kurs, dostaje pierwszy kurs (`private.dispatch_deliveries`, triggery na zamówieniach
  i zmianach; koniec zmiany oddaje nieodebrane kursy kolejce). W Table for employees zakładka „Dostawy”
  (`staff_deliveries`, `staff_delivery_pickup`, `staff_delivery_done`, `staff_delivery_handover`: oddanie kursu wybranej
  osobie albo następnemu w kolejce, dopóki zamówienie jest w lokalu). Łączenie dostaw (0054, `orders.course_id`):
  w panelu „Połącz z inną dostawą” łączy przyjęte dostawy (jeszcze w lokalu) w jeden kurs jednego dostawcy
  (`panel_takeaway_merge`, wybór dostawcy albo bez zmiany), „Wyjmij” oddaje dostawę kolejce (`panel_takeaway_split`);
  kolejka, zmiana dostawcy, oddanie kursu i „Odebrałem” działają na cały kurs, „Dostarczone” na każdy adres osobno.
  Mapa dostawców wróciła 14.11.2026 (prośba użytkownika: „przywrócimy stary projekt Mapa, tylko z mapą Mapbox”;
  najpierw panel na komputerze, a jeśli będzie dobrze wyglądać, telefony w Dostawach, CarPlay i Android Auto z
  nawigacją i pozycją kierowców). Dostawy → Mapa (`/mapa`, uprawnienie `orders`, tylko Pro,
  `features/deliveries/delivery_map_screen.dart`, dane `data/delivery_map.dart`): baza daje tylko dane
  (`panel_delivery_map`, 0087: lokal z położeniem, dostawcy z `private.courier_queue` z kolorem, autem na dziś
  z `vehicle_days` i pozycją z `staff_locations` z ostatnich 15 min, dostawy accepted/ready/on_the_way), a resztę
  liczy panel w Mapbox z publicznym kluczem z env.json (`MapboxClient`, `mapboxProvider`, `Env.mapboxToken`):
  kafelki stylu ciemnego albo jasnego według motywu (`TileLayer` 512 px, `{r}` na ekranach o dużej gęstości), adresy
  (Geocoding v6, Polska, blisko lokalu, bez miasta w adresie dopisuje miasto lokalu; wyniki tylko w pamięci panelu,
  bo tymczasowych wyników Mapbox nie wolno zapisywać w bazie), najszybsza kolejność przystanków kursu (czasy jazdy
  z korkami z Matrix v1 `driving-traffic` i `fastestOrder`: do 7 adresów wszystkie kolejności, więcej: zawsze do
  najbliższego; Optimization API odpowiada na koncie użytkownika „This request is not supported”), trasa po kolei
  z Directions v5 (`driving-traffic`, przy odmowie `driving`) i czasy między adresami czekającymi w lokalu (Matrix v1).
  Widok dopasowuje się do adresów raz, po pierwszym ich znalezieniu. Kurs = dostawy z tym samym `course_id` albo jedna dostawa (`groupCourses`); trasa liczy się
  od lokalu, a dla kursu w drodze od pozycji dostawcy, gdy telefon ją wysyła; od nowa co 5 minut albo po zmianie
  przystanków. Panel po lewej (`SidePanelLayout`): Kursy (propozycje, potem karty kursów: dostawca albo „Czeka na
  dostawcę”, etap, cała trasa w minutach i km, przystanki po kolei z numerem; w drodze „Będzie ok. 19:42” od odbioru
  albo pozycji i „spóźni się ok. N min” na czerwono po obiecanej godzinie, w lokalu „Jazda ok. 8 min · na 19:30”)
  i Dostawcy (auto na dziś, pozycja z telefonu albo „Brak pozycji z telefonu”, Wolny / W kursie / Bez kontroli
  auta). Mapa: lokal, cele w kolorze kursu (kolor dostawcy, bez dostawcy pomarańczowy) z numerem przystanku, trasy
  kursów, dostawcy z pozycją, u góry liczby (na zmianie, w drodze, czekają, bez adresu na mapie, „Mapbox nie
  odpowiada”), po prawej „Pokaż wszystko”, przybliż, oddal, w rogu oznaczenie Mapbox i OpenStreetMap. Kliknięcie
  kursu albo celu zaznacza kurs i pokazuje jego trasę (reszta przygaszona). Propozycje kursów (`suggestCourses`,
  „automatycznie ma zaznaczać kursy”): kursy jeszcze w lokalu (bez zamówień na godzinę przed porą kuchni), adresy
  najwyżej 7 min jazdy od siebie, razem najwyżej 4 adresy, obiecane godziny najwyżej 25 min od siebie, a ostatni
  klient czeka najwyżej 10 min dłużej; najbliższe pierwsze, każdy kurs w jednej propozycji; na mapie przerywana
  kreska między adresami, na liście „Połącz” (`panel_takeaway_merge`, dostawca jak w Dostawach) i „Pomiń”. Dane
  z bazy co 15 s. Bez klucza Mapbox mapa jest bez kafelków z informacją, jak go dodać, a lista kursów działa bez
  tras. Testy: `test/delivery_map_test.dart` (udawane odpowiedzi Mapbox).
  Pozycja dostawców i historia tras (0097, 24.11.2026, prośba użytkownika: „Mapa w Dostawcy zostaje, dodaj wymuszoną
  lokalizację w aplikacji dla pracowników (jeśli posiada stanowisko Dostawca), dodaj do tego historię tras … żeby
  sprawdzić np. czy dany kierowca nie pojechał naokoło”; na telefonie bez mapy, kafle kursów zostają). Table for
  employees (`apps/staff/lib/courier_location.dart`): dostawca danego dnia na zmianie (`Job.isCourier`, 0098) bez zgody na lokalizację
  albo z wyłączoną lokalizacją telefonu nie widzi kursów, tylko `LocationGateView` z „Zezwól na lokalizację” /
  „Otwórz ustawienia” (`locationGateProvider`, sprawdzany od nowa po powrocie do aplikacji, `AppLifecycleListener`
  w `shell.dart`). Na iPhonie zgodę daje własny kanał `pl.table.staff/location` (`LocationPermissionChannel`
  w `ios/Runner/AppDelegate.swift`: `requestWhenInUseAuthorization` i `locationManagerDidChangeAuthorization`,
  `iosLocationGate`), bo przez geolocator „Zezwól na lokalizację” nie pokazywało systemowego pytania (25.11.2026;
  wtyczka po przerwanym pytaniu odpowiada „already running”); błąd pokazuje się w powiadomieniu z drogą przez
  Ustawienia telefonu. Ze zgodą `CourierLocationService` (jeden na aplikację, `courierLocationProvider`, uruchamia go
  `_syncTracking` w `shell.dart`) zbiera pozycje z geolocator (co 15 m; Android: usługa z powiadomieniem „Zmiana
  dostawcy”, więc też w tle, bez ACCESS_BACKGROUND_LOCATION; iOS: `UIBackgroundModes` location, niebieski wskaźnik)
  i co 20 s albo co 15 punktów wysyła paczkę `staff_share_locations(member, punkty)`; bez internetu punkty czekają
  (do 2000). Koniec zmiany zatrzymuje wysyłanie (ostatnie punkty jeszcze idą). Baza zapisuje tylko dostawcę
  (`private.is_courier`) z trwającą zmianą, pomija punkty niedokładne (ponad 150 m), z przyszłości i starsze niż
  12 h, ostatni punkt daje do `staff_locations` (mapa na żywo), każdy do `courier_track_points` (RLS bez zasad,
  starsze niż 30 dni kasowane przy zapisie). Nad kursami „Lokal widzi Twoją pozycję · wysłana 18:42”. Trasy na
  telefonie w domyślnej nawigacji (`routeUri` w `deliveries_data.dart`): pinezka „Trasa” przy kursie (jeden adres:
  Android `geo:0,0?q=adres`, czyli aplikacja nawigacji wybrana w telefonie; iOS Apple Maps `daddr`, w UE z iOS 18.4
  też domyślna aplikacja nawigacji), a przy kilku adresach karta „Trasa przez N adresy” z „Otwórz trasę
  w nawigacji” (po kolei `routeStops`: tylko dostawy w drodze, gdy jakaś jest, według obiecanej godziny; iOS Apple
  Maps `/directions` z `waypoint`, Android Google Maps `api=1` z `waypoints`, bo `geo:` nie ma przystanków).
  Panel: trzecia zakładka mapy „Historia” (`courier_history_view.dart`, część `delivery_map_screen.dart`; dane
  `data/courier_history.dart`): dzień lokalu (`StepSwitcher`, 30 dni wstecz) i dostawca (`panel_courier_days`:
  z trasą albo dostawami w tym dniu), jego trasa (`panel_courier_history`: punkty i dostawy z godzinami) podzielona
  na kursy (od „Odebrałem” do ostatniego „Dostarczone”, `courierRides`) i powroty do lokalu (do pierwszego punktu
  150 m od lokalu). Każdy zakończony odcinek: przejechane km z telefonu wobec najkrótszej trasy z Mapbox przez te same
  miejsca (miejsce dowiezienia = pozycja telefonu przy „Dostarczone”, bez niej adres z geokodowania; najszybsza
  kolejność), „Objazd +2,3 km (+45%)” na czerwono przy ponad 30% i ponad 1 km dłużej, inaczej „Trasa w normie”,
  „Kolejność adresów inna niż najszybsza”, spóźnienie wobec obiecanej godziny, postoje (co najmniej 4 min w promieniu
  60 m, poza lokalem i adresami, `trackStops`) i przerwy w danych (`trackGaps`). Na mapie cała trasa dnia, kursy
  w kolorze dostawcy, powroty przerywane, wybrany kurs z najkrótszą trasą przerywaną kreską, miejsca dowiezienia,
  postoje. Dziś odświeża się co minutę. Testy: `apps/panel/test/courier_history_test.dart`,
  `apps/staff/test/courier_route_test.dart`. Nawigacja w CarPlay i Android Auto jeszcze nie.
  Ze starej mapy (0053, 0061, wyłączonej w 0068) zostały: `courier_routes`, kolumny
  `orders.delivery_lat/lng/geo` i `restaurants.courier_tracking` (nieużywane), `staff_courier_position` nic nie robi,
  `guest_courier_position` zwraca null. Funkcja Edge `maps` i sekret `GOOGLE_MAPS_SERVER_KEY` zostały w Supabase,
  ale nic ich nie używa (do usunięcia przez użytkownika w panelu Supabase).
- Ekran kuchni (`/kuchnia`, uprawnienie `kitchen`, np. Kucharz): bileciki z pozycjami wysłanymi na kuchnię,
  pogrupowane po rachunku i chwili wysłania, najstarsze pierwsze. Czas liczony od wysłania z sekundami;
  kolory po progach z `restaurants.kitchen_warn_minutes`/`kitchen_late_minutes` (domyślnie 4 i 6 min).
  Zamówienie na wynos ma na bilecie adres dostawy z imieniem gościa albo „Odbiór osobisty · imię”.
  Zbija się po sztuce (0113, 10.12.2026, prośba użytkownika: „ktoś zamówił dwie te same pizze, w kuchni pokazuje
  2×, ale zbija się jedna”): stuknięcie pozycji zbija jedną sztukę (`panel_kitchen_units` z `[{id, delta}]`,
  `order_items.kitchen_done`), pozycja jest gotowa (ready, `ready_at`) dopiero po zbiciu wszystkich, a stuknięcie
  zbitej w całości cofa jedną sztukę (wraca na kuchnię jako cofnięta). Częściowo zbita pokazuje dużą liczbę sztuk
  do zrobienia i pod nazwą kropki z „Zbite 1 z 2”; licznik dań w nagłówku liczy sztuki. „Gotowe”, Enter i stare
  `panel_kitchen_set` (też starszy panel) zbijają całe pozycje; cofnięcie bilecika wraca do sztuk zbitych przed nim.
  Cofnięta pozycja ma `recalled_at` i jest niebieska. Anulowane pozycje widać na czerwono. Sterowanie klawiaturą
  (1–9, strzałki, Spacja, Enter, Backspace, F, M, Esc; strzałki przechodzą między bilecikami, Spacja zbija sztukę
  i po ostatniej schodzi niżej, Enter zamyka bilecik i zaznacza następny), dolny pasek ze średnim czasem (`panel_kitchen_stats`),
  ustawienia (progi, wyprzedzenie zamówień na godzinę „Na wynos” i „Na dostawę”, pozycje ukryte,
  `panel_set_kitchen_config`). W ustawieniach kuchni też „Powiadomienia o rezerwacjach” na tym komputerze
  (`KitchenReservationAlertsNotifier`, preferencja lokalna; wyłączone wyciszają `ReservationAlerts` na ekranie kuchni,
  `kitchenSilent`). Pełny ekran chowa menu. Nowy bilecik dzwoni. Zamówienia na godzinę czekają w pasku
  „Zaplanowane” po prawej (tylko gdy są; godzina wejścia do kuchni, bez odliczania), o swojej porze przechodzą
  do bilecików (dzwonią) z paskiem „NA GODZINĘ · odbiór/u klienta HH:MM”. Od 30.12.2026 (prośba użytkownika:
  „czasówki w kuchni niech pokazują się tego dnia, w którym jest czasówka, a nie te, które są na jutro”) pasek pokazuje
  tylko dzień zamówienia według zamknięcia dnia lokalu, a tuż po północy na 3 godziny przed (`KitchenTicket.plannedAt`). Kompletowanie pokazuje je dopiero wtedy.
- Kompletowanie (dawniej Wydanie; `/wydanie`, `features/serving`, uprawnienie `serving`, grupa Zamówienia; w 0042 dostały je stanowiska
  z `orders`): karty stolików z daniami gotowymi z kuchni (najdłużej czekające pierwsze, żółte po 2 min, czerwone
  po 4 min), stuknięcie pozycji albo „Wydane” wywołuje `panel_serve_items` (ready → served, `p_undo` cofa),
  pod kartą „Jeszcze na kuchni”. Od 0.21.0 wydana pozycja zostaje na karcie przekreślona i przygaszona jak zbita
  na kuchni (`order_items.served_at` z triggera, 0062; na karcie wydane od chwili, gdy czeka najstarsza gotowa),
  stuknięcie przekreślonej cofa wydanie; karta znika, gdy nic na niej nie czeka. Zamówienia na odbiór w przygotowaniu: „Spakowane” (`panel_takeaway_ready`),
  gdy kuchnia zrobi wszystko. Dostaw Kompletowanie nie pokazuje (02.12.2026, prośba: „w Kompletowanie nie wyświetlaj
  dostaw”; `ServingTicket.fromRows` je pomija), te pakuje się i wydaje w Dostawach. Nowe gotowe danie dzwoni (wyciszenie `servingMutedProvider`).
- Menu w panelu (`features/menu/menu_screen.dart`, układ jak Pracownicy od 16.11.2026, prośba użytkownika: „zmień
  wygląd Menu na nowy”): `SidePanelLayout` z lewym panelem (wyszukiwanie po daniu, wariantach, dodatkach i alergenach
  oraz nazwie sekcji, „Dodaj pozycję”, „Nowa sekcja”, filtry z liczbą dań: Sekcja, Kiedy w menu, Dostępność) i tabelą
  dań pogrupowaną w sekcje (zdjęcie, nazwa i opis, opcje i alergeny, cena, stan do przełączenia kliknięciem, menu „⋯”).
  Nagłówek sekcji ma „dodaj pozycję”, „zmień sekcję” i przesuwanie. Dodawanie i zmiana dania (`_ItemSheet`: nazwa,
  sekcja z możliwością przeniesienia, cena, opis, warianty, dodatki, receptura w dwóch liniach na wiersz, VAT,
  dostępność, kuchnia, alergeny, zdjęcie po zapisaniu) i sekcji (`_SectionSheet`) otwierają okno obok panelu
  (`SideSheetFrame`), zamiast okien na środku. „Duplikuj” w menu „⋯” dania (03.12.2026, prośba użytkownika: „jak
  istnieje pizza, to skopiowana ma być pizza (1) i tak dalej”) dodaje kopię zaraz pod oryginałem z tymi samymi
  wariantami, dodatkami, alergenami, VAT, stanem, recepturą i zdjęciem (ten sam plik; usunięcie zdjęcia tylko czyści
  `photo_url`), a potem otwiera okno kopii (`PanelRepository.duplicateItem`). Nazwa z `menuCopyName`: „Pizza (1)”,
  dalej pierwszy wolny numer w całym menu bez względu na wielkość liter, kopia kopii liczy od tej samej nazwy
  („Pizza (1)” → „Pizza (2)”). Test: `test/menu_duplicate_test.dart`.
  Sezonowe działy (0088, prośba: „tworzenie sezonowych sekcji menu na daty
  okres”): sekcja jest w menu „Zawsze”, w „Sezon” (od dnia do dnia, opcjonalnie „Powtarzaj co roku”; okres może
  przechodzić przez Nowy Rok; gotowe okresy Wiosna, Lato, Jesień, Zima, Święta) albo na „Wydarzenie” (nie sezon
  i wydarzenie naraz, pilnuje tego CHECK). `menu_sections.season_from`, `season_to`, `season_yearly`; wspólna logika
  `MenuSeason` w `table_core/menu_season.dart` (`contains`, `label`, `statusAt`, `menuSeasonPresets`), a `visibleAt`
  w modelach panelu i gościa oraz filtr kelnera (`orders_data.dart`) chowają dział poza okresem. Baza liczy to samo
  (`private.season_active`, dzień w strefie lokalu) i przez `private.event_menu_check` nie przyjmuje pozycji
  z działu poza sezonem. Przy sekcji w tabeli: „W menu teraz”, „Poza sezonem”, „Od 1 gru” albo „Zakończony”.
- Menu: zdjęcia dań (`menu_items.photo_url`, bucket `menu-photos`, panel zmniejsza zdjęcie do 1200 px JPG,
  goście widzą je w aplikacji Table: miniatura po prawej przy daniu, stuknięcie pokazuje zdjęcie na środku ekranu na czarnym przyciemnionym tle, a
  stuknięcie obok zamyka podgląd (`showPhotoPreview` w `features/restaurant/photo_preview.dart`, 08.12.2026, prośba
  użytkownika; wcześniej okno od dołu z nazwą dania; to jedyne miejsce z `showGeneralDialog`); menu gościa pobiera dane
  od nowa przy otwarciu i przeciągnięciem w dół, bo strona lokalu pod spodem trzyma stare). Uprawnienia: `menu` (zakładka), `menu_edit` (dania, ceny, sekcje, zdjęcia),
  `menu_availability` („Skończyło się”). Warianty (np. rozmiary, każdy z ceną), płatne dodatki, stawka VAT i „dostępne teraz”. Przy wariantach
  `price_grosze` to najniższa cena wariantu. „od” przed ceną tylko, gdy warianty mają różne ceny (`priceVaries`
  w modelach gościa, pracownika i panelu); jeden wariant (np. Tonic 200 ml) pokazuje samą cenę. „Skończyło się” może ustawić też kelner i kuchnia (`panel_set_menu_item_available`).
- Inwentaryzacja (`/inwentaryzacja`, `features/inventory`): zakładki Spis, Składniki, Dostawy i usunięcia, Historia
  (`SegmentedTabs` jak w Rezerwacjach, od 5.11.2026; tak samo „Aktywne / Zakończone dziś” w Dostawach i Odbiorze).
  Składniki (`inventory_items`: nazwa, jednostka ml/l/g/kg/szt, pojemność opakowania; usunięcie ustawia `deleted_at`,
  w historii zostają). Kaucja przy składniku (0079, `deposit_grosze`: przełącznik i 0,50 zł albo 1,00 zł w oknie
  składnika): sztuka = jedna kaucja, inne jednostki = jedna na opakowanie; suma dnia z ruchów sprzedaży opłaconych
  rachunków w Podsumowaniu dnia. Spis (`inventory_counts`, jeden otwarty na lokal, `inventory_count_lines` z ilością w opakowaniach
  oraz jednostką i pojemnością z chwili spisu): `panel_inventory_start`, `panel_inventory_set` (każda ilość zapisuje się
  od razu), `panel_inventory_finish`, `panel_inventory_discard`, lista `panel_inventory_counts`. Okres
  `restaurants.inventory_period` (day, week, two_weeks, month; `panel_set_inventory_period`), ustawia się w „Ustawienia lokalu”,
  następna inwentaryzacja liczona od ostatniej zakończonej. Uprawnienia: `inventory_edit` („Edytowanie składników”: składniki i okres)
  i `inventory_count` („Wpisywanie ilości składników”), grupa „Inwentaryzacja”. W spisie pełne opakowania i obok „Luzem” (od 20.11.2026, prośba użytkownika: zamiast „reszty” kilogramy albo
  gramy; od 24.11.2026 w dwóch kolumnach: po lewej pełne kilogramy albo litry, po prawej gramy, mililitry albo sztuki,
  zależnie od składnika, `InventoryUnit.splitLoose` / `joinLoose` / `looseLargeLabel`; w spisie i w oknie dostawy;
  zapis dalej w g/ml/szt, `InventoryUnit.looseText` pisze od 1000 kilogramy i litry; w oknie dostawy od 30.12.2026 bez
  napisów „luzem” i „pełne op.”, za to z jednostką widoczną także w pustym polu, prośby użytkownika) reszta
  w g/ml/szt (`inventory_count_lines.packages`, `loose`; `quantity` = opakowania z resztą, 6 miejsc po przecinku),
  „Razem” w mniejszej jednostce (np. mąka 50 kg: 1 op. + 2500 g = 52 500 g).
  Od 0071 (wszystko liczy się samo z ruchów `inventory_movements`, rodzaje sale, delivery, removal):
  składnik ma lokalizację (`location`, spis i lista pogrupowane, podpowiedzi w oknie składnika), nazwę opakowania
  (`pack_name`: zgrzewka, worek, puszka…, odmiana `packWord`/`packCount` w `table_core/inventory_format.dart`
  razem z `inventoryNumber`) i zwykły pojemnik. Pojemniki do ważenia lokalu (`inventory_containers`, waga pustego
  w g; Składniki → „Pojemniki”, `panel_save_inventory_container`): przy wadze w spisie wybór pojemnika, wpisuje się
  wagę z pojemnikiem, a baza zapisuje bez niego (`inventory_count_lines.gross`, `tare`, `container_name`;
  `panel_inventory_set(p_container_id)`). W spisie w panelu to przycisk 40 px z obrysem i wagą sklepową
  (`_ContainerButton`, 22.12.2026, zgłoszenie: „przycisk »Ważone bez pojemnika« jest słabo widoczny”): „Bez pojemnika”,
  a po wyborze zielony z wagą pojemnika; w wąskim oknie sama ikona. Spis pokazuje różnicę od stanu teraz w trakcie pisania, ale bez samego
  stanu: „Powinno być” jest tylko w Historii (i w jej PDF), w spisie w panelu i w telefonie go nie ma (11.11.2026,
  prośba użytkownika).
  Próg zamówienia (0086, 11.11.2026, prośba użytkownika: „przy jakiej ilości ma powiadamiać o zamówieniu”): w oknie
  składnika „Powiadom o zamówieniu przy” w jednostce składnika (`inventory_items.reorder_at`, null = bez powiadomień;
  pod polem ile to opakowań). Gdy stan teraz dojdzie do progu (`InventoryItem.needsOrder`): w Składnikach stan na
  pomarańczowo z „Do zamówienia” (inaczej „zamówić przy …”), pigułka „Do zamówienia: N” nad zakładkami
  i powiadomienie w panelu na każdej zakładce „Czas zamówić: …” z „Pokaż” (Inwentaryzacja), w tle także systemowe,
  z kropką na Inwentaryzacji (`reorderItemsProvider` co 3 minuty, trzyma go `shell.dart` przy uprawnieniu do
  Inwentaryzacji; `ReservationAlerts.onReorder`, `TabNews.inventory`). Raz na zejście do progu: powiadomione
  składniki zapisuje ten komputer (`panel_zamowienie_powiadomione_<lokal>`), a składnik powiadamia znowu dopiero po
  powrocie nad próg (dostawa, inwentaryzacja).
  Dostawy (kiedy przyjechały, dostawca, numer dokumentu) i usunięcia (powód: przekazanie do innego lokalu, zwrot,
  strata, posiłek pracowniczy, inny; wyjaśnienie wymagane) to `inventory_docs` z `inventory_doc_lines`
  (`panel_inventory_save_doc`, `panel_inventory_docs`, `panel_inventory_delete_doc` tylko `inventory_edit`); ruchy
  mają datę wpisu, więc dostawa sprzed spisu się nie dubluje. `panel_inventory_stock` zwraca sprzedaż, dostawy
  i usunięcia osobno, `panel_inventory_counts` w pozycjach poprzednio / sprzedaż / dostawy / usunięte / „powinno
  być” (pokazuje je Historia), a w spisie `docs` od poprzedniej zakończonej inwentaryzacji (widać je na końcu spisu i w szczegółach).
  Szczegóły w Historii mają „Zapisz PDF” (`inventory_pdf.dart`, `exportPdfDocument` z kilkoma tabelami: spis,
  dostawy, usunięcia). Uprawnienia sprawdza `private.inventory_allowed` (konto panelu albo własny pracownik
  z uprawnieniem). Table for employees: przycisk „Inwentaryzacja” na karcie lokalu przy `inventory_count`
  (`inventory_screen.dart`, `staff_inventory` jednym zapytaniem; karty pogrupowane po lokalizacji, wyszukiwarka,
  pojemnik jako wybór, różnica na żywo, „Zapisz” po zmianie, „Zakończ inwentaryzację” na dole).
- Receptury (0037): w oknie dania w Menu sekcja „Składniki” (tylko w panelu): składnik z inwentaryzacji, ilość na
  porcję i jednostka (ml/l, g/kg, szt; `private.inventory_factor`), „Nowy składnik” dodaje go do Inwentaryzacji
  (insert z `menu_edit` albo `inventory_edit`). Tabela `menu_item_ingredients` (RLS: tylko obsługa lokalu, goście jej
  nie czytają), zapis `panel_set_menu_item_ingredients`. Trigger `order_items_inventory`: wysłanie pozycji (sent, ready,
  served) zapisuje zużycie w `inventory_movements` (ujemne, `kind = 'sale'`), anulowanie je usuwa. Stan teraz
  (`panel_inventory_stock`) = ostatnia inwentaryzacja składnika + ruchy od chwili, gdy go policzono. Historia pokazuje
  sprzedaż, dostawy, usunięcia, stan „powinno być” i różnicę. Warianty dania mają tę samą recepturę.
  Od strony składnika (0127, 22.12.2026, prośba użytkownika: „możliwość podłączenia składnika z pozycją w menu od razu
  przy dodawaniu i edytowaniu składnika, składnik może występować w kilku pozycjach”): okno składnika
  (`InventoryItemSheet`) ma „Pozycje w menu” (`features/inventory/ingredient_menu_items.dart`): „Połącz” otwiera wybór
  z wyszukiwaniem i polami wyboru w działach (`DishPickerDialog`), przy każdej pozycji ilość na porcję i jednostka. Zapis
  `panel_set_ingredient_menu_items` (`data/ingredient_links.dart`, uprawnienie `menu_edit`, bez niego lista tylko do
  odczytu) zastępuje połączenia tego składnika, inne składniki dań zostają. Menu wczytuje się świeże przy otwarciu
  okna; w oknie otwartym z Menu („Nowy składnik”) tej części nie ma. Test: `test/ingredient_menu_items_test.dart`.
- Tryb offline (0130, 30.12.2026, prośba użytkownika: „w momencie kiedy system Table w restauracji jest offline, wszystkie
  rzeczy mają się zapisywać w plikach tymczasowych, kiedy system w restauracji ponownie będzie online, wszystko ma pojawić
  się w bazie”). Komputery i tablety; telefony pracowników bez zmian (tam klient tylko przepuszcza zapytania).
  Kod w `apps/panel/lib/offline/`. `OfflineClient` to klient HTTP podany do `Supabase.initialize`, więc ekrany
  i `repository.dart` nic o nim nie wiedzą:
  - Z internetem zapisuje kopie odczytów, a zmiany wysyła przez `panel_apply(klucz, funkcja, argumenty)`. Baza pamięta
    klucz (`private.client_ops`), więc powtórka po zerwanym połączeniu nie doda dania ani płatności drugi raz.
  - Bez internetu odczyty idą z kopii, a `OrderBook` (`order_book.dart`) liczy na miejscu rachunki, kuchnię, wydawanie,
    dostawy, płatności i sumy dnia tak samo jak baza. Zmiana reguły w SQL (rachunek, kuchnia, dostawy, paragon) wymaga
    tej samej zmiany w `order_book.dart`.
  - Zmiany czekają w `kolejka.jsonl` w folderze danych aplikacji (`offline`), kopie w `kopia.json` i `odczyty`. Drugi
    panel na tym samym komputerze dostaje własny folder. Po powrocie internetu kolejka idzie po kolei, z godzinami,
    kiedy to się naprawdę stało (`private.op_time`), i z numerem rachunku nadanym przez panel. Wylogowanie kasuje kopie,
    ale nie kolejkę; zmiany wysyła tylko to samo konto.
  - Nowa funkcja `panel_*`, która zapisuje, wymaga wpisu w `offline_calls.dart` (pokazywana od razu, tylko w kolejce
    albo odmowa z powodem), a funkcja, która tylko czyta (`stable`), wpisu w `readCalls`. Bez wpisu panel bez internetu
    jej odmówi. W bazie nic nie trzeba dopisywać: `panel_apply` wykona każdą funkcję `panel_*`, która zapisuje,
    z uprawnieniami wołającego.
  - Pracownik loguje się kodem bez internetu tylko tam, gdzie robił to wcześniej z internetem (na dysku jest skrót kodu,
    nie kod). Bez internetu nie ma: zakończenia dnia, kodów rabatowych, kart podarunkowych, logowania kodem QR,
    odblokowania hasłem lokalu, rozliczeń kelnerów i kierowców, wystawiania faktur i wysyłania zdjęć.
  - Każdy komputer pracuje wtedy osobno: kuchnia na innym komputerze zobaczy te zamówienia po powrocie internetu.
  - Pasek na górze (`offline_bar.dart`): „Brak internetu. Zapisane na tym komputerze: 7”, potem „Wysyłam do bazy: 2 z 7”.
    Zmiany odrzucone przez bazę czekają pod „Pokaż” z powodem, „Spróbuj ponownie” i usuwaniem. Pasek co 30 minut pobiera
    też dane potrzebne do pracy w razie przerwy.
  - Testy: `test/offline_client_test.dart` (przerwa, zgubiona odpowiedź, wiszące połączenie, restart, nagłe wyłączenie),
    `test/offline_bar_test.dart`.

## TableDev i zgłoszenia błędów

- 10.12.2026, prośba użytkownika: „stwórz środowisko raportowania błędów i problemów w aplikacji na Windows i Mac …
  gdzieś muszą lądować te błędy, czyli TableDev, którego jeszcze nie ma, ale przygotuj; dodaj też możliwość, żebym
  mógł tam jakoś podpiąć OpenBot”. Migracja 0111.
- Zgłoszenia leżą w `bug_reports` (aplikacja `app`: guest, staff, panel, dev; rodzaj `kind`: user albo error;
  lokal, pracownik, system, `details` jsonb ze stosem i dziennikiem, odcisk `fingerprint`, zrzut, licznik
  `occurrences`, stan new / in_progress / resolved / ignored, notatka zespołu). Zapis tylko przez
  `report_app_issue` (limit 30 na godzinę na konto, 300 bez konta; ten sam błąd: aplikacja, odcisk i wersja
  w ciągu 7 dni zwiększa licznik). Aplikacja gościa dalej wstawia „Zgłoś błąd” wprost (domyślnie guest, user).
  Zrzuty w prywatnym zasobniku `app-reports` (`<uid>/<nazwa>.png`, do 5 MB).
- `table_core/src/app_reports.dart`: `AppLog` (ostatnie 200 kroków w pamięci) i `AppReporter` (`install` łapie
  `FlutterError.onError` i `PlatformDispatcher.onError`; ten sam błąd najwyżej raz na 10 min, 20 na uruchomienie;
  w `flutter run` błędy tylko w dzienniku, zgłoszenia idą z wersji wydanej; `reportUser` dla „Zgłoś problem”).
  Panel: `AppReporter.install` w `main.dart`, kontekst (lokal, pracownik, zakładka) i dziennik otwieranych zakładek
  w `app.dart`, ikona robaka „Zgłoś problem” w górnym pasku obok motywu (`app/report_problem.dart`: rodzaj Błąd /
  Działa inaczej / Pomysł, opis od 10 znaków, zrzut panelu sprzed otwarcia okna z `RepaintBoundary`
  `panelScreenKey` do odznaczenia, dziennik do odznaczenia). Test: `test/report_problem_test.dart`.
  Table for employees nie ma jeszcze ani „Zgłoś błąd”, ani automatycznych zgłoszeń.
- TableDev (`apps/dev`): logowanie e-mailem i hasłem, wpuszcza tylko konta z `private.table_devs` (`dev_me`).
  Dostęp dodaje użytkownik w SQL: `insert into private.table_devs (user_id) select id from auth.users where email
  = '…';`. Zgłoszenia: lista z filtrami stanu, aplikacji i rodzaju, szukanie (treść, #numer, wersja), odświeżanie
  co 30 s, szczegóły (dane, treść, zrzut z podpisanego adresu na 10 minut, stos, dziennik, cały JSON, „Kopiuj
  całe”), stan i notatka (`dev_reports`, `dev_report`, `dev_set_report`, `dev_report_counts`). Integracje:
  webhooki (`private.dev_webhooks`, `dev_webhooks`, `dev_save_webhook`, `dev_delete_webhook`, `dev_test_webhook`;
  każde nowe zgłoszenie z wybranych aplikacji i rodzajów idzie przez pg_net, trigger `bug_reports_dispatch`;
  format „agent” `{message, name}` z `Authorization: Bearer` jak wejście /hooks/agent botów typu OpenClaw, format
  „json” `{event, message, report}`; ostatnie wysyłki z odpowiedzią z `net._http_response`) i tokeny API
  (`tdv_…`, w bazie skrót sha256, widać go raz; `dev_create_api_token`, `dev_revoke_api_token`). API dla botów:
  funkcja Edge `tabledev-api` (bez JWT, token `tdv_` w `Authorization: Bearer`): GET `/reports`, GET
  `/reports/{id}` (z adresem zrzutu na 10 min), PATCH `/reports/{id}` `{status, note}` (notatka z nazwą tokenu).
  „OpenBot” to nazwa od użytkownika; nie wiadomo, który to bot, więc integracja jest ogólna (webhook i API).
  Test: `apps/dev/test/table_dev_test.dart` (udawane repozytorium `DevRepository.offline`).
- Wygląd panelu i lokale (11.12.2026, prośba użytkownika: „zmień UI na to, co jest w Table; pierwsza zakładka (na
  niej się otwiera) to wyszukiwarka restauracji, pod wyszukiwarką są widżety: jeden pokazuje »Ostatnio
  wyszukiwane«, a drugi »Dodane przez ciebie«; pod zakładką będą »Zgłoszenia«, które są wysyłane ze strony
  internetowej”). Motyw panelu (`devTheme()` = `PanelTheme.build(PanelPalette.dark)`), układ jak `shell.dart`
  panelu (`DevShell` w `app.dart`): górny pasek ze stołem `TableMark`, grupami `DevGroup` (Lokale, Aplikacje)
  i kontem z „Wyloguj się”, wąski pasek boczny z zakładkami `DevTab` (Lokale: Wyszukiwarka, Zgłoszenia;
  Aplikacje: Błędy i problemy, Integracje) i liczbą czekających spraw (`dev_badges`, co minutę: lokale i zamówienia
  Pro do sprawdzenia, nowe zgłoszenia błędów; kropka na grupie). Otwiera się na Wyszukiwarce
  (`restaurants_screen.dart`, `RestaurantsScreen`): pole szuka w bazie (`dev_search_restaurants`: nazwa, miasto,
  adres, firma, e-mail właściciela, NIP, telefon, bez polskich znaków) i pokazuje tabelę wyników; bez tekstu kafle
  (lokale, widoczne w aplikacji; kafel „Plan Pro” usunięty 17.12.2026 na prośbę użytkownika, liczba jest
  w Statystyki → Lokale) i dwa widżety z `dev_restaurants_home`: „Ostatnio wyszukiwane” (lokale
  otwarte z wyszukiwarki przez zalogowaną osobę, `dev_remember_restaurant`, `private.table_dev_recent`) i „Dodane
  przez ciebie” (lokale zweryfikowane przez nią, `private.restaurant_verifications`, a od 0125 też dodane przez nią
  ręcznie, z „dodany” albo „zweryfikowany” przy dacie); widżety pokazują po 5 lokali
  (`_widgetItems`, 20.12.2026, prośba użytkownika: „w widżetach ma się wyświetlać max 5 rzeczy”; baza daje do 10,
  liczba przy „Dodane przez ciebie” to wszystkie). Bez tekstu całość stoi na środku okna, także w pionie (ta sama
  prośba: „w zakładce Lokale wszystko ma być na środku”), a z wpisanym tekstem płynnie idzie do góry, bo wyniki rosną
  w dół (`AnimatedAlign`; test „wyszukiwarka: na środku okna…”). Kliknięty lokal otwiera stronę
  lokalu (`dev_restaurant`; od 11.12.2026 na całym ekranie, niżej, wcześniej okno przy prawej krawędzi): stan i plan,
  dane lokalu z położeniem i bannerem, właściciel i konta, aktywność z 30 dni, zamówienia Pro; „Zweryfikuj” (z położeniem wklejonym z mapy,
  `parseCoordinates`, i notatką; `dev_verify_restaurant` ustawia weryfikację, widoczność włącza potem sam lokal
  z bannerem) i „Odrzuć” (`dev_reject_restaurant`), przy czekającym zamówieniu „Włącz Pro” (`dev_activate_pro`,
  po wpłacie za fakturę) i „Odrzuć zamówienie” (`dev_reject_pro`); każda decyzja przez okno `DecisionDialog`.
  Zgłoszenia ze strony (`site_requests_screen.dart`, `dev_site_requests`): nowe lokale z `panel_create_restaurant`
  i zamówienia Pro z `site_order_pro`, w układzie list panelu (`SidePanelLayout`: wyszukiwanie, filtry Rodzaj i Stan
  z liczbami, na start „Do sprawdzenia”; kafle i tabela; zgłoszenie otwiera tę samą stronę lokalu z danymi
  do faktury). Błędy i problemy też w tym układzie (filtry Stan, Aplikacja, Rodzaj z liczbami liczy TableDev
  z ostatnich 300 zgłoszeń, baza dostaje tylko wyszukiwanie; na start Nowe i W toku; szczegóły w oknie z prawej).
  Wspólne elementy: `apps/dev/lib/ui.dart` (`DevTable`, `DevRow`, `devCell`, `StateBadge`, `FactGroup`,
  `foldText`). Baza: migracja 0112.
- Lokal na całym ekranie, dane właściciela i statystyki (11.12.2026, prośby użytkownika: „informacje o
  restauracjach niech pojawiają się na całym ekranie, a nie po prawej stronie”, „w TableDev daj możliwość
  wpisywania »Dane właściciela«”, „dodaj możliwość podpatrzenia wszystkich statystyk restauracji w danej
  restauracji”; migracja 0115). Lokal z Wyszukiwarki i ze Zgłoszeń otwiera się zamiast listy
  (`restaurant_page.dart`, `RestaurantPage`): „‹ Wyszukiwarka” albo „‹ Zgłoszenia” wraca do listy z wpisanym
  tekstem i filtrami; u góry nazwa, stan, decyzje, „Kopiuj id lokalu” i „Odśwież”, pod nimi zakładki Informacje,
  Statystyki i Statystyki zespołu. Informacje: po lewej lokal i aktywność, po prawej „Dane właściciela”
  (`OwnerDetailsGroup`: „Edytuj” albo „Uzupełnij”, sześć pól, te same sprawdzenia przy polu co w bazie, puste pole
  czyści wartość; zapis `dev_set_owner_details`, polski komunikat z bazy przez `AppFailure`), konta i zamówienia
  Pro. Statystyki to ekrany panelu (`StatsScreen`: Sprzedaż, Goście, Inwentaryzacja; `TeamStatsScreen`)
  w `ProviderScope` z nadpisaniami (`restaurant_stats.dart`, `devStatsOverrides`, `panelRestaurantOf`: lokal jak
  w planie Pro i z wynagrodzeniami): `DevStatsRepository` implementuje z `PanelRepository` tylko statystyki
  i woła `dev_stats`, `dev_occasion_stats`, `dev_sales_stats`, `dev_inventory_usage`, `dev_team_stats`,
  `dev_team_summary` i `dev_business_day` (`DevRepository.statsRpc`). W bazie każda z nich sprawdza zespół
  i lokal (`private.dev_view_start`), ustawia na czas transakcji znacznik `tabledev.view_restaurant`, woła funkcję
  `panel_*` i zdejmuje znacznik; `private.has_permission` i `private.require_staff` na poziomie obsługi
  przepuszczają wtedy osobę z `private.table_devs` (`private.dev_viewing`), tylko dla tego lokalu i nigdy na
  poziomie kierownika. Sprawdzone testem z wycofaniem: bez znacznika i dla innego lokalu odmowa, konto spoza
  zespołu odmowa także ze znacznikiem. Test: `apps/dev/test/table_dev_test.dart` („lokal: dane właściciela do
  zmiany i statystyki jak w panelu”).
- Pracownicy zespołu i zdalne sterowanie (16.12.2026, prośby użytkownika: „do TableDev dodaj »Pracownicy«
  możliwość utworzenia konta dla pracownika dodaje się maila i tworzy się tymczasowe hasło które pracownik zmienia
  przy pierwszym logowaniu (od razu dodaj to w logowaniu)” oraz „w tabledev w restauracjach dodaj przycisk »Zdalne
  sterowanie« po wciśnięciu pokazuje panel który jest w Table dodaj też jakiś przycisk żeby można było wyjść z tego
  panelu”; migracja 0118). „Pracownicy” to zespół Table, czyli osoby z dostępem do TableDev, nie pracownicy lokali.
  Grupa „Zespół” → zakładka „Pracownicy” (`team_screen.dart`, `TeamScreen`): lista z `dev_team` (e-mail, „Ty”, kto
  dodał, stan: Aktywny / Czeka na pierwsze logowanie z datą ważności hasła / Hasło tymczasowe wygasło, ostatnie
  logowanie), „Dodaj pracownika” (e-mail), „Nowe hasło” tylko dla osoby, która nie ustawiła jeszcze własnego,
  i „Usuń” z potwierdzeniem (`dev_team_remove`; siebie nie można, konto Table zostaje, jej zdalne sterowanie się
  kończy). Konto zakłada funkcja Edge `tabledev-team` (JWT; od 0119 wpuszcza tylko osobę z uprawnieniem
  „Pracownicy” według `dev_account`; klucz serwisowy):
  `action: create` z e-mailem tworzy konto z potwierdzonym e-mailem i losowym hasłem tymczasowym (trzy grupy po
  cztery znaki bez mylących liter, np. „Kx7m-Pq3r-Zt9w”), a konto, które już ma własne hasło i się logowało,
  dostaje sam dostęp bez zmiany hasła (`existing: true`); `action: reset` z `user_id` daje nowe hasło tymczasowe.
  Hasło widać raz w oknie (`AccountDialog`, „Kopiuj e-mail i hasło”), w bazie zostaje tylko odcisk hasła
  z `auth.users` z chwili nadania (`private.table_devs.temp_password_hash`, `temp_password_until` = 7 dni,
  `must_change_password`, `added_by`; `dev_team_lookup` i `dev_team_register` tylko dla roli serwisowej).
  Logowanie (`_AuthGate` w `app.dart`, `dev_account`): spoza zespołu „brak dostępu”, po terminie hasła
  tymczasowego „Hasło tymczasowe wygasło”, z hasłem tymczasowym najpierw `SetPasswordScreen` (nowe hasło dwa razy,
  od 8 znaków; `auth.updateUser`, potem `dev_password_changed` sprawdza, że odcisk w `auth.users` jest już inny,
  i zdejmuje wymóg). Dopóki hasło jest tymczasowe, `private.is_table_dev` go nie wpuszcza, więc żadna funkcja `dev_*`
  nie działa. Dostęp w SQL (`insert into private.table_devs`) dalej działa jak dotąd.
  Zdalne sterowanie: „Zdalne sterowanie” w nagłówku strony lokalu otwiera na całe okno prawdziwy panel lokalu
  (`remote_control.dart`, `RemoteControlScreen`: `PanelApp` w `ProviderScope` z `remotePanelOverrides`: jeden lokal
  z rolą właściciela, pracownik „Zespół Table” na koncie bez wylogowania po bezczynności i z pełnym dostępem, bez
  aktualizacji panelu, wyciszone dźwięki, zawsze ciemny motyw). Nad panelem pasek „Zdalne sterowanie · lokal” z „Wyjdź
  z panelu”, a w panelu menu pod kółkiem pracownika ma „Wyjdź ze zdalnego sterowania” zamiast wylogowania konta
  restauracji (`remoteControlProvider`, `RemoteControl` w `apps/panel/lib/data/providers.dart`; w zdalnym sterowaniu
  panel nie stawia własnego `ToastHost`, bo powiadomienia pokazuje TableDev). Baza: `dev_remote_start` otwiera sesję
  (`private.dev_remote_sessions`) na 30 minut i zwraca lokal jak `panel_my_restaurants`, TableDev co 5 minut
  przedłuża ją `dev_remote_keepalive` (gdy sesja się skończyła, panel się zamyka z komunikatem), wyjście kończy ją
  `dev_remote_end`. Gdy panel wczytuje lokal ponownie (po zmianie rozszerzeń, zamknięcia dnia, widoczności), bierze
  go z `dev_remote_restaurant` (tylko w otwartej sesji). W otwartej sesji `private.has_staff_role` przepuszcza tę osobę w tym lokalu jak właściciela
  (`private.dev_remote`), więc działają wszystkie funkcje `panel_*`, zasady RLS, Realtime i Storage; zmiany zapisują
  się bez pracownika lokalu, jak z konta restauracji. Historia ostatnich 20 sesji jest w Informacjach lokalu
  („Zdalne sterowanie”, `dev_remote_history`). Testy: `apps/dev/test/table_dev_test.dart` (logowanie z hasłem
  tymczasowym, pracownicy, zdalne sterowanie z udawanym panelem i nadpisania panelu).
- Stanowiska zespołu Table i wygląd Pracowników jak w panelu (16.12.2026, prośba użytkownika: „wygląd »Pracownicy«
  w TableDev ma być podobny jak w Table, przy okazji dodaj stanowiska”; migracja 0119). Zakładka Pracownicy
  (`team_screen.dart`) ma układ zakładki Pracownicy panelu (wspólne `SidePanelLayout`, `SidePanel`, `PanelTabs`,
  `FilterSection`, `SideSheetFrame`, `ChoiceCard`, `StaffAvatar` z `table_panel`): po lewej Zespół / Stanowiska,
  wyszukiwanie, „Dodaj pracownika” albo „Dodaj stanowisko” i filtry Stanowisko i Stan (Aktywni, Hasło tymczasowe,
  Hasło wygasło); po prawej tabela (wiersze 52 px: kółko z inicjałami z e-maila, odznaki „Ty” i stanu hasła,
  stanowisko, ostatnie logowanie, od kiedy w zespole). Kliknięta osoba otwiera okno przy prawej krawędzi (stanowisko
  z uprawnieniami, hasło, logowanie, kto dodał, „Edytuj”), „Edytuj” i „Dodaj pracownika” okno obok panelu (e-mail
  przy nowej osobie, stanowisko kartami z „Nowe stanowisko”, „Nowe hasło tymczasowe” dla osoby bez własnego, „Usuń
  z zespołu”). Stanowiska jako tabela (nazwa, CEO z kłódką, „Twoje”, uprawnienia, osoby, „Szczegóły”),
  kliknięte okno przy prawej krawędzi: nazwa, uprawnienia w grupach Lokale / Aplikacje / Zespół z „Zaznacz
  wszystkie”, osoby, „Usuń” i „Zapisz”.
  Uprawnienia (`DevPermission` w `apps/dev/lib/data.dart` = `private.dev_all_permissions()`; nowe dopisujemy w obu
  miejscach): `restaurants` (wyszukiwarka, strona lokalu, statystyki), `owner_details` (zmiana danych właściciela),
  `requests` (zgłoszenia ze strony, weryfikacja, Pro; z nimi też strona lokalu), `remote` (zdalne sterowanie),
  `reports` (błędy i problemy, zrzuty w Storage), `integrations` (webhooki, tokeny API), `team` (dodawanie, hasła,
  stanowisko osoby, usuwanie), `positions` (stanowiska), od 0120 `finances` (Finanse Table) i `stats` (Statystyki
  lokali). Baza: `private.dev_positions` (systemowe „CEO”, do 0120 „Administrator”, `system_key = 'admin'`, zawsze
  wszystkie, także przyszłe; nie da się go zmienić ani usunąć),
  `private.table_devs.position_id` (wszyscy sprzed 0119 i wpis bez stanowiska = CEO),
  `private.dev_permissions(user)` (null z hasłem tymczasowym), `private.dev_can`, `private.require_dev_permission`.
  Migracja podmieniła `private.require_table_dev()` na `require_dev_permission('{…}')` w 24 funkcjach `dev_*`
  (`pg_get_functiondef`, blok na końcu 0119); same członkostwo sprawdzają dalej `dev_badges` (liczby tylko z części
  z uprawnieniem) i sesja zdalnego sterowania (`dev_remote_keepalive`, `dev_remote_end`, `dev_remote_restaurant`),
  a `private.dev_remote` wymaga też `remote`, więc odebrane uprawnienie od razu odbiera prawa w lokalu. Zasady
  Storage zrzutów zgłoszeń: `dev_can('{reports}')`. Nowe funkcje: `dev_positions`, `dev_save_position`,
  `dev_delete_position` (nie z osobami), `dev_team_set_position`; `dev_account` zwraca stanowisko i uprawnienia,
  `dev_team` `position_id`. Bez eskalacji: nadać, zmienić albo odebrać można tylko w granicach własnych uprawnień
  (stanowisko i osoba z uprawnieniami, których się nie ma, są tylko do odczytu), własnego stanowiska nie zmienia się
  samemu, CEO nie da się zmienić, więc ostatni CEO zostaje. Funkcja `tabledev-team` przed
  założeniem konta i nowym hasłem woła `dev_team_check` (rola serwisowa), `create` wymaga `position_id`, odmowa bazy
  wraca jako 409 z polskim komunikatem. Aplikacja: `DevAccess` (`ui.dart`) nad `DevShell` z uprawnieniami
  z `dev_account`; pasek pokazuje tylko grupy i zakładki z uprawnieniem (`DevTab.permissions`), bez żadnej „Twoje
  stanowisko nie ma jeszcze uprawnień”, strona lokalu chowa „Zdalne sterowanie” z historią, decyzje zgłoszeń
  i „Edytuj” danych właściciela; uprawnienia czyta od nowa co minutę razem z kropkami. Testy:
  `apps/dev/test/table_dev_test.dart` („pracownicy: układ jak w panelu…”, „stanowiska: zakładki, przyciski
  i nadawanie…”, „stanowisko bez zakładek…”); test w bazie z rollbackiem przed wdrożeniem (role, odmowy, eskalacja,
  sesja zdalna po odebraniu uprawnienia).
- CEO, imię i nazwisko, odświeżanie panelu po zdalnym sterowaniu i Statystyki (17.12.2026, prośby użytkownika:
  „»Zdalne sterowanie« w TableDev nie działa, nie zmienia nic a ma zmieniać”, „stanowisko »Administrator« zmień na
  »CEO«”, „dodaj możliwość wpisania imienia i nazwiska przy dodawaniu pracownika”, „dodaj nową zakładkę
  »Statystyki«…”; migracja 0120, funkcja Edge `tabledev-team` v3).
  Imię i nazwisko: `private.table_devs.full_name` (1–80 znaków, spacje ścięte, `private.dev_clean_name`),
  `dev_account` i `dev_team` zwracają `full_name`. „Nowy pracownik” ma wymagane pole „Imię i nazwisko”, a
  `tabledev-team` `create` bez niego zwraca 400 „Wpisz imię i nazwisko.” (starsza wersja TableDev nie założy
  konta) i przekazuje je do `dev_team_register(…, p_full_name)` (przy istniejącym wpisie zostaje stare, gdy nowe
  puste). Zmiana: `dev_team_set_name` (swoje każdy, cudze z `team` w granicach uprawnień; puste usuwa), w TableDev
  „Edytuj” w oknie osoby; u siebie okno ma samo imię i nazwisko. Tabela pokazuje imię i nazwisko, pod nim e-mail,
  inicjały z imienia (`TeamMember.displayName`).
  Zdalne sterowanie zmieniało dane w bazie (sprawdzone 16.12.2026 w dziennikach: `panel_set_menu_item_available`
  z TableDev przeszło, danie w REVE było niedostępne), ale panel otwarty w lokalu pobiera większość danych raz
  (`FutureProvider`) i Realtime ma tylko rezerwacje, zamówienia, zmiany i grafik, więc nic się tam nie zmieniało.
  Teraz: prywatny kanał Realtime `panel-sync:<id lokalu>` (zasady `panel_sync_receive` i `panel_sync_send` na
  `realtime.messages`, `private.panel_sync_allowed`: obsługa lokalu albo osoba z otwartą sesją zdalną). TableDev
  łączy się z Supabase przez `RemoteWrites` (`apps/dev/lib/remote_writes.dart`, `Supabase.initialize(httpClient:)`):
  w czasie sesji każde udane zapytanie, które coś zmienia (funkcje z `dev_panel_write_functions()`: funkcje
  `panel_*` oznaczone `volatile`; zapis do tabel; pliki w Storage bez podpisywania i listy), daje sygnał
  `RemoteControl.changes`. `PanelSync` (`apps/panel/lib/app/panel_sync.dart`, w `MaterialApp.builder` panelu)
  w zdalnym panelu wysyła po 600 ms ciszy jedną wiadomość `changed`, a w panelu lokalu po wiadomości pobiera od nowa
  wszystkie otwarte `FutureProvider` (liczy je `PanelDataObserver` w `ProviderScope(observers:)` w `main.dart`
  i `tablet.dart`, bo Riverpod 3 nie podaje listy; bez wersji panelu, drukarek, logo etykiet i planu sali)
  i pokazuje najwyżej raz na minutę „Zespół Table zmienił dane w panelu zdalnie”. Panel w lokalu słucha od 0.62.0
  (wydany na Windows 17.12.2026; starszy zainstalowany panel nie słucha kanału), ale do 20.12.2026 TableDev nic nie
  wysyłał (zgłoszenie użytkownika: „Zdalne sterowanie ma działać na bieżąco, a nie w momencie wyłączenia i włączenia
  Table”): wiadomość była stałą mapą (`const {'by': 'tabledev'}`), a `sendBroadcastMessage` w realtime_client 2.13
  dopisuje do niej `type` i `event`, więc wysyłka rzucała „Cannot modify unmodifiable map”, który ginął w
  `catchError`. Teraz wysyła `sendPanelSyncSignal` z nową mapą, błąd trafia do `AppLog`, a test na prawdziwym
  `RealtimeClient` z udawanym HTTP („sygnał z TableDev naprawdę wychodzi…”) sprawdza wiadomość na kanale. Od panelu
  0.63.0 kanał po ponownym połączeniu (zgłasza znów `subscribed`) pobiera dane od nowa po cichu, bo sygnały z czasu
  przerwy przepadają. Uprawnienia kanału w bazie sprawdzone 20.12.2026 (konto lokalu wstawia i czyta wiadomość). Testy: `apps/panel/test/panel_sync_test.dart`,
  `apps/dev/test/remote_writes_test.dart`.
  Statystyki (`stats_screen.dart`, `TableStatsScreen`, grupa i zakładka „Statystyki”, układ jak Statystyki panelu):
  zakładka Table (uprawnienie `finances`): Table nie ma płatności online, więc pieniądze to księga wpisów zespołu
  (`private.dev_finance_entries`: przychód albo koszt, kategoria, nazwa, kwota netto w groszach, VAT 0/5/8/23 albo
  bez, dzień albo co miesiąc od dnia do dnia, opcjonalnie lokal, notatka, kto dodał; RLS bez zasad, tylko
  `dev_finances(od, do)`, `dev_save_finance_entry`, `dev_delete_finance_entry`; wpisy co miesiąc liczą się
  tego samego dnia miesiąca, najwyżej do dziś, `private.dev_finance_occurrences`). Okres: ten miesiąc, zeszły,
  3 miesiące, ten rok, 12 miesięcy. Kafle: przychody, koszty, wynik z marżą, VAT do zapłaty, Pro co miesiąc
  (lokale z Pro bez przykładowych × 1000 zł netto), czekające zamówienia Pro, stałe koszty, średni wynik; wykres
  12 miesięcy, kategorie, średnie, tabela wpisów (klik otwiera okno zmiany i „Usuń”). Filtry w panelu (Rodzaj,
  Powtarzanie, Kategoria, wyszukiwanie) liczą kafle, kategorie i średnie od nowa (`DevFinances.only`); wykres
  12 miesięcy i Pro zostają dla wszystkich. Zakładka Lokale (uprawnienie `stats`, `dev_restaurant_stats(dni,
  przykładowe)`, dni w strefie Europe/Warsaw): dziś / 7 / 30 / 90 dni; lokale (widoczne, zweryfikowane, czekają,
  Pro, Free, nowe, z dostawą, miasta), obrót dziś i w okresie (opłacone zamówienia, suma pozycji bez anulowanych,
  bez opłat za dostawę i rabatów), średni rachunek, na lokal, dziennie, anulowane, rodzaje zamówień, karta online,
  rezerwacje, opinie, wykres dzień po dniu, 10 najlepszych lokali, miasta. Lokale przykładowe (`is_example`) tylko
  po zaznaczeniu „Licz lokale przykładowe”. Test: `apps/dev/test/table_dev_test.dart` („statystyki: …”
  i „statystyki w najmniejszym oknie…”).
- Ręczne dodanie lokalu w TableDev (17.12.2026, prośba użytkownika: „w tabledev dodaj możliwość ręcznego dodania
  lokalu”; migracje 0121 i 0122): w Wyszukiwarce przycisk „Dodaj lokal” obok pola szukania otwiera okno „Nowy lokal”
  przy prawej krawędzi (`AddRestaurantSheet` w `restaurants_screen.dart`, `SideSheetFrame(end: true)`, 440 px; od
  20.12.2026 leży nad treścią z cieniem i jej nie przesuwa; Esc i ponowne kliknięcie przycisku zamykają). Od 20.12.2026 (prośba
  użytkownika: „popraw wygląd dodawania lokalu po innym modelu”; wcześniej okno na środku z polami jedno pod drugim)
  wygląda jak „Nowy pracownik”: części Lokal (nazwa, kuchnia z listy `cuisineNames` w `PanelSelect`, domyślnie
  „Inna”, telefon), Adres (miasto, ulica i numer) i Właściciel (opcjonalnie: NIP i e-mail do
  `restaurant_owner_details`, bez konta w panelu), błąd pod każdym polem, zapis z okna (przy błędzie z bazy wpisane
  dane zostają), potem wyszukiwanie po nazwie. Telefon co najmniej 9 cyfr, bo `restaurants.phone` nie przyjmuje null.
  `restaurants.cuisine` to klucz kuchni (`inna`, `wloska`), nie nazwa: 0121 wpisywała domyślnie „Inna” i przyjmowała
  dowolny tekst, 0122 wpisuje `inna` i przyjmuje tylko klucz (żaden lokal nie powstał przez 0121). `dev_add_restaurant`
  (uprawnienie `restaurants`) zakłada lokal jak `panel_create_restaurant`: plan Free, ukryty (`listed = false`), bez
  wiersza w `restaurant_staff`, z położeniem ze środka widocznych lokali z tego miasta (bez nich środek Polski).
  Weryfikacja i dokładne położenie przez „Zweryfikuj”. Test: `apps/dev/test/table_dev_test.dart` („wyszukiwarka:
  dodaj lokal w oknie z prawej…”), rollback w bazie przed zapisem migracji.
- Czas pracy, wylogowanie przy zamknięciu, Statystyki zespołu i okna nad treścią w TableDev (20.12.2026, prośby
  użytkownika: „okna, które mają się nakładać na wszystko inne, czyli »Dodaj wpis« i »Dodaj lokal«, nie nakładają
  się”, „gdy wyłączy się aplikację, wylogowuje z konta”, „dodaj liczenie godzin od zalogowania się do wylogowania”,
  „dodaj takie same statystyki pracowników co w Table”; migracja 0123).
  Okna: „Dodaj wpis” w Statystykach to dalej okno obok panelu, ale nad treścią z cieniem
  (`SidePanelLayout(sheetOverContent: true)` w `apps/panel/lib/shared/side_panel.dart`; panel restauracji bez tej
  opcji dalej przesuwa treść), „Nowy lokal” też leży nad Wyszukiwarką.
  Zamknięcie TableDev wylogowuje: sesja logowania jest tylko w pamięci
  (`FlutterAuthClientOptions(persistSession: false)` w `apps/dev/lib/main.dart`; sesja zapisana przez starsze wersje
  w `shared_preferences` pod `sb-<projekt>-auth-token` jest usuwana przy starcie), a zamknięcie okna
  (`window_manager`, `setPreventClose`, `_SignOutOnClose`) najpierw kończy sesję pracy i wylogowuje
  (`DevRepository.closeApp`, najwyżej 7 s), potem zamyka okno. Interpretacja prośby: użytkownik pisał to jako
  nowe zachowanie (wcześniej TableDev pamiętał logowanie); do odwrócenia na prośbę.
  Czas pracy: `private.table_dev_sessions` (osoba, początek, ostatni znak życia, koniec, powód `logout`, `close`,
  `timeout`). Wejście do TableDev (`WorkClock` nad `DevShell` w `_AuthGate`, po zmianie hasła tymczasowego) woła
  `dev_session_start`, co minutę `dev_session_ping`; wylogowanie (`DevRepository.signOut`) i zamknięcie kończą sesję
  `dev_session_end`. Bez znaku przez 3 minuty (`private.dev_session_grace`: awaria, uśpiony komputer, brak sieci)
  sesja liczy się do ostatniego znaku, a następny znak zaczyna nową (`private.dev_session_end_at`), więc uśpiony
  komputer nie nabija godzin. Sesje na kilku komputerach naraz liczą się raz (`range_agg`). Obie funkcje
  pomocnicze mają stałą ścieżkę wyszukiwania (0124, ostrzeżenie Supabase `function_search_path_mutable`).
  Statystyki zespołu: grupa Zespół → zakładka „Statystyki zespołu” (`team_stats_screen.dart`, `TeamStatsScreen`,
  `DevTab.teamStats`, uprawnienie `team`), układ jak „Statystyki zespołu” w panelu: okres Dzisiaj / 7 dni / 14 dni /
  W tym miesiącu, kafle (godziny pracy ze średnią na osobę, teraz w pracy, logowania, zweryfikowane lokale
  z odrzuconymi, zamówienia Pro, zdalne sterowanie, dodane lokale) i tabela osób (Teraz: „w pracy od 9:12” albo
  „ostatnio …”, logowania, dni, weryfikacje, Pro, zdalnie, dodane, godziny z paskiem). Odświeża się co minutę.
  Kliknięta osoba otwiera okno przy prawej krawędzi nad tabelą (`WorkSessionsSheet`): zalogowania dzień po dniu
  („09:00 – 17:30”, po północy z dniem, trwające „teraz”), godziny dnia (`mergedSeconds`, nakładające się raz)
  i jak się skończyło (Wylogowanie, Zamknięcie TableDev, Brak połączenia); Esc zamyka. Baza: `dev_team_stats(od,
  do)` (uprawnienie `team`; okres przycina sesje, najwyżej 400 dni) i `dev_team_sessions(osoba, od, do)` (swoje
  każdy, cudze z `team`). Kto dodał lokal ręcznie, zapisuje od 0123 `private.dev_added_restaurants`
  (`dev_add_restaurant`); weryfikacje z `restaurant_verifications.dev_id`, Pro z `pro_orders.handled_by`
  (`active` i `rejected`), zdalne sterowanie z `dev_remote_sessions`. Zgłoszenia błędów nie mają autora zmiany, więc
  ich nie liczymy. Testy: `apps/dev/test/table_dev_test.dart` („statystyki zespołu: …”, czas pracy w „logowanie: …”,
  okna nad treścią w „statystyki: finanse…” i „wyszukiwarka: dodaj lokal…”); rollback w bazie przed zapisem
  migracji (nakładające się sesje, przerwa ponad 3 minuty, przycięty okres, wylogowanie, odmowy dla osób spoza
  zespołu, autor dodanego lokalu).
- „Kto dodał” w lokalach (20.12.2026, prośba użytkownika: „dodaj widoczność »Kto dodał« w lokalach”; migracja 0125).
  `private.dev_restaurant_author(lokal)` daje `added_by` w karcie lokalu (`private.dev_restaurant_card`, więc
  Wyszukiwarka, widżety, zgłoszenia i strona lokalu): `tabledev` (osoba z zespołu z `dev_added_restaurants`, imię
  i nazwisko albo e-mail), `example` (dane przykładowe), `owner` (lokal założony razem z kontem właściciela:
  `panel_create_restaurant` zapisuje lokal i właściciela w jednej transakcji, więc mają ten sam `created_at`; tak jest
  z Domino's i REVE), `team` (reszta: wpisany przez zespół w bazie). Nic nowego się nie zapisuje. TableDev:
  `RestaurantAuthor` w `data.dart` (`who`, `how`, `description`), w wynikach Wyszukiwarki kolumna „Kto dodał”
  zamiast „Dodany” (osoba, pod nią „w TableDev · 9 gru 2026”), na stronie lokalu wiersz „Kto dodał” pod „Dodany”.
  Test: `apps/dev/test/table_dev_test.dart` („wyszukiwarka: kto dodał lokal…”, „kto dodał: opis…”); rollback w bazie
  przed wdrożeniem (TableDev, strona Table, w bazie, przykładowe, widżet, wyszukiwarka).
- Logowanie i okno TableDev (23.12.2026, prośby użytkownika: „e-mail ma być zapamiętywany przy logowaniu”, „zrób takie
  samo otwieranie TableDev, co poprzednio robiliśmy z Table”). Ostatni e-mail wpisany przy logowaniu leży na tym
  komputerze (`LoginEmailStore` w `login_email.dart`, klucz `tabledev_email`), pole wypełnia się samo, a kursor stoi
  w haśle; hasła i sesji TableDev dalej nie zapisuje. Okno otwiera się zmaksymalizowane (`openPanelWindow`
  z `apps/panel/lib/app/platform.dart` w `main.dart`), najmniejsze 1100 × 720; `flutter_window.cpp` pokazuje okno
  tylko, gdy jeszcze go nie widać, jak w panelu. Opcji pełnego ekranu przy starcie TableDev nie ma.

## Zasady projektu

- Czcionka Geist (400/500/600, bez 700). Skala tekstu w `AppTheme`.
- Kolory: tło #161616 (ciemny), akcent #00F8B9. W jasnym motywie tekst akcentu #007A5C, wypełnienia #00F8B9.
- Panel w ciemnym motywie ma własną, chłodniejszą paletę `PanelPalette.dark` (`apps/panel/lib/app/panel_theme.dart`):
  tło #09090B, karty #111113, elementy na kartach #19191C, obrysy zamiast cieni. Aplikacja dla gości zostaje przy `AppPalette.dark`.
- Pierścienie zamiast twardych obramowań, zgodne promienie (karta 22 = element 8 + odstęp 14), `PressScale` 0.96.
- Liczby tabelaryczne w cenach, godzinach i telefonach.
- Wszystkie powiadomienia przez push, SMS tylko do logowania. Push jeszcze niepodłączony (wymaga Firebase i konta Apple Developer).
- Opinie bez weryfikacji (rezerwacja albo zamówienie z aplikacji, najwyżej 48 godzin po wizycie, dostawie albo
  odbiorze, 0082) nie liczą się do rankingu ani poziomu cen.
- Poziom cen $–$$$$ liczy trigger z mediany `price_per_person` w zweryfikowanych opiniach (≤30, ≤50, ≤80, >80 zł).
- Po usunięciu konta opinie zostają jako anonimowe („Były gość”).
- Profil gościa ma `first_name` (widoczne przy opiniach) i `full_name` (tylko dla restauracji).
- Plan Free: przycisk „Zadzwoń”. Plan Pro: rezerwacja w aplikacji, plan sali 2D, automatyczny dobór stolika.

## Sprawdzanie

- `flutter analyze` bez uwag w każdej zmienionej aplikacji i pakiecie, `flutter test` w `apps/guest`,
  `apps/panel`, `apps/staff` i `apps/dev`, przed każdą instalacją.
- Zrzut okna panelu (PrintWindow) bywa biały przy Impellerze albo wygaszonym monitorze. Wtedy wygląd sprawdzamy
  testem z `matchesGoldenFile` i prawdziwą czcionką Geist, poza repozytorium.
