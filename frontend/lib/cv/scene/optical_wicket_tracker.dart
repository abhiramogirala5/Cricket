import 'dart:math' as math;
import 'dart:typed_data';

import 'package:equatable/equatable.dart';
import 'package:gully_umpire/cv/geometry/point2d.dart';
import 'package:gully_umpire/cv/vision/luma_frame.dart';
import 'package:gully_umpire/domain/decisions/wicket_family.dart';
import 'package:gully_umpire/features/live_camera/camera_distance.dart';

/// The result of optical computer vision wicket detection.
final class OpticalWicketResult extends Equatable {
  const OpticalWicketResult({
    required this.corners,
    required this.confidence,
    required this.isOpticallyRefined,
    required this.family,
    this.statusMessage = '',
    this.frameMs,
  });

  final int? frameMs;

  /// Require the same edges in two distinct, recent optical frames.
  bool corroborates(OpticalWicketResult? earlier) {
    if (earlier == null ||
        !isOpticallyRefined ||
        !earlier.isOpticallyRefined ||
        !(confidence >= 0.82 && earlier.confidence >= 0.82) ||
        family != earlier.family ||
        corners.length != 4 ||
        earlier.corners.length != 4 ||
        frameMs == null ||
        earlier.frameMs == null) {
      return false;
    }
    final gap = frameMs! - earlier.frameMs!;
    if (gap <= 0 || gap > 1600) return false;
    final tolerance = (corners.first.distanceTo(corners[2]) * 0.1).clamp(0.006, 0.025);
    return List.generate(
      4,
      (i) => corners[i].distanceTo(earlier.corners[i]),
    ).every((d) => d <= tolerance);
  }

  /// The 4 polygon corners in normalized screen coordinates:
  /// [topLeft, topRight, bottomRight, bottomLeft].
  final List<Point2D> corners;

  /// Optical detection confidence (0.0 to 1.0).
  final double confidence;

  /// Whether the corners were refined by visual edge/contrast analysis
  /// (true) or derived from geometric perspective priors (false).
  final bool isOpticallyRefined;

  final WicketFamily family;

  /// Human-readable explanation of the optical lock.
  final String statusMessage;

  @override
  List<Object?> get props => <Object?>[
    corners,
    confidence,
    isOpticallyRefined,
    family,
    statusMessage,
    frameMs,
  ];
}

/// The result of spatial anchor tracking across consecutive frames.
final class AnchorTrackingResult extends Equatable {
  const AnchorTrackingResult({
    required this.corners,
    required this.displacement,
    required this.confidence,
    required this.hasMoved,
  });

  final List<Point2D> corners;

  /// Net normalized camera displacement (dx, dy) detected in this frame.
  final Point2D displacement;

  /// Tracking confidence (0.0 to 1.0).
  final double confidence;

  /// True if camera movement shifted the polygon.
  final bool hasMoved;

  @override
  List<Object?> get props => <Object?>[corners, displacement, confidence, hasMoved];
}

/// A visual anchor feature point and its grayscale template patch.
final class _AnchorPoint {
  _AnchorPoint({required this.u, required this.v, required this.patch, Uint8List? originalPatch})
    : originalPatch = originalPatch ?? Uint8List.fromList(patch);

  double u;
  double v;
  Uint8List patch;
  final Uint8List originalPatch;

  /// Blends current appearance into the tracking patch while guarding against drift
  /// from the reference [originalPatch].
  void adapt(Uint8List currentPixels, int width, int height, int patchRadius) {
    final int u0 = u.round();
    final int v0 = v.round();
    final int pDiam = 2 * patchRadius + 1;
    final int pCount = pDiam * pDiam;

    if (u0 < patchRadius ||
        u0 >= width - patchRadius ||
        v0 < patchRadius ||
        v0 >= height - patchRadius) {
      return;
    }

    int driftSad = 0;
    int pIdx = 0;
    for (int dy = -patchRadius; dy <= patchRadius; dy++) {
      final int rOffset = (v0 + dy) * width;
      for (int dx = -patchRadius; dx <= patchRadius; dx++) {
        final int curVal = currentPixels[rOffset + u0 + dx];
        final int diff = curVal - originalPatch[pIdx++];
        driftSad += diff < 0 ? -diff : diff;
      }
    }

    // Only adapt if pixel difference from initial anchor is reasonable (< 42 avg gray difference)
    if (driftSad / pCount < 42.0) {
      pIdx = 0;
      for (int dy = -patchRadius; dy <= patchRadius; dy++) {
        final int rOffset = (v0 + dy) * width;
        for (int dx = -patchRadius; dx <= patchRadius; dx++) {
          final int curVal = currentPixels[rOffset + u0 + dx];
          patch[pIdx] = ((patch[pIdx] * 90 + curVal * 10) ~/ 100).clamp(0, 255);
          pIdx++;
        }
      }
    }
  }
}

/// Computer vision pipeline for:
/// 1. Detecting physical stumps / chairs via vertical edge profiling and boundary gradients.
/// 2. Tracking camera motion (spatial anchor) so the marked wicket remains locked on the
///    physical object in world space when the camera pans, tilts, or shakes.
final class OpticalWicketTracker {
  OpticalWicketTracker({this.searchRadiusPixels = 16, this.patchRadius = 5});

  /// Maximum pixel displacement searched between consecutive frames.
  final int searchRadiusPixels;

  /// Radius around feature point for correlation patch ((2*r + 1) x (2*r + 1)).
  final int patchRadius;

  List<Point2D>? _corners;
  List<_AnchorPoint>? _anchors;
  bool _isLocked = false;
  int _consecutiveLossCount = 0;
  int _adaptCounter = 0;

  bool get isAnchorLocked => _isLocked && _corners != null && _anchors != null;
  List<Point2D>? get currentCorners =>
      _corners != null ? List<Point2D>.unmodifiable(_corners!) : null;

  /// Analyzes the visual pixels in [frame] around [searchCenter] to detect the true physical
  /// boundaries of [family] (e.g. 3 vertical stumps, chair, brick stack, bucket, bottles, etc.).
  ///
  /// When [searchCenter] is null, runs a single-pass O(W*H) integral-image scan over the pitch
  /// corridor with O(1) multi-scale window queries, then refines the top proposals.
  /// When [batterGroundPoint] and [batterHeightNorm] are provided, aligns the corridor search
  /// to the batter's crease plane and derives physical prior scale from the batter's stature.
  /// When [inferFamily] is true, classifies the detected silhouette into a likely [WicketFamily].
  OpticalWicketResult detectOrRefineWicket({
    required LumaFrame frame,
    Point2D? searchCenter,
    WicketFamily family = WicketFamily.traditionalStumps,
    double? targetDistanceFeet,
    double zoom = 1.0,
    bool isCentroid = false,
    Point2D? batterGroundPoint,
    double? batterHeightNorm,
    bool inferFamily = false,
  }) {
    final bool hasBatterScale = batterHeightNorm != null && batterHeightNorm > 0.05;
    final double? batterExpectedHNorm = hasBatterScale
        ? ((batterHeightNorm / 1.58) * typicalWicketHeightMetres(family)).clamp(0.025, 0.45)
        : null;

    if (searchCenter != null) {
      return _evaluateWicketAt(
        frame: frame,
        center: searchCenter,
        family: family,
        targetDistanceFeet: targetDistanceFeet,
        zoom: zoom,
        isCentroid: isCentroid,
        expectedHeightNorm: batterExpectedHNorm,
        batterHeightNorm: batterHeightNorm,
        inferFamily: inferFamily,
      );
    }

    // Automatic full-corridor search using O(W*H) summed-area tables + O(1) window scoring.
    final List<Point2D> proposals = _proposeCorridorCenters(
      frame: frame,
      family: family,
      targetDistanceFeet: targetDistanceFeet,
      zoom: zoom,
      batterGroundPoint: batterGroundPoint,
      batterHeightNorm: batterHeightNorm,
      inferFamily: inferFamily,
    );

    OpticalWicketResult? bestRefined;
    for (final Point2D cand in proposals) {
      final OpticalWicketResult candResult = _evaluateWicketAt(
        frame: frame,
        center: cand,
        family: family,
        targetDistanceFeet: targetDistanceFeet,
        zoom: zoom,
        isCentroid: false,
        expectedHeightNorm: batterExpectedHNorm,
        batterHeightNorm: batterHeightNorm,
        inferFamily: inferFamily,
      );
      if (candResult.isOpticallyRefined) {
        if (bestRefined == null || candResult.confidence > bestRefined.confidence) {
          bestRefined = candResult;
        }
      }
    }
    if (bestRefined != null) {
      return bestRefined;
    }

    final Point2D fallbackCenter = batterGroundPoint ?? const Point2D(0.50, 0.65);
    return _evaluateWicketAt(
      frame: frame,
      center: fallbackCenter,
      family: family,
      targetDistanceFeet: targetDistanceFeet,
      zoom: zoom,
      isCentroid: false,
      expectedHeightNorm: batterExpectedHNorm,
      batterHeightNorm: batterHeightNorm,
      inferFamily: inferFamily,
    );
  }

  /// Single-pass O(W_c * H_c) integral-image scan over the pitch corridor with O(1) window checks
  /// to propose up to 3 spatially separated physical target bases (no blind spots).
  List<Point2D> _proposeCorridorCenters({
    required LumaFrame frame,
    required WicketFamily family,
    double? targetDistanceFeet,
    double zoom = 1.0,
    Point2D? batterGroundPoint,
    double? batterHeightNorm,
    bool inferFamily = false,
  }) {
    final int width = frame.width;
    final int height = frame.height;
    if (width < 32 || height < 32) {
      return <Point2D>[batterGroundPoint ?? const Point2D(0.50, 0.65)];
    }

    // Build candidate normalized scales to sweep in O(1) per location.
    final List<(double wNorm, double hNorm)> scales = <(double, double)>[];
    if (batterHeightNorm != null && batterHeightNorm > 0.05) {
      final List<WicketFamily> scaleFamilies = inferFamily
          ? <WicketFamily>[
              WicketFamily.traditionalStumps,
              WicketFamily.brickStack,
              WicketFamily.chair,
            ]
          : <WicketFamily>[family];
      for (final WicketFamily sf in scaleFamilies) {
        final double hNorm = ((batterHeightNorm / 1.58) * typicalWicketHeightMetres(sf)).clamp(
          0.03,
          0.35,
        );
        final double ratio = _familyAspectRatio(sf);
        scales.add(((hNorm * ratio).clamp(0.02, 0.25), hNorm));
      }
    } else if (targetDistanceFeet != null && targetDistanceFeet > 0) {
      final List<Point2D> c = smartWicketCorners(
        family: family,
        targetDistanceFeet: targetDistanceFeet,
        zoom: zoom,
      );
      scales.add(((c[1].x - c[0].x).abs(), (c[2].y - c[0].y).abs()));
    } else {
      // Multi-scale sweep covering short gully (~36 ft) to full pitch (~66 ft)
      final List<Point2D> far = smartWicketCorners(
        family: family,
        targetDistanceFeet: 66.0,
        zoom: zoom,
      );
      final List<Point2D> mid = smartWicketCorners(
        family: family,
        targetDistanceFeet: 40.0,
        zoom: zoom,
      );
      scales.add(((far[1].x - far[0].x).abs(), (far[2].y - far[0].y).abs()));
      scales.add(((mid[1].x - mid[0].x).abs(), (mid[2].y - mid[0].y).abs()));
    }

    double maxHNorm = 0.06;
    for (final (double _, double h) in scales) {
      if (h > maxHNorm) maxHNorm = h;
    }

    // Corridor boundaries in normalized image coordinates.
    final double normMinX;
    final double normMaxX;
    final double groundMinY;
    final double groundMaxY;
    if (batterGroundPoint != null) {
      normMinX = (math.min(batterGroundPoint.x, 0.50) - 0.16).clamp(0.10, 0.70);
      normMaxX = (math.max(batterGroundPoint.x, 0.50) + 0.16).clamp(normMinX + 0.16, 0.90);
      groundMinY = (batterGroundPoint.y - 0.12).clamp(0.28, 0.88);
      groundMaxY = (batterGroundPoint.y + 0.08).clamp(groundMinY + 0.06, 0.94);
    } else {
      normMinX = 0.22;
      normMaxX = 0.78;
      groundMinY = 0.42;
      groundMaxY = 0.86;
    }
    final double normMinY = (groundMinY - maxHNorm * 1.4).clamp(0.08, groundMinY - 0.04);

    final int stride = (width > 240 || height > 240) ? 2 : 1;
    final int x0 = (normMinX * width).floor().clamp(1, width - 3);
    final int x1 = (normMaxX * width).ceil().clamp(x0 + 6, width - 2);
    final int y0 = (normMinY * height).floor().clamp(1, height - 3);
    final int y1 = (groundMaxY * height).ceil().clamp(y0 + 6, height - 2);

    final int cw = ((x1 - x0) ~/ stride) + 1;
    final int ch = ((y1 - y0) ~/ stride) + 1;
    if (cw < 6 || ch < 6) {
      return <Point2D>[batterGroundPoint ?? const Point2D(0.50, 0.65)];
    }

    final int iw = cw + 1;
    final Int32List edgeInt = Int32List(iw * (ch + 1));
    final Int32List lumaInt = Int32List(iw * (ch + 1));
    final Uint8List pixels = frame.pixels;

    for (int gy = 1; gy <= ch; gy++) {
      final int py = y0 + (gy - 1) * stride;
      final int row = py * width;
      final int rowUp = (py - 1) * width;
      final int rowDn = (py + 1) * width;
      final int outRow = gy * iw;
      final int prevOutRow = (gy - 1) * iw;
      int rowEdgeAcc = 0;
      int rowLumaAcc = 0;
      for (int gx = 1; gx <= cw; gx++) {
        final int px = x0 + (gx - 1) * stride;
        final int dx = (pixels[row + px + 1] - pixels[row + px - 1]).abs();
        final int dy = (pixels[rowDn + px] - pixels[rowUp + px]).abs();
        rowEdgeAcc += dx + (dy >> 1);
        rowLumaAcc += pixels[row + px];
        edgeInt[outRow + gx] = edgeInt[prevOutRow + gx] + rowEdgeAcc;
        lumaInt[outRow + gx] = lumaInt[prevOutRow + gx] + rowLumaAcc;
      }
    }

    int rectSum(Int32List sat, int rx0, int ry0, int rx1, int ry1) {
      final int a = rx0.clamp(0, cw);
      final int b = ry0.clamp(0, ch);
      final int c = rx1.clamp(a, cw);
      final int d = ry1.clamp(b, ch);
      return sat[d * iw + c] - sat[b * iw + c] - sat[d * iw + a] + sat[b * iw + a];
    }

    final List<({Point2D pt, double score})> scored = <({Point2D pt, double score})>[];
    final int minGroundGy = (((groundMinY * height - y0) / stride).round()).clamp(3, ch);
    final int maxGroundGy = (((groundMaxY * height - y0) / stride).round()).clamp(minGroundGy, ch);

    for (final (double wNorm, double hNorm) in scales) {
      final int halfWg = math.max(2, ((wNorm * width) / (2 * stride)).round());
      final int hg = math.max(3, ((hNorm * height) / stride).round());
      final int flankWg = math.max(2, halfWg);
      final int stepGx = math.max(1, halfWg ~/ 2);
      final int stepGy = math.max(1, hg ~/ 3);

      for (int gy = minGroundGy; gy <= maxGroundGy; gy += stepGy) {
        final int topGy = math.max(0, gy - hg);
        final int boxH = gy - topGy;
        if (boxH < 2) continue;

        for (int gx = halfWg + 1; gx < cw - halfWg - 1; gx += stepGx) {
          final int bx0 = gx - halfWg;
          final int bx1 = gx + halfWg;
          final int inArea = (bx1 - bx0) * boxH;
          if (inArea <= 0) continue;

          final int lx0 = math.max(0, bx0 - flankWg);
          final int rx1 = math.min(cw, bx1 + flankWg);
          final int flankArea = ((bx0 - lx0) + (rx1 - bx1)) * boxH;
          if (flankArea <= 0) continue;

          final double inEdge = rectSum(edgeInt, bx0, topGy, bx1, gy) / inArea;
          final double outEdge =
              (rectSum(edgeInt, lx0, topGy, bx0, gy) + rectSum(edgeInt, bx1, topGy, rx1, gy)) /
              flankArea;
          final double inLuma = rectSum(lumaInt, bx0, topGy, bx1, gy) / inArea;
          final double outLuma =
              (rectSum(lumaInt, lx0, topGy, bx0, gy) + rectSum(lumaInt, bx1, topGy, rx1, gy)) /
              flankArea;

          final double edgeDiff = math.max(0.0, inEdge - outEdge * 0.85);
          final double lumaDiff = (inLuma - outLuma).abs();
          double rawScore = edgeDiff * 1.4 + lumaDiff * 0.9;
          if (rawScore < 6.0) continue;

          final double normX = (x0 + gx * stride) / width;
          final double normY = (y0 + gy * stride) / height;

          // Pitch-center prior and gentle avoidance of overlapping directly inside batter's shins
          // when a flanking wicket stands right beside the stance.
          final double centerBonus = 1.0 - ((normX - 0.50).abs() * 0.35).clamp(0.0, 0.25);
          double poseWeight = 1.0;
          if (batterGroundPoint != null) {
            final double distX = (normX - batterGroundPoint.x).abs();
            if (distX < 0.025) {
              poseWeight = 0.80;
            } else if (distX <= 0.18) {
              poseWeight = 1.12;
            }
          }
          scored.add((pt: Point2D(normX, normY), score: rawScore * centerBonus * poseWeight));
        }
      }
    }

    scored.sort((a, b) => b.score.compareTo(a.score));

    // Select up to 3 spatially separated peaks, always keeping pitch center fallback covered.
    final List<Point2D> chosen = <Point2D>[];
    for (final ({Point2D pt, double score}) item in scored) {
      bool nearExisting = false;
      for (final Point2D prev in chosen) {
        if ((prev.x - item.pt.x).abs() < 0.05 && (prev.y - item.pt.y).abs() < 0.06) {
          nearExisting = true;
          break;
        }
      }
      if (!nearExisting) {
        chosen.add(item.pt);
        if (chosen.length >= 3) break;
      }
    }
    if (chosen.isEmpty) {
      chosen.add(const Point2D(0.50, 0.65));
      if (batterGroundPoint != null) {
        chosen.add(Point2D((batterGroundPoint.x - 0.06).clamp(0.15, 0.85), batterGroundPoint.y));
        chosen.add(Point2D((batterGroundPoint.x + 0.06).clamp(0.15, 0.85), batterGroundPoint.y));
      }
    }
    return chosen;
  }

  static double _familyAspectRatio(WicketFamily family) => switch (family) {
    WicketFamily.traditionalStumps => 0.08 / 0.16,
    WicketFamily.chair => 0.14 / 0.18,
    WicketFamily.bucket => 0.12 / 0.12,
    WicketFamily.brickStack => 0.10 / 0.14,
    WicketFamily.bottleStack => 0.10 / 0.12,
    WicketFamily.coneStack => 0.10 / 0.14,
    WicketFamily.bagOrObject => 0.12 / 0.14,
    WicketFamily.wallTarget => 0.10 / 0.16,
    WicketFamily.unknownPhysicalObject => 0.10 / 0.14,
  };

  OpticalWicketResult _evaluateWicketAt({
    required LumaFrame frame,
    required Point2D center,
    required WicketFamily family,
    double? targetDistanceFeet,
    double zoom = 1.0,
    bool isCentroid = false,
    double? expectedHeightNorm,
    double? batterHeightNorm,
    bool inferFamily = false,
  }) {
    final List<Point2D> fallbackCorners = smartWicketCorners(
      family: family,
      centerX: center.x,
      groundY: center.y,
      targetDistanceFeet: targetDistanceFeet,
      zoom: zoom,
      isCentroid: isCentroid,
    );

    final int width = frame.width;
    final int height = frame.height;
    if (width < 32 || height < 32) {
      return OpticalWicketResult(
        corners: fallbackCorners,
        confidence: 0.50,
        isOpticallyRefined: false,
        family: family,
        statusMessage: 'Resolution too low for optical edge profiling',
      );
    }

    // Determine perspective prior bounds in pixel coordinates (preferring batter stature when available)
    final double fallbackW = (fallbackCorners[1].x - fallbackCorners[0].x).abs() * width;
    final double fallbackH = (fallbackCorners[2].y - fallbackCorners[0].y).abs() * height;
    final double priorH = (expectedHeightNorm != null && targetDistanceFeet == null)
        ? (expectedHeightNorm * height)
        : fallbackH;
    final double priorW = (expectedHeightNorm != null && targetDistanceFeet == null)
        ? (priorH * _familyAspectRatio(family))
        : fallbackW;

    final int cx = (center.x * width).round().clamp(10, width - 10);
    final int cy = (center.y * height).round().clamp(10, height - 10);

    // Search window: wide enough to enclose chairs, brick stacks, buckets, and stumps without clipping
    final int roiHalfW = math
        .max((priorW * 0.95).round(), (priorH * 0.65).round())
        .clamp(10, width ~/ 3);
    final int roiTopH;
    final int roiBottomH;
    if (isCentroid) {
      roiTopH = (priorH * 0.80).round().clamp(10, height ~/ 2);
      roiBottomH = (priorH * 0.80).round().clamp(10, height ~/ 2);
    } else {
      roiTopH = (priorH * 1.05).round().clamp(12, height ~/ 2);
      roiBottomH = (priorH * 0.45).round().clamp(6, height ~/ 4);
    }

    final int xMin = math.max(1, cx - roiHalfW);
    final int xMax = math.min(width - 2, cx + roiHalfW);
    final int yMin = math.max(1, cy - roiTopH);
    final int yMax = math.min(height - 2, cy + roiBottomH);

    final int roiWidth = xMax - xMin;
    final int roiHeight = yMax - yMin;
    if (roiWidth < 6 || roiHeight < 10) {
      return OpticalWicketResult(
        corners: fallbackCorners,
        confidence: 0.55,
        isOpticallyRefined: false,
        family: family,
        statusMessage: 'Target corridor locked',
      );
    }

    final Uint8List pixels = frame.pixels;

    // Step 1: Joint vertical-edge + foreground-vs-flank-silhouette column profiling.
    // Combining edge gradients (strong on stumps/bottles/chair uprights) with local background-subtracted
    // luma contrast (strong on solid brick stacks, buckets, bags, wall targets) works across all objects.
    final Int32List colGrad = Int32List(roiWidth);
    final Int32List colFg = Int32List(roiWidth);
    int totalGrad = 0;
    int totalFg = 0;
    final int rowStep = roiHeight > 70 ? 2 : 1;
    final int flankCols = math.min(4, math.max(2, roiWidth ~/ 6));
    int sampledRows = 0;

    for (int y = yMin; y <= yMax; y += rowStep) {
      sampledRows++;
      final int rowOffset = y * width;
      int bgSum = 0;
      for (int c = 0; c < flankCols; c++) {
        bgSum += pixels[rowOffset + xMin + c] + pixels[rowOffset + xMax - 1 - c];
      }
      final int bgMean = bgSum ~/ (flankCols * 2);

      for (int x = xMin; x < xMax; x++) {
        final int localIdx = x - xMin;
        final int g = (pixels[rowOffset + x + 1] - pixels[rowOffset + x - 1]).abs();
        final int fg = (pixels[rowOffset + x] - bgMean).abs();
        colGrad[localIdx] += g;
        colFg[localIdx] += fg;
        totalGrad += g;
        totalFg += fg;
      }
    }
    sampledRows = math.max(1, sampledRows);

    // 3-point moving average smoothing to eliminate texture noise
    final Int32List smoothedGrad = Int32List(roiWidth);
    final Int32List smoothedFg = Int32List(roiWidth);
    int maxSmoothGrad = 0;
    int maxSmoothFg = 0;
    for (int i = 0; i < roiWidth; i++) {
      final int prevG = i > 0 ? colGrad[i - 1] : colGrad[i];
      final int nextG = i < roiWidth - 1 ? colGrad[i + 1] : colGrad[i];
      final int smG = (prevG + 2 * colGrad[i] + nextG) ~/ 4;
      smoothedGrad[i] = smG;
      if (smG > maxSmoothGrad) maxSmoothGrad = smG;

      final int prevF = i > 0 ? colFg[i - 1] : colFg[i];
      final int nextF = i < roiWidth - 1 ? colFg[i + 1] : colFg[i];
      final int smF = (prevF + 2 * colFg[i] + nextF) ~/ 4;
      smoothedFg[i] = smF;
      if (smF > maxSmoothFg) maxSmoothFg = smF;
    }

    final double meanGrad = totalGrad / (roiWidth * sampledRows);
    final double colMeanGrad = totalGrad / math.max(1, roiWidth);
    final double colMeanFg = totalFg / math.max(1, roiWidth);
    final double peakPerRow = maxSmoothGrad / sampledRows;
    final double peakContrast = colMeanGrad > 0 ? maxSmoothGrad / colMeanGrad : 0.0;
    final double fgContrastRatio = colMeanFg > 0 ? maxSmoothFg / colMeanFg : 0.0;

    final int gradThreshold = math.max(
      10,
      (meanGrad * 1.35 * sampledRows / (roiHeight / 2).clamp(1.0, 200.0)).round(),
    );
    final int gradFloorThreshold = math.max(
      12,
      ((totalGrad / (roiWidth * math.max(1, roiHeight ~/ 2))) * 1.35).round(),
    );
    final int effectiveGradThresh = math.min(gradThreshold, gradFloorThreshold);
    final int fgThresh = math.max(14 * sampledRows, (colMeanFg * 1.30).round());

    // Mark active columns (either strong vertical edge or clear foreground silhouette contrast)
    final List<bool> activeCol = List<bool>.filled(roiWidth, false);
    int strongColCount = 0;
    for (int i = 0; i < roiWidth; i++) {
      if (smoothedGrad[i] >= effectiveGradThresh ||
          (fgContrastRatio >= 1.30 && smoothedFg[i] >= fgThresh)) {
        activeCol[i] = true;
        strongColCount++;
      }
    }

    // Bridge gaps between parts of the same wicket (3 stumps, chair uprights, stacked cones/bottles)
    // while discarding isolated distant background clutter near ROI margins.
    final int roiMid = roiWidth ~/ 2;
    final int maxGap = (family == WicketFamily.chair || inferFamily)
        ? math.max(10, (roiWidth * 0.65).round())
        : math.max(4, (priorW * 0.75).round());

    int bestClusterStart = -1;
    int bestClusterEnd = -1;
    double bestClusterScore = -1;

    int curStart = -1;
    int curEnd = -1;
    int curEnergy = 0;
    for (int i = 0; i < roiWidth; i++) {
      if (activeCol[i]) {
        if (curStart == -1) {
          curStart = i;
          curEnd = i;
          curEnergy = smoothedGrad[i] + smoothedFg[i];
        } else if (i - curEnd <= maxGap) {
          curEnd = i;
          curEnergy += smoothedGrad[i] + smoothedFg[i];
        } else {
          final double distPenalty =
              1.0 - (((((curStart + curEnd) / 2) - roiMid).abs() / roiWidth) * 0.5);
          final double score = curEnergy * distPenalty;
          if (score > bestClusterScore) {
            bestClusterScore = score;
            bestClusterStart = curStart;
            bestClusterEnd = curEnd;
          }
          curStart = i;
          curEnd = i;
          curEnergy = smoothedGrad[i] + smoothedFg[i];
        }
      }
    }
    if (curStart != -1) {
      final double distPenalty =
          1.0 - (((((curStart + curEnd) / 2) - roiMid).abs() / roiWidth) * 0.5);
      final double score = curEnergy * distPenalty;
      if (score > bestClusterScore) {
        bestClusterStart = curStart;
        bestClusterEnd = curEnd;
      }
    }

    final int peakLeft = bestClusterStart;
    final int peakRight = bestClusterEnd;

    final bool structuredColumns =
        (peakPerRow >= 5.5 || fgContrastRatio >= 1.35) &&
        (peakContrast >= 1.30 || fgContrastRatio >= 1.30 || strongColCount <= roiWidth * 0.65);
    final bool edgesFound =
        (totalGrad > 60 || totalFg > 120 * sampledRows) &&
        peakLeft != -1 &&
        peakRight > peakLeft &&
        (peakRight - peakLeft) >= 3 &&
        structuredColumns;

    final double detectedLeft;
    final double detectedRight;
    if (edgesFound) {
      detectedLeft = ((xMin + peakLeft) / width).clamp(0.05, 0.95);
      detectedRight = ((xMin + peakRight) / width).clamp(detectedLeft + 0.02, 0.95);
    } else {
      detectedLeft = fallbackCorners[0].x;
      detectedRight = fallbackCorners[1].x;
    }

    // Step 2: Row energy profile along detected columns combining horizontal edges, internal
    // vertical structure, and foreground-vs-margin contrast so both vertical stumps and solid
    // bricks/buckets localize tightly from top cap/bails to ground contact.
    final int scanX0 = ((detectedLeft * width).round()).clamp(1, width - 2);
    final int scanX1 = ((detectedRight * width).round()).clamp(scanX0 + 1, width - 2);
    final int scanW = scanX1 - scanX0 + 1;

    final Int32List rowEnergy = Int32List(roiHeight);
    int maxRowEnergy = 0;
    int interiorLumaSum = 0;
    int interiorSamples = 0;
    int interiorVertSum = 0;
    int marginLumaSum = 0;
    int marginSamples = 0;
    final int leftStripStart = math.max(0, scanX0 - 6);
    final int rightStripEnd = math.min(width - 1, scanX1 + 6);
    final int midLeft = scanX0 + scanW ~/ 4;
    final int midRight = scanX1 - scanW ~/ 4;

    for (int y = yMin; y < yMax; y++) {
      int hGradSum = 0;
      int vGradSum = 0;
      int rowLuma = 0;
      final int rowCurr = y * width;
      final int rowAbove = (y - 1) * width;
      final int rowBelow = (y + 1) * width;

      int mSum = 0;
      int mCnt = 0;
      for (int x = leftStripStart; x < scanX0 - 1; x++) {
        mSum += pixels[rowCurr + x];
        mCnt++;
      }
      for (int x = scanX1 + 2; x <= rightStripEnd; x++) {
        mSum += pixels[rowCurr + x];
        mCnt++;
      }
      marginLumaSum += mSum;
      marginSamples += mCnt;
      final double rowMarginMean = mCnt > 0 ? mSum / mCnt : 0.0;

      for (int x = scanX0; x <= scanX1; x++) {
        hGradSum += (pixels[rowBelow + x] - pixels[rowAbove + x]).abs();
        final int vg = (pixels[rowCurr + x + 1] - pixels[rowCurr + x - 1]).abs();
        vGradSum += vg;
        if (x >= midLeft && x <= midRight) {
          interiorVertSum += vg;
        }
        final int pix = pixels[rowCurr + x];
        rowLuma += pix;
        interiorLumaSum += pix;
        interiorSamples++;
      }
      final int fgDiff = mCnt > 0 ? ((rowLuma / scanW) - rowMarginMean).abs().round() * scanW : 0;
      final int energy = hGradSum + ((vGradSum * 7) ~/ 10) + (fgDiff ~/ 2);
      final int idx = y - yMin;
      rowEnergy[idx] = energy;
      if (energy > maxRowEnergy) {
        maxRowEnergy = energy;
      }
    }

    final double interiorMean = interiorSamples > 0 ? interiorLumaSum / interiorSamples : 0.0;
    final double marginMean = marginSamples > 0 ? marginLumaSum / marginSamples : interiorMean;
    final double lumaSeparation = (interiorMean - marginMean).abs();

    // Select the primary vertical contiguous band around the strongest row energy
    int bestTopY = yMin;
    int bestBaseY = yMax;
    final int rowThresh = (maxRowEnergy * 0.28).round();
    int bestBandStart = -1;
    int bestBandEnd = -1;
    int bestBandEnergy = -1;
    int curBandStart = -1;
    int curBandEnd = -1;
    int curBandEnergy = 0;
    for (int i = 0; i < roiHeight; i++) {
      if (rowEnergy[i] >= rowThresh) {
        if (curBandStart == -1) {
          curBandStart = i;
          curBandEnd = i;
          curBandEnergy = rowEnergy[i];
        } else if (i - curBandEnd <= 4) {
          curBandEnd = i;
          curBandEnergy += rowEnergy[i];
        } else {
          if (curBandEnergy > bestBandEnergy) {
            bestBandEnergy = curBandEnergy;
            bestBandStart = curBandStart;
            bestBandEnd = curBandEnd;
          }
          curBandStart = i;
          curBandEnd = i;
          curBandEnergy = rowEnergy[i];
        }
      }
    }
    if (curBandStart != -1 && curBandEnergy > bestBandEnergy) {
      bestBandStart = curBandStart;
      bestBandEnd = curBandEnd;
    }
    if (bestBandStart != -1 && bestBandEnd > bestBandStart) {
      bestTopY = yMin + bestBandStart;
      bestBaseY = yMin + bestBandEnd;
    }

    // Maintain plausible aspect ratio bounds
    double detectedTop = (bestTopY / height).clamp(0.05, 0.90);
    double detectedBottom = (bestBaseY / height).clamp(detectedTop + 0.04, 0.98);

    double detectedHeight = detectedBottom - detectedTop;
    final double detectedWidth = detectedRight - detectedLeft;

    // Guard against noise collapse or runaway expansion while preserving wide objects (chairs, bricks)
    if (detectedHeight < priorH / (2.2 * height) || detectedHeight > (priorH * 2.4) / height) {
      if (isCentroid) {
        detectedTop = (cy / height - priorH / (2.0 * height)).clamp(0.05, 0.90);
        detectedBottom = (cy / height + priorH / (2.0 * height)).clamp(detectedTop + 0.04, 0.98);
      } else {
        detectedBottom = (cy / height).clamp(0.15, 0.98);
        detectedTop = (detectedBottom - (priorH / height)).clamp(0.05, 0.90);
      }
      detectedHeight = detectedBottom - detectedTop;
    }

    final bool allowsWideShape =
        inferFamily ||
        family == WicketFamily.chair ||
        family == WicketFamily.brickStack ||
        family == WicketFamily.bucket ||
        family == WicketFamily.bagOrObject ||
        family == WicketFamily.wallTarget ||
        family == WicketFamily.unknownPhysicalObject;
    final double minW = (priorW * 0.45) / width;
    final double maxW = allowsWideShape
        ? math.max(priorW * 1.9, priorH * 1.55) / width
        : math.max(priorW * 1.65, priorH * 0.90) / width;

    final double midX = (detectedLeft + detectedRight) / 2;
    final double finalW = detectedWidth.clamp(minW, math.max(minW + 0.01, maxW));
    final double left = (midX - finalW / 2).clamp(0.02, 0.98);
    final double right = (midX + finalW / 2).clamp(left + 0.02, 0.98);

    final List<Point2D> refinedCorners = <Point2D>[
      Point2D(left, detectedTop),
      Point2D(right, detectedTop),
      Point2D(right, detectedBottom),
      Point2D(left, detectedBottom),
    ];

    // Reject uniform textured backgrounds where neither structured column peaks nor
    // object-vs-ground luminance contrast stand out cleanly.
    final bool genuineObject = edgesFound && (peakContrast >= 1.40 || lumaSeparation >= 10.0);
    final double edgeFactor = ((peakContrast - 1.15) / 1.75).clamp(0.0, 1.0);
    final double sepFactor = (lumaSeparation / 35.0).clamp(0.0, 1.0);
    final double strengthFactor = (peakPerRow / 40.0).clamp(0.0, 1.0);
    final double confidence = genuineObject
        ? (0.76 + 0.19 * (0.45 * edgeFactor + 0.30 * strengthFactor + 0.25 * sepFactor)).clamp(
            0.76,
            0.95,
          )
        : 0.62;

    WicketFamily effectiveFamily = family;
    if (inferFamily && genuineObject) {
      final double boxH = (detectedBottom - detectedTop) * height;
      final double boxW = (right - left) * width;
      final double hOverW = boxH / math.max(1.0, boxW);
      final double interiorVertAvg = (interiorSamples > 0)
          ? (interiorVertSum / interiorSamples)
          : 0.0;
      effectiveFamily = _inferWicketFamily(
        hOverW: hOverW,
        detectedHeightNorm: detectedHeight,
        batterHeightNorm: batterHeightNorm,
        interiorVertAvg: interiorVertAvg,
        lumaSeparation: lumaSeparation,
        fallback: family,
      );
    }

    final String message = genuineObject
        ? 'Physical target locked (${effectiveFamily.label}, ${(confidence * 100).round()}%)'
        : 'Aligned with pitch corridor (${effectiveFamily.label})';

    return OpticalWicketResult(
      corners: refinedCorners,
      frameMs: frame.timestampMs,
      confidence: confidence,
      isOpticallyRefined: genuineObject,
      family: effectiveFamily,
      statusMessage: message,
    );
  }

  static WicketFamily _inferWicketFamily({
    required double hOverW,
    required double detectedHeightNorm,
    required double? batterHeightNorm,
    required double interiorVertAvg,
    required double lumaSeparation,
    required WicketFamily fallback,
  }) {
    final double? relToBatter = (batterHeightNorm != null && batterHeightNorm > 0.05)
        ? (detectedHeightNorm / (batterHeightNorm / 1.58))
        : null;

    if (hOverW >= 1.55) {
      if (relToBatter != null && relToBatter < 0.52) {
        return WicketFamily.bottleStack;
      }
      return WicketFamily.traditionalStumps;
    }
    if (hOverW < 1.10) {
      if (relToBatter != null && relToBatter >= 0.58) {
        return WicketFamily.chair;
      }
      if (hOverW >= 0.92 &&
          hOverW < 1.10 &&
          interiorVertAvg < 8.0 &&
          lumaSeparation >= 22.0 &&
          (relToBatter == null || relToBatter < 0.41)) {
        return WicketFamily.bucket;
      }
      return WicketFamily.brickStack;
    }
    // Middle range: 1.10 <= hOverW < 1.55
    if (relToBatter != null) {
      if (relToBatter >= 0.56) {
        return interiorVertAvg >= 12.0 ? WicketFamily.traditionalStumps : WicketFamily.chair;
      }
      return interiorVertAvg >= 14.0 ? WicketFamily.bottleStack : WicketFamily.brickStack;
    }
    if (interiorVertAvg >= 14.0 && fallback == WicketFamily.traditionalStumps) {
      return WicketFamily.traditionalStumps;
    }
    return hOverW >= 1.28 ? WicketFamily.chair : WicketFamily.brickStack;
  }

  /// Locks spatial anchor tracking onto [corners] in [frame].
  /// As the phone camera moves, subsequent calls to [updateAnchor] will track the camera's
  /// ego-motion and keep the polygon locked onto the real-world object.
  void lockAnchor(List<Point2D> corners, LumaFrame frame) {
    if (corners.length < 4) return;
    _corners = List<Point2D>.of(corners);

    final int width = frame.width;
    final int height = frame.height;
    final Uint8List pixels = frame.pixels;

    // Anchor feature points in normalized frame space:
    // 4 corners, center, bottom-middle, and nearby ground texture
    final double midX = (corners[0].x + corners[1].x) / 2;
    final double midY = (corners[0].y + corners[2].y) / 2;
    final double baseY = corners[2].y;

    final List<Point2D> anchorLocs = <Point2D>[
      corners[0], // top-left
      corners[1], // top-right
      corners[2], // bottom-right
      corners[3], // bottom-left
      Point2D(midX, midY), // center
      Point2D(midX, baseY), // base center (ground contact)
      Point2D(midX - 0.05, baseY + 0.03), // ground left
      Point2D(midX + 0.05, baseY + 0.03), // ground right
    ];

    final int pDiam = 2 * patchRadius + 1;
    final List<_AnchorPoint> anchors = <_AnchorPoint>[];

    for (final Point2D p in anchorLocs) {
      final int u = (p.x * width).round();
      final int v = (p.y * height).round();

      if (u < patchRadius ||
          u >= width - patchRadius ||
          v < patchRadius ||
          v >= height - patchRadius) {
        continue;
      }

      final Uint8List patch = Uint8List(pDiam * pDiam);
      int pIdx = 0;
      for (int dy = -patchRadius; dy <= patchRadius; dy++) {
        final int rOffset = (v + dy) * width;
        for (int dx = -patchRadius; dx <= patchRadius; dx++) {
          patch[pIdx++] = pixels[rOffset + u + dx];
        }
      }

      anchors.add(_AnchorPoint(u: u.toDouble(), v: v.toDouble(), patch: patch));
    }

    _anchors = anchors;
    _isLocked = anchors.isNotEmpty;
    _consecutiveLossCount = 0;
    _adaptCounter = 0;
  }

  /// Tracks frame-to-frame camera ego-motion (optical displacement) and updates polygon corners
  /// so they stay glued to the physical stumps in 3D world space.
  AnchorTrackingResult updateAnchor(LumaFrame frame) {
    final List<Point2D>? corners = _corners;
    final List<_AnchorPoint>? anchors = _anchors;

    if (!_isLocked || corners == null || anchors == null || anchors.isEmpty) {
      return AnchorTrackingResult(
        corners: corners ?? const <Point2D>[],
        displacement: const Point2D(0, 0),
        confidence: 0.0,
        hasMoved: false,
      );
    }

    final int width = frame.width;
    final int height = frame.height;
    final Uint8List pixels = frame.pixels;
    final int pDiam = 2 * patchRadius + 1;
    final int pCount = pDiam * pDiam;

    final List<int> dispX = <int>[];
    final List<int> dispY = <int>[];
    final List<_AnchorPoint> inlierAnchors = <_AnchorPoint>[];

    for (final _AnchorPoint a in anchors) {
      final int u0 = a.u.round();
      final int v0 = a.v.round();

      if (u0 < patchRadius + searchRadiusPixels ||
          u0 >= width - patchRadius - searchRadiusPixels ||
          v0 < patchRadius + searchRadiusPixels ||
          v0 >= height - patchRadius - searchRadiusPixels) {
        continue;
      }

      int bestSAD = 1 << 30;
      int bestDu = 0;
      int bestDv = 0;

      // Coarse-to-fine search in local neighborhood with early SAD abort
      for (int dv = -searchRadiusPixels; dv <= searchRadiusPixels; dv += 2) {
        for (int du = -searchRadiusPixels; du <= searchRadiusPixels; du += 2) {
          int sad = 0;
          int pIdx = 0;
          for (int py = -patchRadius; py <= patchRadius; py++) {
            final int rOffset = (v0 + dv + py) * width + u0 + du;
            for (int px = -patchRadius; px <= patchRadius; px++) {
              final int diff = pixels[rOffset + px] - a.patch[pIdx++];
              sad += diff < 0 ? -diff : diff;
            }
            if (sad >= bestSAD) {
              break;
            }
          }
          if (sad < bestSAD) {
            bestSAD = sad;
            bestDu = du;
            bestDv = dv;
          }
        }
      }

      // Fine search around best coarse match (+/- 1 pixel) with early SAD abort
      final int coarseDu = bestDu;
      final int coarseDv = bestDv;
      for (int dv = coarseDv - 1; dv <= coarseDv + 1; dv++) {
        for (int du = coarseDu - 1; du <= coarseDu + 1; du++) {
          int sad = 0;
          int pIdx = 0;
          for (int py = -patchRadius; py <= patchRadius; py++) {
            final int rOffset = (v0 + dv + py) * width + u0 + du;
            for (int px = -patchRadius; px <= patchRadius; px++) {
              final int diff = pixels[rOffset + px] - a.patch[pIdx++];
              sad += diff < 0 ? -diff : diff;
            }
            if (sad >= bestSAD) {
              break;
            }
          }
          if (sad < bestSAD) {
            bestSAD = sad;
            bestDu = du;
            bestDv = dv;
          }
        }
      }

      // Check average pixel error and ensure matched region has contrast (reject uniform occlusion)
      int minVal = 255;
      int maxVal = 0;
      for (int py = -patchRadius; py <= patchRadius; py++) {
        final int rOffset = (v0 + bestDv + py) * width;
        for (int px = -patchRadius; px <= patchRadius; px++) {
          final int v = pixels[rOffset + u0 + bestDu + px];
          if (v < minVal) minVal = v;
          if (v > maxVal) maxVal = v;
        }
      }

      final double avgError = bestSAD / pCount;
      if (maxVal - minVal >= 12 && avgError < 38.0) {
        dispX.add(bestDu);
        dispY.add(bestDv);
        if (avgError < 26.0) {
          inlierAnchors.add(a);
        }
      }
    }

    if (dispX.isEmpty || dispY.isEmpty || dispX.length < (anchors.length * 0.30).ceil()) {
      _consecutiveLossCount++;
      // Auto-recovery attempt: if tracking lost for 1-6 frames, attempt a wider search
      // using the baseline reference patch to re-acquire the anchor.
      if (_consecutiveLossCount >= 1 && _consecutiveLossCount <= 6) {
        final AnchorTrackingResult? recovered = _attemptRecovery(frame, corners, anchors);
        if (recovered != null) {
          _consecutiveLossCount = 0;
          return recovered;
        }
      }
      // Camera motion too fast or target occluded; maintain position
      return AnchorTrackingResult(
        corners: corners,
        displacement: const Point2D(0, 0),
        confidence: (_consecutiveLossCount > 4) ? 0.15 : 0.30,
        hasMoved: false,
      );
    }

    _consecutiveLossCount = 0;

    // Robust median displacement
    dispX.sort();
    dispY.sort();
    final int medianDu = dispX[dispX.length ~/ 2];
    final int medianDv = dispY[dispY.length ~/ 2];

    final double normDx = medianDu / width;
    final double normDy = medianDv / height;

    final bool hasMoved = medianDu != 0 || medianDv != 0;

    if (hasMoved) {
      // Update polygon corners
      final List<Point2D> updatedCorners = <Point2D>[
        for (final Point2D p in corners)
          Point2D((p.x + normDx).clamp(0.02, 0.98), (p.y + normDy).clamp(0.02, 0.98)),
      ];
      _corners = updatedCorners;

      // Update anchor point coordinates
      for (final _AnchorPoint a in anchors) {
        a.u = (a.u + medianDu).clamp(patchRadius.toDouble(), (width - patchRadius - 1).toDouble());
        a.v = (a.v + medianDv).clamp(patchRadius.toDouble(), (height - patchRadius - 1).toDouble());
      }
    }

    final double confidence = (dispX.length / anchors.length).clamp(0.2, 1.0);

    // Template Maintenance: periodic adaptation of clean inlier anchors only,
    // so an occluded corner (e.g. batter's pad) never corrupts its own template.
    if (confidence >= 0.70) {
      _adaptCounter++;
      if (_adaptCounter % 4 == 0) {
        for (final _AnchorPoint a in inlierAnchors) {
          a.adapt(pixels, width, height, patchRadius);
        }
      }
    }

    return AnchorTrackingResult(
      corners: _corners!,
      displacement: Point2D(normDx, normDy),
      confidence: confidence,
      hasMoved: hasMoved,
    );
  }

  /// Attempts a wider search to re-acquire anchor points after temporary tracking loss.
  AnchorTrackingResult? _attemptRecovery(
    LumaFrame frame,
    List<Point2D> corners,
    List<_AnchorPoint> anchors,
  ) {
    final int width = frame.width;
    final int height = frame.height;
    final Uint8List pixels = frame.pixels;
    final int pDiam = 2 * patchRadius + 1;
    final int pCount = pDiam * pDiam;
    final int wideRadius = (searchRadiusPixels * 1.8).round();

    final List<int> recoveredDx = <int>[];
    final List<int> recoveredDy = <int>[];

    for (final _AnchorPoint a in anchors) {
      final int u0 = a.u.round();
      final int v0 = a.v.round();

      if (u0 < patchRadius + wideRadius ||
          u0 >= width - patchRadius - wideRadius ||
          v0 < patchRadius + wideRadius ||
          v0 >= height - patchRadius - wideRadius) {
        continue;
      }

      int bestSAD = 1 << 30;
      int bestDu = 0;
      int bestDv = 0;

      // Coarse wider search (step = 3) with early SAD abort
      for (int dv = -wideRadius; dv <= wideRadius; dv += 3) {
        for (int du = -wideRadius; du <= wideRadius; du += 3) {
          int sad = 0;
          int pIdx = 0;
          for (int py = -patchRadius; py <= patchRadius; py++) {
            final int rOffset = (v0 + dv + py) * width + u0 + du;
            for (int px = -patchRadius; px <= patchRadius; px++) {
              final int diff = pixels[rOffset + px] - a.originalPatch[pIdx++];
              sad += diff < 0 ? -diff : diff;
            }
            if (sad >= bestSAD) {
              break;
            }
          }
          if (sad < bestSAD) {
            bestSAD = sad;
            bestDu = du;
            bestDv = dv;
          }
        }
      }

      // Ensure the candidate region has sufficient contrast (not uniform occlusion/blank frame)
      int minVal = 255;
      int maxVal = 0;
      for (int py = -patchRadius; py <= patchRadius; py++) {
        final int rOffset = (v0 + bestDv + py) * width;
        for (int px = -patchRadius; px <= patchRadius; px++) {
          final int v = pixels[rOffset + u0 + bestDu + px];
          if (v < minVal) minVal = v;
          if (v > maxVal) maxVal = v;
        }
      }

      if (maxVal - minVal >= 14 && bestSAD / pCount < 28.0) {
        recoveredDx.add(bestDu);
        recoveredDy.add(bestDv);
      }
    }

    if (recoveredDx.length >= 3) {
      recoveredDx.sort();
      recoveredDy.sort();
      final int medianDu = recoveredDx[recoveredDx.length ~/ 2];
      final int medianDv = recoveredDy[recoveredDy.length ~/ 2];
      final double normDx = medianDu / width;
      final double normDy = medianDv / height;

      final List<Point2D> recoveredCorners = <Point2D>[
        for (final Point2D p in corners)
          Point2D((p.x + normDx).clamp(0.02, 0.98), (p.y + normDy).clamp(0.02, 0.98)),
      ];
      _corners = recoveredCorners;

      for (final _AnchorPoint a in anchors) {
        a.u = (a.u + medianDu).clamp(patchRadius.toDouble(), (width - patchRadius - 1).toDouble());
        a.v = (a.v + medianDv).clamp(patchRadius.toDouble(), (height - patchRadius - 1).toDouble());
      }

      return AnchorTrackingResult(
        corners: recoveredCorners,
        displacement: Point2D(normDx, normDy),
        confidence: 0.60,
        hasMoved: true,
      );
    }
    return null;
  }

  /// Unlocks the spatial anchor (e.g. while the user is manually dragging corners).
  void unlockAnchor() {
    _isLocked = false;
    _anchors = null;
    _consecutiveLossCount = 0;
    _adaptCounter = 0;
  }
}
