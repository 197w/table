import 'app_icons.dart';

/// Powód problemu z dostawą zgłoszonego przez kierowcę w Table for employees (0109, 10.12.2026, prośba użytkownika:
/// przycisk „Problem” pod stanem dowozu, gdy kierowca wyjechał, z powodami typu „Brak kontaktu z klientem”).
/// Klucze są w bazie (`delivery_problems.reason`), więc nazwy można zmieniać, a kluczy nie.
///
/// Ta sama lista służy do „Powód anulacji zamówienia” ([cancelReasons], 0129, 30.12.2026, prośba użytkownika).
enum DeliveryProblemReason {
  noContact('no_contact', 'Brak kontaktu z klientem', AppIcons.phoneX),
  noOpen('no_open', 'Klient nie otworzył drzwi', AppIcons.doorOpen),
  address('address', 'Nie mogę znaleźć adresu', AppIcons.mapPin),
  noEntry('no_entry', 'Nie mogę wejść do budynku', AppIcons.lock),
  refused('refused', 'Klient odmówił przyjęcia', AppIcons.prohibit),
  payment('payment', 'Problem z płatnością', AppIcons.money),
  damaged('damaged', 'Zamówienie uszkodzone', AppIcons.package),
  accident('accident', 'Wypadek', AppIcons.warning),
  vehicle('vehicle', 'Awaria auta', AppIcons.car),
  delay('delay', 'Duże opóźnienie', AppIcons.hourglass),
  other('other', 'Inny problem', AppIcons.chatText);

  const DeliveryProblemReason(this.key, this.label, this.icon);

  final String key;
  final String label;
  final AppIconData icon;

  /// „Inny problem” wymaga opisu.
  bool get needsNote => this == other;

  /// Powody anulacji: zamówienie nie dojechało. Opóźnienie nie jest powodem, żeby nie dostarczyć.
  static List<DeliveryProblemReason> get cancelReasons => [for (final r in values) if (r != delay) r];

  /// Nazwa na liście powodów anulacji.
  String get cancelLabel => this == other ? 'Inny powód' : label;

  static DeliveryProblemReason from(Object? key) =>
      values.firstWhere((r) => r.key == key, orElse: () => other);
}

/// Otwarty problem przy dostawie.
class DeliveryProblem {
  const DeliveryProblem({required this.reason, required this.createdAt, this.note, this.courierName});

  final DeliveryProblemReason reason;
  final String? note;
  final DateTime createdAt;

  /// Kto zgłosił (panel; w telefonie to zawsze ja).
  final String? courierName;

  /// „Brak kontaktu z klientem · Nie odbiera domofonu”.
  String get text => [reason.label, ?note].join(' · ');

  /// Dlaczego nie dostarczono: „Klient odmówił przyjęcia”, a przy „Inny powód” to, co wpisał kierowca.
  String get cancelText =>
      reason.needsNote && note != null ? note! : [reason.cancelLabel, ?note].join(' · ');

  static DeliveryProblem? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = json['created_at'];
    final note = (json['note'] as String?)?.trim();
    return DeliveryProblem(
      reason: DeliveryProblemReason.from(json['reason']),
      note: note == null || note.isEmpty ? null : note,
      createdAt: at is String ? DateTime.parse(at).toLocal() : DateTime.now(),
      courierName: (json['member'] as Map?)?['name'] as String?,
    );
  }
}
