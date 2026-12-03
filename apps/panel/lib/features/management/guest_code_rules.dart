import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/models.dart';
import '../../data/providers.dart';
import '../../shared/panel_widgets.dart';
import '../../shared/side_panel.dart';

const _tabular = [FontFeature.tabularFigures()];

const _valueWidth = 120.0;
const _countWidth = 110.0;
const _switchWidth = 72.0;
const _detailsWidth = 112.0;

/// Szerokość okna zasady przy prawej krawędzi.
const guestRuleSheetWidth = 420.0;

Future<void> _saveRule(BuildContext context, WidgetRef ref, String restaurantId, GuestCodeRule rule) async {
  await ref.read(repositoryProvider).saveGuestCodeRule(restaurantId, rule, memberId: ref.read(panelMemberProvider)?.dbMemberId);
  ref.invalidate(guestCodeRulesProvider(restaurantId));
}

AppIconData _ruleIcon(GuestCodeRule r) => r.event == 'review' ? AppIcons.chatCircle : AppIcons.calendarCheck;
Color _ruleColor(GuestCodeRule r) => r.event == 'review' ? TileColors.amber : TileColors.violet;

/// Kody rabatowe → „Dla gości”: po zrealizowanej rezerwacji i po zweryfikowanej opinii gość dostaje osobisty kod do
/// tego lokalu (aplikacja Table, „Moje” → „Kody”). Kod aktywuje przy stoliku na 15 minut, kelner wpisuje go przy
/// rachunku jak zwykły kod. Od 03.12.2026 tabela jak Kody lokalu (wcześniej karty nad listą kodów), kliknięta
/// zasada otwiera okno przy prawej krawędzi.
class GuestCodeRulesTable extends ConsumerWidget {
  const GuestCodeRulesTable({
    super.key,
    required this.restaurantId,
    required this.rules,
    required this.canEdit,
    required this.onOpen,
    this.openEvent,
  });

  final String restaurantId;
  final List<GuestCodeRule> rules;
  final bool canEdit;
  final String? openEvent;
  final ValueChanged<GuestCodeRule> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 40,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                tableHead(context, 'Kiedy gość dostaje kod', 4),
                tableHead(context, 'Rabat', 0, width: _valueWidth),
                tableHead(context, 'Warunki', 2),
                tableHead(context, 'Wydane', 0, width: _countWidth),
                tableHead(context, 'Wykorzystane', 0, width: _countWidth),
                tableHead(context, 'Działa', 0, width: _switchWidth),
                const SizedBox(width: _detailsWidth),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: AppColors.ring),
        if (rules.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Brak zasad do ustawienia.', style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
          ),
        for (final rule in rules) ...[
          Material(
            color: openEvent == rule.event ? AppColors.accentTint : Colors.transparent,
            child: InkWell(
              onTap: () => onOpen(rule),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    Expanded(
                      flex: 4,
                      child: Row(
                        children: [
                          Glyph(_ruleIcon(rule), size: 18, color: rule.active ? _ruleColor(rule) : AppColors.textDisabled),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(rule.title, style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w500)),
                                Text(rule.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: muted),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                      ),
                    ),
                    SizedBox(
                      width: _valueWidth,
                      child: Text(
                        rule.valueText,
                        style: text.titleSmall?.copyWith(
                          color: rule.active ? AppColors.accent : AppColors.textMuted,
                          fontFeatures: _tabular,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: Text(
                        [
                          if (rule.minGrosze != null) 'od ${discountMoney(rule.minGrosze!)}',
                          'ważny ${rule.validDays} dni',
                        ].join(' · '),
                        style: text.bodyMedium?.copyWith(fontFeatures: _tabular),
                      ),
                    ),
                    SizedBox(
                      width: _countWidth,
                      child: Text('${rule.issued}', style: text.bodyMedium?.copyWith(fontFeatures: _tabular)),
                    ),
                    SizedBox(
                      width: _countWidth,
                      child: Text('${rule.used}', style: text.bodyMedium?.copyWith(fontFeatures: _tabular)),
                    ),
                    SizedBox(
                      width: _switchWidth,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Switch(
                          value: rule.active,
                          onChanged: canEdit
                              ? (v) async {
                                  try {
                                    await _saveRule(context, ref, restaurantId, rule.copyWith(active: v));
                                  } catch (e) {
                                    if (context.mounted) showError(context, e);
                                  }
                                }
                              : null,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: _detailsWidth,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () => onOpen(rule),
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.accent,
                            minimumSize: const Size(0, 34),
                          ),
                          child: const Text('Szczegóły'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Divider(height: 1, color: AppColors.ring),
        ],
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            'Gość widzi kod w aplikacji Table w „Moje” → „Kody”. Aktywuje go przy stoliku na 15 minut i pokazuje '
            'kelnerowi, który wpisuje go przy rachunku. Kodów nie da się przekazać innym osobom.',
            style: text.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
        ),
      ],
    );
  }
}

/// Zasada kodów dla gości przy prawej krawędzi (03.12.2026, wcześniej okno na środku): rabat, minimalna kwota,
/// ważność i włącznik; pod spodem ile kodów wydano i wykorzystano.
class GuestCodeRuleSheet extends ConsumerStatefulWidget {
  const GuestCodeRuleSheet({
    super.key,
    required this.restaurantId,
    required this.rule,
    required this.canEdit,
    required this.onClose,
  });

  final String restaurantId;
  final GuestCodeRule rule;
  final bool canEdit;
  final VoidCallback onClose;

  @override
  ConsumerState<GuestCodeRuleSheet> createState() => _GuestCodeRuleSheetState();
}

class _GuestCodeRuleSheetState extends ConsumerState<GuestCodeRuleSheet> {
  late bool _percent = widget.rule.percent;
  late bool _active = widget.rule.active;
  late final _value = TextEditingController(
    text: widget.rule.percent ? '${widget.rule.value}' : groszeToText(widget.rule.value),
  );
  late final _min = TextEditingController(
    text: widget.rule.minGrosze == null ? '' : groszeToText(widget.rule.minGrosze!),
  );
  late final _days = TextEditingController(text: '${widget.rule.validDays}');
  bool _busy = false;

  @override
  void didUpdateWidget(GuestCodeRuleSheet old) {
    super.didUpdateWidget(old);
    // Włącznik w tabeli zmienia zasadę także przy otwartym oknie.
    if (widget.rule.active != old.rule.active) _active = widget.rule.active;
  }

  @override
  void dispose() {
    _value.dispose();
    _min.dispose();
    _days.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final value = _percent ? int.tryParse(_value.text.trim()) : parseGrosze(_value.text);
    final min = _min.text.trim().isEmpty ? null : parseGrosze(_min.text);
    final days = int.tryParse(_days.text.trim());
    String? problem;
    if (value == null || value <= 0 || (_percent && value > 100)) {
      problem = _percent ? 'Wpisz procent od 1 do 100.' : 'Wpisz kwotę rabatu, na przykład 20.';
    } else if (_min.text.trim().isNotEmpty && (min == null || min <= 0)) {
      problem = 'Wpisz minimalną kwotę rachunku, na przykład 100.';
    } else if (min != null && !_percent && min < value) {
      problem = 'Minimalna kwota rachunku nie może być mniejsza niż rabat.';
    } else if (days == null || days < 1 || days > 365) {
      problem = 'Ważność kodu to od 1 do 365 dni.';
    }
    if (problem != null) {
      showMessage(context, problem, tone: ToastTone.warning);
      return;
    }
    setState(() => _busy = true);
    try {
      await _saveRule(
        context,
        ref,
        widget.restaurantId,
        widget.rule.copyWith(percent: _percent, value: value, validDays: days, minGrosze: () => min, active: _active),
      );
      if (mounted) showMessage(context, 'Zapisano: ${widget.rule.title.toLowerCase()}.', tone: ToastTone.success);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final rule = widget.rule;
    final edit = widget.canEdit;
    return SizedBox(
      width: guestRuleSheetWidth,
      child: SideSheetFrame(
        end: true,
        title: rule.title,
        subtitle: 'Kod dla gościa z aplikacji Table',
        onClose: widget.onClose,
        footer: edit
            ? Row(
                children: [
                  const Spacer(),
                  FilledButton(onPressed: _busy ? null : _save, child: const Text('Zapisz')),
                ],
              )
            : null,
        children: [
          Text(rule.description, style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
          const SizedBox(height: 16),
          SheetField(
            label: 'Rabat',
            child: Row(
              children: [
                IgnorePointer(
                  ignoring: !edit,
                  child: SegmentedTabs<bool>(
                    options: const [(true, 'Procent'), (false, 'Kwota')],
                    selected: _percent,
                    onChanged: (v) => setState(() {
                      _percent = v;
                      _value.clear();
                    }),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _value,
                    enabled: edit,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(_percent ? r'[0-9]' : r'[0-9,.]'))],
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontFeatures: _tabular),
                    decoration: sheetInput(suffix: _percent ? '%' : 'zł'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SheetField(
            label: 'Minimalna kwota rachunku',
            child: TextField(
              controller: _min,
              enabled: edit,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
              textAlign: TextAlign.right,
              style: const TextStyle(fontFeatures: _tabular),
              decoration: sheetInput(hint: 'Puste: od każdej kwoty', suffix: 'zł'),
            ),
          ),
          const SizedBox(height: 14),
          SheetField(
            label: 'Ważny przez',
            child: TextField(
              controller: _days,
              enabled: edit,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              textAlign: TextAlign.right,
              style: const TextStyle(fontFeatures: _tabular),
              decoration: sheetInput(suffix: 'dni'),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: Text('Wydawaj kody', style: text.titleSmall)),
              Switch(value: _active, onChanged: edit ? (v) => setState(() => _active = v) : null),
            ],
          ),
          const SizedBox(height: 20),
          const SheetHeading('Użycie'),
          const SizedBox(height: 8),
          Text(
            'Wydane: ${rule.issued} · wykorzystane: ${rule.used}',
            style: text.bodyMedium?.copyWith(fontFeatures: _tabular),
          ),
        ],
      ),
    );
  }
}
