import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/features/auth/login_screen.dart' show TableMark;
import 'package:table_panel/shared/panel_widgets.dart' show PanelMotion, PanelPress;

import 'data.dart';
import 'integrations_screen.dart';
import 'login_email.dart';
import 'reports_screen.dart';
import 'restaurants_screen.dart';
import 'site_requests_screen.dart';
import 'stats_screen.dart';
import 'team_screen.dart';
import 'team_stats_screen.dart';
import 'ui.dart' show DevAccess;

export 'data.dart';

/// Motyw panelu restauracji (11.12.2026, prośba użytkownika: „zmień UI na to, co jest w Table”): ciemna paleta
/// panelu, przyciski i pola 40 px, rozwijane menu i przewijanie jak w panelu. Ustawia też kolory `AppColors`.
ThemeData devTheme() {
  AppColors.use(PanelPalette.dark);
  return PanelTheme.build(PanelPalette.dark);
}

class TableDevApp extends StatelessWidget {
  const TableDevApp({super.key, required this.repository});

  final DevRepository repository;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'TableDev',
    debugShowCheckedModeBanner: false,
    theme: devTheme(),
    locale: const Locale('pl', 'PL'),
    supportedLocales: const [Locale('pl', 'PL')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, child) => ToastHost(child: child ?? const SizedBox.shrink()),
    home: _AuthGate(repository: repository),
  );
}

/// Bez sesji logowanie, z sesją stan konta (`dev_account`, 0118): spoza zespołu brak dostępu, z hasłem tymczasowym
/// najpierw własne hasło (po terminie hasła tymczasowego prośba o nowe), potem TableDev.
class _AuthGate extends StatefulWidget {
  const _AuthGate({required this.repository});

  final DevRepository repository;

  @override
  State<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<_AuthGate> {
  StreamSubscription<Object?>? _auth;
  late bool _signedIn = widget.repository.signedIn;
  Future<DevLogin>? _account;

  @override
  void initState() {
    super.initState();
    if (_signedIn) _account = widget.repository.account();
    _auth = widget.repository.authChanges.listen((_) {
      final now = widget.repository.signedIn;
      if (now == _signedIn) return;
      setState(() {
        _signedIn = now;
        _account = now ? widget.repository.account() : null;
      });
    });
  }

  void _reload() {
    setState(() {
      _account = widget.repository.account();
    });
  }

  @override
  void dispose() {
    _auth?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repo = widget.repository;
    if (!_signedIn) return LoginScreen(repository: repo);
    return FutureBuilder<DevLogin>(
      future: _account,
      builder: (context, snap) {
        if (snap.hasError) {
          return Scaffold(body: ErrorView(error: snap.error!, onRetry: _reload));
        }
        final account = snap.data;
        if (account == null) return const Scaffold(body: LoadingView());
        if (!account.member) return _NoAccess(repository: repo);
        if (account.expired) return _TemporaryExpired(repository: repo, until: account.validUntil);
        if (account.mustChangePassword) {
          return SetPasswordScreen(repository: repo, validUntil: account.validUntil, onDone: _reload);
        }
        return DevAccess(
          permissions: account.permissions,
          child: WorkClock(
            repository: repo,
            child: DevShell(repository: repo, permissions: account.permissions, onAccountChanged: _reload),
          ),
        );
      },
    );
  }
}

/// Czas pracy (0123, 20.12.2026, prośba użytkownika: „liczenie godzin od zalogowania się do wylogowania”): wejście do
/// TableDev zaczyna sesję pracy, a co minutę idzie znak życia. Wylogowanie i zamknięcie okna kończą ją
/// (`DevRepository.signOut`, `closeApp`); bez znaku przez 3 minuty baza liczy sesję do ostatniego znaku.
class WorkClock extends StatefulWidget {
  const WorkClock({super.key, required this.repository, required this.child});

  final DevRepository repository;
  final Widget child;

  @override
  State<WorkClock> createState() => _WorkClockState();
}

class _WorkClockState extends State<WorkClock> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _beat(widget.repository.startWorkSession);
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _beat(widget.repository.pingWorkSession));
  }

  /// Bez sieci albo po usunięciu z zespołu znak się nie uda: następny spróbuje znowu.
  Future<void> _beat(Future<void> Function() call) async {
    try {
      await call();
    } catch (_) {}
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.repository, this.emails = const LoginEmailStore()});

  final DevRepository repository;

  /// Pamięć ostatniego e-maila (w testach udawana).
  final LoginEmailStore emails;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _emailFocus = FocusNode();
  final _passwordFocus = FocusNode();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_fillEmail());
  }

  /// Wpisuje e-mail z ostatniego logowania i stawia kursor w pierwszym pustym polu.
  Future<void> _fillEmail() async {
    final saved = await widget.emails.load();
    if (!mounted) return;
    // Ktoś mógł już zacząć pisać: wtedy pole zostaje jego.
    if (_email.text.isNotEmpty) return;
    if (saved != null) _email.text = saved;
    (saved == null ? _emailFocus : _passwordFocus).requestFocus();
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _emailFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      showMessage(context, 'Wpisz e-mail i hasło.');
      return;
    }
    setState(() => _busy = true);
    unawaited(widget.emails.save(_email.text));
    try {
      await widget.repository.signIn(_email.text, _password.text);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: Center(
        child: SizedBox(
          width: 380,
          child: AutofillGroup(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const TableMark(width: 34),
                    const SizedBox(width: 14),
                    Text('TableDev', style: text.headlineMedium),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Lokale, zgłoszenia ze strony i zgłoszenia błędów z aplikacji Table. Tylko dla zespołu Table.',
                  style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                ),
                const SizedBox(height: 24),
                TextField(
                  controller: _email,
                  focusNode: _emailFocus,
                  autofillHints: const [AutofillHints.email],
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: 'E-mail'),
                  onSubmitted: (_) => _signIn(),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _password,
                  focusNode: _passwordFocus,
                  obscureText: true,
                  autofillHints: const [AutofillHints.password],
                  decoration: const InputDecoration(labelText: 'Hasło'),
                  onSubmitted: (_) => _signIn(),
                ),
                const SizedBox(height: 20),
                FilledButton(onPressed: _busy ? null : _signIn, child: const Text('Zaloguj się')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NoAccess extends StatelessWidget {
  const _NoAccess({required this.repository});

  final DevRepository repository;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: Center(
        child: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('To konto nie ma dostępu do TableDev', style: text.headlineSmall),
              const SizedBox(height: 8),
              Text(
                '${repository.email ?? 'Konto'} nie jest w zespole Table. Dostęp daje ktoś z zespołu w TableDev: '
                'Zespół → Pracownicy → „Dodaj pracownika”.',
                style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
              ),
              const SizedBox(height: 20),
              OutlinedButton(onPressed: repository.signOut, child: const Text('Wyloguj się')),
            ],
          ),
        ),
      ),
    );
  }
}

/// Stanowisko bez uprawnień do żadnej zakładki (0119).
class _NoTabs extends StatelessWidget {
  const _NoTabs({required this.repository});

  final DevRepository repository;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: Center(
        child: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Twoje stanowisko nie ma jeszcze uprawnień', style: text.headlineSmall),
              const SizedBox(height: 8),
              Text(
                'Jesteś w zespole Table, ale Twoje stanowisko nie otwiera żadnej części TableDev. Uprawnienia nadaje '
                'ktoś z zespołu w Zespół → Pracownicy → Stanowiska.',
                style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
              ),
              const SizedBox(height: 20),
              OutlinedButton(onPressed: repository.signOut, child: const Text('Wyloguj się')),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pierwsze logowanie z hasłem tymczasowym (16.12.2026, prośba użytkownika: „tworzy się tymczasowe hasło które
/// pracownik zmienia przy pierwszym logowaniu (od razu dodaj to w logowaniu)”): dopóki osoba nie ustawi własnego
/// hasła, TableDev pokazuje tylko to okno, a baza nie wpuszcza jej do żadnej funkcji zespołu.
class SetPasswordScreen extends StatefulWidget {
  const SetPasswordScreen({super.key, required this.repository, required this.onDone, this.validUntil});

  final DevRepository repository;
  final VoidCallback onDone;
  final DateTime? validUntil;

  /// Najkrótsze hasło, które przyjmuje TableDev (Supabase może wymagać więcej i wtedy to powie).
  static const minLength = 8;

  @override
  State<SetPasswordScreen> createState() => _SetPasswordScreenState();
}

class _SetPasswordScreenState extends State<SetPasswordScreen> {
  final _password = TextEditingController();
  final _repeat = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _repeat.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final password = _password.text;
    final error = password.isEmpty
        ? 'Wpisz nowe hasło.'
        : password.length < SetPasswordScreen.minLength
        ? 'Hasło musi mieć co najmniej ${SetPasswordScreen.minLength} znaków.'
        : password != _repeat.text
        ? 'Hasła się różnią. Wpisz to samo hasło dwa razy.'
        : null;
    setState(() => _error = error);
    if (error != null) return;
    setState(() => _busy = true);
    try {
      await widget.repository.changePassword(password);
      if (!mounted) return;
      showMessage(context, 'Hasło ustawione. Od teraz logujesz się nim.', tone: ToastTone.success);
      widget.onDone();
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final until = widget.validUntil;
    return Scaffold(
      body: Center(
        child: SizedBox(
          width: 400,
          child: AutofillGroup(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const TableMark(width: 34),
                    const SizedBox(width: 14),
                    Text('Ustaw własne hasło', style: text.headlineSmall),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Logujesz się hasłem tymczasowym'
                  '${until == null ? '' : ' (działa do ${DateFormat('d.MM.y, HH:mm', 'pl_PL').format(until)})'}. '
                  'Zanim wejdziesz do TableDev, ustaw własne hasło do konta ${widget.repository.email ?? ''}.',
                  style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                ),
                const SizedBox(height: 24),
                TextField(
                  controller: _password,
                  obscureText: true,
                  autofocus: true,
                  autofillHints: const [AutofillHints.newPassword],
                  decoration: const InputDecoration(
                    labelText: 'Nowe hasło',
                    helperText: 'Co najmniej ${SetPasswordScreen.minLength} znaków, inne niż tymczasowe.',
                  ),
                  onSubmitted: (_) => _save(),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _repeat,
                  obscureText: true,
                  autofillHints: const [AutofillHints.newPassword],
                  decoration: const InputDecoration(labelText: 'Powtórz nowe hasło'),
                  onSubmitted: (_) => _save(),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: text.bodyMedium?.copyWith(color: AppColors.error)),
                ],
                const SizedBox(height: 20),
                FilledButton(onPressed: _busy ? null : _save, child: const Text('Ustaw hasło i wejdź')),
                const SizedBox(height: 8),
                TextButton(onPressed: _busy ? null : widget.repository.signOut, child: const Text('Wyloguj się')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Hasło tymczasowe po terminie (7 dni): wejść się nie da, nowe nadaje ktoś z zespołu.
class _TemporaryExpired extends StatelessWidget {
  const _TemporaryExpired({required this.repository, this.until});

  final DevRepository repository;
  final DateTime? until;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final when = until;
    return Scaffold(
      body: Center(
        child: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Hasło tymczasowe wygasło', style: text.headlineSmall),
              const SizedBox(height: 8),
              Text(
                '${repository.email ?? 'To konto'} miało hasło tymczasowe'
                '${when == null ? '' : ' ważne do ${DateFormat('d.MM.y, HH:mm', 'pl_PL').format(when)}'}. '
                'Poproś kogoś z zespołu Table o nowe: Zespół → Pracownicy → „Nowe hasło”.',
                style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
              ),
              const SizedBox(height: 20),
              OutlinedButton(onPressed: repository.signOut, child: const Text('Wyloguj się')),
            ],
          ),
        ),
      ),
    );
  }
}

/// Grupy w górnym pasku, jak `PanelSection` w panelu.
enum DevGroup {
  restaurants('Lokale', AppIcons.storefront),
  apps('Aplikacje', AppIcons.squaresFour),
  team('Zespół', AppIcons.usersThree),
  // Statystyki całego Table (0120, 17.12.2026, prośba użytkownika).
  stats('Statystyki', AppIcons.chartBar);

  const DevGroup(this.label, this.icon);

  final String label;
  final AppIconData icon;
}

/// Zakładki w bocznym pasku. Pierwsza (na niej TableDev się otwiera) to wyszukiwarka lokali, pod nią zgłoszenia
/// ze strony Table (11.12.2026, prośba użytkownika).
enum DevTab {
  search(DevGroup.restaurants, 'Wyszukiwarka', AppIcons.search, [DevPermission.restaurants]),
  requests(DevGroup.restaurants, 'Zgłoszenia', AppIcons.envelope, [DevPermission.requests]),
  reports(DevGroup.apps, 'Błędy i problemy', AppIcons.bug, [DevPermission.reports]),
  integrations(DevGroup.apps, 'Integracje', AppIcons.robot, [DevPermission.integrations]),
  team(DevGroup.team, 'Pracownicy', AppIcons.users, [DevPermission.team, DevPermission.positions]),
  // Jak „Statystyki zespołu” w panelu (0123, 20.12.2026, prośba użytkownika).
  teamStats(DevGroup.team, 'Statystyki zespołu', AppIcons.clockUser, [DevPermission.team]),
  stats(DevGroup.stats, 'Statystyki', AppIcons.chartLineUp, [DevPermission.finances, DevPermission.stats]);

  const DevTab(this.group, this.label, this.icon, this.permissions);

  final DevGroup group;
  final String label;
  final AppIconData icon;

  /// Zakładkę widać z którymkolwiek z tych uprawnień stanowiska (0119).
  final List<DevPermission> permissions;

  bool allowedFor(Set<String>? my) => my == null || permissions.any((p) => my.contains(p.key));
}

/// Wygląd panelu restauracji (11.12.2026, prośba użytkownika: „zmień UI na to, co jest w Table”): górny pasek ze
/// stołem Table w lewym rogu, grupami (Lokale, Aplikacje) i kontem po prawej, pod nim wąski pasek boczny z zakładkami
/// grupy i liczbą czekających spraw (`dev_badges`: lokale i zamówienia Pro do sprawdzenia, nowe zgłoszenia błędów).
class DevShell extends StatefulWidget {
  const DevShell({
    super.key,
    required this.repository,
    this.initial = DevTab.search,
    this.permissions,
    this.onAccountChanged,
  });

  final DevRepository repository;
  final DevTab initial;

  /// Uprawnienia stanowiska (0119): pasek pokazuje tylko dozwolone zakładki. Null: wszystkie (testy).
  final Set<String>? permissions;

  /// Ktoś zmienił stanowisko tej osoby albo usunął ją z zespołu: TableDev czyta konto od nowa.
  final VoidCallback? onAccountChanged;

  @override
  State<DevShell> createState() => _DevShellState();
}

class _DevShellState extends State<DevShell> {
  late DevTab _tab = widget.initial;

  /// Ostatnia zakładka każdej grupy: po powrocie do grupy otwiera się ta sama.
  final _lastTab = <DevGroup, DevTab>{};
  DevBadges? _badges;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _loadBadges();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _loadBadges());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _loadBadges() async {
    try {
      final badges = await widget.repository.badges();
      if (mounted) setState(() => _badges = badges);
    } catch (_) {
      // Liczby w pasku są dodatkiem: błąd pokaże sama zakładka.
    }
    // Stanowisko mogło się zmienić (albo osoba wypadła z zespołu): co minutę razem z liczbami.
    final permissions = widget.permissions;
    if (permissions == null || widget.onAccountChanged == null) return;
    try {
      final account = await widget.repository.account();
      if (mounted && (!account.member || !setEquals(account.permissions, permissions))) widget.onAccountChanged!();
    } catch (_) {}
  }

  List<DevTab> get _tabs => [for (final t in DevTab.values) if (t.allowedFor(widget.permissions)) t];

  int _count(DevTab tab) {
    final b = _badges;
    if (b == null) return 0;
    return switch (tab) {
      DevTab.requests => b.restaurantsPending + b.proPending,
      DevTab.reports => b.reportsNew,
      _ => 0,
    };
  }

  void _open(DevTab tab) => setState(() {
    _lastTab[tab.group] = tab;
    _tab = tab;
  });

  void _openGroup(DevGroup group) => _open(_lastTab[group] ?? _tabs.firstWhere((t) => t.group == group));

  @override
  Widget build(BuildContext context) {
    final repo = widget.repository;
    final tabs = _tabs;
    if (tabs.isEmpty) return _NoTabs(repository: repo);
    // Po zmianie stanowiska otwarta zakładka może już być niedostępna.
    if (!tabs.contains(_tab)) _tab = tabs.first;
    final content = switch (_tab) {
      DevTab.search => RestaurantsScreen(repository: repo, onChanged: _loadBadges),
      DevTab.requests => SiteRequestsScreen(repository: repo, onChanged: _loadBadges),
      DevTab.reports => ReportsScreen(repository: repo, onChanged: _loadBadges),
      DevTab.integrations => IntegrationsScreen(repository: repo),
      DevTab.team => TeamScreen(repository: repo),
      DevTab.teamStats => TeamStatsScreen(repository: repo),
      DevTab.stats => TableStatsScreen(repository: repo),
    };
    return Scaffold(
      backgroundColor: PanelDepth.content,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _TopBar(
            group: _tab.group,
            groups: [for (final g in DevGroup.values) if (tabs.any((t) => t.group == g)) g],
            email: repo.email,
            dots: {for (final t in tabs) if (_count(t) > 0) t.group},
            onGroup: _openGroup,
            onSignOut: repo.signOut,
          ),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Rail(
                  tabs: [for (final t in tabs) if (t.group == _tab.group) t],
                  selected: _tab,
                  count: _count,
                  onTab: _open,
                ),
                Expanded(
                  child: ColoredBox(
                    color: PanelDepth.content,
                    child: AnimatedSwitcher(
                      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : PanelMotion.tab,
                      transitionBuilder: PanelMotion.tabTransition,
                      child: KeyedSubtree(key: ValueKey(_tab), child: content),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Kolor kropki i liczby „coś czeka”, jak kropki nowości w panelu.
const _newsColor = Color(0xFFFF5A3C);

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.group,
    required this.groups,
    required this.email,
    required this.dots,
    required this.onGroup,
    required this.onSignOut,
  });

  final DevGroup group;

  /// Grupy z co najmniej jedną zakładką dostępną dla stanowiska.
  final List<DevGroup> groups;
  final String? email;
  final Set<DevGroup> dots;
  final ValueChanged<DevGroup> onGroup;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: PanelDepth.sidebar,
        border: Border(bottom: BorderSide(color: AppColors.ring)),
      ),
      child: LayoutBuilder(
        builder: (context, box) => Stack(
          alignment: Alignment.center,
          children: [
            if (box.maxWidth >= 1100)
              Text(
                'TableDev',
                style: text.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.2,
                  color: AppColors.textDisabled,
                ),
              ),
            Row(
              children: [
                // Stół ze znaku Table na środku nad ikonami bocznego paska (68 px), jak w panelu.
                const Padding(padding: EdgeInsets.only(left: 34 - 12 - 15), child: TableMark(width: 30)),
                const SizedBox(width: 22),
                for (final g in groups)
                  _GroupTab(group: g, selected: g == group, dot: dots.contains(g), onTap: () => onGroup(g)),
                const Spacer(),
                if (email != null)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260),
                    child: Text(
                      email!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                    ),
                  ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Wyloguj się',
                  onPressed: onSignOut,
                  icon: const Glyph(AppIcons.signOut, size: 20),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Grupa w górnym pasku: sama ikona, wybrana w kolorze akcentu (duotone) z nazwą, która wysuwa się zza ikony.
class _GroupTab extends StatefulWidget {
  const _GroupTab({required this.group, required this.selected, required this.onTap, this.dot = false});

  final DevGroup group;
  final bool selected;
  final bool dot;
  final VoidCallback onTap;

  @override
  State<_GroupTab> createState() => _GroupTabState();
}

class _GroupTabState extends State<_GroupTab> {
  bool _hovered = false;

  static const _duration = Duration(milliseconds: 300);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final selected = widget.selected;
    final color = selected
        ? AppColors.accent
        : _hovered
        ? AppColors.text
        : AppColors.textMuted;
    final tab = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: PanelPress(
          scale: 0.92,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Glyph(selected ? widget.group.icon.duotone : widget.group.icon, size: 26, color: color),
                    if (widget.dot)
                      Positioned(
                        top: -1,
                        right: -2,
                        child: Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: _newsColor,
                            shape: BoxShape.circle,
                            border: Border.all(color: PanelDepth.sidebar, width: 1.5),
                          ),
                        ),
                      ),
                  ],
                ),
                ClipRect(
                  child: AnimatedAlign(
                    alignment: Alignment.centerLeft,
                    widthFactor: selected ? 1 : 0,
                    duration: _duration,
                    curve: AppMotion.easeOut,
                    child: AnimatedOpacity(
                      opacity: selected ? 1 : 0,
                      duration: selected ? _duration : const Duration(milliseconds: 120),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(
                          widget.group.label,
                          maxLines: 1,
                          softWrap: false,
                          style: text.labelLarge?.copyWith(color: AppColors.accent, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return selected ? tab : Tooltip(message: widget.group.label, child: tab);
  }
}

/// Wąski pasek boczny z zakładkami grupy: same ikony, nazwa w podpowiedzi, liczba czekających spraw w rogu.
class _Rail extends StatelessWidget {
  const _Rail({required this.tabs, required this.selected, required this.count, required this.onTab});

  final List<DevTab> tabs;
  final DevTab selected;
  final int Function(DevTab) count;
  final ValueChanged<DevTab> onTab;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 68,
      decoration: BoxDecoration(
        color: PanelDepth.sidebar,
        border: Border(right: BorderSide(color: AppColors.ring)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        children: [
          for (final t in tabs) _RailButton(tab: t, selected: t == selected, count: count(t), onTap: () => onTab(t)),
        ],
      ),
    );
  }
}

class _RailButton extends StatefulWidget {
  const _RailButton({required this.tab, required this.selected, required this.count, required this.onTap});

  final DevTab tab;
  final bool selected;
  final int count;
  final VoidCallback onTap;

  @override
  State<_RailButton> createState() => _RailButtonState();
}

class _RailButtonState extends State<_RailButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final color = selected
        ? AppColors.accent
        : _hovered
        ? AppColors.text
        : AppColors.textMuted;
    final count = widget.count;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Tooltip(
        message: count > 0 ? '${widget.tab.label} · czeka: $count' : widget.tab.label,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: PanelPress(
              scale: 0.9,
              child: SizedBox(
                width: 46,
                height: 46,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    Glyph(selected ? widget.tab.icon.duotone : widget.tab.icon, size: 30, color: color),
                    if (count > 0)
                      Positioned(
                        top: 2,
                        right: 0,
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 18),
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color: _newsColor,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: PanelDepth.sidebar, width: 1.5),
                          ),
                          child: Text(
                            count > 99 ? '99+' : '$count',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                              height: 1.3,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
