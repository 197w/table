import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/shared/panel_select.dart';
import 'package:table_panel/shared/panel_widgets.dart';
import 'package:table_panel/shared/side_panel.dart';

import 'data.dart';
import 'reports_screen.dart' show whenText;
import 'restaurant_page.dart';
import 'ui.dart';

/// Lokale → Wyszukiwarka (pierwsza zakładka TableDev, 11.12.2026, prośba użytkownika: „pierwsza zakładka (na niej się
/// otwiera) to wyszukiwarka restauracji, pod wyszukiwarką są widżety: jeden pokazuje »Ostatnio wyszukiwane«, a drugi
/// »Dodane przez ciebie«”). Wyszukiwarka szuka w bazie (`dev_search_restaurants`: nazwa, miasto, adres, firma, e-mail,
/// NIP, telefon, bez polskich znaków). Bez wpisanego tekstu pod nią liczby lokali i dwa widżety
/// (`dev_restaurants_home`): lokale otwarte ostatnio z wyszukiwarki i zweryfikowane przez zalogowaną osobę. Kafla
/// „Plan Pro” już nie ma (17.12.2026, prośba użytkownika: „usuń z Wyszukiwarka Plan Pro”; liczba lokali z Pro jest
/// w Statystyki → Lokale). Kliknięty lokal otwiera się na całym ekranie ([RestaurantPage], „‹ Wyszukiwarka” wraca z wpisanym tekstem) i trafia na
/// początek „Ostatnio wyszukiwane”.
class RestaurantsScreen extends StatefulWidget {
  const RestaurantsScreen({super.key, required this.repository, this.onChanged});

  final DevRepository repository;

  /// Po weryfikacji, odrzuceniu albo włączeniu Pro (kropki w pasku).
  final VoidCallback? onChanged;

  @override
  State<RestaurantsScreen> createState() => _RestaurantsScreenState();
}

class _RestaurantsScreenState extends State<RestaurantsScreen> {
  final _query = TextEditingController();
  Timer? _debounce;
  int _seq = 0;
  List<DevRestaurant>? _results;
  bool _searching = false;
  RestaurantsHome? _home;
  Object? _homeError;
  Object? _searchError;
  DevRestaurant? _openRestaurant;

  /// Okno „Nowy lokal” przy prawej krawędzi.
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _loadHome();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _loadHome() async {
    try {
      final home = await widget.repository.restaurantsHome();
      if (mounted) {
        setState(() {
          _home = home;
          _homeError = null;
        });
      }
    } catch (e) {
      if (mounted && _home == null) setState(() => _homeError = e);
    }
  }

  void _onQuery() {
    _debounce?.cancel();
    if (_query.text.trim().isEmpty) {
      _seq++;
      setState(() {
        _results = null;
        _searching = false;
        _searchError = null;
      });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 300), _search);
  }

  Future<void> _search() async {
    final seq = ++_seq;
    try {
      final list = await widget.repository.searchRestaurants(_query.text);
      if (!mounted || seq != _seq) return;
      setState(() {
        _results = list;
        _searching = false;
        _searchError = null;
      });
    } catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _searching = false;
        _searchError = e;
      });
    }
  }

  Future<void> _open(DevRestaurant r) async {
    setState(() {
      _openRestaurant = r;
      _adding = false;
    });
    try {
      await widget.repository.rememberRestaurant(r.id);
      await _loadHome();
    } catch (_) {
      // „Ostatnio wyszukiwane” to dodatek: lokal i tak się otwiera.
    }
  }

  /// Po zapisie w oknie „Nowy lokal” (0121, 0122): okno się zamyka, a wyszukiwarka szuka po nazwie, żeby lokal był
  /// od razu na liście.
  void _added(String name) {
    showMessage(context, 'Dodano lokal „$name”. Zweryfikuj go, żeby był widoczny w aplikacji.', tone: ToastTone.success);
    setState(() => _adding = false);
    _query.text = name;
    _changed();
  }

  void _changed() {
    _loadHome();
    if (_query.text.trim().isNotEmpty) _search();
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final home = _home;
    final searching = _query.text.trim().isNotEmpty;

    final field = SizedBox(
      height: 52,
      child: TextField(
        controller: _query,
        autofocus: true,
        onChanged: (_) => _onQuery(),
        style: text.titleMedium,
        decoration: InputDecoration(
          hintText: 'Szukaj lokalu: nazwa, miasto, adres, NIP, telefon albo e-mail właściciela',
          prefixIcon: Padding(
            padding: const EdgeInsets.all(14),
            child: Glyph(AppIcons.search, size: 20, color: AppColors.textMuted),
          ),
          suffixIcon: searching
              ? IconButton(
                  tooltip: 'Wyczyść',
                  onPressed: () {
                    _query.clear();
                    _onQuery();
                  },
                  icon: const Glyph(AppIcons.close, size: 16),
                )
              : null,
        ),
      ),
    );

    final search = Row(
      children: [
        Expanded(child: field),
        const SizedBox(width: 12),
        // Jak `PanelAction` w panelach po lewej (obrys w kolorze akcentu, tło przy otwartym oknie), ale z własnym
        // minimalnym rozmiarem: motyw daje przyciskom nieskończoną szerokość, a w wierszu to psuje układ.
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 52),
            padding: const EdgeInsets.symmetric(horizontal: 18),
            foregroundColor: AppColors.accent,
            backgroundColor: _adding ? AppColors.accentTint : null,
            side: BorderSide(color: AppColors.accent.withValues(alpha: 0.7)),
          ),
          onPressed: () => setState(() => _adding = !_adding),
          icon: const Glyph(AppIcons.plus, size: 16),
          label: const Text('Dodaj lokal'),
        ),
      ],
    );

    final List<Widget> below;
    if (searching) {
      final results = _results;
      below = [
        Row(
          children: [
            Text(
              results == null ? 'Szukam…' : '${results.length} ${_lokale(results.length)}',
              style: text.labelLarge?.copyWith(color: AppColors.textMuted),
            ),
            if (_searching && results != null) ...[
              const SizedBox(width: 10),
              const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ],
        ),
        const SizedBox(height: 10),
        if (_searchError != null)
          ErrorView(error: _searchError!, onRetry: _search)
        else if (results != null)
          DevTable(
            empty: 'Żaden lokal nie pasuje do „${_query.text.trim()}”.',
            head: [
              tableHead(context, 'Lokal', 4),
              tableHead(context, 'Stan', 3),
              tableHead(context, 'Właściciel', 3),
              // „Kto dodał” z datą (20.12.2026, prośba użytkownika: „dodaj widoczność »Kto dodał« w lokalach”).
              tableHead(context, 'Kto dodał', 3),
            ],
            rows: [
              for (final r in results)
                DevRow(
                  onTap: () => _open(r),
                  children: [
                    devCell(context, r.name, sub: r.place, flex: 4, style: text.titleSmall),
                    Expanded(
                      flex: 3,
                      child: Wrap(spacing: 6, runSpacing: 4, children: restaurantBadges(r)),
                    ),
                    devCell(context, r.ownerEmail ?? '—', sub: r.nip == null ? null : 'NIP ${r.nip}', flex: 3),
                    devCell(
                      context,
                      r.addedBy?.who ?? '—',
                      sub: [?r.addedBy?.how, DateFormat('d MMM y', 'pl_PL').format(r.createdAt)].join(' · '),
                      flex: 3,
                    ),
                  ],
                ),
            ],
          ),
      ];
    } else if (_homeError != null && home == null) {
      below = [ErrorView(error: _homeError!, onRetry: _loadHome)];
    } else if (home == null) {
      below = [const Padding(padding: EdgeInsets.all(40), child: LoadingView())];
    } else {
      below = [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: StatTile(label: 'Lokale', value: '${home.restaurants}', icon: AppIcons.storefront, color: TileColors.blue),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: StatTile(
                  label: 'Widoczne w aplikacji',
                  value: '${home.listed}',
                  icon: AppIcons.eye,
                  color: TileColors.green,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        LayoutBuilder(
          builder: (context, c) {
            final recent = _RestaurantWidget(
              icon: AppIcons.clockCounterClockwise,
              title: 'Ostatnio wyszukiwane',
              empty: 'Lokale otwarte z wyszukiwarki pojawią się tutaj.',
              items: [
                for (final r in home.recent.take(_widgetItems)) (r, r.at == null ? null : whenText(r.at!)),
              ],
              onOpen: _open,
            );
            final added = _RestaurantWidget(
              icon: AppIcons.userCheck,
              title: 'Dodane przez ciebie',
              count: home.addedCount,
              empty: 'Lokale, które dodasz albo zweryfikujesz, pojawią się tutaj.',
              items: [
                for (final r in home.added.take(_widgetItems))
                  (r, r.at == null ? null : '${r.addedKind == 'added' ? 'dodany' : 'zweryfikowany'} ${whenText(r.at!)}'),
              ],
              onOpen: _open,
            );
            if (c.maxWidth < 760) return Column(children: [recent, const SizedBox(height: 14), added]);
            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [Expanded(child: recent), const SizedBox(width: 14), Expanded(child: added)],
              ),
            );
          },
        ),
      ];
    }

    final open = _openRestaurant;
    final motion = MediaQuery.disableAnimationsOf(context) ? Duration.zero : PanelMotion.tab;
    return AnimatedSwitcher(
      duration: motion,
      transitionBuilder: PanelMotion.tabTransition,
      child: open != null
          ? RestaurantPage(
              key: ValueKey(open.id),
              repository: widget.repository,
              id: open.id,
              initial: open,
              backLabel: 'Wyszukiwarka',
              onClose: () => setState(() => _openRestaurant = null),
              onChanged: _changed,
            )
          : Stack(
              key: const ValueKey('search'),
              children: [
                // Treść na środku okna, w pionie też (20.12.2026, prośba użytkownika: „w zakładce Lokale wszystko ma
                // być na środku”); wyniki wyszukiwania zaczynają się od góry, bo lista rośnie w dół. Okno „Nowy lokal”
                // leży nad treścią i jej nie przesuwa (ten sam dzień: „okna, które mają się nakładać na wszystko
                // inne, nie nakładają się”).
                Positioned.fill(
                  child: LayoutBuilder(
                    builder: (context, box) => SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(32, 28, 32, 32),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: math.max(0, box.maxHeight - 60)),
                        child: AnimatedAlign(
                          duration: motion,
                          curve: AppMotion.easeOut,
                          alignment: searching ? Alignment.topCenter : Alignment.center,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1040),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [search, const SizedBox(height: 18), ...below],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  bottom: 0,
                  right: 0,
                  child: AnimatedSwitcher(
                    duration: motion,
                    transitionBuilder: (child, animation) => SlideTransition(
                      position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(
                        CurvedAnimation(parent: animation, curve: AppMotion.easeOut),
                      ),
                      child: child,
                    ),
                    child: _adding
                        ? SizedBox(
                            key: const ValueKey('nowy lokal'),
                            width: addRestaurantSheetWidth,
                            child: AddRestaurantSheet(
                              repository: widget.repository,
                              onClose: () => setState(() => _adding = false),
                              onAdded: _added,
                            ),
                          )
                        : const SizedBox.shrink(key: ValueKey('bez okna')),
                  ),
                ),
              ],
            ),
    );
  }
}

/// Ile lokali pokazują widżety pod wyszukiwarką (20.12.2026, prośba użytkownika: „w widżetach ma się wyświetlać max
/// 5 rzeczy”; baza zwraca do 10, liczba przy „Dodane przez ciebie” to wszystkie).
const _widgetItems = 5;

String _lokale(int n) {
  if (n == 1) return 'lokal';
  final ones = n % 10;
  final tens = n % 100;
  if (ones >= 2 && ones <= 4 && (tens < 12 || tens > 14)) return 'lokale';
  return 'lokali';
}

/// Widżet pod wyszukiwarką: tytuł z ikoną, lista lokali z chwilą, kliknięcie otwiera lokal.
class _RestaurantWidget extends StatelessWidget {
  const _RestaurantWidget({
    required this.icon,
    required this.title,
    required this.items,
    required this.empty,
    required this.onOpen,
    this.count,
  });

  final AppIconData icon;
  final String title;
  final List<(DevRestaurant, String?)> items;
  final String empty;
  final ValueChanged<DevRestaurant> onOpen;

  /// Wszystkich (lista pokazuje tylko ostatnie).
  final int? count;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.ring),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
            child: Row(
              children: [
                Glyph(icon.duotone, size: 20, color: AppColors.accent),
                const SizedBox(width: 10),
                Expanded(child: Text(title, style: text.titleSmall)),
                if (count != null && count! > 0)
                  Text('$count', style: text.labelLarge?.copyWith(color: AppColors.textMuted)),
              ],
            ),
          ),
          Divider(height: 1, color: AppColors.ring),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 22),
              child: Text(empty, style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
            )
          else
            for (final (i, (r, at)) in items.indexed) ...[
              if (i > 0) Divider(height: 1, indent: 18, endIndent: 18, color: AppColors.ring),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => onOpen(r),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(color: restaurantStateColor(r), shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(r.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyMedium),
                              Text(
                                [?(r.place.isEmpty ? null : r.place), r.stateLabel].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                              ),
                            ],
                          ),
                        ),
                        if (at != null) ...[
                          const SizedBox(width: 10),
                          Text(at, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
        ],
      ),
    );
  }
}

/// Szerokość okna „Nowy lokal” przy prawej krawędzi.
const addRestaurantSheetWidth = 440.0;

final _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

/// Okno „Nowy lokal” przy prawej krawędzi Wyszukiwarki (20.12.2026, prośba użytkownika: „popraw wygląd dodawania
/// lokalu”; wcześniej okno na środku z polami jedno pod drugim, 17.12.2026). Wygląda jak „Nowy pracownik”
/// (`SideSheetFrame`, napisy nad polami, części z nagłówkami, przycisk na dole). Kuchnia z tej samej listy co
/// w panelu (`cuisineNames`), bo `restaurants.cuisine` to klucz, a nie nazwa (0122). Błędy stoją pod polami; zapis
/// idzie z okna, więc przy błędzie z bazy wpisane dane zostają.
class AddRestaurantSheet extends StatefulWidget {
  const AddRestaurantSheet({super.key, required this.repository, required this.onClose, required this.onAdded});

  final DevRepository repository;
  final VoidCallback onClose;

  /// Po zapisie, z nazwą lokalu.
  final ValueChanged<String> onAdded;

  @override
  State<AddRestaurantSheet> createState() => _AddRestaurantSheetState();
}

class _AddRestaurantSheetState extends State<AddRestaurantSheet> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _city = TextEditingController();
  final _address = TextEditingController();
  final _nip = TextEditingController();
  final _email = TextEditingController();
  String _cuisine = 'inna';
  final _errors = <String, String>{};
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _phone, _city, _address, _nip, _email]) {
      c.dispose();
    }
    super.dispose();
  }

  static String _digits(String s) => s.replaceAll(RegExp(r'[^0-9]'), '');

  /// Punkt na mapie według wpisanego adresu (bez tego lokal stoi w środku miasta). Lokal jest już dodany, więc bez
  /// znalezionego adresu nic nie przerywamy: położenie ustawi weryfikacja albo sam lokal w Ustawieniach.
  Future<void> _locate(String id, String address, String city) async {
    try {
      final match = await widget.repository.findAddress(address, city);
      if (match == null) return;
      await widget.repository.setRestaurantLocation(id, lat: match.point.latitude, lng: match.point.longitude);
    } catch (_) {}
  }

  Future<void> _submit() async {
    if (_busy) return;
    final name = _name.text.trim();
    final phone = _phone.text.trim();
    final city = _city.text.trim();
    final address = _address.text.trim();
    final nip = _nip.text.trim();
    final email = _email.text.trim();
    final errors = {
      if (name.isEmpty) 'name': 'Wpisz nazwę lokalu.',
      if (_digits(phone).length < 9) 'phone': 'Wpisz telefon lokalu, co najmniej 9 cyfr.',
      if (city.isEmpty) 'city': 'Wpisz miasto.',
      if (address.isEmpty) 'address': 'Wpisz ulicę i numer.',
      if (nip.isNotEmpty && _digits(nip).length != 10) 'nip': 'NIP ma 10 cyfr.',
      if (email.isNotEmpty && !_emailPattern.hasMatch(email)) 'email': 'Wpisz poprawny adres e-mail.',
    };
    setState(() {
      _errors
        ..clear()
        ..addAll(errors);
    });
    if (errors.isNotEmpty) return;
    setState(() => _busy = true);
    try {
      final id = await widget.repository.addRestaurant(
        name: name,
        city: city,
        address: address,
        phone: phone,
        cuisine: _cuisine,
        nip: nip.isEmpty ? null : nip,
        ownerEmail: email.isEmpty ? null : email,
      );
      await _locate(id, address, city);
      if (mounted) widget.onAdded(name);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _input(
    String key,
    TextEditingController controller, {
    String? hint,
    int? maxLength,
    TextInputType? type,
    List<TextInputFormatter>? formatters,
    bool autofocus = false,
    TextCapitalization capitalization = TextCapitalization.none,
  }) {
    return TextField(
      controller: controller,
      autofocus: autofocus,
      enabled: !_busy,
      maxLength: maxLength,
      keyboardType: type,
      inputFormatters: formatters,
      textCapitalization: capitalization,
      decoration: sheetInput(hint: hint).copyWith(errorText: _errors[key]),
      // Poprawiane pole traci swój błąd od razu, nie dopiero przy następnym „Dodaj lokal”.
      onChanged: (_) {
        if (_errors.containsKey(key)) setState(() => _errors.remove(key));
      },
      onSubmitted: (_) => _submit(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(color: AppColors.textMuted);
    final phoneChars = [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]'))];
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): widget.onClose},
      child: SideSheetFrame(
        title: 'Nowy lokal',
        subtitle: 'Plan Free · czeka na weryfikację',
        end: true,
        onClose: widget.onClose,
        footer: FilledButton(
          onPressed: _busy ? null : _submit,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
          child: Text(_busy ? 'Dodaję…' : 'Dodaj lokal'),
        ),
        children: [
          const SheetHeading('Lokal'),
          const SizedBox(height: 10),
          SheetField(
            label: 'Nazwa',
            child: _input(
              'name',
              _name,
              hint: 'Pierogarnia Na Mostku',
              maxLength: 120,
              autofocus: true,
              capitalization: TextCapitalization.words,
            ),
          ),
          const SizedBox(height: 14),
          SheetField(
            label: 'Kuchnia',
            child: PanelSelect<String>(
              initialValue: _cuisine,
              decoration: sheetInput(),
              onChanged: _busy ? null : (v) => setState(() => _cuisine = v ?? 'inna'),
              items: [for (final e in cuisineNames.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            ),
          ),
          const SizedBox(height: 14),
          SheetField(
            label: 'Telefon lokalu',
            child: _input('phone', _phone, hint: '85 123 45 67', type: TextInputType.phone, formatters: phoneChars),
          ),
          const SizedBox(height: 24),
          const SheetHeading('Adres'),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 2,
                child: SheetField(
                  label: 'Miasto',
                  child: _input(
                    'city',
                    _city,
                    hint: 'Białystok',
                    maxLength: 80,
                    capitalization: TextCapitalization.words,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: SheetField(
                  label: 'Ulica i numer',
                  child: _input('address', _address, hint: 'Lipowa 5', maxLength: 200),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text('Dokładne położenie na mapie ustawisz przy weryfikacji.', style: muted),
          const SizedBox(height: 24),
          const SheetHeading('Właściciel', optional: true),
          const SizedBox(height: 10),
          SheetField(
            label: 'NIP',
            child: _input(
              'nip',
              _nip,
              hint: '10 cyfr',
              maxLength: 13,
              type: TextInputType.number,
              formatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9 -]'))],
            ),
          ),
          const SizedBox(height: 14),
          SheetField(
            label: 'E-mail',
            child: _input('email', _email, hint: 'wlasciciel@firma.pl', type: TextInputType.emailAddress),
          ),
          const SizedBox(height: 6),
          Text(
            'Trafią do „Dane właściciela” na stronie lokalu. Konta właściciela w panelu to nie zakłada.',
            style: muted,
          ),
        ],
      ),
    );
  }
}
