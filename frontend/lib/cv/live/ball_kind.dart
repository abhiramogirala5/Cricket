import 'package:equatable/equatable.dart';

/// Geometry calibration only. Motion detection does not assume a colour or brand.
final class BallKind extends Equatable {
  const BallKind._(this.wire, this.label, this.diameterMm, {this.measured = false});

  static const cricketBall = BallKind._('CRICKET_BALL', 'Cricket ball', 72);
  static const tennisBall = BallKind._('TENNIS_BALL', 'Tennis ball', 67);
  static const values = <BallKind>[cricketBall, tennisBall];

  static const minMm = 30;
  static const maxMm = 120;

  factory BallKind.custom(int mm) {
    RangeError.checkValueInInterval(mm, minMm, maxMm, 'mm');
    return BallKind._('MEASURED_$mm', 'Measured ball', mm, measured: true);
  }

  final String wire;
  final String label;
  final int diameterMm;
  final bool measured;
  double get diameterM => diameterMm / 1000;

  static BallKind fromWire(String? raw) {
    for (final kind in values) {
      if (kind.wire == raw) return kind;
    }
    if (raw != null && raw.startsWith('MEASURED_')) {
      final mm = int.tryParse(raw.substring('MEASURED_'.length));
      if (mm != null && mm >= minMm && mm <= maxMm) return BallKind.custom(mm);
    }
    return cricketBall;
  }

  @override
  List<Object?> get props => <Object?>[wire];
}
