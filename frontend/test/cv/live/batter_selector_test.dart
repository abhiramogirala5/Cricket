import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:gully_umpire/cv/contracts/pose.dart';
import 'package:gully_umpire/cv/geometry/point2d.dart';
import 'package:gully_umpire/cv/live/batter_selector.dart';
import 'package:gully_umpire/cv/live/batter_pose_estimator.dart';
import 'package:gully_umpire/cv/live/platform/player_pose_model.dart';
import 'package:gully_umpire/cv/live/pitch_calibration.dart';
import 'package:gully_umpire/cv/pipelines/pose_sample.dart';
import 'pitch_calibration_test.dart' show target;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final wicket = target(.75);
  PoseSample player(double x, int time, {double feet = .75}) =>
      PoseSample(timestampMs: time, centerX: x, groundY: feet, topY: feet - .4, confidence: .91);
  test('uncertain striker requires tap even if the next frame drops a candidate', () {
    final s = BatterSelector();
    expect(s.select([player(.43, 0), player(.57, 0)], wicket, 1, 0), isNull);
    expect(s.ambiguous, isTrue);
    expect(s.select([player(.43, 100)], wicket, 1, 100), isNull);
    s.reset(tap: const Point2D(.57, .5));
    expect(s.select([player(.43, 200), player(.57, 200)], wicket, 1, 200), 1);
    expect(s.select([player(.57, 400), player(.43, 400)], wicket, 1, 400), 0);
    expect(s.select([player(.43, 500)], wicket, 1, 500), isNull);
    expect(s.select([player(.57, 700)], wicket, 1, 700), 0);
    expect(s.select([player(.43, 2000)], wicket, 1, 2000), isNull);
    expect(s.ambiguous, isTrue);
  });
  test('rejects foreground player and missed taps, retains recent striker', () {
    final s = BatterSelector();
    expect(s.select([null, player(.5, 0, feet: .99), player(.55, 0)], wicket, 1, 0), 2);
    expect(s.select([], wicket, 1, 100), isNull);
    expect(s.select([player(.55, 400)], wicket, 1, 400), 0);
    s.reset(tap: const Point2D(.02, .02));
    expect(s.select([player(.55, 500)], wicket, 1, 500), isNull);
    expect(s.ambiguous, isTrue);
  });
  test('calibration excludes bent knees, head lean and obscured shoes', () {
    final points = List.filled(33, const PoseLandmark(x: .5, y: .5, visibility: 0));
    void put(int index, double x, double y) =>
        points[index] = PoseLandmark(x: x, y: y, visibility: .93);
    put(0, .5, .19);
    for (int i = 0; i < 2; i++) {
      final x = .46 + .08 * i;
      put(11 + i, x, .26);
      put(23 + i, x, .45);
      put(25 + i, x, .6);
      put(27 + i, x, .74);
      put(29 + i, x, .78);
    }
    PoseSample? measure() => standingSample(PoseResult(landmarks: points, confidence: .94), 0, 1);
    expect(measure()!.heightNorm, closeTo(.59 / .92, 1e-8));
    put(25, .6, .6);
    expect(measure(), isNull);
    put(25, .46, .6);
    put(0, .6, .19);
    expect(measure(), isNull);
    put(0, .5, .19);
    points[29] = points[1];
    expect(measure(), isNull);
  });
  test(
    'Android pose payload preserves rotated crop coordinates and rejects truncated poses',
    () async {
      final channel = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      channel.setMockMethodCallHandler(PlayerPoseModel.channel, (call) async {
        if (call.method == 'release') return null;
        return [
          Float64List(99)
            ..[0] = 20
            ..[1] = 48
            ..[2] = .87
            ..[3] = 46,
          Float64List(98),
          Float64List(99),
        ];
      });
      addTearDown(() => channel.setMockMethodCallHandler(PlayerPoseModel.channel, null));
      final model = PlayerPoseModel();
      final people = await model.poses(
        nv21: Uint8List(60 * 40 * 3 ~/ 2),
        width: 60,
        height: 40,
        rotationDegrees: 90,
      );
      expect(people, hasLength(2));
      expect(people.first.first!.y, 48);
      expect(people.first[1], isNull);
      expect(model.degraded, isFalse);
      await model.close();
    },
  );
  test(
    'camera crop maps back to a tapped striker and drops an outstanding frame after reset',
    () async {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(PlayerPoseModel.channel, (call) async {
        if (call.method == 'release') return null;
        final w = call.arguments['w'] as int, h = call.arguments['h'] as int;
        Float64List row(double x) {
          final data = Float64List(99);
          for (var i = 0; i < 33; i++) {
            data[i * 3] = w * x;
            data[i * 3 + 1] =
                h *
                (i == 0
                    ? .3
                    : i >= 27
                    ? .84
                    : .55);
            data[i * 3 + 2] = .95;
          }
          return data;
        }

        return [row(.35), row(.65)];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(PlayerPoseModel.channel, null));
      final estimator = BatterPoseEstimator(PlayerPoseModel());
      addTearDown(estimator.close);
      RawCameraFrame frame(int time) => RawCameraFrame(
        nv21: Uint8List(640 * 640 * 3 ~/ 2),
        width: 640,
        height: 640,
        rowStride: 640,
        rotationDegrees: 0,
        timestampMs: time,
      );
      final area = target(.75);
      expect(await estimator.estimate(frame(0), area), isNull);
      expect(estimator.ambiguous, isTrue);
      estimator.reset(tap: const Point2D(.56, .68));
      final selected = await estimator.estimate(frame(200), area);
      expect(selected!.landmarks[23].x, greaterThan(.5));
      final pending = estimator.estimate(frame(400), area);
      estimator.reset(tap: const Point2D(.44, .68));
      expect(await pending, isNull);
      final next = await estimator.estimate(frame(600), area);
      expect(next!.landmarks[23].x, lessThan(.5));
    },
  );
}
