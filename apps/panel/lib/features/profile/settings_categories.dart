import 'package:table_core/table_core.dart';

/// Kategorie „Ustawień lokalu” (08.12.2026, prośba użytkownika: „zmień UI Ustawienia, posegreguj je dokładnie, dodaj
/// przyciski np. Dostawy i w nim są wszystkie ustawienia lokalu”; „Dane lokalu przenieś do Ustawienia pod nowym UI”).
/// Po lewej przyciski kategorii jak w ustawieniach UniFi, po prawej sekcje wybranej kategorii.
/// [slug] to `?kategoria=` w adresie `/ustawienia` (np. link „Ustawienia → Dostawy” z innej zakładki).
enum SettingsCategory {
  venue('lokal', 'Lokal', AppIcons.storefront, [
    'Widoczność w aplikacji',
    'Banner',
    'Nazwa',
    'Kuchnia',
    'Telefon',
    'Opis',
    'Adres',
    'Miasto',
    'Położenie na mapie',
    'Lokalizacja',
    'Pinezka',
    'Poziom cen',
    'Dane właściciela',
    'NIP',
    'Firma',
    'Dane lokalu',
  ]),
  hours('godziny', 'Godziny otwarcia', AppIcons.clock, [
    'Godziny otwarcia',
    'Dni wyjątkowe',
    'Święto',
    'Zamknięte',
    'Po północy',
  ]),
  // Rozliczenia (0126, 21.12.2026, prośba użytkownika; wcześniej „Podsumowanie dnia” z gotówką na następny dzień).
  settlements('rozliczenia', 'Rozliczenia', AppIcons.handCoins, [
    'Rozliczenie kelnerów',
    'Na bieżąco',
    'Na koniec dnia',
    'Napiwki',
    'Kasa',
  ]),
  reservations('rezerwacje', 'Rezerwacje', AppIcons.calendarCheck, [
    'Rezerwacje w aplikacji',
    'Co ile minut',
    'Największa grupa',
    'Zadatek',
    'Osoby',
  ]),
  delivery('dostawy', 'Dostawy', AppIcons.moped, [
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
    'Dostawcy',
    'Kontrola auta',
    'Licznik',
    'Zdjęcia auta',
    'Platformy dostaw',
    'Glovo',
    'Uber Eats',
    'Wolt',
    'Pyszne.pl',
    'Bolt Food',
  ]),
  staff('pracownicy', 'Pracownicy', AppIcons.users, [
    'Grafik pracowników',
    'Okres zgłaszania',
    'Termin zgłaszania',
    'Dyspozycyjność',
  ]),
  inventory('inwentaryzacja', 'Inwentaryzacja', AppIcons.package, [
    'Okres inwentaryzacji',
    'Składniki',
    'Spis',
  ]),
  // Grupy zakładek jak rozszerzenia (10.12.2026, prośba użytkownika): instalowanie i odinstalowanie, Management
  // wbudowany.
  extensions('rozszerzenia', 'Rozszerzenia', AppIcons.puzzlePiece, [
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
  computer('komputer', 'Ten komputer', AppIcons.monitor, [
    'Pełny ekran',
    'Uruchamianie',
  ]);

  const SettingsCategory(this.slug, this.label, this.icon, this.keywords);

  final String slug;
  final String label;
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

  /// Dopasowanie do wyszukiwania: null, gdy kategoria nie pasuje; pusty napis, gdy pasuje nazwa;
  /// inaczej pierwsza pasująca nazwa wiersza (pokazana pod kategorią).
  String? match(String query) {
    final q = _fold(query.trim());
    if (q.isEmpty) return '';
    if (_fold(label).contains(q)) return '';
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
