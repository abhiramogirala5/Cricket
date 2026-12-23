import 'dart:typed_data';

import 'package:gully_umpire/cv/live/replay_codec.dart';
import 'package:gully_umpire/cv/vision/luma_frame.dart';

/// Convert the decoder stream to the same random-access format as a live
/// replay. Preserve variable frame intervals, applying sensor rotation once.
Uint8List packClip(Uint8List raw) {
  if (raw.length < 4 || raw.length > 29 * 1024 * 1024) {
    throw const FormatException('Invalid clip length');
  }
  final data = ByteData.sublistView(raw);
  final rotation = data.getInt32(0);
  if (![0, 90, 180, 270].contains(rotation)) {
    throw const FormatException('Unsupported rotation');
  }
  final frames = <LumaFrame>[];
  int pos = 4;
  while (pos < raw.length) {
    if (pos + 12 > raw.length) throw const FormatException('Truncated frame');
    final t = data.getInt32(pos);
    final w = data.getInt32(pos + 4);
    final h = data.getInt32(pos + 8);
    pos += 12;
    if (w < 8 ||
        h < 8 ||
        w > 640 ||
        h > 640 ||
        t < 0 ||
        t >= 4000 ||
        (frames.isNotEmpty && t <= frames.last.timestampMs) ||
        frames.length >= 180 ||
        pos + w * h > raw.length) {
      throw const FormatException('Invalid video frame');
    }
    final src = Uint8List.sublistView(raw, pos, pos + w * h);
    pos += w * h;
    final size = LumaConverter.outputSize(
      srcWidth: w,
      srcHeight: h,
      rotationDegrees: rotation,
      targetLongSide: 640,
    );
    final pixels = rotation == 0 ? src : Uint8List(w * h);
    if (rotation != 0) {
      LumaConverter.convert(
        source: src,
        srcWidth: w,
        srcHeight: h,
        rowStride: w,
        rotationDegrees: rotation,
        size: size,
        out: pixels,
      );
    }
    frames.add(LumaFrame(width: size.width, height: size.height, timestampMs: t, pixels: pixels));
  }
  if (frames.length < 2) throw const FormatException('Clip is too short');
  return ReplayCodec.encode(frames);
}
