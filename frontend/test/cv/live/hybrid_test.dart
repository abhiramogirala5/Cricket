import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gully_umpire/cv/device/device_policy.dart';
import 'package:gully_umpire/cv/geometry/point2d.dart';
import 'package:gully_umpire/cv/live/live_tracker.dart';
import 'package:gully_umpire/cv/pipelines/ball_observation.dart';
import 'package:gully_umpire/cv/scene/optical_wicket_tracker.dart';
import 'package:gully_umpire/cv/tracking/multi_ball_tracker.dart';
import 'package:gully_umpire/cv/vision/ball_appearance.dart';
import 'package:gully_umpire/cv/vision/luma_frame.dart';
import 'package:gully_umpire/domain/decisions/wicket_family.dart';

void main() {
  test('flight uses timestamps through uneven gaps and rejects a switch to another object', () {
    BallObservation ball(int ms, [double offset = 0]) => BallObservation(
      timestampMs: ms,
      x: .25 + ms * .0005 + offset,
      y: .4 + ms * .0001,
      confidence: .93,
      diameter: .014,
    );
    final flight = [
      for (final t in [1, 21, 63, 98, 144, 188, 200, 255]) ball(t),
    ];
    expect(LiveTracker.coherentFlight(flight, 16 / 9), isTrue);
    flight[4] = ball(144, .15);
    expect(LiveTracker.coherentFlight(flight, 16 / 9), isFalse);
    flight[4] = ball(98);
    expect(LiveTracker.coherentFlight(flight, 16 / 9), isFalse);
  });

  test('fast capture requires opt-in and an eligible profile', () {
    for (final profile in [DeviceProfile.high, DeviceProfile.mid]) {
      expect(DevicePolicy.live(profile).cameraFps, 30);
      expect(DevicePolicy.live(profile, fast: true).cameraFps, 60);
    }
    expect(DevicePolicy.live(DeviceProfile.low, fast: true).cameraFps, 30);
    expect(DevicePolicy.live(DeviceProfile.scoreOnly, fast: true).cameraFps, 0);
  });

  test('a single moving detail can neither initiate nor sustain a track', () {
    final tracker = MultiBallTracker();
    BallObservation at(int i) => BallObservation(
      timestampMs: i * 33,
      x: .2 + .01 * i,
      y: .25,
      confidence: .94,
      diameter: .02,
    );
    tracker.step(0, [], recovery: [at(0)]);
    expect(tracker.active, isEmpty);
    for (int i = 1; i <= 5; i++) {
      tracker.step(i * 33, [at(i)]);
    }
    expect(tracker.canRecover, isTrue);
    tracker.step(198, [], recovery: [at(6)]);
    expect(tracker.active.single.last, at(6));
    expect(tracker.canRecover, isFalse);
    tracker.step(231, [], recovery: [at(7)]);
    expect(tracker.active.single.last, at(6));
    tracker.step(264, [at(8)]);
    expect(tracker.active.single.last, at(8));
    expect(tracker.canRecover, isTrue);
  });

  test('appearance sampling respects rotated sensor coordinates and padded rows', () {
    final model = BallAppearance();
    final pixels = Uint8List(48 * 32);
    for (int y = 0; y < 32; y++) {
      for (int x = 0; x < 40; x++) {
        pixels[y * 48 + x] = (x * 17 + y * y * 3) % 256;
      }
    }
    final direct = model.predict(pixels, 48, 40, 32, 13.5, 17.5, 6);
    expect(direct, inInclusiveRange(0, 1));
    expect(direct, isNot(.5));
    expect(model.predict(pixels, 48, 40, 32, 13.5, 17.5, 2), .5);
    for (final (angle, u, v, w, h) in [
      (0, 14, 18, 40, 32),
      (90, 14, 14, 32, 40),
      (180, 26, 14, 40, 32),
      (270, 18, 26, 32, 40),
    ]) {
      final o = BallObservation(
        timestampMs: 1,
        x: u / w,
        y: v / h,
        diameter: 6 / h,
        confidence: .95,
      );
      expect(
        model.score(
          o,
          pixels,
          40,
          32,
          48,
          angle,
          LumaSize(width: w ~/ 2, height: h ~/ 2, factor: 2),
        ),
        closeTo(direct, 1e-6),
      );
    }
  });

  test('a setup suggestion needs consistent edges in distinct recent images', () {
    OpticalWicketResult proposal(
      int time, {
      double x = .3,
      bool optical = true,
      WicketFamily kind = WicketFamily.chair,
    }) => OpticalWicketResult(
      frameMs: time,
      corners: [Point2D(x, .3), const Point2D(.48, .3), const Point2D(.48, .6), Point2D(x, .6)],
      confidence: .9,
      isOpticallyRefined: optical,
      family: kind,
    );
    final first = proposal(300);
    expect(proposal(950, x: .305).corroborates(first), isTrue);
    expect(first.corroborates(first), isFalse);
    expect(proposal(950, x: .4).corroborates(first), isFalse);
    expect(proposal(950, kind: WicketFamily.brickStack).corroborates(first), isFalse);
    expect(proposal(950, optical: false).corroborates(first), isFalse);
    expect(proposal(3000).corroborates(first), isFalse);
  });
}
