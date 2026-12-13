/// Modele danych. Nazwy pól w JSON odpowiadają kolumnom i funkcjom z supabase/migrations.
library;

import 'package:table_core/table_core.dart' show DeliveryFeeTier, MenuSeason;

double? _toDouble(Object? value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString());
}

int _toInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

// ---------------------------------------------------------------
// Lokale
// ---------------------------------------------------------------

class RestaurantSummary {
  const RestaurantSummary({
    required this.id,
    required this.name,
    required this.cuisine,
    required this.priceLevel,
    required this.address,
    required this.city,
    required this.isPro,
    required this.isExample,
    this.logoUrl,
    required this.distanceM,
    required this.verifiedReviews,
    required this.unverifiedReviews,
    this.foodAvg,
    this.foodScore,
    this.coverUrl,
    this.deliveryEnabled = false,
    this.pickupEnabled = false,
    this.matchedDish,
    this.hours = const [],
  });

  final String id;
  final String name;
  final String cuisine;
  final int priceLevel;

  /// Godziny otwarcia (do „Otwarte do 22:00” i „Wkrótce zamknięcie” na kafelku). Puste: lokal ich nie podał.
  final List<OpeningHours> hours;

  /// Zdjęcie na kartę: zdjęcie lokalu albo pierwsze zdjęcie dania z menu. Null: karta z ikoną kuchni.
  final String? coverUrl;
  final bool deliveryEnabled;
  final bool pickupEnabled;

  /// Danie z menu pasujące do wpisanej frazy, np. „Pizza Margherita” przy „pizza”.
  final String? matchedDish;

  /// Zamówienie w aplikacji (dostawa albo odbiór) jest tylko w planie Pro.
  bool get canOrder => isPro && (deliveryEnabled || pickupEnabled);
  final String address;
  final String city;
  final bool isPro;
  final bool isExample;
  final String? logoUrl;
  final double distanceM;
  final int verifiedReviews;
  final int unverifiedReviews;
  final double? foodAvg;
  final double? foodScore;

  factory RestaurantSummary.fromJson(Map<String, dynamic> json) {
    return RestaurantSummary(
      id: json['id'] as String,
      name: json['name'] as String,
      cuisine: json['cuisine'] as String,
      priceLevel: _toInt(json['price_level']),
      address: json['address'] as String,
      city: json['city'] as String,
      isPro: json['plan'] == 'pro',
      isExample: json['is_example'] == true,
      logoUrl: json['logo_url'] as String?,
      distanceM: _toDouble(json['distance_m']) ?? 0,
      verifiedReviews: _toInt(json['verified_reviews']),
      unverifiedReviews: _toInt(json['unverified_reviews']),
      foodAvg: _toDouble(json['food_avg']),
      foodScore: _toDouble(json['food_score']),
      coverUrl: (json['cover_url'] as String?)?.trim().isEmpty ?? true ? null : json['cover_url'] as String,
      deliveryEnabled: json['delivery_enabled'] == true,
      pickupEnabled: json['pickup_enabled'] == true,
      matchedDish: json['matched_dish'] as String?,
      hours: [
        for (final h in json['hours'] as List? ?? const []) OpeningHours.fromJson(h as Map<String, dynamic>),
      ],
    );
  }
}

/// Stan lokalu w danej chwili.
enum OpenState {
  open,

  /// Otwarte, ale zamyka się w ciągu [soonMinutes].
  closingSoon,

  /// Zamknięte, ale otwiera się w ciągu [soonMinutes].
  openingSoon,
  closed;

  bool get isOpen => this == open || this == closingSoon;
}

/// Ile minut przed otwarciem albo zamknięciem lokal jest „wkrótce”.
const soonMinutes = 60;

/// Czy lokal jest otwarty w chwili [now] i napis dla gościa: „Otwarte do 22:00”, „Wkrótce zamknięcie – 22:00”,
/// „Wkrótce otwarcie – 12:00” albo „Zamknięte · otwiera jutro o 12:00”. Null: lokal nie podał godzin.
({OpenState state, String label})? openingStatus(List<OpeningHours> hours, DateTime now) {
  if (hours.isEmpty) return null;
  OpeningHours? hoursFor(DateTime day) {
    for (final h in hours) {
      if (h.weekday == day.weekday) return h;
    }
    return null;
  }

  DateTime at(DateTime day, String hm) {
    final p = hm.split(':');
    return DateTime(day.year, day.month, day.day, int.parse(p[0]), int.parse(p[1]));
  }

  String closesText(String hm) => hm == '24:00' ? 'północ' : hm;
  final today = DateTime(now.year, now.month, now.day);
  // Okno otwarcia dnia: zamknięcie nie później niż otwarcie (12:00–02:00) to zamknięcie następnego dnia, więc lokal
  // otwarty po północy jest otwarty także w nocnej końcówce poprzedniego dnia (24.11.2026).
  for (final day in [DateTime(today.year, today.month, today.day - 1), today]) {
    final h = hoursFor(day);
    if (h == null) continue;
    final opens = at(day, h.opens);
    var closes = at(day, h.closes);
    if (!closes.isAfter(opens)) closes = DateTime(day.year, day.month, day.day + 1, closes.hour, closes.minute);
    if (!now.isBefore(opens) && now.isBefore(closes)) {
      if (closes.difference(now).inMinutes < soonMinutes) {
        return (state: OpenState.closingSoon, label: 'Wkrótce zamknięcie – ${closesText(h.closes)}');
      }
      return (state: OpenState.open, label: 'Otwarte do ${h.closes == '24:00' ? 'północy' : h.closes}');
    }
  }
  const days = ['w poniedziałek', 'we wtorek', 'w środę', 'w czwartek', 'w piątek', 'w sobotę', 'w niedzielę'];
  for (var d = 0; d <= 7; d++) {
    final day = DateTime(now.year, now.month, now.day + d);
    final next = hoursFor(day);
    if (next == null) continue;
    final opens = at(day, next.opens);
    if (!opens.isAfter(now)) continue;
    if (opens.difference(now).inMinutes < soonMinutes) {
      return (state: OpenState.openingSoon, label: 'Wkrótce otwarcie – ${next.opens}');
    }
    final when = switch (d) {
      0 => '',
      1 => 'jutro ',
      _ => '${days[day.weekday - 1]} ',
    };
    return (state: OpenState.closed, label: 'Zamknięte · otwiera ${when}o ${next.opens}');
  }
  return (state: OpenState.closed, label: 'Zamknięte');
}

class OpeningHours {
  const OpeningHours({
    required this.weekday,
    required this.opens,
    required this.closes,
  });

  /// ISO: 1 = poniedziałek, 7 = niedziela.
  final int weekday;
  final String opens;
  final String closes;

  factory OpeningHours.fromJson(Map<String, dynamic> json) {
    String hm(Object? v) => (v as String).substring(0, 5);
    return OpeningHours(
      weekday: _toInt(json['weekday']),
      opens: hm(json['opens']),
      closes: hm(json['closes']),
    );
  }
}

/// Wariant (np. rozmiar) albo płatny dodatek dania.
class MenuOption {
  const MenuOption(this.name, this.priceGrosze);

  final String name;
  final int priceGrosze;

  static List<MenuOption> listFrom(Object? value) => [
    for (final e in (value as List? ?? const []).cast<Map<String, dynamic>>())
      MenuOption(e['name'] as String, _toInt(e['price_grosze'])),
  ];
}

/// Zniżka procentowa na dział menu w czasie wydarzenia lokalu (0092): goście zamawiający w aplikacji płacą mniej.
class SectionDiscount {
  const SectionDiscount({required this.percent, required this.starts, required this.ends});

  final int percent;
  final DateTime starts;
  final DateTime ends;

  bool activeAt(DateTime t) => !t.isBefore(starts) && t.isBefore(ends);

  /// Największa zniżka z [discounts] trwająca w chwili [at] (domyślnie teraz). 0: bez zniżki.
  static int bestAt(List<SectionDiscount> discounts, [DateTime? at]) {
    final t = at ?? DateTime.now();
    var best = 0;
    for (final d in discounts) {
      if (d.activeAt(t) && d.percent > best) best = d.percent;
    }
    return best;
  }

  /// Cena po zniżce, zaokrąglona do grosza jak w bazie (połówka w górę).
  static int apply(int priceGrosze, int percent) => percent <= 0 ? priceGrosze : (priceGrosze * (100 - percent) + 50) ~/ 100;

  /// Zniżki z odpowiedzi bazy: `event_section_discounts(percent, event:calendar_events(starts_at, ends_at))`.
  static List<SectionDiscount> listFrom(Object? value) => [
    for (final e in (value as List? ?? const []).cast<Map<String, dynamic>>())
      if (e['event'] is Map<String, dynamic>)
        if (DateTime.tryParse((e['event'] as Map<String, dynamic>)['starts_at'] as String? ?? '')?.toLocal()
            case final starts?)
          if (DateTime.tryParse((e['event'] as Map<String, dynamic>)['ends_at'] as String? ?? '')?.toLocal()
              case final ends?)
            SectionDiscount(percent: _toInt(e['percent']), starts: starts, ends: ends),
  ];
}

class MenuItem {
  const MenuItem({
    required this.id,
    required this.name,
    required this.priceGrosze,
    required this.allergens,
    required this.position,
    this.description,
    this.variants = const [],
    this.addons = const [],
    this.available = true,
    this.photoUrl,
    this.discounts = const [],
  });

  /// Zniżki na dział tego dania w czasie wydarzeń (0092).
  final List<SectionDiscount> discounts;

  /// Procent zniżki w chwili [at] (domyślnie teraz): największy z trwających wydarzeń. 0: bez zniżki.
  int discountAt([DateTime? at]) => SectionDiscount.bestAt(discounts, at);

  /// Cena po zniżce na dział (zaokrąglona do grosza jak w bazie): dotyczy ceny dania razem z wariantem i dodatkami.
  int priceAfterDiscount(int priceGrosze, [DateTime? at]) => SectionDiscount.apply(priceGrosze, discountAt(at));

  final String id;
  final String name;
  final String? description;

  /// Cena dania. Przy wariantach najniższa z ich cen.
  final int priceGrosze;
  final List<String> allergens;
  final int position;

  /// Warianty, np. rozmiary, każdy z własną ceną.
  final List<MenuOption> variants;
  final List<MenuOption> addons;

  /// Lokal oznaczył danie jako chwilowo niedostępne.
  final bool available;

  /// Warianty mają różne ceny, więc cena zaczyna się „od”. Jeden wariant (np. Tonic 200 ml) ma jedną cenę.
  bool get priceVaries => variants.map((v) => v.priceGrosze).toSet().length > 1;

  /// Zdjęcie dania dodane w panelu restauracji.
  final String? photoUrl;

  factory MenuItem.fromJson(Map<String, dynamic> json, {List<SectionDiscount> discounts = const []}) {
    return MenuItem(
      discounts: discounts,
      id: json['id'] as String,
      name: json['name'] as String,
      description: json['description'] as String?,
      priceGrosze: _toInt(json['price_grosze']),
      allergens: (json['allergens'] as List? ?? const []).cast<String>(),
      position: _toInt(json['position']),
      variants: MenuOption.listFrom(json['variants']),
      addons: MenuOption.listFrom(json['addons']),
      available: json['available'] != false,
      photoUrl: json['photo_url'] as String?,
    );
  }
}

class MenuSection {
  const MenuSection({
    required this.id,
    required this.name,
    required this.position,
    required this.items,
    this.eventId,
    this.eventStarts,
    this.eventEnds,
    this.season,
  });

  final String id;
  final String name;
  final int position;
  final List<MenuItem> items;

  /// Dział tylko na wydarzenie specjalne lokalu (0080): widać go tylko w czasie wydarzenia.
  final String? eventId;
  final DateTime? eventStarts;
  final DateTime? eventEnds;

  /// Dział sezonowy (0088): widać go tylko w jego okresie (od dnia do dnia, może co roku).
  final MenuSeason? season;

  bool visibleAt(DateTime t) =>
      (eventId == null || (eventStarts != null && eventEnds != null && !t.isBefore(eventStarts!) && t.isBefore(eventEnds!))) &&
      (season?.contains(t) ?? true);

  factory MenuSection.fromJson(Map<String, dynamic> json) {
    final discounts = SectionDiscount.listFrom(json['discounts']);
    final items =
        (json['menu_items'] as List? ?? const [])
            .map((e) => MenuItem.fromJson(e as Map<String, dynamic>, discounts: discounts))
            .toList()
          ..sort((a, b) => a.position.compareTo(b.position));
    final event = json['event'] as Map<String, dynamic>?;
    return MenuSection(
      id: json['id'] as String,
      name: json['name'] as String,
      position: _toInt(json['position']),
      items: items,
      eventId: json['event_id'] as String?,
      eventStarts: event == null ? null : DateTime.tryParse(event['starts_at'] as String? ?? '')?.toLocal(),
      eventEnds: event == null ? null : DateTime.tryParse(event['ends_at'] as String? ?? '')?.toLocal(),
      season: MenuSeason.fromJson(json),
    );
  }
}

class Rating {
  const Rating({
    required this.verified,
    required this.unverified,
    this.food,
    this.service,
    this.ambience,
  });

  final int verified;
  final int unverified;
  final double? food;
  final double? service;
  final double? ambience;

  static const empty = Rating(verified: 0, unverified: 0);

  factory Rating.fromJson(Map<String, dynamic> json) {
    return Rating(
      verified: _toInt(json['verified_reviews']),
      unverified: _toInt(json['unverified_reviews']),
      food: _toDouble(json['food_avg']),
      service: _toDouble(json['service_avg']),
      ambience: _toDouble(json['ambience_avg']),
    );
  }
}

/// Wydarzenie specjalne lokalu z Kalendarza w panelu (0080): promocja, zimowe menu, wieczór tematyczny.
/// Na stronie lokalu nad godzinami otwarcia.
class RestaurantEvent {
  const RestaurantEvent({
    required this.id,
    required this.title,
    required this.startsAt,
    required this.endsAt,
    this.description,
    this.allDay = false,
    this.color = 'green',
    this.restaurantId,
  });

  final String id;

  /// Lokal (w liście wydarzeń do Odkrywaj; na stronie lokalu niepotrzebny).
  final String? restaurantId;
  final String title;
  final String? description;
  final DateTime startsAt;
  final DateTime endsAt;
  final bool allDay;

  /// Kolor z panelu: green, blue, violet, amber, rose, teal, gray.
  final String color;

  bool activeAt(DateTime t) => !t.isBefore(startsAt) && t.isBefore(endsAt);

  factory RestaurantEvent.fromJson(Map<String, dynamic> json) => RestaurantEvent(
    id: json['id'] as String,
    title: json['title'] as String? ?? '',
    description: (json['description'] as String?)?.trim().isEmpty ?? true ? null : (json['description'] as String).trim(),
    startsAt: DateTime.parse(json['starts_at'] as String).toLocal(),
    endsAt: DateTime.parse(json['ends_at'] as String).toLocal(),
    allDay: json['all_day'] == true,
    color: json['color'] as String? ?? 'green',
    restaurantId: json['restaurant_id'] as String?,
  );
}

/// Krótko, kiedy jest wydarzenie, na znaczek: „Trwa teraz”, „Dziś 18:00”, „Jutro 18:00”, „Pt 18:00”, „28 lis”
/// (całodniowe bez godziny).
String eventBadgeWhen(RestaurantEvent e, DateTime now) {
  if (e.activeAt(now)) return 'Trwa teraz';
  const days = ['Pon', 'Wt', 'Śr', 'Czw', 'Pt', 'Sob', 'Niedz'];
  const months = ['sty', 'lut', 'mar', 'kwi', 'maj', 'cze', 'lip', 'sie', 'wrz', 'paź', 'lis', 'gru'];
  DateTime day(DateTime t) => DateTime(t.year, t.month, t.day);
  final diff = day(e.startsAt).difference(day(now)).inDays;
  final time = e.allDay
      ? ''
      : ' ${e.startsAt.hour.toString().padLeft(2, '0')}:${e.startsAt.minute.toString().padLeft(2, '0')}';
  if (diff == 0) return 'Dziś$time';
  if (diff == 1) return 'Jutro$time';
  if (diff > 1 && diff < 7) return '${days[e.startsAt.weekday - 1]}$time';
  return '${e.startsAt.day} ${months[e.startsAt.month - 1]}$time';
}

/// Wydarzenie do pokazania przy każdym lokalu w Odkrywaj: trwające, a bez niego najbliższe (lista od najwcześniejszego).
Map<String, RestaurantEvent> featuredEvents(List<RestaurantEvent> events, DateTime now) {
  final byRestaurant = <String, RestaurantEvent>{};
  for (final e in events) {
    final id = e.restaurantId;
    if (id == null || !e.endsAt.isAfter(now)) continue;
    final current = byRestaurant[id];
    if (current == null || (!current.activeAt(now) && e.activeAt(now))) byRestaurant[id] = e;
  }
  return byRestaurant;
}

/// Co wydarzenie daje gościom (26.11.2026, żeby wydarzenia były widoczne): zniżki na działy menu w czasie
/// wydarzenia (zniżka należy do wydarzenia o tych samych godzinach) i działy menu tylko na to wydarzenie.
/// Klucz: numer wydarzenia; najpierw największe zniżki.
Map<String, List<String>> eventPerksFrom(List<dynamic> sections, List<RestaurantEvent> events) {
  final discounts = <String, List<(int, String)>>{};
  final menus = <String, List<String>>{};
  for (final raw in sections.cast<Map<String, dynamic>>()) {
    final name = (raw['name'] as String? ?? '').trim();
    if (name.isEmpty) continue;
    if (raw['event_id'] case final String eventId) menus.putIfAbsent(eventId, () => []).add(name);
    for (final d in SectionDiscount.listFrom(raw['discounts'])) {
      for (final e in events) {
        if (e.startsAt == d.starts && e.endsAt == d.ends && d.percent > 0) {
          discounts.putIfAbsent(e.id, () => []).add((d.percent, name));
        }
      }
    }
  }
  return {
    for (final e in events)
      if (discounts.containsKey(e.id) || menus.containsKey(e.id))
        e.id: [
          for (final (percent, name) in (discounts[e.id] ?? const <(int, String)>[])..sort((a, b) => b.$1.compareTo(a.$1)))
            '−$percent% · $name',
          for (final name in menus[e.id] ?? const <String>[]) 'Specjalne menu · $name',
        ],
  };
}

/// „Dziś 18:00–23:00”, „Pt, 14 lis · 18:00–23:00”, „14–16 lis” (całodniowe i wielodniowe).
String restaurantEventWhen(RestaurantEvent e, DateTime now) {
  const months = ['sty', 'lut', 'mar', 'kwi', 'maj', 'cze', 'lip', 'sie', 'wrz', 'paź', 'lis', 'gru'];
  const days = ['Pon', 'Wt', 'Śr', 'Czw', 'Pt', 'Sob', 'Niedz'];
  String two(int n) => n.toString().padLeft(2, '0');
  String hm(DateTime t) => '${two(t.hour)}:${two(t.minute)}';
  DateTime day(DateTime t) => DateTime(t.year, t.month, t.day);
  final today = day(now);
  String dayLabel(DateTime t) {
    final d = day(t);
    if (d == today) return 'Dziś';
    if (d == today.add(const Duration(days: 1))) return 'Jutro';
    return '${days[d.weekday - 1]}, ${d.day} ${months[d.month - 1]}';
  }

  final lastDay = e.allDay ? day(e.endsAt.subtract(const Duration(minutes: 1))) : day(e.endsAt.subtract(const Duration(microseconds: 1)));
  if (day(e.startsAt) == lastDay) {
    return e.allDay ? dayLabel(e.startsAt) : '${dayLabel(e.startsAt)} · ${hm(e.startsAt)}–${hm(e.endsAt)}';
  }
  final from = '${e.startsAt.day} ${months[e.startsAt.month - 1]}';
  final to = '${lastDay.day} ${months[lastDay.month - 1]}';
  if (e.activeAt(now)) return 'Do $to';
  return e.startsAt.month == lastDay.month ? '${e.startsAt.day}–$to' : '$from – $to';
}

class RestaurantDetail {
  const RestaurantDetail({
    required this.id,
    required this.name,
    required this.cuisine,
    required this.priceLevel,
    required this.address,
    required this.city,
    required this.phone,
    required this.isPro,
    this.removedExtensions = const {},
    required this.isExample,
    this.logoUrl,
    this.maxPartySize = 12,
    this.depositMinParty,
    this.depositPerPersonGrosze,
    required this.hours,
    required this.menu,
    this.events = const [],
    this.eventPerks = const {},
    required this.rating,
    this.description,
    this.deliveryEnabled = false,
    this.pickupEnabled = false,
    this.takeawayCash = true,
    this.takeawayCard = true,
    this.deliveryFeeGrosze = 0,
    this.deliveryFeeTiers = const [],
    this.deliveryMinGrosze = 0,
    this.deliveryArea,
    this.coverUrl,
    this.leadPickupMin = 20,
    this.leadDeliveryMin = 40,
    this.maxItems,
    this.maxPerItem,
  });

  /// Limity lokalu dla zamówień w aplikacji (0070): sztuk w zamówieniu i sztuk jednego dania. Null: bez limitu.
  final int? maxItems;
  final int? maxPerItem;

  /// Pierwszy przekroczony limit w koszyku albo null.
  String? cartLimitProblem(List<CartLine> cart) {
    final total = cart.fold(0, (s, l) => s + l.quantity);
    if (maxItems != null && total > maxItems!) {
      return 'Lokal przyjmuje najwyżej $maxItems szt. w jednym zamówieniu (w koszyku: $total).';
    }
    if (maxPerItem != null) {
      final perDish = <String, int>{};
      for (final l in cart) {
        perDish[l.menuItemId] = (perDish[l.menuItemId] ?? 0) + l.quantity;
      }
      for (final l in cart) {
        if (perDish[l.menuItemId]! > maxPerItem!) {
          return 'Lokal przyjmuje najwyżej $maxPerItem szt. jednego dania („${l.name}”).';
        }
      }
    }
    return null;
  }

  /// Czy do koszyka można dołożyć jeszcze sztukę tego dania.
  bool canAddMore(List<CartLine> cart, String menuItemId) {
    final total = cart.fold(0, (s, l) => s + l.quantity);
    final dish = cart.where((l) => l.menuItemId == menuItemId).fold(0, (s, l) => s + l.quantity);
    return (maxItems == null || total < maxItems!) && (maxPerItem == null || dish < maxPerItem!);
  }

  /// Zdjęcie lokalu z panelu („Dane lokalu”). Bez niego: pierwsze zdjęcie dania z menu ([coverPhoto]).
  final String? coverUrl;

  /// Zdjęcie na górę strony lokalu: zdjęcie lokalu albo pierwsze zdjęcie dania. Null: ikona kuchni.
  String? get coverPhoto {
    if (coverUrl != null) return coverUrl;
    for (final s in menu) {
      for (final i in s.items) {
        if (i.photoUrl != null && i.available) return i.photoUrl;
      }
    }
    return null;
  }

  /// Zamówienie na godzinę: najwcześniej za tyle minut (kuchnia potrzebuje czasu), osobno odbiór i dostawa.
  final int leadPickupMin;
  final int leadDeliveryMin;

  /// Zamówienia w aplikacji: dostawa i odbiór osobisty (tylko plan Pro).
  final bool deliveryEnabled;
  final bool pickupEnabled;

  /// Gotówka u dostawcy albo przy odbiorze. Karta online jest zawsze.
  final bool takeawayCash;

  /// Karta przy odbiorze: dostawcy przy drzwiach albo w lokalu (0074).
  final bool takeawayCard;
  final int deliveryFeeGrosze;

  /// Strefy opłaty według odległości od lokalu (0108). Puste: jedna opłata [deliveryFeeGrosze]. Ze strefami
  /// opłatę pod adres liczy baza (`delivery_quote`), a dalej niż ostatnia strefa lokal nie dowozi.
  final List<DeliveryFeeTier> deliveryFeeTiers;
  final int deliveryMinGrosze;
  final String? deliveryArea;

  /// Opłata za dostawę zależy od adresu.
  bool get feeByDistance => deliveryFeeTiers.isNotEmpty;

  bool get canOrder => isPro && (deliveryEnabled || pickupEnabled);

  /// Rezerwacja w aplikacji: plan Pro i rozszerzenie Rezerwacje zainstalowane w panelu (0110; bez niego baza
  /// odrzuca rezerwację z aplikacji, a strona lokalu pokazuje „Zadzwoń”).
  bool get bookingEnabled => isPro && !removedExtensions.contains('reservations');

  /// Rozszerzenia panelu odinstalowane przez lokal (0110).
  final Set<String> removedExtensions;

  final String id;
  final String name;
  final String cuisine;
  final int priceLevel;
  final String? description;
  final String address;
  final String city;
  final String phone;
  final bool isPro;
  final bool isExample;
  final String? logoUrl;

  /// Największa grupa, którą można zarezerwować w aplikacji.
  final int maxPartySize;
  final List<OpeningHours> hours;
  final List<MenuSection> menu;

  /// Wydarzenia specjalne lokalu, które trwają albo dopiero będą (najbliższe pierwsze).
  final List<RestaurantEvent> events;

  /// Zniżki i specjalne menu każdego wydarzenia (`eventPerksFrom`), np. „−20% · Pizze”.
  final Map<String, List<String>> eventPerks;
  final Rating rating;

  /// Zadatek przy rezerwacji: od ilu osób i ile za osobę. Null: lokal nie bierze zadatku.
  final int? depositMinParty;
  final int? depositPerPersonGrosze;

  /// Zadatek za rezerwację dla [party] osób. Null: bez zadatku.
  int? depositFor(int party) {
    final min = depositMinParty;
    final per = depositPerPersonGrosze;
    if (min == null || per == null || party < min) return null;
    return per * party;
  }

  factory RestaurantDetail.fromJson(Map<String, dynamic> json, Rating rating) {
    final hours =
        (json['opening_hours'] as List? ?? const [])
            .map((e) => OpeningHours.fromJson(e as Map<String, dynamic>))
            .toList()
          ..sort((a, b) => a.weekday.compareTo(b.weekday));
    // Działy na wydarzenie specjalne tylko w czasie wydarzenia.
    final now = DateTime.now();
    final menu =
        (json['menu_sections'] as List? ?? const [])
            .map((e) => MenuSection.fromJson(e as Map<String, dynamic>))
            .where((s) => s.visibleAt(now))
            .toList()
          ..sort((a, b) => a.position.compareTo(b.position));
    final events =
        (json['calendar_events'] as List? ?? const [])
            .map((e) => RestaurantEvent.fromJson(e as Map<String, dynamic>))
            .toList()
          ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
    return RestaurantDetail(
      id: json['id'] as String,
      name: json['name'] as String,
      cuisine: json['cuisine'] as String,
      priceLevel: _toInt(json['price_level']),
      description: json['description'] as String?,
      address: json['address'] as String,
      city: json['city'] as String,
      phone: json['phone'] as String,
      isPro: json['plan'] == 'pro',
      removedExtensions: {for (final e in json['removed_extensions'] as List? ?? const []) '$e'},
      isExample: json['is_example'] == true,
      logoUrl: json['logo_url'] as String?,
      maxPartySize: _toInt(json['max_party_size']) == 0 ? 12 : _toInt(json['max_party_size']),
      depositMinParty: json['deposit_min_party'] == null ? null : _toInt(json['deposit_min_party']),
      depositPerPersonGrosze: json['deposit_per_person_grosze'] == null ? null : _toInt(json['deposit_per_person_grosze']),
      hours: hours,
      menu: menu,
      events: events,
      eventPerks: eventPerksFrom(json['menu_sections'] as List? ?? const [], events),
      rating: rating,
      deliveryEnabled: json['delivery_enabled'] == true,
      pickupEnabled: json['pickup_enabled'] == true,
      takeawayCash: json['takeaway_cash'] != false,
      takeawayCard: json['takeaway_card'] != false,
      deliveryFeeGrosze: _toInt(json['delivery_fee_grosze']),
      deliveryFeeTiers: DeliveryFeeTier.listFrom(json['delivery_fee_tiers']),
      deliveryMinGrosze: _toInt(json['delivery_min_grosze']),
      deliveryArea: json['delivery_area'] as String?,
      coverUrl: json['cover_url'] as String?,
      leadPickupMin: json['kitchen_lead_pickup_min'] == null ? 20 : _toInt(json['kitchen_lead_pickup_min']),
      leadDeliveryMin: json['kitchen_lead_delivery_min'] == null ? 40 : _toInt(json['kitchen_lead_delivery_min']),
      maxItems: json['takeaway_max_items'] == null ? null : _toInt(json['takeaway_max_items']),
      maxPerItem: json['takeaway_max_per_item'] == null ? null : _toInt(json['takeaway_max_per_item']),
    );
  }

  /// Godziny, na które można zamówić [kind] w dniu [day]: co 15 minut w godzinach otwarcia, nie wcześniej
  /// niż za czas przygotowania (co najmniej 15 minut) od [now]. Bez godzin otwarcia: 8:00–22:00.
  List<DateTime> orderSlots(OrderKind kind, DateTime day, DateTime now) {
    final DateTime opens;
    final DateTime closes;
    if (hours.isEmpty) {
      opens = DateTime(day.year, day.month, day.day, 8);
      closes = DateTime(day.year, day.month, day.day, 22);
    } else {
      final h = hoursFor(day);
      if (h == null) return const [];
      DateTime at(String hm) {
        final p = hm.split(':');
        return DateTime(day.year, day.month, day.day, int.parse(p[0]), int.parse(p[1]));
      }

      opens = at(h.opens);
      var end = at(h.closes);
      // Zamknięcie po północy: ostatnie godziny zamówienia są już następnego dnia.
      if (!end.isAfter(opens)) end = DateTime(day.year, day.month, day.day + 1, end.hour, end.minute);
      closes = end;
    }
    final lead = kind == OrderKind.delivery ? leadDeliveryMin : leadPickupMin;
    // 5 minut zapasu na wypełnienie koszyka i płatność.
    final earliest = now.add(Duration(minutes: (lead < 15 ? 15 : lead) + 5));
    var t = opens;
    final slots = <DateTime>[];
    while (t.isBefore(closes)) {
      if (!t.isBefore(earliest)) slots.add(t);
      t = t.add(const Duration(minutes: 15));
    }
    return slots;
  }

  /// Czy lokal jest teraz otwarty, z napisem dla gościa: „Otwarte do 22:00”, „Zamknięte · otwiera jutro o 12:00”.
  /// Null: lokal nie podał godzin.
  ({bool open, String label})? openStatusAt(DateTime now) {
    final status = openingStatus(hours, now);
    return status == null ? null : (open: status.state.isOpen, label: status.label);
  }

  OpeningHours? hoursFor(DateTime day) {
    for (final h in hours) {
      if (h.weekday == day.weekday) return h;
    }
    return null;
  }
}

// ---------------------------------------------------------------
// Opinie
// ---------------------------------------------------------------

class Review {
  const Review({
    required this.id,
    required this.food,
    required this.service,
    required this.ambience,
    required this.verification,
    required this.author,
    required this.isMine,
    required this.createdAt,
    this.body,
  });

  final String id;
  final int food;
  final int service;
  final int ambience;
  final String? body;

  /// reservation | receipt | none
  final String verification;
  final String author;
  final bool isMine;
  final DateTime createdAt;

  bool get isVerified => verification != 'none';

  String get verificationLabel => switch (verification) {
    'reservation' => 'Zweryfikowana wizyta',
    'order' => 'Zweryfikowane zamówienie',
    'receipt' => 'Zweryfikowana paragonem',
    _ => 'Niezweryfikowana',
  };

  factory Review.fromJson(Map<String, dynamic> json) {
    return Review(
      id: json['id'] as String,
      food: _toInt(json['food']),
      service: _toInt(json['service']),
      ambience: _toInt(json['ambience']),
      body: json['body'] as String?,
      verification: json['verification'] as String,
      author: json['author'] as String,
      isMine: json['is_mine'] == true,
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }
}

// ---------------------------------------------------------------
// Rezerwacje
// ---------------------------------------------------------------

enum Occasion {
  birthday('Urodziny'),
  anniversary('Rocznica'),
  date('Randka'),
  business('Spotkanie biznesowe'),
  proposal('Oświadczyny'),
  other('Inna okazja');

  const Occasion(this.label);
  final String label;

  static Occasion? fromDb(Object? value) {
    for (final o in Occasion.values) {
      if (o.name == value) return o;
    }
    return null;
  }
}

enum ReservationStatus {
  confirmed('Potwierdzona'),
  seated('Przy stoliku'),
  completed('Zakończona'),
  cancelled('Odwołana'),
  noShow('Nieobecność');

  const ReservationStatus(this.label);
  final String label;

  static ReservationStatus fromDb(Object? value) => switch (value) {
    'seated' => seated,
    'completed' => completed,
    'cancelled' => cancelled,
    'no_show' => noShow,
    _ => confirmed,
  };
}

/// Moje miejsce na liście oczekujących w lokalu. [offeredTime]: lokal zaproponował godzinę.
class GuestWaitlist {
  const GuestWaitlist({
    required this.id,
    required this.restaurantId,
    required this.restaurantName,
    required this.day,
    required this.partySize,
    required this.from,
    required this.to,
    this.offeredTime,
    this.offeredNote,
  });

  final String id;
  final String restaurantId;
  final String restaurantName;
  final DateTime day;
  final int partySize;

  /// Godziny jako „18:00”.
  final String from;
  final String to;
  final String? offeredTime;
  final String? offeredNote;

  bool get offered => offeredTime != null;

  static String _hm(Object? v) => v == null ? '' : (v as String).substring(0, 5);

  factory GuestWaitlist.fromJson(Map<String, dynamic> json) => GuestWaitlist(
    id: json['id'] as String,
    restaurantId: json['restaurant_id'] as String,
    restaurantName: json['restaurant_name'] as String? ?? 'Lokal',
    day: DateTime.parse(json['day'] as String),
    partySize: _toInt(json['party_size']),
    from: _hm(json['time_from']),
    to: _hm(json['time_to']),
    offeredTime: json['status'] == 'offered' && json['offered_time'] != null ? _hm(json['offered_time']) : null,
    offeredNote: json['offered_note'] as String?,
  );
}

/// Godziny co pół godziny od [opens] do [closes] (np. „12:00”…„22:00”), do wyboru przedziału.
List<String> halfHours(String opens, String closes) {
  int minutes(String t) {
    final p = t.split(':');
    return int.parse(p[0]) * 60 + int.parse(p[1]);
  }

  final start = minutes(opens);
  // Zamknięcie o północy albo po niej: lista oczekujących sięga do północy (przedział godzin jest w jednym dniu).
  final end = minutes(closes) <= start ? 24 * 60 : minutes(closes);
  return [
    for (var m = ((start + 29) ~/ 30) * 30; m <= end; m += 30)
      '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}',
  ];
}

/// Kod rabatowy sprawdzony przed rezerwacją (rabat odejmie się od rachunku stolika) albo w koszyku (rabat od dań,
/// bez opłaty za dostawę).
class GuestDiscount {
  const GuestDiscount({required this.code, required this.percent, required this.value, this.minTotal});

  final String code;
  final bool percent;

  /// Procent albo kwota w groszach.
  final int value;

  /// Rabat działa od tej kwoty rachunku (w groszach). Null: od każdej kwoty.
  final int? minTotal;

  static String _money(int grosze) {
    final zl = grosze ~/ 100;
    final gr = grosze % 100;
    return gr == 0 ? '$zl zł' : '$zl,${gr.toString().padLeft(2, '0')} zł';
  }

  /// Na przykład „−10% od rachunku”, „−20 zł od rachunku” albo „−10% od rachunku od 100 zł”.
  String get label {
    final base = '${percent ? '−$value%' : '−${_money(value)}'} od rachunku';
    return minTotal == null ? base : '$base od ${_money(minTotal!)}';
  }

  /// Ile brakuje daniom za [total] groszy do minimalnej kwoty kodu. Zero: kod działa.
  int missingFor(int total) => minTotal == null || total >= minTotal! ? 0 : minTotal! - total;

  /// Rabat od dań za [total] groszy, liczony tak jak w bazie (`private.bill_discount`).
  int amountFor(int total) {
    if (total <= 0 || missingFor(total) > 0) return 0;
    final amount = percent ? (total * value + 50) ~/ 100 : value;
    return amount > total ? total : amount;
  }

  /// Wynik w koszyku: „−10% od ceny dań” albo ile brakuje do minimalnej kwoty.
  String cartLabel(int total) {
    final missing = missingFor(total);
    return missing > 0
        ? 'Kod działa od ${_money(minTotal!)} za dania. Brakuje ${_money(missing)}.'
        : '${percent ? '−$value%' : '−${_money(value)}'} od ceny dań';
  }

  factory GuestDiscount.fromJson(Map<String, dynamic> json) => GuestDiscount(
    code: json['code'] as String,
    percent: json['kind'] == 'percent',
    value: _toInt(json['value']),
    minTotal: json['min_total'] == null ? null : _toInt(json['min_total']),
  );
}

/// Stan osobistego kodu gościa.
enum GuestCodeStatus { available, active, used, expired }

/// Osobisty kod rabatowy od lokalu (za wizytę albo opinię). Ciąg znaków [code] jest tylko po aktywacji
/// i działa do [activeUntil] (15 minut).
class GuestCode {
  const GuestCode({
    required this.id,
    required this.restaurantId,
    required this.restaurantName,
    required this.source,
    required this.percent,
    required this.value,
    required this.expiresAt,
    this.restaurantLogo,
    this.minTotal,
    this.usedAt,
    this.activeUntil,
    this.code,
  });

  final String id;
  final String restaurantId;
  final String restaurantName;
  final String? restaurantLogo;

  /// `reservation` albo `review`.
  final String source;
  final bool percent;

  /// Procent albo kwota w groszach.
  final int value;
  final int? minTotal;
  final DateTime expiresAt;
  final DateTime? usedAt;
  final DateTime? activeUntil;
  final String? code;

  GuestCodeStatus statusAt(DateTime now) {
    if (usedAt != null) return GuestCodeStatus.used;
    if (activeUntil != null && activeUntil!.isAfter(now) && code != null) return GuestCodeStatus.active;
    if (!expiresAt.isAfter(now)) return GuestCodeStatus.expired;
    return GuestCodeStatus.available;
  }

  static String _money(int grosze) =>
      grosze % 100 == 0 ? '${grosze ~/ 100} zł' : '${(grosze / 100).toStringAsFixed(2).replaceAll('.', ',')} zł';

  /// „−10%” albo „−20 zł”.
  String get valueText => percent ? '−$value%' : '−${_money(value)}';

  String get sourceLabel => source == 'review' ? 'Za opinię' : 'Za wizytę';

  /// „od 100 zł”. Null: bez progu.
  String? get conditions => minTotal == null ? null : 'od ${_money(minTotal!)}';

  factory GuestCode.fromJson(Map<String, dynamic> json) => GuestCode(
    id: json['id'] as String,
    restaurantId: json['restaurant_id'] as String,
    restaurantName: json['restaurant_name'] as String? ?? '',
    restaurantLogo: json['restaurant_logo'] as String?,
    source: json['source'] as String? ?? 'reservation',
    percent: json['kind'] == 'percent',
    value: _toInt(json['value']),
    minTotal: json['min_total'] == null ? null : _toInt(json['min_total']),
    expiresAt: DateTime.parse(json['expires_at'] as String).toLocal(),
    usedAt: json['used_at'] == null ? null : DateTime.parse(json['used_at'] as String).toLocal(),
    activeUntil: json['active_until'] == null ? null : DateTime.parse(json['active_until'] as String).toLocal(),
    code: json['code'] as String?,
  );
}

class Reservation {
  const Reservation({
    required this.id,
    required this.restaurantId,
    required this.restaurantName,
    required this.restaurantAddress,
    required this.restaurantPhone,
    this.restaurantLogoUrl,
    required this.partySize,
    required this.startsAt,
    required this.endsAt,
    required this.status,
    this.occasion,
    this.message,
    this.byPhone = false,
  });

  final String id;
  final String restaurantId;
  final String restaurantName;
  final String restaurantAddress;
  final String restaurantPhone;
  final String? restaurantLogoUrl;
  final int partySize;
  final DateTime startsAt;
  final DateTime endsAt;
  final ReservationStatus status;
  final Occasion? occasion;
  final String? message;

  /// Rezerwacja telefoniczna wpisana przez lokal z numerem tego konta (0082). Odwołuje się ją telefonem.
  final bool byPhone;

  bool get isUpcoming =>
      status == ReservationStatus.confirmed && startsAt.isAfter(DateTime.now());

  bool get canCancel => isUpcoming && !byPhone;

  /// Do kiedy opinia o tej wizycie jest zweryfikowana.
  DateTime get reviewDeadline => endsAt.add(reviewWindow);

  /// Zweryfikowana opinia: po wizycie i najwyżej 48 godzin od jej końca.
  bool get canReview =>
      (status == ReservationStatus.confirmed ||
          status == ReservationStatus.seated ||
          status == ReservationStatus.completed) &&
      endsAt.isBefore(DateTime.now()) &&
      reviewDeadline.isAfter(DateTime.now());

  factory Reservation.fromJson(Map<String, dynamic> json) {
    final restaurant = json['restaurants'] as Map<String, dynamic>? ?? const {};
    return Reservation(
      id: json['id'] as String,
      restaurantId: json['restaurant_id'] as String,
      restaurantName: restaurant['name'] as String? ?? 'Restauracja',
      restaurantAddress: restaurant['address'] as String? ?? '',
      restaurantPhone: restaurant['phone'] as String? ?? '',
      restaurantLogoUrl: restaurant['logo_url'] as String?,
      partySize: _toInt(json['party_size']),
      startsAt: DateTime.parse(json['starts_at'] as String),
      endsAt: DateTime.parse(json['ends_at'] as String),
      status: ReservationStatus.fromDb(json['status']),
      occasion: Occasion.fromDb(json['occasion']),
      message: json['message'] as String?,
      byPhone: json['by_phone'] == true,
    );
  }
}

/// Ile czasu po wizycie, dostawie albo odbiorze opinia jest zweryfikowana. Musi zgadzać się
/// z private.review_window w bazie (0082).
const reviewWindow = Duration(hours: 48);

// ---------------------------------------------------------------
// Profil i błędy
// ---------------------------------------------------------------

class Profile {
  const Profile({
    required this.id,
    this.firstName,
    this.fullName,
    this.phone,
    this.email,
    this.address1,
    this.address2,
    this.defaultSlot = 1,
  });

  final String id;

  /// Widoczne przy opiniach.
  final String? firstName;

  /// Imię i nazwisko widoczne tylko dla restauracji, w której gość rezerwuje.
  final String? fullName;
  final String? phone;

  /// E-mail logowania. Null: stare konto z logowania SMS (Ustawienia → „Dodaj e-mail”).
  final String? email;

  /// Adresy dostawy z Konta → „Adresy dostawy” (0065, drugi od 0083). Null: niewpisany.
  final SavedAddress? address1;
  final SavedAddress? address2;

  /// Który adres jest domyślny: 1 albo 2 (`profiles.address_default`).
  final int defaultSlot;

  SavedAddress? address(int slot) => slot == 2 ? address2 : address1;

  /// Domyślny adres, a gdy go nie ma, ten drugi.
  SavedAddress? get defaultAddress => address(defaultSlot) ?? address1 ?? address2;

  /// Numer domyślnego adresu, który naprawdę jest wpisany (1 albo 2). Null: brak adresów.
  int? get effectiveDefaultSlot {
    final a = defaultAddress;
    if (a == null) return null;
    return identical(a, address2) ? 2 : 1;
  }

  bool get hasAddress => defaultAddress != null;

  /// „Lipowa 14/3” z adresu domyślnego.
  String get addressLine => defaultAddress?.line ?? '';
}

/// Zapisany adres dostawy gościa: ulica i miejscowość zawsze, reszta opcjonalnie.
class SavedAddress {
  const SavedAddress({
    required this.street,
    required this.city,
    this.house,
    this.postcode,
    this.entryCode,
    this.building,
  });

  final String street;
  final String city;
  final String? house;
  final String? postcode;

  /// Dla dostawcy: kod do klatki i jak rozpoznać budynek.
  final String? entryCode;
  final String? building;

  /// „Lipowa 14/3”.
  String get line => [street, ?house].join(' ');

  /// „15-001 Białystok”.
  String get cityLine => [?postcode, city].join(' ');

  /// „Lipowa 14/3, Białystok”.
  String get summary => '$line, $city';

  /// Kod do klatki i opis budynku jako uwaga do zamówienia. Null: brak.
  String? get deliveryHint {
    final parts = [
      if (entryCode != null) 'Kod do klatki: $entryCode',
      ?building,
    ];
    return parts.isEmpty ? null : parts.join('. ');
  }

  /// Z wiersza `profiles` z przedrostkiem kolumn (`address_` albo `address2_`). Null bez ulicy albo miejscowości.
  static SavedAddress? fromRow(Map<String, dynamic>? row, String prefix) {
    final street = row?['${prefix}street'] as String?;
    final city = row?['${prefix}city'] as String?;
    if (street == null || city == null) return null;
    return SavedAddress(
      street: street,
      city: city,
      house: row?['${prefix}house'] as String?,
      postcode: row?['${prefix}postcode'] as String?,
      entryCode: row?['${prefix}entry_code'] as String?,
      building: row?['${prefix}building'] as String?,
    );
  }
}

/// Adres zapisywany w ustawieniach gościa. Puste pola (także wszystkie) czyszczą adres.
class GuestAddress {
  const GuestAddress({
    this.street = '',
    this.house = '',
    this.postcode = '',
    this.city = '',
    this.entryCode = '',
    this.building = '',
  });

  final String street;
  final String house;
  final String postcode;
  final String city;
  final String entryCode;
  final String building;
}

// ---------------------------------------------------------------
// Miasta i ranking w okolicy
// ---------------------------------------------------------------

typedef CuisineRow = ({String city, String cuisine});

class City {
  const City({
    required this.name,
    required this.restaurants,
    required this.lat,
    required this.lng,
  });

  final String name;
  final int restaurants;

  /// Środek miasta liczony z położenia lokali.
  final double lat;
  final double lng;

  factory City.fromJson(Map<String, dynamic> json) {
    return City(
      name: json['city'] as String,
      restaurants: _toInt(json['restaurants']),
      lat: _toDouble(json['lat']) ?? 0,
      lng: _toDouble(json['lng']) ?? 0,
    );
  }
}

/// Pełne dane jednej rezerwacji gościa, z położeniem lokalu do nawigacji.
class ReservationDetail {
  const ReservationDetail({
    required this.id,
    required this.restaurantId,
    required this.restaurantName,
    required this.address,
    required this.city,
    required this.phone,
    required this.lat,
    required this.lng,
    required this.partySize,
    required this.startsAt,
    required this.endsAt,
    required this.status,
    required this.reviewed,
    this.occasion,
    this.message,
    this.diet,
    this.discountLabel,
    this.depositGrosze = 0,
    this.depositStatus = 'none',
    this.byPhone = false,
  });

  /// Rezerwacja telefoniczna wpisana przez lokal z numerem tego konta (0082). Odwołuje się ją telefonem.
  final bool byPhone;

  /// Kod rabatowy z rezerwacji, np. „REVE10 · −10% od rachunku”.
  final String? discountLabel;

  /// Zadatek: kwota i stan (none, pending, paid, refunded).
  final int depositGrosze;
  final String depositStatus;

  bool get depositPending => depositStatus == 'pending' && isUpcoming;

  String? get depositLabel => switch (depositStatus) {
    'paid' => 'opłacony, odejmie się od rachunku',
    'pending' => 'czeka na wpłatę',
    'refunded' => 'zwrócony',
    _ => null,
  };

  final String id;
  final String restaurantId;
  final String restaurantName;
  final String address;
  final String city;
  final String phone;
  final double lat;
  final double lng;
  final int partySize;
  final DateTime startsAt;
  final DateTime endsAt;
  final ReservationStatus status;
  final Occasion? occasion;
  final String? message;
  final String? diet;

  /// Gość wystawił już opinię o tej wizycie.
  final bool reviewed;

  bool get isUpcoming =>
      status == ReservationStatus.confirmed && startsAt.isAfter(DateTime.now());

  bool get canCancel => isUpcoming && !byPhone;

  /// Do kiedy opinia o tej wizycie jest zweryfikowana.
  DateTime get reviewDeadline => endsAt.add(reviewWindow);

  /// Zweryfikowana opinia: po wizycie i najwyżej 48 godzin od jej końca.
  bool get canReview =>
      !reviewed &&
      (status == ReservationStatus.confirmed ||
          status == ReservationStatus.seated ||
          status == ReservationStatus.completed) &&
      endsAt.isBefore(DateTime.now()) &&
      reviewDeadline.isAfter(DateTime.now());

  factory ReservationDetail.fromJson(Map<String, dynamic> json) {
    return ReservationDetail(
      id: json['id'] as String,
      restaurantId: json['restaurant_id'] as String,
      restaurantName: json['restaurant_name'] as String,
      address: json['address'] as String,
      city: json['city'] as String,
      phone: json['phone'] as String,
      lat: _toDouble(json['lat']) ?? 0,
      lng: _toDouble(json['lng']) ?? 0,
      partySize: _toInt(json['party_size']),
      startsAt: DateTime.parse(json['starts_at'] as String),
      endsAt: DateTime.parse(json['ends_at'] as String),
      status: ReservationStatus.fromDb(json['status']),
      occasion: Occasion.fromDb(json['occasion']),
      message: json['message'] as String?,
      diet: json['diet'] as String?,
      reviewed: json['reviewed'] == true,
      discountLabel: json['discount_code'] == null
          ? null
          : '${json['discount_code']} · ${GuestDiscount(code: json['discount_code'] as String, percent: json['discount_kind'] == 'percent', value: _toInt(json['discount_value'])).label}',
      depositGrosze: _toInt(json['deposit_grosze']),
      depositStatus: json['deposit_status'] as String? ?? 'none',
      byPhone: json['by_phone'] == true,
    );
  }
}

/// Czas wizyty bez sprzątania. Musi zgadzać się z private.visit_minutes w bazie.
int visitMinutes(int partySize) =>
    partySize <= 2 ? 90 : (partySize <= 4 ? 105 : 120);

/// Zgody na powiadomienia push. Wszystkie powiadomienia idą przez push, SMS tylko z kodem logowania.
class NotificationPreferences {
  const NotificationPreferences({
    this.reservationReminders = true,
    this.reservationUpdates = true,
    this.reviewRequests = true,
    this.news = false,
  });

  final bool reservationReminders;
  final bool reservationUpdates;
  final bool reviewRequests;
  final bool news;

  NotificationPreferences copyWith({
    bool? reservationReminders,
    bool? reservationUpdates,
    bool? reviewRequests,
    bool? news,
  }) {
    return NotificationPreferences(
      reservationReminders: reservationReminders ?? this.reservationReminders,
      reservationUpdates: reservationUpdates ?? this.reservationUpdates,
      reviewRequests: reviewRequests ?? this.reviewRequests,
      news: news ?? this.news,
    );
  }

  factory NotificationPreferences.fromJson(Map<String, dynamic> json) {
    return NotificationPreferences(
      reservationReminders: json['reservation_reminders'] != false,
      reservationUpdates: json['reservation_updates'] != false,
      reviewRequests: json['review_requests'] != false,
      news: json['news'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'reservation_reminders': reservationReminders,
    'reservation_updates': reservationUpdates,
    'review_requests': reviewRequests,
    'news': news,
  };
}

// ---------------------------------------------------------------
// Zamówienia z dostawą i na wynos
// ---------------------------------------------------------------

enum OrderKind {
  delivery('delivery', 'Dostawa'),
  pickup('pickup', 'Odbiór osobisty');

  const OrderKind(this.db, this.label);
  final String db;
  final String label;

  static OrderKind from(Object? value) => value == 'pickup' ? OrderKind.pickup : OrderKind.delivery;
}

enum PaymentChoice {
  card('card_online', 'Karta online'),
  cardOnDelivery('card_on_delivery', 'Karta przy odbiorze'),
  cash('cash', 'Gotówka');

  const PaymentChoice(this.db, this.label);
  final String db;
  final String label;

  static PaymentChoice from(Object? value) => switch (value) {
    'cash' => PaymentChoice.cash,
    'card_on_delivery' => PaymentChoice.cardOnDelivery,
    _ => PaymentChoice.card,
  };
}

/// Etap zamówienia widziany przez gościa.
enum OrderStage {
  awaitingPayment('awaiting_payment', 'Czeka na płatność'),
  placed('placed', 'Czeka na lokal'),
  accepted('accepted', 'Przygotowujemy'),
  ready('ready', 'Gotowe'),
  onTheWay('on_the_way', 'W drodze'),
  delivered('delivered', 'Zakończone'),
  rejected('rejected', 'Odrzucone'),
  cancelled('cancelled', 'Odwołane');

  const OrderStage(this.db, this.label);
  final String db;
  final String label;

  bool get finished => this == delivered || this == rejected || this == cancelled;

  static OrderStage from(Object? value) =>
      values.firstWhere((s) => s.db == value, orElse: () => OrderStage.placed);
}

class GuestOrderItem {
  const GuestOrderItem({
    required this.name,
    required this.quantity,
    required this.unitPriceGrosze,
    this.variant,
    this.addons = const [],
    this.note,
  });

  final String name;
  final int quantity;
  final int unitPriceGrosze;
  final String? variant;
  final List<String> addons;
  final String? note;

  int get totalGrosze => unitPriceGrosze * quantity;

  String? get details {
    final parts = [?variant, for (final a in addons) '+ ${a.toLowerCase()}'];
    return parts.isEmpty ? null : parts.join(', ');
  }

  factory GuestOrderItem.fromJson(Map<String, dynamic> json) => GuestOrderItem(
    name: json['name'] as String,
    quantity: _toInt(json['quantity']),
    unitPriceGrosze: _toInt(json['unit_price_grosze']),
    variant: json['variant'] as String?,
    addons: [
      for (final a in (json['addons'] as List? ?? const []).cast<Map<String, dynamic>>()) a['name'] as String,
    ],
    note: json['note'] as String?,
  );
}

/// Moje zamówienie z dostawą albo odbiorem osobistym.
class GuestOrder {
  const GuestOrder({
    required this.id,
    required this.restaurantId,
    required this.restaurantName,
    required this.restaurantPhone,
    required this.restaurantAddress,
    required this.kind,
    required this.number,
    required this.stage,
    required this.openedAt,
    required this.items,
    required this.feeGrosze,
    required this.payment,
    required this.paid,
    this.testPayment = false,
    this.address,
    this.promisedAt,
    this.rejectReason,
    this.scheduledFor,
    this.deliveredAt,
    this.discountGrosze = 0,
    this.discountLabel,
  });

  final String id;
  final String restaurantId;
  final String restaurantName;
  final String restaurantPhone;
  final String restaurantAddress;
  final OrderKind kind;
  final int number;
  final OrderStage stage;
  final DateTime openedAt;
  final List<GuestOrderItem> items;
  final int feeGrosze;
  final PaymentChoice payment;
  final bool paid;
  final bool testPayment;
  final String? address;
  final DateTime? promisedAt;
  final String? rejectReason;

  /// Zamówienie na godzinę: odbiór w lokalu albo dostawa o tej porze. Null: jak najszybciej.
  final DateTime? scheduledFor;

  /// Dostarczone albo odebrane.
  final DateTime? deliveredAt;

  /// Rabat z kodu (0116), np. „LATO10 (−10%)”.
  final int discountGrosze;
  final String? discountLabel;

  /// Do zapłaty: dania, dostawa i rabat.
  int get totalGrosze => feeGrosze - discountGrosze + items.fold(0, (sum, i) => sum + i.totalGrosze);

  bool get canCancel => stage == OrderStage.awaitingPayment || stage == OrderStage.placed;

  /// Do kiedy opinia o tym zamówieniu jest zweryfikowana (48 godzin po dostawie albo odbiorze, 0082).
  DateTime? get reviewDeadline => deliveredAt?.add(reviewWindow);

  /// Zweryfikowana opinia o zamówieniu: po dostawie albo odbiorze, najwyżej 48 godzin.
  bool get canReview =>
      stage == OrderStage.delivered && (reviewDeadline?.isAfter(DateTime.now()) ?? false);

  factory GuestOrder.fromJson(Map<String, dynamic> json) {
    final r = json['restaurants'] as Map<String, dynamic>? ?? const {};
    return GuestOrder(
      id: json['id'] as String,
      restaurantId: json['restaurant_id'] as String,
      restaurantName: r['name'] as String? ?? '',
      restaurantPhone: r['phone'] as String? ?? '',
      restaurantAddress: [r['address'], r['city']].whereType<String>().join(', '),
      kind: OrderKind.from(json['kind']),
      number: _toInt(json['number']),
      stage: OrderStage.from(json['fulfillment']),
      openedAt: DateTime.parse(json['opened_at'] as String).toLocal(),
      items: [
        for (final i in (json['order_items'] as List? ?? const []).cast<Map<String, dynamic>>())
          if (i['status'] != 'cancelled' || json['fulfillment'] == 'cancelled' || json['fulfillment'] == 'rejected')
            GuestOrderItem.fromJson(i),
      ],
      feeGrosze: _toInt(json['delivery_fee_grosze']),
      payment: PaymentChoice.from(json['payment_choice']),
      paid: json['payment_status'] == 'paid',
      testPayment: json['payment_test'] == true,
      address: json['delivery_address'] as String?,
      promisedAt: json['promised_at'] == null ? null : DateTime.parse(json['promised_at'] as String).toLocal(),
      rejectReason: json['reject_reason'] as String?,
      scheduledFor: json['scheduled_for'] == null ? null : DateTime.parse(json['scheduled_for'] as String).toLocal(),
      deliveredAt: json['delivered_at'] == null ? null : DateTime.parse(json['delivered_at'] as String).toLocal(),
      discountGrosze: _toInt(json['discount_grosze']),
      discountLabel: json['discount_label'] as String?,
    );
  }
}

/// Pozycja w koszyku: danie z wybranym wariantem i dodatkami.
class CartLine {
  const CartLine({
    required this.menuItemId,
    required this.name,
    required this.unitPriceGrosze,
    required this.quantity,
    this.variant,
    this.addons = const [],
    this.discounts = const [],
  });

  final String menuItemId;
  final String name;

  /// Cena sztuki z wariantem i dodatkami, jeszcze bez zniżki na dział.
  final int unitPriceGrosze;
  final int quantity;
  final String? variant;
  final List<String> addons;

  /// Zniżki na dział dania w czasie wydarzeń (0092). Cena po zniżce liczy się w chwili zamawiania, tak samo jak w bazie
  /// (w chwili złożenia zamówienia), więc koszyk zostawiony na dłużej pokazuje aktualną cenę.
  final List<SectionDiscount> discounts;

  /// To samo danie z tymi samymi opcjami łączy się w jedną pozycję.
  String get key => [menuItemId, variant ?? '', ...addons].join('|');

  /// Cena sztuki po zniżce na dział w chwili [at] (domyślnie teraz).
  int unitAt([DateTime? at]) => SectionDiscount.apply(unitPriceGrosze, SectionDiscount.bestAt(discounts, at));

  /// Procent zniżki na to danie teraz. 0: bez zniżki.
  int get discountPercent => SectionDiscount.bestAt(discounts);

  int get totalGrosze => unitAt() * quantity;

  String? get details {
    final parts = [?variant, for (final a in addons) '+ ${a.toLowerCase()}'];
    return parts.isEmpty ? null : parts.join(', ');
  }

  CartLine withQuantity(int value) => CartLine(
    menuItemId: menuItemId,
    name: name,
    unitPriceGrosze: unitPriceGrosze,
    quantity: value,
    variant: variant,
    addons: addons,
    discounts: discounts,
  );

  Map<String, dynamic> toJson() => {
    'menu_item_id': menuItemId,
    'quantity': quantity,
    'variant': ?variant,
    'addons': addons,
  };
}
