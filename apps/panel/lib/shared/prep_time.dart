import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'panel_widgets.dart';

/// Czas przygotowania przy przyjmowaniu zamówienia na wynos (Zamówienia i Dostawy): 30, 45, 60 min albo własny.
/// 02.12.2026, prośba użytkownika: „dodaj przy wpisywaniu Czasu przygotowania możliwość wpisania niestandardowego
/// czasu oczekiwania i usuń 15 min”. Baza i tak przycina czas do [min]–[max] minut (`panel_takeaway_accept`).
class PrepTimePicker extends StatelessWidget {
  const PrepTimePicker({super.key, required this.minutes, required this.onChanged});

  final int minutes;
  final ValueChanged<int> onChanged;

  static const presets = [30, 45, 60];
  static const min = 5;
  static const max = 240;

  /// Wartość opcji „Inny” w [SegmentedTabs].
  static const _custom = -1;

  @override
  Widget build(BuildContext context) {
    final custom = !presets.contains(minutes);
    return SegmentedTabs<int>(
      options: [
        for (final p in presets) (p, '$p min'),
        (_custom, custom ? '$minutes min' : 'Inny'),
      ],
      selected: custom ? _custom : minutes,
      onChanged: (v) async {
        if (v != _custom) return onChanged(v);
        // Ponowne stuknięcie w wybrany własny czas też otwiera okno, żeby go zmienić.
        final picked = await askPrepMinutes(context, initial: custom ? minutes : null);
        if (picked != null) onChanged(picked);
      },
    );
  }
}

/// Okno „Własny czas przygotowania”. Null: anulowane.
Future<int?> askPrepMinutes(BuildContext context, {int? initial}) {
  return showDialog<int>(context: context, builder: (_) => _PrepMinutesDialog(initial: initial));
}

class _PrepMinutesDialog extends StatefulWidget {
  const _PrepMinutesDialog({this.initial});

  final int? initial;

  @override
  State<_PrepMinutesDialog> createState() => _PrepMinutesDialogState();
}

class _PrepMinutesDialogState extends State<_PrepMinutesDialog> {
  late final _field = TextEditingController(text: widget.initial?.toString() ?? '');
  String? _error;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _save() {
    final value = int.tryParse(_field.text.trim());
    if (value == null || value < PrepTimePicker.min || value > PrepTimePicker.max) {
      setState(() => _error = 'Wpisz od ${PrepTimePicker.min} do ${PrepTimePicker.max} minut.');
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Własny czas przygotowania'),
      content: SizedBox(
        width: 320,
        child: TextField(
          controller: _field,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
          decoration: InputDecoration(
            labelText: 'Czas przygotowania',
            hintText: 'np. 20',
            suffixText: 'min',
            helperText: 'Od ${PrepTimePicker.min} do ${PrepTimePicker.max} minut.',
            errorText: _error,
          ),
          onChanged: (_) => _error == null ? null : setState(() => _error = null),
          onSubmitted: (_) => _save(),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Anuluj')),
        FilledButton(onPressed: _save, child: const Text('Ustaw')),
      ],
    );
  }
}
