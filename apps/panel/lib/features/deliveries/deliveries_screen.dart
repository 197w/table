import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../app/app.dart';
import '../../app/panel_theme.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../shared/panel_select.dart';
import '../../shared/panel_menu.dart';
import '../../shared/panel_widgets.dart';
import '../../shared/prep_time.dart';
import '../printing/label_printing.dart';
import '../profile/settings_categories.dart';
import 'order_risk.dart';

const _tabular = [FontFeature.tabularFigures()];

String _two(int n) => n.toString().padLeft(2, '0');
String _hm(DateTime t) => '${_two(t.toLocal().hour)}:${_two(t.toLocal().minute)}';

const _deliveryColor = Color(0xFF3B82F6);
const _pickupColor = Color(0xFF8B5CF6);
const _cashColor = Color(0xFFE08A1E);

/// Zamówienie na godzinę (ten sam kolor co w pasku „Zaplanowane” w Kuchni).
const _plannedColor = Color(0xFFD946EF);

/// Kolory kursów: dostawy jednego kursu mają ten sam kolor znacznika.
const _courseColors = [
  Color(0xFF0EA5B7),
  Color(0xFFD9467A),
  Color(0xFF16A37F),
  Color(0xFFB45309),
  Color(0xFF8B5CF6),
  Color(0xFF64748B),
];

Color _courseColor(String courseId) => _courseColors[courseId.codeUnits.fold(0, (a, c) => a + c) % _courseColors.length];

/// Zamówienia na wynos jednego rodzaju: „Dostawy” (dostawa) albo „Odbiór” (odbiór osobisty, grupa Zamówienia).
/// Nowe przyjmuje się z czasem przygotowania (pozycje idą na kuchnię), gotowe dostawy rozwożą dostawcy z kolejki
/// w Table for employees, odbiór osobisty wydaje obsługa.
class DeliveriesScreen extends ConsumerStatefulWidget {
  const DeliveriesScreen({super.key, this.kind = OrderKind.delivery});

  final OrderKind kind;

  @override
  ConsumerState<DeliveriesScreen> createState() => _DeliveriesScreenState();
}

class _DeliveriesScreenState extends ConsumerState<DeliveriesScreen> {
  int _tab = 0;
  bool _busy = false;

  /// Odświeża czasy kuchni na kartach co pół minuty.
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  String? get _memberId => ref.read(panelMemberProvider)?.dbMemberId;

  Future<void> _run(String restaurantId, Future<void> Function() action, [String? done]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      ref
        ..invalidate(takeawayOrdersProvider(restaurantId))
        ..invalidate(couriersProvider(restaurantId));
      if (done != null && mounted) showMessage(context, done, tone: ToastTone.success);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Etykiety zamówienia na drukarce etykiet tego komputera (wzór z „Drukarki”).
  Future<void> _printLabels(String restaurantId, TakeawayOrder order) async {
    try {
      final n = await ref.read(labelPrintingProvider).printOrder(restaurantId, order);
      if (!mounted) return;
      if (n == 0) {
        showMessage(context, 'W ${order.label} nie ma dań z etykietą (zasady w „Drukarki”).');
      } else {
        showMessage(context, '${order.label}: ${labelCount(n)} na drukarce.', tone: ToastTone.success, icon: AppIcons.printer);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Połączenie dostawy z innymi w jeden kurs: wybór zamówień i dostawcy.
  Future<void> _merge(String restaurantId, TakeawayOrder order, List<TakeawayOrder> active, List<Courier> couriers) async {
    final candidates = [
      for (final o in active)
        if (o.id != order.id && o.canJoinCourse && (order.courseId == null || o.courseId != order.courseId)) o,
    ];
    final result = await showDialog<({List<String> ids, String? courierId})>(
      context: context,
      builder: (_) => _MergeDialog(order: order, candidates: candidates, mates: [
        for (final o in active)
          if (order.courseId != null && o.courseId == order.courseId && o.id != order.id) o,
      ], couriers: couriers),
    );
    if (result == null || result.ids.isEmpty) return;
    await _run(
      restaurantId,
      () => ref
          .read(repositoryProvider)
          .mergeCourse([order.id, ...result.ids], courierId: result.courierId, memberId: _memberId),
      'Połączone w jeden kurs: ${result.ids.length + 1} dostawy.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final restaurant = ref.watch(currentRestaurantProvider);
    if (restaurant == null) return const LoadingView();
    final pickup = widget.kind == OrderKind.pickup;
    if (!restaurant.isPro) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: ProGate(feature: pickup ? 'Odbiór osobisty' : 'Dostawy')),
        ],
      );
    }
    final rid = restaurant.id;
    final canEdit = ref.watch(memberPermissionsProvider).contains('orders');
    final settings = ref.watch(profileProvider(rid)).value?.delivery ?? const DeliverySettings();
    final async = ref.watch(takeawayOrdersProvider(rid));
    final couriers = ref.watch(couriersProvider(rid)).value ?? const <Courier>[];
    // Analiza oszustw w tle: ocena zamówień z aplikacji z ostatnich 2 dni.
    final risks = {
      for (final r in ref.watch(orderRisksProvider((restaurantId: rid, days: 2))).value ?? const <OrderRisk>[])
        r.orderId: r,
    };
    final orders = [for (final o in async.value ?? const <TakeawayOrder>[]) if (o.kind == widget.kind) o];
    final active = orders.where((o) => !o.done).toList();
    final finished = orders.where((o) => o.done).toList()
      ..sort((a, b) => (b.closedAt ?? b.openedAt).compareTo(a.closedAt ?? a.openedAt));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          below: Row(
            children: [
              // Napisy w pigułce jak w Rezerwacjach (5.11.2026, prośba użytkownika; wcześniej same ikony).
              SegmentedTabs<int>(
                options: [(0, 'Aktywne (${active.length})'), (1, 'Zakończone dziś (${finished.length})')],
                selected: _tab,
                onChanged: (t) => setState(() => _tab = t),
              ),
              const Spacer(),
              if (!pickup && couriers.any((c) => c.onShift)) _CouriersStrip(couriers: couriers),
            ],
          ),
        ),
        Expanded(
          child: TabContent(
            tab: _tab,
            child: async.when(
            skipLoadingOnReload: true,
            loading: () => const LoadingView(),
            error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(takeawayOrdersProvider(rid))),
            data: (_) {
              if (_tab == 1) return _FinishedList(orders: finished);
              if (active.isEmpty) {
                return MessageView(
                  icon: pickup ? AppIcons.shoppingBag : AppIcons.moped,
                  title: pickup ? 'Brak zamówień na odbiór' : 'Brak dostaw',
                  message: settings.any ? null : 'Dostawa i odbiór osobisty są wyłączone.',
                  actionLabel: settings.any ? null : 'Otwórz ustawienia dostaw',
                  onAction: settings.any
                      ? null
                      : () => context.go(PanelRoutes.settingsCategory(SettingsCategory.delivery)),
                );
              }
              final joinable = active.where((o) => o.canJoinCourse).length;
              final kitchen = ref.watch(kitchenConfigProvider(rid)).value ?? const KitchenConfig();
              final now = DateTime.now();
              Widget column(String title, Color color, List<TakeawayOrder> list) => Expanded(
                child: _Column(
                  title: title,
                  color: color,
                  count: list.length,
                  children: [
                    for (final o in list)
                      _OrderCard(
                        order: o,
                        clock: kitchenClock(o, kitchen, now) ?? courseClock(o, now),
                        editableUntil: o.editableUntil(now),
                        now: now,
                        risk: risks[o.id],
                        couriers: couriers,
                        mates: [
                          for (final m in active)
                            if (o.courseId != null && m.courseId == o.courseId && m.id != o.id) m,
                        ],
                        busy: _busy || !canEdit,
                        // „Połącz z inną dostawą” w „Oczekujące”, także w edycji kursu.
                        onMerge: o.inPreparingColumn && o.canJoinCourse && joinable > 1
                            ? () => _merge(rid, o, active, couriers)
                            : null,
                        onReturned: () => _run(
                          rid,
                          () => ref.read(repositoryProvider).courierReturned(o.id, memberId: _memberId),
                          '${o.courierName ?? 'Kierowca'} w lokalu. ${o.label} zakończone.',
                        ),
                        onEdit: () => _run(
                          rid,
                          () => ref.read(repositoryProvider).editCourse(o.id, memberId: _memberId),
                          '${o.label} cofnięte do „Oczekujące”.',
                        ),
                        onSplit: () => _run(
                          rid,
                          () => ref.read(repositoryProvider).splitCourse(o.id, memberId: _memberId),
                          '${o.label} wyjęte z kursu. Wraca do kolejki dostawców.',
                        ),
                        onAccept: (minutes) => _run(
                          rid,
                          () => ref.read(repositoryProvider).acceptTakeaway(o.id, minutes, memberId: _memberId),
                          '${o.label} przyjęte: gotowe ok. ${_hm(DateTime.now().add(Duration(minutes: minutes)))}.',
                        ),
                        onPrint: () => _printLabels(rid, o),
                        onReady: () => _run(
                          rid,
                          () => ref.read(repositoryProvider).takeawayReady(o.id),
                          o.editing ? 'Zmiany w ${o.label} zatwierdzone.' : '${o.label} gotowe.',
                        ),
                        onHanded: () => _run(
                          rid,
                          () => ref.read(repositoryProvider).takeawayHanded(o.id, memberId: _memberId),
                          '${o.label} wydane gościowi.',
                        ),
                        onAssign: (courierId) => _run(
                          rid,
                          () => ref.read(repositoryProvider).assignCourier(o.id, courierId),
                          courierId == null ? 'Kurs wrócił do kolejki.' : 'Kierowca wybrany.',
                        ),
                        onResolveProblem: () => _run(
                          rid,
                          () => ref.read(repositoryProvider).resolveDeliveryProblem(o.id, memberId: _memberId),
                          'Problem przy ${o.label} rozwiązany.',
                        ),
                      ),
                  ],
                ),
              );
              return Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    column('Nowe', _cashColor, active.where((o) => o.inNewColumn).toList()),
                    const SizedBox(width: 16),
                    column('Oczekujące', AppColors.textMuted, active.where((o) => o.inPreparingColumn).toList()),
                    const SizedBox(width: 16),
                    column(
                      pickup ? 'Do odbioru' : 'Gotowe i w drodze',
                      AppColors.accent,
                      active
                          .where((o) => o.stage == TakeawayStage.ready || o.stage == TakeawayStage.onTheWay || o.awaitingReturn)
                          .toList(),
                    ),
                  ],
                ),
              );
            },
          ),
          ),
        ),
      ],
    );
  }
}

class _Column extends StatelessWidget {
  const _Column({required this.title, required this.color, required this.count, required this.children});

  final String title;
  final Color color;
  final int count;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
          child: Row(
            children: [
              Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Text(title, style: text.titleSmall),
              const SizedBox(width: 6),
              Text('$count', style: text.titleSmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular)),
            ],
          ),
        ),
        Expanded(
          child: children.isEmpty
              ? Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.ring),
                  ),
                  alignment: Alignment.center,
                  child: Text('Pusto', style: text.bodyMedium?.copyWith(color: AppColors.textDisabled)),
                )
              : ListView.separated(
                  itemCount: children.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (_, i) => children[i],
                ),
        ),
      ],
    );
  }
}

/// Problem zgłoszony przez kierowcę z drogi: powód, kto i kiedy, opis i „Rozwiązane”. Bez [onResolve]: powód, dla
/// którego kierowca nie dostarczył zamówienia.
class _ProblemBanner extends StatelessWidget {
  const _ProblemBanner({
    required this.problem,
    required this.busy,
    required this.onResolve,
    this.undelivered = false,
  });

  final DeliveryProblem problem;

  /// Kierowca już nie dostarczył: powód anulacji zamiast problemu do rozwiązania.
  final bool undelivered;
  final bool busy;
  final VoidCallback? onResolve;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final color = AppColors.error;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Glyph(problem.reason.icon.duotone, size: 20, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  undelivered ? 'POWÓD: ${problem.cancelText}' : 'PROBLEM: ${problem.reason.label}',
                  style: text.labelLarge?.copyWith(color: color, fontWeight: FontWeight.w700),
                ),
                Text(
                  [?problem.courierName, 'o ${_hm(problem.createdAt)}'].join(' · '),
                  style: text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
                ),
                if (problem.note != null && !undelivered)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(problem.note!, style: text.bodyMedium),
                  ),
              ],
            ),
          ),
          if (onResolve != null) ...[
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: busy ? null : onResolve,
              icon: const Glyph(AppIcons.checkCircle, size: 16),
              label: const Text('Rozwiązane'),
            ),
          ],
        ],
      ),
    );
  }
}

class _OrderCard extends StatefulWidget {
  const _OrderCard({
    required this.order,
    required this.clock,
    required this.editableUntil,
    required this.now,
    required this.onReturned,
    required this.onEdit,
    required this.risk,
    required this.couriers,
    required this.mates,
    required this.busy,
    required this.onAccept,
    required this.onReady,
    required this.onHanded,
    required this.onAssign,
    required this.onMerge,
    required this.onSplit,
    required this.onPrint,
    required this.onResolveProblem,
  });

  final TakeawayOrder order;

  /// „Rozwiązane” przy problemie zgłoszonym przez kierowcę (0109).
  final VoidCallback onResolveProblem;

  /// Czas z kuchni: w „Nowe” od wysłania na kuchnię, w „Oczekujące” od zbicia; w „Gotowe i w drodze” od
  /// kiedy kierowca jest na kursie.
  final KitchenClock? clock;

  /// Do kiedy działa „Edytuj” (5 minut od „Gotowe”). Null: bez przycisku.
  final DateTime? editableUntil;
  final DateTime now;

  /// „Kierowca w lokalu” przy dostarczonej i niedostarczonej dostawie.
  final VoidCallback onReturned;

  /// „Edytuj” kurs gotowy albo w drodze.
  final VoidCallback onEdit;

  /// Ocena ryzyka (tylko zamówienia z aplikacji).
  final OrderRisk? risk;
  final List<Courier> couriers;

  /// Inne dostawy z tego samego kursu.
  final List<TakeawayOrder> mates;
  final bool busy;
  final VoidCallback? onMerge;
  final VoidCallback onSplit;
  final ValueChanged<int> onAccept;
  final VoidCallback onReady;
  final VoidCallback onHanded;
  final ValueChanged<String?> onAssign;

  /// Etykiety na pudełka (drukarka etykiet tego komputera).
  final VoidCallback onPrint;

  @override
  State<_OrderCard> createState() => _OrderCardState();
}

class _OrderCardState extends State<_OrderCard> {
  int _minutes = 30;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final o = widget.order;
    final delivery = o.kind == OrderKind.delivery;
    final muted = text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular);
    // Dostarczone i czeka na powrót kierowcy: cała karta na zielono; kurs w edycji: na żółto (02.12.2026).
    final highlight = o.problem != null || o.undelivered
        ? AppColors.error
        : o.awaitingReturn
        ? AppColors.accent
        : o.editing
        ? _editColor
        : null;
    return Card(
      margin: EdgeInsets.zero,
      color: highlight == null ? null : Color.alphaBlend(highlight.withValues(alpha: 0.16), AppColors.surface),
      shape: highlight == null
          ? null
          : RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: highlight, width: 1.5)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text('#${o.number}', style: text.titleLarge?.copyWith(fontFeatures: _tabular)),
                const SizedBox(width: 8),
                Tag(delivery ? 'DOSTAWA' : 'ODBIÓR', color: delivery ? _deliveryColor : _pickupColor),
                if (o.undelivered) ...[
                  const SizedBox(width: 6),
                  Tag('NIEDOSTARCZONE', color: AppColors.error),
                ] else if (o.awaitingReturn) ...[
                  const SizedBox(width: 6),
                  Tag('DOSTARCZONE', color: AppColors.accent),
                ],
                if (o.editing) ...[
                  const SizedBox(width: 6),
                  const Tag('EDYTOWANE', color: _editColor),
                ],
                if (o.scheduledFor != null) ...[
                  const SizedBox(width: 6),
                  const Tag('NA GODZINĘ', color: _plannedColor),
                ],
                if (widget.risk case final risk?) ...[
                  const SizedBox(width: 6),
                  RiskChip(risk: risk),
                ],
                const Spacer(),
                IconButton(
                  tooltip: 'Drukuj etykiety',
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onPrint,
                  icon: const Glyph(AppIcons.printer, size: 18),
                ),
                const SizedBox(width: 4),
                Text(
                  o.scheduledFor != null
                      ? 'na ${dayTimeLabel(o.scheduledFor!)}'
                      : o.promisedAt != null
                      ? 'na ${_hm(o.promisedAt!)}'
                      : 'z ${_hm(o.openedAt)}',
                  style: text.titleSmall?.copyWith(
                    color: o.scheduledFor != null ? _plannedColor : AppColors.textMuted,
                    fontFeatures: _tabular,
                  ),
                ),
              ],
            ),
            if (widget.clock case final clock?)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(
                  children: [
                    Glyph(clock.icon, size: 16, color: clock.color),
                    const SizedBox(width: 6),
                    Text(
                      clock.text,
                      style: text.titleSmall?.copyWith(color: clock.color, fontFeatures: _tabular),
                    ),
                  ],
                ),
              ),
            if (o.problem case final problem?)
              _ProblemBanner(
                problem: problem,
                busy: widget.busy,
                undelivered: o.undelivered,
                onResolve: o.undelivered ? null : widget.onResolveProblem,
              ),
            if (o.waitingForKitchen())
              Text(
                'Do kuchni o ${_hm(o.kitchenAt!)}${delivery ? ', wtedy też dostawca' : ''}.',
                style: text.bodySmall?.copyWith(color: _plannedColor, fontFeatures: _tabular),
              ),
            const SizedBox(height: 8),
            if (o.company != null)
              Text(
                [o.company!, if (o.nip != null) 'NIP ${o.nip}'].join(' · '),
                style: text.labelLarge?.copyWith(fontFeatures: _tabular),
              ),
            Text(
              '${o.personName ?? o.customerName} · ${o.customerPhone}',
              style: text.bodyMedium?.copyWith(fontFeatures: _tabular),
            ),
            if (!delivery)
              Text(
                'Złożone o ${_hm(o.openedAt)}${o.fromApp ? ' w aplikacji Table' : ''}',
                style: muted,
              ),
            if (o.address != null) Text(o.address!, style: text.titleSmall),
            if (o.addressNote != null)
              Text('Do adresu: ${o.addressNote}', style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
            if (o.note != null)
              Text(o.note!, style: text.bodySmall?.copyWith(color: _cashColor, fontStyle: FontStyle.italic)),
            if (o.staffNote != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Glyph(AppIcons.lock, size: 12, color: AppColors.textMuted),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        o.staffNote!,
                        style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 10),
            for (final i in o.active)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  '${i.quantity}× ${[i.name, ?i.details].join(' · ')}',
                  style: text.bodyMedium,
                ),
              ),
            // Kwota na dole karty jest już po rabacie z kodu gościa (0116).
            if (o.discountGrosze > 0)
              Text(
                'Rabat ${[?o.discountLabel, Fmt.price(-o.discountGrosze)].join(' · ')}',
                style: muted?.copyWith(fontFeatures: _tabular),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                Glyph(
                  o.prepaid ? AppIcons.checkCircle : (o.cash ? AppIcons.money : AppIcons.creditCard),
                  size: 16,
                  color: o.payOnDelivery ? _cashColor : AppColors.accent,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    o.paymentNotice,
                    style: o.payOnDelivery ? muted?.copyWith(color: _cashColor, fontWeight: FontWeight.w600) : muted,
                  ),
                ),
                Text(Fmt.price(o.totalGrosze), style: text.titleMedium?.copyWith(fontFeatures: _tabular)),
              ],
            ),
            if (o.courseId != null && widget.mates.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
                decoration: BoxDecoration(
                  color: _courseColor(o.courseId!).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _courseColor(o.courseId!).withValues(alpha: 0.5)),
                ),
                child: Row(
                  children: [
                    Glyph(AppIcons.arrowsMerge, size: 16, color: _courseColor(o.courseId!)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Jeden kurs z ${widget.mates.map((m) => '#${m.number}').join(', ')}',
                        style: text.bodyMedium?.copyWith(fontFeatures: _tabular),
                      ),
                    ),
                    if (o.canJoinCourse)
                      TextButton(
                        onPressed: widget.busy ? null : widget.onSplit,
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.textMuted,
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        child: const Text('Wyjmij'),
                      ),
                  ],
                ),
              ),
            ],
            // W „Nowe” bez wyboru kierowcy (02.12.2026): kierowcę wybiera się w „Oczekujące”.
            if (delivery && o.stage != TakeawayStage.placed && !o.inNewColumn) ...[
              const SizedBox(height: 10),
              _CourierRow(order: o, couriers: widget.couriers, busy: widget.busy, onAssign: widget.onAssign),
            ],
            if (widget.onMerge != null) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: widget.busy ? null : widget.onMerge,
                  icon: const Glyph(AppIcons.arrowsMerge, size: 16),
                  label: Text(widget.mates.isEmpty ? 'Połącz z inną dostawą' : 'Dołącz dostawę do kursu'),
                ),
              ),
            ],
            const SizedBox(height: 12),
            ..._actions(context),
          ],
        ),
      ),
    );
  }

  List<Widget> _actions(BuildContext context) {
    final o = widget.order;
    final busy = widget.busy;
    const compact = Size(0, PanelTheme.controlHeight);
    switch (o.stage) {
      case TakeawayStage.placed when o.scheduledFor != null:
        // Na godzinę: bez czasu przygotowania, kuchnia dostanie zamówienie z wyprzedzeniem z ustawień kuchni.
        return [
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: compact),
            onPressed: busy ? null : () => widget.onAccept(_minutes),
            child: Text('Przyjmij na ${dayTimeLabel(o.scheduledFor!)}'),
          ),
        ];
      case TakeawayStage.placed:
        return [
          Text('Czas przygotowania', style: Theme.of(context).textTheme.labelMedium?.copyWith(color: AppColors.textMuted)),
          const SizedBox(height: 6),
          PrepTimePicker(minutes: _minutes, onChanged: (m) => setState(() => _minutes = m)),
          const SizedBox(height: 10),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: compact),
            onPressed: busy ? null : () => widget.onAccept(_minutes),
            child: Text('Przyjmij · $_minutes min'),
          ),
        ];
      // W „Nowe” (kuchnia jeszcze robi) bez „Odrzuć” i „Gotowe” (02.12.2026, prośba użytkownika).
      case TakeawayStage.accepted when o.inNewColumn:
        return const [];
      case TakeawayStage.accepted:
        // Dostawa bez kierowcy nie może być gotowa (02.12.2026, prośba użytkownika; baza też pilnuje, 0103).
        // „Edytuj” jest tylko w „Gotowe i w drodze”; „Zatwierdź” odsyła edytowany kurs z powrotem (0129).
        final noCourier = o.kind == OrderKind.delivery && o.courierId == null;
        return [
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: compact),
            onPressed: busy || noCourier ? null : widget.onReady,
            child: Text(o.editing ? 'Zatwierdź' : 'Gotowe'),
          ),
        ];
      case TakeawayStage.ready when o.kind == OrderKind.pickup:
        return [
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: compact),
            onPressed: busy ? null : widget.onHanded,
            child: Text(
              o.payOnDelivery
                  ? 'Wydane · ${o.cash ? 'pobrano gotówką' : 'zapłacono kartą'} ${Fmt.price(o.totalGrosze)}'
                  : 'Wydane gościowi',
            ),
          ),
        ];
      case TakeawayStage.ready:
        return _editButton();
      case TakeawayStage.onTheWay:
        return [
          Text(
            'W drodze${o.pickedUpAt == null ? '' : ' od ${_hm(o.pickedUpAt!)}'}.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: _deliveryColor),
          ),
          ..._editButton(),
        ];
      // Dostarczone albo nie: koniec realizacji dopiero po powrocie kierowcy, zaznaczonym tutaj (0102, 0129).
      case TakeawayStage.delivered || TakeawayStage.cancelled when o.awaitingReturn:
        return [
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: compact),
            onPressed: busy ? null : widget.onReturned,
            icon: const Glyph(AppIcons.storefront, size: 18),
            label: Text('${o.courierName ?? 'Kierowca'} w lokalu'),
          ),
        ];
      default:
        return const [];
    }
  }

  /// „Edytuj” przez 5 minut od „Gotowe”: kurs wraca do „Oczekujące”, żeby zmienić kierowcę albo dołączyć
  /// dostawę (02.12.2026, prośba użytkownika).
  List<Widget> _editButton() {
    final until = widget.editableUntil;
    if (until == null) return const [];
    final left = until.difference(widget.now).inSeconds;
    final minutes = (left / 60).ceil();
    return [
      const SizedBox(height: 8),
      OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, PanelTheme.controlHeight),
          foregroundColor: _editColor,
          side: const BorderSide(color: _editColor),
        ),
        onPressed: widget.busy ? null : widget.onEdit,
        icon: const Glyph(AppIcons.pencil, size: 16, color: _editColor),
        label: Text('Edytuj · jeszcze ${minutes < 1 ? '<1' : minutes} min'),
      ),
    ];
  }
}

/// Wybór dostaw do jednego kursu i dostawcy. Zwraca wybrane zamówienia i dostawcę (null: bez zmiany).
class _MergeDialog extends StatefulWidget {
  const _MergeDialog({required this.order, required this.candidates, required this.mates, required this.couriers});

  final TakeawayOrder order;
  final List<TakeawayOrder> candidates;
  final List<TakeawayOrder> mates;
  final List<Courier> couriers;

  @override
  State<_MergeDialog> createState() => _MergeDialogState();
}

class _MergeDialogState extends State<_MergeDialog> {
  final _picked = <String>{};
  String? _courier;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final o = widget.order;
    final current = o.courierName ?? widget.mates.map((m) => m.courierName).nonNulls.firstOrNull;
    return AlertDialog(
      title: Text('Jeden kurs z ${[o, ...widget.mates].map((m) => '#${m.number}').join(', ')}'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.candidates.isEmpty)
              Text('Nie ma innych dostaw w lokalu.', style: text.bodyMedium)
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final c in widget.candidates)
                      CheckboxListTile(
                        value: _picked.contains(c.id),
                        onChanged: (v) => setState(() => v == true ? _picked.add(c.id) : _picked.remove(c.id)),
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          '#${c.number} · ${c.address ?? c.customerName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleSmall?.copyWith(fontFeatures: _tabular),
                        ),
                        subtitle: Text(
                          [
                            c.inNewColumn ? 'Nowe' : c.stage.label,
                            if (c.promisedAt != null) 'na ${_hm(c.promisedAt!)}',
                            c.courierName ?? 'bez dostawcy',
                            if (c.courseId != null) 'w innym kursie',
                          ].join(' · '),
                          style: text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 14),
            PanelSelect<String?>(
              initialValue: _courier,
              decoration: const InputDecoration(labelText: 'Kierowca'),
              items: [
                DropdownMenuItem(
                  value: null,
                  child: Text(current == null ? 'Pierwszy wolny z kolejki' : 'Bez zmiany ($current)'),
                ),
                for (final c in widget.couriers)
                  if (c.selectable) DropdownMenuItem(value: c.memberId, child: Text(c.choiceLabel)),
              ],
              onChanged: (v) => setState(() => _courier = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          style: TextButton.styleFrom(foregroundColor: AppColors.textMuted),
          child: const Text('Anuluj'),
        ),
        FilledButton.icon(
          onPressed: _picked.isEmpty
              ? null
              : () => Navigator.pop(context, (ids: [
                  for (final c in widget.candidates)
                    if (_picked.contains(c.id)) c.id,
                ], courierId: _courier)),
          icon: const Glyph(AppIcons.arrowsMerge, size: 16),
          label: Text(_picked.isEmpty ? 'Połącz' : 'Połącz (${_picked.length + 1 + widget.mates.length})'),
        ),
      ],
    );
  }
}

/// Kierowca kursu. W „Oczekujące” przycisk z listą (30.12.2026, prośba użytkownika): „Wybierz kierowcę” i obok
/// „Czeka na wolnego dostawcę”, a na liście tylko osoby na zmianie z autem (także „Bez zdjęć”).
class _CourierRow extends StatelessWidget {
  const _CourierRow({required this.order, required this.couriers, required this.busy, required this.onAssign});

  final TakeawayOrder order;
  final List<Courier> couriers;
  final bool busy;
  final ValueChanged<String?> onAssign;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final name = order.courierName;
    final waiting = Text('Czeka na wolnego dostawcę', style: text.bodySmall?.copyWith(color: _cashColor));
    if (!order.canChooseCourier) {
      return Row(
        children: [
          Glyph(AppIcons.moped, size: 16, color: name == null ? _cashColor : _deliveryColor),
          const SizedBox(width: 6),
          Expanded(child: name == null ? waiting : Text(name, style: text.bodyMedium)),
        ],
      );
    }
    final choices = couriers.where((c) => c.selectable || c.memberId == order.courierId).toList();
    final button = PanelPopupMenu<String>(
      tooltip: 'Wybierz kierowcę',
      enabled: !busy,
      onSelected: (v) => onAssign(v.isEmpty ? null : v),
      itemBuilder: (_) => [
        if (order.courierId != null) const PopupMenuItem(value: '', child: Text('Następny wolny z kolejki')),
        if (choices.isEmpty)
          const PopupMenuItem(value: '', enabled: false, child: Text('Nikt na zmianie nie ma auta')),
        for (final c in choices)
          PopupMenuItem(
            value: c.memberId,
            enabled: c.memberId != order.courierId,
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  child: c.memberId == order.courierId ? Glyph(AppIcons.check, size: 16, color: AppColors.accent) : null,
                ),
                Text(c.memberId == order.courierId ? '${c.name} · obecny' : c.choiceLabel),
              ],
            ),
          ),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: PanelTheme.controlHeight),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: name == null ? _cashColor : AppColors.ring),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Glyph(AppIcons.moped, size: 16, color: name == null ? _cashColor : _deliveryColor),
            const SizedBox(width: 8),
            Flexible(
              child: Text(name ?? 'Wybierz kierowcę', maxLines: 1, overflow: TextOverflow.ellipsis, style: text.labelLarge),
            ),
            const SizedBox(width: 6),
            Glyph(AppIcons.caretDown, size: 14, color: AppColors.textMuted),
          ],
        ),
      ),
    );
    return Wrap(
      spacing: 10,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [button, if (name == null) waiting],
    );
  }
}

/// Dostawcy na zmianie: kto wolny, kto w kursie i jakim autem jeździ dziś (kliknięcie zmienia auto).
class _CouriersStrip extends ConsumerWidget {
  const _CouriersStrip({required this.couriers});

  final List<Courier> couriers;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final restaurant = ref.watch(currentRestaurantProvider);
    if (restaurant == null) return const SizedBox.shrink();
    final vehicles = [
      for (final v in ref.watch(vehiclesProvider(restaurant.id)).value ?? const <Vehicle>[])
        if (v.active) v,
    ];
    final today = ref.watch(todayVehicleDaysProvider(restaurant.id)).value ?? const <VehicleDay>[];
    String? carOf(String memberId) {
      final id = today.where((d) => d.memberId == memberId).firstOrNull?.vehicleId;
      return vehicles.where((v) => v.id == id).firstOrNull?.name;
    }

    Future<void> assign(String memberId, String? vehicleId) async {
      try {
        await ref
            .read(repositoryProvider)
            .setVehicleDay(
              restaurant.id,
              DateTime.now(),
              memberId,
              vehicleId,
              editorId: ref.read(panelMemberProvider)?.dbMemberId,
            );
        // Auto na dziś decyduje też, czy dostawcę widać w „Wybierz kierowcę” (0129).
        ref
          ..invalidate(todayVehicleDaysProvider(restaurant.id))
          ..invalidate(couriersProvider(restaurant.id));
      } catch (e) {
        if (context.mounted) showError(context, e);
      }
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final c in couriers.where((c) => c.onShift))
          PanelPopupMenu<String>(
            tooltip: vehicles.isEmpty ? c.name : 'Auto dla ${c.name} na dziś',
            enabled: vehicles.isNotEmpty,
            onSelected: (v) => assign(c.memberId, v.isEmpty ? null : v),
            itemBuilder: (_) => [
              const PopupMenuItem(value: '', child: Text('Bez auta')),
              for (final v in vehicles)
                PopupMenuItem(value: v.id, child: Text([v.name, ?v.plate].join(' · '))),
            ],
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.surfaceRaised,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: !c.hasVehicle
                          ? AppColors.error
                          : c.busy
                          ? _deliveryColor
                          : !c.photos
                          ? _editColor
                          : AppColors.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(c.name, style: text.labelLarge),
                  // Auto jest, a kontroli ze zdjęciami jeszcze nie: kurs da się przydzielić ręcznie (0129).
                  if (c.hasVehicle && !c.photos) ...[
                    const SizedBox(width: 6),
                    Text('Bez zdjęć', style: text.labelMedium?.copyWith(color: _editColor)),
                  ],
                  if (vehicles.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Glyph(AppIcons.car, size: 14, color: c.hasVehicle ? AppColors.textMuted : AppColors.error),
                    if (carOf(c.memberId) ?? (c.hasVehicle ? null : 'bez auta') case final car?) ...[
                      const SizedBox(width: 4),
                      Text(
                        car,
                        style: text.labelMedium?.copyWith(color: c.hasVehicle ? AppColors.textMuted : AppColors.error),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _FinishedList extends StatelessWidget {
  const _FinishedList({required this.orders});

  final List<TakeawayOrder> orders;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    if (orders.isEmpty) {
      return const MessageView(
        icon: AppIcons.checkCircle,
        title: 'Dziś jeszcze nic',
      );
    }
    final done = orders.where((o) => o.stage == TakeawayStage.delivered).toList();
    final sum = done.fold(0, (s, o) => s + o.totalGrosze);
    return ListView(
      padding: const EdgeInsets.fromLTRB(32, 0, 32, 32),
      children: [
        Text(
          'Zrealizowane: ${done.length} · ${Fmt.price(sum)}',
          style: text.titleSmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
        ),
        const SizedBox(height: 10),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (i, o) in orders.indexed) ...[
                if (i > 0) Divider(height: 1, color: AppColors.ring),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  child: Row(
                    children: [
                      SizedBox(width: 60, child: Text('#${o.number}', style: text.titleSmall?.copyWith(fontFeatures: _tabular))),
                      SizedBox(
                        width: 90,
                        child: Tag(
                          o.kind == OrderKind.delivery ? 'DOSTAWA' : 'ODBIÓR',
                          color: o.kind == OrderKind.delivery ? _deliveryColor : _pickupColor,
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              [o.customerName, ?o.address, if (o.courierName != null) 'dostawca: ${o.courierName}'].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodyMedium,
                            ),
                            if (o.undelivered && o.problem != null)
                              Text(
                                'Powód: ${o.problem!.cancelText}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: text.bodySmall?.copyWith(color: AppColors.error),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        switch (o.stage) {
                          TakeawayStage.delivered => o.kind == OrderKind.delivery ? 'Dostarczone' : 'Wydane',
                          TakeawayStage.rejected => 'Odrzucone',
                          _ when o.undelivered => 'Nie dostarczono',
                          _ => ['Odwołane', ?o.rejectReason].join(': '),
                        },
                        style: text.bodySmall?.copyWith(
                          color: o.stage == TakeawayStage.delivered ? AppColors.accent : AppColors.error,
                        ),
                      ),
                      const SizedBox(width: 16),
                      SizedBox(
                        width: 90,
                        child: Text(
                          Fmt.price(o.totalGrosze),
                          textAlign: TextAlign.right,
                          style: text.titleSmall?.copyWith(fontFeatures: _tabular),
                        ),
                      ),
                      SizedBox(
                        width: 56,
                        child: Text(
                          o.closedAt == null ? '' : _hm(o.closedAt!),
                          textAlign: TextAlign.right,
                          style: text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Czas z kuchni na karcie dostawy albo odbioru.
typedef KitchenClock = ({String text, Color color, bool done, AppIconData icon});

/// Kurs w edycji (żółty).
const _editColor = Color(0xFFD99A15);

/// W „Gotowe i w drodze”: od kiedy kierowca jest na kursie (odebrał z lokalu), aż wróci (02.12.2026, prośba
/// użytkownika). Null: jeszcze nie odebrał.
@visibleForTesting
KitchenClock? courseClock(TakeawayOrder o, DateTime now) {
  if (o.kind != OrderKind.delivery) return null;
  if (o.stage != TakeawayStage.onTheWay && !o.awaitingReturn) return null;
  final since = o.pickedUpAt;
  if (since == null) return null;
  final minutes = now.difference(since).inMinutes;
  final m = minutes < 1 ? '<1 min' : '$minutes min';
  if (o.awaitingReturn) {
    final at = o.deliveredAt;
    return (
      text: 'Na kursie $m${at == null ? '' : ' · dostarczone o ${_hm(at)}'}',
      color: o.undelivered ? AppColors.error : AppColors.accent,
      done: true,
      icon: AppIcons.moped,
    );
  }
  return (text: 'Na kursie $m', color: _deliveryColor, done: false, icon: AppIcons.moped);
}

/// W „Nowe”: ile zamówienie jest na kuchni (jak licznik na ekranie kuchni), w „Oczekujące”: ile minęło od
/// zbicia na kuchni (02.12.2026, prośba użytkownika). Kolory według progów kuchni. Null: zamówienie nie jest
/// przyjęte albo jeszcze nie weszło do kuchni (na godzinę).
@visibleForTesting
KitchenClock? kitchenClock(TakeawayOrder o, KitchenConfig kitchen, DateTime now) {
  if (o.stage != TakeawayStage.accepted) return null;
  final done = o.kitchenDoneAt;
  final since = done ?? o.kitchenSince;
  if (since == null || since.isAfter(now)) return null;
  final minutes = now.difference(since).inMinutes;
  final color = minutes >= kitchen.lateMinutes
      ? const Color(0xFFE5484D)
      : minutes >= kitchen.warnMinutes
      ? const Color(0xFFD99A15)
      : done != null
      ? AppColors.accent
      : AppColors.textMuted;
  final m = minutes < 1 ? '<1 min' : '$minutes min';
  return (
    text: done != null ? 'Zbite na kuchni $m temu' : 'Na kuchni $m',
    color: color,
    done: done != null,
    icon: done != null ? AppIcons.checkCircle : AppIcons.cookingPot,
  );
}
