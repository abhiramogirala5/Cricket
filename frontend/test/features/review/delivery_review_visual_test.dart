import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:gully_umpire/domain/decisions/decisions.dart';
import 'package:gully_umpire/domain/models/models.dart';
import 'package:gully_umpire/features/review/presentation/delivery_review_screen.dart';
import 'package:gully_umpire/features/review/review_data.dart';

void main() {
  group('HawkEye3DPainter', () {
    test('paints without error for typical delivery points and hitting stumps', () {
      final List<PathPoint> points = <PathPoint>[
        const PathPoint(timeMs: 0, x: 0.50, y: 0.85, confidence: 0.9),
        const PathPoint(timeMs: 50, x: 0.51, y: 0.70, confidence: 0.92),
        const PathPoint(timeMs: 100, x: 0.51, y: 0.55, confidence: 0.88),
        const PathPoint(timeMs: 150, x: 0.50, y: 0.45, confidence: 0.85),
        const PathPoint(timeMs: 200, x: 0.50, y: 0.38, confidence: 0.80),
      ];

      final DecisionRecord lbw = DecisionRecord(
        id: 'dec-1',
        deliveryId: 'del-1',
        decisionType: DeliveryDecisionType.lbw,
        decisionSource: DecisionSource.aiAssist,
        decisionStatus: DecisionStatus.reviewRecommended,
        automatedResult: 'LIKELY_HITTING',
        evidence: const <String, Object?>{
          'impact_in_line': true,
          'rays_hitting': 8,
          'rays_total': 10,
        },
        createdAt: DateTime.now(),
      );

      final HawkEye3DPainter painter = HawkEye3DPainter(
        points: points,
        wicketOutline: const <Offset>[
          Offset(0.48, 0.30),
          Offset(0.52, 0.30),
          Offset(0.52, 0.35),
          Offset(0.48, 0.35),
        ],
        lbwDecision: lbw,
        bounced: true,
      );

      final PictureRecorder recorder = PictureRecorder();
      final Canvas canvas = Canvas(recorder);
      painter.paint(canvas, const Size(400, 300));
      final Picture picture = recorder.endRecording();
      expect(picture, isNotNull);
    });

    test('paints without error for missing stumps and full toss', () {
      final List<PathPoint> points = <PathPoint>[
        const PathPoint(timeMs: 0, x: 0.45, y: 0.80, confidence: 0.9),
        const PathPoint(timeMs: 100, x: 0.42, y: 0.40, confidence: 0.85),
      ];

      final DecisionRecord lbw = DecisionRecord(
        id: 'dec-2',
        deliveryId: 'del-2',
        decisionType: DeliveryDecisionType.lbw,
        decisionSource: DecisionSource.aiAssist,
        decisionStatus: DecisionStatus.reviewRecommended,
        automatedResult: 'LIKELY_MISSING',
        evidence: const <String, Object?>{
          'impact_in_line': false,
          'rays_hitting': 0,
          'rays_total': 10,
        },
        createdAt: DateTime.now(),
      );

      final HawkEye3DPainter painter = HawkEye3DPainter(
        points: points,
        wicketOutline: const <Offset>[],
        lbwDecision: lbw,
        bounced: false,
      );

      final PictureRecorder recorder = PictureRecorder();
      final Canvas canvas = Canvas(recorder);
      painter.paint(canvas, const Size(400, 300));
      final Picture picture = recorder.endRecording();
      expect(picture, isNotNull);
    });

    test('paints animated 3D Hawk-Eye at different flight progress points', () {
      final List<PathPoint> points = <PathPoint>[
        const PathPoint(timeMs: 0, x: 0.50, y: 0.85, confidence: 0.9),
        const PathPoint(timeMs: 50, x: 0.51, y: 0.70, confidence: 0.92),
        const PathPoint(timeMs: 100, x: 0.51, y: 0.55, confidence: 0.88),
        const PathPoint(timeMs: 150, x: 0.50, y: 0.45, confidence: 0.85),
      ];

      for (final double progress in <double>[0.0, 0.35, 0.75, 1.0]) {
        final HawkEye3DPainter painter = HawkEye3DPainter(
          points: points,
          wicketOutline: const <Offset>[],
          flightProgress: progress,
          viewMode: 0,
        );
        final PictureRecorder recorder = PictureRecorder();
        final Canvas canvas = Canvas(recorder);
        painter.paint(canvas, const Size(400, 300));
        expect(recorder.endRecording(), isNotNull);
      }
    });

    test('paints Side Elevation arc and Top-Down Pitch Map views without error', () {
      final List<PathPoint> points = <PathPoint>[
        const PathPoint(timeMs: 0, x: 0.50, y: 0.85, confidence: 0.9),
        const PathPoint(timeMs: 100, x: 0.52, y: 0.45, confidence: 0.85),
      ];

      // Side Arc (viewMode 1)
      final HawkEye3DPainter sidePainter = HawkEye3DPainter(
        points: points,
        wicketOutline: const <Offset>[],
        flightProgress: 0.8,
        viewMode: 1,
      );
      final PictureRecorder rec1 = PictureRecorder();
      sidePainter.paint(Canvas(rec1), const Size(400, 300));
      expect(rec1.endRecording(), isNotNull);

      // Pitch Map (viewMode 2)
      final HawkEye3DPainter mapPainter = HawkEye3DPainter(
        points: points,
        wicketOutline: const <Offset>[],
        flightProgress: 0.8,
        viewMode: 2,
      );
      final PictureRecorder rec2 = PictureRecorder();
      mapPainter.paint(Canvas(rec2), const Size(400, 300));
      expect(rec2.endRecording(), isNotNull);
    });

    test('shouldRepaint returns true when flightProgress or viewMode changes', () {
      const HawkEye3DPainter p1 = HawkEye3DPainter(
        points: <PathPoint>[],
        wicketOutline: <Offset>[],
        flightProgress: 0.5,
        viewMode: 0,
      );
      const HawkEye3DPainter p2 = HawkEye3DPainter(
        points: <PathPoint>[],
        wicketOutline: <Offset>[],
        flightProgress: 0.9,
        viewMode: 0,
      );
      const HawkEye3DPainter p3 = HawkEye3DPainter(
        points: <PathPoint>[],
        wicketOutline: <Offset>[],
        flightProgress: 0.5,
        viewMode: 1,
      );
      expect(p1.shouldRepaint(p2), isTrue);
      expect(p1.shouldRepaint(p3), isTrue);
    });
  });

  group('BallPathPainter', () {
    test('paints 2D path and wicket outline', () {
      final List<PathPoint> points = <PathPoint>[
        const PathPoint(timeMs: 0, x: 0.5, y: 0.2, confidence: 0.9),
        const PathPoint(timeMs: 40, x: 0.52, y: 0.3, confidence: 0.8),
      ];
      final BallPathPainter painter = BallPathPainter(
        points: points,
        wicketOutline: const <Offset>[Offset(0.4, 0.2), Offset(0.6, 0.2), Offset(0.5, 0.4)],
      );

      final PictureRecorder recorder = PictureRecorder();
      final Canvas canvas = Canvas(recorder);
      painter.paint(canvas, const Size(200, 200));
      final Picture picture = recorder.endRecording();
      expect(picture, isNotNull);
    });
  });
}
