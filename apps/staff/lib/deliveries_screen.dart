import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_car/table_car.dart';
import 'package:table_core/table_core.dart';
import 'package:url_launcher/url_launcher.dart';

import 'courier_location.dart';
import 'data.dart';
import 'deliveries_data.dart';
import 'ui.dart';
import 'vehicle_check.dart';

const _tabular = [FontFeature.tabularFigures()];

/// Kolor gotówki do pobrania: ciepły, żeby dostawca nie przeoczył kwoty (czytelny w obu motywach).
Color get _cash => StaffColors.pending;

/// Etap kursu: słowo, ikona i kolor.
({String label, AppIconData icon, Color color}) _stage(CourseStage stage) => switch (stage) {
  CourseStage.preparing => (label: 'W przygotowaniu', icon: AppIcons.cookingPot, color: StaffColors.pending),
  CourseStage.ready => (label: 'Gotowe do odbioru', icon: AppIcons.shoppingBag, color: AppColors.accent),
  CourseStage.onTheWay => (label: 'W drodze', icon: AppIcons.moped, color: StaffColors.info),
};

/// Zakładka „Dostawy” dla stanowiska Dostawca: moje kursy, kolejka i dzisiejsze podsumowanie.
/// Kurs przydziela baza: kto pierwszy zaczął zmianę (albo najdawniej skończył kurs), ten dostaje pierwszy.
class DeliveriesTab extends ConsumerWidget {
  const DeliveriesTab({super.key, required this.onScan});

  final VoidCallback onScan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobs = ref.watch(jobsProvider).value ?? const <Job>[];
    final couriers = jobs.where((j) => j.permissions.contains('deliveries')).toList();
    final working = couriers.where((j) => j.working).firstOrNull;
    if (working == null) {
      return Scaffold(
        appBar: AppBar(leading: glassLeading(context), title: const Text('Dostawy')),
        body: MessageView(
          icon: AppIcons.moped,
          title: couriers.isEmpty ? 'Nie rozwozisz zamówień' : 'Kursy po rozpoczęciu zmiany',
          message: couriers.isEmpty
              ? 'Kursy dostają osoby na stanowisku Dostawca. Jeśli to pomyłka, porozmawiaj z przełożonym.'
              : 'Zeskanuj kod w lokalu, żeby zacząć zmianę. Kto pierwszy zacznie zmianę, dostaje pierwszy kurs.',
          actionLabel: couriers.isEmpty ? null : 'Zeskanuj kod',
          onAction: couriers.isEmpty ? null : onScan,
        ),
      );
    }
    // Wymuszona lokalizacja: dostawca na zmianie widzi kursy dopiero po zgodzie na lokalizację (24.11.2026).
    if (working.isCourier) {
      final gate = ref.watch(locationGateProvider).value;
      if (gate != null && gate != LocationGate.ready && gate != LocationGate.unsupported) {
        return Scaffold(
          appBar: AppBar(leading: glassLeading(context), title: const Text('Dostawy')),
          body: LocationGateView(gate: gate),
        );
      }
    }
    return DeliveriesScreen(job: working);
  }
}

/// Bez zgody na lokalizację: wyjaśnienie i przycisk, który pyta o zgodę albo otwiera ustawienia telefonu.
class LocationGateView extends ConsumerWidget {
  const LocationGateView({super.key, required this.gate});

  final LocationGate gate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (title, action) = switch (gate) {
      LocationGate.serviceOff => ('Włącz lokalizację w telefonie', 'Otwórz ustawienia lokalizacji'),
      LocationGate.deniedForever => ('Zezwól na lokalizację', 'Otwórz ustawienia aplikacji'),
      _ => ('Zezwól na lokalizację', 'Zezwól na lokalizację'),
    };
    return MessageView(
      icon: AppIcons.gpsSlash,
      title: title,
      message:
          'Na zmianie dostawcy lokal widzi Twoją pozycję i trasę kursów (także gdy jesteś w nawigacji). Bez tego nie '
          'zobaczysz kursów. Po końcu zmiany aplikacja przestaje wysyłać pozycję.',
      actionLabel: action,
      onAction: () async {
        try {
          await requestLocationGate();
        } catch (e) {
          // Bez systemowego pytania: powód na ekranie i droga przez ustawienia telefonu.
          if (context.mounted) {
            showMessage(
              context,
              'Nie udało się zapytać o lokalizację ($e). Włącz ją w Ustawieniach telefonu: Table for employees → '
              'Lokalizacja.',
              tone: ToastTone.error,
            );
          }
        }
        ref.invalidate(locationGateProvider);
      },
    );
  }
}

class DeliveriesScreen extends ConsumerStatefulWidget {
  const DeliveriesScreen({super.key, required this.job});

  final Job job;

  @override
  ConsumerState<DeliveriesScreen> createState() => _DeliveriesScreenState();
}

class _DeliveriesScreenState extends ConsumerState<DeliveriesScreen> {
  bool _busy = false;

  CourierKey get _key => (memberId: widget.job.memberId, restaurantId: widget.job.restaurantId);

  Future<void> _run(Future<void> Function() action, [String? done]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      ref.invalidate(deliveryBoardProvider(_key));
      if (done != null && mounted) showMessage(context, done, tone: ToastTone.success);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(Uri uri, String problem) async {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) showMessage(context, problem, tone: ToastTone.error);
  }

  /// Trasa w domyślnej nawigacji telefonu do jednego adresu albo przez kilka po kolei.
  Future<void> _route(List<Course> stops) async {
    final uri = routeUri([for (final c in stops) c.address], ios: defaultTargetPlatform == TargetPlatform.iOS);
    if (uri == null) return;
    HapticFeedback.selectionClick();
    await _open(uri, 'Nie udało się otworzyć nawigacji. Sprawdź, czy w telefonie jest aplikacja do map.');
  }

  Future<void> _delivered(Course course) async {
    final ok = await showConfirmSheet(
      context: context,
      title: 'Dostarczone #${course.number}?',
      message: course.collect
          ? 'Pobrałeś od gościa ${Fmt.price(course.totalGrosze)} ${course.cash ? 'gotówką' : 'kartą'}?'
          : 'Zamówienie jest opłacone. Nic nie pobierasz.',
      icon: course.collect ? (course.cash ? AppIcons.money : AppIcons.creditCard) : AppIcons.checkCircle,
      action: course.collect ? 'Tak, pobrałem ${Fmt.price(course.totalGrosze)}' : 'Dostarczone',
    );
    if (!ok) return;
    HapticFeedback.mediumImpact();
    await _run(
      () => ref.read(deliveriesRepositoryProvider).delivered(course.id, widget.job.memberId),
      'Kurs #${course.number} zakończony. Wracasz do kolejki.',
    );
  }

  /// Problem w drodze: powód z listy, przy „Inny problem” opis. Lokal dostaje powiadomienie w Dostawach.
  Future<void> _problem(Course course) async {
    final reason = await showOptionSheet<DeliveryProblemReason>(
      context: context,
      title: 'Problem z #${course.number}',
      message: 'Lokal od razu zobaczy to w Dostawach.',
      options: [
        for (final r in DeliveryProblemReason.values)
          SheetOption(value: r, icon: r.icon, title: r.label, color: AppColors.error),
      ],
    );
    if (reason == null || !mounted) return;
    String? note;
    if (reason.needsNote) {
      note = await showTextSheet(
        context: context,
        title: 'Co się stało?',
        label: 'Opis problemu',
        hint: 'Np. zła ulica w zamówieniu',
        maxLength: 300,
        action: 'Zgłoś problem',
      );
      if (note == null || note.trim().isEmpty || !mounted) return;
    }
    HapticFeedback.mediumImpact();
    await _run(
      () => ref.read(deliveriesRepositoryProvider).reportProblem(
        course.id,
        widget.job.memberId,
        reason,
        note: note?.trim(),
      ),
      'Lokal wie o problemie z #${course.number}.',
    );
  }

  Future<void> _handOver(Course course, DeliveryBoard board) async {
    final others = board.queue.where((q) => q.memberId != widget.job.memberId).toList();
    final choice = await showTableSheet<String>(
      context: context,
      builder: (context) => _HandOverSheet(course: course, others: others),
    );
    if (choice == null) return;
    await _run(() async {
      final name = await ref.read(deliveriesRepositoryProvider).handOver(
        course.id,
        widget.job.memberId,
        toMemberId: choice.isEmpty ? null : choice,
      );
      if (mounted) showMessage(context, 'Kurs #${course.number} przekazany: $name.', tone: ToastTone.success);
    });
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(deliveryBoardProvider(_key));

    // Każdy nowy stan trafia też na ekran samochodu (Android Auto, CarPlay).
    ref.listen(deliveryBoardProvider(_key), (_, next) {
      if (next.value case final board?) showOnCar(board, widget.job.memberId);
    });

    // Nowy kurs: wibracja i powiadomienie, także gdy ekran jest otwarty na innej zakładce.
    ref.listen(deliveryBoardProvider(_key), (previous, next) {
      final before = {for (final c in previous?.value?.courses ?? const <Course>[]) c.id};
      final added = (next.value?.courses ?? const <Course>[]).where((c) => !before.contains(c.id)).toList();
      if (previous?.value != null && added.isNotEmpty) {
        HapticFeedback.heavyImpact();
        final c = added.first;
        showMessage(
          context,
          c.address,
          title: 'Nowy kurs #${c.number}',
          tone: ToastTone.success,
          icon: AppIcons.moped,
        );
      }
    });

    return Scaffold(
      appBar: AppBar(
        leading: glassLeading(context),
        title: const Text('Dostawy'),
        actions: [
          IconButton(
            tooltip: 'Odśwież',
            onPressed: () => ref.invalidate(deliveryBoardProvider(_key)),
            icon: const Glyph(AppIcons.refresh, size: 20),
          ),
        ],
      ),
      body: async.when(
        skipLoadingOnReload: true,
        loading: () => const CardsSkeleton(count: 2),
        error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(deliveryBoardProvider(_key))),
        data: (board) {
          if (!board.isCourier) {
            return const MessageView(
              icon: AppIcons.moped,
              title: 'Nie jesteś w kolejce dostawców',
              message: 'Kursy dostają osoby na stanowisku Dostawca. Twoje stanowisko widzi tylko podgląd.',
            );
          }
          return RefreshIndicator(
            onRefresh: () async => ref.invalidate(deliveryBoardProvider(_key)),
            child: ContentWidth(
              child: ListView(
              // Ostatnia karta nad pływającym dolnym menu.
              padding: EdgeInsets.fromLTRB(16, 4, 16, 28 + MediaQuery.paddingOf(context).bottom),
              children: [
                // Lokal z flotą: przed pierwszym kursem kontrola auta (bez niej kolejka nie daje kursów).
                _VehicleCard(job: widget.job, onDone: () => ref.invalidate(deliveryBoardProvider(_key))),
                _LocationStatus(job: widget.job),
                if (board.courses.isEmpty && board.returning)
                  _ReturningCard(board: board)
                else if (board.courses.isEmpty)
                  _WaitingCard(board: board, memberId: widget.job.memberId)
                else ...[
                  // Kilka adresów do rozwiezienia: jedna trasa przez wszystkie w domyślnej nawigacji.
                  if (routeStops(board.courses) case final stops when stops.map((c) => c.address).toSet().length > 1)
                    _RouteAllCard(stops: stops, onTap: () => _route(stops)),
                  // Dostawy połączone w jeden kurs są obok siebie i odbiera się je razem.
                  for (final (course, mates) in groupCourses(board.courses)) ...[
                    _CourseCard(
                      course: course,
                      mates: mates,
                      busy: _busy,
                      needsVehicle: ref.watch(vehicleStatusProvider(widget.job.memberId)).value?.needsStart ?? false,
                      restaurantName: board.restaurantName,
                      onNavigate: () => _route([course]),
                      onCall: () => _open(course.phoneUri, 'Nie udało się zadzwonić. Numer: ${course.customerPhone}'),
                      onPickUp: () => _run(
                        () => ref.read(deliveriesRepositoryProvider).pickUp(course.id, widget.job.memberId),
                        mates.isEmpty
                            ? 'Kurs #${course.number} w drodze. Szerokiej drogi!'
                            : 'Kurs w drodze: ${[course, ...mates.where((m) => m.stage != CourseStage.onTheWay)].map((m) => '#${m.number}').join(', ')}. Szerokiej drogi!',
                      ),
                      onDelivered: () => _delivered(course),
                      onHandOver: course.canHandOver ? () => _handOver(course, board) : null,
                      onProblem: () => _problem(course),
                      onProblemSolved: () => _run(
                        () => ref.read(deliveriesRepositoryProvider).clearProblem(course.id, widget.job.memberId),
                        'Problem przy #${course.number} rozwiązany.',
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                ],
                if (board.courses.isNotEmpty && board.waiting > 0)
                  _Hint(
                    icon: AppIcons.clock,
                    text: board.waiting == 1
                        ? 'Jedno zamówienie czeka na wolnego dostawcę.'
                        : 'Zamówienia czekające na wolnego dostawcę: ${board.waiting}.',
                  ),
                const SizedBox(height: 18),
                _QueueCard(board: board, memberId: widget.job.memberId),
                const SizedBox(height: 14),
                _TodayCard(board: board),
              ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Auto na tej zmianie: przypomnienie o kontroli przed pierwszym kursem albo wiersz z autem i przebiegiem.
class _VehicleCard extends ConsumerWidget {
  const _VehicleCard({required this.job, required this.onDone});

  final Job job;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(vehicleStatusProvider(job.memberId)).value;
    if (status == null || !status.required || !status.onShift) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    if (status.startDone) {
      final v = status.vehicle(status.startVehicleId);
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          children: [
            Glyph(AppIcons.car, size: 18, color: AppColors.textMuted),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                [v?.label ?? 'Auto', if (status.startKm != null) 'start ${status.startKm} km'].join(' · '),
                style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
              ),
            ),
          ],
        ),
      );
    }
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: StaffColors.pending),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconTile(AppIcons.car, color: StaffColors.pending, size: 44),
                const SizedBox(width: 12),
                Expanded(child: Text('Kontrola auta przed pierwszym kursem', style: text.titleMedium)),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Wybierz auto, wpisz przebieg i zrób cztery zdjęcia dookoła. Do tego czasu nie dostajesz kursów.',
              style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () async {
                if (await VehicleCheckScreen.open(context, job, end: false)) onDone();
              },
              icon: const Glyph(AppIcons.camera, size: 18),
              label: const Text('Zrób kontrolę auta'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bez kursu: miejsce w kolejce i spokojnie pulsująca kropka „na zmianie”.
/// Po dostarczeniu: wracaj do lokalu. Kurs kończy się, gdy w lokalu zaznaczą na komputerze „Kierowca w lokalu”.
class _ReturningCard extends StatelessWidget {
  const _ReturningCard({required this.board});

  final DeliveryBoard board;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
        child: Column(
          children: [
            IconTile(AppIcons.storefront, color: AppColors.accent, size: 56),
            const SizedBox(height: 16),
            Semantics(header: true, child: Text('Wracasz do lokalu', style: text.headlineSmall)),
            const SizedBox(height: 6),
            Text(
              'Dostarczone. Po powrocie do ${board.restaurantName} obsługa zaznaczy na komputerze, że jesteś na miejscu, '
              'i dopiero wtedy dostaniesz następny kurs.',
              textAlign: TextAlign.center,
              style: text.bodyLarge?.copyWith(color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _WaitingCard extends StatelessWidget {
  const _WaitingCard({required this.board, required this.memberId});

  final DeliveryBoard board;
  final String memberId;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final position = board.positionOf(memberId);
    final free = board.queue.where((q) => !q.busy).length;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
        child: Column(
          children: [
            const ExcludeSemantics(child: _Pulse()),
            const SizedBox(height: 16),
            Semantics(header: true, child: Text('Czekasz na kurs', style: text.headlineSmall)),
            const SizedBox(height: 6),
            Text(
              position == null
                  ? 'Jesteś na zmianie w ${board.restaurantName}.'
                  : position == 1
                  ? 'Jesteś pierwszy w kolejce: następne zamówienie z dostawą jest Twoje.'
                  : 'Jesteś $position. w kolejce. Wolnych dostawców na zmianie: $free.',
              textAlign: TextAlign.center,
              style: text.bodyLarge?.copyWith(color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _Pulse extends StatefulWidget {
  const _Pulse();

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // „Ogranicz ruch” w telefonie: kropka bez pulsowania.
    final still = MediaQuery.disableAnimationsOf(context);
    if (still && _controller.isAnimating) _controller.stop();
    if (!still && !_controller.isAnimating) _controller.repeat();
    // Pulsowanie przemalowuje tylko siebie (RepaintBoundary), a ikona nie buduje się od nowa co klatkę.
    return RepaintBoundary(
      child: SizedBox(
        width: 64,
        height: 64,
        child: AnimatedBuilder(
          animation: _controller,
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(shape: BoxShape.circle, color: AppColors.accent.withValues(alpha: 0.16)),
            alignment: Alignment.center,
            child: Glyph(AppIcons.moped.duotone, size: 24, color: AppColors.accent),
          ),
          builder: (context, icon) {
            final t = still ? 0.0 : Curves.easeOut.transform(_controller.value);
            return Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: 24 + 40 * t,
                  height: 24 + 40 * t,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.accent.withValues(alpha: 0.28 * (1 - t)),
                  ),
                ),
                ?icon,
              ],
            );
          },
        ),
      ),
    );
  }
}

class _CourseCard extends StatelessWidget {
  const _CourseCard({
    required this.course,
    required this.mates,
    required this.busy,
    required this.restaurantName,
    required this.onNavigate,
    required this.onCall,
    required this.onPickUp,
    required this.onDelivered,
    required this.onHandOver,
    required this.onProblem,
    required this.onProblemSolved,
    this.needsVehicle = false,
  });

  final Course course;

  /// „Problem” pod stanem kursu w drodze (10.12.2026, prośba użytkownika): wybór powodu, lokal widzi go w Dostawach.
  final VoidCallback onProblem;

  /// „Problem rozwiązany”: kierowca sam zamyka zgłoszenie.
  final VoidCallback onProblemSolved;

  /// Lokal z flotą, a dostawca nie zrobił jeszcze kontroli auta: kursu nie odbierze (02.12.2026, prośba
  /// użytkownika: „dopóki nie masz wybranego auta, nie można brać kursów”; baza też blokuje, 0101).
  final bool needsVehicle;

  /// Inne dostawy z tego samego kursu (połączone w panelu).
  final List<Course> mates;
  final bool busy;
  final String restaurantName;
  final VoidCallback onNavigate;
  final VoidCallback onCall;
  final VoidCallback onPickUp;
  final VoidCallback onDelivered;
  final VoidCallback? onHandOver;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = course;
    final stage = _stage(c.stage);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Numer, etap (słowo z ikoną) i godzina obiecana gościowi. Przy dużej czcionce schodzą niżej.
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('#${c.number}', style: text.headlineSmall?.copyWith(fontFeatures: _tabular)),
                StatusChip(label: stage.label, icon: stage.icon, color: stage.color),
                if (c.promisedAt != null)
                  StatusChip(label: 'na ${hm(c.promisedAt!)}', icon: AppIcons.clock, color: AppColors.textMuted),
              ],
            ),
            // Problem w drodze: przycisk pod stanem, dopóki kierowca jest w drodze; zgłoszony problem na czerwono.
            if (c.stage == CourseStage.onTheWay) ...[
              const SizedBox(height: 10),
              if (c.problem case final problem?)
                _ProblemBox(problem: problem, busy: busy, onSolved: onProblemSolved)
              else
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      foregroundColor: AppColors.error,
                      side: BorderSide(color: AppColors.error.withValues(alpha: 0.6)),
                    ),
                    onPressed: busy ? null : onProblem,
                    icon: const Glyph(AppIcons.warning, size: 18),
                    label: const Text('Problem'),
                  ),
                ),
            ],
            if (mates.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: StaffColors.info.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Glyph(AppIcons.arrowsMerge, size: 18, color: StaffColors.info),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Jeden kurs z ${mates.map((m) => '#${m.number}').join(', ')}',
                        style: text.bodyMedium?.copyWith(fontFeatures: _tabular),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text(c.address, style: text.titleLarge),
            if (c.addressNote != null) ...[
              const SizedBox(height: 4),
              Text(c.addressNote!, style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
            ],
            if (c.note != null) ...[
              const SizedBox(height: 6),
              // Uwaga gościa: ikona dymku i ciepły kolor, żeby nie zginęła pod adresem.
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Glyph(AppIcons.chatText, size: 15, color: _cash),
                  ),
                  const SizedBox(width: 6),
                  Expanded(child: Text(c.note!, style: text.bodyMedium?.copyWith(color: _cash))),
                ],
              ),
            ],
            if (c.staffNote != null) ...[
              const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Glyph(AppIcons.lock, size: 14, color: AppColors.textMuted),
                  ),
                  const SizedBox(width: 6),
                  Expanded(child: Text(c.staffNote!, style: text.bodyMedium?.copyWith(color: AppColors.textMuted))),
                ],
              ),
            ],
            const SizedBox(height: 6),
            Text(
              '${[?c.company, if (c.customerName != c.company) c.customerName].join(' · ')} · ${c.customerPhone}',
              style: text.bodyMedium?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
            ),
            const SizedBox(height: 14),
            // Przy dużej czcionce przyciski stają jeden pod drugim. Pełny kolor ma tylko główne działanie
            // na dole karty („Odebrałem” albo „Dostarczone”), nawigacja ma obrys w kolorze akcentu.
            ButtonPair(
              first: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  foregroundColor: AppColors.accent,
                  side: BorderSide(color: AppColors.accent.withValues(alpha: 0.6)),
                ),
                onPressed: onNavigate,
                icon: const Glyph(AppIcons.mapPin, size: 18),
                label: const Text('Trasa'),
              ),
              second: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: onCall,
                icon: const Glyph(AppIcons.phone, size: 18),
                label: const Text('Zadzwoń'),
              ),
            ),
            const SizedBox(height: 14),
            _PaymentBox(course: c),
            const SizedBox(height: 12),
            for (final i in c.items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 34,
                      child: Text(
                        '${i.quantity}×',
                        style: text.bodyMedium?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(i.name, style: text.bodyMedium),
                          if (i.details != null)
                            Text(i.details!, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
                          if (i.note != null) Text(i.note!, style: text.bodySmall?.copyWith(color: _cash)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 14),
            if (c.stage == CourseStage.onTheWay)
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: busy ? null : onDelivered,
                icon: const Glyph(AppIcons.checkCircle, size: 20),
                label: const Text('Dostarczone'),
              )
            else ...[
              if (c.stage == CourseStage.preparing)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Kuchnia jeszcze przygotowuje. Zamówienie odbierasz w $restaurantName.',
                    style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                  ),
                ),
              if (needsVehicle)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Najpierw wybierz auto: zrób kontrolę auta na górze ekranu.',
                    style: text.bodySmall?.copyWith(color: StaffColors.pending, fontWeight: FontWeight.w600),
                  ),
                ),
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: busy || needsVehicle ? null : onPickUp,
                icon: const Glyph(AppIcons.shoppingBag, size: 20),
                label: Text(
                  mates.any((m) => m.stage != CourseStage.onTheWay)
                      ? 'Odebrałem cały kurs (${1 + mates.where((m) => m.stage != CourseStage.onTheWay).length})'
                      : 'Odebrałem z lokalu',
                ),
              ),
            ],
            if (onHandOver != null) ...[
              const SizedBox(height: 4),
              TextButton.icon(
                style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: busy ? null : onHandOver,
                icon: const Glyph(AppIcons.arrowsClockwise, size: 18),
                label: const Text('Oddaj kurs'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Zgłoszony problem: powód, godzina, opis i „Problem rozwiązany”.
class _ProblemBox extends StatelessWidget {
  const _ProblemBox({required this.problem, required this.busy, required this.onSolved});

  final DeliveryProblem problem;
  final bool busy;
  final VoidCallback onSolved;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final color = AppColors.error;
    return Semantics(
      container: true,
      label: 'Zgłoszony problem: ${problem.text}, o ${hm(problem.createdAt)}',
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Glyph(problem.reason.icon.duotone, size: 20, color: color),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          problem.reason.label,
                          style: text.titleSmall?.copyWith(color: color, fontWeight: FontWeight.w700),
                        ),
                        Text(
                          'Zgłoszone o ${hm(problem.createdAt)} · lokal widzi to w Dostawach',
                          style: text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
                        ),
                        if (problem.note != null) ...[
                          const SizedBox(height: 4),
                          Text(problem.note!, style: text.bodyMedium),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: busy ? null : onSolved,
                icon: const Glyph(AppIcons.checkCircle, size: 18),
                label: const Text('Problem rozwiązany'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Trasa przez kilka adresów naraz: numery dostaw po kolei i przycisk otwierający nawigację.
class _RouteAllCard extends StatelessWidget {
  const _RouteAllCard({required this.stops, required this.onTap});

  final List<Course> stops;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconTile(AppIcons.mapTrifold, color: AppColors.accent, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Trasa przez ${stops.length} adresy', style: text.titleMedium),
                      Text(
                        'Po kolei: ${stops.map((c) => '#${c.number}').join(' → ')}',
                        style: text.bodyMedium?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: onTap,
              icon: const Glyph(AppIcons.navigation, size: 18),
              label: const Text('Otwórz trasę w nawigacji'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Wysyłanie pozycji na zmianie dostawcy: krótka informacja, że lokal widzi pozycję, i kiedy ostatnio doszła.
class _LocationStatus extends ConsumerWidget {
  const _LocationStatus({required this.job});

  final Job job;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!job.isCourier) return const SizedBox.shrink();
    final service = ref.watch(courierLocationProvider);
    final text = Theme.of(context).textTheme;
    return ValueListenableBuilder<TrackingStatus>(
      valueListenable: service.status,
      builder: (context, status, _) {
        if (!status.active) return const SizedBox.shrink();
        final last = status.lastSentAt;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: [
              Glyph(AppIcons.mapPin, size: 16, color: AppColors.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  [
                    'Lokal widzi Twoją pozycję',
                    if (last != null) 'wysłana ${hm(last)}',
                    if (status.pending > 0 && last == null) 'czeka na internet',
                  ].join(' · '),
                  style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Kwota do pobrania gotówką albo informacja, że zamówienie jest opłacone kartą.
class _PaymentBox extends StatelessWidget {
  const _PaymentBox({required this.course});

  final Course course;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = course;
    final (color, icon, title) = c.prepaid
        ? (AppColors.accent, AppIcons.checkCircle, 'Opłacone · ${Fmt.price(c.totalGrosze)}. Nic nie pobierasz.')
        : c.cash
        ? (_cash, AppIcons.money, 'Pobierz ${Fmt.price(c.totalGrosze)} gotówką')
        : c.cardOnDelivery
        ? (_cash, AppIcons.creditCard, 'Pobierz ${Fmt.price(c.totalGrosze)} kartą (terminal)')
        : (AppColors.accent, AppIcons.creditCard, 'Opłacone kartą online · ${Fmt.price(c.totalGrosze)}');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Glyph(icon, size: 22, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.titleMedium?.copyWith(color: color, fontFeatures: _tabular)),
                if (!c.collect && !c.prepaid && c.testPayment)
                  Text('Płatność testowa', style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.icon, required this.text});

  final AppIconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Glyph(icon, size: 16, color: AppColors.textMuted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppColors.textMuted)),
        ),
      ],
    );
  }
}

/// Kolejka dostawców na zmianie: wolni od najdłużej czekającego, potem zajęci.
class _QueueCard extends StatelessWidget {
  const _QueueCard({required this.board, required this.memberId});

  final DeliveryBoard board;
  final String memberId;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    var place = 0;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(header: true, child: Text('Kolejka dostawców', style: text.titleMedium)),
            const SizedBox(height: 2),
            Text(
              'Kto dłużej czeka, dostaje następny kurs.',
              style: text.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
            const SizedBox(height: 8),
            for (final q in board.queue)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 28,
                      child: Text(
                        q.busy ? '–' : '${++place}.',
                        style: text.titleSmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        q.memberId == memberId ? '${q.name} (Ty)' : q.name,
                        style: text.bodyLarge?.copyWith(
                          fontWeight: q.memberId == memberId ? FontWeight.w600 : null,
                        ),
                      ),
                    ),
                    q.busy
                        ? StatusChip(label: 'W kursie', icon: AppIcons.moped, color: StaffColors.info)
                        : StatusChip(label: 'Wolny', icon: AppIcons.checkCircle, color: AppColors.accent),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TodayCard extends StatelessWidget {
  const _TodayCard({required this.board});

  final DeliveryBoard board;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: StatTile(label: 'Kursy', value: '${board.todayCount}', caption: 'dzisiaj', icon: AppIcons.moped),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: StatTile(
              label: 'Gotówka',
              value: Fmt.price(board.todayCashGrosze),
              caption: 'do rozliczenia',
              icon: AppIcons.money,
              color: board.todayCashGrosze > 0 ? _cash : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// Oddanie kursu: następny wolny w kolejce albo wybrana osoba. Zwraca numer pracownika ('' = następny wolny).
class _HandOverSheet extends StatelessWidget {
  const _HandOverSheet({required this.course, required this.others});

  final Course course;
  final List<QueuedCourier> others;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewPaddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Oddaj kurs #${course.number}', style: text.titleLarge),
          const SizedBox(height: 4),
          Text(
            'Po oddaniu wracasz na koniec kolejki.',
            style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: 12),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Glyph(AppIcons.arrowsClockwise, size: 22, color: AppColors.accent),
            title: const Text('Następny wolny w kolejce'),
            subtitle: const Text('Baza wybierze osobę, która najdłużej czeka'),
            onTap: () => Navigator.pop(context, ''),
          ),
          if (others.isNotEmpty) Divider(height: 1, color: AppColors.ring),
          for (final q in others)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Glyph(AppIcons.users, size: 22, color: AppColors.textMuted),
              title: Text(q.name),
              subtitle: Text(q.busy ? 'W kursie, dostanie go jako kolejny' : 'Wolny'),
              onTap: () => Navigator.pop(context, q.memberId),
            ),
          if (others.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Nikt inny nie jest teraz na zmianie.',
                style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
              ),
            ),
        ],
      ),
    );
  }
}

/// Bieżący kurs albo miejsce w kolejce na ekranie samochodu. Krótkie teksty, bez szczegółów zamówienia.
void showOnCar(DeliveryBoard board, String memberId) {
  final course = board.courses.firstOrNull;
  final position = board.positionOf(memberId);
  final status = !board.isCourier
      ? 'Kursy dostają osoby na stanowisku Dostawca.'
      : position == null
      ? 'Na zmianie w ${board.restaurantName}.'
      : position == 1
      ? 'Czekasz na kurs: jesteś pierwszy w kolejce.'
      : 'Czekasz na kurs: jesteś $position. w kolejce.';
  TableCar.show(
    status: status,
    next: board.courses.length > 1 ? board.courses.length - 1 : 0,
    course: course == null
        ? null
        : CarCourse(
            number: course.number,
            stage: switch (course.stage) {
              CourseStage.preparing => 'W przygotowaniu',
              CourseStage.ready => 'Gotowe do odbioru',
              CourseStage.onTheWay => 'W drodze',
            },
            address: course.address,
            customer: course.customerName,
            phone: course.customerPhone,
            payment: course.cash
                ? 'Pobierz ${Fmt.price(course.totalGrosze)} gotówką'
                : course.cardOnDelivery
                ? 'Pobierz ${Fmt.price(course.totalGrosze)} kartą'
                : 'Opłacone',
            items: switch (course.items.fold(0, (s, i) => s + i.quantity)) {
              1 => '1 pozycja',
              final n when n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14) => '$n pozycje',
              final n => '$n pozycji',
            },
            note: course.note,
            promised: course.promisedAt == null ? null : 'na ${hm(course.promisedAt!)}',
          ),
  );
}
