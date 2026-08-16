// Verifies spec §04「最低驗收條件」:「正規化圖片不保留 EXIF GPS」.
//
// Exercises the pure decode -> resize -> re-encode step
// (`processImageBytes`) directly — the picker itself needs a device and is
// out of scope for a unit test.
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:place_echo/core/backend.dart';
import 'package:place_echo/features/stories/image_pipeline.dart';

/// Builds a JPEG that genuinely carries EXIF GPS tags (plus a couple of
/// other EXIF fields, to check general metadata stripping too), using the
/// `image` package's own EXIF writer.
img.Image _buildSourceImage({
  required int width,
  required int height,
  double latitude = 25.0330,
  double longitude = 121.5654,
}) {
  final image = img.Image(width: width, height: height, numChannels: 3);
  // Non-trivial content so the JPEG encoder has real gradients to compress,
  // rather than a single flat colour.
  for (final pixel in image) {
    pixel.r = pixel.x % 256;
    pixel.g = pixel.y % 256;
    pixel.b = (pixel.x + pixel.y) % 256;
  }
  image.exif.gpsIfd.setGpsLocation(latitude: latitude, longitude: longitude);
  image.exif.imageIfd.software = 'place_echo test fixture';
  return image;
}

void main() {
  group('processImageBytes — EXIF/GPS stripping (spec §04)', () {
    test('source fixture genuinely carries EXIF GPS before processing', () {
      // This is the fixture-sanity check the brief asks for: prove the input
      // actually has GPS tags, so a passing "no GPS in output" assertion
      // below means something.
      final source = _buildSourceImage(width: 800, height: 600);
      final encoded = img.encodeJpg(source, quality: 90);

      // Independent decode, using the image package's own reader — not
      // processImageBytes — to confirm what actually got written to bytes.
      final roundTripped = img.decodeJpg(encoded);
      expect(roundTripped, isNotNull);
      expect(roundTripped!.exif.isEmpty, isFalse);
      expect(roundTripped.exif.gpsIfd.hasGPSLatitude, isTrue);
      expect(roundTripped.exif.gpsIfd.hasGPSLongitude, isTrue);
      expect(roundTripped.exif.gpsIfd.gpsLatitude, closeTo(25.0330, 1e-6));
      expect(roundTripped.exif.gpsIfd.gpsLongitude, closeTo(121.5654, 1e-6));
    });

    test('strips EXIF GPS (and all EXIF) from the processed output', () {
      final source = _buildSourceImage(width: 800, height: 600);
      final sourceBytes = img.encodeJpg(source, quality: 90);
      // Belt-and-braces: re-confirm the exact bytes fed to processImageBytes
      // carry GPS, immediately before processing them.
      final beforeProcessing = img.decodeJpg(sourceBytes)!;
      expect(beforeProcessing.exif.gpsIfd.hasGPSLatitude, isTrue);

      final result = processImageBytes(sourceBytes);

      final output = img.decodeJpg(result.bytes);
      expect(output, isNotNull);
      expect(output!.exif.gpsIfd.hasGPSLatitude, isFalse);
      expect(output.exif.gpsIfd.hasGPSLongitude, isFalse);
      // Stronger than "no GPS": no EXIF survives re-encoding at all. Note:
      // `Image.hasExif` merely reflects whether the decoder *attached* an
      // ExifData object, which it always does (empty or not); the reliable
      // "did this file actually carry metadata" check is `exif.isEmpty`.
      expect(output.exif.isEmpty, isTrue);

      // The APP1/Exif JPEG marker segment itself must be gone from the raw
      // bytes too, not just unreachable through the decoder's object model.
      expect(_containsExifMarker(result.bytes), isFalse);
    });

    test('clamps the long edge to Limits.maxImageLongEdge for an oversized image', () {
      final source = _buildSourceImage(width: 4000, height: 3000);
      final sourceBytes = img.encodeJpg(source, quality: 90);

      final result = processImageBytes(sourceBytes);

      final longEdge = result.width > result.height ? result.width : result.height;
      expect(longEdge, Limits.maxImageLongEdge);
      // Aspect ratio preserved (4000x3000 = 4:3).
      expect(result.width, 2048);
      expect(result.height, 1536);
    });

    test('does not upscale an image already smaller than the cap', () {
      final source = _buildSourceImage(width: 400, height: 300);
      final sourceBytes = img.encodeJpg(source, quality: 90);

      final result = processImageBytes(sourceBytes);

      expect(result.width, 400);
      expect(result.height, 300);
    });

    test('output stays under Limits.maxImageBytes', () {
      // A large, high-entropy source that would otherwise encode above the
      // cap at the default quality, to actually exercise the step-down loop.
      final source = _buildSourceImage(width: 3000, height: 3000);
      final sourceBytes = img.encodeJpg(source, quality: 95);

      final result = processImageBytes(sourceBytes);

      expect(result.bytes.lengthInBytes, lessThanOrEqualTo(Limits.maxImageBytes));
    });

    test('output really is a JPEG (magic bytes + mimeType)', () {
      final source = _buildSourceImage(width: 800, height: 600);
      final sourceBytes = img.encodeJpg(source, quality: 90);

      final result = processImageBytes(sourceBytes);

      expect(result.bytes.length, greaterThanOrEqualTo(3));
      expect(result.bytes[0], 0xFF);
      expect(result.bytes[1], 0xD8);
      expect(result.bytes[2], 0xFF);
      expect(result.mimeType, 'image/jpeg');
      // And it must actually decode as a JPEG, not merely start with the
      // right bytes.
      expect(img.decodeJpg(result.bytes), isNotNull);
    });
  });

  group('processImageBytes — 牆頁縮圖 (spec §6.4)', () {
    test('產生長邊 480px 的縮圖，且不比原圖大', () {
      final source = _buildSourceImage(width: 4000, height: 3000);
      final result = processImageBytes(img.encodeJpg(source, quality: 90));

      expect(result.thumbBytes, isNotNull);
      final thumb = img.decodeJpg(result.thumbBytes!);
      expect(thumb, isNotNull);
      expect(thumb!.width, Limits.thumbLongEdge);
      expect(thumb.height, 360); // 4:3 preserved
      expect(result.thumbBytes!.lengthInBytes,
          lessThan(result.bytes.lengthInBytes));
    });

    test('縮圖同樣不帶 EXIF', () {
      final source = _buildSourceImage(width: 2000, height: 1500);
      final result = processImageBytes(img.encodeJpg(source, quality: 90));

      expect(img.decodeJpg(result.thumbBytes!)!.exif.isEmpty, isTrue);
      expect(_containsExifMarker(result.thumbBytes!), isFalse);
    });

    test('原圖已小於縮圖上限時不重新編碼，直接沿用', () {
      final source = _buildSourceImage(width: 400, height: 300);
      final result = processImageBytes(img.encodeJpg(source, quality: 90));

      expect(result.thumbBytes, same(result.bytes));
    });
  });
}

/// True if the raw JPEG bytes contain an APP1 marker segment whose payload
/// starts with the "Exif\0\0" signature — i.e. an EXIF segment is physically
/// present in the file, regardless of whether a decoder chooses to parse it.
///
/// Properly walks marker segments (using each segment's length field) rather
/// than scanning raw bytes for `0xFF 0xE1`, because that byte pair can occur
/// coincidentally inside non-entropy-coded segment payloads (e.g. huffman/
/// quantization tables) and produce false positives.
bool _containsExifMarker(List<int> bytes) {
  if (bytes.length < 2 || bytes[0] != 0xFF || bytes[1] != 0xD8) return false;
  var i = 2;
  while (i + 1 < bytes.length) {
    if (bytes[i] != 0xFF) {
      // Not aligned on a marker; bail out rather than mis-scan.
      return false;
    }
    final marker = bytes[i + 1];
    // Standalone markers with no length/payload.
    if (marker == 0xD8 || marker == 0xD9 || (marker >= 0xD0 && marker <= 0xD7)) {
      i += 2;
      continue;
    }
    // SOS (start of scan): everything after this is entropy-coded image
    // data, not further marker segments — stop here.
    if (marker == 0xDA) return false;
    if (i + 3 >= bytes.length) return false;
    final length = (bytes[i + 2] << 8) | bytes[i + 3]; // includes the 2 length bytes
    final payloadStart = i + 4;
    if (marker == 0xE1 &&
        payloadStart + 6 <= bytes.length &&
        bytes[payloadStart] == 0x45 && // E
        bytes[payloadStart + 1] == 0x78 && // x
        bytes[payloadStart + 2] == 0x69 && // i
        bytes[payloadStart + 3] == 0x66 && // f
        bytes[payloadStart + 4] == 0x00 &&
        bytes[payloadStart + 5] == 0x00) {
      return true;
    }
    i += 2 + length;
  }
  return false;
}
