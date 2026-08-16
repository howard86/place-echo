import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';

import 'backend.dart';
import 'models.dart';

/// On-device implementation of [Backend].
///
/// It exists so the app can be run and accepted end-to-end without a live
/// Supabase project. Crucially it is written as a *server*: every mutation
/// re-derives the caller, re-checks role/ownership/suspension/state and writes
/// an audit row. The equivalent Postgres RLS policies and RPCs live in
/// `supabase/migrations/` and are asserted by the same acceptance list.
///
/// ponytail: whole dataset in memory, linear scans, one JSON file. Map reads
/// stay fast to the 5,000-story UAT ceiling in spec §02.8, but every mutation
/// rewrites the entire file, so bulk writes are O(n²) — measurable when the
/// acceptance suite seeds hundreds of stories, irrelevant at real per-user
/// authoring rates. Swap in the Postgres backend rather than optimising this.
class LocalBackend implements Backend {
  LocalBackend._(this._store);

  final _LocalStore _store;

  final Map<String, Profile> _profiles = {};
  final Map<String, Story> _stories = {};
  final Map<String, StoryRevision> _revisions = {};
  final Map<String, StoryImage> _images = {};
  final Map<String, ContentReport> _reports = {};
  final Map<String, AccountDeletionRequest> _deletions = {};
  final List<ModerationAction> _actions = [];
  final Set<String> _blocks = {}; // "blockerId|blockedId"
  // "userId|storyId", insertion-ordered so 收藏 lists newest first.
  final Set<String> _bookmarks = {};

  final Map<String, _PendingOtp> _otps = {};
  Session? _session;

  static const _seedAdminEmail = 'admin@example.com';
  static const _seedUserEmail = 'user@example.com';

  @override
  Session? get currentSession => _session;

  /// On web there is no filesystem, so the store is in-memory and reseeded
  /// on every load — see [_WebStore] and `docs/KNOWN_LIMITATIONS.md`.
  static Future<LocalBackend> open({Directory? root}) async {
    final store = kIsWeb ? _WebStore() : await _NativeStore.open(root);
    final backend = LocalBackend._(store);
    await backend._load();
    return backend;
  }

  // -------------------------------------------------------------------------
  // persistence
  // -------------------------------------------------------------------------

  Future<void> _load() async {
    final raw = await _store.readData();
    if (raw == null) {
      _seed();
      await _save();
      return;
    }
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      for (final e in (j['profiles'] as List? ?? [])) {
        final p = Profile.fromJson(e as Map<String, dynamic>);
        _profiles[p.id] = p;
      }
      for (final e in (j['stories'] as List? ?? [])) {
        final s = Story.fromJson(e as Map<String, dynamic>);
        _stories[s.id] = s;
      }
      for (final e in (j['revisions'] as List? ?? [])) {
        final r = StoryRevision.fromJson(e as Map<String, dynamic>);
        _revisions[r.id] = r;
      }
      for (final e in (j['images'] as List? ?? [])) {
        final i = StoryImage.fromJson(e as Map<String, dynamic>);
        _images[i.id] = i;
      }
      for (final e in (j['reports'] as List? ?? [])) {
        final r = ContentReport.fromJson(e as Map<String, dynamic>);
        _reports[r.id] = r;
      }
      for (final e in (j['deletions'] as List? ?? [])) {
        final d = AccountDeletionRequest.fromJson(e as Map<String, dynamic>);
        _deletions[d.id] = d;
      }
      for (final e in (j['actions'] as List? ?? [])) {
        _actions.add(ModerationAction.fromJson(e as Map<String, dynamic>));
      }
      _blocks.addAll((j['blocks'] as List? ?? []).cast<String>());
      _bookmarks.addAll((j['bookmarks'] as List? ?? []).cast<String>());
    } on Object {
      // Corrupt store: start clean rather than wedging the app.
      _profiles.clear();
      _seed();
      await _save();
    }
    if (_profiles.isEmpty) {
      _seed();
      await _save();
    }
  }

  Future<void> _save() async {
    await _store.writeData(jsonEncode({
      'profiles': _profiles.values.map((e) => e.toJson()).toList(),
      'stories': _stories.values.map((e) => e.toJson()).toList(),
      'revisions': _revisions.values.map((e) => e.toJson()).toList(),
      'images': _images.values.map((e) => e.toJson()).toList(),
      'reports': _reports.values.map((e) => e.toJson()).toList(),
      'deletions': _deletions.values.map((e) => e.toJson()).toList(),
      'actions': _actions.map((e) => e.toJson()).toList(),
      'blocks': _blocks.toList(),
      'bookmarks': _bookmarks.toList(),
    }));
  }

  // -------------------------------------------------------------------------
  // guards
  // -------------------------------------------------------------------------

  Session _requireSession() {
    final s = _session;
    if (s == null) {
      throw BackendException(BackendErrorCode.notAuthenticated, '請先登入。');
    }
    return s;
  }

  Profile _requireActiveProfile() {
    final p = _profiles[_requireSession().userId];
    if (p == null || p.deletedAt != null) {
      throw BackendException(BackendErrorCode.notAuthenticated, '帳號不存在。');
    }
    if (p.suspended) {
      throw BackendException(
          BackendErrorCode.suspended, '此帳號已被停權：${p.suspendedReason ?? ''}');
    }
    return p;
  }

  Profile _requireAdmin() {
    final p = _profiles[_requireSession().userId];
    if (p == null || !p.isAdmin || p.suspended || p.deletedAt != null) {
      throw BackendException(BackendErrorCode.notAuthorized, '需要管理員權限。');
    }
    return p;
  }

  StoryRevision _requireOwnRevision(String revisionId, {bool editable = false}) {
    final me = _requireActiveProfile();
    final rev = _revisions[revisionId];
    if (rev == null) {
      throw BackendException(BackendErrorCode.notFound, '找不到版本。');
    }
    if (rev.createdBy != me.id) {
      throw BackendException(BackendErrorCode.notAuthorized, '只能修改自己的投稿。');
    }
    if (editable && !rev.isEditable) {
      throw BackendException(
          BackendErrorCode.invalidState, '已送審的版本不可修改。');
    }
    return rev;
  }

  void _audit(String actorId, String action, String targetType, String targetId,
      String reason) {
    _actions.add(ModerationAction(
      id: newId(),
      actorId: actorId,
      action: action,
      targetType: targetType,
      targetId: targetId,
      createdAt: DateTime.now(),
      reason: reason,
    ));
  }

  // -------------------------------------------------------------------------
  // auth — Email OTP
  // -------------------------------------------------------------------------

  @override
  Future<String> requestOtp(String email) async {
    final normalized = email.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(normalized)) {
      throw BackendException(BackendErrorCode.validation, '請輸入有效的 Email。');
    }
    final existing = _otps[normalized];
    if (existing != null &&
        DateTime.now().difference(existing.issuedAt) < const Duration(seconds: 20)) {
      throw BackendException(BackendErrorCode.rateLimited, '請稍候再重新索取驗證碼。');
    }
    final code = (Random.secure().nextInt(900000) + 100000).toString();
    _otps[normalized] = _PendingOtp(code, DateTime.now());
    // ponytail: no SMTP account is in scope (spec §01 P0-4), so the code is
    // returned to the caller and shown in-app. Swap for Supabase Auth
    // `signInWithOtp` + the client's SMTP and this return value is discarded.
    return code;
  }

  @override
  Future<Session> verifyOtp(String email, String code) async {
    final normalized = email.trim().toLowerCase();
    final pending = _otps[normalized];
    if (pending == null ||
        DateTime.now().difference(pending.issuedAt) > const Duration(minutes: 10)) {
      throw BackendException(BackendErrorCode.validation, '驗證碼已失效，請重新索取。');
    }
    if (pending.code != code.trim()) {
      throw BackendException(BackendErrorCode.validation, '驗證碼不正確。');
    }
    _otps.remove(normalized);

    var profile = _profiles.values
        .where((p) => p.email == normalized && p.deletedAt == null)
        .firstOrNull;
    profile ??= () {
      final p = Profile(
        id: newId(),
        email: normalized,
        displayName: normalized.split('@').first,
        role: normalized == _seedAdminEmail ? UserRole.admin : UserRole.user,
      );
      _profiles[p.id] = p;
      return p;
    }();

    _session = Session(userId: profile.id, email: profile.email, role: profile.role);
    await _save();
    return _session!;
  }

  @override
  Future<void> signOut() async {
    _session = null;
  }

  @override
  Future<Profile> myProfile() async {
    final s = _requireSession();
    final p = _profiles[s.userId];
    if (p == null) {
      throw BackendException(BackendErrorCode.notFound, '帳號不存在。');
    }
    return p;
  }

  @override
  Future<void> updateDisplayName(String displayName) async {
    final me = _requireActiveProfile();
    final name = displayName.trim();
    if (name.isEmpty || name.length > 40) {
      throw BackendException(BackendErrorCode.validation, '顯示名稱需為 1–40 字。');
    }
    me.displayName = name;
    await _save();
  }

  // -------------------------------------------------------------------------
  // public read
  // -------------------------------------------------------------------------

  /// Published stories the caller is allowed to see, with blocks applied.
  List<_Pin> _visiblePins() {
    final blocked = _session == null ? const <String>{} : _blockedBy(_session!.userId);
    final out = <_Pin>[];
    for (final story in _stories.values) {
      if (!story.isPubliclyVisible) continue;
      if (blocked.contains(story.authorId)) continue;
      final author = _profiles[story.authorId];
      if (author == null || author.deletedAt != null) continue;
      final rev = _revisions[story.currentPublishedRevisionId!];
      if (rev == null || rev.publicLat == null || rev.publicLng == null) continue;
      out.add(_Pin(story, rev));
    }
    return out;
  }

  Set<String> _blockedBy(String userId) => _blocks
      .where((k) => k.startsWith('$userId|'))
      .map((k) => k.split('|')[1])
      .toSet();

  @override
  Future<List<MapFeature>> queryMapFeatures(MapBounds bounds, int zoom) async {
    if (zoom < Limits.minZoom || zoom > Limits.maxZoom) {
      throw BackendException(BackendErrorCode.invalidZoom, '不支援的縮放層級。');
    }
    if (bounds.north <= bounds.south ||
        bounds.north > 90 ||
        bounds.south < -90 ||
        bounds.east < bounds.west) {
      throw BackendException(BackendErrorCode.validation, '不合法的地圖範圍。');
    }
    if (bounds.areaDeg2 > Limits.maxBoundsAreaDeg2) {
      throw BackendException(BackendErrorCode.boundsTooLarge, '地圖範圍過大，請放大後再查詢。');
    }

    final inView = _visiblePins()
        .where((p) => bounds.contains(p.rev.publicLat!, p.rev.publicLng!))
        .toList();

    // High zoom returns individual pins — but only while they fit under the cap.
    // Over the cap we aggregate instead of truncating, so cluster counts stay
    // truthful (spec §01 P0-7, §04「超量時不靜默截斷」).
    if (zoom >= Limits.pinZoomThreshold && inView.length <= Limits.maxMapFeatures) {
      return inView
          .map((p) => MapFeature(
                featureType: MapFeatureType.story,
                latitude: p.rev.publicLat!,
                longitude: p.rev.publicLng!,
                storyId: p.story.id,
                title: p.rev.title,
                thumbnailPath: _firstImagePath(p.rev.id),
              ))
          .toList();
    }
    return _cluster(inView, zoom);
  }

  List<MapFeature> _cluster(List<_Pin> pins, int zoom) {
    var cell = _cellSizeDeg(zoom);
    // Widen cells until the aggregate fits the feature cap. Counts stay exact.
    for (var guard = 0; guard < 24; guard++) {
      final buckets = <String, List<_Pin>>{};
      for (final p in pins) {
        final key = '${(p.rev.publicLat! / cell).floor()}:'
            '${(p.rev.publicLng! / cell).floor()}';
        buckets.putIfAbsent(key, () => []).add(p);
      }
      if (buckets.length <= Limits.maxMapFeatures || pins.isEmpty) {
        return buckets.values.map((members) {
          if (members.length == 1) {
            final p = members.first;
            return MapFeature(
              featureType: MapFeatureType.story,
              latitude: p.rev.publicLat!,
              longitude: p.rev.publicLng!,
              storyId: p.story.id,
              title: p.rev.title,
              thumbnailPath: _firstImagePath(p.rev.id),
            );
          }
          // Stable centroid — never random jitter, or pins dance between
          // loads and cluster membership flickers (spec §03.5).
          final lat = members.map((m) => m.rev.publicLat!).reduce((a, b) => a + b) /
              members.length;
          final lng = members.map((m) => m.rev.publicLng!).reduce((a, b) => a + b) /
              members.length;
          return MapFeature(
            featureType: MapFeatureType.cluster,
            latitude: lat,
            longitude: lng,
            count: members.length,
          );
        }).toList();
      }
      cell *= 2;
    }
    return const [];
  }

  static double _cellSizeDeg(int zoom) => 360.0 / (pow(2, zoom) * 4);

  /// Thumbnail for a grid tile / map preview: the 480px derivative when the
  /// image has one, the full-size path for rows predating it (spec §6.4).
  String? _firstImagePath(String revisionId) {
    final imgs = _publishedImages(revisionId);
    return imgs.isEmpty ? null : (imgs.first.thumbPath ?? imgs.first.storagePath);
  }

  List<StoryImage> _publishedImages(String revisionId) =>
      (_images.values.where((i) =>
              i.revisionId == revisionId && i.processingStatus == ImageStatus.published)
          .toList()
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)));

  List<StoryImage> _revisionImages(String revisionId) =>
      (_images.values.where((i) => i.revisionId == revisionId).toList()
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)));

  @override
  Future<PublicStory> getPublicStory(String storyId) async {
    final story = _stories[storyId];
    if (story == null || !story.isPubliclyVisible) {
      throw BackendException(BackendErrorCode.notFound, '找不到這篇故事，或它已不再公開。');
    }
    if (_session != null && _blockedBy(_session!.userId).contains(story.authorId)) {
      throw BackendException(BackendErrorCode.notFound, '找不到這篇故事。');
    }
    final author = _profiles[story.authorId];
    if (author == null || author.deletedAt != null) {
      throw BackendException(BackendErrorCode.notFound, '找不到這篇故事。');
    }
    final rev = _revisions[story.currentPublishedRevisionId!]!;
    return _publicStoryOf(_Pin(story, rev));
  }

  PublicStory _publicStoryOf(_Pin p) => PublicStory(
        storyId: p.story.id,
        authorId: p.story.authorId,
        authorName: _profiles[p.story.authorId]!.displayName,
        revision: p.rev,
        // Full-size paths: the story page shows one photo per screen, so the
        // 480px derivative would be visibly soft there.
        imagePaths: _publishedImages(p.rev.id).map((i) => i.storagePath).toList(),
      );

  // -------------------------------------------------------------------------
  // 記憶牆 (spec §6.2)
  // -------------------------------------------------------------------------

  /// [_visiblePins] filtered by decade, newest first. Shared by [listWall] and
  /// [randomStory] so the two can never disagree about what is on the wall.
  List<_Pin> _wallPins(int? decade) {
    final rows = _visiblePins().where((p) {
      if (decade == null) return true;
      final y = p.rev.eraStartYear;
      // 年代未填 rows appear under 全部年代 only (spec §5.2).
      return y != null && y >= decade && y < decade + 10;
    }).toList();
    rows.sort((a, b) => _wallCompare(a, b));
    return rows;
  }

  /// `submittedAt desc, storyId desc`. `submittedAt ?? createdAt` is the sort
  /// key so a row approved before submittedAt was recorded is never dropped.
  static DateTime _wallKey(_Pin p) => p.rev.submittedAt ?? p.rev.createdAt;

  static int _wallCompare(_Pin a, _Pin b) {
    final byTime = _wallKey(b).compareTo(_wallKey(a));
    return byTime != 0 ? byTime : b.story.id.compareTo(a.story.id);
  }

  static String _cursorOf(_Pin p) => '${_wallKey(p).toIso8601String()}|${p.story.id}';

  @override
  Future<List<WallItem>> listWall({
    int? decade,
    int limit = Limits.wallPageSize,
    String? cursor,
  }) async {
    if (limit < 1) {
      throw BackendException(BackendErrorCode.validation, '每頁筆數需大於 0。');
    }
    final capped = limit > Limits.maxMapFeatures ? Limits.maxMapFeatures : limit;

    var rows = _wallPins(decade);
    if (cursor != null) {
      final after = _parseCursor(cursor);
      // Strictly after the cursor row in the same ordering, so a page boundary
      // neither repeats nor skips a row even if rows share a timestamp.
      rows = rows
          .where((p) =>
              _wallKey(p).isBefore(after.$1) ||
              (_wallKey(p) == after.$1 && p.story.id.compareTo(after.$2) < 0))
          .toList();
    }

    return rows.take(capped).map((p) {
      final thumb = _firstImagePath(p.rev.id);
      return WallItem(
        storyId: p.story.id,
        title: p.rev.title,
        locationName: p.rev.locationName,
        authorName: _profiles[p.story.authorId]!.displayName,
        eraText: p.rev.eraText.isEmpty ? null : p.rev.eraText,
        thumbnailPath: thumb,
        eraStartYear: p.rev.eraStartYear,
        cursor: _cursorOf(p),
      );
    }).toList();
  }

  static (DateTime, String) _parseCursor(String cursor) {
    final sep = cursor.indexOf('|');
    final at = sep < 0 ? null : DateTime.tryParse(cursor.substring(0, sep));
    if (at == null) {
      throw BackendException(BackendErrorCode.validation, '不合法的分頁游標。');
    }
    return (at, cursor.substring(sep + 1));
  }

  @override
  Future<PublicStory?> randomStory({int? decade}) async {
    final rows = _wallPins(decade);
    if (rows.isEmpty) return null;
    return _publicStoryOf(rows[Random().nextInt(rows.length)]);
  }

  // -------------------------------------------------------------------------
  // 收藏 (spec §6.1) — private to the caller: no counts are exposed to anyone
  // else and nothing here writes an audit row.
  // -------------------------------------------------------------------------

  @override
  Future<void> toggleBookmark(String storyId) async {
    final me = _requireActiveProfile();
    // Bookmarking is a public-read action, so it must respect exactly what the
    // caller can read — including their own blocks.
    if (!_visiblePins().any((p) => p.story.id == storyId)) {
      throw BackendException(BackendErrorCode.notFound, '找不到這篇故事，或它已不再公開。');
    }
    final key = '${me.id}|$storyId';
    if (!_bookmarks.remove(key)) _bookmarks.add(key);
    await _save();
  }

  @override
  Future<Set<String>> listBookmarkIds() async {
    final s = _session;
    if (s == null) return {};
    return _bookmarkedBy(s.userId).toSet();
  }

  @override
  Future<List<PublicStory>> listBookmarks() async {
    final s = _session;
    if (s == null) return [];
    final byStory = {for (final p in _visiblePins()) p.story.id: p};
    // A suspended or deleted story stays in the table but drops out here.
    return _bookmarkedBy(s.userId)
        .reversed
        .where(byStory.containsKey)
        .map((id) => _publicStoryOf(byStory[id]!))
        .toList();
  }

  List<String> _bookmarkedBy(String userId) => _bookmarks
      .where((k) => k.startsWith('$userId|'))
      .map((k) => k.substring(userId.length + 1))
      .toList();

  // -------------------------------------------------------------------------
  // authoring
  // -------------------------------------------------------------------------

  @override
  Future<List<MyStoryEntry>> listMyStories() async {
    final me = _requireSession();
    final mine = _stories.values.where((s) => s.authorId == me.userId).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return mine.map((story) {
      final revs = _revisions.values.where((r) => r.storyId == story.id).toList()
        ..sort((a, b) => b.revisionNo.compareTo(a.revisionNo));
      final latest = revs.first;
      final published = story.currentPublishedRevisionId == null
          ? null
          : _revisions[story.currentPublishedRevisionId!];
      return MyStoryEntry(
        story: story,
        latestRevision: latest,
        publishedRevision: published,
        imagePaths: _revisionImages(latest.id).map((i) => i.storagePath).toList(),
      );
    }).toList();
  }

  @override
  Future<StoryRevision> getRevision(String revisionId) async {
    final me = _requireSession();
    final rev = _revisions[revisionId];
    if (rev == null) {
      throw BackendException(BackendErrorCode.notFound, '找不到版本。');
    }
    final isAdmin = _profiles[me.userId]?.isAdmin ?? false;
    // Non-authors may only reach a revision that is actually published.
    if (rev.createdBy != me.userId && !isAdmin) {
      final story = _stories[rev.storyId];
      if (story?.currentPublishedRevisionId != rev.id || !story!.isPubliclyVisible) {
        throw BackendException(BackendErrorCode.notAuthorized, '無權讀取此版本。');
      }
    }
    return rev;
  }

  @override
  Future<StoryRevision> createDraft() async {
    final me = _requireActiveProfile();
    final story = Story(id: newId(), authorId: me.id, createdAt: DateTime.now());
    final rev = StoryRevision(
      id: newId(),
      storyId: story.id,
      revisionNo: 1,
      createdBy: me.id,
      createdAt: DateTime.now(),
    );
    _stories[story.id] = story;
    _revisions[rev.id] = rev;
    await _save();
    return rev;
  }

  @override
  Future<StoryRevision> createRevisionForStory(String storyId) async {
    final me = _requireActiveProfile();
    final story = _stories[storyId];
    if (story == null || story.authorId != me.id) {
      throw BackendException(BackendErrorCode.notAuthorized, '只能修改自己的故事。');
    }
    if (story.lifecycleStatus != LifecycleStatus.active) {
      throw BackendException(BackendErrorCode.invalidState, '已下架或已刪除的故事無法修改。');
    }
    if (story.pendingRevisionId != null) {
      throw BackendException(BackendErrorCode.invalidState, '已有版本正在審核中。');
    }
    final revs = _revisions.values.where((r) => r.storyId == storyId).toList();
    final base = story.currentPublishedRevisionId != null
        ? _revisions[story.currentPublishedRevisionId!]!
        : (revs..sort((a, b) => b.revisionNo.compareTo(a.revisionNo))).first;
    final existingDraft = revs
        .where((r) => r.moderationStatus == ModerationStatus.draft)
        .firstOrNull;
    if (existingDraft != null) return existingDraft;

    final nextNo =
        revs.map((r) => r.revisionNo).reduce((a, b) => a > b ? a : b) + 1;
    final rev = StoryRevision(
      id: newId(),
      storyId: storyId,
      revisionNo: nextNo,
      createdBy: me.id,
      createdAt: DateTime.now(),
      title: base.title,
      body: base.body,
      eraText: base.eraText,
      locationName: base.locationName,
      exactLat: base.exactLat,
      exactLng: base.exactLng,
      publicLat: base.publicLat,
      publicLng: base.publicLng,
      locationPrecision: base.locationPrecision,
    );
    _revisions[rev.id] = rev;
    // Carry the previous images into the new draft as staging copies.
    for (final img in _publishedImages(base.id)) {
      final copy = StoryImage(
        id: newId(),
        revisionId: rev.id,
        storagePath: img.storagePath,
        thumbPath: img.thumbPath,
        sortOrder: img.sortOrder,
        mimeType: img.mimeType,
        byteSize: img.byteSize,
        width: img.width,
        height: img.height,
      );
      _images[copy.id] = copy;
    }
    await _save();
    return rev;
  }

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
  }) async {
    final rev = _requireOwnRevision(revisionId, editable: true);
    if (title != null) {
      if (title.length > Limits.titleMaxLength) {
        throw BackendException(
            BackendErrorCode.validation, '標題不可超過 ${Limits.titleMaxLength} 字。');
      }
      rev.title = title;
    }
    if (body != null) {
      if (body.length > Limits.bodyMaxLength) {
        throw BackendException(
            BackendErrorCode.validation, '內文不可超過 ${Limits.bodyMaxLength} 字。');
      }
      rev.body = body;
    }
    if (eraText != null) {
      if (eraText.length > Limits.eraMaxLength) {
        throw BackendException(
            BackendErrorCode.validation, '年代不可超過 ${Limits.eraMaxLength} 字。');
      }
      rev.eraText = eraText;
      // Writing 年代 re-derives the decade key, so「1970 年代」lands in the
      // 1970s filter with no extra call, and clearing the year out of the text
      // clears the key too. An explicit eraStartYear below still wins.
      rev.eraStartYear = parseEraStartYear(eraText);
    }
    if (eraStartYear != null) {
      if (eraStartYear < 1800 || eraStartYear > 2100) {
        throw BackendException(BackendErrorCode.validation, '不合法的年份。');
      }
      rev.eraStartYear = eraStartYear;
    }
    if (locationName != null) {
      if (locationName.length > Limits.locationNameMaxLength) {
        throw BackendException(BackendErrorCode.validation,
            '地點名稱不可超過 ${Limits.locationNameMaxLength} 字。');
      }
      rev.locationName = locationName;
    }
    if (lat != null && lng != null) {
      if (lat < -90 || lat > 90 || lng < -180 || lng > 180) {
        throw BackendException(BackendErrorCode.validation, '不合法的座標。');
      }
      rev.exactLat = lat;
      rev.exactLng = lng;
    }
    if (precision != null) rev.locationPrecision = precision;
    if (rev.exactLat != null && rev.exactLng != null) {
      final p = blurLocation(rev.exactLat!, rev.exactLng!, rev.locationPrecision);
      rev.publicLat = p.$1;
      rev.publicLng = p.$2;
    }
    await _save();
    return rev;
  }

  @override
  Future<void> deleteDraft(String revisionId) async {
    final rev = _requireOwnRevision(revisionId, editable: true);
    final story = _stories[rev.storyId]!;
    for (final img in _revisionImages(rev.id)) {
      _images.remove(img.id);
    }
    _revisions.remove(rev.id);
    if (story.pendingRevisionId == rev.id) story.pendingRevisionId = null;
    // A story with no revisions left never existed publicly — drop it.
    if (!_revisions.values.any((r) => r.storyId == story.id)) {
      _stories.remove(story.id);
    }
    await _save();
  }

  @override
  Future<List<StoryImage>> listImages(String revisionId) async {
    final me = _requireSession();
    final rev = _revisions[revisionId];
    if (rev == null) {
      throw BackendException(BackendErrorCode.notFound, '找不到版本。');
    }
    final isAdmin = _profiles[me.userId]?.isAdmin ?? false;
    if (rev.createdBy != me.userId && !isAdmin) {
      throw BackendException(BackendErrorCode.notAuthorized, '無權讀取圖片。');
    }
    return _revisionImages(revisionId);
  }

  @override
  Future<StoryImage> addImage(String revisionId, ProcessedImage image) async {
    final me = _requireActiveProfile();
    final rev = _requireOwnRevision(revisionId, editable: true);

    if (!Limits.acceptedUploadMime.contains(image.mimeType) &&
        image.mimeType != 'image/jpeg') {
      throw BackendException(
          BackendErrorCode.unsupportedMediaType, '不支援的圖片格式。');
    }
    if (image.bytes.length > Limits.maxImageBytes) {
      throw BackendException(BackendErrorCode.imageTooLarge,
          '圖片超過 ${Limits.maxImageBytes ~/ (1024 * 1024)} MB 上限。');
    }
    if (max(image.width, image.height) > Limits.maxImageLongEdge) {
      throw BackendException(BackendErrorCode.validation,
          '圖片長邊超過 ${Limits.maxImageLongEdge} px。');
    }
    if (!_isJpegOrPng(image.bytes)) {
      throw BackendException(
          BackendErrorCode.unsupportedMediaType, '圖片檔案簽章不正確。');
    }
    final existing = _revisionImages(revisionId);
    if (existing.length >= Limits.maxImagesPerRevision) {
      throw BackendException(BackendErrorCode.tooManyImages,
          '每個版本最多 ${Limits.maxImagesPerRevision} 張圖片。');
    }

    final imageId = newId();
    // Non-overwritable, ownership-scoped path (spec §03.6).
    final storagePath = '${me.id}/${rev.storyId}/${rev.id}/$imageId.jpg';
    await _store.writeImage(storagePath, image.bytes);

    // The wall thumbnail lives beside the original, same ownership scope
    // (spec §6.4 a). Absent when the caller built the ProcessedImage by hand.
    String? thumbPath;
    final thumbBytes = image.thumbBytes;
    if (thumbBytes != null) {
      thumbPath = '${me.id}/${rev.storyId}/${rev.id}/${imageId}_thumb.jpg';
      await _store.writeImage(thumbPath, thumbBytes);
    }

    final record = StoryImage(
      id: imageId,
      revisionId: revisionId,
      storagePath: storagePath,
      thumbPath: thumbPath,
      sortOrder: existing.isEmpty ? 0 : existing.last.sortOrder + 1,
      mimeType: 'image/jpeg',
      byteSize: image.bytes.length,
      width: image.width,
      height: image.height,
    );
    _images[record.id] = record;
    await _save();
    return record;
  }

  static bool _isJpegOrPng(List<int> b) {
    if (b.length < 8) return false;
    final jpeg = b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;
    final png = b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47;
    return jpeg || png;
  }

  @override
  Future<void> removeImage(String imageId) async {
    final img = _images[imageId];
    if (img == null) {
      throw BackendException(BackendErrorCode.notFound, '找不到圖片。');
    }
    _requireOwnRevision(img.revisionId, editable: true);
    _images.remove(imageId);
    await _save();
  }

  @override
  Future<void> submitRevision(String revisionId) async {
    final me = _requireActiveProfile();
    final rev = _requireOwnRevision(revisionId, editable: true);
    final story = _stories[rev.storyId]!;
    if (story.lifecycleStatus != LifecycleStatus.active) {
      throw BackendException(BackendErrorCode.invalidState, '此故事無法送審。');
    }
    if (rev.title.trim().isEmpty) {
      throw BackendException(BackendErrorCode.validation, '請填寫標題。');
    }
    if (rev.body.trim().isEmpty) {
      throw BackendException(BackendErrorCode.validation, '請填寫內文。');
    }
    if (rev.publicLat == null || rev.publicLng == null) {
      throw BackendException(BackendErrorCode.validation, '請選擇故事地點。');
    }
    if (story.pendingRevisionId != null && story.pendingRevisionId != rev.id) {
      throw BackendException(BackendErrorCode.invalidState, '已有版本正在審核中。');
    }
    rev.moderationStatus = ModerationStatus.pending;
    rev.submittedAt = DateTime.now();
    rev.moderationNote = null;
    story.pendingRevisionId = rev.id;
    _audit(me.id, 'submit', 'revision', rev.id, '');
    await _save();
  }

  // -------------------------------------------------------------------------
  // moderation
  // -------------------------------------------------------------------------

  @override
  Future<List<ModerationItem>> listModerationQueue({ModerationStatus? status}) async {
    _requireAdmin();
    final wanted = status ?? ModerationStatus.pending;
    final revs = _revisions.values
        .where((r) => r.moderationStatus == wanted)
        .toList()
      ..sort((a, b) => (b.submittedAt ?? b.createdAt)
          .compareTo(a.submittedAt ?? a.createdAt));
    return revs.map((rev) {
      final story = _stories[rev.storyId]!;
      final author = _profiles[story.authorId];
      return ModerationItem(
        story: story,
        revision: rev,
        authorName: author?.displayName ?? '(未知)',
        authorSuspended: author?.suspended ?? false,
        imagePaths: _revisionImages(rev.id).map((i) => i.storagePath).toList(),
        isUpdateToPublished: story.currentPublishedRevisionId != null &&
            story.currentPublishedRevisionId != rev.id,
      );
    }).toList();
  }

  @override
  Future<void> approveRevision(String revisionId, String reason) async {
    final admin = _requireAdmin();
    final rev = _revisions[revisionId];
    if (rev == null) {
      throw BackendException(BackendErrorCode.notFound, '找不到版本。');
    }
    if (rev.moderationStatus != ModerationStatus.pending) {
      throw BackendException(BackendErrorCode.invalidState, '此版本目前不可核准。');
    }
    final story = _stories[rev.storyId]!;

    // Atomic swap: status, published pointer, image publication and audit all
    // land together — a rejected or half-applied approval must never leave the
    // old public version dangling (spec §03.2 發布語意).
    rev.moderationStatus = ModerationStatus.approved;
    rev.moderationNote = reason;
    story.currentPublishedRevisionId = rev.id;
    story.pendingRevisionId = null;
    for (final img in _revisionImages(rev.id)) {
      img.processingStatus = ImageStatus.published;
    }
    _audit(admin.id, 'approve', 'revision', rev.id, reason);
    await _save();
  }

  @override
  Future<void> rejectRevision(String revisionId, String reason) async {
    final admin = _requireAdmin();
    if (reason.trim().isEmpty) {
      throw BackendException(BackendErrorCode.validation, '拒絕時必須填寫理由。');
    }
    final rev = _revisions[revisionId];
    if (rev == null) {
      throw BackendException(BackendErrorCode.notFound, '找不到版本。');
    }
    if (rev.moderationStatus != ModerationStatus.pending) {
      throw BackendException(BackendErrorCode.invalidState, '此版本目前不可拒絕。');
    }
    final story = _stories[rev.storyId]!;
    rev.moderationStatus = ModerationStatus.rejected;
    rev.moderationNote = reason;
    story.pendingRevisionId = null;
    // currentPublishedRevisionId is deliberately untouched: rejecting a new
    // revision leaves the live version exactly as it was.
    _audit(admin.id, 'reject', 'revision', rev.id, reason);
    await _save();
  }

  @override
  Future<void> suspendStory(String storyId, String reason) async {
    final admin = _requireAdmin();
    if (reason.trim().isEmpty) {
      throw BackendException(BackendErrorCode.validation, '下架時必須填寫理由。');
    }
    final story = _stories[storyId];
    if (story == null || story.lifecycleStatus == LifecycleStatus.deleted) {
      throw BackendException(BackendErrorCode.notFound, '找不到故事。');
    }
    story.lifecycleStatus = LifecycleStatus.suspended;
    story.suspendedReason = reason;
    _audit(admin.id, 'suspend_story', 'story', storyId, reason);
    await _save();
  }

  @override
  Future<void> restoreStory(String storyId, String reason) async {
    final admin = _requireAdmin();
    final story = _stories[storyId];
    if (story == null || story.lifecycleStatus != LifecycleStatus.suspended) {
      throw BackendException(BackendErrorCode.invalidState, '此故事無法恢復。');
    }
    story.lifecycleStatus = LifecycleStatus.active;
    story.suspendedReason = null;
    _audit(admin.id, 'restore_story', 'story', storyId, reason);
    await _save();
  }

  @override
  Future<void> softDeleteStory(String storyId, String reason) async {
    final admin = _requireAdmin();
    if (reason.trim().isEmpty) {
      throw BackendException(BackendErrorCode.validation, '刪除時必須填寫理由。');
    }
    final story = _stories[storyId];
    if (story == null) {
      throw BackendException(BackendErrorCode.notFound, '找不到故事。');
    }
    story.lifecycleStatus = LifecycleStatus.deleted;
    story.deletedAt = DateTime.now();
    story.pendingRevisionId = null;
    _audit(admin.id, 'soft_delete_story', 'story', storyId, reason);
    await _save();
  }

  @override
  Future<List<ContentReport>> listReports({ReportStatus? status}) async {
    _requireAdmin();
    final rows = _reports.values
        .where((r) => status == null || r.status == status)
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return rows;
  }

  @override
  Future<void> resolveReport(String reportId, String note) async =>
      _closeReport(reportId, ReportStatus.resolved, note, 'resolve_report');

  @override
  Future<void> dismissReport(String reportId, String note) async =>
      _closeReport(reportId, ReportStatus.dismissed, note, 'dismiss_report');

  Future<void> _closeReport(
      String reportId, ReportStatus status, String note, String action) async {
    final admin = _requireAdmin();
    if (note.trim().isEmpty) {
      throw BackendException(BackendErrorCode.validation, '處理檢舉時必須填寫理由。');
    }
    final report = _reports[reportId];
    if (report == null) {
      throw BackendException(BackendErrorCode.notFound, '找不到檢舉。');
    }
    if (report.status != ReportStatus.open) {
      throw BackendException(BackendErrorCode.invalidState, '此檢舉已處理。');
    }
    report.status = status;
    report.handledBy = admin.id;
    report.handledAt = DateTime.now();
    report.resolutionNote = note;
    _audit(admin.id, action, 'report', reportId, note);
    await _save();
  }

  @override
  Future<List<Profile>> listAuthors() async {
    _requireAdmin();
    final rows = _profiles.values.where((p) => p.deletedAt == null).toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
    return rows;
  }

  @override
  Future<void> suspendUser(String userId, String reason) async {
    final admin = _requireAdmin();
    if (reason.trim().isEmpty) {
      throw BackendException(BackendErrorCode.validation, '停權時必須填寫理由。');
    }
    final target = _profiles[userId];
    if (target == null) {
      throw BackendException(BackendErrorCode.notFound, '找不到使用者。');
    }
    if (target.id == admin.id) {
      throw BackendException(BackendErrorCode.validation, '不可停權自己。');
    }
    target.suspended = true;
    target.suspendedReason = reason;
    _audit(admin.id, 'suspend_user', 'user', userId, reason);
    await _save();
  }

  @override
  Future<void> restoreUser(String userId, String reason) async {
    final admin = _requireAdmin();
    final target = _profiles[userId];
    if (target == null) {
      throw BackendException(BackendErrorCode.notFound, '找不到使用者。');
    }
    target.suspended = false;
    target.suspendedReason = null;
    _audit(admin.id, 'restore_user', 'user', userId, reason);
    await _save();
  }

  @override
  Future<List<ModerationAction>> listModerationActions() async {
    _requireAdmin();
    return _actions.reversed.toList();
  }

  // -------------------------------------------------------------------------
  // reports / blocks / account
  // -------------------------------------------------------------------------

  @override
  Future<void> reportStory(String storyId, ReportReason reason, String detail) async {
    final me = _requireActiveProfile();
    final story = _stories[storyId];
    if (story == null || !story.isPubliclyVisible) {
      throw BackendException(BackendErrorCode.notFound, '只能檢舉公開的故事。');
    }
    final already = _reports.values.any((r) =>
        r.storyId == storyId &&
        r.reporterId == me.id &&
        r.status == ReportStatus.open);
    if (already) {
      throw BackendException(BackendErrorCode.invalidState, '你已檢舉過這篇故事。');
    }
    final report = ContentReport(
      id: newId(),
      storyId: storyId,
      reporterId: me.id,
      reason: reason,
      createdAt: DateTime.now(),
      detail: detail,
    );
    _reports[report.id] = report;
    await _save();
  }

  @override
  Future<void> blockUser(String userId) async {
    final me = _requireActiveProfile();
    if (userId == me.id) {
      throw BackendException(BackendErrorCode.validation, '不可封鎖自己。');
    }
    if (!_profiles.containsKey(userId)) {
      throw BackendException(BackendErrorCode.notFound, '找不到使用者。');
    }
    _blocks.add('${me.id}|$userId');
    await _save();
  }

  @override
  Future<void> unblockUser(String userId) async {
    final me = _requireActiveProfile();
    _blocks.remove('${me.id}|$userId');
    await _save();
  }

  @override
  Future<Set<String>> listBlockedUserIds() async {
    final s = _session;
    if (s == null) return {};
    return _blockedBy(s.userId);
  }

  @override
  Future<AccountDeletionRequest> requestAccountDeletion() async {
    final me = _requireActiveProfile();
    final existing = _deletions.values
        .where((d) => d.userId == me.id && d.status == DeletionStatus.pending)
        .firstOrNull;
    if (existing != null) return existing;

    final req = AccountDeletionRequest(
      id: newId(),
      userId: me.id,
      requestedAt: DateTime.now(),
    );
    _deletions[req.id] = req;

    // Frozen baseline policy (spec §01 P0-3): unpublished content is deleted
    // outright; published stories are taken down rather than erased, pending an
    // explicit retention decision by the client.
    for (final story in _stories.values.where((s) => s.authorId == me.id)) {
      final revs = _revisions.values.where((r) => r.storyId == story.id).toList();
      for (final rev in revs) {
        if (rev.id == story.currentPublishedRevisionId) continue;
        for (final img in _revisionImages(rev.id)) {
          _images.remove(img.id);
        }
        _revisions.remove(rev.id);
      }
      story.pendingRevisionId = null;
      if (story.currentPublishedRevisionId != null) {
        story.lifecycleStatus = LifecycleStatus.suspended;
        story.suspendedReason = '作者已申請刪除帳號';
      } else {
        story.lifecycleStatus = LifecycleStatus.deleted;
        story.deletedAt = DateTime.now();
      }
    }
    _audit(me.id, 'request_account_deletion', 'user', me.id, '');
    req.status = DeletionStatus.processed;
    req.processedAt = DateTime.now();
    me.deletedAt = DateTime.now();
    _session = null;
    await _save();
    return req;
  }

  @override
  Future<AccountDeletionRequest?> myDeletionRequest() async {
    final s = _session;
    if (s == null) return null;
    return _deletions.values.where((d) => d.userId == s.userId).firstOrNull;
  }

  @override
  ImageProvider imageFor(String storagePath) => _store.imageFor(storagePath);

  // -------------------------------------------------------------------------
  // seed — demo content so the map, queue and admin views are not empty on a
  // fresh install. Accounts: admin@example.com / user@example.com.
  // -------------------------------------------------------------------------

  void _seed() {
    final admin = Profile(
      id: newId(),
      email: _seedAdminEmail,
      displayName: '審核管理員',
      role: UserRole.admin,
    );
    final author = Profile(
      id: newId(),
      email: _seedUserEmail,
      displayName: '在地說書人',
    );
    _profiles[admin.id] = admin;
    _profiles[author.id] = author;

    const seeds = [
      ('西門紅樓的午後', '1970 年代', '西門町', 25.0421, 121.5069, '小時候放學都會繞到紅樓後面的廣場，那裡有賣枝仔冰的老伯。'),
      ('大稻埕碼頭的貨船', '1960 年代', '大稻埕', 25.0561, 121.5090, '阿公說那時船一靠岸，整條街都是南北貨的味道。'),
      ('中山堂前的集會', '1980 年代', '中山堂', 25.0433, 121.5103, '第一次在這裡聽到有人公開演講，記得那天下著小雨。'),
      ('龍山寺旁的市場', '1975 年', '萬華', 25.0372, 121.4997, '每天清晨四點就開市，賣魚的攤子總排到巷口。'),
      ('圓山兒童樂園', '1988 年', '圓山', 25.0721, 121.5205, '摩天輪很小，但那時覺得可以看到整個台北。'),
      ('師大夜市的書店', '1990 年代', '師大路', 25.0246, 121.5290, '二樓的舊書店，老闆會幫你留想找的書。'),
      ('松山菸廠的煙囪', '1985 年', '松山', 25.0440, 121.5606, '下班的鈴聲一響，整條路都是騎腳踏車的人。'),
      ('基隆路的鐵道', '1979 年', '基隆路', 25.0257, 121.5450, '平交道的柵欄放下時，我們就數著車廂玩。'),
      // No 年代 at all: exercises「年代未填」— absent from every decade
      // filter, present under 全部年代 (spec §5.2).
      ('南機場公寓的樓梯間', '', '南機場', 25.0323, 121.4980, '樓梯間永遠有人在下棋，收音機開得很大聲。'),
    ];

    // Staggered one day apart, newest first, so the wall's
    // `submittedAt desc` order is deterministic and pageable.
    final seededAt = DateTime.now();
    var day = 0;
    for (final (title, era, place, lat, lng, body) in seeds) {
      final story = Story(id: newId(), authorId: author.id, createdAt: DateTime.now());
      final blurred = blurLocation(lat, lng, LocationPrecision.approximate);
      final rev = StoryRevision(
        id: newId(),
        storyId: story.id,
        revisionNo: 1,
        createdBy: author.id,
        createdAt: DateTime.now(),
        title: title,
        body: body,
        eraText: era,
        eraStartYear: parseEraStartYear(era),
        locationName: place,
        exactLat: lat,
        exactLng: lng,
        publicLat: blurred.$1,
        publicLng: blurred.$2,
        moderationStatus: ModerationStatus.approved,
        submittedAt: seededAt.subtract(Duration(days: day++)),
      );
      story.currentPublishedRevisionId = rev.id;
      _stories[story.id] = story;
      _revisions[rev.id] = rev;
    }

    // One story waiting in the moderation queue so the admin view has work.
    final pendingStory =
        Story(id: newId(), authorId: author.id, createdAt: DateTime.now());
    // Kept comfortably inside the default camera viewport: at 121.5654 the
    // blurred pin landed within 4e-6 degrees of the initial east edge, so it
    // flickered in and out of the launch view.
    final pendingBlur = blurLocation(25.0330, 121.5580, LocationPrecision.approximate);
    final pendingRev = StoryRevision(
      id: newId(),
      storyId: pendingStory.id,
      revisionNo: 1,
      createdBy: author.id,
      createdAt: DateTime.now(),
      title: '信義計畫區還是稻田的時候',
      body: '國小的遠足走過這片田，現在整片都是高樓了。',
      eraText: '1972 年',
      eraStartYear: 1972,
      locationName: '信義區',
      exactLat: 25.0330,
      exactLng: 121.5580,
      publicLat: pendingBlur.$1,
      publicLng: pendingBlur.$2,
      moderationStatus: ModerationStatus.pending,
      submittedAt: DateTime.now(),
    );
    pendingStory.pendingRevisionId = pendingRev.id;
    _stories[pendingStory.id] = pendingStory;
    _revisions[pendingRev.id] = pendingRev;
  }
}

class _PendingOtp {
  _PendingOtp(this.code, this.issuedAt);

  final String code;
  final DateTime issuedAt;
}

class _Pin {
  _Pin(this.story, this.rev);

  final Story story;
  final StoryRevision rev;
}

// -----------------------------------------------------------------------------
// storage — split by platform so [LocalBackend] itself stays platform-neutral.
// -----------------------------------------------------------------------------

/// Where [LocalBackend] keeps its serialized state and image bytes.
abstract class _LocalStore {
  /// The raw JSON document, or `null` if there is nothing to load (fresh
  /// install on native; always on web — see [_WebStore]).
  Future<String?> readData();

  Future<void> writeData(String json);

  Future<void> writeImage(String storagePath, Uint8List bytes);

  /// Provider for a previously-written image. Must not throw for an unknown
  /// path — callers (`StoredImage`) rely on the provider failing to *load*
  /// asynchronously so their `errorBuilder` fallback fires.
  ImageProvider imageFor(String storagePath);
}

/// Native (iOS/Android/desktop) store: a JSON file plus a `media/` folder of
/// image files under the app's documents directory.
class _NativeStore implements _LocalStore {
  _NativeStore(this._dataFile, this._mediaDir);

  final File _dataFile;
  final Directory _mediaDir;

  static Future<_NativeStore> open(Directory? root) async {
    final dir = root ?? await getApplicationDocumentsDirectory();
    final media = Directory('${dir.path}/media');
    if (!media.existsSync()) media.createSync(recursive: true);
    return _NativeStore(File('${dir.path}/place_echo.json'), media);
  }

  @override
  Future<String?> readData() async {
    if (!_dataFile.existsSync()) return null;
    return _dataFile.readAsString();
  }

  @override
  Future<void> writeData(String json) => _dataFile.writeAsString(json);

  @override
  Future<void> writeImage(String storagePath, Uint8List bytes) async {
    final file = File('${_mediaDir.path}/$storagePath');
    file.parent.createSync(recursive: true);
    await file.writeAsBytes(bytes);
  }

  @override
  ImageProvider imageFor(String storagePath) =>
      FileImage(File('${_mediaDir.path}/$storagePath'));
}

/// Web store: everything lives in memory for the life of the tab. There is
/// no filesystem, so nothing survives a reload — `LocalBackend._load` reseeds
/// every time, which is the documented, expected behaviour on web.
class _WebStore implements _LocalStore {
  final Map<String, Uint8List> _images = {};

  @override
  Future<String?> readData() async => null;

  @override
  Future<void> writeData(String json) async {}

  @override
  Future<void> writeImage(String storagePath, Uint8List bytes) async {
    _images[storagePath] = bytes;
  }

  @override
  ImageProvider imageFor(String storagePath) =>
      MemoryImage(_images[storagePath] ?? Uint8List(0));
}
