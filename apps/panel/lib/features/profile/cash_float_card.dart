import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/providers.dart';
import '../../shared/panel_widgets.dart';

/// Gotówka na następny dzień (0114, 11.12.2026, prośba użytkownika: „dodaj w ustawieniach opcję, ile trzeba gotówki
/// zostawać na następny dzień”). W Podsumowaniu dnia „Powinno być” w kasie to „Do koperty” plus ta kwota.
/// Kwota leży osobno od danych lokalu (`restaurant_day_settings`), bo kolumny `restaurants` czytają też goście.
/// Zmienia kierownik i właściciel; zakończony dzień pamięta kwotę z chwili zakończenia.
class CashFloatCard extends ConsumerStatefulWidget {
  const CashFloatCard({super.key, required this.restaurantId, required this.editable});

  final String restaurantId;
  final bool editable;

  @override
  ConsumerState<CashFloatCard> createState() => _CashFloatCardState();
}

class _CashFloatCardState extends ConsumerState<CashFloatCard> {
  final _amount = TextEditingController();
  bool _loaded = false;
  bool _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final grosze = _amount.text.trim().isEmpty ? 0 : parseGrosze(_amount.text);
    if (grosze == null || grosze > 100000000) {
      showMessage(context, 'Wpisz kwotę, na przykład 500 albo 500,50.', tone: ToastTone.warning);
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).setCashFloat(widget.restaurantId, grosze);
      ref.invalidate(cashFloatProvider(widget.restaurantId));
      if (mounted) {
        showMessage(
          context,
          grosze == 0
              ? 'Po zakończeniu dnia w kasie nie zostaje gotówka.'
              : 'Po zakończeniu dnia w kasie zostaje ${Fmt.price(grosze)}.',
          tone: ToastTone.success,
        );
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
    final async = ref.watch(cashFloatProvider(widget.restaurantId));
    if (!_loaded && async.hasValue) {
      // Pole powstaje dopiero z kwotą, więc wpisanie jej tutaj niczego nie przebudowuje.
      _amount.text = groszeToText(async.value!);
      _loaded = true;
    }
    final Widget trailing;
    if (_loaded) {
      trailing = SizedBox(
        width: 160,
        child: TextField(
          controller: _amount,
          enabled: widget.editable && !_busy,
          onSubmitted: (_) => _save(),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
          textAlign: TextAlign.right,
          decoration: const InputDecoration(hintText: '0,00', suffixText: 'zł'),
        ),
      );
    } else if (async.hasError) {
      trailing = Text('Brak dostępu', style: text.bodyMedium?.copyWith(color: AppColors.textMuted));
    } else {
      trailing = const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2));
    }
    return SettingsSection(
      title: 'Gotówka w kasie',
      footer: widget.editable && _loaded
          ? FilledButton(onPressed: _busy ? null : _save, child: const Text('Zapisz'))
          : null,
      children: [
        SettingsRow(
          title: 'Gotówka na następny dzień',
          description:
              'Tyle gotówki zostaje w kasie po „Zakończ dzień” (drobne do wydawania). W Podsumowaniu dnia '
              '„Powinno być” = Do koperty + ta kwota.',
          trailing: trailing,
        ),
      ],
    );
  }
}
