import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/data/repository.dart';
import 'package:table_panel/features/kitchen/kitchen_screen.dart';

// Zbijanie po sztuce (0113, 10.12.2026, prośba użytkownika: „ktoś zamówił dwie te same pizze, w kuchni pokazuje
// 2×, ale zbija się jedna”). Udawana baza robi to samo co `panel_kitchen_units`.

const _restaurant = PanelRestaurant(id: 'r1', name: 'Lokal', city: 'Białystok', isPro: true, role: StaffRole.owner);

class _Repo implements PanelRepository {
  _Repo(this.rows);

  final List<Map<String, dynamic>> rows;
  final calls = <List<({String id, int delta})>>[];

  @override
  Future<List<KitchenTicket>> kitchenTickets(String restaurantId) async => KitchenTicket.fromRows(rows);

  @override
  Future<int> kitchenUnits(List<({String id, int delta})> changes) async {
    calls.add(changes);
    for (final c in changes) {
      final row = rows.firstWhere((r) => r['id'] == c.id);
      final qty = row['quantity'] as int;
      final ready = row['status'] == 'ready';
      final current = ready ? qty : (row['kitchen_done'] as int).clamp(0, qty - 1);
      final next = (current + c.delta).clamp(0, qty);
      if (next >= qty) {
        row['status'] = 'ready';
        row['kitchen_done'] = qty;
        row['recalled_at'] = null;
      } else {
        if (ready) {
          row['status'] = 'sent';
          row['recalled_at'] = DateTime.now().toUtc().toIso8601String();
        }
        row['kitchen_done'] = next;
      }
    }
    return changes.length;
  }

  @override
  void Function() watchOrders(
    String restaurantId, {
    required void Function() onChange,
    required void Function(LiveStatus status) onStatus,
  }) {
    // Jak Supabase: stan połączenia przychodzi później, nie w trakcie budowania.
    Future.microtask(() => onStatus(LiveStatus.live));
    return () {};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _row(String id, String name, int quantity, String sentAt) => {
  'id': id,
  'order_id': 'o1',
  'name': name,
  'quantity': quantity,
  'unit_price_grosze': 3000,
  'vat_rate': 8,
  'course': 1,
  'status': 'sent',
  'kitchen_done': 0,
  'created_at': sentAt,
  'sent_at': sentAt,
  'orders': {'table_id': null, 'status': 'open', 'kind': 'pickup', 'number': 7, 'customer_name': 'Ola'},
};

Future<_Repo> _boot(WidgetTester tester) async {
  await tester.runAsync(() async {
    await initializeDateFormatting('pl_PL');
    final loader = FontLoader('packages/table_core/Geist');
    for (final weight in ['Regular', 'Medium', 'SemiBold']) {
      loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
    }
    await loader.load();
  });
  tester.view.physicalSize = const Size(1600, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppColors.use(PanelPalette.dark);
  final sent = DateTime.now().subtract(const Duration(minutes: 2)).toUtc().toIso8601String();
  final repo = _Repo([_row('pizza', 'Margherita', 2, sent), _row('zupa', 'Pomidorowa', 1, sent)]);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currentRestaurantProvider.overrideWithValue(_restaurant),
        memberPermissionsProvider.overrideWithValue(const {'kitchen', 'orders'}),
        repositoryProvider.overrideWithValue(repo),
        kitchenConfigProvider.overrideWith((ref, id) async => const KitchenConfig()),
        kitchenStatsProvider.overrideWith((ref, id) async => const KitchenStats()),
        tablesProvider.overrideWith((ref, id) async => const <DiningTable>[]),
      ],
      child: MaterialApp(
        theme: PanelTheme.build(PanelPalette.dark),
        home: const Scaffold(body: KitchenScreen()),
      ),
    ),
  );
  await _settle(tester);
  return repo;
}

/// Ekran kuchni ma zegar co sekundę, więc zamiast `pumpAndSettle` kilka klatek.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('2× pizza: stuknięcie zbija jedną sztukę, druga kończy pozycję, stuknięcie zbitej cofa jedną', (tester) async {
    final repo = await _boot(tester);
    expect(find.text('2×'), findsOneWidget);

    await tester.tap(find.text('Margherita'));
    await _settle(tester);
    expect(repo.calls.last, [(id: 'pizza', delta: 1)]);
    // Została jedna pizza do zrobienia.
    expect(find.text('Zbite 1 z 2'), findsOneWidget);
    expect(find.text('2×'), findsNothing);
    expect(find.text('1×'), findsNWidgets(2));
    expect(repo.rows.first['status'], 'sent');

    await tester.tap(find.text('Margherita'));
    await _settle(tester);
    expect(repo.calls.last, [(id: 'pizza', delta: 1)]);
    expect(repo.rows.first['status'], 'ready');
    // Zbita w całości: znów „2×”, przekreślona, bilecik został przez zupę.
    expect(find.text('Zbite 1 z 2'), findsNothing);
    expect(find.text('2×'), findsOneWidget);

    await tester.tap(find.text('Margherita'));
    await _settle(tester);
    expect(repo.calls.last, [(id: 'pizza', delta: -1)]);
    expect(repo.rows.first['status'], 'sent');
    expect(repo.rows.first['kitchen_done'], 1);
    expect(find.text('Zbite 1 z 2'), findsOneWidget);
  });

  testWidgets('„Gotowe” zbija resztę sztuk, cofnięcie wraca do zbitych wcześniej', (tester) async {
    final repo = await _boot(tester);
    await tester.tap(find.text('Margherita'));
    await _settle(tester);

    await tester.tap(find.text('Gotowe'));
    await _settle(tester);
    expect(repo.calls.last, [(id: 'pizza', delta: 1), (id: 'zupa', delta: 1)]);
    expect(find.text('Margherita'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await _settle(tester);
    expect(repo.calls.last, [(id: 'pizza', delta: -1), (id: 'zupa', delta: -1)]);
    expect(repo.rows.first['kitchen_done'], 1);
    expect(repo.rows.last['kitchen_done'], 0);
    expect(find.text('Zbite 1 z 2'), findsOneWidget);
  });
}
