import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:gully_umpire/cv/live/replay_codec.dart';
import 'package:gully_umpire/cv/tracking/cricket_track.dart';
import 'package:gully_umpire/cv/vision/luma_frame.dart';

void main(List<String> args) {
  final times = (jsonDecode(File(args[2]).readAsStringSync()) as List).cast<int>();
  if (args.first == 'pack') {
    final file = File(args[1]).openSync();
    final header = file.readSync(16);
    final frames = <LumaFrame>[];
    for (final time in times) {
      if (file.readByteSync() != 1) throw const FormatException('Missing frame');
      frames.add(
        LumaFrame(width: 360, height: 640, timestampMs: time, pixels: file.readSync(360 * 640)),
      );
    }
    file.closeSync();
    final reader = ReplayReader.parse(ReplayCodec.encode(frames));
    final out = File(args[3]).openSync(mode: FileMode.write);
    out.writeFromSync(header);
    for (int i = 0; i < reader.frameCount; i++) {
      out.writeByteSync(1);
      final Uint8List pixels = reader.frame(i);
      out.writeFromSync(pixels);
    }
    out.closeSync();
    return;
  }
  final boxes = jsonDecode(File(args[1]).readAsStringSync()) as List;
  final track = CricketTrack(color: args.first == 'color');
  for (int i = 0; i < times.length; i++) {
    track.add(times[i], (boxes[i] as List).cast<double>(), 9 / 16);
  }
  stdout.writeln(
    jsonEncode({
      for (final p in track.points.values) p.timestampMs.toString(): [p.x, p.y, p.confidence],
    }),
  );
}
