import 'dart:async';
import 'dart:typed_data';

import 'package:gully_umpire/cv/contracts/audio_analyzer.dart';
import 'package:gully_umpire/cv/contracts/audio_impulse.dart';
import 'package:gully_umpire/cv/contracts/pose.dart';
import 'package:gully_umpire/cv/geometry/point2d.dart';
import 'package:gully_umpire/cv/geometry/polygon.dart';
import 'package:gully_umpire/cv/audio/acoustic_impulse_detector.dart';
import 'package:gully_umpire/cv/live/batter_pose_estimator.dart';
import 'package:gully_umpire/cv/live/live_analysis.dart';
import 'package:gully_umpire/cv/live/live_tracker.dart';
import 'package:gully_umpire/cv/live/pitch_calibration.dart';
import 'package:gully_umpire/cv/live/ground_measurement.dart';
import 'package:gully_umpire/cv/live/pose_buffer.dart';
import 'package:gully_umpire/cv/live/platform/cricket_detector.dart';
import 'package:gully_umpire/cv/live/vision_protocol.dart';
import 'package:gully_umpire/cv/live/vision_worker.dart';
import 'package:gully_umpire/cv/live/zoom_advice.dart';
import 'package:gully_umpire/cv/pipelines/ball_observation.dart';
import 'package:gully_umpire/cv/pipelines/pose_sample.dart';
import 'package:gully_umpire/cv/scene/optical_wicket_tracker.dart';
import 'package:gully_umpire/cv/vision/luma_frame.dart';
import 'package:gully_umpire/domain/decisions/wicket_family.dart';
import 'package:gully_umpire/features/live_camera/camera_distance.dart';

/// What the live camera is doing right now (for the overlay and the status line).
final class LiveSessionStatus {
  const LiveSessionStatus({
    this.watch = LiveWatchState.learning,
    this.fps = 0,
    this.latencyMs = 0,
    this.framesAnalysed = 0,
    this.framesDropped = 0,
    this.modelTrail = const [],
    this.modelFrames,
    this.pictureWidth = 0,
    this.pictureHeight = 0,
    this.candidates = const <BallObservation>[],
    this.trail = const <BallObservation>[],
    this.pitchGuide = const PitchGuide('Waiting for the camera…'),
    this.pitchMoved = false,
    this.steadyView,
    this.poseSeen = false,
    this.chooseBatter = false,
    this.singlePose = false,
    this.audioReady = false,
    this.zoom = const ZoomAdvice(level: FramingLevel.unknown, message: 'Waiting for the camera.'),
    this.sceneChanged = false,
    this.problem,
    this.deliveries = 0,
    this.batterHeightM,
    this.batterGroundPoint,
    this.batterHeightNorm,
    this.lockedWicketCorners,
    this.isSpatialAnchorLocked = false,
    this.trackingConfidence = 0.0,
  });

  final LiveWatchState watch;

  /// Pictures per second the camera really delivers.
  final double fps;

  /// Average time from handing a picture over to having its report (ms).
  final double latencyMs;

  final int framesAnalysed;
  final int framesDropped;
  final List<BallObservation> modelTrail;
  final int? modelFrames;

  /// Size of the analysed pictures (for placing the overlay).
  final int pictureWidth;
  final int pictureHeight;

  /// Ball-like patches in the latest picture.
  final List<BallObservation> candidates;

  /// The most promising ball path so far.
  final List<BallObservation> trail;

  /// The batter was measured within the last moments.
  final bool poseSeen;
  final bool chooseBatter;
  final bool singlePose;
  final bool audioReady;
  final PitchGuide pitchGuide;
  final PitchView? steadyView;
  final bool pitchMoved;

  /// Whether the camera is close enough to the batter.
  final ZoomAdvice zoom;

  /// The picture changed so much that the scene had to be learned again: the phone may have been
  /// moved, so the marked stumps may no longer be where they were.
  final bool sceneChanged;

  /// Something went wrong that the person should know about.
  final String? problem;

  /// Deliveries followed since the session started.
  final int deliveries;

  /// Real standing height of the detected batter (metres), estimated from perspective or profile.
  final double? batterHeightM;

  /// Normalized position of the batter's stance at the crease (groundY at feet, centerX at hips).
  final Point2D? batterGroundPoint;

  /// Apparent height of the batter in the picture (normalized).
  final double? batterHeightNorm;

  /// When camera ego-motion tracking (spatial anchor) is active, these are the
  /// dynamically transformed wicket corners locked onto the real-world physical object.
  final List<Point2D>? lockedWicketCorners;

  /// Whether the marked wicket is spatially anchored to track camera motion.
  final bool isSpatialAnchorLocked;

  /// Optical tracking confidence (0.0 to 1.0).
  final double trackingConfidence;

  /// The tracker is ready to see a delivery.
  bool get isWatching => watch == LiveWatchState.watching || watch == LiveWatchState.tracking;

  LiveSessionStatus copyWith({
    LiveWatchState? watch,
    double? fps,
    double? latencyMs,
    int? framesAnalysed,
    int? framesDropped,
    List<BallObservation>? modelTrail,
    int? modelFrames,
    int? pictureWidth,
    int? pictureHeight,
    List<BallObservation>? candidates,
    List<BallObservation>? trail,
    bool? pitchMoved,
    PitchView? steadyView,
    bool clearView = false,
    PitchGuide? pitchGuide,
    bool? poseSeen,
    bool? chooseBatter,
    bool? singlePose,
    bool? audioReady,
    ZoomAdvice? zoom,
    bool? sceneChanged,
    String? problem,
    bool clearProblem = false,
    int? deliveries,
    double? batterHeightM,
    Point2D? batterGroundPoint,
    double? batterHeightNorm,
    bool clearBatterPose = false,
    List<Point2D>? lockedWicketCorners,
    bool clearLockedWicketCorners = false,
    bool? isSpatialAnchorLocked,
    double? trackingConfidence,
  }) {
    return LiveSessionStatus(
      watch: watch ?? this.watch,
      fps: fps ?? this.fps,
      latencyMs: latencyMs ?? this.latencyMs,
      framesAnalysed: framesAnalysed ?? this.framesAnalysed,
      framesDropped: framesDropped ?? this.framesDropped,
      modelFrames: modelFrames ?? this.modelFrames,
      modelTrail: modelTrail ?? this.modelTrail,
      pictureWidth: pictureWidth ?? this.pictureWidth,
      pictureHeight: pictureHeight ?? this.pictureHeight,
      candidates: candidates ?? this.candidates,
      trail: trail ?? this.trail,
      pitchMoved: pitchMoved ?? this.pitchMoved,
      steadyView: clearView ? null : steadyView ?? this.steadyView,
      pitchGuide: pitchGuide ?? this.pitchGuide,
      poseSeen: poseSeen ?? this.poseSeen,
      chooseBatter: chooseBatter ?? this.chooseBatter,
      singlePose: singlePose ?? this.singlePose,
      audioReady: audioReady ?? this.audioReady,
      zoom: zoom ?? this.zoom,
      sceneChanged: sceneChanged ?? this.sceneChanged,
      problem: clearProblem ? null : (problem ?? this.problem),
      deliveries: deliveries ?? this.deliveries,
      batterHeightM: clearBatterPose ? null : batterHeightM ?? this.batterHeightM,
      batterGroundPoint: clearBatterPose ? null : (batterGroundPoint ?? this.batterGroundPoint),
      batterHeightNorm: clearBatterPose ? null : (batterHeightNorm ?? this.batterHeightNorm),
      lockedWicketCorners: clearLockedWicketCorners
          ? null
          : (lockedWicketCorners ?? this.lockedWicketCorners),
      isSpatialAnchorLocked: isSpatialAnchorLocked ?? this.isSpatialAnchorLocked,
      trackingConfidence: trackingConfidence ?? this.trackingConfidence,
    );
  }
}

/// What the camera controller needs from a live session (so tests can stand in for the real one).
abstract interface class LiveSessionPort {
  void requestRecentFrames();

  /// Status updates for the overlay.
  Stream<LiveSessionStatus> get status;

  /// One result per delivery that was followed.
  Stream<LiveDeliveryResult> get results;

  LiveSessionStatus get current;

  LiveInputs get inputs;

  /// Replaces the match facts (the batter changed, the wicket was marked again, ...).
  void updateInputs(LiveInputs inputs);

  /// Handles one camera picture.
  void onFrame(RawCameraFrame frame);

  /// Runs optical computer vision to detect physical stumps or alternate wickets in the camera frame.
  OpticalWicketResult detectOrRefineWicket({
    Point2D? searchCenter,
    WicketFamily family = WicketFamily.traditionalStumps,
    double? targetDistanceFeet,
    double zoom = 1.0,
    bool isCentroid = false,
    Point2D? batterGroundPoint,
    double? batterHeightNorm,
    bool inferFamily = false,
  });

  /// Locks the spatial anchor onto the specified wicket corners to track camera motion.
  void lockSpatialAnchor(List<Point2D> corners);

  /// Unlocks the spatial anchor (e.g. while user is dragging corners).
  void unlockSpatialAnchor();

  /// Makes the tracker learn the scene again.
  void relearn();

  /// The person has checked the stumps after a scene change.
  void acknowledgeSceneChange();

  Future<void> dispose();
}

/// The live umpire camera: pictures in, deliveries and suggestions out.
///
/// It owns the background [VisionWorker] (which finds and follows the ball), measures the batter's
/// pose on the main isolate, and interprets every finished delivery with the same rules the rest
/// of the app uses. The camera itself is not part of this class: whoever owns the camera calls
/// [onFrame] for every picture.
final class LiveVisionSession implements LiveSessionPort {
  LiveVisionSession({
    required VisionWorker worker,
    required BatterPoseEstimator poseEstimator,
    required LiveInputs inputs,
    AudioAnalyzer? audioAnalyzer,
    this.detector,
    this.onCameraReady,
    Future<void> Function()? onDispose,
    this.uiIntervalMs = 66,
    this.poseIntervalMs = 200,
  }) : _worker = worker,
       _pose = poseEstimator,
       _audio = audioAnalyzer,
       _onDispose = onDispose,
       _inputs = inputs {
    _reportSub = _worker.reports.listen(_onReport);
    _captureSub = _worker.captures.listen((DecodedCapture c) => unawaited(_onCapture(c)));
    _errorSub = _worker.errors.listen(_onWorkerError);
    _worker.setTrackingEnabled(_inputs.trackDeliveries);
  }

  /// Fewest milliseconds between two status updates.
  final int uiIntervalMs;

  /// Fewest milliseconds between two pose measurements.
  final int poseIntervalMs;

  final VisionWorker _worker;
  final LiveCricketDetector? detector;
  final Future<void> Function(LiveVisionSession)? onCameraReady;
  bool _cameraReady = false;
  final BatterPoseEstimator _pose;
  final AudioAnalyzer? _audio;
  final Future<void> Function()? _onDispose;
  // Count actual processed frames. A 60 fps camera request may be negotiated
  // down to 30, and nominal clock periods include dropped frames.
  int? _rateStart;
  int _rateFrames = 0;
  double _processedRate = 0;

  double? get acousticDistanceM {
    if (_status.sceneChanged ||
        (_status.isSpatialAnchorLocked && _status.trackingConfidence < 0.5)) {
      return null;
    }
    if (_inputs.cameraToBatterM != null) return _inputs.cameraToBatterM;
    final pitch = _inputs.pitchCalibration;
    final view = _currentView;
    if (pitch == null ||
        view == null ||
        _pitchMoved ||
        !pitch.view.matches(view) ||
        (pitch.ground && _steady == null)) {
      return null;
    }
    return pitch.cameraM;
  }

  final PitchSampler _pitchSampler = PitchSampler();
  final _views = GroundViewSampler();
  PitchView? _steady;
  PitchView? _currentView;
  bool _pitchMoved = false;
  final PoseBuffer _poses = PoseBuffer();
  final OpticalWicketTracker _opticalTracker = OpticalWicketTracker();
  LumaFrame? _latestLumaFrame;
  Uint8List? _lumaScratch;
  final StreamController<LiveSessionStatus> _statusController =
      StreamController<LiveSessionStatus>.broadcast();
  final StreamController<LiveDeliveryResult> _resultController =
      StreamController<LiveDeliveryResult>.broadcast();
  late final StreamSubscription<DecodedReport> _reportSub;
  late final StreamSubscription<DecodedCapture> _captureSub;
  late final StreamSubscription<String> _errorSub;

  LiveInputs _inputs;
  LiveSessionStatus _status = const LiveSessionStatus();
  bool _disposed = false;
  bool _poseBusy = false;
  int _calibration = 0;

  void chooseBatterAt(Point2D point) {
    if (_disposed) return;
    _clearPose();
    _pose.reset(tap: point);
    _emit(force: true);
  }

  void _clearPose() {
    _pose.reset();
    _calibration++;
    _poses.clear();
    _pitchSampler.reset();
    _lastPoseOkMs = -1000000;
    _status = _status.copyWith(
      poseSeen: false,
      chooseBatter: false,
      clearBatterPose: true,
      pitchGuide: const PitchGuide('Waiting for a steady view…'),
    );
  }

  bool _everWatching = false;
  int _lastPoseMs = -1000000;
  int _lastPoseOkMs = -1000000;
  int _lastFrameMs = 0;
  int _lastOpticalFrameMs = 0;
  int _lastEmitMs = -1000000;
  int _reportsSinceProblem = 0;
  Future<void> _analysisQueue = Future<void>.value();

  /// Status updates (at most one every [uiIntervalMs], and at once when the state changes).
  @override
  Stream<LiveSessionStatus> get status => _statusController.stream;

  /// One result per delivery that was followed.
  @override
  Stream<LiveDeliveryResult> get results => _resultController.stream;

  @override
  LiveSessionStatus get current => _status;

  @override
  LiveInputs get inputs => _inputs;

  /// Latest camera clock timestamp seen by this session (used to align audio chunks).
  final Stopwatch _sinceFrame = Stopwatch();
  int get currentTimestampMs => _lastFrameMs + _sinceFrame.elapsedMilliseconds;

  /// Replaces the match facts (the batter changed, the wicket was marked again, ...).
  @override
  void updateInputs(LiveInputs inputs) {
    if (_inputs.trackDeliveries != inputs.trackDeliveries) _resetModel();
    if (_inputs.trackDeliveries && !inputs.trackDeliveries) {
      _calibration++;
    }
    // Diameter only affects the later distance fit. A size correction during
    // capture must preserve the existing image track and batter samples.
    if (_inputs.strikerId != inputs.strikerId ||
        _inputs.batsmanHeightM != inputs.batsmanHeightM ||
        _inputs.hasDeclaredHeight != inputs.hasDeclaredHeight ||
        _inputs.battingHand != inputs.battingHand ||
        _inputs.wicketFamily != inputs.wicketFamily ||
        _inputs.wicket != inputs.wicket) {
      _calibration++;
      _clearPose();
      _resetModel();
      _worker.setTrackingEnabled(false);
      if (_inputs.wicket != inputs.wicket && _opticalTracker.isAnchorLocked) {
        unlockSpatialAnchor();
      }
    }
    if (_inputs.pitchCalibration != inputs.pitchCalibration) _pitchMoved = false;
    _inputs = inputs;
    _worker.setTrackingEnabled(inputs.trackDeliveries);
  }

  /// Handles one camera picture. Cheap: it hands the brightness plane to the worker and, every
  /// [poseIntervalMs], starts a pose measurement.
  @override
  void onFrame(RawCameraFrame frame) {
    if (_disposed) {
      return;
    }
    _lastFrameMs = frame.timestampMs;
    _currentView = frame.pitchView;
    _steady = _views.add(frame.timestampMs, frame.pitchView);
    final pitch = _inputs.pitchCalibration;
    if (pitch != null &&
        _currentView != null &&
        (!pitch.view.matches(_currentView!) ||
            (pitch.ground && !sameGroundView(pitch.view, _currentView!)))) {
      _pitchMoved = true;
    }
    _sinceFrame
      ..reset()
      ..start();
    if (!_cameraReady && _inputs.strikerId != null && _inputs.rules.edgeReviewEnabled) {
      _cameraReady = true;
      final startAudio = onCameraReady;
      if (startAudio != null) unawaited(startAudio(this));
    }
    final accepted = _worker.offerFrame(
      yPlane: frame.yPlane,
      width: frame.width,
      height: frame.height,
      rowStride: frame.rowStride,
      rotationDegrees: frame.rotationDegrees,
      timestampMs: frame.timestampMs,
    );
    // A dropped picture cannot be compared with a motion observation or
    // retained in a replay. Save the inference slot for the next usable one.
    if (accepted && _inputs.trackDeliveries && !_status.sceneChanged && detector != null) {
      unawaited(detector!.offer(frame));
    }
    _maybeMeasurePose(frame);
    _processOpticalTracking(frame);
  }

  void _processOpticalTracking(RawCameraFrame frame) {
    final bool isLocked = _opticalTracker.isAnchorLocked;
    // Throttle UI-thread Luma conversion: 10 Hz (100 ms) when tracking camera motion,
    // 3 Hz (330 ms) when idle/waiting for tap-to-detect so the main isolate stays responsive.
    final int minIntervalMs = isLocked ? 100 : 330;
    if (frame.timestampMs - _lastOpticalFrameMs < minIntervalMs) {
      return;
    }
    _lastOpticalFrameMs = frame.timestampMs;

    final LumaSize size = LumaConverter.outputSize(
      srcWidth: frame.width,
      srcHeight: frame.height,
      rotationDegrees: frame.rotationDegrees,
      targetLongSide: 320,
    );
    final int needed = size.width * size.height;
    if (_lumaScratch == null || _lumaScratch!.length != needed) {
      _lumaScratch = Uint8List(needed);
    }
    try {
      LumaConverter.convert(
        source: frame.yPlane,
        srcWidth: frame.width,
        srcHeight: frame.height,
        rowStride: frame.rowStride,
        rotationDegrees: frame.rotationDegrees,
        size: size,
        out: _lumaScratch!,
      );
      _latestLumaFrame = LumaFrame(
        width: size.width,
        height: size.height,
        timestampMs: frame.timestampMs,
        pixels: _lumaScratch!,
      );
      if (!_opticalTracker.isAnchorLocked &&
          _inputs.trackDeliveries &&
          _inputs.wicket != null &&
          _inputs.wicket!.isValid &&
          _inputs.wicket!.vertices.length >= 4) {
        _opticalTracker.lockAnchor(_inputs.wicket!.vertices, _latestLumaFrame!);
      }
      if (_opticalTracker.isAnchorLocked) {
        final AnchorTrackingResult result = _opticalTracker.updateAnchor(_latestLumaFrame!);
        // A stationary outline may have lost its reference patches.
        if (result.hasMoved ||
            !_status.isSpatialAnchorLocked ||
            result.confidence != _status.trackingConfidence) {
          _status = _status.copyWith(
            lockedWicketCorners: result.corners,
            isSpatialAnchorLocked: true,
            trackingConfidence: result.confidence,
          );
          _emit(force: false);
        }
      }
    } on Object {
      // Ignore frame conversion failure
    }
  }

  @override
  OpticalWicketResult detectOrRefineWicket({
    Point2D? searchCenter,
    WicketFamily family = WicketFamily.traditionalStumps,
    double? targetDistanceFeet,
    double zoom = 1.0,
    bool isCentroid = false,
    Point2D? batterGroundPoint,
    double? batterHeightNorm,
    bool inferFamily = false,
  }) {
    final Point2D? effBatterGround = batterGroundPoint ?? _status.batterGroundPoint;
    final double? effBatterH = batterHeightNorm ?? _status.batterHeightNorm;
    final LumaFrame? luma = _latestLumaFrame;
    if (luma != null) {
      return _opticalTracker.detectOrRefineWicket(
        frame: luma,
        searchCenter: searchCenter,
        family: family,
        targetDistanceFeet: targetDistanceFeet,
        zoom: zoom,
        isCentroid: isCentroid,
        batterGroundPoint: effBatterGround,
        batterHeightNorm: effBatterH,
        inferFamily: inferFamily,
      );
    }
    return OpticalWicketResult(
      corners: smartWicketCorners(
        family: family,
        centerX: searchCenter?.x ?? effBatterGround?.x ?? 0.50,
        groundY: searchCenter?.y ?? effBatterGround?.y ?? 0.65,
        targetDistanceFeet: targetDistanceFeet,
        zoom: zoom,
        isCentroid: isCentroid,
      ),
      confidence: 0.50,
      isOpticallyRefined: false,
      family: family,
      statusMessage: 'Aligned with pitch corridor (${family.label})',
    );
  }

  @override
  void lockSpatialAnchor(List<Point2D> corners) {
    final LumaFrame? luma = _latestLumaFrame;
    if (luma != null) {
      _opticalTracker.lockAnchor(corners, luma);
    }
    _status = _status.copyWith(
      lockedWicketCorners: corners,
      isSpatialAnchorLocked: true,
      trackingConfidence: 1.0,
    );
    _emit(force: true);
  }

  @override
  void unlockSpatialAnchor() {
    _opticalTracker.unlockAnchor();
    _status = _status.copyWith(
      isSpatialAnchorLocked: false,
      clearLockedWicketCorners: true,
      trackingConfidence: 0.0,
    );
    _emit(force: true);
  }

  /// Makes the tracker learn the scene again (and forgets that the scene changed).
  @override
  void relearn() {
    _views.clear();
    _steady = null;
    _status = _status.copyWith(clearView: true);
    _worker.reset();
    _resetModel();
    _everWatching = false;
    _clearPose();
    _status = _status.copyWith(sceneChanged: false, watch: LiveWatchState.learning);
    _emit(force: true);
  }

  /// The person has checked the stumps after a scene change.
  @override
  void acknowledgeSceneChange() {
    _resetModel();
    _status = _status.copyWith(sceneChanged: false);
    _emit(force: true);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await _reportSub.cancel();
    await _captureSub.cancel();
    await _errorSub.cancel();
    await _worker.dispose();
    await detector?.dispose();
    await _pose.close();
    await _audio?.dispose();
    await _onDispose?.call();
    await _statusController.close();
    await _resultController.close();
  }

  // ---- worker messages ---------------------------------------------------------------------

  void _resetModel() {
    detector?.reset();
    _status = _status.copyWith(modelTrail: const [], modelFrames: detector == null ? null : 0);
  }

  void _onReport(DecodedReport decoded) {
    if (_disposed) {
      return;
    }
    final LiveFrameReport report = decoded.report;
    if (_inputs.trackDeliveries && decoded.sourceMs != null) {
      detector?.pairFrame(decoded.sourceMs!, report.timestampMs);
    }
    _rateStart ??= report.timestampMs;
    final span = report.timestampMs - _rateStart!;
    if (span >= 500) {
      _processedRate = 1000 * _rateFrames / span;
      _rateStart = report.timestampMs;
      _rateFrames = 0;
    }
    _rateFrames++;
    bool sceneChanged = _status.sceneChanged;
    if (report.state == LiveWatchState.learning) {
      if (_everWatching) {
        sceneChanged = true;
        if (_inputs.pitchCalibration != null) _pitchMoved = true;
        _clearPose();
        _everWatching = false;
      }
    } else {
      _everWatching = true;
    }
    final LiveWatchState watchState = _inputs.trackDeliveries
        ? report.state
        : LiveWatchState.watching;
    final bool stateChanged = watchState != _status.watch;
    if (_status.problem != null) {
      _reportsSinceProblem += 1;
    }
    final bool clearProblem = _status.problem != null && _reportsSinceProblem >= 60;
    final bool poseSeen = _lastFrameMs - _lastPoseOkMs < 800;
    double? batterHeightM;
    Point2D? batterGroundPoint;
    double? batterHeightNorm;
    if (poseSeen) {
      final PoseSample? latest = _poses.latest;
      if (latest != null) {
        batterGroundPoint = Point2D(latest.centerX, latest.groundY);
        batterHeightNorm = latest.heightNorm;
        final Polygon? trackedWicket =
            (_status.isSpatialAnchorLocked &&
                _status.lockedWicketCorners != null &&
                _status.lockedWicketCorners!.length >= 3)
            ? Polygon(_status.lockedWicketCorners!)
            : _inputs.wicket;
        if (_inputs.hasDeclaredHeight && _inputs.batsmanHeightM > 0) {
          batterHeightM = _inputs.batsmanHeightM;
        } else if (trackedWicket != null &&
            trackedWicket.isValid &&
            _inputs.wicketFamily == WicketFamily.traditionalStumps) {
          batterHeightM = estimateOpticalBatsmanHeightM(
            batterHeightNorm: latest.heightNorm,
            wicket: trackedWicket,
            family: _inputs.wicketFamily ?? WicketFamily.traditionalStumps,
            cameraToBatterM: _inputs.cameraToBatterM,
          );
        }
      }
    }
    _status = _status.copyWith(
      watch: watchState,
      audioReady:
          _audio is AcousticImpulseDetector &&
          _audio.covers(_lastFrameMs - 400, _lastFrameMs - 200),
      fps: _processedRate,
      steadyView: _steady,
      clearView: _steady == null,
      latencyMs: _worker.averageLatencyMs,
      framesAnalysed: _worker.processedFrames,
      framesDropped: _worker.droppedFrames,
      modelFrames: detector?.failed == true ? -1 : detector?.measured,
      modelTrail: sceneChanged ? const [] : detector?.recent(_lastFrameMs),
      pictureWidth: decoded.width,
      pictureHeight: decoded.height,
      candidates: report.candidates,
      trail: report.trail,
      pitchMoved: _pitchMoved,
      poseSeen: poseSeen,
      batterHeightM: batterHeightM,
      batterGroundPoint: batterGroundPoint,
      batterHeightNorm: batterHeightNorm,
      clearBatterPose: !poseSeen,
      zoom: _zoomAdvice(decoded.height, batterHeightM: batterHeightM),
      sceneChanged: sceneChanged,
      clearProblem: clearProblem,
    );
    _emit(force: stateChanged);
  }

  void _onWorkerError(String message) {
    if (_disposed) {
      return;
    }
    _reportsSinceProblem = 0;
    _status = _status.copyWith(problem: message);
    _emit(force: true);
  }

  @override
  void requestRecentFrames() {
    if (!_disposed && _inputs.trackDeliveries) _worker.requestRecentFrames();
  }

  Future<void> _onCapture(DecodedCapture decoded) {
    if (!_inputs.trackDeliveries) {
      return Future<void>.value();
    }
    // One delivery at a time, in the order they were bowled.
    final int calibration = _calibration;
    _analysisQueue = _analysisQueue.then((_) => _analyse(decoded, calibration));
    return _analysisQueue;
  }

  Future<void> _analyse(DecodedCapture decoded, int calibration) async {
    final manual = decoded.capture.observations.isEmpty && decoded.replay != null;
    if (_disposed || calibration != _calibration || (!decoded.capture.isUsable && !manual)) {
      return;
    }
    try {
      final Polygon? trackedWicket =
          (_status.isSpatialAnchorLocked &&
              _status.lockedWicketCorners != null &&
              _status.lockedWicketCorners!.length >= 3)
          ? Polygon(_status.lockedWicketCorners!)
          : _inputs.wicket;
      // A picture that no longer matches the one the stumps were marked on means the phone may have
      // been moved: the stumps are less sure, and the entered distance to the batter is no longer
      // known to be right, so no speed is worked out.
      final LiveInputs withTrackedWicket = trackedWicket == null
          ? _inputs
          : _inputs.copyWith(wicket: trackedWicket);
      LiveInputs effective =
          _status.sceneChanged ||
              (_status.isSpatialAnchorLocked && _status.trackingConfidence < 0.5)
          ? withTrackedWicket.copyWith(wicketConfidence: 0.6, withoutDistance: true)
          : withTrackedWicket;
      final pitch = effective.pitchCalibration;
      if (pitch != null &&
          effective.cameraToBatterM == null &&
          (_pitchMoved ||
              (pitch.ground && _steady == null) ||
              !effective.hasDeclaredHeight ||
              !pitch.consistentWith(
                _currentView,
                effective.batsmanHeightM,
                _poses.window(decoded.capture.startMs - 1200, decoded.capture.startMs + 150),
              ))) {
        effective = effective.copyWith(withoutDistance: true);
      }
      final AudioAnalyzer? audio = _audio;
      final AcousticImpulseDetector? mic = audio is AcousticImpulseDetector ? audio : null;
      final Future<List<AudioImpulse>> Function(int fromMs, int toMs)? impulseLookup =
          (audio == null ||
              (mic != null && !mic.covers(decoded.capture.endMs - 200, decoded.capture.endMs)))
          ? null
          : audio.getRecentImpulses;
      final LiveDeliveryResult result = await analyseLiveDelivery(
        decoded: decoded,
        poses: _poses.window(decoded.capture.startMs - 2500, decoded.capture.endMs),
        inputs: effective,
        nowMs: _lastFrameMs,
        impulseLookup: impulseLookup,
        peakLookup: mic?.peaksAround,
        modelPoints: _status.sceneChanged
            ? const []
            : detector?.replayPoints(decoded.capture.startMs, decoded.capture.endMs) ?? const [],
      );
      if (_disposed || calibration != _calibration || !_inputs.trackDeliveries) {
        return;
      }
      _status = _status.copyWith(deliveries: _status.deliveries + 1);
      _resultController.add(result);
      _emit(force: true);
    } on Object catch (error) {
      if (_disposed) {
        return;
      }
      _status = _status.copyWith(problem: 'A delivery could not be analysed: $error');
      _reportsSinceProblem = 0;
      _emit(force: true);
    }
  }

  // ---- batter pose --------------------------------------------------------------------------

  void _maybeMeasurePose(RawCameraFrame frame) {
    final Polygon? wicket =
        (_status.isSpatialAnchorLocked &&
            _status.lockedWicketCorners != null &&
            _status.lockedWicketCorners!.length >= 3)
        ? Polygon(_status.lockedWicketCorners!)
        : _inputs.wicket;
    if (wicket == null || _poseBusy) {
      return;
    }
    if (_status.watch == LiveWatchState.learning) {
      return;
    }
    // Keep sampling at a lighter cadence during ball flight so lateral stance shifts
    // (wide rule: batsmanMovedTowardBall) can be detected up to arrival without saturating CPU.
    final int intervalMs = _status.watch == LiveWatchState.tracking
        ? poseIntervalMs * 2
        : poseIntervalMs;
    if (frame.timestampMs - _lastPoseMs < intervalMs) {
      return;
    }
    _poseBusy = true;
    _lastPoseMs = frame.timestampMs;
    unawaited(_measurePose(frame, wicket));
  }

  Future<void> _measurePose(RawCameraFrame frame, Polygon wicket) async {
    try {
      final int calibration = _calibration;
      final family = _inputs.wicketFamily;
      final PoseResult? pose = await _pose.estimate(
        frame,
        wicket,
        allowLowTarget: family != null && family != WicketFamily.traditionalStumps,
      );
      if (_disposed || calibration != _calibration) {
        return;
      }
      if (_pose.ambiguous) {
        _poses.clear();
        _lastPoseOkMs = -1000000;
        _pitchSampler.reset();
      }
      _status = _status.copyWith(
        chooseBatter: _pose.ambiguous,
        singlePose: _pose.degraded,
        clearBatterPose: _pose.ambiguous,
        poseSeen: _pose.ambiguous ? false : null,
      );
      final PoseSample? sample = pose == null ? null : poseSampleFrom(pose, frame.timestampMs);
      if (!_inputs.trackDeliveries) {
        final view = frame.pitchView;
        final current = _currentView;
        final valid =
            view != null &&
            current != null &&
            view.matches(current) &&
            _lastFrameMs - frame.timestampMs < 550;
        final standing = valid && pose != null
            ? standingSample(pose, frame.timestampMs, view.aspect)
            : null;
        final guide = _pitchSampler.add(view, standing, wicket);
        _status = _status.copyWith(
          pitchGuide: valid && sample != null && standing == null
              ? PitchGuide('Ask the player to stand tall with both shoes visible.', view: view)
              : guide,
        );
      }
      if (sample != null) {
        _poses.add(sample);
        _lastPoseOkMs = frame.timestampMs;
      }
    } on Object catch (error) {
      if (!_disposed) {
        _pitchSampler.reset();
        _status = _status.copyWith(
          pitchGuide: const PitchGuide('Waiting for a clear view of the player.'),
          problem: 'The batter could not be measured: $error',
        );
        _reportsSinceProblem = 0;
      }
    } finally {
      _poseBusy = false;
    }
  }

  ZoomAdvice _zoomAdvice(int pictureHeight, {double? batterHeightM}) {
    final PoseSample? latest = _poses.latest;
    if (latest == null || _lastFrameMs - latest.timestampMs > 3000) {
      return const ZoomAdvice(
        level: FramingLevel.unknown,
        message: 'Waiting to see the batter. Keep the whole batter and the stumps in the picture.',
      );
    }
    return ZoomAdvisor.advise(
      batterShare: latest.heightNorm,
      pictureHeightPx: pictureHeight,
      ballDiameterM: _inputs.ballKind.diameterM,
      batterHeightM: batterHeightM ?? _inputs.batsmanHeightM,
    );
  }

  void _emit({bool force = false}) {
    if (_disposed || _statusController.isClosed) {
      return;
    }
    if (!force && _lastFrameMs - _lastEmitMs < uiIntervalMs) {
      return;
    }
    _lastEmitMs = _lastFrameMs;
    _statusController.add(_status);
  }
}
