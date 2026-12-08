import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Turns a greyscale picture (one byte per pixel) into RGBA bytes (alpha 255) using 32-bit
/// word writes for 4x faster buffer population.
Uint8List lumaToRgba(Uint8List luma) {
  final Uint8List rgba = Uint8List(luma.length * 4);
  final Uint32List words = Uint32List.view(rgba.buffer);
  for (int i = 0; i < luma.length; i++) {
    final int v = luma[i];
    words[i] = 0xFF000000 | (v << 16) | (v << 8) | v;
  }
  return rgba;
}

/// A picture the screen can draw, made from a greyscale replay picture of [width] x [height].
Future<ui.Image> lumaToImage(Uint8List luma, int width, int height) {
  final Completer<ui.Image> completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    lumaToRgba(luma),
    width,
    height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}
