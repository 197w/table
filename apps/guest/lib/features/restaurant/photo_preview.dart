import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

/// Podgląd zdjęcia dania (08.12.2026, prośba użytkownika: „zdjęcia w menu na środku z czarnym przyciemnionym tłem,
/// kliknięcie poza zdjęcie wyłącza podgląd”; wcześniej okno od dołu z nazwą dania). Zdjęcie stoi na środku ekranu,
/// najwyżej 600 punktów (plik z panelu: 1200 × 1200 px), całe, bo starsze zdjęcia dań nie są kwadratowe.
/// Stuknięcie obok zdjęcia albo „Wstecz” zamyka podgląd, dwa palce przybliżają zdjęcie.
Future<void> showPhotoPreview(BuildContext context, {required String url, required String label}) {
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Zamknij podgląd zdjęcia',
    barrierColor: Colors.black.withValues(alpha: 0.85),
    transitionDuration: reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
    pageBuilder: (context, _, _) => PhotoPreview(url: url, label: label),
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(scale: Tween<double>(begin: 0.94, end: 1).animate(curved), child: child),
      );
    },
  );
}

/// Zdjęcie w podglądzie. Tło wokół niego nie łapie stuknięć, więc trafiają w przyciemnienie pod spodem, które
/// zamyka podgląd; samo zdjęcie je zatrzymuje.
class PhotoPreview extends StatelessWidget {
  const PhotoPreview({super.key, required this.url, required this.label});

  final String url;
  final String label;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final side = math.max(
      0.0,
      math.min(600.0, math.min(size.width - 32, size.height - padding.vertical - 32)),
    );
    return SafeArea(
      child: Center(
        child: Semantics(
          image: true,
          label: 'Zdjęcie: $label',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {},
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: side, maxHeight: side),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: InteractiveViewer(
                  maxScale: 4,
                  child: Image.network(
                    url,
                    fit: BoxFit.contain,
                    loadingBuilder: (context, child, progress) => progress == null
                        ? child
                        : SizedBox.square(
                            dimension: side,
                            child: const Center(child: CircularProgressIndicator(color: Colors.white)),
                          ),
                    errorBuilder: (_, _, _) => SizedBox.square(
                      dimension: math.min(side, 240),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Glyph(AppIcons.warning, size: 28, color: Colors.white),
                          const SizedBox(height: 8),
                          Text(
                            'Nie udało się wczytać zdjęcia',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
