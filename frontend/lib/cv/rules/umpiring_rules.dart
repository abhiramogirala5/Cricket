import 'dart:math' as math;

import 'package:equatable/equatable.dart';
import 'package:gully_umpire/cv/geometry/point3d.dart';
import 'package:gully_umpire/domain/models/enums.dart';

/// Result of [UmpiringRules.classifyWide].
enum WideResult {
  wide('WIDE'),
  notWide('NOT_WIDE'),
  inconclusive('INCONCLUSIVE');

  const WideResult(this.wire);

  /// Value stored as `automated_result`.
  final String wire;
}

/// Result of [UmpiringRules.classifyHeightNoBall].
enum HeightNoBallResult {
  noBall('NO_BALL'),
  legal('LEGAL');

  const HeightNoBallResult(this.wire);

  /// Value stored as `automated_result`.
  final String wire;
}

/// Local rules for height no-balls (spec §9 `HeightRuleConfig`).
///
/// The waist and shoulder ratios are fractions of the batsman's height. The spec does not give
/// numbers; these are ordinary anatomical proportions and can be tuned per match.
final class HeightRuleConfig extends Equatable {
  const HeightRuleConfig({
    this.fullTossAboveWaistIsNoBall = true,
    this.bouncedAboveShoulderIsNoBall = false,
    this.aboveHeadIsNoBall = true,
    this.waistHeightRatio = 0.55,
    this.shoulderHeightRatio = 0.82,
    this.maxBouncersPerOver,
  });

  final bool fullTossAboveWaistIsNoBall;
  final bool bouncedAboveShoulderIsNoBall;

  /// A ball above the batsman's head is a no-ball whether or not it bounced.
  final bool aboveHeadIsNoBall;

  final double waistHeightRatio;
  final double shoulderHeightRatio;

  /// Optional limit of shoulder-high bouncers per over before extra bouncers become no-balls.
  final int? maxBouncersPerOver;

  @override
  List<Object?> get props => <Object?>[
        fullTossAboveWaistIsNoBall,
        bouncedAboveShoulderIsNoBall,
        aboveHeadIsNoBall,
        waistHeightRatio,
        shoulderHeightRatio,
        maxBouncersPerOver,
      ];
}

/// Computed lateral distance, reach limit, and side (`OFF_SIDE`, `LEG_SIDE`, `SYMMETRIC`).
typedef WideGeometry = ({double distanceM, double reachM, String side});

/// Deterministic wide / height no-ball rules (spec §9). Pure functions, no I/O.
abstract final class UmpiringRules {
  /// Below this wicket or trajectory confidence no wide call is made.
  static const double minWideConfidence = 0.7;

  /// Standard regulation stump span half-width (9 in = 0.2286 m -> 0.1143 m half-width).
  static const double defaultWicketHalfWidthM = 0.1143;

  /// Computes lateral distance and reach limit taking into account batsman height,
  /// batting hand, and the wicket/off-leg line when known.
  ///
  /// Looking from behind the bowler's end:
  /// * Right-hander: `+x` (image right) is leg side, `-x` (image left) is off side.
  /// * Left-hander: `-x` (image left) is leg side, `+x` (image right) is off side.
  static WideGeometry wideGeometry({
    required Point3D ballAtBatsmanPlane,
    required Point3D batsmanCenter,
    required double batsmanHeightM,
    required double lateralReachMultiplier,
    BattingHand battingHand = BattingHand.unknown,
    double? wicketCenterXM,
    double? wicketHalfWidthM,
  }) {
    final double offReach = batsmanHeightM * lateralReachMultiplier;
    if (battingHand == BattingHand.unknown) {
      return (
        distanceM: (ballAtBatsmanPlane.x - batsmanCenter.x).abs(),
        reachM: offReach,
        side: 'SYMMETRIC',
      );
    }

    final double lineCenterX = wicketCenterXM ?? batsmanCenter.x;
    final double deltaFromWicket = ballAtBatsmanPlane.x - lineCenterX;
    final bool isLegSide = battingHand == BattingHand.right
        ? deltaFromWicket > 0
        : deltaFromWicket < 0;

    if (isLegSide) {
      // Leg-side wides are anchored to the leg stump line (stricter than off-side reach).
      final double stumpHalf = wicketHalfWidthM ?? defaultWicketHalfWidthM;
      final double legReach = math.min(offReach, stumpHalf + batsmanHeightM * 0.13);
      return (
        distanceM: deltaFromWicket.abs(),
        reachM: legReach,
        side: 'LEG_SIDE',
      );
    }

    // Off-side wide is governed by batsman reach from their stance/crease line.
    final double offAnchorX = wicketCenterXM == null
        ? batsmanCenter.x
        : (battingHand == BattingHand.right
            ? math.min(batsmanCenter.x, wicketCenterXM)
            : math.max(batsmanCenter.x, wicketCenterXM));
    return (
      distanceM: (ballAtBatsmanPlane.x - offAnchorX).abs(),
      reachM: offReach,
      side: 'OFF_SIDE',
    );
  }

  /// A wide is a ball that passes further from the batsman's line/reach than permitted.
  ///
  /// * Inconclusive when the wicket or the trajectory is not trustworthy enough.
  /// * Never a wide when the batsman moved towards the ball.
  /// * Applies leg-side vs off-side line rules when [battingHand] is known.
  static WideResult classifyWide({
    required Point3D ballAtBatsmanPlane,
    required Point3D batsmanCenter,
    required double batsmanHeightM,
    required double lateralReachMultiplier,
    required bool batsmanMovedTowardBall,
    required double wicketConfidence,
    required double trajectoryConfidence,
    BattingHand battingHand = BattingHand.unknown,
    double? wicketCenterXM,
    double? wicketHalfWidthM,
  }) {
    if (wicketConfidence < minWideConfidence || trajectoryConfidence < minWideConfidence) {
      return WideResult.inconclusive;
    }
    if (batsmanMovedTowardBall) {
      return WideResult.notWide;
    }
    final WideGeometry geom = wideGeometry(
      ballAtBatsmanPlane: ballAtBatsmanPlane,
      batsmanCenter: batsmanCenter,
      batsmanHeightM: batsmanHeightM,
      lateralReachMultiplier: lateralReachMultiplier,
      battingHand: battingHand,
      wicketCenterXM: wicketCenterXM,
      wicketHalfWidthM: wicketHalfWidthM,
    );
    return geom.distanceM > geom.reachM ? WideResult.wide : WideResult.notWide;
  }

  /// Height no-ball rules:
  /// a full toss above the waist, a bounced ball above the shoulder (if enabled or over-limit
  /// bouncer count exceeded) and any ball above the batsman's head (if enabled) are no-balls.
  static HeightNoBallResult classifyHeightNoBall({
    required double ballHeightM,
    required double batsmanHeightM,
    required bool bounced,
    required HeightRuleConfig rules,
    int bouncersBowledThisOver = 0,
  }) {
    final double waist = batsmanHeightM * rules.waistHeightRatio;
    final double shoulder = batsmanHeightM * rules.shoulderHeightRatio;

    if (!bounced && rules.fullTossAboveWaistIsNoBall && ballHeightM > waist) {
      return HeightNoBallResult.noBall;
    }
    if (bounced && rules.bouncedAboveShoulderIsNoBall && ballHeightM > shoulder) {
      return HeightNoBallResult.noBall;
    }
    if (bounced &&
        rules.maxBouncersPerOver != null &&
        bouncersBowledThisOver >= rules.maxBouncersPerOver! &&
        ballHeightM > shoulder) {
      return HeightNoBallResult.noBall;
    }
    if (rules.aboveHeadIsNoBall && ballHeightM > batsmanHeightM) {
      return HeightNoBallResult.noBall;
    }
    return HeightNoBallResult.legal;
  }
}

/// Per-match umpiring settings used by the CV layer (the app maps `MatchRules` onto this).
final class UmpiringRuleConfig extends Equatable {
  const UmpiringRuleConfig({
    this.wideEnabled = true,
    this.noBallEnabled = true,
    this.wicketHitEnabled = true,
    this.edgeReviewEnabled = false,
    this.lbwReviewEnabled = false,
    this.lateralReachMultiplier = 0.60,
    this.height = const HeightRuleConfig(),
  });

  final bool wideEnabled;
  final bool noBallEnabled;
  final bool wicketHitEnabled;
  final bool edgeReviewEnabled;
  final bool lbwReviewEnabled;

  /// Fraction of the batsman's height that counts as his sideways reach (0.20 - 1.50).
  final double lateralReachMultiplier;

  final HeightRuleConfig height;

  @override
  List<Object?> get props => <Object?>[
        wideEnabled,
        noBallEnabled,
        wicketHitEnabled,
        edgeReviewEnabled,
        lbwReviewEnabled,
        lateralReachMultiplier,
        height,
      ];
}
