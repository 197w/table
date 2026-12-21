import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import 'data.dart';

/// Pytanie o stanowisko po zeskanowaniu kodu na początku zmiany, gdy pracownik ma ich kilka (21.12.2026, prośba
/// użytkownika). Pyta raz na zmianę: przy następnych skanach i logowaniach baza nie prosi już o wybór. Stanowisko
/// z grafiku jest pierwsze. Zwraca nazwę wybranego stanowiska albo null (nie trzeba wybierać, okno zamknięte, błąd).
Future<String?> chooseShiftPosition(BuildContext context, WidgetRef ref, ScanResult scan) async {
  if (scan.endedNow || !scan.choosePosition || scan.positions.length < 2) return null;
  final position = await showOptionSheet<ShiftPosition>(
    context: context,
    title: 'Na jakim stanowisku dziś pracujesz?',
    message: scan.restaurant,
    options: [
      for (final p in scan.positions)
        SheetOption(
          value: p,
          icon: AppIcons.briefcase,
          title: p.name,
          subtitle: p.planned ? 'Tak masz dziś w grafiku' : null,
        ),
    ],
  );
  if (position == null || !context.mounted) return null;
  try {
    await ref.read(staffRepositoryProvider).setShiftPosition(scan.memberId, position.id);
    if (!context.mounted) return null;
    ref.invalidate(jobsProvider);
    return position.name;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return null;
  }
}
