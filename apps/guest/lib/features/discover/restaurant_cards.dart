import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../app/app.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../likes/likes.dart';
import '../restaurant/event_widgets.dart';

const _tabular = [FontFeature.tabularFigures()];

/// Ilustracja kuchni (Higgsfield, 27.11.2026, prośba użytkownika: wybór kuchni „w tym stylu” jak kategorie
/// w aplikacjach z jedzeniem; `assets/cuisines/<klucz>.webp`, przezroczyste tło). Od 29.11.2026 512 px
/// (prośba: „wszystkie mają być w wysokiej rozdzielczości”), od 30.11.2026 bezstratny WebP zamiast PNG (piksel
/// w piksel to samo, o 34% mniej; prośba o optymalizację „bez utraty wymiarów i jakości”): kafelek 68 punktów na
/// iPhonie to 204 px, a ilustracja na karcie lokalu bez zdjęcia do 150 punktów (450 px), więc plik jest tylko
/// pomniejszany.
/// Kuchnia bez ilustracji (spoza `cuisineNames`) dostaje ilustrację „Inna”.
class CuisineArt extends StatelessWidget {
  const CuisineArt({super.key, required this.slug, required this.size});

  final String slug;
  final double size;

  static String asset(String slug) => 'assets/cuisines/${cuisineNames.containsKey(slug) ? slug : 'inna'}.webp';

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Image.asset(
      asset(slug),
      width: size,
      height: size,
      fit: BoxFit.contain,
      excludeFromSemantics: true,
      cacheWidth: (size * dpr).round().clamp(1, 512),
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, _, _) => SizedBox(
        width: size,
        height: size,
        child: Center(child: Glyph(AppIcons.forkKnife, size: size * 0.5, color: AppColors.textMuted)),
      ),
    );
  }
}

/// Kolor kuchni na karcie bez zdjęcia: przygaszony, żeby karty bez zdjęć nie krzyczały.
Color cuisineColor(String slug) => switch (slug) {
  'polska' => const Color(0xFFE5484D),
  'wloska' => const Color(0xFF22A06B),
  'francuska' => const Color(0xFF8E6FE0),
  'grecka' => const Color(0xFF3B82F6),
  'hiszpanska' => const Color(0xFFF59E0B),
  'gruzinska' => const Color(0xFFD9772B),
  'turecka' => const Color(0xFFDC5A3C),
  'japonska' => const Color(0xFFE2557A),
  'chinska' => const Color(0xFFE0533F),
  'tajska' => const Color(0xFF3FAE5A),
  'wietnamska' => const Color(0xFF1FA2D8),
  'koreanska' => const Color(0xFFF07D35),
  'indyjska' => const Color(0xFFE8A317),
  'meksykanska' => const Color(0xFF7DB52F),
  'amerykanska' => const Color(0xFFC4782F),
  'wegetarianska' => const Color(0xFF8DBE2E),
  'weganska' => const Color(0xFF2FB98A),
  'srodziemnomorska' => const Color(0xFF16A8BE),
  'kawiarnia' => const Color(0xFFB0813F),
  _ => const Color(0xFF7C8796),
};

/// Zdjęcie lokalu na kartę. Bez zdjęcia: spokojna karta w kolorze kuchni z jej ikoną,
/// żeby wszystkie karty miały ten sam układ niezależnie od tego, co wgrał lokal.
class RestaurantCover extends StatelessWidget {
  const RestaurantCover({super.key, required this.url, required this.cuisine, this.height, this.compact = false});

  /// Zdjęcie lokalu albo dania. Null: karta z ikoną kuchni.
  final String? url;
  final String cuisine;
  final double? height;

  /// Mała miniatura w widoku listy: bez podpisu kuchni.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final url = this.url;
    final fallback = _CuisineCover(slug: cuisine, compact: compact);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return SizedBox(
      height: height,
      width: double.infinity,
      child: url == null
          ? fallback
          : LayoutBuilder(
              // Zdjęcie dekodowane w rozmiarze, w jakim je widać (miniatura 72 px nie trzyma w pamięci 1200 px).
              builder: (context, box) => Image.network(
                url,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                cacheWidth: box.maxWidth.isFinite ? (box.maxWidth * dpr).round() : null,
                // Zanim zdjęcie dojdzie, karta ma już kolor kuchni, a nie białą plamę.
                frameBuilder: (context, child, frame, sync) => AnimatedSwitcher(
                  duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
                  layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, ?current]),
                  child: frame == null && !sync ? fallback : child,
                ),
                errorBuilder: (_, _, _) => fallback,
              ),
            ),
    );
  }
}

class _CuisineCover extends StatelessWidget {
  const _CuisineCover({required this.slug, required this.compact});

  final String slug;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final color = cuisineColor(slug);
    final dark = AppColors.palette.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(color.withValues(alpha: dark ? 0.26 : 0.18), AppColors.surface),
            Color.alphaBlend(color.withValues(alpha: dark ? 0.10 : 0.06), AppColors.surface),
          ],
        ),
      ),
      child: Stack(
        children: [
          // Duża, wyblakła ilustracja w rogu daje karcie charakter bez zdjęcia.
          if (!compact)
            Positioned(
              right: -24,
              bottom: -30,
              child: Opacity(opacity: 0.14, child: CuisineArt(slug: slug, size: 150)),
            ),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CuisineArt(slug: slug, size: compact ? 44 : 72),
                if (!compact) ...[
                  const SizedBox(height: 8),
                  Text(
                    Fmt.capitalize(cuisinePhrase(slug)),
                    style: TextStyle(
                      fontFamily: AppTheme.fontFamily,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Color.lerp(color, AppColors.text, 0.35),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Ocena kuchni z gwiazdką: „4,7 (23)”. Bez zweryfikowanych opinii: „Brak ocen”.
class RatingBadge extends StatelessWidget {
  const RatingBadge({super.key, required this.restaurant, this.large = false});

  final RestaurantSummary restaurant;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final r = restaurant;
    if (r.foodAvg == null || r.verifiedReviews == 0) {
      return Text(
        'Brak ocen',
        style: text.labelMedium?.copyWith(color: AppColors.textMuted, fontWeight: FontWeight.w500),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Glyph(AppIcons.starFill, size: large ? 16 : 14, color: starColor()),
        const SizedBox(width: 4),
        Text(
          Fmt.rating(r.foodAvg!),
          style: (large ? text.titleSmall : text.labelLarge)?.copyWith(fontFeatures: _tabular),
        ),
        const SizedBox(width: 3),
        Text(
          '(${r.verifiedReviews})',
          style: text.labelMedium?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
        ),
      ],
    );
  }
}

/// Złota gwiazdka oceny: na jasnym tle ciemniejsza, żeby miała kontrast co najmniej 3:1.
Color starColor() =>
    AppColors.palette.brightness == Brightness.dark ? const Color(0xFFE0A21B) : const Color(0xFFA86A00);

/// Opis lokalu dla czytnika ekranu: jedna wypowiedź zamiast kilkunastu osobnych napisów.
String restaurantSemantics(
  RestaurantSummary r, {
  required bool showDistance,
  required DistanceUnit unit,
  bool bestMatch = false,
}) => [
  if (bestMatch) 'Najlepsze dopasowanie',
  r.name,
  cuisinePhrase(r.cuisine),
  'ceny ${r.priceLevel} na 4',
  if (showDistance) Fmt.distance(r.distanceM, unit),
  if (r.foodAvg != null && r.verifiedReviews > 0)
    'ocena kuchni ${Fmt.rating(r.foodAvg!)}, ${Fmt.reviews(r.verifiedReviews)}'
  else
    'brak ocen',
  r.isPro ? 'rezerwacja w aplikacji' : 'rezerwacja telefoniczna',
  if (r.isPro && r.deliveryEnabled) 'dostawa',
  if (r.isPro && r.pickupEnabled) 'na wynos',
  if (r.matchedDish != null) 'w menu: ${r.matchedDish}',
  ?openingStatus(r.hours, DateTime.now())?.label,
].join(', ');

/// „Otwarte do 22:00”, „Wkrótce zamknięcie – 22:00”, „Wkrótce otwarcie – 12:00” albo „Zamknięte · …” z kropką:
/// zielona otwarte, pomarańczowa „wkrótce”, czerwona zamknięte. Nic, gdy lokal nie podał godzin.
class OpenStatusLine extends StatelessWidget {
  const OpenStatusLine({super.key, required this.restaurant, this.compact = false});

  final RestaurantSummary restaurant;

  /// W zwartym wierszu mniejszy napis.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final status = openingStatus(restaurant.hours, DateTime.now());
    if (status == null) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    final color = switch (status.state) {
      OpenState.open => AppColors.accent,
      OpenState.closingSoon || OpenState.openingSoon => AppColors.warning,
      OpenState.closed => AppColors.error,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            status.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: (compact ? text.labelSmall : text.labelMedium)?.copyWith(
              color: status.state == OpenState.closed ? AppColors.textMuted : color,
              fontWeight: FontWeight.w600,
              fontFeatures: _tabular,
            ),
          ),
        ),
      ],
    );
  }
}

/// Kuchnia, ceny i odległość w jednym wierszu.
String restaurantMeta(RestaurantSummary r, {required bool showDistance, required DistanceUnit unit}) => [
  cuisineLabel(r.cuisine),
  Fmt.priceLevel(r.priceLevel),
  if (showDistance) Fmt.distance(r.distanceM, unit),
].join(' · ');

/// Karta lokalu do przeglądania: zdjęcie na całą szerokość, a nazwa i szczegóły pod nim,
/// więc karta wygląda tak samo bez względu na zdjęcie, które wgrał lokal.
class RestaurantCard extends ConsumerWidget {
  const RestaurantCard({
    super.key,
    required this.restaurant,
    required this.showDistance,
    required this.unit,
    this.bestMatch = false,
  });

  final RestaurantSummary restaurant;
  final bool showDistance;
  final DistanceUnit unit;

  /// Najlepsze dopasowanie dla gościa (górna karta przy sortowaniu „Polecane”).
  final bool bestMatch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final r = restaurant;
    // Wydarzenie lokalu (trwające albo w ciągu tygodnia) jako znaczek na zdjęciu (26.11.2026).
    final event = ref.watch(upcomingEventsProvider.select((a) => a.value?[r.id]));
    void open() => context.push(AppRoutes.restaurant(r.id));
    // Serce leży nad kartą (poza jej opisem dla czytnika), żeby było osobnym przyciskiem.
    return Stack(
      children: [
        Semantics(
          button: true,
          label: [
            restaurantSemantics(r, showDistance: showDistance, unit: unit, bestMatch: bestMatch),
            if (event != null) eventSemantics(event, DateTime.now()),
          ].join('. '),
          excludeSemantics: true,
          onTap: open,
          child: PressScale(
            onTap: open,
            child: Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Stack(
                    children: [
                      AspectRatio(
                        aspectRatio: 16 / 9,
                        child: RestaurantCover(url: r.coverUrl, cuisine: r.cuisine),
                      ),
                      if (bestMatch) const Positioned(top: 12, left: 12, child: BestMatchLabel()),
                      if (event != null)
                        Positioned(
                          left: 12,
                          right: 12,
                          bottom: 12,
                          child: Align(alignment: Alignment.centerLeft, child: EventBadge(event: event)),
                        ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            // Tylko prawdziwe logo, bez znaku z pierwszą literą (04.12.2026, prośba użytkownika).
                            if (r.logoUrl != null) ...[
                              ImageOutline(
                                radius: 8,
                                child: RestaurantLogo(name: r.name, logoUrl: r.logoUrl, size: 30, radius: 8),
                              ),
                              const SizedBox(width: 10),
                            ],
                            // Dłuższa nazwa przechodzi do drugiej linii zamiast się ucinać.
                            Expanded(
                              child: Text(
                                r.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: text.titleMedium,
                              ),
                            ),
                            const SizedBox(width: 8),
                            RatingBadge(restaurant: r),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          restaurantMeta(r, showDistance: showDistance, unit: unit),
                          style: text.bodySmall?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
                        ),
                        if (r.hours.isNotEmpty) ...[const SizedBox(height: 4), OpenStatusLine(restaurant: r)],
                        if (r.matchedDish != null) ...[const SizedBox(height: 4), _MatchedDish(name: r.matchedDish!)],
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _Feature(
                              icon: r.isPro ? AppIcons.calendarCheck : AppIcons.phone,
                              label: r.isPro ? 'Rezerwacja online' : 'Rezerwacja telefoniczna',
                              on: r.isPro,
                            ),
                            if (r.canOrder)
                              _Feature(
                                icon: r.deliveryEnabled ? AppIcons.moped : AppIcons.shoppingBag,
                                label: r.deliveryEnabled && r.pickupEnabled
                                    ? 'Dostawa i na wynos'
                                    : r.deliveryEnabled
                                    ? 'Dostawa'
                                    : 'Na wynos',
                                on: true,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          top: 4,
          right: 4,
          child: LikeButton(restaurantId: r.id, restaurantName: r.name, nativeGlass: true),
        ),
      ],
    );
  }
}

/// Zwarty wiersz lokalu do szybkiego porównania: miniatura, nazwa, szczegóły, ocena i odległość w kolumnie.
class RestaurantRow extends ConsumerWidget {
  const RestaurantRow({
    super.key,
    required this.restaurant,
    required this.showDistance,
    required this.unit,
    this.bestMatch = false,
  });

  final RestaurantSummary restaurant;
  final bool showDistance;
  final DistanceUnit unit;
  final bool bestMatch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final r = restaurant;
    final event = ref.watch(upcomingEventsProvider.select((a) => a.value?[r.id]));
    void open() => context.push(AppRoutes.restaurant(r.id));
    return Semantics(
      button: true,
      label: [
        restaurantSemantics(r, showDistance: showDistance, unit: unit, bestMatch: bestMatch),
        if (event != null) eventSemantics(event, DateTime.now()),
      ].join('. '),
      excludeSemantics: true,
      onTap: open,
      child: PressScale(
        onTap: open,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: bestMatch ? AppColors.accent.withValues(alpha: 0.6) : AppColors.ring),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 72,
                  height: 72,
                  child: RestaurantCover(url: r.coverUrl, cuisine: r.cuisine, compact: true),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (bestMatch) ...[
                      Text(
                        'Najlepsze dopasowanie',
                        style: text.labelSmall?.copyWith(color: AppColors.accent, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                    ],
                    Text(r.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.titleSmall),
                    const SizedBox(height: 2),
                    Text(
                      restaurantMeta(r, showDistance: false, unit: unit),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(color: AppColors.textMuted),
                    ),
                    if (r.hours.isNotEmpty) OpenStatusLine(restaurant: r, compact: true),
                    if (event != null) EventLine(event: event),
                    if (r.matchedDish != null) _MatchedDish(name: r.matchedDish!),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        // Bez rezerwacji w aplikacji: telefon (inny kształt, nie tylko szary kolor).
                        _MiniFeature(
                          icon: r.isPro ? AppIcons.calendarCheck : AppIcons.phone,
                          on: r.isPro,
                          label: r.isPro ? 'Rezerwacja w aplikacji' : 'Rezerwacja telefoniczna',
                        ),
                        if (r.isPro && r.deliveryEnabled)
                          const _MiniFeature(icon: AppIcons.moped, on: true, label: 'Dostawa'),
                        if (r.isPro && r.pickupEnabled)
                          const _MiniFeature(icon: AppIcons.shoppingBag, on: true, label: 'Na wynos'),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      LikedMark(restaurant: r),
                      RatingBadge(restaurant: r),
                    ],
                  ),
                  if (showDistance) ...[
                    const SizedBox(height: 6),
                    Text(
                      Fmt.distance(r.distanceM, unit),
                      style: text.labelMedium?.copyWith(color: AppColors.textMuted, fontFeatures: _tabular),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// „Najlepsze dopasowanie” na zdjęciu górnej karty.
class BestMatchLabel extends StatelessWidget {
  const BestMatchLabel({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 5, 10, 5),
      decoration: BoxDecoration(
        color: AppColors.accentFill,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.25), blurRadius: 10, offset: const Offset(0, 3))],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Glyph(AppIcons.starFill, size: 13, color: AppColors.onAccent),
          const SizedBox(width: 5),
          Text(
            'Najlepsze dopasowanie',
            style: TextStyle(
              fontFamily: AppTheme.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.onAccent,
            ),
          ),
        ],
      ),
    );
  }
}

class _MatchedDish extends StatelessWidget {
  const _MatchedDish({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Glyph(AppIcons.forkKnife, size: 13, color: AppColors.accent),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            'W menu: $name',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(color: AppColors.accent),
          ),
        ),
      ],
    );
  }
}

class _Feature extends StatelessWidget {
  const _Feature({required this.icon, required this.label, required this.on});

  final AppIconData icon;
  final String label;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final color = on ? AppColors.text : AppColors.textMuted;
    return Container(
      padding: const EdgeInsets.fromLTRB(7, 4, 9, 4),
      decoration: BoxDecoration(color: AppColors.surfaceRaised, borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Glyph(icon, size: 13, color: on ? AppColors.accent : AppColors.textMuted),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(fontFamily: AppTheme.fontFamily, fontSize: 12, fontWeight: FontWeight.w500, color: color),
          ),
        ],
      ),
    );
  }
}

class _MiniFeature extends StatelessWidget {
  const _MiniFeature({required this.icon, required this.on, required this.label});

  final AppIconData icon;
  final bool on;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Glyph(
        icon,
        size: 15,
        // Przygaszony, ale z kontrastem co najmniej 3:1 (ikona niesie informację).
        color: on ? AppColors.accent : AppColors.textMuted,
        semanticLabel: label,
      ),
    );
  }
}
