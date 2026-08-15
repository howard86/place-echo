import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import '../stories/story_detail_page.dart';
import 'admin_common.dart';

String _reportStatusLabel(ReportStatus s) => switch (s) {
      ReportStatus.open => '待處理',
      ReportStatus.resolved => '已處理',
      ReportStatus.dismissed => '已駁回',
    };

/// 檢舉 — reports filed by users against published stories.
class ReportsTab extends StatefulWidget {
  const ReportsTab({super.key});

  @override
  State<ReportsTab> createState() => _ReportsTabState();
}

class _ReportsTabState extends State<ReportsTab> {
  ReportStatus _status = ReportStatus.open;
  late Future<List<ContentReport>> _future;

  @override
  void initState() {
    super.initState();
    _future = _fetch();
  }

  Future<List<ContentReport>> _fetch() {
    final backend = AppState.read(context).backend;
    return backend.listReports(status: _status);
  }

  void _reload() => setState(() {
    _future = _fetch();
  });

  void _setStatus(ReportStatus status) {
    if (status == _status) return;
    setState(() {
      _status = status;
      _future = _fetch();
    });
  }

  Future<void> _resolve(BuildContext context, ContentReport report) async {
    final backend = AppState.read(context).backend;
    final reason = await promptForReason(context, title: '處理備註', required: true);
    if (reason == null) return;
    if (!context.mounted) return;
    final ok = await runAction(
      context,
      () => backend.resolveReport(report.id, reason),
      successMessage: '已處理。',
    );
    if (ok) _reload();
  }

  Future<void> _dismiss(BuildContext context, ContentReport report) async {
    final backend = AppState.read(context).backend;
    final reason = await promptForReason(context, title: '駁回原因', required: true);
    if (reason == null) return;
    if (!context.mounted) return;
    final ok = await runAction(
      context,
      () => backend.dismissReport(report.id, reason),
      successMessage: '已駁回。',
    );
    if (ok) _reload();
  }

  void _viewStory(BuildContext context, ContentReport report) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => StoryDetailPage(storyId: report.storyId)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: AdminWidthBound(
            child: Align(
              alignment: Alignment.centerLeft,
              child: SegmentedButton<ReportStatus>(
                segments: const [
                  ButtonSegment(value: ReportStatus.open, label: Text('待處理')),
                  ButtonSegment(value: ReportStatus.resolved, label: Text('已處理')),
                  ButtonSegment(value: ReportStatus.dismissed, label: Text('已駁回')),
                ],
                selected: {_status},
                onSelectionChanged: (s) => _setStatus(s.first),
              ),
            ),
          ),
        ),
        Expanded(
          child: AsyncView<List<ContentReport>>(
            future: _future,
            onRetry: _reload,
            emptyMessage: '此分類目前沒有檢舉。',
            isEmpty: (data) => data.isEmpty,
            builder: (context, reports) => ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              itemCount: reports.length,
              itemBuilder: (context, i) => AdminWidthBound(
                child: _ReportCard(
                  report: reports[i],
                  onResolve: () => _resolve(context, reports[i]),
                  onDismiss: () => _dismiss(context, reports[i]),
                  onViewStory: () => _viewStory(context, reports[i]),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({
    required this.report,
    required this.onResolve,
    required this.onDismiss,
    required this.onViewStory,
  });

  final ContentReport report;
  final VoidCallback onResolve;
  final VoidCallback onDismiss;
  final VoidCallback onViewStory;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Chip(label: Text(reportReasonLabel(report.reason))),
                const Spacer(),
                Text(formatDateTime(report.createdAt),
                    style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
            const SizedBox(height: 8),
            Text(report.detail.isEmpty ? '(檢舉人未附加說明)' : report.detail),
            if (report.status != ReportStatus.open) ...[
              const SizedBox(height: 8),
              Text(
                '${_reportStatusLabel(report.status)}'
                '${report.handledAt != null ? '：${formatDateTime(report.handledAt!)}' : ''}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (report.resolutionNote != null && report.resolutionNote!.isNotEmpty)
                Text('備註：${report.resolutionNote}',
                    style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(onPressed: onViewStory, child: const Text('查看故事')),
                if (report.status == ReportStatus.open) ...[
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: onDismiss, child: const Text('駁回')),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: onResolve, child: const Text('處理')),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
