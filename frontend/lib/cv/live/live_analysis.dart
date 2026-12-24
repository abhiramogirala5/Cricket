import 'dart:typed_data';

import 'package:equatable/equatable.dart';
import 'package:gully_umpire/cv/contracts/audio_impulse.dart';
import 'package:gully_umpire/cv/device/device_policy.dart';
import 'package:gully_umpire/cv/geometry/polygon.dart';
import 'package:gully_umpire/cv/live/ball_kind.dart';
import 'package:gully_umpire/cv/live/live_tracker.dart';
import 'package:gully_umpire/cv/live/pitch_calibration.dart';
import 'package:gully_umpire/cv/live/replay_codec.dart';
import 'package:gully_umpire/cv/live/replay_meta.dart';
import 'package:gully_umpire/cv/live/vision_protocol.dart';
import 'package:gully_umpire/cv/pipelines/ball_observation.dart';
import 'package:gully_umpire/cv/pipelines/delivery_context.dart';
import 'package:gully_umpire/cv/pipelines/delivery_interpreter.dart';
import 'package:gully_umpire/cv/pipelines/delivery_pipeline_config.dart';
import 'package:gully_umpire/cv/pipelines/pose_sample.dart';
import 'package:gully_umpire/cv/rules/umpiring_rules.dart';
import 'package:gully_umpire/cv/scene/scan_readiness.dart';
import 'package:gully_umpire/domain/decisions/wicket_family.dart';
import 'package:gully_umpire/domain/models/enums.dart';

/// Version label stored with the suggestions that the live camera produced.
const String liveModelVersion = 'live-hybrid-6';

/// Compare only observations paired to the very same camera frame. The
/// optional detector can veto an inconsistent track, never certify a call.
bool conflictingBallTracks(
  List<BallObservation> motion,
  List<List<num>> modelPoints,
  double aspect,
) {
  if (motion.length < 3 || modelPoints.length < 3 || !aspect.isFinite || aspect <= 0) {
    return false;
  }
  final byTime = {for (final point in motion) point.timestampMs: point};
  int paired = 0, conflicts = 0;
  for (final row in modelPoints) {
    if (row.length != 3 ||
        row.first is! int ||
        !(row[1] >= 0 && row[1] <= 1 && row[2] >= 0 && row[2] <= 1)) {
      continue;
    }
    final point = byTime.remove(row.first);
    if (point == null) continue;
    final dx = (point.x - row[1]) * aspect;
    final dy = point.y - row[2];
    // Leave room for blur and different box sizes on the two image scales.
    final tolerance = 2 * point.diameter;
    final squared = dx * dx + dy * dy;
    paired++;
    if (squared > tolerance * tolerance && squared > .02 * .02) conflicts++;
  }
  return conflicts >= 3 && conflicts * 3 >= paired * 2;
}

/// What the live analysis needs to know about the match right now.
final class LiveInputs extends Equatable {
  const LiveInputs({
    required this.policy,
    required this.rules,
    required this.batsmanHeightM,
    required this.ballKind,
    this.strikerId,
    this.hasDeclaredHeight = true,
    this.battingHand = BattingHand.unknown,
    this.bouncersBowledThisOver = 0,
    this.wicket,
    this.wicketConfidence = 0.9,
    this.wicketFamily,
    this.cameraToBatterM,
    this.pitchCalibration,
    this.trackDeliveries = true,
  });

  /// What this phone may do.
  final DevicePolicy policy;

  /// The rules of the match.
  final UmpiringRuleConfig rules;

  /// Height of the batter who is facing (metres).
  final double batsmanHeightM;

  /// Whether [batsmanHeightM] was entered explicitly for this player.
  final bool hasDeclaredHeight;
  final String? strikerId;

  /// Handedness of the striker for off-side vs leg-side wide & LBW rules.
  final BattingHand battingHand;

  /// Shoulder-high bouncers already bowled in the current over.
  final int bouncersBowledThisOver;

  /// The ball that is bowled.
  final BallKind ballKind;

  /// The marked wicket in picture coordinates (0..1), or null when it has not been marked yet.
  final Polygon? wicket;

  /// How sure the app is about the wicket outline (an outline the umpire marked is trusted).
  final double wicketConfidence;

  final WicketFamily? wicketFamily;

  /// How far the phone stands from the batter (metres), or null when the umpire has not said. The
  /// measured distance takes priority over a camera estimate.
  final double? cameraToBatterM;
  final PitchCalibration? pitchCalibration;

  /// Whether delivery tracking is active (disabled while marking the wicket).
  final bool trackDeliveries;

  /// The context the interpreter works with.
  DeliveryContext toContext() {
    final Polygon? outline = wicket;
    return DeliveryContext(
      policy: policy,
      rules: rules,
      batsmanHeightM: batsmanHeightM,
      hasDeclaredHeight: hasDeclaredHeight,
      battingHand: battingHand,
      bouncersBowledThisOver: bouncersBowledThisOver,
      wicket: outline == null
          ? null
          : WicketTarget(polygon: outline, confidence: wicketConfidence, family: wicketFamily),
      readiness: outline == null
          ? ScanReadiness.reposition
          : ScanReadiness.fromConfidence(wicketConfidence),
      cameraToBatterM: cameraToBatterM ?? (hasDeclaredHeight ? pitchCalibration?.cameraM : null),
      distanceEstimated: cameraToBatterM == null && pitchCalibration != null && hasDeclaredHeight,
    );
  }

  LiveInputs copyWith({
    DevicePolicy? policy,
    UmpiringRuleConfig? rules,
    double? batsmanHeightM,
    bool? hasDeclaredHeight,
    BattingHand? battingHand,
    int? bouncersBowledThisOver,
    BallKind? ballKind,
    Polygon? wicket,
    double? wicketConfidence,
    WicketFamily? wicketFamily,
    double? cameraToBatterM,
    PitchCalibration? pitchCalibration,
    bool? trackDeliveries,
    bool withoutDistance = false,
  }) {
    return LiveInputs(
      strikerId: strikerId,
      policy: policy ?? this.policy,
      rules: rules ?? this.rules,
      batsmanHeightM: batsmanHeightM ?? this.batsmanHeightM,
      hasDeclaredHeight: hasDeclaredHeight ?? this.hasDeclaredHeight,
      battingHand: battingHand ?? this.battingHand,
      bouncersBowledThisOver: bouncersBowledThisOver ?? this.bouncersBowledThisOver,
      ballKind: ballKind ?? this.ballKind,
      wicket: wicket ?? this.wicket,
      wicketConfidence: wicketConfidence ?? this.wicketConfidence,
      wicketFamily: wicketFamily ?? this.wicketFamily,
      pitchCalibration: withoutDistance ? null : pitchCalibration ?? this.pitchCalibration,
      cameraToBatterM: withoutDistance ? null : cameraToBatterM ?? this.cameraToBatterM,
      trackDeliveries: trackDeliveries ?? this.trackDeliveries,
    );
  }

  @override
  List<Object?> get props => <Object?>[
    policy,
    rules,
    batsmanHeightM,
    strikerId,
    hasDeclaredHeight,
    battingHand,
    bouncersBowledThisOver,
    ballKind,
    wicket,
    wicketConfidence,
    wicketFamily,
    cameraToBatterM,
    pitchCalibration,
    trackDeliveries,
  ];
}

/// One delivery that the camera followed, with what the app made of it.
final class LiveDeliveryResult {
  const LiveDeliveryResult({
    required this.capture,
    required this.analysis,
    required this.meta,
    required this.receivedAtMs,
    this.replay,
  });

  /// What the tracker saw.
  final LiveDeliveryCapture capture;

  /// What the interpreter concluded.
  final DeliveryAnalysis analysis;

  /// What the replay draws on top of the pictures.
  final ReplayMeta meta;

  /// The replay file (pictures plus [meta]), or null when no pictures were kept.
  final Uint8List? replay;

  /// Time the result was ready (milliseconds since the session started).
  final int receivedAtMs;
}

/// Interprets a delivery that the worker handed over and packs its replay.
///
/// [poses] are the batter poses measured before and during the delivery.
Future<LiveDeliveryResult> analyseLiveDelivery({
  List<List<num>> modelPoints = const [],
  required DecodedCapture decoded,
  required List<PoseSample> poses,
  required LiveInputs inputs,
  required int nowMs,
  Future<List<AudioImpulse>> Function(int fromMs, int toMs)? impulseLookup,
  List<int?> Function(int contactMs)? peakLookup,
}) async {
  final LiveDeliveryCapture capture = decoded.capture;
  final DeliveryPipelineConfig config = DeliveryPipelineConfig.live(
    ballDiameterM: inputs.ballKind.diameterM,
  );
  final DeliveryAnalysis analysis = await interpretDelivery(
    conflictingTrack: conflictingBallTracks(capture.observations, modelPoints, capture.aspectRatio),
    observations: capture.observations,
    detectorRunTimes: capture.frameTimesMs,
    poses: poses,
    aspectRatio: capture.aspectRatio,
    context: inputs.toContext(),
    modelVersion: liveModelVersion,
    isMock: false,
    framesProcessed: capture.framesProcessed,
    frameHeight: capture.frameHeight,
    impulseLookup: impulseLookup,
    peakLookup: peakLookup,
    config: config,
  );
  final calibration = inputs.pitchCalibration;
  final measured = inputs.cameraToBatterM;
  final ReplayMeta meta = ReplayMeta.fromAnalysis(
    setupNote: measured != null
        ? 'Entered phone-to-batter distance ${measured.toStringAsFixed(1)} m.'
        : calibration != null && inputs.hasDeclaredHeight
        ? 'Estimated pitch ${calibration.pitchM.toStringAsFixed(1)} m · phone to batter ${calibration.cameraM.toStringAsFixed(1)} m · setup tilt ${calibration.view.tiltDegrees.round()}°.'
        : null,
    analysis: analysis,
    ballKind: inputs.ballKind,
    aspectRatio: capture.aspectRatio,
    batterHeightM: analysis.batsmanHeightM ?? inputs.batsmanHeightM,
    wicket: inputs.wicket,
    heightUncertaintyM: config.heightUncertaintyM,
    waistRatio: inputs.rules.height.waistHeightRatio,
    shoulderRatio: inputs.rules.height.shoulderHeightRatio,
  );
  final Uint8List? pack = decoded.replay;
  return LiveDeliveryResult(
    capture: capture,
    analysis: analysis,
    meta: meta,
    replay: pack == null
        ? null
        : ReplayCodec.attachMeta(pack, {
            ...meta.toJson(),
            if (modelPoints.isNotEmpty) 'reviewBoxCentersV1': modelPoints,
          }),
    receivedAtMs: nowMs,
  );
}
