import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import 'data.dart';
import 'integrations_screen.dart';
import 'reports_screen.dart';

export 'data.dart';

/// Motyw Table na komputer: przyciski 40 px o szerokości treści (motyw z `table_core` jest na telefon,
/// z przyciskami na całą szerokość).
ThemeData devTheme() {
  final base = AppTheme.build(AppPalette.dark);
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));
  const size = Size(64, 40);
  return base.copyWith(
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: size, shape: shape).merge(base.filledButtonTheme.style),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: size, shape: shape).merge(base.outlinedButtonTheme.style),
    ),
  );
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

/// Bez sesji logowanie, z sesją sprawdzenie, czy konto jest w zespole (`dev_me`).
class _AuthGate extends StatefulWidget {
  const _AuthGate({required this.repository});

  final DevRepository repository;

  @override
  State<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<_AuthGate> {
  StreamSubscription<Object?>? _auth;
  late bool _signedIn = widget.repository.signedIn;
  Future<bool>? _dev;

  @override
  void initState() {
    super.initState();
    if (_signedIn) _dev = widget.repository.isDev();
    _auth = widget.repository.authChanges.listen((_) {
      final now = widget.repository.signedIn;
      if (now == _signedIn) return;
      setState(() {
        _signedIn = now;
        _dev = now ? widget.repository.isDev() : null;
      });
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
    return FutureBuilder<bool>(
      future: _dev,
      builder: (context, snap) {
        if (snap.hasError) {
          return Scaffold(
            body: ErrorView(error: snap.error!, onRetry: () => setState(() => _dev = repo.isDev())),
          );
        }
        if (!snap.hasData) return const Scaffold(body: LoadingView());
        if (snap.data != true) return _NoAccess(repository: repo);
        return DevShell(repository: repo);
      },
    );
  }
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.repository});

  final DevRepository repository;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      showMessage(context, 'Wpisz e-mail i hasło.');
      return;
    }
    setState(() => _busy = true);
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
                    Glyph(AppIcons.bug.duotone, size: 32, color: AppColors.accent),
                    const SizedBox(width: 12),
                    Text('TableDev', style: text.headlineMedium),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Zgłoszenia błędów i problemów z aplikacji Table. Tylko dla zespołu Table.',
                  style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                ),
                const SizedBox(height: 24),
                TextField(
                  controller: _email,
                  autofillHints: const [AutofillHints.email],
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: 'E-mail'),
                  onSubmitted: (_) => _signIn(),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _password,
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
                '${repository.email ?? 'Konto'} nie jest w zespole Table. Dostęp daje wpis w tabeli '
                'private.table_devs w Supabase.',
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

enum DevSection { reports, integrations }

/// Pasek po lewej (Zgłoszenia, Integracje, konto) i wybrana część.
class DevShell extends StatefulWidget {
  const DevShell({super.key, required this.repository, this.initial = DevSection.reports});

  final DevRepository repository;
  final DevSection initial;

  @override
  State<DevShell> createState() => _DevShellState();
}

class _DevShellState extends State<DevShell> {
  late DevSection _section = widget.initial;
  ReportCounts? _counts;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _loadCounts();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _loadCounts());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _loadCounts() async {
    try {
      final counts = await widget.repository.counts();
      if (mounted) setState(() => _counts = counts);
    } catch (_) {
      // Liczby w pasku są dodatkiem: błąd pokaże lista zgłoszeń.
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final counts = _counts;
    Widget item(DevSection section, AppIconData icon, String label, {int? badge}) {
      final selected = _section == section;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: Material(
          color: selected ? AppColors.accentTint : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _section = section),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Glyph(selected ? icon.duotone : icon, size: 20, color: selected ? AppColors.accent : AppColors.textMuted),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      label,
                      style: text.labelLarge?.copyWith(color: selected ? AppColors.text : AppColors.textMuted),
                    ),
                  ),
                  if (badge != null && badge > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(color: AppColors.accentFill, borderRadius: BorderRadius.circular(10)),
                      child: Text('$badge', style: text.labelSmall?.copyWith(color: AppColors.onAccent)),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: 232,
            decoration: BoxDecoration(
              color: AppColors.surface,
              border: Border(right: BorderSide(color: AppColors.ring)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
                  child: Row(
                    children: [
                      Glyph(AppIcons.bug.duotone, size: 24, color: AppColors.accent),
                      const SizedBox(width: 10),
                      Text('TableDev', style: text.titleLarge),
                    ],
                  ),
                ),
                item(DevSection.reports, AppIcons.bug, 'Zgłoszenia', badge: counts?.open),
                item(DevSection.integrations, AppIcons.robot, 'Integracje'),
                const Spacer(),
                if (counts != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
                    child: Text(
                      'Nowe: ${counts.open} · W toku: ${counts.inProgress}\nBłędy aplikacji w 24 h: ${counts.errorsToday}',
                      style: text.bodySmall?.copyWith(color: AppColors.textMuted, height: 1.5),
                    ),
                  ),
                Divider(height: 1, color: AppColors.ring),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 12, 10, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.repository.email ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Wyloguj się',
                        onPressed: widget.repository.signOut,
                        icon: const Glyph(AppIcons.signOut, size: 18),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: switch (_section) {
              DevSection.reports => ReportsScreen(repository: widget.repository, onChanged: _loadCounts),
              DevSection.integrations => IntegrationsScreen(repository: widget.repository),
            },
          ),
        ],
      ),
    );
  }
}
