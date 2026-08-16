import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/backend.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import '../../core/widgets.dart';
import '../../theme.dart';
import '../map/location_picker.dart';
import 'image_pipeline.dart';
import 'submit_review_page.dart';

/// 快速捕捉 (spec §03): one sentence, nothing else. The draft already exists —
/// the caller runs `createDraft()` before pushing this page — so every keystroke
/// only has to reach `updateDraft(body:)`.
class QuickCapturePage extends StatefulWidget {
  const QuickCapturePage({super.key, required this.revisionId});

  final String revisionId;

  @override
  State<QuickCapturePage> createState() => _QuickCapturePageState();
}

class _QuickCapturePageState extends State<QuickCapturePage> {
  late Future<(StoryRevision, List<StoryImage>)> _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final backend = AppState.read(context).backend;
    _future = _fetch(backend);
  }

  Future<(StoryRevision, List<StoryImage>)> _fetch(Backend backend) async {
    final revision = await backend.getRevision(widget.revisionId);
    final images = await backend.listImages(widget.revisionId);
    return (revision, images);
  }

  @override
  Widget build(BuildContext context) {
    return AsyncView<(StoryRevision, List<StoryImage>)>(
      future: _future,
      onRetry: () => setState(_load),
      builder: (context, data) =>
          _QuickCaptureEditor(initialRevision: data.$1, initialImages: data.$2),
    );
  }
}

class _QuickCaptureEditor extends StatefulWidget {
  const _QuickCaptureEditor({
    required this.initialRevision,
    required this.initialImages,
  });

  final StoryRevision initialRevision;
  final List<StoryImage> initialImages;

  @override
  State<_QuickCaptureEditor> createState() => _QuickCaptureEditorState();
}

class _QuickCaptureEditorState extends State<_QuickCaptureEditor> {
  /// Long enough that a normal typing burst is one write, short enough that
  /// backgrounding the app a moment later has already saved (spec §03).
  static const _autosaveDelay = Duration(seconds: 2);

  late StoryRevision _revision;
  late List<StoryImage> _images;

  late final TextEditingController _bodyController;
  final _bodyFocus = FocusNode();
  Timer? _autosave;

  bool _busy = false;

  bool get _editable => _revision.isEditable;

  @override
  void initState() {
    super.initState();
    _revision = widget.initialRevision;
    _images = List.of(widget.initialImages);
    _bodyController = TextEditingController(text: _revision.body);
    _bodyFocus.addListener(() {
      if (!_bodyFocus.hasFocus) _saveBody();
    });
  }

  @override
  void dispose() {
    _autosave?.cancel();
    _bodyController.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  void _onBodyChanged(String _) {
    setState(() {}); // the 缺件清單 tracks the field live
    _autosave?.cancel();
    _autosave = Timer(_autosaveDelay, _saveBody);
  }

  /// Writes only the body — the other columns are untouched here, and
  /// `updateDraft` ignores every null argument. No snackbar: the top bar
  /// already promises 草稿會保留.
  Future<void> _saveBody() async {
    _autosave?.cancel();
    if (!_editable || _bodyController.text == _revision.body) return;
    final backend = AppState.read(context).backend;
    await runAction(context, () async {
      final updated = await backend.updateDraft(
        _revision.id,
        body: _bodyController.text,
      );
      if (mounted) setState(() => _revision = updated);
    });
  }

  Future<void> _update(Future<StoryRevision> Function(Backend b) call) async {
    setState(() => _busy = true);
    final backend = AppState.read(context).backend;
    await runAction(context, () async {
      final updated = await call(backend);
      if (mounted) setState(() => _revision = updated);
    });
    if (mounted) setState(() => _busy = false);
  }

  /// 地點 opens the picker, never the device GPS: this build declares no
  /// location permission on any platform (CONTRACT §6 deviation 2).
  Future<void> _pickLocation() async {
    await _saveBody();
    if (!mounted) return;
    final result = await Navigator.of(context).push<PickedLocation>(
      MaterialPageRoute(
        builder: (_) => LocationPickerPage(
          initialLat: _revision.exactLat,
          initialLng: _revision.exactLng,
          initialName: _revision.locationName.isNotEmpty
              ? _revision.locationName
              : null,
          initialPrecision: _revision.locationPrecision,
        ),
      ),
    );
    if (result == null || !mounted) return;
    await _update((b) => b.updateDraft(
          _revision.id,
          lat: result.lat,
          lng: result.lng,
          precision: result.precision,
          locationName: result.name.isNotEmpty ? result.name : null,
        ));
  }

  Future<void> _addImage() async {
    if (_images.length >= Limits.maxImagesPerRevision) return;
    setState(() => _busy = true);
    final backend = AppState.read(context).backend;
    await runAction(context, () async {
      final processed = await pickAndProcessImage();
      if (processed == null) return;
      final image = await backend.addImage(_revision.id, processed);
      if (mounted) setState(() => _images = [..._images, image]);
    });
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _pickDecade() async {
    final decade = await showModalBottomSheet<int>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: MicroLabel('年代'),
            ),
            for (final d in composeDecades)
              ListTile(
                title: Text('$d 年代', style: WallText.body),
                onTap: () => Navigator.pop(context, d),
              ),
          ],
        ),
      ),
    );
    if (decade == null || !mounted) return;
    await _update((b) => b.updateDraft(
          _revision.id,
          eraText: '$decade 年代',
          eraStartYear: decade,
        ));
  }

  Future<void> _saveAndPop() async {
    final navigator = Navigator.of(context);
    await _saveBody();
    if (mounted) navigator.pop();
  }

  Future<void> _continueToSubmit() async {
    final navigator = Navigator.of(context);
    await _saveBody();
    if (!mounted) return;
    // pushReplacement, not push: 補完並送審 is the same act continued, so
    // backing out of §04 belongs on the wall rather than on a half-filled §03.
    await navigator.pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => SubmitReviewPage(revisionId: _revision.id),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The same three checks `submitRevision` runs (title / body / public
    // coordinates), evaluated locally — never by probing the backend.
    final hasTitle = _revision.title.trim().isNotEmpty;
    final hasBody = _bodyController.text.trim().isNotEmpty;
    final hasLocation = _revision.publicLat != null && _revision.publicLng != null;
    final missing = [hasTitle, hasBody, hasLocation].where((ok) => !ok).length;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        await _saveAndPop();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.close),
            tooltip: '關閉',
            onPressed: () => Navigator.maybePop(context),
          ),
          title: const MicroLabel('QUICK CAPTURE · 草稿會保留'),
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('先寫一句就好。', style: WallText.pageTitle),
                const SizedBox(height: 4),
                const Text(
                  '標題、地點和照片都可以稍後再補；離開這頁也會保留草稿。',
                  style: WallText.secondary,
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: TextField(
                    controller: _bodyController,
                    focusNode: _bodyFocus,
                    enabled: _editable,
                    autofocus: true,
                    onChanged: _onBodyChanged,
                    maxLength: Limits.bodyMaxLength,
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    style: const TextStyle(fontSize: 19, height: 34 / 19),
                    decoration: const InputDecoration(
                      hintText: '那天的樣子、聲音、味道…',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _CaptureChip(
                      icon: Icons.place_outlined,
                      label: _revision.locationName.isNotEmpty
                          ? _revision.locationName
                          : '地點',
                      done: hasLocation,
                      onTap: _editable && !_busy ? _pickLocation : null,
                    ),
                    _CaptureChip(
                      icon: Icons.add_photo_alternate_outlined,
                      label: _images.isEmpty ? '照片' : '照片 ${_images.length}',
                      done: _images.isNotEmpty,
                      onTap: _editable &&
                              !_busy &&
                              _images.length < Limits.maxImagesPerRevision
                          ? _addImage
                          : null,
                    ),
                    _CaptureChip(
                      icon: Icons.schedule_outlined,
                      label: _revision.eraText.isNotEmpty
                          ? _revision.eraText
                          : '年代',
                      done: _revision.eraText.isNotEmpty,
                      onTap: _editable && !_busy ? _pickDecade : null,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Panel(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MicroLabel(missing == 0 ? '可以送審了' : '送審前還缺'),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 14,
                        runSpacing: 4,
                        children: [
                          _Requirement(label: '標題', done: hasTitle),
                          _Requirement(label: '內文', done: hasBody),
                          _Requirement(label: '地點', done: hasLocation),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _saveAndPop,
                        child: const Text('存為草稿'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: _continueToSubmit,
                        child: const Text('補完並送審'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// An optional extra on 快速捕捉. Not a [WallFilterChip]: these are actions
/// with an icon and a "已填" state, not a filter.
class _CaptureChip extends StatelessWidget {
  const _CaptureChip({
    required this.icon,
    required this.label,
    required this.done,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool done;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fg = done ? wallScheme.primary : WallColors.chipUnselected;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(22),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44, minWidth: 44, maxWidth: 220),
        child: Center(
          widthFactor: 1,
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(17),
              border: Border.all(
                color: done ? wallScheme.primary : wallScheme.outline,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: fg),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: WallText.label.copyWith(color: fg),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Requirement extends StatelessWidget {
  const _Requirement({required this.label, required this.done});

  final String label;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final color = done ? WallColors.okText : wallScheme.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(done ? Icons.check_circle : Icons.circle_outlined,
            size: 14, color: color),
        const SizedBox(width: 4),
        Text(label, style: WallText.secondary.copyWith(color: color)),
      ],
    );
  }
}
