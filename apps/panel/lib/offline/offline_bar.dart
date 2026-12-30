import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../app/panel_sync.dart';
import '../data/providers.dart';
import '../shared/panel_widgets.dart';
import 'offline_client.dart';
import 'offline_labels.dart';
import 'panel_offline.dart';

/// Wąski pasek nad panelem, gdy nie ma internetu: ile zmian czeka na tym komputerze, potem wysyłanie do bazy.
/// Pilnuje też, żeby ekrany czytały dane od nowa po każdej zmianie, i zawczasu pobiera to, bez czego nie da się
/// pracować w razie przerwy (menu, stoliki, rachunki, dostawy).
class OfflineBar extends ConsumerStatefulWidget {
  const OfflineBar({super.key, required this.navigator, required this.child});

  /// Główny nawigator panelu: lista odrzuconych zmian otwiera się nad ekranem.
  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  /// Kiedy po starcie i jak często pobierać dane na wypadek przerwy.
  static const prepareAfter = Duration(seconds: 10);
  static const prepareEvery = Duration(minutes: 30);

  @override
  ConsumerState<OfflineBar> createState() => _OfflineBarState();
}

class _OfflineBarState extends ConsumerState<OfflineBar> {
  OfflineClient? _client;
  StreamSubscription<OfflineEvent>? _events;
  Timer? _refresh;
  Timer? _prepare;
  Timer? _release;
  final _held = <ProviderSubscription<Object?>>[];

  @override
  void initState() {
    super.initState();
    final client = _client = ref.read(offlineClientProvider);
    if (client == null) return;
    _events = client.events.listen(_onEvent);
    ref.listenManual<String?>(currentRestaurantProvider.select((r) => r?.id), (_, id) {
      _prepare?.cancel();
      _letGo();
      if (id != null) _prepare = Timer(OfflineBar.prepareAfter, _prepareData);
    }, fireImmediately: true);
  }

  void _onEvent(OfflineEvent event) {
    if (!mounted) return;
    switch (event) {
      case OfflineChanged():
        // Kilka zmian naraz to jedno odświeżenie.
        _refresh ??= Timer(const Duration(milliseconds: 30), () {
          _refresh = null;
          if (mounted) refreshPanelData(ProviderScope.containerOf(context, listen: false));
        });
      case OfflineQueued():
        Toasts.instance.show('Zapisane na tym komputerze. Pokaże się tutaj, gdy wróci internet.', icon: AppIcons.wifiOff);
      case OfflineRestored(:final sent):
        if (sent > 0 && _client!.status.value.problems.isEmpty) {
          Toasts.instance.show('Wszystko z przerwy w internecie jest już w bazie.', tone: ToastTone.success);
        }
    }
  }

  void _prepareData() {
    if (!mounted) return;
    _prepare = Timer(OfflineBar.prepareEvery, _prepareData);
    final id = ref.read(currentRestaurantProvider)?.id;
    if (id == null || _client!.mode != OfflineMode.online) return;
    _letGo();
    final today = dateOnly(DateTime.now());
    DateTime day(int n) => DateTime(today.year, today.month, today.day + n);
    final permissions = ref.read(myPermissionsProvider(id)).value ?? const <String>{};
    final orders = permissions.contains('orders');
    for (final provider in <ProviderListenable<Object?>>[
      openBusinessDayProvider(id),
      menuProvider(id),
      tablesProvider(id),
      zonesProvider(id),
      wallsProvider(id),
      elementsProvider(id),
      profileProvider(id),
      staffProvider(id),
      kitchenConfigProvider(id),
      for (var n = 0; n < 3; n++) reservationsProvider((restaurantId: id, day: day(n))),
      shiftsProvider((restaurantId: id, from: today, to: day(1))),
      shiftsProvider((restaurantId: id, from: day(1), to: day(2))),
      if (orders || permissions.contains('kitchen')) kitchenTicketsProvider(id),
      if (orders || permissions.contains('serving')) servingTicketsProvider(id),
      if (orders) ...[
        openOrdersProvider(id),
        takeawayOrdersProvider(id),
        takeawayDraftsProvider(id),
        unclosedOrdersProvider(id),
        couriersProvider(id),
        todayVehicleDaysProvider(id),
      ],
      if (permissions.contains('day_close'))
        daySummaryProvider((restaurantId: id, day: ref.read(businessDayProvider(id)).day)),
    ]) {
      _held.add(ref.listenManual(provider, (_, _) {}, onError: (_, _) {}));
    }
    // Odpowiedzi są już zapisane na dysku: zapytania na żywo nie muszą działać w tle.
    _release = Timer(const Duration(seconds: 30), _letGo);
  }

  void _letGo() {
    _release?.cancel();
    for (final s in _held) {
      s.close();
    }
    _held.clear();
  }

  @override
  void dispose() {
    _refresh?.cancel();
    _prepare?.cancel();
    _letGo();
    unawaited(_events?.cancel());
    super.dispose();
  }

  void _showProblems() {
    final context = widget.navigator.currentContext;
    if (context == null) return;
    unawaited(showDialog<void>(context: context, builder: (_) => OfflineProblemsDialog(client: _client!)));
  }

  @override
  Widget build(BuildContext context) {
    final client = _client;
    if (client == null) return widget.child;
    return ValueListenableBuilder<OfflineStatus>(
      valueListenable: client.status,
      child: widget.child,
      builder: (context, status, child) => Column(
        children: [
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: status.quiet
                ? const SizedBox(width: double.infinity)
                : OfflineStrip(status: status, onProblems: _showProblems),
          ),
          Expanded(
            child: MediaQuery.removePadding(context: context, removeTop: !status.quiet, child: child!),
          ),
        ],
      ),
    );
  }
}

/// Treść paska.
class OfflineStrip extends StatelessWidget {
  const OfflineStrip({super.key, required this.status, required this.onProblems});

  final OfflineStatus status;
  final VoidCallback onProblems;

  @override
  Widget build(BuildContext context) {
    final problems = status.problems.length;
    final (message, color) = switch (status) {
      OfflineStatus(diskError: true) => ('Nie mogę zapisać na dysku. Nie wyłączaj panelu, dopóki nie wróci internet.', AppColors.error),
      OfflineStatus(mode: OfflineMode.offline, signedIn: false) => ('Brak internetu', AppColors.warning),
      OfflineStatus(mode: OfflineMode.offline, waiting: 0) => ('Brak internetu. Możesz pracować dalej.', AppColors.warning),
      OfflineStatus(mode: OfflineMode.offline, :final waiting) => (
        'Brak internetu. Zapisane na tym komputerze: $waiting',
        AppColors.warning,
      ),
      OfflineStatus(mode: OfflineMode.sending, :final waiting, :final sent) => (
        'Wysyłam do bazy: $sent z ${sent + waiting}',
        AppColors.accent,
      ),
      _ => ('Baza nie przyjęła zmian: $problems', AppColors.error),
    };
    return Material(
      color: AppColors.surfaceRaised,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 36,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Glyph(problems > 0 && status.mode == OfflineMode.online ? AppIcons.warning : AppIcons.wifiOff, size: 16, color: color),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  message,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: color, fontWeight: FontWeight.w600),
                ),
              ),
              if (problems > 0) ...[
                const SizedBox(width: 4),
                TextButton(
                  onPressed: onProblems,
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact, foregroundColor: AppColors.error),
                  child: Text(status.mode == OfflineMode.online ? 'Pokaż' : 'Odrzucone: $problems'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Zmiany z przerwy w internecie, których baza nie przyjęła (np. stolik zajęła w tym czasie rezerwacja z aplikacji).
class OfflineProblemsDialog extends StatelessWidget {
  const OfflineProblemsDialog({super.key, required this.client});

  final OfflineClient client;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ValueListenableBuilder<OfflineStatus>(
      valueListenable: client.status,
      builder: (context, status, _) => AlertDialog(
        title: const Text('Baza nie przyjęła zmian'),
        content: SizedBox(
          width: 460,
          child: status.problems.isEmpty
              ? Text('Wszystko załatwione.', style: text.bodyMedium)
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 420),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: status.problems.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, i) {
                      final p = status.problems[i];
                      return Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${offlineLabel(p.op, client.data)}, ${DateFormat('d.MM HH:mm').format(p.op.at.toLocal())}',
                                  style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                                ),
                                Text(p.message, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
                              ],
                            ),
                          ),
                          DeleteButton(
                            onPressed: () async {
                              final ok = await confirm(
                                context,
                                title: 'Usunąć tę zmianę?',
                                message: '${offlineLabel(p.op, client.data)} nie trafi do bazy.',
                                action: 'Usuń',
                                destructive: true,
                              );
                              if (ok) await client.dropProblem(p);
                            },
                          ),
                        ],
                      );
                    },
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            style: TextButton.styleFrom(foregroundColor: AppColors.textMuted),
            child: const Text('Zamknij'),
          ),
          if (status.problems.isNotEmpty)
            TextButton(
              onPressed: status.mode == OfflineMode.online ? client.retryProblems : null,
              child: const Text('Spróbuj ponownie'),
            ),
        ],
      ),
    );
  }
}
