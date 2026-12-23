import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';

import '../../data/address_lookup.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/restaurant_location.dart';
import '../../shared/panel_widgets.dart';
import '../deliveries/delivery_map_screen.dart' show MapAttribution, MapButton, RestaurantPin;

/// Kafelki mapy z innego źródła (testy bez sieci). Null: kafelki Mapbox z sieci.
@visibleForTesting
final locationTilesProvider = Provider<TileProvider?>((ref) => null);

/// Zapisuje położenie lokalu i odświeża mapy, które z niego korzystają.
Future<void> saveRestaurantLocation(WidgetRef ref, String restaurantId, LatLng point) async {
  await ref.read(restaurantLocationRepositoryProvider).setLocation(restaurantId, point);
  ref
    ..invalidate(restaurantLocationProvider(restaurantId))
    ..invalidate(deliveryMapProvider(restaurantId));
}

/// „Położenie na mapie” w Ustawieniach lokalu → Lokal, pod danymi z adresem (23.12.2026, zgłoszenie: „lokalizacja
/// restauracji na mapie nie zgadza się z tą, która jest wpisana w danych lokalu”). Po zapisie nowego adresu punkt
/// ustawia się sam według państwowej bazy adresów (`_DetailsForm`), a tutaj widać go na mapie, można sprawdzić, czy
/// zgadza się z adresem, i postawić ręcznie, gdy bazy adresów nie zna (np. nowy budynek).
class RestaurantLocationCard extends ConsumerStatefulWidget {
  const RestaurantLocationCard({super.key, required this.profile, required this.editable});

  final RestaurantProfile profile;
  final bool editable;

  @override
  ConsumerState<RestaurantLocationCard> createState() => _RestaurantLocationCardState();
}

/// Od tej odległości punkt „nie zgadza się” z adresem: tyle ma większy budynek z wejściem od podwórka.
const _toleranceMeters = 150.0;

class _RestaurantLocationCardState extends ConsumerState<RestaurantLocationCard> {
  /// Adres z danych lokalu w bazie adresów. Null: jeszcze nie sprawdzony albo nie znaleziony ([_checked]).
  AddressMatch? _match;
  bool _checked = false;

  /// Ustawianie ręczne: punkt wskazany na mapie, zanim ktoś go zapisze.
  bool _placing = false;
  LatLng? _draft;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  @override
  void didUpdateWidget(RestaurantLocationCard old) {
    super.didUpdateWidget(old);
    if (old.profile.address != widget.profile.address || old.profile.city != widget.profile.city) {
      _match = null;
      _checked = false;
      unawaited(_check());
    }
  }

  Future<void> _check() async {
    final address = widget.profile.address;
    final city = widget.profile.city;
    AddressMatch? match;
    try {
      match = await ref.read(addressFinderProvider).find(address: address, city: city);
    } on AddressLookupUnavailable {
      // Bez internetu do bazy adresów karta pokazuje samą mapę.
      return;
    }
    if (!mounted || address != widget.profile.address || city != widget.profile.city) return;
    setState(() {
      _match = match;
      _checked = true;
    });
  }

  Future<void> _save(LatLng point) async {
    setState(() => _busy = true);
    try {
      await saveRestaurantLocation(ref, widget.profile.id, point);
      if (!mounted) return;
      setState(() {
        _placing = false;
        _draft = null;
      });
      showMessage(context, 'Położenie lokalu zapisane.', tone: ToastTone.success);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Zdanie pod nazwą wiersza i czy ostrzega.
  (String, bool) _status(LatLng? point) {
    if (_placing) return ('Kliknij miejsce na mapie, w którym jest lokal. Mapę przesuniesz myszą.', false);
    if (point == null) return ('Lokal nie ma jeszcze położenia na mapie.', true);
    final match = _match;
    if (match == null) {
      return _checked
          ? ('Nie ma tego adresu w państwowej bazie adresów. Sprawdź, czy pinezka stoi we właściwym miejscu.', true)
          : ('Od tego miejsca liczymy odległość dostaw i „W pobliżu” w aplikacji Table.', false);
    }
    final away = const Distance()(point, match.point);
    if (away <= _toleranceMeters) return ('Zgadza się z adresem: ${match.label}.', false);
    return ('Pinezka stoi ${distanceText(away)} od adresu z danych lokalu (${match.label}).', true);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(restaurantLocationProvider(widget.profile.id));
    final point = async.value;
    final (status, warn) = async.hasError && !async.hasValue
        ? ('Nie udało się pobrać położenia lokalu.', true)
        : async.isLoading && !async.hasValue
        ? ('Sprawdzamy położenie…', false)
        : _status(point);
    final match = _match;
    final mismatch =
        !_placing &&
        async.hasValue &&
        match != null &&
        (point == null || const Distance()(point, match.point) > _toleranceMeters);
    final shown = _draft ?? point;

    return SettingsSection(
      title: 'Położenie na mapie',
      children: [
        SettingsRow(
          title: _placing ? 'Wskaż lokal na mapie' : 'Pinezka lokalu',
          description: status,
          descriptionColor: warn ? AppColors.warning : null,
          trailing: !widget.editable || !async.hasValue
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: _placing
                      ? [
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => setState(() {
                                    _placing = false;
                                    _draft = null;
                                  }),
                            child: const Text('Anuluj'),
                          ),
                          FilledButton(
                            onPressed: _busy || _draft == null ? null : () => _save(_draft!),
                            child: const Text('Zapisz położenie'),
                          ),
                        ]
                      : [
                          OutlinedButton(
                            onPressed: _busy ? null : () => setState(() => _placing = true),
                            child: const Text('Wskaż na mapie'),
                          ),
                          if (mismatch)
                            FilledButton(
                              onPressed: _busy ? null : () => _save(match.point),
                              child: const Text('Ustaw według adresu'),
                            ),
                        ],
                ),
          below: !async.hasValue || !ref.watch(mapboxProvider).configured
              ? null
              : _LocationMap(
                  center: point ?? match?.point,
                  pin: shown,
                  placing: _placing,
                  onPlace: (p) => setState(() => _draft = p),
                ),
        ),
      ],
    );
  }
}

class _LocationMap extends ConsumerStatefulWidget {
  const _LocationMap({required this.center, required this.pin, required this.placing, required this.onPlace});

  final LatLng? center;
  final LatLng? pin;
  final bool placing;
  final ValueChanged<LatLng> onPlace;

  @override
  ConsumerState<_LocationMap> createState() => _LocationMapState();
}

class _LocationMapState extends ConsumerState<_LocationMap> {
  static const _streetZoom = 16.0;

  final _map = MapController();
  bool _ready = false;

  @override
  void didUpdateWidget(_LocationMap old) {
    super.didUpdateWidget(old);
    final center = widget.center;
    if (center == null || center == old.center) return;
    // Nowe położenie (zapis, adres z bazy) przesuwa mapę razem z pinezką.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _ready) _map.move(center, math.max(_map.camera.zoom, _streetZoom));
    });
  }

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  void _zoom(double by) {
    if (_ready) _map.move(_map.camera.center, (_map.camera.zoom + by).clamp(5, 19).toDouble());
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mapbox = ref.watch(mapboxProvider);
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        height: 280,
        child: Stack(
          children: [
            FlutterMap(
              mapController: _map,
              options: MapOptions(
                initialCenter: widget.center ?? const LatLng(52.07, 19.48),
                initialZoom: widget.center == null ? 5.5 : _streetZoom,
                minZoom: 5,
                maxZoom: 19,
                backgroundColor: dark ? const Color(0xFF1B1C1F) : const Color(0xFFEDEDE9),
                // Bez przybliżania kółkiem myszy: mapa leży w przewijanej stronie i zatrzymywałaby przewijanie.
                interactionOptions: const InteractionOptions(
                  flags: InteractiveFlag.all & ~InteractiveFlag.rotate & ~InteractiveFlag.scrollWheelZoom,
                ),
                onMapReady: () => _ready = true,
                onTap: widget.placing ? (_, p) => widget.onPlace(p) : null,
              ),
              children: [
                TileLayer(
                  key: ValueKey(dark),
                  urlTemplate: mapbox.tileUrl(dark ? Env.mapboxStyleDark : Env.mapboxStyleLight),
                  tileDimension: 512,
                  zoomOffset: -1,
                  maxNativeZoom: 22,
                  retinaMode: RetinaMode.isHighDensity(context),
                  userAgentPackageName: 'pl.table.panel',
                  tileProvider: ref.watch(locationTilesProvider),
                ),
                if (widget.pin != null)
                  MarkerLayer(
                    markers: [
                      Marker(point: widget.pin!, width: 40, height: 40, child: const RestaurantPin()),
                    ],
                  ),
              ],
            ),
            Positioned(
              right: 12,
              top: 12,
              child: Column(
                spacing: 6,
                children: [
                  MapButton(icon: AppIcons.plus, tooltip: 'Przybliż', onTap: () => _zoom(1)),
                  MapButton(icon: AppIcons.minus, tooltip: 'Oddal', onTap: () => _zoom(-1)),
                ],
              ),
            ),
            const Positioned(right: 8, bottom: 8, child: MapAttribution()),
          ],
        ),
      ),
    );
  }
}
