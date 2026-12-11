import 'package:table_core/table_core.dart';

/// Kategorie „Ustawień lokalu” (08.12.2026, prośba użytkownika: „zmień UI Ustawienia, posegreguj je dokładnie, dodaj
/// przyciski np. Dostawy i w nim są wszystkie ustawienia lokalu”; „Dane lokalu przenieś do Ustawienia pod nowym UI”).
/// Po lewej przyciski kategorii jak w ustawieniach UniFi, po prawej sekcje wybranej kategorii.
/// [slug] to `?kategoria=` w adresie `/ustawienia` (np. link „Ustawienia → Dostawy” z innej zakładki).
enum SettingsCategory {
  venue('lokal', 'Lokal', 'Widoczność w aplikacji, banner, dane lokalu i właściciela', AppIcons.storefront, [
    'Widoczność w aplikacji',
    'Banner',
    'Nazwa',
    'Kuchnia',
    'Telefon',
    'Opis',
    'Adres',
    'Miasto',
    'Poziom cen',
    'Dane właściciela',
    'NIP',
    'Firma',
    'Dane lokalu',
  ]),
  hours('godziny', 'Godziny otwarcia', 'Godziny, dni wyjątkowe i zamknięcie dnia', AppIcons.clock, [
    'Godziny otwarcia',
    'Dni wyjątkowe',
    'Święto',
    'Zamknięte',
    'Zamknięcie dnia',
    'Po północy',
  ]),
  // Podsumowanie dnia (0114, 11.12.2026, prośba użytkownika: „dodaj w ustawieniach opcję, ile trzeba gotówki
  // zostawać na następny dzień”).
  daySummary('podsumowanie', 'Podsumowanie dnia', 'Gotówka zostawiana w kasie na następny dzień', AppIcons.cashRegister, [
    'Gotówka na następny dzień',
    'Pogotowie kasowe',
    'Kasa',
    'Zakończ dzień',
    'Koperta',
  ]),
  reservations('rezerwacje', 'Rezerwacje', 'Rezerwacje w aplikacji i zadatek', AppIcons.calendarCheck, [
    'Rezerwacje w aplikacji',
    'Co ile minut',
    'Największa grupa',
    'Zadatek',
    'Osoby',
  ]),
  delivery('dostawy', 'Dostawy', 'Dostawa i odbiór, płatności, opłaty według km i platformy', AppIcons.moped, [
    'Dostawa',
    'Odbiór osobisty',
    'Na wynos',
    'Gotówka',
    'Karta przy odbiorze',
    'Opłata za dostawę',
    'Strefy',
    'Kilometry',
    'km',
    'Minimalne zamówienie',
    'Obszar dostawy',
    'Limity',
    'Najwięcej sztuk',
    'Platformy dostaw',
    'Glovo',
    'Uber Eats',
    'Wolt',
    'Pyszne.pl',
    'Bolt Food',
  ]),
  staff('pracownicy', 'Pracownicy', 'Grafik i termin zgłaszania godzin', AppIcons.users, [
    'Grafik pracowników',
    'Okres zgłaszania',
    'Termin zgłaszania',
    'Dyspozycyjność',
  ]),
  inventory('inwentaryzacja', 'Inwentaryzacja', 'Jak często liczyć składniki', AppIcons.package, [
    'Okres inwentaryzacji',
    'Składniki',
    'Spis',
  ]),
  // Grupy zakładek jak rozszerzenia (10.12.2026, prośba użytkownika): instalowanie i odinstalowanie, Management
  // wbudowany.
  extensions('rozszerzenia', 'Rozszerzenia', 'Zakładki panelu do zainstalowania i odinstalowania', AppIcons.puzzlePiece, [
    'Rozszerzenia',
    'Zainstaluj',
    'Pobierz',
    'Odinstaluj',
    'Zakładki',
    'Rezerwacje',
    'Zamówienia',
    'Kuchnia',
    'Dostawy',
    'Pracownicy',
    'Baza klientów',
    'Management',
  ]),
  computer('komputer', 'Ten komputer', 'Ustawienia tylko tego komputera', AppIcons.monitor, [
    'Pełny ekran',
    'Uruchamianie',
  ]);

  const SettingsCategory(this.slug, this.label, this.description, this.icon, this.keywords);

  final String slug;
  final String label;
  final String description;
  final AppIconData icon;

  /// Nazwy sekcji i wierszy w kategorii: wyszukiwanie w panelu po lewej znajduje kategorię po nich.
  final List<String> keywords;

  /// Kategoria ma sens przy zainstalowanych rozszerzeniach ([removed]: odinstalowane): bez Rezerwacji nie ma
  /// ustawień rezerwacji, bez Dostaw i Zamówień (odbiór) nie ma ustawień dostawy, bez Pracowników grafiku.
  bool visibleWith(Set<String> removed) => switch (this) {
    reservations => !removed.contains('reservations'),
    delivery => !(removed.contains('deliveries') && removed.contains('orders')),
    staff => !removed.contains('staff'),
    _ => true,
  };

  static SettingsCategory? fromSlug(String? slug) {
    for (final c in values) {
      if (c.slug == slug) return c;
    }
    return null;
  }

  /// Dopasowanie do wyszukiwania: null, gdy kategoria nie pasuje; pusty napis, gdy pasuje nazwa albo opis;
  /// inaczej pierwsza pasująca nazwa wiersza (pokazana pod kategorią zamiast opisu).
  String? match(String query) {
    final q = _fold(query.trim());
    if (q.isEmpty) return '';
    if (_fold(label).contains(q) || _fold(description).contains(q)) return '';
    for (final k in keywords) {
      if (_fold(k).contains(q)) return k;
    }
    return null;
  }
}

/// Małe litery bez polskich znaków, żeby „oplata” znalazło „Opłata”.
String _fold(String s) {
  const from = 'ąćęłńóśźż';
  const to = 'acelnoszz';
  final lower = s.toLowerCase();
  final out = StringBuffer();
  for (final ch in lower.split('')) {
    final i = from.indexOf(ch);
    out.write(i < 0 ? ch : to[i]);
  }
  return out.toString();
}
