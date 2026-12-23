import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gully_umpire/cv/live/batter_pose_estimator.dart';
import 'package:gully_umpire/cv/live/platform/cricket_detector.dart';
import 'package:gully_umpire/cv/tracking/cricket_track.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.gullyumpire.gully_umpire/ball');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('three measured boxes establish a path without inventing a missing frame', () {
    final track = CricketTrack(color: false);
    track.add(0, [.2, .4, .02, .8], 1);
    track.add(33, [.21, .4, .02, .8], 1);
    track.add(66, [.22, .4, .02, .1], 1);
    expect(track.points, isEmpty);
    track.add(99, [.23, .4, .02, .8], 1);
    expect(track.points.keys, [0, 33, 99]);
    track.add(110, [.92, .1, .02, .99], 1);
    expect(track.points.keys, [0, 33, 99]);
    expect(track.recent(800), isEmpty);
  });

  test('invalid input, a fixed spot and a large gap cannot establish a new trail', () {
    final track = CricketTrack(color: true);
    for (final time in [0, 33, 66, 99]) {
      track.add(time, [.5, .5, .02, .8], 1);
    }
    track.add(110, [double.nan, .4, .02, .9], 1);
    track.add(130, [1.1, .4, .02, .9], 1);
    track.add(171, [], 1);
    track.add(800, [.4, .4, .02, .8], 1);
    track.add(833, [.42, .4, .02, .8], 1);
    expect(track.points, isEmpty);
  });

  RawCameraFrame frame(int time) => RawCameraFrame(
    nv21: Uint8List(144),
    width: 12,
    height: 8,
    rowStride: 12,
    rotationDegrees: 90,
    timestampMs: time,
  );
  test('one live inference at a time and a reset discards stale detections', () async {
    final detector = LiveCricketDetector();
    final reply = Completer<Float64List>();
    int calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'release') return null;
      expect(call.arguments['color'], true);
      expect(call.arguments['rotation'], 90);
      expect(call.arguments['pixels'], hasLength(144));
      calls++;
      return reply.future;
    });
    final pending = detector.offer(frame(100));
    await detector.offer(frame(200));
    detector.reset();
    reply.complete(Float64List.fromList([.5, .5, .02, .95]));
    await pending;
    expect(calls, 1);
    expect(detector.measured, 0);
    await detector.offer(frame(300));
    expect(detector.measured, 1);
    await detector.dispose();
    await detector.offer(frame(400));
    expect(calls, 2);
  });

  test('a colour track is paired only with the exact stored frames for review', () async {
    final detector = LiveCricketDetector();
    int calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'release') return null;
      return Float64List.fromList([.3 + .01 * calls++, .4, .02, .9]);
    });
    for (final time in [100, 133, 166]) {
      await detector.offer(frame(time));
    }
    detector.pairFrame(100, 101);
    detector.pairFrame(134, 135);
    detector.pairFrame(166, 164);
    expect(detector.recent(900), isEmpty);
    final saved = detector.replayPoints(0, 1000);
    expect(saved.map((row) => row.first), [101, 164]);
    expect(detector.replayPoints(120, 160), isEmpty);
    detector.reset();
    expect(detector.replayPoints(0, 1000), isEmpty);
    await detector.dispose();
  });

  test('unavailable native detector disables only the optional live layer', () async {
    final detector = LiveCricketDetector();
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => throw PlatformException(code: 'inference'),
    );
    await detector.offer(frame(20));
    expect(detector.failed, isTrue);
    expect(detector.recent(20), isEmpty);
    await detector.dispose();
  });
}
