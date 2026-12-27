import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:my_flutter_app/data_saver.dart';
import 'package:my_flutter_app/report_image_compression.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Data Saver persists and reduces tile prefetch, zoom and automatic retries',
    () async {
      SharedPreferences.setMockInitialValues({});
      final saver = DataSaver();
      await saver.restore();
      expect(saver.value, isTrue);
      expect(saver.panBuffer(2), 0);
      expect(saver.maxNativeZoom, 18);
      expect(saver.retryInterval, const Duration(minutes: 15));
      await saver.setEnabled(false);
      final restored = DataSaver();
      await restored.restore();
      expect(restored.value, isFalse);
      expect(restored.panBuffer(1), 1);
      expect(restored.maxNativeZoom, 20);
      expect(restored.retryInterval, const Duration(minutes: 1));
      saver.dispose();
      restored.dispose();
    },
  );

  test(
    'Compressed upload is smaller, decodable and leaves the source intact',
    () async {
      final testPhoto = img.Image(width: 960, height: 540);
      final rng = Random(7);
      for (final pixel in testPhoto) {
        final gray = 40 + rng.nextInt(155);
        pixel
          ..r = gray
          ..g = gray + 3
          ..b = gray - 2;
      }
      final source = img.encodePng(testPhoto);
      final saved = Uint8List.fromList(source);
      expect(await reportUploadBytes(source, saveData: false), same(source));
      final upload = await reportUploadBytes(source, saveData: true);
      expect(upload.length, lessThan(source.length));
      expect(source, orderedEquals(saved));
      final decoded = img.decodeJpg(upload)!;
      expect((decoded.width, decoded.height), (800, 450));
    },
  );

  test('Small and unrecognized uploads pass through', () async {
    final tiny = Uint8List.fromList([0, 1, 2]);
    expect(await reportUploadBytes(tiny, saveData: true), same(tiny));
    final invalid = Uint8List(40 * 1024);
    expect(
      await reportUploadBytes(invalid, saveData: true),
      orderedEquals(invalid),
    );
  });
}
