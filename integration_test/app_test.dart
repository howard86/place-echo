// Integration test suite driving the real app UI on the iOS simulator.
//
// Run with:
//   flutter test integration_test/app_test.dart -d <UDID>
//
// IMPORTANT — state persistence: LocalBackend persists everything to a JSON
// file in the app's documents directory and only seeds demo content (the two
// accounts + 8 published / 1 pending stories) when that file is absent. All
// `testWidgets` blocks below share the on-disk backend across runs of this
// binary (each block calls `app.main()` again, but re-reads the same file),
// so the flows below are order-dependent and rely on running top-to-bottom
// in this file. Because state survives between separate `flutter test`
// invocations too, **uninstall the app before every run** so the seed is
// fresh:
//   xcrun simctl uninstall <UDID> com.example.placeEcho
//
// Session state is NOT persisted (LocalBackend never writes `_session` to
// disk), so every fresh `app.main()` call below starts signed out.
//
// Navigation shape: `AppShell` is a two-page `IndexedStack` (記憶牆 · 地圖)
// under a floating `BrowsePill`; 記憶牆 is the landing page. 投稿 is a pill
// *action*, not a page — it signs in, opens a draft and pushes 快速捕捉.
// Everything else (我的投稿 / 收藏 / 政策 / 審核 / 登出) lives in the account
// layer, pushed from the wall's top-right avatar as `AccountHubPage`.
//
// Finder scoping note: the `IndexedStack` keeps both browse pages built as
// real Elements (not lazily) but marks the non-selected one offstage, and
// `find.*` defaults to `skipOffstage: true` — so `find.byType(MapPage)` finds
// nothing until 地圖 is selected. The same is true of a page that has a
// pushed route on top of it: `MaterialPageRoute` is opaque, so the wall (and
// its avatar) genuinely vanishes from default finders while the account layer
// is open. [returnToWall] relies on exactly that. Every finder below that
// could otherwise collide across pages is scoped to its owning page widget
// (`find.descendant(of: find.byType(AccountHubPage), ...)` etc.). For
// dialogs, scope to `find.byType(AlertDialog)` instead (dialogs live in the
// root Overlay, not under the page that opened them).

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:place_echo/core/app_state.dart';
import 'package:place_echo/core/backend.dart';
import 'package:place_echo/core/widgets.dart';
import 'package:place_echo/features/account/account_page.dart';
import 'package:place_echo/features/account/policy_page.dart';
import 'package:place_echo/features/admin/admin_page.dart';
import 'package:place_echo/features/auth/sign_in_page.dart';
import 'package:place_echo/features/map/map_page.dart';
import 'package:place_echo/features/stories/my_stories_page.dart';
import 'package:place_echo/features/stories/quick_capture_page.dart';
import 'package:place_echo/features/stories/story_detail_page.dart';
import 'package:place_echo/features/stories/submit_review_page.dart';
import 'package:place_echo/features/wall/wall_page.dart';
import 'package:place_echo/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('地方記憶地圖 MVP acceptance flows', () {
    testWidgets('訪客瀏覽: wall lands first, map loads the 8 seeded published stories', (
      tester,
    ) async {
      await launchApp(tester);

      // 記憶牆 is the landing page; 地圖 is built but offstage until selected.
      expect(find.byType(WallPage), findsOneWidget);
      expect(find.byType(MapPage), findsNothing);

      await browseTab(tester, '地圖');
      expect(find.byType(MapPage), findsOneWidget);
      // Pending seed story '信義計畫區還是稻田的時候' must not be counted.
      await waitForMapCount(tester, 8);

      // Guests never get a 審核 entry. It is a row in the account layer now,
      // and the guest hub is short enough to fit on one screen unscrolled.
      await browseTab(tester, '記憶牆');
      await openAccountHub(tester);
      expect(
        find.descendant(
          of: find.byType(AccountHubPage),
          matching: find.text('審核'),
        ),
        findsNothing,
      );
    });

    testWidgets('訪客不能投稿: the 投稿 pill routes to sign-in, not a draft editor', (
      tester,
    ) async {
      await launchApp(tester);

      // The compose entry point is the pill's third segment now; its tooltip
      // is deliberately 新增故事 (not its 投稿 label) so this finder survived
      // the FAB's removal.
      await tester.tap(find.byTooltip('新增故事'));
      await settle(tester);

      expect(find.byType(SignInPage), findsOneWidget);
      expect(find.byType(QuickCapturePage), findsNothing);
      expect(find.byType(SubmitReviewPage), findsNothing);
      // 快速捕捉's heading — no draft editor was opened behind the sign-in.
      expect(find.text('先寫一句就好。'), findsNothing);
    });

    testWidgets('登入: admin OTP sign-in reveals the 審核 row', (tester) async {
      await launchApp(tester);

      await openAccountHub(tester);
      final hub = find.byType(AccountHubPage);
      expect(find.descendant(of: hub, matching: find.text('審核')), findsNothing);

      await signInOnAccountHub(tester, 'admin@example.com');
      expect(
        find.descendant(of: hub, matching: find.text('審核')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: hub, matching: find.text('admin@example.com')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: hub, matching: find.text('管理員')),
        findsOneWidget,
      );
    });

    testWidgets('帳號: signed-in profile and policy entries', (tester) async {
      await launchApp(tester);
      await signInFromWall(tester, 'user@example.com');

      final hub = find.byType(AccountHubPage);
      expect(
        find.descendant(of: hub, matching: find.text('user@example.com')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: hub, matching: find.text('一般使用者')),
        findsOneWidget,
      );

      for (final title in ['社群規範', '隱私權政策', '使用者條款', '聯絡與申訴方式']) {
        await tapVisible(tester, hub, title);
        expect(find.byType(PolicyPage), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(PolicyPage),
            matching: find.text(title),
          ),
          findsOneWidget,
        );
        await tester.pageBack();
        await settle(tester);
      }
    });

    // NOTE: the two flows below exercise ModerationQueueTab's approve/reject
    // buttons. Kept last so a crash here can't collateral-damage the
    // assertions above via the shared LiveTestWidgetsFlutterBinding.
    // 拒絕不影響已發布版本 runs before 審核核准 specifically: it fails on its
    // own (a clean, ordinary assertion mismatch) *before* ever touching
    // ModerationQueueTab, whereas 審核核准 fails via an *uncaught* exception
    // that corrupts LiveTestWidgetsFlutterBinding for whatever runs next in
    // this process — so it goes last.

    testWidgets(
      '拒絕不影響已發布版本: rejecting a new revision leaves the published story untouched',
      (tester) async {
        const originalTitle = '西門紅樓的午後';
        const originalBody = '小時候放學都會繞到紅樓後面的廣場，那裡有賣枝仔冰的老伯。';
        const newTitle = '西門紅樓的午後（編輯後標題）';
        const rejectReason = '請補充更清楚的地點說明後再送審。';

        await launchApp(tester);
        await signInFromWall(tester, 'user@example.com');

        // Same read the UI itself uses (Backend.listMyStories) — grabs the
        // story id so we can open the real StoryDetailPage deterministically
        // afterwards, rather than hunting for the right pin among clustered
        // map markers that carry no on-screen label to match against.
        final backend = currentBackend(tester);
        final mine = await backend.listMyStories();
        final target = mine.firstWhere(
          (e) => e.latestRevision.title == originalTitle,
        );
        final storyId = target.story.id;

        // --- author edits the published story ---
        await tapVisible(tester, find.byType(AccountHubPage), '我的投稿');
        final myStories = find.byType(MyStoriesPage);
        await tapCardButton(tester, myStories, originalTitle, '修改');
        await confirmDialog(tester, '繼續');

        // 修改 on an already-published story opens the full 送審前 editor —
        // the story already has a title, body and location, so 快速捕捉's
        // "先寫一句就好" framing does not apply.
        final compose = find.byType(SubmitReviewPage);
        expect(compose, findsOneWidget);
        await tester.enterText(
          find.descendant(of: compose, matching: find.byType(TextField)).first,
          newTitle,
        );
        // '送出審核' sits below the multi-line body/image fields, likely
        // beyond the ListView's initially-built extent — scroll to it.
        await tapVisible(tester, compose, '送出審核');
        await confirmDialog(tester, '送出');

        // --- public story detail still shows the ORIGINAL revision ---
        // (Checked before the 我的投稿 UI re-check below: this is the
        // headline invariant and doesn't depend on that page's own list
        // successfully refreshing.)
        await openStoryDetail(tester, storyId);
        expect(find.text(originalTitle), findsOneWidget);
        expect(find.text(originalBody), findsOneWidget);
        expect(find.text(newTitle), findsNothing);
        await tester.pageBack();
        await settle(tester);

        // 我的投稿 should now flag this story as "已發布（新版待審）".
        expect(
          await scrollToFind(
            tester,
            myStories,
            find.textContaining('已發布（新版待審）'),
          ),
          findsWidgets,
        );

        // --- admin rejects the new revision ---
        await signOutFromAccountHub(tester);
        await signInFromWall(tester, 'admin@example.com');
        await tapVisible(tester, find.byType(AccountHubPage), '審核');

        final admin = find.byType(AdminPage);
        expect(
          await scrollToFind(tester, admin, find.text(newTitle)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: await cardWithText(tester, admin, newTitle),
            matching: find.text('已發布故事的新版本｜舊版本在核准前仍為公開'),
          ),
          findsOneWidget,
        );
        await tapCardButton(tester, admin, newTitle, '拒絕');
        await fillReasonDialog(tester, rejectReason);

        expect(
          find.descendant(of: admin, matching: find.text(newTitle)),
          findsNothing,
        );

        // Public story detail is still the ORIGINAL revision after rejection.
        await openStoryDetail(tester, storyId);
        expect(find.text(originalTitle), findsOneWidget);
        expect(find.text(newTitle), findsNothing);
        await tester.pageBack();
        await settle(tester);

        // --- author sees the rejection note on 我的投稿 ---
        await signOutFromAccountHub(tester);
        await signInFromWall(tester, 'user@example.com');
        await tapVisible(tester, find.byType(AccountHubPage), '我的投稿');
        // The card's displayed title is the *latest* revision's — i.e. the
        // rejected edit's title, not the original.
        final rejectedCard = await cardWithText(tester, myStories, newTitle);
        expect(
          find.descendant(
            of: rejectedCard,
            matching: find.textContaining('已發布（新版遭拒）'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: rejectedCard,
            matching: find.textContaining(rejectReason),
          ),
          findsOneWidget,
        );
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );

    testWidgets('審核核准: approving the pending story publishes it', (
      tester,
    ) async {
      const pendingTitle = '信義計畫區還是稻田的時候';
      await launchApp(tester);
      await signInFromWall(tester, 'admin@example.com');

      await tapVisible(tester, find.byType(AccountHubPage), '審核');

      final admin = find.byType(AdminPage);
      expect(
        find.descendant(of: admin, matching: find.text(pendingTitle)),
        findsOneWidget,
      );

      await tapCardButton(tester, admin, pendingTitle, '核准');
      await fillReasonDialog(tester, '內容符合規範，核准公開。');

      // Default queue filter is 待審 (pending) — the approved story leaves it.
      expect(
        find.descendant(of: admin, matching: find.text(pendingTitle)),
        findsNothing,
      );

      await returnToWall(tester);
      await browseTab(tester, '地圖');
      // The map is kept alive by the IndexedStack and only queries on camera
      // movement, so AppShell re-queries it when the 地圖 segment is selected.
      // No pan: panning would shift the viewport enough to drop another seeded
      // pin out of view, which would make this count assertion meaningless.
      await waitForMapCount(tester, 9);
    });
  });
}

// ---------------------------------------------------------------------------
// helpers
// ---------------------------------------------------------------------------

/// Launches the app and waits for its first frame.
///
/// `app.main()` is `async` and does real file I/O (`LocalBackend.open()`)
/// *before* calling `runApp()`. Calling `pumpAndSettle` immediately after is
/// unsafe: at that instant nothing has been scheduled with the binding yet
/// (there is no widget tree at all), so `pumpAndSettle`'s "no frame
/// scheduled" check is trivially true and it returns after a single pump —
/// long before `runApp()` actually runs. Pump on a real-time loop first,
/// watching for `MaterialApp` to exist, so that async chain gets to
/// actually complete.
Future<void> launchApp(WidgetTester tester) async {
  app.main();
  for (
    var i = 0;
    i < 25 && find.byType(MaterialApp).evaluate().isEmpty;
    i++
  ) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  expect(find.byType(MaterialApp), findsOneWidget, reason: 'app 未在時限內啟動');
  await settle(tester);
}

/// The ONLY settle used below — never call `tester.pumpAndSettle()` raw.
///
/// Two live surfaces in this app never reach idle, and `pumpAndSettle` throws
/// on timeout rather than returning:
///   * the map — `TileLayer` keeps issuing real network image requests for OSM
///     raster tiles, and retries / in-flight fetches keep scheduling frames;
///   * the wall's loading state — `WallSkeleton` shimmers on a
///     `repeat(reverse: true)` controller, so any settle that races the first
///     `listWall` never converges. That is correct in production; it is this
///     helper's job to cope.
/// Try the fast path first (instant once both are quiet), and fall back to a
/// bounded, fixed-count pump loop otherwise. We never disable either surface
/// to dodge this.
Future<void> settle(WidgetTester tester) async {
  try {
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 10),
    );
  } on FlutterError {
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }
}

/// Polls (bounded pump loop, see [settle]'s doc) for the map's feature-count
/// chip to reach `count`. The viewport query is debounced 350ms and tile
/// churn can prevent `pumpAndSettle` from ever reporting idle, so we poll
/// for the specific text instead of waiting for full settle.
Future<void> waitForMapCount(
  WidgetTester tester,
  int count, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final text = '顯示 $count 個地點';
  final finder = find.text(text);
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline) && finder.evaluate().isEmpty) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  expect(finder, findsOneWidget, reason: '地圖未在時限內顯示「$text」');
}

/// Pans the map by a small drag. Unlike `MapController.move()` to the
/// current position (a no-op that emits no event when the camera doesn't
/// actually change), a drag always changes the camera and reliably fires the
/// debounced viewport requery — the same thing a real user panning the map
/// would trigger.
Future<void> nudgeMap(WidgetTester tester) async {
  await tester.drag(find.byType(FlutterMap), const Offset(-40, -40));
  await tester.pump();
}

/// Taps one of the `BrowsePill`'s three segments (記憶牆 / 地圖 / 投稿) by its
/// visible label, scoped to the pill so it can't collide with identical text
/// on the page underneath it.
Future<void> browseTab(WidgetTester tester, String label) async {
  final target = find.descendant(
    of: find.byType(BrowsePill),
    matching: find.text(label),
  );
  expect(target, findsOneWidget, reason: '找不到瀏覽列的「$label」');
  await tester.tap(target);
  await settle(tester);
}

/// Opens the account layer from the wall's top-right avatar.
Future<void> openAccountHub(WidgetTester tester) async {
  await tester.tap(find.byTooltip('我的'));
  await settle(tester);
  expect(find.byType(AccountHubPage), findsOneWidget);
}

/// Pops back to the browse shell from anywhere in the account layer, then
/// selects 記憶牆. A no-op when already there.
///
/// `BrowsePill` is only findable when nothing is pushed over `AppShell` (a
/// `MaterialPageRoute` is opaque, so the route below it is offstage), which
/// makes it an exact "am I out of the account layer yet?" probe; the wall's
/// avatar then says whether 記憶牆 (rather than 地圖) is the selected page.
Future<void> returnToWall(WidgetTester tester) async {
  for (var i = 0; i < 6 && find.byType(BrowsePill).evaluate().isEmpty; i++) {
    await tester.pageBack();
    await settle(tester);
  }
  expect(find.byType(BrowsePill), findsOneWidget, reason: '未能回到瀏覽層');
  if (find.byTooltip('我的').evaluate().isEmpty) {
    await browseTab(tester, '記憶牆');
  }
  expect(find.byTooltip('我的'), findsOneWidget, reason: '未能回到記憶牆');
}

/// Scrolls `scope`'s scrollable until a widget matching `matcher` is built
/// and fully in view, then returns its finder.
///
/// A `ListView`/`ListView.builder` only builds items near the viewport —
/// Sliver layout is lazy regardless of whether the delegate is a static
/// list or a builder callback — so content further down genuinely doesn't
/// exist as a widget at all (not just "offscreen") until scrolled into
/// view. And a widget that *is* built can still land under an overlapping
/// overlay (e.g. the floating `BrowsePill`) unless nudged fully into view
/// with `ensureVisible`.
Future<Finder> scrollToFind(WidgetTester tester, Finder scope, Finder matcher) async {
  final target = find.descendant(of: scope, matching: matcher);
  if (target.evaluate().isEmpty) {
    final scrollable = find.descendant(of: scope, matching: find.byType(Scrollable)).first;
    // A manual loop rather than `tester.scrollUntilVisible`: on the real
    // device, that helper's own final re-check (re-resolving the target
    // finder immediately after its drag loop exits) intermittently raced
    // the live frame pipeline and threw "Bad state: No element" even though
    // the loop had just confirmed the target was there. Settling fully
    // after every drag avoided the race.
    for (var i = 0; i < 30 && target.evaluate().isEmpty; i++) {
      await tester.drag(scrollable, const Offset(0, -300));
      await settle(tester);
    }
  }
  expect(target, findsWidgets, reason: '捲動後仍找不到符合的內容');
  await tester.ensureVisible(target.first);
  await settle(tester);
  return target;
}

/// Taps `text` within `scope`, scrolling it into view first if needed.
Future<void> tapVisible(WidgetTester tester, Finder scope, String text) async {
  final target = await scrollToFind(tester, scope, find.text(text));
  await tester.tap(target.first);
  await settle(tester);
}

/// Finds the `Card` that contains `text` within `scope`, scrolling to it
/// first if needed (see [scrollToFind]). Every panel in the app is a real
/// `Card` (`Panel` wraps one), so this keeps working after the reskin.
Future<Finder> cardWithText(WidgetTester tester, Finder scope, String text) async {
  final textFinder = await scrollToFind(tester, scope, find.text(text));
  return find.ancestor(of: textFinder.first, matching: find.byType(Card)).first;
}

/// Taps `buttonText` inside the card titled `cardTitleText` within `scope`.
Future<void> tapCardButton(
  WidgetTester tester,
  Finder scope,
  String cardTitleText,
  String buttonText,
) async {
  final card = await cardWithText(tester, scope, cardTitleText);
  final button = await scrollToFind(tester, card, find.text(buttonText));
  await tester.tap(button.first);
  await settle(tester);
}

/// Confirms a plain `AlertDialog` (no text field) by tapping its button.
/// Dialogs are inserted into the root `Navigator`'s overlay, not nested under
/// the page that opened them, so they're found unscoped.
Future<void> confirmDialog(WidgetTester tester, String buttonText) async {
  final dialog = find.byType(AlertDialog);
  expect(dialog, findsOneWidget);
  await tester.tap(find.descendant(of: dialog, matching: find.text(buttonText)));
  await settle(tester);
}

/// Fills and confirms a `promptForReason` dialog (used by every moderation
/// action) with the given reason text.
Future<void> fillReasonDialog(WidgetTester tester, String reason) async {
  final dialog = find.byType(AlertDialog);
  expect(dialog, findsOneWidget);
  await tester.enterText(
    find.descendant(of: dialog, matching: find.byType(TextField)),
    reason,
  );
  await tester.tap(find.descendant(of: dialog, matching: find.text('確認')));
  await settle(tester);
}

/// Scrapes the 6-digit dev OTP the app displays after 「取得驗證碼」 — the
/// test never hardcodes a code, it reads exactly what the user would see.
String _scrapeOtp(Finder scope) {
  final finder = find.descendant(
    of: scope,
    matching: find.textContaining('測試版驗證碼'),
  );
  expect(finder, findsOneWidget, reason: '找不到畫面上顯示的測試版驗證碼文字');
  final element = finder.evaluate().single;
  final data = (element.widget as Text).data ?? '';
  final match = RegExp(r'(\d{6})').firstMatch(data);
  expect(match, isNotNull, reason: '驗證碼格式不是 6 碼數字：$data');
  return match!.group(1)!;
}

/// Drives the in-app Email OTP flow on an already-open `SignInPage`.
Future<void> signInWithOtp(WidgetTester tester, String email) async {
  final page = find.byType(SignInPage);
  expect(page, findsOneWidget);

  await tester.enterText(
    find.descendant(of: page, matching: find.byType(TextField)).first,
    email,
  );
  await tester.tap(find.descendant(of: page, matching: find.text('取得驗證碼')));
  await settle(tester);

  final code = _scrapeOtp(page);
  // The code input is six single-character boxes; pasting the whole code into
  // any one of them distributes it across all six (SignInPage handles a
  // multi-character `onChanged` value), which is what a real paste does too.
  await tester.enterText(
    find.descendant(of: page, matching: find.byType(TextField)).last,
    code,
  );
  // SignInPage's AppBar title is *also* literally Text('登入'), so scope to
  // the FilledButton specifically rather than by text alone.
  await tester.tap(
    find.descendant(
      of: page,
      matching: find.widgetWithText(FilledButton, '登入'),
    ),
  );
  await settle(tester);
}

/// Signs in from an already-open `AccountHubPage`'s guest state, like a real
/// user. Leaves the hub on screen, now signed in.
Future<void> signInOnAccountHub(WidgetTester tester, String email) async {
  final hub = find.byType(AccountHubPage);
  expect(hub, findsOneWidget);
  await tester.tap(find.descendant(of: hub, matching: find.text('登入')));
  await settle(tester);
  await signInWithOtp(tester, email);
  // AccountHubPage._signIn awaits AppState.refresh() *after* SignInPage pops,
  // and the 審核 row / profile header only appear once that lands.
  await settle(tester);
  expect(hub, findsOneWidget, reason: '登入後未回到「我的」');
}

/// Wall avatar → `AccountHubPage` → 登入. Ends on the signed-in hub, whatever
/// the account layer was showing before.
Future<void> signInFromWall(WidgetTester tester, String email) async {
  await returnToWall(tester);
  await openAccountHub(tester);
  await signInOnAccountHub(tester, email);
}

/// Signs out via `AccountHubPage`, like a real user, and returns to the wall.
Future<void> signOutFromAccountHub(WidgetTester tester) async {
  await returnToWall(tester);
  await openAccountHub(tester);
  final hub = find.byType(AccountHubPage);
  final signOut = find.descendant(of: hub, matching: find.text('登出'));
  // The signed-in hub scrolls (profile, stats, rows, policies, danger zone),
  // so 登出 can sit below the fold.
  await tester.ensureVisible(signOut);
  await settle(tester);
  await tester.tap(signOut);
  await settle(tester);
  await returnToWall(tester);
}

/// The `Backend` instance actually driving the running app — obtained via
/// `AppState`, the same lookup every widget in the app uses. Used only to
/// discover a seeded story's internal id for [openStoryDetail]; the UI
/// exposes no such lookup itself (我的投稿 has no "view public page" link).
Backend currentBackend(WidgetTester tester) {
  final context = tester.element(find.byType(Scaffold).first);
  return AppState.read(context).backend;
}

/// Pushes the real `StoryDetailPage` for `storyId` on top of whatever's on
/// screen, the same widget and backend call the wall's tiles use. No
/// `siblingIds` here, so the page degenerates to a single non-paging story.
Future<void> openStoryDetail(WidgetTester tester, String storyId) async {
  final context = tester.element(find.byType(Scaffold).first);
  Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => StoryDetailPage(storyId: storyId)),
  );
  await settle(tester);
}
