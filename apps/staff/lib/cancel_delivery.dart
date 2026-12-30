import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/settings_list.dart';
import 'package:table_core/table_core.dart';

import 'deliveries_data.dart';
import 'ui.dart';

/// „Powód anulacji zamówienia” (30.12.2026, prośba użytkownika): osobny ekran zamiast okna od dołu. Najpierw pytanie
/// „Tak / Nie”, bo przycisk na karcie kursu można wcisnąć przypadkiem, potem lista powodów i „Anuluj zamówienie”.
/// Bez wybranego powodu nic się nie zapisuje.
class CancelDeliveryScreen extends StatefulWidget {
  const CancelDeliveryScreen({super.key, required this.course, required this.onCancel});

  final Course course;
  final Future<void> Function(DeliveryProblemReason reason, String? note) onCancel;

  /// Prawda: zamówienie anulowane.
  static Future<bool> open(
    BuildContext context,
    Course course,
    Future<void> Function(DeliveryProblemReason reason, String? note) onCancel,
  ) async {
    final done = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => CancelDeliveryScreen(course: course, onCancel: onCancel)),
    );
    return done == true;
  }

  @override
  State<CancelDeliveryScreen> createState() => _CancelDeliveryScreenState();
}

class _CancelDeliveryScreenState extends State<CancelDeliveryScreen> {
  bool _sure = false;
  DeliveryProblemReason? _reason;
  final _note = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  /// „Inny powód” wymaga opisu.
  bool get _ready => switch (_reason) {
    null => false,
    final r => !r.needsNote || _note.text.trim().isNotEmpty,
  };

  Future<void> _save() async {
    final reason = _reason;
    if (_busy || reason == null || !_ready) return;
    setState(() => _busy = true);
    HapticFeedback.heavyImpact();
    try {
      await widget.onCancel(reason, reason.needsNote ? _note.text.trim() : null);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      // Powód zostaje wybrany: przy słabym zasięgu wystarczy nacisnąć jeszcze raz.
      if (mounted) {
        setState(() => _busy = false);
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(leading: glassLeading(context), title: Text('Powód anulacji #${widget.course.number}')),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: ContentWidth(child: _sure ? _reasons(context) : _question(context))),
            // W treści, nie w pasku ekranu: przy wpisywaniu powodu przycisk stoi nad klawiaturą.
            BottomActionBar(child: _sure ? _cancelButton() : _answers(context)),
          ],
        ),
      ),
    );
  }

  Widget _question(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = widget.course;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconTile(AppIcons.prohibit, color: AppColors.error, size: 64),
            const SizedBox(height: 20),
            Text(
              'Czy na pewno jest powód anulacji zamówienia #${c.number}?',
              textAlign: TextAlign.center,
              style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 10),
            Text(
              [c.customerName, c.address].where((t) => t.isNotEmpty).join('\n'),
              textAlign: TextAlign.center,
              style: text.bodyLarge?.copyWith(color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _answers(BuildContext context) => ButtonPair(
    first: OutlinedButton(
      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
      onPressed: () => Navigator.pop(context),
      child: const Text('Nie'),
    ),
    second: FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(56),
        backgroundColor: AppColors.error,
        foregroundColor: Colors.white,
      ),
      onPressed: () => setState(() => _sure = true),
      child: const Text('Tak'),
    ),
  );

  Widget _reasons(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
    children: [
      SettingsGroup(
        title: 'Dlaczego nie dostarczono?',
        children: [
          for (final r in DeliveryProblemReason.cancelReasons)
            SettingsChoiceRow(
              icon: r.icon,
              title: r.cancelLabel,
              selected: _reason == r,
              onTap: () {
                if (_busy) return;
                HapticFeedback.selectionClick();
                setState(() => _reason = r);
              },
            ),
        ],
      ),
      if (_reason?.needsNote ?? false) ...[
        const SizedBox(height: 16),
        TextField(
          controller: _note,
          autofocus: true,
          enabled: !_busy,
          maxLength: 300,
          minLines: 1,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Powód anulacji'),
        ),
      ],
    ],
  );

  Widget _cancelButton() => FilledButton.icon(
    style: FilledButton.styleFrom(
      minimumSize: const Size.fromHeight(56),
      backgroundColor: AppColors.error,
      foregroundColor: Colors.white,
    ),
    onPressed: _ready && !_busy ? _save : null,
    icon: _busy
        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
        : const Glyph(AppIcons.prohibit, size: 20),
    label: const Text('Anuluj zamówienie'),
  );
}
