import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_glass/table_glass.dart';

import 'option_sheet.dart';
import 'theme.dart';

/// Wybór godziny jak w iOS: przewijane kółka godzin i minut z podświetlonym pasem pośrodku.
/// Kółka się zapętlają, kręci się je myszą, palcem albo kółkiem myszy, a stuknięcie w liczbę ją wybiera.
/// [allowEndOfDay] dodaje godzinę 24 (24:00, koniec dnia, np. zamknięcie o północy); przy niej minuty to tylko 00.
/// [min] i [max] ograniczają wybór (np. do godzin otwarcia, `max` 24:00 to koniec dnia): kółka pokazują wtedy tylko
/// te godziny.
///
/// iPhone (od 13.12.2026, prośba użytkownika: „na iPhone spróbujmy zastąpić ją oryginalnym wyborem godzin, który daje
/// Apple”): systemowy `UIDatePicker` w systemowym oknie od dołu, przez wtyczkę `table_glass` (bez widoku platformy).
/// Gdy go nie ma (iOS starszy niż 16), zostają kółka Fluttera. Android: kółka w oknie od dołu, komputer: okno.
/// Zwraca null po anulowaniu, a 24:00 jako `TimeOfDay(hour: 24, minute: 0)`.
Future<TimeOfDay?> showTimeWheel(
  BuildContext context, {
  required TimeOfDay initial,
  int minuteStep = 5,
  bool allowEndOfDay = false,
  TimeOfDay? min,
  TimeOfDay? max,
  String? title,
}) async {
  final phone = MediaQuery.sizeOf(context).width < 600;
  // Granice na kroku minut, żeby kółka miały dokładnie te wartości.
  final lo = min == null ? 0 : (_minutesOf(min) / minuteStep).ceil() * minuteStep;
  final hi = max == null
      ? (allowEndOfDay ? _endOfDay : _endOfDay - 1)
      : _minutesOf(max) ~/ minuteStep * minuteStep;
  if (hi < lo) return null;
  final start = _minutesOf(initial).clamp(lo, hi);

  if (phone && defaultTargetPlatform == TargetPlatform.iOS) {
    final native = await TableGlass.pickTime(
      initial: start,
      min: lo,
      max: hi,
      step: minuteStep,
      title: title,
      dark: AppColors.palette.brightness == Brightness.dark,
      color: AppColors.accent,
    );
    if (native.available) return native.minutes == null ? null : _timeOf(native.minutes!);
    if (!context.mounted) return null;
  }

  final picker = _TimeWheel(
    initial: start,
    min: lo,
    max: hi,
    limited: min != null || max != null,
    minuteStep: minuteStep,
    title: title,
  );
  // Telefon: to samo okno od dołu co reszta okien w aplikacjach ([showTableSheet]).
  if (phone) return showTableSheet<TimeOfDay>(context: context, builder: (_) => picker);
  return showDialog<TimeOfDay>(
    context: context,
    builder: (_) => Dialog(child: SizedBox(width: 320, child: picker)),
  );
}

const _endOfDay = 24 * 60;

int _minutesOf(TimeOfDay t) => t.hour * 60 + t.minute;

TimeOfDay _timeOf(int minutes) => TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);

class _TimeWheel extends StatefulWidget {
  const _TimeWheel({
    required this.initial,
    required this.min,
    required this.max,
    required this.limited,
    required this.minuteStep,
    this.title,
  });

  /// Minuty od północy, w granicach [min]–[max] (1440 to 24:00).
  final int initial;
  final int min;
  final int max;

  /// Kółko godzin od pierwszej do ostatniej, bez zapętlania.
  final bool limited;
  final int minuteStep;
  final String? title;

  @override
  State<_TimeWheel> createState() => _TimeWheelState();
}

class _TimeWheelState extends State<_TimeWheel> {
  static const _itemExtent = 40.0;

  late final List<int> _hours = [for (var h = widget.min ~/ 60; h <= widget.max ~/ 60; h++) h];
  late final List<int> _minutes = <int>{
    for (var m = 0; m < 60; m += widget.minuteStep) m,
    widget.initial % 60,
  }.toList()..sort();

  late int _hour = widget.initial ~/ 60;
  late int _minute = widget.initial % 60;

  /// Wybrana godzina w granicach (kółka na chwilę mogą stać poza nimi, np. 24:30).
  int get _value => (_hour * 60 + _minute).clamp(widget.min, widget.max);

  bool get _loopHours => !widget.limited;

  /// Dwie wartości (00 i 30) zapętlone wyglądałyby jak cztery różne.
  bool get _loopMinutes => _minutes.length > 4;

  late final _hourWheel = FixedExtentScrollController(initialItem: _hours.indexOf(_hour));
  late final _minuteWheel = FixedExtentScrollController(initialItem: _minutes.indexOf(_minute));

  @override
  void dispose() {
    _hourWheel.dispose();
    _minuteWheel.dispose();
    super.dispose();
  }

  String _two(int v) => v.toString().padLeft(2, '0');

  /// Przewija kółko do wartości o indeksie [target], a zapętlone ([loop]) najkrótszą drogą.
  void _scrollTo(FixedExtentScrollController controller, int length, int target, {required bool loop}) {
    final current = controller.selectedItem;
    var delta = target - current;
    if (loop) {
      delta %= length;
      if (delta > length / 2) delta -= length;
    }
    if (delta == 0) return;
    controller.animateToItem(
      current + delta,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  /// Godzina poza granicami (24:30, przed otwarciem) wraca do najbliższej dozwolonej, jak niedostępna data
  /// w kalendarzu iOS.
  void _fixRange() {
    final value = _value;
    if (value == _hour * 60 + _minute) return;
    final hour = _hours.indexOf(value ~/ 60);
    final minute = _minutes.indexOf(value % 60);
    if (hour >= 0) _scrollTo(_hourWheel, _hours.length, hour, loop: _loopHours);
    if (minute >= 0) _scrollTo(_minuteWheel, _minutes.length, minute, loop: _loopMinutes);
  }

  Widget _wheel({
    required FixedExtentScrollController controller,
    required List<int> values,
    required ValueChanged<int> onChanged,
    required bool loop,
    bool Function(int value)? disabled,
  }) {
    final text = Theme.of(context).textTheme;
    final children = [
      for (final (i, v) in values.indexed)
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _scrollTo(controller, values.length, i, loop: loop),
          child: Center(
            child: Text(
              _two(v),
              style: text.headlineSmall?.copyWith(
                fontWeight: FontWeight.w500,
                color: disabled?.call(v) == true ? AppColors.textDisabled : AppColors.text,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
    ];
    return SizedBox(
      width: 76,
      child: NotificationListener<ScrollEndNotification>(
        onNotification: (_) {
          _fixRange();
          return false;
        },
        child: ScrollConfiguration(
          // Na komputerze kółko da się też przeciągnąć myszą, jak palcem na telefonie.
          behavior: ScrollConfiguration.of(context).copyWith(
            dragDevices: {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.trackpad},
            scrollbars: false,
          ),
          child: ListWheelScrollView.useDelegate(
            controller: controller,
            itemExtent: _itemExtent,
            diameterRatio: 1.25,
            perspective: 0.004,
            overAndUnderCenterOpacity: 0.35,
            physics: const FixedExtentScrollPhysics(),
            onSelectedItemChanged: (i) => onChanged(values[i % values.length]),
            childDelegate: loop
                ? ListWheelChildLoopingListDelegate(children: children)
                : ListWheelChildListDelegate(children: children),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final value = _value;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Jak w iOS: Anuluj po lewej, Gotowe po prawej, na środku wybrana godzina.
          Row(
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                style: TextButton.styleFrom(foregroundColor: AppColors.textMuted, minimumSize: const Size(0, 44)),
                child: const Text('Anuluj'),
              ),
              Expanded(
                child: Column(
                  children: [
                    if (widget.title != null)
                      Text(widget.title!, style: text.labelMedium?.copyWith(color: AppColors.textMuted)),
                    Text(
                      '${_two(value ~/ 60)}:${_two(value % 60)}',
                      textAlign: TextAlign.center,
                      style: text.titleLarge?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, _timeOf(value)),
                style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
                child: const Text('Gotowe', style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: _itemExtent * 5,
            child: Stack(
              alignment: Alignment.center,
              children: [
                // Pas wybranej godziny pod środkowym wierszem.
                Container(
                  height: _itemExtent,
                  margin: const EdgeInsets.symmetric(horizontal: 24),
                  decoration: BoxDecoration(
                    // Na ciemnej karcie okna `surfaceRaised` był niewidoczny.
                    color: AppColors.text.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _wheel(
                      controller: _hourWheel,
                      values: _hours,
                      loop: _loopHours,
                      onChanged: (v) => setState(() => _hour = v),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(':', style: text.headlineSmall?.copyWith(color: AppColors.textMuted)),
                    ),
                    _wheel(
                      controller: _minuteWheel,
                      values: _minutes,
                      loop: _loopMinutes,
                      onChanged: (v) => setState(() => _minute = v),
                      disabled: (v) => _hour * 60 + v < widget.min || _hour * 60 + v > widget.max,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
