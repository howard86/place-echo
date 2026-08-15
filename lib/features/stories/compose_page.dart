import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/backend.dart';
import '../../core/models.dart';
import '../../core/ui.dart';
import '../map/location_picker.dart';
import 'image_pipeline.dart';

/// Draft editor for a single story revision (spec §03 撰寫與送審).
class ComposePage extends StatefulWidget {
  const ComposePage({super.key, required this.revisionId});

  final String revisionId;

  @override
  State<ComposePage> createState() => _ComposePageState();
}

class _ComposePageState extends State<ComposePage> {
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
          _ComposeEditor(initialRevision: data.$1, initialImages: data.$2),
    );
  }
}

class _ComposeEditor extends StatefulWidget {
  const _ComposeEditor({
    required this.initialRevision,
    required this.initialImages,
  });

  final StoryRevision initialRevision;
  final List<StoryImage> initialImages;

  @override
  State<_ComposeEditor> createState() => _ComposeEditorState();
}

class _ComposeEditorState extends State<_ComposeEditor> {
  late StoryRevision _revision;
  late List<StoryImage> _images;

  late final TextEditingController _titleController;
  late final TextEditingController _eraController;
  late final TextEditingController _bodyController;
  late final TextEditingController _locationNameController;

  final _titleFocus = FocusNode();
  final _eraFocus = FocusNode();
  final _bodyFocus = FocusNode();
  final _locationNameFocus = FocusNode();

  bool _saving = false;
  bool _uploadingImage = false;

  bool get _editable => _revision.isEditable;

  @override
  void initState() {
    super.initState();
    _revision = widget.initialRevision;
    _images = List.of(widget.initialImages);
    _titleController = TextEditingController(text: _revision.title);
    _eraController = TextEditingController(text: _revision.eraText);
    _bodyController = TextEditingController(text: _revision.body);
    _locationNameController = TextEditingController(
      text: _revision.locationName,
    );

    for (final node in [
      _titleFocus,
      _eraFocus,
      _bodyFocus,
      _locationNameFocus,
    ]) {
      node.addListener(() {
        if (!node.hasFocus) _save();
      });
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _eraController.dispose();
    _bodyController.dispose();
    _locationNameController.dispose();
    _titleFocus.dispose();
    _eraFocus.dispose();
    _bodyFocus.dispose();
    _locationNameFocus.dispose();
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
        eraText: _eraController.text,
        locationName: _locationNameController.text,
        lat: _revision.exactLat,
        lng: _revision.exactLng,
        precision: _revision.locationPrecision,
      );
      if (mounted) setState(() => _revision = updated);
    }, successMessage: announce ? '草稿已儲存。' : null);
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _pickLocation() async {
    final result = await Navigator.of(context).push<PickedLocation>(
      MaterialPageRoute(
        builder: (_) => LocationPickerPage(
          initialLat: _revision.exactLat,
          initialLng: _revision.exactLng,
          initialName: _locationNameController.text.isNotEmpty
              ? _locationNameController.text
              : null,
        ),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _revision.exactLat = result.lat;
      _revision.exactLng = result.lng;
      if (_locationNameController.text.isEmpty) {
        _locationNameController.text = result.name;
      }
    });
    await _save();
  }

  Future<void> _setPrecision(LocationPrecision precision) async {
    setState(() => _revision.locationPrecision = precision);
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
    if (ok && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        await _save();
        if (mounted) navigator.pop();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('編輯故事')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
          children: [
            if (!_editable)
              Card(
                color: Theme.of(context).colorScheme.secondaryContainer,
                child: const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('此版本目前無法編輯。'),
                ),
              ),
            const SizedBox(height: 8),
            TextField(
              controller: _titleController,
              focusNode: _titleFocus,
              enabled: _editable,
              maxLength: Limits.titleMaxLength,
              decoration: const InputDecoration(
                labelText: '標題',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _eraController,
              focusNode: _eraFocus,
              enabled: _editable,
              maxLength: Limits.eraMaxLength,
              decoration: const InputDecoration(
                labelText: '年代或日期文字',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _bodyController,
              focusNode: _bodyFocus,
              enabled: _editable,
              maxLength: Limits.bodyMaxLength,
              minLines: 6,
              maxLines: 14,
              decoration: const InputDecoration(
                labelText: '內文',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _locationNameController,
              focusNode: _locationNameFocus,
              enabled: _editable,
              maxLength: Limits.locationNameMaxLength,
              decoration: const InputDecoration(
                labelText: '地點名稱',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _revision.exactLat != null && _revision.exactLng != null
                        ? '座標：${_revision.exactLat!.toStringAsFixed(5)}, ${_revision.exactLng!.toStringAsFixed(5)}'
                        : '尚未選擇地點座標',
                  ),
                ),
                OutlinedButton(
                  onPressed: _editable ? _pickLocation : null,
                  child: const Text('選擇地點'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text('位置精度', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            SegmentedButton<LocationPrecision>(
              segments: [
                for (final p in LocationPrecision.values)
                  ButtonSegment(value: p, label: Text(precisionLabel(p))),
              ],
              selected: {_revision.locationPrecision},
              onSelectionChanged: _editable
                  ? (selected) => _setPrecision(selected.first)
                  : null,
            ),
            const SizedBox(height: 4),
            Text(
              '公開地圖上的位置會依所選精度模糊至固定網格，以保護你的隱私。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Text('圖片', style: Theme.of(context).textTheme.titleSmall),
                const Spacer(),
                Text(
                  '${_images.length}/${Limits.maxImagesPerRevision}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 96,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final image in _images)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: StoredImage(
                              backend: AppState.read(context).backend,
                              storagePath: image.storagePath,
                              width: 96,
                              height: 96,
                            ),
                          ),
                          if (_editable)
                            Positioned(
                              top: 0,
                              right: 0,
                              child: GestureDetector(
                                onTap: () => _removeImage(image),
                                child: const CircleAvatar(
                                  radius: 12,
                                  backgroundColor: Colors.black54,
                                  child: Icon(
                                    Icons.close,
                                    size: 16,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (_editable && _images.length < Limits.maxImagesPerRevision)
                    InkWell(
                      onTap: _uploadingImage ? null : _addImage,
                      child: Container(
                        width: 96,
                        height: 96,
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: Theme.of(context).colorScheme.outline,
                          ),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Center(
                          child: _uploadingImage
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.add_photo_alternate_outlined),
                                    Text(
                                      '加入圖片',
                                      style: TextStyle(fontSize: 11),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            if (_editable) ...[
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving ? null : () => _save(announce: true),
                      child: Text(_saving ? '儲存中…' : '儲存草稿'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _saving ? null : _submit,
                      child: const Text('送出審核'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
