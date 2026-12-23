import 'package:flutter/material.dart';
import 'package:gully_umpire/cv/live/replay_codec.dart';
import 'package:gully_umpire/cv/tracking/contact_window.dart';

/// Reviewer marks are local to this playback and cannot affect the verdict.
/// Only adjacent frames are connected, leaving occlusions as visible gaps.
class ReplayBallTrace extends StatelessWidget {
  const ReplayBallTrace({
    super.key,
    required this.frame,
    required this.points,
    this.suggestions = const {},
    this.pivot,
    this.comparison,
    required this.onMark,
    required this.image,
  });

  final int frame;
  final Map<int, Offset> points;
  final Map<int, Offset> suggestions;
  final int? pivot;
  final ContactWindow? comparison;
  final ValueChanged<Offset>? onMark;
  final Widget image;

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      minScale: 1,
      maxScale: 6,
      child: LayoutBuilder(
        builder: (context, box) {
          return GestureDetector(
            key: const Key('review-picture'),
            behavior: HitTestBehavior.opaque,
            onTapUp: onMark == null
                ? null
                : (tap) {
                    final p = tap.localPosition;
                    if (box.maxWidth <= 0 || box.maxHeight <= 0) return;
                    onMark!(
                      Offset(
                        (p.dx / box.maxWidth).clamp(0.0, 1.0),
                        (p.dy / box.maxHeight).clamp(0.0, 1.0),
                      ),
                    );
                  },
            child: CustomPaint(
              foregroundPainter: _TracePainter(points, frame, suggestions, pivot, comparison),
              child: image,
            ),
          );
        },
      ),
    );
  }
}

class _TracePainter extends CustomPainter {
  const _TracePainter(this.points, this.frame, this.suggestions, this.pivot, this.comparison);
  final Map<int, Offset> points;
  final Map<int, Offset> suggestions;
  final int? pivot;
  final ContactWindow? comparison;
  final int frame;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = const Color(0xFF42FFD1);
    Offset at(Offset point) => Offset(point.dx * size.width, point.dy * size.height);
    final gold = Paint()
      ..color = const Color(0xFFFFD451)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final contact = pivot;
    final fit = comparison;
    if (contact != null && fit != null && (frame - contact).abs() <= 3) {
      final path = points.containsKey(contact) ? points : suggestions;
      final centre = at(path[contact]!);
      final projected = Offset(fit.expected.x * size.width, fit.expected.y * size.height);
      final dashed = Paint()
        ..color = const Color(0xffff6399)
        ..strokeWidth = 2.3;
      for (int i = 0; i < 10; i += 2) {
        canvas.drawLine(
          Offset.lerp(centre, projected, i / 10)!,
          Offset.lerp(centre, projected, (i + 1) / 10)!,
          dashed,
        );
      }
      final observed = Paint()
        ..color = const Color(0xff59baff)
        ..strokeWidth = 2.2;
      for (int i = contact; i < contact + 3; i++) {
        canvas.drawLine(at(path[i]!), at(path[i + 1]!), observed);
      }
      canvas.drawCircle(centre, 9, stroke);
    }
    for (final entry in suggestions.entries) {
      if (entry.key > frame || points.containsKey(entry.key)) continue;
      canvas.drawCircle(at(entry.value), entry.key == frame ? 8 : 2.2, gold);
    }
    for (final mark in points.entries) {
      if (mark.key > frame) continue;
      final point = at(mark.value);
      final before = points[mark.key - 1];
      if (before != null) canvas.drawLine(at(before), point, stroke);
      canvas.drawCircle(point, mark.key == frame ? 6 : 2, stroke);
    }
  }

  @override
  bool shouldRepaint(_TracePainter old) =>
      old.frame != frame ||
      old.points != points ||
      old.suggestions != suggestions ||
      old.pivot != pivot ||
      old.comparison != comparison;
}

/// Average down-pitch speed. The first and last marks must be at measured
/// lines. Pixel displacement alone has no metric scale.
double? traceSpeedKmh(String distanceM, int elapsedMs) {
  final metres = double.tryParse(distanceM.trim().replaceAll(',', '.'));
  if (metres == null || !metres.isFinite || metres <= 0 || metres > 50 || elapsedMs <= 0) {
    return null;
  }
  return 3600 * metres / elapsedMs;
}

class TraceTiming extends StatefulWidget {
  const TraceTiming({super.key, required this.reader, required this.frames});
  final ReplayReader reader;
  final List<int> frames;

  @override
  State<TraceTiming> createState() => _TraceTimingState();
}

class _TraceTimingState extends State<TraceTiming> {
  String _metres = '';

  @override
  Widget build(BuildContext context) {
    final first = widget.frames.first;
    final last = widget.frames.last;
    final time = widget.reader.timestampOf;
    final elapsed = time(last) - time(first);
    final margin = time(first + 1) - time(first) + time(last) - time(last - 1);
    final enough = last - first >= 4 && margin > 0 && elapsed > margin;
    final speed = traceSpeedKmh(_metres, elapsed);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Pictures ${first + 1} to ${last + 1} · $elapsed ms',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (!enough)
              const Text(
                'Mark two visible lines at least four frame intervals apart to estimate speed.',
              )
            else ...[
              const Text(
                'Use the measured distance between the first and last marks. Only use the full pitch length if both marks are at those lines.',
              ),
              const SizedBox(height: 10),
              TextFormField(
                key: ValueKey((first, last)),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Distance between marks',
                  suffixText: 'm',
                  errorText: _metres.isNotEmpty && speed == null
                      ? 'Enter a distance above 0 and up to 50 m'
                      : null,
                ),
                onChanged: (s) => setState(() => _metres = s),
              ),
              if (speed != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Average along pitch ≈ ${speed.round()} km/h',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  'If timing is off by $margin ms, the estimate ranges from '
                  '${traceSpeedKmh(_metres, elapsed + margin)!.floor()} to '
                  '${traceSpeedKmh(_metres, elapsed - margin)!.ceil()} km/h. '
                  'This does not measure speed at release.',
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  @override
  void didUpdateWidget(TraceTiming oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.frames.first != widget.frames.first ||
        oldWidget.frames.last != widget.frames.last) {
      _metres = '';
    }
  }
}
