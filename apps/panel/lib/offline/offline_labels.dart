import 'offline_data.dart';
import 'offline_op.dart';

const _labels = {
  'panel_open_order': 'Nowy rachunek',
  'panel_add_order_item': 'Dodane danie',
  'panel_update_order_item': 'Zmiana dania',
  'panel_send_order': 'Wysłanie na kuchnię',
  'panel_set_order_guests': 'Liczba gości',
  'panel_set_items_guest': 'Podział na osoby',
  'panel_cancel_order': 'Anulowanie rachunku',
  'panel_move_order': 'Przeniesienie rachunku',
  'panel_kitchen_set': 'Danie w kuchni',
  'panel_kitchen_units': 'Danie w kuchni',
  'panel_serve_items': 'Wydanie dań',
  'panel_settle_order': 'Zapłata za rachunek',
  'panel_pay_items': 'Zapłata za część rachunku',
  'panel_takeaway_create': 'Nowe zamówienie',
  'panel_takeaway_update': 'Dane zamówienia',
  'panel_takeaway_submit': 'Przyjęcie zamówienia',
  'panel_takeaway_accept': 'Przyjęcie zamówienia',
  'panel_takeaway_reject': 'Odrzucenie zamówienia',
  'panel_takeaway_discard': 'Usunięcie zamówienia',
  'panel_takeaway_ready': 'Zamówienie gotowe',
  'panel_takeaway_handed': 'Wydanie zamówienia',
  'panel_takeaway_finish': 'Zakończenie zamówienia',
  'panel_takeaway_cancel': 'Anulowanie zamówienia',
  'panel_takeaway_assign': 'Wybór kierowcy',
  'panel_takeaway_edit': 'Edycja kursu',
  'panel_takeaway_merge': 'Połączenie zamówień',
  'panel_takeaway_split': 'Rozdzielenie zamówień',
  'panel_courier_returned': 'Powrót kierowcy',
  'panel_delivery_problem_resolve': 'Problem z dostawą',
  'panel_fiscal_claim': 'Paragon',
  'panel_fiscal_done': 'Paragon',
  'panel_fiscal_release': 'Paragon',
  'panel_create_reservation': 'Nowa rezerwacja',
  'panel_set_reservation_status': 'Stan rezerwacji',
  'panel_set_staff_note': 'Notatka do rezerwacji',
  'panel_move_reservation': 'Przeniesienie rezerwacji',
  'panel_cancel_reservations': 'Odwołanie rezerwacji',
  'panel_set_menu_item_available': 'Dostępność dania',
  'panel_add_petty': 'Petty cash',
  'panel_delete_petty': 'Petty cash',
  'panel_save_day_report': 'Raport dnia',
  'panel_set_shift_position': 'Stanowisko na zmianie',
  'panel_offline_shift': 'Zmiana pracownika',
};

const _tables = {
  'dining_tables': 'Stoliki',
  'floor_elements': 'Plan sali',
  'floor_walls': 'Plan sali',
  'floor_zones': 'Plan sali',
  'inventory_items': 'Składnik',
  'menu_items': 'Danie w menu',
  'menu_sections': 'Dział menu',
  'opening_exceptions': 'Godziny otwarcia',
  'restaurants': 'Ustawienia lokalu',
  'staff_availability': 'Dostępność pracownika',
  'staff_members': 'Pracownik',
  'staff_positions': 'Stanowisko',
};

/// Nazwa zmiany na liście: co to było i czego dotyczyło, np. „Dodane danie: Żurek”, „Wydanie zamówienia nr 12”.
String offlineLabel(OfflineOp op, OfflineData data) {
  final name = op.isTable ? _tables[op.table] ?? 'Zmiana' : _labels[op.fn] ?? 'Zmiana w panelu';
  final a = op.args;
  if (a['p_menu_item_id'] ?? a['p_item_id'] case final String id) {
    final dish = data.menuItem(id)?['name'];
    if (dish != null) return '$name: $dish';
  }
  if (a['p_guest_name'] case final String guest when guest.isNotEmpty) return '$name: $guest';
  if (a['p_member_id'] case final String member when op.fn == 'panel_offline_shift') {
    return '$name: ${data.memberName(member) ?? ''}';
  }
  final number = op.number ?? data.book.orders['${a['p_order_id']}']?['number'];
  return number == null ? name : '$name nr $number';
}
