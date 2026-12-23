import 'package:flutter/material.dart';
import 'package:gully_umpire/app/theme/app_colors.dart';
import 'package:gully_umpire/cv/live/ground_measurement.dart';
import 'package:gully_umpire/cv/live/pitch_calibration.dart';

class GroundDistanceCard extends StatelessWidget {
  const GroundDistanceCard({
    super.key,
    required this.mark,
    this.bowling,
    this.editingBowling = false,
    this.onSelectPoint,
    required this.steady,
    required this.guide,
    required this.nearWicket,
    required this.lens,
    required this.behind,
    required this.selected,
    required this.onChange,
    required this.onNudge,
  });

  final GroundMark? mark;
  final GroundMark? bowling;
  final bool editingBowling;
  final ValueChanged<bool>? onSelectPoint;
  final bool steady;
  final bool nearWicket;
  final PitchGuide guide;
  final TextEditingController lens;
  final TextEditingController behind;
  final PitchCalibration? selected;
  final ValueChanged<PitchCalibration?> onChange;
  final ValueChanged<int> onNudge;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    double parse(String value) => double.tryParse(value.trim().replaceAll(',', '.')) ?? double.nan;
    final height = parse(lens.text);
    final offset = behind.text.trim().isEmpty ? 0.0 : parse(behind.text);
    final validHeight = height >= 35 && height <= 290;
    final validOffset = offset >= 0 && offset <= 30;
    final reading = steady && validHeight ? mark?.measure(height / 100) : null;
    final span = editingBowling && bowling != null && reading != null && mark != null
        ? GroundSpan.measure(mark!, bowling!, height / 100)
        : null;
    final pitch = !nearWicket
        ? null
        : editingBowling
        ? span?.pitch
        : reading?.pitch(offset);
    final selectedGround = selected?.ground == true;
    final standing = reading != null && nearWicket && reading.stable && reading.aligned
        ? guide.heightAt(reading.cameraM)
        : null;
    return Card(
      color: selectedGround ? AppColors.grassTint : AppColors.skyBlueTint,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Measure a ground point', style: text.titleMedium),
            const Text(
              'Use level ground. Measure from the ground to the rear lens. Aim along the pitch and tap the centre of the batting line.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: lens,
              onChanged: (_) => onChange(null),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Lens above ground',
                suffixText: 'cm',
                errorText: lens.text.isEmpty || validHeight ? null : 'Use 35–290 cm',
              ),
            ),
            const SizedBox(height: 12),
            if (mark != null && nearWicket && onSelectPoint != null)
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Both lines visible'),
                subtitle: Text(
                  editingBowling
                      ? 'Tap the centre of the bowling line in the same view. The yellow mark stays at the batter.'
                      : 'Measure between two taps instead of entering a setback.',
                ),
                value: editingBowling,
                onChanged: onSelectPoint,
              ),
            if (!editingBowling)
              TextField(
                controller: behind,
                onChanged: (_) => onChange(null),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Phone behind bowling line',
                  suffixText: 'ft',
                  helperText: 'Leave blank if the phone is on the line.',
                  helperMaxLines: 2,
                  errorText: validOffset ? null : 'Use 0–30 ft',
                ),
              ),
            const SizedBox(height: 8),
            if (!steady)
              const Text(
                'Hold the phone still and level. If the sensors are unavailable, enter a measured distance below.',
              )
            else if (mark == null)
              const Text('Tap the ground in the preview above.')
            else ...[
              if (!editingBowling || bowling != null)
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    IconButton(
                      tooltip: 'Move point up',
                      onPressed: () => onNudge(-1),
                      icon: const Icon(Icons.arrow_upward),
                    ),
                    Text(editingBowling ? 'Adjust bowling line' : 'Fine adjustment'),
                    IconButton(
                      tooltip: 'Move point down',
                      onPressed: () => onNudge(1),
                      icon: const Icon(Icons.arrow_downward),
                    ),
                  ],
                ),
              if (reading == null && validHeight)
                const Text('Choose a visible point on the ground below the horizon.')
              else if (reading != null) ...[
                Text(
                  'Phone to point ≈ ${reading.cameraM.toStringAsFixed(1)} m',
                  style: text.titleMedium,
                ),
                Text(
                  'Small tilt and tap errors could change this to ${reading.near.toStringAsFixed(1)}–${reading.far.toStringAsFixed(1)} m.',
                ),
                if (editingBowling && span != null)
                  Text(
                    'Between lines ≈ ${span.length.toStringAsFixed(1)} m · ${span.low.toStringAsFixed(1)}–${span.high.toStringAsFixed(1)} m with small setup errors.',
                    style: text.titleMedium,
                  ),
                if (editingBowling && bowling == null)
                  const Text('Tap the bowling line above to measure both ends.')
                else if (editingBowling && span == null)
                  const Text(
                    'Place the nearer line at least 2 m from the batting line, away from the picture edges.',
                  )
                else if (!reading.stable || (span != null && !span.stable))
                  const Text(
                    'Too sensitive for speed. Use a measured distance or a player of known height.',
                  )
                else if (span != null && !span.aligned)
                  const Text(
                    'Side view. You can read the length here. Move behind the bowler for speed.',
                  )
                else if (!nearWicket || !reading.aligned)
                  const Text(
                    'For pitch length, align the phone with the wicket and tap the batting line near its base.',
                  )
                else if (pitch == null)
                  const Text(
                    'Check the setback. Use a measured length if the pitch is short or sensitive to small errors.',
                  )
                else ...[
                  Text(
                    'Estimated pitch ${pitch.pitchFeet.round()} ft · ${pitch.pitchM.toStringAsFixed(1)} m',
                    style: text.titleMedium,
                  ),
                  if (standing != null)
                    Text(
                      'Standing height ≈ $standing cm if the player is upright on this line. Confirm with the player.',
                    ),
                  const Text(
                    'Check the line before using this estimate. Speed also needs a confirmed striker height.',
                  ),
                  OutlinedButton(
                    onPressed: () => onChange(selectedGround ? null : pitch),
                    child: Text(selectedGround ? 'Clear ground estimate' : 'Use ground estimate'),
                  ),
                ],
              ],
            ],
          ],
        ),
      ),
    );
  }
}
