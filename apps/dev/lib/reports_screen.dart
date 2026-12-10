import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import 'data.dart';

/// Tekst stosu i dziennika: czcionka o stałej szerokości z systemu.
const monoStyle = TextStyle(fontFamily: 'Consolas', fontFamilyFallback: ['Menlo', 'monospace'], fontSize: 12.5, height: 1.45);

/// „dziś 18:42”, „wczoraj 9:05”, „3 gru, 18:42”.
String whenText(DateTime at, {DateTime? now}) {
  final today = DateUtils.dateOnly(now ?? DateTime.now());
  final day = DateUtils.dateOnly(at);
  final time = DateFormat('HH:mm', 'pl_PL').format(at);
  if (day == today) return 'dziś $time';
  if (day == today.subtract(const Duration(days: 1))) return 'wczoraj $time';
  return DateFormat(day.year == today.year ? 'd MMM, HH:mm' : 'd MMM y, HH:mm', 'pl_PL').format(at);
}

Color statusColor(ReportStatus s) => switch (s) {
  ReportStatus.open => AppColors.warning,
  ReportStatus.inProgress => AppColors.accent,
  ReportStatus.resolved => AppColors.textMuted,
  ReportStatus.ignored => AppColors.textDisabled,
};

/// Całe zgłoszenie jako tekst do schowka (np. do rozmowy z Claude albo do zadania).
String reportAsText(DevReport r) {
  final lines = <String>[
    'Zgłoszenie #${r.id} · ${r.kind.label}${r.topicLabel == null ? '' : ' · ${r.topicLabel}'} · ${r.status.label}',
    'Aplikacja: ${r.appLabel} ${r.appVersion ?? ''} (${r.build ?? '?'}) · ${r.platform ?? '?'} · ${r.os ?? '?'}',
    if (r.restaurantName != null) 'Lokal: ${r.restaurantName}${r.memberName == null ? '' : ' · ${r.memberName}'}',
    if (r.route != null) 'Ekran: ${r.route}',
    'Wystąpienia: ${r.occurrences} · pierwsze ${whenText(r.createdAt)} · ostatnie ${whenText(r.lastSeenAt)}',
    '',
    r.message,
    if (r.stack != null) ...['', 'Stos:', r.stack!],
    if (r.log.isNotEmpty) ...['', 'Dziennik:', ...r.log],
    if (r.devNote != null) ...['', 'Notatka zespołu:', r.devNote!],
  ];
  return lines.join('\n');
}

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key, required this.repository, this.onChanged});

  final DevRepository repository;

  /// Po zmianie stanu (liczby w pasku).
  final VoidCallback? onChanged;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  final _search = TextEditingController();
  ReportStatus? _status = ReportStatus.open;
  String? _app;
  ReportKind? _kind;
  List<DevReport>? _reports;
  Object? _error;
  int? _selectedId;
  Timer? _timer;
  Timer? _debounce;
  int _loadSeq = 0;

  ReportFilter get _filter => (status: _status, app: _app, kind: _kind, search: _search.text);

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _load(quiet: true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    final seq = ++_loadSeq;
    if (!quiet) setState(() => _error = null);
    try {
      final list = await widget.repository.reports(_filter);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _reports = list;
        _error = null;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      if (quiet && _reports != null) return;
      setState(() => _error = e);
    }
  }

  void _setFilter(VoidCallback change) {
    setState(change);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final reports = _reports;

    Widget chip(String label, bool selected, VoidCallback onTap) => ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      visualDensity: VisualDensity.compact,
    );

    final list = Container(
      width: 440,
      decoration: BoxDecoration(border: Border(right: BorderSide(color: AppColors.ring))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
            child: Row(
              children: [
                Expanded(child: Text('Zgłoszenia', style: text.titleLarge)),
                IconButton(
                  tooltip: 'Odśwież',
                  onPressed: () {
                    _load();
                    widget.onChanged?.call();
                  },
                  icon: const Glyph(AppIcons.arrowsClockwise, size: 18),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _search,
              decoration: const InputDecoration(
                hintText: 'Szukaj w treści, #numer albo wersja',
                prefixIcon: Padding(padding: EdgeInsets.all(12), child: Glyph(AppIcons.search, size: 16)),
              ),
              onChanged: (_) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 350), _load);
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final s in ReportStatus.values) chip(s.label, _status == s, () => _setFilter(() => _status = s)),
                chip('Wszystkie', _status == null, () => _setFilter(() => _status = null)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                chip('Każda aplikacja', _app == null, () => _setFilter(() => _app = null)),
                for (final a in ReportApp.values) chip(a.label, _app == a.key, () => _setFilter(() => _app = a.key)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                chip('Każdy rodzaj', _kind == null, () => _setFilter(() => _kind = null)),
                for (final k in ReportKind.values) chip(k.label, _kind == k, () => _setFilter(() => _kind = k)),
              ],
            ),
          ),
          Divider(height: 1, color: AppColors.ring),
          Expanded(
            child: _error != null && reports == null
                ? ErrorView(error: _error!, onRetry: _load)
                : reports == null
                ? const LoadingView()
                : reports.isEmpty
                ? const MessageView(
                    icon: AppIcons.checkCircle,
                    title: 'Nic tu nie ma',
                    message: 'Żadne zgłoszenie nie pasuje do filtrów.',
                  )
                : ListView.separated(
                    itemCount: reports.length,
                    separatorBuilder: (_, _) => Divider(height: 1, color: AppColors.ring),
                    itemBuilder: (context, i) => _ReportTile(
                      report: reports[i],
                      selected: reports[i].id == _selectedId,
                      onTap: () => setState(() => _selectedId = reports[i].id),
                    ),
                  ),
          ),
        ],
      ),
    );

    final selected = _selectedId;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        list,
        Expanded(
          child: selected == null
              ? const MessageView(
                  icon: AppIcons.bug,
                  title: 'Wybierz zgłoszenie',
                  message: 'Tu zobaczysz treść, stos błędu, dziennik zdarzeń i zrzut ekranu.',
                )
              : ReportDetails(
                  key: ValueKey(selected),
                  repository: widget.repository,
                  id: selected,
                  onChanged: (r) {
                    setState(() {
                      final list = _reports;
                      if (list == null) return;
                      final i = list.indexWhere((x) => x.id == r.id);
                      if (i >= 0) _reports = [...list]..[i] = r;
                    });
                    widget.onChanged?.call();
                  },
                ),
        ),
      ],
    );
  }
}

class _ReportTile extends StatelessWidget {
  const _ReportTile({required this.report, required this.selected, required this.onTap});

  final DevReport report;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final r = report;
    final meta = [
      '#${r.id}',
      [r.appLabel, ?r.appVersion].join(' '),
      ?r.restaurantName,
      if (r.occurrences > 1) '${r.occurrences}×',
      whenText(r.lastSeenAt),
    ].join(' · ');
    return Material(
      color: selected ? AppColors.accentTint : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Glyph(
                  r.kind == ReportKind.error ? AppIcons.bug : AppIcons.chatText,
                  size: 18,
                  color: r.kind == ReportKind.error ? AppColors.error : AppColors.accent,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(r.message, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.bodyMedium),
                    const SizedBox(height: 4),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _StatusDot(status: r.status),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.status});

  final ReportStatus status;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: status.label,
    child: Container(
      margin: const EdgeInsets.only(top: 6),
      width: 8,
      height: 8,
      decoration: BoxDecoration(color: statusColor(status), shape: BoxShape.circle),
    ),
  );
}

/// Całe zgłoszenie: stan, dane, treść, zrzut ekranu, stos, dziennik i notatka zespołu.
class ReportDetails extends StatefulWidget {
  const ReportDetails({super.key, required this.repository, required this.id, this.onChanged});

  final DevRepository repository;
  final int id;
  final ValueChanged<DevReport>? onChanged;

  @override
  State<ReportDetails> createState() => _ReportDetailsState();
}

class _ReportDetailsState extends State<ReportDetails> {
  DevReport? _report;
  Object? _error;
  String? _shotUrl;
  final _note = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final r = await widget.repository.report(widget.id);
      String? url;
      if (r.screenshotPath case final path?) {
        try {
          url = await widget.repository.screenshotUrl(path);
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _report = r;
        _shotUrl = url;
        _note.text = r.devNote ?? '';
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _update({ReportStatus? status, String? note}) async {
    setState(() => _busy = true);
    try {
      final r = await widget.repository.setReport(widget.id, status: status, note: note);
      if (!mounted) return;
      setState(() => _report = r);
      widget.onChanged?.call(r);
      showMessage(context, status != null ? 'Stan: ${r.status.label}.' : 'Notatka zapisana.', tone: ToastTone.success);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _copy(String value, String what) {
    Clipboard.setData(ClipboardData(text: value));
    showMessage(context, '$what w schowku.');
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final r = _report;
    if (_error != null) return ErrorView(error: _error!, onRetry: _load);
    if (r == null) return const LoadingView();

    Widget section(String title, Widget child, {Widget? action}) => Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: text.titleSmall)),
              ?action,
            ],
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );

    Widget codeBox(String value) => Container(
      constraints: const BoxConstraints(maxHeight: 360),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.ring),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: SelectableText(value, style: monoStyle.copyWith(color: AppColors.text)),
      ),
    );

    final facts = <(String, String)>[
      ('Rodzaj', [r.kind.label, ?r.topicLabel].join(' · ')),
      ('Aplikacja', [r.appLabel, ?r.appVersion, if (r.build != null && r.build != 'release') '(${r.build})'].join(' ')),
      ('System', [?r.platform, ?r.os].join(' · ')),
      if (r.restaurantName != null) ('Lokal', r.restaurantName!),
      if (r.memberName != null) ('Pracownik', r.memberName!),
      if (r.reporter != null) ('Konto', r.reporter!),
      if (r.route != null) ('Ekran', r.route!),
      if (r.where != null) ('Gdzie', r.where!),
      ('Wystąpienia', r.occurrences == 1 ? 'raz, ${whenText(r.createdAt)}' : '${r.occurrences}×, pierwsze ${whenText(r.createdAt)}, ostatnie ${whenText(r.lastSeenAt)}'),
      if (r.fingerprint != null) ('Odcisk', r.fingerprint!),
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 22, 28, 32),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text('#${r.id}', style: text.headlineSmall)),
            OutlinedButton.icon(
              onPressed: () => _copy(reportAsText(r), 'Zgłoszenie'),
              icon: const Glyph(AppIcons.copy, size: 16),
              label: const Text('Kopiuj całe'),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final s in ReportStatus.values)
              ChoiceChip(
                avatar: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: statusColor(s), shape: BoxShape.circle),
                ),
                label: Text(s.label),
                selected: r.status == s,
                onSelected: _busy || r.status == s ? null : (_) => _update(status: s),
              ),
          ],
        ),
        const SizedBox(height: 20),
        SelectableText(r.message, style: text.bodyLarge),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.ring),
          ),
          child: Column(
            children: [
              for (final (label, value) in facts)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 120,
                        child: Text(label, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
                      ),
                      Expanded(child: SelectableText(value, style: text.bodyMedium)),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (r.hasScreenshot)
          section(
            'Zrzut ekranu',
            _shotUrl == null
                ? Text('Nie udało się pobrać zrzutu.', style: text.bodySmall?.copyWith(color: AppColors.textMuted))
                : Align(
                    alignment: Alignment.centerLeft,
                    child: InkWell(
                      onTap: () => showDialog<void>(
                        context: context,
                        builder: (context) => Dialog(
                          insetPadding: const EdgeInsets.all(24),
                          child: InteractiveViewer(maxScale: 4, child: Image.network(_shotUrl!)),
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 320),
                          child: Image.network(_shotUrl!, fit: BoxFit.contain),
                        ),
                      ),
                    ),
                  ),
          ),
        if (r.stack case final stack?)
          section(
            'Stos błędu',
            codeBox(stack),
            action: TextButton(onPressed: () => _copy(stack, 'Stos'), child: const Text('Kopiuj')),
          ),
        if (r.log.isNotEmpty)
          section(
            'Dziennik zdarzeń',
            codeBox(r.log.join('\n')),
            action: TextButton(onPressed: () => _copy(r.log.join('\n'), 'Dziennik'), child: const Text('Kopiuj')),
          ),
        if (r.details.isNotEmpty)
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text('Wszystkie szczegóły (JSON)', style: text.titleSmall),
                children: [codeBox(const JsonEncoder.withIndent('  ').convert(r.details))],
              ),
            ),
          ),
        section(
          'Notatka zespołu',
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              TextField(
                controller: _note,
                minLines: 3,
                maxLines: 8,
                maxLength: 8000,
                decoration: const InputDecoration(hintText: 'Co sprawdzone, co poprawione, w której wersji'),
              ),
              FilledButton(
                onPressed: _busy ? null : () => _update(note: _note.text),
                child: const Text('Zapisz notatkę'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
