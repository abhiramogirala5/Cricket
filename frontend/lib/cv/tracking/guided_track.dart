import 'dart:math' as math;
import 'dart:typed_data';

import 'package:gully_umpire/cv/geometry/point2d.dart';
import 'package:gully_umpire/cv/live/replay_codec.dart';

/// Local zero-mean normalized cross-correlation (OpenCV TM_CCOEFF_NORMED)
/// between two user-selected pictures. The straight line only limits where
/// to search. Every returned centre must be supported by image pixels.
abstract final class GuidedTrack {
  static const maxIntervals = 12;
  static const maxDurationMs = 500;

  static Map<int, Point2D> between(
    ReplayReader reader,
    int start,
    Point2D from,
    int end,
    Point2D to,
  ) {
    final w = reader.width, h = reader.height;
    if (start < 0 ||
        end >= reader.frameCount ||
        end - start < 2 ||
        end - start > maxIntervals ||
        ![from.x, from.y, to.x, to.y].every((v) => v >= 0 && v < 1)) {
      return {};
    }
    final t0 = reader.timestampOf(start);
    final span = reader.timestampOf(end) - t0;
    if (span <= 0 || span > maxDurationMs) return {};
    final r = (math.max(w, h) / 128).round().clamp(3, 7);
    final search = 2 * r;
    final dx = (to.x - from.x) * w, dy = (to.y - from.y) * h;
    if (dx * dx + dy * dy < 4 * r * r) return {};
    bool fits(int x, int y) => x >= r && x < w - r && y >= r && y < h - r;
    final n = (2 * r + 1) * (2 * r + 1);
    final patch = Float64List(n);
    // Normalize a small patch once and correlate it against both anchors.
    bool read(Uint8List pixels, int x, int y) {
      if (!fits(x, y)) return false;
      double sum = 0, sq = 0;
      int k = 0;
      for (int j = y - r; j <= y + r; j++) {
        for (int i = x - r; i <= x + r; i++) {
          final value = pixels[j * w + i];
          patch[k++] = value.toDouble();
          sum += value;
          sq += value * value;
        }
      }
      final norm = math.sqrt(math.max(0, sq - sum * sum / n));
      if (norm < 8 * math.sqrt(n)) return false;
      final mean = sum / n;
      for (int i = 0; i < n; i++) {
        patch[i] = (patch[i] - mean) / norm;
      }
      return true;
    }

    if (!read(reader.frame(start), (from.x * w).floor(), (from.y * h).floor())) {
      return {};
    }
    final a = Float64List.fromList(patch);
    // Decode in order once. Random seeks would inflate the same keyframes twice.
    final middle = [for (int i = start + 1; i < end; i++) reader.frame(i)];
    if (!read(reader.frame(end), (to.x * w).floor(), (to.y * h).floor())) return {};
    final b = Float64List.fromList(patch);
    final result = <int, Point2D>{};
    for (int frame = start + 1; frame < end; frame++) {
      final f = (reader.timestampOf(frame) - t0) / span;
      final cx = (from.x * w + f * dx).floor(), cy = (from.y * h + f * dy).floor();
      final pixels = middle[frame - start - 1];
      final matches = <({int x, int y, double score})>[];
      for (int y = cy - search; y <= cy + search; y++) {
        for (int x = cx - search; x <= cx + search; x++) {
          if (!read(pixels, x, y)) continue;
          double left = 0, right = 0;
          for (int i = 0; i < n; i++) {
            left += patch[i] * a[i];
            right += patch[i] * b[i];
          }
          final score = (1 - f) * left + f * right;
          if (score >= .55 && math.min(left, right) >= .30) {
            matches.add((x: x, y: y, score: score));
          }
        }
      }
      if (matches.isEmpty) continue;
      final best = matches.reduce((a, b) => a.score > b.score ? a : b);
      if (best.score < .70 ||
          matches.any(
            (p) =>
                best.score - p.score < .10 &&
                ((p.x - best.x).abs() > r ~/ 2 || (p.y - best.y).abs() > r ~/ 2),
          )) {
        continue;
      }
      result[frame] = Point2D((best.x + .5) / w, (best.y + .5) / h);
    }
    return result;
  }
}
