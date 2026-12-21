import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_staff/data.dart';
import 'package:table_staff/shift_position.dart';

class _Repo implements StaffRepository {
  final saved = <(String, String)>[];

  @override
  Future<void> setShiftPosition(String memberId, String positionId) async => saved.add((memberId, positionId));

  @override
  Future<List<Job>> jobs() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _positions = [ShiftPosition('p2', 'Dostawca', planned: true), ShiftPosition('p1', 'Kelner')];

Future<(_Repo, List<String?>)> _scan(WidgetTester tester, ScanResult scan) async {
  final repo = _Repo();
  final results = <String?>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [staffRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(
        theme: AppTheme.build(AppPalette.dark),
        builder: (_, child) => ToastHost(child: child!),
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => Center(
              child: TextButton(
                onPressed: () async => results.add(await chooseShiftPosition(context, ref, scan)),
                child: const Text('Zeskanowano'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Zeskanowano'));
  await tester.pumpAndSettle();
  return (repo, results);
}

void main() {
  testWidgets('początek zmiany z kilkoma stanowiskami: wybór zapisuje się na zmianę', (tester) async {
    final (repo, results) = await _scan(
      tester,
      const ScanResult(
        restaurant: 'REVE',
        member: 'Anna',
        memberId: 'm1',
        startedNow: true,
        positions: _positions,
        choosePosition: true,
      ),
    );
    expect(find.text('Na jakim stanowisku dziś pracujesz?'), findsOneWidget);
    expect(find.text('Tak masz dziś w grafiku'), findsOneWidget);
    await tester.tap(find.text('Kelner'));
    await tester.pumpAndSettle();
    expect(repo.saved, [('m1', 'p1')]);
    expect(results, ['Kelner']);
  });

  testWidgets('następny skan w tej samej zmianie nie pyta', (tester) async {
    final (repo, results) = await _scan(
      tester,
      const ScanResult(restaurant: 'REVE', member: 'Anna', memberId: 'm1', startedNow: false, positions: _positions),
    );
    expect(find.text('Na jakim stanowisku dziś pracujesz?'), findsNothing);
    expect(repo.saved, isEmpty);
    expect(results, [null]);
  });
}
