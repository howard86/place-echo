import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:place_echo/core/app_state.dart';
import 'package:place_echo/core/local_backend.dart';
import 'package:place_echo/core/ui.dart';
import 'package:place_echo/features/wall/wall_page.dart';
import 'package:place_echo/theme.dart';

void main() {
  late Directory tmp;
  late AppState state;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('place_echo_wall_');
    state = AppState(await LocalBackend.open(root: tmp));
    await state.refresh();
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> pumpWall(WidgetTester tester) => tester.pumpWidget(AppScope(
        notifier: state,
        child: MaterialApp(theme: wallTheme(), home: const WallPage()),
      ));

  testWidgets('冷啟動的第一個 frame 不會顯示錯誤畫面', (tester) async {
    // Regression: _future was assigned in a post-frame callback, so the first
    // build passed a null future to AsyncView. FutureBuilder reports null as
    // ConnectionState.none rather than waiting, so it fell through to the
    // generic error state — on the home screen, on every cold launch.
    await pumpWall(tester);
    expect(find.byType(ErrorRetry), findsNothing);
    expect(find.text('發生未預期的錯誤，請稍後再試。'), findsNothing);
  });

  testWidgets('種子資料載入後牆上出現故事，且沒有錯誤狀態', (tester) async {
    await pumpWall(tester);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(ErrorRetry), findsNothing);
    // The seed publishes 8 stories; at least one title must be on the wall.
    expect(find.text('西門紅樓的午後'), findsWidgets);
  });
}
