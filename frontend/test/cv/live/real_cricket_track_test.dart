import 'package:flutter_test/flutter_test.dart';
import 'package:gully_umpire/cv/live/live_analysis.dart';
import 'package:gully_umpire/cv/tracking/cricket_track.dart';

void main() {
  // Rounded measurements on Bowler6 from the GitHub snapshot in BALL_MODEL.md.
  // Times use source indices at 30 fps for association only, never speed.
  const aspect = 9 / 16;
  test('recover both measured boxes between anchors on the Bowler6 replay', () {
    final track = CricketTrack(color: false);
    track.add(1167, [.441258, .266520, .016984, .658843], aspect);
    track.add(1200, [.451432, .274063, .017740, .569011], aspect);
    track.add(1233, [.459709, .282104, .013979, .514181], aspect);
    track.add(1267, [.463802, .289265, .013931, .327836], aspect);
    track.add(1300, [.467961, .297448, .012293, .323790], aspect);
    expect(track.points.keys, [1167, 1200, 1233]);
    track.add(1333, [.471005, .304456, .011796, .681944], aspect);
    expect(track.points[1267]?.x, .463802);
    expect(track.points[1300]?.x, .467961);
    expect(track.points.length, 6);
  });

  test('same-frame cross-check distinguishes matching and competing Bowler6 detections', () {
    final track = CricketTrack(color: true);
    track.add(1167, [.441731, .266016, .016230, .681527], aspect);
    track.add(1200, [.452087, .273819, .017706, .633262], aspect);
    track.add(1233, [.460101, .282374, .013337, .662323], aspect);
    final observations = track.points.values.toList();
    expect(observations.length, 3);
    const replay = [
      [1167, .441258, .266520],
      [1200, .451432, .274063],
      [1233, .459709, .282104],
    ];
    // Top raw centres of the alternative train3 ONNX network, same images.
    const competing = [
      [1167, .552413, .115164],
      [1200, .548406, .115666],
      [1233, .563914, .115264],
    ];
    expect(conflictingBallTracks(observations, replay, aspect), isFalse);
    expect(conflictingBallTracks(observations, competing, aspect), isTrue);
    expect(
      conflictingBallTracks(observations, [competing.first, ...competing.take(2)], aspect),
      isFalse,
    );
  });
}
