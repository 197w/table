import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../app/panel_theme.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../shared/panel_select.dart';
import '../../shared/panel_widgets.dart';
import '../../shared/side_panel.dart';
import 'devices_pages.dart';
import 'fiscal_printing.dart';
import 'label_printing.dart';
import 'label_render.dart';
import 'label_template.dart';
import 'printer_commands.dart';
import 'payment_terminal.dart';
import 'printer_transport.dart';

// Drukarki (pasek boczny pod „Ustawienia lokalu”, `/drukarki`, 6.11.2026, prośba użytkownika): drukarka etykiet
// tego komputera (np. Xprinter XP-410B) i edytor etykiety na pudełka i torby zamówień na wynos z wydrukiem
// testowym. Układ jak Pracownicy: po lewej zwijany panel, po prawej etykieta i właściwości elementu.

const _tabular = [FontFeature.tabularFigures()];

String _mm(double v) {
  final s = v.toStringAsFixed(1);
  return (s.endsWith('.0') ? s.substring(0, s.length - 2) : s).replaceAll('.', ',');
}

double? _parseMm(String text) => double.tryParse(text.trim().replaceAll(',', '.'));

/// Niezapisane wzory etykiet: przeżywają przejście do innej zakładki.
typedef _Draft = ({String restaurantId, LabelSetup setup});

class _DraftNotifier extends Notifier<_Draft?> {
  @override
  _Draft? build() => null;

  void set(_Draft? value) => state = value;
}

final _labelDraftProvider = NotifierProvider<_DraftNotifier, _Draft?>(_DraftNotifier.new);

/// Części „Drukarki”: etykiety (edytor), paragony (drukarka fiskalna), terminal płatniczy.
enum _Section { labels, fiscal, terminal }

class PrintersScreen extends ConsumerStatefulWidget {
  const PrintersScreen({super.key});

  @override
  ConsumerState<PrintersScreen> createState() => _PrintersScreenState();
}

class _PrintersScreenState extends ConsumerState<PrintersScreen> {
  bool _panelOpen = true;
  _Section _section = _Section.labels;

  /// Edytowany wzór: etykieta dań albo dane dla dostawcy.
  LabelKind _kind = LabelKind.items;
  String? _selectedId;
  bool _preview = false;
  bool _sampleDelivery = true;
  bool _saving = false;
  final _undo = <LabelSetup>[];
  final _redo = <LabelSetup>[];
  final _canvasFocus = FocusNode(debugLabel: 'etykieta');

  @override
  void dispose() {
    _canvasFocus.dispose();
    super.dispose();
  }

  LabelSetup _current(String restaurantId, LabelSetup base) {
    final draft = ref.read(_labelDraftProvider);
    return draft != null && draft.restaurantId == restaurantId ? draft.setup : base;
  }

  /// Edytowany wzór (dania albo dane dla dostawcy).
  LabelTemplate _active(String restaurantId, LabelSetup base) => _current(restaurantId, base).of(_kind);

  /// Zmiana wzorów. [record] false w trakcie przeciągania (cofnięcie zapisuje się raz, na początku ruchu).
  void _apply(String restaurantId, LabelSetup base, LabelSetup next, {bool record = true}) {
    if (record) {
      _undo.add(_current(restaurantId, base));
      if (_undo.length > 60) _undo.removeAt(0);
      _redo.clear();
    }
    ref.read(_labelDraftProvider.notifier).set((restaurantId: restaurantId, setup: next));
  }

  /// Zmiana edytowanego wzoru.
  void _applyActive(String restaurantId, LabelSetup base, LabelTemplate next, {bool record = true}) =>
      _apply(restaurantId, base, _current(restaurantId, base).withTemplate(_kind, next), record: record);

  void _record(String restaurantId, LabelSetup base) {
    _undo.add(_current(restaurantId, base));
    if (_undo.length > 60) _undo.removeAt(0);
    _redo.clear();
  }

  void _undoStep(String restaurantId, LabelSetup base, {bool redo = false}) {
    final from = redo ? _redo : _undo;
    if (from.isEmpty) return;
    (redo ? _undo : _redo).add(_current(restaurantId, base));
    final next = from.removeLast();
    ref.read(_labelDraftProvider.notifier).set((restaurantId: restaurantId, setup: next));
    if (_selectedId != null && !next.of(_kind).elements.any((e) => e.id == _selectedId)) _selectedId = null;
    setState(() {});
  }

  void _updateElement(String restaurantId, LabelSetup base, LabelElement e, {bool record = true}) {
    final t = _active(restaurantId, base);
    _applyActive(
      restaurantId,
      base,
      t.copyWith(elements: [for (final x in t.elements) x.id == e.id ? e : x]),
      record: record,
    );
  }

  void _setKind(LabelKind kind) {
    if (kind == _kind) return;
    setState(() {
      _kind = kind;
      _selectedId = null;
    });
  }

  void _add(String restaurantId, LabelSetup base, LabelElementType type) {
    final t = _active(restaurantId, base);
    final w = t.widthMm.toDouble();
    final h = t.heightMm.toDouble();
    final id = newLabelElementId();
    final e = switch (type) {
      LabelElementType.text => LabelElement(
        id: id,
        type: type,
        x: roundMm(math.max(0, (w - 40) / 2)),
        y: roundMm(math.max(0, (h - 8) / 2)),
        w: math.min(40, w),
        h: 8,
        text: 'Tekst',
      ),
      LabelElementType.line => LabelElement(id: id, type: type, x: 3, y: roundMm(h / 2), w: w - 6, h: 0.4),
      LabelElementType.box => LabelElement(id: id, type: type, x: roundMm(w / 4), y: roundMm(h / 4), w: roundMm(w / 2), h: roundMm(h / 2)),
      LabelElementType.qr => LabelElement(
        id: id,
        type: type,
        x: roundMm(math.max(0, w - 21)),
        y: roundMm(math.max(0, h - 21)),
        w: math.min(18, w),
        h: math.min(18, h),
        text: '#{numer}',
      ),
      LabelElementType.logo => LabelElement(id: id, type: type, x: roundMm(math.max(0, w - 25)), y: 3, w: math.min(22, w), h: math.min(12, h)),
    };
    _applyActive(restaurantId, base, t.copyWith(elements: [...t.elements, e]));
    setState(() => _selectedId = id);
    _canvasFocus.requestFocus();
  }

  void _delete(String restaurantId, LabelSetup base, String id) {
    final t = _active(restaurantId, base);
    _applyActive(restaurantId, base, t.copyWith(elements: [for (final e in t.elements) if (e.id != id) e]));
    setState(() => _selectedId = null);
  }

  /// Obraca element o [degrees] wokół środka; obrócony nie wychodzi poza etykietę.
  void _rotate(String restaurantId, LabelSetup base, String id, double degrees) {
    final t = _active(restaurantId, base);
    final e = t.elements.where((x) => x.id == id).firstOrNull;
    if (e == null) return;
    _updateElement(restaurantId, base, keepOnLabel(e.copyWith(rotation: e.rotation + degrees), t));
  }

  void _duplicate(String restaurantId, LabelSetup base, String id) {
    final t = _active(restaurantId, base);
    final source = t.elements.where((e) => e.id == id).firstOrNull;
    if (source == null) return;
    final copy = keepOnLabel(source.copyWith(id: newLabelElementId(), x: source.x + 2, y: source.y + 2), t);
    _applyActive(restaurantId, base, t.copyWith(elements: [...t.elements, copy]));
    setState(() => _selectedId = copy.id);
  }

  Future<void> _save(String restaurantId, LabelSetup setup) async {
    setState(() => _saving = true);
    try {
      await ref.read(repositoryProvider).saveLabelTemplate(setup.toRpc(restaurantId));
      ref.invalidate(labelSetupProvider(restaurantId));
      await ref.read(labelSetupProvider(restaurantId).future);
      ref.read(_labelDraftProvider.notifier).set(null);
      if (mounted) showMessage(context, 'Etykieta zapisana. Wszystkie komputery lokalu drukują ją od teraz.', tone: ToastTone.success);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _discard() {
    ref.read(_labelDraftProvider.notifier).set(null);
    _undo.clear();
    _redo.clear();
    setState(() => _selectedId = null);
  }

  KeyEventResult _onKey(String restaurantId, LabelSetup base, KeyEvent event, bool editable) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final ctrl = keys.isControlPressed || keys.isMetaPressed;
    final key = event.logicalKey;
    if (ctrl && key == LogicalKeyboardKey.keyZ && editable) {
      _undoStep(restaurantId, base, redo: keys.isShiftPressed);
      return KeyEventResult.handled;
    }
    if (ctrl && key == LogicalKeyboardKey.keyY && editable) {
      _undoStep(restaurantId, base, redo: true);
      return KeyEventResult.handled;
    }
    final id = _selectedId;
    if (id == null) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.escape) {
      setState(() => _selectedId = null);
      return KeyEventResult.handled;
    }
    if (!editable) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.delete || key == LogicalKeyboardKey.backspace) {
      _delete(restaurantId, base, id);
      return KeyEventResult.handled;
    }
    if (ctrl && key == LogicalKeyboardKey.keyD) {
      _duplicate(restaurantId, base, id);
      return KeyEventResult.handled;
    }
    if (!ctrl && key == LogicalKeyboardKey.keyR) {
      _rotate(restaurantId, base, id, keys.isShiftPressed ? -90 : 90);
      return KeyEventResult.handled;
    }
    final step = keys.isShiftPressed ? 5.0 : (keys.isAltPressed ? 0.1 : 0.5);
    final (dx, dy) = switch (key) {
      LogicalKeyboardKey.arrowLeft => (-step, 0.0),
      LogicalKeyboardKey.arrowRight => (step, 0.0),
      LogicalKeyboardKey.arrowUp => (0.0, -step),
      LogicalKeyboardKey.arrowDown => (0.0, step),
      _ => (0.0, 0.0),
    };
    if (dx == 0 && dy == 0) return KeyEventResult.ignored;
    final t = _active(restaurantId, base);
    final e = t.elements.where((x) => x.id == id).firstOrNull;
    if (e == null) return KeyEventResult.ignored;
    _updateElement(restaurantId, base, keepOnLabel(e.copyWith(x: e.x + dx, y: e.y + dy), t));
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final restaurant = ref.watch(currentRestaurantProvider);
    if (restaurant == null) return const LoadingView();
    if (!restaurant.isPro) return const ProGate(feature: 'Drukarki i etykiety');
    final rid = restaurant.id;
    final editable = ref.watch(memberPermissionsProvider).contains('profile');
    final async = ref.watch(labelSetupProvider(rid));
    final base = async.value;
    if (base == null) {
      return async.hasError
          ? ErrorView(error: async.error!, onRetry: () => ref.invalidate(labelSetupProvider(rid)))
          : const LoadingView();
    }
    final draft = ref.watch(_labelDraftProvider);
    final setup = draft != null && draft.restaurantId == rid ? draft.setup : base;
    final template = setup.of(_kind);
    final driver = _kind == LabelKind.driver;
    final dirty = setup.signature != base.signature;
    final logoUrl = restaurant.logoUrl;
    final logo = logoUrl == null ? null : ref.watch(labelLogoProvider(logoUrl)).value;
    // Dane dla dostawcy drukują się tylko przy dostawach, więc przykład to zawsze dostawa.
    final values = sampleLabelValues(delivery: driver || _sampleDelivery, restaurantName: restaurant.name);
    final menu = ref.watch(menuProvider(rid)).value ?? const <MenuSection>[];
    final selected = template.elements.where((e) => e.id == _selectedId).firstOrNull;

    final panel = SidePanel(
      header: PanelTabs<_Section>(
        options: const [
          (_Section.labels, 'Etykiety', AppIcons.printer),
          (_Section.fiscal, 'Paragony', AppIcons.receipt),
          (_Section.terminal, 'Terminal', AppIcons.creditCard),
        ],
        selected: _section,
        onChanged: (s) => setState(() => _section = s),
      ),
      children: switch (_section) {
        _Section.labels => [
          _PrinterSection(template: template, values: values, logoUrl: logoUrl),
          _RulesSection(
            template: setup.items,
            menu: menu,
            editable: editable,
            onChanged: (t) => _apply(rid, base, setup.copyWith(items: t)),
          ),
          _DriverSection(
            enabled: setup.driverEnabled,
            editable: editable,
            editing: driver,
            onChanged: (v) => _apply(rid, base, setup.copyWith(driverEnabled: v)),
            onEdit: () => _setKind(LabelKind.driver),
          ),
        ],
        _Section.fiscal => const [_DeviceSummary(fiscal: true)],
        _Section.terminal => const [_DeviceSummary(fiscal: false)],
      },
    );

    final text = Theme.of(context).textTheme;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 32, 12),
          child: SizedBox(
            height: 40,
            child: Row(
              children: [
                if (editable) ...[
                  for (final type in LabelElementType.values)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: TextButton.icon(
                        onPressed: _preview ? null : () => _add(rid, base, type),
                        icon: Glyph(type.icon, size: 16),
                        label: Text(type.label),
                      ),
                    ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Cofnij (Ctrl+Z)',
                    onPressed: _undo.isEmpty ? null : () => _undoStep(rid, base),
                    icon: const Glyph(AppIcons.undo, size: 18),
                  ),
                  IconButton(
                    tooltip: 'Ponów (Ctrl+Shift+Z)',
                    onPressed: _redo.isEmpty ? null : () => _undoStep(rid, base, redo: true),
                    icon: const Glyph(AppIcons.redo, size: 18),
                  ),
                ],
                const Spacer(),
                if (!driver) ...[
                  SegmentedTabs<bool>(
                    options: const [(true, 'Dostawa'), (false, 'Odbiór')],
                    selected: _sampleDelivery,
                    onChanged: (v) => setState(() => _sampleDelivery = v),
                  ),
                  const SizedBox(width: 8),
                ],
                SegmentedTabs<bool>(
                  options: const [(false, 'Edycja'), (true, 'Wydruk')],
                  selected: _preview,
                  onChanged: (v) => setState(() {
                    _preview = v;
                    if (v) _selectedId = null;
                  }),
                ),
                if (dirty && editable) ...[
                  const SizedBox(width: 12),
                  TextButton(onPressed: _saving ? null : _discard, child: const Text('Odrzuć zmiany')),
                  const SizedBox(width: 4),
                  FilledButton(
                    onPressed: _saving ? null : () => _save(rid, setup),
                    child: Text(_saving ? 'Zapisywanie…' : 'Zapisz etykietę'),
                  ),
                ],
              ],
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 32, 24),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Card(
                    margin: EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    child: Focus(
                      focusNode: _canvasFocus,
                      onKeyEvent: (_, event) => _onKey(rid, base, event, editable && !_preview),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                            child: Center(
                              child: SegmentedTabs<LabelKind>(
                                options: [for (final k in LabelKind.values) (k, k.label)],
                                selected: _kind,
                                onChanged: _setKind,
                              ),
                            ),
                          ),
                          Expanded(
                            child: _preview
                                ? _RasterPreview(template: template, values: values, logo: logo)
                                : _LabelCanvas(
                                    template: template,
                                    values: values,
                                    logo: logo,
                                    selectedId: _selectedId,
                                    editable: editable,
                                    onSelect: (id) {
                                      _canvasFocus.requestFocus();
                                      setState(() => _selectedId = id);
                                    },
                                    onMoveStart: () => _record(rid, base),
                                    onMove: (e) => _updateElement(rid, base, e, record: false),
                                  ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                            child: Text(
                              _preview
                                  ? 'Tak wydrukuje drukarka: ${template.widthMm} × ${template.heightMm} mm, 203 dpi, '
                                        'czarne i białe punkty.'
                                  : '${template.widthMm} × ${template.heightMm} mm · przeciągnij element, żeby go '
                                        'przesunąć, róg powiększa i zmniejsza, kółko nad elementem obraca; strzałki '
                                        'o 0,5 mm (Shift o 5 mm), R obraca o 90°, Delete usuwa, Ctrl+D duplikuje.',
                              textAlign: TextAlign.center,
                              style: text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 20),
                SizedBox(
                  width: 320,
                  child: Card(
                    margin: EdgeInsets.zero,
                    child: selected == null
                        ? _TemplateInspector(
                            template: template,
                            editable: editable,
                            onChanged: (t) => _applyActive(rid, base, t),
                            onSelect: (id) => setState(() {
                              _preview = false;
                              _selectedId = id;
                            }),
                          )
                        : _ElementInspector(
                            key: ValueKey(selected.id),
                            element: selected,
                            template: template,
                            editable: editable,
                            onChanged: (e) => _updateElement(rid, base, e),
                            onRotate: (d) => _rotate(rid, base, selected.id, d),
                            onDelete: () => _delete(rid, base, selected.id),
                            onDuplicate: () => _duplicate(rid, base, selected.id),
                            onClose: () => setState(() => _selectedId = null),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );

    return SidePanelLayout(
      open: _panelOpen,
      onToggle: () => setState(() => _panelOpen = !_panelOpen),
      panel: panel,
      content: TabContent(
        tab: _section.index,
        child: switch (_section) {
          _Section.labels => content,
          _Section.fiscal => const FiscalPage(),
          _Section.terminal => const TerminalPage(),
        },
      ),
    );
  }
}

/// Panel po lewej przy „Paragony” i „Terminal”: co jest ustawione na tym komputerze.
class _DeviceSummary extends ConsumerWidget {
  const _DeviceSummary({required this.fiscal});

  final bool fiscal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(color: AppColors.textMuted);
    final String title;
    final String body;
    if (fiscal) {
      final s = ref.watch(fiscalSettingsProvider);
      title = s.configured ? s.title : 'Nie ustawiona';
      body = s.configured
          ? (s.auto ? 'Kasa główna: drukuje paragony za wszystkie opłacone rachunki lokalu.' : 'Paragony drukuje się ręcznie z Historii zamówień.')
          : 'Wpisz adres drukarki fiskalnej Novitus w sieci lokalu.';
    } else {
      final s = ref.watch(terminalSettingsProvider);
      title = s.configured ? s.title : 'Nie ustawiony';
      body = s.configured
          ? 'Zamknięcie rachunku kartą wysyła kwotę na terminal.'
          : 'Wybierz operatora i wpisz dane z konta u operatora.';
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _GroupTitle(fiscal ? 'Drukarka fiskalna' : 'Terminal płatniczy', subtitle: 'na tym komputerze', first: true),
        Text(title, style: text.bodyMedium),
        const SizedBox(height: 4),
        Text(body, style: muted),
      ],
    );
  }
}

/// Nagłówek grupy w panelu po lewej (z kreską nad sobą, poza pierwszą).
class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.title, {this.subtitle, this.first = false});

  final String title;
  final String? subtitle;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!first) ...[const SizedBox(height: 8), Divider(height: 1, color: AppColors.ring)],
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(title, style: text.labelLarge),
              if (subtitle != null) ...[
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Mały podpis nad kontrolką w panelu.
class _Caption extends StatelessWidget {
  const _Caption(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(text, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: AppColors.textMuted)),
  );
}

/// Pole wyboru w wierszu panelu (bez liczby, w przeciwieństwie do filtrów).
class _CheckRow extends StatelessWidget {
  const _CheckRow({required this.label, required this.value, required this.onChanged});

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        height: 32,
        child: Row(
          children: [
            PanelCheck(value: value, onChanged: onChanged == null ? null : (v) => onChanged!(v ?? false)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: onChanged == null ? AppColors.textDisabled : AppColors.text,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Przełącznik w wierszu panelu z opisem pod spodem.
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({required this.title, required this.value, required this.onChanged, this.description});

  final String title;
  final String? description;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.bodyMedium),
                if (description != null)
                  Text(description!, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

/// Drukarka etykiet tego komputera: wybór z drukarek systemu albo adres w sieci, język, ciemność, przerwa,
/// obrót, wydruk testowy i automatyczne drukowanie.
class _PrinterSection extends ConsumerStatefulWidget {
  const _PrinterSection({required this.template, required this.values, required this.logoUrl});

  final LabelTemplate template;
  final Map<String, String> values;
  final String? logoUrl;

  @override
  ConsumerState<_PrinterSection> createState() => _PrinterSectionState();
}

class _PrinterSectionState extends ConsumerState<_PrinterSection> {
  static const _networkChoice = '\u0000sieć';
  final _host = TextEditingController();
  final _port = TextEditingController();
  bool _testing = false;
  bool _guessed = false;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(labelPrinterProvider);
    _host.text = settings.host;
    _port.text = '${settings.port}';
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  void _set(LabelPrinterSettings value) => ref.read(labelPrinterProvider.notifier).set(value);

  Future<void> _test() async {
    setState(() => _testing = true);
    try {
      await ref
          .read(labelPrintingProvider)
          .printTest(widget.template, widget.values, logoUrl: widget.logoUrl);
      if (mounted) {
        showMessage(
          context,
          'Etykieta testowa poszła do „${ref.read(labelPrinterProvider).title}”.',
          tone: ToastTone.success,
          icon: AppIcons.printer,
        );
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(labelPrinterProvider);
    final printers = ref.watch(systemPrintersProvider).value ?? const <String>[];
    // Pierwsze wejście bez wybranej drukarki: jedna drukarka etykiet w systemie wybiera się sama.
    if (!_guessed && !settings.configured && printers.isNotEmpty) {
      _guessed = true;
      final labelPrinters = [
        for (final p in printers)
          if (RegExp(r'xprinter|xp-\d|zebra|zdesigner|tsc|godex|label|etykiet', caseSensitive: false).hasMatch(p)) p,
      ];
      if (labelPrinters.length == 1) {
        final name = labelPrinters.single;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _set(settings.copyWith(network: false, printer: name, language: PrinterLanguage.guess(name))),
        );
      }
    }
    final choice = settings.network ? _networkChoice : (printers.contains(settings.printer) ? settings.printer : null);
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _GroupTitle('Drukarka etykiet', subtitle: 'na tym komputerze', first: true),
        PanelSelect<String>(
          key: ValueKey('$choice${printers.length}'),
          initialValue: choice,
          decoration: const InputDecoration(labelText: 'Drukarka', isDense: true),
          hint: Text(settings.printer.isNotEmpty ? '${settings.printer} (niedostępna)' : 'Wybierz drukarkę'),
          items: [
            for (final p in printers) DropdownMenuItem(value: p, child: Text(p, overflow: TextOverflow.ellipsis)),
            const DropdownMenuItem(value: _networkChoice, child: Text('Drukarka w sieci (adres IP)')),
          ],
          onChanged: (v) {
            if (v == null) return;
            if (v == _networkChoice) {
              _set(settings.copyWith(network: true));
            } else {
              _set(settings.copyWith(network: false, printer: v, language: PrinterLanguage.guess(v)));
            }
          },
        ),
        if (settings.network) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onFocusChange: (f) {
                    if (!f) _set(ref.read(labelPrinterProvider).copyWith(host: _host.text.trim()));
                  },
                  child: TextField(
                    controller: _host,
                    decoration: const InputDecoration(labelText: 'Adres IP', hintText: '192.168.1.50', isDense: true),
                    onSubmitted: (v) => _set(ref.read(labelPrinterProvider).copyWith(host: v.trim())),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 76,
                child: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onFocusChange: (f) {
                    final port = int.tryParse(_port.text.trim());
                    if (!f && port != null) _set(ref.read(labelPrinterProvider).copyWith(port: port));
                  },
                  child: TextField(
                    controller: _port,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
                    decoration: const InputDecoration(labelText: 'Port', isDense: true),
                  ),
                ),
              ),
            ],
          ),
        ],
        if (!PrinterTransport.supportsSystem)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Na tablecie drukuje tylko drukarka w sieci (Wi-Fi albo kabel do routera).',
              style: text.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
          ),
        const SizedBox(height: 14),
        const _Caption('Język drukarki'),
        SegmentedTabs<PrinterLanguage>(
          options: [for (final l in PrinterLanguage.values) (l, l.label)],
          selected: settings.language,
          expand: true,
          onChanged: (l) => _set(settings.copyWith(language: l)),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(settings.language.brands, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            const Expanded(child: _Caption('Ciemność druku')),
            Text('${settings.darkness}', style: text.labelMedium?.copyWith(fontFeatures: _tabular)),
          ],
        ),
        Slider(
          value: settings.darkness.toDouble(),
          min: 1,
          max: 15,
          divisions: 14,
          onChanged: (v) => _set(settings.copyWith(darkness: v.round())),
        ),
        const _Caption('Przerwa między etykietami'),
        SegmentedTabs<double>(
          options: const [(0, 'Brak'), (2, '2 mm'), (3, '3 mm')],
          selected: [0.0, 2.0, 3.0].contains(settings.gapMm) ? settings.gapMm : 2,
          expand: true,
          onChanged: (g) => _set(settings.copyWith(gapMm: g)),
        ),
        const SizedBox(height: 12),
        _SwitchRow(
          title: 'Obróć o 180°',
          description: 'Gdy etykieta wychodzi do góry nogami.',
          value: settings.rotate,
          onChanged: (v) => _set(settings.copyWith(rotate: v)),
        ),
        PanelAction(label: _testing ? 'Drukowanie…' : 'Wydruk testowy', onTap: _testing ? () {} : _test),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            'Drukuje etykietę z edytora (także niezapisaną) z przykładowym zamówieniem.',
            style: text.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
        ),
        const _GroupTitle('Kiedy drukować', subtitle: 'na tym komputerze'),
        _SwitchRow(
          title: 'Sam po przyjęciu zamówienia',
          description: 'Dostawy i odbiór osobisty przyjęte w panelu albo w aplikacji pracownika. Ręcznie: '
              'przycisk drukarki na karcie zamówienia w Dostawach i Odbiorze.',
          value: settings.autoPrint,
          onChanged: settings.configured ? (v) => _set(settings.copyWith(autoPrint: v)) : null,
        ),
      ],
    );
  }
}

/// Dane dla dostawcy (0113, 10.12.2026, prośba użytkownika: „ma się automatycznie drukować tylko przy
/// dostawach”): włączenie dla lokalu i przejście do edycji wzoru.
class _DriverSection extends StatelessWidget {
  const _DriverSection({
    required this.enabled,
    required this.editable,
    required this.editing,
    required this.onChanged,
    required this.onEdit,
  });

  final bool enabled;
  final bool editable;
  final bool editing;
  final ValueChanged<bool> onChanged;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _GroupTitle('Dane dla dostawcy', subtitle: 'wspólne dla lokalu'),
        _SwitchRow(
          title: 'Drukuj przy dostawach',
          description: 'Jedna etykieta na każdą dostawę: adres, telefon, płatność i kod QR z nawigacją. Drukuje się '
              'razem z etykietami dań, przy odbiorze osobistym nie.',
          value: enabled,
          onChanged: editable ? onChanged : null,
        ),
        if (!editing) PanelAction(label: 'Wygląd danych dla dostawcy', onTap: onEdit),
      ],
    );
  }
}

/// Zasady etykiety lokalu: na co drukujemy (każde danie albo zamówienie), rodzaje zamówień i działy menu.
class _RulesSection extends StatelessWidget {
  const _RulesSection({required this.template, required this.menu, required this.editable, required this.onChanged});

  final LabelTemplate template;
  final List<MenuSection> menu;
  final bool editable;
  final ValueChanged<LabelTemplate> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = template;
    final text = Theme.of(context).textTheme;
    void toggleKind(OrderKind k, bool on) =>
        onChanged(t.copyWith(kinds: on ? {...t.kinds, k} : ({...t.kinds}..remove(k))));
    void toggleSection(String id, bool on) =>
        onChanged(t.copyWith(sections: on ? [...t.sections, id] : [for (final s in t.sections) if (s != id) s]));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _GroupTitle('Etykieta dań', subtitle: 'wspólna dla lokalu'),
        const _Caption('Jedna etykieta na'),
        IgnorePointer(
          ignoring: !editable,
          child: SegmentedTabs<LabelPer>(
            options: [for (final p in LabelPer.values) (p, p.label)],
            selected: t.per,
            expand: true,
            onChanged: (p) => onChanged(t.copyWith(per: p)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 10),
          child: Text(
            t.per == LabelPer.item
                ? 'Każda sztuka dania dostaje swoją etykietę, np. 3 pizze = 3 etykiety (1/3, 2/3, 3/3).'
                : 'Jedna etykieta na torbę, z listą dań w polu „Wszystkie dania”.',
            style: text.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
        ),
        const _Caption('Zamówienia'),
        _CheckRow(
          label: 'Dostawa',
          value: t.kinds.contains(OrderKind.delivery),
          onChanged: editable ? (v) => toggleKind(OrderKind.delivery, v) : null,
        ),
        _CheckRow(
          label: 'Odbiór osobisty',
          value: t.kinds.contains(OrderKind.pickup),
          onChanged: editable ? (v) => toggleKind(OrderKind.pickup, v) : null,
        ),
        if (t.per == LabelPer.item && menu.isNotEmpty) ...[
          const SizedBox(height: 10),
          const _Caption('Działy menu z etykietą'),
          for (final s in menu)
            _CheckRow(
              label: '${s.name} (${s.items.length})',
              value: t.sections.contains(s.id),
              onChanged: editable ? (v) => toggleSection(s.id, v) : null,
            ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              t.sections.isEmpty
                  ? 'Nic nie zaznaczone: etykietę dostaje każde danie, które robi kuchnia (bez napojów).'
                  : 'Etykiety tylko dla dań z zaznaczonych działów.',
              style: text.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
          ),
        ],
        if (!editable)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              'Wygląd etykiety zmienia osoba z uprawnieniem do ustawień lokalu.',
              style: text.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
          ),
      ],
    );
  }
}

/// Etykieta w edytorze: białe tło jak papier, elementy z wartościami przykładowego zamówienia. Element przesuwa
/// się przeciąganiem. Zaznaczony ma uchwyty: rogi powiększają i zmniejszają z zachowaniem proporcji (tekst razem
/// z czcionką, kod QR i logo bez zniekształcenia; ramka z Shift), boki zmieniają jeden wymiar, a kółko nad
/// elementem obraca go wokół środka (co 15°, z Shift co 1°). Położenie i rozmiar co 0,5 mm, z Alt co 0,1 mm.
///
/// Mysz i dotyk obsługuje jeden `Listener` z trafianiem w milimetrach (10.12.2026, prośba użytkownika: „napraw
/// powiększanie i zmniejszanie obiektów w etykietach”). Wcześniej uchwyty były osobnymi `GestureDetector`ami:
/// leżały pod elementami dodanymi później (dolny uchwyt „{danie}” łapał „{dodatki}”), uchwyty przy krawędzi
/// etykiety wystawały poza pole kliknięcia, a przytrzymanie przycisku przed ruchem odznaczało element (`onTapDown`
/// tła) i uchwyty znikały w trakcie.
class _LabelCanvas extends StatefulWidget {
  const _LabelCanvas({
    required this.template,
    required this.values,
    required this.logo,
    required this.selectedId,
    required this.editable,
    required this.onSelect,
    required this.onMoveStart,
    required this.onMove,
  });

  final LabelTemplate template;
  final Map<String, String> values;
  final ui.Image? logo;
  final String? selectedId;
  final bool editable;
  final ValueChanged<String?> onSelect;
  final VoidCallback onMoveStart;
  final ValueChanged<LabelElement> onMove;

  @override
  State<_LabelCanvas> createState() => _LabelCanvasState();
}

/// Uchwyt zmiany rozmiaru: które krawędzie przesuwa (-1 lewa/górna, 1 prawa/dolna, 0 bez zmiany), w układzie
/// elementu przed obrotem.
typedef _Handle = ({int h, int v});

enum _DragMode { move, resize, rotate }

/// Co jest pod kursorem: element, jego uchwyt albo kółko obrotu.
typedef _Hit = ({LabelElement? element, _Handle? handle, bool rotate});

const _cornerHandles = <_Handle>[
  (h: -1, v: -1),
  (h: 0, v: -1),
  (h: 1, v: -1),
  (h: -1, v: 0),
  (h: 1, v: 0),
  (h: -1, v: 1),
  (h: 0, v: 1),
  (h: 1, v: 1),
];

/// Uchwyty elementu. Linia ma je tylko na końcach.
List<_Handle> _handlesOf(LabelElement e) {
  if (e.type != LabelElementType.line) return _cornerHandles;
  return e.w >= e.h ? const [(h: -1, v: 0), (h: 1, v: 0)] : const [(h: 0, v: -1), (h: 0, v: 1)];
}

Offset _turn(Offset p, double radians) {
  final c = math.cos(radians);
  final s = math.sin(radians);
  return Offset(p.dx * c - p.dy * s, p.dx * s + p.dy * c);
}

/// Punkt elementu w jego układzie (środek = 0, przed obrotem) na etykiecie, w mm.
Offset _fromLocal(LabelElement e, Offset local) => e.center + _turn(local, e.radians);

/// Odległość kółka obrotu nad górną krawędzią elementu, w pikselach ekranu.
const _rotateGapPx = 22.0;

class _LabelCanvasState extends State<_LabelCanvas> {
  static const _handleHitPx = 8.0;

  // Widok z ostatniego układu: piksele na mm i lewy górny róg etykiety w polu edytora.
  double _scale = 1;
  Offset _origin = Offset.zero;

  _DragMode? _mode;
  LabelElement? _start;
  _Handle? _handle;
  Offset _downMm = Offset.zero;
  Offset _downPx = Offset.zero;
  bool _moved = false;
  MouseCursor _cursor = MouseCursor.defer;
  String? _hoverId;

  LabelElement? get _selected => widget.template.elements.where((e) => e.id == widget.selectedId).firstOrNull;

  Offset _toMm(Offset px) => (px - _origin) / _scale;

  double _snap(double v) {
    if (HardwareKeyboard.instance.isAltPressed) return roundMm(v);
    return (v * 2).roundToDouble() / 2;
  }

  Offset _rotateHandle(LabelElement e) => _fromLocal(e, Offset(0, -e.h / 2 - _rotateGapPx / _scale));

  bool _inside(LabelElement e, Offset mm) {
    final p = _turn(mm - e.center, -e.radians);
    // Cienką linię łatwo złapać: pole kliknięcia co najmniej 10 px.
    final min = 5 / _scale;
    return p.dx.abs() <= math.max(e.w / 2, min) && p.dy.abs() <= math.max(e.h / 2, min);
  }

  /// Uchwyty zaznaczonego elementu mają pierwszeństwo, potem elementy od wierzchu.
  _Hit _hit(Offset mm) {
    final sel = _selected;
    if (sel != null && widget.editable) {
      final r = _handleHitPx / _scale;
      if ((_rotateHandle(sel) - mm).distance <= r) return (element: sel, handle: null, rotate: true);
      for (final h in _handlesOf(sel)) {
        if ((_fromLocal(sel, Offset(h.h * sel.w / 2, h.v * sel.h / 2)) - mm).distance <= r) {
          return (element: sel, handle: h, rotate: false);
        }
      }
    }
    for (final e in widget.template.elements.reversed) {
      if (_inside(e, mm)) return (element: e, handle: null, rotate: false);
    }
    return (element: null, handle: null, rotate: false);
  }

  /// Kursor zmiany rozmiaru w kierunku uchwytu, razem z obrotem elementu.
  static MouseCursor _resizeCursor(LabelElement e, _Handle h) {
    final deg = (math.atan2(h.v.toDouble(), h.h.toDouble()) * 180 / math.pi + e.rotation) % 180;
    if (deg < 22.5 || deg >= 157.5) return SystemMouseCursors.resizeLeftRight;
    if (deg < 67.5) return SystemMouseCursors.resizeUpLeftDownRight;
    if (deg < 112.5) return SystemMouseCursors.resizeUpDown;
    return SystemMouseCursors.resizeUpRightDownLeft;
  }

  void _hover(Offset px) {
    if (_mode != null) return;
    final hit = _hit(_toMm(px));
    final e = hit.element;
    final cursor = e == null
        ? MouseCursor.defer
        : hit.rotate
        ? SystemMouseCursors.grab
        : hit.handle != null
        ? _resizeCursor(e, hit.handle!)
        : (widget.editable ? SystemMouseCursors.move : SystemMouseCursors.click);
    if (cursor != _cursor || e?.id != _hoverId) {
      setState(() {
        _cursor = cursor;
        _hoverId = e?.id;
      });
    }
  }

  void _down(PointerDownEvent event) {
    if (event.buttons & kPrimaryButton == 0) return;
    final mm = _toMm(event.localPosition);
    final hit = _hit(mm);
    final e = hit.element;
    widget.onSelect(e?.id);
    if (e == null || !widget.editable) return;
    _mode = hit.rotate
        ? _DragMode.rotate
        : hit.handle != null
        ? _DragMode.resize
        : _DragMode.move;
    _start = e;
    _handle = hit.handle;
    _downMm = mm;
    _downPx = event.localPosition;
    _moved = false;
    if (hit.rotate) setState(() => _cursor = SystemMouseCursors.grabbing);
  }

  void _drag(PointerMoveEvent event) {
    final s = _start;
    final mode = _mode;
    if (s == null || mode == null) return;
    if (!_moved) {
      final slop = event.kind == PointerDeviceKind.touch ? 8.0 : 2.0;
      if ((event.localPosition - _downPx).distance < slop) return;
      _moved = true;
      // Cofnięcie zapisuje się raz, na początku ruchu.
      widget.onMoveStart();
    }
    final mm = _toMm(event.localPosition);
    widget.onMove(switch (mode) {
      _DragMode.move => keepOnLabel(s.copyWith(x: _snap(s.x + mm.dx - _downMm.dx), y: _snap(s.y + mm.dy - _downMm.dy)), widget.template),
      _DragMode.resize => _resize(s, _handle!, mm),
      _DragMode.rotate => _rotateTo(s, mm),
    });
  }

  void _up(PointerEvent _) {
    final rotating = _mode == _DragMode.rotate;
    _mode = null;
    _start = null;
    _handle = null;
    if (rotating) setState(() => _cursor = SystemMouseCursors.grab);
  }

  bool _fits(LabelElement e) {
    final b = e.bounds;
    final t = widget.template;
    const slack = 0.06;
    return b.left >= -slack && b.top >= -slack && b.right <= t.widthMm + slack && b.bottom <= t.heightMm + slack;
  }

  /// Zmiana rozmiaru uchwytem [h]: przeciwna krawędź (albo róg) stoi w miejscu, także przy obróconym elemencie.
  LabelElement _resize(LabelElement s, _Handle h, Offset mm) {
    final minSize = s.type == LabelElementType.line ? 0.2 : 1.0;
    final d = _turn(mm - _downMm, -s.radians);
    final corner = h.h != 0 && h.v != 0;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    // Rogi tekstu, kodu QR i logo zachowują proporcje (tekst rośnie razem z czcionką), z Shift bez proporcji;
    // ramka odwrotnie.
    final proportional = corner && (s.type == LabelElementType.box ? shift : !shift);
    var w = s.w;
    var height = s.h;
    var size = s.size;
    if (proportional) {
      // Rzut ruchu na przekątną od przeciwnego rogu.
      final v = Offset(h.h * s.w, h.v * s.h);
      final grabbed = v + d;
      var k = (grabbed.dx * v.dx + grabbed.dy * v.dy) / (v.dx * v.dx + v.dy * v.dy);
      k = math.max(k, minSize / math.min(s.w, s.h));
      w = math.max(minSize, _snap(s.w * k));
      k = w / s.w;
      height = s.h * k;
      if (s.type == LabelElementType.text) size = ((s.size * k) * 2).roundToDouble() / 2;
    } else {
      if (h.h != 0) w = math.max(minSize, _snap(s.w + h.h * d.dx));
      if (h.v != 0) height = math.max(minSize, _snap(s.h + h.v * d.dy));
    }

    LabelElement at(double f) {
      final nw = s.w + (w - s.w) * f;
      final nh = s.h + (height - s.h) * f;
      final c = s.center + _turn(Offset(h.h * (nw - s.w) / 2, h.v * (nh - s.h) / 2), s.radians);
      return s.copyWith(
        x: c.dx - nw / 2,
        y: c.dy - nh / 2,
        w: nw,
        h: nh,
        size: (s.size + (size - s.size) * f).clamp(4, 120).toDouble(),
      );
    }

    final next = at(1);
    if (_fits(next) || !_fits(s)) return next;
    // Najdalej, jak się da, bez wychodzenia poza etykietę.
    var lo = 0.0;
    var hi = 1.0;
    for (var i = 0; i < 18; i++) {
      final mid = (lo + hi) / 2;
      if (_fits(at(mid))) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return at(lo);
  }

  /// Obrót kółkiem: kąt jak ruch kursora wokół środka, co 15° (z Shift co 1°).
  LabelElement _rotateTo(LabelElement s, Offset mm) {
    final c = s.center;
    final from = math.atan2(_downMm.dy - c.dy, _downMm.dx - c.dx);
    final to = math.atan2(mm.dy - c.dy, mm.dx - c.dx);
    final step = HardwareKeyboard.instance.isShiftPressed ? 1.0 : 15.0;
    final deg = ((s.rotation + (to - from) * 180 / math.pi) / step).roundToDouble() * step;
    return keepOnLabel(s.copyWith(rotation: deg), widget.template);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.template;
    return LayoutBuilder(
      builder: (context, box) {
        const pad = 40.0;
        final scale = math.min(
          math.min((box.maxWidth - pad * 2) / t.widthMm, (box.maxHeight - pad * 2) / t.heightMm),
          9.0,
        ).clamp(1.0, 9.0);
        final size = Size(t.widthMm * scale, t.heightMm * scale);
        _scale = scale;
        _origin = Offset((box.maxWidth - size.width) / 2, (box.maxHeight - size.height) / 2);
        return MouseRegion(
          cursor: _cursor,
          onHover: (e) => _hover(e.localPosition),
          onExit: (_) {
            if (_hoverId != null) setState(() => _hoverId = null);
          },
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _down,
            onPointerMove: _drag,
            onPointerUp: _up,
            onPointerCancel: _up,
            child: SizedBox(
              width: box.maxWidth,
              height: box.maxHeight,
              child: Stack(
                children: [
                  Positioned.fromRect(
                    rect: _origin & size,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 18, offset: Offset(0, 6))],
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: CustomPaint(
                          painter: _LabelPainter(template: t, values: widget.values, logo: widget.logo, scale: scale),
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _OverlayPainter(
                          template: t,
                          selectedId: widget.selectedId,
                          hoverId: _hoverId,
                          editable: widget.editable,
                          scale: scale,
                          origin: _origin,
                          accent: AppColors.accentFill,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Obrysy elementów, zaznaczenie z uchwytami i kółkiem obrotu (nad etykietą, razem z obrotem elementów).
class _OverlayPainter extends CustomPainter {
  _OverlayPainter({
    required this.template,
    required this.selectedId,
    required this.hoverId,
    required this.editable,
    required this.scale,
    required this.origin,
    required this.accent,
  });

  final LabelTemplate template;
  final String? selectedId;
  final String? hoverId;
  final bool editable;
  final double scale;
  final Offset origin;
  final Color accent;

  Offset _px(Offset mm) => origin + mm * scale;

  Path _outline(LabelElement e) {
    final corners = [
      for (final (h, v) in const [(-1, -1), (1, -1), (1, 1), (-1, 1)]) _px(_fromLocal(e, Offset(h * e.w / 2, v * e.h / 2))),
    ];
    return Path()..addPolygon(corners, true);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final faint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0x26000000);
    LabelElement? selected;
    for (final e in template.elements) {
      if (e.id == selectedId) {
        selected = e;
        continue;
      }
      canvas.drawPath(
        _outline(e),
        e.id == hoverId && editable
            ? (Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1
                ..color = accent.withValues(alpha: 0.6))
            : faint,
      );
    }
    final e = selected;
    if (e == null) return;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = accent;
    canvas.drawPath(_outline(e), line);
    if (!editable) return;
    final fill = Paint()..color = const Color(0xFFFFFFFF);
    // Kółko obrotu na kresce nad środkiem górnej krawędzi.
    final top = _px(_fromLocal(e, Offset(0, -e.h / 2)));
    final knob = _px(_fromLocal(e, Offset(0, -e.h / 2 - _rotateGapPx / scale)));
    canvas.drawLine(top, knob, line);
    canvas.drawCircle(knob, 5, fill);
    canvas.drawCircle(knob, 5, line);
    for (final h in _handlesOf(e)) {
      final at = _px(_fromLocal(e, Offset(h.h * e.w / 2, h.v * e.h / 2)));
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.rotate(e.radians);
      final r = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 9, height: 9), const Radius.circular(2));
      canvas.drawRRect(r, fill);
      canvas.drawRRect(r, line);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_OverlayPainter old) =>
      old.template != template ||
      old.selectedId != selectedId ||
      old.hoverId != hoverId ||
      old.editable != editable ||
      old.scale != scale ||
      old.origin != origin ||
      old.accent != accent;
}

class _LabelPainter extends CustomPainter {
  _LabelPainter({required this.template, required this.values, required this.logo, required this.scale});

  final LabelTemplate template;
  final Map<String, String> values;
  final ui.Image? logo;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) => paintLabel(canvas, template, values, scale: scale, logo: logo);

  @override
  bool shouldRepaint(_LabelPainter old) =>
      old.template != template || old.values != values || old.logo != logo || old.scale != scale;
}

/// Podgląd wydruku: etykieta zamieniona na punkty drukarki (to, co naprawdę pójdzie na papier).
class _RasterPreview extends StatefulWidget {
  const _RasterPreview({required this.template, required this.values, required this.logo});

  final LabelTemplate template;
  final Map<String, String> values;
  final ui.Image? logo;

  @override
  State<_RasterPreview> createState() => _RasterPreviewState();
}

class _RasterPreviewState extends State<_RasterPreview> {
  ui.Image? _image;
  int _version = 0;

  @override
  void initState() {
    super.initState();
    _render();
  }

  @override
  void didUpdateWidget(_RasterPreview old) {
    super.didUpdateWidget(old);
    if (old.template.signature != widget.template.signature || old.values != widget.values || old.logo != widget.logo) {
      _render();
    }
  }

  Future<void> _render() async {
    final version = ++_version;
    final raster = await rasterizeLabel(widget.template, widget.values, logo: widget.logo);
    final image = await labelRasterImage(raster);
    if (!mounted || version != _version) {
      image.dispose();
      return;
    }
    setState(() {
      _image?.dispose();
      _image = image;
    });
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (image == null) return const LoadingView();
    final t = widget.template;
    return LayoutBuilder(
      builder: (context, box) {
        const pad = 40.0;
        final scale = math.min(
          math.min((box.maxWidth - pad * 2) / t.widthMm, (box.maxHeight - pad * 2) / t.heightMm),
          9.0,
        ).clamp(1.0, 9.0);
        return Center(
          child: Container(
            width: t.widthMm * scale,
            height: t.heightMm * scale,
            decoration: const BoxDecoration(
              boxShadow: [BoxShadow(color: Color(0x40000000), blurRadius: 18, offset: Offset(0, 6))],
            ),
            child: RawImage(image: image, fit: BoxFit.fill, filterQuality: FilterQuality.none),
          ),
        );
      },
    );
  }
}

/// Liczba w milimetrach (albo punktach), zatwierdzana Enterem albo wyjściem z pola.
class _NumField extends StatefulWidget {
  const _NumField({
    required this.label,
    required this.value,
    required this.onChanged,
    this.suffix = 'mm',
    this.min = 0,
    this.max = 500,
    this.enabled = true,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  final String suffix;
  final double min;
  final double max;
  final bool enabled;

  @override
  State<_NumField> createState() => _NumFieldState();
}

class _NumFieldState extends State<_NumField> {
  late final _controller = TextEditingController(text: _mm(widget.value));
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(_NumField old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && old.value != widget.value) _controller.text = _mm(widget.value);
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _commit() {
    final v = _parseMm(_controller.text);
    if (v == null) {
      _controller.text = _mm(widget.value);
      return;
    }
    final clamped = v.clamp(widget.min, widget.max).toDouble();
    _controller.text = _mm(clamped);
    if (clamped != widget.value) widget.onChanged(clamped);
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      focusNode: _focus,
      enabled: widget.enabled,
      style: const TextStyle(fontFeatures: _tabular),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')), LengthLimitingTextInputFormatter(6)],
      decoration: InputDecoration(labelText: widget.label, suffixText: widget.suffix, isDense: true),
      onSubmitted: (_) => _commit(),
    );
  }
}

/// Bez zaznaczonego elementu: rozmiar etykiety (z gotowymi rozmiarami) i lista elementów.
class _TemplateInspector extends StatelessWidget {
  const _TemplateInspector({
    required this.template,
    required this.editable,
    required this.onChanged,
    required this.onSelect,
  });

  final LabelTemplate template;
  final bool editable;
  final ValueChanged<LabelTemplate> onChanged;
  final ValueChanged<String> onSelect;

  static const _presets = [(100, 50), (100, 100), (100, 150), (60, 40), (58, 40), (50, 30)];

  @override
  Widget build(BuildContext context) {
    final t = template;
    final text = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Rozmiar etykiety', style: text.titleSmall),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _NumField(
                label: 'Szerokość',
                value: t.widthMm.toDouble(),
                min: LabelTemplate.minWidth.toDouble(),
                max: LabelTemplate.maxWidth.toDouble(),
                enabled: editable,
                onChanged: (v) => onChanged(t.copyWith(widthMm: v.round())),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _NumField(
                label: 'Wysokość',
                value: t.heightMm.toDouble(),
                min: LabelTemplate.minHeight.toDouble(),
                max: LabelTemplate.maxHeight.toDouble(),
                enabled: editable,
                onChanged: (v) => onChanged(t.copyWith(heightMm: v.round())),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (w, h) in _presets)
              ChoiceChip(
                label: Text('$w × $h', style: const TextStyle(fontFeatures: _tabular)),
                selected: t.widthMm == w && t.heightMm == h,
                onSelected: editable ? (_) => onChanged(t.copyWith(widthMm: w, heightMm: h)) : null,
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'Taki jak etykiety w drukarce. Elementy nie zmieniają rozmiaru razem z etykietą.',
            style: text.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
        ),
        const SizedBox(height: 20),
        Text('Elementy', style: text.titleSmall),
        const SizedBox(height: 6),
        if (t.elements.isEmpty)
          Text('Pusta etykieta. Dodaj tekst, linię albo kod QR przyciskami nad etykietą.', style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
        for (final e in t.elements.reversed)
          InkWell(
            onTap: () => onSelect(e.id),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
              child: Row(
                children: [
                  Glyph(e.type.icon, size: 16, color: AppColors.textMuted),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      e.type == LabelElementType.text || e.type == LabelElementType.qr
                          ? (e.text.trim().isEmpty ? e.type.label : e.text.replaceAll('\n', ' '))
                          : e.type.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Właściwości zaznaczonego elementu: treść z polami, czcionka, wyrównanie, położenie i rozmiar.
class _ElementInspector extends StatefulWidget {
  const _ElementInspector({
    super.key,
    required this.element,
    required this.template,
    required this.editable,
    required this.onChanged,
    required this.onRotate,
    required this.onDelete,
    required this.onDuplicate,
    required this.onClose,
  });

  final LabelElement element;
  final LabelTemplate template;
  final bool editable;
  final ValueChanged<LabelElement> onChanged;

  /// Obrót o podaną liczbę stopni (przyciski ±90°).
  final ValueChanged<double> onRotate;
  final VoidCallback onDelete;
  final VoidCallback onDuplicate;
  final VoidCallback onClose;

  @override
  State<_ElementInspector> createState() => _ElementInspectorState();
}

class _ElementInspectorState extends State<_ElementInspector> {
  late final _text = TextEditingController(text: widget.element.text);
  Timer? _debounce;

  @override
  void didUpdateWidget(_ElementInspector old) {
    super.didUpdateWidget(old);
    // Cofnięcie zmienia tekst z zewnątrz.
    if (widget.element.text != _text.text && _debounce?.isActive != true) _text.text = widget.element.text;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _textChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () => widget.onChanged(widget.element.copyWith(text: value)));
  }

  void _insert(String key) {
    final token = '{$key}';
    final sel = _text.selection;
    final value = _text.text;
    final start = sel.isValid ? sel.start : value.length;
    final end = sel.isValid ? sel.end : value.length;
    final next = value.replaceRange(start, end, token);
    _text.value = TextEditingValue(text: next, selection: TextSelection.collapsed(offset: start + token.length));
    _debounce?.cancel();
    widget.onChanged(widget.element.copyWith(text: next));
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.element;
    final t = widget.template;
    final text = Theme.of(context).textTheme;
    final on = widget.editable;
    final hasText = e.type == LabelElementType.text || e.type == LabelElementType.qr;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Glyph(e.type.icon, size: 18, color: AppColors.textMuted),
            const SizedBox(width: 10),
            Expanded(child: Text(e.type.label, style: text.titleSmall)),
            if (on) ...[
              IconButton(tooltip: 'Duplikuj (Ctrl+D)', onPressed: widget.onDuplicate, icon: const Glyph(AppIcons.copy, size: 16)),
              DeleteButton(onPressed: widget.onDelete),
            ],
            IconButton(tooltip: 'Zamknij (Esc)', onPressed: widget.onClose, icon: const Glyph(AppIcons.close, size: 16)),
          ],
        ),
        const SizedBox(height: 12),
        if (hasText) ...[
          TextField(
            controller: _text,
            enabled: on,
            minLines: e.type == LabelElementType.text ? 2 : 1,
            maxLines: 5,
            decoration: InputDecoration(
              labelText: e.type == LabelElementType.qr ? 'Treść kodu' : 'Tekst',
              helperText: 'Pola w klamrach wstawi zamówienie, np. #{numer}.',
              helperMaxLines: 2,
            ),
            onChanged: _textChanged,
          ),
          const SizedBox(height: 10),
          Text('Wstaw pole', style: text.labelMedium?.copyWith(color: AppColors.textMuted)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final f in labelFields)
                if (t.per == LabelPer.item || (f.key != 'danie' && f.key != 'dodatki' && f.key != 'sztuka'))
                  ActionChip(
                    label: Text(f.label),
                    tooltip: '{${f.key}}',
                    onPressed: on ? () => _insert(f.key) : null,
                  ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        if (e.type == LabelElementType.text) ...[
          Row(
            children: [
              Expanded(
                child: _NumField(
                  label: 'Czcionka',
                  suffix: 'pt',
                  value: e.size,
                  min: 4,
                  max: 120,
                  enabled: on,
                  onChanged: (v) => widget.onChanged(e.copyWith(size: v)),
                ),
              ),
              const SizedBox(width: 8),
              _ToggleIcon(
                icon: AppIcons.textBold,
                tooltip: 'Pogrubienie',
                selected: e.bold,
                onTap: on ? () => widget.onChanged(e.copyWith(bold: !e.bold)) : null,
              ),
              for (final a in LabelAlign.values)
                _ToggleIcon(
                  icon: a.icon,
                  tooltip: a.label,
                  selected: e.align == a,
                  onTap: on ? () => widget.onChanged(e.copyWith(align: a)) : null,
                ),
            ],
          ),
          const SizedBox(height: 10),
          _SwitchRow(
            title: 'Biały napis na czarnym',
            value: e.invert,
            onChanged: on ? (v) => widget.onChanged(e.copyWith(invert: v)) : null,
          ),
          _SwitchRow(
            title: 'Zmniejsz, gdy się nie mieści',
            description: 'Długie nazwy dań i adresy zmieszczą się w polu.',
            value: e.fit,
            onChanged: on ? (v) => widget.onChanged(e.copyWith(fit: v)) : null,
          ),
        ],
        if (e.type == LabelElementType.box) ...[
          _NumField(
            label: 'Grubość obrysu',
            value: e.stroke,
            min: 0.1,
            max: 5,
            enabled: on && !e.fill,
            onChanged: (v) => widget.onChanged(e.copyWith(stroke: v)),
          ),
          const SizedBox(height: 8),
          _SwitchRow(
            title: 'Wypełniona na czarno',
            description: 'Pod białym napisem albo jako pasek.',
            value: e.fill,
            onChanged: on ? (v) => widget.onChanged(e.copyWith(fill: v)) : null,
          ),
        ],
        if (e.type == LabelElementType.logo)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'Logo lokalu, w odcieniach szarości z punktów. Najlepiej wychodzi ciemne logo na przezroczystym tle.',
              style: text.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
          ),
        if (e.type == LabelElementType.line)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'Linia pozioma: grubość to wysokość, pionowa: szerokość.',
              style: text.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
          ),
        Text('Położenie i rozmiar', style: text.labelMedium?.copyWith(color: AppColors.textMuted)),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _NumField(
                label: 'Od lewej',
                value: e.x,
                max: t.widthMm.toDouble(),
                enabled: on,
                onChanged: (v) => widget.onChanged(e.copyWith(x: v)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _NumField(
                label: 'Od góry',
                value: e.y,
                max: t.heightMm.toDouble(),
                enabled: on,
                onChanged: (v) => widget.onChanged(e.copyWith(y: v)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _NumField(
                label: 'Szerokość',
                value: e.w,
                min: 0.2,
                max: t.widthMm.toDouble(),
                enabled: on,
                onChanged: (v) => widget.onChanged(e.copyWith(w: v)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _NumField(
                label: 'Wysokość',
                value: e.h,
                min: 0.2,
                max: t.heightMm.toDouble(),
                enabled: on,
                onChanged: (v) => widget.onChanged(e.copyWith(h: v)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _NumField(
                label: 'Obrót',
                suffix: '°',
                value: e.rotation,
                max: 360,
                enabled: on,
                onChanged: (v) => widget.onChanged(keepOnLabel(e.copyWith(rotation: v), t)),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Obróć o 90° w lewo (Shift+R)',
              onPressed: on ? () => widget.onRotate(-90) : null,
              icon: Transform.flip(flipX: true, child: const Glyph(AppIcons.arrowsClockwise, size: 18)),
            ),
            IconButton(
              tooltip: 'Obróć o 90° w prawo (R)',
              onPressed: on ? () => widget.onRotate(90) : null,
              icon: const Glyph(AppIcons.arrowsClockwise, size: 18),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            'Położenie i rozmiar to element przed obrotem; obraca się wokół swojego środka.',
            style: text.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
        ),
      ],
    );
  }
}

/// Przycisk z ikoną, który zostaje wciśnięty (pogrubienie, wyrównanie).
class _ToggleIcon extends StatelessWidget {
  const _ToggleIcon({required this.icon, required this.tooltip, required this.selected, required this.onTap});

  final AppIconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 34,
          height: PanelTheme.controlHeight,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? AppColors.accentTint : null,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Glyph(icon, size: 18, color: selected ? AppColors.accent : AppColors.textMuted),
        ),
      ),
    );
  }
}
