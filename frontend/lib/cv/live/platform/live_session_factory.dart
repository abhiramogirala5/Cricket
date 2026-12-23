import 'dart:math' as math;

import 'package:gully_umpire/cv/audio/acoustic_impulse_detector.dart';
import 'package:gully_umpire/cv/live/batter_pose_estimator.dart';
import 'package:gully_umpire/cv/live/frame_source.dart';
import 'package:gully_umpire/cv/live/live_analysis.dart';
import 'package:gully_umpire/cv/live/live_session.dart';
import 'package:gully_umpire/cv/live/platform/camera_rig.dart';
import 'package:gully_umpire/cv/live/platform/cricket_detector.dart';
import 'package:gully_umpire/cv/device/device_policy.dart';
import 'package:gully_umpire/cv/live/platform/mic_audio_feed.dart';
import 'package:gully_umpire/cv/live/platform/mlkit_pose_model.dart';
import 'package:gully_umpire/cv/live/platform/player_pose_model.dart';
import 'package:gully_umpire/cv/live/vision_worker.dart';

/// Opens the phone's back camera asking for [fps] pictures a second.
Future<FrameSource> openPhoneCamera({int fps = 30}) => CameraRig.open(fps: fps);

/// Starts the ball tracker (in its own isolate), batter pose estimator, and microphone audio feed.
///
/// Throws a [StateError] with a message for the person when the tracker cannot start.
Future<LiveSessionPort> openPhoneLiveSession(LiveInputs inputs) async {
  final int fps = math.max(15, math.min(60, inputs.policy.cameraFps));
  final VisionWorker worker = await VisionWorker.start(
    config: VisionWorkerConfig(
      nominalFps: fps,
      replayBudgetBytes: (fps > 30 ? 42 : 24) * 1024 * 1024,
      maxReplayFrames: fps > 30 ? 185 : 150,
    ),
  );
  final AcousticImpulseDetector audio = AcousticImpulseDetector();
  final MicAudioFeed micFeed = MicAudioFeed();
  try {
    final LiveVisionSession session = LiveVisionSession(
      worker: worker,
      detector:
          CricketDetector.supported &&
              inputs.policy.profile != DeviceProfile.low &&
              inputs.policy.profile != DeviceProfile.scoreOnly
          ? LiveCricketDetector()
          : null,
      poseEstimator: BatterPoseEstimator(
        CricketDetector.supported ? PlayerPoseModel() : MlKitPoseModel(),
      ),
      poseIntervalMs: inputs.policy.poseIntervalMs,
      audioAnalyzer: audio,
      // Request mic access only after the camera has delivered a frame,
      // so Android never has two permission dialogs competing at startup.
      onCameraReady: (active) => micFeed.start(
        detector: audio,
        timestampMs: () => active.currentTimestampMs,
        distanceM: () => active.acousticDistanceM,
      ),
      onDispose: micFeed.stop,
      inputs: inputs,
    );
    return session;
  } on Object {
    await micFeed.stop();
    await worker.dispose();
    rethrow;
  }
}
