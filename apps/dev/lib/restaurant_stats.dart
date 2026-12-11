import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:table_core/table_core.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/data/repository.dart';

import 'data.dart';

/// Statystyki lokalu w TableDev (11.12.2026, prośba użytkownika: „dodaj możliwość podpatrzenia wszystkich statystyk
/// restauracji w danej restauracji”): te same ekrany co w panelu (`StatsScreen`: Sprzedaż, Goście, Inwentaryzacja;
/// `TeamStatsScreen`: Statystyki zespołu) w `ProviderScope` z [devStatsOverrides], więc dane idą przez funkcje `dev_*`
/// (0115), które wpuszczają zespół Table do odczytu statystyk jednego lokalu.
///
/// Lokal jest pokazany jak w planie Pro i z wynagrodzeniami, żeby było widać wszystko, co ma w bazie. Repozytorium
/// i lokal muszą być te same między przebudowami (nowa wartość w nadpisaniu pobiera statystyki od nowa).
List<Override> devStatsOverrides(DevStatsRepository repository, PanelRestaurant restaurant) => [
  repositoryProvider.overrideWithValue(repository),
  currentRestaurantProvider.overrideWithValue(restaurant),
  memberPermissionsProvider.overrideWithValue(const {'stats', 'staff'}),
];

/// Lokal TableDev jako lokal panelu dla ekranów statystyk.
PanelRestaurant panelRestaurantOf(DevRestaurant r) =>
    PanelRestaurant(id: r.id, name: r.name, city: r.city ?? '', isPro: true, role: StaffRole.owner, listed: r.listed);

/// Repozytorium panelu tylko ze statystykami: każda metoda woła odpowiednik `dev_*` z tymi samymi parametrami
/// i składa te same modele co panel. Reszta panelu (zapisy, zamówienia, rezerwacje) w TableDev nie działa.
class DevStatsRepository implements PanelRepository {
  DevStatsRepository(this._dev);

  final DevRepository _dev;

  static List<Map<String, dynamic>> _rows(Object? v) => [for (final r in v as List? ?? const []) (r as Map).cast()];

  static Map<String, dynamic> _map(Object? v) => (v as Map? ?? const {}).cast();

  static String _isoDay(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Okres statystyk zespołu jak w panelu: od początku dnia lokalu, ostatnie dni albo bieżący miesiąc.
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

  @override
  Future<List<DayStat>> stats(String restaurantId, int days) async => [
    for (final r in _rows(await _dev.statsRpc('dev_stats', {'p_restaurant_id': restaurantId, 'p_days': days})))
      DayStat.fromJson(r),
  ];

  @override
  Future<List<OccasionStat>> occasionStats(String restaurantId, int days) async => [
    for (final r in _rows(await _dev.statsRpc('dev_occasion_stats', {'p_restaurant_id': restaurantId, 'p_days': days})))
      OccasionStat.fromJson(r),
  ];

  @override
  Future<SalesStats> salesStats(
    String restaurantId,
    int days, {
    List<String> kinds = const [],
    List<String> members = const [],
  }) async => SalesStats.fromJson(
    _map(
      await _dev.statsRpc('dev_sales_stats', {
        'p_restaurant_id': restaurantId,
        'p_days': days,
        if (kinds.isNotEmpty) 'p_kinds': kinds,
        if (members.isNotEmpty) 'p_members': members,
      }),
    ),
  );

  @override
  Future<InventoryUsageReport> inventoryUsage(String restaurantId, int days) async => InventoryUsageReport.fromJson(
    _map(await _dev.statsRpc('dev_inventory_usage', {'p_restaurant_id': restaurantId, 'p_days': days})),
  );

  @override
  Future<List<TeamStat>> teamStats(String restaurantId, TeamPeriod period, {DateTime? dayStart}) async => [
    for (final r in _rows(
      await _dev.statsRpc('dev_team_stats', {'p_restaurant_id': restaurantId, ..._teamPeriod(period, dayStart)}),
    ))
      TeamStat.fromJson(r),
  ];

  @override
  Future<TeamSummary> teamSummary(String restaurantId, TeamPeriod period, {DateTime? dayStart}) async =>
      TeamSummary.fromJson(
        _map(await _dev.statsRpc('dev_team_summary', {'p_restaurant_id': restaurantId, ..._teamPeriod(period, dayStart)})),
      );

  @override
  Future<BusinessDay> businessDay(String restaurantId, [DateTime? day]) async => BusinessDay.fromJson(
    _map(
      await _dev.statsRpc('dev_business_day', {'p_restaurant_id': restaurantId, 'p_day': day == null ? null : _isoDay(day)}),
    ),
  );

  /// Pozostałe metody panelu: w TableDev tylko podgląd statystyk.
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw const AppFailure('W TableDev można tylko oglądać statystyki lokalu.');
}
