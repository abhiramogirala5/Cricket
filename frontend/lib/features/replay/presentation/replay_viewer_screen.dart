import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gully_umpire/app/router/routes.dart';
import 'package:gully_umpire/app/theme/app_colors.dart';
import 'package:gully_umpire/app/theme/app_spacing.dart';
import 'package:gully_umpire/core/di/data_providers.dart';
import 'package:gully_umpire/core/widgets/empty_state.dart';
import 'package:gully_umpire/core/widgets/message_banner.dart';
import 'package:gully_umpire/core/widgets/status_chip.dart';
import 'package:gully_umpire/cv/live/replay_codec.dart';
import 'package:gully_umpire/cv/geometry/point2d.dart';
import 'package:gully_umpire/cv/tracking/contact_window.dart';
import 'package:gully_umpire/cv/live/platform/cricket_detector.dart';
import 'package:gully_umpire/cv/tracking/cricket_track.dart';
import 'package:gully_umpire/cv/tracking/guided_track.dart';
import 'package:gully_umpire/cv/live/replay_meta.dart';
import 'package:gully_umpire/data/replays/replay_store.dart';
import 'package:gully_umpire/features/replay/presentation/replay_ball_trace.dart';
import 'package:gully_umpire/features/replay/presentation/replay_overlay_painter.dart';
import 'package:gully_umpire/features/replay/replay_geometry.dart';
import 'package:gully_umpire/features/replay/replay_image.dart';

/// Plays back the pictures the umpire camera recorded for one ball, with the ball path, the
/// batter's waist, shoulder and head lines and the measured height drawn on top.
///
/// The pictures are kept in a compact file on the phone (and, once uploaded, on the server), so a
/// replay opens without a network and shows exactly what the camera measured.
class ReplayViewerScreen extends ConsumerStatefulWidget {
  const ReplayViewerScreen({super.key, required this.replayId}) : bytes = null;

  const ReplayViewerScreen.imported({super.key, required Uint8List this.bytes}) : replayId = '';
  final Uint8List? bytes;

  /// Id of the replay file.
  final String replayId;

  @override
  ConsumerState<ReplayViewerScreen> createState() => _ReplayViewerScreenState();
}

class _ReplayViewerScreenState extends ConsumerState<ReplayViewerScreen> {
  static const Duration _tick = Duration(milliseconds: 30);
  static const List<double> _speeds = <double>[0.25, 0.5, 1];

  ReplayReader? _reader;
  ReplayMeta? _meta;
  String? _problem;
  bool _loading = true;

  ui.Image? _image;
  int _index = 0;
  bool _playing = false;
  double _speed = 0.5;
  double _clockMs = 0;
  bool _decoding = false;
  int? _wantedIndex;
  bool _showLines = true;
  bool _tracing = false;
  bool _scanning = false;
  double _progress = 0;
  int _scanId = 0;
  String? _scanNote;
  Map<int, Offset> _suggestions = const {};
  Map<int, Offset> _livePoints = const {};
  Map<int, Offset>? _guided;

  void _followBetweenMarks() {
    final reader = _reader;
    if (reader == null || _marks.length != 2 || _decoding || _scanning) return;
    _pause();
    final keys = _marks.keys.toList()..sort();
    Point2D at(int i) => Point2D(_marks[i]!.dx, _marks[i]!.dy);
    final Map<int, Point2D> found;
    try {
      found = GuidedTrack.between(reader, keys.first, at(keys.first), keys.last, at(keys.last));
    } on ReplayFormatException {
      setState(() => _scanNote = 'Could not read the pictures between these marks.');
      return;
    }
    setState(() {
      _clearComparison();
      _guided = found.map((i, p) => MapEntry(i, Offset(p.x, p.y)));
    });
    if (found.isNotEmpty) _seek(found.keys.first);
  }

  final _pictureKey = GlobalKey();
  int? _pivot;
  ContactWindow? _comparison;
  String? _comparisonNote;
  void _clearComparison() {
    _pivot = null;
    _comparison = null;
    _comparisonNote = null;
  }

  // Offer a jump only to an observed seven-frame run. Never guess which
  // frame was contact or assemble a run from unrelated sources.
  int? _nearestWindow() {
    if (_marks.length < 7 && _suggestions.length < 7) return null;
    final count = _reader?.frameCount ?? 0;
    int? closest;
    for (int i = 3; i < count - 3; i++) {
      final range = [for (int j = i - 3; j <= i + 3; j++) j];
      final hand = range.every(_marks.containsKey);
      final detected =
          !range.any(_marks.containsKey) &&
          range.every(_suggestions.containsKey) &&
          (!range.any(_livePoints.containsKey) || range.every(_livePoints.containsKey));
      if ((hand || detected) &&
          (closest == null || (i - _index).abs() < (closest - _index).abs())) {
        closest = i;
      }
    }
    return closest;
  }

  void _checkDirection() {
    final reader = _reader;
    if (reader == null || _scanning || _decoding) return;
    _pause();
    final indices = [for (int j = _index - 3; j <= _index + 3; j++) j];
    // Do not splice hand marks with suggestions or cross camera sources.
    final manual = indices.any(_marks.containsKey);
    final source = manual ? _marks : _suggestions;
    final partialLive =
        !manual && indices.any(_livePoints.containsKey) && !indices.every(_livePoints.containsKey);
    if (partialLive || !indices.every(source.containsKey)) {
      setState(() {
        _clearComparison();
        _comparisonNote =
            'Mark seven consecutive pictures by hand, then return to the middle one. Include three before and three after the suspected contact.';
      });
      return;
    }
    final fit = ContactWindow.fit(
      indices.map(reader.timestampOf).toList(),
      [for (final j in indices) Point2D(source[j]!.dx, source[j]!.dy)],
      reader.width,
      reader.height,
    );
    setState(() {
      _pivot = fit == null ? null : _index;
      _comparison = fit;
      final label = manual ? 'Hand marks' : 'Model suggestions';
      _comparisonNote = fit == null
          ? 'Inconclusive. The timing, movement or position of the ball is too uncertain.'
          : '$label · picture ${_index + 1} · ${fit.angle.toStringAsFixed(1)}° turn · ${fit.offsetPx.toStringAsFixed(1)} px sideways. '
                '${fit.changed ? 'A direction change is visible.' : 'No clear break from smooth motion.'} '
                'Dashed pink shows the incoming direction. Blue shows the next three observations. Check for bounce, camera movement and pad contact. This cannot confirm an edge.';
    });
  }

  void _cancelScan() {
    ++_scanId;
    _scanning = false;
  }

  Future<void> _findBall() async {
    final reader = _reader;
    if (reader == null || _disposed || _scanning) return;
    final generation = ++_scanId;
    _pause();
    setState(() {
      _clearComparison();
      _scanning = true;
      _tracing = true;
      _progress = 0;
      // Keep the last completed scan if a rescan is interrupted.
      _guided = null;
    });
    final track = CricketTrack(color: false);
    try {
      for (int i = 0; i < reader.frameCount; i++) {
        final frame = reader.frame(i);
        final box = await CricketDetector.detect(frame, reader.width, reader.height);
        if (_disposed || generation != _scanId) return;
        track.add(reader.timestampOf(i), box, reader.width / reader.height);
        final progress = (i + 1) / reader.frameCount;
        if (progress - _progress >= .01 || i + 1 == reader.frameCount) {
          setState(() => _progress = progress);
        }
      }
      final points = track.points;
      final results = <int, Offset>{};
      for (int i = 0; i < reader.frameCount; i++) {
        final observation = points[reader.timestampOf(i)];
        if (observation != null) results[i] = Offset(observation.x, observation.y);
      }
      setState(() {
        // Prefer positions observed on colour frames.
        results.addAll(_livePoints);
        _suggestions = results;
        _scanNote = results.isEmpty
            ? 'No steady track found. You can still mark the ball by hand.'
            : 'Gold rings show possible ball positions in ${results.length} of ${reader.frameCount} frames. Gaps are left blank. Tap to mark your own points for timing.';
      });
      if (results.isNotEmpty) _seek(results.keys.reduce((a, b) => a < b ? a : b));
    } on Object {
      if (!_disposed && generation == _scanId) {
        setState(() => _scanNote = 'Scan unavailable. Tap the ball to trace it by hand.');
      }
    } finally {
      if (!_disposed && generation == _scanId) setState(() => _scanning = false);
      unawaited(CricketDetector.release());
    }
  }

  Map<int, Offset> _marks = const {};
  final _history = <({int frame, Offset? old})>[];
  Timer? _timer;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelScan();
    _timer?.cancel();
    _image?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    Uint8List? bytes = widget.bytes;
    if (bytes == null) {
      final ReplayStore? store = ref.read(replayStoreProvider);
      try {
        bytes = await store?.read(widget.replayId);
      } on Object {
        bytes = null;
      }
    }
    if (_disposed) {
      return;
    }
    if (bytes == null) {
      setState(() {
        _loading = false;
        _problem = 'This replay is no longer on this phone.';
      });
      return;
    }
    final ReplayReader reader;
    try {
      reader = ReplayReader.parse(bytes);
    } on ReplayFormatException {
      setState(() {
        _loading = false;
        _problem = 'This replay file is damaged and cannot be played.';
      });
      return;
    }
    ReplayMeta? meta;
    final Map<String, Object?>? raw = reader.meta;
    if (raw != null) {
      try {
        meta = ReplayMeta.fromJson(raw);
      } on Object {
        meta = null;
      }
    }
    final saved = raw?['reviewBoxCentersV1'];
    if (saved is List) {
      final points = <int, Offset>{};
      for (final row in saved.take(reader.frameCount)) {
        if (row is! List || row.length != 3 || row[0] is! int || row[1] is! num || row[2] is! num) {
          continue;
        }
        final x = (row[1] as num).toDouble(), y = (row[2] as num).toDouble();
        final t = row[0] as int;
        final index = reader.indexAt(t);
        if (reader.timestampOf(index) == t && x >= 0 && x <= 1 && y >= 0 && y <= 1) {
          points[index] = Offset(x, y);
        }
      }
      if (points.isNotEmpty) {
        _suggestions = _livePoints = points;
        _scanNote =
            'Gold rings show possible ball positions from ${points.length} live camera frames.';
      }
    }
    _reader = reader;
    _meta = meta;
    // Start on the picture where the ball reaches the batter: that is the one the call is about.
    final int? arrival = meta?.arrivalMs;
    _index = arrival == null ? 0 : reader.indexAt(arrival);
    _clockMs = (reader.timestampOf(_index) - reader.timestampOf(0)).toDouble();
    await _showFrame(_index);
    if (_disposed) {
      return;
    }
    setState(() => _loading = false);
  }

  // ---- Playback ----------------------------------------------------------------------------

  Future<void> _showFrame(int index) async {
    final ReplayReader? reader = _reader;
    if (reader == null) {
      return;
    }
    if (_decoding) {
      // Only the newest wish matters while a picture is being prepared.
      _wantedIndex = index;
      return;
    }
    _decoding = true;
    try {
      final Uint8List luma = reader.frame(index);
      final ui.Image image = await lumaToImage(luma, reader.width, reader.height);
      if (_disposed) {
        image.dispose();
        return;
      }
      final ui.Image? old = _image;
      setState(() {
        _image = image;
        _index = index;
      });
      old?.dispose();
    } on Object catch (_) {
      if (!_disposed) {
        setState(() => _problem = 'A picture of this replay could not be read.');
      }
    } finally {
      _decoding = false;
    }
    final int? wanted = _wantedIndex;
    _wantedIndex = null;
    if (!_disposed && wanted != null && wanted != _index) {
      await _showFrame(wanted);
    }
  }

  void _play() {
    final ReplayReader? reader = _reader;
    if (reader == null || reader.frameCount < 2) {
      return;
    }
    if (_index >= reader.frameCount - 1) {
      _clockMs = 0;
      unawaited(_showFrame(0));
    }
    setState(() => _playing = true);
    _timer?.cancel();
    _timer = Timer.periodic(_tick, (_) => _advance());
  }

  void _pause() {
    _timer?.cancel();
    _timer = null;
    if (_playing) {
      setState(() => _playing = false);
    }
  }

  void _advance() {
    final ReplayReader? reader = _reader;
    if (reader == null || _disposed) {
      return;
    }
    final double duration = reader.durationMs.toDouble();
    _clockMs += _tick.inMilliseconds * _speed;
    if (_clockMs >= duration) {
      _clockMs = duration;
      _pause();
    }
    final int index = reader.indexAt(reader.timestampOf(0) + _clockMs.round());
    if (index != _index) {
      unawaited(_showFrame(index));
    }
  }

  void _seek(int index) {
    final ReplayReader? reader = _reader;
    if (reader == null) {
      return;
    }
    final int target = index < 0 ? 0 : (index >= reader.frameCount ? reader.frameCount - 1 : index);
    _pause();
    _clockMs = (reader.timestampOf(target) - reader.timestampOf(0)).toDouble();
    unawaited(_showFrame(target));
  }

  void _seekToTime(int? timestampMs) {
    final ReplayReader? reader = _reader;
    if (reader == null || timestampMs == null) {
      return;
    }
    _seek(reader.indexAt(timestampMs));
  }

  // ---- Building ----------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.bytes == null ? 'Replay' : 'Recorded ball')),
      body: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final ReplayReader? reader = _reader;
    if (_problem != null && (reader == null || _image == null)) {
      return EmptyState(
        icon: Icons.videocam_off_outlined,
        title: 'No replay',
        message: _problem,
        actionLabel: 'Go back',
        onAction: () {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go(Routes.home);
          }
        },
      );
    }
    if (reader == null) {
      return const SizedBox.shrink();
    }
    final ReplayMeta? meta = _meta;
    final int timestampMs = reader.timestampOf(_index);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppSpacing.maxContentWidth),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.screenPadding,
            AppSpacing.sm,
            AppSpacing.screenPadding,
            AppSpacing.xxl,
          ),
          children: <Widget>[
            KeyedSubtree(key: _pictureKey, child: _picture(reader, meta, timestampMs)),
            const SizedBox(height: AppSpacing.sm),
            _traceControls(),
            _scrubber(reader, timestampMs),
            _controls(context, reader, meta),
            const SizedBox(height: AppSpacing.md),
            if (_tracing && _marks.length >= 2) ...[
              TraceTiming(
                reader: reader,
                frames: _marks.keys.toList()..sort(),
                imported: widget.bytes != null,
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            if (widget.bytes != null)
              const MessageBanner(
                kind: BannerKind.info,
                message:
                    'Manual review only. Mark the ball at two known lines to estimate its average speed. Use a normal-speed recording. No pitch calibration or audio is available.',
              )
            else if (_tracing)
              const MessageBanner(
                kind: BannerKind.info,
                message:
                    'Your trace is for visual review only. The saved measurements and score stay unchanged.',
              )
            else if (meta == null)
              const MessageBanner(
                kind: BannerKind.info,
                message:
                    'The pictures play, but the measurements that go with this replay could '
                    'not be read.',
              )
            else
              _Measurements(meta: meta),
            if (_problem != null) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              MessageBanner(kind: BannerKind.warning, message: _problem!),
            ],
          ],
        ),
      ),
    );
  }

  Widget _picture(ReplayReader reader, ReplayMeta? meta, int timestampMs) {
    final ui.Image? image = _image;
    final double aspect = reader.height == 0 ? 3 / 4 : reader.width / reader.height;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 460),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: AspectRatio(
            aspectRatio: aspect,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                const ColoredBox(color: Colors.black),
                if (image != null && _tracing)
                  ReplayBallTrace(
                    frame: _index,
                    points: _marks,
                    suggestions: _suggestions,
                    guided: _guided ?? const {},
                    pivot: _pivot,
                    comparison: _comparison,
                    image: RawImage(image: image, fit: BoxFit.fill),
                    onMark: _playing || _scanning
                        ? null
                        : (position) {
                            if (_decoding || _playing || _disposed) return;
                            setState(() {
                              _clearComparison();
                              _history.add((frame: _index, old: _marks[_index]));
                              _guided = null;
                              _marks = {..._marks, _index: position};
                            });
                            if (_index + 1 < reader.frameCount) _seek(_index + 1);
                          },
                  )
                else if (image != null)
                  RawImage(image: image, fit: BoxFit.fill),
                if (meta != null && !_tracing)
                  CustomPaint(
                    painter: ReplayOverlayPainter(
                      meta: meta,
                      timestampMs: timestampMs,
                      showBodyLines: _showLines,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _traceControls() {
    final marks = _marks.keys.toList()..sort();
    final canFollow =
        marks.length == 2 &&
        marks.last - marks.first >= 2 &&
        marks.last - marks.first <= GuidedTrack.maxIntervals &&
        _reader!.timestampOf(marks.last) - _reader!.timestampOf(marks.first) <=
            GuidedTrack.maxDurationMs;
    final jump = _comparisonNote != null && _pivot == null && !_playing ? _nearestWindow() : null;
    return Column(
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            TextButton.icon(
              icon: Icon(_tracing ? Icons.visibility : Icons.gesture),
              label: Text(
                _tracing
                    ? 'Original replay'
                    : _livePoints.isEmpty
                    ? 'Trace ball'
                    : 'Trace ball · ${_livePoints.length} live points',
              ),
              onPressed: () {
                _pause();
                setState(() {
                  _cancelScan();
                  _tracing = !_tracing;
                });
              },
            ),
            if (CricketDetector.supported)
              TextButton.icon(
                onPressed: _scanning ? () => setState(_cancelScan) : _findBall,
                icon: Icon(_scanning ? Icons.stop_circle_outlined : Icons.radar),
                label: Text(
                  _scanning
                      ? 'Stop scan'
                      : _suggestions.isEmpty
                      ? 'Find ball'
                      : 'Scan again',
                ),
              ),
            if (_tracing && !_scanning) ...[
              if (canFollow)
                TextButton.icon(
                  icon: const Icon(Icons.track_changes),
                  onPressed: _guided == null
                      ? _followBetweenMarks
                      : () => setState(() => _guided = null),
                  label: Text(_guided == null ? 'Track between marks' : 'Clear guided track'),
                ),
              TextButton.icon(
                onPressed: _checkDirection,
                icon: const Icon(Icons.alt_route),
                label: const Text('Check direction here'),
              ),
              if (_pivot != null)
                TextButton(onPressed: () => _seek(_pivot!), child: const Text('Contact frame')),
              if (_suggestions.isNotEmpty)
                TextButton(
                  onPressed: () => _seek(_suggestions.keys.reduce((a, b) => a < b ? a : b)),
                  child: const Text('First detection'),
                ),
              IconButton(
                tooltip: 'Undo mark',
                icon: const Icon(Icons.undo),
                onPressed: _history.isEmpty
                    ? null
                    : () {
                        final edit = _history.removeLast();
                        setState(() {
                          _clearComparison();
                          _guided = null;
                          _marks = {..._marks}..remove(edit.frame);
                          if (edit.old != null) _marks[edit.frame] = edit.old!;
                        });
                        _seek(edit.frame);
                      },
              ),
              TextButton(
                onPressed: _marks.isEmpty
                    ? null
                    : () {
                        _seek(_marks.keys.reduce((a, b) => a < b ? a : b));
                      },
                child: Text('First mark (${_marks.length})'),
              ),
            ],
          ],
        ),
        if (_scanning) ...[
          LinearProgressIndicator(value: _progress),
          Text('Checking frames on this phone · ${(_progress * 100).round()}%'),
        ] else if (_tracing) ...[
          if (_comparisonNote != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    Text(_comparisonNote!),
                    if (jump != null && jump != _index)
                      TextButton(
                        onPressed: () {
                          setState(_clearComparison);
                          _seek(jump);
                          final preview = _pictureKey.currentContext;
                          if (preview != null) {
                            unawaited(
                              Scrollable.ensureVisible(
                                preview,
                                duration: const Duration(milliseconds: 200),
                                curve: Curves.easeOut,
                              ),
                            );
                          }
                        },
                        child: Text('Go to seven visible points · picture ${jump + 1}'),
                      ),
                    TextButton(
                      onPressed: () => setState(_clearComparison),
                      child: const Text('Clear comparison'),
                    ),
                  ],
                ),
              ),
            ),
          if (_scanNote != null) Text(_scanNote!, textAlign: TextAlign.center),
          if (_guided != null)
            Text(
              _guided!.isEmpty
                  ? 'No clear match. Try two closer pictures where the ball is visible.'
                  : 'Blue rings show ${_guided!.length} possible matches. Only your taps count for timing.',
              textAlign: TextAlign.center,
            ),
          Text(
            _playing
                ? 'Pause to mark the ball.'
                : 'Pinch to zoom. Tap the ball to mark and advance. For guided tracking, mark two pictures 2–12 frames apart within half a second. Marks clear when you leave.',
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }

  Widget _scrubber(ReplayReader reader, int timestampMs) {
    final TextTheme text = Theme.of(context).textTheme;
    final int last = reader.frameCount - 1;
    final double seconds = (timestampMs - reader.timestampOf(0)) / 1000;
    return Column(
      children: <Widget>[
        if (last > 0)
          Slider(
            min: 0,
            max: last.toDouble(),
            divisions: last,
            value: _index.clamp(0, last).toDouble(),
            onChanged: (double value) => _seek(value.round()),
          ),
        Text(
          'Picture ${_index + 1} of ${reader.frameCount} · ${seconds.toStringAsFixed(2)} s',
          style: text.bodySmall?.copyWith(color: AppColors.inkMuted),
        ),
      ],
    );
  }

  Widget _controls(BuildContext context, ReplayReader reader, ReplayMeta? meta) {
    return Column(
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            IconButton(
              tooltip: 'One picture back',
              icon: const Icon(Icons.skip_previous),
              onPressed: _index > 0 ? () => _seek(_index - 1) : null,
            ),
            IconButton.filled(
              tooltip: _playing ? 'Pause' : 'Play',
              iconSize: 32,
              icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
              onPressed: _playing ? _pause : _play,
            ),
            IconButton(
              tooltip: 'One picture forward',
              icon: const Icon(Icons.skip_next),
              onPressed: _index < reader.frameCount - 1 ? () => _seek(_index + 1) : null,
            ),
          ],
        ),
        Wrap(
          spacing: AppSpacing.sm,
          alignment: WrapAlignment.center,
          children: <Widget>[
            for (final double speed in _speeds)
              ChoiceChip(
                label: Text(speed == 1 ? 'Normal speed' : '${_speedLabel(speed)} speed'),
                selected: _speed == speed,
                onSelected: (_) => setState(() => _speed = speed),
              ),
          ],
        ),
        if (meta != null && !_tracing)
          Wrap(
            spacing: AppSpacing.sm,
            alignment: WrapAlignment.center,
            children: <Widget>[
              if (meta.bounced == true && meta.bounceMs != null)
                TextButton(
                  onPressed: () => _seekToTime(meta.bounceMs),
                  child: const Text('Go to the bounce'),
                ),
              if (meta.arrivalMs != null)
                TextButton(
                  onPressed: () => _seekToTime(meta.arrivalMs),
                  child: const Text('Go to the batter'),
                ),
              if (meta.contactMs != null)
                TextButton(
                  onPressed: () => _seekToTime(meta.contactMs),
                  child: const Text('Go to possible contact'),
                ),
              TextButton(
                onPressed: () => setState(() => _showLines = !_showLines),
                child: Text(_showLines ? 'Hide the body lines' : 'Show the body lines'),
              ),
            ],
          ),
      ],
    );
  }

  static String _speedLabel(double speed) {
    if (speed == 0.25) {
      return 'Quarter';
    }
    if (speed == 0.5) {
      return 'Half';
    }
    return 'Normal';
  }
}

/// What the camera measured for the ball, in plain words.
class _Measurements extends StatelessWidget {
  const _Measurements({required this.meta});

  final ReplayMeta meta;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final String? height = ballHeightText(meta);
    final double? speed = meta.speedKmph;
    final double? margin = meta.heightUncertaintyM;
    final String marginText = margin == null ? 'about 0.3 m' : metresLabel(margin);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'What the camera measured',
              style: text.titleSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: AppSpacing.sm),
            _row(context, 'Ball height at the batter', height ?? 'Could not be worked out'),
            _row(context, 'Batter’s height used', metresLabel(meta.batterHeightM)),
            _row(context, 'Bounce', bounceText(meta)),
            if (pathChangeText(meta) case final String change)
              _row(context, 'Path near the batter', change),
            if (speed != null) _row(context, 'Speed', 'about ${speed.round()} km/h (rough)'),
            for (final ReplayVerdict verdict in meta.verdicts) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: <Widget>[
                  StatusChip(label: verdict.label),
                  StatusChip(
                    label:
                        '${verdict.result.replaceAll('_', ' ').toLowerCase()} · '
                        '${(verdict.confidence * 100).round()}%',
                    foreground: AppColors.inkMuted,
                    background: AppColors.outline,
                  ),
                ],
              ),
              if (verdict.summary.isNotEmpty) ...<Widget>[
                const SizedBox(height: AppSpacing.xs),
                Text(verdict.summary, style: text.bodyMedium),
              ],
            ],
            for (final String note in meta.notes) ...<Widget>[
              const SizedBox(height: AppSpacing.xs),
              Text(note, style: text.bodySmall?.copyWith(color: AppColors.inkMuted)),
            ],
            const SizedBox(height: AppSpacing.md),
            MessageBanner(
              kind: BannerKind.info,
              title: 'Judge it with your own eyes too',
              message:
                  'The height comes from one camera, so it can be off by $marginText. The '
                  'lines show where the batter’s waist and shoulder were worked out to be. The '
                  'dashed line only shows which way the ball was heading in the picture: one '
                  'camera cannot tell how far away things are, so a line that crosses the stumps '
                  'does not prove the ball would have hit them, and a change of path may be bat, '
                  'pad or glove. Step through the pictures yourself. The umpire makes the final '
                  'call.',
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, String label, String value) {
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            flex: 5,
            child: Text(label, style: text.bodyMedium?.copyWith(color: AppColors.inkMuted)),
          ),
          Expanded(
            flex: 6,
            child: Text(value, style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}
