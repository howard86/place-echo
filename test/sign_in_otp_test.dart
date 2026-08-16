import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:place_echo/core/app_state.dart';
import 'package:place_echo/core/local_backend.dart';
import 'package:place_echo/features/auth/sign_in_page.dart';
import 'package:place_echo/theme.dart';

/// Guards the two properties `integration_test/app_test.dart` depends on to
/// sign in. That suite needs a simulator, so nothing else here can catch a
/// regression in them — and the six-box code field is easy to "improve" into
/// a shape that silently breaks all six flows.
void main() {
  late Directory tmp;
  late AppState state;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('place_echo_otp_');
    state = AppState(await LocalBackend.open(root: tmp));
    await state.refresh();
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> pumpSignIn(WidgetTester tester) async {
    await tester.pumpWidget(AppScope(
      notifier: state,
      child: MaterialApp(theme: wallTheme(), home: const SignInPage()),
    ));
  }

  /// Drives the page to the code step and returns the displayed dev code.
  Future<String> requestCode(WidgetTester tester) async {
    await tester.enterText(
      find.byType(TextField).first,
      'admin@example.com',
    );
    await tester.tap(find.text('取得驗證碼'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final label = find.textContaining('測試版驗證碼');
    expect(label, findsOneWidget,
        reason: '測試版驗證碼必須是單一 Text，_scrapeOtp 只讀一個 widget 的 data');
    final data = (tester.widget<Text>(label).data) ?? '';
    final match = RegExp(r'(\d{6})').firstMatch(data);
    expect(match, isNotNull, reason: '驗證碼與說明必須在同一個 Text 內：$data');
    return match!.group(1)!;
  }

  testWidgets('貼上 6 碼驗證碼到最後一格會自動分配到六格', (tester) async {
    await pumpSignIn(tester);
    final code = await requestCode(tester);

    // Exactly what app_test.dart:signInWithOtp does — it cannot know there
    // are six boxes, so it types the whole code into the last TextField.
    await tester.enterText(find.byType(TextField).last, code);
    await tester.pump();

    final boxes = tester
        .widgetList<TextField>(find.byType(TextField))
        .map((f) => f.controller?.text ?? '')
        .toList();
    // First field is the email; the six after it are the code boxes.
    expect(boxes.length, 7);
    expect(boxes.sublist(1).join(), code);
  });

  testWidgets('貼上到第一格同樣會分配，而不是只填一格', (tester) async {
    await pumpSignIn(tester);
    final code = await requestCode(tester);

    await tester.enterText(find.byType(TextField).at(1), code);
    await tester.pump();

    final boxes = tester
        .widgetList<TextField>(find.byType(TextField))
        .map((f) => f.controller?.text ?? '')
        .toList();
    expect(boxes.sublist(1).join(), code);
  });

  testWidgets('登入按鈕仍可用 widgetWithText(FilledButton, 登入) 找到', (tester) async {
    await pumpSignIn(tester);
    await requestCode(tester);
    expect(find.widgetWithText(FilledButton, '登入'), findsOneWidget);
  });
}
