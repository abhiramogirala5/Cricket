import 'package:flutter/material.dart';
import 'package:gully_umpire/app/theme/app_colors.dart';
import 'package:gully_umpire/cv/live/pitch_calibration.dart';

class PitchSetupCard extends StatefulWidget {
  const PitchSetupCard({
    super.key,
    required this.guide,
    required this.heights,
    required this.accepted,
    required this.onChanged,
  });

  final PitchGuide guide;
  final List<({String name, int cm})> heights;
  final PitchCalibration? accepted;
  final ValueChanged<PitchCalibration?> onChanged;

  @override
  State<PitchSetupCard> createState() => _PitchSetupCardState();
}

class _PitchSetupCardState extends State<PitchSetupCard> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  final _height = TextEditingController();
  final _behind = TextEditingController();

  @override
  void dispose() {
    _height.dispose();
    _behind.dispose();
    super.dispose();
  }

  void _edit(String value) {
    setState(() {});
    if (widget.accepted != null) widget.onChanged(null);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final text = Theme.of(context).textTheme;
    final guide = widget.guide;
    final cm = int.tryParse(_height.text.trim()) ?? 0;
    final raw = _behind.text.trim().replaceAll(',', '.');
    final offset = raw.isEmpty ? 0.0 : double.tryParse(raw) ?? double.nan;
    final badHeight = cm < 100 || cm > 230;
    final badOffset = !offset.isFinite || offset < 0 || offset > 30;
    final accepted = widget.accepted;
    final result = accepted ?? guide.estimate(heightCm: cm, behindFeet: offset);
    final view = guide.view;
    return Card(
      margin: EdgeInsets.zero,
      color: accepted != null ? AppColors.grassTint : AppColors.skyBlueTint,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Estimate pitch length',
              style: text.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            const Text(
              'Ask one player to stand upright on the batting line. Check that the blue guide runs from their feet to their head.',
            ),
            if (widget.heights.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final h in widget.heights)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ActionChip(
                          label: Text('${h.name} · ${h.cm} cm'),
                          onPressed: () {
                            _height.text = h.cm.toString();
                            _edit(_height.text);
                          },
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            TextField(
              controller: _height,
              keyboardType: TextInputType.number,
              onChanged: _edit,
              decoration: InputDecoration(
                labelText: 'Standing height',
                suffixText: 'cm',
                errorText: _height.text.isNotEmpty && badHeight ? 'Use 100–230 cm' : null,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _behind,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: _edit,
              decoration: InputDecoration(
                labelText: 'Phone behind bowling line',
                suffixText: 'ft',
                helperText: 'Leave blank if the phone is on the line.',
                helperMaxLines: 2,
                errorText: badOffset ? 'Use 0–30 ft' : null,
              ),
            ),
            const SizedBox(height: 12),
            if (view != null)
              Text('Camera tilt ${view.tiltDegrees.round()}°', style: text.labelLarge),
            if (accepted == null)
              Text(guide.message, style: text.bodyMedium?.copyWith(color: AppColors.skyBlueInk)),
            if (guide.scale != null && result == null && !badHeight && !badOffset)
              const Text(
                'Check the height and the phone position. The distance is outside the supported range.',
              ),
            if (result != null) ...[
              const SizedBox(height: 8),
              Text(
                'Estimated pitch ${result.pitchFeet.round()} ft · ${result.pitchM.toStringAsFixed(1)} m',
                style: text.titleMedium,
              ),
              Text('Phone to batter ≈ ${result.cameraFeet.round()} ft'),
              const SizedBox(height: 6),
              Text(
                accepted == null
                    ? 'Check the reading before using it for speed.'
                    : 'Estimate selected for this setup. Keep the phone in place.',
                style: text.bodySmall,
              ),
              OutlinedButton(
                onPressed: () => widget.onChanged(accepted == null ? result : null),
                child: Text(accepted == null ? 'Use estimate for speed' : 'Clear estimate'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
