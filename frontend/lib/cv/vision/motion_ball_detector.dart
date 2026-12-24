import 'dart:math' as math;
import 'dart:typed_data';

import 'package:equatable/equatable.dart';
import 'package:gully_umpire/cv/pipelines/ball_observation.dart';
import 'package:gully_umpire/cv/util/math_utils.dart';
import 'package:gully_umpire/cv/vision/background_model.dart';
import 'package:gully_umpire/cv/vision/blob_finder.dart';
import 'package:gully_umpire/cv/vision/luma_frame.dart';

/// Tuning of the [MotionBallDetector]. Sizes are in pixels of the analysed (shrunken) picture.
final class MotionDetectorConfig extends Equatable {
  const MotionDetectorConfig({
    this.minDiameterPx = 1.5,
    this.maxDiameterFraction = 0.12,
    this.maxElongation = 9.0,
    this.minFill = 0.45,
    this.maxCandidates = 6,
    this.minConfidence = 0.5,
  });

  /// A ball smaller than this (in the analysed picture) cannot be told from noise.
  final double minDiameterPx;

  /// A ball is never bigger than this share of the picture height.
  final double maxDiameterFraction;

  /// Longest allowed ratio between the long and the short axis (a fast ball is slightly smeared).
  final double maxElongation;

  /// Smallest share of its ellipse that a ball patch must fill.
  final double minFill;

  /// At most this many candidates are returned per frame (best first).
  final int maxCandidates;

  /// Candidates below this confidence are dropped.
  final double minConfidence;

  @override
  List<Object?> get props => <Object?>[
    minDiameterPx,
    maxDiameterFraction,
    maxElongation,
    minFill,
    maxCandidates,
    minConfidence,
  ];
}

/// What the detector found in one frame.
final class MotionDetection {
  const MotionDetection({
    required this.state,
    required this.candidates,
    this.recovery = const [],
    required this.threshold,
    required this.noise,
    required this.foregroundFraction,
    required this.blobCount,
  });

  /// [BackgroundState.ok] when [candidates] can be trusted.
  final BackgroundState state;

  /// Ball-like patches, best first. Positions are 0..1 across the picture, the diameter is a
  /// fraction of the picture height.
  final List<BallObservation> candidates;

  /// Secondary observations can bridge a gap on an established path only.
  final List<BallObservation> recovery;

  /// Brightness difference used as the movement threshold.
  final int threshold;

  /// Measured picture noise (brightness levels).
  final double noise;

  /// Share of the picture that moved.
  final double foregroundFraction;

  /// Number of moving patches measured.
  final int blobCount;
}

/// Finds ball-shaped moving things in a stream of pictures from a fixed camera.
///
/// The optional appearance classifier ranks moving patches. The picture is compared with a learned background
/// ([BackgroundModel]), the moving pixels are grouped into patches ([BlobFinder]), and each patch
/// is scored by how ball-like it is: a small, compact, round patch that contrasts clearly with the
/// background. Deciding which patches are *the* ball is the tracker's job, because a single frame
/// cannot tell a ball from a swaying head.
final class MotionBallDetector {
  MotionBallDetector({
    this.config = const MotionDetectorConfig(),
    BackgroundModel? background,
    BlobFinder? finder,
  }) : _background = background ?? BackgroundModel(),
       _finder = finder ?? BlobFinder();

  final MotionDetectorConfig config;
  final BackgroundModel _background;
  final BlobFinder _finder;

  Uint8List? _previous;
  Uint8List _peaks = Uint8List(0);
  late final _compact = BlobFinder(joinRadius: 1, maxRuns: 8000);

  // The background mask often merges a small ball into a moving player.
  // Find local extrema of either polarity in a second, short-term mask.
  // Requiring most neighbours to be on the opposite side of the centre
  // suppresses the long edges of a moving bat, a net or camera shake.
  List<Blob> _localMotion(LumaFrame frame, int threshold) {
    final pixels = frame.pixels;
    final old = _previous;
    if (old == null || old.length != pixels.length) return const [];
    if (_peaks.length != pixels.length) _peaks = Uint8List(pixels.length);
    final w = frame.width;
    final h = frame.height;
    final t = threshold.clamp(14, 34);
    _peaks.fillRange(0, _peaks.length, 0);
    final radii = [2, 4, 7, 11];
    final rings = [
      for (final r in radii)
        [r, -r, w * r, -w * r, (w + 1) * r, (w - 1) * r, -(w + 1) * r, -(w - 1) * r],
    ];
    for (int y = 11; y < h - 11; y++) {
      final end = (y + 1) * w - 11;
      for (int i = y * w + 11; i < end; i++) {
        final value = pixels[i];
        final delta = value - old[i];
        final change = delta.abs();
        if (change < t) continue;
        final sign = delta < 0 ? -1 : 1;
        for (final ring in rings) {
          int good = 0;
          int sum = 0;
          for (int j = 0; j < 8; j++) {
            final contrast = (value - pixels[i + ring[j]]) * sign;
            if (contrast > t) {
              good++;
              sum += contrast;
            }
            if (j - good >= 2) break;
          }
          if (good >= 6) {
            _peaks[i] = math.min(change, sum ~/ good);
            break;
          }
        }
      }
    }
    return _compact.find(diff: _peaks, width: w, height: h, threshold: t);
  }

  /// The slow background model keeps the outline of moving players for many
  /// frames. Before ranking candidates check for recent change in the patch.
  bool _moving(Blob blob, LumaFrame frame, int threshold) {
    final previous = _previous;
    if (previous == null || previous.length != frame.pixels.length) return true;
    int changed = 0;
    final needed = math.max(1, (blob.halfArea * 0.12).ceil());
    for (int y = blob.top; y <= blob.bottom; y++) {
      for (int x = blob.left; x <= blob.right; x++) {
        final i = y * frame.width + x;
        if (_background.diff[i] >= threshold &&
            (frame.pixels[i] - previous[i]).abs() >= threshold &&
            ++changed >= needed) {
          return true;
        }
      }
    }
    return false;
  }

  /// Forgets the learned scene.
  void reset() {
    _previous = null;
    _background.reset();
  }

  void _remember(Uint8List pixels) {
    if (_previous?.length != pixels.length) _previous = Uint8List(pixels.length);
    _previous!.setAll(0, pixels);
  }

  /// Keep the background and last picture current even in camera standby.
  MotionDetection process(
    LumaFrame frame, {
    double Function(BallObservation)? appearance,
    bool recover = false,
    bool detectBall = true,
  }) {
    final BackgroundState state = _background.update(frame);
    if (!detectBall || state != BackgroundState.ok) {
      _remember(frame.pixels);
      return MotionDetection(
        state: state,
        candidates: const <BallObservation>[],
        threshold: _background.threshold,
        noise: _background.noise,
        foregroundFraction: _background.foregroundFraction,
        blobCount: 0,
      );
    }
    final int threshold = _background.threshold;
    final List<Blob> blobs = _finder.find(
      diff: _background.diff,
      width: frame.width,
      height: frame.height,
      threshold: threshold,
    );
    List<BallObservation> rank(List<Blob> items) => scoreBlobs(
      items,
      threshold: threshold,
      width: frame.width,
      height: frame.height,
      timestampMs: frame.timestampMs,
      config: config,
      appearance: appearance,
    );
    final candidates = rank(blobs.where((b) => _moving(b, frame, threshold)).toList());
    final recovery = <BallObservation>[];
    if (recover && appearance != null) {
      for (final o in rank(_localMotion(frame, threshold))) {
        if (o.confidence < config.minConfidence ||
            candidates.any((p) {
              final dx = (p.x - o.x) * frame.width / frame.height;
              final dy = p.y - o.y;
              final r = math.max(p.diameter, o.diameter);
              return dx * dx + dy * dy < r * r;
            })) {
          continue;
        }
        recovery.add(o);
      }
    }
    _remember(frame.pixels);
    return MotionDetection(
      state: state,
      candidates: candidates,
      recovery: recovery,
      threshold: threshold,
      noise: _background.noise,
      foregroundFraction: _background.foregroundFraction,
      blobCount: blobs.length,
    );
  }
}

/// Scores every blob for how ball-like it is and returns the good ones, best first.
///
/// The confidence is `0.30 + 0.65 * q`, where `q` is a weighted geometric mean of four scores in
/// 0..1: size (not a speck, not huge), shape (compact), fill (a solid patch, not a ring or a
/// scatter) and contrast (clearly above the noise threshold).
List<BallObservation> scoreBlobs(
  List<Blob> blobs, {
  required int threshold,
  required int width,
  required int height,
  required int timestampMs,
  MotionDetectorConfig config = const MotionDetectorConfig(),
  double Function(BallObservation)? appearance,
}) {
  final double maxDiameter = config.maxDiameterFraction * height;
  final List<BallObservation> scored = <BallObservation>[];
  for (final Blob blob in blobs) {
    final double elongation = blob.elongation;
    // Half-maximum area: unbiased for a blurred disc. A smeared (elongated) patch is measured
    // across its short side.
    final double equivalent = 2 * math.sqrt(blob.halfArea / math.pi);
    double diameter = elongation < 1.6 ? equivalent : blob.minor;
    if (diameter < 1.0) {
      diameter = 1.0;
    }
    if (diameter > maxDiameter || diameter < config.minDiameterPx * 0.7) {
      continue;
    }
    final double fill = blob.area / math.max(1e-6, math.pi / 4 * blob.major * blob.minor);
    final double sizeScore =
        scoreRising(diameter, low: config.minDiameterPx, high: config.minDiameterPx * 2) *
        scoreFalling(diameter, good: maxDiameter * 0.5, bad: maxDiameter);
    final double shapeRaw = scoreFalling(elongation, good: 3.0, bad: config.maxElongation + 3.0);
    final double shapeScore = elongation <= config.maxElongation
        ? math.max(0.15, shapeRaw)
        : shapeRaw;
    final double fillScore = scoreRising(fill, low: config.minFill * 0.6, high: 0.8);
    final double contrastScore = scoreRising(
      blob.meanDiff / math.max(threshold, 1),
      low: 1.0,
      high: 2.5,
    );
    final double quality =
        math.pow(sizeScore, 0.35).toDouble() *
        math.pow(shapeScore, 0.2).toDouble() *
        math.pow(fillScore, 0.2).toDouble() *
        math.pow(contrastScore, 0.25).toDouble();
    final double confidence = clamp01(0.30 + 0.65 * quality);
    if (confidence < config.minConfidence) {
      continue;
    }
    scored.add(
      BallObservation(
        timestampMs: timestampMs,
        x: blob.cx / width,
        y: blob.cy / height,
        confidence: confidence,
        diameter: diameter / height,
      ),
    );
  }
  scored.sort((BallObservation a, BallObservation b) => b.confidence.compareTo(a.confidence));
  if (appearance != null) {
    // Inspect only the strongest regions in the original image. Preserve
    // motion as primary evidence when the ball looks unlike training examples.
    if (scored.length > config.maxCandidates * 3) scored.length = config.maxCandidates * 3;
    for (int i = 0; i < scored.length; i++) {
      final o = scored[i];
      final probability = appearance(o);
      scored[i] = BallObservation(
        timestampMs: o.timestampMs,
        x: o.x,
        y: o.y,
        diameter: o.diameter,
        confidence: clamp01(o.confidence + 0.28 * (probability - 0.5)),
      );
    }
    scored.sort((a, b) => b.confidence.compareTo(a.confidence));
    // Suppress duplicate detections within the same mask before association.
    final unique = <BallObservation>[];
    for (final o in scored) {
      if (unique.any((p) {
        final dx = (p.x - o.x) * width / height;
        final dy = p.y - o.y;
        final radius = 0.65 * math.max(p.diameter, o.diameter);
        return dx * dx + dy * dy < radius * radius;
      })) {
        continue;
      }
      unique.add(o);
      if (unique.length == config.maxCandidates) break;
    }
    return unique;
  }
  if (scored.length > config.maxCandidates) {
    return scored.sublist(0, config.maxCandidates);
  }
  return scored;
}
