import 'dart:math' as math;

import 'package:gully_umpire/cv/contracts/pose.dart';
import 'package:gully_umpire/cv/geometry/polygon.dart';
import 'package:gully_umpire/cv/pipelines/pose_sample.dart';
import 'package:gully_umpire/cv/util/length_units.dart';

/// A rear-camera view. Focal length is in upright image heights, with a
/// centred aspect-ratio crop and the applied zoom. Positive tilt looks down.
final class PitchView {
  const PitchView({
    required this.cameraId,
    required this.focal,
    required this.aspect,
    required this.tilt,
    required this.roll,
    required this.heightPx,
    this.sensorMs,
  });

  final String cameraId;
  final double focal;
  final double aspect;
  final double tilt;
  final double roll;
  final int heightPx;
  final int? sensorMs;

  static PitchView? fromSensor({
    required String cameraId,
    required double focalMm,
    required double sensorWidthMm,
    required double sensorHeightMm,
    required int rawWidth,
    required int rawHeight,
    required int rotation,
    required double zoom,
    required double up,
    required double across,
    required double z,
    int? sensorMs,
  }) {
    if ([focalMm, sensorWidthMm, sensorHeightMm, zoom].any((v) => !v.isFinite || v <= 0) ||
        rawWidth <= 0 ||
        rawHeight <= 0 ||
        rotation % 90 != 0 ||
        !(up > 0)) {
      return null;
    }
    final g = math.sqrt(up * up + across * across + z * z);
    if (!g.isFinite || g < 9.35 || g > 10.25) return null;
    final bool turn = rotation % 180 != 0;
    final h = turn ? rawWidth : rawHeight;
    final w = turn ? rawHeight : rawWidth;
    final pixelsPerMm = math.max(rawWidth / sensorWidthMm, rawHeight / sensorHeightMm);
    return PitchView(
      cameraId: cameraId,
      focal: focalMm * zoom * pixelsPerMm / h,
      aspect: w / h,
      heightPx: h,
      sensorMs: sensorMs,
      tilt: math.asin(z / g),
      roll: math.atan2(across, up),
    );
  }

  double get tiltDegrees => tilt * 180 / math.pi;
  bool get level =>
      tilt.isFinite &&
      roll.isFinite &&
      tiltDegrees.abs() <= 22 &&
      roll.abs() <= 5 * math.pi / 180 &&
      focal.isFinite &&
      focal > 0 &&
      aspect.isFinite &&
      aspect > 0;

  bool matches(PitchView other) =>
      level &&
      other.level &&
      cameraId == other.cameraId &&
      (other.aspect - aspect).abs() < 0.01 &&
      (other.focal / focal - 1).abs() < 0.015 &&
      (other.tilt - tilt).abs() < 0.035 &&
      (other.roll - roll).abs() < 0.05;

  /// Intersect head and foot rays with a vertical segment of unit height.
  /// Horizontal range is height divided by the difference in ray slopes.
  double? rangePerMetre(PoseSample p) {
    if (!level ||
        !p.topY.isFinite ||
        !p.groundY.isFinite ||
        !p.centerX.isFinite ||
        !p.confidence.isFinite ||
        p.confidence < 0.75 ||
        p.confidence > 1 ||
        p.topY < 0.025 ||
        p.groundY > 0.975 ||
        p.heightNorm < 0.08 ||
        p.heightNorm * heightPx < 100 ||
        (p.centerX - 0.5).abs() * aspect / focal > 0.14) {
      return null;
    }
    final c = math.cos(tilt);
    final s = math.sin(tilt);
    final top = (p.topY - 0.5) / focal;
    final bottom = (p.groundY - 0.5) / focal;
    final x = (p.centerX - .5) * aspect / focal;
    double slope(double q) {
      final right = x * math.cos(roll) + q * math.sin(roll);
      final down = q * math.cos(roll) - x * math.sin(roll);
      final forward = c - down * s;
      if (forward <= 0) return double.nan;
      return (s + down * c) / math.sqrt(forward * forward + right * right);
    }

    final span = slope(bottom) - slope(top);
    if (!(span > 0) || !span.isFinite) return null;
    return 1 / span;
  }
}

/// Pitch is the local distance between the two agreed playing lines.
/// Keep the extra room behind the bowling line in the camera distance.
final class PitchCalibration {
  const PitchCalibration(this.cameraM, this.pitchM, this.view, {this.ground = false});
  final bool ground;

  final double cameraM;
  final double pitchM;
  final PitchView view;
  double get pitchFeet => metresToFeet(pitchM);
  double get cameraFeet => metresToFeet(cameraM);

  /// Recheck scale on the actual striker before using it to estimate speed.
  bool consistentWith(PitchView? current, double heightM, Iterable<PoseSample> poses) {
    if (current == null || !view.matches(current)) return false;
    int count = 0;
    for (final p in poses) {
      final scale = current.rangePerMetre(p);
      if (scale == null) continue;
      if (!heightM.isFinite || (scale * heightM / cameraM - 1).abs() > 0.15) return false;
      count++;
    }
    return count >= 2;
  }
}

final class PitchGuide {
  const PitchGuide(this.message, {this.scale, this.view});
  final String message;
  final double? scale;
  final PitchView? view;

  /// Only use range obtained independently of this person's height.
  int? heightAt(double cameraM) {
    final ratio = scale;
    if (ratio == null ||
        !ratio.isFinite ||
        ratio <= 0 ||
        !cameraM.isFinite ||
        cameraM < 3 ||
        cameraM > 40) {
      return null;
    }
    final cm = cameraM * 100 / ratio;
    return cm >= 100 && cm <= 230 ? cm.round() : null;
  }

  PitchCalibration? estimate({required int heightCm, required double behindFeet}) {
    if (scale == null ||
        view == null ||
        heightCm < 100 ||
        heightCm > 230 ||
        !behindFeet.isFinite ||
        behindFeet < 0 ||
        behindFeet > 30) {
      return null;
    }
    final camera = scale! * heightCm / 100;
    final pitch = camera - feetToMetres(behindFeet);
    if (!camera.isFinite || camera < 3 || camera > 40 || pitch < 2) return null;
    return PitchCalibration(camera, pitch, view!);
  }
}

/// Five separate pose measurements. Repeated UI refreshes never count as samples.
final class PitchSampler {
  final _samples = <({int ms, double scale, double x, double feet})>[];
  PitchView? _view;
  PitchGuide? _ready;
  void reset() {
    _samples.clear();
    _ready = null;
    _view = null;
  }

  PitchGuide add(PitchView? view, PoseSample? person, Polygon wicket) {
    PitchGuide reject(String hint) {
      reset();
      return PitchGuide(hint, view: view);
    }

    if (view == null) return reject('Camera or tilt data unavailable. Use a measured distance.');
    if (!view.level) return reject('Level the phone and aim straight down the pitch.');
    if (person == null || !wicket.isValid) {
      return reject('Keep the whole player visible by the wicket.');
    }
    final scale = view.rangePerMetre(person);
    if (scale == null) {
      return reject('Centre the standing player. Zoom until the head and feet are clear.');
    }
    final bounds = wicket.bounds;
    if ((person.centerX - bounds.centerX).abs() * view.aspect > 0.55 * person.heightNorm ||
        (person.groundY - bounds.bottom).abs() > 0.45 * person.heightNorm) {
      return reject('Check that the blue guide is on the player by the wicket.');
    }

    if (_samples.isNotEmpty &&
        (!_view!.matches(view) ||
            person.timestampMs - _samples.last.ms > 550 ||
            person.timestampMs <= _samples.last.ms)) {
      reset();
    }
    if (_samples.isNotEmpty && person.timestampMs - _samples.last.ms < 150) {
      return _ready ?? PitchGuide('Hold still for a moment…', view: view);
    }
    _view ??= view;
    _samples.add((ms: person.timestampMs, scale: scale, x: person.centerX, feet: person.groundY));
    if (_samples.length > 5) _samples.removeAt(0);
    if (_samples.length < 5 || _samples.last.ms - _samples.first.ms < 600) {
      return PitchGuide('Hold still for a moment…', view: view);
    }
    final sorted = _samples.map((p) => p.scale).toList()..sort();
    final middle = sorted[2];
    if (sorted.last - sorted.first > 0.07 * middle ||
        _samples.any(
          (p) =>
              (p.x - person.centerX).abs() * view.aspect > person.heightNorm * 0.06 ||
              (p.feet - person.groundY).abs() > person.heightNorm * 0.05,
        )) {
      return reject('Hold steady and ask the player to stand upright.');
    }
    return _ready = PitchGuide(
      'Check that the blue guide follows the right player.',
      scale: middle,
      view: view,
    );
  }
}

/// Calibration must use an observed upright pose. In-play crouch corrections
/// to the decision lines must never change the measured player scale.
PoseSample? standingSample(PoseResult pose, int ms, double aspect) {
  if (!aspect.isFinite || aspect <= 0) return null;
  bool clear(int i) {
    final p = pose.landmark(i);
    return p != null && (p.visibility ?? 0) >= .6 && p.x > 0 && p.x < 1 && p.y > 0 && p.y < 1;
  }

  if (!const [0, 11, 12, 23, 24, 25, 26, 27, 28].every(clear) ||
      !(clear(29) || clear(31)) ||
      !(clear(30) || clear(32))) {
    return null;
  }
  final p = pose.landmarks;
  final sample = poseSampleFrom(pose, ms, minFootVisibility: .6);
  if (sample == null) return null;
  final height = (sample.groundY - p[0].y) / noseHeightFraction;
  if (!(height > 0)) return null;
  final shoulderX = (p[11].x + p[12].x) / 2;
  final torso = (p[23].y + p[24].y - p[11].y - p[12].y) / 2;
  if ((p[0].x - sample.centerX).abs() * aspect > .12 * height ||
      (shoulderX - sample.centerX).abs() * aspect > .085 * height ||
      (p[27].y - p[28].y).abs() > .065 * height ||
      torso < .22 * height ||
      torso > .40 * height) {
    return null;
  }
  for (int side = 0; side < 2; side++) {
    final hip = p[23 + side], knee = p[25 + side], ankle = p[27 + side];
    final thigh = knee.y - hip.y, shin = ankle.y - knee.y;
    if (thigh < .16 * height ||
        shin < .15 * height ||
        (ankle.x - hip.x).abs() * aspect > .18 * height) {
      return null;
    }
    final bend =
        math.atan2((knee.x - hip.x) * aspect, thigh) -
        math.atan2((ankle.x - knee.x) * aspect, shin);
    if (bend.abs() > math.pi / 6) return null;
  }
  return PoseSample(
    timestampMs: ms,
    centerX: sample.centerX,
    groundY: sample.groundY,
    topY: sample.groundY - height,
    confidence: sample.confidence,
  );
}
