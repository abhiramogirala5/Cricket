import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gully_umpire/app/theme/app_colors.dart';
import 'package:gully_umpire/app/theme/app_spacing.dart';
import 'package:gully_umpire/core/di/core_providers.dart';
import 'package:gully_umpire/core/di/cv_providers.dart';
import 'package:gully_umpire/core/di/data_providers.dart';
import 'package:gully_umpire/core/di/live_providers.dart';
import 'package:gully_umpire/core/widgets/friendly_error.dart';
import 'package:gully_umpire/core/widgets/message_banner.dart';
import 'package:gully_umpire/core/widgets/status_chip.dart';
import 'package:gully_umpire/cv/device/device_policy.dart';
import 'package:gully_umpire/cv/geometry/point2d.dart';
import 'package:gully_umpire/cv/geometry/polygon.dart';
import 'package:gully_umpire/cv/live/ball_kind.dart';
import 'package:gully_umpire/cv/live/live_analysis.dart';
import 'package:gully_umpire/cv/live/live_session.dart';
import 'package:gully_umpire/cv/live/manual_wicket.dart';
import 'package:gully_umpire/cv/live/pitch_calibration.dart';
import 'package:gully_umpire/cv/live/ground_measurement.dart';
import 'package:gully_umpire/cv/util/length_units.dart';
import 'package:gully_umpire/features/live_camera/presentation/ground_distance_card.dart';
import 'package:gully_umpire/cv/live/umpire_camera_controller.dart';
import 'package:gully_umpire/cv/live/zoom_advice.dart';
import 'package:gully_umpire/cv/pipelines/pipelines.dart';
import 'package:gully_umpire/cv/scene/optical_wicket_tracker.dart';
import 'package:gully_umpire/data/settings/live_settings.dart';
import 'package:gully_umpire/domain/aggregates/match_bundle.dart';
import 'package:gully_umpire/domain/decisions/wicket_family.dart';
import 'package:gully_umpire/features/live_camera/camera_distance.dart';
import 'package:gully_umpire/features/live_camera/live_camera_labels.dart';
import 'package:gully_umpire/features/live_camera/live_inputs_builder.dart';
import 'package:gully_umpire/features/live_camera/presentation/ball_size_picker.dart';
import 'package:gully_umpire/features/live_camera/presentation/camera_distance_field.dart';
import 'package:gully_umpire/features/live_camera/presentation/camera_preview_box.dart';
import 'package:gully_umpire/features/live_camera/presentation/live_overlay_painter.dart';
import 'package:gully_umpire/features/live_camera/presentation/pitch_setup_card.dart';
import 'package:gully_umpire/features/live_camera/stump_handles.dart';
import 'package:gully_umpire/features/umpiring/umpiring_mappers.dart';

/// Marks the wicket on the live camera picture: the umpire drags four corners onto the stumps (or
/// the chair, the pile of bricks, ... that is used as the wicket).
///
/// Optical proposals remain editable. Only the outline saved by the umpire
/// is used during play.
class StumpMarkingView extends ConsumerStatefulWidget {
  const StumpMarkingView({
    super.key,
    required this.bundle,
    required this.onSaved,
    required this.onClose,
    this.onSkip,
  });

  final MatchBundle bundle;

  /// Called after the marked stumps were stored (and the camera released).
  final VoidCallback onSaved;

  /// Called when the person leaves without marking (the camera is released first).
  final VoidCallback onClose;

  /// Lets the person carry on without the assistant. `null` when the page was opened to mark the
  /// stumps again during a match.
  final VoidCallback? onSkip;

  @override
  ConsumerState<StumpMarkingView> createState() => _StumpMarkingViewState();
}

enum _Target { wicket, player, ground }

class _StumpMarkingViewState extends ConsumerState<StumpMarkingView> with WidgetsBindingObserver {
  bool _background = false;
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_saving || _leaving) return;
    if ((state == AppLifecycleState.paused || state == AppLifecycleState.hidden) && !_background) {
      _background = true;
      _proposalTimer?.cancel();
      setState(() {
        _clearGround();
        _estimated = null;
        _placed = false;
        _error = 'Check the wicket again after returning to the camera.';
      });
      _controller.setStartZoom(_controller.zoom);
      unawaited(_controller.stop());
    } else if (state == AppLifecycleState.resumed && _background) {
      _background = false;
      _sendInputs();
      unawaited(_resumePreview());
    }
  }

  Future<void> _resumePreview() async {
    await _controller.start();
    if (mounted && !_background) _startProposals();
  }

  late final UmpireCameraController _controller;
  late List<Point2D> _corners;
  late WicketFamily _family;
  final TextEditingController _distanceText = TextEditingController();
  PitchCalibration? _estimated;
  GroundMark? _mark;
  GroundMark? _bowling;
  bool _editingBowling = false;
  void _resetMarks() {
    _mark = null;
    _bowling = null;
    _editingBowling = false;
  }

  final _lens = TextEditingController();
  final _behind = TextEditingController();
  _Target _target = _Target.wicket;

  void _clearGround() {
    _resetMarks();
    _target = _Target.wicket;
    if (_estimated?.ground == true) _estimated = null;
  }

  bool _byWicket() {
    final mark = _mark;
    if (mark == null || !_placed) return false;
    final bounds = Polygon(_corners).bounds;
    return (mark.point.x - bounds.centerX).abs() * mark.view.aspect < .09 &&
        (mark.point.y - bounds.bottom).abs() < .08;
  }

  void _nudge(int direction) {
    final mark = _editingBowling ? _bowling : _mark;
    if (mark == null) return;
    final y = (mark.point.y + direction / mark.displayHeight).clamp(0.0, 1.0);
    setState(() {
      _estimated = null;
      final moved = GroundMark(Point2D(mark.point.x, y), mark.view, mark.displayHeight);
      if (_editingBowling) {
        _bowling = moved;
      } else {
        _mark = moved;
      }
    });
  }

  void _checkPitch() {
    if (!mounted) return;
    final status = _controller.status;
    final stable = status.steadyView;
    final mark = _mark;
    if (mark != null &&
        (!_controller.isRunning ||
            status.sceneChanged ||
            stable == null ||
            !sameGroundView(mark.view, stable))) {
      setState(() {
        _resetMarks();
        if (_estimated?.ground == true) _estimated = null;
      });
    }
    final pitch = _estimated;
    if (pitch == null || pitch.ground) return;
    final view = status.pitchGuide.view;
    if (!_controller.isRunning ||
        status.sceneChanged ||
        view == null ||
        !pitch.view.matches(view)) {
      setState(() => _estimated = null);
    }
  }

  PitchGuide _guide(LiveSessionStatus status) {
    if (!_placed || wicketCornersProblem(_corners) != null || status.sceneChanged) {
      return const PitchGuide('Mark the wicket in the current view first.');
    }
    if (!status.poseSeen && status.pitchGuide.scale != null) {
      return const PitchGuide('Keep the whole player visible at the batting line.');
    }
    return status.pitchGuide;
  }

  List<({String name, int cm})> get _heights {
    final bundle = widget.bundle;
    final values = <({String name, int cm})>[];
    for (final id in bundle.matchPlayerIds) {
      final cm =
          bundle.matchPlayerById(id)?.declaredHeightCm ?? bundle.playerById(id)?.declaredHeightCm;
      if (cm != null && cm >= 100 && cm <= 230) values.add((name: bundle.playerName(id), cm: cm));
    }
    return values;
  }

  DistanceEntry _distance = DistanceEntry.empty;
  BallKind? _chosenBall;
  BallKind get _ball =>
      _chosenBall ??
      ref.read(matchBallProvider(widget.bundle.match.id)).valueOrNull ??
      BallKind.cricketBall;
  bool _placed = false;
  String? _outlineHint;
  bool _userSelectedFamily = false;
  final Stopwatch _clock = Stopwatch()..start();
  int? _activeCorner;
  bool _draggingShape = false;
  bool _saving = false;
  bool _leaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final WicketTarget? existing = wicketTargetFrom(widget.bundle.activeWicket);
    final List<Point2D>? known = existing?.polygon.vertices;
    _corners = known != null && known.length == 4
        ? List<Point2D>.of(known)
        : defaultWicketCorners();
    _family = existing?.family ?? WicketFamily.traditionalStumps;
    _placed = known != null && known.length == 4;
    _userSelectedFamily = existing != null;
    _controller = UmpireCameraController(
      openCamera: () => ref.read(frameSourceOpenerProvider)(),
      openSession: ref.read(liveSessionOpenerProvider),
      inputs: _inputs(_ball),
      keepAwake: ref.read(keepAwakeProvider),
    );
    _controller.addListener(_checkPitch);
    unawaited(_open());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _proposalTimer?.cancel();
    _controller.removeListener(_checkPitch);
    _controller.dispose();
    _distanceText.dispose();
    _lens.dispose();
    _behind.dispose();
    super.dispose();
  }

  LiveInputs _inputs(BallKind ball) {
    final LiveInputs base = liveInputsFor(
      bundle: widget.bundle,
      strikerId: null,
      policy: ref.read(devicePolicyProvider),
      config: ref.read(appConfigProvider),
      ballKind: ball,
      cameraToBatterFeet: _distance.feet,
    );
    return base.copyWith(wicket: Polygon(_corners), wicketFamily: _family, trackDeliveries: false);
  }

  Future<void> _open() async {
    // Start at the zoom this match was marked at before, so that a second marking sees the same
    // picture as the match will.
    final LiveSettings? settings = ref.read(liveSettingsProvider);
    double? zoom;
    double? feet;
    if (settings != null) {
      try {
        _chosenBall ??= await ref.read(matchBallProvider(widget.bundle.match.id).future);
        if (!mounted) return;
        zoom = await settings.zoomFor(widget.bundle.match.id);
        feet = await settings.distanceFeetFor(widget.bundle.match.id);
      } on Object {
        zoom = null;
        feet = null;
      }
    }
    if (!mounted) {
      return;
    }
    if (_background || _leaving) return;
    if (feet != null && _distanceText.text.isEmpty) {
      _distanceText.text = distanceText(feet);
      setState(() {
        _distance = parseDistanceFeet(_distanceText.text);
      });
    }
    _sendInputs();
    _controller.setStartZoom(zoom);
    await _controller.start();
    _startProposals();
  }

  bool _switchingRate = false;
  Future<void> _changeRate(bool fast) async {
    if (_switchingRate || _saving || _leaving) return;
    _proposalTimer?.cancel();
    final zoom = _controller.zoom;
    setState(() {
      _switchingRate = true;
      _estimated = null;
      _clearGround();
      _placed = false;
    });
    await _controller.stop();
    if (!mounted || _leaving) return;
    if (_background) {
      setState(() => _switchingRate = false);
      return;
    }
    ref.read(fastCameraProvider.notifier).state = fast;
    _controller.setStartZoom(zoom);
    _sendInputs();
    await _controller.start();
    _startProposals();
    if (mounted) setState(() => _switchingRate = false);
  }

  Future<void> _changeZoom(double zoom) async {
    _proposalTimer?.cancel();
    _controller.unlockSpatialAnchor();
    setState(() {
      _clearGround();
      _placed = false;
      _estimated = null;
    });
    await _controller.setZoom(zoom);
    if (mounted) {
      _controller.relearn();
      _startProposals();
    }
  }

  void _distanceChanged(String raw) {
    setState(() {
      _estimated = null;
      _clearGround();
      _distance = parseDistanceFeet(raw);
    });
    _sendInputs();
  }

  Timer? _proposalTimer;
  OpticalWicketResult? _previousProposal;

  void _startProposals() {
    _proposalTimer?.cancel();
    _previousProposal = null;
    if (!mounted || _background || _placed || _leaving || !_controller.isRunning) return;
    // Limit setup work on the UI isolate. Leave manual placement untouched.
    _proposalTimer = Timer.periodic(const Duration(milliseconds: 650), (timer) {
      if (!mounted ||
          _placed ||
          _saving ||
          _leaving ||
          timer.tick > 6 ||
          !_controller.isRunning ||
          _controller.status.sceneChanged) {
        timer.cancel();
        return;
      }
      if (_activeCorner != null ||
          _draggingShape ||
          _switchingRate ||
          _controller.status.framesAnalysed == 0) {
        return;
      }
      _autoDetectWicket(automatic: true);
    });
  }

  void _autoDetectWicket({bool automatic = false}) {
    final LiveSessionStatus status = _controller.status;
    final bool hasPose = status.poseSeen && status.batterGroundPoint != null;
    final double? userDist = _distance.feet;

    // Pass searchCenter: null so OpticalWicketTracker scans the full batter-aligned corridor
    // (including both sides flanking the batter's stance) instead of locking an 8px window on
    // top of the batter's shoes.
    final OpticalWicketResult optical = _controller.detectOrRefineWicket(
      searchCenter: null,
      family: _family,
      targetDistanceFeet: userDist,
      zoom: _controller.zoom,
      isCentroid: false,
      batterGroundPoint: status.batterGroundPoint,
      batterHeightNorm: status.batterHeightNorm,
      inferFamily: !_userSelectedFamily,
    );

    final WicketFamily resolvedFamily = (!_userSelectedFamily && optical.isOpticallyRefined)
        ? optical.family
        : _family;
    if (automatic) {
      final previous = _previousProposal;
      _previousProposal = optical;
      if (!optical.corroborates(previous) || wicketCornersProblem(optical.corners) != null) {
        return;
      }
    }
    _proposalTimer?.cancel();
    _clearGround();
    final List<Point2D> finalCorners;
    if (optical.isOpticallyRefined) {
      finalCorners = optical.corners;
    } else if (hasPose) {
      finalCorners = autoDetectWicketCorners(
        batterGroundPoint: status.batterGroundPoint,
        batterHeightNorm: status.batterHeightNorm,
        candidates: status.candidates,
        family: resolvedFamily,
        targetDistanceFeet: userDist,
        zoom: _controller.zoom,
      );
    } else {
      finalCorners = optical.corners;
    }

    setState(() {
      _family = resolvedFamily;
      _corners = finalCorners;
      _placed = true;
      _error = null;
      _outlineHint = optical.isOpticallyRefined
          ? 'Possible ${resolvedFamily.label}. Check the outline and adjust all four corners.'
          : 'Starting outline only. Drag the corners onto your wicket.';
    });

    _sendInputs();
    _estimated = null;
    _controller.acknowledgeSceneChange();
    _controller.lockSpatialAnchor(finalCorners);
  }

  void _sendInputs() {
    _controller.updateInputs(_inputs(_ball));
  }

  // ---- Dragging ----------------------------------------------------------------------------

  Point2D _normalised(Offset local, Size size) {
    final double x = size.width <= 0 ? 0 : local.dx / size.width;
    final double y = size.height <= 0 ? 0 : local.dy / size.height;
    return Point2D(x, y);
  }

  void _dragStart(DragStartDetails details, Size size) {
    _proposalTimer?.cancel();
    _clearGround();
    _controller.unlockSpatialAnchor();
    final Point2D at = _normalised(details.localPosition, size);
    final int? corner = nearestCorner(_corners, at, maxDistance: 0.16);
    setState(() {
      _activeCorner = corner;
      _draggingShape = corner == null && Polygon(_corners).containsPoint(at);
    });
  }

  void _dragUpdate(DragUpdateDetails details, Size size) {
    final int? corner = _activeCorner;
    if (corner != null) {
      final Point2D at = _normalised(details.localPosition, size);
      setState(() => _corners = movedCorner(_corners, corner, at));
    } else if (_draggingShape && size.width > 0 && size.height > 0) {
      setState(() {
        _corners = shiftedCorners(
          _corners,
          details.delta.dx / size.width,
          details.delta.dy / size.height,
        );
      });
    } else {
      return;
    }
    _placed = true;
    _sendInputs();
  }

  void _dragEnd() {
    setState(() {
      _activeCorner = null;
      _draggingShape = false;
    });
    _estimated = null;
    _controller.acknowledgeSceneChange();
    _controller.lockSpatialAnchor(_corners);
  }

  void _onTapToPlace(TapUpDetails details, Size size) {
    _proposalTimer?.cancel();
    final Point2D at = _normalised(details.localPosition, size);
    if (_target == _Target.player) {
      _controller.chooseBatterAt(at);
      setState(() {
        if (_estimated?.ground != true) _estimated = null;
      });
      return;
    }
    if (_target == _Target.ground) {
      final view = _controller.status.steadyView;
      if (view == null || _controller.status.sceneChanged) return;
      if (((size.width / size.height) / view.aspect - 1).abs() > .02) {
        setState(() => _error = 'Preview and camera frames differ. Enter a measured distance.');
        return;
      }
      setState(() {
        _estimated = null;
        _error = null;
        if (_editingBowling && _mark != null) {
          _bowling = GroundMark(at, view, size.height);
        } else {
          _mark = GroundMark(at, view, size.height);
          _bowling = null;
          _editingBowling = false;
        }
      });
      return;
    }
    _clearGround();
    if (nearestCorner(_corners, at, maxDistance: 0.08) != null) {
      return;
    }
    final LiveSessionStatus status = _controller.status;
    final double? userDist = _distance.feet;

    // Optical computer vision: detect physical vertical edges & boundaries of stumps/chair/bricks!
    final OpticalWicketResult optical = _controller.detectOrRefineWicket(
      searchCenter: at,
      family: _family,
      targetDistanceFeet: userDist,
      zoom: _controller.zoom,
      isCentroid: true,
      batterGroundPoint: status.batterGroundPoint,
      batterHeightNorm: status.batterHeightNorm,
      inferFamily: !_userSelectedFamily,
    );

    final WicketFamily resolvedFamily = (!_userSelectedFamily && optical.isOpticallyRefined)
        ? optical.family
        : _family;

    setState(() {
      _family = resolvedFamily;
      _corners = optical.corners;
      _placed = true;
      _error = null;
      _outlineHint = optical.isOpticallyRefined
          ? 'Possible ${resolvedFamily.label}. Check the outline and adjust all four corners.'
          : 'Starting outline only. Drag the corners onto your wicket.';
    });

    _sendInputs();
    _estimated = null;
    _controller.acknowledgeSceneChange();
    _controller.lockSpatialAnchor(optical.corners);
  }

  // ---- Actions -----------------------------------------------------------------------------

  Future<void> _leave(VoidCallback after) async {
    if (_leaving || _saving) {
      return;
    }
    _leaving = true;
    await _controller.stop();
    if (mounted) {
      after();
    } else {
      _leaving = false;
    }
  }

  Future<void> _confirm() async {
    final selected = _estimated;
    if (selected != null && selected.ground) {
      final now = _controller.status;
      if (!_byWicket() ||
          now.sceneChanged ||
          now.steadyView == null ||
          !sameGroundView(selected.view, now.steadyView!)) {
        setState(() {
          _estimated = null;
          _resetMarks();
          _error = 'The view changed. Tap the batting line again.';
        });
        return;
      }
    }
    final bool ready = _placed && wicketCornersProblem(_corners) == null && _distance.isValid;
    if (_saving || !ready || !_controller.isRunning) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final ball = _ball;
      final measured = _distance.feet;
      final pitch = measured == null ? _estimated : null;
      final SceneScanOutcome outcome = manualWicketOutcome(corners: _corners, family: _family);
      final int fps = _controller.status.fps.round();
      final double zoom = _controller.zoom;
      final ScanRecords records = scanRecordsFrom(
        matchId: widget.bundle.match.id,
        outcome: outcome,
        scanId: ref.read(matchRepositoryProvider).newId(),
        wicketId: ref.read(matchRepositoryProvider).newId(),
        now: ref.read(clockProvider).now(),
        scanDurationMs: _clock.elapsedMilliseconds,
        captureFps: fps > 0 ? fps : ref.read(devicePolicyProvider).cameraFps,
      );
      // Publishing the new wicket can immediately mount the scoring camera.
      await _controller.stop();
      if (!mounted) return;
      await ref
          .read(matchRepositoryProvider)
          .saveScan(matchId: widget.bundle.match.id, scan: records.scan, wicket: records.wicket);
      final LiveSettings? settings = ref.read(liveSettingsProvider);
      await settings?.setBallFor(widget.bundle.match.id, ball);
      await settings?.setZoomFor(widget.bundle.match.id, zoom);
      await settings?.setDistanceFeetFor(widget.bundle.match.id, measured);
      if (mounted) {
        final wicket = records.wicket;
        if (wicket != null) ref.read(pitchCalibrationProvider(wicket.id).notifier).state = pitch;
        // The scoring page reads the distance again.
        ref.invalidate(matchBallProvider(widget.bundle.match.id));
        ref.invalidate(cameraDistanceFeetProvider(widget.bundle.match.id));
      }
      if (!mounted) {
        return;
      }
      widget.onSaved();
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _saving = false;
        _error = friendlyError(error);
      });
      if (!_background) await _open();
    }
  }

  // ---- Building ----------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final BallKind ball =
        _chosenBall ??
        ref.watch(matchBallProvider(widget.bundle.match.id)).valueOrNull ??
        BallKind.cricketBall;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) {
          unawaited(_leave(widget.onClose));
        }
      },
      child: ListenableBuilder(
        listenable: _controller,
        builder: (BuildContext context, Widget? _) => _content(context, ball),
      ),
    );
  }

  Widget _content(BuildContext context, BallKind ball) {
    final TextTheme text = Theme.of(context).textTheme;
    final bool running = _controller.isRunning;
    final LiveSessionStatus status = _controller.status;
    if (status.isSpatialAnchorLocked &&
        status.lockedWicketCorners != null &&
        !_draggingShape &&
        _activeCorner == null) {
      _corners = status.lockedWicketCorners!;
    }
    final String? problem = wicketCornersProblem(_corners);
    final VoidCallback? skip = widget.onSkip;
    return Column(
      children: <Widget>[
        Expanded(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: AppSpacing.maxContentWidth),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screenPadding,
                  AppSpacing.sm,
                  AppSpacing.screenPadding,
                  AppSpacing.lg,
                ),
                children: <Widget>[
                  Text(
                    'Mark your wicket',
                    style: text.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Face the batter from just behind the bowling line, clear of play. Set zoom and hold steady. Check the suggested outline or tap the wicket. Drag all four corners around the target.',
                    style: text.bodySmall?.copyWith(color: AppColors.inkMuted),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  ..._cameraArea(context, status),
                  if (running && _placed && _outlineHint != null)
                    Text(_outlineHint!, style: text.bodySmall),
                  if (running) ...<Widget>[
                    const SizedBox(height: AppSpacing.sm),
                    if ({
                      DeviceProfile.mid,
                      DeviceProfile.high,
                    }.contains(ref.read(deviceProfileProvider)))
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Fast camera · up to 60 fps'),
                        subtitle: Text(
                          [
                            if (status.fps > 0) '${status.fps.round()} fps analysed.',
                            'For short pitches. Changing this restarts the camera. Check the wicket again.',
                          ].join(' '),
                        ),
                        value: ref.read(fastCameraProvider),
                        onChanged: !running || _switchingRate || _saving
                            ? null
                            : (value) => unawaited(_changeRate(value)),
                      ),
                    _zoomControls(context),
                    const SizedBox(height: AppSpacing.sm),
                    _framing(status),
                    const SizedBox(height: AppSpacing.md),
                    Text('What is the wicket?', style: text.titleSmall),
                    const SizedBox(height: AppSpacing.xs),
                    Wrap(
                      spacing: AppSpacing.sm,
                      children: <Widget>[
                        for (final WicketFamily family in WicketFamily.values)
                          ChoiceChip(
                            label: Text(family.label),
                            selected: _family == family,
                            onSelected: (_) {
                              setState(() {
                                _estimated = null;
                                _clearGround();
                                _family = family;
                                _userSelectedFamily = true;
                              });
                              _sendInputs();
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),
                    BallSizePicker(
                      ball: ball,
                      onChanged: (value) {
                        setState(() => _chosenBall = value);
                        _sendInputs();
                      },
                    ),
                    const SizedBox(height: AppSpacing.md),
                    if (_target == _Target.ground || _estimated?.ground == true)
                      Text(
                        _estimated?.ground == true
                            ? 'Ground distance selected.'
                            : 'Use the ground controls above or choose Wicket for player-based setup.',
                      )
                    else if (_distanceText.text.trim().isEmpty)
                      PitchSetupCard(
                        guide: _guide(status),
                        heights: _heights,
                        accepted: _estimated,
                        onChanged: (pitch) => setState(() => _estimated = pitch),
                      )
                    else
                      const Text(
                        'Measured distance takes priority. Clear it to estimate pitch length.',
                      ),
                    const SizedBox(height: AppSpacing.md),
                    if (_distance.feet != null &&
                        _guide(status).heightAt(feetToMetres(_distance.feet!)) != null)
                      Text(
                        'Standing height ≈ ${_guide(status).heightAt(feetToMetres(_distance.feet!))} cm at your measured line. Verify with the player.',
                      ),
                    CameraDistanceField(
                      estimateSelected: _estimated != null,
                      controller: _distanceText,
                      entry: _distance,
                      onChanged: _distanceChanged,
                    ),
                  ],
                  if (problem != null && running) ...<Widget>[
                    const SizedBox(height: AppSpacing.md),
                    MessageBanner(kind: BannerKind.warning, message: problem),
                  ],
                  if (_error != null) ...<Widget>[
                    const SizedBox(height: AppSpacing.md),
                    MessageBanner(kind: BannerKind.error, message: _error!),
                  ],
                ],
              ),
            ),
          ),
        ),
        Material(
          color: AppColors.surface,
          surfaceTintColor: Colors.transparent,
          elevation: 8,
          child: SafeArea(
            top: false,
            child: Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: AppSpacing.maxContentWidth),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.sm,
                    AppSpacing.md,
                    AppSpacing.sm,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinedButton.icon(
                              icon: const Icon(Icons.auto_awesome, size: 18),
                              onPressed: running && !_saving ? _autoDetectWicket : null,
                              label: const Text('Find wicket'),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: FilledButton(
                              onPressed:
                                  running &&
                                      _placed &&
                                      problem == null &&
                                      _distance.isValid &&
                                      !_saving
                                  ? () => unawaited(_confirm())
                                  : null,
                              child: _saving
                                  ? const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Text('Confirm outline'),
                            ),
                          ),
                        ],
                      ),
                      if (skip != null)
                        Center(
                          child: TextButton(
                            onPressed: _saving ? null : () => unawaited(_leave(skip)),
                            child: const Text('Skip, I will score by hand'),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _cameraArea(BuildContext context, LiveSessionStatus status) {
    switch (_controller.phase) {
      case CameraPhase.idle:
      case CameraPhase.starting:
        return const <Widget>[
          Row(
            children: <Widget>[
              SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
              SizedBox(width: AppSpacing.md),
              Expanded(child: Text('Starting the camera…')),
            ],
          ),
        ];
      case CameraPhase.failed:
        return <Widget>[
          MessageBanner(
            kind: BannerKind.error,
            title: 'The camera is not working',
            message: _controller.error ?? 'The camera could not be started.',
            actionLabel: 'Try again',
            onAction: () => unawaited(_open()),
          ),
        ];
      case CameraPhase.running:
        final bool ready = _placed && wicketCornersProblem(_corners) == null;
        return <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: StatusChip(
                    label: ready ? 'Check all four corners' : 'Tap or drag to place the wicket',
                    foreground: ready ? AppColors.pitchGreenDark : AppColors.creaseAmberInk,
                    background: ready ? AppColors.grassTint : AppColors.creaseAmberTint,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _saving
                    ? null
                    : () {
                        _proposalTimer?.cancel();
                        _controller.unlockSpatialAnchor();
                        setState(() {
                          _corners = defaultWicketCorners();
                          _estimated = null;
                          _clearGround();
                          _placed = false;
                        });
                      },
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Reset corners'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          if (ready) ...[
            Wrap(
              spacing: 6,
              children: [
                for (final value in _Target.values)
                  if (value != _Target.ground || _distanceText.text.trim().isEmpty)
                    ChoiceChip(
                      label: Text(switch (value) {
                        _Target.wicket => 'Wicket',
                        _Target.player => 'Batter',
                        _Target.ground => 'Ground point',
                      }),
                      selected: _target == value,
                      onSelected: (_) => setState(() {
                        _target = value;
                        if (value == _Target.ground && _estimated?.ground != true) {
                          _estimated = null;
                        }
                      }),
                    ),
              ],
            ),
            if (_target == _Target.player || status.chooseBatter)
              Text(
                _target == _Target.player
                    ? 'Tap the striker’s chest. Check the blue guide.'
                    : 'Choose Batter and tap the striker to resume tracking.',
              ),
            if (status.singlePose)
              const Text('Single-player mode. Keep other players clear of the wicket.'),
          ],
          CameraPreviewBox(
            source: _controller.source,
            maxHeight: _target == _Target.ground ? 420 : 280,
            currentZoom: _controller.zoom,
            onZoomSelected: _changeZoom,
            overlay: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final Size size = constraints.biggest;
                return Stack(
                  children: <Widget>[
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (TapUpDetails details) => _onTapToPlace(details, size),
                      onPanStart: _target != _Target.wicket
                          ? null
                          : (DragStartDetails details) => _dragStart(details, size),
                      onPanUpdate: _target != _Target.wicket
                          ? null
                          : (DragUpdateDetails details) => _dragUpdate(details, size),
                      onPanEnd: _target != _Target.wicket ? null : (_) => _dragEnd(),
                      onPanCancel: _target != _Target.wicket ? null : _dragEnd,
                      child: CustomPaint(
                        size: size,
                        painter: LiveOverlayPainter(
                          corners: _corners,
                          activeCorner: _activeCorner,
                          stance: status.poseSeen ? status.batterGroundPoint : null,
                          heightNorm: status.batterHeightNorm,
                        ),
                      ),
                    ),
                    if (_target == _Target.ground && _bowling != null)
                      Positioned(
                        left: size.width * _bowling!.point.x - 12,
                        top: size.height * _bowling!.point.y - 12,
                        child: const IgnorePointer(
                          child: Icon(Icons.gps_fixed, size: 24, color: Colors.cyanAccent),
                        ),
                      ),
                    if (_target == _Target.ground && _mark != null)
                      Positioned(
                        left: size.width * _mark!.point.x - 12,
                        top: size.height * _mark!.point.y - 12,
                        child: const IgnorePointer(
                          child: Icon(Icons.gps_fixed, size: 24, color: Colors.yellowAccent),
                        ),
                      ),
                    if (status.isSpatialAnchorLocked && status.trackingConfidence >= 0.5)
                      Positioned(
                        top: 10,
                        left: 10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.greenAccent, width: 1.2),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(Icons.lock, size: 12, color: Colors.greenAccent),
                              SizedBox(width: 4),
                              Text(
                                'Tracking outline',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          if (_target == _Target.ground)
            GroundDistanceCard(
              mark: _mark,
              bowling: _bowling,
              editingBowling: _editingBowling,
              onSelectPoint: (value) => setState(() {
                _estimated = null;
                _editingBowling = value;
                if (!value) _bowling = null;
              }),
              steady: status.steadyView != null && !status.sceneChanged,
              guide: _guide(status),
              nearWicket: _byWicket(),
              lens: _lens,
              behind: _behind,
              selected: _estimated,
              onChange: (p) => setState(() => _estimated = p),
              onNudge: _nudge,
            ),
        ];
    }
  }

  Widget _zoomControls(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final double min = _controller.minZoom;
    final double max = _controller.maxZoom;
    if (max - min < 0.05) {
      return Text(
        'This camera cannot zoom. Move closer or further away to fit the batter.',
        style: text.bodySmall?.copyWith(color: AppColors.inkMuted),
      );
    }
    final double value = _controller.zoom.clamp(min, max).toDouble();
    return Row(
      children: <Widget>[
        const Icon(Icons.zoom_in, color: AppColors.inkMuted),
        Expanded(
          child: Slider(
            min: min,
            max: max,
            value: value,
            label: '${value.toStringAsFixed(1)}x',
            onChanged: (double next) => unawaited(_changeZoom(next)),
          ),
        ),
        SizedBox(width: 44, child: Text('${value.toStringAsFixed(1)}x', style: text.bodySmall)),
      ],
    );
  }

  Widget _framing(LiveSessionStatus status) {
    final ZoomAdvice advice = status.zoom;
    return MessageBanner(
      kind: bannerKindFor(advice.level),
      title: advice.level == FramingLevel.unknown ? 'Waiting for the batter' : null,
      message: advice.message,
    );
  }
}
