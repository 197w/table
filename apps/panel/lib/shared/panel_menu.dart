import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import 'panel_select.dart';

/// Rozwijane menu panelu otwiera się od środka (10.12.2026, prośba użytkownika: „przyciski wyboru niech mają
/// animację otwierania od środka, a nie od lewego dolnego rogu”): panel lekko rośnie od swojego środka (0,92 → 1)
/// i pojawia się z przezroczystości w 160 ms. Przy „Ogranicz ruch” w systemie od razu.
///
/// Wspólne dla [PanelSelect] i [PanelPopupMenu] (zamiast `PopupMenuButton`, którego Flutter rozwija od rogu).
/// `MenuAnchor` dostaje przezroczysty styl ([panelMenuAnchorStyle]), a tło, ramkę, cień i przewijanie rysuje ten panel,
/// żeby rosło razem z treścią.
class PanelMenuPanel extends StatefulWidget {
  const PanelMenuPanel({
    super.key,
    required this.children,
    this.width,
    this.minWidth = 0,
    this.maxWidth = double.infinity,
    this.maxHeight = 320,
  });

  final List<Widget> children;

  /// Stała szerokość (np. szerokość pola wyboru). Null: szerokość treści między [minWidth] a [maxWidth].
  final double? width;
  final double minWidth;
  final double maxWidth;
  final double maxHeight;

  static const duration = Duration(milliseconds: 160);

  @override
  State<PanelMenuPanel> createState() => _PanelMenuPanelState();
}

class _PanelMenuPanelState extends State<PanelMenuPanel> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: PanelMenuPanel.duration);
  late final _curve = CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic);
  late final _scale = Tween<double>(begin: 0.92, end: 1).animate(_curve);

  // Własny kontroler: `MenuAnchor` ma swój przewijany widok, a dwa na jednym PrimaryScrollController psują pasek.
  final _scroll = ScrollController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller.isAnimating || _controller.isCompleted) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppColors.palette;
    final dark = p.brightness == Brightness.dark;
    final radius = BorderRadius.circular(12);
    final panel = DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? p.surfaceRaised : p.surface,
        borderRadius: radius,
        border: Border.all(color: p.ringStrong),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.45 : 0.16),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: widget.width ?? widget.minWidth,
            maxWidth: widget.width ?? widget.maxWidth,
            maxHeight: widget.maxHeight,
          ),
          child: SingleChildScrollView(
            controller: _scroll,
            primary: false,
            padding: const EdgeInsets.all(6),
            child: IntrinsicWidth(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: widget.children,
              ),
            ),
          ),
        ),
      ),
    );
    return FadeTransition(
      opacity: _curve,
      child: ScaleTransition(scale: _scale, alignment: Alignment.center, child: panel),
    );
  }
}

/// Przezroczysty styl `MenuAnchor` pod [PanelMenuPanel]: bez tła, cienia i odstępów, bo rysuje je panel.
MenuStyle panelMenuAnchorStyle({double? width, double maxHeight = 320}) => MenuStyle(
  backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
  surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
  shadowColor: const WidgetStatePropertyAll(Colors.transparent),
  elevation: const WidgetStatePropertyAll(0),
  padding: const WidgetStatePropertyAll(EdgeInsets.zero),
  shape: const WidgetStatePropertyAll(RoundedRectangleBorder()),
  minimumSize: WidgetStatePropertyAll(Size(width ?? 0, 0)),
  // Zapas na cień panelu nie jest potrzebny: cień rysuje się poza układem.
  maximumSize: WidgetStatePropertyAll(Size(width ?? double.infinity, maxHeight)),
);

/// Menu „⋯” i inne rozwijane menu panelu w miejsce `PopupMenuButton`, z tymi samymi pozycjami (`PopupMenuItem`,
/// `PopupMenuDivider`) i [onSelected]. Otwiera się pod przyciskiem (jak dotąd `PopupMenuPosition.under`), od środka
/// ([PanelMenuPanel]). Przycisk: [child] (kliknięcie w całość) albo [icon] (przycisk z ikoną w stylu [style]).
class PanelPopupMenu<T> extends StatefulWidget {
  const PanelPopupMenu({
    super.key,
    required this.itemBuilder,
    this.onSelected,
    this.tooltip,
    this.child,
    this.icon,
    this.style,
    this.enabled = true,
    this.offset = Offset.zero,
    this.constraints,
    this.maxHeight = 420,
  });

  final List<PopupMenuEntry<T>> Function(BuildContext context) itemBuilder;
  final ValueChanged<T>? onSelected;
  final String? tooltip;
  final Widget? child;
  final Widget? icon;
  final ButtonStyle? style;
  final bool enabled;

  /// Przesunięcie panelu względem dolnej krawędzi przycisku.
  final Offset offset;

  /// Najmniejsza i największa szerokość panelu (jak `PopupMenuButton.constraints`).
  final BoxConstraints? constraints;
  final double maxHeight;

  @override
  State<PanelPopupMenu<T>> createState() => _PanelPopupMenuState<T>();
}

class _PanelPopupMenuState<T> extends State<PanelPopupMenu<T>> {
  final _menu = MenuController();

  void _toggle() {
    if (!widget.enabled) return;
    _menu.isOpen ? _menu.close() : _menu.open();
  }

  List<Widget> _items(BuildContext context) => [
    for (final entry in widget.itemBuilder(context))
      switch (entry) {
        // Wyłączona pozycja bez wartości to nagłówek (np. imię i kod w menu pracownika), nie przycisk.
        PopupMenuItem<T>(value: null, enabled: false, :final padding, :final child) => Padding(
          padding: padding ?? const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: child,
        ),
        PopupMenuItem<T>(:final value, :final enabled, :final onTap, :final child) => MenuItemButton(
          onPressed: enabled
              ? () {
                  onTap?.call();
                  if (value is T) widget.onSelected?.call(value);
                }
              : null,
          style: panelMenuItemStyle(context),
          child: child ?? const SizedBox.shrink(),
        ),
        PopupMenuDivider() => Divider(height: 9, thickness: 1, color: AppColors.ring),
        _ => entry,
      },
  ];

  @override
  Widget build(BuildContext context) {
    final box = widget.constraints;
    return MenuAnchor(
      controller: _menu,
      // Cień panelu wychodzi poza jego krawędź.
      clipBehavior: Clip.none,
      alignmentOffset: widget.offset + const Offset(0, 4),
      style: panelMenuAnchorStyle(maxHeight: widget.maxHeight),
      menuChildren: [
        PanelMenuPanel(
          minWidth: box?.minWidth ?? 160,
          maxWidth: box?.maxWidth ?? 420,
          maxHeight: widget.maxHeight,
          children: _items(context),
        ),
      ],
      builder: (context, controller, _) {
        if (widget.child case final child?) {
          final button = InkWell(
            onTap: widget.enabled ? _toggle : null,
            borderRadius: BorderRadius.circular(10),
            mouseCursor: widget.enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
            child: child,
          );
          return widget.tooltip == null ? button : Tooltip(message: widget.tooltip, child: button);
        }
        return IconButton(
          tooltip: widget.tooltip,
          style: widget.style,
          onPressed: widget.enabled ? _toggle : null,
          icon: widget.icon ?? const Glyph(AppIcons.dotsVertical, size: 18),
        );
      },
    );
  }
}
