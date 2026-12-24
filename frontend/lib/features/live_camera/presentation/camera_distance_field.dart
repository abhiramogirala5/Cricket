import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gully_umpire/app/theme/app_colors.dart';
import 'package:gully_umpire/app/theme/app_spacing.dart';
import 'package:gully_umpire/features/live_camera/camera_distance.dart';

/// The box where the umpire says how far the phone stands from the batter, in feet.
///
/// The ball speed is worked out from this number, so the words say how to get it and what happens
/// when it is left empty.
class CameraDistanceField extends StatelessWidget {
  const CameraDistanceField({
    super.key,
    required this.controller,
    required this.entry,
    required this.onChanged,
    this.estimateSelected = false,
  });

  final TextEditingController controller;

  /// What the box holds right now (it decides the error text).
  final DistanceEntry entry;

  final ValueChanged<String> onChanged;
  final bool estimateSelected;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('How far is the phone from the batter?', style: text.titleSmall),
        const SizedBox(height: AppSpacing.sm),
        TextField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
            FilteringTextInputFormatter.deny(',', replacementString: '.'),
          ],
          decoration: InputDecoration(
            labelText: 'Distance in feet',
            suffixText: 'ft',
            suffixIcon: controller.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear distance',
                    onPressed: () {
                      controller.clear();
                      onChanged('');
                    },
                    icon: const Icon(Icons.clear),
                  ),
            errorMaxLines: 3,
            errorText: entry.problem,
          ),
          onChanged: onChanged,
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          estimateSelected
              ? 'Enter a tape measurement here to replace the camera estimate.'
              : 'Use a tape measure from the phone to the batting crease. '
                    'Under 10 ft or unsure? Leave it empty and no speed is shown.',
          style: text.bodySmall?.copyWith(color: AppColors.inkMuted),
        ),
      ],
    );
  }
}
