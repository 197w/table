import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/models.dart';
import '../../data/providers.dart';
import '../../shared/panel_widgets.dart';
import '../../shared/side_panel.dart';

const _tabular = [FontFeature.tabularFigures()];

/// Szerokość okna opinii przy prawej krawędzi.
const reviewSheetWidth = 480.0;

/// Stałe szerokości wąskich kolumn tabeli opinii; gość i treść dzielą resztę.
const _scoreWidth = 76.0;
const _dateWidth = 110.0;
const _replyWidth = 150.0;
const _actionWidth = 112.0;

String _stars(int n) => switch (n) {
  1 => '1 gwiazdka',
  2 || 3 || 4 => '$n gwiazdki',
  _ => '$n gwiazdek',
};

/// Opinie gości o lokalu. Odpowiada kierownik albo właściciel (`canManage`); odpowiedź widzą wszyscy goście.
///
/// Od 03.12.2026 w nowym układzie jak Flota (prośba użytkownika: „Opinie zaktualizuj do nowego UI”): po lewej panel
/// z wyszukiwaniem (gość, treść, odpowiedź) i filtrami z liczbą opinii (Odpowiedź, Weryfikacja, Ocena kuchni)
/// zamiast przełącznika Wszystkie / Bez odpowiedzi / Zweryfikowane, po prawej kafle ze średnimi i tabela; kliknięta
/// opinia otwiera okno przy prawej krawędzi z całą treścią i odpowiedzią lokalu (wcześniej karty z polem odpowiedzi).
class ReviewsScreen extends ConsumerStatefulWidget {
  const ReviewsScreen({super.key});

  @override
  ConsumerState<ReviewsScreen> createState() => _ReviewsScreenState();
}

class _ReviewsScreenState extends ConsumerState<ReviewsScreen> {
  final _search = TextEditingController();
  final _replied = <bool>{};
  final _verified = <bool>{};
  final _food = <int>{};
  final _closed = <String>{};
  bool _panelOpen = true;
  String? _open;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggleSet<T>(Set<T> set, T value) => setState(() => set.contains(value) ? set.remove(value) : set.add(value));

  void _select(String? id) => setState(() => _open = _open == id ? null : id);

  @override
  Widget build(BuildContext context) {
    final restaurant = ref.watch(currentRestaurantProvider);
    if (restaurant == null) return const LoadingView();
    final async = ref.watch(reviewsProvider(restaurant.id));
    final all = async.value ?? const <PanelReview>[];

    final query = _search.text.trim().toLowerCase();
    final visible = [
      for (final r in all)
        if ((_replied.isEmpty || _replied.contains(r.replyBody != null)) &&
            (_verified.isEmpty || _verified.contains(r.isVerified)) &&
            (_food.isEmpty || _food.contains(r.food)) &&
            (query.isEmpty || [r.author, ?r.body, ?r.replyBody].any((t) => t.toLowerCase().contains(query))))
          r,
    ];

    final panel = SidePanel(
      header: const PanelTitle(icon: AppIcons.chatCircle, title: 'Opinie'),
      search: _search,
      searchHint: 'Szukaj w opiniach',
      onSearch: () => setState(() {}),
      children: [
        FilterSection(
          title: 'Odpowiedź',
          first: true,
          open: !_closed.contains('reply'),
          onToggle: () => _toggleSet(_closed, 'reply'),
          options: [
            for (final (replied, label) in const [(false, 'Bez odpowiedzi'), (true, 'Z odpowiedzią')])
              (
                label: label,
                count: all.where((r) => (r.replyBody != null) == replied).length,
                checked: _replied.contains(replied),
                onChanged: (_) => _toggleSet(_replied, replied),
                dot: replied ? AppColors.accent : TileColors.amber,
              ),
          ],
        ),
        FilterSection(
          title: 'Weryfikacja',
          open: !_closed.contains('verified'),
          onToggle: () => _toggleSet(_closed, 'verified'),
          options: [
            for (final (verified, label) in const [(true, 'Zweryfikowane'), (false, 'Niezweryfikowane')])
              (
                label: label,
                count: all.where((r) => r.isVerified == verified).length,
                checked: _verified.contains(verified),
                onChanged: (_) => _toggleSet(_verified, verified),
                dot: verified ? AppColors.accent : null,
              ),
          ],
        ),
        FilterSection(
          title: 'Ocena kuchni',
          open: !_closed.contains('food'),
          onToggle: () => _toggleSet(_closed, 'food'),
          options: [
            for (var n = 5; n >= 1; n--)
              (
                label: _stars(n),
                count: all.where((r) => r.food == n).length,
                checked: _food.contains(n),
                onChanged: (_) => _toggleSet(_food, n),
                dot: null,
              ),
          ],
        ),
      ],
    );

    final content = async.when(
      skipLoadingOnReload: true,
      loading: () => const LoadingView(),
      error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(reviewsProvider(restaurant.id))),
      data: (_) => all.isEmpty
          ? const MessageView(
              icon: AppIcons.chatCircle,
              title: 'Brak opinii',
              message: 'Goście mogą ocenić lokal po wizycie. Opinie pojawią się tutaj.',
            )
          : Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 32, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Summary(reviews: all),
                  const SizedBox(height: 16),
                  Expanded(
                    child: _ReviewTable(
                      reviews: visible,
                      openId: _open,
                      canReply: restaurant.canManage,
                      onOpen: (r) => _select(r.id),
                    ),
                  ),
                ],
              ),
            ),
    );

    final open = all.where((r) => r.id == _open).firstOrNull;
    return SidePanelLayout(
      open: _panelOpen,
      onToggle: () => setState(() => _panelOpen = !_panelOpen),
      panel: panel,
      content: content,
      endSheet: open == null
          ? null
          : _ReviewSheet(
              key: ValueKey('opinia ${open.id}'),
              review: open,
              canReply: restaurant.canManage,
              onSaved: () => ref.invalidate(reviewsProvider(restaurant.id)),
              onClose: () => _select(null),
            ),
    );
  }
}

/// Średnie ze zweryfikowanych opinii (kuchnia liczy się do rankingu) i ile opinii czeka na odpowiedź.
class _Summary extends StatelessWidget {
  const _Summary({required this.reviews});

  final List<PanelReview> reviews;

  @override
  Widget build(BuildContext context) {
    final verified = reviews.where((r) => r.isVerified).toList();
    String avg(int Function(PanelReview) pick) {
      final v = averageOf(verified.map(pick));
      return v == null ? '–' : Fmt.rating(v);
    }

    final unanswered = reviews.where((r) => r.replyBody == null).length;
    return Row(
      children: [
        Expanded(
          child: StatTile(
            label: 'Kuchnia',
            value: avg((r) => r.food),
            icon: AppIcons.forkKnife,
            hint: 'liczy się do rankingu',
            accent: true,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: StatTile(label: 'Obsługa', value: avg((r) => r.service), icon: AppIcons.users, color: TileColors.blue),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: StatTile(
            label: 'Atmosfera',
            value: avg((r) => r.ambience),
            icon: AppIcons.armchair,
            color: TileColors.violet,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: StatTile(
            label: 'Zweryfikowane opinie',
            value: '${verified.length}',
            icon: AppIcons.checkCircle,
            hint: 'z ${reviews.length} wszystkich',
            color: TileColors.green,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: StatTile(
            label: 'Bez odpowiedzi',
            value: '$unanswered',
            icon: AppIcons.chatCircle,
            color: unanswered > 0 ? TileColors.amber : TileColors.green,
          ),
        ),
      ],
    );
  }
}

/// Opinie jako tabela jak Flota: gość z weryfikacją, trzy oceny, początek treści, data, odpowiedź i przycisk
/// („Odpowiedz” przy opinii bez odpowiedzi, inaczej „Szczegóły”), który otwiera to samo okno co kliknięcie wiersza.
class _ReviewTable extends StatelessWidget {
  const _ReviewTable({required this.reviews, required this.canReply, required this.onOpen, this.openId});

  final List<PanelReview> reviews;
  final bool canReply;
  final String? openId;
  final ValueChanged<PanelReview> onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 40,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                tableHead(context, 'Gość', 2),
                tableHead(context, 'Kuchnia', 0, width: _scoreWidth),
                tableHead(context, 'Obsługa', 0, width: _scoreWidth),
                tableHead(context, 'Atmosfera', 0, width: _scoreWidth + 8),
                tableHead(context, 'Opinia', 4),
                tableHead(context, 'Dodana', 0, width: _dateWidth),
                tableHead(context, 'Odpowiedź', 0, width: _replyWidth),
                const SizedBox(width: _actionWidth),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: AppColors.ring),
        Expanded(
          child: reviews.isEmpty
              ? Center(
                  child: Text(
                    'Nic nie znaleziono. Zmień wyszukiwanie albo filtry po lewej.',
                    style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                  ),
                )
              : ListView.separated(
                  itemCount: reviews.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: AppColors.ring),
                  itemBuilder: (context, i) {
                    final r = reviews[i];
                    return _ReviewRow(review: r, open: openId == r.id, canReply: canReply, onTap: () => onOpen(r));
                  },
                ),
        ),
      ],
    );
  }
}

class _ReviewRow extends StatelessWidget {
  const _ReviewRow({required this.review, required this.open, required this.canReply, required this.onTap});

  final PanelReview review;
  final bool open;
  final bool canReply;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final r = review;
    final muted = text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular);
    final replied = r.replyBody != null;
    return Material(
      color: open ? AppColors.accentTint : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  flex: 2,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          r.author,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                        ),
                        Row(
                          children: [
                            if (r.isVerified) ...[
                              Glyph(AppIcons.checkCircle, size: 12, color: AppColors.accent),
                              const SizedBox(width: 4),
                            ],
                            Flexible(
                              child: Text(
                                r.verificationLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: muted?.copyWith(color: r.isVerified ? AppColors.accent : AppColors.textMuted),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(width: _scoreWidth, child: _ScoreCell(value: r.food)),
                SizedBox(width: _scoreWidth, child: _ScoreCell(value: r.service)),
                SizedBox(width: _scoreWidth + 8, child: _ScoreCell(value: r.ambience)),
                Expanded(
                  flex: 4,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 16),
                    child: Text(
                      r.body ?? 'Bez treści, same oceny',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: r.body == null ? text.bodyMedium?.copyWith(color: AppColors.textMuted) : text.bodyMedium,
                    ),
                  ),
                ),
                SizedBox(
                  width: _dateWidth,
                  child: Text(Fmt.capitalize(Fmt.dayShort(r.createdAt)), style: text.bodyMedium?.copyWith(fontFeatures: _tabular)),
                ),
                SizedBox(
                  width: _replyWidth,
                  child: Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: replied ? AppColors.accent : TileColors.amber,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          replied ? 'Odpowiedziano' : 'Bez odpowiedzi',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: _actionWidth,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: onTap,
                      style: TextButton.styleFrom(foregroundColor: AppColors.accent, minimumSize: const Size(0, 34)),
                      child: Text(canReply && !replied ? 'Odpowiedz' : 'Szczegóły'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Ocena w tabeli: gwiazdka i liczba, kolor gwiazdki według oceny.
class _ScoreCell extends StatelessWidget {
  const _ScoreCell({required this.value});

  final int value;

  @override
  Widget build(BuildContext context) {
    final color = value >= 4
        ? AppColors.accent
        : value == 3
        ? TileColors.amber
        : TileColors.rose;
    return Row(
      children: [
        Glyph(AppIcons.starFill, size: 13, color: color),
        const SizedBox(width: 5),
        Text('$value', style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontFeatures: _tabular)),
      ],
    );
  }
}

/// Opinia przy prawej krawędzi, nad tabelą (03.12.2026): oceny, cena na osobę, cała treść i odpowiedź lokalu.
/// Kierownik i właściciel piszą odpowiedź w polu i publikują ją przyciskiem na dole; reszta widzi ją bez pola.
class _ReviewSheet extends ConsumerStatefulWidget {
  const _ReviewSheet({
    super.key,
    required this.review,
    required this.canReply,
    required this.onSaved,
    required this.onClose,
  });

  final PanelReview review;
  final bool canReply;
  final VoidCallback onSaved;
  final VoidCallback onClose;

  @override
  ConsumerState<_ReviewSheet> createState() => _ReviewSheetState();
}

class _ReviewSheetState extends ConsumerState<_ReviewSheet> {
  late final _reply = TextEditingController(text: widget.review.replyBody ?? '');
  bool _busy = false;

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  Future<void> _save(String body) async {
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).replyToReview(widget.review.id, body);
      widget.onSaved();
      if (mounted) {
        if (body.trim().isEmpty) _reply.clear();
        showMessage(
          context,
          body.trim().isEmpty ? 'Odpowiedź usunięta.' : 'Odpowiedź opublikowana.',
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
    final r = widget.review;
    final text = Theme.of(context).textTheme;
    final changed = _reply.text.trim() != (r.replyBody ?? '').trim();
    return SizedBox(
      width: reviewSheetWidth,
      child: SideSheetFrame(
        end: true,
        title: r.author,
        subtitle: '${r.verificationLabel} · ${Fmt.dayShort(r.createdAt)}',
        onClose: widget.onClose,
        footer: widget.canReply
            ? Row(
                children: [
                  if (r.replyBody != null)
                    TextButton(
                      onPressed: _busy ? null : () => _save(''),
                      style: TextButton.styleFrom(foregroundColor: AppColors.error),
                      child: const Text('Usuń odpowiedź'),
                    ),
                  const Spacer(),
                  FilledButton(
                    onPressed: _busy || !changed || _reply.text.trim().isEmpty ? null : () => _save(_reply.text),
                    child: Text(r.replyBody == null ? 'Opublikuj odpowiedź' : 'Zapisz odpowiedź'),
                  ),
                ],
              )
            : null,
        children: [
          const SheetHeading('Oceny'),
          const SizedBox(height: 10),
          _Score(label: 'Kuchnia', value: r.food),
          const SizedBox(height: 6),
          _Score(label: 'Obsługa', value: r.service),
          const SizedBox(height: 6),
          _Score(label: 'Atmosfera', value: r.ambience),
          if (r.pricePerPerson != null) ...[
            const SizedBox(height: 10),
            Text(
              'Wydał ok. ${r.pricePerPerson} zł na osobę',
              style: text.bodyMedium?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
            ),
          ],
          const SizedBox(height: 22),
          const SheetHeading('Opinia'),
          const SizedBox(height: 8),
          SelectableText(
            r.body ?? 'Gość nie napisał treści, tylko ocenił lokal.',
            style: r.body == null ? text.bodyMedium?.copyWith(color: AppColors.textMuted) : text.bodyLarge,
          ),
          const SizedBox(height: 22),
          SheetHeading(
            'Odpowiedź lokalu',
            trailing: r.replyAt == null ? null : Fmt.dayShort(r.replyAt!),
          ),
          const SizedBox(height: 8),
          if (widget.canReply)
            TextField(
              controller: _reply,
              enabled: !_busy,
              minLines: 4,
              maxLines: 10,
              maxLength: 1000,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText: 'Podziękuj, wyjaśnij albo zaproś ponownie. Odpowiedź widzą wszyscy goście.',
              ),
            )
          else
            Text(
              r.replyBody ?? 'Lokal jeszcze nie odpowiedział.',
              style: r.replyBody == null ? text.bodyMedium?.copyWith(color: AppColors.textMuted) : text.bodyMedium,
            ),
        ],
      ),
    );
  }
}

class _Score extends StatelessWidget {
  const _Score({required this.label, required this.value});

  final String label;
  final int value;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        SizedBox(width: 96, child: Text(label, style: text.bodyMedium?.copyWith(color: AppColors.textMuted))),
        for (var i = 1; i <= 5; i++) ...[
          Glyph(
            i <= value ? AppIcons.starFill : AppIcons.star,
            size: 16,
            color: i <= value ? AppColors.accent : AppColors.textDisabled,
          ),
          const SizedBox(width: 2),
        ],
        const SizedBox(width: 8),
        Text('$value/5', style: text.bodyMedium?.copyWith(fontFeatures: _tabular)),
      ],
    );
  }
}
