import 'dart:math';

typedef Json = Map<String, dynamic>;

/// Zmiany nie da się zrobić bez internetu albo łamie reguły (np. rachunek jest już zamknięty). Komunikat dla obsługi.
class OfflineRefusal implements Exception {
  const OfflineRefusal(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Jedna zmiana czekająca na wysłanie do bazy: funkcja panelu ([fn] z [args]) albo zapis do tabeli ([method] i [path]).
class OfflineOp {
  const OfflineOp({
    required this.key,
    required this.userId,
    required this.at,
    this.fn,
    this.args = const {},
    this.number,
    this.method,
    this.path,
    this.body,
    this.prefer,
  });

  /// Numer zmiany. Baza wykona ją dokładnie raz, a nowy rachunek albo pozycja dostaje ten sam numer (id).
  final String key;

  /// Konto, na którym zmiana powstała. Wysyła się tylko z tego samego konta.
  final String userId;
  final DateTime at;

  final String? fn;
  final Json args;

  /// Numer zamówienia na wynos nadany na tym komputerze (jest już na wydrukach).
  final int? number;

  final String? method;

  /// Ścieżka z parametrami, np. `menu_items?id=eq.…`.
  final String? path;
  final Object? body;
  final String? prefer;

  bool get isTable => fn == null;
  String? get table => path?.split('?').first;

  Json toJson() => {
    'key': key,
    'user': userId,
    'at': at.toUtc().toIso8601String(),
    if (fn != null) 'fn': fn,
    if (args.isNotEmpty) 'args': args,
    if (number != null) 'number': number,
    if (method != null) 'method': method,
    if (path != null) 'path': path,
    if (body != null) 'body': body,
    if (prefer != null) 'prefer': prefer,
  };

  factory OfflineOp.fromJson(Json json) => OfflineOp(
    key: json['key'] as String,
    userId: json['user'] as String,
    at: DateTime.parse(json['at'] as String),
    fn: json['fn'] as String?,
    args: json['args'] as Json? ?? const {},
    number: json['number'] as int?,
    method: json['method'] as String?,
    path: json['path'] as String?,
    body: json['body'],
    prefer: json['prefer'] as String?,
  );
}

final _random = Random.secure();

/// Losowy numer (UUID v4), taki sam jak nadaje baza.
String newOfflineId() {
  final b = List<int>.generate(16, (_) => _random.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}
