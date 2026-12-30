import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_staff/cancel_delivery.dart';
import 'package:table_staff/deliveries_data.dart';

// 30.12.2026, prośba użytkownika: „Powód anulacji zamówienia” na osobnym ekranie, najpierw pytanie „Tak / Nie”.

const _course = Course(
  id: 'o1',
  number: 12,
  stage: CourseStage.onTheWay,
  customerName: 'Ola Nowak',
  customerPhone: '+48600100200',
  address: 'Lipowa 12, Białystok',
  cash: true,
  paid: false,
  totalGrosze: 8600,
  items: [],
);

Future<void> _shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['TABLE_SHOTS'];
  if (dir == null) return;
  final box = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('zdjecie')));
  await tester.runAsync(() async {
    final image = await box.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$dir/$name.png').writeAsBytes(data!.buffer.asUint8List());
  });
}

void main() {
  late List<(DeliveryProblemReason, String?)> saved;
  bool? result;
  Object? failure;

  Future<void> open(WidgetTester tester) async {
    await tester.runAsync(() async {
      final loader = FontLoader('packages/table_core/Geist');
      for (final weight in ['Regular', 'Medium', 'SemiBold']) {
        loader.addFont(rootBundle.load('packages/table_core/assets/fonts/Geist-$weight.ttf'));
      }
      await loader.load();
    });
    saved = [];
    result = null;
    failure = null;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppColors.use(AppPalette.dark);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('zdjecie'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.build(AppPalette.dark),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await CancelDeliveryScreen.open(context, _course, (reason, note) async {
                  if (failure != null) throw failure!;
                  saved.add((reason, note));
                });
              },
              child: const Text('Otwórz'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Otwórz'));
    await tester.pumpAndSettle();
  }

  FilledButton cancelButton(WidgetTester tester) =>
      tester.widget(find.ancestor(of: find.text('Anuluj zamówienie'), matching: find.bySubtype<FilledButton>()));

  testWidgets('„Nie” wraca do kursu i niczego nie zapisuje', (tester) async {
    await open(tester);
    expect(find.text('Czy na pewno jest powód anulacji zamówienia #12?'), findsOneWidget);
    // Osobny ekran, a nie okno od dołu; powodów jeszcze nie ma.
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Klient odmówił przyjęcia'), findsNothing);
    await _shot(tester, 'anulacja_pytanie');
    await tester.tap(find.text('Nie'));
    await tester.pumpAndSettle();
    expect(find.byType(CancelDeliveryScreen), findsNothing);
    expect(result, isFalse);
    expect(saved, isEmpty);
  });

  testWidgets('„Tak”: bez powodu przycisk jest wyłączony, z powodem zapisuje', (tester) async {
    await open(tester);
    await tester.tap(find.text('Tak'));
    await tester.pumpAndSettle();
    expect(find.text('Duże opóźnienie'), findsNothing);
    expect(cancelButton(tester).onPressed, isNull);

    await tester.tap(find.text('Klient odmówił przyjęcia'));
    await tester.pumpAndSettle();
    expect(cancelButton(tester).onPressed, isNotNull);
    await _shot(tester, 'anulacja_powody');
    await tester.tap(find.text('Anuluj zamówienie'));
    await tester.pumpAndSettle();
    expect(saved, [(DeliveryProblemReason.refused, null)]);
    expect(result, isTrue);
  });

  testWidgets('„Inny powód” wymaga opisu, a po błędzie wybór zostaje', (tester) async {
    await open(tester);
    await tester.tap(find.text('Tak'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Inny powód'));
    await tester.tap(find.text('Inny powód'));
    await tester.pumpAndSettle();
    expect(cancelButton(tester).onPressed, isNull);
    await tester.enterText(find.byType(TextField), '  Zamknięta droga ');
    await tester.pumpAndSettle();
    await _shot(tester, 'anulacja_inny');

    failure = const AppFailure('Brak połączenia z serwerem.');
    await tester.tap(find.text('Anuluj zamówienie'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(CancelDeliveryScreen), findsOneWidget);
    expect(cancelButton(tester).onPressed, isNotNull);

    failure = null;
    await tester.tap(find.text('Anuluj zamówienie'));
    await tester.pumpAndSettle();
    expect(saved, [(DeliveryProblemReason.other, 'Zamknięta droga')]);
    await tester.pump(const Duration(seconds: 30));
  });
}
