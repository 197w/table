import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/app/updater.dart';

import 'app.dart' show devTheme;

/// Instalator TableDev na Windowsie (21.12.2026, prośba użytkownika: instalator z linkiem do pobrania i aktualizacją
/// jak w panelu). Zainstalowany TableDev leży w `%LOCALAPPDATA%\Programs\TableDev`, wydania w `panel-releases/tabledev`
/// (workflow „Wydanie TableDev na Windows”). Uruchomiony z folderu projektu nigdy się sam nie podmienia.
const tableDevUpdater = WindowsAppUpdater(
  installFolder: 'TableDev',
  releasesFolder: 'tabledev',
  setupName: 'TableDevSetup',
);

/// Pobiera instalator i uruchamia go; na końcu zamyka TableDev (`WindowsAppUpdater.install`).
typedef ReleaseInstaller = Future<void> Function(PanelRelease release, {void Function(double progress)? onProgress});

/// Ekran aktualizacji przy starcie, zanim ktoś się zaloguje: pobiera nową wersję, a instalator ją uruchamia.
/// Gdy się nie uda: „Spróbuj ponownie” albo „Uruchom bez aktualizacji”.
class UpdatingApp extends StatefulWidget {
  const UpdatingApp({super.key, required this.release, required this.onSkip, this.install});

  final PanelRelease release;
  final VoidCallback onSkip;

  /// Do testów; domyślnie [tableDevUpdater].
  final ReleaseInstaller? install;

  @override
  State<UpdatingApp> createState() => _UpdatingAppState();
}

class _UpdatingAppState extends State<UpdatingApp> {
  double? _progress;
  String? _error;

  @override
  void initState() {
    super.initState();
    _install();
  }

  Future<void> _install() async {
    setState(() {
      _error = null;
      _progress = null;
    });
    try {
      await (widget.install ?? tableDevUpdater.install)(
        widget.release,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'TableDev',
    debugShowCheckedModeBanner: false,
    theme: devTheme(),
    home: Builder(
      builder: (context) {
        final text = Theme.of(context).textTheme;
        return Scaffold(
          body: Center(
            child: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _error == null
                        ? 'Aktualizuję TableDev do wersji ${widget.release.version}'
                        : 'Aktualizacja się nie udała',
                    style: text.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _error ?? 'To potrwa chwilę. TableDev uruchomi się sam, gdy skończy.',
                    style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                  ),
                  if (_error == null && widget.release.notes.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(widget.release.notes, style: text.bodyMedium),
                  ],
                  const SizedBox(height: 20),
                  if (_error == null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: _progress,
                        minHeight: 6,
                        color: PanelPalette.dark.accentFill,
                        backgroundColor: PanelPalette.dark.surfaceRaised,
                      ),
                    )
                  else
                    // Przy większej czcionce przyciski schodzą do drugiej linii zamiast wychodzić poza okno.
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        TextButton(onPressed: widget.onSkip, child: const Text('Uruchom bez aktualizacji')),
                        FilledButton(onPressed: _install, child: const Text('Spróbuj ponownie')),
                      ],
                    ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}
