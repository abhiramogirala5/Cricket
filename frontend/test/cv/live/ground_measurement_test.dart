import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gully_umpire/cv/geometry/point2d.dart';
import 'package:gully_umpire/cv/live/ground_measurement.dart';
import 'package:gully_umpire/cv/live/pitch_calibration.dart';
import 'package:gully_umpire/features/live_camera/presentation/ground_distance_card.dart';
import 'pitch_calibration_test.dart' show project, sensor, target;

GroundMark mark(double range, {double tilt = .08}) {
  final view = sensor(tilt: tilt)!;
  return GroundMark(Point2D(.5, project(0, range, tilt, view.focal).groundY), view, 420);
}

void main() {
  test('recovers phone range across tilt and only subtracts setback from pitch', () {
    for (final tilt in [-.07, .0, .18]) {
      final reading = mark(6, tilt: tilt).measure(1.45)!;
      expect(reading.cameraM, closeTo(6, 1e-8));
      expect(reading.near, lessThan(reading.cameraM));
      expect(reading.far, greaterThan(reading.cameraM));
      final estimate = reading.pitch(3)!;
      expect(estimate.ground, isTrue);
      expect(estimate.pitchM, closeTo(5.0856, 1e-7));
      expect(estimate.cameraM, closeTo(6, 1e-8));
      for (final v in [-1.0, 20.0, 31.0, double.nan]) {
        expect(reading.pitch(v), isNull);
      }
    }
  });
  test('roll corrected off-axis ground distance stays separate from aligned pitch', () {
    const roll = .06;
    const view = PitchView(
      cameraId: 'rear',
      focal: 1,
      aspect: 1,
      tilt: 0,
      roll: roll,
      heightPx: 1080,
    );
    final x = (2 * math.cos(roll) - 1.4 * math.sin(roll)) / 6;
    final y = (2 * math.sin(roll) + 1.4 * math.cos(roll)) / 6;
    final r = GroundMark(Point2D(.5 + x, .5 + y), view, 600).measure(1.4)!;
    expect(r.point.x, closeTo(2, 1e-8));
    expect(r.point.y, closeTo(6, 1e-8));
    expect(r.cameraM, closeTo(math.sqrt(40), 1e-8));
    expect(r.pitch(0), isNull);
  });
  test('reject invalid rays, unknown lens height, unreliable long range and movement', () {
    for (final lens in [double.nan, 0.0, 3.5]) {
      expect(mark(6).measure(lens), isNull);
    }
    for (final y in [-.1, .4, .5, 1.1, double.nan]) {
      expect(GroundMark(Point2D(.5, y), sensor()!, 420).measure(1.4), isNull);
    }
    expect(mark(20).measure(1.45)!.pitch(0), isNull);
    final s = GroundViewSampler();
    for (var i = 0; i < 6; i++) {
      expect(s.add(0, sensor()), isNull);
    }
    for (var i = 1; i < 5; i++) {
      expect(s.add(i * 100, sensor()), isNull);
    }
    expect(s.add(500, sensor()), isNotNull);
    expect(s.add(505, sensor(tilt: .006)), isNull);
    expect(s.add(800, null), isNull);
    expect(s.add(1700, sensor()), isNull);
    expect(sameGroundView(sensor()!, sensor(zoom: 1.02)!), isFalse);
  });
  test('new frames cannot reuse old gravity readings to establish stability', () {
    final sampler = GroundViewSampler();
    PitchView reading(int t) => PitchView(
      cameraId: 'rear',
      focal: 1,
      aspect: 1,
      tilt: 0,
      roll: 0,
      heightPx: 1080,
      sensorMs: t,
    );
    for (int ms = 0; ms <= 500; ms += 100) {
      expect(sampler.add(ms, reading(0)), isNull);
    }
    for (int ms = 600; ms <= 1000; ms += 100) {
      expect(sampler.add(ms, reading(ms)), isNull);
    }
    expect(sampler.add(1100, reading(1100)), isNotNull);
    expect(sampler.add(1400, reading(1100)), isNull);
  });
  test('height needs independent distance and five clear measurements', () {
    final sampler = PitchSampler();
    final v = sensor()!;
    for (var i = 0; i < 5; i++) {
      final p = project(200 * i, 6, 0, v.focal);
      final guide = sampler.add(v, p, target(p.groundY));
      expect(guide.heightAt(6), i == 4 ? 172 : null);
      expect(guide.heightAt(2.9), isNull);
      expect(guide.heightAt(double.nan), isNull);
      expect(guide.heightAt(15), isNull);
    }
  });
  testWidgets(
    'small screen ground controls require confirmation, clear on edits and block unstable views',
    (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final lens = TextEditingController(text: '145'), behind = TextEditingController();
      addTearDown(lens.dispose);
      addTearDown(behind.dispose);
      PitchCalibration? chosen;
      var steady = true, near = true, delta = 0;
      Future<void> show() => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (_, update) => GroundDistanceCard(
                  mark: mark(6),
                  steady: steady,
                  guide: const PitchGuide('', scale: 6 / 1.72),
                  nearWicket: near,
                  lens: lens,
                  behind: behind,
                  selected: chosen,
                  onChange: (p) => update(() => chosen = p),
                  onNudge: (d) => delta = d,
                ),
              ),
            ),
          ),
        ),
      );
      await show();
      expect(find.textContaining('172 cm'), findsOneWidget);
      await tester.tap(find.byTooltip('Move point up'));
      expect(delta, -1);
      await tester.ensureVisible(find.text('Use ground estimate'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use ground estimate'));
      await tester.pump();
      expect(chosen!.cameraM, closeTo(6, 1e-6));
      await tester.enterText(find.byType(TextField).first, '140');
      await tester.pump();
      expect(chosen, isNull);
      near = false;
      await show();
      expect(find.text('Use ground estimate'), findsNothing);
      steady = false;
      near = true;
      await show();
      expect(find.textContaining('Phone to point'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
