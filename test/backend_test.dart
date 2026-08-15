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
