import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../app/platform.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../shared/panel_select.dart';
import '../../shared/panel_widgets.dart';
import 'export_csv.dart';
import 'export_day.dart';
import 'export_pdf.dart';

typedef ExportQuery = ({String restaurantId, DateTime month});

final exportMonthProvider = FutureProvider.autoDispose.family<MonthExport, ExportQuery>((ref, q) async {
  final json = await ref.watch(repositoryProvider).exportMonth(q.restaurantId, q.month);
  return MonthExport.fromJson(json);
});

/// Dzień do „Podsumowanie dnia + Inwentaryzacja”.
final exportDayProvider = FutureProvider.autoDispose.family<DayExport, DayQuery>(
  (ref, q) => ref.watch(repositoryProvider).exportDay(q.restaurantId, q.day),
);

/// Zapis pliku w miejscu wybranym przez użytkownika. [bytes] liczy się dopiero po wybraniu miejsca.
Future<void> _saveFile(
  BuildContext context, {
  required String name,
  required String ext,
  required Future<List<int>> Function() bytes,
}) async {
  if (!panelOnDesktop) {
    showMessage(context, 'Pliki zapisuje panel na komputerze.', tone: ToastTone.warning);
    return;
  }
  final location = await getSaveLocation(
    suggestedName: '$name.$ext',
    acceptedTypeGroups: [
      XTypeGroup(label: ext.toUpperCase(), extensions: [ext]),
    ],
  );
  if (location == null) return;
  try {
    final path = location.path.toLowerCase().endsWith('.$ext') ? location.path : '${location.path}.$ext';
    await File(path).writeAsBytes(await bytes(), flush: true);
    if (!context.mounted) return;
    showMessage(context, 'Zapisano: ${path.split(Platform.pathSeparator).last}.', tone: ToastTone.success);
  } catch (e) {
    if (context.mounted) showError(context, const AppFailure('Nie udało się zapisać pliku. Wybierz inny folder.'));
  }
}

/// Management → Eksport: na górze „Podsumowanie dnia + Inwentaryzacja” z wybranego dnia (14.12.2026), pod spodem
/// pliki PDF dla księgowej za wybrany miesiąc (rachunki z VAT, zestawienie dzienne, czas pracy z wynagrodzeniami,
/// petty cash). Obok mały przycisk CSV do Excela. Uprawnienie „Eksport”.
class ExportScreen extends ConsumerStatefulWidget {
  const ExportScreen({super.key});

  @override
  ConsumerState<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends ConsumerState<ExportScreen> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  String get _suffix => '${_month.year}-${_month.month.toString().padLeft(2, '0')}';

  /// Zapis tabeli z miesiąca: PDF (domyślnie) albo CSV.
  Future<void> _save(String name, ExportTable table, {bool csv = false}) => _saveFile(
    context,
    name: '$name-$_suffix',
    ext: csv ? 'csv' : 'pdf',
    bytes: () async => csv
        ? utf8.encode(table.csvText)
        : await exportPdf(
            table,
            restaurant: ref.read(currentRestaurantProvider)?.name ?? '',
            period: exportPeriod(_month),
          ),
  );

  @override
  Widget build(BuildContext context) {
    final restaurant = ref.watch(currentRestaurantProvider);
    if (restaurant == null) return const LoadingView();
    final query = (restaurantId: restaurant.id, month: _month);
    final async = ref.watch(exportMonthProvider(query));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          actions: [MonthSwitcher(month: _month, onChanged: (m) => setState(() => _month = m))],
        ),
        Expanded(
          child: async.when(
            skipLoadingOnReload: true,
            loading: () => const LoadingView(),
            error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(exportMonthProvider(query))),
            data: (e) {
              final hours = e.hours.fold(0, (s, h) => s + h.seconds);
              final payroll = e.hours.fold(0, (s, h) => s + (h.earningsGrosze ?? 0));
              final petty = e.petty.fold(0, (s, p) => s + (p.out ? -p.amountGrosze : p.amountGrosze));
              final days = {for (final o in e.orders) csvDate(o.closedAt)}.length;
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(32, 0, 32, 32),
                child: LayoutBuilder(
                  builder: (context, box) {
                    final width = (box.maxWidth - 16) / 2;
                    return Wrap(
                      spacing: 16,
                      runSpacing: 16,
                      children: [
                        SizedBox(
                          width: box.maxWidth,
                          child: DayExportCard(key: ValueKey(restaurant.id), restaurantId: restaurant.id),
                        ),
                        SizedBox(
                          width: width,
                          child: _ExportCard(
                            title: 'Sprzedaż: rachunki',
                            icon: AppIcons.receipt,
                            color: TileColors.green,
                            value: Fmt.price(e.revenueGrosze),
                            detail: '${e.orders.length} rachunków · stawki VAT, płatności, rabaty i napiwki',
                            onSave: e.orders.isEmpty
                                ? null
                                : ({bool csv = false}) => _save('sprzedaz-rachunki', salesTable(e), csv: csv),
                          ),
                        ),
                        SizedBox(
                          width: width,
                          child: _ExportCard(
                            title: 'Sprzedaż: dzień po dniu',
                            icon: AppIcons.calendarDots,
                            color: TileColors.blue,
                            value: '$days dni',
                            detail: 'Zestawienie dzienne z VAT i formami płatności',
                            onSave: e.orders.isEmpty
                                ? null
                                : ({bool csv = false}) => _save('sprzedaz-dzienna', dailyTable(e), csv: csv),
                          ),
                        ),
                        SizedBox(
                          width: width,
                          child: _ExportCard(
                            title: 'Czas pracy i wynagrodzenia',
                            icon: AppIcons.clockUser,
                            color: TileColors.violet,
                            value: '${(hours / 3600).toStringAsFixed(1).replaceAll('.', ',')} h',
                            detail: '${e.hours.length} pracowników · brutto ${Fmt.price(payroll)}',
                            onSave: e.hours.isEmpty
                                ? null
                                : ({bool csv = false}) => _save('czas-pracy', hoursTable(e), csv: csv),
                          ),
                        ),
                        SizedBox(
                          width: width,
                          child: _ExportCard(
                            title: 'Petty cash',
                            icon: AppIcons.coins,
                            color: TileColors.amber,
                            value: '${petty < 0 ? '−' : '+'}${Fmt.price(petty.abs())}',
                            detail: '${e.petty.length} wpisów',
                            onSave: e.petty.isEmpty
                                ? null
                                : ({bool csv = false}) => _save('petty-cash', pettyTable(e), csv: csv),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// „Podsumowanie dnia + Inwentaryzacja”: dzień, inwentaryzacja (podpowiada się ta z wybranego dnia) i zapis jednego
/// pliku z podsumowaniem dnia, brakami i nadwyżkami.
class DayExportCard extends ConsumerStatefulWidget {
  const DayExportCard({super.key, required this.restaurantId});

  final String restaurantId;

  @override
  ConsumerState<DayExportCard> createState() => _DayExportCardState();
}

class _DayExportCardState extends ConsumerState<DayExportCard> {
  /// Wybrany dzień; null: bieżący dzień lokalu.
  DateTime? _picked;

  /// Wybrana inwentaryzacja; [_auto]: podpowiadana, pusty napis: bez inwentaryzacji.
  static const _auto = 'auto';
  String _countId = _auto;

  void _show(DateTime day, DateTime today) => setState(() {
    _picked = day == today ? null : day;
    _countId = _auto;
  });

  Future<void> _pickDay(DateTime day, DateTime today) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: day,
      firstDate: today.subtract(const Duration(days: 730)),
      lastDate: today,
    );
    if (picked != null) _show(dateOnly(picked), today);
  }

  Future<void> _save(DateTime day, DaySummary summary, InventoryCount? count, {required bool csv}) {
    final tables = dayExportTables(summary, count);
    return _saveFile(
      context,
      name: 'podsumowanie-dnia-${csvDate(day)}',
      ext: csv ? 'csv' : 'pdf',
      bytes: () async => csv
          ? utf8.encode(dayExportCsv(tables))
          : await exportPdfDocument(
              title: count == null ? 'Podsumowanie dnia' : 'Podsumowanie dnia + Inwentaryzacja',
              restaurant: ref.read(currentRestaurantProvider)?.name ?? '',
              period: '${Fmt.capitalize(Fmt.dayLong(day))} ${day.year}',
              notes: dayExportNotes(day, summary, count),
              tables: tables,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final today = ref.watch(businessDayProvider(widget.restaurantId).select((d) => d.openDay));
    final picked = _picked;
    final day = picked != null && picked.isBefore(today) ? picked : today;
    final query = (restaurantId: widget.restaurantId, day: day);
    final async = ref.watch(exportDayProvider(query));
    final data = async.value;
    final counts = data?.counts ?? const <InventoryCount>[];
    final suggested = inventoryCountFor(day, counts);
    final count = _countId == _auto ? suggested : counts.where((c) => c.id == _countId).firstOrNull;
    final fiscal = data?.summary.report?.fiscalGrosze;
    final detail = async.hasError
        ? 'Nie udało się pobrać danych tego dnia.'
        : data == null
        ? 'Wczytywanie…'
        : [
            'Obrót ${Fmt.price(data.summary.revenueGrosze)}',
            if (fiscal == null) 'bez raportu dobowego' else 'raport dobowy ${Fmt.price(fiscal)}',
            if (count == null)
              counts.isEmpty ? 'brak zakończonej inwentaryzacji z tego tygodnia' : 'bez inwentaryzacji'
            else
              'brakuje ${inventoryMissing(count).length}, nadwyżki ${inventorySurplus(count).length}',
          ].join(' · ');

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            const IconBadge(AppIcons.package, color: TileColors.green, size: 44),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Podsumowanie dnia + Inwentaryzacja', style: text.titleMedium),
                  const SizedBox(height: 2),
                  Text(detail, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      StepSwitcher(
                        label: '${Fmt.capitalize(Fmt.dayShort(day))}${day == today ? ' · dziś' : ''}',
                        labelWidth: 150,
                        previousTooltip: 'Poprzedni dzień',
                        nextTooltip: 'Następny dzień',
                        onPrevious: () => _show(DateTime(day.year, day.month, day.day - 1), today),
                        onNext: day == today ? null : () => _show(DateTime(day.year, day.month, day.day + 1), today),
                        resetTooltip: 'Wróć do bieżącego dnia',
                        onReset: day == today ? null : () => _show(today, today),
                        extras: [(AppIcons.calendar, 'Wybierz dzień', () => _pickDay(day, today))],
                      ),
                      SizedBox(
                        width: 350,
                        child: PanelSelect<String>(
                          key: ValueKey('${csvDate(day)}-${counts.length}'),
                          initialValue: count?.id ?? '',
                          onChanged: data == null ? null : (v) => setState(() => _countId = v ?? ''),
                          items: [
                            for (final c in counts)
                              DropdownMenuItem(value: c.id, child: Text('Inwentaryzacja ${inventoryCountWhen(c)}')),
                            const DropdownMenuItem(value: '', child: Text('Bez inwentaryzacji')),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (async.hasError)
              TextButton(
                onPressed: () => ref.invalidate(exportDayProvider(query)),
                child: const Text('Spróbuj ponownie'),
              )
            else ...[
              IconButton(
                tooltip: 'Zapisz CSV (Excel)',
                onPressed: data == null ? null : () => _save(day, data.summary, count, csv: true),
                icon: Glyph(AppIcons.fileCsv, size: 18, color: data == null ? AppColors.textDisabled : AppColors.textMuted),
              ),
              const SizedBox(width: 4),
              FilledButton.icon(
                onPressed: data == null ? null : () => _save(day, data.summary, count, csv: false),
                icon: const Glyph(AppIcons.fileArrowDown, size: 18),
                label: const Text('Zapisz PDF'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ExportCard extends StatelessWidget {
  const _ExportCard({
    required this.title,
    required this.icon,
    required this.color,
    required this.value,
    required this.detail,
    required this.onSave,
  });

  final String title;
  final AppIconData icon;
  final Color color;
  final String value;
  final String detail;

  /// Zapis pliku: bez argumentu PDF, `csv: true` plik CSV.
  final void Function({bool csv})? onSave;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            IconBadge(icon, color: color, size: 44),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: text.titleMedium),
                  const SizedBox(height: 2),
                  Text(value, style: text.headlineSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                  const SizedBox(height: 2),
                  Text(detail, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            IconButton(
              tooltip: 'Zapisz CSV (Excel)',
              onPressed: onSave == null ? null : () => onSave!(csv: true),
              icon: Glyph(
                AppIcons.fileCsv,
                size: 18,
                color: onSave == null ? AppColors.textDisabled : AppColors.textMuted,
              ),
            ),
            const SizedBox(width: 4),
            FilledButton.icon(
              onPressed: onSave == null ? null : () => onSave!(),
              icon: const Glyph(AppIcons.fileArrowDown, size: 18),
              label: const Text('Zapisz PDF'),
            ),
          ],
        ),
      ),
    );
  }
}
