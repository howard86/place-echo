import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import '../../core/widgets.dart';
import '../../theme.dart';
import '../admin/admin_page.dart';
import '../auth/sign_in_page.dart';
import '../stories/my_stories_page.dart';
import 'bookmarks_page.dart';
import 'policy_page.dart';

const String _placeholderNotice =
    '（以上為產品團隊撰寫之草稿內容，待客戶提供正式法律文本後將取代本頁內容。）';

const String _communityGuidelines = '''
地方記憶地圖歡迎大家分享與地方有關的真實故事與回憶，發布前請留意：

• 內容需與真實地點、歷史或個人經驗相關，避免虛構或誤導性的描述。
• 尊重他人隱私，請勿公開他人未同意公開的個資或確切住址。
• 禁止垃圾訊息、著作權侵權、仇恨言論或其他不當內容。
• 違反規範的投稿經審核後可能被拒絕、下架或刪除，情節嚴重者帳號將被停權。

$_placeholderNotice''';

const String _privacyPolicy = '''
我們會蒐集以下資料以提供服務：

• 帳號資料：Email、顯示名稱。
• 投稿內容：故事文字、圖片、你所標示的地點與精確度。
• 使用紀錄：檢舉、封鎖等與內容管理相關的操作紀錄。

已發布故事僅公開你選擇的地點精確度（精確位置／大約位置／行政區位置），
確切座標與審核備註不會對外顯示。申請刪除帳號後，草稿與未發布內容將被
刪除；已發布故事將下架，僅在取得明確授權時才會匿名保留。

$_placeholderNotice''';

const String _termsOfService = '''
使用本服務即表示你同意對自己發布的內容負責，並遵守社群規範。我們保留
於必要時審核、下架或刪除違規內容的權利。服務目前為 MVP 階段，功能與
內容可能隨時調整，恕不另行個別通知。

$_placeholderNotice''';

const String _contactAndAppeals = '''
如對審核結果、檢舉處理或其他事項有疑義，歡迎與我們聯繫：

• 聯絡信箱：support@placeholder.example.com（正式信箱由客戶提供）
• 檢舉處理時限：我們將於收到檢舉後 7 個工作日內完成初步處理。
• 如對處理結果有異議，可於收到回覆後 14 天內回信說明理由，我們會再次確認。

$_placeholderNotice''';

/// 我的 (spec §4 頁 07) — profile, the three counters, every account-scoped
/// destination, and the policy entries that must stay readable without an
/// account. Pushed from the wall's avatar; it is not a tab.
class AccountHubPage extends StatefulWidget {
  const AccountHubPage({super.key});

  @override
  State<AccountHubPage> createState() => _AccountHubPageState();
}

class _AccountHubPageState extends State<AccountHubPage> {
  final _displayNameController = TextEditingController();
  String? _syncedProfileId;

  /// Backs the 已發布／待審 counters. One `listMyStories()` for both.
  Future<List<MyStoryEntry>>? _statsFuture;
  Future<int>? _bookmarkCountFuture;

  @override
  void dispose() {
    _displayNameController.dispose();
    super.dispose();
  }

  /// Keeps the display-name field in sync when the signed-in profile
  /// changes identity (sign-in / sign-out / switch account) without
  /// clobbering in-progress edits on every rebuild.
  void _syncDisplayName(Profile? profile) {
    if (profile == null) {
      _syncedProfileId = null;
      return;
    }
    if (_syncedProfileId != profile.id) {
      _displayNameController.text = profile.displayName;
      _syncedProfileId = profile.id;
    }
  }

  void _reloadStats() {
    final backend = AppState.read(context).backend;
    setState(() {
      _statsFuture = backend.listMyStories();
      _bookmarkCountFuture = backend.listBookmarks().then((b) => b.length);
    });
  }

  Future<void> _signIn(BuildContext context) async {
    final ok = await ensureSignedIn(context);
    if (ok && context.mounted) {
      await AppState.read(context).refresh();
      if (mounted) _reloadStats();
    }
  }

  /// 就地編輯：the name row's edit icon opens this, so no field sits on the
  /// page waiting to be saved.
  Future<void> _editDisplayName(BuildContext context) async {
    final before = _displayNameController.text;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('顯示名稱'),
        content: TextField(
          controller: _displayNameController,
          autofocus: true,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('儲存'),
          ),
        ],
      ),
    );
    if (!context.mounted) return;
    if (confirmed != true) {
      _displayNameController.text = before;
      return;
    }
    await _saveDisplayName(context);
  }

  Future<void> _saveDisplayName(BuildContext context) async {
    final state = AppState.read(context);
    final name = _displayNameController.text;
    final ok = await runAction(
      context,
      () => state.backend.updateDisplayName(name),
      successMessage: '顯示名稱已更新。',
    );
    if (ok) await state.refresh();
  }

  Future<void> _signOut(BuildContext context) => AppState.read(context).signOut();

  Future<void> _deleteAccount(BuildContext context) async {
    final state = AppState.read(context);
    final confirmController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          final canConfirm = confirmController.text.trim() == '刪除';
          return AlertDialog(
            title: const Text('刪除帳號'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '刪除帳號後：\n'
                  '• 草稿與未發布內容將被刪除。\n'
                  '• 已發布故事將下架，僅在取得明確授權時才會匿名保留。\n\n'
                  '此動作無法復原。',
                ),
                const SizedBox(height: 16),
                const Text('請輸入「刪除」以確認：'),
                const SizedBox(height: 8),
                TextField(
                  controller: confirmController,
                  autofocus: true,
                  onChanged: (_) => setDialogState(() {}),
                  decoration: const InputDecoration(border: OutlineInputBorder()),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('取消'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(dialogContext).colorScheme.error,
                ),
                onPressed: canConfirm ? () => Navigator.pop(dialogContext, true) : null,
                child: const Text('刪除帳號'),
              ),
            ],
          );
        },
      ),
    );
    confirmController.dispose();
    if (confirmed != true) return;
    if (!context.mounted) return;
    final ok = await runAction(context, () => state.backend.requestAccountDeletion());
    if (ok) {
      await state.refresh();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('帳號已刪除。')),
        );
      }
    }
  }

  Future<void> _push(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    if (mounted) _reloadStats();
  }

  void _openPolicy(BuildContext context, String title, String body) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PolicyPage(title: title, body: body)),
    );
  }

  /// The four policy entries stay directly on this page: each title is its own
  /// tappable row (spec §07 draws them as one line, but they are four).
  Widget _policyPanel(BuildContext context) => Panel(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            _HubRow(
              label: '社群規範',
              onTap: () => _openPolicy(context, '社群規範', _communityGuidelines),
            ),
            const Divider(height: 1, indent: 16),
            _HubRow(
              label: '隱私權政策',
              onTap: () => _openPolicy(context, '隱私權政策', _privacyPolicy),
            ),
            const Divider(height: 1, indent: 16),
            _HubRow(
              label: '使用者條款',
              onTap: () => _openPolicy(context, '使用者條款', _termsOfService),
            ),
            const Divider(height: 1, indent: 16),
            _HubRow(
              label: '聯絡與申訴方式',
              onTap: () => _openPolicy(context, '聯絡與申訴方式', _contactAndAppeals),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final state = AppState.of(context);
    final profile = state.profile;

    if (!state.isSignedIn || profile == null) {
      return Scaffold(
        appBar: AppBar(title: const MicroLabel('MY ACCOUNT')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
          children: [
            Text('瀏覽不需要登入', style: WallText.pageTitle),
            const SizedBox(height: 8),
            const Text(
              '地方記憶地圖讓你在地圖上留下屬於地方的故事與回憶：任何人都可以瀏覽'
              '公開的故事，登入後即可投稿、管理自己的內容。',
              style: WallText.body,
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () => _signIn(context),
              child: const Text('登入'),
            ),
            const SizedBox(height: 32),
            const MicroLabel('POLICIES'),
            const SizedBox(height: 8),
            _policyPanel(context),
          ],
        ),
      );
    }

    _syncDisplayName(profile);
    _statsFuture ??= state.backend.listMyStories();
    _bookmarkCountFuture ??=
        state.backend.listBookmarks().then((b) => b.length);

    return Scaffold(
      appBar: AppBar(title: const MicroLabel('MY ACCOUNT')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
        children: [
          _ProfileHeader(
            profile: profile,
            onEdit: () => _editDisplayName(context),
          ),
          const SizedBox(height: 20),
          _StatsPanel(
            future: _statsFuture,
            // Not bookmarkedStoryIds.length: that cache is unfiltered on
            // purpose (the 收藏 toggle must stay correct on a story that has
            // since been taken down), but the 收藏 page lists only visible
            // ones. Counting the cache made the hub disagree with the page.
            bookmarkCountFuture: _bookmarkCountFuture,
          ),
          const SizedBox(height: 20),
          Panel(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _HubRow(
                  label: '我的投稿',
                  onTap: () => _push(const MyStoriesPage()),
                ),
                const Divider(height: 1, indent: 16),
                _HubRow(
                  label: '收藏',
                  onTap: () => _push(const BookmarksPage()),
                ),
                const Divider(height: 1, indent: 16),
                _HubRow(
                  label: '已封鎖的投稿者',
                  onTap: () => _push(const BlockedAuthorsPage()),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const MicroLabel('POLICIES'),
          const SizedBox(height: 8),
          _policyPanel(context),
          if (state.isAdmin) ...[
            const SizedBox(height: 20),
            // The row is admin-only for navigation's sake; AdminPage guards
            // itself and every backend call re-checks the role server-side.
            Panel(
              padding: EdgeInsets.zero,
              child: _HubRow(
                label: '審核',
                onTap: () => _push(const AdminPage()),
              ),
            ),
          ],
          const SizedBox(height: 28),
          OutlinedButton(
            onPressed: () => _signOut(context),
            child: const Text('登出'),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
              side: BorderSide(color: Theme.of(context).colorScheme.error),
            ),
            onPressed: () => _deleteAccount(context),
            child: const Text('刪除帳號'),
          ),
        ],
      ),
    );
  }
}

/// 頭像＋顯示名稱＋email＋角色. Email and role are deliberately two separate
/// `Text` widgets — the integration suite finds each on its own.
class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({required this.profile, required this.onEdit});

  final Profile profile;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final name = profile.displayName;
    final initial = name.isEmpty ? '·' : name.characters.first;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 56,
          height: 56,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: WallColors.surfaceContainerHigh,
            shape: BoxShape.circle,
          ),
          child: Text(initial, style: WallText.sectionTitle),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: WallText.sectionTitle),
              Text(profile.email, style: WallText.secondary),
              Text(
                profile.isAdmin ? '管理員' : '一般使用者',
                style: WallText.secondary,
              ),
            ],
          ),
        ),
        IconButton(
          onPressed: onEdit,
          tooltip: '編輯顯示名稱',
          icon: const Icon(Icons.edit_outlined, size: 20),
        ),
      ],
    );
  }
}

/// 已發布 / 待審 / 收藏. The first two are aggregated from `listMyStories()`
/// with the same label mapping 我的投稿 uses for its chips.
class _StatsPanel extends StatelessWidget {
  const _StatsPanel({required this.future, required this.bookmarkCountFuture});

  final Future<List<MyStoryEntry>>? future;
  final Future<int>? bookmarkCountFuture;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<MyStoryEntry>>(
      future: future,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final published = data
            ?.where((e) => matchesStatusFilter(StoryFilter.published, e))
            .length;
        final pending = data
            ?.where((e) => matchesStatusFilter(StoryFilter.pending, e))
            .length;
        return Panel(
          child: Row(
            children: [
              Expanded(child: _Stat(label: '已發布', value: published)),
              Expanded(child: _Stat(label: '待審', value: pending)),
              Expanded(
                child: FutureBuilder<int>(
                  future: bookmarkCountFuture,
                  builder: (context, snap) =>
                      _Stat(label: '收藏', value: snap.data),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final int? value;

  @override
  Widget build(BuildContext context) {
    // No Expanded here: the caller supplies it, so this can sit inside a
    // FutureBuilder without detaching Expanded from its Row.
    return Column(
      children: [
        Text(
          value == null ? '—' : '$value',
          style: WallText.sectionTitle.copyWith(color: wallScheme.primary),
        ),
        Text(label, style: WallText.secondary),
      ],
    );
  }
}

/// A 56-high navigation row. The whole row is the hit box.
class _HubRow extends StatelessWidget {
  const _HubRow({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(child: Text(label, style: WallText.tileTitle)),
              const Icon(
                Icons.chevron_right,
                size: 20,
                color: WallColors.chipUnselected,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 已封鎖的投稿者 — its own page now that the hub is a list of destinations.
class BlockedAuthorsPage extends StatelessWidget {
  const BlockedAuthorsPage({super.key});

  Future<void> _unblock(BuildContext context, String userId) async {
    final state = AppState.read(context);
    final ok = await runAction(
      context,
      () => state.backend.unblockUser(userId),
      successMessage: '已解除封鎖。',
    );
    if (ok) await state.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final blocked = AppState.of(context).blockedUserIds.toList();
    return Scaffold(
      appBar: AppBar(title: const Text('已封鎖的投稿者')),
      body: blocked.isEmpty
          ? const EmptyState(message: '目前沒有封鎖任何投稿者。')
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
              itemCount: blocked.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final id = blocked[i];
                return Panel(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '已封鎖的投稿者　#${id.length <= 8 ? id : id.substring(0, 8)}',
                          style: WallText.body,
                        ),
                      ),
                      TextButton(
                        onPressed: () => _unblock(context, id),
                        child: const Text('解除封鎖'),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
