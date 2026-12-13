import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/app.dart';
import '../../data/geocoding.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../shared/day_slot_picker.dart';
import '../../shared/discount_code.dart';
import '../../shared/discounted_price.dart';

const _tabular = [FontFeature.tabularFigures()];

String _two(int n) => n.toString().padLeft(2, '0');
String _hm(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';

// ---------------------------------------------------------------
// Menu z koszykiem
// ---------------------------------------------------------------

/// Zamawianie z dostawą albo na wynos: menu lokalu z przyciskiem „Dodaj” i koszykiem na dole.
class OrderMenuScreen extends ConsumerWidget {
  const OrderMenuScreen({super.key, required this.restaurantId});

  final String restaurantId;

  Future<void> _add(BuildContext context, WidgetRef ref, MenuItem item) async {
    final line = item.variants.isEmpty && item.addons.isEmpty
        ? CartLine(
            menuItemId: item.id,
            name: item.name,
            unitPriceGrosze: item.priceGrosze,
            quantity: 1,
            discounts: item.discounts,
          )
        : await showTableSheet<CartLine>(
            context: context,
            builder: (_) => _OptionsSheet(item: item),
          );
    if (line == null) return;
    HapticFeedback.selectionClick();
    ref.read(cartProvider(restaurantId).notifier).add(line);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(restaurantProvider(restaurantId));
    final cart = ref.watch(cartProvider(restaurantId));
    final count = cart.fold(0, (s, l) => s + l.quantity);
    final total = cart.fold(0, (s, l) => s + l.totalGrosze);
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(leading: glassLeading(context), title: Text(async.value == null ? 'Zamów' : 'Zamów · ${async.value!.name}')),
      body: async.when(
        loading: () => const LoadingView(),
        error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(restaurantProvider(restaurantId))),
        data: (r) {
          if (!r.canOrder) {
            return const MessageView(
              icon: AppIcons.shoppingBag,
              title: 'Lokal nie przyjmuje zamówień',
              message: 'Ten lokal nie ma jeszcze dostawy ani odbioru osobistego w aplikacji.',
            );
          }
          final sections = [for (final s in r.menu) if (s.items.isNotEmpty) s];
          return ListView(
            padding: EdgeInsets.fromLTRB(16, 4, 16, (count > 0 ? 110 : 32) + MediaQuery.paddingOf(context).bottom),
            children: [
              _OrderInfo(restaurant: r),
              const SizedBox(height: 12),
              for (final s in sections) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
                  child: Text(s.name, style: text.titleLarge),
                ),
                Card(
                  margin: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final (i, item) in s.items.indexed) ...[
                        if (i > 0) Divider(height: 1, color: AppColors.ring),
                        _DishRow(
                          item: item,
                          inCart: cart.where((l) => l.menuItemId == item.id).fold(0, (s, l) => s + l.quantity),
                          onAdd: item.available ? () => _add(context, ref, item) : null,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      ),
      bottomNavigationBar: count == 0
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: PressScale(
                  onTap: () => context.push(AppRoutes.checkout(restaurantId)),
                  child: Container(
                    height: 60,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    decoration: BoxDecoration(
                      color: AppColors.accentFill,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppColors.onAccent.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '$count',
                            style: text.titleSmall?.copyWith(color: AppColors.onAccent, fontFeatures: _tabular),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text('Koszyk', style: text.titleMedium?.copyWith(color: AppColors.onAccent)),
                        const Spacer(),
                        Text(
                          Fmt.price(total),
                          style: text.titleMedium?.copyWith(color: AppColors.onAccent, fontFeatures: _tabular),
                        ),
                        const SizedBox(width: 6),
                        Glyph(AppIcons.caretRight, size: 18, color: AppColors.onAccent),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

/// Dostawa, odbiór, opłata i minimalne zamówienie w jednym miejscu nad menu.
class _OrderInfo extends StatelessWidget {
  const _OrderInfo({required this.restaurant});

  final RestaurantDetail restaurant;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final r = restaurant;
    final lines = [
      if (r.deliveryEnabled)
        'Dostawa ${deliveryFeeText(r.deliveryFeeGrosze, r.deliveryFeeTiers)}'
            '${r.deliveryMinGrosze > 0 ? ' · min. ${Fmt.price(r.deliveryMinGrosze)}' : ''}',
      // Strefy według odległości (0108): cena każdej strefy, dalej lokal nie dowozi.
      if (r.deliveryEnabled && r.feeByDistance) deliveryTiersText(r.deliveryFeeTiers),
      if (r.pickupEnabled) 'Odbiór osobisty: ${r.address}',
      if (r.deliveryArea != null) r.deliveryArea!,
      'Płatność: ${[
        'kartą online',
        if (r.takeawayCard) 'kartą przy odbiorze',
        if (r.takeawayCash) 'gotówką',
      ].join(', ')}',
    ];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceRaised,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Glyph(AppIcons.moped, size: 22, color: AppColors.accent),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [for (final l in lines) Text(l, style: text.bodyMedium?.copyWith(fontFeatures: _tabular))],
            ),
          ),
        ],
      ),
    );
  }
}

class _DishRow extends StatelessWidget {
  const _DishRow({required this.item, required this.inCart, required this.onAdd});

  final MenuItem item;
  final int inCart;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return InkWell(
      onTap: onAdd,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    style: text.titleMedium?.copyWith(color: item.available ? null : AppColors.textMuted),
                  ),
                  if (item.description != null)
                    Text(
                      item.description!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                    ),
                  const SizedBox(height: 4),
                  if (!item.available)
                    Text(
                      'Chwilowo niedostępne',
                      style: text.titleSmall?.copyWith(color: AppColors.error, fontFeatures: _tabular),
                    )
                  else
                    DiscountedPrice(
                      item: item,
                      style: text.titleSmall?.copyWith(color: AppColors.accent, fontFeatures: _tabular),
                    ),
                ],
              ),
            ),
            if (item.photoUrl != null) ...[
              const SizedBox(width: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.network(
                  item.photoUrl!,
                  width: 64,
                  height: 64,
                  fit: BoxFit.cover,
                  cacheWidth: 192,
                  errorBuilder: (_, _, _) => const SizedBox(width: 64, height: 64),
                ),
              ),
            ],
            const SizedBox(width: 8),
            if (onAdd != null)
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
                child: inCart == 0
                    ? IconButton.filledTonal(
                        key: const ValueKey('add'),
                        tooltip: 'Dodaj',
                        onPressed: onAdd,
                        icon: const Glyph(AppIcons.plus, size: 18),
                      )
                    : Container(
                        key: ValueKey('count-$inCart'),
                        width: 40,
                        height: 40,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: AppColors.accentFill, shape: BoxShape.circle),
                        child: Text(
                          '$inCart',
                          style: text.titleSmall?.copyWith(color: AppColors.onAccent, fontFeatures: _tabular),
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Wybór wariantu (jeden) i dodatków (kilka) przed dodaniem do koszyka.
class _OptionsSheet extends StatefulWidget {
  const _OptionsSheet({required this.item});

  final MenuItem item;

  @override
  State<_OptionsSheet> createState() => _OptionsSheetState();
}

class _OptionsSheetState extends State<_OptionsSheet> {
  late MenuOption? _variant = widget.item.variants.firstOrNull;
  final _addons = <MenuOption>{};
  int _quantity = 1;

  /// Cena sztuki z wariantem i dodatkami, jeszcze bez zniżki na dział.
  int get _baseUnit => (_variant?.priceGrosze ?? widget.item.priceGrosze) + _addons.fold(0, (s, a) => s + a.priceGrosze);

  /// Ta sama cena po zniżce na dział, jeśli trwa wydarzenie ze zniżką (do pokazania w przycisku).
  int get _unit => widget.item.priceAfterDiscount(_baseUnit);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final item = widget.item;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewPaddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(item.name, style: text.titleLarge),
          if (item.variants.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text('Wybierz', style: text.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final v in item.variants)
                  ChoiceChip(
                    selected: _variant == v,
                    onSelected: (_) => setState(() => _variant = v),
                    label: Text('${v.name} · ${Fmt.price(v.priceGrosze)}'),
                  ),
              ],
            ),
          ],
          if (item.addons.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text('Dodatki', style: text.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final a in item.addons)
                  FilterChip(
                    selected: _addons.contains(a),
                    onSelected: (v) => setState(() => v ? _addons.add(a) : _addons.remove(a)),
                    label: Text('${a.name} +${Fmt.price(a.priceGrosze)}'),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              IconButton.outlined(
                onPressed: _quantity > 1 ? () => setState(() => _quantity--) : null,
                icon: const Glyph(AppIcons.minus, size: 18),
              ),
              SizedBox(
                width: 44,
                child: Text('$_quantity', textAlign: TextAlign.center, style: text.titleLarge?.copyWith(fontFeatures: _tabular)),
              ),
              IconButton.outlined(
                onPressed: _quantity < 20 ? () => setState(() => _quantity++) : null,
                icon: const Glyph(AppIcons.plus, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.pop(
                    context,
                    CartLine(
                      menuItemId: item.id,
                      name: item.name,
                      unitPriceGrosze: _baseUnit,
                      quantity: _quantity,
                      variant: _variant?.name,
                      addons: [for (final a in item.addons) if (_addons.contains(a)) a.name],
                      discounts: item.discounts,
                    ),
                  ),
                  child: Text('Dodaj · ${Fmt.price(_unit * _quantity)}'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------
// Koszyk i zamówienie
// ---------------------------------------------------------------

class CheckoutScreen extends ConsumerStatefulWidget {
  const CheckoutScreen({super.key, required this.restaurantId});

  final String restaurantId;

  @override
  ConsumerState<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends ConsumerState<CheckoutScreen> {
  OrderKind? _kind;
  PaymentChoice _payment = PaymentChoice.card;

  /// „Na godzinę”: wybrany dzień i godzina. Null godziny przy [_scheduled]: jeszcze nie wybrano.
  bool _scheduled = false;
  DateTime? _day;
  DateTime? _when;
  final _slots = ScrollController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _street = TextEditingController();
  final _city = TextEditingController();
  /// Uwagi do zamówienia (dla lokalu), przy dostawie i odbiorze.
  final _note = TextEditingController();

  /// Uwagi do adresu (kod do klatki, piętro, opis budynku), tylko przy dostawie.
  final _addressNote = TextEditingController();

  /// Kod rabatowy lokalu albo osobisty z Konto → Kody (0116): rabat od dań, bez opłaty za dostawę.
  late final _code = DiscountCodeController(
    (code) => ref
        .read(repositoryProvider)
        .checkDiscount(widget.restaurantId, code, startsAt: _scheduled ? _when : null, takeaway: true),
  );
  bool _busy = false;
  bool _prefilled = false;

  /// Wycena dostawy pod wpisany adres, gdy lokal liczy opłatę według odległości (0108): adres → położenie z Mapbox
  /// → `delivery_quote`. [_quoteKey] to adres w polach, [_quoteDoneKey] adres, dla którego jest wynik.
  _QuoteStatus _quoteStatus = _QuoteStatus.idle;
  DeliveryQuote? _quote;
  GeoPoint? _point;
  String _quoteKey = '';
  String? _quoteDoneKey;
  Timer? _quoteTimer;
  int _quoteSeq = 0;

  @override
  void initState() {
    super.initState();
    _street.addListener(_onAddressChanged);
    _city.addListener(_onAddressChanged);
  }

  @override
  void dispose() {
    _quoteTimer?.cancel();
    _name.dispose();
    _phone.dispose();
    _street.dispose();
    _city.dispose();
    _note.dispose();
    _addressNote.dispose();
    _code.dispose();
    _slots.dispose();
    super.dispose();
  }

  void _prefill(Profile? profile, RestaurantDetail r) {
    if (_prefilled) return;
    _prefilled = true;
    _name.text = profile?.firstName ?? profile?.fullName ?? '';
    _phone.text = profile?.phone == null ? '' : Fmt.phone(profile!.phone);
    // Adres domyślny z ustawień (Konto → Adresy dostawy), a kod do klatki i opis budynku jako uwagi do adresu dla
    // dostawcy (przy odbiorze osobistym ich nie ma). Drugi adres wybiera się nad polami adresu.
    if (profile?.effectiveDefaultSlot case final slot?) {
      _fillAddress(profile!, slot);
    } else {
      _city.text = r.city;
    }
  }

  /// Wybrany zapisany adres w koszyku (1 albo 2). Null: wpisany ręcznie albo brak.
  int? _addressSlot;

  void _fillAddress(Profile profile, int slot) {
    final a = profile.address(slot);
    if (a == null) return;
    _addressSlot = slot;
    _street.text = a.line;
    _city.text = a.cityLine;
    _addressNote.text = a.deliveryHint ?? '';
  }

  String get _addressKey => '${_street.text.trim()}|${_city.text.trim()}'.toLowerCase();

  /// Adres się zmienił: wycena od nowa po chwili bez pisania. Bez stref według odległości nic nie sprawdzamy.
  void _onAddressChanged() {
    final key = _addressKey;
    if (key == _quoteKey) return;
    _quoteKey = key;
    _quoteTimer?.cancel();
    final r = ref.read(restaurantProvider(widget.restaurantId)).value;
    if (r == null || !r.feeByDistance || _street.text.trim().isEmpty) return;
    _quoteTimer = Timer(const Duration(milliseconds: 700), () => _runQuote(r));
    // Zmiana może przyjść w trakcie budowania (uzupełnienie adresu z konta), więc odświeżenie po klatce.
    Future.microtask(() {
      if (mounted) setState(() {});
    });
  }

  Future<void> _runQuote(RestaurantDetail r) async {
    final seq = ++_quoteSeq;
    final key = _addressKey;
    if (mounted) setState(() => _quoteStatus = _QuoteStatus.loading);
    var status = _QuoteStatus.failed;
    DeliveryQuote? quote;
    GeoPoint? point;
    try {
      final geocoder = ref.read(geocoderProvider);
      if (geocoder.configured) {
        point = await geocoder.locate(_street.text, _city.text);
        if (point == null) {
          status = _QuoteStatus.notFound;
        } else {
          quote = await ref.read(repositoryProvider).deliveryQuote(r.id, point);
          status = _QuoteStatus.ready;
        }
      }
    } catch (_) {
      status = _QuoteStatus.failed;
    }
    if (!mounted || seq != _quoteSeq) return;
    setState(() {
      _quoteStatus = status;
      _quote = quote;
      _point = point;
      _quoteDoneKey = key;
    });
  }

  /// Opłata za dostawę pod wpisany adres. Null: przy strefach według odległości adres jeszcze niesprawdzony, poza
  /// obszarem albo nieznaleziony (wtedy zamówić się nie da).
  int? _deliveryFee(RestaurantDetail r) {
    if (!r.feeByDistance) return r.deliveryFeeGrosze;
    final q = _quote;
    if (_quoteDoneKey != _addressKey || _quoteStatus != _QuoteStatus.ready || q == null || !q.inArea) return null;
    return q.feeGrosze;
  }

  /// Dlaczego przy strefach według odległości nie da się jeszcze zamówić. Null: można.
  String? _quoteProblem(RestaurantDetail r) {
    if (!r.feeByDistance) return null;
    if (_street.text.trim().isEmpty) return 'Podaj ulicę i numer domu.';
    if (_quoteDoneKey != _addressKey || _quoteStatus == _QuoteStatus.loading || _quoteStatus == _QuoteStatus.idle) {
      return 'Sprawdzamy odległość od lokalu. Chwila…';
    }
    return switch (_quoteStatus) {
      _QuoteStatus.notFound => 'Nie znaleźliśmy tego adresu na mapie. Sprawdź ulicę, numer domu i miasto.',
      _QuoteStatus.failed => 'Nie udało się sprawdzić odległości. Sprawdź internet i spróbuj jeszcze raz.',
      _ when _quote?.inArea != true =>
        'Ten adres jest poza obszarem dostawy lokalu (do ${kmText(_quote?.maxKm ?? r.deliveryFeeTiers.last.km)}).',
      _ => null,
    };
  }

  Future<void> _submit(RestaurantDetail r, List<CartLine> cart) async {
    final kind = _kind!;
    final subtotal = cart.fold(0, (s, l) => s + l.totalGrosze);
    if (_name.text.trim().isEmpty || _phone.text.trim().isEmpty) {
      showMessage(context, 'Podaj imię i numer telefonu, żeby lokal i dostawca mogli się z Tobą skontaktować.',
          tone: ToastTone.warning);
      return;
    }
    if (kind == OrderKind.delivery && _street.text.trim().isEmpty) {
      showMessage(context, 'Podaj ulicę i numer domu.', tone: ToastTone.warning);
      return;
    }
    if (kind == OrderKind.delivery && subtotal < r.deliveryMinGrosze) {
      showMessage(context, 'Minimalne zamówienie z dostawą to ${Fmt.price(r.deliveryMinGrosze)}.', tone: ToastTone.warning);
      return;
    }
    final quoteProblem = kind == OrderKind.delivery ? _quoteProblem(r) : null;
    if (quoteProblem != null) {
      showMessage(context, quoteProblem, tone: ToastTone.warning);
      return;
    }
    if (r.cartLimitProblem(cart) case final problem?) {
      showMessage(context, problem, tone: ToastTone.warning);
      return;
    }
    if (_scheduled && _when == null) {
      showMessage(context, 'Wybierz dzień i godzinę albo „Jak najszybciej”.', tone: ToastTone.warning);
      return;
    }
    setState(() => _busy = true);
    final repo = ref.read(repositoryProvider);
    try {
      // Kod, który nie działa, zatrzymuje zamówienie z wyjaśnieniem, zamiast zamówić po cichu bez rabatu.
      final codeOk = await _code.ready();
      if (!mounted) return;
      final codeProblem = !codeOk
          ? _code.error ?? 'Nie udało się sprawdzić kodu rabatowego.'
          : (_code.discount?.missingFor(subtotal) ?? 0) > 0
          ? '${_code.discount!.cartLabel(subtotal)} Dodaj dania albo usuń kod.'
          : null;
      if (codeProblem != null) {
        showMessage(context, codeProblem, tone: ToastTone.warning);
        return;
      }
      final placed = await repo.placeOrder(
        restaurantId: r.id,
        kind: kind,
        lines: cart,
        payment: _payment,
        name: _name.text,
        phone: _phone.text,
        address: kind == OrderKind.delivery ? '${_street.text.trim()}, ${_city.text.trim()}' : null,
        note: _note.text,
        addressNote: kind == OrderKind.delivery ? _addressNote.text : null,
        scheduledFor: _scheduled ? _when : null,
        addressPoint: kind == OrderKind.delivery && r.feeByDistance ? _point : null,
        discountCode: _code.code,
      );
      final id = placed.id;
      if (_payment == PaymentChoice.card) {
        if (!mounted) return;
        final paid = await showTableSheet<bool>(
          context: context,
          isDismissible: false,
          enableDrag: false,
          builder: (_) => _CardPaymentSheet(orderId: id, totalGrosze: placed.totalGrosze),
        );
        if (paid != true) {
          // Bez płatności zamówienie nie trafia do lokalu. Odwołujemy je, żeby nie wisiało.
          await repo.cancelOrder(id);
          if (mounted) showMessage(context, 'Płatność przerwana. Zamówienie nie zostało wysłane.', tone: ToastTone.warning);
          return;
        }
      }
      ref.read(cartProvider(r.id).notifier).clear();
      ref.invalidate(myOrdersProvider);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      context.go(AppRoutes.orderDetail(id));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// „Kiedy”: jak najszybciej albo na godzinę (dzień z paska i godzina co 15 minut w godzinach otwarcia).
  List<Widget> _whenSection(RestaurantDetail r, OrderKind kind) {
    final text = Theme.of(context).textTheme;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final days = [for (var i = 0; i < 7; i++) DateTime(today.year, today.month, today.day + i)];
    final open = [for (final d in days) if (r.orderSlots(kind, d, now).isNotEmpty) d];
    final day = _day != null && open.contains(_day) ? _day! : (open.isEmpty ? today : open.first);
    final slots = r.orderSlots(kind, day, now);
    return [
      Text('Kiedy', style: text.titleMedium),
      const SizedBox(height: 10),
      SegmentedButton<bool>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: false, label: Text('Jak najszybciej')),
          ButtonSegment(value: true, label: Text('Na godzinę')),
        ],
        selected: {_scheduled},
        onSelectionChanged: (s) {
          setState(() => _scheduled = s.first);
          // Kod może działać tylko w wybranych dniach.
          _code.recheck();
        },
      ),
      if (_scheduled) ...[
        const SizedBox(height: 12),
        SizedBox(
          height: 64,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: days.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, i) => DayTile(
              day: days[i],
              index: i,
              selected: days[i] == day,
              enabled: open.contains(days[i]),
              onTap: () => setState(() {
                _day = days[i];
                _when = null;
                if (_slots.hasClients) _slots.jumpTo(0);
              }),
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (slots.isEmpty)
          Text(
            'W najbliższych dniach lokal nie przyjmuje zamówień na godzinę.',
            style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
          )
        else
          SizedBox(
            height: 46,
            child: ListView.separated(
              controller: _slots,
              scrollDirection: Axis.horizontal,
              itemCount: slots.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) => SizedBox(
                width: 76,
                child: SlotButton(
                  label: Fmt.time(slots[i]),
                  selected: slots[i] == _when,
                  onTap: () {
                    setState(() {
                      _day = day;
                      _when = slots[i];
                    });
                    _code.recheck();
                  },
                ),
              ),
            ),
          ),
        const SizedBox(height: 8),
        Text(
          _when == null
              ? (kind == OrderKind.delivery ? 'Wybierz, o której mamy przywieźć zamówienie.' : 'Wybierz, o której odbierzesz zamówienie.')
              : '${kind == OrderKind.delivery ? 'Dostawa' : 'Odbiór'}: ${Fmt.dayLong(_when!)}, ${Fmt.time(_when!)}',
          style: text.bodyMedium?.copyWith(color: _when == null ? AppColors.textMuted : AppColors.text),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final async = ref.watch(restaurantProvider(widget.restaurantId));
    final cart = ref.watch(cartProvider(widget.restaurantId));
    final profile = ref.watch(profileProvider).value;

    return Scaffold(
      appBar: AppBar(leading: glassLeading(context), title: const Text('Koszyk')),
      body: async.when(
        loading: () => const LoadingView(),
        error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(restaurantProvider(widget.restaurantId))),
        data: (r) {
          if (cart.isEmpty) {
            return MessageView(
              icon: AppIcons.shoppingBag,
              title: 'Koszyk jest pusty',
              message: 'Dodaj dania z menu lokalu.',
              actionLabel: 'Wróć do menu',
              onAction: () => context.pop(),
            );
          }
          _prefill(profile, r);
          final kind = _kind ??= r.deliveryEnabled ? OrderKind.delivery : OrderKind.pickup;
          if ((_payment == PaymentChoice.cash && !r.takeawayCash) ||
              (_payment == PaymentChoice.cardOnDelivery && !r.takeawayCard)) {
            _payment = PaymentChoice.card;
          }
          final subtotal = cart.fold(0, (s, l) => s + l.totalGrosze);
          final byDistance = kind == OrderKind.delivery && r.feeByDistance;
          final knownFee = kind == OrderKind.delivery ? _deliveryFee(r) : 0;
          final fee = knownFee ?? 0;
          final quoteProblem = byDistance ? _quoteProblem(r) : null;
          final belowMin = kind == OrderKind.delivery && subtotal < r.deliveryMinGrosze;
          final overLimit = r.cartLimitProblem(cart);

          return ListView(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 32 + MediaQuery.paddingOf(context).bottom),
            children: [
              Text(r.name, style: text.titleLarge),
              const SizedBox(height: 12),
              if (r.deliveryEnabled && r.pickupEnabled)
                SegmentedButton<OrderKind>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: OrderKind.delivery, label: Text('Dostawa')),
                    ButtonSegment(value: OrderKind.pickup, label: Text('Odbiór osobisty')),
                  ],
                  selected: {kind},
                  // Dostawa i odbiór mają inny czas przygotowania, więc godzinę wybiera się od nowa.
                  onSelectionChanged: (s) => setState(() {
                    _kind = s.first;
                    _when = null;
                  }),
                )
              else
                Text(kind.label, style: text.titleMedium),
              const SizedBox(height: 16),
              ..._whenSection(r, kind),
              const SizedBox(height: 16),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                  child: Column(
                    children: [
                      for (final l in cart)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(l.name, style: text.titleSmall),
                                    if (l.details != null)
                                      Text(l.details!, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
                                    Text(Fmt.price(l.totalGrosze), style: text.bodyMedium?.copyWith(fontFeatures: _tabular)),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: l.quantity == 1 ? 'Usuń' : 'Mniej',
                                onPressed: () => ref.read(cartProvider(r.id).notifier).setQuantity(l.key, l.quantity - 1),
                                icon: Glyph(l.quantity == 1 ? AppIcons.trash : AppIcons.minus, size: 18),
                              ),
                              Text('${l.quantity}', style: text.titleMedium?.copyWith(fontFeatures: _tabular)),
                              IconButton(
                                tooltip: 'Więcej',
                                onPressed: l.quantity >= 99 || !r.canAddMore(cart, l.menuItemId)
                                    ? null
                                    : () => ref.read(cartProvider(r.id).notifier).setQuantity(l.key, l.quantity + 1),
                                icon: const Glyph(AppIcons.plus, size: 18),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(kind == OrderKind.delivery ? 'Dokąd dowieźć' : 'Kto odbiera', style: text.titleMedium),
              const SizedBox(height: 10),
              TextField(controller: _name, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Imię')),
              const SizedBox(height: 10),
              TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Telefon'),
              ),
              if (kind == OrderKind.delivery) ...[
                if (profile?.address1 != null && profile?.address2 != null) ...[
                  // Dwa zapisane adresy (0083): wybór nad polami, domyślny zaznaczony na start.
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final slot in const [1, 2])
                        ChoiceChip(
                          label: Text(profile!.address(slot)!.line),
                          selected: _addressSlot == slot,
                          onSelected: (_) => setState(() => _fillAddress(profile, slot)),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: _street,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(labelText: 'Ulica, numer domu i mieszkania'),
                ),
                const SizedBox(height: 10),
                TextField(controller: _city, decoration: const InputDecoration(labelText: 'Miasto')),
                if (r.feeByDistance) ...[
                  const SizedBox(height: 10),
                  _DeliveryQuoteLine(
                    restaurant: r,
                    status: _street.text.trim().isEmpty
                        ? _QuoteStatus.idle
                        : _quoteDoneKey == _addressKey ? _quoteStatus : _QuoteStatus.loading,
                    quote: _quote,
                    onRetry: () => _runQuote(r),
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: _addressNote,
                  maxLength: 300,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Uwagi do adresu (opcjonalnie)',
                    hintText: 'Na przykład: kod do klatki 12, drugie piętro',
                  ),
                ),
              ] else ...[
                const SizedBox(height: 8),
                Text('Odbiór: ${r.address}, ${r.city}', style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
              ],
              const SizedBox(height: 10),
              TextField(
                controller: _note,
                maxLength: 300,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Uwagi do zamówienia (opcjonalnie)',
                  hintText: 'Na przykład: bez cebuli, sztućce dla dwóch osób',
                ),
              ),
              const SizedBox(height: 8),
              Text('Płatność', style: text.titleMedium),
              const SizedBox(height: 10),
              _PaymentOption(
                icon: AppIcons.creditCard,
                title: 'Karta online',
                subtitle: 'Płacisz teraz w aplikacji',
                selected: _payment == PaymentChoice.card,
                onTap: () => setState(() => _payment = PaymentChoice.card),
              ),
              if (r.takeawayCard) ...[
                const SizedBox(height: 8),
                _PaymentOption(
                  icon: AppIcons.creditCard,
                  title: 'Karta przy odbiorze',
                  subtitle: kind == OrderKind.delivery
                      ? 'Płacisz kartą dostawcy przy drzwiach'
                      : 'Płacisz kartą w lokalu przy odbiorze',
                  selected: _payment == PaymentChoice.cardOnDelivery,
                  onTap: () => setState(() => _payment = PaymentChoice.cardOnDelivery),
                ),
              ],
              if (r.takeawayCash) ...[
                const SizedBox(height: 8),
                _PaymentOption(
                  icon: AppIcons.money,
                  title: 'Gotówka',
                  subtitle: kind == OrderKind.delivery ? 'Płacisz dostawcy przy drzwiach' : 'Płacisz przy odbiorze w lokalu',
                  selected: _payment == PaymentChoice.cash,
                  onTap: () => setState(() => _payment = PaymentChoice.cash),
                ),
              ],
              const SizedBox(height: 20),
              DiscountCodeField(
                controller: _code,
                resultText: (d) => d.cartLabel(subtotal),
                resultOk: (d) => d.missingFor(subtotal) == 0,
              ),
              const SizedBox(height: 20),
              ListenableBuilder(
                listenable: _code,
                builder: (context, _) {
                  final discount = _code.discount?.amountFor(subtotal) ?? 0;
                  return Column(
                    children: [
                      _SumRow(label: 'Dania', value: subtotal),
                      if (discount > 0) _SumRow(label: 'Rabat ${_code.discount!.code}', value: -discount),
                      if (kind == OrderKind.delivery)
                        _SumRow(label: 'Dostawa', value: knownFee, missing: 'po sprawdzeniu adresu'),
                      const SizedBox(height: 4),
                      _SumRow(label: 'Razem', value: subtotal + fee - discount, strong: true),
                    ],
                  );
                },
              ),
              if (belowMin)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Do minimalnego zamówienia z dostawą brakuje ${Fmt.price(r.deliveryMinGrosze - subtotal)}.',
                    style: text.bodyMedium?.copyWith(color: AppColors.error),
                  ),
                ),
              if (overLimit != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(overLimit, style: text.bodyMedium?.copyWith(color: AppColors.error)),
                ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy || belowMin || quoteProblem != null ? null : () => _submit(r, cart),
                child: ListenableBuilder(
                  listenable: _code,
                  builder: (_, _) {
                    final total = Fmt.price(subtotal + fee - (_code.discount?.amountFor(subtotal) ?? 0));
                    return Text(_payment == PaymentChoice.card ? 'Zamawiam i płacę $total' : 'Zamawiam · $total');
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _PaymentOption extends StatelessWidget {
  const _PaymentOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final AppIconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return PressScale(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: selected ? AppColors.accentTint : AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: selected ? AppColors.accent : AppColors.ring, width: selected ? 1.5 : 1),
        ),
        child: Row(
          children: [
            Glyph(icon, size: 22, color: selected ? AppColors.accent : AppColors.textMuted),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: text.titleSmall),
                  Text(subtitle, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
                ],
              ),
            ),
            Glyph(selected ? AppIcons.checkCircle : AppIcons.circle, size: 20, color: selected ? AppColors.accent : AppColors.ring),
          ],
        ),
      ),
    );
  }
}

enum _QuoteStatus { idle, loading, ready, notFound, failed }

/// Opłata za dostawę pod wpisany adres przy strefach według odległości (0108): odległość i cena albo powód, dla
/// którego nie da się zamówić.
class _DeliveryQuoteLine extends StatelessWidget {
  const _DeliveryQuoteLine({required this.restaurant, required this.status, required this.quote, required this.onRetry});

  final RestaurantDetail restaurant;
  final _QuoteStatus status;
  final DeliveryQuote? quote;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final tiers = restaurant.deliveryFeeTiers;
    final q = quote;
    final (AppIconData icon, Color color, String message, bool retry) = switch (status) {
      _QuoteStatus.idle => (AppIcons.moped, AppColors.textMuted, 'Opłata zależy od odległości: ${deliveryTiersText(tiers)}.', false),
      _QuoteStatus.loading => (AppIcons.moped, AppColors.textMuted, 'Sprawdzamy odległość od lokalu…', false),
      _QuoteStatus.notFound => (
        AppIcons.warning,
        AppColors.error,
        'Nie znaleźliśmy tego adresu na mapie. Sprawdź ulicę, numer domu i miasto.',
        false,
      ),
      _QuoteStatus.failed => (
        AppIcons.warning,
        AppColors.error,
        'Nie udało się sprawdzić odległości. Sprawdź internet.',
        true,
      ),
      _QuoteStatus.ready when q != null && q.inArea && q.feeGrosze != null => (
        AppIcons.moped,
        AppColors.accent,
        'Dostawa ${q.feeGrosze == 0 ? 'gratis' : Fmt.price(q.feeGrosze!)}'
            '${q.distanceM == null ? '' : ' · ok. ${kmText(q.distanceM! / 1000)} od lokalu'}',
        false,
      ),
      _QuoteStatus.ready => (
        AppIcons.warning,
        AppColors.error,
        'Ten adres jest poza obszarem dostawy lokalu (do ${kmText(q?.maxKm ?? tiers.last.km)}'
            '${q?.distanceM == null ? '' : ', a adres jest ok. ${kmText(q!.distanceM! / 1000)} od lokalu'}). '
            'Wybierz inny adres albo odbiór osobisty.',
        false,
      ),
    };
    return Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: status == _QuoteStatus.loading
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Glyph(icon, size: 18, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: text.bodyMedium?.copyWith(color: color == AppColors.accent ? AppColors.text : color, fontFeatures: _tabular),
            ),
          ),
          if (retry) TextButton(onPressed: onRetry, child: const Text('Spróbuj ponownie')),
        ],
      ),
    );
  }
}

class _SumRow extends StatelessWidget {
  const _SumRow({required this.label, required this.value, this.strong = false, this.missing});

  final String label;

  /// Null: kwota jeszcze nieznana, zamiast niej [missing].
  final int? value;
  final bool strong;
  final String? missing;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final style = (strong ? text.titleLarge : text.bodyLarge)?.copyWith(fontFeatures: _tabular);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Text(label, style: strong ? text.titleMedium : text.bodyLarge?.copyWith(color: AppColors.textMuted)),
          const SizedBox(width: 12),
          Expanded(
            child: value == null
                ? Text(missing ?? '–', textAlign: TextAlign.end, style: text.bodyMedium?.copyWith(color: AppColors.textMuted))
                : Text(Fmt.price(value!), textAlign: TextAlign.end, style: style),
          ),
        ],
      ),
    );
  }
}

/// Płatność kartą online. Bez operatora płatności działa tryb testowy: nic nie jest pobierane.
class _CardPaymentSheet extends ConsumerStatefulWidget {
  const _CardPaymentSheet({required this.orderId, required this.totalGrosze});

  final String orderId;
  final int totalGrosze;

  @override
  ConsumerState<_CardPaymentSheet> createState() => _CardPaymentSheetState();
}

class _CardPaymentSheetState extends ConsumerState<_CardPaymentSheet> {
  bool _busy = false;

  Future<void> _pay() async {
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).payOrderTest(widget.orderId);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final test = ref.watch(paymentsTestModeProvider).value ?? true;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewPaddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Glyph(AppIcons.creditCard, size: 24, color: AppColors.accent),
              const SizedBox(width: 10),
              Text('Płatność kartą', style: text.titleLarge),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surfaceRaised,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                Text('Do zapłaty', style: text.titleMedium),
                const Spacer(),
                Text(Fmt.price(widget.totalGrosze), style: text.headlineSmall?.copyWith(fontFeatures: _tabular)),
              ],
            ),
          ),
          if (test) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                'Tryb testowy: płatności kartą nie są jeszcze podłączone. Nic nie zostanie pobrane, '
                'a zamówienie trafi do lokalu jako opłacone.',
                style: text.bodySmall,
              ),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy || !test ? null : _pay,
            child: Text(_busy ? 'Płacę…' : 'Zapłać ${Fmt.price(widget.totalGrosze)}'),
          ),
          const SizedBox(height: 6),
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context, false),
            style: TextButton.styleFrom(foregroundColor: AppColors.textMuted),
            child: const Text('Anuluj'),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------
// Śledzenie zamówienia
// ---------------------------------------------------------------

class OrderDetailScreen extends ConsumerWidget {
  const OrderDetailScreen({super.key, required this.orderId});

  final String orderId;

  Future<void> _cancel(BuildContext context, WidgetRef ref, GuestOrder order) async {
    final ok = await showConfirmSheet(
      context: context,
      title: 'Odwołać zamówienie #${order.number}?',
      message: order.paid ? 'Pieniądze wrócą na kartę.' : 'Lokal jeszcze go nie przyjął.',
      icon: AppIcons.xCircle,
      action: 'Odwołaj zamówienie',
      color: AppColors.error,
    );
    if (!ok) return;
    try {
      await ref.read(repositoryProvider).cancelOrder(order.id);
      ref
        ..invalidate(guestOrderProvider(order.id))
        ..invalidate(myOrdersProvider);
      if (context.mounted) showMessage(context, 'Zamówienie odwołane.');
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final async = ref.watch(guestOrderProvider(orderId));
    final reviewed = ref.watch(myReviewedOrdersProvider).value ?? const <String>{};
    return Scaffold(
      appBar: AppBar(leading: glassLeading(context), title: Text(async.value == null ? 'Zamówienie' : 'Zamówienie #${async.value!.number}')),
      body: async.when(
        skipLoadingOnReload: true,
        loading: () => const LoadingView(),
        error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(guestOrderProvider(orderId))),
        data: (o) {
          if (o == null) {
            return const MessageView(icon: AppIcons.receipt, title: 'Nie ma takiego zamówienia', message: 'Mogło należeć do innego konta.');
          }
          return RefreshIndicator(
            onRefresh: () async => ref.invalidate(guestOrderProvider(orderId)),
            child: ListView(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 32 + MediaQuery.paddingOf(context).bottom),
              children: [
                Text(o.restaurantName, style: text.titleLarge),
                Text(
                  '${o.kind.label} · ${Fmt.dateTime(o.openedAt)}',
                  style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                ),
                if (o.scheduledFor case final at?) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Glyph(AppIcons.calendarDots, size: 18, color: AppColors.accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${o.kind == OrderKind.delivery ? 'Dostawa' : 'Odbiór'} na godzinę: ${Fmt.dateTime(at)}',
                          style: text.titleSmall,
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                _StageCard(order: o),
                const SizedBox(height: 16),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final i in o.items)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 30,
                                  child: Text('${i.quantity}×',
                                      style: text.bodyMedium?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular)),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(i.name, style: text.bodyMedium),
                                      if (i.details != null)
                                        Text(i.details!, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
                                    ],
                                  ),
                                ),
                                Text(Fmt.price(i.totalGrosze), style: text.bodyMedium?.copyWith(fontFeatures: _tabular)),
                              ],
                            ),
                          ),
                        if (o.discountGrosze > 0) ...[
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Rabat${o.discountLabel == null ? '' : ' ${o.discountLabel}'}',
                                  style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                                ),
                              ),
                              Text(
                                Fmt.price(-o.discountGrosze),
                                style: text.bodyMedium?.copyWith(color: AppColors.accent, fontFeatures: _tabular),
                              ),
                            ],
                          ),
                        ],
                        if (o.feeGrosze > 0) ...[
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Expanded(child: Text('Dostawa', style: text.bodyMedium?.copyWith(color: AppColors.textMuted))),
                              Text(Fmt.price(o.feeGrosze), style: text.bodyMedium?.copyWith(fontFeatures: _tabular)),
                            ],
                          ),
                        ],
                        Divider(height: 20, color: AppColors.ring),
                        Row(
                          children: [
                            Expanded(child: Text('Razem', style: text.titleMedium)),
                            Text(Fmt.price(o.totalGrosze), style: text.titleLarge?.copyWith(fontFeatures: _tabular)),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          switch (o.payment) {
                            PaymentChoice.cash => 'Gotówka ${o.kind == OrderKind.delivery ? 'u dostawcy' : 'przy odbiorze'}',
                            PaymentChoice.cardOnDelivery =>
                              'Karta ${o.kind == OrderKind.delivery ? 'u dostawcy' : 'przy odbiorze'}'
                                  '${o.paid ? ' · opłacone' : ''}',
                            PaymentChoice.card =>
                              'Karta online · ${o.paid ? 'opłacone' : 'nieopłacone'}${o.testPayment ? ' (test)' : ''}',
                          },
                          style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  o.kind == OrderKind.delivery ? 'Dostawa: ${o.address ?? ''}' : 'Odbiór: ${o.restaurantAddress}',
                  style: text.bodyMedium,
                ),
                const SizedBox(height: 16),
                if (o.canReview && !reviewed.contains(o.id)) ...[
                  // Zweryfikowana opinia tylko przez 48 godzin po dostawie albo odbiorze (0082).
                  FilledButton.icon(
                    onPressed: () => context.push(AppRoutes.review(o.restaurantId, orderId: o.id)),
                    icon: const Glyph(AppIcons.star, size: 18),
                    label: Text('Oceń zamówienie do ${Fmt.time(o.reviewDeadline!)}, ${Fmt.dayShort(o.reviewDeadline!)}'),
                  ),
                  const SizedBox(height: 8),
                ],
                OutlinedButton.icon(
                  onPressed: () => launchUrl(Uri(scheme: 'tel', path: o.restaurantPhone)),
                  icon: const Glyph(AppIcons.phone, size: 18),
                  label: const Text('Zadzwoń do lokalu'),
                ),
                if (o.canCancel) ...[
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => _cancel(context, ref, o),
                    style: TextButton.styleFrom(foregroundColor: AppColors.error),
                    child: const Text('Odwołaj zamówienie'),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Postęp zamówienia: kroki od złożenia do dostarczenia, na żywo.
class _StageCard extends StatelessWidget {
  const _StageCard({required this.order});

  final GuestOrder order;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final o = order;
    if (o.stage == OrderStage.rejected || o.stage == OrderStage.cancelled) {
      return Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Glyph(AppIcons.prohibit, size: 26, color: AppColors.error),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(o.stage == OrderStage.rejected ? 'Lokal odrzucił zamówienie' : 'Zamówienie odwołane',
                        style: text.titleMedium),
                    if (o.rejectReason != null)
                      Text(o.rejectReason!, style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    final delivery = o.kind == OrderKind.delivery;
    final at = o.scheduledFor;
    final steps = [
      ('Złożone', 'Czekamy, aż lokal potwierdzi'),
      if (at != null)
        ('Przyjęte na ${_hm(at)}', delivery ? 'Dostawca przywiezie je o ${_hm(at)}' : 'Będzie gotowe na ${_hm(at)}')
      else
        ('Przygotowujemy', o.promisedAt == null ? 'Kuchnia robi Twoje zamówienie' : 'Gotowe ok. ${_hm(o.promisedAt!)}'),
      if (delivery) ('W drodze', 'Dostawca jedzie do Ciebie') else ('Gotowe do odbioru', 'Zapraszamy do lokalu'),
      (delivery ? 'Dostarczone' : 'Odebrane', 'Smacznego!'),
    ];
    final current = switch (o.stage) {
      OrderStage.awaitingPayment || OrderStage.placed => 0,
      OrderStage.accepted => 1,
      OrderStage.ready => delivery ? 1 : 2,
      OrderStage.onTheWay => 2,
      _ => 3,
    };
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
        child: Column(
          children: [
            for (final (i, (title, hint)) in steps.indexed)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Column(
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 300),
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i <= current ? AppColors.accentFill : Colors.transparent,
                          border: Border.all(color: i <= current ? AppColors.accentFill : AppColors.ringStrong, width: 2),
                        ),
                        child: i < current || (i == current && i == steps.length - 1)
                            ? Glyph(AppIcons.check, size: 13, color: AppColors.onAccent)
                            : null,
                      ),
                      if (i < steps.length - 1)
                        Container(width: 2, height: 30, color: i < current ? AppColors.accentFill : AppColors.ring),
                    ],
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: text.titleSmall?.copyWith(color: i <= current ? AppColors.text : AppColors.textMuted),
                          ),
                          if (i == current)
                            Text(hint, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Lista moich zamówień w zakładce „Moje”: najpierw te w trakcie, potem zakończone.
class MyOrdersList extends ConsumerWidget {
  const MyOrdersList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(myOrdersProvider);
    return async.when(
      skipLoadingOnReload: true,
      loading: () => const _OrdersSkeleton(),
      error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(myOrdersProvider)),
      data: (orders) {
        final visible = orders.where((o) => o.stage != OrderStage.awaitingPayment).toList();
        if (visible.isEmpty) {
          return MessageView(
            icon: AppIcons.shoppingBag,
            title: 'Nie masz jeszcze zamówień',
            message: 'Zamów z dostawą albo na wynos w lokalu z oznaczeniem „Dostawa” albo „Na wynos”.',
            actionLabel: 'Odkrywaj lokale',
            onAction: () => context.go(AppRoutes.discover),
          );
        }
        final active = visible.where((o) => !o.stage.finished).toList();
        final done = visible.where((o) => o.stage.finished).toList();
        return RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(myOrdersProvider);
            await ref.read(myOrdersProvider.future);
          },
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
                children: [
                  if (active.isNotEmpty) ...[
                    const SectionTitle('W trakcie'),
                    for (final o in active) _OrderRow(order: o),
                  ],
                  if (done.isNotEmpty) ...[
                    const SectionTitle('Zakończone'),
                    for (final o in done) _OrderRow(order: o),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Zamówienie na liście: ikona rodzaju (dostawa albo na wynos), lokal, kiedy, kwota i stan z ikoną.
class _OrderRow extends StatelessWidget {
  const _OrderRow({required this.order});

  final GuestOrder order;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final o = order;
    final delivery = o.kind == OrderKind.delivery;
    final (AppIconData icon, Color color) = switch (o.stage) {
      OrderStage.delivered => (AppIcons.checkCircle, AppColors.textMuted),
      OrderStage.rejected || OrderStage.cancelled => (AppIcons.prohibit, AppColors.error),
      OrderStage.placed || OrderStage.awaitingPayment => (AppIcons.hourglass, AppColors.warning),
      OrderStage.onTheWay => (AppIcons.moped, AppColors.accent),
      _ => (AppIcons.cookingPot, AppColors.accent),
    };
    final when = o.scheduledFor != null ? 'na ${Fmt.dateTime(o.scheduledFor!)}' : Fmt.dateTime(o.openedAt);
    final stage = o.stage.label;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Semantics(
        button: true,
        label: '${delivery ? 'Dostawa' : 'Na wynos'} z ${o.restaurantName}, zamówienie ${o.number}, $when, '
            '${Fmt.price(o.totalGrosze)}, $stage',
        excludeSemantics: true,
        child: PressScale(
          onTap: () => context.push(AppRoutes.orderDetail(o.id)),
          child: Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: o.stage.finished ? AppColors.surfaceRaised : AppColors.accentTint,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Glyph(
                      (delivery ? AppIcons.moped : AppIcons.shoppingBag).duotone,
                      size: 24,
                      color: o.stage.finished ? AppColors.textMuted : AppColors.accent,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${o.restaurantName} · #${o.number}', style: text.titleSmall),
                        const SizedBox(height: 2),
                        Text(
                          '$when · ${Fmt.price(o.totalGrosze)}',
                          style: text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
                        ),
                        const SizedBox(height: 6),
                        _StageChip(label: stage, icon: icon, color: color),
                      ],
                    ),
                  ),
                  Glyph(AppIcons.caretRight, size: 18, color: AppColors.textMuted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Szkielet listy zamówień, zanim dane dojdą (bez animacji).
class _OrdersSkeleton extends StatelessWidget {
  const _OrdersSkeleton();

  @override
  Widget build(BuildContext context) {
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(color: AppColors.surfaceRaised, borderRadius: BorderRadius.circular(6)),
    );
    return ExcludeSemantics(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 52, 16, 0),
        children: [
          for (var i = 0; i < 3; i++)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: AppColors.ring),
              ),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(color: AppColors.surfaceRaised, borderRadius: BorderRadius.circular(14)),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [bar(160, 14), const SizedBox(height: 8), bar(110, 12)],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Stan zamówienia: ikona i słowo, nie sam kolor.
class _StageChip extends StatelessWidget {
  const _StageChip({required this.label, required this.icon, required this.color});

  final String label;
  final AppIconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(7, 4, 9, 4),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Glyph(icon, size: 13, color: color),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              style: TextStyle(fontFamily: AppTheme.fontFamily, fontSize: 12, fontWeight: FontWeight.w600, color: color),
            ),
          ),
        ],
      ),
    );
  }
}
