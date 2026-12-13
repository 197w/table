import 'dart:async';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:table_core/table_core.dart';

import 'courier_history.dart';
import 'delivery_map.dart';
import 'models.dart';

/// Jedyne miejsce panelu, które rozmawia z Supabase.
/// Każdy błąd zamienia na AppFailure z polskim komunikatem.
class PanelRepository {
  PanelRepository(this._db);

  final SupabaseClient _db;

  /// Numer kolejnego kanału na żywo.
  static int _channelSeq = 0;

  // -------------------------------------------------------------
  // Logowanie
  // -------------------------------------------------------------

  Session? get session => _db.auth.currentSession;

  String? get email => _db.auth.currentUser?.email;

  Future<void> signIn({required String email, required String password}) {
    return _guard(
      () => _db.auth.signInWithPassword(email: email.trim(), password: password),
    );
  }

  /// Konto restauracji zakładane mailem firmowym. Supabase wysyła link potwierdzający.
  Future<void> signUp({required String email, required String password}) {
    return _guard(() => _db.auth.signUp(email: email.trim(), password: password));
  }

  /// Tworzy lokal dla zalogowanego konta firmowego. Goście zobaczą go po weryfikacji.
  Future<String> createRestaurant({
    required String name,
    required String nip,
    required String city,
    required String address,
    required String phone,
    required String cuisine,
  }) {
    return _guard(
      () => _db.rpc<String>(
        'panel_create_restaurant',
        params: {
          'p_name': name.trim(),
          'p_nip': nip,
          'p_city': city.trim(),
          'p_address': address.trim(),
          'p_phone': phone.trim(),
          'p_cuisine': cuisine,
        },
      ),
    );
  }

  /// Sprawdza hasło konta restauracji, np. przed wyjściem z trybu obsługi.
  Future<void> confirmPassword(String password) {
    final email = _db.auth.currentUser?.email;
    if (email == null) return Future.error(const AppFailure('Zaloguj się ponownie.'));
    return _guard(() => _db.auth.signInWithPassword(email: email, password: password));
  }

  Future<void> sendPasswordReset(String email) {
    return _guard(() => _db.auth.resetPasswordForEmail(email.trim()));
  }

  Future<void> signOut() => _guard(() => _db.auth.signOut());

  Future<List<PanelRestaurant>> myRestaurants() {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>('panel_my_restaurants');
      return rows
          .map((e) => PanelRestaurant.fromJson(e as Map<String, dynamic>))
          .toList();
    });
  }

  // -------------------------------------------------------------
  // Rezerwacje
  // -------------------------------------------------------------

  Future<List<PanelReservation>> reservations({
    required String restaurantId,
    required DateTime from,
    required DateTime to,
  }) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_reservations',
        params: {
          'p_restaurant_id': restaurantId,
          'p_from': from.toUtc().toIso8601String(),
          'p_to': to.toUtc().toIso8601String(),
        },
      );
      return rows
          .map((e) => PanelReservation.fromJson(e as Map<String, dynamic>))
          .toList();
    });
  }

  Future<String> createReservation(String restaurantId, NewReservation r) {
    return _guard(
      () => _db.rpc<String>(
        'panel_create_reservation',
        params: {
          'p_restaurant_id': restaurantId,
          'p_starts_at': r.startsAt.toUtc().toIso8601String(),
          'p_party_size': r.partySize,
          'p_source': r.source.db,
          'p_guest_name': r.guestName,
          'p_guest_phone': r.guestPhone,
          'p_occasion': r.occasion?.name,
          'p_message': r.message,
          'p_staff_note': r.staffNote,
          'p_table_ids': r.tableIds,
          'p_duration_min': r.durationMinutes,
        },
      ),
    );
  }

  Future<void> setStatus(String reservationId, ReservationStatus status) {
    return _guard(
      () => _db.rpc<void>(
        'panel_set_reservation_status',
        params: {'p_reservation_id': reservationId, 'p_status': status.db},
      ),
    );
  }

  Future<void> moveReservation(String reservationId, List<String> tableIds) {
    return _guard(
      () => _db.rpc<void>(
        'panel_move_reservation',
        params: {'p_reservation_id': reservationId, 'p_table_ids': tableIds},
      ),
    );
  }

  Future<void> setStaffNote(String reservationId, String note) {
    return _guard(
      () => _db.rpc<void>(
        'panel_set_staff_note',
        params: {'p_reservation_id': reservationId, 'p_note': note},
      ),
    );
  }

  /// Wywołuje [onChange] przy każdej zmianie rezerwacji lokalu. Przy nowej rezerwacji
  /// dostaje jej wiersz, przy zmianie istniejącej null. [onStatus] mówi, czy połączenie
  /// działa. Zwraca funkcję, która kończy nasłuchiwanie.
  void Function() watchReservations(
    String restaurantId, {
    required void Function(Map<String, dynamic>? inserted) onChange,
    required void Function(LiveStatus status) onStatus,
  }) {
    // Każde połączenie ma własną nazwę: przy ponownym łączeniu stary kanał jeszcze się zamyka,
    // a nowy nie może trafić na jego nazwę.
    final channel = _db
        .channel('panel-rezerwacje-$restaurantId-${_channelSeq++}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'reservations',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'restaurant_id',
            value: restaurantId,
          ),
          callback: (payload) => onChange(
            payload.eventType == PostgresChangeEvent.insert ? payload.newRecord : null,
          ),
        )
        .subscribe((status, _) {
          onStatus(switch (status) {
            RealtimeSubscribeStatus.subscribed => LiveStatus.live,
            RealtimeSubscribeStatus.channelError ||
            RealtimeSubscribeStatus.timedOut ||
            RealtimeSubscribeStatus.closed => LiveStatus.offline,
          });
        });
    return () => unawaited(_db.removeChannel(channel));
  }

  // -------------------------------------------------------------
  // Plan sali
  // -------------------------------------------------------------

  Future<List<FloorZone>> zones(String restaurantId) {
    return _guard(() async {
      final rows = await _db
          .from('floor_zones')
          .select()
          .eq('restaurant_id', restaurantId)
          .order('position')
          .order('name');
      return rows.map(FloorZone.fromJson).toList();
    });
  }

  Future<List<DiningTable>> tables(String restaurantId) {
    return _guard(() async {
      final rows = await _db
          .from('dining_tables')
          .select()
          .eq('restaurant_id', restaurantId)
          .order('label');
      return rows.map(DiningTable.fromJson).toList();
    });
  }

  Future<List<FloorElement>> elements(String restaurantId) {
    return _guard(() async {
      final rows = await _db
          .from('floor_elements')
          .select()
          .eq('restaurant_id', restaurantId);
      return rows.map(FloorElement.fromJson).toList();
    });
  }

  Future<List<FloorWall>> walls(String restaurantId) {
    return _guard(() async {
      final rows = await _db.from('floor_walls').select().eq('restaurant_id', restaurantId).order('created_at');
      return rows.map(FloorWall.fromJson).toList();
    });
  }

  /// Zapisuje cały układ sali: najpierw usuwa, potem zmienia i dodaje.
  Future<void> saveFloor({
    required String restaurantId,
    required List<FloorZone> zones,
    required List<String> deletedZoneIds,
    required List<DiningTable> tables,
    required List<String> deletedTableIds,
    required List<FloorElement> elements,
    required List<String> deletedElementIds,
    List<FloorWall> walls = const [],
    List<String> deletedWallIds = const [],
  }) {
    return _guard(() async {
      if (deletedTableIds.isNotEmpty) {
        await _db.from('dining_tables').delete().inFilter('id', deletedTableIds);
      }
      if (deletedElementIds.isNotEmpty) {
        await _db.from('floor_elements').delete().inFilter('id', deletedElementIds);
      }
      if (deletedWallIds.isNotEmpty) {
        await _db.from('floor_walls').delete().inFilter('id', deletedWallIds);
      }
      final keptWalls = walls.where((w) => w.id != null).toList();
      final newWalls = walls.where((w) => w.id == null).toList();
      if (keptWalls.isNotEmpty) {
        await _db.from('floor_walls').upsert([for (final w in keptWalls) w.toJson(restaurantId)]);
      }
      if (newWalls.isNotEmpty) {
        await _db.from('floor_walls').insert([for (final w in newWalls) w.toJson(restaurantId)]);
      }

      final keptElements = elements.where((e) => e.id != null).toList();
      final newElements = elements.where((e) => e.id == null).toList();
      if (keptElements.isNotEmpty) {
        await _db
            .from('floor_elements')
            .upsert([for (final e in keptElements) e.toJson(restaurantId)]);
      }
      if (newElements.isNotEmpty) {
        await _db
            .from('floor_elements')
            .insert([for (final e in newElements) e.toJson(restaurantId)]);
      }

      for (var i = 0; i < zones.length; i++) {
        final z = zones[i];
        final row = {
          'restaurant_id': restaurantId,
          'name': z.name.trim(),
          'width_cm': z.widthCm,
          'height_cm': z.heightCm,
          'position': i,
          'plan_path': z.plan?.path,
          'plan_x_cm': z.plan?.xCm ?? 0,
          'plan_y_cm': z.plan?.yCm ?? 0,
          'plan_width_cm': z.plan?.widthCm,
          'plan_height_cm': z.plan?.heightCm,
          'plan_opacity': z.plan?.opacity ?? 0.5,
        };
        if (z.id == null) {
          await _db.from('floor_zones').insert(row);
        } else {
          await _db.from('floor_zones').update(row).eq('id', z.id!);
        }
      }

      final existing = tables.where((t) => t.id != null).toList();
      final added = tables.where((t) => t.id == null).toList();
      if (existing.isNotEmpty) {
        await _db
            .from('dining_tables')
            .upsert([for (final t in existing) t.toJson(restaurantId)]);
      }
      if (added.isNotEmpty) {
        await _db
            .from('dining_tables')
            .insert([for (final t in added) t.toJson(restaurantId)]);
      }

      if (deletedZoneIds.isNotEmpty) {
        await _db.from('floor_zones').delete().inFilter('id', deletedZoneIds);
      }
    });
  }

  // -------------------------------------------------------------
  // Lokal i godziny
  // -------------------------------------------------------------

  Future<RestaurantProfile> profile(String restaurantId) {
    return _guard(() async {
      final row = await _db
          .from('restaurants')
          .select(
            'id, name, cuisine, description, address, city, phone, slot_interval_min, max_party_size, price_level, logo_url, '
            'cover_url, '
            'deposit_min_party, deposit_per_person_grosze, '
            'schedule_period, schedule_deadline_dow, schedule_deadline_time, inventory_period, delivery_enabled, '
            'pickup_enabled, takeaway_cash, takeaway_card, delivery_platforms, takeaway_max_items, takeaway_max_per_item, '
            'delivery_fee_grosze, delivery_fee_tiers, delivery_min_grosze, delivery_area, day_close, '
            'opening_hours(weekday, opens, closes)',
          )
          .eq('id', restaurantId)
          .single();
      return RestaurantProfile.fromJson(row);
    });
  }

  Future<void> updateProfile(String restaurantId, Map<String, dynamic> fields) {
    return _guard(() async {
      final rows = await _db
          .from('restaurants')
          .update(fields)
          .eq('id', restaurantId)
          .select('id');
      if (rows.isEmpty) {
        throw const AppFailure('Nie masz uprawnień do zmiany danych lokalu.');
      }
    });
  }

  /// Dni wyjątkowe od dziś w przód.
  Future<List<OpeningException>> exceptions(String restaurantId) {
    return _guard(() async {
      final today = DateTime.now();
      final from =
          '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
      final rows = await _db
          .from('opening_exceptions')
          .select()
          .eq('restaurant_id', restaurantId)
          .gte('day', from)
          .order('day');
      return rows.map(OpeningException.fromJson).toList();
    });
  }

  Future<void> saveException(String restaurantId, OpeningException e) {
    return _guard(
      () => _db.from('opening_exceptions').upsert({
        'restaurant_id': restaurantId,
        'day': _dayOnly(e.day),
        'closed': e.closed,
        'opens': e.closed ? null : e.opens,
        'closes': e.closed ? null : e.closes,
        'note': (e.note == null || e.note!.trim().isEmpty) ? null : e.note!.trim(),
      }),
    );
  }

  Future<void> deleteException(String restaurantId, DateTime day) {
    return _guard(
      () => _db
          .from('opening_exceptions')
          .delete()
          .eq('restaurant_id', restaurantId)
          .eq('day', _dayOnly(day)),
    );
  }

  static String _dayOnly(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Odwołuje wskazane rezerwacje z podanym powodem. Zwraca, ile się udało.
  Future<int> cancelReservations(
    String restaurantId,
    List<String> ids, {
    String? reason,
  }) {
    return _guard(
      () => _db.rpc<int>(
        'panel_cancel_reservations',
        params: {'p_restaurant_id': restaurantId, 'p_ids': ids, 'p_reason': reason},
      ),
    );
  }

  /// Włącza albo wyłącza stolik. Zwraca liczbę nadchodzących rezerwacji na nim.
  Future<int> setTableActive(String tableId, bool active) {
    return _guard(
      () => _db.rpc<int>(
        'panel_set_table_active',
        params: {'p_table_id': tableId, 'p_active': active},
      ),
    );
  }

  /// Przenosi nadchodzące rezerwacje ze stolika na inne wolne stoliki.
  Future<({int moved, int failed})> reassignTable(String tableId) {
    return _guard(() async {
      final result = await _db.rpc<Map<String, dynamic>>(
        'panel_reassign_table',
        params: {'p_table_id': tableId},
      );
      return (
        moved: (result['moved'] as num).toInt(),
        failed: (result['failed'] as num).toInt(),
      );
    });
  }

  Future<void> setHours(String restaurantId, List<OpeningHours> hours) {
    return _guard(
      () => _db.rpc<void>(
        'panel_set_hours',
        params: {
          'p_restaurant_id': restaurantId,
          'p_hours': [for (final h in hours) h.toJson()],
        },
      ),
    );
  }

  // -------------------------------------------------------------
  // Menu
  // -------------------------------------------------------------

  Future<List<MenuSection>> menu(String restaurantId) {
    return _guard(() async {
      final rows = await _db
          .from('menu_sections')
          .select(
            'id, name, position, event_id, season_from, season_to, season_yearly, '
            'event:calendar_events(title, starts_at, ends_at), '
            'menu_items(id, section_id, name, description, price_grosze, allergens, position, '
            'variants, addons, vat_rate, available, show_in_kitchen, photo_url, '
            'menu_item_ingredients(item_id, amount, unit, inventory_items(name)))',
          )
          .eq('restaurant_id', restaurantId)
          .order('position');
      return rows.map(MenuSection.fromJson).toList();
    });
  }

  Future<void> addSection(String restaurantId, String name, int position) {
    return _guard(
      () => _db.from('menu_sections').insert({
        'restaurant_id': restaurantId,
        'name': name.trim(),
        'position': position,
      }),
    );
  }

  Future<void> renameSection(String sectionId, String name) {
    return _guard(
      () => _db
          .from('menu_sections')
          .update({'name': name.trim()})
          .eq('id', sectionId),
    );
  }

  /// Dział menu tylko na wydarzenie specjalne (null: zwykły dział).
  Future<void> setSectionEvent(String sectionId, String? eventId) {
    return _guard(() => _db.from('menu_sections').update({'event_id': eventId}).eq('id', sectionId));
  }

  /// Zapis działu: nowy (bez [id]) albo zmiana nazwy i tego, kiedy dział jest w menu (zawsze, w okresie [season]
  /// albo tylko na wydarzenie [eventId]; okres i wydarzenie nie idą razem, baza tego pilnuje).
  Future<void> saveSection({
    String? id,
    required String restaurantId,
    required String name,
    required int position,
    String? eventId,
    MenuSeason? season,
  }) {
    final when = {
      'event_id': season == null ? eventId : null,
      'season_from': season == null ? null : MenuSeason.dbDay(season.from),
      'season_to': season == null ? null : MenuSeason.dbDay(season.to),
      'season_yearly': season?.yearly ?? false,
    };
    return _guard(() async {
      if (id == null) {
        await _db.from('menu_sections').insert({
          'restaurant_id': restaurantId,
          'name': name.trim(),
          'position': position,
          ...when,
        });
      } else {
        await _db.from('menu_sections').update({'name': name.trim(), ...when}).eq('id', id);
      }
    });
  }

  /// Menu na wydarzenie z okna wydarzenia (0088): [sectionIds] to działy przypięte do wydarzenia (pozostałe
  /// zostają odpięte), [newNames] zakłada puste działy od razu przypięte.
  Future<void> setEventMenu(String eventId, {required List<String> sectionIds, List<String> newNames = const []}) {
    return _guard(
      () => _db.rpc<void>(
        'panel_set_event_menu',
        params: {'p_event_id': eventId, 'p_section_ids': sectionIds, 'p_new_names': newNames},
      ),
    );
  }

  // Kalendarz (0080).

  /// Wydarzenia, które trwają choć chwilę w [from, to).
  Future<List<CalendarEvent>> calendarEvents(String restaurantId, DateTime from, DateTime to) {
    return _guard(() async {
      final rows = await _db
          .from('calendar_events')
          .select('id, kind, title, description, starts_at, ends_at, all_day, color, created_by_name')
          .eq('restaurant_id', restaurantId)
          .lt('starts_at', to.toUtc().toIso8601String())
          .gt('ends_at', from.toUtc().toIso8601String())
          .order('starts_at');
      return rows.map(CalendarEvent.fromJson).toList();
    });
  }

  /// Zapis wydarzenia (nowe albo zmiana). Zwraca jego numer.
  Future<String> saveCalendarEvent(String restaurantId, CalendarEvent e, {String? memberId}) {
    return _guard(() async {
      final id = await _db.rpc<dynamic>('panel_save_calendar_event', params: {
        'p_restaurant_id': restaurantId,
        'p_id': e.id,
        'p_kind': e.kind.db,
        'p_title': e.title,
        'p_description': e.description,
        'p_starts_at': e.startsAt.toUtc().toIso8601String(),
        'p_ends_at': e.endsAt.toUtc().toIso8601String(),
        'p_all_day': e.allDay,
        'p_color': e.color.db,
        'p_member_id': memberId,
      });
      return id as String;
    });
  }

  Future<void> deleteCalendarEvent(String id) {
    return _guard(() => _db.rpc<void>('panel_delete_calendar_event', params: {'p_id': id}));
  }

  Future<void> deleteSection(String sectionId) {
    return _guard(() => _db.from('menu_sections').delete().eq('id', sectionId));
  }

  /// Zapisuje nową kolejność sekcji albo pozycji.
  Future<void> reorder(String table, List<String> ids) {
    return _guard(() async {
      for (var i = 0; i < ids.length; i++) {
        await _db.from(table).update({'position': i}).eq('id', ids[i]);
      }
    });
  }

  /// Zapisuje pozycję menu i zwraca jej numer (także nowej).
  Future<String> saveItem({
    String? id,
    required String sectionId,
    required String name,
    String? description,
    required int priceGrosze,
    required List<String> allergens,
    required int position,
    List<MenuOption> variants = const [],
    List<MenuOption> addons = const [],
    int vatRate = 8,
    bool available = true,
    bool showInKitchen = true,
  }) {
    final row = {
      'section_id': sectionId,
      'name': name.trim(),
      'description': (description?.trim().isEmpty ?? true) ? null : description!.trim(),
      'price_grosze': priceGrosze,
      'allergens': allergens,
      'position': position,
      'variants': [for (final v in variants) v.toJson()],
      'addons': [for (final a in addons) a.toJson()],
      'vat_rate': vatRate,
      'available': available,
      'show_in_kitchen': showInKitchen,
    };
    return _guard(() async {
      if (id != null) {
        await _db.from('menu_items').update(row).eq('id', id);
        return id;
      }
      final created = await _db.from('menu_items').insert(row).select('id').single();
      return created['id'] as String;
    });
  }

  /// Receptura dania: cała lista składników naraz.
  Future<void> setMenuItemIngredients(String menuItemId, List<RecipeLine> lines) {
    return _guard(
      () => _db.rpc<void>('panel_set_menu_item_ingredients', params: {
        'p_menu_item_id': menuItemId,
        'p_lines': [for (final l in lines) l.toJson()],
      }),
    );
  }

  Future<void> deleteItem(String itemId) {
    return _guard(() => _db.from('menu_items').delete().eq('id', itemId));
  }

  /// Kopia pozycji menu pod nazwą [name] („Pizza (1)”), w tej samej sekcji zaraz pod oryginałem: te same
  /// warianty, dodatki, alergeny, VAT, dostępność, kuchnia, zdjęcie (ten sam plik) i receptura. [sectionItems]:
  /// pozycje sekcji w obecnej kolejności. Zwraca numer kopii.
  Future<String> duplicateItem(MenuItem item, {required String name, required List<MenuItem> sectionItems}) {
    return _guard(() async {
      final order = [for (final i in sectionItems) i.id];
      final at = order.indexOf(item.id) + 1;
      final created = await _db.from('menu_items').insert({
        'section_id': item.sectionId,
        'name': name,
        'description': item.description,
        'price_grosze': item.priceGrosze,
        'allergens': item.allergens,
        'position': at,
        'variants': [for (final v in item.variants) v.toJson()],
        'addons': [for (final a in item.addons) a.toJson()],
        'vat_rate': item.vatRate,
        'available': item.available,
        'show_in_kitchen': item.showInKitchen,
        'photo_url': item.photoUrl,
      }).select('id').single();
      final id = created['id'] as String;
      if (item.ingredients.isNotEmpty) {
        await _db.rpc<void>('panel_set_menu_item_ingredients', params: {
          'p_menu_item_id': id,
          'p_lines': [for (final l in item.ingredients) l.toJson()],
        });
      }
      // Pozycje pod oryginałem schodzą o jedno miejsce; zapis tylko tych, które się zmieniły.
      order.insert(at, id);
      final positions = {for (final i in sectionItems) i.id: i.position, id: at};
      for (var i = 0; i < order.length; i++) {
        if (positions[order[i]] != i) await _db.from('menu_items').update({'position': i}).eq('id', order[i]);
      }
      return id;
    });
  }

  /// „Skończyło się”: może to zrobić także kelner i kuchnia, nie tylko kierownik.
  Future<void> setItemAvailable(String itemId, bool available) {
    return _guard(
      () => _db.rpc<void>(
        'panel_set_menu_item_available',
        params: {'p_item_id': itemId, 'p_available': available},
      ),
    );
  }

  // -------------------------------------------------------------
  // Zamówienia
  // -------------------------------------------------------------

  /// Uprawnienia zalogowanego konta w lokalu, np. {'orders', 'floor'}.
  Future<Set<String>> myPermissions(String restaurantId) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_my_permissions',
        params: {'p_restaurant_id': restaurantId},
      );
      return {for (final e in rows) e.toString()};
    });
  }

  /// Otwarte rachunki lokalu razem z pozycjami.
  Future<List<PanelOrder>> openOrders(String restaurantId) {
    return _guard(() async {
      final rows = await _db
          .from('orders')
          .select('id, table_id, reservation_id, note, opened_at, guests, guests_skipped, order_items(*)')
          .eq('restaurant_id', restaurantId)
          .eq('kind', 'dine_in')
          .eq('status', 'open')
          .order('opened_at');
      return rows.map(PanelOrder.fromJson).toList();
    });
  }

  /// Wywołuje [onChange] przy każdej zmianie rachunków i ich pozycji w lokalu.
  void Function() watchOrders(
    String restaurantId, {
    required void Function() onChange,
    required void Function(LiveStatus status) onStatus,
  }) {
    final filter = PostgresChangeFilter(
      type: PostgresChangeFilterType.eq,
      column: 'restaurant_id',
      value: restaurantId,
    );
    final channel = _db
        .channel('panel-zamowienia-$restaurantId-${_channelSeq++}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'orders',
          filter: filter,
          callback: (_) => onChange(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'order_items',
          filter: filter,
          callback: (_) => onChange(),
        )
        .subscribe((status, _) {
          onStatus(switch (status) {
            RealtimeSubscribeStatus.subscribed => LiveStatus.live,
            RealtimeSubscribeStatus.channelError ||
            RealtimeSubscribeStatus.timedOut ||
            RealtimeSubscribeStatus.closed => LiveStatus.offline,
          });
        });
    return () => unawaited(_db.removeChannel(channel));
  }

  // -------------------------------------------------------------
  // Dostawy i odbiór osobisty
  // -------------------------------------------------------------

  /// Zamówienia na wynos: aktywne i zakończone od [since].
  Future<List<TakeawayOrder>> takeawayOrders(String restaurantId, {required DateTime since}) {
    return _guard(() async {
      final rows = await _db
          .from('orders')
          .select(
            _takeawayColumns,
          )
          .eq('restaurant_id', restaurantId)
          .neq('kind', 'dine_in')
          // Szkice z panelu są w Zamówieniach, a zamówienia czekające na płatność kartą jeszcze nie istnieją.
          .not('fulfillment', 'in', '(awaiting_payment,draft)')
          .or('closed_at.is.null,closed_at.gte.${since.toUtc().toIso8601String()}')
          .order('opened_at');
      return rows.map(TakeawayOrder.fromJson).toList();
    });
  }

  static const _takeawayColumns =
      'id, kind, number, fulfillment, opened_at, closed_at, customer_name, customer_company, customer_nip, '
      'customer_phone, delivery_address, address_street, address_house, address_city, delivery_note, staff_note, '
      'address_note, '
      'delivery_fee_grosze, payment_choice, payment_status, payment_test, promised_at, accepted_at, picked_up_at, '
      'discount_grosze, discount_label, '
      'scheduled_for, kitchen_at, ready_at, delivered_at, courier_returned_at, editing_since, '
      'courier_member, reject_reason, course_id, guest_id, courier:staff_members!orders_courier_member_fkey(name), '
      'problem_at, delivery_problems(id, reason, note, created_at, resolved_at, '
      'member:staff_members!delivery_problems_member_id_fkey(name)), '
      'order_items(*)';

  /// Szkice zamówień na wynos przyjmowanych w panelu: dane klienta są, dania się dokłada.
  Future<List<TakeawayOrder>> takeawayDrafts(String restaurantId) {
    return _guard(() async {
      final rows = await _db
          .from('orders')
          .select(_takeawayColumns)
          .eq('restaurant_id', restaurantId)
          .eq('fulfillment', 'draft')
          .eq('status', 'open')
          .order('opened_at');
      return rows.map(TakeawayOrder.fromJson).toList();
    });
  }

  /// Nowe zamówienie na dostawę albo odbiór z panelu (szkic). Zwraca jego numer w bazie.
  Future<String> createTakeaway(String restaurantId, OrderKind kind, TakeawayCustomer customer, {String? memberId}) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>('panel_takeaway_create', params: {
        'p_restaurant_id': restaurantId,
        'p_kind': kind.db,
        'p_customer': customer.toJson(),
        'p_member_id': memberId,
      });
      return json['id'] as String;
    });
  }

  Future<void> updateTakeaway(String orderId, TakeawayCustomer customer, {String? memberId}) {
    return _guard(
      () => _db.rpc<void>('panel_takeaway_update', params: {
        'p_order_id': orderId,
        'p_customer': customer.toJson(),
        'p_member_id': memberId,
      }),
    );
  }

  /// „Przyjmij”: szkic idzie na kuchnię i do Dostaw z czasem przygotowania.
  Future<void> submitTakeaway(String orderId, int minutes, {String? memberId}) {
    return _guard(
      () => _db.rpc<void>('panel_takeaway_submit', params: {
        'p_order_id': orderId,
        'p_minutes': minutes,
        'p_member_id': memberId,
      }),
    );
  }

  Future<void> discardTakeaway(String orderId) {
    return _guard(() => _db.rpc<void>('panel_takeaway_discard', params: {'p_order_id': orderId}));
  }

  /// Zamyka dostawę albo odbiór jako dostarczone i opłacone w dowolnym etapie (Niezamknięte zamówienia).
  /// [method] liczy się przy gotówce i karcie przy odbiorze, reszta wynika z zamówienia.
  Future<void> finishTakeaway(String orderId, PaymentMethod method, {String? memberId}) => _guard(
    () => _db.rpc<void>('panel_takeaway_finish', params: {
      'p_order_id': orderId,
      'p_method': method.db,
      'p_member_id': memberId,
    }),
  );

  /// Anuluje dostawę albo odbiór w dowolnym etapie, także w drodze i szkic (Niezamknięte zamówienia).
  Future<void> cancelTakeaway(String orderId, {String? reason, String? memberId}) => _guard(
    () => _db.rpc<void>('panel_takeaway_cancel', params: {
      'p_order_id': orderId,
      'p_reason': reason,
      'p_member_id': memberId,
    }),
  );

  /// Wcześniejsze zamówienia klienta po numerze telefonu.
  Future<CustomerLookup> customerLookup(String restaurantId, String phone) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>(
        'panel_customer_lookup',
        params: {'p_restaurant_id': restaurantId, 'p_phone': phone},
      );
      return CustomerLookup.fromJson(json);
    });
  }

  /// Wycena dostawy pod położenie adresu (0108): odległość od lokalu w linii prostej i opłata ze stref.
  Future<DeliveryQuote> deliveryQuote(String restaurantId, double lat, double lng) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>(
        'delivery_quote',
        params: {'p_restaurant_id': restaurantId, 'p_lat': lat, 'p_lng': lng},
      );
      return DeliveryQuote.fromJson(json);
    });
  }

  Future<List<Courier>> couriers(String restaurantId) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>('panel_couriers', params: {'p_restaurant_id': restaurantId});
      return [for (final r in rows) Courier.fromJson(r as Map<String, dynamic>)];
    });
  }

  Future<void> acceptTakeaway(String orderId, int minutes, {String? memberId}) => _guard(
    () => _db.rpc<void>('panel_takeaway_accept', params: {
      'p_order_id': orderId,
      'p_minutes': minutes,
      'p_member_id': memberId,
    }),
  );

  Future<void> rejectTakeaway(String orderId, {String? reason, String? memberId}) => _guard(
    () => _db.rpc<void>('panel_takeaway_reject', params: {
      'p_order_id': orderId,
      'p_reason': reason,
      'p_member_id': memberId,
    }),
  );

  /// Kierowca wrócił do lokalu: zamyka jego dostarczone dostawy i wraca do kolejki (0102). Zwraca, ile zamknięto.
  Future<int> courierReturned(String orderId, {String? memberId}) => _guard(
    () => _db.rpc<int>('panel_courier_returned', params: {'p_order_id': orderId, 'p_member_id': memberId}),
  );

  /// Problem zgłoszony przez kierowcę rozwiązany w lokalu (0109).
  Future<void> resolveDeliveryProblem(String orderId, {String? memberId}) => _guard(
    () => _db.rpc<void>('panel_delivery_problem_resolve', params: {'p_order_id': orderId, 'p_member_id': memberId}),
  );

  /// „Edytuj” kurs gotowy albo w drodze (do 5 minut od „Gotowe”): wraca do przygotowania (0102).
  Future<void> editCourse(String orderId, {String? memberId}) => _guard(
    () => _db.rpc<void>('panel_takeaway_edit', params: {'p_order_id': orderId, 'p_member_id': memberId}),
  );

  Future<void> takeawayReady(String orderId) =>
      _guard(() => _db.rpc<void>('panel_takeaway_ready', params: {'p_order_id': orderId}));

  Future<void> takeawayHanded(String orderId, {String? memberId}) => _guard(
    () => _db.rpc<void>('panel_takeaway_handed', params: {'p_order_id': orderId, 'p_member_id': memberId}),
  );

  /// Ręczny przydział dostawcy. Null: kurs wraca do kolejki.
  Future<void> assignCourier(String orderId, String? courierId) => _guard(
    () => _db.rpc<void>('panel_takeaway_assign', params: {'p_order_id': orderId, 'p_courier': courierId}),
  );

  /// Łączy dostawy w jeden kurs jednego dostawcy. Bez [courierId]: dostawca, który ma już któreś z nich,
  /// albo pierwszy wolny z kolejki.
  Future<void> mergeCourse(List<String> orderIds, {String? courierId, String? memberId}) => _guard(
    () => _db.rpc<dynamic>('panel_takeaway_merge', params: {
      'p_order_ids': orderIds,
      'p_courier': courierId,
      'p_member_id': memberId,
    }),
  );

  /// Mapa dostawców (0087): lokal z położeniem, dostawcy na zmianie i dostawy w toku.
  Future<DeliveryMap> deliveryMap(String restaurantId) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>(
        'panel_delivery_map',
        params: {'p_restaurant_id': restaurantId},
      );
      return DeliveryMap.fromJson(json);
    });
  }

  /// Dostawcy z trasą z telefonu albo dostawami w dniu lokalu (historia tras, 0097).
  Future<List<CourierDay>> courierDays(String restaurantId, DateTime day) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_courier_days',
        params: {'p_restaurant_id': restaurantId, 'p_day': _dateOnly(day)},
      );
      return [for (final r in rows.cast<Map<String, dynamic>>()) CourierDay.fromJson(r)];
    });
  }

  /// Trasa dostawcy w dniu lokalu: punkty z telefonu i jego dostawy (0097).
  Future<CourierTrack> courierHistory(String restaurantId, String memberId, DateTime day) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>(
        'panel_courier_history',
        params: {'p_restaurant_id': restaurantId, 'p_member_id': memberId, 'p_day': _dateOnly(day)},
      );
      return CourierTrack.fromJson(json);
    });
  }

  /// Wyjmuje dostawę z kursu; wraca do kolejki dostawców.
  Future<void> splitCourse(String orderId, {String? memberId}) => _guard(
    () => _db.rpc<void>('panel_takeaway_split', params: {'p_order_id': orderId, 'p_member_id': memberId}),
  );

  /// Bileciki na ekran kuchni: pozycje wysłane w ostatnich godzinach z otwartych rachunków.
  Future<List<KitchenTicket>> kitchenTickets(String restaurantId) {
    return _guard(() async {
      final rows = await _db
          .from('order_items')
          .select('*, menu_items(show_in_kitchen), member:staff_members(name), orders!inner(table_id, status, kind, number, delivery_address, customer_name, customer_company, delivery_note, staff_note, scheduled_for, opener:staff_members!opened_by_member(name))')
          .eq('restaurant_id', restaurantId)
          .inFilter('status', ['sent', 'ready', 'cancelled'])
          .eq('orders.status', 'open')
          .gte('sent_at', DateTime.now().subtract(const Duration(hours: 12)).toUtc().toIso8601String())
          .order('sent_at');
      // Dzisiejsze zamówienia na wynos z telefonem: kuchnia oznacza duplikaty (ten sam numer tego samego dnia).
      final now = DateTime.now();
      final today = await _db
          .from('orders')
          .select('id, number, customer_phone, opened_at')
          .eq('restaurant_id', restaurantId)
          .neq('kind', 'dine_in')
          .not('customer_phone', 'is', null)
          .not('fulfillment', 'in', '(draft,awaiting_payment,rejected,cancelled)')
          .gte('opened_at', DateTime(now.year, now.month, now.day).toUtc().toIso8601String());
      return KitchenTicket.fromRows(rows, today: today);
    });
  }

  /// Dane właściciela lokalu, tylko do odczytu (kierownik i właściciel; inni dostają puste). Zmiana w Table Dev.
  Future<OwnerDetails> ownerDetails(String restaurantId) {
    return _guard(() async {
      final row = await _db
          .from('restaurant_owner_details')
          .select()
          .eq('restaurant_id', restaurantId)
          .maybeSingle();
      return OwnerDetails.fromJson(row);
    });
  }

  /// Pojazdy floty lokalu, najpierw aktywne.
  Future<List<Vehicle>> vehicles(String restaurantId) {
    return _guard(() async {
      final rows = await _db
          .from('vehicles')
          .select()
          .eq('restaurant_id', restaurantId)
          .order('active', ascending: false)
          .order('created_at');
      return rows.map(Vehicle.fromJson).toList();
    });
  }

  /// Dodaje pojazd ([id] null) albo zmienia istniejący.
  Future<void> saveVehicle({
    required String restaurantId,
    String? id,
    required VehicleKind kind,
    required String name,
    String? plate,
    String? vin,
    String? memberId,
    String? note,
    bool active = true,
  }) {
    return _guard(
      () => _db.rpc<String>('panel_save_vehicle', params: {
        'p_vin': vin,
        'p_restaurant_id': restaurantId,
        'p_id': id,
        'p_kind': kind.db,
        'p_name': name,
        'p_plate': plate,
        'p_member_id': memberId,
        'p_note': note,
        'p_active': active,
      }),
    );
  }

  /// Zdarzenia lokalu od [from] do [to] (Logi).
  Future<List<ActivityEvent>> activity(String restaurantId, DateTime from, DateTime to) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>('panel_activity', params: {
        'p_restaurant_id': restaurantId,
        'p_from': from.toUtc().toIso8601String(),
        'p_to': to.toUtc().toIso8601String(),
      });
      return [for (final r in rows) ActivityEvent.fromJson(r as Map<String, dynamic>)];
    });
  }

  /// Wszystko do Time Machine z przedziału [from]–[to] (zwykle doby), stan w chwili liczy panel.
  Future<TimeMachineDay> timeMachineDay(String restaurantId, DateTime from, DateTime to) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>(
        'panel_time_machine_day',
        params: {
          'p_restaurant_id': restaurantId,
          'p_from': from.toUtc().toIso8601String(),
          'p_to': to.toUtc().toIso8601String(),
        },
      );
      return TimeMachineDay.fromJson(json);
    });
  }

  /// Ocena ryzyka zamówień z aplikacji od [from] (analiza oszustw).
  Future<List<OrderRisk>> orderRisks(String restaurantId, DateTime from) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_order_risks',
        params: {'p_restaurant_id': restaurantId, 'p_from': from.toUtc().toIso8601String()},
      );
      return [for (final r in rows) OrderRisk.fromJson(r as Map<String, dynamic>)];
    });
  }

  /// Sprawdza IP zamówienia w ipinfo.io (funkcja Edge fraud-ip). Zwraca ok, skip, no_token albo ipinfo_error.
  Future<String> checkOrderIp(String orderId) {
    return _guard(() async {
      final res = await _db.functions.invoke('fraud-ip', body: {'order_id': orderId});
      final data = res.data;
      return data is Map ? '${data['status'] ?? data['error'] ?? ''}' : '';
    });
  }

  /// Auta dostawców w dniach od [from] do [to].
  Future<List<VehicleDay>> vehicleDays(String restaurantId, DateTime from, DateTime to) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_vehicle_days',
        params: {'p_restaurant_id': restaurantId, 'p_from': _dateOnly(from), 'p_to': _dateOnly(to)},
      );
      return [for (final r in rows) VehicleDay.fromJson(r as Map<String, dynamic>)];
    });
  }

  /// Zamówienia z dostawą z kursów dostawców w dniach lokalu od [from] do [to] (Rozliczenia dostawców, 0090).
  Future<List<SettlementOrder>> courierSettlements(String restaurantId, DateTime from, DateTime to) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_courier_settlements',
        params: {'p_restaurant_id': restaurantId, 'p_from': _dateOnly(from), 'p_to': _dateOnly(to)},
      );
      return [for (final r in rows) SettlementOrder.fromJson(r as Map<String, dynamic>)];
    });
  }

  /// Auto dostawcy na dzień. [vehicleId] null: bez auta.
  Future<void> setVehicleDay(String restaurantId, DateTime day, String memberId, String? vehicleId, {String? editorId}) {
    return _guard(
      () => _db.rpc<void>('panel_set_vehicle_day', params: {
        'p_restaurant_id': restaurantId,
        'p_day': _dateOnly(day),
        'p_member_id': memberId,
        'p_vehicle_id': vehicleId,
        'p_editor_id': editorId,
      }),
    );
  }

  /// Kontrole auta (przebieg i zdjęcia) od najnowszej. [vehicleId] null: wszystkie auta.
  Future<List<VehicleCheck>> vehicleChecks(String restaurantId, String? vehicleId, DateTime from, DateTime to) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>('panel_vehicle_checks', params: {
        'p_restaurant_id': restaurantId,
        'p_vehicle_id': vehicleId,
        'p_from': _dateOnly(from),
        'p_to': _dateOnly(to),
      });
      return [for (final r in rows) VehicleCheck.fromJson(r as Map<String, dynamic>)];
    });
  }

  /// Podpisane adresy zdjęć aut (ważne godzinę).
  Future<Map<String, String>> vehiclePhotoUrls(List<String> paths) {
    return _guard(() async {
      if (paths.isEmpty) return const <String, String>{};
      final signed = await _db.storage.from('vehicle-photos').createSignedUrlsResult(paths, 3600);
      return {
        for (final s in signed)
          if (s case SignedUrlSuccess(:final path, :final signedUrl)) path: signedUrl,
      };
    });
  }

  Future<void> deleteVehicle(String id) {
    return _guard(() => _db.rpc<void>('panel_delete_vehicle', params: {'p_id': id}));
  }

  /// Baza klientów: goście z rezerwacji i zamówień na wynos, ostatnio widziani pierwsi.
  Future<List<Customer>> customers(String restaurantId) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>('panel_customers', params: {'p_restaurant_id': restaurantId});
      return [for (final r in rows) Customer.fromJson(r as Map<String, dynamic>)];
    });
  }

  /// Statystyki zespołu za miesiąc kalendarzowy [month].
  /// Parametry okresu statystyk zespołu: od północy, ostatnie dni albo bieżący miesiąc.
  static Map<String, dynamic> _teamPeriod(TeamPeriod period, DateTime? dayStart) {
    final now = DateTime.now();
    return switch (period) {
      TeamPeriod.today => {
        'p_from': (dayStart ?? businessDayStart(businessDayOf(now, Duration.zero), Duration.zero)).toUtc().toIso8601String(),
      },
      TeamPeriod.week => {'p_days': 7},
      TeamPeriod.twoWeeks => {'p_days': 14},
      TeamPeriod.month => {'p_month': _isoDay(monthStart(now))},
    };
  }

  /// [dayStart]: początek bieżącego dnia lokalu (okres „Dzisiaj”).
  Future<List<TeamStat>> teamStats(String restaurantId, TeamPeriod period, {DateTime? dayStart}) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_team_stats',
        params: {'p_restaurant_id': restaurantId, ..._teamPeriod(period, dayStart)},
      );
      return [for (final r in rows) TeamStat.fromJson(r as Map<String, dynamic>)];
    });
  }

  Future<TeamSummary> teamSummary(String restaurantId, TeamPeriod period, {DateTime? dayStart}) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>(
        'panel_team_summary',
        params: {'p_restaurant_id': restaurantId, ..._teamPeriod(period, dayStart)},
      );
      return TeamSummary.fromJson(json);
    });
  }

  /// Ekran „Kompletowanie”: pozycje z otwartych rachunków, które są na kuchni albo już gotowe.
  Future<List<ServingTicket>> servingTickets(String restaurantId) {
    return _guard(() async {
      final rows = await _db
          .from('order_items')
          .select(
            '*, member:staff_members(name), '
            'orders!inner(table_id, status, kind, number, fulfillment, promised_at, payment_choice, '
            'opener:staff_members!opened_by_member(name))',
          )
          .eq('restaurant_id', restaurantId)
          // Wydane też: karta pokazuje je wykreślone, dopóki reszta czeka.
          .inFilter('status', ['sent', 'ready', 'served'])
          .eq('orders.status', 'open')
          .gte('sent_at', DateTime.now().subtract(const Duration(hours: 12)).toUtc().toIso8601String())
          // Zamówienia na godzinę dopiero, gdy weszły do kuchni.
          .lte('sent_at', DateTime.now().toUtc().toIso8601String())
          .order('sent_at');
      return ServingTicket.fromRows(rows);
    });
  }

  /// Gotowe pozycje zaniesione gościom (ready → served). [undo] cofa pomyłkę.
  Future<int> serveItems(List<String> ids, {bool undo = false}) {
    return _guard(
      () => _db.rpc<int>('panel_serve_items', params: {'p_item_ids': ids, 'p_undo': undo}),
    );
  }

  /// Progi czasu na ekranie kuchni.
  Future<KitchenConfig> kitchenConfig(String restaurantId) {
    return _guard(() async {
      final row = await _db
          .from('restaurants')
          .select('kitchen_warn_minutes, kitchen_late_minutes, kitchen_lead_pickup_min, kitchen_lead_delivery_min')
          .eq('id', restaurantId)
          .single();
      return KitchenConfig.fromJson(row);
    });
  }

  /// Zapisuje progi czasu i pozycje menu ukryte przed kuchnią.
  Future<void> setKitchenConfig({
    required String restaurantId,
    required int warnMinutes,
    required int lateMinutes,
    required List<String> hiddenItemIds,
    int? leadPickup,
    int? leadDelivery,
  }) {
    return _guard(
      () => _db.rpc<void>(
        'panel_set_kitchen_config',
        params: {
          'p_restaurant_id': restaurantId,
          'p_warn_minutes': warnMinutes,
          'p_late_minutes': lateMinutes,
          'p_hidden_items': hiddenItemIds,
          'p_lead_pickup': leadPickup,
          'p_lead_delivery': leadDelivery,
        },
      ),
    );
  }

  /// Średni czas przygotowania zamówień: dziś i w ostatniej godzinie.
  Future<KitchenStats> kitchenStats(String restaurantId) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>?>(
        'panel_kitchen_stats',
        params: {'p_restaurant_id': restaurantId},
      );
      return KitchenStats.fromJson(json);
    });
  }

  /// Sprzedaż z ostatnich [days] dni, tylko z wybranych rodzajów zamówień i od wybranych osób (puste: wszystko).
  Future<SalesStats> salesStats(
    String restaurantId,
    int days, {
    List<String> kinds = const [],
    List<String> members = const [],
  }) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>(
        'panel_sales_stats',
        params: {
          'p_restaurant_id': restaurantId,
          'p_days': days,
          if (kinds.isNotEmpty) 'p_kinds': kinds,
          if (members.isNotEmpty) 'p_members': members,
        },
      );
      return SalesStats.fromJson(json);
    });
  }

  // -------------------------------------------------------------
  // Czas pracy i logowanie pracowników kodem QR
  // -------------------------------------------------------------

  /// Nowy kod QR do zeskanowania aplikacją Table for employees.
  /// Kod QR do zeskanowania aplikacją: zaczyna zmianę i loguje, a z [endShiftOf] kończy zmianę tej osoby
  /// (zeskanować go może tylko ona).
  Future<String> newLoginToken(String restaurantId, {String? endShiftOf}) {
    return _guard(
      () => _db.rpc<String>('panel_new_login_token', params: {
        'p_restaurant_id': restaurantId,
        'p_purpose': endShiftOf == null ? 'login' : 'end_shift',
        'p_member_id': endShiftOf,
      }),
    );
  }

  /// Logowanie pracownika w panelu czterocyfrowym kodem. Zaczyna jego zmianę.
  Future<ActingMember> memberLogin({required String restaurantId, required String code}) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>(
        'panel_member_login',
        params: {'p_restaurant_id': restaurantId, 'p_code': code},
      );
      if (json['error'] case final String problem) throw AppFailure(problem);
      return ActingMember.fromJson(json);
    });
  }

  /// „Zakończ zmianę” czterocyfrowym kodem pracownika [memberId] (kod innej osoby nie zadziała).
  /// Zwraca pracownika z godzinami zakończonej zmiany.
  Future<ActingMember> memberEndShift({required String restaurantId, required String code, String? memberId}) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>(
        'panel_member_end_shift',
        params: {'p_restaurant_id': restaurantId, 'p_code': code, 'p_member_id': memberId},
      );
      if (json['error'] case final String problem) throw AppFailure(problem);
      return ActingMember.fromJson(json);
    });
  }

  // -------------------------------------------------------------
  // Kody pracowników, grafik i statystyki pracownika
  // -------------------------------------------------------------

  /// Czterocyfrowe kody pracowników lokalu według numeru pracownika (uprawnienie „Kody pracowników”).
  Future<Map<String, String>> staffCodes(String restaurantId) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_staff_codes',
        params: {'p_restaurant_id': restaurantId},
      );
      return {
        for (final r in rows.cast<Map<String, dynamic>>()) r['member_id'] as String: r['code'] as String,
      };
    });
  }

  /// Nowy kod pracownika: wpisany (4 cyfry) albo wylosowany (puste). Stary przestaje działać.
  Future<String> setStaffCode(String memberId, {String? code}) {
    return _guard(
      () => _db.rpc<String>('panel_set_staff_code', params: {'p_member_id': memberId, 'p_code': code}),
    );
  }

  Future<List<PlannedShift>> plannedShifts(String restaurantId, {required DateTime from, required DateTime to}) {
    return _guard(() async {
      final rows = await _db
          .from('staff_schedule')
          .select()
          .eq('restaurant_id', restaurantId)
          .gte('day', _isoDay(from))
          .lt('day', _isoDay(to))
          .order('day')
          .order('starts');
      return rows.map(PlannedShift.fromJson).toList();
    });
  }

  /// Zmiany w tabeli lokalu na żywo (grafik, zmiany pracowników): [onChange] przy każdej zmianie,
  /// [onLive] z tym, czy kanał działa (false po zerwaniu połączenia).
  void Function() watchTable(
    String table,
    String restaurantId, {
    required void Function() onChange,
    required void Function(bool live) onLive,
  }) {
    final channel = _db
        .channel('panel-$table-$restaurantId-${_channelSeq++}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: table,
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'restaurant_id',
            value: restaurantId,
          ),
          callback: (_) => onChange(),
        )
        .subscribe((status, _) => onLive(status == RealtimeSubscribeStatus.subscribed));
    return () => unawaited(_db.removeChannel(channel));
  }

  /// Przełożony wpisuje godziny sam. Wpis jest od razu przyjęty.
  Future<void> addHours({
    required String memberId,
    required DateTime day,
    required String starts,
    required String ends,
    String? answer,
  }) {
    return _guard(
      () => _db.rpc<void>('panel_add_hours', params: {
        'p_member_id': memberId,
        'p_day': _isoDay(day),
        'p_starts': starts,
        'p_ends': ends,
        'p_answer': answer,
      }),
    );
  }

  /// Decyzja o zgłoszeniu pracownika: przyjęcie (także ze zmienionymi godzinami) albo odrzucenie.
  Future<void> decideHours(String id, {required bool accept, String? starts, String? ends, String? answer}) {
    return _guard(
      () => _db.rpc<void>('panel_decide_hours', params: {
        'p_id': id,
        'p_accept': accept,
        'p_starts': starts,
        'p_ends': ends,
        'p_answer': answer,
      }),
    );
  }

  Future<void> deleteHours(String id) {
    return _guard(() => _db.rpc<void>('panel_delete_hours', params: {'p_id': id}));
  }

  /// Zapis zmian z trybu edycji grafiku naraz (wszystkie albo żadna). Zwraca liczbę zapisanych zmian.
  Future<int> saveSchedule(String restaurantId, List<ScheduleChange> changes) {
    return _guard(() async {
      final n = await _db.rpc<dynamic>('panel_save_schedule', params: {
        'p_restaurant_id': restaurantId,
        'p_changes': [for (final c in changes) c.toJson()],
      });
      return n is num ? n.toInt() : changes.length;
    });
  }

  // ---------------------------------------------------------------
  // Inwentaryzacja
  // ---------------------------------------------------------------

  Future<List<InventoryItem>> inventoryItems(String restaurantId) {
    return _guard(() async {
      final rows = await _db
          .from('inventory_items')
          .select('id, name, unit, capacity, sort, location, pack_name, container_id, deposit_grosze, reorder_at')
          .eq('restaurant_id', restaurantId)
          .isFilter('deleted_at', null)
          .order('sort')
          .order('name');
      return rows.map(InventoryItem.fromJson).toList();
    });
  }

  /// Nowy składnik (bez [id]) albo zmiana istniejącego. Zwraca numer składnika.
  Future<String> saveInventoryItem(
    String restaurantId, {
    String? id,
    required String name,
    required InventoryUnit unit,
    required double capacity,
    String? location,
    String? packName,
    String? containerId,
    int? depositGrosze,
    double? reorderAt,
    bool details = false,
  }) {
    return _guard(() async {
      final fields = {
        'name': name.trim(),
        'unit': unit.key,
        'capacity': capacity,
        // Okno dania w Menu zmienia tylko nazwę, jednostkę i pojemność.
        if (details) ...{
          'location': location?.trim().isEmpty ?? true ? null : location!.trim(),
          'pack_name': packName?.trim().isEmpty ?? true ? null : packName!.trim(),
          'container_id': containerId,
          'deposit_grosze': depositGrosze,
          'reorder_at': reorderAt,
        },
      };
      try {
        if (id == null) {
          final created = await _db
              .from('inventory_items')
              .insert({...fields, 'restaurant_id': restaurantId})
              .select('id')
              .single();
          return created['id'] as String;
        }
        final rows = await _db.from('inventory_items').update(fields).eq('id', id).select('id');
        if (rows.isEmpty) throw const AppFailure('Nie masz uprawnień do zmiany składników.');
        return id;
      } on PostgrestException catch (e) {
        if (e.code == '23505') throw const AppFailure('Składnik o tej nazwie już jest na liście.');
        rethrow;
      }
    });
  }

  /// Usunięty składnik znika z listy, ale zostaje w historii spisów.
  Future<void> deleteInventoryItem(String id) {
    return _guard(() async {
      final rows = await _db
          .from('inventory_items')
          .update({'deleted_at': DateTime.now().toUtc().toIso8601String()})
          .eq('id', id)
          .select('id');
      if (rows.isEmpty) throw const AppFailure('Nie masz uprawnień do usuwania składników.');
    });
  }

  /// Stan składników teraz: z ostatniej inwentaryzacji minus sprzedaż.
  Future<List<InventoryStock>> inventoryStock(String restaurantId) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>('panel_inventory_stock', params: {'p_restaurant_id': restaurantId});
      return [for (final r in rows) InventoryStock.fromJson(r as Map<String, dynamic>)];
    });
  }

  /// Zużycie składników dzień po dniu za ostatnie [days] dni lokalu, ze stanem teraz (Statystyki, 0086).
  Future<InventoryUsageReport> inventoryUsage(String restaurantId, int days) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>(
        'panel_inventory_usage',
        params: {'p_restaurant_id': restaurantId, 'p_days': days},
      );
      return InventoryUsageReport.fromJson(json);
    });
  }

  Future<void> setInventoryPeriod(String restaurantId, String period) {
    return _guard(
      () => _db.rpc<void>('panel_set_inventory_period', params: {'p_restaurant_id': restaurantId, 'p_period': period}),
    );
  }

  /// Spisy od najnowszego. Trwający (jeśli jest) jest pierwszy.
  Future<List<InventoryCount>> inventoryCounts(String restaurantId) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>('panel_inventory_counts', params: {'p_restaurant_id': restaurantId});
      return [for (final r in rows) InventoryCount.fromJson(r as Map<String, dynamic>)];
    });
  }

  /// Zaczyna inwentaryzację albo zwraca tę, która już trwa.
  Future<String> startInventory(String restaurantId, {String? memberId}) {
    return _guard(
      () => _db.rpc<String>('panel_inventory_start', params: {'p_restaurant_id': restaurantId, 'p_member_id': memberId}),
    );
  }

  /// Ilość składnika w opakowaniach. Null czyści wpis.
  /// Ilość w spisie: pełne opakowania i reszta w gramach, mililitrach albo sztukach. Oba null: niepoliczone.
  Future<void> setInventoryQuantity(
    String countId,
    String itemId,
    double? packages, {
    double? loose,
    String? memberId,
    String? containerId,
  }) {
    return _guard(
      () => _db.rpc<void>('panel_inventory_set', params: {
        'p_count_id': countId,
        'p_item_id': itemId,
        'p_quantity': packages,
        'p_member_id': memberId,
        'p_loose': loose,
        'p_container_id': containerId,
      }),
    );
  }

  /// Pojemniki do ważenia lokalu.
  Future<List<InventoryContainer>> inventoryContainers(String restaurantId) {
    return _guard(() async {
      final rows = await _db
          .from('inventory_containers')
          .select('id, name, tare_g')
          .eq('restaurant_id', restaurantId)
          .order('sort')
          .order('name');
      return rows.map(InventoryContainer.fromJson).toList();
    });
  }

  Future<void> saveInventoryContainer(String restaurantId, {String? id, required String name, required double tareG}) {
    return _guard(
      () => _db.rpc<String>('panel_save_inventory_container', params: {
        'p_restaurant_id': restaurantId,
        'p_id': id,
        'p_name': name,
        'p_tare_g': tareG,
      }),
    );
  }

  Future<void> deleteInventoryContainer(String id) {
    return _guard(() => _db.rpc<void>('panel_delete_inventory_container', params: {'p_id': id}));
  }

  /// Dostawy i usunięcia od [from], od najnowszych.
  Future<List<InventoryDoc>> inventoryDocs(String restaurantId, DateTime from) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_inventory_docs',
        params: {'p_restaurant_id': restaurantId, 'p_from': from.toUtc().toIso8601String()},
      );
      return [for (final r in rows) InventoryDoc.fromJson(r as Map<String, dynamic>)];
    });
  }

  /// Zniżki na działy menu w wydarzeniu (0092).
  Future<List<EventDiscount>> eventDiscounts(String eventId) {
    return _guard(() async {
      final rows = await _db.from('event_section_discounts').select('section_id, percent').eq('event_id', eventId);
      return [for (final r in rows) EventDiscount.fromJson(r)];
    });
  }

  /// Zastępuje zniżki wydarzenia podaną listą (pusta: bez zniżek). Uprawnienia „Kalendarz” i „Edytowanie menu”.
  Future<void> setEventDiscounts(String eventId, List<({String sectionId, int percent})> discounts) {
    return _guard(
      () => _db.rpc<void>('panel_set_event_discounts', params: {
        'p_event_id': eventId,
        'p_discounts': [for (final d in discounts) {'section_id': d.sectionId, 'percent': d.percent}],
      }),
    );
  }

  /// Faktury zakupu lokalu, najnowsze pierwsze (Inwentaryzacja → Faktury, uprawnienie „Edytowanie składników”).
  Future<List<InventoryInvoice>> inventoryInvoices(String restaurantId) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>('panel_inventory_invoices', params: {'p_restaurant_id': restaurantId});
      return [for (final r in rows) InventoryInvoice.fromJson(r as Map<String, dynamic>)];
    });
  }

  /// Nowa faktura ([id] null) albo zmiana istniejącej. [paidOn] null: nieopłacona.
  Future<void> saveInventoryInvoice(
    String restaurantId, {
    String? id,
    required String supplier,
    required String number,
    required DateTime issuedOn,
    DateTime? dueOn,
    required int grossGrosze,
    String? docId,
    String? note,
    DateTime? paidOn,
    String? memberId,
  }) {
    return _guard(
      () => _db.rpc<dynamic>('panel_save_inventory_invoice', params: {
        'p_restaurant_id': restaurantId,
        'p_id': id,
        'p_supplier': supplier,
        'p_number': number,
        'p_issued_on': _dateOnly(issuedOn),
        'p_due_on': dueOn == null ? null : _dateOnly(dueOn),
        'p_gross_grosze': grossGrosze,
        'p_doc_id': docId,
        'p_note': note,
        'p_paid_on': paidOn == null ? null : _dateOnly(paidOn),
        'p_member_id': memberId,
      }),
    );
  }

  /// Oznacza fakturę jako opłaconą w danym dniu albo ([paidOn] null) jako nieopłaconą.
  Future<void> setInventoryInvoicePaid(String id, DateTime? paidOn, {String? memberId}) {
    return _guard(
      () => _db.rpc<void>('panel_set_inventory_invoice_paid', params: {
        'p_id': id,
        'p_paid_on': paidOn == null ? null : _dateOnly(paidOn),
        'p_member_id': memberId,
      }),
    );
  }

  Future<void> deleteInventoryInvoice(String id, {String? memberId}) {
    return _guard(
      () => _db.rpc<void>('panel_delete_inventory_invoice', params: {'p_id': id, 'p_member_id': memberId}),
    );
  }

  /// Dostawa albo usunięcie. [lines]: składnik, pełne opakowania i reszta (g, ml, szt.).
  Future<void> saveInventoryDoc(
    String restaurantId, {
    required bool delivery,
    required DateTime happenedAt,
    required List<({String itemId, double? packages, double? loose})> lines,
    RemovalReason? reason,
    String? supplier,
    String? documentNo,
    String? note,
    String? memberId,
  }) {
    return _guard(
      () => _db.rpc<String>('panel_inventory_save_doc', params: {
        'p_restaurant_id': restaurantId,
        'p_kind': delivery ? 'delivery' : 'removal',
        'p_lines': [
          for (final l in lines) {'item_id': l.itemId, 'packages': l.packages, 'loose': l.loose},
        ],
        'p_happened_at': happenedAt.toUtc().toIso8601String(),
        'p_reason': reason?.key,
        'p_supplier': supplier,
        'p_document_no': documentNo,
        'p_note': note,
        'p_member_id': memberId,
      }),
    );
  }

  /// Pomyłka w dostawie albo usunięciu: wpis znika, a stan wraca.
  Future<void> deleteInventoryDoc(String id, {String? memberId}) {
    return _guard(
      () => _db.rpc<void>('panel_inventory_delete_doc', params: {'p_doc_id': id, 'p_member_id': memberId}),
    );
  }

  /// Dzień lokalu: sprzedaż według płatności, petty cash i raporty z końca dnia.
  Future<DaySummary> daySummary(String restaurantId, DateTime day) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>(
        'panel_day_summary',
        params: {'p_restaurant_id': restaurantId, 'p_day': _dateOnly(day)},
      );
      return DaySummary.fromJson(json);
    });
  }

  Future<void> saveDayReport(
    String restaurantId,
    DateTime day, {
    int? fiscalGrosze,
    int? fiscalTaxGrosze,
    List<TerminalReport> terminals = const [],
    int? cashCountedGrosze,
    String? note,
    String? memberId,
    List<TerminalReport> platforms = const [],
    int? onlineGrosze,
    int? salesCorrectionGrosze,
    Map<int, int> cashCounts = const {},
  }) {
    return _guard(
      () => _db.rpc<void>('panel_save_day_report', params: {
        'p_restaurant_id': restaurantId,
        'p_day': _dateOnly(day),
        'p_fiscal': fiscalGrosze,
        // Pole „Netto z raportu” to podatek z raportu dobowego.
        'p_fiscal_net': fiscalTaxGrosze,
        'p_terminals': [for (final t in terminals) t.toJson()],
        'p_cash_counted': cashCountedGrosze,
        'p_note': note,
        'p_member_id': memberId,
        'p_platforms': [for (final p in platforms) p.toJson()],
        // 0114 i 0117: płatności online z raportu operatora, korekta sprzedaży i policzone nominały (zawsze podane:
        // zastępują zapisane).
        'p_extra': {
          'online_grosze': onlineGrosze,
          'sales_correction_grosze': salesCorrectionGrosze,
          'cash_counts': {
            for (final e in cashCounts.entries)
              if (e.value > 0) '${e.key}': e.value,
          },
        },
      }),
    );
  }

  /// Dzień lokalu z bazy (0114): bieżący (bez [day]) albo wybrany, z początkiem, końcem i zakończeniem.
  Future<BusinessDay> businessDay(String restaurantId, [DateTime? day]) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>(
        'panel_business_day',
        params: {'p_restaurant_id': restaurantId, 'p_day': day == null ? null : _dateOnly(day)},
      );
      return BusinessDay.fromJson(json);
    });
  }

  /// „Zakończ dzień” (0114): dzień [day] zamyka się do zmian, sprzedaż od teraz liczy się do następnego.
  /// Zwraca następny dzień lokalu. Baza odmawia przy otwartych zamówieniach i dniu innym niż bieżący.
  Future<DateTime> closeDay(String restaurantId, DateTime day, {String? memberId}) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>(
        'panel_close_day',
        params: {'p_restaurant_id': restaurantId, 'p_day': _dateOnly(day), 'p_member_id': memberId},
      );
      return DateTime.parse(json['next_day'] as String);
    });
  }

  /// Gotówka zostawiana w kasie na następny dzień (grosze, 0114).
  Future<int> cashFloat(String restaurantId) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>('panel_day_settings', params: {'p_restaurant_id': restaurantId});
      return (json['cash_float_grosze'] as num?)?.toInt() ?? 0;
    });
  }

  /// Zmiana gotówki na następny dzień: kierownik albo właściciel.
  Future<void> setCashFloat(String restaurantId, int grosze) {
    return _guard(
      () => _db.rpc<void>('panel_set_cash_float', params: {'p_restaurant_id': restaurantId, 'p_grosze': grosze}),
    );
  }

  /// Wzór etykiety lokalu (0077) jako JSON; null: lokal go jeszcze nie zapisał.
  Future<Map<String, dynamic>?> labelTemplateJson(String restaurantId) {
    return _guard(() async {
      final row = await _db.rpc<dynamic>('panel_label_template', params: {'p_restaurant_id': restaurantId});
      return row is Map<String, dynamic> ? row : null;
    });
  }

  /// Zapis wzoru etykiety: parametry z `LabelTemplate.toRpc`.
  Future<void> saveLabelTemplate(Map<String, dynamic> params) {
    return _guard(() => _db.rpc<void>('panel_save_label_template', params: params));
  }

  /// Instaluje albo odinstalowuje rozszerzenie (grupę zakładek, 0110). Zwraca odinstalowane po zmianie.
  Future<Set<String>> setExtension(String restaurantId, String key, {required bool installed}) => _guard(() async {
    final rows = await _db.rpc<List<dynamic>?>('panel_set_extension', params: {
      'p_restaurant_id': restaurantId,
      'p_key': key,
      'p_installed': installed,
    });
    return {for (final e in rows ?? const []) '$e'};
  });

  /// Włącza albo wyłącza widoczność lokalu w aplikacji dla klientów (0096). Tylko lokal już zweryfikowany przez Table.
  Future<void> setListed(String restaurantId, bool listed) {
    return _guard(() => _db.rpc<void>('panel_set_listed', params: {'p_restaurant_id': restaurantId, 'p_listed': listed}));
  }

  /// Platformy dostaw lokalu (nazwy w kolejności), do kwot w podsumowaniu dnia.
  Future<void> setDeliveryPlatforms(String restaurantId, List<String> names) {
    return _guard(
      () => _db.rpc<void>('panel_set_delivery_platforms', params: {'p_restaurant_id': restaurantId, 'p_names': names}),
    );
  }

  Future<void> addPetty(
    String restaurantId,
    DateTime day, {
    required bool out,
    required String description,
    required int amountGrosze,
    String? memberId,
  }) {
    return _guard(
      () => _db.rpc<String>('panel_add_petty', params: {
        'p_restaurant_id': restaurantId,
        'p_day': _dateOnly(day),
        'p_kind': out ? 'out' : 'in',
        'p_description': description,
        'p_amount': amountGrosze,
        'p_member_id': memberId,
      }),
    );
  }

  Future<void> deletePetty(String id) {
    return _guard(() => _db.rpc<void>('panel_delete_petty', params: {'p_id': id}));
  }

  Future<void> finishInventory(String countId, {String? memberId}) {
    return _guard(
      () => _db.rpc<void>('panel_inventory_finish', params: {'p_count_id': countId, 'p_member_id': memberId}),
    );
  }

  Future<void> discardInventory(String countId) {
    return _guard(() => _db.rpc<void>('panel_inventory_discard', params: {'p_count_id': countId}));
  }

  /// Przełożony daje wolne w danym dniu. Zastępuje zgłoszenie albo przyjęte godziny.
  Future<void> setDayOff({required String memberId, required DateTime day, String? answer}) {
    return _guard(
      () => _db.rpc<void>('panel_set_day_off', params: {
        'p_member_id': memberId,
        'p_day': _isoDay(day),
        'p_answer': answer,
      }),
    );
  }

  /// Statystyki pracownika za miesiąc kalendarzowy [month] (od 1. do ostatniego dnia, czas lokalu).
  Future<MemberStats> memberStats(String memberId, DateTime month) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>(
        'panel_member_stats',
        params: {'p_member_id': memberId, 'p_month': _isoDay(monthStart(month))},
      );
      return MemberStats.fromJson(json);
    });
  }

  /// Pracownik, który zeskanował kod, albo null, gdy jeszcze nikt.
  Future<ActingMember?> loginTokenStatus(String token) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>?>(
        'panel_login_token_status',
        params: {'p_token': token},
      );
      if (json == null || json['claimed'] != true) return null;
      return ActingMember.fromJson(json);
    });
  }

  /// Zmiany pracowników lokalu, które zaczęły się w okresie albo nadal trwają.
  Future<List<StaffShift>> shifts(String restaurantId, {required DateTime from, required DateTime to}) {
    return _guard(() async {
      final rows = await _db
          .from('staff_shifts')
          .select()
          .eq('restaurant_id', restaurantId)
          .or('ended_at.is.null,started_at.gte.${from.toUtc().toIso8601String()}')
          .lt('started_at', to.toUtc().toIso8601String())
          .order('started_at');
      return rows.map(StaffShift.fromJson).toList();
    });
  }

  Future<void> endShift(String memberId) {
    return _guard(() => _db.rpc<void>('staff_end_shift', params: {'p_member_id': memberId}));
  }

  /// Dopisanie albo poprawa zmiany co do minuty. Poprawka zapamiętuje pierwotne godziny i kto poprawił.
  Future<void> saveShift({
    String? id,
    required String memberId,
    required DateTime startedAt,
    DateTime? endedAt,
    String? editorId,
  }) {
    return _guard(
      () => _db.rpc<void>(
        'panel_save_shift',
        params: {
          'p_id': id,
          'p_member_id': memberId,
          'p_started_at': startedAt.toUtc().toIso8601String(),
          'p_ended_at': endedAt?.toUtc().toIso8601String(),
          'p_editor_id': editorId,
        },
      ),
    );
  }

  Future<void> deleteShift(String id) {
    return _guard(() => _db.rpc<void>('panel_delete_shift', params: {'p_id': id}));
  }


  /// Zamknięte rachunki (opłacone i anulowane) z jednego dnia lokalu, najnowsze pierwsze. Zakres dnia daje baza
  /// (0114: od zakończenia poprzedniego dnia do zakończenia tego).
  Future<List<PanelOrder>> orderHistory(String restaurantId, DateTime day) {
    return _guard(() async {
      final range = await businessDay(restaurantId, day);
      if (range.day.isAfter(range.openDay)) return const <PanelOrder>[];
      var query = _db
          .from('orders')
          .select(
            'id, table_id, reservation_id, note, status, opened_at, closed_at, '
            'payment_method, gift_card_grosze, kind, number, discount_grosze, discount_label, deposit_grosze, tip_grosze, '
            'delivery_fee_grosze, customer_name, customer_company, customer_phone, delivery_address, '
            'order_items(*), order_payments(method, amount_grosze, tip_grosze)',
          )
          .eq('restaurant_id', restaurantId)
          .inFilter('status', ['paid', 'cancelled'])
          .gte('closed_at', range.startsAt.toUtc().toIso8601String());
      if (range.endsAt case final ends?) query = query.lt('closed_at', ends.toUtc().toIso8601String());
      final rows = await query.order('closed_at', ascending: false);
      return rows.map(PanelOrder.fromJson).toList();
    });
  }

  // Paragony fiskalne (0078): kolejka opłaconych rachunków bez paragonu i rezerwacja, żeby nie było dwóch.

  /// Opłacone rachunki bez paragonu zamknięte od [since] (najstarsze pierwsze, najwyżej 50).
  Future<List<String>> fiscalPendingIds(String restaurantId, DateTime since) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_fiscal_pending',
        params: {'p_restaurant_id': restaurantId, 'p_since': since.toUtc().toIso8601String()},
      );
      return [for (final r in rows) r is Map ? r.values.first as String : r as String];
    });
  }

  /// Rachunki do paragonu z NIP-em nabywcy (firma z zamówienia na wynos).
  Future<List<(PanelOrder, String?)>> fiscalOrders(List<String> ids) {
    if (ids.isEmpty) return Future.value(const []);
    return _guard(() async {
      final rows = await _db
          .from('orders')
          .select(
            'id, table_id, reservation_id, note, status, opened_at, closed_at, '
            'payment_method, gift_card_grosze, kind, number, discount_grosze, discount_label, deposit_grosze, tip_grosze, '
            'delivery_fee_grosze, customer_name, customer_company, customer_nip, customer_phone, delivery_address, '
            'order_items(*), order_payments(method, amount_grosze, tip_grosze)',
          )
          .inFilter('id', ids)
          .order('closed_at');
      return [for (final r in rows) (PanelOrder.fromJson(r), (r['customer_nip'] as String?)?.trim())];
    });
  }

  /// Rezerwacja paragonu. False: rachunek ma już paragon (albo inny komputer właśnie go drukuje).
  Future<bool> fiscalClaim(String orderId, {bool force = false}) {
    return _guard(
      () async => await _db.rpc<dynamic>('panel_fiscal_claim', params: {'p_order_id': orderId, 'p_force': force}) == true,
    );
  }

  Future<void> fiscalDone(String orderId, String receiptNo, String device) {
    return _guard(
      () => _db.rpc<void>(
        'panel_fiscal_done',
        params: {'p_order_id': orderId, 'p_receipt_no': receiptNo, 'p_device': device},
      ),
    );
  }

  Future<void> fiscalRelease(String orderId) {
    return _guard(() => _db.rpc<void>('panel_fiscal_release', params: {'p_order_id': orderId}));
  }

  /// Paragony lokalu zarezerwowane od [since]: rachunek → (kiedy wydrukowany, numer z drukarki).
  Future<Map<String, (DateTime?, String?)>> fiscalReceipts(String restaurantId, DateTime since) {
    return _guard(() async {
      final rows = await _db
          .from('fiscal_receipts')
          .select('order_id, printed_at, receipt_no')
          .eq('restaurant_id', restaurantId)
          .gte('claimed_at', since.toUtc().toIso8601String());
      return {
        for (final r in rows)
          r['order_id'] as String: (DateTime.tryParse(r['printed_at'] as String? ?? '')?.toLocal(), r['receipt_no'] as String?),
      };
    });
  }

  /// Adres klienta z ustawień aplikacji Table. Null: gość bez konta albo bez adresu.
  Future<GuestAppAddress?> customerAppAddress(String restaurantId, String key) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>?>(
        'panel_customer_app_address',
        params: {'p_restaurant_id': restaurantId, 'p_key': key},
      );
      return GuestAppAddress.fromJson(json);
    });
  }

  /// Informacje dla pracowników lokalu, najnowsze pierwsze. [memberId]: zalogowany pracownik (czy do niego,
  /// czy przeczytał).
  Future<List<Announcement>> announcements(String restaurantId, {String? memberId}) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_announcements',
        params: {'p_restaurant_id': restaurantId, 'p_member_id': memberId},
      );
      return [for (final r in rows) Announcement.fromJson(r as Map<String, dynamic>)];
    });
  }

  /// Nowa informacja ([id] null) albo zmiana. [publishAt] null: od razu (przy zmianie: bez zmiany daty).
  Future<String> saveAnnouncement(
    String restaurantId, {
    String? id,
    required String title,
    required String body,
    required AnnouncementAudience audience,
    List<String> positionIds = const [],
    List<String> memberIds = const [],
    DateTime? publishAt,
    String? memberId,
  }) {
    return _guard(
      () => _db.rpc<String>(
        'panel_save_announcement',
        params: {
          'p_restaurant_id': restaurantId,
          'p_id': id,
          'p_title': title,
          'p_body': body,
          'p_audience': audience.db,
          'p_position_ids': positionIds,
          'p_member_ids': memberIds,
          'p_publish_at': publishAt?.toUtc().toIso8601String(),
          'p_member_id': memberId,
        },
      ),
    );
  }

  Future<void> deleteAnnouncement(String id, {String? memberId}) {
    return _guard(() => _db.rpc<void>('panel_delete_announcement', params: {'p_id': id, 'p_member_id': memberId}));
  }

  /// Zalogowany pracownik przeczytał informację.
  Future<void> readAnnouncement(String id, String memberId) {
    return _guard(() => _db.rpc<void>('panel_read_announcement', params: {'p_id': id, 'p_member_id': memberId}));
  }

  /// Wszystkie niezamknięte zamówienia lokalu: rachunki na sali i zamówienia na wynos ze wszystkich dni,
  /// najstarsze pierwsze (Management → Niezamknięte zamówienia).
  Future<List<UnclosedOrder>> unclosedOrders(String restaurantId) {
    return _guard(() async {
      final rows = await _db
          .from('orders')
          .select(
            'id, table_id, reservation_id, note, status, opened_at, kind, number, fulfillment, guests, guests_skipped, '
            'discount_grosze, deposit_grosze, delivery_fee_grosze, customer_name, customer_company, customer_phone, '
            'delivery_address, payment_choice, scheduled_for, courier:staff_members!orders_courier_member_fkey(name), '
            'opener:staff_members!opened_by_member(name), order_items(*)',
          )
          .eq('restaurant_id', restaurantId)
          .eq('status', 'open')
          .order('opened_at');
      return rows.map(UnclosedOrder.fromJson).toList();
    });
  }

  /// Zamknięte i anulowane zamówienia ze wszystkich dni pasujące do imienia, telefonu albo adresu (najwyżej 100).
  Future<List<PanelOrder>> searchOrders(String restaurantId, String query) {
    return _guard(() async {
      final ids = await _db.rpc<List<dynamic>>(
        'panel_order_search',
        params: {'p_restaurant_id': restaurantId, 'p_query': query},
      );
      if (ids.isEmpty) return const <PanelOrder>[];
      final rows = await _db
          .from('orders')
          .select(
            'id, table_id, reservation_id, note, status, opened_at, closed_at, '
            'payment_method, gift_card_grosze, kind, number, discount_grosze, discount_label, deposit_grosze, tip_grosze, '
            'delivery_fee_grosze, customer_name, customer_company, customer_phone, delivery_address, '
            'order_items(*), order_payments(method, amount_grosze, tip_grosze)',
          )
          .inFilter('id', [for (final id in ids) '$id'])
          .order('closed_at', ascending: false);
      return rows.map(PanelOrder.fromJson).toList();
    });
  }

  /// Kuchnia oznacza pozycje jako gotowe albo cofa to.
  Future<int> kitchenSet(List<String> itemIds, {required bool done}) {
    return _guard(
      () => _db.rpc<int>(
        'panel_kitchen_set',
        params: {'p_item_ids': itemIds, 'p_done': done},
      ),
    );
  }

  /// Kuchnia zbija albo cofa sztuki pozycji (0113): [delta] 1 zbija jedną sztukę, -1 cofa jedną. Pozycja jest
  /// gotowa, gdy zbite są wszystkie sztuki. Zwraca liczbę zmienionych pozycji.
  Future<int> kitchenUnits(List<({String id, int delta})> changes) {
    return _guard(
      () => _db.rpc<int>(
        'panel_kitchen_units',
        params: {
          'p_changes': [
            for (final c in changes) {'id': c.id, 'delta': c.delta},
          ],
        },
      ),
    );
  }

  /// Otwiera rachunek przy stoliku albo zwraca już otwarty. [memberId] to pracownik
  /// zalogowany kodem QR, zapisany jako ten, kto rachunek otworzył.
  /// Otwiera rachunek stolika (albo zwraca otwarty). [guests]: liczba gości; [skipGuests]: kelner pominął pytanie.
  Future<String> openOrder(String restaurantId, String tableId, {String? memberId, int? guests, bool skipGuests = false}) {
    return _guard(
      () => _db.rpc<String>(
        'panel_open_order',
        params: {
          'p_restaurant_id': restaurantId,
          'p_table_id': tableId,
          'p_member_id': memberId,
          'p_guests': guests,
          'p_skip_guests': skipGuests,
        },
      ),
    );
  }

  Future<void> setOrderGuests(String orderId, int guests, {String? memberId}) {
    return _guard(
      () => _db.rpc<void>('panel_set_order_guests', params: {
        'p_order_id': orderId,
        'p_guests': guests,
        'p_member_id': memberId,
      }),
    );
  }

  Future<void> addOrderItem({
    required String orderId,
    required String menuItemId,
    String? variant,
    List<String> addons = const [],
    int quantity = 1,
    String? note,
    int course = 1,
    String? memberId,
    List<ItemChange> changes = const [],
    int? guest,
  }) {
    return _guard(
      () => _db.rpc<String>(
        'panel_add_order_item',
        params: {
          'p_order_id': orderId,
          'p_menu_item_id': menuItemId,
          'p_variant': variant,
          'p_addons': addons,
          'p_quantity': quantity,
          'p_note': note,
          'p_course': course,
          'p_member_id': memberId,
          if (changes.isNotEmpty) 'p_changes': [for (final c in changes) c.toJson()],
          'p_guest': ?guest,
        },
      ),
    );
  }

  /// Przypisuje pozycje do osoby przy stoliku (null: wspólne), do podziału rachunku.
  Future<void> setItemsGuest(List<String> itemIds, int? guest) {
    return _guard(
      () => _db.rpc<void>('panel_set_items_guest', params: {'p_item_ids': itemIds, 'p_guest': guest}),
    );
  }

  /// Zmienia ilość, uwagę albo stan pozycji. Anulowana nowa pozycja znika z rachunku.
  Future<void> updateOrderItem(
    String itemId, {
    int? quantity,
    String? note,
    OrderItemStatus? status,
  }) {
    return _guard(
      () => _db.rpc<void>(
        'panel_update_order_item',
        params: {
          'p_item_id': itemId,
          'p_quantity': quantity,
          'p_note': note,
          'p_status': status?.db,
        },
      ),
    );
  }

  /// Wysyła nowe pozycje na kuchnię. Zwraca ich liczbę.
  Future<int> sendOrder(String orderId) {
    return _guard(
      () => _db.rpc<int>('panel_send_order', params: {'p_order_id': orderId}),
    );
  }

  /// Zamyka rachunek płatnością [method].
  Future<void> closeOrder(String orderId, PaymentMethod method, {String? memberId}) {
    return _guard(
      () => _db.rpc<void>(
        'panel_close_order',
        params: {
          'p_order_id': orderId,
          'p_payment_method': method.db,
          'p_gift_card_id': null,
          'p_gift_amount': null,
          'p_member_id': memberId,
        },
      ),
    );
  }

  /// Suma, rabat z kodu rezerwacji i kwota do zapłaty przed zamknięciem.
  Future<OrderDue> orderDue(String orderId) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>('panel_order_due', params: {'p_order_id': orderId});
      return OrderDue.fromJson(json);
    });
  }

  /// Kod rabatowy przy rachunku; pusty usuwa wpisany. Zwraca kwotę do zapłaty po zmianie.
  Future<OrderDue> setOrderDiscount(String orderId, String? code, {String? memberId}) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>('panel_order_set_discount', params: {
        'p_order_id': orderId,
        'p_code': code,
        'p_member_id': memberId,
      });
      return OrderDue.fromJson(json);
    });
  }

  /// Kody rabatowe lokalu działające dziś, pasujące do wpisanego tekstu (najwyżej 8).
  Future<List<DiscountHint>> discountSuggestions(String restaurantId, String query) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_discount_suggestions',
        params: {'p_restaurant_id': restaurantId, 'p_query': query},
      );
      return [for (final r in rows) DiscountHint.fromJson(r as Map<String, dynamic>)];
    });
  }

  /// Zamknięcie całego rachunku: jedna albo kilka płatności (np. równy podział), z napiwkami.
  Future<void> settleOrder(String orderId, List<PaymentPart> payments, {String? memberId}) {
    return _guard(
      () => _db.rpc<Map<String, dynamic>>('panel_settle_order', params: {
        'p_order_id': orderId,
        'p_payments': [for (final p in payments) p.toJson()],
        'p_member_id': memberId,
      }),
    );
  }

  /// Gość płaci za wybrane pozycje (id pozycji → ilość); reszta zostaje na stoliku.
  Future<void> payItems(String orderId, Map<String, int> items, List<PaymentPart> payments, {String? memberId}) {
    return _guard(
      () => _db.rpc<Map<String, dynamic>>('panel_pay_items', params: {
        'p_order_id': orderId,
        'p_items': [
          for (final e in items.entries)
            if (e.value > 0) {'id': e.key, 'quantity': e.value},
        ],
        'p_payments': [for (final p in payments) p.toJson()],
        'p_member_id': memberId,
      }),
    );
  }

  /// Goście na liście oczekujących w danym dniu.
  Future<List<WaitlistEntry>> waitlist(String restaurantId, DateTime day) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_waitlist',
        params: {'p_restaurant_id': restaurantId, 'p_day': _dateOnly(day)},
      );
      return [for (final r in rows) WaitlistEntry.fromJson(r as Map<String, dynamic>)];
    });
  }

  /// Propozycja godziny dla gościa z listy oczekujących (zobaczy ją w aplikacji).
  Future<void> offerWaitlist(String id, int hour, int minute, {String? note}) {
    return _guard(
      () => _db.rpc<void>('panel_offer_waitlist', params: {
        'p_id': id,
        'p_time': '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}',
        'p_note': note,
      }),
    );
  }

  Future<void> removeWaitlist(String id) {
    return _guard(() => _db.rpc<void>('panel_remove_waitlist', params: {'p_id': id}));
  }

  /// Zadatek przy rezerwacji w aplikacji: od ilu osób i ile za osobę. Null wyłącza.
  Future<void> setDeposit(String restaurantId, {int? minParty, int? perPersonGrosze}) {
    return _guard(
      () => _db.rpc<void>('panel_set_deposit', params: {
        'p_restaurant_id': restaurantId,
        'p_min_party': minParty,
        'p_per_person': perPersonGrosze,
      }),
    );
  }

  /// Dane miesiąca dla księgowej: rachunki z VAT, czas pracy i petty cash.
  Future<Map<String, dynamic>> exportMonth(String restaurantId, DateTime month) {
    return _guard(
      () => _db.rpc<Map<String, dynamic>>(
        'panel_export_month',
        params: {'p_restaurant_id': restaurantId, 'p_month': _dateOnly(DateTime(month.year, month.month))},
      ),
    );
  }

  /// Eksport jednego dnia (0117): podsumowanie dnia i zakończone inwentaryzacje z okolic tego dnia.
  Future<({DaySummary summary, List<InventoryCount> counts})> exportDay(String restaurantId, DateTime day) {
    return _guard(() async {
      final json = await _db.rpc<Map<String, dynamic>>(
        'panel_export_day',
        params: {'p_restaurant_id': restaurantId, 'p_day': _dateOnly(day)},
      );
      return (
        summary: DaySummary.fromJson(json['summary'] as Map<String, dynamic>),
        counts: [
          for (final c in json['counts'] as List? ?? const []) InventoryCount.fromJson(c as Map<String, dynamic>),
        ],
      );
    });
  }

  Future<List<DiscountCode>> discountCodes(String restaurantId) {
    return _guard(() async {
      final rows = await _db
          .from('discount_codes')
          .select()
          .eq('restaurant_id', restaurantId)
          .order('created_at', ascending: false);
      return rows.map(DiscountCode.fromJson).toList();
    });
  }

  Future<void> saveDiscountCode(
    String restaurantId, {
    String? id,
    required String code,
    required bool percent,
    required int value,
    DateTime? validFrom,
    DateTime? validUntil,
    int? maxUses,
    bool active = true,
    String? note,
    String? memberId,
    int? minGrosze,
    int? maxPerGuest,
  }) {
    return _guard(
      () => _db.rpc<String>('panel_save_discount_code', params: {
        'p_restaurant_id': restaurantId,
        'p_id': id,
        'p_code': code,
        'p_kind': percent ? 'percent' : 'amount',
        'p_value': value,
        'p_valid_from': validFrom == null ? null : _dateOnly(validFrom),
        'p_valid_until': validUntil == null ? null : _dateOnly(validUntil),
        'p_max_uses': maxUses,
        'p_active': active,
        'p_note': note,
        'p_member_id': memberId,
        'p_min_total': minGrosze,
        'p_max_per_guest': maxPerGuest,
      }),
    );
  }

  /// Zasady automatycznych kodów dla gości (po rezerwacji i po opinii) z liczbą wydanych i wykorzystanych.
  Future<List<GuestCodeRule>> guestCodeRules(String restaurantId) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>('panel_guest_code_rules', params: {'p_restaurant_id': restaurantId});
      return [for (final r in rows) GuestCodeRule.fromJson(r as Map<String, dynamic>)];
    });
  }

  Future<void> saveGuestCodeRule(String restaurantId, GuestCodeRule rule, {String? memberId}) {
    return _guard(
      () => _db.rpc<void>('panel_save_guest_code_rule', params: {
        'p_restaurant_id': restaurantId,
        'p_event': rule.event,
        'p_active': rule.active,
        'p_kind': rule.percent ? 'percent' : 'amount',
        'p_value': rule.value,
        'p_min_total': rule.minGrosze,
        'p_valid_days': rule.validDays,
        'p_member_id': memberId,
      }),
    );
  }

  Future<void> deleteDiscountCode(String id) {
    return _guard(() => _db.rpc<void>('panel_delete_discount_code', params: {'p_id': id}));
  }

  Future<void> cancelOrder(String orderId) {
    return _guard(
      () => _db.rpc<void>('panel_cancel_order', params: {'p_order_id': orderId}),
    );
  }

  Future<void> moveOrder(String orderId, String tableId) {
    return _guard(
      () => _db.rpc<void>(
        'panel_move_order',
        params: {'p_order_id': orderId, 'p_table_id': tableId},
      ),
    );
  }

  // -------------------------------------------------------------
  // Opinie i statystyki
  // -------------------------------------------------------------

  Future<List<PanelReview>> reviews(String restaurantId) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_reviews',
        params: {'p_restaurant_id': restaurantId, 'p_limit': 200},
      );
      return rows
          .map((e) => PanelReview.fromJson(e as Map<String, dynamic>))
          .toList();
    });
  }

  Future<void> replyToReview(String reviewId, String body) {
    return _guard(
      () => _db.rpc<void>(
        'panel_reply_review',
        params: {'p_review_id': reviewId, 'p_body': body},
      ),
    );
  }

  Future<List<OccasionStat>> occasionStats(String restaurantId, int days) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_occasion_stats',
        params: {'p_restaurant_id': restaurantId, 'p_days': days},
      );
      return rows
          .map((e) => OccasionStat.fromJson(e as Map<String, dynamic>))
          .toList();
    });
  }

  Future<List<DayStat>> stats(String restaurantId, int days) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_stats',
        params: {'p_restaurant_id': restaurantId, 'p_days': days},
      );
      return rows
          .map((e) => DayStat.fromJson(e as Map<String, dynamic>))
          .toList();
    });
  }

  // -------------------------------------------------------------
  // Banner lokalu i zdjęcia dań
  // -------------------------------------------------------------

  /// Banner leży w dawnym folderze logo (logo nie wgrywa się od 27.11.2026, prośba użytkownika).
  static const coverBucket = 'restaurant-logos';
  static const menuPhotoBucket = 'menu-photos';

  /// Wgrywa zdjęcie dania (już zmniejszone, JPG) i zapisuje jego adres przy pozycji menu.
  Future<String> uploadMenuPhoto({
    required String restaurantId,
    required String itemId,
    required Uint8List jpeg,
  }) {
    return _guard(() async {
      // Nowa nazwa przy każdej zmianie, żeby aplikacje nie pokazywały starego zdjęcia z pamięci podręcznej.
      final path = '$restaurantId/$itemId-${DateTime.now().millisecondsSinceEpoch}.jpg';
      await _db.storage.from(menuPhotoBucket).uploadBinary(
        path,
        jpeg,
        fileOptions: const FileOptions(contentType: 'image/jpeg'),
      );
      final url = _db.storage.from(menuPhotoBucket).getPublicUrl(path);
      await _db.from('menu_items').update({'photo_url': url}).eq('id', itemId);
      return url;
    });
  }

  Future<void> removeMenuPhoto(String itemId) {
    return _guard(() => _db.from('menu_items').update({'photo_url': null}).eq('id', itemId));
  }

  /// Wgrywa banner lokalu (już przygotowany, JPG 1920 × 1080) i zapisuje go w profilu.
  Future<String> uploadCover({required String restaurantId, required Uint8List jpeg}) {
    return _guard(() async {
      final path = '$restaurantId/cover-${DateTime.now().millisecondsSinceEpoch}.jpg';
      await _db.storage.from(coverBucket).uploadBinary(
        path,
        jpeg,
        fileOptions: const FileOptions(contentType: 'image/jpeg'),
      );
      final url = _db.storage.from(coverBucket).getPublicUrl(path);
      await updateProfile(restaurantId, {'cover_url': url});
      return url;
    });
  }

  Future<void> removeCover(String restaurantId) {
    return updateProfile(restaurantId, {'cover_url': null});
  }

  // -------------------------------------------------------------
  // Podkład planu sali
  // -------------------------------------------------------------

  static const floorPlanBucket = 'floor-plans';

  /// Wgrywa podkład strefy (obraz planu pomieszczenia, już zmniejszony) do prywatnego koszyka.
  /// Zwraca ścieżkę pliku; strefa zapisuje ją dopiero razem z układem sali („Zapisz układ”).
  Future<String> uploadFloorPlan({
    required String restaurantId,
    required Uint8List bytes,
    required String extension,
  }) {
    return _guard(() async {
      final path = '$restaurantId/plan-${DateTime.now().millisecondsSinceEpoch}.$extension';
      await _db.storage.from(floorPlanBucket).uploadBinary(
        path,
        bytes,
        fileOptions: FileOptions(contentType: extension == 'png' ? 'image/png' : 'image/jpeg'),
      );
      return path;
    });
  }

  /// Plik podkładu (tylko kierownik lokalu ma do niego dostęp).
  Future<Uint8List> floorPlanBytes(String path) {
    return _guard(() => _db.storage.from(floorPlanBucket).download(path));
  }

  // -------------------------------------------------------------
  // Pracownicy i dyspozycyjność
  // -------------------------------------------------------------

  Future<List<StaffMember>> staff(String restaurantId) {
    return _guard(() async {
      final rows = await _db
          .from('staff_members')
          .select('*, staff_member_positions(position_id)')
          .eq('restaurant_id', restaurantId)
          .order('name');
      return rows.map(StaffMember.fromJson).toList();
    });
  }

  /// Zapisuje pracownika i zwraca jego numer (nowy przy dodaniu).
  Future<String> saveStaffMember({
    required String restaurantId,
    String? id,
    required String firstName,
    required String lastName,
    required StaffPosition position,
    required String phone,
    required int color,
    bool active = true,
  }) {
    final row = {
      'restaurant_id': restaurantId,
      'first_name': firstName.trim(),
      'last_name': lastName.trim(),
      // Pełne imię i nazwa stanowiska zostają też w starych polach dla list i starszych wersji panelu.
      'name': '${firstName.trim()} ${lastName.trim()}',
      'position_id': position.id,
      'position': position.name,
      'phone': phone.trim(),
      'color': color,
      'active': active,
      // Włączony z powrotem nie jest już zwolniony (0075).
      if (active) 'dismissed_at': null,
    };
    return _guard(() async {
      if (id != null) {
        await _db.from('staff_members').update(row).eq('id', id);
        return id;
      }
      final created = await _db.from('staff_members').insert(row).select('id').single();
      return created['id'] as String;
    });
  }

  /// Dodatkowe stanowiska pracownika (główne zapisuje [saveStaffMember]).
  Future<void> setMemberPositions(String memberId, List<String> positionIds) {
    return _guard(
      () => _db.rpc<void>('panel_set_member_positions', params: {
        'p_member_id': memberId,
        'p_position_ids': positionIds,
      }),
    );
  }

  /// Uwagi pracowników na tygodnie od [from] do [to] (poniedziałki).
  Future<List<WeekNote>> weekNotes(String restaurantId, DateTime from, DateTime to) {
    return _guard(() async {
      final rows = await _db
          .from('staff_week_notes')
          .select('member_id, week_start, note')
          .eq('restaurant_id', restaurantId)
          .gte('week_start', _isoDay(from))
          .lte('week_start', _isoDay(to));
      return rows.map(WeekNote.fromJson).toList();
    });
  }

  /// Stawki brutto za godzinę i rodzaje umów według numeru pracownika (tylko z uprawnieniem „Pracownicy”).
  Future<Map<String, StaffRate>> staffRates(String restaurantId) {
    return _guard(() async {
      final rows = await _db
          .from('staff_rates')
          .select('member_id, hourly_rate_grosze, contract')
          .eq('restaurant_id', restaurantId);
      return {
        for (final r in rows)
          r['member_id'] as String: StaffRate(
            grossGrosze: (r['hourly_rate_grosze'] as num).toInt(),
            contract: Contract.from(r['contract']),
          ),
      };
    });
  }

  /// Stawka brutto za godzinę w groszach i rodzaj umowy. Null usuwa stawkę.
  Future<void> setStaffRate(String memberId, int? grosze, Contract contract) {
    return _guard(
      () => _db.rpc<void>('panel_set_staff_rate', params: {
        'p_member_id': memberId,
        'p_rate_grosze': grosze,
        'p_contract': contract.db,
      }),
    );
  }

  /// Wizyty i zamówienia klienta, najnowsze pierwsze.
  Future<List<CustomerEvent>> customerHistory(String restaurantId, String key) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_customer_history',
        params: {'p_restaurant_id': restaurantId, 'p_key': key},
      );
      return [for (final r in rows) CustomerEvent.fromJson(r as Map<String, dynamic>)];
    });
  }

  /// Notatki o kliencie, najnowsze pierwsze.
  Future<List<Note>> customerNotes(String restaurantId, String key) {
    return _guard(() async {
      final rows = await _db
          .from('customer_notes')
          .select()
          .eq('restaurant_id', restaurantId)
          .eq('customer_key', key)
          .order('created_at', ascending: false);
      return rows.map(Note.fromJson).toList();
    });
  }

  Future<void> addCustomerNote(String restaurantId, String key, String body, {String? memberId}) {
    return _guard(
      () => _db.rpc<String>('panel_add_customer_note', params: {
        'p_restaurant_id': restaurantId,
        'p_key': key,
        'p_body': body,
        'p_member_id': memberId,
      }),
    );
  }

  Future<void> deleteCustomerNote(String id) {
    return _guard(() => _db.rpc<void>('panel_delete_customer_note', params: {'p_id': id}));
  }

  /// Notatki o pojazdach lokalu według pojazdu, najnowsze pierwsze.
  Future<Map<String, List<Note>>> vehicleNotes(String restaurantId) {
    return _guard(() async {
      final rows = await _db
          .from('vehicle_notes')
          .select()
          .eq('restaurant_id', restaurantId)
          .order('created_at', ascending: false);
      final notes = <String, List<Note>>{};
      for (final r in rows) {
        final note = Note.fromJson(r);
        notes.putIfAbsent(note.parentId ?? '', () => []).add(note);
      }
      return notes;
    });
  }

  Future<void> addVehicleNote(String vehicleId, String body, {String? memberId}) {
    return _guard(
      () => _db.rpc<String>('panel_add_vehicle_note', params: {
        'p_vehicle_id': vehicleId,
        'p_body': body,
        'p_member_id': memberId,
      }),
    );
  }

  Future<void> deleteVehicleNote(String id) {
    return _guard(() => _db.rpc<void>('panel_delete_vehicle_note', params: {'p_id': id}));
  }

  /// Stan kilku pracowników naraz (0075): 'active', 'inactive' albo 'dismissed' (zwolniony: kończy zmianę,
  /// znika z przyszłego grafiku, godziny zostają). Zwraca liczbę zmienionych.
  Future<int> setStaffStatus(List<String> memberIds, String status) {
    return _guard(
      () => _db.rpc<int>('panel_set_staff_status', params: {'p_member_ids': memberIds, 'p_status': status}),
    );
  }

  Future<void> deleteStaffMember(String id) {
    return _guard(() => _db.from('staff_members').delete().eq('id', id));
  }

  /// Adresy e-mail kont połączonych z pracownikami, według numeru pracownika.
  Future<Map<String, String>> staffAccounts(String restaurantId) {
    return _guard(() async {
      final rows = await _db.rpc<List<dynamic>>(
        'panel_staff_accounts',
        params: {'p_restaurant_id': restaurantId},
      );
      return {
        for (final e in rows.cast<Map<String, dynamic>>())
          e['member_id'] as String: e['email'] as String,
      };
    });
  }

  /// Łączy pracownika z kontem założonym wcześniej w Supabase. Konto dostaje dostęp do lokalu.
  Future<void> linkStaffAccount(String memberId, String email) {
    return _guard(
      () => _db.rpc<void>(
        'panel_link_staff_account',
        params: {'p_member_id': memberId, 'p_email': email.trim()},
      ),
    );
  }

  Future<void> unlinkStaffAccount(String memberId) {
    return _guard(
      () => _db.rpc<void>(
        'panel_unlink_staff_account',
        params: {'p_member_id': memberId},
      ),
    );
  }

  /// Stanowiska systemowe i własne stanowiska lokalu.
  Future<List<StaffPosition>> positions(String restaurantId) {
    return _guard(() async {
      final rows = await _db
          .from('staff_positions')
          .select()
          .or('restaurant_id.is.null,restaurant_id.eq.$restaurantId')
          .order('sort')
          .order('name');
      // Uprawnienia dodane przez lokal do stanowisk systemowych (0106).
      final extras = await _db
          .from('staff_position_extras')
          .select('position_id, permissions')
          .eq('restaurant_id', restaurantId);
      final added = {
        for (final e in extras)
          e['position_id'] as String: [
            for (final k in (e['permissions'] as List? ?? const [])) ?StaffPermission.fromKey(k as String),
          ],
      };
      return [
        for (final p in rows.map(StaffPosition.fromJson)) p.withExtras(added[p.id] ?? const []),
      ];
    });
  }

  /// Uprawnienia dodane przez lokal do stanowiska systemowego (0106): cała lista dodanych, bez tych z systemu.
  Future<void> setPositionExtras({
    required String restaurantId,
    required String positionId,
    required List<StaffPermission> permissions,
  }) {
    return _guard(
      () => _db.rpc(
        'panel_set_position_extras',
        params: {
          'p_restaurant_id': restaurantId,
          'p_position_id': positionId,
          'p_permissions': [for (final p in permissions) p.key],
        },
      ),
    );
  }

  /// Zapisuje własne stanowisko i zwraca jego numer (nowy przy dodaniu).
  Future<String> savePosition({
    required String restaurantId,
    String? id,
    required String name,
    required List<StaffPermission> permissions,
  }) {
    final row = {
      'restaurant_id': restaurantId,
      'name': name.trim(),
      'permissions': [for (final p in permissions) p.key],
    };
    return _guard(() async {
      if (id != null) {
        await _db.from('staff_positions').update(row).eq('id', id);
        return id;
      }
      final created = await _db.from('staff_positions').insert(row).select('id').single();
      return created['id'] as String;
    });
  }

  Future<void> deletePosition(String id) {
    return _guard(() => _db.from('staff_positions').delete().eq('id', id));
  }

  Future<List<Availability>> availability({
    required String restaurantId,
    required DateTime from,
    required DateTime to,
  }) {
    String d(DateTime x) =>
        '${x.year}-${x.month.toString().padLeft(2, '0')}-${x.day.toString().padLeft(2, '0')}';
    return _guard(() async {
      final rows = await _db
          .from('staff_availability')
          .select()
          .eq('restaurant_id', restaurantId)
          .gte('day', d(from))
          .lt('day', d(to))
          .order('starts');
      return rows.map(Availability.fromJson).toList();
    });
  }

  Future<void> saveAvailability({
    required String restaurantId,
    String? id,
    required String memberId,
    required DateTime day,
    required String starts,
    required String ends,
    String? note,
  }) {
    final row = {
      'restaurant_id': restaurantId,
      'member_id': memberId,
      'day':
          '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}',
      'starts': starts,
      'ends': ends,
      'note': (note == null || note.trim().isEmpty) ? null : note.trim(),
    };
    return _guard(
      () => id == null
          ? _db.from('staff_availability').insert(row)
          : _db.from('staff_availability').update(row).eq('id', id),
    );
  }

  Future<void> deleteAvailability(String id) {
    return _guard(() => _db.from('staff_availability').delete().eq('id', id));
  }

  // -------------------------------------------------------------
  // Błędy
  // -------------------------------------------------------------

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on AppFailure {
      rethrow;
    } on AuthException catch (e) {
      throw AppFailure(_authMessage(e));
    } on PostgrestException catch (e) {
      // Komunikaty z funkcji w bazie są już po polsku.
      if (e.code == 'P0001' && e.message.isNotEmpty) {
        throw AppFailure(e.message);
      }
      if (e.code == '42501') {
        throw const AppFailure('Nie masz uprawnień do tej operacji.');
      }
      if (e.code == '23505') {
        throw const AppFailure('Taka nazwa już istnieje. Wybierz inną.');
      }
      if (e.code == '23514') {
        throw const AppFailure('Sprawdź wpisane wartości, któraś jest poza dozwolonym zakresem.');
      }
      throw const AppFailure('Nie udało się zapisać ani pobrać danych. Spróbuj ponownie.');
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
      return 'Nieprawidłowy e-mail lub hasło.';
    }
    if (code == 'email_not_confirmed') {
      return 'Potwierdź adres e-mail, klikając link z wiadomości od nas.';
    }
    if (code.contains('rate_limit') || e.statusCode == '429') {
      return 'Za dużo prób. Odczekaj minutę i spróbuj ponownie.';
    }
    return 'Nie udało się zalogować. Spróbuj ponownie.';
  }
}

/// Dzień jako „RRRR-MM-DD” dla kolumn typu date.
String _isoDay(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Data bez godziny w formacie bazy, np. „2026-10-04”.
String _dateOnly(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
