import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/shared/side_panel.dart' show RowBadge;

import 'data.dart';
import 'reports_screen.dart' show monoStyle, whenText;
import 'ui.dart';

/// Pracownicy zespołu Table z dostępem do TableDev (16.12.2026, prośba użytkownika: „do TableDev dodaj »Pracownicy«
/// możliwość utworzenia konta dla pracownika dodaje się maila i tworzy się tymczasowe hasło które pracownik zmienia
/// przy pierwszym logowaniu”). „Dodaj pracownika” zakłada konto (funkcja Edge `tabledev-team`, 0118) i pokazuje hasło
/// tymczasowe raz; przy pierwszym logowaniu TableDev prosi o własne ([SetPasswordScreen] w `app.dart`). Osoba,
/// która jeszcze nie ustawiła hasła, może dostać nowe tymczasowe; każdego poza sobą można usunąć z zespołu.
class TeamScreen extends StatefulWidget {
  const TeamScreen({super.key, required this.repository});

  final DevRepository repository;

  @override
  State<TeamScreen> createState() => _TeamScreenState();
}

/// Data i godzina do opisu hasła tymczasowego, np. „23.12.2026, 14:05”.
String dateTimeText(DateTime at) => DateFormat('d.MM.y, HH:mm', 'pl_PL').format(at);

class _TeamScreenState extends State<TeamScreen> {
  List<TeamMember>? _members;
  Object? _error;

  DevRepository get _repo => widget.repository;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final members = await _repo.team();
      if (mounted) {
        setState(() {
          _members = members;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _add() async {
    final account = await showDialog<TeamAccount>(context: context, builder: (_) => _AddMemberDialog(repository: _repo));
    if (account == null || !mounted) return;
    await _showAccount(account, title: 'Konto pracownika gotowe');
    await _load();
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
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _showAccount(TeamAccount account, {required String title}) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AccountDialog(account: account, title: title),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final members = _members;
    if (_error != null && members == null) return ErrorView(error: _error!, onRetry: _load);
    if (members == null) return const LoadingView();

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(28, 22, 28, 40),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Pracownicy', style: text.headlineSmall),
                        const SizedBox(height: 6),
                        Text(
                          'Zespół Table z dostępem do TableDev. Nowa osoba dostaje hasło tymczasowe (ważne 7 dni) '
                          'i przy pierwszym logowaniu ustawia własne.',
                          style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  FilledButton.icon(
                    onPressed: _add,
                    icon: const Glyph(AppIcons.userCirclePlus, size: 16),
                    label: const Text('Dodaj pracownika'),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              DevTable(
                head: [
                  devCell(context, 'E-mail', flex: 3, style: _headStyle(text)),
                  devCell(context, 'Stan', width: 250, style: _headStyle(text)),
                  devCell(context, 'Ostatnie logowanie', width: 160, style: _headStyle(text)),
                  const SizedBox(width: 230),
                ],
                rows: [for (final m in members) _row(context, m)],
                empty: 'W zespole nie ma jeszcze nikogo.',
              ),
            ],
          ),
        ),
      ),
    );
  }

  TextStyle? _headStyle(TextTheme text) => text.labelSmall?.copyWith(color: AppColors.textMuted);

  Widget _row(BuildContext context, TeamMember m) {
    final added = [
      if (m.addedBy != null) 'dodał(a) ${m.addedBy}',
      if (m.addedAt != null) 'w zespole od ${DateFormat('d.MM.y', 'pl_PL').format(m.addedAt!)}',
    ].join(' · ');
    final until = m.validUntil;
    final (state, color, sub) = m.expired
        ? ('Hasło tymczasowe wygasło', AppColors.error, until == null ? null : 'było ważne do ${dateTimeText(until)}')
        : m.mustChangePassword
        ? ('Czeka na pierwsze logowanie', AppColors.warning, until == null ? null : 'hasło tymczasowe do ${dateTimeText(until)}')
        : ('Aktywny', const Color(0xFF2FB673), null);
    final text = Theme.of(context).textTheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(m.email, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyMedium),
                      ),
                      if (m.me) ...[const SizedBox(width: 8), const RowBadge('Ty', accent: true)],
                    ],
                  ),
                  if (added.isNotEmpty)
                    Text(
                      added,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                    ),
                ],
              ),
            ),
            SizedBox(
              width: 250,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  StateBadge(state, color: color),
                  if (sub != null) ...[
                    const SizedBox(height: 4),
                    Text(sub, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
                  ],
                ],
              ),
            ),
            devCell(context, m.lastSignInAt == null ? 'jeszcze nie' : whenText(m.lastSignInAt!), width: 160),
            SizedBox(
              width: 230,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 4,
                children: [
                  if (m.mustChangePassword)
                    TextButton.icon(
                      onPressed: () => _reset(m),
                      icon: const Glyph(AppIcons.key, size: 16),
                      label: const Text('Nowe hasło'),
                    ),
                  if (!m.me)
                    TextButton.icon(
                      onPressed: () => _remove(m),
                      style: TextButton.styleFrom(foregroundColor: AppColors.error),
                      icon: const Glyph(AppIcons.userMinus, size: 16),
                      label: const Text('Usuń'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Okno „Dodaj pracownika”: e-mail i założenie konta. Zwraca konto z hasłem tymczasowym albo null.
class _AddMemberDialog extends StatefulWidget {
  const _AddMemberDialog({required this.repository});

  final DevRepository repository;

  @override
  State<_AddMemberDialog> createState() => _AddMemberDialogState();
}

class _AddMemberDialogState extends State<_AddMemberDialog> {
  final _email = TextEditingController();
  bool _busy = false;
  String? _error;

  static final _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final email = _email.text.trim();
    if (!_emailPattern.hasMatch(email)) {
      setState(() => _error = 'Wpisz poprawny adres e-mail.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final account = await widget.repository.addTeamMember(email);
      if (mounted) Navigator.pop(context, account);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AlertDialog(
      title: const Text('Dodaj pracownika'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'TableDev założy konto z hasłem tymczasowym i pokaże je raz. Przy pierwszym logowaniu pracownik ustawi '
              'własne hasło. Konto Table z własnym hasłem dostanie sam dostęp.',
              style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _email,
              autofocus: true,
              enabled: !_busy,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(labelText: 'E-mail pracownika', errorText: _error),
              onSubmitted: (_) => _create(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Anuluj')),
        FilledButton(onPressed: _busy ? null : _create, child: Text(_busy ? 'Zakładam konto…' : 'Utwórz konto')),
      ],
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
