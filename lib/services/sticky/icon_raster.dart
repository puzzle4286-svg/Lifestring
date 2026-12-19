import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// Side of the square icon bitmaps sent to the Sticky, in pixels (its grid tile is 120 x 60).
const int stickyIconPx = 40;

/// Turns an activity icon into the Sticky's 1-bit bitmap (see [StateIcon]).
abstract interface class IconRasterizer {
  /// Rows top to bottom, `(stickyIconPx + 7) ~/ 8` bytes each, MSB first, 1 = ink. Null if it cannot be drawn.
  Future<Uint8List?> rasterize(IconData icon);
}

/// Draws the icon with Flutter, exactly as the grid tile does, then thresholds it to one bit.
class FlutterIconRasterizer implements IconRasterizer {
  final _cache = <IconData, Uint8List?>{};

  @override
  Future<Uint8List?> rasterize(IconData icon) async {
    if (_cache.containsKey(icon)) return _cache[icon];
    Uint8List? bits;
    try {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final painter = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(icon.codePoint),
          style: TextStyle(
            inherit: false,
            color: const Color(0xFF000000),
            fontSize: stickyIconPx.toDouble(),
            fontFamily: icon.fontFamily,
            package: icon.fontPackage,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(
        canvas,
        Offset(
          (stickyIconPx - painter.width) / 2,
          (stickyIconPx - painter.height) / 2,
        ),
      );
      final image = await recorder.endRecording().toImage(
        stickyIconPx,
        stickyIconPx,
      );
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      if (data != null) bits = packBitmap(data.buffer.asUint8List());
    } catch (_) {
      bits = null;
    }
    _cache[icon] = bits;
    return bits;
  }
}

/// Packs a square RGBA image of [stickyIconPx] pixels into 1 bit per pixel: ink where it is at least half opaque.
Uint8List packBitmap(Uint8List rgba) {
  const rowBytes = (stickyIconPx + 7) ~/ 8;
  final out = Uint8List(rowBytes * stickyIconPx);
  for (var y = 0; y < stickyIconPx; y++) {
    for (var x = 0; x < stickyIconPx; x++) {
      if (rgba[(y * stickyIconPx + x) * 4 + 3] >= 128) {
        out[y * rowBytes + x ~/ 8] |= 0x80 >> (x % 8);
      }
    }
  }
  return out;
}
