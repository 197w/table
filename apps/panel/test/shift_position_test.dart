import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_core/table_core.dart';
import 'package:table_panel/app/panel_theme.dart';
import 'package:table_panel/data/models.dart';
import 'package:table_panel/data/providers.dart';
import 'package:table_panel/data/repository.dart';
import 'package:table_panel/data/shift_position.dart';
import 'package:table_panel/features/kiosk/kiosk_screen.dart';

/// Odpowiedź bazy na kod pracownika (`panel_member_login`).
ActingMember _session({required bool choose, String position = 'Dostawca'}) => ActingMember.fromJson({
  'member_id': 'm1',
  'name': 'Anna Nowak',
  'position': position,
  'permissions': ['orders'],
  'shift_started_at': '2026-12-21T10:00:00Z',
  'positions': [
    {'id': 'p2', 'name': 'Dostawca', 'planned': true},
    {'id': 'p1', 'name': 'Kelner', 'planned': false},
  ],
  'choose_position': choose,
});

class _Repo implements PanelRepository {
  _Repo({required this.choose});

  /// Baza prosi o wybór, dopóki zmiana nie ma stanowiska.
  bool choose;
  int logins = 0;

  @override
  Future<String> newLoginToken(String restaurantId, {String? endShiftOf}) async => 'token';

  @override
  Future<ActingMember?> loginTokenStatus(String token) async => null;

  @override
  Future<ActingMember> memberLogin({required String restaurantId, required String code}) async {
    logins++;
    return _session(choose: choose, position: choose ? 'Dostawca' : 'Kelner');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Positions implements ShiftPositionRepository {
  _Positions(this.repo);

  final _Repo repo;
  final chosen = <String>[];

  @override
  Future<ActingMember> choose({
    required String restaurantId,
    required String memberId,
    required String positionId,
  }) async {
    chosen.add(positionId);
    repo.choose = false;
    return _session(choose: false, position: 'Kelner');
  }
}

Future<(_Positions, List<ActingMember>)> _pump(WidgetTester tester, _Repo repo) async {
  tester.view.physicalSize = const Size(1100, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppColors.use(PanelPalette.dark);
  final positions = _Positions(repo);
  final logged = <ActingMember>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        shiftPositionRepositoryProvider.overrideWithValue(positions),
      ],
      child: MaterialApp(
        theme: PanelTheme.build(PanelPalette.dark),
        builder: (_, child) => ToastHost(child: child!),
        home: Scaffold(
          body: Center(child: StationLogin(restaurantId: 'r1', autofocus: true, onLogin: logged.add)),
        ),
      ),
    ),
  );
  await tester.pump();
  return (positions, logged);
}

Future<void> _code(WidgetTester tester) async {
  for (final key in [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
  ]) {
    await tester.sendKeyEvent(key);
  }
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Kończy zegary ekranu logowania i powiadomień.
Future<void> _leave(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 10));
  await tester.pumpWidget(const SizedBox());
}

const _question = 'Na jakim stanowisku dziś pracujesz?';

void main() {
  testWidgets('początek zmiany z kilkoma stanowiskami: panel pyta raz, następne logowanie już nie', (tester) async {
    final repo = _Repo(choose: true);
    final (positions, logged) = await _pump(tester, repo);
    await _code(tester);
    expect(find.text(_question), findsOneWidget);
    expect(find.text('W grafiku'), findsOneWidget);
    expect(logged, isEmpty);

    await tester.tap(find.text('Kelner'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(positions.chosen, ['p1']);
    expect(logged.single.position, 'Kelner');

    await _code(tester);
    expect(repo.logins, 2);
    expect(find.text(_question), findsNothing);
    expect(logged.length, 2);
    await _leave(tester);
  });

  testWidgets('„Anuluj” nie loguje, a przy następnym kodzie pytanie wraca', (tester) async {
    final (positions, logged) = await _pump(tester, _Repo(choose: true));
    await _code(tester);
    await tester.tap(find.text('Anuluj'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(logged, isEmpty);
    expect(positions.chosen, isEmpty);
    await _code(tester);
    expect(find.text(_question), findsOneWidget);
    await _leave(tester);
  });

  test('starsza odpowiedź bazy bez stanowisk nie pyta', () {
    final member = ActingMember.fromJson({'member_id': 'm1', 'name': 'Anna', 'permissions': <String>[]});
    expect(member.choosePosition, isFalse);
    expect(member.positions, isEmpty);
  });
}
