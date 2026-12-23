import 'package:flutter/material.dart';
import 'package:gully_umpire/app/theme/app_colors.dart';
import 'package:gully_umpire/app/theme/app_spacing.dart';
import 'package:gully_umpire/core/utils/formatters.dart';
import 'package:gully_umpire/core/widgets/simulation_badge.dart';
import 'package:gully_umpire/core/widgets/status_chip.dart';
import 'package:gully_umpire/cv/pipelines/pipelines.dart';
import 'package:gully_umpire/cv/tracking/speed_estimator.dart';
import 'package:gully_umpire/domain/decisions/decisions.dart';
import 'package:gully_umpire/features/live_scoring/presentation/extras_sheet.dart';

/// Which scoring button a suggestion points at, or `null` when it is only information.
ExtraType? extraFor(DeliveryDecision decision) {
  if (decision.isInconclusive) {
    return null;
  }
  if (decision.type == DeliveryDecisionType.wide && decision.automatedResult == 'WIDE') {
    return ExtraType.wide;
  }
  if (decision.type == DeliveryDecisionType.noBallHeight && decision.automatedResult == 'NO_BALL') {
    return ExtraType.noBall;
  }
  return null;
}

/// The words under a suggestion that tell how fast the ball was.
///
/// A measured speed says how far out it may be; the simulator's speed cannot, and says it is rough.
String ballSpeedLine(SpeedEstimate speed) {
  final double? give = speed.uncertaintyKmph;
  if (give == null) {
    return 'Speed: about ${speed.kmph.round()} km/h (a rough estimate).';
  }
  final int margin = give.round() < 1 ? 1 : give.round();
  return 'Speed: about ${speed.kmph.round()} km/h, give or take $margin (worked out from the '
      'size of the ball and the distance you entered).';
}

/// What the umpire assistant noticed about the last ball. It only suggests: the scorer decides
/// and the suggestion is kept next to what was finally scored.
class UmpireSuggestionCard extends StatelessWidget {
  const UmpireSuggestionCard({
    super.key,
    required this.analysis,
    required this.onApply,
    required this.onDismiss,
    this.onReplay,
    this.onReview,
    this.onConfirmLegal,
    this.onRecordWicket,
  });

  final DeliveryAnalysis analysis;
  final ValueChanged<ExtraType> onApply;
  final VoidCallback onDismiss;

  /// Opens the replay of this ball (only offered when the camera kept one).
  final VoidCallback? onReplay;
  final VoidCallback? onReview;

  /// Quick one-tap confirmation for a legal dot ball when no infringement was called.
  final VoidCallback? onConfirmLegal;

  /// Quick one-tap wicket dialog trigger when AI sees a wicket hit or likely LBW.
  final VoidCallback? onRecordWicket;

  static bool _bothClear(List<DeliveryDecision> decisions) {
    bool clear(DeliveryDecisionType type, String value) =>
        decisions.any((d) => d.type == type && !d.isInconclusive && d.automatedResult == value);
    return clear(DeliveryDecisionType.wide, 'NOT_WIDE') &&
        clear(DeliveryDecisionType.noBallHeight, 'LEGAL');
  }

  static ({String label, Color fg, Color bg}) _headlineFor(List<DeliveryDecision> decisions) {
    bool wide = false;
    bool noBall = false;
    bool bowled = false;
    bool lbw = false;
    bool edge = false;
    for (final DeliveryDecision d in decisions) {
      if (d.isInconclusive) continue;
      if (d.type == DeliveryDecisionType.wicketHit && d.automatedResult == 'LIKELY_HIT') {
        bowled = true;
      } else if (d.type == DeliveryDecisionType.noBallHeight && d.automatedResult == 'NO_BALL') {
        noBall = true;
      } else if (d.type == DeliveryDecisionType.wide && d.automatedResult == 'WIDE') {
        wide = true;
      } else if (d.type == DeliveryDecisionType.lbw && d.automatedResult == 'LIKELY_HITTING') {
        lbw = true;
      } else if (d.type == DeliveryDecisionType.edge &&
          (d.automatedResult == 'EDGE_LIKELY' || d.evidence['small_deflection'] == true)) {
        edge = true;
      }
    }
    if (noBall) {
      return (
        label: 'NO-BALL',
        fg: AppColors.ballRed,
        bg: AppColors.ballRed.withValues(alpha: 0.12),
      );
    }
    if (wide) {
      return (label: 'WIDE BALL', fg: AppColors.creaseAmberInk, bg: AppColors.creaseAmberTint);
    }
    if (bowled) {
      return (
        label: 'CHECK WICKET',
        fg: AppColors.ballRed,
        bg: AppColors.ballRed.withValues(alpha: 0.12),
      );
    }
    if (lbw) {
      return (label: 'CHECK LBW', fg: AppColors.creaseAmberInk, bg: AppColors.creaseAmberTint);
    }
    if (edge) {
      return (
        label: 'CHECK EDGE',
        fg: AppColors.skyBlueInk,
        bg: AppColors.skyBlueInk.withValues(alpha: 0.12),
      );
    }
    if (!_bothClear(decisions)) {
      return (label: 'CHECK BALL', fg: AppColors.creaseAmberInk, bg: AppColors.creaseAmberTint);
    }
    return (label: 'NO EXTRA SEEN', fg: AppColors.pitchGreenDark, bg: AppColors.grassTint);
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final speed = analysis.speed;
    final headline = _headlineFor(analysis.decisions);
    final bool noBall = analysis.decisions.any((d) => extraFor(d) == ExtraType.noBall);
    final bool hasInfringement = analysis.decisions.any(
      (DeliveryDecision d) => extraFor(d) != null,
    );
    final bool hasOutShout = analysis.decisions.any(
      (DeliveryDecision d) =>
          !d.isInconclusive &&
          ((d.type == DeliveryDecisionType.wicketHit && d.automatedResult == 'LIKELY_HIT') ||
              (d.type == DeliveryDecisionType.lbw && d.automatedResult == 'LIKELY_HITTING')),
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.sports, color: AppColors.pitchGreen),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'Camera review',
                    style: text.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                StatusChip(label: headline.label, foreground: headline.fg, background: headline.bg),
                if (analysis.isMock) ...<Widget>[
                  const SizedBox(width: AppSpacing.xs),
                  const SimulationBadge(),
                ],
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            if (analysis.decisions.isEmpty)
              Text('No usable call. Check the replay or score by hand.', style: text.bodyMedium),
            for (final DeliveryDecision decision in analysis.decisions) ...<Widget>[
              if (!(noBall && extraFor(decision) == ExtraType.wide))
                _DecisionTile(decision: decision, onApply: onApply),
              const SizedBox(height: AppSpacing.sm),
            ],
            if (speed != null)
              Text(
                ballSpeedLine(speed),
                style: text.bodySmall?.copyWith(color: AppColors.inkMuted),
              ),
            for (final String note in analysis.notes)
              Text(note, style: text.bodySmall?.copyWith(color: AppColors.inkMuted)),
            const SizedBox(height: AppSpacing.sm),
            if (!hasInfringement &&
                (onConfirmLegal != null || (hasOutShout && onRecordWicket != null))) ...<Widget>[
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: <Widget>[
                  if (hasOutShout && onRecordWicket != null)
                    FilledButton.icon(
                      onPressed: onRecordWicket,
                      icon: const Icon(Icons.sports_cricket, size: 18),
                      label: const Text('Record Out'),
                    ),
                  if (onConfirmLegal != null && _bothClear(analysis.decisions) && !hasOutShout)
                    OutlinedButton.icon(
                      onPressed: onConfirmLegal,
                      icon: const Icon(Icons.check_circle_outline, size: 18),
                      label: const Text('Confirm Dot (0)'),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
            if (onReview != null)
              FilledButton.tonalIcon(
                onPressed: onReview,
                icon: const Icon(Icons.timeline),
                label: const Text('Review ball path and signals'),
              ),
            if (onReplay != null)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                onPressed: onReplay,
                icon: const Icon(Icons.replay),
                label: const Text('Watch the replay'),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: onDismiss, child: const Text('Dismiss')),
            ),
          ],
        ),
      ),
    );
  }
}

class _DecisionTile extends StatelessWidget {
  const _DecisionTile({required this.decision, required this.onApply});

  final DeliveryDecision decision;
  final ValueChanged<ExtraType> onApply;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final ExtraType? extra = extraFor(decision);
    final bool unsure = decision.isInconclusive;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: unsure ? AppColors.background : AppColors.grassTint,
        borderRadius: BorderRadius.circular(AppSpacing.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: <Widget>[
              StatusChip(label: decision.type.label),
              StatusChip(
                label: unsure
                    ? 'Not sure'
                    : '${decision.status.label} · ${formatPercent(decision.confidence)}',
                foreground: unsure ? AppColors.inkMuted : AppColors.pitchGreenDark,
                background: unsure ? AppColors.outline : Colors.white,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            unsure && decision.automatedResult != 'INCONCLUSIVE'
                ? 'Too close to call. Check the replay and decide by hand.'
                : decision.summary,
            style: text.bodyMedium,
          ),
          if (extra != null) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
              onPressed: () => onApply(extra),
              child: Text('Score as ${extra.label.toLowerCase()}'),
            ),
          ],
        ],
      ),
    );
  }
}
