import 'dart:typed_data';
import 'dart:ui' as ui;

/// Computes a 64-bit difference perceptual hash (dHash) as a 16-character
/// lowercase hexadecimal string from an image's encoded bytes.
///
/// Shrinks the image to a 9x8 grayscale luminance grid and compares each pixel
/// to its immediate neighbor to the right (`left > right`), catching exact or
/// near-identical road defect photos even when GPS drifts or photos are
/// re-compressed.
Future<String?> computeImageDHashHex(Uint8List bytes) async {
  if (bytes.isEmpty) return null;
  ui.Codec? codec;
  ui.Image? image;
  try {
    codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: 9,
      targetHeight: 8,
    );
    final frame = await codec.getNextFrame();
    image = frame.image;
    final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (byteData == null || byteData.lengthInBytes < 9 * 8 * 4) return null;

    final rgba = byteData.buffer.asUint8List();
    final luma = List<int>.filled(9 * 8, 0, growable: false);
    for (int i = 0; i < 9 * 8; i++) {
      final offset = i * 4;
      final r = rgba[offset];
      final g = rgba[offset + 1];
      final b = rgba[offset + 2];
      luma[i] = (299 * r + 587 * g + 114 * b) ~/ 1000;
    }
    return dHashFromLumaGrid(luma);
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
  }
}

/// Computes the 16-char lowercase hex 64-bit dHash from a 9x8 (length 72)
/// row-major grayscale luminance array.
String dHashFromLumaGrid(List<int> luma9x8) {
  if (luma9x8.length != 72) {
    throw ArgumentError.value(luma9x8.length, 'luma9x8.length', 'Expected 72');
  }
  final out = StringBuffer();
  int nibble = 0;
  int nibbleBit = 0;

  for (int y = 0; y < 8; y++) {
    final rowOffset = y * 9;
    for (int x = 0; x < 8; x++) {
      final bit = luma9x8[rowOffset + x] > luma9x8[rowOffset + x + 1] ? 1 : 0;
      nibble = (nibble << 1) | bit;
      nibbleBit++;
      if (nibbleBit == 4) {
        out.write(nibble.toRadixString(16));
        nibble = 0;
        nibbleBit = 0;
      }
    }
  }
  return out.toString();
}

/// Returns the popcount (number of `1` bits in `0..64`) for a valid 16-char
/// hex dHash, or `null` if invalid/empty.
int? dHashBitCount(String hex) {
  final h = hex.trim().toLowerCase();
  if (h.length != 16) return null;
  int ones = 0;
  for (int i = 0; i < 16; i++) {
    final parsed = int.tryParse(h[i], radix: 16);
    if (parsed == null) return null;
    int v = parsed;
    while (v != 0) {
      ones += v & 1;
      v >>= 1;
    }
  }
  return ones;
}

/// Rejects degenerate nearly-all-zero or nearly-all-one hashes (such as flat
/// uniform asphalt shadows or solid frames) that falsely match unrelated photos.
bool hasReliableDHashEntropy(String hex) {
  final ones = dHashBitCount(hex);
  if (ones == null) return false;
  return ones >= 8 && ones <= 56;
}

/// Returns the Hamming distance (`0..64`) between two 16-character hex dHashes,
/// or `null` if either string is invalid/empty.
int? dHashHammingDistance(String a, String b) {
  final ha = a.trim().toLowerCase();
  final hb = b.trim().toLowerCase();
  if (ha.length != 16 || hb.length != 16) return null;

  int dist = 0;
  for (int i = 0; i < 16; i++) {
    final va = int.tryParse(ha[i], radix: 16);
    final vb = int.tryParse(hb[i], radix: 16);
    if (va == null || vb == null) return null;
    int xor = va ^ vb;
    while (xor != 0) {
      dist += xor & 1;
      xor >>= 1;
    }
  }
  return dist;
}

/// Returns perceptual photo similarity in percent (`0..100`) for two valid
/// 16-character hex dHashes, or `null` if invalid.
int? dHashSimilarityPercent(String a, String b) {
  final dist = dHashHammingDistance(a, b);
  if (dist == null) return null;
  return (((64 - dist) * 100) / 64).round().clamp(0, 100);
}
