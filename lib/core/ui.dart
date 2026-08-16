import 'dart:io';

import 'package:flutter/material.dart';

import '../theme.dart';
import 'backend.dart';
import 'models.dart';
import 'widgets.dart';

/// Shared presentation helpers. Every feature uses these so loading, empty,
/// error and retry states look and behave the same (spec §06.2).

String messageFor(Object error) {
  if (error is BackendException) return error.message;
  if (error is SocketException) return '目前無法連線，請檢查網路後再試一次。';
  return '發生未預期的錯誤，請稍後再試。';
}

/// Loading / error+retry / empty / data, driven by a Future.
class AsyncView<T> extends StatelessWidget {
  const AsyncView({
    super.key,
    required this.future,
    required this.builder,
    required this.onRetry,
    this.emptyMessage = '目前沒有資料。',
    this.isEmpty,
    this.loading,
  });

  final Future<T>? future;
  final Widget Function(BuildContext context, T data) builder;
  final VoidCallback onRetry;
  final String emptyMessage;
  final bool Function(T data)? isEmpty;

  /// Optional stand-in for the spinner, so the wall can show skeleton tiles.
  final Widget? loading;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<T>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return loading ?? const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return ErrorRetry(message: messageFor(snapshot.error!), onRetry: onRetry);
        }
        final data = snapshot.data;
        if (data == null) {
          return ErrorRetry(message: messageFor(Object()), onRetry: onRetry);
        }
        if (isEmpty?.call(data) ?? false) {
          return EmptyState(message: emptyMessage, onRetry: onRetry);
        }
        return builder(context, data);
      },
    );
  }
}

class ErrorRetry extends StatelessWidget {
  const ErrorRetry({super.key, required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline,
                size: 40, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center, style: WallText.body),
            const SizedBox(height: 16),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 240),
              child: FilledButton(onPressed: onRetry, child: const Text('重試')),
            ),
          ],
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.message, this.onRetry, this.label});

  final String message;
  final VoidCallback? onRetry;

  /// Optional mono label above the explanation (spec §2 States). Left null on
  /// the eight existing callers: a single hardcoded Latin word standing over
  /// every 繁中 empty message in the app reads worse than no label at all.
  final String? label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (label != null) ...[
              MicroLabel(label!),
              const SizedBox(height: 12),
            ],
            Text(message, textAlign: TextAlign.center, style: WallText.body),
            if (onRetry != null) ...[
              const SizedBox(height: 16),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240),
                child: FilledButton(
                  onPressed: onRetry,
                  child: const Text('重新載入'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Runs a backend call, showing the outcome as a snackbar. Returns true on
/// success so callers can refresh.
Future<bool> runAction(
  BuildContext context,
  Future<void> Function() action, {
  String? successMessage,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
    if (successMessage != null) {
      messenger.showSnackBar(SnackBar(content: Text(successMessage)));
    }
    return true;
  } on Object catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(messageFor(e))));
    return false;
  }
}

/// Prompts for the mandatory reason attached to a moderation action.
Future<String?> promptForReason(
  BuildContext context, {
  required String title,
  required bool required,
}) async {
  final controller = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        maxLines: 3,
        decoration: InputDecoration(
          hintText: required ? '必填：說明處理理由' : '選填：說明處理理由',
          border: const OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final text = controller.text.trim();
            if (required && text.isEmpty) return;
            Navigator.pop(context, text);
          },
          child: const Text('確認'),
        ),
      ],
    ),
  );
}

String reportReasonLabel(ReportReason reason) => switch (reason) {
      ReportReason.spam => '垃圾內容',
      ReportReason.copyright => '著作權',
      ReportReason.privacy => '隱私',
      ReportReason.inappropriate => '不當內容',
      ReportReason.other => '其他',
    };

String precisionLabel(LocationPrecision p) => switch (p) {
      LocationPrecision.exact => '精確位置',
      LocationPrecision.approximate => '大約位置（約 300 公尺）',
      LocationPrecision.district => '行政區位置（約 2 公里）',
    };

String moderationStatusLabel(ModerationStatus s) => switch (s) {
      ModerationStatus.draft => '草稿',
      ModerationStatus.pending => '待審',
      ModerationStatus.approved => '已核准',
      ModerationStatus.rejected => '已拒絕',
    };

/// Renders a stored image, falling back to a placeholder rather than throwing.
class StoredImage extends StatelessWidget {
  const StoredImage({
    super.key,
    required this.backend,
    required this.storagePath,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.cacheWidth,
  });

  final Backend backend;
  final String storagePath;
  final double? width;
  final double? height;
  final BoxFit fit;

  /// Decode-size hint for grid use — a wall of 30 tiles must not decode 30
  /// full-size JPEGs.
  final int? cacheWidth;

  @override
  Widget build(BuildContext context) {
    // cacheWidth is a decode size in PHYSICAL pixels, but callers naturally
    // pass the logical width they laid the image out at. Scale it here so a
    // 172pt tile on a 3x screen decodes at 516px instead of rendering soft.
    final decodeWidth = cacheWidth == null
        ? null
        : (cacheWidth! * MediaQuery.devicePixelRatioOf(context)).round();
    return Image(
      image: ResizeImage.resizeIfNeeded(
        decodeWidth,
        null,
        backend.imageFor(storagePath),
      ),
      width: width,
      height: height,
      fit: fit,
      errorBuilder: (context, _, _) => Container(
        width: width,
        height: height,
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: const Icon(Icons.broken_image_outlined),
      ),
    );
  }
}
