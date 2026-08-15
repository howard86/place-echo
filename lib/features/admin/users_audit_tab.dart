import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import 'admin_common.dart';

const Map<String, String> _actionLabels = {
  'approve': '核准',
  'reject': '拒絕',
  'suspend_story': '下架故事',
  'restore_story': '恢復故事',
  'soft_delete_story': '刪除故事',
  'resolve_report': '處理檢舉',
  'dismiss_report': '駁回檢舉',
  'suspend_user': '停權使用者',
  'restore_user': '恢復使用者',
  'request_account_deletion': '申請刪除帳號',
};

const Map<String, String> _targetTypeLabels = {
  'revision': '版本',
  'story': '故事',
  'report': '檢舉',
  'user': '使用者',
};

typedef _AuditData = ({List<Profile> authors, List<ModerationAction> actions});

/// 使用者與稽核 — per-user suspension controls plus the full moderation
/// action audit log.
class UsersAuditTab extends StatefulWidget {
  const UsersAuditTab({super.key});

  @override
  State<UsersAuditTab> createState() => _UsersAuditTabState();
}

class _UsersAuditTabState extends State<UsersAuditTab> {
  late Future<_AuditData> _future;

  @override
  void initState() {
    super.initState();
    _future = _fetch();
  }

  Future<_AuditData> _fetch() async {
    final backend = AppState.read(context).backend;
    final authors = await backend.listAuthors();
    final actions = await backend.listModerationActions();
    return (authors: authors, actions: actions);
  }

  void _reload() => setState(() {
    _future = _fetch();
  });

  Future<void> _suspend(BuildContext context, Profile user) async {
    final backend = AppState.read(context).backend;
    final reason = await promptForReason(context, title: '停權原因', required: true);
    if (reason == null) return;
    if (!context.mounted) return;
    final ok = await runAction(
      context,
      () => backend.suspendUser(user.id, reason),
      successMessage: '已停權。',
    );
    if (ok) _reload();
  }

  Future<void> _restore(BuildContext context, Profile user) async {
    final backend = AppState.read(context).backend;
    final reason = await promptForReason(context, title: '恢復備註（選填）', required: false);
    if (reason == null) return;
    if (!context.mounted) return;
    final ok = await runAction(
      context,
      () => backend.restoreUser(user.id, reason),
      successMessage: '已恢復。',
    );
    if (ok) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return AsyncView<_AuditData>(
      future: _future,
      onRetry: _reload,
      builder: (context, data) {
        final nameOf = {for (final a in data.authors) a.id: a.displayName};
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            AdminWidthBound(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('使用者', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  if (data.authors.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text('目前沒有使用者。'),
                    )
                  else
                    for (final user in data.authors)
                      _UserRow(
                        user: user,
                        onSuspend: () => _suspend(context, user),
                        onRestore: () => _restore(context, user),
                      ),
                  const SizedBox(height: 24),
                  Text('稽核紀錄', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  if (data.actions.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text('目前沒有稽核紀錄。'),
                    )
                  else
                    for (final action in data.actions)
                      _AuditRow(action: action, actorName: nameOf[action.actorId]),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _UserRow extends StatelessWidget {
  const _UserRow({required this.user, required this.onSuspend, required this.onRestore});

  final Profile user;
  final VoidCallback onSuspend;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(user.displayName, style: Theme.of(context).textTheme.bodyLarge),
                      if (user.isAdmin) ...[
                        const SizedBox(width: 6),
                        const Chip(
                          label: Text('管理員', style: TextStyle(fontSize: 11)),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                      if (user.suspended) ...[
                        const SizedBox(width: 6),
                        Chip(
                          label: const Text('已停權', style: TextStyle(fontSize: 11)),
                          visualDensity: VisualDensity.compact,
                          backgroundColor: Theme.of(context).colorScheme.errorContainer,
                        ),
                      ],
                    ],
                  ),
                  Text(user.email, style: Theme.of(context).textTheme.bodySmall),
                  if (user.suspended &&
                      user.suspendedReason != null &&
                      user.suspendedReason!.isNotEmpty)
                    Text('原因：${user.suspendedReason}',
                        style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
            if (user.suspended)
              OutlinedButton(onPressed: onRestore, child: const Text('恢復'))
            else
              OutlinedButton(onPressed: onSuspend, child: const Text('停權')),
          ],
        ),
      ),
    );
  }
}

class _AuditRow extends StatelessWidget {
  const _AuditRow({required this.action, required this.actorName});

  final ModerationAction action;
  final String? actorName;

  @override
  Widget build(BuildContext context) {
    final actionLabel = _actionLabels[action.action] ?? action.action;
    final targetLabel = _targetTypeLabels[action.targetType] ?? action.targetType;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${actorName ?? shortId(action.actorId)}　$actionLabel'
            '　$targetLabel #${shortId(action.targetId)}',
          ),
          if (action.reason.isNotEmpty)
            Text('理由：${action.reason}', style: Theme.of(context).textTheme.bodySmall),
          Text(formatDateTime(action.createdAt), style: Theme.of(context).textTheme.bodySmall),
          const Divider(height: 16),
        ],
      ),
    );
  }
}
