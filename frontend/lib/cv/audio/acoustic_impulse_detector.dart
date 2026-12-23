import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:gully_umpire/cv/contracts/audio_analyzer.dart';
import 'package:gully_umpire/cv/contracts/audio_impulse.dart';
import 'package:gully_umpire/cv/contracts/cv_model_info.dart';
import 'package:gully_umpire/cv/util/math_utils.dart';

/// Configuration for real-time acoustic edge / Snicko impulse detection.
final class AcousticImpulseConfig {
  const AcousticImpulseConfig({
    this.sampleRate = 44100,
    this.windowMs = 10,
    this.hopMs = 5,
    this.minImpulseRiseDb = 12.0,
    this.minPeakAmplitude = 0.08,
    this.edgeCentroidLowHz = 1500.0,
    this.edgeCentroidHighHz = 4200.0,
    this.historyDurationMs = 6000,
  });

  /// Audio sampling rate in Hz (standard mobile mono stream).
  final int sampleRate;

  /// Analysis window in milliseconds (10ms = 441 samples at 44.1kHz).
  final int windowMs;

  /// Hop size between consecutive windows.
  final int hopMs;

  /// Minimum instantaneous rise in energy (dB) over ambient noise floor to qualify as an impulse.
  final double minImpulseRiseDb;

  /// Minimum normalized peak amplitude (0..1) to reject gentle background whispers.
  final double minPeakAmplitude;

  /// Frequency band of bat-ball edge contact (willow resonant click).
  final double edgeCentroidLowHz;
  final double edgeCentroidHighHz;

  /// Rolling buffer retention window in milliseconds.
  final int historyDurationMs;

  int get windowSamples => (sampleRate * windowMs / 1000).round();
  int get hopSamples => (sampleRate * hopMs / 1000).round();
}

/// Real-time Digital Signal Processing (DSP) engine for detecting cricket bat-ball edge clicks.
///
/// Grounded in acoustic sports research (UltraEdge / Real-Time Snickometer DSP principles):
/// A leather cricket ball striking English willow produces a rapid transient spike lasting
/// 3-10 ms with energy concentrated in the 1.5 kHz - 4.2 kHz band. Conversely, pad/body strikes
/// produce low-frequency thuds (< 800 Hz), and crowd/wind noise produces diffuse energy.
final class AcousticImpulseDetector implements AudioAnalyzer {
  AcousticImpulseDetector({this.config = const AcousticImpulseConfig()})
    : _hannWindow = _buildHann(config.windowSamples),
      _goertzelCoeffs = _buildGoertzelCoeffs(config.sampleRate);

  final AcousticImpulseConfig config;
  final List<AudioImpulse> _history = <AudioImpulse>[];
  // Only a short envelope is retained. No microphone recording leaves the detector.
  final ListQueue<({int ms, int peak})> _peaks = ListQueue<({int ms, int peak})>();

  bool covers(int fromMs, int toMs) {
    int previous = fromMs;
    for (final sample in _peaks) {
      if (sample.ms < fromMs) continue;
      if (sample.ms > toMs) break;
      if (sample.ms - previous > 30) return false;
      previous = sample.ms;
    }
    return previous > fromMs && toMs - previous <= 30;
  }

  /// Peak levels for 21 ten-millisecond bins centred on possible contact.
  /// A missing bin is null, distinct from a measured quiet interval.
  List<int?> peaksAround(int contactMs) {
    final bins = List<int?>.filled(21, null);
    for (final sample in _peaks) {
      final int offset = sample.ms - contactMs + 105;
      if (offset < 0 || offset >= 210) continue;
      final int bin = offset ~/ 10;
      bins[bin] = math.max(bins[bin] ?? 0, sample.peak);
    }
    return bins;
  }

  final Float64List _hannWindow;
  final Float64List _goertzelCoeffs;

  static const List<double> _probeFrequenciesHz = <double>[
    300,
    600,
    1200,
    1800,
    2400,
    3000,
    3600,
    4200,
    5000,
  ];

  static Float64List _buildHann(int win) {
    final Float64List table = Float64List(win);
    final double invDenom = win > 1 ? 1.0 / (win - 1) : 1.0;
    for (int i = 0; i < win; i++) {
      table[i] = 0.5 * (1.0 - math.cos(2.0 * math.pi * i * invDenom));
    }
    return table;
  }

  static Float64List _buildGoertzelCoeffs(int sampleRate) {
    final Float64List coeffs = Float64List(_probeFrequenciesHz.length);
    for (int i = 0; i < _probeFrequenciesHz.length; i++) {
      coeffs[i] = 2.0 * math.cos(2.0 * math.pi * _probeFrequenciesHz[i] / sampleRate);
    }
    return coeffs;
  }

  double _noiseFloorEnergy = 0.001;
  int _lastImpulseTimestampMs = -1000;
  int _chunksProcessed = 0;
  bool _disposed = false;

  /// True once real PCM audio frames have been delivered to this analyzer.
  bool get hasAudioStream => _chunksProcessed > 0;

  @override
  CvModelInfo get modelInfo =>
      const CvModelInfo(name: 'Acoustic DSP Impulse Detector', version: 'dsp-ultraedge-2.0');

  /// Ingests a chunk of raw 16-bit linear PCM audio samples (mono).
  ///
  /// [timestampMs] is the timestamp of the start of the chunk, aligned to the camera/delivery clock.
  void processPcm16({required Int16List samples, required int timestampMs}) {
    if (_disposed || samples.isEmpty) {
      return;
    }
    _chunksProcessed += 1;

    final int win = config.windowSamples;
    final int hop = config.hopSamples;
    if (samples.length < win) {
      return;
    }

    // Convert Int16 to normalized float [-1.0, 1.0] and evaluate sliding energy
    for (int offset = 0; offset + win <= samples.length; offset += hop) {
      double sumSquares = 0.0;
      double peak = 0.0;

      for (int i = 0; i < win; i++) {
        final double s = samples[offset + i] / 32768.0;
        final double sAbs = s.abs();
        if (sAbs > peak) {
          peak = sAbs;
        }
        sumSquares += s * s;
      }

      final double energy = sumSquares / win;
      final int frameTimeMs = timestampMs + ((offset * 1000) ~/ config.sampleRate);

      _peaks.add((ms: frameTimeMs + config.windowMs ~/ 2, peak: (peak * 255).round()));
      while (_peaks.length > 2000 || _peaks.first.ms < frameTimeMs - config.historyDurationMs) {
        _peaks.removeFirst();
      }

      // Evaluate transient energy rise in decibels relative to noise floor
      final double currentDb = 10.0 * math.log(math.max(1e-7, energy)) / math.ln10;
      final double noiseDb = 10.0 * math.log(math.max(1e-7, _noiseFloorEnergy)) / math.ln10;
      final double riseDb = currentDb - noiseDb;

      // Fast pre-check before running multi-band Goertzel spectral centroid
      final bool isSpike = riseDb >= config.minImpulseRiseDb && peak >= config.minPeakAmplitude;

      if (isSpike && (frameTimeMs - _lastImpulseTimestampMs) > 25) {
        final double estimatedCentroid = _goertzelCentroidHz(samples, offset, win);
        final bool isWillowBand =
            estimatedCentroid >= (config.edgeCentroidLowHz * 0.75) &&
            estimatedCentroid <= (config.edgeCentroidHighHz * 1.35);

        if (isWillowBand) {
          _lastImpulseTimestampMs = frameTimeMs;

          // Confidence score based on spectral proximity to ideal willow resonance (~2500 Hz)
          // and loudness of transient rise
          final double centroidScore = 1.0 - (estimatedCentroid - 2800.0).abs() / 2500.0;
          final double amplitudeScore = clamp01(peak / 0.5);
          final double riseScore = clamp01((riseDb - config.minImpulseRiseDb) / 20.0);

          final double confidence = clampDouble(
            centroidScore * 0.40 + amplitudeScore * 0.35 + riseScore * 0.25,
            0.10,
            0.98,
          );

          _history.add(
            AudioImpulse(
              timestampMs: frameTimeMs,
              peakAmplitude: clamp01(peak),
              spectralCentroid: estimatedCentroid.clamp(100.0, 10000.0),
              impulseConfidence: confidence,
            ),
          );
          continue;
        }
      }

      // Slow adaptation of background noise floor
      _noiseFloorEnergy = 0.95 * _noiseFloorEnergy + 0.05 * energy;
    }

    _prune(timestampMs);
  }

  /// Computes the power-weighted spectral centroid across probe frequency bins via Goertzel DFT
  /// with a precomputed Hann window, separating crisp willow edges (1.5-4.2 kHz) from low-frequency pad thuds.
  double _goertzelCentroidHz(Int16List samples, int offset, int win) {
    double weightedFreqSum = 0.0;
    double totalPower = 0.0;

    for (int f = 0; f < _probeFrequenciesHz.length; f++) {
      final double freq = _probeFrequenciesHz[f];
      final double coeff = _goertzelCoeffs[f];
      double q0 = 0.0;
      double q1 = 0.0;
      double q2 = 0.0;
      for (int i = 0; i < win; i++) {
        final double sample = (samples[offset + i] / 32768.0) * _hannWindow[i];
        q0 = coeff * q1 - q2 + sample;
        q2 = q1;
        q1 = q0;
      }
      final double power = math.max(0.0, q1 * q1 + q2 * q2 - q1 * q2 * coeff);
      weightedFreqSum += freq * power;
      totalPower += power;
    }

    if (totalPower <= 1e-12) {
      return 0.0;
    }
    return weightedFreqSum / totalPower;
  }

  void _prune(int nowMs) {
    if (_history.isEmpty) {
      return;
    }
    final int cutoff = nowMs - config.historyDurationMs;
    if (_history.first.timestampMs >= cutoff) {
      return;
    }
    _history.removeWhere((AudioImpulse impulse) => impulse.timestampMs < cutoff);
  }

  @override
  Future<List<AudioImpulse>> getRecentImpulses(int fromMs, int toMs) async {
    return _history
        .where((AudioImpulse i) => i.timestampMs >= fromMs && i.timestampMs <= toMs)
        .toList();
  }

  /// Manually registers an impulse (useful for synthetic benchmarks or external microphone streams).
  void recordImpulse(AudioImpulse impulse) {
    if (!_disposed) {
      _history.add(impulse);
      _prune(impulse.timestampMs);
    }
  }

  /// Clears recent impulses.
  void clear() {
    _history.clear();
    _peaks.clear();
    _chunksProcessed = 0;
    _noiseFloorEnergy = 0.001;
    _lastImpulseTimestampMs = -1000;
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _history.clear();
    _peaks.clear();
    _chunksProcessed = 0;
  }
}
