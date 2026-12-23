import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/invoices.dart';
import '../../data/providers.dart';
import '../../shared/panel_widgets.dart';
import '../../shared/side_panel.dart';
import 'invoice_text.dart';

const ksefSheetWidth = 480.0;

/// Wynik pobrania do powiadomienia.
String ksefSyncText(KsefSync result) {
  if (result.wait case final seconds? when seconds > 0) {
    final minutes = (seconds / 60).ceil();
    return 'Faktury były pobierane przed chwilą. Spróbuj za ${minutes == 1 ? 'minutę' : '$minutes min'}.';
  }
  return result.added == 0 ? 'Nie ma nowych faktur w KSeF.' : 'Nowe faktury z KSeF: ${result.added}.';
}

/// Wiersz KSeF w panelu po lewej: stan połączenia (kliknięcie otwiera okno) i pobranie nowych faktur.
class KsefPanelRow extends StatelessWidget {
  const KsefPanelRow({
    super.key,
    required this.status,
    required this.syncing,
    required this.active,
    required this.onOpen,
    required this.onSync,
  });

  final KsefStatus status;
  final bool syncing;
  final bool active;
  final VoidCallback onOpen;
  final VoidCallback onSync;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final s = status;
    if (!s.connected) {
      return OutlinedButton(
        onPressed: onOpen,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(40),
          backgroundColor: active ? AppColors.surfaceRaised : null,
        ),
        child: const Text('Połącz z KSeF'),
      );
    }
    final (label, color) = syncing
        ? ('Pobieramy faktury…', AppColors.textMuted)
        : s.broken
        ? ('Potrzebny nowy token', AppColors.error)
        : s.lastError != null
        ? ('Ostatnie pobranie się nie udało', AppColors.warning)
        : s.lastSyncAt == null
        ? ('Połączony', AppColors.textMuted)
        : ('Pobrano ${syncedText(s.lastSyncAt!, DateTime.now())}', AppColors.textMuted);
    return Material(
      color: active ? AppColors.surfaceRaised : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: AppColors.ringStrong),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: SizedBox(
          height: 52,
          child: Padding(
            padding: const EdgeInsets.only(left: 12, right: 4),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('KSeF', style: text.titleSmall),
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(color: color),
                      ),
                    ],
                  ),
                ),
                if (syncing)
                  const SizedBox(
                    width: 40,
                    child: Center(child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))),
                  )
                else if (!s.broken)
                  IconButton(
                    tooltip: 'Pobierz nowe faktury',
                    onPressed: onSync,
                    icon: const Glyph(AppIcons.arrowsClockwise, size: 18),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Połączenie lokalu z KSeF (0128, funkcja Edge `ksef`): lokal sam tworzy token w Aplikacji Podatnika KSeF z prawem
/// „przeglądanie faktur” i wkleja go tutaj. Token idzie prosto na serwer, leży tam zaszyfrowany i panel go już nie
/// pokazuje. Połączony lokal widzi stan, pobiera od razu, zmienia token albo rozłącza.
class KsefSheet extends ConsumerStatefulWidget {
  const KsefSheet({
    super.key,
    required this.query,
    required this.status,
    required this.syncing,
    required this.onSync,
    required this.onClose,
  });

  final InvoicesQuery query;
  final KsefStatus status;
  final bool syncing;
  final VoidCallback onSync;
  final VoidCallback onClose;

  @override
  ConsumerState<KsefSheet> createState() => _KsefSheetState();
}

class _KsefSheetState extends ConsumerState<KsefSheet> {
  late final _nip = TextEditingController(text: widget.status.nip ?? '');
  final _token = TextEditingController();
  final _errors = <String, String>{};
  bool _busy = false;

  /// Formularz tokenu przy działającym połączeniu („Zmień token”).
  bool _changing = false;

  @override
  void initState() {
    super.initState();
    if (widget.status.canManage && _nip.text.isEmpty) _fillNip();
  }

  /// NIP z danych właściciela (Ustawienia → Lokal), żeby nie przepisywać go drugi raz.
  Future<void> _fillNip() async {
    try {
      final owner = await ref.read(ownerDetailsProvider(widget.query.restaurantId).future);
      if (mounted && _nip.text.isEmpty) _nip.text = owner.nip ?? '';
    } catch (_) {
      // Bez danych właściciela NIP wpisuje się ręcznie.
    }
  }

  @override
  void dispose() {
    _nip.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_busy) return;
    final nip = digitsOf(_nip.text);
    final token = _token.text.trim();
    setState(() {
      _errors
        ..clear()
        ..addAll({
          if (nip.length != 10)
            'nip': 'NIP ma 10 cyfr.'
          else if (!nipValid(nip))
            'nip': 'Sprawdź NIP: cyfra kontrolna się nie zgadza.',
          if (token.length < 20 || token.contains(RegExp(r'\s'))) 'token': 'Wklej cały token, bez spacji.',
        });
    });
    if (_errors.isNotEmpty) return;
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(invoiceRepositoryProvider)
          .connect(widget.query.restaurantId, nip: nip, token: token, memberId: widget.query.memberId);
      if (!mounted) return;
      _token.clear();
      setState(() => _changing = false);
      showMessage(
        context,
        result.added == 0 ? 'KSeF połączony. Na razie nie ma w nim faktur.' : 'KSeF połączony. Faktury: ${result.added}.',
        tone: ToastTone.success,
      );
    } catch (e) {
      if (mounted) setState(() => _errors['token'] = errorText(e));
    } finally {
      // Połączenie mogło się zapisać, a dopiero pobranie nie udać.
      ref.invalidate(invoicesProvider(widget.query));
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    final ok = await confirm(
      context,
      title: 'Rozłączyć KSeF?',
      message: 'Nowe faktury przestaną się pobierać, a token zniknie z Table. Pobrane faktury zostaną na liście.',
      action: 'Rozłącz',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(invoiceRepositoryProvider).disconnect(widget.query.restaurantId);
      ref.invalidate(invoicesProvider(widget.query));
      if (mounted) showMessage(context, 'KSeF rozłączony.');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _step(int n, String title, String body) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 24,
            child: Text('$n.', style: text.titleSmall?.copyWith(color: AppColors.accent)),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.titleSmall),
                const SizedBox(height: 2),
                SelectableText(body, style: text.bodyMedium?.copyWith(color: AppColors.textMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _form() => [
    _step(1, 'Zaloguj się do Aplikacji Podatnika KSeF', 'Adres: ap.ksef.mf.gov.pl. Wybierz firmę, na którą dostawcy '
        'wystawiają faktury.'),
    _step(2, 'Utwórz token', 'W części „Tokeny” zaznacz tylko „przeglądanie faktur”. Token widać raz, więc skopiuj go '
        'od razu.'),
    _step(3, 'Wklej go tutaj', 'Token trafia prosto na serwer Table i leży tam zaszyfrowany. Panel go już nie pokaże.'),
    const SizedBox(height: 4),
    SheetField(
      label: 'NIP firmy',
      child: TextField(
        controller: _nip,
        enabled: !_busy,
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9 -]'))],
        decoration: sheetInput(hint: '10 cyfr').copyWith(errorText: _errors['nip'], errorMaxLines: 3),
        onChanged: (_) => setState(() => _errors.remove('nip')),
      ),
    ),
    const SizedBox(height: 14),
    SheetField(
      label: 'Token KSeF',
      child: TextField(
        controller: _token,
        enabled: !_busy,
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        decoration: sheetInput(hint: 'Wklej token').copyWith(errorText: _errors['token'], errorMaxLines: 6),
        onChanged: (_) => setState(() => _errors.remove('token')),
        onSubmitted: (_) => _connect(),
      ),
    ),
  ];

  Widget _fact(String label, String value, {Color? color}) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 150, child: Text(label, style: text.bodyMedium?.copyWith(color: AppColors.textMuted))),
          Expanded(child: Text(value, style: text.bodyMedium?.copyWith(color: color))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final s = widget.status;
    final now = DateTime.now();
    final form = s.canManage && (!s.connected || s.broken || _changing);
    final muted = text.bodyMedium?.copyWith(color: AppColors.textMuted);

    return SizedBox(
      width: ksefSheetWidth,
      child: SideSheetFrame(
        end: true,
        title: 'KSeF',
        subtitle: s.connected ? (s.broken ? 'Potrzebny nowy token' : 'Połączony') : 'Niepołączony',
        onClose: widget.onClose,
        footer: form
            ? Row(
                mainAxisAlignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  if (_changing)
                    TextButton(
                      onPressed: _busy ? null : () => setState(() => _changing = false),
                      child: const Text('Anuluj'),
                    ),
                  FilledButton(
                    onPressed: _busy ? null : _connect,
                    child: Text(_busy ? 'Sprawdzamy token…' : 'Połącz i pobierz faktury'),
                  ),
                ],
              )
            : s.connected
            ? Row(
                spacing: 8,
                children: [
                  if (s.canManage)
                    TextButton(
                      onPressed: _busy ? null : _disconnect,
                      style: TextButton.styleFrom(foregroundColor: AppColors.error),
                      child: const Text('Rozłącz'),
                    ),
                  const Spacer(),
                  if (s.canManage)
                    OutlinedButton(
                      onPressed: _busy ? null : () => setState(() => _changing = true),
                      child: const Text('Zmień token'),
                    ),
                  if (!s.broken)
                    FilledButton(
                      onPressed: _busy || widget.syncing ? null : widget.onSync,
                      child: Text(widget.syncing ? 'Pobieramy…' : 'Pobierz teraz'),
                    ),
                ],
              )
            : null,
        children: [
          if (s.connected && !_changing) ...[
            _fact('NIP', s.nip ?? '—'),
            if (s.env != 'prod') _fact('Środowisko', 'testowe (${s.env})', color: AppColors.warning),
            if (s.connectedAt != null) _fact('Połączony', syncedText(s.connectedAt!, now)),
            _fact('Ostatnie pobranie', s.lastSyncAt == null ? 'jeszcze nie było' : syncedText(s.lastSyncAt!, now)),
            if (s.pendingDetails > 0)
              _fact('Bez pozycji', '${invoicesText(s.pendingDetails)}. Pozycje i terminy dojdą same: KSeF ogranicza liczbę '
                  'pobrań na godzinę.'),
            if (s.lastError != null)
              _fact('Problem', s.lastError!, color: s.broken ? AppColors.error : AppColors.warning),
            const SizedBox(height: 10),
            Text(
              'Nowe faktury zakupu pobierają się raz na dobę, w nocy, i zawsze gdy klikniesz „Pobierz teraz”. Termin '
              'i zapłatę prowadzisz w Table; do KSeF nic nie wysyłamy.',
              style: muted,
            ),
            const SizedBox(height: 20),
          ],
          if (form)
            ..._form()
          else if (!s.connected)
            Text(
              'Po połączeniu faktury od dostawców wchodzą na listę same, z pozycjami i terminem płatności. Połączyć KSeF '
              'może kierownik albo właściciel, zalogowany na swoje konto w panelu.',
              style: muted,
            ),
        ],
      ),
    );
  }
}
