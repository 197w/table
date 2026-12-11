import 'package:flutter_test/flutter_test.dart';
import 'package:table_panel/data/models.dart';

DaySummary _summary({
  int card = 50000,
  int tipsCard = 2000,
  int online = 10000,
  int other = 0,
  int kaucja = 1500,
  int ordersNet = 40,
  int revenueNet = 92593,
}) => DaySummary(
  revenueGrosze: 100000,
  orders: 42,
  dineIn: 30,
  takeaway: 12,
  cashGrosze: 40000,
  cardGrosze: card,
  cardOnlineGrosze: online,
  otherGrosze: other,
  cancelled: 3,
  pettyOutGrosze: 0,
  pettyInGrosze: 0,
  petty: const [],
  tipsCardGrosze: tipsCard,
  ordersNet: ordersNet,
  revenueNetGrosze: revenueNet,
  kaucjaGrosze: kaucja,
  kaucjaCount: 30,
);

void main() {
  test('zamknięcie dnia 02:00: 01:30 to jeszcze poprzedni dzień, 02:30 już następny', () {
    const close = Duration(hours: 2);
    expect(parseDayClose('02:00'), close);
    expect(parseDayClose('00:00'), Duration.zero);
    expect(parseDayClose(null), Duration.zero);
    expect(businessDayOf(DateTime(2026, 11, 8, 1, 30), close), DateTime(2026, 11, 7));
    expect(businessDayOf(DateTime(2026, 11, 8, 2, 30), close), DateTime(2026, 11, 8));
    expect(businessDayOf(DateTime(2026, 11, 8, 1, 30), Duration.zero), DateTime(2026, 11, 8));
    expect(businessDayStart(DateTime(2026, 11, 7), close), DateTime(2026, 11, 7, 2));

    final order = UnclosedOrder(order: PanelOrder(id: 'o', openedAt: DateTime(2026, 11, 7, 23), items: const []));
    // Otwarte o 23:00, teraz 01:30: przy zamknięciu dnia 02:00 to ten sam dzień, przy północy już wcześniejszy.
    expect(order.fromEarlierDay(DateTime(2026, 11, 8, 1, 30), close), isFalse);
    expect(order.fromEarlierDay(DateTime(2026, 11, 8, 1, 30)), isTrue);
  });

  test('gotówka do koperty: raport minus online, terminale bez napiwków, inne i kaucja', () {
    final s = _summary(other: 3000);
    expect(envelopeCash(s, fiscalGrosze: null), isNull);
    // Bez wpisanych terminali: karty z panelu (50 000 + napiwki 2000) minus napiwki = 50 000.
    final fromPanel = envelopeCash(s, fiscalGrosze: 100000)!;
    expect(fromPanel.terminals, 50000);
    expect(fromPanel.total, 100000 - 10000 - 50000 - 3000 - 1500);
    // Wpisane terminale (z napiwkami kartą): odejmujemy je bez napiwków.
    final fromTerminals = envelopeCash(s, fiscalGrosze: 100000, terminalsGrosze: 53000)!;
    expect(fromTerminals.terminals, 51000);
    expect(fromTerminals.total, 100000 - 10000 - 51000 - 3000 - 1500);
  });

  test('średni rachunek: netto z raportu przez zamówienia netto, bez raportu netto z panelu', () {
    final s = _summary();
    expect(averageBill(s, fiscalNetGrosze: 80000), (grosze: 2000, fromReport: true));
    expect(averageBill(s), (grosze: 2315, fromReport: false));
    expect(averageBill(_summary(ordersNet: 0)), isNull);
  });

  test('podsumowanie dnia czyta zamówienia netto, kaucję i netto z raportu', () {
    final s = DaySummary.fromJson({
      'revenue': 1000,
      'orders': 3,
      'orders_net': 2,
      'revenue_net': 926,
      'kaucja_grosze': 150,
      'kaucja_count': 3,
      'day_close': '02:00',
      'report': {'fiscal_grosze': 1000, 'fiscal_net_grosze': 900, 'terminals': []},
    });
    expect(s.ordersNet, 2);
    expect(s.revenueNetGrosze, 926);
    expect(s.kaucjaGrosze, 150);
    expect(s.kaucjaCount, 3);
    expect(s.dayClose, '02:00');
    expect(s.report?.fiscalNetGrosze, 900);
    expect(InventoryItem.fromJson({'id': 'i', 'name': 'Cola 0,5 l', 'unit': 'szt', 'capacity': 1, 'deposit_grosze': 50}).depositGrosze, 50);
    expect(PanelRestaurant.fromJson({'id': 'r', 'name': 'REVE', 'day_close': '02:00'}).dayClose, const Duration(hours: 2));
  });

  test('dzień lokalu z bazy: bieżący, zakończony i według zegara', () {
    final open = BusinessDay.fromJson({
      'day': '2026-12-10',
      'open_day': '2026-12-10',
      'starts': '2026-12-09T22:41:00Z',
      'ends': null,
    });
    expect(open.day, DateTime(2026, 12, 10));
    expect(open.openDay, DateTime(2026, 12, 10));
    expect(open.startsAt.toUtc(), DateTime.utc(2026, 12, 9, 22, 41));
    expect(open.endsAt, isNull);
    expect(open.closed, isFalse);

    final closed = BusinessDay.fromJson({
      'day': '2026-12-09',
      'open_day': '2026-12-10',
      'starts': '2026-12-08T22:30:00Z',
      'ends': '2026-12-09T22:41:00Z',
      'closed_at': '2026-12-09T22:41:00Z',
      'closed_by_name': 'Kasia',
    });
    expect(closed.closed, isTrue);
    expect(closed.closedBy, 'Kasia');
    expect(closed.endsAt!.toUtc(), DateTime.utc(2026, 12, 9, 22, 41));
    expect(closed == BusinessDay.fromJson({...{
      'day': '2026-12-09',
      'open_day': '2026-12-10',
      'starts': '2026-12-08T22:30:00Z',
      'ends': '2026-12-09T22:41:00Z',
      'closed_at': '2026-12-09T22:41:00Z',
      'closed_by_name': 'Kasia',
    }}), isTrue);

    // Bez bazy: 01:30 przy zamknięciu dnia 02:00 to jeszcze poprzedni dzień, od 02:00 tego dnia.
    final clock = BusinessDay.clock(DateTime(2026, 12, 11, 1, 30), const Duration(hours: 2));
    expect(clock.day, DateTime(2026, 12, 10));
    expect(clock.openDay, DateTime(2026, 12, 10));
    expect(clock.startsAt, DateTime(2026, 12, 10, 2));
  });

  test('raport dnia: płatności online, nominały i zakończenie', () {
    final s = DaySummary.fromJson({
      'revenue': 1000,
      'orders': 3,
      'open_day': '2026-12-11',
      'takeaway_online': 52000,
      'takeaway_online_count': 7,
      'cash_float': 50000,
      'report': {
        'fiscal_grosze': 1000,
        'online_grosze': 1234,
        'cash_counts': {'20000': 2, '50': 3, 'zle': 4},
        'closed_at': '2026-12-10T22:41:00Z',
        'closed_by_name': 'Kasia',
        'terminals': [],
      },
    });
    expect(s.openDay, DateTime(2026, 12, 11));
    expect(s.takeawayOnlineGrosze, 52000);
    expect(s.takeawayOnlineCount, 7);
    expect(s.cashFloatGrosze, 50000);
    final r = s.report!;
    expect(r.onlineGrosze, 1234);
    expect(r.cashCounts, {20000: 2, 50: 3});
    expect(r.closedAt!.toUtc(), DateTime.utc(2026, 12, 10, 22, 41));
    expect(r.closedBy, 'Kasia');
    expect(DaySummary.fromJson({'revenue': 0}).report, isNull);
  });

  test('nominały: podpisy i suma', () {
    expect(cashDenominations.first, 50000);
    expect(cashDenominations.last, 1);
    expect(cashDenominations, hasLength(15));
    expect(denominationLabel(50000), '500 zł');
    expect(denominationLabel(100), '1 zł');
    expect(denominationLabel(50), '50 gr');
    expect(denominationLabel(1), '1 gr');
    expect(cashCountsTotal({20000: 8, 5000: 2, 100: 1, 2: 4}), 160000 + 10000 + 100 + 8);
    expect(cashCountsTotal(const {}), 0);
  });

  test('koperta z petty cash i płatnościami online z raportu, powinno być w kasie z gotówką na następny dzień', () {
    const s = DaySummary(
      revenueGrosze: 100000,
      orders: 42,
      dineIn: 30,
      takeaway: 12,
      cashGrosze: 40000,
      cardGrosze: 50000,
      cardOnlineGrosze: 10000,
      otherGrosze: 0,
      cancelled: 0,
      pettyOutGrosze: 4500,
      pettyInGrosze: 20000,
      petty: [],
      tipsCardGrosze: 2000,
      kaucjaGrosze: 1500,
      cashFloatGrosze: 50000,
    );
    // Bez wpisanych płatności online: z panelu.
    final panel = envelopeCash(s, fiscalGrosze: 100000)!;
    expect(panel.onlineEntered, isFalse);
    expect(panel.online, 10000);
    expect(panel.pettyOut, 4500);
    expect(panel.pettyIn, 20000);
    expect(panel.total, 100000 - 10000 - 50000 - 1500 - 4500 + 20000);
    // Wpisane z raportu operatora zastępują kwotę z panelu.
    final entered = envelopeCash(s, fiscalGrosze: 100000, onlineGrosze: 9000)!;
    expect(entered.onlineEntered, isTrue);
    expect(entered.total, panel.total + 1000);
    // Powinno być = Do koperty + gotówka na następny dzień; bez raportu nie ma.
    expect(cashShouldBe(s, panel), panel.total + 50000);
    expect(cashShouldBe(s, null), isNull);
  });

  test('netto (fiskalny) = raport dobowy minus netto z raportu', () {
    expect(fiscalNetDifference(428000, 361500), 66500);
    expect(fiscalNetDifference(null, 361500), isNull);
    expect(fiscalNetDifference(428000, null), isNull);
  });
}
