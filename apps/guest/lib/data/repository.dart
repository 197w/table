import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:table_core/table_core.dart';

import 'geocoding.dart';
import 'models.dart';

/// Jedyne miejsce, które rozmawia z Supabase.
/// Każdy błąd zamienia na AppFailure z polskim komunikatem.
class Repository {
  Repository(this._db);

  final SupabaseClient _db;

  // -------------------------------------------------------------
  // Logowanie i rejestracja
  // -------------------------------------------------------------

  Session? get session => _db.auth.currentSession;

  Future<void> verifySmsCode({required String phone, required String code}) {
    return _guard(
      () => _db.auth.verifyOTP(type: OtpType.sms, token: code, phone: phone),
    );
  }

  /// Nie zdradza, czy numer ma konto: przy nieznanym numerze kończy się bez błędu,
  /// a gość po prostu nie dostaje SMS-a.
  Future<void> sendLoginCode(String phone) {
    return _guard(() async {
      try {
        await _db.auth.signInWithOtp(phone: phone, shouldCreateUser: false);
      } on AuthException catch (e) {
        final code = e.code ?? '';
        final message = e.message.toLowerCase();
        final unknownNumber =
            code == 'otp_disabled' ||
            code == 'user_not_found' ||
            code == 'signup_disabled' ||
            message.contains('signups not allowed');
        if (!unknownNumber) rethrow;
      }
    });
  }

  Future<void> signInWithPassword({
    required String phone,
    required String password,
  }) {
    return _guard(
      () => _db.auth.signInWithPassword(phone: phone, password: password),
    );
  }

  Future<void> signOut() => _guard(() => _db.auth.signOut());

  // -------------------------------------------------------------
  // Odkrywanie lokali
  // -------------------------------------------------------------

  /// Z miastem pokazuje wszystkie lokale w mieście, bez miasta lokale w promieniu od punktu.
  /// Odległość zawsze liczy się od podanego punktu.
  Future<List<RestaurantSummary>> search({
    required double lat,
    required double lng,
    double radiusKm = 10,
    String? city,
    String? cuisine,
    String sort = 'ranking',
    String? query,
  }) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'search_restaurants',
        params: {
          'p_lat': lat,
          'p_lng': lng,
          'p_radius_km': radiusKm,
          'p_cuisine': cuisine,
          'p_sort': sort,
          'p_city': city,
          'p_query': query,
        },
      );
      return rows
          .map((e) => RestaurantSummary.fromJson(e as Map<String, dynamic>))
          .toList();
    });
  }

  // -------------------------------------------------------------
  // Kody rabatowe gościa
  // -------------------------------------------------------------

  /// Osobiste kody od lokali z ostatnich 180 dni: najpierw do wykorzystania.
  Future<List<GuestCode>> myCodes() {
    return _guard(() async {
      if (_db.auth.currentUser == null) return const <GuestCode>[];
      final rows = await _db.rpc<List<dynamic>>('guest_my_codes');
      return [for (final r in rows) GuestCode.fromJson(r as Map<String, dynamic>)];
    });
  }

  /// „Aktywuj”: kod do pokazania kelnerowi, ważny 15 minut.
  Future<({String code, DateTime until})> activateCode(String id) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>('guest_activate_code', params: {'p_id': id});
      return (
        code: json['code'] as String,
        until: DateTime.parse(json['active_until'] as String).toLocal(),
      );
    });
  }

  // -------------------------------------------------------------
  // Polubione lokale
  // -------------------------------------------------------------

  /// Identyfikatory lokali polubionych przez zalogowanego gościa.
  Future<Set<String>> likedIds() {
    return _guard(() async {
      if (_db.auth.currentUser == null) return const <String>{};
      final rows = await _db.from('restaurant_likes').select('restaurant_id');
      return {for (final r in rows) r['restaurant_id'] as String};
    });
  }

  /// Polubienie albo cofnięcie polubienia lokalu.
  Future<void> setLike(String restaurantId, bool liked) {
    return _guard(
      () => _db.rpc<dynamic>('guest_set_like', params: {'p_restaurant_id': restaurantId, 'p_liked': liked}),
    );
  }

  /// Polubione lokale jako karty, ostatnio polubione pierwsze. Odległość liczy się od podanego punktu.
  Future<List<RestaurantSummary>> likedRestaurants({double? lat, double? lng}) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>('guest_liked_restaurants', params: {'p_lat': lat, 'p_lng': lng});
      return rows.map((e) => RestaurantSummary.fromJson(e as Map<String, dynamic>)).toList();
    });
  }

  Future<List<City>> cities() {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>('restaurant_cities');
      return rows.map((e) => City.fromJson(e as Map<String, dynamic>)).toList();
    });
  }

  Future<List<CuisineRow>> cuisineRows() {
    return _guard(() async {
      final rows = await _db.from('restaurants').select('city, cuisine');
      return [
        for (final r in rows)
          (city: r['city'] as String, cuisine: r['cuisine'] as String),
      ];
    });
  }

  /// Null, gdy rezerwacja nie istnieje albo należy do innego konta.
  Future<ReservationDetail?> reservationDetail(String reservationId) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'reservation_details',
        params: {'p_reservation_id': reservationId},
      );
      if (rows.isEmpty) return null;
      return ReservationDetail.fromJson(rows.first as Map<String, dynamic>);
    });
  }

  /// Wydarzenia specjalne lokali, które trwają albo zaczną się w ciągu tygodnia (znaczek na kartach w Odkrywaj).
  Future<List<RestaurantEvent>> upcomingEvents() {
    return _guard(() async {
      final now = DateTime.now().toUtc();
      final rows = await _db
          .from('calendar_events')
          .select('id, restaurant_id, title, description, starts_at, ends_at, all_day, color')
          .eq('kind', 'special')
          .gt('ends_at', now.toIso8601String())
          .lt('starts_at', now.add(const Duration(days: 7)).toIso8601String())
          .order('starts_at')
          .limit(300);
      return [for (final r in rows) RestaurantEvent.fromJson(r)];
    });
  }

  Future<RestaurantDetail> restaurant(String id) {
    return _guard(() async {
      // Oba zapytania startują równocześnie, a rekord zachowuje ich typy.
      final (json, ratingRows) = await (
        _db
            .from('restaurants')
            .select(
              'id, name, cuisine, price_level, description, address, city, phone, plan, removed_extensions, is_example, '
              'logo_url, max_party_size, '
              'deposit_min_party, deposit_per_person_grosze, '
              'delivery_enabled, pickup_enabled, takeaway_cash, takeaway_card, delivery_fee_grosze, delivery_fee_tiers, '
              'delivery_min_grosze, delivery_area, '
              'kitchen_lead_pickup_min, kitchen_lead_delivery_min, cover_url, takeaway_max_items, takeaway_max_per_item, '
              'opening_hours(weekday, opens, closes), '
              'menu_sections(id, name, position, event_id, season_from, season_to, season_yearly, '
              'event:calendar_events!menu_sections_event_id_fkey(starts_at, ends_at), '
              'discounts:event_section_discounts(percent, event:calendar_events(starts_at, ends_at)), '
              'menu_items(id, name, description, price_grosze, allergens, position, variants, addons, available, photo_url)), '
              // Wydarzenia specjalne lokalu (0080), które jeszcze trwają albo dopiero będą.
              'calendar_events!calendar_events_restaurant_id_fkey(id, kind, title, description, starts_at, ends_at, all_day, color)',
            )
            .eq('id', id)
            // Tylko wydarzenia dla gości (pracownik lokalu widzi w bazie także spotkania obsługi).
            .eq('calendar_events.kind', 'special')
            .gte('calendar_events.ends_at', DateTime.now().toUtc().toIso8601String())
            .order('starts_at', referencedTable: 'calendar_events')
            .limit(6, referencedTable: 'calendar_events')
            .single(),
        _db.rpc<List<dynamic>>(
          'restaurant_rating',
          params: {'p_restaurant_id': id},
        ),
      ).wait;
      final rating = ratingRows.isEmpty
          ? Rating.empty
          : Rating.fromJson(ratingRows.first as Map<String, dynamic>);
      return RestaurantDetail.fromJson(json, rating);
    });
  }

  Future<List<Review>> reviews(
    String restaurantId, {
    int limit = 20,
    int offset = 0,
  }) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'restaurant_reviews',
        params: {
          'p_restaurant_id': restaurantId,
          'p_limit': limit,
          'p_offset': offset,
        },
      );
      return rows
          .map((e) => Review.fromJson(e as Map<String, dynamic>))
          .toList();
    });
  }

  /// Statystyki nie mogą blokować gościa, więc błędy są pomijane.
  Future<void> logEvent(String restaurantId, String kind) async {
    try {
      await _db.rpc<void>(
        'log_restaurant_event',
        params: {'p_restaurant_id': restaurantId, 'p_kind': kind},
      );
    } catch (_) {}
  }

  // -------------------------------------------------------------
  // Rezerwacje
  // -------------------------------------------------------------

  Future<List<DateTime>> availableSlots({
    required String restaurantId,
    required DateTime date,
    required int partySize,
  }) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'available_slots',
        params: {
          'p_restaurant_id': restaurantId,
          'p_date': DateFormat('yyyy-MM-dd').format(date),
          'p_party_size': partySize,
        },
      );
      return rows
          .map(
            (e) => DateTime.parse(
              (e as Map<String, dynamic>)['slot_start'] as String,
            ),
          )
          .toList();
    });
  }

  Future<String> book({
    required String restaurantId,
    required DateTime startsAt,
    required int partySize,
    Occasion? occasion,
    String? message,
    String? diet,
    bool dietConsent = false,
    String? discountCode,
  }) {
    return _guard(() async {
      final id = await _db.rpc<String>(
        'book_table',
        params: {
          'p_restaurant_id': restaurantId,
          'p_starts_at': startsAt.toUtc().toIso8601String(),
          'p_party_size': partySize,
          'p_occasion': occasion?.name,
          'p_message': message,
          'p_diet': diet,
          'p_diet_consent': dietConsent,
          'p_discount_code': (discountCode == null || discountCode.trim().isEmpty) ? null : discountCode.trim(),
        },
      );
      return id;
    });
  }

  /// Sprawdza kod rabatowy lokalu na dzień wizyty. Błąd, gdy kod nie działa.
  /// [takeaway]: kod do zamówienia z dostawą albo na wynos (0116), też osobisty z Konto → Kody.
  Future<GuestDiscount> checkDiscount(String restaurantId, String code, {DateTime? startsAt, bool takeaway = false}) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>(
        'guest_check_discount',
        params: {
          'p_restaurant_id': restaurantId,
          'p_code': code.trim(),
          'p_starts_at': startsAt?.toUtc().toIso8601String(),
          if (takeaway) 'p_takeaway': true,
        },
      );
      return GuestDiscount.fromJson(json);
    });
  }

  /// Rezerwacje z aplikacji i telefoniczne z numerem tego konta (0082), najnowsze pierwsze.
  Future<List<Reservation>> myReservations() {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>('guest_my_reservations');
      return [for (final r in rows) Reservation.fromJson((r as Map).cast<String, dynamic>())];
    });
  }

  Future<Set<String>> myReviewedOrders() {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>('my_reviewed_orders');
      return rows.map((e) {
        if (e is Map) return e.values.first as String;
        return e as String;
      }).toSet();
    });
  }

  Future<Set<String>> myReviewedReservations() {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>('my_reviewed_reservations');
      return rows.map((e) {
        if (e is Map) return e.values.first as String;
        return e as String;
      }).toSet();
    });
  }

  Future<void> cancelReservation(String id) {
    return _guard(
      () =>
          _db.rpc<void>('cancel_reservation', params: {'p_reservation_id': id}),
    );
  }

  // -------------------------------------------------------------
  // Opinie
  // -------------------------------------------------------------

  Future<void> submitReview({
    required String restaurantId,
    required int food,
    required int service,
    required int ambience,
    String? body,
    String? reservationId,
    String? orderId,
    int? pricePerPerson,
  }) {
    return _guard(
      () => _db.rpc<String>(
        'submit_review',
        params: {
          'p_restaurant_id': restaurantId,
          'p_food': food,
          'p_service': service,
          'p_ambience': ambience,
          'p_body': body,
          'p_reservation_id': reservationId,
          'p_price_per_person': pricePerPerson,
          'p_order_id': ?orderId,
        },
      ),
    );
  }

  // -------------------------------------------------------------
  // Profil
  // -------------------------------------------------------------

  Future<Profile?> myProfile() {
    return _guard(() async {
      final user = _db.auth.currentUser;
      if (user == null) return null;
      final row = await _db
          .from('profiles')
          .select(
            'id, first_name, full_name, phone, address_street, address_house, address_postcode, address_city, '
            'address_entry_code, address_building, address2_street, address2_house, address2_postcode, '
            'address2_city, address2_entry_code, address2_building, address_default',
          )
          .eq('id', user.id)
          .maybeSingle();
      return Profile(
        id: user.id,
        firstName: row?['first_name'] as String?,
        fullName: row?['full_name'] as String?,
        // Numer konta z profilu (logowanie e-mailem), u starych kont z logowania SMS.
        phone: row?['phone'] as String? ?? user.phone,
        email: user.email == null || user.email!.isEmpty ? null : user.email,
        address1: SavedAddress.fromRow(row, 'address_'),
        address2: SavedAddress.fromRow(row, 'address2_'),
        defaultSlot: (row?['address_default'] as num?)?.toInt() == 2 ? 2 : 1,
      );
    });
  }

  Future<void> updateNames({
    required String firstName,
    required String fullName,
  }) {
    return _guard(() async {
      final user = _db.auth.currentUser;
      if (user == null) {
        throw const AppFailure('Zaloguj się, żeby zmienić profil.');
      }
      String? clean(String value) {
        final trimmed = value.trim().replaceAll(RegExp(r'\s+'), ' ');
        return trimmed.isEmpty ? null : trimmed;
      }

      await _db
          .from('profiles')
          .update({
            'first_name': clean(firstName),
            'full_name': clean(fullName),
          })
          .eq('id', user.id);
    });
  }

  /// Adres dostawy [slot] (1 albo 2, 0083) z ustawień. Puste pola zapisują się jako brak wartości.
  Future<void> updateAddress(GuestAddress a, {int slot = 1}) {
    return _guard(() async {
      final user = _db.auth.currentUser;
      if (user == null) {
        throw const AppFailure('Zaloguj się, żeby zapisać adres.');
      }
      String? clean(String value) {
        final trimmed = value.trim().replaceAll(RegExp(r'\s+'), ' ');
        return trimmed.isEmpty ? null : trimmed;
      }

      final street = clean(a.street);
      final p = slot == 2 ? 'address2_' : 'address_';
      await _db
          .from('profiles')
          .update({
            '${p}street': street,
            '${p}house': clean(a.house),
            '${p}postcode': clean(a.postcode),
            '${p}city': clean(a.city),
            '${p}entry_code': clean(a.entryCode),
            '${p}building': clean(a.building),
            'address_updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', user.id);
    });
  }

  /// Domyślny adres dostawy: 1 albo 2 (0083).
  Future<void> setDefaultAddress(int slot) {
    return _guard(() async {
      final user = _db.auth.currentUser;
      if (user == null) {
        throw const AppFailure('Zaloguj się, żeby zapisać adres.');
      }
      await _db.from('profiles').update({'address_default': slot == 2 ? 2 : 1}).eq('id', user.id);
    });
  }

  /// Sprawdza obecne hasło, żeby odblokowany telefon nie wystarczył do przejęcia konta.
  Future<void> _confirmPassword(String password) async {
    final user = _db.auth.currentUser;
    final email = user?.email ?? '';
    final phone = user?.phone ?? '';
    if (email.isEmpty && phone.isEmpty) {
      throw const AppFailure('Zaloguj się ponownie i spróbuj jeszcze raz.');
    }
    try {
      if (email.isNotEmpty) {
        await _db.auth.signInWithPassword(email: email, password: password);
      } else {
        await _db.auth.signInWithPassword(phone: '+$phone', password: password);
      }
    } on AuthException catch (e) {
      if (e.code == 'invalid_credentials' ||
          e.message.toLowerCase().contains('invalid login')) {
        throw const AppFailure('Obecne hasło jest nieprawidłowe.');
      }
      rethrow;
    }
  }

  /// Nowy numer telefonu konta (w profilu, bez SMS-a). Jeden numer to jedno konto.
  Future<void> changePhone({
    required String newPhone,
    required String currentPassword,
  }) {
    return _guard(() async {
      await _confirmPassword(currentPassword);
      await _db.rpc<String>('account_set_phone', params: {'p_phone': newPhone});
    });
  }

  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) {
    return _guard(() async {
      await _confirmPassword(currentPassword);
      try {
        await _db.auth.updateUser(UserAttributes(password: newPassword));
      } on AuthException catch (e) {
        if (e.code == 'same_password') {
          throw const AppFailure('Nowe hasło musi różnić się od obecnego.');
        }
        rethrow;
      }
    });
  }

  /// Bez zapisanego wiersza zwraca ustawienia domyślne.
  Future<NotificationPreferences> notificationPreferences() {
    return _guard(() async {
      final user = _db.auth.currentUser;
      if (user == null) return const NotificationPreferences();
      final row = await _db
          .from('notification_preferences')
          .select(
            'reservation_reminders, reservation_updates, review_requests, news',
          )
          .eq('user_id', user.id)
          .maybeSingle();
      return row == null
          ? const NotificationPreferences()
          : NotificationPreferences.fromJson(row);
    });
  }

  Future<void> saveNotificationPreferences(NotificationPreferences prefs) {
    return _guard(() async {
      final user = _db.auth.currentUser;
      if (user == null) {
        throw const AppFailure('Zaloguj się, żeby zmienić powiadomienia.');
      }
      await _db.from('notification_preferences').upsert({
        'user_id': user.id,
        ...prefs.toJson(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
    });
  }

  Future<void> reportBug({
    required String message,
    required String appVersion,
    required String platform,
  }) {
    return _guard(
      () => _db.from('bug_reports').insert({
        'user_id': _db.auth.currentUser?.id,
        'message': message,
        'app_version': appVersion,
        'platform': platform,
      }),
    );
  }

  Future<void> deleteAccount() {
    return _guard(() async {
      await _db.rpc<void>('delete_my_account');
      await _db.auth.signOut();
    });
  }

  // -------------------------------------------------------------
  // Błędy
  // -------------------------------------------------------------

  // -------------------------------------------------------------
  // Zamówienia z dostawą i na wynos
  // -------------------------------------------------------------

  static const _orderColumns =
      'id, restaurant_id, kind, number, fulfillment, opened_at, delivery_address, delivery_fee_grosze, '
      'payment_choice, payment_status, payment_test, promised_at, reject_reason, scheduled_for, delivered_at, '
      'discount_grosze, discount_label, '
      'restaurants(name, phone, address, city), order_items(name, quantity, unit_price_grosze, variant, addons, note, status)';

  /// Składa zamówienie. Ceny i rabat z [discountCode] liczy baza z menu. Zwraca numer w bazie i kwotę do zapłaty.
  /// [scheduledFor]: na godzinę (odbiór albo dostawa). Null: jak najszybciej.
  Future<({String id, int totalGrosze})> placeOrder({
    required String restaurantId,
    required OrderKind kind,
    required List<CartLine> lines,
    required PaymentChoice payment,
    required String name,
    required String phone,
    String? address,
    String? note,
    String? addressNote,
    DateTime? scheduledFor,
    GeoPoint? addressPoint,
    String? discountCode,
  }) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>('guest_place_order', params: {
        'p_restaurant_id': restaurantId,
        'p_kind': kind.db,
        'p_items': [for (final l in lines) l.toJson()],
        'p_payment': payment.db,
        'p_name': name,
        'p_phone': phone,
        'p_address': address,
        'p_note': note,
        'p_scheduled_for': scheduledFor?.toUtc().toIso8601String(),
        // Uwagi do adresu tylko przy dostawie (0074); bez nich parametr nie idzie, jak w starszych wersjach.
        if (addressNote != null && addressNote.trim().isNotEmpty) 'p_address_note': addressNote.trim(),
        // Położenie adresu dostawy (0108): baza liczy z niego odległość i opłatę według stref lokalu.
        if (addressPoint != null) ...{'p_lat': addressPoint.lat, 'p_lng': addressPoint.lng},
        if (discountCode != null && discountCode.trim().isNotEmpty) 'p_discount_code': discountCode.trim(),
      });
      return (id: json['id'] as String, totalGrosze: (json['total_grosze'] as num).toInt());
    });
  }

  /// Wycena dostawy pod adres (0108): odległość od lokalu, opłata i czy adres jest w obszarze dostawy.
  Future<DeliveryQuote> deliveryQuote(String restaurantId, GeoPoint point) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>('delivery_quote', params: {
        'p_restaurant_id': restaurantId,
        'p_lat': point.lat,
        'p_lng': point.lng,
      });
      return DeliveryQuote.fromJson(json);
    });
  }

  /// Tryb testowy płatności kartą: zamówienie jest opłacone bez pobierania pieniędzy.
  /// Zapis na listę oczekujących: dzień, liczba osób i przedział godzin.
  Future<void> joinWaitlist({
    required String restaurantId,
    required DateTime day,
    required int partySize,
    required String from,
    required String to,
    String? note,
  }) {
    final date = '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
    return _guard(
      () => _db.rpc<String>('guest_join_waitlist', params: {
        'p_restaurant_id': restaurantId,
        'p_day': date,
        'p_party_size': partySize,
        'p_from': from == '24:00' ? '23:59' : from,
        'p_to': to == '24:00' ? '23:59' : to,
        'p_note': note,
      }),
    );
  }

  Future<void> leaveWaitlist(String id) {
    return _guard(() => _db.rpc<void>('guest_leave_waitlist', params: {'p_id': id}));
  }

  Future<List<GuestWaitlist>> myWaitlist() {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>('guest_my_waitlist');
      return [for (final r in rows) GuestWaitlist.fromJson(r as Map<String, dynamic>)];
    });
  }

  /// Testowa płatność zadatku za rezerwację (bez operatora nic nie jest pobierane).
  Future<void> payDepositTest(String reservationId) {
    return _guard(() => _db.rpc<void>('guest_pay_deposit_test', params: {'p_reservation_id': reservationId}));
  }

  Future<void> payOrderTest(String orderId) {
    return _guard(() => _db.rpc<void>('guest_pay_order_test', params: {'p_order_id': orderId}));
  }

  Future<void> cancelOrder(String orderId) {
    return _guard(() => _db.rpc<void>('guest_cancel_order', params: {'p_order_id': orderId}));
  }

  Future<List<GuestOrder>> myOrders() {
    return _guard(() async {
      final user = _db.auth.currentUser;
      if (user == null) return const [];
      final rows = await _db
          .from('orders')
          .select(_orderColumns)
          .eq('guest_id', user.id)
          .order('opened_at', ascending: false)
          .limit(50);
      return rows.map(GuestOrder.fromJson).toList();
    });
  }

  Future<GuestOrder?> order(String orderId) {
    return _guard(() async {
      final row = await _db.from('orders').select(_orderColumns).eq('id', orderId).maybeSingle();
      return row == null ? null : GuestOrder.fromJson(row);
    });
  }

  /// Zmiany zamówienia na żywo: lokal przyjął, gotowe, dostawca w drodze.
  void Function() watchOrder(String orderId, void Function() onChange) {
    final channel = _db
        .channel('zamowienie-$orderId-${_orderChannels++}')
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'orders',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'id', value: orderId),
          callback: (_) => onChange(),
        )
        .subscribe();
    return () => _db.removeChannel(channel);
  }

  static int _orderChannels = 0;

  Future<bool> paymentsTestMode() {
    return _guard(() async => await _db.rpc<bool>('payments_test_mode'));
  }

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on AppFailure {
      rethrow;
    } on AuthException catch (e) {
      throw AppFailure(_authMessage(e));
    } on PostgrestException catch (e) {
      // Komunikaty z funkcji w bazie są już po polsku i przeznaczone dla gościa.
      if (e.code == 'P0001' && e.message.isNotEmpty) {
        throw AppFailure(e.message);
      }
      throw const AppFailure('Nie udało się pobrać danych. Spróbuj ponownie.');
    } catch (_) {
      throw const AppFailure(
        'Brak połączenia z serwerem. Sprawdź internet i spróbuj ponownie.',
      );
    }
  }

  String _authMessage(AuthException e) {
    final code = e.code ?? '';
    final message = e.message.toLowerCase();

    if (code == 'invalid_credentials' || message.contains('invalid login')) {
      return 'Nieprawidłowy numer lub hasło.';
    }
    if (code == 'otp_expired' ||
        message.contains('token has expired') ||
        message.contains('invalid')) {
      return 'Kod jest nieprawidłowy albo wygasł. Wyślij nowy kod.';
    }
    if (code == 'weak_password' || message.contains('password should')) {
      return 'Hasło musi mieć co najmniej 8 znaków.';
    }
    if (code.contains('rate_limit') ||
        message.contains('rate limit') ||
        e.statusCode == '429') {
      return 'Za dużo prób. Odczekaj minutę i spróbuj ponownie.';
    }
    if (code == 'user_already_exists' ||
        code == 'phone_exists' ||
        message.contains('already registered')) {
      return 'Nie udało się założyć konta. Jeśli masz już konto, zaloguj się.';
    }
    if (code == 'otp_disabled' ||
        code == 'user_not_found' ||
        message.contains('signups not allowed')) {
      return 'Nie udało się wysłać kodu. Jeśli nie masz konta, zarejestruj się.';
    }
    if (code == 'phone_provider_disabled' || code == 'sms_send_failed') {
      return 'Nie udało się wysłać SMS-a. Spróbuj za chwilę.';
    }
    return 'Nie udało się zalogować. Spróbuj ponownie.';
  }
}
