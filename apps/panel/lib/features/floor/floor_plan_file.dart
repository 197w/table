import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Najdłuższy bok podkładu w pikselach: rzut 40 m ma wtedy ok. 1 px na centymetr, a plik zostaje rozsądny.
const floorPlanMaxPx = 4096;

/// Plik podkładu gotowy do wysłania: PNG (rysunki z liniami zostają ostre) albo JPG (zdjęcia i skany).
class PickedPlan {
  const PickedPlan({required this.bytes, required this.extension, required this.width, required this.height});

  final Uint8List bytes;

  /// „png” albo „jpg”.
  final String extension;
  final int width;
  final int height;
}

/// Wybór planu pomieszczenia z dysku (PNG, JPG albo WebP). Null: nic nie wybrano.
/// Wyjątek [FormatException]: plik nie jest obrazem.
Future<PickedPlan?> pickFloorPlan() async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'Plan pomieszczenia',
        extensions: ['png', 'jpg', 'jpeg', 'webp'],
        uniformTypeIdentifiers: ['public.png', 'public.jpeg', 'org.webmproject.webp'],
      ),
    ],
  );
  if (file == null) return null;
  final bytes = await file.readAsBytes();
  return compute(prepareFloorPlan, (bytes, file.name.toLowerCase().endsWith('.png')));
}

/// Zmniejsza obraz do [floorPlanMaxPx] na dłuższym boku. PNG zostaje PNG (chyba że wyszedłby większy niż
/// 12 MB), reszta to JPG 90.
PickedPlan prepareFloorPlan((Uint8List, bool) input) {
  final (bytes, png) = input;
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('To nie jest obraz. Wybierz plik PNG albo JPG.');
  var image = img.bakeOrientation(decoded);
  final longest = image.width > image.height ? image.width : image.height;
  if (longest > floorPlanMaxPx) {
    image = image.width >= image.height
        ? img.copyResize(image, width: floorPlanMaxPx, interpolation: img.Interpolation.average)
        : img.copyResize(image, height: floorPlanMaxPx, interpolation: img.Interpolation.average);
  }
  if (png) {
    final encoded = img.encodePng(image, level: 6);
    if (encoded.length <= 12 * 1024 * 1024) {
      return PickedPlan(bytes: encoded, extension: 'png', width: image.width, height: image.height);
    }
  }
  // JPG nie ma przezroczystości: przezroczyste tło staje się białe, jak kartka z rzutem.
  var flat = image;
  if (image.hasAlpha) {
    flat = img.Image(width: image.width, height: image.height)..clear(img.ColorRgb8(255, 255, 255));
    img.compositeImage(flat, image);
  }
  return PickedPlan(
    bytes: img.encodeJpg(flat, quality: 90),
    extension: 'jpg',
    width: image.width,
    height: image.height,
  );
}
