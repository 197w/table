/// Rodzaj zmiany składnika w pozycji zamówienia (`order_items.changes[].kind`), wspólny dla panelu i aplikacji
/// Table for employees. Od 02.12.2026 przy nabijaniu: „Normalnie” (bez zmiany), „Podwójnie”, „Potrójnie”
/// (prośba użytkownika: „Bez i Więcej przy zamawianiu zastąp Normalnie, Podwójnie, Potrójnie”; migracja 0100).
/// [normal] to inny składnik (spoza receptury) w zwykłej ilości (02.12.2026: „niech też będzie możliwość zaznaczenia
/// Normalnie, a nie tylko Podwójnie, Potrójnie”; migracja 0101). [without] i [extra] to dawne „Bez” i „Więcej”:
/// zostają w starych zamówieniach i tylko się je wyświetla.
enum ChangeKind {
  normal('normal', 'normalnie'),
  doubled('double', 'podwójnie'),
  tripled('triple', 'potrójnie'),
  without('without', 'bez'),
  extra('extra', 'więcej');

  const ChangeKind(this.key, this.label);

  /// Wartość w bazie.
  final String key;

  /// „podwójnie”, małą literą (na bilecie kuchni wielkimi).
  final String label;

  /// Składnika jest więcej (kuchnia: kolor akcentu), a nie mniej.
  bool get adds => this != without;

  /// Ilość składnika z receptury do wyboru („Normalnie” to brak zmiany, więc go tu nie ma).
  static const choices = [doubled, tripled];

  /// Ilość innego, wpisanego składnika.
  static const customChoices = [normal, doubled, tripled];

  static ChangeKind? fromKey(Object? key) {
    for (final k in values) {
      if (k.key == key) return k;
    }
    return null;
  }
}
