import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart' show DeviceOrientation, EventChannel;
import 'package:gully_umpire/cv/live/batter_pose_estimator.dart';
import 'package:gully_umpire/cv/live/frame_source.dart';
import 'package:gully_umpire/cv/live/pitch_calibration.dart';

/// Why the phone's camera could not be used (already in plain words).
final class CameraRigException extends FrameSourceException {
  const CameraRigException(super.message);
}

/// The phone's back camera, delivering pictures to the live umpire session.
///
/// It asks for NV21 pictures (what the body-pose model reads and what holds the brightness plane
/// the ball tracker needs), at the requested rate, and turns each into a
/// [RawCameraFrame] that says how it has to be rotated to be upright.
final class CameraRig implements FrameSource {
  CameraRig._(this.controller, this._description, this._clock, this._fps, this._preset);
  final int _fps;
  final ResolutionPreset _preset;

  /// The camera controller, for showing the preview.
  CameraController controller;
  final CameraDescription _description;
  final Stopwatch _clock;

  Timer? _lockTimer;
  static const _pitchChannel = EventChannel('com.gullyumpire.gully_umpire/pitch');
  StreamSubscription<dynamic>? _pitchSubscription;
  List<double>? _sensor;
  int _sensorMs = -1000;
  bool _streaming = false;
  bool _disposed = false;

  @override
  double minZoom = 1;
  @override
  double maxZoom = 1;
  double _zoom = 1;

  @override
  double get zoom => _zoom;

  /// Opens the back camera. Throws a [CameraRigException] with a message for the person when the
  /// permission is refused or no camera is available.
  static Future<CameraRig> open({
    int fps = 30,
    ResolutionPreset preset = ResolutionPreset.high,
  }) async {
    final List<CameraDescription> cameras;
    try {
      cameras = await availableCameras();
    } on CameraException catch (error) {
      throw CameraRigException(_describe(error));
    }
    CameraDescription? back;
    for (final CameraDescription camera in cameras) {
      if (camera.lensDirection == CameraLensDirection.back) {
        back = camera;
        break;
      }
    }
    if (back == null) {
      throw const CameraRigException('This phone has no back camera that the app can use.');
    }
    final CameraController controller = CameraController(
      back,
      preset,
      enableAudio: false,
      fps: fps,
      imageFormatGroup: ImageFormatGroup.nv21,
    );
    try {
      await controller.initialize();
    } catch (error) {
      try {
        await controller.dispose();
      } catch (_) {
        // Ignore surface release errors during failed initialization
      }
      if (fps > 30 && !(error is CameraException && error.code.startsWith('CameraAccess'))) {
        return open(fps: 30, preset: preset);
      }
      if (error is CameraException) {
        throw CameraRigException(_describe(error));
      }
      throw CameraRigException('The camera could not be opened: $error');
    }
    final CameraRig rig = CameraRig._(controller, back, Stopwatch()..start(), fps, preset);
    try {
      rig.minZoom = await controller.getMinZoomLevel();
      rig.maxZoom = await controller.getMaxZoomLevel();
      rig._zoom = 1.0.clamp(rig.minZoom, rig.maxZoom);
    } on CameraException {
      // Zoom is optional.
    }
    return rig;
  }

  static String _describe(CameraException error) {
    switch (error.code) {
      case 'CameraAccessDenied':
      case 'CameraAccessDeniedWithoutPrompt':
      case 'CameraAccessRestricted':
        return 'The camera permission was refused. Allow the camera for this app in the phone '
            'settings, then try again.';
      default:
        return 'The camera could not be opened (${error.description ?? error.code}).';
    }
  }

  /// Starts delivering pictures to [onFrame]. Pictures that are not in NV21 form are reported
  /// to [onProblem] (once) and skipped.
  @override
  Future<void> start(
    void Function(RawCameraFrame frame) onFrame, {
    void Function(String message)? onProblem,
  }) async {
    if (_streaming || _disposed) {
      return;
    }
    bool reported = false;
    void deliver(CameraImage image) {
      if (_disposed) {
        return;
      }
      final RawCameraFrame? frame = _convert(image);
      if (frame == null) {
        if (!reported) {
          reported = true;
          onProblem?.call(
            'This phone\'s camera does not deliver the picture format the app needs.',
          );
        }
        return;
      }
      onFrame(frame);
    }

    try {
      await controller.startImageStream(deliver);
    } on CameraException catch (error) {
      if (_fps <= 30 || error.code.startsWith('CameraAccess')) rethrow;
      await controller.dispose();
      if (_disposed) return;
      controller = CameraController(
        _description,
        _preset,
        enableAudio: false,
        fps: 30,
        imageFormatGroup: ImageFormatGroup.nv21,
      );
      await controller.initialize();
      final wanted = _zoom;
      _zoom = 1.0;
      await setZoom(wanted);
      await controller.startImageStream(deliver);
    }
    _streaming = true;
    _pitchSubscription = _pitchChannel
        .receiveBroadcastStream(_description.name)
        .listen(
          (dynamic raw) {
            if (raw is List && raw.length == 6 && raw.every((v) => v is double)) {
              _sensor = raw.cast<double>();
              _sensorMs = _clock.elapsedMilliseconds;
            }
          },
          onError: (Object _) {
            _sensor = null;
          },
          onDone: () {
            _sensor = null;
          },
        );
    // A scene far away does not need the camera to hunt for focus (or to change its exposure,
    // which the tracker would see as the whole picture changing) while the ball flies past.
    _lockTimer?.cancel();
    _lockTimer = Timer(const Duration(milliseconds: 1500), () {
      unawaited(_lockFocusAndExposure());
    });
  }

  Future<void> _lockFocusAndExposure() async {
    if (_disposed) {
      return;
    }
    try {
      await controller.setFocusMode(FocusMode.locked);
    } on Object {
      // Not every camera can lock its focus.
    }
    if (_disposed) {
      return;
    }
    try {
      await controller.setExposureMode(ExposureMode.locked);
    } on Object {
      // Not every camera can lock its exposure.
    }
  }

  PitchView? _pitchView(CameraImage image) {
    final values = _sensor;
    if (values == null || _clock.elapsedMilliseconds - _sensorMs > 500) return null;
    final x = values[3], y = values[4];
    final orientation = controller.value.deviceOrientation;
    final (up, across) = switch (orientation) {
      DeviceOrientation.portraitUp => (y, x),
      DeviceOrientation.portraitDown => (-y, -x),
      DeviceOrientation.landscapeLeft => (x, -y),
      DeviceOrientation.landscapeRight => (-x, y),
    };
    return PitchView.fromSensor(
      sensorMs: _sensorMs,
      cameraId: _description.name,
      focalMm: values[0],
      sensorWidthMm: values[1],
      sensorHeightMm: values[2],
      rawWidth: image.width,
      rawHeight: image.height,
      rotation: uprightRotation(_description, orientation),
      zoom: _zoom,
      up: up,
      across: across,
      z: values[5],
    );
  }

  RawCameraFrame? _convert(CameraImage image) {
    if (image.format.group != ImageFormatGroup.nv21 || image.planes.length != 1) {
      return null;
    }
    final Plane plane = image.planes.first;
    return RawCameraFrame(
      nv21: plane.bytes,
      width: image.width,
      height: image.height,
      rowStride: plane.bytesPerRow,
      rotationDegrees: uprightRotation(_description, controller.value.deviceOrientation),
      timestampMs: _clock.elapsedMilliseconds,
      pitchView: _pitchView(image),
    );
  }

  /// The clockwise turn that makes a picture from [camera] upright when the phone is held in
  /// [orientation]. It follows how the phone is held, whichever way the app's own screen is turned.
  static int uprightRotation(CameraDescription camera, DeviceOrientation orientation) {
    final int device;
    switch (orientation) {
      case DeviceOrientation.portraitUp:
        device = 0;
      case DeviceOrientation.landscapeLeft:
        device = 90;
      case DeviceOrientation.portraitDown:
        device = 180;
      case DeviceOrientation.landscapeRight:
        device = 270;
    }
    if (camera.lensDirection == CameraLensDirection.front) {
      return (camera.sensorOrientation + device) % 360;
    }
    return (camera.sensorOrientation - device + 360) % 360;
  }

  /// Sets the zoom (clamped to what the camera supports) and returns the value that was set.
  @override
  Future<double> setZoom(double level) async {
    final double clamped = level < minZoom ? minZoom : (level > maxZoom ? maxZoom : level);
    try {
      await controller.setZoomLevel(clamped);
      _zoom = clamped;
    } on CameraException {
      // Keep the old zoom.
    }
    return _zoom;
  }

  /// Stops the pictures and releases the camera. Safe to call more than once.
  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    try {
      await _pitchSubscription?.cancel();
    } on Object {
      // Release the camera even if the optional sensor channel has closed.
    }
    _lockTimer?.cancel();
    _lockTimer = null;
    if (_streaming) {
      _streaming = false;
      try {
        await controller.stopImageStream();
      } catch (_) {
        // Already stopped.
      }
    }
    try {
      await controller.dispose();
    } catch (_) {
      // In Android CameraX, releaseFlutterSurfaceTexture() may throw if the surface producer
      // was already released or detached by Flutter. Silently swallow to prevent app crashes.
    }
  }
}
