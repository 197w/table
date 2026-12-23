import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'windows_fullscreen.dart';

/// Panel na komputerze (Windows, macOS). Fałsz: pełny panel na tablecie w Table for employees.
bool get panelOnDesktop => !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

/// Pełny ekran: na komputerze okno (Windows bez paska tytułu i paska zadań, [WindowsFullscreen]), na tablecie ukryte
/// paski systemu. Poza pełnym ekranem panel na komputerze jest na całe okno.
Future<void> setPanelFullscreen(bool value) async {
  try {
    if (panelOnDesktop && Platform.isWindows) {
      final window = await windowManager.getId();
      if (value) return await WindowsFullscreen.enter(window);
      await WindowsFullscreen.leave(window);
      await windowManager.maximize();
    } else if (panelOnDesktop) {
      await windowManager.setFullScreen(value);
      if (!value) await windowManager.maximize();
    } else {
      await SystemChrome.setEnabledSystemUIMode(value ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
    }
  } catch (_) {
    // Bez trybu pełnoekranowego zostaje samo ukrycie menu.
  }
}

/// Pokazuje okno przy starcie: na całe okno (z paskiem tytułu i paskiem zadań) albo na pełnym ekranie, gdy tak
/// ustawiono na tym komputerze.
Future<void> openPanelWindow({required bool fullscreen}) async {
  if (fullscreen) {
    // Najpierw pełny ekran, potem pokazanie: bez mignięcia małego okna.
    if (Platform.isWindows) await setPanelFullscreen(true);
    await windowManager.show();
    if (!Platform.isWindows) await setPanelFullscreen(true);
  } else {
    await windowManager.maximize();
    await windowManager.show();
  }
  await windowManager.focus();
}
