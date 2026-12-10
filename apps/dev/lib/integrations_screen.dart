import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import 'data.dart';
import 'reports_screen.dart' show monoStyle, whenText;

/// Boty (np. OpenBot): webhook z każdym nowym zgłoszeniem i API do czytania i zmiany zgłoszeń (10.12.2026, prośba
/// użytkownika: „dodaj też możliwość, żebym mógł tam jakoś podpiąć OpenBot”).
class IntegrationsScreen extends StatefulWidget {
  const IntegrationsScreen({super.key, required this.repository, this.supabaseUrl});

  final DevRepository repository;

  /// Adres projektu do opisu API. Null: z env.json.
  final String? supabaseUrl;

  @override
  State<IntegrationsScreen> createState() => _IntegrationsScreenState();
}

class _IntegrationsScreenState extends State<IntegrationsScreen> {
  List<DevWebhook>? _hooks;
  List<DevApiToken>? _tokens;
  Object? _error;

  DevRepository get _repo => widget.repository;

  String get _apiUrl => DevRepository.apiUrl(widget.supabaseUrl ?? Env.supabaseUrl);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final hooks = await _repo.webhooks();
      final tokens = await _repo.apiTokens();
      if (mounted) {
        setState(() {
          _hooks = hooks;
          _tokens = tokens;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(Future<void> Function() action, String done) async {
    try {
      await action();
      if (!mounted) return;
      showMessage(context, done, tone: ToastTone.success);
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _copy(String value, String what) {
    Clipboard.setData(ClipboardData(text: value));
    showMessage(context, '$what w schowku.');
  }

  Future<void> _editWebhook([DevWebhook? hook]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _WebhookDialog(repository: _repo, hook: hook),
    );
    if (saved == true) await _load();
  }

  Future<void> _deleteWebhook(DevWebhook hook) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Usunąć „${hook.name}”?'),
        content: const Text('Nowe zgłoszenia przestaną trafiać pod ten adres.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Anuluj')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Usuń')),
        ],
      ),
    );
    if (ok == true) await _run(() => _repo.deleteWebhook(hook.id), 'Webhook usunięty.');
  }

  Future<void> _newToken() async {
    final name = await showDialog<String>(context: context, builder: (_) => const _TokenNameDialog());
    if (name == null || !mounted) return;
    try {
      final token = await _repo.createApiToken(name);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('Nowy token API'),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Skopiuj go teraz i wklej w ustawieniach bota. Drugi raz go nie zobaczysz.'),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.ring),
                  ),
                  child: SelectableText(token, style: monoStyle.copyWith(color: AppColors.text)),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => _copy(token, 'Token'), child: const Text('Kopiuj')),
            FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Gotowe')),
          ],
        ),
      );
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _revoke(DevApiToken token) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Unieważnić token „${token.name}”?'),
        content: const Text('Bot z tym tokenem straci dostęp od razu. Tego nie da się cofnąć.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Anuluj')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Unieważnij')),
        ],
      ),
    );
    if (ok == true) await _run(() => _repo.revokeApiToken(token.id), 'Token unieważniony.');
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final hooks = _hooks;
    final tokens = _tokens;
    if (_error != null && hooks == null) return ErrorView(error: _error!, onRetry: _load);
    if (hooks == null || tokens == null) return const LoadingView();

    Widget card(List<Widget> children) => Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.ring),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );

    Widget heading(String title, String description, {Widget? action}) => Padding(
      padding: const EdgeInsets.only(top: 28, bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.titleMedium),
                const SizedBox(height: 2),
                Text(description, style: text.bodySmall?.copyWith(color: AppColors.textMuted)),
              ],
            ),
          ),
          ?action,
        ],
      ),
    );

    Widget code(String value, String what) => Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(8)),
      child: Row(
        children: [
          Expanded(child: SelectableText(value, style: monoStyle.copyWith(color: AppColors.text))),
          IconButton(tooltip: 'Kopiuj', onPressed: () => _copy(value, what), icon: const Glyph(AppIcons.copy, size: 16)),
        ],
      ),
    );

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(28, 22, 28, 40),
          children: [
            Text('Integracje', style: text.headlineSmall),
            const SizedBox(height: 6),
            Text(
              'Boty, np. OpenBot, mogą dostawać każde nowe zgłoszenie (webhook) i same czytać oraz oznaczać '
              'zgłoszenia (API z tokenem). Oba sposoby działają osobno albo razem.',
              style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
            ),
            heading('Jak podłączyć bota', 'Krok po kroku'),
            card([
              Text('1. Webhook: TableDev wysyła nowe zgłoszenie do bota', style: text.labelLarge),
              const SizedBox(height: 4),
              Text(
                'Dodaj webhook z adresem wejścia bota (to, co bot podaje jako „webhook” albo „hook URL”) i jego '
                'tokenem. Format „Wiadomość dla bota” wysyła {"message": "…", "name": "TableDev"} z nagłówkiem '
                'Authorization: Bearer <token>, jak wejście „agent” w botach typu OpenClaw (/hooks/agent). Format '
                '„JSON” wysyła całe zgłoszenie: {"event", "message", "report"}. „Wyślij próbę” sprawdza połączenie.',
                style: text.bodySmall?.copyWith(color: AppColors.textMuted, height: 1.5),
              ),
              const SizedBox(height: 14),
              Text('2. API: bot czyta zgłoszenia i zmienia ich stan', style: text.labelLarge),
              const SizedBox(height: 4),
              Text(
                'Utwórz token poniżej i daj go botowi razem z adresem API. Bot wysyła nagłówek '
                'Authorization: Bearer tdv_…, a zmiany zapisuje w notatce z nazwą tokenu.',
                style: text.bodySmall?.copyWith(color: AppColors.textMuted, height: 1.5),
              ),
              code(_apiUrl, 'Adres API'),
              code('curl -H "Authorization: Bearer TOKEN" "$_apiUrl/reports?status=new"', 'Przykład'),
              code(
                'curl -X PATCH -H "Authorization: Bearer TOKEN" -H "Content-Type: application/json" '
                    '-d \'{"status": "in_progress", "note": "Sprawdzam"}\' "$_apiUrl/reports/123"',
                'Przykład',
              ),
              const SizedBox(height: 6),
              Text(
                'GET /reports (filtry status, app, kind, search, limit) · GET /reports/{id} (stos, dziennik, zrzut '
                'na 10 minut) · PATCH /reports/{id} (status: new, in_progress, resolved, ignored; note)',
                style: text.bodySmall?.copyWith(color: AppColors.textMuted, height: 1.5),
              ),
            ]),
            heading(
              'Webhooki',
              'Nowe zgłoszenia wysyłane od razu pod adres bota',
              action: FilledButton.icon(
                onPressed: _editWebhook,
                icon: const Glyph(AppIcons.plus, size: 16),
                label: const Text('Dodaj webhook'),
              ),
            ),
            if (hooks.isEmpty)
              card([Text('Nie ma jeszcze webhooków.', style: text.bodyMedium?.copyWith(color: AppColors.textMuted))])
            else
              for (final h in hooks)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _WebhookCard(
                    hook: h,
                    onTest: () => _run(() => _repo.testWebhook(h.id), 'Próba wysłana. Odpowiedź bota pojawi się za chwilę.'),
                    onEdit: () => _editWebhook(h),
                    onDelete: () => _deleteWebhook(h),
                    onRefresh: _load,
                  ),
                ),
            heading(
              'Tokeny API',
              'Dostęp botów do zgłoszeń przez API',
              action: FilledButton.icon(
                onPressed: _newToken,
                icon: const Glyph(AppIcons.key, size: 16),
                label: const Text('Nowy token'),
              ),
            ),
            card([
              if (tokens.isEmpty)
                Text('Nie ma jeszcze tokenów.', style: text.bodyMedium?.copyWith(color: AppColors.textMuted))
              else
                for (final (i, t) in tokens.indexed) ...[
                  if (i > 0) Divider(height: 20, color: AppColors.ring),
                  Row(
                    children: [
                      Glyph(AppIcons.key, size: 18, color: t.revoked ? AppColors.textDisabled : AppColors.accent),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t.name,
                              style: text.labelLarge?.copyWith(color: t.revoked ? AppColors.textMuted : AppColors.text),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              [
                                '${t.prefix}…',
                                'utworzony ${whenText(t.createdAt)}',
                                t.lastUsedAt == null ? 'jeszcze nie użyty' : 'użyty ${whenText(t.lastUsedAt!)}',
                                if (t.revokedAt != null) 'unieważniony ${whenText(t.revokedAt!)}',
                              ].join(' · '),
                              style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                            ),
                          ],
                        ),
                      ),
                      if (!t.revoked) TextButton(onPressed: () => _revoke(t), child: const Text('Unieważnij')),
                    ],
                  ),
                ],
            ]),
          ],
        ),
      ),
    );
  }
}

class _WebhookCard extends StatelessWidget {
  const _WebhookCard({
    required this.hook,
    required this.onTest,
    required this.onEdit,
    required this.onDelete,
    required this.onRefresh,
  });

  final DevWebhook hook;
  final VoidCallback onTest;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final h = hook;
    final apps = [for (final a in ReportApp.values) if (h.apps.contains(a.key)) a.label].join(', ');
    final kinds = [for (final k in ReportKind.values) if (h.kinds.contains(k.key)) k.label].join(', ');
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.ring),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Glyph(AppIcons.robot, size: 20, color: h.enabled ? AppColors.accent : AppColors.textDisabled),
              const SizedBox(width: 10),
              Expanded(child: Text(h.name, style: text.titleSmall)),
              if (!h.enabled) Tag('WYŁĄCZONY', color: AppColors.textMuted),
              const SizedBox(width: 8),
              TextButton(onPressed: h.enabled ? onTest : null, child: const Text('Wyślij próbę')),
              IconButton(tooltip: 'Zmień', onPressed: onEdit, icon: const Glyph(AppIcons.pencil, size: 16)),
              IconButton(tooltip: 'Usuń', onPressed: onDelete, icon: Glyph(AppIcons.trash, size: 16, color: AppColors.error)),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(h.url, style: monoStyle.copyWith(color: AppColors.textMuted)),
          const SizedBox(height: 6),
          Text(
            '${h.format.label} · ${h.hasToken ? 'z tokenem' : 'bez tokenu'} · $apps · $kinds',
            style: text.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
          if (h.calls.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Text('Ostatnie wysyłki', style: text.labelMedium),
                const Spacer(),
                TextButton(onPressed: onRefresh, child: const Text('Odśwież')),
              ],
            ),
            for (final c in h.calls)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: c.ok ? AppColors.accent : (c.pending ? AppColors.textMuted : AppColors.error),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        [
                          whenText(c.at),
                          if (c.test) 'próba' else if (c.reportId != null) '#${c.reportId}',
                          if (c.statusCode != null) 'HTTP ${c.statusCode}',
                          if (c.timedOut) 'bot nie odpowiedział w 8 s',
                          ?c.error,
                          if (c.pending) 'czeka na odpowiedź',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _WebhookDialog extends StatefulWidget {
  const _WebhookDialog({required this.repository, this.hook});

  final DevRepository repository;
  final DevWebhook? hook;

  @override
  State<_WebhookDialog> createState() => _WebhookDialogState();
}

class _WebhookDialogState extends State<_WebhookDialog> {
  late final _name = TextEditingController(text: widget.hook?.name ?? 'OpenBot');
  late final _url = TextEditingController(text: widget.hook?.url ?? '');
  final _token = TextEditingController();
  late WebhookFormat _format = widget.hook?.format ?? WebhookFormat.agent;
  late final Set<String> _apps = {...widget.hook?.apps ?? {for (final a in ReportApp.values) a.key}};
  late final Set<String> _kinds = {...widget.hook?.kinds ?? {for (final k in ReportKind.values) k.key}};
  late bool _enabled = widget.hook?.enabled ?? true;
  bool _removeToken = false;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final typed = _token.text.trim();
      await widget.repository.saveWebhook(
        id: widget.hook?.id,
        name: _name.text,
        url: _url.text,
        // Puste pole przy zmianie zostawia obecny token; „Usuń token” wysyła pusty napis.
        token: _removeToken ? '' : (typed.isEmpty ? null : typed),
        format: _format,
        apps: _apps,
        kinds: _kinds,
        enabled: _enabled,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final hook = widget.hook;
    Widget toggle(String label, bool on, VoidCallback onTap) =>
        FilterChip(label: Text(label), selected: on, onSelected: (_) => setState(onTap));
    return AlertDialog(
      title: Text(hook == null ? 'Nowy webhook' : 'Webhook „${hook.name}”'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(controller: _name, decoration: const InputDecoration(labelText: 'Nazwa')),
              const SizedBox(height: 12),
              TextField(
                controller: _url,
                decoration: const InputDecoration(labelText: 'Adres bota', hintText: 'https://…/hooks/agent'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _token,
                obscureText: true,
                enabled: !_removeToken,
                decoration: InputDecoration(
                  labelText: 'Token bota (opcjonalnie)',
                  helperText: hook?.hasToken == true
                      ? 'Puste pole zostawia obecny token.'
                      : 'Wysyłany jako Authorization: Bearer <token>.',
                ),
              ),
              if (hook?.hasToken == true)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _removeToken,
                  onChanged: (v) => setState(() => _removeToken = v ?? false),
                  title: const Text('Usuń token'),
                ),
              const SizedBox(height: 16),
              Text('Format', style: text.labelLarge),
              RadioGroup<WebhookFormat>(
                groupValue: _format,
                onChanged: (v) => setState(() => _format = v ?? _format),
                child: Column(
                  children: [
                    for (final f in WebhookFormat.values)
                      RadioListTile<WebhookFormat>(contentPadding: EdgeInsets.zero, value: f, title: Text(f.label)),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text('Z których aplikacji', style: text.labelLarge),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final a in ReportApp.values)
                    toggle(a.label, _apps.contains(a.key), () => _apps.contains(a.key) ? _apps.remove(a.key) : _apps.add(a.key)),
                ],
              ),
              const SizedBox(height: 12),
              Text('Jakie zgłoszenia', style: text.labelLarge),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final k in ReportKind.values)
                    toggle(k.label, _kinds.contains(k.key), () => _kinds.contains(k.key) ? _kinds.remove(k.key) : _kinds.add(k.key)),
                ],
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _enabled,
                onChanged: (v) => setState(() => _enabled = v),
                title: const Text('Włączony'),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Anuluj')),
        FilledButton(onPressed: _busy ? null : _save, child: const Text('Zapisz')),
      ],
    );
  }
}

class _TokenNameDialog extends StatefulWidget {
  const _TokenNameDialog();

  @override
  State<_TokenNameDialog> createState() => _TokenNameDialogState();
}

class _TokenNameDialogState extends State<_TokenNameDialog> {
  final _name = TextEditingController(text: 'OpenBot');

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Nowy token API'),
    content: SizedBox(
      width: 420,
      child: TextField(
        controller: _name,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Nazwa', helperText: 'Np. nazwa bota. Widać ją w notatkach zgłoszeń.'),
        onSubmitted: (v) => Navigator.pop(context, v.trim()),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Anuluj')),
      FilledButton(
        onPressed: () => _name.text.trim().isEmpty ? null : Navigator.pop(context, _name.text.trim()),
        child: const Text('Utwórz'),
      ),
    ],
  );
}
