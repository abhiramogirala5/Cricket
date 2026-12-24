import 'dart:math' as math;

import 'package:gully_umpire/cv/contracts/audio_impulse.dart';
import 'package:gully_umpire/cv/device/device_policy.dart';
import 'package:gully_umpire/cv/geometry/plane.dart';
import 'package:gully_umpire/cv/geometry/point2d.dart';
import 'package:gully_umpire/cv/geometry/point3d.dart';
import 'package:gully_umpire/cv/pipelines/ball_observation.dart';
import 'package:gully_umpire/cv/pipelines/delivery_context.dart';
import 'package:gully_umpire/cv/pipelines/delivery_geometry.dart';
import 'package:gully_umpire/cv/pipelines/delivery_pipeline_config.dart';
import 'package:gully_umpire/cv/pipelines/delivery_speed.dart';
import 'package:gully_umpire/cv/pipelines/pose_sample.dart';
import 'package:gully_umpire/cv/rules/decision_factory.dart';
import 'package:gully_umpire/cv/rules/edge_review.dart';
import 'package:gully_umpire/cv/rules/lbw_review.dart';
import 'package:gully_umpire/cv/rules/umpiring_rules.dart';
import 'package:gully_umpire/cv/rules/wicket_hit_review.dart';
import 'package:gully_umpire/cv/tracking/ball_track_point.dart';
import 'package:gully_umpire/cv/tracking/speed_estimator.dart';
import 'package:gully_umpire/cv/util/math_utils.dart';
import 'package:gully_umpire/domain/decisions/decision_status.dart';
import 'package:gully_umpire/domain/decisions/delivery_decision.dart';
import 'package:gully_umpire/domain/decisions/delivery_decision_type.dart';
import 'package:gully_umpire/domain/decisions/wicket_family.dart';
import 'package:gully_umpire/domain/models/enums.dart';
import 'package:gully_umpire/features/live_camera/camera_distance.dart';

const String _reasonTrack = 'The ball was not tracked clearly enough.';
const String _reasonBatter = 'The batter was not visible enough to measure.';
const String _reasonArrival = 'The moment the ball reached the batter could not be found.';
const String _reasonPosition = 'The ball position at the batter could not be worked out.';
const String _reasonBounce =
    'There were not enough ball points before the batter to tell whether it bounced.';
const String _reasonLateStart =
    'The ball was first seen too far down the pitch to tell whether it bounced.';
const String _reasonNoContact =
    'No sudden change in the ball\'s path was seen near the batter, so '
    'the edge and LBW checks were not made. That is not a verdict.';
const String _reasonFewPoints =
    'Too few ball points were followed for the edge, LBW and stumps checks. Look at the replay '
    'yourself.';
const String _reasonNoDistance =
    'No ball speed: enter how far the phone is from the batter when '
    'you mark the stumps.';
const String _reasonSpeedUnsure =
    'The ball speed could not be measured well enough for this ball, '
    'so none is shown.';
const String _reasonStumps =
    'The stumps cannot be trusted right now, so the LBW and stumps '
    'checks were not made. Mark them again if the phone was moved.';

/// Turns what the cameras saw (ball detections, detector run times, batter poses) into a
/// [DeliveryAnalysis]. Pure apart from the optional [impulseLookup] for the edge-sound check.
///
/// Nothing here is certain: a single camera cannot see depth, so every result carries a
/// confidence, no result is ever stronger than the weakest measurement behind it, and when the
/// data is not good enough the answer is "not sure" rather than a guess.
Future<DeliveryAnalysis> interpretDelivery({
  bool conflictingTrack = false,
  required List<BallObservation> observations,
  required List<int> detectorRunTimes,
  required List<PoseSample> poses,
  required double aspectRatio,
  required DeliveryContext context,
  required String modelVersion,
  required bool isMock,
  required int framesProcessed,
  int? frameHeight,
  Future<List<AudioImpulse>> Function(int fromMs, int toMs)? impulseLookup,
  List<int?> Function(int contactMs)? peakLookup,
  DeliveryPipelineConfig config = const DeliveryPipelineConfig(),
}) async {
  final DevicePolicy policy = context.policy;
  final UmpiringRuleConfig rules = context.rules;
  final List<String> notes = <String>[];
  final List<BallTrackPoint> trajectory = observations
      .map<BallTrackPoint>((BallObservation o) => o.toTrackPoint())
      .toList();
  final double trackingConfidence = conflictingTrack
      ? 0
      : _trackingConfidence(observations, detectorRunTimes);
  final double poseConfidence = poses.isEmpty
      ? 0
      : meanOf(poses.map<double>((PoseSample p) => p.confidence).toList());
  final double samplingFps = _samplingFps(observations);

  DeliveryAnalysis finish(
    List<DeliveryDecision> decisions, {
    SpeedEstimate? speed,
    double? arrivalMs,
    bool? bounced,
    double? ballHeightM,
    double? ballLateralM,
    double? batsmanHeightM,
    int? bounceMs,
    int? contactMs,
    ReferencePlane? plane,
  }) {
    final List<DeliveryDecision> allowed = <DeliveryDecision>[];
    for (final DeliveryDecision decision in decisions) {
      final DeliveryDecision? kept = policy.apply(decision);
      if (kept != null) {
        DeliveryDecision result = kept;
        if (kept.type == DeliveryDecisionType.edge && peakLookup != null && contactMs != null) {
          final List<int?> peaks = peakLookup(contactMs);
          if (peaks.any((value) => value != null)) {
            result = kept.copyWith(
              evidence: <String, Object?>{...kept.evidence, 'peak_levels_10ms': peaks},
            );
          }
        }
        if (!isMock && result.type == DeliveryDecisionType.lbw && context.wicket != null) {
          result = result.copyWith(
            evidence: <String, Object?>{
              ...result.evidence,
              'wicket_outline': context.wicket!.polygon.toJson(),
              'aspect_ratio': aspectRatio,
            },
          );
        }
        if (!isMock && result.isInconclusive && result.automatedResult != 'INCONCLUSIVE') {
          result = result.copyWith(
            automatedResult: 'INCONCLUSIVE',
            summary: 'Too close to call. Check the replay and decide by hand.',
          );
        }
        allowed.add(result);
      }
    }
    return DeliveryAnalysis(
      trajectory: trajectory,
      trackingConfidence: trackingConfidence,
      poseConfidence: poseConfidence,
      speed: speed,
      decisions: allowed,
      modelVersion: modelVersion,
      isMock: isMock,
      samplingFps: samplingFps,
      framesProcessed: framesProcessed,
      arrivalMs: arrivalMs?.round(),
      bounced: bounced,
      ballHeightM: ballHeightM,
      ballLateralM: ballLateralM,
      batsmanHeightM: batsmanHeightM,
      notes: List<String>.unmodifiable(notes),
      observations: List<BallObservation>.unmodifiable(observations),
      bounceMs: bounceMs,
      contactMs: contactMs,
      plane: plane,
      poses: List<PoseSample>.unmodifiable(poses),
    );
  }

  if (!policy.isUmpiringAvailable || context.readiness.asksToReposition) {
    notes.add('Umpire assistance is not available for this delivery.');
    return finish(const <DeliveryDecision>[]);
  }

  final bool wantWide = rules.wideEnabled && context.readiness.allowsWideAssist;
  final bool wantHeight = rules.noBallEnabled && context.readiness.allowsNoBallAssist;

  List<DeliveryDecision> unsure(String reason) {
    notes.add(reason);
    return <DeliveryDecision>[
      if (wantWide) DecisionFactory.inconclusive(DeliveryDecisionType.wide, reason),
      if (wantHeight) DecisionFactory.inconclusive(DeliveryDecisionType.noBallHeight, reason),
    ];
  }

  if (conflictingTrack) {
    return finish(
      unsure('The trackers followed different objects. Check the replay and score by hand.'),
    );
  }
  if (observations.length < config.minSegmentPoints ||
      trackingConfidence < config.minTrajectoryConfidence) {
    return finish(unsure(_reasonTrack));
  }
  if (poses.length < config.minPoseSamples ||
      (!isMock &&
          (!poseConfidence.isFinite ||
              poseConfidence < 0.65 ||
              !poses.any((p) => (p.timestampMs - observations.first.timestampMs).abs() <= 600)))) {
    return finish(unsure(_reasonBatter));
  }

  // The batter gives the scale: a person of known height standing on the plane the ball
  // arrives at.
  // MCC Law 41.7 requires upright stance at the crease; prioritize pre-flight/stance poses
  // before ball release so shot-making crouch/jump movements do not distort the reference plane.
  final int releaseTime = observations.isNotEmpty ? observations.first.timestampMs : 0;
  final List<PoseSample> preRelease = poses
      .where((PoseSample p) => p.timestampMs <= releaseTime)
      .toList();
  final List<PoseSample> recentPreRelease = preRelease.length > 5
      ? preRelease.sublist(preRelease.length - 5)
      : preRelease;
  final List<PoseSample> referencePoses = recentPreRelease.length >= config.minPoseSamples
      ? recentPreRelease
      : poses;
  final double groundY = medianOf(referencePoses.map<double>((PoseSample p) => p.groundY).toList());
  final double topY = medianOf(referencePoses.map<double>((PoseSample p) => p.topY).toList());
  double effectiveBatsmanHeightM = context.batsmanHeightM;
  if (!context.hasDeclaredHeight) {
    // Chairs, bricks and improvised targets have no reliable physical scale.
    const String needHeight = 'Set the striker’s standing height to check this ball.';
    if (context.wicket?.family != WicketFamily.traditionalStumps ||
        context.wicket!.confidence < 0.7 ||
        !context.wicket!.polygon.isValid) {
      return finish(unsure(needHeight));
    }
    final double? opticalHeight = estimateOpticalBatsmanHeightM(
      batterHeightNorm: groundY - topY,
      wicket: context.wicket!.polygon,
      family: context.wicket!.family ?? WicketFamily.traditionalStumps,
      cameraToBatterM: context.cameraToBatterM,
    );
    if (opticalHeight == null || !opticalHeight.isFinite) {
      return finish(unsure(needHeight));
    }
    effectiveBatsmanHeightM = opticalHeight;
    notes.add('Height estimated from standard stumps. Set standing height for a better scale.');
  }
  if (!isMock &&
      referencePoses.any(
        (p) =>
            !p.centerX.isFinite ||
            p.centerX < 0 ||
            p.centerX > 1 ||
            !p.heightNorm.isFinite ||
            p.topY < 0 ||
            p.groundY > 1 ||
            (p.heightNorm - (groundY - topY)).abs() > (groundY - topY) * 0.20,
      )) {
    return finish(unsure(_reasonBatter));
  }
  if (!(groundY - topY > 0.05) || !(effectiveBatsmanHeightM > 0)) {
    return finish(unsure(_reasonBatter));
  }
  final List<PoseSample> firstSamples = referencePoses.take(3).toList();
  final double startCenterX = medianOf(
    firstSamples.map<double>((PoseSample p) => p.centerX).toList(),
  );
  final ReferencePlane plane = ReferencePlane.fromSubject(
    centerX: startCenterX,
    groundY: groundY,
    topY: topY,
    subjectHeightM: effectiveBatsmanHeightM,
    aspectRatio: aspectRatio,
  );

  final WicketTarget? reference = context.wicket;
  if (!isMock && reference != null && reference.polygon.isValid) {
    final bounds = reference.polygon.bounds;
    // Reject a foreground bowler or spectator far outside the striker's corridor.
    final lateralGap = math.max(0.0, (startCenterX - bounds.centerX).abs() - bounds.width / 2);
    if (lateralGap * aspectRatio > 0.75 * (groundY - topY) ||
        (groundY - bounds.bottom).abs() > 0.60 * (groundY - topY)) {
      return finish(unsure('Check that the blue guide is on the batter closest to the wicket.'));
    }
  }
  final double planeDiameter = config.ballDiameterM / plane.metersPerUnitY;
  final double? arrivalMs = estimateArrivalMs(
    observations,
    planeDiameter: planeDiameter,
    config: config.geometry,
  );
  if (arrivalMs == null) {
    return finish(unsure(_reasonArrival));
  }
  final Point2D? arrivalPoint = ballPositionAt(observations, arrivalMs, config: config.geometry);
  if (arrivalPoint == null) {
    return finish(unsure(_reasonArrival));
  }
  final double lateralM = plane.lateralMeters(arrivalPoint.x);
  final double heightM = plane.heightMeters(arrivalPoint.y);
  if (!lateralM.isFinite ||
      !heightM.isFinite ||
      (!isMock &&
          (heightM < -config.ballDiameterM ||
              !arrivalPoint.isFinite ||
              arrivalPoint.x < 0 ||
              arrivalPoint.x > 1 ||
              arrivalPoint.y < 0 ||
              arrivalPoint.y > 1))) {
    return finish(unsure(_reasonPosition));
  }

  final List<BallObservation> beforeArrival = observations
      .where((BallObservation o) => o.timestampMs <= arrivalMs)
      .toList();
  BounceInfo? bounce = detectBounce(
    beforeArrival,
    arrivalY: arrivalPoint.y,
    config: config.geometry,
  );
  String bounceReason = _reasonBounce;
  if (bounce != null &&
      !bounce.bounced &&
      config.geometry.minBounceViewRatio > 0 &&
      beforeArrival.isNotEmpty &&
      beforeArrival.first.diameter < config.geometry.minBounceViewRatio * planeDiameter) {
    // The track began after the place where a bounce would have been: "no bounce" is a guess.
    bounce = null;
    bounceReason = _reasonLateStart;
  }

  final List<DeliveryDecision> decisions = <DeliveryDecision>[];
  final double wicketConfidence = context.wicket?.confidence ?? 0;

  if (wantWide) {
    final List<PoseSample> upToArrival = poses
        .where((PoseSample p) => p.timestampMs <= arrivalMs)
        .toList();
    final List<PoseSample> lastSamples = upToArrival.length > 3
        ? upToArrival.sublist(upToArrival.length - 3)
        : upToArrival;
    final double endCenterX = lastSamples.isEmpty
        ? startCenterX
        : medianOf(lastSamples.map<double>((PoseSample p) => p.centerX).toList());
    final double shiftM = (endCenterX - startCenterX) * plane.metersPerUnitX;
    final bool movedTowardBall =
        shiftM.abs() >= config.batsmanMoveThresholdM &&
        (shiftM > 0) == (lateralM > 0) &&
        lateralM.abs() > 0.05;
    final WicketTarget? wicket = context.wicket;
    final double? wicketCenterXM = wicket != null && wicket.polygon.isValid
        ? plane.lateralMeters(wicket.polygon.bounds.centerX)
        : null;
    final double? wicketHalfWidthM = wicket != null && wicket.polygon.isValid
        ? (wicket.polygon.bounds.width * 0.5) * plane.metersPerUnitX
        : null;
    final WideAssessment line = assessWide(
      ballAtBatsmanPlane: Point3D(lateralM, heightM, 0),
      batsmanCenter: const Point3D(0, 0, 0),
      batsmanHeightM: effectiveBatsmanHeightM,
      lateralReachMultiplier: rules.lateralReachMultiplier,
      batsmanMovedTowardBall: movedTowardBall,
      wicketConfidence: wicketConfidence,
      trajectoryConfidence: math.min(poseConfidence, trackingConfidence),
      battingHand: context.battingHand,
      wicketCenterXM: wicketCenterXM,
      wicketHalfWidthM: wicketHalfWidthM,
    );
    final bool stale = lastSamples.isEmpty || arrivalMs - lastSamples.last.timestampMs > 600;
    if (!isMock &&
        (stale || movedTowardBall || (line.distanceM - line.reachM).abs() < config.ballDiameterM)) {
      decisions.add(
        DecisionFactory.inconclusive(
          DeliveryDecisionType.wide,
          stale
              ? 'The stance was lost near arrival.'
              : movedTowardBall
              ? 'The batter moved towards the ball. Check reach on replay.'
              : 'The ball was too close to the wide line.',
        ),
      );
    } else {
      final DeliveryDecision wide = DecisionFactory.wide(line);
      decisions.add(
        wide.copyWith(
          evidence: <String, Object?>{
            ...wide.evidence,
            if (wicketCenterXM != null) 'stance_from_wicket_m': -wicketCenterXM,
            'stance_shift_m': shiftM,
          },
        ),
      );
    }
  }

  if (wantHeight) {
    if (bounce == null) {
      notes.add(bounceReason);
      decisions.add(DecisionFactory.inconclusive(DeliveryDecisionType.noBallHeight, bounceReason));
    } else {
      decisions.add(
        DecisionFactory.heightNoBall(
          assessHeightNoBall(
            ballHeightM: heightM,
            batsmanHeightM: effectiveBatsmanHeightM,
            bounced: bounce.bounced,
            rules: rules.height,
            measurementConfidence: math.min(poseConfidence, trackingConfidence),
            uncertaintyM: config.heightUncertaintyM,
            bouncersBowledThisOver: context.bouncersBowledThisOver,
          ),
        ),
      );
    }
  }

  // Review aids: only with enough ball points, and (for the wicket) only when it was found well.
  int? pathChangeMs;
  bool visualContact = false;
  final bool enoughPoints = beforeArrival.length >= policy.minTrackPointsForReview;
  final bool wicketUsable = context.wicket != null && context.readiness.allowsWicketDependentReview;
  if (enoughPoints) {
    final WicketTarget? wicket = context.wicket;
    if ((rules.wicketHitEnabled || rules.lbwReviewEnabled) && !(wicketUsable && wicket != null)) {
      notes.add(_reasonStumps);
    }
    if (rules.wicketHitEnabled && wicketUsable && wicket != null) {
      decisions.add(
        DecisionFactory.wicketHit(
          assessWicketHit(
            track: trajectory,
            fromTimestampMs: arrivalMs.round(),
            wicketTarget: wicket.polygon,
            wicketConfidence: wicket.confidence,
            trackingConfidence: trackingConfidence,
          ),
        ),
      );
    }
    if (rules.edgeReviewEnabled || rules.lbwReviewEnabled) {
      bool nearBatter(BallObservation point) {
        final y = plane.heightMeters(point.y);
        return plane.lateralMeters(point.x).abs() <= effectiveBatsmanHeightM * 0.75 &&
            y > config.ballDiameterM &&
            y <= effectiveBatsmanHeightM * 1.2;
      }

      final ContactInfo? sharp = detectContact(
        observations,
        arrivalMs: arrivalMs,
        afterBounceMs: bounce?.timestampMs,
        config: config.geometry,
      );
      final bool sharpNear =
          sharp != null &&
          (isMock || observations.any((p) => p.timestampMs == sharp.timestampMs && nearBatter(p)));
      final int? faint = !sharpNear && !isMock && rules.edgeReviewEnabled && bounce != null
          ? faintDeflection(
              observations: observations,
              arrivalMs: arrivalMs,
              bounceMs: bounce.timestampMs,
              aspectRatio: aspectRatio,
              planeDiameter: planeDiameter,
              trackingConfidence: trackingConfidence,
              nearBatter: nearBatter,
              frameHeight: frameHeight,
            )
          : null;
      final int? contactMs = sharpNear ? sharp.timestampMs : faint;
      if (contactMs != null) {
        visualContact = true;
        pathChangeMs = contactMs;
        final List<BallObservation> afterBounce = observations
            .where(
              (BallObservation o) =>
                  bounce?.timestampMs == null || o.timestampMs >= bounce!.timestampMs!,
            )
            .toList();
        final List<BallTrackPoint> before = afterBounce
            .where((BallObservation o) => o.timestampMs < contactMs)
            .map<BallTrackPoint>((BallObservation o) => o.toTrackPoint())
            .toList();
        final List<BallTrackPoint> after = observations
            .where((BallObservation o) => o.timestampMs >= contactMs)
            .map<BallTrackPoint>((BallObservation o) => o.toTrackPoint())
            .toList();
        if (rules.edgeReviewEnabled) {
          List<AudioImpulse>? impulses;
          if (impulseLookup != null) {
            final peaks = peakLookup?.call(contactMs);
            if (peaks == null || peaks.skip(6).take(9).whereType<int>().length >= 7) {
              impulses = await impulseLookup(contactMs - 40, contactMs + 40);
            }
          }
          final decision = DecisionFactory.edge(
            assessEdge(
              before: before,
              after: after,
              aspectRatio: isMock ? 1 : aspectRatio,
              contactTimestampMs: contactMs,
              trackingConfidence: trackingConfidence,
              impulses: impulses,
            ),
          );
          decisions.add(
            faint == null
                ? decision
                : decision.copyWith(
                    status: DecisionStatus.reviewRecommended,
                    automatedResult: 'REVIEW_RECOMMENDED',
                    confidence: math.min(0.6, trackingConfidence),
                    evidence: <String, Object?>{...decision.evidence, 'small_deflection': true},
                    summary:
                        'Small path change near the batter. Check for bat, pad or ground contact.',
                  ),
          );
        }
        if (sharpNear && rules.lbwReviewEnabled && wicketUsable && wicket != null) {
          final List<BallTrackPoint> preImpact = afterBounce
              .where((BallObservation o) => o.timestampMs <= contactMs)
              .map<BallTrackPoint>((BallObservation o) => o.toTrackPoint())
              .toList();
          Point2D? bouncePt;
          if (bounce?.bounced == true && bounce?.timestampMs != null) {
            for (final BallObservation o in observations) {
              if (o.timestampMs == bounce!.timestampMs) {
                bouncePt = o.position;
                break;
              }
            }
          }
          decisions.add(
            DecisionFactory.lbw(
              assessLbw(
                preImpact: preImpact,
                wicketTarget: wicket.polygon,
                wicketConfidence: wicket.confidence,
                trackingConfidence: trackingConfidence,
                bouncePoint: bouncePt,
                battingHand: context.battingHand,
              ),
            ),
          );
        }
      } else {
        // Fallback for faint edges: when no sharp visual kink occurred, check if a live mic
        // captured a crisp willow-band impulse near arrival so UltraEdge can still evaluate it.
        bool evaluatedAcousticEdge = false;
        if (rules.edgeReviewEnabled && impulseLookup != null) {
          final int arrivalRound = arrivalMs.round();
          final List<AudioImpulse> nearArrival = await impulseLookup(
            arrivalRound - 80,
            arrivalRound + 120,
          );
          AudioImpulse? strongest;
          for (final AudioImpulse imp in nearArrival) {
            if (imp.impulseConfidence >= 0.45 &&
                imp.spectralCentroid >= 1500 &&
                imp.peakAmplitude >= 0.15) {
              if (strongest == null || imp.impulseConfidence > strongest.impulseConfidence) {
                strongest = imp;
              }
            }
          }
          if (strongest != null) {
            final int spikeMs = strongest.timestampMs;
            final List<BallObservation> afterBounce = observations
                .where(
                  (BallObservation o) =>
                      bounce?.timestampMs == null || o.timestampMs >= bounce!.timestampMs!,
                )
                .toList();
            final List<BallTrackPoint> before = afterBounce
                .where((BallObservation o) => o.timestampMs < spikeMs)
                .map<BallTrackPoint>((BallObservation o) => o.toTrackPoint())
                .toList();
            final List<BallTrackPoint> after = observations
                .where((BallObservation o) => o.timestampMs >= spikeMs)
                .map<BallTrackPoint>((BallObservation o) => o.toTrackPoint())
                .toList();
            if (before.length >= edgeMinBefore && after.length >= edgeMinAfter) {
              pathChangeMs = spikeMs;
              evaluatedAcousticEdge = true;
              decisions.add(
                DecisionFactory.edge(
                  assessEdge(
                    before: before,
                    after: after,
                    contactTimestampMs: spikeMs,
                    aspectRatio: isMock ? 1 : aspectRatio,
                    trackingConfidence: trackingConfidence,
                    impulses: nearArrival,
                  ),
                ),
              );
            }
          }
        }
        if (!evaluatedAcousticEdge) {
          notes.add(_reasonNoContact);
        }
        // Pad-stop LBW fallback: if the ball disappeared right at arrival near the batter's legs
        // (no 3 post-contact observations because the pad stopped/occluded it), still run LBW.
        if (rules.lbwReviewEnabled &&
            wicketUsable &&
            wicket != null &&
            observations.last.timestampMs <= arrivalMs + 15 &&
            lateralM.abs() <= 0.45 &&
            heightM <= 1.15) {
          final List<BallObservation> afterBounceObs = observations
              .where(
                (BallObservation o) =>
                    bounce?.timestampMs == null || o.timestampMs >= bounce!.timestampMs!,
              )
              .toList();
          if (afterBounceObs.length >= lbwMinPoints) {
            final List<BallTrackPoint> preImpact = afterBounceObs
                .map<BallTrackPoint>((BallObservation o) => o.toTrackPoint())
                .toList();
            Point2D? bouncePt;
            if (bounce?.bounced == true && bounce?.timestampMs != null) {
              for (final BallObservation o in observations) {
                if (o.timestampMs == bounce!.timestampMs) {
                  bouncePt = o.position;
                  break;
                }
              }
            }
            decisions.add(
              DecisionFactory.lbw(
                assessLbw(
                  preImpact: preImpact,
                  wicketTarget: wicket.polygon,
                  wicketConfidence: wicket.confidence,
                  trackingConfidence: trackingConfidence,
                  bouncePoint: bouncePt,
                  battingHand: context.battingHand,
                ),
              ),
            );
          }
        }
      }
    }
  } else if (rules.wicketHitEnabled || rules.edgeReviewEnabled || rules.lbwReviewEnabled) {
    notes.add(_reasonFewPoints);
  }

  // No-ball takes precedence. Possible contact also invalidates an unqualified wide.
  final bool noBall = decisions.any(
    (d) =>
        d.type == DeliveryDecisionType.noBallHeight &&
        !d.isInconclusive &&
        d.automatedResult == 'NO_BALL',
  );
  if (!isMock) {
    for (int i = 0; i < decisions.length; i++) {
      final d = decisions[i];
      if (d.type == DeliveryDecisionType.wide &&
          d.automatedResult == 'WIDE' &&
          (noBall || pathChangeMs != null)) {
        decisions[i] = DecisionFactory.inconclusive(
          d.type,
          noBall
              ? 'Check the no-ball first. Only one extra applies.'
              : 'Check for bat or body contact before awarding a wide.',
        );
      } else if (d.type == DeliveryDecisionType.edge && !visualContact) {
        decisions[i] = d.copyWith(
          status: DecisionStatus.reviewRecommended,
          automatedResult: 'REVIEW_RECOMMENDED',
          evidence: <String, Object?>{...d.evidence, 'sound_only': true},
          summary: 'A sound was detected without a clear change of direction. Check the replay.',
        );
      } else if (d.type == DeliveryDecisionType.lbw &&
          (noBall ||
              !visualContact ||
              bounce == null ||
              (bounce.bounced && context.battingHand == BattingHand.unknown))) {
        final String reason = noBall
            ? 'A no-ball rules out LBW.'
            : !visualContact
            ? 'The track ended without clear evidence of pad contact.'
            : 'Check the pitching line and batting hand.';
        decisions[i] = DecisionFactory.inconclusive(
          d.type,
          reason,
        ).copyWith(evidence: <String, Object?>{...d.evidence, 'reason': reason});
      }
    }
  }

  final SpeedEstimate? speed = _speed(
    policy: policy,
    context: context,
    observations: observations,
    arrivalMs: arrivalMs,
    bounce: bounce,
    planeDiameter: planeDiameter,
    aspectRatio: aspectRatio,
    trackingConfidence: trackingConfidence,
    config: config,
  );
  if (speed != null && context.distanceEstimated) {
    notes.add('Speed uses an estimated phone distance. Check the distance with a tape measure.');
  }
  if (speed == null) {
    final String? why = _whyNoSpeed(policy, context);
    if (why != null) {
      notes.add(why);
    }
  }

  return finish(
    decisions,
    speed: speed,
    arrivalMs: arrivalMs,
    bounced: bounce?.bounced,
    ballHeightM: heightM,
    ballLateralM: lateralM,
    batsmanHeightM: effectiveBatsmanHeightM,
    bounceMs: bounce?.timestampMs,
    contactMs: pathChangeMs,
    plane: plane,
  );
}

/// Quality (0..1) of the ball track: how sure the detector was, how many of the detector runs found
/// the ball, and how many points there are.
double _trackingConfidence(List<BallObservation> observations, List<int> detectorRunTimes) {
  if (observations.isEmpty) {
    return 0;
  }
  final int first = observations.first.timestampMs;
  final int last = observations.last.timestampMs;
  int runs = 0;
  for (final int time in detectorRunTimes) {
    if (time >= first && time <= last) {
      runs += 1;
    }
  }
  final double hitRate = math.min(1.0, observations.length / math.max(1, runs));
  final double meanConfidence = meanOf(
    observations.map<double>((BallObservation o) => o.confidence).toList(),
  );
  final double enough = scoreRising(observations.length.toDouble(), low: 3, high: 8);
  return clamp01(meanConfidence * math.sqrt(hitRate) * enough);
}

/// Effective detections per second, from the median time between observations.
double _samplingFps(List<BallObservation> observations) {
  if (observations.length < 2) {
    return 0;
  }
  final List<double> gaps = <double>[
    for (int i = 1; i < observations.length; i++)
      (observations[i].timestampMs - observations[i - 1].timestampMs).toDouble(),
  ];
  final double median = medianOf(gaps);
  if (!(median > 0)) {
    return 0;
  }
  return clampDouble(1000.0 / median, 1, 240);
}

/// The speed of the ball, when this phone and this delivery allow one.
///
/// With a phone-to-batter distance the speed is measured from how fast the ball shrinks (see
/// [estimateDepthSpeed]). Without one, only the simulator's assumed flight distance can give a
/// speed; the live camera has neither and shows none.
SpeedEstimate? _speed({
  required DevicePolicy policy,
  required DeliveryContext context,
  required List<BallObservation> observations,
  required double arrivalMs,
  required BounceInfo? bounce,
  required double planeDiameter,
  required double aspectRatio,
  required double trackingConfidence,
  required DeliveryPipelineConfig config,
}) {
  switch (policy.speed) {
    case SpeedMode.disabled:
    case SpeedMode.relativeOnly:
      return null;
    case SpeedMode.ifCalibrated:
      if (trackingConfidence < 0.7) {
        return null;
      }
    case SpeedMode.enabled:
      break;
  }
  final double? distanceM = context.cameraToBatterM;
  if (distanceM != null) {
    // Do not rescue a rejected fit by guessing a release point or bounce slowdown.
    return estimateDepthSpeed(
      observations: observations,
      arrivalMs: arrivalMs,
      bounce: bounce,
      planeDiameter: planeDiameter,
      cameraToBatterM: distanceM,
      config: context.distanceEstimated
          ? const DepthSpeedConfig(distanceRelativeError: 0.15)
          : const DepthSpeedConfig(),
      ballDiameterM: config.ballDiameterM,
      aspectRatio: aspectRatio,
      trackingConfidence: trackingConfidence,
    );
  }
  final double? flightM = context.assumedFlightDistanceM;
  if (flightM == null) {
    return null;
  }
  final List<double> gaps = <double>[
    for (int i = 1; i < observations.length; i++)
      (observations[i].timestampMs - observations[i - 1].timestampMs).toDouble(),
  ];
  if (gaps.isEmpty) {
    return null;
  }
  return SpeedEstimator.estimate(
    releaseMs: observations.first.timestampMs,
    arrivalMs: arrivalMs.round(),
    flightDistanceM: flightM,
    trackingConfidence: trackingConfidence * config.speedTrackingFactor,
    frameIntervalMs: medianOf(gaps),
  );
}

/// Why no speed is shown, for the notes: null when none is expected (the phone does not measure
/// speeds, or the speed comes from the simulator's assumed flight).
String? _whyNoSpeed(DevicePolicy policy, DeliveryContext context) {
  if (policy.speed != SpeedMode.ifCalibrated && policy.speed != SpeedMode.enabled) {
    return null;
  }
  if (context.cameraToBatterM != null) {
    return _reasonSpeedUnsure;
  }
  return context.assumedFlightDistanceM == null ? _reasonNoDistance : null;
}
