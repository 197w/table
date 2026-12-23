import 'package:table_core/table_core.dart';

import 'app.dart';

/// Zakładka w bocznym pasku: ścieżka, nazwa w podpowiedzi i ikona.
class PanelTab {
  const PanelTab(this.route, this.label, this.icon);

  final String route;
  final String label;
  final AppIconData icon;
}

/// Grupy zakładek w górnym pasku. Wybrana grupa pokazuje swoje zakładki w bocznym pasku.
enum PanelSection {
  reservations('Rezerwacje', AppIcons.calendarDots, [
    PanelTab(PanelRoutes.reservations, 'Rezerwacje', AppIcons.calendarDots),
  ]),
  // Rachunki przy stolikach, historia, kompletowanie dań i paczek oraz wydawanie zamówień na odbiór.
  orders('Zamówienia', AppIcons.receipt, [
    PanelTab(PanelRoutes.orders, 'Zamówienia', AppIcons.receipt),
    PanelTab(PanelRoutes.history, 'Historia zamówień', AppIcons.clockBack),
    PanelTab(PanelRoutes.serving, 'Kompletowanie', AppIcons.callBell),
    PanelTab(PanelRoutes.pickup, 'Odbiór', AppIcons.shoppingBag),
    PanelTab(PanelRoutes.invoices, 'Faktury', AppIcons.fileText),
  ]),
  kitchen('Kuchnia', AppIcons.chefHat, [
    PanelTab(PanelRoutes.kitchen, 'Kuchnia', AppIcons.chefHat),
  ]),
  deliveries('Dostawy', AppIcons.moped, [
    PanelTab(PanelRoutes.deliveries, 'Dostawy', AppIcons.moped),
    PanelTab(PanelRoutes.deliveryMap, 'Mapa', AppIcons.mapTrifold),
    PanelTab(PanelRoutes.fleet, 'Flota', AppIcons.car),
  ]),
  staff('Pracownicy', AppIcons.usersThree, [
    PanelTab(PanelRoutes.staff, 'Pracownicy', AppIcons.usersThree),
    PanelTab(PanelRoutes.schedule, 'Grafik', AppIcons.calendarDots),
    PanelTab(PanelRoutes.teamStats, 'Statystyki', AppIcons.chartBarHorizontal),
    PanelTab(PanelRoutes.announcements, 'Informacje dla pracowników', AppIcons.megaphone),
  ]),
  customers('Baza klientów', AppIcons.addressBook, [
    PanelTab(PanelRoutes.customers, 'Klienci', AppIcons.userList),
    PanelTab(PanelRoutes.reviews, 'Opinie', AppIcons.chatCircle),
  ]),
  // Prowadzenie lokalu: koniec dnia, godziny pracowników, menu, inwentaryzacja i wyniki.
  management('Management', AppIcons.briefcase, [
    PanelTab(PanelRoutes.daySummary, 'Podsumowanie dnia', AppIcons.cashRegister),
    // Kalendarz wydarzeń lokalu i pracowników (8.11.2026, wygląd jak Notion Calendar).
    PanelTab(PanelRoutes.calendar, 'Kalendarz', AppIcons.calendar),
    PanelTab(PanelRoutes.unclosed, 'Niezamknięte zamówienia', AppIcons.hourglass),
    // Kursy dostawców: zamówienia, adresy, auta i opłacenie (20.11.2026).
    PanelTab(PanelRoutes.settlements, 'Rozliczenia', AppIcons.handCoins),
    PanelTab(PanelRoutes.hours, 'Godziny pracy', AppIcons.clockUser),
    PanelTab(PanelRoutes.menu, 'Menu', AppIcons.bookOpen),
    PanelTab(PanelRoutes.inventory, 'Inwentaryzacja', AppIcons.package),
    PanelTab(PanelRoutes.stats, 'Statystyki', AppIcons.chartPie),
    PanelTab(PanelRoutes.discounts, 'Kody rabatowe', AppIcons.sealPercent),
    PanelTab(PanelRoutes.export, 'Eksport', AppIcons.fileArrowDown),
  ]);

  const PanelSection(this.label, this.icon, this.tabs);

  final String label;
  final AppIconData icon;
  final List<PanelTab> tabs;

  /// Grupy działają jak rozszerzenia (10.12.2026, prośba użytkownika: „restauracja wykupiła plan, ale nie potrzebuje
  /// dostaw, więc może je odinstalować”): lokal instaluje i odinstalowuje je w Ustawieniach → Rozszerzenia.
  /// Klucz w bazie (`restaurants.removed_extensions`, 0110) to [name]. Management jest wbudowany.
  bool get removable => this != management;

  /// Opis rozszerzenia w Ustawieniach → Rozszerzenia.
  String get extensionDescription => switch (this) {
    reservations => 'Rezerwacje stolików z aplikacji Table i od obsługi, plan sali na żywo, lista oczekujących.',
    orders => 'Rachunki przy stolikach, historia zamówień, kompletowanie, odbiór osobisty i faktury od dostawców.',
    kitchen => 'Ekran kuchni z bilecikami, czasami i dźwiękiem nowego zamówienia.',
    deliveries => 'Zamówienia z dostawą, mapa kursów z trasami i flota aut dostawców.',
    staff => 'Zespół i stanowiska, grafik, statystyki zespołu i informacje dla pracowników.',
    customers => 'Baza klientów z historią i notatkami oraz opinie gości.',
    management => 'Podsumowanie dnia, kalendarz, menu, inwentaryzacja, statystyki, kody rabatowe i eksport.',
  };

  /// Co się zmieni po odinstalowaniu (okno potwierdzenia).
  String get uninstallEffects => switch (this) {
    reservations => 'Goście nie zarezerwują stolika w aplikacji Table (zobaczą „Zadzwoń”), a lista oczekujących '
        'się zamknie. Rezerwacje i plan sali zostają w bazie.',
    orders => 'Zniknie Zamówienia, Historia zamówień, Kompletowanie, Odbiór i Faktury. Odbiór osobisty w aplikacji Table '
        'się wyłączy. Kelner w Table for employees dalej widzi swoje zamówienia.',
    kitchen => 'Zniknie ekran kuchni. Dania wysłane na kuchnię będą od razu „do wydania”.',
    deliveries => 'Zniknie Dostawy, Mapa i Flota, a dostawa w aplikacji Table się wyłączy.',
    staff => 'Zniknie Pracownicy, Grafik, Statystyki zespołu i Informacje. Pracownicy dalej logują się kodem.',
    customers => 'Zniknie Baza klientów i Opinie w panelu. Goście dalej mogą wystawiać opinie.',
    management => '',
  };

  /// Grupa, do której należy adres. Null: strona spoza grup (np. Ustawienia lokalu).
  static PanelSection? forRoute(String location) {
    for (final section in values) {
      if (section.tabs.any((t) => location.startsWith(t.route))) return section;
    }
    return null;
  }

  static PanelSection? byName(String? name) {
    for (final section in values) {
      if (section.name == name) return section;
    }
    return null;
  }
}

/// Zakładki lokalu na dole bocznego paska, wspólne dla wszystkich grup.
const placeTabs = [
  // Ustawienia z kategoriami; „Dane lokalu” są w nich od 08.12.2026 (kategoria „Lokal”), bez osobnej zakładki.
  PanelTab(PanelRoutes.settings, 'Ustawienia lokalu', AppIcons.gear),
  // Drukarka etykiet i edytor etykiet (6.11.2026).
  PanelTab(PanelRoutes.printers, 'Drukarki i terminal', AppIcons.printer),
  // Logi i Time Machine (od 10.2026 pod ustawieniami, nie w Management).
  PanelTab(PanelRoutes.activity, 'Logi', AppIcons.clockCounterClockwise),
  PanelTab(PanelRoutes.floor, 'Edycja sali', AppIcons.blueprint),
];

/// Czy grupa zakładek z adresem [location] jest zainstalowana w lokalu ([removed]: odinstalowane rozszerzenia).
/// Adresy poza grupami (Ustawienia, Drukarki, Logi, Edycja sali) i Management są zawsze.
bool routeInstalled(String location, Set<String> removed) {
  if (removed.isEmpty) return true;
  final section = PanelSection.forRoute(location);
  return section == null || !section.removable || !removed.contains(section.name);
}

/// Wszystkie zakładki panelu po kolei: grupy, a potem zakładki lokalu.
List<PanelTab> get allPanelTabs => [
  for (final section in PanelSection.values) ...section.tabs,
  ...placeTabs,
];
