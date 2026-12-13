import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/models.dart';

/// Zapis na listę oczekujących: między którymi godzinami gość może przyjść i notatka dla lokalu.
typedef WaitlistRequest = ({String from, String to, String note});

/// Okno „Lista oczekujących”. [opens] i [closes]: godziny otwarcia tego dnia. Null: zamknięte bez zapisu albo lokal
/// jest otwarty krócej niż pół godziny.
Future<WaitlistRequest?> showWaitlistSheet(
  BuildContext context, {
  required DateTime day,
  required int party,
  required String opens,
  required String closes,
}) async {
  final times = halfHours(opens, closes);
  if (times.length < 2) return null;
  return showTableSheet<WaitlistRequest>(
    context: context,
    builder: (_) => _WaitlistSheet(day: day, party: party, times: times),
  );
}

class _WaitlistSheet extends StatefulWidget {
  const _WaitlistSheet({required this.day, required this.party, required this.times});

  final DateTime day;
  final int party;

  /// Co pół godziny od otwarcia do zamknięcia, np. „12:00”…„22:00”.
  final List<String> times;

  @override
  State<_WaitlistSheet> createState() => _WaitlistSheetState();
}

class _WaitlistSheetState extends State<_WaitlistSheet> {
  late var _from = widget.times.first;
  late var _to = widget.times.last;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  static TimeOfDay _time(String hm) {
    final p = hm.split(':');
    return TimeOfDay(hour: int.parse(p[0]), minute: int.parse(p[1]));
  }

  static String _text(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  /// Godzina z kółek w granicach otwarcia (13.12.2026, prośba użytkownika: rozwijana lista godzin była na Androidzie
  /// na całą wysokość ekranu). „Do” zawsze później niż „Od”.
  Future<void> _pick({required bool from}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final times = widget.times;
    final picked = await showTimeWheel(
      context,
      initial: _time(from ? _from : _to),
      minuteStep: 30,
      min: _time(from ? times.first : times[times.indexOf(_from) + 1]),
      max: _time(from ? times[times.length - 2] : times.last),
      title: from ? 'Od' : 'Do',
    );
    if (picked == null || !mounted) return;
    final value = _text(picked);
    if (!times.contains(value)) return;
    setState(() {
      if (from) {
        _from = value;
        if (times.indexOf(_to) <= times.indexOf(_from)) _to = times[times.indexOf(_from) + 1];
      } else {
        _to = value;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom + MediaQuery.viewPaddingOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Lista oczekujących', style: text.titleLarge),
          const SizedBox(height: 4),
          Text(
            '${Fmt.capitalize(Fmt.dayLong(widget.day))} · ${Fmt.people(widget.party)}',
            style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: _TimeField(label: 'Od', value: _from, onTap: () => _pick(from: true))),
              const SizedBox(width: 12),
              Expanded(child: _TimeField(label: 'Do', value: _to, onTap: () => _pick(from: false))),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _note,
            maxLength: 300,
            decoration: const InputDecoration(labelText: 'Notatka dla lokalu', hintText: 'Na przykład możemy przy barze'),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () => Navigator.pop(context, (from: _from, to: _to, note: _note.text)),
            child: const Text('Zapisz się'),
          ),
        ],
      ),
    );
  }
}

/// Pole z godziną: wygląda jak pola tekstowe obok, stuknięcie otwiera wybór godziny.
class _TimeField extends StatelessWidget {
  const _TimeField({required this.label, required this.value, required this.onTap});

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      label: '$label godziny $value, zmień',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            suffixIcon: Padding(
              padding: const EdgeInsets.all(14),
              child: Glyph(AppIcons.clock, size: 20, color: AppColors.textMuted),
            ),
          ),
          child: Text(value, style: text.bodyLarge?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        ),
      ),
    );
  }
}
