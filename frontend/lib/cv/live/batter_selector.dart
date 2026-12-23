import 'dart:math' as math;
import 'package:gully_umpire/cv/geometry/point2d.dart';
import 'package:gully_umpire/cv/geometry/polygon.dart';
import 'package:gully_umpire/cv/pipelines/pose_sample.dart';

/// Tracks the striker's role within one view. No biometric identity is inferred.
class BatterSelector {
  PoseSample? _last;
  Point2D? _tap;
  bool _needsTap = false;
  bool ambiguous = false;

  void reset({Point2D? tap}) {
    _needsTap = false;
    _last = null;
    _tap = tap;
    ambiguous = false;
  }

  int? select(List<PoseSample?> people, Polygon wicket, double aspect, int now) {
    ambiguous = false;
    final w = wicket.bounds;
    final previous = _last;
    final fresh =
        previous != null && now >= previous.timestampMs && now - previous.timestampMs < 1100;
    if (_needsTap || (previous != null && !fresh)) {
      _needsTap = true;
      ambiguous = true;
      return null;
    }
    final options = <({int index, double score})>[];
    for (int i = 0; i < people.length; i++) {
      final p = people[i];
      if (p == null ||
          !p.confidence.isFinite ||
          p.confidence < .55 ||
          p.groundY > 1 ||
          p.topY < 0 ||
          p.heightNorm < .07 ||
          !p.heightNorm.isFinite) {
        continue;
      }
      final h = p.heightNorm;
      final side = (p.centerX - w.centerX).abs() * aspect / h;
      final feet = (p.groundY - w.bottom) / h;
      if (side > .65 || feet < -0.28 || feet > .46) continue;
      final tap = _tap;
      double score;
      if (tap != null) {
        final dx = (tap.x - p.centerX).abs() * aspect / h;
        final dy = (tap.y - (p.topY + .42 * h)).abs() / h;
        if (dx > .26 || dy > .47) continue;
        score = dx + .35 * dy;
      } else if (fresh) {
        final dx = (p.centerX - previous.centerX).abs() * aspect / previous.heightNorm;
        final dy = (p.groundY - previous.groundY).abs() / previous.heightNorm;
        final scale = math.log(h / previous.heightNorm).abs();
        if (dx > .34 || dy > .23 || scale > .32) continue;
        score = dx + 1.6 * dy + .6 * scale;
      } else {
        score = side + .9 * feet.abs() + .15 * (1 - p.confidence);
      }
      if (score.isFinite) options.add((index: i, score: score));
    }
    options.sort((a, b) => a.score.compareTo(b.score));
    if (options.isEmpty) {
      ambiguous = _tap != null || (previous != null && people.isNotEmpty);
      return null;
    }
    if (options.length > 1 &&
        options[1].score - options[0].score <
            (_tap != null
                ? 0.045
                : fresh
                ? 0.09
                : 0.20)) {
      _needsTap = true;
      ambiguous = true;
      return null;
    }
    final pick = options.first.index;
    _tap = null;
    _last = people[pick];
    return pick;
  }
}
