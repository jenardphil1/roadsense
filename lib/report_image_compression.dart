import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Compress an upload copy only. Detection coordinates and the annotated
/// original on disk remain untouched, including when a queued upload retries.
Future<Uint8List> reportUploadBytes(
  Uint8List original, {
  required bool saveData,
}) async {
  if (!saveData || original.length < 32 * 1024) return original;
  return compute(
    _smallerJpeg,
    original,
    debugLabel: 'Report photo compression',
  );
}

Uint8List _smallerJpeg(Uint8List original) {
  try {
    final decoded = img.decodeImage(original);
    if (decoded == null) return original;
    final image = img.bakeOrientation(decoded);
    const limit = 800;
    final scaled = image.width <= limit && image.height <= limit
        ? image
        : img.copyResize(
            image,
            width: image.width >= image.height ? limit : null,
            height: image.height > image.width ? limit : null,
            interpolation: img.Interpolation.average,
          );
    final bytes = img.encodeJpg(scaled, quality: 78);
    return bytes.length < original.length ? bytes : original;
  } catch (_) {
    return original;
  }
}
