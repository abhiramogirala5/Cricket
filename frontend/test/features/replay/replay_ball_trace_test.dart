import 'dart:typed_data';

import 'package:gully_umpire/cv/live/import_codec.dart';
import 'package:gully_umpire/cv/live/replay_codec.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gully_umpire/features/replay/presentation/replay_ball_trace.dart';

void main() {
  Uint8List segment(List<int> times) {
    final raw = BytesBuilder();
    void put(int i) => raw.add((ByteData(4)..setInt32(0, i)).buffer.asUint8List());
    put(90);
    for (final t in times) {
      put(t);
      put(12);
      put(8);
      raw.add(List.generate(96, (i) => i * 2));
    }
    return raw.takeBytes();
  }

  test('import keeps presentation times and rotates once', () {
    final replay = ReplayReader.parse(packClip(segment([7, 35, 82, 114])));
    expect(replay.width, 8);
    expect(replay.height, 12);
    expect(replay.timestampOf(2), 82);
    expect(replay.durationMs, 107);
    expect(replay.frame(0).first, closeTo(168, ReplayCodec.maxError.toDouble()));
    expect(() => packClip(segment([12, 12])), throwsFormatException);
    expect(() => packClip(segment([0, 4100])), throwsFormatException);
    expect(() => packClip(Uint8List(5)), throwsFormatException);
  });

  test('timing uses metric distance and milliseconds', () {
    expect(traceSpeedKmh('10,5', 525), 72);
    expect(traceSpeedKmh('10', 0), isNull);
    expect(traceSpeedKmh('NaN', 400), isNull);
    expect(traceSpeedKmh('-3', 400), isNull);
  });

  testWidgets('changing either endpoint clears the previous distance', (tester) async {
    final replay = ReplayReader.parse(packClip(segment([0, 50, 100, 150, 200, 250])));
    Widget panel(int end) => MaterialApp(
      home: Scaffold(
        body: TraceTiming(reader: replay, frames: [0, end]),
      ),
    );
    await tester.pumpWidget(panel(4));
    await tester.enterText(find.byType(TextFormField), '4');
    await tester.pump();
    expect(find.textContaining('72 km/h'), findsOneWidget);
    await tester.pumpWidget(panel(5));
    expect(find.textContaining('km/h'), findsNothing);
    expect(find.text('4'), findsNothing);
  });

  testWidgets('trace uses image coordinates, preserves gaps and ignores taps in playback', (
    tester,
  ) async {
    final marks = <Offset>[];
    Widget viewer(bool paused) => MaterialApp(
      home: Center(
        child: SizedBox(
          width: 300,
          height: 180,
          child: ReplayBallTrace(
            frame: 3,
            points: const {0: Offset(.1, .3), 2: Offset(.45, .6), 3: Offset(.55, .65)},
            onMark: paused ? marks.add : null,
            image: const ColoredBox(color: Colors.black),
          ),
        ),
      ),
    );
    await tester.pumpWidget(viewer(true));
    final picture = find.byKey(const Key('review-picture'));
    final top = tester.getTopLeft(picture);
    await tester.tapAt(top + const Offset(75, 135));
    expect(marks, [const Offset(.25, .75)]);
    await tester.pumpWidget(viewer(false));
    await tester.tapAt(top + const Offset(100, 90));
    expect(marks, hasLength(1));
    expect(tester.takeException(), isNull);
  });
}
