import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:gully_umpire/cv/audio/acoustic_impulse_detector.dart';

/// Streams live 16-bit mono PCM audio from the Android microphone into [AcousticImpulseDetector]
/// so UltraEdge can detect bat-ball contact spikes in real time.
///
/// Degrades silently on non-Android platforms, headless test hosts, or if microphone permission
/// is declined — in those cases [AcousticImpulseDetector.hasAudioStream] remains `false` and the
/// pipeline uses visual deflection analysis without claiming acoustic confirmation.
final class MicAudioFeed {
  static const MethodChannel _control = MethodChannel('com.gullyumpire.gully_umpire/mic_control');
  static const EventChannel _stream = EventChannel('com.gullyumpire.gully_umpire/mic_stream');

  StreamSubscription<Object?>? _sub;
  bool _stopped = false;

  /// Requests microphone permission (Android) and begins forwarding PCM frames to [detector].
  Future<void> start({
    required AcousticImpulseDetector detector,
    required int Function() timestampMs,
    required double? Function() distanceM,
  }) async {
    if (_stopped || !Platform.isAndroid) {
      return;
    }
    try {
      final bool? granted = await _control.invokeMethod<bool>('requestPermission');
      if (_stopped || granted != true) {
        return;
      }
      _sub = _stream.receiveBroadcastStream().listen(
        (Object? event) {
          if (_stopped || event is! Uint8List || event.lengthInBytes < 2) {
            return;
          }
          final int sampleCount = event.lengthInBytes ~/ 2;
          final Uint8List aligned = event.offsetInBytes.isEven ? event : Uint8List.fromList(event);
          final Int16List pcm = aligned.buffer.asInt16List(aligned.offsetInBytes, sampleCount);
          final int durationMs = (sampleCount * 1000) ~/ detector.config.sampleRate;
          // Approximate acoustic propagation only. Device buffering is unknown.
          final int delayMs = ((distanceM() ?? 0) * 1000 / 343).round();
          final int chunkStartMs = math.max(0, timestampMs() - durationMs - delayMs);
          detector.processPcm16(samples: pcm, timestampMs: chunkStartMs);
        },
        onError: (_) {
          // Audio channel unavailable: fall back cleanly to visual-only Edge detection.
        },
        cancelOnError: false,
      );
    } on MissingPluginException {
      // Headless unit test / unsupported embedder.
    } on PlatformException {
      // Permission or audio hardware error: fall back cleanly without failing camera session.
    }
  }

  /// Stops capturing microphone audio and releases the native recorder.
  Future<void> stop() async {
    if (_stopped) {
      return;
    }
    _stopped = true;
    await _sub?.cancel();
    _sub = null;
    if (!Platform.isAndroid) {
      return;
    }
    try {
      await _control.invokeMethod<void>('stop');
    } on MissingPluginException {
      // Headless test environment.
    } on PlatformException {
      // Ignore cleanup errors.
    }
  }
}
