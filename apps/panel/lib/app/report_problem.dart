import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../shared/side_panel.dart' show PanelCheck;

/// Cały panel pod powiadomieniami: z niego robi się zrzut ekranu do zgłoszenia ([ReportProblemDialog]).
final panelScreenKey = GlobalKey(debugLabel: 'panel-zrzut');

/// Zrzut panelu jako PNG (bez okna zgłoszenia, bo robi się przed jego otwarciem). Najwyżej 4,5 MB, bo zasobnik
/// `app-reports` przyjmuje do 5 MB; większy robi się jeszcze raz w mniejszej skali. Null: nie udało się.
Future<Uint8List?> capturePanelScreen() async {
  final boundary = panelScreenKey.currentContext?.findRenderObject();
  if (boundary is! RenderRepaintBoundary) return null;
  for (final ratio in const [1.0, 0.7, 0.5]) {
    try {
      final image = await boundary.toImage(pixelRatio: ratio);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (data == null) return null;
      if (data.lengthInBytes <= 4500000) return data.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }
  return null;
}

/// „Zgłoś problem” w górnym pasku panelu (10.12.2026, prośba użytkownika: zgłaszanie błędów jak w aplikacjach
/// mobilnych, a zgłoszenia trafiają do TableDev). Opis, rodzaj, zrzut ekranu i dziennik zdarzeń do wyboru.
class ReportProblemDialog extends StatefulWidget {
  const ReportProblemDialog({super.key, this.screenshot});

  final Uint8List? screenshot;

  /// Najpierw zrzut ekranu (zanim okno go zasłoni), potem okno.
  static Future<void> open(BuildContext context) async {
    final shot = await capturePanelScreen();
    if (!context.mounted) return;
    await showDialog<void>(context: context, builder: (_) => ReportProblemDialog(screenshot: shot));
  }

  @override
  State<ReportProblemDialog> createState() => _ReportProblemDialogState();
}

enum _Topic {
  bug('Błąd', 'Coś się zepsuło albo pokazało komunikat o błędzie.'),
  wrong('Działa inaczej', 'Coś działa, ale nie tak, jak powinno.'),
  idea('Pomysł', 'Brakuje czegoś albo można to zrobić lepiej.');

  const _Topic(this.label, this.hint);

  final String label;
  final String hint;
}

class _ReportProblemDialogState extends State<ReportProblemDialog> {
  final _message = TextEditingController();
  _Topic _topic = _Topic.bug;
  late bool _withShot = widget.screenshot != null;
  bool _withLog = true;
  bool _sending = false;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final message = _message.text.trim();
    if (message.length < 10) {
      showMessage(context, 'Opisz problem w co najmniej 10 znakach.');
      return;
    }
    setState(() => _sending = true);
    try {
      final id = await AppReporter.reportUser(
        message: message,
        screenshot: _withShot ? widget.screenshot : null,
        includeLog: _withLog,
        extra: {'topic': _topic.name},
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      showMessage(context, 'Zgłoszenie #$id trafiło do zespołu Table. Dziękujemy.', tone: ToastTone.success);
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final shot = widget.screenshot;
    Widget check(bool value, ValueChanged<bool> onChanged, String title, String subtitle) => InkWell(
      onTap: _sending ? null : () => onChanged(!value),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: PanelCheck(value: value, onChanged: _sending ? null : (v) => onChanged(v ?? false)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: text.labelLarge),
                  const SizedBox(height: 2),
                  Text(subtitle, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return AlertDialog(
      title: const Text('Zgłoś problem'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Zgłoszenie trafi do zespołu Table. Opisz, co robiłeś tuż przed problemem i co zobaczyłeś.',
                style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in _Topic.values)
                    ChoiceChip(
                      label: Text(t.label),
                      selected: _topic == t,
                      onSelected: _sending ? null : (_) => setState(() => _topic = t),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(_topic.hint, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
              const SizedBox(height: 14),
              TextField(
                controller: _message,
                autofocus: true,
                enabled: !_sending,
                minLines: 5,
                maxLines: 10,
                maxLength: 4000,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Opis',
                  hintText: 'Np. po kliknięciu „Przyjmij” w Dostawach zamówienie zniknęło, a kuchnia go nie dostała.',
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 8),
              if (shot != null) ...[
                check(
                  _withShot,
                  (v) => setState(() => _withShot = v),
                  'Dołącz zrzut ekranu',
                  'Panel tak, jak wyglądał przed otwarciem tego okna. Może zawierać dane gości: odznacz, jeśli nie '
                      'chcesz go wysyłać.',
                ),
                if (_withShot)
                  Padding(
                    padding: const EdgeInsets.only(left: 30, bottom: 6),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        constraints: BoxConstraints(maxHeight: math.min(180, MediaQuery.sizeOf(context).height / 5)),
                        decoration: BoxDecoration(border: Border.all(color: AppColors.ring)),
                        child: Image.memory(shot, fit: BoxFit.contain, alignment: Alignment.centerLeft),
                      ),
                    ),
                  ),
              ],
              check(
                _withLog,
                (v) => setState(() => _withLog = v),
                'Dołącz dziennik zdarzeń',
                'Ostatnie ${AppLog.capacity} kroków w panelu (otwarte zakładki, błędy), bez danych gości.',
              ),
              const SizedBox(height: 8),
              Text(
                'Zawsze dołączamy wersję panelu, system komputera, lokal, zalogowanego pracownika i otwartą zakładkę.',
                style: text.bodySmall?.copyWith(color: AppColors.textMuted),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _sending ? null : () => Navigator.of(context).pop(), child: const Text('Anuluj')),
        FilledButton.icon(
          onPressed: _sending ? null : _send,
          icon: _sending
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Glyph(AppIcons.send, size: 16),
          label: const Text('Wyślij zgłoszenie'),
        ),
      ],
    );
  }
}
