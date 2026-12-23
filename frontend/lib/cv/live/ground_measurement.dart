import 'dart:math' as math;
import 'package:gully_umpire/cv/geometry/point2d.dart';
import 'package:gully_umpire/cv/live/pitch_calibration.dart';
import 'package:gully_umpire/cv/util/length_units.dart';

/// Use independent sensor timestamps from the camera, never UI rebuilds.
final class GroundViewSampler {
  final _views = <({int time, PitchView view})>[];
  void clear() => _views.clear();

  PitchView? add(int ms, PitchView? view) {
    if (view == null ||
        !view.level ||
        (view.sensorMs != null && (ms - view.sensorMs!).abs() > 250)) {
      clear();
      return null;
    }
    if (_views.isNotEmpty) {
      final elapsed = (view.sensorMs ?? ms) - _views.last.time;
      if (elapsed < 0 || elapsed > 350 || !sameGroundView(view, _views.first.view)) {
        clear();
      } else if (elapsed < 100) {
        return _views.length == 6 ? _views.last.view : null;
      }
    }
    _views.add((time: view.sensorMs ?? ms, view: view));
    if (_views.length > 6) _views.removeAt(0);
    return _views.length == 6 && _views.every((s) => sameGroundView(s.view, view)) ? view : null;
  }
}

/// Pitch measurements are particularly sensitive to framing near the horizon.
bool sameGroundView(PitchView a, PitchView b) =>
    a.matches(b) &&
    a.heightPx == b.heightPx &&
    (a.tilt - b.tilt).abs() < .005 &&
    (a.roll - b.roll).abs() < .009 &&
    (a.focal / b.focal - 1).abs() < .005;

class GroundMark {
  const GroundMark(this.point, this.view, this.displayHeight);
  final Point2D point;
  final PitchView view;
  final double displayHeight;

  /// X and Z coordinates on the ground relative to the lens' vertical projection.
  /// Positive tilt means looking down. Gravity points up in Android sensor space.
  Point2D? project(double lensM, {double tiltDelta = 0, double yDelta = 0, double xDelta = 0}) {
    if (!view.level ||
        !lensM.isFinite ||
        lensM < .3 ||
        lensM > 3 ||
        !point.isFinite ||
        point.x + xDelta < 0 ||
        point.x + xDelta > 1 ||
        point.y + yDelta < 0 ||
        point.y + yDelta > 1) {
      return null;
    }
    final x = (point.x + xDelta - .5) * view.aspect / view.focal;
    final y = (point.y + yDelta - .5) / view.focal;
    final right = x * math.cos(view.roll) + y * math.sin(view.roll);
    final down = y * math.cos(view.roll) - x * math.sin(view.roll);
    final tilt = view.tilt + tiltDelta;
    final vertical = math.sin(tilt) + down * math.cos(tilt);
    final forward = math.cos(tilt) - down * math.sin(tilt);
    if (!(vertical > 0 && forward > 0)) return null;
    return Point2D(right, forward) * (lensM / vertical);
  }

  /// Sensitivity scenario, not a statistical confidence interval. Allow 0.5°
  /// tilt, 2 displayed pixels of vertical placement and 2 cm of lens-height error.
  GroundReading? measure(double lensM) {
    if (!displayHeight.isFinite || displayHeight < 100) return null;
    final surface = project(lensM);
    if (surface == null) return null;
    final near = project(lensM - .02, tiltDelta: math.pi / 360, yDelta: 2 / displayHeight);
    final far = project(lensM + .02, tiltDelta: -math.pi / 360, yDelta: -2 / displayHeight);
    if (near == null || far == null || surface.length > 40 || surface.length < .5) return null;
    return GroundReading(surface, near.length, far.length, view);
  }
}

class GroundReading {
  const GroundReading(this.point, this.near, this.far, this.view);
  final Point2D point;
  final double near;
  final double far;
  final PitchView view;
  double get cameraM => point.length;
  bool get aligned => point.x.abs() <= .12 * point.y;
  bool get stable => far - cameraM <= cameraM * .15 && cameraM - near <= cameraM * .15;

  PitchCalibration? pitch(double behindFeet) {
    if (!stable || !aligned || !behindFeet.isFinite || behindFeet < 0 || behindFeet > 30) {
      return null;
    }
    final length = cameraM - feetToMetres(behindFeet);
    if (length < 2 ||
        cameraM < 3 ||
        far - cameraM > length * .15 ||
        cameraM - near > length * .15) {
      return null;
    }
    return PitchCalibration(cameraM, length, view, ground: true);
  }
}

/// Two tapped points on the same ground plane. Both rays use one camera
/// pose and one lens height, even when the phone is beside the pitch.
final class GroundSpan {
  const GroundSpan._(this.batting, this.bowling, this.length, this.low, this.high);
  final GroundReading batting;
  final Point2D bowling;
  final double length;
  final double low;
  final double high;
  bool get stable =>
      batting.stable && high - length <= length * .15 && length - low <= length * .15;

  // The speed model expects a view along the delivery. A side view can
  // still measure the two lines without enabling an invalid speed fit.
  bool get aligned {
    final direction = (batting.point - bowling).normalized();
    return batting.aligned &&
        direction.y > 0 &&
        direction.x.abs() <= .12 &&
        bowling.dot(direction) >= 0 &&
        bowling.cross(direction).abs() <= .12 * length;
  }

  PitchCalibration? get pitch => stable && aligned && batting.cameraM >= 3
      ? PitchCalibration(batting.cameraM, length, batting.view, ground: true)
      : null;

  static GroundSpan? measure(GroundMark far, GroundMark near, double lensM) {
    if (!sameGroundView(far.view, near.view) ||
        !near.displayHeight.isFinite ||
        near.displayHeight < 100) {
      return null;
    }
    final from = GroundMark(near.point, far.view, near.displayHeight);
    final end = far.measure(lensM);
    final start = from.measure(lensM);
    if (start == null || end == null || start.cameraM >= end.cameraM) return null;
    final length = end.point.distanceTo(start.point);
    if (length < 2 || length > 40) return null;
    var low = length, high = length;
    // Perturb the two taps independently. Lens and tilt errors are shared.
    for (final h in [lensM - .02, lensM + .02]) {
      for (final tilt in [-math.pi / 360, math.pi / 360]) {
        List<Point2D?> limits(GroundMark mark) => [
          for (final x in [-2, 2])
            for (final y in [-2, 2])
              mark.project(
                h,
                tiltDelta: tilt,
                xDelta: x / (mark.displayHeight * far.view.aspect),
                yDelta: y / mark.displayHeight,
              ),
        ];
        final a = limits(from), b = limits(far);
        for (final x in a) {
          for (final y in b) {
            if (x == null || y == null) return null;
            final d = x.distanceTo(y);
            low = math.min(low, d);
            high = math.max(high, d);
          }
        }
      }
    }
    return GroundSpan._(end, start.point, length, low, high);
  }
}
