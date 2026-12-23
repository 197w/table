import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

/// Prawdziwy pełny ekran na Windowsie (22.12.2026, zgłoszenie: „automatyczne uruchamianie w pełnym ekranie nie działa
/// poprawnie, to nie jest tak zwany fullscreen”). `window_manager` 0.5.2 przy zmaksymalizowanym oknie zostawia pasek
/// tytułu, okno wystaje poza ekran o ramkę, a pod spodem widać pasek zadań. Tutaj okno traci pasek tytułu i ramkę
/// i zajmuje dokładnie cały monitor, na którym stoi, a wyjście przywraca je zmaksymalizowane.
///
/// Wywołania idą z osobnego izolatu: zmiana rozmiaru okna czeka na odpowiedź wątku okna, a ten na nową klatkę
/// Fluttera, więc wątek panelu musi być w tym czasie wolny.
abstract final class WindowsFullscreen {
  /// Styl i położenie okna sprzed pełnego ekranu. Null: okno nie jest na pełnym ekranie.
  static WindowBefore? _before;

  /// Poprzednia zmiana: szybkie włączenie i wyłączenie wykonują się po kolei.
  static Future<void> _last = Future.value();

  static Future<void> enter(int window) => _queue(() async {
    if (_before != null) return;
    _before = await _enter(window);
  });

  static Future<void> leave(int window) => _queue(() async {
    final before = _before;
    if (before == null) return;
    _before = null;
    await _leave(window, before);
  });

  static Future<void> _queue(Future<void> Function() change) =>
      _last = _last.then((_) => change(), onError: (_) => change());

  // Osobne funkcje, żeby do izolatu trafiły tylko liczby.
  static Future<WindowBefore?> _enter(int window) => Isolate.run(() => _User32().enter(window));
  static Future<void> _leave(int window, WindowBefore before) => Isolate.run(() => _User32().leave(window, before));
}

/// [placement] to bajty struktury WINDOWPLACEMENT.
typedef WindowBefore = ({int style, List<int> placement});

final class _Rect extends Struct {
  @Int32()
  external int left;
  @Int32()
  external int top;
  @Int32()
  external int right;
  @Int32()
  external int bottom;
}

final class _MonitorInfo extends Struct {
  @Uint32()
  external int size;
  external _Rect monitor;
  external _Rect work;
  @Uint32()
  external int flags;
}

class _User32 {
  final _lib = DynamicLibrary.open('user32.dll');

  late final _getLong = _lib.lookupFunction<IntPtr Function(IntPtr, Int32), int Function(int, int)>(
    'GetWindowLongPtrW',
  );
  late final _setLong = _lib.lookupFunction<IntPtr Function(IntPtr, Int32, IntPtr), int Function(int, int, int)>(
    'SetWindowLongPtrW',
  );
  late final _getPlacement = _lib.lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>), int Function(int, Pointer<Uint8>)>(
    'GetWindowPlacement',
  );
  late final _setPlacement = _lib.lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>), int Function(int, Pointer<Uint8>)>(
    'SetWindowPlacement',
  );
  late final _monitorFromWindow = _lib.lookupFunction<IntPtr Function(IntPtr, Uint32), int Function(int, int)>(
    'MonitorFromWindow',
  );
  late final _monitorInfo = _lib.lookupFunction<
    Int32 Function(IntPtr, Pointer<_MonitorInfo>),
    int Function(int, Pointer<_MonitorInfo>)
  >('GetMonitorInfoW');
  late final _setPos = _lib.lookupFunction<
    Int32 Function(IntPtr, IntPtr, Int32, Int32, Int32, Int32, Uint32),
    int Function(int, int, int, int, int, int, int)
  >('SetWindowPos');

  static const _styleIndex = -16;

  /// Pasek tytułu, menu okna, ramka do zmiany rozmiaru oraz przyciski minimalizacji i maksymalizacji.
  static const _overlapped = 0x00CF0000;

  /// Okno zmaksymalizowane. Bez tej flagi Windows nie trzyma się obszaru roboczego (bez paska zadań).
  static const _maximized = 0x01000000;

  static const _frameChanged = 0x0020;
  static const _noOwnerOrder = 0x0200;
  static const _noOrder = 0x0004;
  static const _noMove = 0x0002;
  static const _noSize = 0x0001;

  static const _nearestMonitor = 2;

  /// WINDOWPLACEMENT: 44 bajty, `showCmd` od 8. bajtu.
  static const _placementSize = 44;
  static const _showMaximized = 3;

  WindowBefore? enter(int window) {
    final placement = calloc<Uint8>(_placementSize);
    final info = calloc<_MonitorInfo>();
    try {
      placement.cast<Uint32>().value = _placementSize;
      info.ref.size = sizeOf<_MonitorInfo>();
      if (_getPlacement(window, placement) == 0) return null;
      if (_monitorInfo(_monitorFromWindow(window, _nearestMonitor), info) == 0) return null;
      final style = _getLong(window, _styleIndex);
      final screen = info.ref.monitor;
      _setLong(window, _styleIndex, style & ~(_overlapped | _maximized));
      _setPos(
        window,
        0,
        screen.left,
        screen.top,
        screen.right - screen.left,
        screen.bottom - screen.top,
        _noOwnerOrder | _frameChanged,
      );
      return (style: style, placement: List.of(placement.asTypedList(_placementSize)));
    } finally {
      calloc
        ..free(placement)
        ..free(info);
    }
  }

  void leave(int window, WindowBefore before) {
    final placement = calloc<Uint8>(_placementSize);
    try {
      placement.asTypedList(_placementSize).setAll(0, before.placement);
      // Panel poza pełnym ekranem jest zawsze na całe okno, także gdy wystartował od razu na pełnym ekranie.
      placement.cast<Uint32>()[2] = _showMaximized;
      final now = _getLong(window, _styleIndex);
      _setLong(window, _styleIndex, now | _overlapped);
      _setPlacement(window, placement);
      _setPos(window, 0, 0, 0, 0, 0, _noMove | _noSize | _noOrder | _noOwnerOrder | _frameChanged);
    } finally {
      calloc.free(placement);
    }
  }
}
