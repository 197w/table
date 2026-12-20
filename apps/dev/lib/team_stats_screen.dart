import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/shared/panel_widgets.dart';
import 'package:table_panel/shared/side_panel.dart';

import 'data.dart';
import 'team_screen.dart' show teamAvatar;

const _tabular = [FontFeature.tabularFigures()];

String _two(int n) => n.toString().padLeft(2, '0');

/// Godziny jako „37:45”, jak w statystykach zespołu w panelu.
String _hours(int seconds) => '${seconds ~/ 3600}:${_two(seconds % 3600 ~/ 60)}';

String _time(DateTime at) => DateFormat('HH:mm', 'pl_PL').format(at);

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// „9:12” dziś, „19.12, 22:10” innego dnia.
String _when(DateTime at, DateTime now) =>
    _sameDay(at, now) ? _time(at) : DateFormat('d.MM, HH:mm', 'pl_PL').format(at);

/// Okres jak `TeamPeriod` w panelu: dziś, 7 i 14 dni z dzisiejszym albo bieżący miesiąc.
enum TeamStatsPeriod {
  today('Dzisiaj'),
  week('7 dni'),
  twoWeeks('14 dni'),
  month('W tym miesiącu');

  const TeamStatsPeriod(this.label);

  final String label;

  DateTime from(DateTime now) => switch (this) {
    today => DateTime(now.year, now.month, now.day),
    week => DateTime(now.year, now.month, now.day - 6),
    twoWeeks => DateTime(now.year, now.month, now.day - 13),
    month => DateTime(now.year, now.month),
  };
}

/// Długość sesji razem, a te na kilku komputerach naraz liczą się raz (jak `dev_team_stats`).
int mergedSeconds(Iterable<WorkSession> sessions) {
  final sorted = [...sessions]..sort((a, b) => a.startedAt.compareTo(b.startedAt));
  var total = 0;
  DateTime? start;
  DateTime? end;
  for (final s in sorted) {
    if (end == null || s.startedAt.isAfter(end)) {
      if (start != null) total += end!.difference(start).inSeconds;
      start = s.startedAt;
      end = s.endedAt;
    } else if (s.endedAt.isAfter(end)) {
      end = s.endedAt;
    }
  }
  if (start != null) total += end!.difference(start).inSeconds;
  return total;
}

/// Statystyki zespołu Table (Zespół → Statystyki zespołu, 0123; 20.12.2026, prośby użytkownika: „dodaj liczenie
/// godzin od zalogowania się do wylogowania” i „dodaj takie same statystyki pracowników co w Table”). Układ jak
/// „Statystyki zespołu” w panelu: okres, kafle i tabela osób; zamiast rachunków i kursów to, co robi zespół Table
/// (weryfikacje lokali, zamówienia Pro, zdalne sterowanie, lokale dodane ręcznie). Kliknięta osoba pokazuje swoje
/// zalogowania z godzinami w oknie przy prawej krawędzi. Uprawnienie „Pracownicy”.
class TeamStatsScreen extends StatefulWidget {
  const TeamStatsScreen({super.key, required this.repository});

  final DevRepository repository;

  @override
  State<TeamStatsScreen> createState() => _TeamStatsScreenState();
}

class _TeamStatsScreenState extends State<TeamStatsScreen> {
  TeamStatsPeriod _period = TeamStatsPeriod.month;
  List<DevTeamStat>? _people;
  Object? _error;
  DevTeamStat? _open;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    // „Teraz w pracy” i godziny trwających sesji odświeżają się same.
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final period = _period;
    final now = DateTime.now();
    try {
      final people = await widget.repository.teamStats(period.from(now), now.add(const Duration(minutes: 1)));
      if (!mounted || period != _period) return;
      setState(() {
        _people = people;
        _error = null;
        // Otwarta osoba z nowymi liczbami (albo zamknięta, gdy zniknęła z zespołu).
        final open = _open;
        if (open != null) _open = people.where((p) => p.userId == open.userId).firstOrNull;
      });
    } catch (e) {
      if (mounted && period == _period) setState(() => _error = e);
    }
  }

  void _setPeriod(TeamStatsPeriod p) {
    setState(() {
      _period = p;
      _people = null;
      _error = null;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final people = _people;
    final Widget body;
    if (people == null) {
      body = _error == null ? const LoadingView() : ErrorView(error: _error!, onRetry: _load);
    } else {
      body = _content(people);
    }
    final motion = MediaQuery.disableAnimationsOf(context) ? Duration.zero : PanelMotion.tab;
    final open = _open;
    return Stack(
      children: [
        Positioned.fill(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PageHeader(
                below: Align(
                  alignment: Alignment.centerLeft,
                  child: SegmentedTabs<TeamStatsPeriod>(
                    options: [for (final p in TeamStatsPeriod.values) (p, p.label)],
                    selected: _period,
                    onChanged: _setPeriod,
                  ),
                ),
              ),
              Expanded(child: body),
            ],
          ),
        ),
        // Zalogowania osoby nad tabelą, jak szczegóły pracownika w panelu.
        Positioned(
          top: 0,
          bottom: 0,
          right: 0,
          child: AnimatedSwitcher(
            duration: motion,
            transitionBuilder: (child, animation) => SlideTransition(
              position: Tween(
                begin: const Offset(1, 0),
                end: Offset.zero,
              ).animate(CurvedAnimation(parent: animation, curve: AppMotion.easeOut)),
              child: child,
            ),
            child: open == null
                ? const SizedBox.shrink(key: ValueKey('bez okna'))
                : SizedBox(
                    key: ValueKey('${open.userId}:${_period.name}'),
                    width: workSessionsSheetWidth,
                    child: WorkSessionsSheet(
                      repository: widget.repository,
                      person: open,
                      period: _period,
                      onClose: () => setState(() => _open = null),
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _content(List<DevTeamStat> people) {
    final now = DateTime.now();
    final seconds = people.fold(0, (sum, s) => sum + s.seconds);
    final worked = people.where((s) => s.seconds > 0).length;
    final online = [for (final s in people) if (s.online) s];
    final sessions = people.fold(0, (sum, s) => sum + s.sessions);
    final verified = people.fold(0, (sum, s) => sum + s.verified);
    final rejected = people.fold(0, (sum, s) => sum + s.rejected);
    final pro = people.fold(0, (sum, s) => sum + s.pro);
    final remote = people.fold(0, (sum, s) => sum + s.remote);
    final added = people.fold(0, (sum, s) => sum + s.added);
    final best = people.fold(0, (m, s) => math.max(m, s.seconds));

    Widget tile(StatTile t) => Expanded(child: t);
    const gap = SizedBox(width: 14);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(32, 0, 32, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              tile(
                StatTile(
                  label: 'Godziny pracy',
                  value: '${_hours(seconds)} h',
                  hint: worked == 0 ? 'od zalogowania do wylogowania' : 'średnio ${_hours(seconds ~/ worked)} h na osobę',
                  icon: AppIcons.clock,
                  color: TileColors.blue,
                ),
              ),
              gap,
              tile(
                StatTile(
                  label: 'Teraz w pracy',
                  value: '${online.length}',
                  hint: online.isEmpty ? 'nikt nie jest w TableDev' : online.map((s) => s.displayName).join(', '),
                  icon: AppIcons.userCheck,
                  color: TileColors.green,
                ),
              ),
              gap,
              tile(
                StatTile(
                  label: 'Logowania',
                  value: '$sessions',
                  hint: 'zalogowania w TableDev w okresie',
                  icon: AppIcons.signIn,
                  color: TileColors.violet,
                ),
              ),
              gap,
              tile(
                StatTile(
                  label: 'Zweryfikowane lokale',
                  value: '$verified',
                  hint: 'odrzucone: $rejected',
                  icon: AppIcons.storefront,
                  color: TileColors.amber,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              tile(
                StatTile(
                  label: 'Zamówienia Pro',
                  value: '$pro',
                  hint: 'włączone albo odrzucone',
                  icon: AppIcons.sealPercent,
                  color: TileColors.green,
                ),
              ),
              gap,
              tile(
                StatTile(
                  label: 'Zdalne sterowanie',
                  value: '$remote',
                  hint: 'otwarte panele lokali',
                  icon: AppIcons.monitor,
                  color: TileColors.blue,
                ),
              ),
              gap,
              tile(
                StatTile(
                  label: 'Dodane lokale',
                  value: '$added',
                  hint: 'ręcznie w Wyszukiwarce',
                  icon: AppIcons.plus,
                  color: TileColors.rose,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _HeaderRow(),
                Divider(height: 1, color: AppColors.ring),
                for (final (i, s) in people.indexed) ...[
                  if (i > 0) Divider(height: 1, color: AppColors.ring),
                  _MemberRow(
                    stat: s,
                    best: best,
                    now: now,
                    selected: _open?.userId == s.userId,
                    onTap: () => setState(() => _open = _open?.userId == s.userId ? null : s),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

const _column = 84.0;
const _nowColumn = 150.0;
const _hoursColumn = 140.0;

class _HeaderRow extends StatelessWidget {
  const _HeaderRow();

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium?.copyWith(color: AppColors.textMuted);
    Widget cell(String label, {double width = _column, TextAlign align = TextAlign.end}) =>
        SizedBox(width: width, child: Text(label, textAlign: align, style: style));
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      child: Row(
        children: [
          Expanded(child: Text('Pracownik', style: style)),
          cell('Teraz', width: _nowColumn, align: TextAlign.start),
          cell('Logowania'),
          cell('Dni'),
          cell('Weryfikacje'),
          cell('Pro'),
          cell('Zdalnie'),
          cell('Dodane'),
          cell('Godziny', width: _hoursColumn),
        ],
      ),
    );
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({
    required this.stat,
    required this.best,
    required this.now,
    required this.selected,
    required this.onTap,
  });

  final DevTeamStat stat;

  /// Najwięcej godzin w zespole, do paska porównania.
  final int best;
  final DateTime now;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final s = stat;
    final value = text.bodyLarge?.copyWith(fontFeatures: _tabular);
    final small = text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular);
    Widget cell(int n) => SizedBox(
      width: _column,
      child: Text('$n', textAlign: TextAlign.end, style: value?.copyWith(color: n == 0 ? AppColors.textMuted : null)),
    );
    return Material(
      color: selected ? AppColors.accentTint : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    teamAvatar(email: s.email, fullName: s.fullName, size: 32),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.me ? '${s.displayName} (Ty)' : s.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.titleSmall,
                          ),
                          Text(
                            s.position ?? s.email,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // W pracy z zieloną kropką albo ostatnia chwila w TableDev.
              SizedBox(
                width: _nowColumn,
                child: s.online
                    ? Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(color: Color(0xFF22C55E), shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'w pracy od ${_when(s.onlineSince!, now)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodyMedium?.copyWith(fontFeatures: _tabular),
                            ),
                          ),
                        ],
                      )
                    : Text(
                        s.lastSeenAt == null ? 'jeszcze bez logowania' : 'ostatnio ${_when(s.lastSeenAt!, now)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: small,
                      ),
              ),
              cell(s.sessions),
              cell(s.days),
              // Zweryfikowane lokale, a pod spodem odrzucone.
              SizedBox(
                width: _column,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${s.verified}',
                      style: value?.copyWith(color: s.verified == 0 ? AppColors.textMuted : null),
                    ),
                    if (s.rejected > 0) Text('odrzucone: ${s.rejected}', style: small?.copyWith(fontSize: 11)),
                  ],
                ),
              ),
              cell(s.pro),
              cell(s.remote),
              cell(s.added),
              SizedBox(
                width: _hoursColumn,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      s.seconds == 0 ? '—' : '${_hours(s.seconds)} h',
                      style: value?.copyWith(color: s.seconds == 0 ? AppColors.textMuted : null),
                    ),
                    if (best > 0) ...[
                      const SizedBox(height: 5),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: SizedBox(
                          width: 100,
                          height: 5,
                          child: LinearProgressIndicator(
                            value: s.seconds / best,
                            backgroundColor: AppColors.surfaceRaised,
                            color: AppColors.accentFill,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const workSessionsSheetWidth = 440.0;

/// Zalogowania osoby w okresie, dzień po dniu: od której do której, ile godzin i jak się skończyło.
class WorkSessionsSheet extends StatefulWidget {
  const WorkSessionsSheet({
    super.key,
    required this.repository,
    required this.person,
    required this.period,
    required this.onClose,
  });

  final DevRepository repository;
  final DevTeamStat person;
  final TeamStatsPeriod period;
  final VoidCallback onClose;

  @override
  State<WorkSessionsSheet> createState() => _WorkSessionsSheetState();
}

class _WorkSessionsSheetState extends State<WorkSessionsSheet> {
  late Future<List<WorkSession>> _sessions = _fetch();

  Future<List<WorkSession>> _fetch() {
    final now = DateTime.now();
    return widget.repository.teamSessions(
      widget.person.userId,
      widget.period.from(now),
      now.add(const Duration(minutes: 1)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.person;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): widget.onClose},
      child: Focus(
        autofocus: true,
        child: SideSheetFrame(
          title: p.displayName,
          subtitle: '${widget.period.label} · ${_hours(p.seconds)} h · logowania: ${p.sessions}',
          end: true,
          onClose: widget.onClose,
          children: [
            FutureBuilder<List<WorkSession>>(
              future: _sessions,
              builder: (context, snap) {
                if (snap.hasError) {
                  return Padding(
                    padding: const EdgeInsets.only(top: 40),
                    child: ErrorView(error: snap.error!, onRetry: () => setState(() => _sessions = _fetch())),
                  );
                }
                final sessions = snap.data;
                if (sessions == null) {
                  return const Padding(padding: EdgeInsets.only(top: 40), child: LoadingView());
                }
                if (sessions.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.only(top: 40),
                    child: MessageView(
                      icon: AppIcons.clockUser,
                      title: 'Bez logowań',
                      message: 'W tym okresie ta osoba nie była w TableDev.',
                    ),
                  );
                }
                return _days(context, sessions);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _days(BuildContext context, List<WorkSession> sessions) {
    final text = Theme.of(context).textTheme;
    final days = <DateTime, List<WorkSession>>{};
    for (final s in sessions) {
      days.putIfAbsent(DateTime(s.startedAt.year, s.startedAt.month, s.startedAt.day), () => []).add(s);
    }
    final dayFormat = DateFormat('EEEE, d MMMM', 'pl_PL');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final MapEntry(key: day, value: list) in days.entries) ...[
          Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 6),
            child: Row(
              children: [
                Expanded(child: SheetHeading(dayFormat.format(day))),
                Text(
                  '${_hours(mergedSeconds(list))} h',
                  style: text.labelLarge?.copyWith(fontFeatures: _tabular),
                ),
              ],
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.surfaceRaised,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.ring),
            ),
            child: Column(
              children: [
                for (final (i, s) in list.indexed) ...[
                  if (i > 0) Divider(height: 1, color: AppColors.ring),
                  _SessionRow(session: s),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _SessionRow extends StatelessWidget {
  const _SessionRow({required this.session});

  final WorkSession session;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final s = session;
    // Koniec po północy z dniem: „02:10 (21.12)”.
    final end = s.live
        ? 'teraz'
        : _sameDay(s.startedAt, s.endedAt)
        ? _time(s.endedAt)
        : '${_time(s.endedAt)} (${DateFormat('d.MM', 'pl_PL').format(s.endedAt)})';
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${_time(s.startedAt)} – $end', style: text.bodyLarge?.copyWith(fontFeatures: _tabular)),
                Text(
                  s.live ? 'W pracy' : (s.end?.label ?? 'Zakończona'),
                  style: text.bodySmall?.copyWith(color: s.live ? const Color(0xFF22C55E) : AppColors.textMuted),
                ),
              ],
            ),
          ),
          Text('${_hours(math.max(0, s.seconds))} h', style: text.bodyLarge?.copyWith(fontFeatures: _tabular)),
        ],
      ),
    );
  }
}
