import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table/features/restaurant/photo_preview.dart';

void main() {
  testWidgets('podgląd zdjęcia: na środku, przyciemnione tło, stuknięcie obok zamyka', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showPhotoPreview(context, url: 'https://example.com/pizza.jpg', label: 'Pizza'),
                child: const Text('Pokaż'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Pokaż'));
    await tester.pumpAndSettle();
    expect(find.byType(PhotoPreview), findsOneWidget);

    // Tło jest czarne i przyciemnione.
    final barrier = tester.widgetList<ModalBarrier>(find.byType(ModalBarrier)).last;
    expect(barrier.color, Colors.black.withValues(alpha: 0.85));

    // Zdjęcie (tu: zastępczy napis, bo test nie pobiera plików) stoi na środku ekranu.
    final photo = tester.getRect(find.byType(ClipRRect).last);
    expect(photo.center.dx, closeTo(195, 1));
    expect(photo.center.dy, closeTo(422, 1));

    // Stuknięcie w zdjęcie go nie zamyka.
    await tester.tapAt(photo.center);
    await tester.pumpAndSettle();
    expect(find.byType(PhotoPreview), findsOneWidget);

    // Stuknięcie obok zdjęcia zamyka podgląd.
    await tester.tapAt(const Offset(20, 60));
    await tester.pumpAndSettle();
    expect(find.byType(PhotoPreview), findsNothing);
  });
}
