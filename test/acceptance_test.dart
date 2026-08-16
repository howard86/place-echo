// Acceptance suite for 地方記憶地圖 (place_echo), mirroring §4「最低驗收條件」of
// docs/spec/04_delivery_and_acceptance.md. One `group` per spec heading.
//
// Everything runs against the real `LocalBackend` — never a mock — using a
// fresh temp-directory store per test.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:place_echo/core/backend.dart';
import 'package:place_echo/core/local_backend.dart';
import 'package:place_echo/core/models.dart';

import 'support/backend_test_helpers.dart';

void main() {
  late Directory tmp;
  late LocalBackend backend;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('place_echo_acceptance_');
    backend = await LocalBackend.open(root: tmp);
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  // ---------------------------------------------------------------------
  group('存取控制', () {
    test('guest 無法讀取他人的 draft revision', () async {
      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      await backend.signOut();

      await expectLater(
        backend.getRevision(draft.id),
        throwsBackendError(BackendErrorCode.notAuthenticated),
      );
    });

    test('guest 無法送出投稿', () async {
      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      await backend.updateDraft(draft.id, title: 't', body: 'b', lat: 1, lng: 1);
      await backend.signOut();

      await expectLater(
        backend.submitRevision(draft.id),
        throwsBackendError(BackendErrorCode.notAuthenticated),
      );
    });

    test('guest 無法檢舉', () async {
      final pub = await publishStory(backend, authorEmail: freshEmail());
      await backend.signOut();

      await expectLater(
        backend.reportStory(pub.storyId, ReportReason.spam, ''),
        throwsBackendError(BackendErrorCode.notAuthenticated),
      );
    });

    test('guest 無法封鎖使用者', () async {
      await expectLater(
        backend.blockUser('someone'),
        throwsBackendError(BackendErrorCode.notAuthenticated),
      );
    });

    test('guest 無法呼叫任何管理端 API', () async {
      await expectLater(
        backend.listModerationQueue(),
        throwsBackendError(BackendErrorCode.notAuthenticated),
      );
      await expectLater(
        backend.approveRevision('x', 'r'),
        throwsBackendError(BackendErrorCode.notAuthenticated),
      );
      await expectLater(
        backend.rejectRevision('x', 'r'),
        throwsBackendError(BackendErrorCode.notAuthenticated),
      );
      await expectLater(
        backend.suspendUser('x', 'r'),
        throwsBackendError(BackendErrorCode.notAuthenticated),
      );
      await expectLater(
        backend.listReports(),
        throwsBackendError(BackendErrorCode.notAuthenticated),
      );
      await expectLater(
        backend.listModerationActions(),
        throwsBackendError(BackendErrorCode.notAuthenticated),
      );
    });

    test('非作者無法讀取或修改他人未發布的 revision', () async {
      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      await backend.updateDraft(draft.id, title: 't', body: 'b', lat: 1, lng: 1);

      await signInAsFreshUser(backend);
      await expectLater(
        backend.getRevision(draft.id),
        throwsBackendError(BackendErrorCode.notAuthorized),
      );
      await expectLater(
        backend.updateDraft(draft.id, title: 'x'),
        throwsBackendError(BackendErrorCode.notAuthorized),
      );
    });

    test('非管理員無法呼叫審核相關 API', () async {
      final pub = await publishStory(backend, authorEmail: freshEmail());

      await signInAsFreshUser(backend);
      await expectLater(
        backend.approveRevision(pub.revisionId, 'r'),
        throwsBackendError(BackendErrorCode.notAuthorized),
      );
      await expectLater(
        backend.rejectRevision(pub.revisionId, 'r'),
        throwsBackendError(BackendErrorCode.notAuthorized),
      );
      await expectLater(
        backend.suspendUser('someone', 'r'),
        throwsBackendError(BackendErrorCode.notAuthorized),
      );
      await expectLater(
        backend.listReports(),
        throwsBackendError(BackendErrorCode.notAuthorized),
      );
      await expectLater(
        backend.listModerationActions(),
        throwsBackendError(BackendErrorCode.notAuthorized),
      );
    });

    test('停權使用者無法建立草稿、送審或檢舉', () async {
      final authorEmail = freshEmail();
      await signIn(backend, authorEmail);
      final draft = await backend.createDraft();
      await backend.updateDraft(draft.id, title: 't', body: 'b', lat: 1, lng: 1);
      final authorId = (await backend.myProfile()).id;

      final other = await publishStory(backend, authorEmail: freshEmail());
      // publishStory() leaves the caller signed in as admin.
      await backend.suspendUser(authorId, '違規');

      await signIn(backend, authorEmail);
      await expectLater(
        backend.createDraft(),
        throwsBackendError(BackendErrorCode.suspended),
      );
      await expectLater(
        backend.submitRevision(draft.id),
        throwsBackendError(BackendErrorCode.suspended),
      );
      await expectLater(
        backend.reportStory(other.storyId, ReportReason.spam, ''),
        throwsBackendError(BackendErrorCode.suspended),
      );
    });

    test('一般使用者無法將自己設為 admin：介面上沒有這種方法，updateDisplayName 也不動 role', () async {
      final src = File('lib/core/backend.dart').readAsStringSync();
      final classStart = src.indexOf('abstract class Backend');
      expect(classStart, greaterThanOrEqualTo(0), reason: 'Backend interface moved/renamed');
      // The whole Backend surface (auth/read/authoring/moderation/reports) is
      // declared inside this one abstract class body — there is deliberately
      // no method anywhere in it that mutates a role.
      final classBody = src.substring(classStart);
      expect(
        RegExp(r'(set|update|grant|make|change)\w*[Rr]ole').hasMatch(classBody),
        isFalse,
        reason: 'Backend must not expose a role-mutation method',
      );

      await signInAsFreshUser(backend);
      await backend.updateDisplayName('新名字');
      final me = await backend.myProfile();
      expect(me.role, UserRole.user);
    });
  });

  // ---------------------------------------------------------------------
  group('投稿與版本', () {
    test('新投稿送出後，getPublicStory 回傳 notFound；核准後才可見', () async {
      final authorEmail = freshEmail();
      await signIn(backend, authorEmail);
      final draft = await backend.createDraft();
      await backend.updateDraft(draft.id, title: '標題A', body: '內容A', lat: 1, lng: 1);
      await backend.submitRevision(draft.id);

      await backend.signOut();
      await expectLater(
        backend.getPublicStory(draft.storyId),
        throwsBackendError(BackendErrorCode.notFound),
      );

      await signInAsAdmin(backend);
      await backend.approveRevision(draft.id, '核准');

      await backend.signOut();
      final pub = await backend.getPublicStory(draft.storyId);
      expect(pub.revision.title, '標題A');
    });

    test('編輯已發布故事會建立新版本，公開讀取仍回傳舊版本內容直到新版核准', () async {
      final authorEmail = freshEmail();
      final pub = await publishStory(backend, authorEmail: authorEmail, title: '舊標題');

      await signIn(backend, authorEmail);
      final draft2 = await backend.createRevisionForStory(pub.storyId);
      await backend.updateDraft(draft2.id, title: '新標題');
      await backend.submitRevision(draft2.id);

      await backend.signOut();
      final stillOld = await backend.getPublicStory(pub.storyId);
      expect(stillOld.revision.title, '舊標題');
      expect(stillOld.revision.id, pub.revisionId);

      // 新版本核准後原子性取代舊版本。
      await signInAsAdmin(backend);
      await backend.approveRevision(draft2.id, '核准');

      await backend.signOut();
      final nowNew = await backend.getPublicStory(pub.storyId);
      expect(nowNew.revision.title, '新標題');
      expect(nowNew.revision.id, draft2.id);
    });

    test('拒絕新版本後，原本公開的版本不受影響', () async {
      final authorEmail = freshEmail();
      final pub = await publishStory(backend, authorEmail: authorEmail, title: '舊標題2');

      await signIn(backend, authorEmail);
      final draft2 = await backend.createRevisionForStory(pub.storyId);
      await backend.updateDraft(draft2.id, title: '被拒的新標題');
      await backend.submitRevision(draft2.id);

      await signInAsAdmin(backend);
      await backend.rejectRevision(draft2.id, '不符合規範');

      await backend.signOut();
      final story = await backend.getPublicStory(pub.storyId);
      expect(story.revision.title, '舊標題2');
      expect(story.revision.id, pub.revisionId);
    });

    test('已有版本審核中時，無法再建立第二個併發的待審版本', () async {
      final authorEmail = freshEmail();
      final pub = await publishStory(backend, authorEmail: authorEmail);

      await signIn(backend, authorEmail);
      final draft2 = await backend.createRevisionForStory(pub.storyId);
      await backend.updateDraft(draft2.id, title: '第二版');
      await backend.submitRevision(draft2.id);

      await expectLater(
        backend.createRevisionForStory(pub.storyId),
        throwsBackendError(BackendErrorCode.invalidState),
      );
    });

    test('rejectRevision 理由為空 -> validation', () async {
      final authorEmail = freshEmail();
      await signIn(backend, authorEmail);
      final draft = await backend.createDraft();
      await backend.updateDraft(draft.id, title: 't', body: 'b', lat: 1, lng: 1);
      await backend.submitRevision(draft.id);

      await signInAsAdmin(backend);
      await expectLater(
        backend.rejectRevision(draft.id, '   '),
        throwsBackendError(BackendErrorCode.validation),
      );
    });

    test('每次審核操作都會留下 actor、action、target 與 reason', () async {
      final authorEmail = freshEmail();
      await signIn(backend, authorEmail);
      final draft = await backend.createDraft();
      await backend.updateDraft(draft.id, title: 't', body: 'b', lat: 1, lng: 1);
      await backend.submitRevision(draft.id);

      final admin = await signInAsAdmin(backend);
      await backend.approveRevision(draft.id, '審核通過');

      final actions = await backend.listModerationActions();
      final approveAction =
          actions.firstWhere((a) => a.action == 'approve' && a.targetId == draft.id);
      expect(approveAction.actorId, admin.userId);
      expect(approveAction.targetType, 'revision');
      expect(approveAction.reason, '審核通過');
    });
  });

  // ---------------------------------------------------------------------
  group('圖片', () {
    test('第 6 張圖片被拒絕：tooManyImages', () async {
      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      for (var i = 0; i < Limits.maxImagesPerRevision; i++) {
        await backend.addImage(draft.id, jpegImage());
      }
      await expectLater(
        backend.addImage(draft.id, jpegImage()),
        throwsBackendError(BackendErrorCode.tooManyImages),
      );
    });

    test('圖片位元組數超過上限：imageTooLarge', () async {
      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      final tooBig = jpegImage(byteLength: Limits.maxImageBytes + 1);
      await expectLater(
        backend.addImage(draft.id, tooBig),
        throwsBackendError(BackendErrorCode.imageTooLarge),
      );
    });

    test('圖片長邊超過上限：validation', () async {
      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      final tooWide = jpegImage(width: Limits.maxImageLongEdge + 1, height: 10);
      await expectLater(
        backend.addImage(draft.id, tooWide),
        throwsBackendError(BackendErrorCode.validation),
      );
    });

    test('位元組不是 JPEG/PNG 簽章：unsupportedMediaType', () async {
      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      final bogus = ProcessedImage(bytes: Uint8List(32), width: 100, height: 100);
      await expectLater(
        backend.addImage(draft.id, bogus),
        throwsBackendError(BackendErrorCode.unsupportedMediaType),
      );
    });

    test('未核准版本的圖片是 staging，不會出現在公開故事；核准後才出現', () async {
      final authorEmail = freshEmail();
      await signIn(backend, authorEmail);
      final draft = await backend.createDraft();
      await backend.updateDraft(draft.id, title: 't', body: 'b', lat: 1, lng: 1);
      final img = await backend.addImage(draft.id, jpegImage());
      expect(img.processingStatus, ImageStatus.staging);

      await backend.submitRevision(draft.id);

      await backend.signOut();
      await expectLater(
        backend.getPublicStory(draft.storyId),
        throwsBackendError(BackendErrorCode.notFound),
      );

      await signInAsAdmin(backend);
      await backend.approveRevision(draft.id, '核准');

      await backend.signOut();
      final pub = await backend.getPublicStory(draft.storyId);
      expect(pub.imagePaths, contains(img.storagePath));
    });

    test('圖片儲存路徑以作者 user id 開頭（ownership-scoped）', () async {
      final session = await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      final img = await backend.addImage(draft.id, jpegImage());
      expect(img.storagePath, startsWith('${session.userId}/'));
    });
  });

  // ---------------------------------------------------------------------
  group('地圖', () {
    // Coordinates for this group live far from LocalBackend's seed pins
    // (Taipei, ~lat 25 / lng 121.5) so seeded demo stories never leak in.

    test('zoom 低於 3 或高於 20 -> invalidZoom', () async {
      const bounds = MapBounds(south: 0, west: 0, north: 1, east: 1);
      await expectLater(
        backend.queryMapFeatures(bounds, 2),
        throwsBackendError(BackendErrorCode.invalidZoom),
      );
      await expectLater(
        backend.queryMapFeatures(bounds, 21),
        throwsBackendError(BackendErrorCode.invalidZoom),
      );
    });

    test('地圖範圍過大 -> boundsTooLarge；不合法的 bounds -> validation', () async {
      const tooBig = MapBounds(south: 0, west: 0, north: 10, east: 10); // 100 deg^2
      await expectLater(
        backend.queryMapFeatures(tooBig, 10),
        throwsBackendError(BackendErrorCode.boundsTooLarge),
      );

      const invertedLat = MapBounds(south: 10, west: 0, north: 0, east: 1);
      await expectLater(
        backend.queryMapFeatures(invertedLat, 10),
        throwsBackendError(BackendErrorCode.validation),
      );

      const invertedLng = MapBounds(south: 0, west: 10, north: 1, east: 0);
      await expectLater(
        backend.queryMapFeatures(invertedLng, 10),
        throwsBackendError(BackendErrorCode.validation),
      );
    });

    test('低 zoom 回傳 cluster feature；高 zoom 少量故事回傳個別 story features', () async {
      const base = 5.0;
      for (var i = 0; i < 3; i++) {
        await publishStory(
          backend,
          authorEmail: freshEmail(),
          title: '群聚故事$i',
          lat: base + i * 0.0001,
          lng: base + i * 0.0001,
        );
      }
      const bounds = MapBounds(south: base - 1, west: base - 1, north: base + 1, east: base + 1);

      final low = await backend.queryMapFeatures(bounds, 3);
      expect(low, isNotEmpty);
      expect(low.every((f) => f.isCluster), isTrue);
      expect(low.fold<int>(0, (sum, f) => sum + f.count), 3);

      final high = await backend.queryMapFeatures(bounds, 15);
      expect(high.length, 3);
      expect(high.every((f) => !f.isCluster), isTrue);
    });

    test('地圖不會靜默截斷：回傳數量在上限內，且 count 總和等於實際可見故事數', () async {
      // Well over Limits.maxMapFeatures — enough that a naive
      // "take the first N pins" implementation would visibly under-count.
      final total = Limits.maxMapFeatures + 60;
      const base = 8.0;
      final authorEmail = freshEmail();
      for (var i = 0; i < total; i++) {
        await publishStory(
          backend,
          authorEmail: authorEmail,
          title: 'S$i',
          lat: base + (i % 50) * 0.0005,
          lng: base + (i ~/ 50) * 0.0005,
        );
      }
      const bounds = MapBounds(south: base - 1, west: base - 1, north: base + 1, east: base + 1);
      final features = await backend.queryMapFeatures(bounds, 18);

      expect(features.length, lessThanOrEqualTo(Limits.maxMapFeatures));
      final sum = features.fold<int>(0, (s, f) => s + f.count);
      expect(sum, total);
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('相同 viewport 重複查詢，cluster 中心點座標穩定', () async {
      const base = 6.0;
      for (var i = 0; i < 5; i++) {
        await publishStory(
          backend,
          authorEmail: freshEmail(),
          lat: base + i * 0.01,
          lng: base + i * 0.01,
        );
      }
      const bounds = MapBounds(south: base - 1, west: base - 1, north: base + 1, east: base + 1);
      final first = await backend.queryMapFeatures(bounds, 3);
      final second = await backend.queryMapFeatures(bounds, 3);

      expect(first.length, second.length);
      for (var i = 0; i < first.length; i++) {
        expect(first[i].latitude, second[i].latitude);
        expect(first[i].longitude, second[i].longitude);
      }
    });

    test('只有已發布、active、未刪除的故事出現在地圖上', () async {
      const base = 9.0;
      const bounds = MapBounds(south: base - 1, west: base - 1, north: base + 1, east: base + 1);

      final visible =
          await publishStory(backend, authorEmail: freshEmail(), title: '可見', lat: base, lng: base);

      // draft only -> never submitted, never visible.
      await signInAsFreshUser(backend);
      final draftOnly = await backend.createDraft();
      await backend.updateDraft(draftOnly.id,
          title: '草稿', body: 'x', lat: base + 0.01, lng: base + 0.01);

      // pending -> submitted but not approved.
      await signInAsFreshUser(backend);
      final pendingDraft = await backend.createDraft();
      await backend.updateDraft(pendingDraft.id,
          title: '待審', body: 'x', lat: base + 0.02, lng: base + 0.02);
      await backend.submitRevision(pendingDraft.id);

      // suspended story -> hidden.
      final suspended = await publishStory(backend,
          authorEmail: freshEmail(), title: '已下架', lat: base + 0.03, lng: base + 0.03);
      await signInAsAdmin(backend);
      await backend.suspendStory(suspended.storyId, '違規');

      // soft-deleted story -> hidden.
      final deleted = await publishStory(backend,
          authorEmail: freshEmail(), title: '已刪除', lat: base + 0.04, lng: base + 0.04);
      await signInAsAdmin(backend);
      await backend.softDeleteStory(deleted.storyId, '違規');

      await backend.signOut();
      final features = await backend.queryMapFeatures(bounds, 18);
      expect(features.length, 1);
      expect(features.single.storyId, visible.storyId);
    });
  });

  // ---------------------------------------------------------------------
  group('記憶牆與收藏', () {
    // The seed stories sit around Taipei, so the fixtures below are published
    // there too: one legal viewport (1 deg², well under maxBoundsAreaDeg2)
    // then covers everything either API can possibly return, which is what
    // makes the set-equality assertion below meaningful.
    const taipei = MapBounds(south: 24.5, west: 121.0, north: 25.5, east: 122.0);

    test('listWall 與 queryMapFeatures 的可見故事集合完全一致（含封鎖）', () async {
      final blocked = await publishStory(backend,
          authorEmail: freshEmail(), title: '被封鎖作者', lat: 25.01, lng: 121.51);
      final visible = await publishStory(backend,
          authorEmail: freshEmail(), title: '可見', lat: 25.02, lng: 121.52);

      // draft only, never submitted.
      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      await backend.updateDraft(draft.id,
          title: '草稿', body: 'x', lat: 25.03, lng: 121.53);

      // submitted but not approved.
      await signInAsFreshUser(backend);
      final pending = await backend.createDraft();
      await backend.updateDraft(pending.id,
          title: '待審', body: 'x', lat: 25.04, lng: 121.54);
      await backend.submitRevision(pending.id);

      final suspended = await publishStory(backend,
          authorEmail: freshEmail(), title: '已下架', lat: 25.05, lng: 121.55);
      await signInAsAdmin(backend);
      await backend.suspendStory(suspended.storyId, '違規');

      final deleted = await publishStory(backend,
          authorEmail: freshEmail(), title: '已刪除', lat: 25.06, lng: 121.56);
      await signInAsAdmin(backend);
      await backend.softDeleteStory(deleted.storyId, '違規');

      await signInAsFreshUser(backend);
      await backend.blockUser(blocked.authorId);

      final wall = await backend.listWall(limit: Limits.maxMapFeatures);
      final map = await backend.queryMapFeatures(taipei, 18);

      // The whole point of §5.2「已封鎖作者」: the wall applies blocks on the
      // server, exactly like the map, so no empty tile can ever appear.
      expect(
        wall.map((w) => w.storyId).toSet(),
        map.map((f) => f.storyId).toSet(),
      );
      expect(wall.any((w) => w.storyId == visible.storyId), isTrue);
      for (final hidden in [
        blocked.storyId,
        suspended.storyId,
        deleted.storyId,
        draft.storyId,
        pending.storyId,
      ]) {
        expect(wall.any((w) => w.storyId == hidden), isFalse);
      }

      // An unrelated third user sees the blocked author again — on both.
      await signInAsFreshUser(backend);
      final otherWall = await backend.listWall(limit: Limits.maxMapFeatures);
      expect(otherWall.any((w) => w.storyId == blocked.storyId), isTrue);
      expect(
        otherWall.map((w) => w.storyId).toSet(),
        (await backend.queryMapFeatures(taipei, 18)).map((f) => f.storyId).toSet(),
      );
    });

    test('listWall 依年代篩選；年代未填的故事只出現在全部年代', () async {
      final all = await backend.listWall(limit: Limits.maxMapFeatures);
      final undated = all.singleWhere((w) => w.eraStartYear == null);
      expect(undated.eraText, isNull);

      final seventies = await backend.listWall(decade: 1970);
      expect(seventies, isNotEmpty);
      expect(
        seventies.every((w) => w.eraStartYear! >= 1970 && w.eraStartYear! < 1980),
        isTrue,
      );
      expect(seventies.any((w) => w.storyId == undated.storyId), isFalse);

      for (final decade in [1960, 1980, 1990]) {
        final page = await backend.listWall(decade: decade);
        expect(page.any((w) => w.storyId == undated.storyId), isFalse);
        expect(
          page.every((w) => w.eraStartYear! >= decade && w.eraStartYear! < decade + 10),
          isTrue,
        );
      }

      // Every dated story lands in exactly one decade, and the decades plus
      // the undated one account for the whole wall.
      final byDecade = <String>{};
      for (final decade in [1950, 1960, 1970, 1980, 1990, 2000]) {
        byDecade.addAll(
          (await backend.listWall(decade: decade)).map((w) => w.storyId),
        );
      }
      expect(byDecade.length, all.length - 1);
    });

    test('沒有照片的故事回傳 isPlaque；有照片時帶縮圖路徑', () async {
      final all = await backend.listWall(limit: Limits.maxMapFeatures);
      expect(all, isNotEmpty);
      // 種子資料完全沒有圖片 (spec §5.1)，全部都是字牌。
      expect(all.every((w) => w.isPlaque), isTrue);
      expect(all.every((w) => w.thumbnailPath == null), isTrue);

      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      await backend.addImage(draft.id, jpegImage());
      await backend.updateDraft(draft.id,
          title: '有照片', body: '內文', lat: 25.07, lng: 121.57);
      await backend.submitRevision(draft.id);
      await signInAsAdmin(backend);
      await backend.approveRevision(draft.id, '核准');

      final withPhoto = (await backend.listWall(limit: Limits.maxMapFeatures))
          .firstWhere((w) => w.storyId == draft.storyId);
      expect(withPhoto.isPlaque, isFalse);
      expect(withPhoto.thumbnailPath, isNotNull);
    });

    test('parseEraStartYear 只取第一組四位數年份，取不到則為 null', () {
      const cases = <String, int?>{
        '1970 年代': 1970,
        '1975 年': 1975,
        '西元1988': 1988,
        '民國六十年': null,
        '': null,
        '2001': 2001,
      };
      cases.forEach((input, expected) {
        expect(parseEraStartYear(input), expected, reason: input);
      });
    });

    test('toggleBookmark 是切換語意且可重複呼叫；guest 無法收藏', () async {
      final pub = await publishStory(backend, authorEmail: freshEmail(), lat: 25.08, lng: 121.58);

      await backend.signOut();
      await expectLater(
        backend.toggleBookmark(pub.storyId),
        throwsBackendError(BackendErrorCode.notAuthenticated),
      );
      expect(await backend.listBookmarkIds(), isEmpty);
      expect(await backend.listBookmarks(), isEmpty);

      await signInAsFreshUser(backend);
      await backend.toggleBookmark(pub.storyId);
      expect(await backend.listBookmarkIds(), {pub.storyId});
      expect((await backend.listBookmarks()).single.storyId, pub.storyId);

      // Toggling on twice must not accumulate duplicates, and toggling off
      // must actually remove it.
      await backend.toggleBookmark(pub.storyId);
      expect(await backend.listBookmarkIds(), isEmpty);
      await backend.toggleBookmark(pub.storyId);
      await backend.toggleBookmark(pub.storyId);
      expect(await backend.listBookmarkIds(), isEmpty);

      // Bookmarks are private: another user sees none of this.
      await backend.toggleBookmark(pub.storyId);
      await signInAsFreshUser(backend);
      expect(await backend.listBookmarkIds(), isEmpty);
    });

    test('已下架的故事仍留在收藏表中，但不再出現在收藏清單', () async {
      final pub = await publishStory(backend, authorEmail: freshEmail(), lat: 25.09, lng: 121.59);
      final readerEmail = freshEmail();
      await signIn(backend, readerEmail);
      await backend.toggleBookmark(pub.storyId);

      await signInAsAdmin(backend);
      await backend.suspendStory(pub.storyId, '違規');

      await signIn(backend, readerEmail);
      expect(await backend.listBookmarkIds(), {pub.storyId});
      expect(await backend.listBookmarks(), isEmpty);

      // Restoring brings it back without the reader touching anything.
      await signInAsAdmin(backend);
      await backend.restoreStory(pub.storyId, '恢復');
      await signIn(backend, readerEmail);
      expect((await backend.listBookmarks()).single.storyId, pub.storyId);
    });
  });

  // ---------------------------------------------------------------------
  group('檢舉與帳號', () {
    test('使用者可檢舉已發布故事，管理員可在 listReports 看到完整紀錄', () async {
      final pub = await publishStory(backend, authorEmail: freshEmail());
      final reporter = await signInAsFreshUser(backend);
      await backend.reportStory(pub.storyId, ReportReason.copyright, '抄襲');

      await signInAsAdmin(backend);
      final reports = await backend.listReports();
      final report = reports.firstWhere((r) => r.storyId == pub.storyId);
      expect(report.reporterId, reporter.userId);
      expect(report.reason, ReportReason.copyright);
      expect(report.status, ReportStatus.open);
    });

    test('同一使用者對開放中的檢舉重複檢舉 -> invalidState', () async {
      final pub = await publishStory(backend, authorEmail: freshEmail());
      await signInAsFreshUser(backend);
      await backend.reportStory(pub.storyId, ReportReason.spam, '第一次');

      await expectLater(
        backend.reportStory(pub.storyId, ReportReason.spam, '第二次'),
        throwsBackendError(BackendErrorCode.invalidState),
      );
    });

    test('檢舉非公開的故事 -> notFound', () async {
      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      await expectLater(
        backend.reportStory(draft.storyId, ReportReason.spam, 'x'),
        throwsBackendError(BackendErrorCode.notFound),
      );
    });

    test('管理員可核准/駁回檢舉，皆需理由並留下稽核紀錄；重複處理已結案檢舉 -> invalidState', () async {
      final pub1 = await publishStory(backend, authorEmail: freshEmail());
      final pub2 = await publishStory(backend, authorEmail: freshEmail());

      await signInAsFreshUser(backend);
      await backend.reportStory(pub1.storyId, ReportReason.spam, 'x');
      await signInAsFreshUser(backend);
      await backend.reportStory(pub2.storyId, ReportReason.inappropriate, 'y');

      await signInAsAdmin(backend);
      final open = await backend.listReports(status: ReportStatus.open);
      final report1 = open.firstWhere((r) => r.storyId == pub1.storyId);
      final report2 = open.firstWhere((r) => r.storyId == pub2.storyId);

      await expectLater(
        backend.resolveReport(report1.id, ''),
        throwsBackendError(BackendErrorCode.validation),
      );
      await backend.resolveReport(report1.id, '已處理內容');
      await backend.dismissReport(report2.id, '查無違規');

      final actions = await backend.listModerationActions();
      expect(
        actions.any((a) => a.action == 'resolve_report' && a.targetId == report1.id),
        isTrue,
      );
      expect(
        actions.any((a) => a.action == 'dismiss_report' && a.targetId == report2.id),
        isTrue,
      );

      await expectLater(
        backend.resolveReport(report1.id, '再處理一次'),
        throwsBackendError(BackendErrorCode.invalidState),
      );
    });

    test('封鎖後，被封鎖作者的故事對封鎖者隱藏，但其他人仍看得到', () async {
      final authorEmail = freshEmail();
      final pub = await publishStory(backend, authorEmail: authorEmail, lat: 30, lng: 30);

      await signInAsFreshUser(backend);
      await backend.blockUser(pub.authorId);

      await expectLater(
        backend.getPublicStory(pub.storyId),
        throwsBackendError(BackendErrorCode.notFound),
      );
      const bounds = MapBounds(south: 29, west: 29, north: 31, east: 31);
      final blockerView = await backend.queryMapFeatures(bounds, 18);
      expect(blockerView.where((f) => f.storyId == pub.storyId), isEmpty);

      await signInAsFreshUser(backend); // an unrelated third user
      final story = await backend.getPublicStory(pub.storyId);
      expect(story.storyId, pub.storyId);
      final othersView = await backend.queryMapFeatures(bounds, 18);
      expect(othersView.any((f) => f.storyId == pub.storyId), isTrue);
    });

    test(
        'requestAccountDeletion：未發布版本刪除、已發布故事轉為 suspended（非刪除）、'
        'profile 標記刪除、session 清除', () async {
      final authorEmail = freshEmail();
      final pub =
          await publishStory(backend, authorEmail: authorEmail, title: '已發布故事');

      await signIn(backend, authorEmail);
      final draft = await backend.createDraft();
      await backend.updateDraft(draft.id, title: '未發布草稿', body: 'x', lat: 1, lng: 1);

      final req = await backend.requestAccountDeletion();
      expect(req.status, DeletionStatus.processed);

      // session cleared
      expect(backend.currentSession, isNull);

      await signInAsAdmin(backend);

      // unpublished revision is gone outright.
      await expectLater(
        backend.getRevision(draft.id),
        throwsBackendError(BackendErrorCode.notFound),
      );

      // profile is marked deleted -> excluded from admin listings.
      final authors = await backend.listAuthors();
      expect(authors.any((p) => p.id == pub.authorId), isFalse);

      // previously published story is taken down, not erased: it's no
      // longer public, but restoreStory only ever succeeds on a *suspended*
      // story (it throws invalidState on anything else, deleted included) —
      // so a successful restore proves the frozen policy suspended rather
      // than deleted it. (The story stays hidden from getPublicStory even
      // after restoring, because its author's profile is itself now marked
      // deleted — that's separate, correct behaviour, not part of this
      // assertion.)
      await expectLater(
        backend.getPublicStory(pub.storyId),
        throwsBackendError(BackendErrorCode.notFound),
      );
      await backend.restoreStory(pub.storyId, '驗證：確認為 suspended 而非刪除');
    });
  });

  // ---------------------------------------------------------------------
  group('位置隱私', () {
    test('exact 精度的公開座標等於精確座標；approximate／district 會模糊化', () async {
      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      const exactLat = 24.123456;
      const exactLng = 121.654321;

      final exact = await backend.updateDraft(draft.id,
          lat: exactLat, lng: exactLng, precision: LocationPrecision.exact);
      expect(exact.publicLat, exactLat);
      expect(exact.publicLng, exactLng);

      final approx =
          await backend.updateDraft(draft.id, precision: LocationPrecision.approximate);
      expect(approx.publicLat, isNot(exactLat));
      expect(approx.publicLng, isNot(exactLng));

      final district =
          await backend.updateDraft(draft.id, precision: LocationPrecision.district);
      expect(district.publicLat, isNot(exactLat));
      expect(district.publicLng, isNot(exactLng));
    });

    test('相同精確座標重複更新草稿兩次，公開座標保持穩定（無 jitter）', () async {
      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      const exactLat = 24.987654;
      const exactLng = 121.123456;

      final first = await backend.updateDraft(draft.id,
          lat: exactLat, lng: exactLng, precision: LocationPrecision.approximate);
      final second = await backend.updateDraft(draft.id,
          lat: exactLat, lng: exactLng, precision: LocationPrecision.approximate);

      expect(second.publicLat, first.publicLat);
      expect(second.publicLng, first.publicLng);
    });
  });
}
