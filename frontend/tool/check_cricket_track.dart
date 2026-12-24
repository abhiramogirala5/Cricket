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
    final dimensions = ByteData.sublistView(header);
    final width = dimensions.getUint32(0), height = dimensions.getUint32(4);
    if (width < 8 || height < 8 || width > 8192 || height > 8192) {
      throw const FormatException('Invalid frame dimensions');
    }
    final frames = <LumaFrame>[];
    for (final time in times) {
      if (file.readByteSync() != 1) throw const FormatException('Missing frame');
      frames.add(
        LumaFrame(
          width: width,
          height: height,
          timestampMs: time,
          pixels: file.readSync(width * height),
        ),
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
  final aspect = args.length > 3 ? double.parse(args[3]) : 9 / 16;
  for (int i = 0; i < times.length; i++) {
    track.add(times[i], (boxes[i] as List).cast<double>(), aspect);
  }
  stdout.writeln(
    jsonEncode({
      for (final p in track.points.values) p.timestampMs.toString(): [p.x, p.y, p.confidence],
    }),
  );
}
