import 'dart:typed_data' show Float64List;
import 'package:flutter/services.dart';
import 'package:gully_umpire/cv/live/batter_pose_estimator.dart';
import 'package:gully_umpire/cv/live/crop_pose.dart';
import 'package:gully_umpire/cv/live/platform/mlkit_pose_model.dart';

/// Revert to the existing pose engine only on a platform failure. No pose
/// or an ambiguous frame must never silently trigger a different selection.
class PlayerPoseModel implements MultiPoseModel {
  static const channel = MethodChannel('com.gullyumpire.gully_umpire/poses');
  MlKitPoseModel? _fallback;
  @override
  bool get degraded => _fallback != null;
  bool _closed = false;

  @override
  Future<List<List<CropLandmark?>>> poses({
    required Uint8List nv21,
    required int width,
    required int height,
    required int rotationDegrees,
  }) async {
    if (_closed) return [];
    if (_fallback == null) {
      try {
        final raw = await channel
            .invokeListMethod<Float64List>('poses', {
              'nv21': nv21,
              'w': width,
              'h': height,
              'turn': rotationDegrees,
            })
            .timeout(const Duration(seconds: 7));
        final w = rotationDegrees % 180 == 0 ? width : height;
        final h = rotationDegrees % 180 == 0 ? height : width;
        return [
          for (final row in raw ?? const <Float64List>[])
            if (row.length == 99)
              [
                for (int i = 0; i < 99; i += 3)
                  if (row[i] >= 0 &&
                      row[i] < w &&
                      row[i + 1] >= 0 &&
                      row[i + 1] < h &&
                      row[i + 2].isFinite)
                    CropLandmark(x: row[i], y: row[i + 1], likelihood: row[i + 2].clamp(0.0, 1.0))
                  else
                    null,
              ],
        ];
      } on Object {
        if (_closed) return [];
        _fallback = MlKitPoseModel();
      }
    }
    final single = await _fallback!.detect(
      nv21: nv21,
      width: width,
      height: height,
      rotationDegrees: rotationDegrees,
    );
    return [if (single != null) single];
  }

  @override
  Future<List<CropLandmark?>?> detect({
    required Uint8List nv21,
    required int width,
    required int height,
    required int rotationDegrees,
  }) async {
    final all = await poses(
      nv21: nv21,
      width: width,
      height: height,
      rotationDegrees: rotationDegrees,
    );
    return all.length == 1 ? all.single : null;
  }

  @override
  Future<void> close() async {
    _closed = true;
    await _fallback?.close();
    try {
      await channel.invokeMethod<void>('release').timeout(const Duration(seconds: 2));
    } on Object {
      /* Native activity teardown also closes the model. */
    }
  }
}
