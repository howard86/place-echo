import 'dart:math';

/// Domain model for the 地方記憶地圖 MVP.
///
/// Mirrors the Supabase schema in `supabase/migrations/` one-for-one so the
/// local backend and a future Postgres/PostGIS backend share a contract.

String newId() {
  final r = Random.secure();
  final bytes = List<int>.generate(16, (_) => r.nextInt(256));
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

enum UserRole { user, admin }

enum LifecycleStatus { active, suspended, deleted }

enum ModerationStatus { draft, pending, approved, rejected }

enum LocationPrecision { exact, approximate, district }

enum ImageStatus { staging, published }

enum ReportReason { spam, copyright, privacy, inappropriate, other }

enum ReportStatus { open, resolved, dismissed }

enum DeletionStatus { pending, processed }

T _enumOf<T extends Enum>(List<T> values, String? name, T fallback) =>
    values.firstWhere((v) => v.name == name, orElse: () => fallback);

class Profile {
  Profile({
    required this.id,
    required this.email,
    required this.displayName,
    this.role = UserRole.user,
    this.suspended = false,
    this.suspendedReason,
    this.deletedAt,
  });

  final String id;
  final String email;
  String displayName;
  UserRole role;
  bool suspended;
  String? suspendedReason;
  DateTime? deletedAt;

  bool get isAdmin => role == UserRole.admin;

  Map<String, dynamic> toJson() => {
        'id': id,
        'email': email,
        'display_name': displayName,
        'role': role.name,
        'suspended': suspended,
        'suspended_reason': suspendedReason,
        'deleted_at': deletedAt?.toIso8601String(),
      };

  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
        id: j['id'] as String,
        email: j['email'] as String,
        displayName: j['display_name'] as String,
        role: _enumOf(UserRole.values, j['role'] as String?, UserRole.user),
        suspended: j['suspended'] as bool? ?? false,
        suspendedReason: j['suspended_reason'] as String?,
        deletedAt: DateTime.tryParse(j['deleted_at'] as String? ?? ''),
      );
}

class Story {
  Story({
    required this.id,
    required this.authorId,
    required this.createdAt,
    this.lifecycleStatus = LifecycleStatus.active,
    this.currentPublishedRevisionId,
    this.pendingRevisionId,
    this.deletedAt,
    this.suspendedReason,
  });

  final String id;
  final String authorId;
  final DateTime createdAt;
  LifecycleStatus lifecycleStatus;
  String? currentPublishedRevisionId;
  String? pendingRevisionId;
  DateTime? deletedAt;
  String? suspendedReason;

  /// A story is visible to guests only while active with a published revision.
  bool get isPubliclyVisible =>
      lifecycleStatus == LifecycleStatus.active &&
      currentPublishedRevisionId != null;

  Map<String, dynamic> toJson() => {
        'id': id,
        'author_id': authorId,
        'created_at': createdAt.toIso8601String(),
        'lifecycle_status': lifecycleStatus.name,
        'current_published_revision_id': currentPublishedRevisionId,
        'pending_revision_id': pendingRevisionId,
        'deleted_at': deletedAt?.toIso8601String(),
        'suspended_reason': suspendedReason,
      };

  factory Story.fromJson(Map<String, dynamic> j) => Story(
        id: j['id'] as String,
        authorId: j['author_id'] as String,
        createdAt: DateTime.parse(j['created_at'] as String),
        lifecycleStatus: _enumOf(LifecycleStatus.values,
            j['lifecycle_status'] as String?, LifecycleStatus.active),
        currentPublishedRevisionId: j['current_published_revision_id'] as String?,
        pendingRevisionId: j['pending_revision_id'] as String?,
        deletedAt: DateTime.tryParse(j['deleted_at'] as String? ?? ''),
        suspendedReason: j['suspended_reason'] as String?,
      );
}

class StoryRevision {
  StoryRevision({
    required this.id,
    required this.storyId,
    required this.revisionNo,
    required this.createdBy,
    required this.createdAt,
    this.title = '',
    this.body = '',
    this.eraText = '',
    this.locationName = '',
    this.exactLat,
    this.exactLng,
    this.publicLat,
    this.publicLng,
    this.locationPrecision = LocationPrecision.approximate,
    this.moderationStatus = ModerationStatus.draft,
    this.moderationNote,
    this.submittedAt,
    this.eraStartYear,
  });

  final String id;
  final String storyId;
  final int revisionNo;
  final String createdBy;
  final DateTime createdAt;
  String title;
  String body;
  String eraText;
  String locationName;
  double? exactLat;
  double? exactLng;
  double? publicLat;
  double? publicLng;
  LocationPrecision locationPrecision;
  ModerationStatus moderationStatus;
  String? moderationNote;
  DateTime? submittedAt;

  /// First year of [eraText], for the wall's decade filter (spec §6.3). Null
  /// when the author's free text carries no parseable year — such a story is
  /// absent from every decade filter but still appears under 全部年代.
  /// [eraText] stays the only thing ever displayed.
  int? eraStartYear;

  bool get isEditable => moderationStatus == ModerationStatus.draft;

  Map<String, dynamic> toJson() => {
        'id': id,
        'story_id': storyId,
        'revision_no': revisionNo,
        'created_by': createdBy,
        'created_at': createdAt.toIso8601String(),
        'title': title,
        'body': body,
        'era_text': eraText,
        'location_name': locationName,
        'exact_lat': exactLat,
        'exact_lng': exactLng,
        'public_lat': publicLat,
        'public_lng': publicLng,
        'location_precision': locationPrecision.name,
        'moderation_status': moderationStatus.name,
        'moderation_note': moderationNote,
        'submitted_at': submittedAt?.toIso8601String(),
        'era_start_year': eraStartYear,
      };

  factory StoryRevision.fromJson(Map<String, dynamic> j) => StoryRevision(
        id: j['id'] as String,
        storyId: j['story_id'] as String,
        revisionNo: j['revision_no'] as int,
        createdBy: j['created_by'] as String,
        createdAt: DateTime.parse(j['created_at'] as String),
        title: j['title'] as String? ?? '',
        body: j['body'] as String? ?? '',
        eraText: j['era_text'] as String? ?? '',
        locationName: j['location_name'] as String? ?? '',
        exactLat: (j['exact_lat'] as num?)?.toDouble(),
        exactLng: (j['exact_lng'] as num?)?.toDouble(),
        publicLat: (j['public_lat'] as num?)?.toDouble(),
        publicLng: (j['public_lng'] as num?)?.toDouble(),
        locationPrecision: _enumOf(LocationPrecision.values,
            j['location_precision'] as String?, LocationPrecision.approximate),
        moderationStatus: _enumOf(ModerationStatus.values,
            j['moderation_status'] as String?, ModerationStatus.draft),
        moderationNote: j['moderation_note'] as String?,
        submittedAt: DateTime.tryParse(j['submitted_at'] as String? ?? ''),
        // Absent in stores written before spec §6.3 — decodes to null, which
        // is exactly「年代未填」.
        eraStartYear: (j['era_start_year'] as num?)?.toInt(),
      );
}

class StoryImage {
  StoryImage({
    required this.id,
    required this.revisionId,
    required this.storagePath,
    required this.sortOrder,
    required this.mimeType,
    required this.byteSize,
    required this.width,
    required this.height,
    this.processingStatus = ImageStatus.staging,
    this.thumbPath,
  });

  final String id;
  final String revisionId;
  final String storagePath;

  /// 480px-long-edge derivative written beside [storagePath] (spec §6.4 a),
  /// so a 30-tile wall never pulls 30 full-size JPEGs. Null for rows written
  /// before this existed; callers fall back to [storagePath].
  final String? thumbPath;
  int sortOrder;
  final String mimeType;
  final int byteSize;
  final int width;
  final int height;
  ImageStatus processingStatus;

  Map<String, dynamic> toJson() => {
        'id': id,
        'revision_id': revisionId,
        'storage_path': storagePath,
        'sort_order': sortOrder,
        'mime_type': mimeType,
        'byte_size': byteSize,
        'width': width,
        'height': height,
        'processing_status': processingStatus.name,
        'thumb_path': thumbPath,
      };

  factory StoryImage.fromJson(Map<String, dynamic> j) => StoryImage(
        id: j['id'] as String,
        revisionId: j['revision_id'] as String,
        storagePath: j['storage_path'] as String,
        sortOrder: j['sort_order'] as int,
        mimeType: j['mime_type'] as String,
        byteSize: j['byte_size'] as int,
        width: j['width'] as int,
        height: j['height'] as int,
        processingStatus: _enumOf(
            ImageStatus.values, j['processing_status'] as String?, ImageStatus.staging),
        thumbPath: j['thumb_path'] as String?,
      );
}

class ContentReport {
  ContentReport({
    required this.id,
    required this.storyId,
    required this.reporterId,
    required this.reason,
    required this.createdAt,
    this.detail = '',
    this.status = ReportStatus.open,
    this.handledBy,
    this.handledAt,
    this.resolutionNote,
  });

  final String id;
  final String storyId;
  final String reporterId;
  final ReportReason reason;
  final DateTime createdAt;
  String detail;
  ReportStatus status;
  String? handledBy;
  DateTime? handledAt;
  String? resolutionNote;

  Map<String, dynamic> toJson() => {
        'id': id,
        'story_id': storyId,
        'reporter_id': reporterId,
        'reason': reason.name,
        'created_at': createdAt.toIso8601String(),
        'detail': detail,
        'status': status.name,
        'handled_by': handledBy,
        'handled_at': handledAt?.toIso8601String(),
        'resolution_note': resolutionNote,
      };

  factory ContentReport.fromJson(Map<String, dynamic> j) => ContentReport(
        id: j['id'] as String,
        storyId: j['story_id'] as String,
        reporterId: j['reporter_id'] as String,
        reason: _enumOf(
            ReportReason.values, j['reason'] as String?, ReportReason.other),
        createdAt: DateTime.parse(j['created_at'] as String),
        detail: j['detail'] as String? ?? '',
        status: _enumOf(
            ReportStatus.values, j['status'] as String?, ReportStatus.open),
        handledBy: j['handled_by'] as String?,
        handledAt: DateTime.tryParse(j['handled_at'] as String? ?? ''),
        resolutionNote: j['resolution_note'] as String?,
      );
}

class ModerationAction {
  ModerationAction({
    required this.id,
    required this.actorId,
    required this.action,
    required this.targetType,
    required this.targetId,
    required this.createdAt,
    this.reason = '',
  });

  final String id;
  final String actorId;
  final String action;
  final String targetType;
  final String targetId;
  final DateTime createdAt;
  final String reason;

  Map<String, dynamic> toJson() => {
        'id': id,
        'actor_id': actorId,
        'action': action,
        'target_type': targetType,
        'target_id': targetId,
        'created_at': createdAt.toIso8601String(),
        'reason': reason,
      };

  factory ModerationAction.fromJson(Map<String, dynamic> j) => ModerationAction(
        id: j['id'] as String,
        actorId: j['actor_id'] as String,
        action: j['action'] as String,
        targetType: j['target_type'] as String,
        targetId: j['target_id'] as String,
        createdAt: DateTime.parse(j['created_at'] as String),
        reason: j['reason'] as String? ?? '',
      );
}

class AccountDeletionRequest {
  AccountDeletionRequest({
    required this.id,
    required this.userId,
    required this.requestedAt,
    this.status = DeletionStatus.pending,
    this.processedAt,
  });

  final String id;
  final String userId;
  final DateTime requestedAt;
  DeletionStatus status;
  DateTime? processedAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'user_id': userId,
        'requested_at': requestedAt.toIso8601String(),
        'status': status.name,
        'processed_at': processedAt?.toIso8601String(),
      };

  factory AccountDeletionRequest.fromJson(Map<String, dynamic> j) =>
      AccountDeletionRequest(
        id: j['id'] as String,
        userId: j['user_id'] as String,
        requestedAt: DateTime.parse(j['requested_at'] as String),
        status: _enumOf(DeletionStatus.values, j['status'] as String?,
            DeletionStatus.pending),
        processedAt: DateTime.tryParse(j['processed_at'] as String? ?? ''),
      );
}

// ---------------------------------------------------------------------------
// Read models returned by the map / detail RPCs. These deliberately carry no
// exact location, no moderation note and no unpublished text.
// ---------------------------------------------------------------------------

enum MapFeatureType { cluster, story }

class MapFeature {
  const MapFeature({
    required this.featureType,
    required this.latitude,
    required this.longitude,
    this.count = 1,
    this.storyId,
    this.title,
    this.thumbnailPath,
  });

  final MapFeatureType featureType;
  final double latitude;
  final double longitude;
  final int count;
  final String? storyId;
  final String? title;
  final String? thumbnailPath;

  bool get isCluster => featureType == MapFeatureType.cluster;
}

/// The public coordinate for an exact one, at the given precision
/// (spec §03.5 位置隱私).
///
/// Fixed-grid snapping, never per-load jitter, so a blurred pin is stable
/// across reloads and clusters cleanly. This is the single implementation:
/// the backend calls it before persisting `publicLat`/`publicLng`, and the
/// 選擇地點 page calls it to show the exact→public comparison. Never
/// re-derive this maths anywhere else — a second copy that drifts is a
/// privacy leak, not a rendering bug.
(double, double) blurLocation(double lat, double lng, LocationPrecision p) {
  switch (p) {
    case LocationPrecision.exact:
      return (lat, lng);
    case LocationPrecision.approximate:
      return _snap(lat, lng, 0.003); // ~300 m grid centre
    case LocationPrecision.district:
      return _snap(lat, lng, 0.02); // ~2 km grid centre
  }
}

(double, double) _snap(double lat, double lng, double cell) => (
      ((lat / cell).floor() + 0.5) * cell,
      ((lng / cell).floor() + 0.5) * cell,
    );

/// One tile of the 記憶牆 (spec §6.2). A public projection at the same trust
/// level as [MapFeature]: no exact location, no moderation note, no
/// unpublished text.
class WallItem {
  const WallItem({
    required this.storyId,
    required this.title,
    required this.locationName,
    required this.authorName,
    this.eraText,
    this.thumbnailPath,
    this.eraStartYear,
    required this.cursor,
  });

  final String storyId;
  final String title;
  final String locationName;
  final String authorName;
  final String? eraText;
  final String? thumbnailPath;
  final int? eraStartYear;

  /// Opaque paging token for this row; pass the last row's value back as
  /// `listWall(cursor:)`. Format `"<iso8601>|<storyId>"`.
  final String cursor;

  /// Stable tile height (spec §2 WallTile): no photo -> 字牌 tile, 120 high.
  bool get isPlaque => thumbnailPath == null;
}

/// First 4-digit year in free-text era copy, or null when there is none
/// (spec §6.3):「1970 年代」-> 1970,「1975 年」-> 1975,「民國六十年」-> null.
///
/// Same expression as the SQL backfill in
/// `supabase/migrations/0006_era_start_year.sql`, deliberately — the two must
/// agree on every string a user can type.
int? parseEraStartYear(String eraText) {
  final m = RegExp(r'1[89]\d{2}|20\d{2}').firstMatch(eraText);
  return m == null ? null : int.parse(m.group(0)!);
}

/// Public projection of a story: published revision only.
class PublicStory {
  const PublicStory({
    required this.storyId,
    required this.authorId,
    required this.authorName,
    required this.revision,
    required this.imagePaths,
  });

  final String storyId;
  final String authorId;
  final String authorName;
  final StoryRevision revision;
  final List<String> imagePaths;
}

/// One row of 我的投稿: the story plus the revision the author is looking at.
class MyStoryEntry {
  const MyStoryEntry({
    required this.story,
    required this.latestRevision,
    required this.publishedRevision,
    required this.imagePaths,
  });

  final Story story;
  final StoryRevision latestRevision;
  final StoryRevision? publishedRevision;
  final List<String> imagePaths;

  /// Status shown in 我的投稿, per spec §4「我的投稿」.
  String get statusLabel {
    if (story.lifecycleStatus == LifecycleStatus.deleted) return '已刪除';
    if (story.lifecycleStatus == LifecycleStatus.suspended) return '已下架';
    switch (latestRevision.moderationStatus) {
      case ModerationStatus.draft:
        return '草稿';
      case ModerationStatus.pending:
        return publishedRevision != null ? '已發布（新版待審）' : '待審';
      case ModerationStatus.approved:
        return '已發布';
      case ModerationStatus.rejected:
        return publishedRevision != null ? '已發布（新版遭拒）' : '已拒絕';
    }
  }
}

/// A pending revision plus the context an admin needs to judge it.
class ModerationItem {
  const ModerationItem({
    required this.story,
    required this.revision,
    required this.authorName,
    required this.authorSuspended,
    required this.imagePaths,
    required this.isUpdateToPublished,
  });

  final Story story;
  final StoryRevision revision;
  final String authorName;
  final bool authorSuspended;
  final List<String> imagePaths;
  final bool isUpdateToPublished;
}
