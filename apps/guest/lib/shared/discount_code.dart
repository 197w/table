import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../data/models.dart';

/// Kod rabatowy wpisywany przez gościa przy rezerwacji i w koszyku: tekst, sprawdzenie w bazie i wynik.
class DiscountCodeController extends ChangeNotifier {
  DiscountCodeController(this._checkCode) {
    text.addListener(_onText);
  }

  final Future<GuestDiscount> Function(String code) _checkCode;
  final text = TextEditingController();

  /// Sprawdzony kod. Null: nie ma go, jeszcze niesprawdzony albo nie działa ([error]).
  GuestDiscount? discount;
  String? error;
  bool checking = false;

  /// Tekst, którego dotyczy wynik.
  String _checked = '';
  int _seq = 0;
  bool _disposed = false;

  String get code => text.text.trim();

  void _onText() {
    if (code == _checked) return;
    _checked = code;
    _seq++;
    discount = null;
    error = null;
    checking = false;
    notifyListeners();
  }

  /// Sprawdza wpisany kod. True: działa.
  Future<bool> check() async {
    final asked = code;
    if (asked.isEmpty) return false;
    final seq = ++_seq;
    checking = true;
    error = null;
    notifyListeners();
    GuestDiscount? found;
    String? problem;
    try {
      found = await _checkCode(asked);
    } catch (e) {
      problem = errorText(e);
    }
    if (_disposed || seq != _seq) return false;
    discount = found;
    error = problem;
    checking = false;
    notifyListeners();
    return found != null;
  }

  /// Przed wysłaniem: puste pole albo działający kod (niesprawdzony sprawdza teraz).
  Future<bool> ready() async => code.isEmpty || discount != null || await check();

  /// Inny dzień wizyty albo godzina zamówienia: kod może działać od–do, więc sprawdzony sprawdza się od nowa.
  void recheck() {
    if (code.isNotEmpty && (discount != null || error != null)) check();
  }

  void clear() => text.clear();

  @override
  void dispose() {
    _disposed = true;
    text.dispose();
    super.dispose();
  }
}

/// Pole kodu z „Sprawdź” i wynikiem pod spodem. [resultText]: opis działającego kodu (np. „−10% od rachunku”),
/// a [resultOk] false daje go jako ostrzeżenie (np. za mało dań w koszyku).
class DiscountCodeField extends StatelessWidget {
  const DiscountCodeField({super.key, required this.controller, required this.resultText, this.resultOk});

  final DiscountCodeController controller;
  final String Function(GuestDiscount discount) resultText;
  final bool Function(GuestDiscount discount)? resultOk;

  void _check(BuildContext context) {
    FocusScope.of(context).unfocus();
    controller.check();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final discount = controller.discount;
        final ok = discount != null && (resultOk?.call(discount) ?? true);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    controller: controller.text,
                    maxLength: 20,
                    textCapitalization: TextCapitalization.characters,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _check(context),
                    decoration: InputDecoration(
                      labelText: 'Kod rabatowy',
                      hintText: 'Na przykład JESIEN10',
                      counterText: '',
                      errorText: controller.error,
                      errorMaxLines: 4,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // Motyw daje przyciskom całą szerokość (`Size.fromHeight`), a w wierszu obok pola to nieskończona
                // szerokość: cała sekcja się nie układała i kodu nie dało się użyć (13.12.2026).
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 56),
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                  ),
                  onPressed: controller.checking || controller.code.isEmpty
                      ? null
                      : discount != null
                      ? controller.clear
                      : () => _check(context),
                  child: Text(discount != null ? 'Usuń' : 'Sprawdź'),
                ),
              ],
            ),
            if (discount != null)
              Padding(
                padding: const EdgeInsets.only(top: 8, left: 4, right: 4),
                child: Semantics(
                  liveRegion: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Glyph(
                          ok ? AppIcons.check : AppIcons.warning,
                          size: 16,
                          color: ok ? AppColors.accent : AppColors.warning,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          resultText(discount),
                          style: text.bodyMedium?.copyWith(color: ok ? AppColors.accent : AppColors.text),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
