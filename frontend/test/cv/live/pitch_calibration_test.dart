import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gully_umpire/cv/geometry/point2d.dart';
import 'package:gully_umpire/cv/geometry/polygon.dart';
import 'package:gully_umpire/cv/live/pitch_calibration.dart';
import 'package:gully_umpire/cv/pipelines/pose_sample.dart';
import 'package:gully_umpire/features/live_camera/presentation/pitch_setup_card.dart';

PitchView? sensor({
  int rotation = 90,
  double zoom = 1,
  double tilt = 0,
  double focal = 4,
  double across = 0,
}) => PitchView.fromSensor(
  cameraId: 'rear',
  focalMm: focal,
  sensorWidthMm: 6,
  sensorHeightMm: 4.5,
  rawWidth: 1280,
  rawHeight: 720,
  rotation: rotation,
  zoom: zoom,
  up: 9.81 * math.cos(tilt),
  across: across,
  z: 9.81 * math.sin(tilt),
);

// Project the endpoints of a 1.72 m upright player from a 1.45 m phone.
PoseSample project(int ms, double range, double tilt, double focal, {double x = 0.5}) {
  double y(double height) => 0.5 + focal * math.tan(math.atan2(1.45 - height, range) - tilt);
  return PoseSample(timestampMs: ms, centerX: x, confidence: 0.94, groundY: y(0), topY: y(1.72));
}

Polygon target(double feet, {double x = 0.5}) => Polygon([
  Point2D(x - 0.03, feet - 0.04),
  Point2D(x + 0.03, feet - 0.04),
  Point2D(x + 0.03, feet),
  Point2D(x - 0.03, feet),
]);

void main() {
  test('short pitch and long pitch, rotated 16:9 crop, zoom, tilt and phone setback', () {
    for (final setup in [
      (pitch: 5.0, tilt: 0.19, rotation: 0, zoom: 1.0),
      (pitch: 20.1168, tilt: 0.04, rotation: 90, zoom: 2.0),
      (pitch: 9.5, tilt: -0.04, rotation: 270, zoom: 1.5),
      (pitch: 12.0, tilt: 0.03, rotation: 180, zoom: 1.25),
    ]) {
      final view = sensor(rotation: setup.rotation, zoom: setup.zoom, tilt: setup.tilt)!;
      final focal = 4 * setup.zoom / (setup.rotation % 180 == 0 ? 3.375 : 6);
      expect(view.focal, closeTo(focal, 1e-9));
      final sampler = PitchSampler();
      final camera = setup.pitch + 0.9144;
      final poses = <PoseSample>[];
      for (int i = 0; i < 5; i++) {
        final person = project(i * 200, camera, setup.tilt, focal);
        poses.add(person);
        final guide = sampler.add(view, person, target(person.groundY));
        final estimate = guide.estimate(heightCm: 172, behindFeet: 3);
        if (i < 4) {
          expect(estimate, isNull);
          continue;
        }
        expect(estimate!.pitchM, closeTo(setup.pitch, 1e-6));
        expect(estimate.cameraM, closeTo(camera, 1e-6));
        expect(estimate.consistentWith(view, 1.72, poses), isTrue);
        expect(estimate.consistentWith(view, 1.20, poses), isFalse);
        expect(estimate.consistentWith(null, 1.72, poses), isFalse);
        expect(estimate.consistentWith(sensor(zoom: 3), 1.72, poses), isFalse);
        expect(estimate.consistentWith(view, 1.72, poses.take(1)), isFalse);
      }
    }
  });
  test(
    'insufficient scale, cropping, lens ambiguity and poor alignment cannot produce a distance',
    () {
      expect(sensor(focal: 0), isNull);
      expect(sensor(rotation: 35), isNull);
      expect(sensor(across: 1.2)!.level, isFalse);
      expect(sensor(tilt: 0.5)!.level, isFalse);
      final view = sensor()!;
      for (final p in [
        project(0, 30, 0, view.focal),
        project(0, 1, 0, view.focal),
        project(0, 5, 0, view.focal, x: 0.8),
      ]) {
        expect(view.rangePerMetre(p), isNull);
      }
      final guide = PitchGuide('', view: view, scale: 4);
      for (final offset in [double.nan, -1.0, 20.0, 40.0]) {
        expect(guide.estimate(heightCm: 172, behindFeet: offset), isNull);
      }
      expect(guide.estimate(heightCm: 0, behindFeet: 0), isNull);
    },
  );
  test('timestamps, gaps, changing scale, missing sensors and wrong player reset samples', () {
    final s = PitchSampler();
    final v = sensor()!;
    PoseSample p(int ms) => project(ms, 7, 0, v.focal);
    final w = target(p(0).groundY);
    for (int i = 0; i < 6; i++) {
      expect(s.add(v, p(0), w).scale, isNull);
    }
    for (int i = 1; i <= 3; i++) {
      s.add(v, p(i * 200), w);
    }
    expect(s.add(v, p(1500), w).scale, isNull);
    for (int i = 1; i <= 3; i++) {
      s.add(v, p(1500 + i * 200), w);
    }
    expect(s.add(v, project(2300, 6, 0, v.focal), w).scale, isNull);
    expect(s.add(null, p(2500), w).scale, isNull);
    expect(s.add(v, p(2700), target(p(2700).groundY, x: 0.1)).scale, isNull);
    expect(s.add(v, null, w).scale, isNull);
  });
  testWidgets(
    'small screen picks a roster height, separates line distance and clears a changed estimate',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      PitchCalibration? chosen;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (context, setState) => PitchSetupCard(
                  guide: PitchGuide('Steady', scale: 6, view: sensor()),
                  heights: const [(name: 'Anu', cm: 165)],
                  accepted: chosen,
                  onChanged: (value) => setState(() => chosen = value),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Use estimate for speed'), findsNothing);
      await tester.tap(find.text('Anu · 165 cm'));
      await tester.enterText(find.byType(TextField).last, '3');
      await tester.pump();
      expect(find.textContaining('Estimated pitch 29 ft'), findsOneWidget);
      expect(find.textContaining('Phone to batter ≈ 32 ft'), findsOneWidget);
      await tester.tap(find.text('Use estimate for speed'));
      await tester.pump();
      expect(chosen!.cameraM, closeTo(9.9, 1e-8));
      await tester.enterText(find.byType(TextField).first, '0');
      await tester.pump();
      expect(chosen, isNull);
      expect(find.text('Use estimate for speed'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
