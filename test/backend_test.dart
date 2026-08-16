// Supplementary LocalBackend behavior not already pinned down by
// acceptance_test.dart's spec-heading groups: auth mechanics, revision/story
// bookkeeping details, and per-call validation/ownership rules.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:place_echo/core/backend.dart';
import 'package:place_echo/core/local_backend.dart';
import 'package:place_echo/core/models.dart';

import 'support/backend_test_helpers.dart';

void main() {
  late Directory tmp;
  late LocalBackend backend;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('place_echo_backend_');
    backend = await LocalBackend.open(root: tmp);
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  group('種子資料與登入', () {
    test('admin@example.com 是管理員，user@example.com 是一般使用者', () async {
      final adminSession = await signInAsAdmin(backend);
      expect(adminSession.role, UserRole.admin);

      await signInAsSeedUser(backend);
      final me = await backend.myProfile();
      expect(me.role, UserRole.user);
    });

    test('OTP 驗證碼錯誤或未索取過 -> validation', () async {
      final email = freshEmail();
      await backend.requestOtp(email);
      await expectLater(
        backend.verifyOtp(email, '000000'),
        throwsBackendError(BackendErrorCode.validation),
      );
      await expectLater(
        backend.verifyOtp(freshEmail(), '123456'),
        throwsBackendError(BackendErrorCode.validation),
      );
    });
  });

  group('投稿驗證', () {
    test('送審時缺少標題、內文或地點皆回傳 validation', () async {
      await signInAsFreshUser(backend);

      final noTitle = await backend.createDraft();
      await expectLater(
        backend.submitRevision(noTitle.id),
        throwsBackendError(BackendErrorCode.validation),
      );

      final noBody = await backend.createDraft();
      await backend.updateDraft(noBody.id, title: '標題');
      await expectLater(
        backend.submitRevision(noBody.id),
        throwsBackendError(BackendErrorCode.validation),
      );

      final noLocation = await backend.createDraft();
      await backend.updateDraft(noLocation.id, title: '標題', body: '內文');
      await expectLater(
        backend.submitRevision(noLocation.id),
        throwsBackendError(BackendErrorCode.validation),
      );
    });

    test('updateDraft：標題超出長度上限 -> validation', () async {
      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      final tooLong = 'x' * (Limits.titleMaxLength + 1);
      await expectLater(
        backend.updateDraft(draft.id, title: tooLong),
        throwsBackendError(BackendErrorCode.validation),
      );
    });

    test('updateDraft：座標超出合法範圍 -> validation', () async {
      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      await expectLater(
        backend.updateDraft(draft.id, lat: 999, lng: 0),
        throwsBackendError(BackendErrorCode.validation),
      );
    });

    test('deleteDraft：刪除唯一版本後，故事本身也一併移除', () async {
      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      final storyId = draft.storyId;
      await backend.deleteDraft(draft.id);
      final mine = await backend.listMyStories();
      expect(mine.any((e) => e.story.id == storyId), isFalse);
    });
  });

  group('版本存取與 story 狀態', () {
    test('管理員可讀取任何 revision；不存在的 revision -> notFound', () async {
      final pub = await publishStory(backend, authorEmail: freshEmail());
      await signInAsAdmin(backend);
      final rev = await backend.getRevision(pub.revisionId);
      expect(rev.id, pub.revisionId);

      await expectLater(
        backend.getRevision('does-not-exist'),
        throwsBackendError(BackendErrorCode.notFound),
      );
    });

    test('已下架的故事無法建立新版本 -> invalidState', () async {
      final authorEmail = freshEmail();
      final pub = await publishStory(backend, authorEmail: authorEmail);
      await signInAsAdmin(backend);
      await backend.suspendStory(pub.storyId, '違規');

      await signIn(backend, authorEmail);
      await expectLater(
        backend.createRevisionForStory(pub.storyId),
        throwsBackendError(BackendErrorCode.invalidState),
      );
    });

    test('非作者無法對他人故事建立新版本 -> notAuthorized', () async {
      final pub = await publishStory(backend, authorEmail: freshEmail());
      await signInAsFreshUser(backend);
      await expectLater(
        backend.createRevisionForStory(pub.storyId),
        throwsBackendError(BackendErrorCode.notAuthorized),
      );
    });

    test('listMyStories 狀態標籤依序反映草稿、待審、已發布、新版待審與新版遭拒', () async {
      final authorEmail = freshEmail();
      await signIn(backend, authorEmail);
      final draft = await backend.createDraft();
      await backend.updateDraft(draft.id, title: 't', body: 'b', lat: 1, lng: 1);

      var mine = await backend.listMyStories();
      expect(mine.firstWhere((e) => e.story.id == draft.storyId).statusLabel, '草稿');

      await backend.submitRevision(draft.id);
      mine = await backend.listMyStories();
      expect(mine.firstWhere((e) => e.story.id == draft.storyId).statusLabel, '待審');

      await signInAsAdmin(backend);
      await backend.approveRevision(draft.id, 'ok');
      await signIn(backend, authorEmail);
      mine = await backend.listMyStories();
      expect(mine.firstWhere((e) => e.story.id == draft.storyId).statusLabel, '已發布');

      final draft2 = await backend.createRevisionForStory(draft.storyId);
      await backend.updateDraft(draft2.id, title: 't2');
      await backend.submitRevision(draft2.id);
      mine = await backend.listMyStories();
      expect(
        mine.firstWhere((e) => e.story.id == draft.storyId).statusLabel,
        '已發布（新版待審）',
      );

      await signInAsAdmin(backend);
      await backend.rejectRevision(draft2.id, '不符規範');
      await signIn(backend, authorEmail);
      mine = await backend.listMyStories();
      expect(
        mine.firstWhere((e) => e.story.id == draft.storyId).statusLabel,
        '已發布（新版遭拒）',
      );
    });
  });

  group('圖片存取權限', () {
    test('listImages：非作者非管理員無法讀取；管理員可以', () async {
      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      await backend.addImage(draft.id, jpegImage());

      await signInAsFreshUser(backend);
      await expectLater(
        backend.listImages(draft.id),
        throwsBackendError(BackendErrorCode.notAuthorized),
      );

      await signInAsAdmin(backend);
      final images = await backend.listImages(draft.id);
      expect(images.length, 1);
    });

    test('removeImage：非作者無法刪除；作者可以刪除', () async {
      final authorEmail = freshEmail();
      await signIn(backend, authorEmail);
      final draft = await backend.createDraft();
      final img = await backend.addImage(draft.id, jpegImage());

      await signInAsFreshUser(backend);
      await expectLater(
        backend.removeImage(img.id),
        throwsBackendError(BackendErrorCode.notAuthorized),
      );

      await signIn(backend, authorEmail);
      await backend.removeImage(img.id);
      expect(await backend.listImages(draft.id), isEmpty);
    });
  });

  group('記憶牆分頁', () {
    test('cursor 逐頁走完整面牆，沒有重複也沒有遺漏', () async {
      final all = await backend.listWall(limit: Limits.maxMapFeatures);
      expect(all.length, greaterThan(4), reason: '種子資料需足夠測試分頁');

      final paged = <String>[];
      String? cursor;
      for (var guard = 0; guard < 20; guard++) {
        final page = await backend.listWall(limit: 4, cursor: cursor);
        if (page.isEmpty) break;
        expect(page.length, lessThanOrEqualTo(4));
        paged.addAll(page.map((w) => w.storyId));
        cursor = page.last.cursor;
      }

      expect(paged, all.map((w) => w.storyId).toList());
      expect(paged.toSet().length, paged.length, reason: '不可有重複');
    });

    test('listWall 依 submittedAt 由新到舊排序', () async {
      final all = await backend.listWall(limit: Limits.maxMapFeatures);
      final years = all.map((w) => w.eraStartYear).toList();
      // The seed rows are staggered one day apart in list order, so the wall
      // must come back in exactly that order.
      expect(years.first, 1970);
      expect(years.last, isNull);
    });

    test('limit 上限收斂到 maxMapFeatures；limit 小於 1 -> validation', () async {
      final huge = await backend.listWall(limit: 100000);
      expect(huge.length, lessThanOrEqualTo(Limits.maxMapFeatures));
      expect(huge.length, (await backend.listWall(limit: Limits.maxMapFeatures)).length);

      expect((await backend.listWall(limit: 1)).length, 1);
      await expectLater(
        backend.listWall(limit: 0),
        throwsBackendError(BackendErrorCode.validation),
      );
    });

    test('不合法的 cursor -> validation', () async {
      await expectLater(
        backend.listWall(cursor: '亂寫的游標'),
        throwsBackendError(BackendErrorCode.validation),
      );
    });

    test('randomStory 回傳該年代的公開故事；沒有符合的年代回傳 null', () async {
      final random = await backend.randomStory(decade: 1970);
      expect(random, isNotNull);
      expect(random!.revision.eraStartYear! ~/ 10, 197);

      expect(await backend.randomStory(decade: 1900), isNull);
    });

    test('updateDraft：寫入 eraText 會同步推導 eraStartYear，明確傳入則以參數為準', () async {
      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();

      var rev = await backend.updateDraft(draft.id, eraText: '1980 年代');
      expect(rev.eraStartYear, 1980);

      // 手填年份解析不到 -> 只留文字，該篇不出現在年代篩選 (spec §04)。
      rev = await backend.updateDraft(draft.id, eraText: '民國六十年');
      expect(rev.eraStartYear, isNull);

      rev = await backend.updateDraft(draft.id, eraText: '民國六十年', eraStartYear: 1971);
      expect(rev.eraStartYear, 1971);
      expect(rev.eraText, '民國六十年');

      await expectLater(
        backend.updateDraft(draft.id, eraStartYear: 12),
        throwsBackendError(BackendErrorCode.validation),
      );
    });

    test('toggleBookmark：未公開的故事 -> notFound', () async {
      await signInAsFreshUser(backend);
      final draft = await backend.createDraft();
      await expectLater(
        backend.toggleBookmark(draft.storyId),
        throwsBackendError(BackendErrorCode.notFound),
      );
      await expectLater(
        backend.toggleBookmark('does-not-exist'),
        throwsBackendError(BackendErrorCode.notFound),
      );
    });
  });

  group('管理端佇列', () {
    test('listModerationQueue：僅限管理員；預設只回傳 pending', () async {
      final approved = await publishStory(backend, authorEmail: freshEmail());

      await signInAsFreshUser(backend);
      await expectLater(
        backend.listModerationQueue(),
        throwsBackendError(BackendErrorCode.notAuthorized),
      );

      final authorEmail = freshEmail();
      await signIn(backend, authorEmail);
      final draft = await backend.createDraft();
      await backend.updateDraft(draft.id, title: 't', body: 'b', lat: 1, lng: 1);
      await backend.submitRevision(draft.id);

      await signInAsAdmin(backend);
      final queue = await backend.listModerationQueue();
      expect(queue.any((m) => m.revision.id == draft.id), isTrue);
      expect(queue.any((m) => m.revision.id == approved.revisionId), isFalse);
      expect(
        queue.every((m) => m.revision.moderationStatus == ModerationStatus.pending),
        isTrue,
      );
    });
  });
}
