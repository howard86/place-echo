// Verifies spec §04「最低驗收條件」:「快速拖曳後，舊請求不覆蓋新 viewport」.
//
// `MapPageState._runQuery` guards this with a monotonically increasing
// `_queryRequestSeq`: a response is only applied if its captured sequence id
// still matches the current one when the await resolves. This test proves
// that guard empirically by racing two overlapping `queryMapFeatures` calls
// and resolving them out of order.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:place_echo/core/app_state.dart';
import 'package:place_echo/core/backend.dart';
import 'package:place_echo/core/local_backend.dart';
import 'package:place_echo/core/models.dart';
import 'package:place_echo/features/map/map_page.dart';

void main() {
  late Directory tmp;
  late LocalBackend inner;
  late ControllableBackend backend;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('place_echo_map_stale_');
    inner = await LocalBackend.open(root: tmp);
    backend = ControllableBackend(inner);
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  Future<void> pumpMap(WidgetTester tester) async {
    final state = AppState(backend);
    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: const MaterialApp(home: MapPage()),
      ),
    );
    // Let onMapReady's post-frame callback fire the first query.
    await tester.pump();
  }

  /// Drags the map to move the camera, then pumps past the ~350ms debounce
  /// so `_onMapEvent` schedules and fires the next `_runQuery`.
  Future<void> dragMapAndPassDebounce(WidgetTester tester) async {
    await tester.drag(find.byType(FlutterMap), const Offset(-60, -40));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets(
    '快速拖曳後，先完成的新請求結果不會被之後才完成的舊請求覆蓋',
    (tester) async {
      await pumpMap(tester);
      expect(backend.pendingQueryCount, 1, reason: '第一次查詢（viewport #1）應已發出');

      await dragMapAndPassDebounce(tester);
      expect(backend.pendingQueryCount, 2, reason: '拖曳後應該發出第二次查詢（viewport #2）');

      // Resolve out of order: the newer query (#2, index 1) completes first
      // with a distinctive feature count, then the older/stale query (#1,
      // index 0) completes after it with a different count.
      backend.completeQuery(1, _features(3));
      await tester.pump();
      expect(find.text('顯示 3 個地點'), findsOneWidget);

      backend.completeQuery(0, _features(7));
      await tester.pump();

      // The stale response must not have overwritten the newer viewport's
      // result.
      expect(find.text('顯示 3 個地點'), findsOneWidget);
      expect(find.text('顯示 7 個地點'), findsNothing);
    },
  );

  testWidgets(
    '負向對照：依正常順序完成時，最新的查詢結果仍會套用（更新確實會發生）',
    (tester) async {
      await pumpMap(tester);
      expect(backend.pendingQueryCount, 1);

      await dragMapAndPassDebounce(tester);
      expect(backend.pendingQueryCount, 2);

      // Complete in call order this time: the older query (#1, index 0)
      // first, then the newer one (#2, index 1) — proving the first test
      // isn't passing merely because updates never take effect.
      backend.completeQuery(0, _features(5));
      await tester.pump();

      backend.completeQuery(1, _features(9));
      await tester.pump();

      expect(find.text('顯示 9 個地點'), findsOneWidget);
      expect(find.text('顯示 5 個地點'), findsNothing);
    },
  );
}

/// A distinguishable batch of [n] map features (feature-count chip renders
/// the list's length, so callers pass different [n] to tell responses apart).
List<MapFeature> _features(int n) => List.generate(
      n,
      (i) => MapFeature(
        featureType: MapFeatureType.cluster,
        latitude: 25.0 + i * 0.001,
        longitude: 121.5 + i * 0.001,
        count: 1,
      ),
    );

// ---------------------------------------------------------------------------
// ControllableBackend — a `Backend` test double that forwards every call to
// a real `LocalBackend` (so the rest of the app behaves exactly as it does
// in production) except `queryMapFeatures`, which it intercepts so the test
// can control exactly when each call completes and what it returns.
//
// `LocalBackend`'s constructor is private, so this wraps an instance rather
// than subclassing it.
// ---------------------------------------------------------------------------

class ControllableBackend implements Backend {
  ControllableBackend(this._inner);

  final LocalBackend _inner;

  final List<Completer<List<MapFeature>>> _queryCompleters = [];

  /// Number of `queryMapFeatures` calls made so far that haven't necessarily
  /// been completed yet (completed ones stay in the list too, so this is
  /// really "calls issued").
  int get pendingQueryCount => _queryCompleters.length;

  /// Completes the [index]-th `queryMapFeatures` call (0 = first call
  /// issued, in call order — not completion order) with [features].
  void completeQuery(int index, List<MapFeature> features) {
    _queryCompleters[index].complete(features);
  }

  @override
  Future<List<MapFeature>> queryMapFeatures(MapBounds bounds, int zoom) {
    final completer = Completer<List<MapFeature>>();
    _queryCompleters.add(completer);
    return completer.future;
  }

  // -- everything below just forwards to the real LocalBackend -------------

  @override
  Session? get currentSession => _inner.currentSession;

  @override
  Future<String> requestOtp(String email) => _inner.requestOtp(email);

  @override
  Future<Session> verifyOtp(String email, String code) =>
      _inner.verifyOtp(email, code);

  @override
  Future<void> signOut() => _inner.signOut();

  @override
  Future<Profile> myProfile() => _inner.myProfile();

  @override
  Future<void> updateDisplayName(String displayName) =>
      _inner.updateDisplayName(displayName);

  @override
  Future<PublicStory> getPublicStory(String storyId) =>
      _inner.getPublicStory(storyId);

  @override
  Future<List<WallItem>> listWall({
    int? decade,
    int limit = Limits.wallPageSize,
    String? cursor,
  }) =>
      _inner.listWall(decade: decade, limit: limit, cursor: cursor);

  @override
  Future<PublicStory?> randomStory({int? decade}) =>
      _inner.randomStory(decade: decade);

  @override
  Future<void> toggleBookmark(String storyId) => _inner.toggleBookmark(storyId);

  @override
  Future<Set<String>> listBookmarkIds() => _inner.listBookmarkIds();

  @override
  Future<List<PublicStory>> listBookmarks() => _inner.listBookmarks();

  @override
  Future<List<MyStoryEntry>> listMyStories() => _inner.listMyStories();

  @override
  Future<StoryRevision> getRevision(String revisionId) =>
      _inner.getRevision(revisionId);

  @override
  Future<StoryRevision> createDraft() => _inner.createDraft();

  @override
  Future<StoryRevision> createRevisionForStory(String storyId) =>
      _inner.createRevisionForStory(storyId);

  @override
  Future<StoryRevision> updateDraft(
    String revisionId, {
    String? title,
    String? body,
    String? eraText,
    int? eraStartYear,
    String? locationName,
    double? lat,
    double? lng,
    LocationPrecision? precision,
  }) =>
      _inner.updateDraft(
        revisionId,
        title: title,
        body: body,
        eraText: eraText,
        eraStartYear: eraStartYear,
        locationName: locationName,
        lat: lat,
        lng: lng,
        precision: precision,
      );

  @override
  Future<void> deleteDraft(String revisionId) => _inner.deleteDraft(revisionId);

  @override
  Future<List<StoryImage>> listImages(String revisionId) =>
      _inner.listImages(revisionId);

  @override
  Future<StoryImage> addImage(String revisionId, ProcessedImage image) =>
      _inner.addImage(revisionId, image);

  @override
  Future<void> removeImage(String imageId) => _inner.removeImage(imageId);

  @override
  Future<void> submitRevision(String revisionId) =>
      _inner.submitRevision(revisionId);

  @override
  Future<List<ModerationItem>> listModerationQueue({ModerationStatus? status}) =>
      _inner.listModerationQueue(status: status);

  @override
  Future<void> approveRevision(String revisionId, String reason) =>
      _inner.approveRevision(revisionId, reason);

  @override
  Future<void> rejectRevision(String revisionId, String reason) =>
      _inner.rejectRevision(revisionId, reason);

  @override
  Future<void> suspendStory(String storyId, String reason) =>
      _inner.suspendStory(storyId, reason);

  @override
  Future<void> restoreStory(String storyId, String reason) =>
      _inner.restoreStory(storyId, reason);

  @override
  Future<void> softDeleteStory(String storyId, String reason) =>
      _inner.softDeleteStory(storyId, reason);

  @override
  Future<List<ContentReport>> listReports({ReportStatus? status}) =>
      _inner.listReports(status: status);

  @override
  Future<void> resolveReport(String reportId, String note) =>
      _inner.resolveReport(reportId, note);

  @override
  Future<void> dismissReport(String reportId, String note) =>
      _inner.dismissReport(reportId, note);

  @override
  Future<List<Profile>> listAuthors() => _inner.listAuthors();

  @override
  Future<void> suspendUser(String userId, String reason) =>
      _inner.suspendUser(userId, reason);

  @override
  Future<void> restoreUser(String userId, String reason) =>
      _inner.restoreUser(userId, reason);

  @override
  Future<List<ModerationAction>> listModerationActions() =>
      _inner.listModerationActions();

  @override
  Future<void> reportStory(String storyId, ReportReason reason, String detail) =>
      _inner.reportStory(storyId, reason, detail);

  @override
  Future<void> blockUser(String userId) => _inner.blockUser(userId);

  @override
  Future<void> unblockUser(String userId) => _inner.unblockUser(userId);

  @override
  Future<Set<String>> listBlockedUserIds() => _inner.listBlockedUserIds();

  @override
  Future<AccountDeletionRequest> requestAccountDeletion() =>
      _inner.requestAccountDeletion();

  @override
  Future<AccountDeletionRequest?> myDeletionRequest() =>
      _inner.myDeletionRequest();

  @override
  ImageProvider imageFor(String storagePath) => _inner.imageFor(storagePath);
}
