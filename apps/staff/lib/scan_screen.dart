import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:table_core/table_core.dart';

import 'data.dart';

/// Aparat skanujący kod QR z panelu restauracji (tryb obsługi). Po skanie baza zaczyna
/// zmianę i odblokowuje panel. Zwraca wynik skanu albo null, gdy pracownik się wycofał.
class ScanScreen extends ConsumerStatefulWidget {
  const ScanScreen({super.key});

  @override
  ConsumerState<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends ConsumerState<ScanScreen> {
  final _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.qrCode],
  );
  bool _busy = false;
  String? _problem;

  /// Kod odczytany i przyjęty: ekran się zamyka, kolejne klatki już nic nie robią.
  bool _done = false;

  /// Ostatnio odrzucony kod i chwila odrzucenia. Dopóki stoi w kadrze, pytamy o niego bazę najwyżej co [_retryAfter].
  String? _rejected;
  DateTime? _rejectedAt;
  static const _retryAfter = Duration(seconds: 3);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Aparat iPhone'a zgłasza ten sam kod z każdą klatką obrazu (`DetectionSpeed.noDuplicates` działa tylko na
  /// Androidzie). Do 21.12.2026 blokada znikała zaraz po odczycie, więc następne klatki skanowały jeszcze raz w trakcie
  /// zamykania ekranu i kolejne `pop` zamykały okno „Zmiana rozpoczęta” i ekran główny: zostawał czarny ekran. Teraz po
  /// udanym odczycie nic więcej się nie dzieje, a ekran zamyka tylko siebie.
  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_busy || _done || !mounted) return;
    String? code;
    for (final b in capture.barcodes) {
      final value = b.rawValue;
      if (value != null && value.startsWith('table-praca:')) code = value;
    }
    if (code == null) {
      const problem = 'To nie jest kod z panelu Table.';
      if (_problem != problem) setState(() => _problem = problem);
      return;
    }
    final rejectedAt = _rejectedAt;
    if (code == _rejected && rejectedAt != null && DateTime.now().difference(rejectedAt) < _retryAfter) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final result = await ref.read(staffRepositoryProvider).scan(code);
      _done = true;
      if (!mounted) return;
      if (ModalRoute.of(context)?.isCurrent ?? false) {
        Navigator.pop(context, result);
      } else {
        // Ktoś wyszedł „Wstecz” w trakcie odczytu: zmiana i tak się zaczęła, więc odświeżamy ją na ekranie głównym.
        ref
          ..invalidate(jobsProvider)
          ..invalidate(shiftsProvider);
      }
    } catch (e) {
      _rejected = code;
      _rejectedAt = DateTime.now();
      if (mounted) {
        setState(() {
          _busy = false;
          _problem = errorText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        leading: glassLeading(context),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Zeskanuj kod'),
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Brak dostępu do aparatu. Zezwól na aparat w ustawieniach telefonu.',
                  textAlign: TextAlign.center,
                  style: text.titleMedium?.copyWith(color: Colors.white),
                ),
              ),
            ),
          ),
          // Ramka pokazuje, gdzie ustawić kod.
          Center(
            child: ExcludeSemantics(
              child: Container(
              width: 260,
              height: 260,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: AppPalette.dark.accent, width: 4),
              ),
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 40,
            // Komunikat z ikoną (problem to nie tylko czerwony kolor). Czytnik ekranu ogłasza każdą zmianę.
            child: Semantics(
              liveRegion: true,
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.75),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    if (_busy)
                      const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                      )
                    else
                      Glyph(
                        _problem == null ? AppIcons.qrCode : AppIcons.warning,
                        size: 22,
                        color: _problem == null ? Colors.white : const Color(0xFFFF8A8A),
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _busy
                            ? 'Zaczynam zmianę…'
                            : _problem ?? 'Skieruj aparat na kod QR na ekranie „Zaloguj się do pracy” w lokalu.',
                        style: text.titleMedium?.copyWith(
                          color: _problem == null || _busy ? Colors.white : const Color(0xFFFF8A8A),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
