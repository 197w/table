import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/models.dart';
import '../../data/providers.dart';
import '../../shared/panel_widgets.dart';

/// Wiersz strefy w edytorze: pola tekstowe km i zł.
class _TierFields {
  _TierFields(String km, String fee) : km = TextEditingController(text: km), fee = TextEditingController(text: fee);

  final TextEditingController km;
  final TextEditingController fee;

  void dispose() {
    km.dispose();
    fee.dispose();
  }
}

/// Kilometry z pola: „3”, „2,5”, „2.5”. Null: zły wpis.
double? parseKm(String text) {
  final t = text.trim().replaceAll(',', '.').replaceAll(RegExp(r'\s*km$'), '');
  final v = double.tryParse(t);
  if (v == null || v.isNaN || v.isInfinite) return null;
  return v;
}

String _kmField(double km) => km == km.roundToDouble() ? '${km.round()}' : km.toStringAsFixed(1).replaceAll('.', ',');

/// Sprawdzenie stref przed zapisem (te same zasady co w bazie, `private.delivery_fee_tiers_ok`). Zwraca strefy albo
/// komunikat błędu.
(List<DeliveryFeeTier>?, String?) validateFeeTiers(List<(String km, String fee)> rows) {
  if (rows.isEmpty) return (null, 'Dodaj co najmniej jedną strefę.');
  if (rows.length > DeliveryFeeTier.maxTiers) return (null, 'Najwięcej ${DeliveryFeeTier.maxTiers} stref.');
  final tiers = <DeliveryFeeTier>[];
  for (final (i, (kmText, feeText)) in rows.indexed) {
    final km = parseKm(kmText);
    if (km == null || km <= 0 || km > DeliveryFeeTier.maxKm) {
      return (null, 'Strefa ${i + 1}: wpisz odległość od 0,1 do 100 km.');
    }
    if ((km * 10).roundToDouble() != km * 10) {
      return (null, 'Strefa ${i + 1}: odległość z najwyżej jednym miejscem po przecinku, np. 2,5 km.');
    }
    final fee = feeText.trim().isEmpty ? 0 : parseGrosze(feeText);
    if (fee == null || fee < 0 || fee > 100000) {
      return (null, 'Strefa ${i + 1}: wpisz opłatę, na przykład 8 albo 8,50 zł.');
    }
    if (tiers.isNotEmpty && km <= tiers.last.km) {
      return (null, 'Strefy idą od najbliższej: każda następna dalej niż poprzednia.');
    }
    tiers.add(DeliveryFeeTier(km: km, feeGrosze: fee));
  }
  return (tiers, null);
}

/// „Opłata za dostawę” w „Ustawienia” → „Dostawy” (0108, 08.12.2026, prośba użytkownika: „dodaj możliwość ustawienia
/// innej ceny dostawy w zależności od KM”): jedna opłata albo strefy według odległości od lokalu w linii prostej,
/// np. do 3 km 5 zł, do 6 km 8 zł. Dalej niż ostatnia strefa lokal nie dowozi (Table nie przyjmie zamówienia).
class DeliveryFeeCard extends ConsumerStatefulWidget {
  const DeliveryFeeCard({super.key, required this.profile, required this.editable});

  final RestaurantProfile profile;
  final bool editable;

  @override
  ConsumerState<DeliveryFeeCard> createState() => _DeliveryFeeCardState();
}

class _DeliveryFeeCardState extends ConsumerState<DeliveryFeeCard> {
  late bool _byDistance = widget.profile.delivery.feeTiers.isNotEmpty;
  late final _flat = TextEditingController(text: groszeToText(widget.profile.delivery.feeGrosze));
  late final List<_TierFields> _tiers = [
    for (final t in widget.profile.delivery.feeTiers) _TierFields(_kmField(t.km), groszeToText(t.feeGrosze)),
  ];
  bool _busy = false;
  bool _dirty = false;

  @override
  void dispose() {
    _flat.dispose();
    for (final t in _tiers) {
      t.dispose();
    }
    super.dispose();
  }

  void _mode(bool byDistance) {
    setState(() {
      _byDistance = byDistance;
      _dirty = true;
      // Pierwsze przejście na strefy: gotowy przykład do poprawienia.
      if (byDistance && _tiers.isEmpty) {
        final base = parseGrosze(_flat.text) ?? 0;
        _tiers.addAll([
          _TierFields('3', groszeToText(base)),
          _TierFields('6', groszeToText(base + 300)),
          _TierFields('10', groszeToText(base + 600)),
        ]);
      }
    });
  }

  void _addTier() {
    final last = _tiers.isEmpty ? null : _tiers.last;
    final km = last == null ? 3.0 : (parseKm(last.km.text) ?? 0) + 3;
    final fee = last == null ? 500 : (parseGrosze(last.fee.text) ?? 0) + 300;
    setState(() {
      _tiers.add(_TierFields(_kmField(km.clamp(0.1, DeliveryFeeTier.maxKm)), groszeToText(fee)));
      _dirty = true;
    });
  }

  void _removeTier(int i) {
    setState(() {
      _tiers.removeAt(i).dispose();
      _dirty = true;
    });
  }

  Future<void> _save() async {
    final Map<String, dynamic> values;
    if (_byDistance) {
      final (tiers, error) = validateFeeTiers([for (final t in _tiers) (t.km.text, t.fee.text)]);
      if (error != null) {
        showMessage(context, error, tone: ToastTone.warning);
        return;
      }
      values = {
        'delivery_fee_tiers': [for (final t in tiers!) t.toJson()],
        // Najtańsza strefa jako jedna opłata: starsze wersje aplikacji pokazują ją jako „Dostawa od”.
        'delivery_fee_grosze': tiers.first.feeGrosze,
      };
    } else {
      final fee = _flat.text.trim().isEmpty ? 0 : parseGrosze(_flat.text);
      if (fee == null || fee < 0 || fee > 100000) {
        showMessage(context, 'Wpisz opłatę, na przykład 8 albo 8,50 zł.', tone: ToastTone.warning);
        return;
      }
      values = {'delivery_fee_tiers': <Object>[], 'delivery_fee_grosze': fee};
    }
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).updateProfile(widget.profile.id, values);
      ref.invalidate(profileProvider(widget.profile.id));
      if (mounted) {
        setState(() => _dirty = false);
        showMessage(context, 'Opłata za dostawę zapisana.', tone: ToastTone.success);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final enabled = widget.editable && !_busy;
    void changed(String _) {
      if (!_dirty) setState(() => _dirty = true);
    }

    Widget money(TextEditingController c, {String? label}) => SizedBox(
      width: 130,
      child: TextField(
        controller: c,
        enabled: enabled,
        onChanged: changed,
        textAlign: TextAlign.right,
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
        decoration: InputDecoration(suffixText: 'zł', counterText: '', hintText: '0', semanticCounterText: label),
      ),
    );

    // Podgląd stref zapisanych w polach (bez błędów), np. „do 3 km 5,00 zł · do 6 km 8,00 zł”.
    final (preview, _) = _byDistance
        ? validateFeeTiers([for (final t in _tiers) (t.km.text, t.fee.text)])
        : (null, null);

    return SettingsSection(
      title: 'Opłata za dostawę',
      description:
          'Jedna opłata albo strefy według odległości. Odległość liczymy w linii prostej od lokalu do adresu '
          'dostawy, z adresu na mapie.',
      footer: widget.editable
          ? FilledButton(onPressed: _busy || !_dirty ? null : _save, child: const Text('Zapisz opłatę'))
          : null,
      children: [
        SettingsRow(
          title: 'Sposób liczenia',
          description: _byDistance
              ? 'Każda strefa ma swoją opłatę. Dalej niż ostatnia strefa lokal nie dowozi: Table nie przyjmie zamówienia.'
              : 'Ta sama opłata za każdą dostawę.',
          trailing: IgnorePointer(
            ignoring: !enabled,
            child: SegmentedTabs<bool>(
              options: const [(false, 'Jedna opłata'), (true, 'Według km')],
              selected: _byDistance,
              onChanged: (v) {
                if (v != _byDistance) _mode(v);
              },
            ),
          ),
        ),
        if (!_byDistance)
          SettingsRow(title: 'Kwota za dostawę', description: '0 zł: dostawa gratis.', trailing: money(_flat))
        else ...[
          for (final (i, t) in _tiers.indexed)
            SettingsRow(
              title: i == 0 ? 'Strefa 1 (najbliżej)' : 'Strefa ${i + 1}',
              description: switch (i) {
                0 => 'Od lokalu do tej odległości.',
                _ => 'Od ${_kmField(parseKm(_tiers[i - 1].km.text) ?? 0)} km do tej odległości.',
              },
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('do', style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 100,
                    child: TextField(
                      key: ValueKey('strefa-km-$i'),
                      controller: t.km,
                      enabled: enabled,
                      onChanged: changed,
                      textAlign: TextAlign.right,
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
                      decoration: const InputDecoration(suffixText: 'km'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  money(t.fee),
                  const SizedBox(width: 4),
                  SizedBox(
                    width: 40,
                    child: widget.editable && _tiers.length > 1
                        ? DeleteButton(
                            tooltip: 'Usuń strefę ${i + 1}',
                            onPressed: enabled ? () => _removeTier(i) : null,
                            size: 18,
                          )
                        : null,
                  ),
                ],
              ),
            ),
          SettingsRow(
            title: preview == null ? 'Strefy' : 'Dla gości',
            description: preview == null
                ? 'Popraw strefy: odległości rosną od najbliższej.'
                : '${deliveryTiersText(preview)}. Dalej niż ${kmText(preview.last.km)} lokal nie dowozi.',
            descriptionColor: preview == null ? AppColors.warning : null,
            trailing: widget.editable && _tiers.length < DeliveryFeeTier.maxTiers
                ? OutlinedButton.icon(
                    onPressed: enabled ? _addTier : null,
                    icon: const Glyph(AppIcons.plus, size: 16),
                    label: const Text('Dodaj strefę'),
                  )
                : null,
          ),
        ],
      ],
    );
  }
}
