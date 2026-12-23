import 'dart:convert';
import 'dart:io';

import 'package:gully_umpire/cv/geometry/point2d.dart';
import 'package:gully_umpire/cv/geometry/polygon.dart';
import 'package:gully_umpire/cv/live/batter_selector.dart';
import 'package:gully_umpire/cv/live/crop_pose.dart';
import 'package:gully_umpire/cv/live/nv21_crop.dart';
import 'package:gully_umpire/cv/live/pitch_calibration.dart';
import 'package:gully_umpire/cv/pipelines/pose_sample.dart';

// Count availability only. These clips have no player identities or metric labels.
void main(List<String> args) {
  final selector = BatterSelector();
  String? clip;
  var frames = 0, full = 0, crop = 0, multi = 0, chosen = 0, upright = 0, prompt = 0;
  void report() {
    if (clip != null) {
      stdout.writeln(
        '$clip frames=$frames full=$full crop=$crop multi=$multi selected=$chosen upright=$upright prompt=$prompt',
      );
    }
  }

  for (final line in File(args.single).readAsLinesSync()) {
    final row = jsonDecode(line) as Map<String, dynamic>;
    if (row['clip'] != clip) {
      report();
      selector.reset();
      clip = row['clip'] as String;
      frames = full = crop = multi = chosen = upright = prompt = 0;
    }
    final int w = row['width'], h = row['height'], ms = row['ms'];
    final r = (row['rect'] as List).cast<int>();
    final mark = (row['mark'] as List).cast<int>();
    final rect = PixelRect(r[0], r[1], r[2], r[3]);
    final x = mark.first / w, margin = mark[2] * .16 / w;
    final base = mark[1] / h, top = (mark[1] - mark[2]) / h;
    final wicket = Polygon([
      Point2D(x - margin, top),
      Point2D(x + margin, top),
      Point2D(x + margin, base),
      Point2D(x - margin, base),
    ]);
    final poses = [
      for (final raw in row['people'] as List)
        poseFromCrop(
          landmarks: [
            for (final p in raw as List)
              if (p[0] >= 0 && p[0] < 1 && p[1] >= 0 && p[1] < 1)
                CropLandmark(x: p[0] * rect.width, y: p[1] * rect.height, likelihood: p[2])
              else
                null,
          ],
          cropUpright: rect,
          uprightWidth: w,
          uprightHeight: h,
        ),
    ];
    frames++;
    if (row['full'] > 0) full++;
    if (poses.isNotEmpty) crop++;
    if (poses.length > 1) multi++;
    final pick = selector.select([for (final p in poses) poseSampleFrom(p, ms)], wicket, w / h, ms);
    if (pick != null) {
      chosen++;
      if (standingSample(poses[pick], ms, w / h) != null) upright++;
    }
    if (selector.ambiguous) prompt++;
  }
  report();
}
