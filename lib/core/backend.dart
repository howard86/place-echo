import 'dart:typed_data';

import 'package:flutter/painting.dart';

import 'models.dart';

/// Frozen capacity/validation limits (spec §02.8 初始容量假設, §03.6 圖片).
class Limits {
  static const int maxImagesPerRevision = 5;
  static const int maxImageLongEdge = 2048;
  static const int maxImageBytes = 3 * 1024 * 1024;
  static const int maxMapFeatures = 500;
  static const int minZoom = 3;
  static const int maxZoom = 20;

  /// Above this zoom the RPC returns individual pins, below it grid clusters.
  static const int pinZoomThreshold = 14;

  /// Largest viewport the map RPC will serve, in square degrees.
  static const double maxBoundsAreaDeg2 = 40.0;

  static const Set<String> acceptedUploadMime = {
    'image/jpeg',
    'image/png',
    'image/heic',
    'image/heif',
  };

  static const int titleMaxLength = 80;
  static const int bodyMaxLength = 4000;
  static const int eraMaxLength = 40;
  static const int locationNameMaxLength = 80;
}

/// Every rejection the backend can produce. UI maps these to 繁體中文 copy;
/// the codes are what tests assert on.
enum BackendErrorCode {
  notAuthenticated,
  notAuthorized,
  suspended,
  notFound,
  invalidState,
  validation,
  tooManyImages,
  imageTooLarge,
  unsupportedMediaType,
  boundsTooLarge,
  invalidZoom,
  rateLimited,
}

class BackendException implements Exception {
  BackendException(this.code, this.message);

  final BackendErrorCode code;
  final String message;

  @override
  String toString() => 'BackendException(${code.name}): $message';
}

/// The authenticated caller, as the backend sees it.
class Session {
  const Session({required this.userId, required this.email, required this.role});

  final String userId;
  final String email;
  final UserRole role;

  bool get isAdmin => role == UserRole.admin;
}

class MapBounds {
  const MapBounds({
    required this.south,
    required this.west,
    required this.north,
    required this.east,
  });

  final double south;
  final double west;
  final double north;
  final double east;

  double get areaDeg2 => (north - south).abs() * (east - west).abs();

  bool contains(double lat, double lng) =>
      lat >= south && lat <= north && lng >= west && lng <= east;
}

/// Result of normalising a picked photo before upload (spec §03.6).
class ProcessedImage {
  const ProcessedImage({
    required this.bytes,
    required this.width,
    required this.height,
    this.mimeType = 'image/jpeg',
  });

  final Uint8List bytes;
  final int width;
  final int height;
  final String mimeType;
}

/// The whole server surface. Mirrors the Supabase RPC set so the Postgres
/// implementation is a drop-in: every method here is a security boundary and
/// re-checks role, ownership, suspension and state. The UI is never one.
abstract class Backend {
  Session? get currentSession;

  // --- auth ---------------------------------------------------------------
  /// Returns the OTP code. A real deployment mails it; see [LocalBackend].
  Future<String> requestOtp(String email);
  Future<Session> verifyOtp(String email, String code);
  Future<void> signOut();
  Future<Profile> myProfile();
  Future<void> updateDisplayName(String displayName);

  // --- public read (guest allowed) ---------------------------------------
  Future<List<MapFeature>> queryMapFeatures(MapBounds bounds, int zoom);
  Future<PublicStory> getPublicStory(String storyId);

  // --- authoring ----------------------------------------------------------
  Future<List<MyStoryEntry>> listMyStories();
  Future<StoryRevision> getRevision(String revisionId);

  /// Creates a brand new story with revision 1 in `draft`.
  Future<StoryRevision> createDraft();

  /// Starts a new draft revision on an already-published story. The published
  /// revision stays public until the new one is approved (spec §01 P0-1).
  Future<StoryRevision> createRevisionForStory(String storyId);

  Future<StoryRevision> updateDraft(
    String revisionId, {
    String? title,
    String? body,
    String? eraText,
    String? locationName,
    double? lat,
    double? lng,
    LocationPrecision? precision,
  });

  Future<void> deleteDraft(String revisionId);

  Future<List<StoryImage>> listImages(String revisionId);
  Future<StoryImage> addImage(String revisionId, ProcessedImage image);
  Future<void> removeImage(String imageId);

  /// draft -> pending. Rejected for suspended users and incomplete drafts.
  Future<void> submitRevision(String revisionId);

  // --- moderation (admin only) -------------------------------------------
  Future<List<ModerationItem>> listModerationQueue({ModerationStatus? status});
  Future<void> approveRevision(String revisionId, String reason);
  Future<void> rejectRevision(String revisionId, String reason);
  Future<void> suspendStory(String storyId, String reason);
  Future<void> restoreStory(String storyId, String reason);
  Future<void> softDeleteStory(String storyId, String reason);

  Future<List<ContentReport>> listReports({ReportStatus? status});
  Future<void> resolveReport(String reportId, String note);
  Future<void> dismissReport(String reportId, String note);

  Future<List<Profile>> listAuthors();
  Future<void> suspendUser(String userId, String reason);
  Future<void> restoreUser(String userId, String reason);

  Future<List<ModerationAction>> listModerationActions();

  // --- reports / blocks / account ----------------------------------------
  Future<void> reportStory(String storyId, ReportReason reason, String detail);
  Future<void> blockUser(String userId);
  Future<void> unblockUser(String userId);
  Future<Set<String>> listBlockedUserIds();
  Future<AccountDeletionRequest> requestAccountDeletion();
  Future<AccountDeletionRequest?> myDeletionRequest();

  /// Image provider for a stored image, for rendering. `FileImage` on native
  /// platforms; `MemoryImage` on web, which has no filesystem to read from.
  ImageProvider imageFor(String storagePath);
}
