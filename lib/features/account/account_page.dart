import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import '../auth/sign_in_page.dart';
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

/// 帳號 — profile, blocked-user management, sign-out/deletion and the
/// policy entries that must stay readable without an account.
class AccountPage extends StatefulWidget {
  const AccountPage({super.key});

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final _displayNameController = TextEditingController();
  String? _syncedProfileId;
  bool _savingName = false;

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

  Future<void> _signIn(BuildContext context) async {
    final ok = await ensureSignedIn(context);
    if (ok && context.mounted) {
      await AppState.read(context).refresh();
    }
  }

  Future<void> _saveDisplayName(BuildContext context) async {
    final state = AppState.read(context);
    final name = _displayNameController.text;
    setState(() => _savingName = true);
    final ok = await runAction(
      context,
      () => state.backend.updateDisplayName(name),
      successMessage: '顯示名稱已更新。',
    );
    if (ok) await state.refresh();
    if (mounted) setState(() => _savingName = false);
  }

  Future<void> _unblock(BuildContext context, String userId) async {
    final state = AppState.read(context);
    final ok = await runAction(
      context,
      () => state.backend.unblockUser(userId),
      successMessage: '已解除封鎖。',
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

  void _openPolicy(BuildContext context, String title, String body) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PolicyPage(title: title, body: body)),
    );
  }

  List<Widget> _policyTiles(BuildContext context) => [
        Card(
          child: Column(
            children: [
              ListTile(
                title: const Text('社群規範'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openPolicy(context, '社群規範', _communityGuidelines),
              ),
              const Divider(height: 1),
              ListTile(
                title: const Text('隱私權政策'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openPolicy(context, '隱私權政策', _privacyPolicy),
              ),
              const Divider(height: 1),
              ListTile(
                title: const Text('使用者條款'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openPolicy(context, '使用者條款', _termsOfService),
              ),
              const Divider(height: 1),
              ListTile(
                title: const Text('聯絡與申訴方式'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openPolicy(context, '聯絡與申訴方式', _contactAndAppeals),
              ),
            ],
          ),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final state = AppState.of(context);
    final profile = state.profile;

    if (!state.isSignedIn || profile == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('帳號')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text('地方記憶地圖', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            const Text(
              '地方記憶地圖讓你在地圖上留下屬於地方的故事與回憶：任何人都可以瀏覽'
              '公開的故事，登入後即可投稿、管理自己的內容。',
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () => _signIn(context),
              child: const Text('登入'),
            ),
            const SizedBox(height: 32),
            Text('政策與說明', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ..._policyTiles(context),
          ],
        ),
      );
    }

    _syncDisplayName(profile);

    return Scaffold(
      appBar: AppBar(title: const Text('帳號')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(profile.email, style: Theme.of(context).textTheme.bodyLarge),
                  const SizedBox(height: 4),
                  Text(profile.isAdmin ? '管理員' : '一般使用者',
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 16),
                  const Text('顯示名稱'),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _displayNameController,
                          decoration: const InputDecoration(border: OutlineInputBorder()),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: _savingName ? null : () => _saveDisplayName(context),
                        child: Text(_savingName ? '儲存中…' : '儲存'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text('已封鎖的投稿者', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (state.blockedUserIds.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('目前沒有封鎖任何投稿者。'),
            )
          else
            for (final id in state.blockedUserIds)
              Card(
                child: ListTile(
                  title: Text('已封鎖的投稿者　#${id.length <= 8 ? id : id.substring(0, 8)}'),
                  trailing: TextButton(
                    onPressed: () => _unblock(context, id),
                    child: const Text('解除封鎖'),
                  ),
                ),
              ),
          const SizedBox(height: 24),
          Text('政策與說明', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          ..._policyTiles(context),
          const SizedBox(height: 24),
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
