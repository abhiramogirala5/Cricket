import 'dart:collection';
import 'dart:math' as math;

import 'package:gully_umpire/cv/pipelines/ball_observation.dart';
import 'package:gully_umpire/cv/tracking/multi_ball_tracker.dart';

/// Review-only adaptation of ByteTrack's two-pass association. Keep several
/// candidate paths, but publish only one unambiguous ball per timestamp.
/// https://github.com/FoundationVision/ByteTrack
final class CricketTrack {
  CricketTrack({required this.color}) : _tracker = MultiBallTracker(gapMs: color ? 250 : 120);
  final bool color;
  final MultiBallTracker _tracker;
  final _points = SplayTreeMap<int, BallObservation>();
  final Map<int, List<BallObservation>> _unmatched = {};
  int? _last;
  int? _selected;
  int? _lastConfirmed;
  double? _aspect;

  Map<int, BallObservation> get points => Map.unmodifiable(_points);
  double get _strong => color ? .25 : .40;
  double get _weak => color ? .10 : .18;

  /// Each box is x,y,diameter,confidence in the upright picture. A weak
  /// detection cannot initiate, finish or independently extend a visible path.
  void add(int time, List<double> boxes, double aspect) {
    if (_last != null && time <= _last!) return;
    if (!aspect.isFinite || aspect <= 0) return;
    if (_last != null && (time - _last! > _tracker.gapMs || _aspect != aspect)) {
      _tracker.reset();
      _unmatched.clear();
      _selected = null;
    }
    _last = time;
    _aspect = aspect;
    final strong = <BallObservation>[], weak = <BallObservation>[];
    if (boxes.length <= 24 && boxes.length % 4 == 0) {
      for (var i = 0; i < boxes.length; i += 4) {
        final x = boxes[i], y = boxes[i + 1], d = boxes[i + 2], score = boxes[i + 3];
        if (!(x >= 0 &&
            x <= 1 &&
            y >= 0 &&
            y <= 1 &&
            d > 0 &&
            d <= .12 &&
            score >= _weak &&
            score <= 1)) {
          continue;
        }
        (score >= _strong ? strong : weak).add(
          BallObservation(timestampMs: time, x: x, y: y, diameter: d, confidence: score),
        );
      }
    }
    // Associate weak boxes only after the primary pass has locked both
    // ends of a gap. A rejected box must never move the Kalman state.
    _unmatched.removeWhere((t, _) => time - t > 2 * _tracker.gapMs);
    if (weak.isNotEmpty) _unmatched[time] = weak;
    _tracker.step(time, strong);
    if (strong.isEmpty) return;
    final choices = <({int id, double score, List<BallObservation> points})>[];
    for (final h in _tracker.active) {
      final r = h.records;
      if (r.length < 3 || r.last.timestampMs != time || r.last.confidence < _strong) continue;
      final a = r[r.length - 3], b = r[r.length - 2], c = r.last;
      if (b.timestampMs - a.timestampMs > _tracker.gapMs || time - b.timestampMs > _tracker.gapMs) {
        continue;
      }
      final ratio = (b.timestampMs - a.timestampMs) / (time - a.timestampMs);
      final residual = b.position - (a.position + (c.position - a.position) * ratio);
      final distance = c.position - a.position;
      final d = (a.diameter + b.diameter + c.diameter) / 3;
      double length(double dx, double dy) => math.sqrt(dx * dx * aspect * aspect + dy * dy);
      final error = length(residual.x, residual.y);
      final tolerance = math.max(.006, 1.5 * d);
      if (error > tolerance || length(distance.x, distance.y) < math.max(.002, d * .45)) continue;
      final score = (a.confidence + b.confidence + c.confidence) / 3 - .15 * error / tolerance;
      choices.add((id: h.id, score: score, points: [a, b, c]));
    }
    if (choices.isEmpty) return;
    choices.sort((a, b) => b.score.compareTo(a.score));
    final locked = _selected != null && time - _lastConfirmed! <= _tracker.gapMs;
    if (locked) {
      choices.removeWhere((item) => item.id != _selected);
      if (choices.isEmpty) return;
    } else if (choices.length > 1 && choices.first.score - choices[1].score < .12) {
      return;
    }
    final best = choices.first;
    final same = best.id == _selected;
    _selected = best.id;
    for (final p in best.points) {
      if (!same && _lastConfirmed != null && p.timestampMs <= _lastConfirmed!) continue;

      _points.putIfAbsent(p.timestampMs, () => p);
    }
    for (int i = 1; i < best.points.length; i++) {
      final a = best.points[i - 1], b = best.points[i];
      if (_points[a.timestampMs] == a && _points[b.timestampMs] == b) {
        _recover(a, b, aspect);
      }
    }
    _lastConfirmed = time;
  }

  void _recover(BallObservation a, BallObservation b, double aspect) {
    final span = b.timestampMs - a.timestampMs;
    if (span <= 0 || span > _tracker.gapMs) return;
    final between = _unmatched.keys.where((t) => t > a.timestampMs && t < b.timestampMs);
    // Recheck each observation against the two strong endpoints, never
    // against another recovered box. A gap can contain several real frames.
    for (final ms in between) {
      if (_points.containsKey(ms)) continue;
      final f = (ms - a.timestampMs) / span;
      final expected = a.position.lerp(b.position, f);
      final size = a.diameter + (b.diameter - a.diameter) * f;
      final fits = _unmatched[ms]!.where((p) {
        if ((p.diameter / size - 1).abs() > .4) return false;
        final delta = p.position - expected;
        final error = math.sqrt(delta.x * delta.x * aspect * aspect + delta.y * delta.y);
        return error <= math.max(.003, size * .65);
      });
      if (fits.length == 1) _points[ms] = fits.single;
    }
  }

  List<BallObservation> recent(int now) {
    _points.removeWhere((t, _) => now - t > 6000);
    return _points.values.where((o) => o.timestampMs <= now && now - o.timestampMs <= 650).toList();
  }
}
