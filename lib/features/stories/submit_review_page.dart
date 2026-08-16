import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/backend.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import '../../core/widgets.dart';
import '../../theme.dart';
import '../map/location_picker.dart';
import 'image_pipeline.dart';

/// The decade stops offered by 快速捕捉 and 補完並送審. Nothing in the backend
/// enumerates decades, and the seed data is all post-war Taipei.
/// ponytail: hardcoded; swap for a backend-derived list if the corpus widens.
const List<int> composeDecades = [1950, 1960, 1970, 1980, 1990, 2000];

/// 補完並送審 (spec §04): fills in everything 快速捕捉 skipped, then submits.
///
/// The 位置精度 selector no longer lives here — it moved into
/// [LocationPickerPage], which returns it on [PickedLocation.precision].
class SubmitReviewPage extends StatefulWidget {
  const SubmitReviewPage({super.key, required this.revisionId});

  final String revisionId;

  @override
  State<SubmitReviewPage> createState() => _SubmitReviewPageState();
}

class _SubmitReviewPageState extends State<SubmitReviewPage> {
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
          _SubmitReviewEditor(initialRevision: data.$1, initialImages: data.$2),
    );
  }
}

class _SubmitReviewEditor extends StatefulWidget {
  const _SubmitReviewEditor({
    required this.initialRevision,
    required this.initialImages,
  });

  final StoryRevision initialRevision;
  final List<StoryImage> initialImages;

  @override
  State<_SubmitReviewEditor> createState() => _SubmitReviewEditorState();
}

class _SubmitReviewEditorState extends State<_SubmitReviewEditor> {
  late StoryRevision _revision;
  late List<StoryImage> _images;

  late final TextEditingController _titleController;
  late final TextEditingController _bodyController;

  final _titleFocus = FocusNode();
  final _bodyFocus = FocusNode();

  bool _saving = false;
  bool _uploadingImage = false;

  bool get _editable => _revision.isEditable;

  @override
  void initState() {
    super.initState();
    _revision = widget.initialRevision;
    _images = List.of(widget.initialImages);
    _titleController = TextEditingController(text: _revision.title);
    _bodyController = TextEditingController(text: _revision.body);

    for (final node in [_titleFocus, _bodyFocus]) {
      node.addListener(() {
        if (!node.hasFocus) _save();
      });
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    _titleFocus.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  Future<void> _save({bool announce = false}) async {
    if (!_editable) return;
    setState(() => _saving = true);
    final backend = AppState.read(context).backend;
    await runAction(context, () async {
      final updated = await backend.updateDraft(
        _revision.id,
        title: _titleController.text,
        body: _bodyController.text,
        eraText: _revision.eraText,
        eraStartYear: _revision.eraStartYear,
        locationName: _revision.locationName,
        lat: _revision.exactLat,
        lng: _revision.exactLng,
        precision: _revision.locationPrecision,
      );
      if (mounted) setState(() => _revision = updated);
    }, successMessage: announce ? '草稿已儲存。' : null);
    if (mounted) setState(() => _saving = false);
  }

  /// Writes the era text and its decade key together. `startYear` may be null:
  /// the backend then re-derives it from `eraText` with [parseEraStartYear],
  /// which is exactly「沒有可解析的年份」.
  Future<void> _setEra(String eraText, int? startYear) async {
    setState(() {
      _revision.eraText = eraText;
      _revision.eraStartYear = startYear;
    });
    await _save();
  }

  Future<void> _pickDecade(int decade) => _setEra('$decade 年代', decade);

  Future<void> _enterEraText() async {
    final controller = TextEditingController(text: _revision.eraText);
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('填年份'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: Limits.eraMaxLength,
          decoration: const InputDecoration(
            labelText: '年代或日期文字',
            hintText: '例：1975 年、1970 年代',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('確認'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (text == null || !mounted) return;
    await _setEra(text, parseEraStartYear(text));
  }

  Future<void> _pickLocation() async {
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
    setState(() {
      _revision.exactLat = result.lat;
      _revision.exactLng = result.lng;
      _revision.locationPrecision = result.precision;
      if (result.name.isNotEmpty) _revision.locationName = result.name;
    });
    await _save();
  }

  Future<void> _addImage() async {
    if (_images.length >= Limits.maxImagesPerRevision) return;
    setState(() => _uploadingImage = true);
    final backend = AppState.read(context).backend;
    await runAction(context, () async {
      final processed = await pickAndProcessImage();
      if (processed == null) return;
      final image = await backend.addImage(_revision.id, processed);
      if (mounted) setState(() => _images = [..._images, image]);
    });
    if (mounted) setState(() => _uploadingImage = false);
  }

  Future<void> _removeImage(StoryImage image) async {
    final backend = AppState.read(context).backend;
    final ok = await runAction(context, () => backend.removeImage(image.id));
    if (ok && mounted) {
      setState(() => _images = _images.where((i) => i.id != image.id).toList());
    }
  }

  /// Long-press menu instead of a corner ×: a 24px close badge never clears the
  /// 44px hit-target floor (spec §7 命中區).
  Future<void> _imageMenu(StoryImage image, Offset globalPosition) async {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        globalPosition.dx,
        globalPosition.dy,
        overlay.size.width - globalPosition.dx,
        overlay.size.height - globalPosition.dy,
      ),
      items: const [
        PopupMenuItem(value: 'remove', child: Text('刪除照片')),
      ],
    );
    if (selected == 'remove' && mounted) await _removeImage(image);
  }

  Future<void> _submit() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('送出審核'),
        content: const Text('送審後不可修改，核准前不會公開。確定要送出嗎？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('送出'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _save();
    if (!mounted) return;
    final backend = AppState.read(context).backend;
    final ok = await runAction(
      context,
      () => backend.submitRevision(_revision.id),
      successMessage: '已送出審核，核准前不會公開。',
    );
    // A bare pop: reached from 我的投稿 → 修改 it lands back on 我的投稿, and
    // reached from 快速捕捉 it lands back on the wall. Popping to a page the
    // user never opened would be worse.
    if (ok && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final selectedDecade = _revision.eraStartYear == null
        ? null
        : (_revision.eraStartYear! ~/ 10) * 10;
    final hasCoordinates =
        _revision.exactLat != null && _revision.exactLng != null;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        await _save();
        if (mounted) navigator.pop();
      },
      child: Scaffold(
        appBar: AppBar(title: const MicroLabel('BEFORE SUBMIT · 草稿已存')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
          children: [
            if (!_editable)
              const Panel(child: Text('此版本目前無法編輯。', style: WallText.body)),
            if (!_editable) const SizedBox(height: 16),

            // 標題 must stay the FIRST TextField in this subtree: the
            // integration suite types the new title into
            // `find.byType(TextField).first` within this page.
            TextField(
              controller: _titleController,
              focusNode: _titleFocus,
              enabled: _editable,
              maxLength: Limits.titleMaxLength,
              style: WallText.sectionTitle,
              decoration: const InputDecoration(labelText: '標題'),
            ),
            const SizedBox(height: 16),

            const MicroLabel('年代'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final decade in composeDecades)
                  WallFilterChip(
                    label: '${decade}s',
                    selected: selectedDecade == decade,
                    onTap: _editable ? () => _pickDecade(decade) : () {},
                  ),
                WallFilterChip(
                  label: '填年份',
                  selected: false,
                  onTap: _editable ? _enterEraText : () {},
                ),
              ],
            ),
            if (_revision.eraText.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('目前年代：${_revision.eraText}', style: WallText.secondary),
            ],
            if (_revision.eraText.isNotEmpty && _revision.eraStartYear == null)
              Text(
                '這段文字沒有可辨識的年份，這篇故事不會出現在年代篩選中。',
                style: WallText.secondary.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            const SizedBox(height: 16),

            TextField(
              controller: _bodyController,
              focusNode: _bodyFocus,
              enabled: _editable,
              maxLength: Limits.bodyMaxLength,
              minLines: 6,
              maxLines: 14,
              style: WallText.body,
              decoration: const InputDecoration(labelText: '內文'),
            ),
            const SizedBox(height: 16),

            MicroLabel('照片 ${_images.length} / ${Limits.maxImagesPerRevision}'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final image in _images)
                  GestureDetector(
                    onLongPressStart: _editable
                        ? (details) => _imageMenu(image, details.globalPosition)
                        : null,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: StoredImage(
                        backend: AppState.read(context).backend,
                        storagePath: image.storagePath,
                        width: 96,
                        height: 96,
                        cacheWidth: 96,
                      ),
                    ),
                  ),
                if (_editable && _images.length < Limits.maxImagesPerRevision)
                  InkWell(
                    onTap: _uploadingImage ? null : _addImage,
                    child: Container(
                      width: 96,
                      height: 96,
                      decoration: BoxDecoration(
                        border: Border.all(color: WallColors.hairlineStrong),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Center(
                        child: _uploadingImage
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.add_photo_alternate_outlined),
                                  SizedBox(height: 4),
                                  Text('加入圖片', style: TextStyle(fontSize: 11)),
                                ],
                              ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              '上傳前會移除 EXIF（含 GPS），並將長邊縮到 2048px。長按照片可刪除。',
              style: WallText.secondary,
            ),
            const SizedBox(height: 16),

            const MicroLabel('地點'),
            const SizedBox(height: 8),
            Panel(
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      hasCoordinates
                          ? [
                              if (_revision.locationName.isNotEmpty)
                                _revision.locationName,
                              precisionLabel(_revision.locationPrecision),
                            ].join(' · ')
                          : '尚未選擇地點座標',
                      style: WallText.body,
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _editable ? _pickLocation : null,
                    child: Text(hasCoordinates ? '更改' : '選擇地點'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            if (_editable) ...[
              FilledButton(
                onPressed: _saving ? null : _submit,
                child: const Text('送出審核'),
              ),
              const SizedBox(height: 8),
              const Center(
                child: Text('送審後不可修改，核准前不會公開。', style: WallText.secondary),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _saving ? null : () => _save(announce: true),
                child: Text(_saving ? '儲存中…' : '儲存草稿'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
