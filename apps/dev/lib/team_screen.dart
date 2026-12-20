import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/shared/panel_widgets.dart' show TabContent;
import 'package:table_panel/shared/side_panel.dart';
import 'package:table_panel/shared/staff_avatar.dart';

import 'data.dart';
import 'reports_screen.dart' show monoStyle, whenText;
import 'ui.dart';

/// Zespół → Pracownicy: osoby z zespołu Table z dostępem do TableDev i ich stanowiska.
///
/// 16.12.2026, prośba użytkownika: „do TableDev dodaj »Pracownicy« możliwość utworzenia konta dla pracownika dodaje
/// się maila i tworzy się tymczasowe hasło które pracownik zmienia przy pierwszym logowaniu”. „Dodaj pracownika”
/// zakłada konto (funkcja Edge `tabledev-team`, 0118) i pokazuje hasło tymczasowe raz; przy pierwszym logowaniu
/// TableDev prosi o własne ([SetPasswordScreen] w `app.dart`).
///
/// Ten sam dzień, druga prośba: „wygląd »Pracownicy« w TableDev ma być podobny jak w Table, przy okazji dodaj
/// stanowiska”. Układ jak zakładka Pracownicy w panelu (`staff_screen.dart`): po lewej panel z zakładkami Zespół /
/// Stanowiska, wyszukiwaniem, „Dodaj pracownika” albo „Dodaj stanowisko” i filtrami Stanowisko i Stan; po prawej
/// tabela. Kliknięta osoba albo stanowisko otwiera okno przy prawej krawędzi, a nowa osoba, zmiana osoby i nowe
/// stanowisko okno obok panelu. Stanowiska (0119) mają uprawnienia [DevPermission]; CEO ma wszystkie.
/// Bez eskalacji, jak sprawdza baza: nadać, zmienić albo odebrać można tylko w granicach własnych uprawnień, swojego
/// stanowiska nie zmienia się samemu.
class TeamScreen extends StatefulWidget {
  const TeamScreen({super.key, required this.repository});

  final DevRepository repository;

  @override
  State<TeamScreen> createState() => _TeamScreenState();
}

/// Data i godzina do opisu hasła tymczasowego, np. „23.12.2026, 14:05”.
String dateTimeText(DateTime at) => DateFormat('d.MM.y, HH:mm', 'pl_PL').format(at);

String _dayText(DateTime at) => DateFormat('d.MM.y', 'pl_PL').format(at);

/// Szerokość okien przy prawej krawędzi (osoba, stanowisko).
const _endSheetWidth = 560.0;

const _tabular = [FontFeature.tabularFigures()];

enum _View { team, positions }

/// Stan konta osoby (filtr „Stan” i odznaki w tabeli).
enum _State {
  active('Aktywni'),
  pending('Hasło tymczasowe'),
  expired('Hasło wygasło');

  const _State(this.label);

  final String label;

  static _State of(TeamMember m) => m.expired ? expired : (m.mustChangePassword ? pending : active);
}

/// Imię do kółka z inicjałami z adresu („jan.kowalski@…” → „jan kowalski” → „JK”).
String _avatarName(String email) {
  final name = email.split('@').first.replaceAll(RegExp(r'[._\-+0-9]+'), ' ').trim();
  return name.isEmpty ? email : name;
}

/// Kolor kółka stały dla adresu (suma znaków, bez `hashCode`, który może się zmienić).
Color _avatarColor(String email) => staffColors[email.codeUnits.fold(0, (a, b) => a + b) % staffColors.length];

/// Inicjały z imienia i nazwiska (0120), a u osób bez niego z adresu.
Widget _avatar(TeamMember m, double size) =>
    teamAvatar(email: m.email, fullName: m.fullName, size: size, dimmed: m.expired);

/// Kółko osoby z zespołu, to samo w Pracownikach i Statystykach zespołu.
Widget teamAvatar({required String email, String? fullName, double size = 30, bool dimmed = false}) =>
    StaffAvatar(name: fullName ?? _avatarName(email), color: _avatarColor(email), size: size, dimmed: dimmed);

/// Uprawnienia stanowiska po kolei jak w [DevPermission].
String _permissionSummary(DevPosition p) => p.system
    ? 'Wszystkie uprawnienia, także te dodane w przyszłości'
    : p.permissions.isEmpty
    ? 'Bez uprawnień'
    : [for (final x in DevPermission.values) if (p.permissions.contains(x.key)) x.label].join(' · ');

/// Stanowisko osoby; bez stanowiska (wpis dodany ręcznie) liczy się CEO, jak w bazie.
DevPosition? _positionOf(TeamMember m, List<DevPosition> positions) => m.positionId == null
    ? positions.where((p) => p.system).firstOrNull
    : positions.where((p) => p.id == m.positionId).firstOrNull;

class _TeamScreenState extends State<TeamScreen> {
  final _search = TextEditingController();
  List<TeamMember>? _members;
  List<DevPosition>? _positions;
  Object? _error;

  _View _view = _View.team;
  bool _panelOpen = true;
  final _closed = <String>{};
  final _positionFilter = <String>{};
  final _stateFilter = <_State>{};

  /// Osoba albo stanowisko w oknie przy prawej krawędzi.
  String? _memberId;
  String? _positionId;

  /// Okna obok panelu: nowa osoba, zmiana osoby, nowe stanowisko (nad oknem osoby).
  bool _adding = false;
  String? _editId;
  bool _newPosition = false;

  /// Stanowisko dodane z okna osoby: zaznacza się w nim po zapisie.
  String? _selectPositionId;

  DevRepository get _repo => widget.repository;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final members = await _repo.team();
      final positions = await _repo.positions();
      if (!mounted) return;
      setState(() {
        _members = members;
        _positions = positions;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _toggle<T>(Set<T> set, T value, bool on) => setState(() => on ? set.add(value) : set.remove(value));

  void _toggleSection(String key) => setState(() => _closed.contains(key) ? _closed.remove(key) : _closed.add(key));

  void _closeSheets() {
    _memberId = null;
    _positionId = null;
    _adding = false;
    _editId = null;
    _newPosition = false;
    _selectPositionId = null;
  }

  Future<void> _showAccount(TeamAccount account, {required String title}) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AccountDialog(account: account, title: title),
  );

  Future<void> _created(TeamAccount account) async {
    setState(() {
      _adding = false;
      _newPosition = false;
      _selectPositionId = null;
    });
    await _showAccount(account, title: 'Konto pracownika gotowe');
    await _load();
    if (!mounted) return;
    final added = _members?.where((m) => m.email == account.email).firstOrNull;
    if (added != null) setState(() => _memberId = added.userId);
  }

  Future<void> _reset(TeamMember m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Nowe hasło tymczasowe dla ${m.email}?'),
        content: const Text(
          'Poprzednie hasło tymczasowe przestanie działać. Nowe będzie ważne 7 dni, a przy pierwszym logowaniu '
          'TableDev poprosi o własne.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Anuluj')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Nadaj nowe')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final account = await _repo.resetTeamPassword(m.userId);
      if (!mounted) return;
      await _showAccount(account, title: 'Nowe hasło tymczasowe');
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _remove(TeamMember m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Usunąć ${m.email} z zespołu?'),
        content: const Text(
          'Ta osoba od razu straci dostęp do TableDev, a jej zdalne sterowanie lokalem się zakończy. Konto Table '
          'zostaje; dostęp można dać ponownie przez „Dodaj pracownika”.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Anuluj')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Usuń z zespołu'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _repo.removeTeamMember(m.userId);
      if (!mounted) return;
      showMessage(context, '${m.email} nie ma już dostępu do TableDev.', tone: ToastTone.success);
      setState(() {
        _editId = null;
        _memberId = null;
      });
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final my = DevAccess.of(context) ?? {for (final p in DevPermission.values) p.key};
    final canTeam = my.contains(DevPermission.team.key);
    final canPositions = my.contains(DevPermission.positions.key);
    final views = [
      if (canTeam) (_View.team, 'Zespół', AppIcons.list),
      if (canPositions) (_View.positions, 'Stanowiska', AppIcons.userGear),
    ];
    if (views.isEmpty) {
      return const MessageView(
        icon: AppIcons.lock,
        title: 'Brak dostępu',
        message: 'Twoje stanowisko nie ma uprawnień „Pracownicy” ani „Stanowiska”.',
      );
    }
    final view = views.any((v) => v.$1 == _view) ? _view : views.first.$1;

    final all = _members;
    final positions = _positions;
    if (all == null || positions == null) {
      return _error != null ? ErrorView(error: _error!, onRetry: _load) : const LoadingView();
    }

    final q = foldText(_search.text.trim());
    bool matches(TeamMember m) {
      final position = _positionOf(m, positions);
      if (q.isNotEmpty && ![m.email, ?m.fullName, ?position?.name, ?m.addedBy].any((v) => foldText(v).contains(q))) return false;
      if (_positionFilter.isNotEmpty && !_positionFilter.contains(position?.id ?? '')) return false;
      if (_stateFilter.isNotEmpty && !_stateFilter.contains(_State.of(m))) return false;
      return true;
    }

    final members = [for (final m in all) if (matches(m)) m];
    int count(bool Function(TeamMember m) test) => all.where(test).length;
    final filters = [
      FilterSection(
        title: 'Stanowisko',
        first: true,
        open: !_closed.contains('positions'),
        onToggle: () => _toggleSection('positions'),
        options: [
          for (final p in positions)
            (
              label: p.name,
              count: count((m) => _positionOf(m, positions)?.id == p.id),
              checked: _positionFilter.contains(p.id),
              onChanged: (on) => _toggle(_positionFilter, p.id, on),
              dot: null,
            ),
        ],
      ),
      FilterSection(
        title: 'Stan',
        open: !_closed.contains('state'),
        onToggle: () => _toggleSection('state'),
        options: [
          for (final s in _State.values)
            (
              label: s.label,
              count: count((m) => _State.of(m) == s),
              checked: _stateFilter.contains(s),
              onChanged: (on) => _toggle(_stateFilter, s, on),
              dot: s == _State.active ? AppColors.accent : null,
            ),
        ],
      ),
    ];

    final panel = SidePanel(
      header: views.length > 1
          ? PanelTabs<_View>(
              options: views,
              selected: view,
              onChanged: (v) => setState(() {
                _view = v;
                _search.clear();
                _closeSheets();
              }),
            )
          : PanelTitle(icon: views.first.$3, title: views.first.$2),
      search: _search,
      searchHint: view == _View.positions ? 'Szukaj stanowiska' : 'Szukaj osoby',
      onSearch: () => setState(() {}),
      actions: [
        if (view == _View.team && canTeam)
          PanelAction(
            label: 'Dodaj pracownika',
            active: _adding,
            onTap: () => setState(() {
              _adding = true;
              _editId = null;
              _newPosition = false;
              _selectPositionId = null;
            }),
          ),
        if (view == _View.positions && canPositions)
          PanelAction(
            label: 'Dodaj stanowisko',
            active: _newPosition,
            onTap: () => setState(() {
              _newPosition = true;
              _positionId = null;
            }),
          ),
      ],
      children: view == _View.team ? filters : const <Widget>[],
    );

    final content = switch (view) {
      _View.team => Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 32, 16),
        child: _TeamTable(
          members: members,
          empty: all.isEmpty
              ? 'W zespole nie ma jeszcze nikogo.'
              : 'Nikogo nie znaleziono. Zmień wyszukiwanie albo filtry po lewej.',
          positions: positions,
          openId: _memberId,
          onOpen: (m) => setState(() => _memberId = _memberId == m.userId ? null : m.userId),
        ),
      ),
      _View.positions => Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 32, 16),
        child: _PositionsTable(
          positions: [for (final p in positions) if (q.isEmpty || foldText(p.name).contains(q)) p],
          empty: positions.isEmpty ? 'Brak stanowisk' : 'Nie znaleziono stanowiska',
          openId: _positionId,
          onOpen: (p) => setState(() {
            _positionId = _positionId == p.id ? null : p.id;
            _newPosition = false;
          }),
        ),
      ),
    };

    // Czy mogę zmienić tę osobę (stanowisko, hasło, usunięcie), tak jak sprawdza baza.
    bool canChange(TeamMember m) {
      final position = _positionOf(m, positions);
      return canTeam && !m.me && position != null && my.containsAll(position.permissions);
    }

    final openMember = all.where((m) => m.userId == _memberId).firstOrNull;
    final openPosition = positions.where((p) => p.id == _positionId).firstOrNull;
    final endSheet = switch (view) {
      _View.team when openMember != null => SizedBox(
        key: ValueKey('osoba ${openMember.userId}'),
        width: _endSheetWidth,
        child: _MemberDetails(
          member: openMember,
          position: _positionOf(openMember, positions),
          canChange: canChange(openMember),
          canEdit: canChange(openMember) || openMember.me,
          canTeam: canTeam,
          onClose: () => setState(() {
            _memberId = null;
            _editId = null;
          }),
          onEdit: () => setState(() {
            _editId = openMember.userId;
            _adding = false;
            _newPosition = false;
            _selectPositionId = null;
          }),
        ),
      ),
      _View.positions when openPosition != null => SizedBox(
        key: ValueKey('stanowisko ${openPosition.id}'),
        width: _endSheetWidth,
        child: _PositionSheet(
          key: ValueKey('stanowisko ${openPosition.id} ${openPosition.name} ${openPosition.permissions.length}'),
          repository: _repo,
          position: openPosition,
          members: [for (final m in all) if (_positionOf(m, positions)?.id == openPosition.id) m],
          my: my,
          end: true,
          onClose: () => setState(() => _positionId = null),
          onSaved: (_) {
            showMessage(context, 'Stanowisko zapisane.', tone: ToastTone.success);
            _load();
          },
          onDeleted: () {
            setState(() => _positionId = null);
            _load();
          },
        ),
      ),
      _ => null,
    };

    // Okno obok panelu: nowa albo zmieniana osoba i nowe stanowisko nad nią (po zapisie wraca okno osoby
    // z tym stanowiskiem zaznaczonym; IndexedStack zachowuje wpisane dane).
    final editMember = all.where((m) => m.userId == _editId).firstOrNull;
    final memberSheetOpen = _adding || editMember != null;
    final assignable = [
      for (final p in positions)
        if (my.containsAll(p.permissions) || p.id == editMember?.positionId) p,
    ];
    final sheets = [
      if (_adding)
        _MemberSheet(
          key: const ValueKey('nowa osoba'),
          repository: _repo,
          positions: assignable,
          selectPositionId: _selectPositionId,
          onNewPosition: canPositions ? () => setState(() => _newPosition = true) : null,
          onClose: () => setState(() {
            _adding = false;
            _newPosition = false;
          }),
          onCreated: _created,
        )
      else if (editMember != null)
        _MemberSheet(
          key: ValueKey('zmiana ${editMember.userId}'),
          repository: _repo,
          positions: assignable,
          member: editMember,
          currentPositionId: _positionOf(editMember, positions)?.id,
          canChangePosition: canChange(editMember),
          selectPositionId: _selectPositionId,
          onNewPosition: canPositions && canChange(editMember) ? () => setState(() => _newPosition = true) : null,
          onClose: () => setState(() {
            _editId = null;
            _newPosition = false;
          }),
          onSaved: () {
            showMessage(context, 'Zapisano zmiany: ${editMember.displayName}.', tone: ToastTone.success);
            setState(() => _editId = null);
            _load();
          },
          onReset: canChange(editMember) ? () => _reset(editMember) : null,
          onRemove: canChange(editMember) ? () => _remove(editMember) : null,
        ),
      if (_newPosition)
        _PositionSheet(
          key: const ValueKey('nowe stanowisko'),
          repository: _repo,
          my: my,
          onClose: () => setState(() => _newPosition = false),
          onSaved: (id) {
            showMessage(context, 'Stanowisko dodane.', tone: ToastTone.success);
            setState(() {
              _newPosition = false;
              if (memberSheetOpen) _selectPositionId = id;
            });
            _load();
          },
        ),
    ];

    return SidePanelLayout(
      open: _panelOpen,
      onToggle: () => setState(() => _panelOpen = !_panelOpen),
      panel: panel,
      endSheet: endSheet,
      sheet: sheets.isEmpty
          ? null
          : SizedBox(
              key: ValueKey(memberSheetOpen ? 'okno osoby ${editMember?.userId}' : 'okno stanowiska'),
              width: sideSheetWidth,
              child: IndexedStack(index: sheets.length - 1, sizing: StackFit.expand, children: sheets),
            ),
      content: TabContent(tab: '$view', child: content),
    );
  }
}

// ---------------------------------------------------------------
// Tabele
// ---------------------------------------------------------------

/// Zespół jak tabela Zespół w panelu: osoba z odznakami, stanowisko, ostatnie logowanie, od kiedy w zespole.
class _TeamTable extends StatelessWidget {
  const _TeamTable({
    required this.members,
    required this.empty,
    required this.positions,
    required this.openId,
    required this.onOpen,
  });

  final List<TeamMember> members;
  final String empty;
  final List<DevPosition> positions;
  final String? openId;
  final ValueChanged<TeamMember> onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 40,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                tableHead(context, 'Osoba', 3),
                tableHead(context, 'Stanowisko', 2),
                tableHead(context, 'Ostatnie logowanie', 0, width: 170),
                tableHead(context, 'W zespole od', 0, align: TextAlign.right, width: 120),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: AppColors.ring),
        Expanded(
          child: members.isEmpty
              ? Center(child: Text(empty, style: text.bodyMedium?.copyWith(color: AppColors.textMuted)))
              : ListView.separated(
                  itemCount: members.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: AppColors.ring),
                  itemBuilder: (context, i) {
                    final m = members[i];
                    return _TeamRow(
                      member: m,
                      position: _positionOf(m, positions),
                      open: m.userId == openId,
                      onTap: () => onOpen(m),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _TeamRow extends StatelessWidget {
  const _TeamRow({required this.member, required this.position, required this.open, required this.onTap});

  final TeamMember member;
  final DevPosition? position;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final m = member;
    final muted = text.bodyMedium?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular);
    final state = _State.of(m);
    return Material(
      color: open ? AppColors.accentTint : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 52,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  // W wąskiej kolumnie odznaki ustępują miejsca adresowi, jak w panelu.
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final badges = box.maxWidth >= 300;
                      return Row(
                        children: [
                          _avatar(m, 30),
                          const SizedBox(width: 12),
                          // Imię i nazwisko (0120), pod nim e-mail; bez imienia sam e-mail.
                          Flexible(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  m.displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.bodyMedium?.copyWith(
                                    color: m.expired ? AppColors.textMuted : AppColors.text,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                if (m.fullName != null)
                                  Text(
                                    m.email,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                                  ),
                              ],
                            ),
                          ),
                          if (badges) ...[
                            if (m.me) ...[const SizedBox(width: 8), const RowBadge('Ty', accent: true)],
                            if (state == _State.pending)
                              ...[const SizedBox(width: 6), const RowBadge('Hasło tymczasowe')]
                            else if (state == _State.expired)
                              ...[const SizedBox(width: 6), const RowBadge('Hasło wygasło')],
                          ],
                          const SizedBox(width: 12),
                        ],
                      );
                    },
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: position == null ? Text('—', style: muted) : _PositionChip(position: position!),
                    ),
                  ),
                ),
                SizedBox(
                  width: 170,
                  child: Text(
                    m.lastSignInAt == null ? 'jeszcze nie' : whenText(m.lastSignInAt!),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: muted,
                  ),
                ),
                SizedBox(
                  width: 120,
                  child: Text(
                    m.addedAt == null ? '—' : _dayText(m.addedAt!),
                    textAlign: TextAlign.right,
                    style: text.bodyMedium?.copyWith(fontFeatures: _tabular),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Stanowisko w tabeli jako szary znaczek z ikoną, jak w panelu.
class _PositionChip extends StatelessWidget {
  const _PositionChip({required this.position});

  final DevPosition position;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: AppColors.surfaceRaised, borderRadius: BorderRadius.circular(6)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Glyph(position.system ? AppIcons.userGear : AppIcons.identification, size: 14, color: AppColors.textMuted),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              position.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
        ],
      ),
    );
  }
}

/// Stanowiska jak w panelu: nazwa (CEO z kłódką, swoje z „Twoje”), uprawnienia, liczba osób, „Szczegóły”.
class _PositionsTable extends StatelessWidget {
  const _PositionsTable({
    required this.positions,
    required this.empty,
    required this.openId,
    required this.onOpen,
  });

  final List<DevPosition> positions;
  final String empty;
  final String? openId;
  final ValueChanged<DevPosition> onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 40,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                tableHead(context, 'Nazwa', 3),
                tableHead(context, 'Uprawnienia', 6),
                tableHead(context, 'Osoby', 0, align: TextAlign.right, width: 88),
                const SizedBox(width: 112),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: AppColors.ring),
        Expanded(
          child: positions.isEmpty
              ? Center(child: Text(empty, style: text.bodyMedium?.copyWith(color: AppColors.textMuted)))
              : ListView.separated(
                  itemCount: positions.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: AppColors.ring),
                  itemBuilder: (context, i) {
                    final p = positions[i];
                    final summary = _permissionSummary(p);
                    return Material(
                      color: p.id == openId ? AppColors.accentTint : Colors.transparent,
                      child: InkWell(
                        onTap: () => onOpen(p),
                        child: SizedBox(
                          height: 52,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          p.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                                        ),
                                      ),
                                      if (p.system) ...[
                                        const SizedBox(width: 8),
                                        Tooltip(
                                          message: 'Stanowisko systemowe: zawsze wszystkie uprawnienia, '
                                              'nie da się go zmienić ani usunąć',
                                          child: Glyph(AppIcons.lock, size: 13, color: AppColors.textMuted),
                                        ),
                                      ],
                                      if (p.mine) ...[const SizedBox(width: 8), const RowBadge('Twoje', accent: true)],
                                      const SizedBox(width: 12),
                                    ],
                                  ),
                                ),
                                Expanded(
                                  flex: 6,
                                  child: Tooltip(
                                    message: summary,
                                    waitDuration: const Duration(milliseconds: 400),
                                    child: Text(
                                      summary,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 88,
                                  child: Text(
                                    '${p.members}',
                                    textAlign: TextAlign.right,
                                    style: text.bodyMedium?.copyWith(fontFeatures: _tabular),
                                  ),
                                ),
                                SizedBox(
                                  width: 112,
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton(
                                      onPressed: () => onOpen(p),
                                      style: TextButton.styleFrom(
                                        foregroundColor: AppColors.accent,
                                        minimumSize: const Size(0, 34),
                                      ),
                                      child: const Text('Szczegóły'),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------
// Okno osoby przy prawej krawędzi
// ---------------------------------------------------------------

/// Szczegóły osoby przy prawej krawędzi, nad tabelą, jak pracownik w panelu: adres, stanowisko z uprawnieniami,
/// konto (hasło, logowanie, od kiedy i kto dodał). „Edytuj” otwiera okno zmiany obok panelu.
class _MemberDetails extends StatelessWidget {
  const _MemberDetails({
    required this.member,
    required this.position,
    required this.canChange,
    this.canEdit = false,
    required this.canTeam,
    required this.onClose,
    required this.onEdit,
  });

  final TeamMember member;
  final DevPosition? position;

  /// Stanowisko, hasło i usunięcie w granicach uprawnień zalogowanej osoby (jak sprawdza baza).
  final bool canChange;

  /// „Edytuj”: jak [canChange], a u siebie samo imię i nazwisko (0120).
  final bool canEdit;
  final bool canTeam;
  final VoidCallback onClose;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final m = member;
    final state = _State.of(m);
    final until = m.validUntil;
    final note = !canTeam
        ? null
        : m.me
        ? 'To Ty. Zmienisz tu swoje imię i nazwisko, ale nie stanowisko ani nie usuniesz siebie: zrobi to ktoś '
              'inny z uprawnieniem „Pracownicy”.'
        : !canChange
        ? 'Ta osoba ma uprawnienia, których nie masz, więc nie możesz zmienić jej stanowiska, hasła ani jej usunąć.'
        : null;
    return SideSheetFrame(
      end: true,
      title: 'Osoba z zespołu',
      onClose: onClose,
      children: [
        const SizedBox(height: 4),
        Row(
          children: [
            _avatar(m, 56),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          m.displayName,
                          style: text.titleLarge,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (m.me) ...[const SizedBox(width: 10), const RowBadge('Ty', accent: true)],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    m.fullName == null
                        ? (position?.name ?? 'Bez stanowiska')
                        : '${m.email} · ${position?.name ?? 'Bez stanowiska'}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
            if (canEdit)
              OutlinedButton.icon(
                onPressed: onEdit,
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
                icon: const Glyph(AppIcons.pencil, size: 16),
                label: const Text('Edytuj'),
              ),
          ],
        ),
        if (position case final p?) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final x in DevPermission.values)
                if (p.permissions.contains(x.key)) Tag(x.label.toUpperCase(), color: AppColors.textMuted),
              if (p.permissions.isEmpty) Tag('BEZ UPRAWNIEŃ', color: AppColors.textMuted),
            ],
          ),
        ],
        FactGroup(
          title: 'Konto',
          children: [
            FactRow('Imię i nazwisko', m.fullName ?? 'nie wpisano'),
            FactRow('E-mail', m.email),
            FactRow('Hasło', switch (state) {
              _State.active => 'Własne',
              _State.pending => 'Tymczasowe${until == null ? '' : ', działa do ${dateTimeText(until)}'}',
              _State.expired => 'Tymczasowe wygasło${until == null ? '' : ' ${dateTimeText(until)}'}',
            }),
            FactRow('Ostatnie logowanie', m.lastSignInAt == null ? 'jeszcze nie' : whenText(m.lastSignInAt!)),
            if (m.addedAt != null) FactRow('W zespole od', _dayText(m.addedAt!)),
            if (m.addedBy != null) FactRow('Dodał(a)', m.addedBy!),
          ],
        ),
        if (note != null) ...[
          const SizedBox(height: 14),
          Text(note, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------
// Okna obok panelu: osoba i stanowisko
// ---------------------------------------------------------------

/// Nowa osoba (imię i nazwisko, e-mail i stanowisko, „Utwórz konto”) albo zmiana osoby (imię i nazwisko,
/// stanowisko, nowe hasło tymczasowe, „Usuń z zespołu”), jak „Nowy pracownik” w panelu. Stanowiska tylko te, które
/// zalogowana osoba może nadać. Imię i nazwisko (0120, prośba użytkownika: „dodaj możliwość wpisania imienia
/// i nazwiska przy dodawaniu pracownika”) jest wymagane przy nowej osobie; swoje zmienia każdy (bez stanowiska).
class _MemberSheet extends StatefulWidget {
  const _MemberSheet({
    super.key,
    required this.repository,
    required this.positions,
    required this.onClose,
    this.member,
    this.currentPositionId,
    this.canChangePosition = true,
    this.selectPositionId,
    this.onNewPosition,
    this.onCreated,
    this.onSaved,
    this.onReset,
    this.onRemove,
  });

  final DevRepository repository;
  final List<DevPosition> positions;
  final VoidCallback onClose;

  /// Null: nowa osoba.
  final TeamMember? member;
  final String? currentPositionId;

  /// U siebie tylko imię i nazwisko: stanowiska się nie zmienia.
  final bool canChangePosition;

  /// Stanowisko dodane przed chwilą z tego okna: zaznacza się samo.
  final String? selectPositionId;

  /// Karta „Nowe stanowisko” (z uprawnieniem „Stanowiska”).
  final VoidCallback? onNewPosition;
  final ValueChanged<TeamAccount>? onCreated;
  final VoidCallback? onSaved;
  final VoidCallback? onReset;
  final VoidCallback? onRemove;

  @override
  State<_MemberSheet> createState() => _MemberSheetState();
}

class _MemberSheetState extends State<_MemberSheet> {
  final _email = TextEditingController();
  late final _name = TextEditingController(text: widget.member?.fullName ?? '');
  late String? _positionId = widget.currentPositionId;
  bool _busy = false;
  String? _emailError;
  String? _nameError;

  /// „Wybierz stanowisko.” pod kartami, dopóki żadne nie jest wybrane.
  bool _noPosition = false;

  static final _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  @override
  void didUpdateWidget(_MemberSheet old) {
    super.didUpdateWidget(old);
    final select = widget.selectPositionId;
    if (select != null && select != old.selectPositionId) {
      _positionId = select;
      _noPosition = false;
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    super.dispose();
  }

  /// Imię i nazwisko bez zbędnych spacji (tak zapisuje baza).
  String get _fullName => _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');

  String? _checkName(String name) => name.isEmpty
      ? 'Wpisz imię i nazwisko.'
      : name.length > 80
      ? 'Imię i nazwisko może mieć najwyżej 80 znaków.'
      : null;

  Future<void> _submit() async {
    final member = widget.member;
    final positionId = _positionId;
    final name = _fullName;
    if (member == null) {
      final email = _email.text.trim();
      final nameError = _checkName(name);
      final emailError = _emailPattern.hasMatch(email) ? null : 'Wpisz poprawny adres e-mail.';
      setState(() {
        _nameError = nameError;
        _emailError = emailError;
        _noPosition = positionId == null;
      });
      if (nameError != null || emailError != null || positionId == null) return;
      setState(() => _busy = true);
      try {
        final account = await widget.repository.addTeamMember(email, positionId, name);
        if (mounted) widget.onCreated?.call(account);
      } catch (e) {
        if (mounted) showError(context, e);
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }
    // Imię i nazwisko można też usunąć (puste pole), ale nie wpisać za długiego.
    final nameError = name.isEmpty ? null : _checkName(name);
    setState(() => _nameError = nameError);
    if (nameError != null) return;
    final nameChanged = name != (member.fullName ?? '');
    final positionChanged =
        widget.canChangePosition && positionId != null && positionId != widget.currentPositionId;
    if (!nameChanged && !positionChanged) {
      widget.onClose();
      return;
    }
    setState(() => _busy = true);
    try {
      if (nameChanged) await widget.repository.setTeamName(member.userId, name);
      if (positionChanged) await widget.repository.setTeamPosition(member.userId, positionId);
      if (mounted) widget.onSaved?.call();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final member = widget.member;
    final editing = member != null;
    final chosen = widget.positions.where((p) => p.id == _positionId).firstOrNull;
    final until = member?.validUntil;
    return SideSheetFrame(
      title: editing ? member.displayName : 'Nowy pracownik',
      subtitle: editing ? (member.fullName == null ? 'Zmiana osoby z zespołu' : member.email) : null,
      onClose: widget.onClose,
      footer: Row(
        children: [
          if (editing && widget.onRemove != null) ...[
            TextButton(
              onPressed: _busy ? null : widget.onRemove,
              style: TextButton.styleFrom(foregroundColor: AppColors.error),
              child: const Text('Usuń z zespołu'),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: FilledButton(
              onPressed: _busy ? null : _submit,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
              child: Text(editing ? 'Zapisz' : (_busy ? 'Zakładam konto…' : 'Utwórz konto')),
            ),
          ),
        ],
      ),
      children: [
        SheetField(
          label: 'Imię i nazwisko',
          child: TextField(
            controller: _name,
            autofocus: true,
            enabled: !_busy,
            textCapitalization: TextCapitalization.words,
            maxLength: 80,
            decoration: sheetInput(hint: 'Jan Kowalski').copyWith(errorText: _nameError, counterText: ''),
            onSubmitted: (_) => _submit(),
          ),
        ),
        const SizedBox(height: 16),
        if (!editing) ...[
          SheetField(
            label: 'E-mail',
            child: TextField(
              controller: _email,
              enabled: !_busy,
              keyboardType: TextInputType.emailAddress,
              decoration: sheetInput(hint: 'imie@firma.pl').copyWith(errorText: _emailError),
              onSubmitted: (_) => _submit(),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'TableDev założy konto z hasłem tymczasowym (ważne 7 dni) i pokaże je raz. Przy pierwszym logowaniu ta '
            'osoba ustawi własne hasło. Konto Table, które ma już własne hasło, dostanie sam dostęp.',
            style: text.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: 24),
        ],
        if (editing && !widget.canChangePosition) ...[
          const SizedBox(height: 8),
          Text(
            'Swoje stanowisko zmieni ktoś inny z uprawnieniem „Pracownicy”.',
            style: text.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
        ] else ...[
          const SheetHeading('Stanowisko'),
          const SizedBox(height: 10),
          // Same nazwy, jak w panelu; uprawnienia wybranego pod kartami.
          CardGrid(
            children: [
              for (final p in widget.positions)
                ChoiceCard(
                  icon: p.system ? AppIcons.userGear : AppIcons.identification,
                  title: p.name,
                  selected: p.id == _positionId,
                  onTap: () => setState(() {
                    _positionId = p.id;
                    _noPosition = false;
                  }),
                ),
              if (widget.onNewPosition case final newPosition?)
                ChoiceCard(icon: AppIcons.plus, title: 'Nowe stanowisko', onTap: newPosition),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _noPosition
                ? 'Wybierz stanowisko.'
                : chosen == null
                ? 'Stanowisko decyduje, które części TableDev ta osoba zobaczy. Widać tylko stanowiska, które możesz '
                      'nadać.'
                : 'Uprawnienia: ${_permissionSummary(chosen)}',
            style: text.bodySmall?.copyWith(color: _noPosition ? AppColors.error : AppColors.textMuted),
          ),
        ],
        if (editing && member.mustChangePassword && widget.onReset != null) ...[
          const SizedBox(height: 24),
          const SheetHeading('Hasło tymczasowe'),
          const SizedBox(height: 6),
          Text(
            member.expired
                ? 'Hasło tymczasowe wygasło${until == null ? '' : ' ${dateTimeText(until)}'}. Nadaj nowe, żeby ta '
                      'osoba mogła się zalogować.'
                : 'Ta osoba jeszcze nie ustawiła własnego hasła'
                      '${until == null ? '' : '; tymczasowe działa do ${dateTimeText(until)}'}. Nowe hasło unieważni '
                      'poprzednie.',
            style: text.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : widget.onReset,
              icon: const Glyph(AppIcons.key, size: 16),
              label: const Text('Nowe hasło tymczasowe'),
            ),
          ),
        ],
      ],
    );
  }
}

/// Stanowisko: nazwa i uprawnienia w grupach (jak okno stanowiska w panelu), przy prawej krawędzi ([end]) także
/// osoby na nim. Zmienić można tylko stanowisko w granicach własnych uprawnień, nie swoje i nie CEO;
/// uprawnień, których się nie ma, nie da się zaznaczyć (kłódka).
class _PositionSheet extends StatefulWidget {
  const _PositionSheet({
    super.key,
    required this.repository,
    required this.my,
    required this.onClose,
    required this.onSaved,
    this.position,
    this.members = const [],
    this.end = false,
    this.onDeleted,
  });

  final DevRepository repository;

  /// Uprawnienia zalogowanej osoby.
  final Set<String> my;
  final VoidCallback onClose;
  final ValueChanged<String> onSaved;

  /// Null: nowe stanowisko.
  final DevPosition? position;
  final List<TeamMember> members;
  final bool end;
  final VoidCallback? onDeleted;

  @override
  State<_PositionSheet> createState() => _PositionSheetState();
}

class _PositionSheetState extends State<_PositionSheet> {
  late final _name = TextEditingController(text: widget.position?.name ?? '');
  late final Set<String> _permissions = {...?widget.position?.permissions};
  bool _busy = false;

  bool get _editable {
    final position = widget.position;
    return position == null ? widget.my.contains(DevPermission.positions.key) : position.editableWith(widget.my);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      showMessage(context, 'Wpisz nazwę stanowiska.');
      return;
    }
    setState(() => _busy = true);
    try {
      final id = await widget.repository.savePosition(id: widget.position?.id, name: name, permissions: _permissions);
      if (mounted) widget.onSaved(id);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final position = widget.position!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Usunąć stanowisko „${position.name}”?'),
        content: const Text('Stanowiska z osobami nie da się usunąć: najpierw przenieś je na inne stanowisko.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Anuluj')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Usuń stanowisko'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.repository.deletePosition(position.id);
      if (!mounted) return;
      showMessage(context, 'Stanowisko „${position.name}” usunięte.', tone: ToastTone.success);
      widget.onDeleted?.call();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final position = widget.position;
    final editable = _editable;
    final system = position?.system ?? false;
    // Uprawnień, których nie mam, nie mogę nadać (kłódka).
    final missing = {for (final p in DevPermission.values) if (!widget.my.contains(p.key)) p.key};
    final groups = <String, List<DevPermission>>{};
    for (final p in DevPermission.values) {
      groups.putIfAbsent(p.group, () => []).add(p);
    }
    final hint = system
        ? 'CEO ma zawsze wszystkie uprawnienia, także te dodane w przyszłości. Nie da się go zmienić ani '
              'usunąć.'
        : !editable && position != null && position.mine
        ? 'To Twoje stanowisko. Zmienić je może ktoś inny z uprawnieniem „Stanowiska”.'
        : !editable && !widget.my.contains(DevPermission.positions.key)
        ? 'Zmieniać stanowiska może osoba z uprawnieniem „Stanowiska”.'
        : !editable
        ? 'To stanowisko ma uprawnienia, których nie masz, więc nie możesz go zmienić.'
        : 'Osoba na tym stanowisku widzi i otwiera tylko te części TableDev, do których ma uprawnienia. Nadać '
              'możesz tylko uprawnienia, które masz sam.';

    return SideSheetFrame(
      end: widget.end,
      title: position == null ? 'Nowe stanowisko' : position.name,
      subtitle: position == null ? null : (system ? 'Stanowisko systemowe' : 'Osoby: ${widget.members.length}'),
      onClose: widget.onClose,
      footer: !editable
          ? null
          : Row(
              children: [
                if (position != null) ...[
                  TextButton(
                    onPressed: _busy ? null : _delete,
                    style: TextButton.styleFrom(foregroundColor: AppColors.error),
                    child: const Text('Usuń'),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: FilledButton(
                    onPressed: _busy ? null : _save,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                    child: Text(position == null ? 'Dodaj stanowisko' : 'Zapisz'),
                  ),
                ),
              ],
            ),
      children: [
        if (editable) ...[
          SheetField(
            label: 'Nazwa',
            child: TextField(
              controller: _name,
              autofocus: position == null,
              maxLength: 40,
              textCapitalization: TextCapitalization.sentences,
              decoration: sheetInput(hint: 'Wsparcie, Sprzedaż, Programista'),
            ),
          ),
          const SizedBox(height: 24),
        ],
        SheetHeading('Uprawnienia', trailing: '${_permissions.length} z ${DevPermission.values.length}'),
        const SizedBox(height: 4),
        Text(hint, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
        const SizedBox(height: 12),
        for (final MapEntry(key: group, value: list) in groups.entries) ...[
          _PermissionGroup(
            title: group,
            permissions: list,
            selected: _permissions,
            enabled: editable,
            locked: editable ? missing : const {},
            onChanged: (p, on) => setState(() => on ? _permissions.add(p.key) : _permissions.remove(p.key)),
            onAll: (on) => setState(() {
              final free = [for (final p in list) if (!missing.contains(p.key)) p.key];
              on ? _permissions.addAll(free) : _permissions.removeAll(free);
            }),
          ),
          const SizedBox(height: 10),
        ],
        if (widget.end && position != null) ...[
          const SizedBox(height: 14),
          SheetHeading('Osoby', trailing: '${widget.members.length}'),
          const SizedBox(height: 8),
          if (widget.members.isEmpty)
            Text('Nikt nie ma tego stanowiska.', style: text.bodySmall?.copyWith(color: AppColors.textMuted))
          else
            for (final m in widget.members)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    _avatar(m, 26),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(m.email, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyMedium),
                    ),
                    if (m.me) const RowBadge('Ty', accent: true),
                  ],
                ),
              ),
        ],
      ],
    );
  }
}

/// Grupa uprawnień (Lokale, Aplikacje, Zespół) jak w oknie stanowiska w panelu: karta z nazwą, „Zaznacz wszystkie”
/// i polami wyboru z opisem. [locked]: uprawnienia, których zalogowana osoba nie ma (kłódka, bez zaznaczania).
class _PermissionGroup extends StatelessWidget {
  const _PermissionGroup({
    required this.title,
    required this.permissions,
    required this.selected,
    required this.enabled,
    required this.locked,
    required this.onChanged,
    required this.onAll,
  });

  final String title;
  final List<DevPermission> permissions;
  final Set<String> selected;
  final bool enabled;
  final Set<String> locked;
  final void Function(DevPermission p, bool on) onChanged;
  final ValueChanged<bool> onAll;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final free = [for (final p in permissions) if (enabled && !locked.contains(p.key)) p];
    final all = free.every((p) => selected.contains(p.key));
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 4, 6, 8),
      decoration: BoxDecoration(color: AppColors.surfaceRaised, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 40,
            child: Row(
              children: [
                Expanded(child: Text(title, style: text.labelLarge)),
                if (free.isNotEmpty)
                  TextButton(
                    onPressed: () => onAll(!all),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: Text(all ? 'Odznacz' : 'Zaznacz wszystkie'),
                  ),
              ],
            ),
          ),
          for (final p in permissions)
            Builder(
              builder: (context) {
                final lock = enabled && locked.contains(p.key);
                final active = enabled && !lock;
                final on = selected.contains(p.key);
                return InkWell(
                  onTap: active ? () => onChanged(p, !on) : null,
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: PanelCheck(value: on, onChanged: active ? (v) => onChanged(p, v ?? false) : null),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(p.label, style: text.bodyMedium),
                              Text(p.description, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
                            ],
                          ),
                        ),
                        if (lock)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 2, 6, 0),
                            child: Tooltip(
                              message: 'Nie masz tego uprawnienia, więc nie możesz go nadać',
                              child: Glyph(AppIcons.lock, size: 13, color: AppColors.textMuted),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// Wynik: e-mail i hasło tymczasowe do przekazania pracownikowi (widać je tylko teraz) albo informacja, że konto
/// już istniało i ma własne hasło.
class AccountDialog extends StatelessWidget {
  const AccountDialog({super.key, required this.account, required this.title});

  final TeamAccount account;
  final String title;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final password = account.password;
    final until = account.validUntil;

    void copy(String value, String what) {
      Clipboard.setData(ClipboardData(text: value));
      showMessage(context, '$what w schowku.');
    }

    Widget field(String label, String value) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: text.labelSmall?.copyWith(color: AppColors.textMuted)),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.ring),
            ),
            child: Row(
              children: [
                Expanded(child: SelectableText(value, style: monoStyle.copyWith(color: AppColors.text, fontSize: 15))),
                IconButton(
                  tooltip: 'Kopiuj',
                  onPressed: () => copy(value, label),
                  icon: const Glyph(AppIcons.copy, size: 16),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return AlertDialog(
      title: Text(account.existing ? 'Dostęp dodany' : title),
      content: SizedBox(
        width: 500,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: password == null
              ? [
                  Text(
                    '${account.email} ma już konto Table z własnym hasłem. Ma teraz dostęp do TableDev i loguje się '
                    'tym hasłem.',
                    style: text.bodyMedium,
                  ),
                ]
              : [
                  Text(
                    'Przekaż pracownikowi e-mail i hasło tymczasowe. Hasło widać tylko teraz'
                    '${until == null ? '' : ', działa do ${dateTimeText(until)}'}. Przy pierwszym logowaniu do '
                    'TableDev pracownik ustawi własne.',
                    style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                  ),
                  field('E-mail', account.email),
                  field('Hasło tymczasowe', password),
                ],
        ),
      ),
      actions: [
        if (password != null)
          TextButton(
            onPressed: () => copy(
              'TableDev\nE-mail: ${account.email}\nHasło tymczasowe: $password\n'
                  'Przy pierwszym logowaniu ustawisz własne hasło.',
              'E-mail i hasło',
            ),
            child: const Text('Kopiuj e-mail i hasło'),
          ),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Gotowe')),
      ],
    );
  }
}
