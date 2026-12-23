import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:gully_umpire/cv/pipelines/ball_observation.dart';
import 'package:gully_umpire/cv/vision/ball_weights.dart';
import 'package:gully_umpire/cv/vision/luma_frame.dart';

/// Small patch classifier, shared scratch buffers inside one vision isolate.
/// It ranks real motion observations. It cannot create positions in missing frames.
final class BallAppearance {
  static final Float32List _weights = _decode();
  static Float32List _decode() {
    final data = ByteData.sublistView(base64Decode(ballWeights));
    if (data.lengthInBytes != 3169 * 4) throw const FormatException('Invalid ball model');
    return Float32List.fromList(List.generate(3169, (i) => data.getFloat32(i * 4, Endian.little)));
  }

  final _input = Float32List(81);
  final _hidden = Float32List(32);
  final _out = Float32List(16);

  static int _dense(Float32List input, Float32List output, int offset) {
    final bias = offset + input.length * output.length;
    for (int i = 0; i < output.length; i++) {
      double sum = _weights[bias + i];
      for (int j = 0; j < input.length; j++) {
        sum += input[j] * _weights[offset++];
      }
      output[i] = math.max(0.0, sum);
    }
    return bias + output.length;
  }

  /// Centre and diameter in original sensor pixels, pixel zero centred at zero.
  double predict(
    Uint8List source,
    int stride,
    int width,
    int height,
    double x,
    double y,
    double d,
  ) {
    if (d < 3 || !d.isFinite || !x.isFinite || !y.isFinite || width < 2 || height < 2) return 0.5;
    double sum = 0;
    double squares = 0;
    int n = 0;
    for (int i = -4; i <= 4; i++) {
      final sy = (y + i * d / 3).clamp(0.0, height - 1.0);
      final row = math.min(height - 2, sy.floor());
      final fy = sy - row;
      for (int j = -4; j <= 4; j++) {
        final sx = (x + j * d / 3).clamp(0.0, width - 1.0);
        final col = math.min(width - 2, sx.floor());
        final fx = sx - col;
        final k = row * stride + col;
        final a = source[k] + fx * (source[k + 1] - source[k]);
        final b = source[k + stride] + fx * (source[k + stride + 1] - source[k + stride]);
        final value = a + fy * (b - a);
        sum += value;
        squares += value * value;
        _input[n++] = value;
      }
    }
    final mean = sum / n;
    final scale = 1 / math.sqrt(math.max(0, squares / n - mean * mean) + 64);
    for (int i = 0; i < n; i++) {
      _input[i] = (_input[i] - mean) * scale;
    }
    final afterFirst = _dense(_input, _hidden, 0);
    final last = _dense(_hidden, _out, afterFirst);
    double logit = _weights[last + 16];
    for (int i = 0; i < 16; i++) {
      logit += _weights[last + i] * _out[i];
    }
    return 1 / (1 + math.exp(-logit));
  }

  double score(
    BallObservation ball,
    Uint8List source,
    int width,
    int height,
    int stride,
    int rotation,
    LumaSize size,
  ) {
    final u = ball.x * size.width * size.factor;
    final v = ball.y * size.height * size.factor;
    final (x, y) = switch (rotation % 360) {
      90 => (v, height - u),
      180 => (width - u, height - v),
      270 => (width - v, u),
      _ => (u, v),
    };
    return predict(
      source,
      stride,
      width,
      height,
      x - 0.5,
      y - 0.5,
      ball.diameter * size.height * size.factor,
    );
  }
}
