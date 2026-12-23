import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gully_umpire/cv/geometry/point2d.dart';
import 'package:gully_umpire/cv/live/ground_measurement.dart';
import 'package:gully_umpire/cv/live/pitch_calibration.dart';
import 'package:gully_umpire/cv/live/replay_codec.dart';
import 'package:gully_umpire/cv/tracking/contact_window.dart';
import 'package:gully_umpire/cv/tracking/cricket_track.dart';
import 'package:gully_umpire/cv/vision/luma_frame.dart';
import 'package:gully_umpire/features/live_camera/presentation/ground_distance_card.dart';
import 'package:gully_umpire/features/replay/presentation/replay_viewer_screen.dart';

void main() {
  test('two-pass recovery needs a measured point between confirmed strong positions', () {
    CricketTrack run(List<double> gap) {
      final t = CricketTrack(color: true);
      for (int i = 0; i < 3; i++) {
        t.add(i * 33, [.20 + .01 * i, .4, .02, .9], 1);
      }
      t.add(99, gap, 1);
      expect(t.points[99], isNull);
      t.add(132, [.24, .4, .02, .85], 1);
      return t;
    }

    final clean = run([.8, .6, .01, .19, .231, .4, .02, .14]);
    expect(clean.points.keys, [0, 33, 66, 99, 132]);
    expect(clean.points[99]!.x, .231);
    expect(clean.points[99]!.confidence, .14);
    for (final rejected in <List<double>>[
      [],
      [.23, .4, .02, .07],
      [.23, .4, .08, .18],
      [.22, .4, .02, .18, .24, .4, .02, .12],
      [.9, .3, .02, .2],
    ]) {
      final track = run(rejected);
      expect(track.points.keys, [0, 33, 66, 132]);
    }
  });
  test('multi-candidate selection keeps a moving ball despite a brighter fixed object', () {
    final t = CricketTrack(color: false);
    for (int i = 0; i < 6; i++) {
      t.add(33 * i, [.8, .8, .012, .98, .2 + .015 * i, .4, .014, .69], 1.5);
    }
    expect(t.points, hasLength(6));
    expect(t.points.values.every((p) => p.x < .4), isTrue);
  });
  test('weak detections and two equally plausible paths cannot start a trace', () {
    final t = CricketTrack(color: false), weak = CricketTrack(color: false);
    for (int i = 0; i < 6; i++) {
      t.add(33 * i, [.2 + .01 * i, .4, .02, .75, .8 - .01 * i, .6, .02, .73], 1);
      weak.add(33 * i, [.2 + .01 * i, .4, .02, .29], 1);
    }
    expect(t.points, isEmpty);
    expect(weak.points, isEmpty);
  });
  const view = PitchView(
    cameraId: 'back',
    focal: .8,
    aspect: 1.5,
    tilt: 0,
    roll: 0,
    heightPx: 1080,
  );
  GroundMark mark(double x, double z) =>
      GroundMark(Point2D(.5 + .8 * x / z / 1.5, .5 + .8 * 1.4 / z), view, 600);
  test('two lines give a ground length without guessing the phone setback', () {
    final span = GroundSpan.measure(mark(0, 6), mark(0, 2.5), 1.4)!;
    expect(span.length, closeTo(3.5, 1e-7));
    expect(span.pitch!.cameraM, closeTo(6, 1e-7));
    expect(span.pitch!.pitchM, closeTo(3.5, 1e-7));
    expect(span.low, lessThan(span.length));
    expect(span.high, greaterThan(span.length));
    final side = GroundSpan.measure(mark(1, 6), mark(-1, 2.5), 1.4)!;
    expect(side.length, closeTo(math.sqrt(16.25), 1e-7));
    expect(side.pitch, isNull);
    expect(GroundSpan.measure(mark(0, 2.5), mark(0, 6), 1.4), isNull);
    expect(GroundSpan.measure(mark(0, 6), mark(0, 5), 1.4), isNull);
    expect(GroundSpan.measure(mark(0, 20), mark(0, 3), 1.4)!.pitch, isNull);
  });
  testWidgets('the two-line mode ignores the old setback and explains an oblique view', (
    tester,
  ) async {
    final lens = TextEditingController(text: '140'), behind = TextEditingController(text: '12');
    addTearDown(lens.dispose);
    addTearDown(behind.dispose);
    PitchCalibration? selected;
    Future<void> show(double x) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GroundDistanceCard(
              mark: mark(x, 6),
              bowling: mark(-x, 2.5),
              editingBowling: true,
              onSelectPoint: (_) {},
              steady: true,
              guide: const PitchGuide(''),
              nearWicket: true,
              lens: lens,
              behind: behind,
              selected: null,
              onChange: (v) => selected = v,
              onNudge: (_) {},
            ),
          ),
        ),
      ),
    );
    await show(0);
    expect(find.textContaining('Between lines'), findsOneWidget);
    expect(find.text('Phone behind bowling line'), findsNothing);
    await tester.ensureVisible(find.text('Use ground estimate'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use ground estimate'));
    expect(selected!.pitchM, closeTo(3.5, 1e-7));
    await show(1);
    expect(find.textContaining('Side view'), findsOneWidget);
    expect(find.text('Use ground estimate'), findsNothing);
  });
  final times = [0, 33, 67, 100, 133, 167, 200];
  List<Point2D> path(double Function(double) y) => [
    for (final ms in times) Point2D(.2 + .002 * ms, .35 + y((ms - 100) / 100)),
  ];
  test('replay distinguishes local direction change from a smooth curved flight', () {
    final turn = path((t) => math.max(0, t) * .15);
    final fit = ContactWindow.fit(times, turn, 640, 360)!;
    expect(fit.changed, isTrue);
    expect(fit.offsetPx, closeTo(54, .01));
    expect(fit.angle, closeTo(math.atan2(54, 128) * 180 / math.pi, .01));
    expect(ContactWindow.fit(times, path((t) => .05 * t * t), 640, 360)!.changed, isFalse);
    expect(ContactWindow.fit(times, path((t) => 0), 640, 360)!.changed, isFalse);
    expect(ContactWindow.fit(times, turn.take(6).toList(), 640, 360), isNull);
    expect(ContactWindow.fit([...times.take(6), 300], turn, 640, 360), isNull);
    expect(ContactWindow.fit(times, List.filled(7, Point2D.zero), 640, 360), isNull);
  });
  testWidgets('saved replay can inspect seven live positions without changing the score', (
    tester,
  ) async {
    final positions = path((t) => math.max(0, t) * .2);
    final replay = ReplayCodec.encode([
      for (final t in times)
        LumaFrame(width: 160, height: 90, timestampMs: t, pixels: Uint8List(160 * 90)),
    ]);
    final packed = ReplayCodec.attachMeta(replay, {
      'reviewBoxCentersV1': [
        for (int i = 0; i < 7; i++) [times[i], positions[i].x, positions[i].y],
      ],
    });
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: ReplayViewerScreen.imported(bytes: packed)),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Trace ball'));
    await tester.pumpAndSettle();
    final check = find.text('Check direction here');
    await tester.ensureVisible(check);
    await tester.pumpAndSettle();
    await tester.tap(check);
    await tester.pumpAndSettle();
    expect(find.textContaining('seven consecutive'), findsOneWidget);
    final jump = find.textContaining('Go to seven visible points');
    await tester.ensureVisible(jump);
    await tester.pumpAndSettle();
    await tester.tap(jump);
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(check);
    await tester.pumpAndSettle();
    await tester.tap(check);
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(find.byType(Slider).first).value, 3);
    expect(find.textContaining('A direction change is visible'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
