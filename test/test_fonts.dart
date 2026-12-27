import 'dart:io';

import 'package:flutter/services.dart';

/// Use real glyph widths instead of the square Ahem test font on every host.
Future<void> loadTestFonts() async {
  final root = Platform.environment['FLUTTER_ROOT']!;
  final font = File(
    '$root/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
  );
  final data = ByteData.sublistView(await font.readAsBytes());
  for (final family in ['Roboto', 'monospace']) {
    final loader = FontLoader(family)..addFont(Future.value(data));
    await loader.load();
  }
}
