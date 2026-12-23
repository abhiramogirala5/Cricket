// Feed decoded luminance frames through exactly the same worker as Android.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:gully_umpire/cv/live/replay_codec.dart';
import 'package:gully_umpire/cv/live/vision_protocol.dart';
import 'package:gully_umpire/cv/live/vision_worker.dart';

void main(List<String> inputArgs) {
  final args = inputArgs.where((a) => !a.startsWith('--')).toList();
  final trace = inputArgs.contains('--trace');
  final candidates = <Object>[];
  if (args.isEmpty || args.length > 2) {
    throw const FormatException('Expected a raw frame file and optional analysis size');
  }
  final longSide = args.length == 2
      ? int.parse(args[1])
      : const VisionWorkerConfig().analysisLongSide;
  if (longSide < 8) throw const FormatException('Analysis size must be at least 8 pixels');
  final input = File(args.first).openSync();
  final header = ByteData.sublistView(input.readSync(12));
  final width = header.getUint32(0);
  final height = header.getUint32(4);
  final fps = header.getUint32(8);
  final worker = VisionWorkerCore(
    config: VisionWorkerConfig(
      nominalFps: fps,
      analysisLongSide: longSide,
      useAppearance: !inputArgs.contains('--motion-only'),
    ),
  );
  final states = <String, int>{};
  final captures = <Object>[];
  // FrameClock smooths timestamps. Match observations back to exact source frames
  // for visual audits, including variable frame rate video.
  final indices = <int, int>{};
  int manualFrames = 0;
  int candidateFrames = 0;
  int maxTrail = 0;
  int count = 0;
  late int analysedWidth;
  late int analysedHeight;
  final frame = Uint8List(width * height);
  void receive(List<Object?> message) {
    switch (message.first) {
      case VisionProtocol.error:
        throw StateError(VisionProtocol.decodeError(message)!.message);
      case VisionProtocol.report:
        final decoded = VisionProtocol.decodeReport(message)!;
        analysedWidth = decoded.width;
        analysedHeight = decoded.height;
        final report = decoded.report;
        indices[report.timestampMs] = count;
        if (trace) {
          candidates.add([
            for (final p in report.candidates) [p.x, p.y, p.diameter, p.confidence],
          ]);
        }
        states.update(report.state.name, (n) => n + 1, ifAbsent: () => 1);
        if (report.candidates.isNotEmpty) candidateFrames++;
        if (report.trail.length > maxTrail) maxTrail = report.trail.length;
      case VisionProtocol.capture:
        final result = VisionProtocol.decodeCapture(message)!;
        if (result.capture.observations.isEmpty) {
          final replay = ReplayReader.parse(result.replay!);
          for (int i = 0; i < replay.frameCount; i++) {
            if (replay.frame(i).length != replay.width * replay.height) {
              throw StateError('Incomplete replay');
            }
          }
          manualFrames = replay.frameCount;
          return;
        }
        captures.add({
          'replayBytes': result.replay?.length,
          'sourceFrameIndices': [
            for (final p in result.capture.observations) indices[p.timestampMs]!,
          ],
          'track': [
            for (final p in result.capture.observations) [p.timestampMs, p.x, p.y, p.diameter],
          ],
        });
    }
  }

  while (true) {
    final ts = input.readSync(4);
    if (ts.isEmpty) break;
    if (input.readIntoSync(frame) != frame.length) throw const FormatException('Partial frame');
    worker.handle(<Object?>[
      VisionProtocol.frame,
      TransferableTypedData.fromList([frame]),
      width,
      height,
      width,
      0,
      ByteData.sublistView(ts).getUint32(0),
    ], receive);
    count++;
  }
  input.close();
  if (count == 0 || states.values.fold<int>(0, (a, b) => a + b) != count) {
    throw StateError('Missing frame reports');
  }
  if (count > 1 && captures.isEmpty) worker.handle(<Object?>[VisionProtocol.recent], receive);
  stdout.writeln(
    jsonEncode({
      'sourcePx': [width, height],
      'nominalFps': fps,
      'targetLongSide': longSide,
      'analysisPx': [analysedWidth, analysedHeight],
      if (trace) 'candidates': candidates,
      'frames': count,
      'states': states,
      'framesWithCandidates': candidateFrames,
      'longestDisplayedTrail': maxTrail,
      'captures': captures,
      'manualReplayFrames': manualFrames,
    }),
  );
}
