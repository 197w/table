/// Kursy dostawcy na ekranie samochodu: Android Auto i CarPlay.
///
/// Aplikacja Table for employees podaje tu gotowy opis ekranu ([TableCar.show], [CarView]): teksty, ikony i kolory
/// są wspólne dla obu systemów, a wtyczka tylko je rysuje. Trzyma go po stronie natywnej, więc ekran samochodu
/// pokazuje kurs od razu po podłączeniu telefonu, także gdy aplikacja jest w tle. [TableCar.connection] mówi, czy
/// telefon jest podłączony do samochodu (automatyczne rozpoznanie).
library;

import 'dart:async';

import 'package:flutter/services.dart';

/// Rodzaj połączenia z samochodem.
enum CarConnection {
  none,

  /// Android Auto na ekranie samochodu (albo w emulatorze DHU).
  androidAuto,

  /// CarPlay na ekranie samochodu (albo w symulatorze CarPlay w Xcode).
  carPlay,
}

/// Ikona wiersza. Nazwa trafia do kodu natywnego (Android: `table_car_<nazwa>.xml`, iOS: symbol SF).
enum CarGlyph { address, cooking, pickup, moped, restaurant, cash, card, paid, customer, shift }

/// Kolor ikony i stanu: jak w zakładce „Dostawy” na telefonie.
enum CarTone {
  /// Bez koloru (dane klienta).
  plain,

  /// Zielony: adres, gotowe do odbioru, opłacone.
  accent,

  /// Niebieski: w drodze.
  info,

  /// Pomarańczowy: w przygotowaniu, pieniądze do pobrania.
  pending,
}

/// Wiersz na ekranie samochodu: duży tytuł, pod nim [status] w kolorze [tone] i zwykłe [lines].
/// Samochód pokazuje pod tytułem najwyżej dwie linie.
class CarRow {
  const CarRow({
    required this.glyph,
    required this.title,
    this.tone = CarTone.plain,
    this.status,
    this.lines = const [],
  });

  final CarGlyph glyph;
  final String title;
  final CarTone tone;
  final String? status;
  final List<String> lines;

  Map<String, Object> toMap() => {
    'icon': glyph.name,
    'title': title,
    'tone': tone.name,
    'status': ?status,
    'lines': lines,
  };
}

/// Jedna dostawa: wiersze jej ekranu, skrót na listę wszystkich dostaw oraz adres i telefon dla przycisków
/// „Nawiguj” i „Zadzwoń”.
class CarStop {
  const CarStop({
    required this.id,
    required this.address,
    required this.phone,
    required this.rows,
    required this.summary,
  });

  final String id;
  final String address;
  final String phone;

  /// Najwyżej cztery (tyle mieści Android Auto).
  final List<CarRow> rows;
  final CarRow summary;

  Map<String, Object> toMap() => {
    'id': id,
    'address': address,
    'phone': phone,
    'rows': [for (final r in rows) r.toMap()],
    'summary': summary.toMap(),
  };
}

/// Cały ekran samochodu. Z dostawami ([stops], po kolei) pokazuje pierwszą, a resztę na liście; bez nich [rows]
/// (kolejka, powrót do lokalu) i „Nawiguj do lokalu”, gdy jest [returnTo].
class CarView {
  const CarView({this.stops = const [], this.rows = const [], this.returnTo});

  final List<CarStop> stops;
  final List<CarRow> rows;

  /// Adres lokalu, do którego dostawca wraca.
  final String? returnTo;

  Map<String, Object> toMap() => {
    'stops': [for (final s in stops) s.toMap()],
    'rows': [for (final r in rows) r.toMap()],
    'returnTo': ?returnTo,
  };
}

abstract final class TableCar {
  static const _channel = MethodChannel('pl.table.car');
  static const _events = EventChannel('pl.table.car/connection');

  /// Pokazuje [view] w samochodzie. Ten sam widok drugi raz niczego nie odświeża.
  static Future<void> show(CarView view) async {
    try {
      await _channel.invokeMethod<void>('show', view.toMap());
    } on MissingPluginException {
      // Platforma bez samochodu (testy, komputer): nic do zrobienia.
    } on PlatformException {
      // Ekran samochodu nie jest dostępny.
    }
  }

  /// Czy telefon jest teraz podłączony do samochodu. Nowa wartość przy każdej zmianie.
  /// Bez wtyczki (testy, platforma bez samochodu) strumień od razu się kończy.
  static Stream<CarConnection> get connection async* {
    try {
      await _channel.invokeMethod<void>('ping');
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
    yield* _events.receiveBroadcastStream().map(
      (value) => switch (value) {
        'android_auto' => CarConnection.androidAuto,
        'carplay' => CarConnection.carPlay,
        _ => CarConnection.none,
      },
    ).handleError((Object _) {});
  }
}
