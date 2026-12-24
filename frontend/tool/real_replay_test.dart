// Opt-in Flutter UI check. REAL_CLIP must point to the original 1.mp4
// in the Hemanth test_dataset linked in docs/BALL_MODEL.md.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gully_umpire/cv/live/import_codec.dart';
import 'package:gully_umpire/features/replay/presentation/replay_viewer_screen.dart';

void main() {
  testWidgets('track a visible ball between two taps in the real match replay', (tester) async {
    const clip = String.fromEnvironment('REAL_CLIP');
    final input = Process.runSync('python', [
      '-c',
      '''
import cv2, hashlib, struct, sys
from pathlib import Path
path = Path(sys.argv[1])
if hashlib.sha256(path.read_bytes()).hexdigest() != 'd657a21b5201ac9d7a2fc5be0ff14a01340197622d55ef31d23e2f601295aa07':
    raise ValueError('Expected the original match clip')
video = cv2.VideoCapture(str(path))
out = sys.stdout.buffer
out.write(struct.pack('>I', 0))
for i in range(12):
    ok, frame = video.read()
    if not ok:
        raise ValueError('Missing video frame')
    plane = cv2.cvtColor(frame, cv2.COLOR_BGR2YUV_I420)[:1080]
    out.write(struct.pack('>III', round(video.get(cv2.CAP_PROP_POS_MSEC)), 640, 360))
    out.write(plane[1::3,1::3].tobytes())
video.release()
''',
      clip,
    ], stdoutEncoding: null);
    expect(input.exitCode, 0, reason: input.stderr.toString());
    final replay = packClip(input.stdout as Uint8List);
    tester.view.physicalSize = const Size(420, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: ReplayViewerScreen.imported(bytes: replay)),
      ),
    );
    Future<void> settle() async {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
    }

    await settle();
    await tester.tap(find.text('Trace ball'));
    await settle();
    Future<void> mark(int index, double x, double y) async {
      tester.widget<Slider>(find.byType(Slider).first).onChanged!(index.toDouble());
      await settle();
      final rect = tester.getRect(find.byKey(const Key('review-picture')));
      await tester.tapAt(rect.topLeft + Offset(x * rect.width / 640, y * rect.height / 360));
      await settle();
    }

    await mark(1, 283.5, 71.5);
    await mark(7, 303.5, 55.5);
    await tester.tap(find.text('Track between marks'));
    await settle();
    expect(find.textContaining('5 possible matches'), findsOneWidget);
    expect(find.textContaining('240 ms'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
    final confirm = find.text('The original clip plays at real speed');
    await tester.ensureVisible(confirm);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await settle();
    expect(find.byType(TextFormField), findsOneWidget);
    expect(find.textContaining('km/h'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
