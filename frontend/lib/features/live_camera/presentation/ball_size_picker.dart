import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gully_umpire/app/theme/app_colors.dart';
import 'package:gully_umpire/app/theme/app_spacing.dart';
import 'package:gully_umpire/cv/live/ball_kind.dart';

class BallSizePicker extends StatelessWidget {
  const BallSizePicker({super.key, required this.ball, required this.onChanged});

  final BallKind ball;
  final ValueChanged<BallKind> onChanged;

  Future<void> _measure(BuildContext context) async {
    final key = GlobalKey<FormState>();
    int? mm;
    final size = await showDialog<int>(
      context: context,
      builder: (context) {
        void save() {
          if (key.currentState!.validate()) Navigator.pop(context, mm);
        }

        return AlertDialog(
          scrollable: true,
          title: const Text('Measure your ball'),
          content: Form(
            key: key,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Place the ball between two books. Measure the gap with a ruler, including any tape on the ball.',
                ),
                const SizedBox(height: AppSpacing.md),
                TextFormField(
                  autofocus: true,
                  initialValue: ball.measured ? ball.diameterMm.toString() : null,
                  decoration: const InputDecoration(labelText: 'Diameter', suffixText: 'mm'),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  validator: (value) {
                    final n = int.tryParse(value ?? '');
                    if (n == null || n < BallKind.minMm || n > BallKind.maxMm) {
                      return 'Enter ${BallKind.minMm} to ${BallKind.maxMm} mm';
                    }
                    mm = n;
                    return null;
                  },
                  onFieldSubmitted: (_) => save(),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(onPressed: save, child: const Text('Use size')),
          ],
        );
      },
    );
    if (size != null && context.mounted) onChanged(BallKind.custom(size));
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Which ball is bowled?', style: Theme.of(context).textTheme.titleSmall),
      Wrap(
        spacing: AppSpacing.sm,
        children: [
          for (final kind in BallKind.values)
            ChoiceChip(
              label: Text('${kind.label} · ${kind.diameterMm} mm'),
              selected: ball == kind,
              onSelected: (_) => onChanged(kind),
            ),
          ChoiceChip(
            selected: ball.measured,
            label: Text(
              ball.measured ? 'Measured · ${ball.diameterMm} mm' : 'Stumper, taped or other',
            ),
            onSelected: (_) => _measure(context),
          ),
        ],
      ),
      Text(
        'Size affects height and speed estimates. Measure your ball if it differs from a preset.',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.inkMuted),
      ),
    ],
  );
}
