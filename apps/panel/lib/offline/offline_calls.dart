import 'order_book.dart';

/// Co panel robi ze zmianą, gdy nie ma internetu.
enum OfflineCall {
  /// Zmienia dane na tym komputerze i wysyła je po powrocie internetu: ekran od razu pokazuje wynik.
  shown,

  /// Zapisuje w kolejce, a ekran pokaże wynik po wysłaniu.
  queued,

  /// Wymaga bazy.
  refused,
}

/// Zmiany pokazywane od razu, poza rachunkami ([OrderBook.calls]).
const shownCalls = {
  'panel_set_menu_item_available',
  'panel_create_reservation',
  'panel_set_reservation_status',
  'panel_set_staff_note',
  'panel_move_reservation',
  'panel_cancel_reservations',
  'panel_add_petty',
  'panel_delete_petty',
  'panel_save_day_report',
  'panel_set_shift_position',
};

/// Zmiany, które czekają w kolejce, z rodzajem odpowiedzi: `void`, `uuid` (numer nowego wpisu) albo `integer`.
const queuedCalls = {
  'panel_add_customer_note': 'uuid',
  'panel_add_hours': 'void',
  'panel_add_vehicle_note': 'uuid',
  'panel_decide_hours': 'void',
  'panel_delete_announcement': 'void',
  'panel_delete_calendar_event': 'void',
  'panel_delete_customer_note': 'void',
  'panel_delete_discount_code': 'void',
  'panel_delete_hours': 'void',
  'panel_delete_inventory_container': 'void',
  'panel_delete_inventory_invoice': 'void',
  'panel_delete_shift': 'void',
  'panel_delete_vehicle': 'void',
  'panel_delete_vehicle_note': 'void',
  'panel_inventory_delete_doc': 'void',
  'panel_inventory_save_doc': 'uuid',
  'panel_inventory_set': 'void',
  'panel_propose_hours': 'void',
  'panel_read_announcement': 'void',
  'panel_remove_waitlist': 'void',
  'panel_reply_review': 'void',
  'panel_save_announcement': 'uuid',
  'panel_save_calendar_event': 'uuid',
  'panel_save_discount_code': 'uuid',
  'panel_save_guest_code_rule': 'void',
  'panel_save_inventory_container': 'uuid',
  'panel_save_label_template': 'void',
  'panel_save_schedule': 'integer',
  'panel_save_shift': 'void',
  'panel_save_vehicle': 'uuid',
  'panel_set_cash_float': 'void',
  'panel_set_day_off': 'void',
  'panel_set_delivery_platforms': 'void',
  'panel_set_deposit': 'void',
  'panel_set_event_discounts': 'void',
  'panel_set_event_menu': 'void',
  'panel_set_hours': 'void',
  'panel_set_ingredient_menu_items': 'void',
  'panel_set_inventory_invoice_paid': 'void',
  'panel_set_inventory_period': 'void',
  'panel_set_kitchen_config': 'void',
  'panel_set_listed': 'void',
  'panel_set_member_positions': 'void',
  'panel_set_menu_item_ingredients': 'void',
  'panel_set_restaurant_location': 'void',
  'panel_set_staff_rate': 'void',
  'panel_set_staff_status': 'integer',
  'panel_set_table_active': 'integer',
  'panel_set_vehicle_check': 'void',
  'panel_set_vehicle_day': 'void',
  'panel_set_waiter_settlement': 'void',
};

/// Zmiany, których bez bazy nie da się zrobić dobrze, z powodem dla obsługi.
const _refusals = {
  'panel_close_day': 'Dzień zakończysz, gdy wróci internet i zapisane rachunki trafią do bazy.',
  'panel_order_set_discount': 'Kod rabatowy sprawdza baza. Dodasz go, gdy wróci internet.',
  'panel_redeem_gift_card': 'Kartę podarunkową sprawdza baza. Użyjesz jej, gdy wróci internet.',
  'panel_new_login_token': 'Kod QR działa tylko z internetem. Zaloguj się kodem pracownika.',
  'staff_end_shift': 'Zmianę zakończ teraz kodem pracownika.',
};

const _refusal = 'Brak internetu. Tego nie zapiszę bez połączenia z bazą.';

OfflineCall offlineCall(String fn) {
  if (OrderBook.calls.contains(fn) || shownCalls.contains(fn)) return OfflineCall.shown;
  return queuedCalls.containsKey(fn) ? OfflineCall.queued : OfflineCall.refused;
}

String refusalFor(String fn) => _refusals[fn] ?? _refusal;

/// Tabele, które panel zapisuje wprost. Nowy wiersz dostaje numer (id) z panelu, więc powtórka go nie podwoi.
const offlineTables = {
  'dining_tables',
  'floor_elements',
  'floor_walls',
  'floor_zones',
  'inventory_items',
  'menu_items',
  'menu_sections',
  'opening_exceptions',
  'restaurants',
  'staff_availability',
  'staff_members',
  'staff_positions',
};

/// Tabele bez kolumny `id`.
const tablesWithoutId = {'opening_exceptions'};

/// Odczyty, których panel nie trzyma na dysku: kody i konta pracowników, dane właściciela, jednorazowe kody.
const secretReads = {
  'panel_staff_codes',
  'panel_staff_accounts',
  'panel_login_token_status',
  'panel_customer_app_address',
  'panel_ksef_check',
  'panel_fraud_ip_input',
  'panel_order_risks',
  'restaurant_owner_details',
};

/// Liczby, które bez zaległych rachunków byłyby błędne.
const freshOnlyReads = {
  'panel_waiter_settlements',
  'panel_courier_settlements',
  'panel_export_day',
  'panel_export_month',
};

/// Funkcje panelu, które tylko czytają (w bazie `stable`). Bez internetu odpowiada na nie ostatni odczyt.
const readCalls = {
  'panel_activity',
  'panel_announcements',
  'panel_business_day',
  'panel_courier_days',
  'panel_courier_history',
  'panel_courier_settlements',
  'panel_couriers',
  'panel_customer_app_address',
  'panel_customer_history',
  'panel_customer_lookup',
  'panel_customers',
  'panel_day_settings',
  'panel_day_summary',
  'panel_delivery_map',
  'panel_discount_suggestions',
  'panel_export_day',
  'panel_export_month',
  'panel_fiscal_pending',
  'panel_gift_cards',
  'panel_guest_code_rules',
  'panel_inventory_counts',
  'panel_inventory_docs',
  'panel_inventory_invoices',
  'panel_inventory_stock',
  'panel_inventory_usage',
  'panel_invoice',
  'panel_invoices',
  'panel_kitchen_stats',
  'panel_ksef_check',
  'panel_label_template',
  'panel_login_token_status',
  'panel_member_stats',
  'panel_my_permissions',
  'panel_my_restaurants',
  'panel_occasion_stats',
  'panel_order_due',
  'panel_order_risks',
  'panel_order_search',
  'panel_reservations',
  'panel_restaurant_location',
  'panel_reviews',
  'panel_sales_stats',
  'panel_staff_accounts',
  'panel_staff_codes',
  'panel_stats',
  'panel_team_stats',
  'panel_team_summary',
  'panel_time_machine',
  'panel_time_machine_day',
  'panel_vehicle_checks',
  'panel_vehicle_days',
  'panel_waiter_settlements',
  'panel_waitlist',
};
