import 'package:flutter/widgets.dart';

import 'backend.dart';
import 'models.dart';

/// Session + profile state shared by every feature.
///
/// ponytail: ChangeNotifier + InheritedNotifier is enough for one shell and a
/// handful of pages. Reach for a state-management package only if this grows
/// cross-page derived state.
class AppState extends ChangeNotifier {
  AppState(this.backend);

  final Backend backend;

  Profile? _profile;
  Set<String> _blockedUserIds = {};
  Set<String> _bookmarkedStoryIds = {};
  String? _lastOtpCode;

  Profile? get profile => _profile;
  Session? get session => backend.currentSession;
  bool get isSignedIn => backend.currentSession != null;
  bool get isAdmin => _profile?.isAdmin ?? false;
  Set<String> get blockedUserIds => _blockedUserIds;
  Set<String> get bookmarkedStoryIds => _bookmarkedStoryIds;

  /// The OTP most recently issued, surfaced in-app because no SMTP provider is
  /// in scope. See [LocalBackend.requestOtp].
  String? get lastOtpCode => _lastOtpCode;
  set lastOtpCode(String? value) {
    _lastOtpCode = value;
    notifyListeners();
  }

  Future<void> refresh() async {
    if (!isSignedIn) {
      _profile = null;
      _blockedUserIds = {};
      _bookmarkedStoryIds = {};
    } else {
      _profile = await backend.myProfile();
      _blockedUserIds = await backend.listBlockedUserIds();
      _bookmarkedStoryIds = await backend.listBookmarkIds();
    }
    notifyListeners();
  }

  /// Toggles the bookmark server-side, then re-syncs the cached set from the
  /// backend rather than guessing what it did.
  Future<void> toggleBookmark(String storyId) async {
    await backend.toggleBookmark(storyId);
    _bookmarkedStoryIds = await backend.listBookmarkIds();
    notifyListeners();
  }

  Future<void> signOut() async {
    await backend.signOut();
    _lastOtpCode = null;
    await refresh();
  }

  static AppState of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<AppScope>()!
      .notifier!;

  /// Non-listening read, for callbacks.
  static AppState read(BuildContext context) => context
      .getInheritedWidgetOfExactType<AppScope>()!
      .notifier!;
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState super.notifier, required super.child});
}
