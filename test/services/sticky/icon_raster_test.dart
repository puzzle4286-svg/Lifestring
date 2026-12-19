import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:time_tracker/services/sticky/icon_raster.dart';

void main() {
  test('packBitmap sets a bit where the pixel is at least half opaque', () {
    final rgba = Uint8List(stickyIconPx * stickyIconPx * 4);
    void put(int x, int y, int alpha) =>
        rgba[(y * stickyIconPx + x) * 4 + 3] = alpha;
    put(0, 0, 255);
    put(9, 0, 128);
    put(10, 0, 127); // too faint
    put(39, 39, 200);

    final bits = packBitmap(rgba);

    const rowBytes = 5;
    expect(bits.length, rowBytes * stickyIconPx);
    expect(bits[0], 0x80); // x = 0 is the top bit of byte 0
    expect(bits[1], 0x40); // x = 9 is the second bit of byte 1
    expect(bits[2], 0); // x = 10 stays blank
    expect(bits[39 * rowBytes + 4], 0x01); // x = 39 is the last bit of byte 4
    expect(bits.where((b) => b != 0).length, 3);
  });

  testWidgets('draws a real icon: some ink, mostly blank, inside the box', (
    tester,
  ) async {
    // flutter test draws every icon as a box unless the real font is loaded.
    final root = Platform.environment['FLUTTER_ROOT'];
    final font = File(
      '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (root == null || !font.existsSync()) {
      markTestSkipped('Flutter SDK icon font not found');
      return;
    }
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(font.readAsBytesSync())));
    await tester.runAsync(loader.load);
    final bits = await tester.runAsync(
      () => FlutterIconRasterizer().rasterize(Icons.work_outline),
    );

    expect(bits, isNotNull);
    var ink = 0;
    for (final b in bits!) {
      for (var i = 0; i < 8; i++) {
        if (b & (0x80 >> i) != 0) ink++;
      }
    }
    expect(ink, greaterThan(60));
    expect(ink, lessThan(stickyIconPx * stickyIconPx ~/ 2));
    expect(bits[0], 0); // top-left corner is empty
  });
}
