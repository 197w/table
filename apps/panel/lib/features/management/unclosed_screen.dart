import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../app/app.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../shared/panel_widgets.dart';
import '../../shared/side_panel.dart';
import '../orders/settle_dialog.dart';

const _tabular = [FontFeature.tabularFigures()];

const _openedWidth = 170.0;
const _amountWidth = 110.0;
const _actionsWidth = 290.0;

/// Management → Niezamknięte zamówienia: otwarte rachunki na sali i niezakończone zamówienia na wynos (dostawy
/// i odbiór) ze wszystkich dni, najstarsze pierwsze. Od 03.12.2026 w nowym układzie (prośba użytkownika:
/// „Niezamknięte zamówienia zaktualizuj do nowego UI”): po lewej panel z wyszukiwaniem i filtrami (Rodzaj: Na sali,
/// Na wynos, Dostawy; Kiedy: z poprzednich dni, dzisiaj), po prawej liczby i tabela. Te z poprzednich dni są
/// na czerwono, bo zwykle ktoś zapomniał zamknąć rachunek. Każde zamówienie, także dostawę w drodze, można stąd
/// zamknąć („Zamknij”, przy gotówce i karcie przy odbiorze z wyborem, jak gość zapłacił) albo anulować („Anuluj”);
/// „Otwórz” prowadzi do jego zakładki. Uprawnienie „Podsumowanie dnia”, zamykanie i anulowanie „Zamykanie rachunków”.
class UnclosedOrdersScreen extends ConsumerStatefulWidget {
  const UnclosedOrdersScreen({super.key});

  @override
  ConsumerState<UnclosedOrdersScreen> createState() => _UnclosedOrdersScreenState();
}

class _UnclosedOrdersScreenState extends ConsumerState<UnclosedOrdersScreen> {
  final _search = TextEditingController();
  final _kinds = <OrderKind>{};
  final _when = <bool>{};
  final _closed = <String>{};
  bool _panelOpen = true;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggle<T>(Set<T> set, T value) => setState(() => set.contains(value) ? set.remove(value) : set.add(value));

  @override
  Widget build(BuildContext context) {
    final restaurant = ref.watch(currentRestaurantProvider);
    if (restaurant == null) return const LoadingView();
    final async = ref.watch(unclosedOrdersProvider(restaurant.id));
    final tables = ref.watch(tablesProvider(restaurant.id)).value ?? const <DiningTable>[];
    final labels = {for (final t in tables) ?t.id: '${t.isSeat ? 'Miejsce' : 'Stolik'} ${t.label}'};
    String labelOf(PanelOrder o) => o.takeawayLabel ?? labels[o.tableId] ?? 'Bez stolika';
    final all = async.value ?? const <UnclosedOrder>[];
    // Z poprzednich dni: otwarte przed początkiem bieżącego dnia lokalu (od 0114 dzień kończy „Zakończ dzień”).
    final dayStart = ref.watch(businessDayProvider(restaurant.id).select((d) => d.startsAt));
    bool earlierOf(UnclosedOrder o) => o.openedBefore(dayStart);

    final query = _search.text.trim().toLowerCase();
    bool matches(UnclosedOrder e) {
      if (query.isEmpty) return true;
      final o = e.order;
      return [
        labelOf(o),
        ?o.customerName,
        ?o.customerCompany,
        ?o.customerPhone,
        ?o.deliveryAddress,
        ?e.openedBy,
        ?e.courierName,
      ].any((t) => t.toLowerCase().contains(query));
    }

    final visible = [
      for (final o in all)
        if ((_kinds.isEmpty || _kinds.contains(o.order.kind)) &&
            (_when.isEmpty || _when.contains(earlierOf(o))) &&
            matches(o))
          o,
    ];
    final earlierAll = all.where(earlierOf).toList();

    final panel = SidePanel(
      header: const PanelTitle(icon: AppIcons.hourglass, title: 'Niezamknięte zamówienia'),
      search: _search,
      searchHint: 'Szukaj zamówienia',
      onSearch: () => setState(() {}),
      children: [
        FilterSection(
          title: 'Rodzaj',
          first: true,
          open: !_closed.contains('kind'),
          onToggle: () => _toggle(_closed, 'kind'),
          options: [
            for (final (kind, label, color) in const [
              (OrderKind.dineIn, 'Na sali', TileColors.green),
              (OrderKind.pickup, 'Na wynos', TileColors.blue),
              (OrderKind.delivery, 'Dostawy', TileColors.violet),
            ])
              (
                label: label,
                count: all.where((o) => o.order.kind == kind).length,
                checked: _kinds.contains(kind),
                onChanged: (_) => _toggle(_kinds, kind),
                dot: color,
              ),
          ],
        ),
        FilterSection(
          title: 'Kiedy',
          open: !_closed.contains('when'),
          onToggle: () => _toggle(_closed, 'when'),
          options: [
            (
              label: 'Z poprzednich dni',
              count: earlierAll.length,
              checked: _when.contains(true),
              onChanged: (_) => _toggle(_when, true),
              dot: TileColors.rose,
            ),
            (
              label: 'Dzisiaj',
              count: all.length - earlierAll.length,
              checked: _when.contains(false),
              onChanged: (_) => _toggle(_when, false),
              dot: null,
            ),
          ],
        ),
      ],
    );

    final content = async.when(
      skipLoadingOnReload: true,
      loading: () => const LoadingView(),
      error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(unclosedOrdersProvider(restaurant.id))),
      data: (orders) => orders.isEmpty
          ? MessageView(
              icon: AppIcons.checkCircle.duotone,
              title: 'Wszystko zamknięte',
              message: 'Nie ma otwartych rachunków ani niezakończonych zamówień na wynos.',
            )
          : Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 32, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: StatTile(
                          label: 'Niezamknięte',
                          value: '${orders.length}',
                          hint: 'rachunki i zamówienia na wynos',
                          icon: AppIcons.hourglass,
                          color: TileColors.blue,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: StatTile(
                          label: 'Z poprzednich dni',
                          value: '${earlierAll.length}',
                          hint: earlierAll.isEmpty
                              ? 'wszystkie są z dzisiaj'
                              : 'najstarsze z ${Fmt.dayShort(earlierAll.first.order.openedAt)}',
                          icon: AppIcons.warning,
                          color: earlierAll.isEmpty ? TileColors.green : TileColors.rose,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: StatTile(
                          label: 'Do rozliczenia',
                          value: Fmt.price(orders.fold(0, (s, o) => s + o.order.netBillGrosze)),
                          hint: 'suma pozycji z dostawą',
                          icon: AppIcons.receipt,
                          color: TileColors.amber,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: _UnclosedTable(
                      orders: visible,
                      labelOf: labelOf,
                      earlierOf: earlierOf,
                      restaurantId: restaurant.id,
                    ),
                  ),
                ],
              ),
            ),
    );

    return SidePanelLayout(
      open: _panelOpen,
      onToggle: () => setState(() => _panelOpen = !_panelOpen),
      panel: panel,
      content: content,
    );
  }
}

/// Tabela niezamkniętych: zamówienie, klient i pozycje, kiedy otwarte, kwota i akcje.
class _UnclosedTable extends StatelessWidget {
  const _UnclosedTable({
    required this.orders,
    required this.labelOf,
    required this.earlierOf,
    required this.restaurantId,
  });

  final List<UnclosedOrder> orders;
  final String Function(PanelOrder) labelOf;
  final bool Function(UnclosedOrder) earlierOf;
  final String restaurantId;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 40,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                tableHead(context, 'Zamówienie', 3),
                tableHead(context, 'Klient i pozycje', 4),
                tableHead(context, 'Otwarte', 0, width: _openedWidth),
                tableHead(context, 'Kwota', 0, width: _amountWidth, align: TextAlign.right),
                const SizedBox(width: _actionsWidth),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: AppColors.ring),
        Expanded(
          child: orders.isEmpty
              ? Center(
                  child: Text(
                    'Nic nie znaleziono. Zmień wyszukiwanie albo filtry po lewej.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
                  ),
                )
              : ListView.separated(
                  itemCount: orders.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: AppColors.ring),
                  itemBuilder: (context, i) {
                    final o = orders[i];
                    return _OrderTile(
                      entry: o,
                      label: labelOf(o.order),
                      earlier: earlierOf(o),
                      restaurantId: restaurantId,
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// Jak długo zamówienie jest otwarte: „25 min”, „3 h 10 min”, „2 dni”.
String openFor(Duration d) {
  if (d.inDays >= 1) return d.inDays == 1 ? '1 dzień' : '${d.inDays} dni';
  if (d.inHours >= 1) return '${d.inHours} h ${d.inMinutes % 60} min';
  return '${d.inMinutes.clamp(0, 59)} min';
}

/// Pozycje w skrócie: ile wszystkich i co jeszcze się z nimi dzieje.
String itemsSummary(PanelOrder o) {
  int count(OrderItemStatus s) => o.items.where((i) => i.status == s).fold(0, (sum, i) => sum + i.quantity);
  final all = o.active.fold(0, (sum, i) => sum + i.quantity);
  return [
    all == 0
        ? 'bez pozycji'
        : '$all ${all == 1
              ? 'pozycja'
              : (all % 10 >= 2 && all % 10 <= 4 && (all % 100 < 12 || all % 100 > 14))
              ? 'pozycje'
              : 'pozycji'}',
    if (count(OrderItemStatus.fresh) > 0) 'niewysłane: ${count(OrderItemStatus.fresh)}',
    if (count(OrderItemStatus.sent) > 0) 'na kuchni: ${count(OrderItemStatus.sent)}',
    if (count(OrderItemStatus.ready) > 0) 'do wydania: ${count(OrderItemStatus.ready)}',
  ].join(' · ');
}

/// Wiersz tabeli: rachunek albo zamówienie na wynos z akcjami. Z poprzednich dni na czerwono.
class _OrderTile extends ConsumerWidget {
  const _OrderTile({required this.entry, required this.label, required this.earlier, required this.restaurantId});

  final UnclosedOrder entry;
  final String label;
  final bool earlier;
  final String restaurantId;

  /// Zakładka, w której to zamówienie się obsługuje.
  String get _route {
    final o = entry.order;
    return switch (entry.stage) {
      null => o.tableId == null ? PanelRoutes.orders : '${PanelRoutes.orders}?stolik=${o.tableId}',
      TakeawayStage.draft => PanelRoutes.orders,
      _ => o.kind == OrderKind.pickup ? PanelRoutes.pickup : PanelRoutes.deliveries,
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final o = entry.order;
    final stage = entry.stage;
    final permissions = ref.watch(memberPermissionsProvider);
    final canOpen = canOpenRoute(_route, permissions);
    final canClose = permissions.contains('orders_close');
    // Rachunek na sali z pozycjami albo przyjęte zamówienie na wynos (szkic i czekające na płatność tylko anulować).
    final canSettle =
        canClose &&
        (stage == null
            ? o.active.isNotEmpty
            : stage != TakeawayStage.draft && stage != TakeawayStage.awaitingPayment);
    final (icon, color) = switch (o.kind) {
      OrderKind.dineIn => (AppIcons.forkKnife, TileColors.green),
      OrderKind.delivery => (AppIcons.moped, TileColors.violet),
      OrderKind.pickup => (AppIcons.shoppingBag, TileColors.blue),
    };
    final customer = [
      ?(o.customerName ?? o.customerCompany),
      if (o.customerPhone != null) Fmt.phone(o.customerPhone),
    ].join(' · ');
    final opened = o.openedAt.toLocal();
    final muted = text.bodySmall?.copyWith(color: AppColors.textMuted);

    return Container(
      color: earlier ? TileColors.rose.withValues(alpha: 0.06) : null,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Row(
              children: [
                IconBadge(icon, color: color, size: 32),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleSmall),
                      const SizedBox(height: 2),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (stage != null)
                            StatusChip(label: stage.label, icon: AppIcons.hourglass, color: AppColors.textMuted),
                          if (entry.paymentNotice case final notice?)
                            StatusChip(
                              label: notice,
                              icon: entry.payOnDelivery ? AppIcons.money : AppIcons.checkCircle,
                              color: entry.payOnDelivery ? TileColors.amber : TileColors.green,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
              ],
            ),
          ),
          Expanded(
            flex: 4,
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    customer.isEmpty ? itemsSummary(o) : customer,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium?.copyWith(fontFeatures: _tabular),
                  ),
                  Text(
                    [
                      if (customer.isNotEmpty) itemsSummary(o),
                      if (o.deliveryAddress != null && o.deliveryAddress!.isNotEmpty) o.deliveryAddress!,
                      if (entry.courierName != null) 'dostawca: ${entry.courierName}',
                      if (entry.openedBy != null) 'otworzył(a): ${entry.openedBy}',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: muted,
                  ),
                ],
              ),
            ),
          ),
          SizedBox(
            width: _openedWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${earlier ? '${Fmt.dayShort(opened)}, ' : ''}${Fmt.time(opened)}',
                  style: text.bodyMedium?.copyWith(
                    color: earlier ? TileColors.rose : null,
                    fontFeatures: _tabular,
                  ),
                ),
                Text(
                  openFor(DateTime.now().difference(opened)),
                  style: muted?.copyWith(color: earlier ? TileColors.rose : null, fontFeatures: _tabular),
                ),
              ],
            ),
          ),
          SizedBox(
            width: _amountWidth,
            child: Text(
              Fmt.price(o.netBillGrosze),
              textAlign: TextAlign.right,
              style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600, fontFeatures: _tabular),
            ),
          ),
          SizedBox(
            width: _actionsWidth,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (canOpen)
                  TextButton(
                    onPressed: () => context.go(_route),
                    style: TextButton.styleFrom(minimumSize: const Size(0, 34)),
                    child: Text(stage == null ? 'Otwórz rachunek' : 'Otwórz'),
                  ),
                if (canClose)
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: AppColors.error, minimumSize: const Size(0, 34)),
                    onPressed: () => _cancel(context, ref),
                    child: const Text('Anuluj'),
                  ),
                if (canSettle) ...[
                  const SizedBox(width: 4),
                  FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 34)),
                    onPressed: stage == null
                        ? () => showDialog<void>(
                            context: context,
                            builder: (_) => SettleDialog(restaurantId: restaurantId, orderId: o.id, title: 'Rachunek · $label'),
                          )
                        : () => _finish(context, ref),
                    child: const Text('Zamknij'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _refresh(WidgetRef ref) => ref
    ..invalidate(unclosedOrdersProvider(restaurantId))
    ..invalidate(takeawayOrdersProvider(restaurantId));

  /// Zamknięcie dostawy albo odbioru: zamówienie jest dostarczone i opłacone, także gdy dostawca go nie zamknął.
  Future<void> _finish(BuildContext context, WidgetRef ref) async {
    final method = await showDialog<PaymentMethod>(
      context: context,
      builder: (_) => _FinishDialog(entry: entry, label: label),
    );
    if (method == null) return;
    try {
      await ref
          .read(repositoryProvider)
          .finishTakeaway(entry.order.id, method, memberId: ref.read(panelMemberProvider)?.dbMemberId);
      _refresh(ref);
      if (context.mounted) showMessage(context, '$label zamknięte.', tone: ToastTone.success);
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  /// Anulowanie rachunku albo zamówienia na wynos w dowolnym etapie.
  Future<void> _cancel(BuildContext context, WidgetRef ref) async {
    final o = entry.order;
    final takeaway = entry.stage != null;
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Anulować: $label?'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                takeaway
                    ? [
                        'Zamówienie przestanie się liczyć, a gość zobaczy w aplikacji, że zostało odwołane.',
                        if (entry.stage == TakeawayStage.onTheWay) 'Dostawca jest w drodze, więc uprzedź go.',
                        if (entry.paymentChoice == 'card_online')
                          'Gość zapłacił kartą online: zwrot zrobi operator płatności.',
                      ].join(' ')
                    : 'Pozycje rachunku zostaną anulowane. Przy daniach wysłanych na kuchnię potrzebny jest kierownik.',
              ),
              if (takeaway) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: reason,
                  maxLength: 200,
                  decoration: const InputDecoration(labelText: 'Powód dla gościa (opcjonalnie)'),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Wróć')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Anuluj zamówienie'),
          ),
        ],
      ),
    );
    final text = reason.text;
    reason.dispose();
    if (ok != true) return;
    try {
      final repo = ref.read(repositoryProvider);
      if (takeaway) {
        await repo.cancelTakeaway(o.id, reason: text, memberId: ref.read(panelMemberProvider)?.dbMemberId);
      } else {
        await repo.cancelOrder(o.id);
      }
      _refresh(ref);
      if (context.mounted) showMessage(context, '$label anulowane.', tone: ToastTone.success);
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }
}

/// Zamknięcie dostawy albo odbioru z Niezamkniętych: przy gotówce i karcie przy odbiorze wybór, jak gość zapłacił.
class _FinishDialog extends StatefulWidget {
  const _FinishDialog({required this.entry, required this.label});

  final UnclosedOrder entry;
  final String label;

  @override
  State<_FinishDialog> createState() => _FinishDialogState();
}

class _FinishDialogState extends State<_FinishDialog> {
  late PaymentMethod _method = widget.entry.paymentChoice == 'card_on_delivery' ? PaymentMethod.card : PaymentMethod.cash;

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final text = Theme.of(context).textTheme;
    return AlertDialog(
      title: Text('Zamknąć: ${widget.label}?'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [
                'Zamówienie zostanie oznaczone jako dostarczone i opłacone.',
                if (e.stage == TakeawayStage.onTheWay) 'Dostawca jest w drodze: zamykasz je za niego.',
                // Zamknięcie dostawy tutaj to też powrót kierowcy do lokalu (0103, 02.12.2026).
                if (e.order.kind == OrderKind.delivery && e.courierName != null)
                  '${e.courierName} będzie od razu w lokalu i wróci do kolejki dostawców.',
              ].join(' '),
            ),
            const SizedBox(height: 14),
            if (e.payOnDelivery) ...[
              Text('Do zapłaty ${Fmt.price(e.order.netBillGrosze)}. Jak gość zapłacił?', style: text.titleSmall),
              const SizedBox(height: 10),
              SegmentedTabs<PaymentMethod>(
                options: const [
                  (PaymentMethod.cash, 'Gotówka'),
                  (PaymentMethod.card, 'Karta'),
                  (PaymentMethod.other, 'Inne'),
                ],
                selected: _method,
                onChanged: (m) => setState(() => _method = m),
              ),
            ] else
              Text(
                'Gość zapłacił z góry (${e.paymentChoice == 'prepaid' ? 'przyjęte w panelu' : 'karta online'}).',
                style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Wróć')),
        FilledButton(onPressed: () => Navigator.pop(context, _method), child: const Text('Zamknij zamówienie')),
      ],
    );
  }
}
