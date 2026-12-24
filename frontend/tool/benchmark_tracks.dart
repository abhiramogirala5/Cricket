import 'dart:convert';
import 'dart:io';

import 'package:gully_umpire/cv/tracking/cricket_track.dart';

/// Re-run the app's association on saved check_android_detector.py --cache
/// output. Never join separate deliveries or infer positions for missing labels.
void main(List<String> args) {
  final files =
      Directory(args.single)
          .listSync()
          .whereType<File>()
          .where((file) => RegExp(r'-(color|gray)\.json$').hasMatch(file.path))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  if (files.isEmpty) throw ArgumentError('No cached detections');
  for (final mode in ['color', 'gray']) {
    var hits = 0, wrong = 0, missing = 0, raw = 0, rawWrong = 0;
    for (final file in files.where((f) => f.path.endsWith('-$mode.json'))) {
      final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final times = (data['times'] as List).cast<int>();
      final boxes = data['boxes'] as List, truth = data['truth'] as List;
      if (times.length != truth.length || times.length != boxes.length) {
        throw FormatException('Mismatched counts in ${file.path}');
      }
      final color = mode == 'color';
      final track = CricketTrack(color: color);
      for (int i = 0; i < times.length; i++) {
        if (times[i] != truth[i][0] || (i > 0 && times[i] <= times[i - 1])) {
          throw FormatException('Invalid timestamp in ${file.path}');
        }
        track.add(
          times[i],
          (boxes[i] as List).cast<double>(),
          (data['aspect'] as num?)?.toDouble() ?? 9 / 16,
        );
      }
      final points = track.points;
      int inside = 0, outside = 0, skipped = 0;
      for (int i = 0; i < times.length; i++) {
        final rect = (truth[i][1] as List).cast<num>();
        if (rect.isEmpty) continue;
        bool hit(double x, double y) =>
            (x - rect[0]).abs() <= rect[2] / 2 && (y - rect[1]).abs() <= rect[3] / 2;
        final candidates = (boxes[i] as List).cast<double>();
        if (candidates.isNotEmpty && candidates[3] >= (color ? .25 : .40)) {
          if (hit(candidates[0], candidates[1])) {
            raw++;
          } else {
            rawWrong++;
          }
        }
        final point = points[times[i]];
        if (point == null) {
          skipped++;
        } else if (hit(point.x, point.y)) {
          inside++;
        } else {
          outside++;
        }
      }
      stdout.writeln(
        '${file.uri.pathSegments.last}  $inside inside  $outside outside  $skipped missed',
      );
      hits += inside;
      wrong += outside;
      missing += skipped;
    }
    if (hits + wrong + missing > 0) {
      stdout.writeln(
        '$mode  $hits inside  $wrong outside  $missing missed  (raw $raw inside, $rawWrong outside)',
      );
    }
  }
}
