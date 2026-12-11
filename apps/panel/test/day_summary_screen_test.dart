import 'dart:async';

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
import 'package:table_panel/features/management/day_screen.dart';

final _day = DateTime(2026, 11, 20);

DaySummary _summary({DayReport? report}) => DaySummary(
  revenueGrosze: 428000,
  orders: 57,
  dineIn: 40,
  takeaway: 17,
  cashGrosze: 112000,
  cardGrosze: 218000,
  cardOnlineGrosze: 74000,
  otherGrosze: 24000,
  cancelled: 3,
  pettyOutGrosze: 4500,
  pettyInGrosze: 20000,
  tipsCashGrosze: 6000,
  tipsCardGrosze: 9000,
  discountsGrosze: 12000,
  ordersNet: 54,
  revenueNetGrosze: 352000,
  kaucjaGrosze: 3600,
  kaucjaCount: 18,
  takeawayOnlineGrosze: 52000,
  takeawayOnlineCount: 7,
  cashFloatGrosze: 50000,
  openDay: _day,
  petty: const [],
  report: report,
);

/// Zapisuje wywołania zapisu i zakończenia dnia.
class _Repo implements PanelRepository {
  final saves = <({int? fiscal, int? cash, int? online, Map<int, int> counts})>[];
  final closed = <DateTime>[];

  @override
  Future<void> saveDayReport(
    String restaurantId,
    DateTime day, {
    int? fiscalGrosze,
    int? fiscalNetGrosze,
    List<TerminalReport> terminals = const [],
    int? cashCountedGrosze,
    String? note,
    String? memberId,
    List<TerminalReport> platforms = const [],
    int? onlineGrosze,
    Map<int, int> cashCounts = const {},
  }) async {
    saves.add((fiscal: fiscalGrosze, cash: cashCountedGrosze, online: onlineGrosze, counts: cashCounts));
  }

  @override
  Future<DateTime> closeDay(String restaurantId, DateTime day, {String? memberId}) async {
    closed.add(day);
    return DateTime(day.year, day.month, day.day + 1);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

UnclosedOrder _open({DateTime? scheduledFor, TakeawayStage? stage}) => UnclosedOrder(
  order: PanelOrder(id: 'o1', openedAt: DateTime(2026, 11, 20, 18), items: const []),
  stage: stage,
  scheduledFor: scheduledFor,
);

/// „Zakończ dzień” na pasku (FilledButton.icon), nie w oknie potwierdzenia.
Finder _closeButton() =>
    find.ancestor(of: find.text('Zakończ dzień'), matching: find.byWidgetPredicate((w) => w is FilledButton));

Future<_Repo> _pump(WidgetTester tester, {DayReport? report, List<UnclosedOrder> unclosed = const []}) async {
  await tester.runAsync(() async {
    await initializeDateFormatting('pl_PL');
    final loader = FontLoader('packages/table_core/Geist');
    for (final weight in ['Regular', 'Medium', 'SemiBold']) {
      loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
    }
    await loader.load();
  });
  tester.view.physicalSize = const Size(1500, 2200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppColors.use(PanelPalette.dark);
  final repo = _Repo();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currentRestaurantProvider.overrideWithValue(
          const PanelRestaurant(id: 'r1', name: 'Lokal', city: 'Białystok', isPro: true, role: StaffRole.owner),
        ),
        repositoryProvider.overrideWithValue(repo),
        openBusinessDayProvider.overrideWith(
          (ref, id) async => BusinessDay(day: _day, openDay: _day, startsAt: DateTime(2026, 11, 19, 23, 10)),
        ),
        daySummaryProvider.overrideWith((ref, q) async => _summary(report: report)),
        unclosedOrdersProvider.overrideWith((ref, id) async => unclosed),
        profileProvider.overrideWith((ref, id) => Completer<RestaurantProfile>().future),
      ],
      child: MaterialApp(
        theme: PanelTheme.build(PanelPalette.dark),
        home: const Scaffold(body: DaySummaryScreen()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

Finder _field(String text) => find.byWidgetPredicate((w) => w is TextField && w.controller?.text == text);

void main() {
  test('liczba zamówień po polsku', () {
    expect(ordersWord(1), '1 zamówienie');
    expect(ordersWord(3), '3 zamówienia');
    expect(ordersWord(12), '12 zamówień');
    expect(ordersWord(57), '57 zamówień');
  });

  testWidgets('podsumowanie dnia: liczby, autozapis, nominały i „Zakończ dzień” z dwoma potwierdzeniami', (
    tester,
  ) async {
    final repo = await _pump(
      tester,
      report: DayReport(
        fiscalGrosze: 428000,
        fiscalNetGrosze: 361500,
        terminals: const [TerminalReport('Terminal sala', 150000), TerminalReport('Terminal bar', 77000)],
        cashCountedGrosze: 170000,
        updatedAt: DateTime(2026, 11, 20, 23, 40),
        updatedBy: 'Kasia',
      ),
    );

    // Zamówienia z lokalu i z dostaw są razem: 57, w tym 40 w lokalu i 17 na wynos.
    expect(find.text('57 zamówień · w lokalu 40 · na wynos 17'), findsOneWidget);
    for (final title in ['Obrót', 'Średni rachunek', 'Do koperty', 'Gotówka w kasie']) {
      expect(find.text(title), findsWidgets, reason: title);
    }
    expect(find.text('Zapisz podsumowanie'), findsNothing);
    expect(find.text('Zapisano automatycznie 23:40 · Kasia'), findsOneWidget);

    // Netto (fiskalny) = raport dobowy − netto z raportu.
    expect(find.text('Netto (fiskalny)'), findsOneWidget);
    expect(find.text(Fmt.price(428000 - 361500)), findsOneWidget);
    // Płatności online: na wynos opłacone online z liczbą zamówień, pole do wpisania.
    expect(find.text('Na wynos opłacone online'), findsOneWidget);
    expect(find.text('7 zamówień'), findsOneWidget);
    expect(find.text('Wpisz online'), findsOneWidget);

    // Do koperty: 4280 − online 740 − terminale bez napiwków 2180 − inne 240 − kaucja 36 − wydatki 45 + wpłaty 200
    // = 1239 zł; powinno być w kasie 1239 + 500 na następny dzień = 1739 zł; policzona 1700 zł.
    const envelope = 428000 - 74000 - 218000 - 24000 - 3600 - 4500 + 20000;
    expect(find.text(Fmt.price(envelope)), findsWidgets);
    expect(find.text(Fmt.price(envelope + 50000)), findsWidgets);
    // Kasa fiskalna i terminale zgadzają się, gotówka w kasie o 39 zł mniej: różnica też w górnym kafelku.
    expect(find.text('Zgadza się'), findsNWidgets(2));
    expect(find.text('Różnica −${Fmt.price(3900)}'), findsOneWidget);
    expect(find.text('−${Fmt.price(3900)}'), findsOneWidget);
    // Napiwki gotówką są poza „Powinno być”.
    expect(find.text('Napiwki gotówką'), findsOneWidget);

    // Liczenie nominałami wpisuje sumę do „Policzona gotówka”.
    await tester.tap(find.text('Policz nominały'));
    await tester.pumpAndSettle();
    expect(find.text('Banknoty'), findsOneWidget);
    expect(find.text('500 zł'), findsOneWidget);
    expect(find.text('1 gr'), findsOneWidget);
    for (final (value, count) in [(20000, '8'), (5000, '2'), (1000, '3'), (200, '4')]) {
      await tester.enterText(find.byKey(ValueKey('nominal-$value')), count);
    }
    await tester.tap(
      find.descendant(of: find.byType(CashCountDialog), matching: find.byTooltip('Więcej')).at(cashDenominations.indexOf(100)),
    );
    await tester.pump();
    expect(find.text('Wpisz ${Fmt.price(173900)}'), findsOneWidget);
    await tester.tap(find.text('Wpisz ${Fmt.price(173900)}'));
    await tester.pumpAndSettle();
    expect(_field('1739'), findsOneWidget);
    expect(find.text('Z nominałów.'), findsOneWidget);
    expect(find.text('Zgadza się'), findsNWidgets(3));
    expect(find.text('Zapisywanie…'), findsOneWidget);

    // Zapis sam po chwili bez pisania, z nominałami.
    await tester.pump(daySaveDelay);
    await tester.pump();
    expect(repo.saves, hasLength(1));
    expect(repo.saves.single.cash, 173900);
    expect(repo.saves.single.counts, {20000: 8, 5000: 2, 1000: 3, 200: 4, 100: 1});
    expect(find.textContaining('Zapisano automatycznie'), findsOneWidget);

    // Zmiana kwoty: znowu „Zapisywanie…”, a po chwili zapis.
    await tester.enterText(_field('4280'), '4300');
    await tester.pump();
    expect(find.text('Zapisywanie…'), findsOneWidget);
    await tester.pump(daySaveDelay);
    await tester.pump();
    expect(repo.saves.last.fiscal, 430000);

    // „Zakończ dzień”: pierwsze okno z kwotami i brakami, drugie: nie da się cofnąć.
    await tester.tap(_closeButton());
    await tester.pumpAndSettle();
    expect(find.textContaining('Zakończyć dzień'), findsOneWidget);
    expect(find.text('Nie wpisano płatności online z raportu operatora.'), findsOneWidget);
    await tester.tap(find.text('Dalej'));
    await tester.pumpAndSettle();
    expect(find.text('Na pewno zakończyć dzień 20.11?'), findsOneWidget);
    expect(repo.closed, isEmpty);
    await tester.tap(find.widgetWithText(TextButton, 'Zakończ dzień'));
    await tester.pumpAndSettle();
    expect(repo.closed, [_day]);
    // Zakończony: tylko do odczytu, bez przycisku.
    expect(find.textContaining('nie da się już zmienić'), findsOneWidget);
    expect(_closeButton(), findsNothing);
    expect(tester.widget<TextField>(_field('4300')).enabled, isFalse);
  });

  testWidgets('pierwsze potwierdzenie „Anuluj” nie kończy dnia', (tester) async {
    final repo = await _pump(tester, report: const DayReport(fiscalGrosze: 428000));
    await tester.tap(_closeButton());
    await tester.pumpAndSettle();
    expect(find.text('Nie wpisano policzonej gotówki.'), findsOneWidget);
    await tester.tap(find.text('Anuluj'));
    await tester.pumpAndSettle();
    expect(repo.closed, isEmpty);
    expect(_closeButton(), findsOneWidget);
  });

  testWidgets('otwarte zamówienie wstrzymuje „Zakończ dzień”, czekające na płatność i na później nie', (
    tester,
  ) async {
    await _pump(tester, unclosed: [_open()]);
    expect(find.text('Najpierw zamknij 1 zamówienie'), findsOneWidget);
    expect(tester.widget<ButtonStyleButton>(_closeButton()).onPressed, isNull);

    final now = DateTime.now();
    expect(_open(stage: TakeawayStage.awaitingPayment).blocksDayEnd(now), isFalse);
    expect(_open(stage: TakeawayStage.accepted, scheduledFor: now.add(const Duration(hours: 2))).blocksDayEnd(now), isFalse);
    expect(
      _open(stage: TakeawayStage.accepted, scheduledFor: now.subtract(const Duration(minutes: 5))).blocksDayEnd(now),
      isTrue,
    );
    expect(_open().openedBefore(DateTime(2026, 11, 20, 19)), isTrue);
    expect(_open().openedBefore(DateTime(2026, 11, 20, 17)), isFalse);
  });

  testWidgets('zakończony dzień: tylko do odczytu, nominały do podglądu', (tester) async {
    await _pump(
      tester,
      report: DayReport(
        fiscalGrosze: 428000,
        cashCountedGrosze: 20000,
        cashCounts: const {20000: 1},
        closedAt: DateTime(2026, 11, 20, 23, 41),
        closedBy: 'Kasia',
      ),
    );
    expect(find.textContaining('Dzień zakończony'), findsWidgets);
    expect(find.textContaining('Kasia'), findsWidgets);
    expect(_closeButton(), findsNothing);
    expect(find.text('Dodaj terminal'), findsNothing);
    expect(tester.widget<TextField>(_field('4280')).enabled, isFalse);
    await tester.tap(find.text('Pokaż nominały'));
    await tester.pumpAndSettle();
    expect(find.text('Zamknij'), findsOneWidget);
    expect(find.text('Wyczyść'), findsNothing);
  });
}
