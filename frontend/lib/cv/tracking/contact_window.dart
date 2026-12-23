import 'dart:math' as math;

import 'package:gully_umpire/cv/geometry/line.dart';
import 'package:gully_umpire/cv/geometry/point2d.dart';

/// Local image-space evidence at a reviewer-selected contact. Compare a
/// smooth arc with a continuous broken line of the same model complexity.
/// Neither model establishes the physical cause of the change.
final class ContactWindow {
  const ContactWindow._(this.angle, this.offsetPx, this.changed, this.expected, this.observed);

  final double angle;
  final double offsetPx;
  final bool changed;
  final Point2D expected;
  final Point2D observed;

  /// Seven consecutive observed positions. Index 3 is the suspected contact.
  static ContactWindow? fit(List<int> times, List<Point2D> points, int width, int height) {
    if (times.length != 7 || points.length != 7 || width <= 0 || height <= 0) return null;
    final gaps = [for (int i = 1; i < 7; i++) times[i] - times[i - 1]]..sort();
    if (gaps.first <= 0 || gaps.last > 70 || gaps.last > 1.8 * gaps[2]) return null;
    if (points.any((p) => !p.isFinite || p.x < 0 || p.y < 0 || p.x > 1 || p.y > 1)) return null;
    final px = [for (final p in points) Point2D(p.x * width, p.y * height)];
    final before = fitLineOverTime(times.sublist(0, 4), px.sublist(0, 4));
    final after = fitLineOverTime(times.sublist(3), px.sublist(3));
    if (before == null || after == null) return null;
    final incoming = before.velocity, outgoing = after.velocity;
    final noise = math.max(1.0, math.max(before.residual, after.residual));
    final preTravel = incoming.length * (times[3] - times.first) / 1000;
    final postTravel = outgoing.length * (times.last - times[3]) / 1000;
    if (math.min(preTravel, postTravel) < 6 * noise ||
        before.positionAt(times[3]).distanceTo(after.positionAt(times[3])) > 3 * noise) {
      return null;
    }
    final angle =
        math.atan2(incoming.cross(outgoing).abs(), incoming.dot(outgoing)) * 180 / math.pi;
    final direction = incoming.normalized();
    double lateral(int i) => direction.cross(px[i] - before.positionAt(times[i]));
    final departure = lateral(6);
    final expected = before.positionAt(times.last);

    // Project out constant and linear terms first, then compare residuals
    // after fitting either acceleration (t²) or a velocity change (max(0,t)).
    final line = fitLineOverTime(times, px)!;
    final residual = [for (int i = 0; i < 7; i++) px[i] - line.positionAt(times[i])];
    double rms(bool pivot) {
      final shape = <Point2D>[];
      for (final ms in times) {
        final t = (ms - times[3]) / gaps[2];
        shape.add(Point2D(pivot ? math.max(0.0, t) : t * t, 0));
      }
      final trend = fitLineOverTime(times, shape)!;
      final basis = [for (int i = 0; i < 7; i++) shape[i].x - trend.positionAt(times[i]).x];
      var numerator = Point2D.zero;
      double denominator = 0;
      for (int i = 0; i < 7; i++) {
        numerator += residual[i] * basis[i];
        denominator += basis[i] * basis[i];
      }
      if (denominator < 1e-9) return double.infinity;
      final scale = numerator / denominator;
      double sum = 0;
      for (int i = 0; i < 7; i++) {
        final error = residual[i] - scale * basis[i];
        sum += error.dot(error);
      }
      return math.sqrt(sum / 7);
    }

    final segmented = rms(true), smooth = rms(false);
    final changed =
        departure.abs() > 3 * noise &&
        lateral(5) * departure > 0 &&
        lateral(5).abs() > 1.5 * noise &&
        lateral(5).abs() < departure.abs() &&
        segmented + .35 < smooth &&
        segmented < .75 * smooth;
    return ContactWindow._(
      angle,
      departure.abs(),
      changed,
      Point2D(expected.x / width, expected.y / height),
      points.last,
    );
  }
}
