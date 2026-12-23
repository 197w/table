import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/ingredient_links.dart';
import '../../data/models.dart';
import '../../shared/panel_select.dart';
import '../../shared/side_panel.dart';

/// Pozycje w menu połączone ze składnikiem, zmieniane w oknie składnika (22.12.2026, prośba użytkownika: „możliwość
/// podłączenia składnika z pozycją w menu od razu przy dodawaniu i edytowaniu składnika; składnik może występować
/// w kilku pozycjach”). To te same receptury co „Składniki” w oknie dania w Menu.
class IngredientLinksDraft {
  IngredientLinksDraft._(this.sections, this.rows, this._saved);

  /// Połączenia składnika [itemId] z wczytanego menu. Null: nowy składnik, jeszcze bez połączeń.
  factory IngredientLinksDraft.fromMenu(List<MenuSection> sections, String? itemId) {
    final rows = <IngredientDishRow>[
      if (itemId != null)
        for (final s in sections)
          for (final dish in s.items)
            for (final line in dish.ingredients)
              if (line.itemId == itemId) IngredientDishRow(dish, line),
    ];
    return IngredientLinksDraft._(sections, rows, {for (final r in rows) r.dish.id: (r.amountValue, r.unit!)});
  }

  final List<MenuSection> sections;
  final List<IngredientDishRow> rows;

  /// Połączenia z bazy, żeby bez zmian nic nie zapisywać.
  Map<String, (double?, InventoryUnit)> _saved;

  /// Czy coś zmieniono. [unit]: jednostka składnika, od niej zależy jednostka porcji ([IngredientDishRow.unitFor]).
  bool changed(InventoryUnit unit) =>
      rows.length != _saved.length || rows.any((r) => _saved[r.dish.id] != (r.amountValue, r.unitFor(unit)));

  List<IngredientLink> links(InventoryUnit unit) => [
    for (final r in rows) (menuItemId: r.dish.id, amount: r.amountValue!, unit: r.unitFor(unit)),
  ];

  /// Po zapisie: bieżące połączenia to te z bazy.
  void markSaved(InventoryUnit unit) => _saved = {for (final r in rows) r.dish.id: (r.amountValue, r.unitFor(unit))};

  /// Wybrane pozycje: nowe dochodzą bez ilości, odznaczone znikają, a reszta zostaje z wpisaną ilością.
  void select(Set<String> dishIds) {
    for (final gone in rows.where((r) => !dishIds.contains(r.dish.id)).toList()) {
      remove(gone);
    }
    final had = {for (final r in rows) r.dish.id};
    for (final s in sections) {
      for (final dish in s.items) {
        if (dishIds.contains(dish.id) && had.add(dish.id)) rows.add(IngredientDishRow(dish));
      }
    }
  }

  void remove(IngredientDishRow row) {
    rows.remove(row);
    // Pole jest jeszcze na ekranie do końca klatki.
    WidgetsBinding.instance.addPostFrameCallback((_) => row.dispose());
  }

  void dispose() {
    for (final r in rows) {
      r.dispose();
    }
  }
}

/// Jedna pozycja w menu z ilością składnika na porcję.
class IngredientDishRow {
  IngredientDishRow(this.dish, [RecipeLine? line])
    : unit = line?.unit,
      amount = TextEditingController(text: line == null ? '' : inventoryNumber(line.amount));

  final MenuItem dish;

  /// Wybrana jednostka porcji. Null: jeszcze nie wybrana.
  InventoryUnit? unit;
  final TextEditingController amount;

  /// Jednostka porcji przy składniku liczonym w [item]: wybrana, a gdy do niego nie pasuje (albo jej nie wybrano),
  /// mniejsza jednostka składnika (ml dla litrów, g dla kilogramów).
  InventoryUnit unitFor(InventoryUnit item) => item.compatible.contains(unit) ? unit! : item.portion;

  double? get amountValue => parseInventoryNumber(amount.text);

  /// Baza trzyma trzy miejsca po przecinku.
  bool get valid => (amountValue ?? 0) >= 0.001 && amountValue! <= 1000000;

  void dispose() => amount.dispose();
}

/// Część okna składnika: lista połączonych pozycji z ilością na porcję.
class IngredientMenuItems extends StatelessWidget {
  const IngredientMenuItems({
    super.key,
    required this.draft,
    required this.unit,
    required this.editable,
    required this.showErrors,
    required this.onChanged,
    required this.onRetry,
    this.error,
  });

  /// Null: menu się wczytuje albo ([error]) nie udało się go wczytać.
  final IngredientLinksDraft? draft;

  /// Jednostka wybrana dla składnika.
  final InventoryUnit unit;

  /// Zmienia osoba z uprawnieniem „Edycja menu”, reszta widzi listę.
  final bool editable;

  /// Po próbie zapisu: zaznacza pozycje bez ilości.
  final bool showErrors;
  final VoidCallback onChanged;
  final VoidCallback onRetry;
  final Object? error;

  Future<void> _pick(BuildContext context, IngredientLinksDraft draft) async {
    final picked = await showDialog<Set<String>>(
      context: context,
      builder: (_) => DishPickerDialog(sections: draft.sections, selected: {for (final r in draft.rows) r.dish.id}),
    );
    if (picked == null) return;
    draft.select(picked);
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(color: AppColors.textMuted);
    final draft = this.draft;
    final hasDishes = draft?.sections.any((s) => s.items.isNotEmpty) ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Pozycje w menu', style: text.titleSmall),
                  Text(
                    'Ile składnika zużywa jedna porcja. Po sprzedaży panel odejmie to ze stanu.',
                    style: muted,
                  ),
                ],
              ),
            ),
            if (editable && hasDishes) ...[
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: () => _pick(context, draft!),
                icon: const Glyph(AppIcons.plus, size: 16),
                label: const Text('Połącz'),
              ),
            ],
          ],
        ),
        if (draft == null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: error == null
                ? Text('Wczytywanie menu…', style: muted)
                : Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Nie udało się wczytać menu. Składnik można zapisać, połączenia zostaną bez zmian.',
                          style: text.bodySmall?.copyWith(color: AppColors.error),
                        ),
                      ),
                      TextButton(onPressed: onRetry, child: const Text('Spróbuj ponownie')),
                    ],
                  ),
          )
        else if (!hasDishes)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('W menu nie ma jeszcze żadnej pozycji.', style: muted),
          )
        else if (draft.rows.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              editable
                  ? 'Nie jest połączony z żadną pozycją.'
                  : 'Nie jest połączony z żadną pozycją. Łączy osoba z uprawnieniem „Edycja menu”.',
              style: muted,
            ),
          )
        else
          for (final row in draft.rows) ...[
            const SizedBox(height: 8),
            _DishRow(
              key: ObjectKey(row),
              row: row,
              unit: unit,
              editable: editable,
              error: showErrors && !row.valid,
              onChanged: onChanged,
              onRemove: () {
                draft.remove(row);
                onChanged();
              },
            ),
          ],
      ],
    );
  }
}

class _DishRow extends StatelessWidget {
  const _DishRow({
    super.key,
    required this.row,
    required this.unit,
    required this.editable,
    required this.error,
    required this.onChanged,
    required this.onRemove,
  });

  final IngredientDishRow row;
  final InventoryUnit unit;
  final bool editable;
  final bool error;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final name = Text(row.dish.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.bodyMedium);
    final rowUnit = row.unitFor(unit);
    if (!editable) {
      return Row(
        children: [
          Expanded(child: name),
          const SizedBox(width: 12),
          Text('${row.amount.text} ${rowUnit.label}', style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: name),
            const SizedBox(width: 12),
            SizedBox(
              width: 104,
              child: Semantics(
                label: 'Ilość na porcję: ${row.dish.name}',
                child: TextField(
                  controller: row.amount,
                  textAlign: TextAlign.right,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
                  decoration: sheetInput(hint: 'Ilość'),
                  onChanged: (_) => onChanged(),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 84,
              child: unit.compatible.length > 1
                  ? PanelSelect<InventoryUnit>(
                      // Pole pamięta wybór samo, więc zmiana jednostki składnika wymaga nowego.
                      key: ValueKey(unit),
                      initialValue: rowUnit,
                      decoration: sheetInput(),
                      items: [for (final u in unit.compatible) DropdownMenuItem(value: u, child: Text(u.label))],
                      onChanged: (u) {
                        row.unit = u;
                        onChanged();
                      },
                    )
                  : Text(rowUnit.label, style: text.bodyMedium),
            ),
            IconButton(tooltip: 'Odłącz', icon: const Glyph(AppIcons.close, size: 16), onPressed: onRemove),
          ],
        ),
        if (error)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Wpisz, ile składnika zużywa jedna porcja, albo odłącz pozycję.',
              style: text.bodySmall?.copyWith(color: AppColors.error),
            ),
          ),
      ],
    );
  }
}

/// Wybór pozycji z menu: wyszukiwanie i pola wyboru w działach. Zwraca numery zaznaczonych, null po „Anuluj”.
class DishPickerDialog extends StatefulWidget {
  const DishPickerDialog({super.key, required this.sections, required this.selected});

  final List<MenuSection> sections;
  final Set<String> selected;

  @override
  State<DishPickerDialog> createState() => _DishPickerDialogState();
}

class _DishPickerDialogState extends State<DishPickerDialog> {
  late final _selected = {...widget.selected};
  String _query = '';

  void _toggle(String id) => setState(() => _selected.contains(id) ? _selected.remove(id) : _selected.add(id));

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final q = _fold(_query.trim());
    // Wyszukiwanie po nazwie pozycji albo działu.
    final groups = [
      for (final s in widget.sections)
        (s, [for (final i in s.items) if (q.isEmpty || _fold(i.name).contains(q) || _fold(s.name).contains(q)) i]),
    ].where((g) => g.$2.isNotEmpty).toList();
    return AlertDialog(
      title: const Text('Wybierz pozycje w menu'),
      content: SizedBox(
        width: 460,
        height: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              autofocus: true,
              onChanged: (v) => setState(() => _query = v),
              decoration: const InputDecoration(
                isDense: true,
                hintText: 'Szukaj pozycji albo działu',
                prefixIcon: Glyph(AppIcons.search, size: 18),
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: groups.isEmpty
                  ? Center(
                      child: Text(
                        'Nic nie pasuje do „${_query.trim()}”.',
                        style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                      ),
                    )
                  : ListView(
                      children: [
                        for (final (section, items) in groups) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
                            child: Text(section.name, style: text.labelMedium?.copyWith(color: AppColors.textMuted)),
                          ),
                          for (final dish in items)
                            InkWell(
                              onTap: () => _toggle(dish.id),
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                constraints: const BoxConstraints(minHeight: 40),
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                child: Row(
                                  children: [
                                    PanelCheck(value: _selected.contains(dish.id), onChanged: (_) => _toggle(dish.id)),
                                    const SizedBox(width: 12),
                                    Expanded(child: Text(dish.name, style: text.bodyMedium)),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          style: TextButton.styleFrom(foregroundColor: AppColors.textMuted),
          child: const Text('Anuluj'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _selected),
          child: Text(_selected.isEmpty ? 'Gotowe' : 'Gotowe (${_selected.length})'),
        ),
      ],
    );
  }
}

/// Małe litery bez polskich znaków, żeby „zurek” znalazło „Żurek”.
String _fold(String s) {
  const from = 'ąćęłńóśźż';
  const to = 'acelnoszz';
  final out = StringBuffer();
  for (final c in s.toLowerCase().split('')) {
    final i = from.indexOf(c);
    out.write(i < 0 ? c : to[i]);
  }
  return out.toString();
}
