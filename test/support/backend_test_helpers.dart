import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:place_echo/core/backend.dart';
import 'package:place_echo/core/local_backend.dart';
import 'package:place_echo/core/models.dart';

/// Fixed seed accounts created by [LocalBackend]'s `_seed()` on a fresh store.
const adminEmail = 'admin@example.com';
const seedUserEmail = 'user@example.com';

/// Signs in (or, for a never-seen email, registers-then-signs-in) on
/// [backend] and returns the resulting session.
///
/// [LocalBackend] models a single device: signing in as a different email
/// replaces `currentSession`, which is how these tests simulate several
/// separate users/admin sharing one backend instance.
Future<Session> signIn(LocalBackend backend, String email) async {
  final code = await backend.requestOtp(email);
  return backend.verifyOtp(email, code);
}

Future<Session> signInAsAdmin(LocalBackend backend) => signIn(backend, adminEmail);

Future<Session> signInAsSeedUser(LocalBackend backend) => signIn(backend, seedUserEmail);

int _freshEmailCounter = 0;

/// A never-before-seen email, so `verifyOtp` mints a brand new `user`
/// profile distinct from every other test/account in this run.
String freshEmail() => 'agent${_freshEmailCounter++}@example.test';

/// Signs in as a brand new, never-suspended, non-admin user.
Future<Session> signInAsFreshUser(LocalBackend backend) => signIn(backend, freshEmail());

/// A byte blob carrying a valid JPEG magic-number prefix (`FF D8 FF`), long
/// enough to pass [LocalBackend]'s signature check. Content past the prefix
/// is irrelevant — the backend validates the signature, not the codec.
Uint8List jpegBytes({int length = 32}) {
  final b = Uint8List(length);
  b[0] = 0xFF;
  b[1] = 0xD8;
  b[2] = 0xFF;
  return b;
}

ProcessedImage jpegImage({
  int width = 100,
  int height = 100,
  int byteLength = 32,
}) =>
    ProcessedImage(bytes: jpegBytes(length: byteLength), width: width, height: height);

/// Drafts, fills in the required fields, submits and (as admin) approves a
/// brand new story authored by [authorEmail]. Leaves the caller signed in as
/// admin. Returns the published story/revision id plus the author's user id.
Future<({String storyId, String revisionId, String authorId})> publishStory(
  LocalBackend backend, {
  required String authorEmail,
  String title = '故事標題',
  String body = '故事內容',
  String locationName = '測試地點',
  double lat = 10.0,
  double lng = 10.0,
  LocationPrecision precision = LocationPrecision.exact,
}) async {
  final author = await signIn(backend, authorEmail);
  final draft = await backend.createDraft();
  await backend.updateDraft(
    draft.id,
    title: title,
    body: body,
    locationName: locationName,
    lat: lat,
    lng: lng,
    precision: precision,
  );
  await backend.submitRevision(draft.id);
  await signInAsAdmin(backend);
  await backend.approveRevision(draft.id, '核准');
  return (storyId: draft.storyId, revisionId: draft.id, authorId: author.userId);
}

/// Matches a thrown [BackendException] with the given [code], ignoring
/// message text (per the brief: assert on code, not copy).
Matcher throwsBackendError(BackendErrorCode code) => throwsA(
      isA<BackendException>().having((e) => e.code, 'code', code),
    );
