import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import '../../core/backend.dart';

/// Picks a photo and normalises it for upload (spec §03.6 圖片):
/// downscaled to [Limits.maxImageLongEdge], re-encoded as JPEG under
/// [Limits.maxImageBytes], with EXIF (including GPS) stripped.
///
/// Returns null if the user cancelled the picker.
Future<ProcessedImage?> pickAndProcessImage({
  ImageSource source = ImageSource.gallery,
}) async {
  final picked = await ImagePicker().pickImage(source: source);
  if (picked == null) return null;

  final bytes = await picked.readAsBytes();
  return processImageBytes(bytes);
}

/// Pure decode -> resize -> re-encode step, split out from
/// [pickAndProcessImage] so it can be exercised directly in tests without a
/// device photo picker.
ProcessedImage processImageBytes(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw BackendException(
      BackendErrorCode.unsupportedMediaType,
      '無法讀取這個圖片檔案，請換一張再試。',
    );
  }

  // copyResize bakes EXIF orientation into the pixel buffer itself before
  // resizing, so the output looks correct even once EXIF is dropped below.
  final longEdge = decoded.width > decoded.height
      ? decoded.width
      : decoded.height;
  var resized = decoded;
  if (longEdge > Limits.maxImageLongEdge) {
    resized = decoded.width >= decoded.height
        ? img.copyResize(decoded, width: Limits.maxImageLongEdge)
        : img.copyResize(decoded, height: Limits.maxImageLongEdge);
  }

  // Re-encoding a freshly decoded pixel buffer through encodeJpg is what
  // actually strips metadata: nothing but pixels crosses into the output. We
  // also clear the exif object explicitly so a carried-over instance (e.g. if
  // resizing was skipped) can never reach the encoder.
  resized.exif.clear();

  const qualities = [85, 75, 65, 55];
  Uint8List out = img.encodeJpg(resized, quality: qualities.first);
  for (final q in qualities.skip(1)) {
    if (out.lengthInBytes <= Limits.maxImageBytes) break;
    out = img.encodeJpg(resized, quality: q);
  }
  if (out.lengthInBytes > Limits.maxImageBytes) {
    throw BackendException(
      BackendErrorCode.imageTooLarge,
      '圖片壓縮後仍超過 ${Limits.maxImageBytes ~/ (1024 * 1024)} MB 上限，請換一張圖片。',
    );
  }

  return ProcessedImage(
    bytes: out,
    width: resized.width,
    height: resized.height,
    mimeType: 'image/jpeg',
    thumbBytes: _encodeThumb(resized, out),
  );
}

/// The wall shows up to 30 tiles at once, so it gets a 480px derivative
/// instead of the 2048px original (spec §6.4 a). Encoded from the same
/// already-EXIF-cleared buffer, so the thumbnail can't reintroduce metadata.
Uint8List _encodeThumb(img.Image resized, Uint8List full) {
  final longEdge =
      resized.width > resized.height ? resized.width : resized.height;
  // Already smaller than a thumbnail: re-encoding would only lose quality.
  if (longEdge <= Limits.thumbLongEdge) return full;
  final thumb = resized.width >= resized.height
      ? img.copyResize(resized, width: Limits.thumbLongEdge)
      : img.copyResize(resized, height: Limits.thumbLongEdge);
  return img.encodeJpg(thumb, quality: 80);
}
