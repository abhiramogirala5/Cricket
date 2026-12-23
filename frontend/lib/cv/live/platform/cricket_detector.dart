import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:gully_umpire/cv/live/batter_pose_estimator.dart';
import 'package:gully_umpire/cv/tracking/cricket_track.dart';
import 'package:gully_umpire/cv/pipelines/ball_observation.dart';

/// The camera and replay share a single serialized, local ONNX session.
abstract final class CricketDetector {
  static const _channel = MethodChannel('com.gullyumpire.gully_umpire/ball');
  static bool get supported =>
      kDebugMode && !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<List<double>> detect(
    Uint8List pixels,
    int width,
    int height, {
    int? stride,
    int rotation = 0,
    bool color = false,
  }) async {
    final result = await _channel
        .invokeMethod<Float64List>('detect', {
          'pixels': pixels,
          'width': width,
          'height': height,
          'stride': stride ?? width,
          'rotation': rotation,
          'color': color,
        })
        .timeout(const Duration(seconds: 10));
    if (result == null || result.length > 24 || result.length % 4 != 0) {
      throw const FormatException('Invalid detector result');
    }
    return result;
  }

  static Future<void> release() async {
    try {
      await _channel.invokeMethod<void>('release').timeout(const Duration(seconds: 2));
    } on Object {
      // Activity shutdown also releases the model.
    }
  }
}

/// The original motion worker still processes frames while the model is busy.
class LiveCricketDetector {
  CricketTrack _track = CricketTrack(color: true);
  bool _busy = false;
  bool failed = false;
  int? _rotation;
  int? _lastOffer;
  bool _closed = false;
  int measured = 0;
  final _replayTimes = <int, int>{};

  // Match only frames actually stored by the motion worker. Its smoothed
  // timestamps differ slightly from the camera's arrival times.
  void pairFrame(int sourceMs, int replayMs) {
    _replayTimes[sourceMs] = replayMs;
    _replayTimes.removeWhere((t, _) => sourceMs - t > 6000);
  }

  List<List<num>> replayPoints(int startMs, int endMs) {
    final result = <List<num>>[];
    for (final entry in _track.points.entries) {
      final timestamp = _replayTimes[entry.key];
      if (timestamp != null && timestamp >= startMs && timestamp <= endMs) {
        result.add([timestamp, entry.value.x, entry.value.y]);
      }
    }
    return result;
  }

  void reset() {
    _track = CricketTrack(color: true);
    measured = 0;
    _replayTimes.clear();
    _lastOffer = null;
  }

  List<BallObservation> recent(int now) => _track.recent(now);

  Future<void> offer(RawCameraFrame frame) async {
    if (_closed || failed) return;
    if (_rotation != frame.rotationDegrees) {
      reset();
      _rotation = frame.rotationDegrees;
    }
    if (_busy || (_lastOffer != null && frame.timestampMs - _lastOffer! < 32)) return;
    _lastOffer = frame.timestampMs;
    _busy = true;
    final target = _track;
    try {
      final box = await CricketDetector.detect(
        frame.nv21,
        frame.width,
        frame.height,
        stride: frame.rowStride,
        rotation: frame.rotationDegrees,
        color: true,
      );
      if (_closed || target != _track) return;
      final aspect = frame.rotationDegrees % 180 == 0
          ? frame.width / frame.height
          : frame.height / frame.width;
      target.add(frame.timestampMs, box, aspect);
      measured++;
    } on Object {
      if (!_closed && target == _track) failed = true;
    } finally {
      _busy = false;
    }
  }

  Future<void> dispose() async {
    _closed = true;
    await CricketDetector.release();
  }
}
