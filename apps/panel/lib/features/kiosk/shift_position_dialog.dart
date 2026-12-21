import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/models.dart';
import '../../data/shift_position.dart';
import '../../shared/side_panel.dart';

/// Wybór stanowiska przy rozpoczęciu zmiany, gdy pracownik ma ich kilka (21.12.2026, prośba użytkownika). Pyta raz na
/// zmianę: przy następnych logowaniach baza nie zwraca już [ActingMember.choosePosition]. Stanowisko z grafiku jest
/// pierwsze. Zwraca pracownika z wybranym stanowiskiem albo null po „Anuluj” (wtedy nikt się nie loguje).
Future<ActingMember?> showShiftPositionDialog(BuildContext context, String restaurantId, ActingMember member) =>
    showDialog<ActingMember>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ShiftPositionDialog(restaurantId: restaurantId, member: member),
    );

class ShiftPositionDialog extends ConsumerStatefulWidget {
  const ShiftPositionDialog({super.key, required this.restaurantId, required this.member});

  final String restaurantId;
  final ActingMember member;

  @override
  ConsumerState<ShiftPositionDialog> createState() => _ShiftPositionDialogState();
}

class _ShiftPositionDialogState extends ConsumerState<ShiftPositionDialog> {
  bool _busy = false;

  Future<void> _choose(ShiftPosition position) async {
    setState(() => _busy = true);
    try {
      final member = await ref.read(shiftPositionRepositoryProvider).choose(
        restaurantId: widget.restaurantId,
        memberId: widget.member.memberId,
        positionId: position.id,
      );
      if (mounted) Navigator.pop(context, member);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AlertDialog(
      title: const Text('Na jakim stanowisku dziś pracujesz?'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${widget.member.name}, wybierz stanowisko na tę zmianę. Zapytamy znowu dopiero przy następnej.',
                style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
              ),
              const SizedBox(height: 16),
              for (final p in widget.member.positions)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: OutlinedButton(
                    onPressed: _busy ? null : () => _choose(p),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 52),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                    ),
                    child: Row(
                      children: [
                        Expanded(child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                        if (p.planned) const RowBadge('W grafiku', accent: true),
                        const SizedBox(width: 8),
                        const Glyph(AppIcons.caretRight, size: 14),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          style: TextButton.styleFrom(foregroundColor: AppColors.textMuted),
          child: const Text('Anuluj'),
        ),
      ],
    );
  }
}
