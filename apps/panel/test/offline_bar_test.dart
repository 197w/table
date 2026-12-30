import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/offline/offline_bar.dart';
import 'package:table_panel/offline/offline_client.dart';
import 'package:table_panel/offline/offline_op.dart';

final _op = OfflineOp(
  key: '1',
  userId: 'u',
  at: DateTime(2026, 12, 30, 18, 42),
  fn: 'panel_create_reservation',
  args: const {'p_guest_name': 'Ewa Nowak'},
);

Widget _app(Widget child) {
  AppColors.use(PanelPalette.dark);
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: PanelTheme.build(PanelPalette.dark),
    home: Scaffold(body: child),
  );
}

void main() {
  Future<void> strip(WidgetTester tester, OfflineStatus status) => tester.pumpWidget(
    _app(Align(alignment: Alignment.topCenter, child: OfflineStrip(status: status, onProblems: () {}))),
  );

  testWidgets('pasek mówi krótko, co się dzieje', (tester) async {
    await strip(tester, const OfflineStatus(mode: OfflineMode.offline));
    expect(find.text('Brak internetu. Możesz pracować dalej.'), findsOneWidget);
    await strip(tester, const OfflineStatus(mode: OfflineMode.offline, waiting: 7));
    expect(find.text('Brak internetu. Zapisane na tym komputerze: 7'), findsOneWidget);
    await strip(tester, const OfflineStatus(mode: OfflineMode.sending, waiting: 5, sent: 2));
    expect(find.text('Wysyłam do bazy: 2 z 7'), findsOneWidget);
    await strip(tester, OfflineStatus(problems: [OfflineProblem(_op, 'x')]));
    expect(find.text('Baza nie przyjęła zmian: 1'), findsOneWidget);
    expect(find.text('Pokaż'), findsOneWidget);
  });

  testWidgets('lista odrzuconych zmian: powód, usunięcie po potwierdzeniu', (tester) async {
    tester.view.physicalSize = const Size(1100, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = OfflineClient(url: 'https://baza.test', apiKey: 'k', inner: MockClient((_) async => http.Response('', 500)));
    addTearDown(client.close);
    client.status.value = OfflineStatus(problems: [OfflineProblem(_op, 'Wybrany stolik jest zajęty w tym czasie.')]);
    await tester.pumpWidget(
      _app(
        RepaintBoundary(
          key: const ValueKey('zdjecie'),
          child: Column(
            children: [
              OfflineStrip(status: const OfflineStatus(mode: OfflineMode.offline, waiting: 7), onProblems: () {}),
              OfflineStrip(status: client.status.value, onProblems: () {}),
              Expanded(child: OfflineProblemsDialog(client: client)),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Nowa rezerwacja: Ewa Nowak, 30.12 18:42'), findsOneWidget);
    expect(find.text('Wybrany stolik jest zajęty w tym czasie.'), findsOneWidget);
    if (Platform.environment['TABLE_SHOT'] case final path?) {
      final box = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('zdjecie')));
      await tester.runAsync(() async {
        final image = await box.toImage(pixelRatio: 1.5);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(path).writeAsBytes(data!.buffer.asUint8List());
      });
    }
    await tester.tap(find.byTooltip('Usuń'));
    await tester.pumpAndSettle();
    expect(find.text('Usunąć tę zmianę?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Usuń'));
    await tester.pumpAndSettle();
    expect(find.text('Wszystko załatwione.'), findsOneWidget);
  });
}
