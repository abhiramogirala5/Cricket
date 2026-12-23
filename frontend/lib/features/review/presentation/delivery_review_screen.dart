import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gully_umpire/app/router/routes.dart';
import 'package:gully_umpire/app/theme/app_colors.dart';
import 'package:gully_umpire/app/theme/app_spacing.dart';
import 'package:gully_umpire/core/di/data_providers.dart';
import 'package:gully_umpire/core/di/replay_providers.dart';
import 'package:gully_umpire/core/utils/formatters.dart';
import 'package:gully_umpire/core/widgets/friendly_error.dart';
import 'package:gully_umpire/core/widgets/async_body.dart';
import 'package:gully_umpire/core/widgets/empty_state.dart';
import 'package:gully_umpire/core/widgets/message_banner.dart';
import 'package:gully_umpire/core/widgets/screen_body.dart';
import 'package:gully_umpire/core/widgets/section_header.dart';
import 'package:gully_umpire/core/widgets/simulation_badge.dart';
import 'package:gully_umpire/core/widgets/status_chip.dart';
import 'package:gully_umpire/cv/geometry/point2d.dart';
import 'package:gully_umpire/cv/pipelines/pipelines.dart';
import 'package:gully_umpire/data/remote/replay_api.dart';
import 'package:gully_umpire/data/replays/replay_store.dart';
import 'package:gully_umpire/domain/aggregates/match_bundle.dart';
import 'package:gully_umpire/domain/decisions/decisions.dart';
import 'package:gully_umpire/domain/models/models.dart';
import 'package:gully_umpire/domain/scoring/scoring.dart';
import 'package:gully_umpire/features/live_scoring/presentation/over_strip.dart';
import 'package:gully_umpire/features/review/review_data.dart';
import 'package:gully_umpire/features/scorecard/scorecard_text.dart';
import 'package:gully_umpire/features/umpiring/umpiring_mappers.dart';

/// What the umpire assistant saw and said about one ball, next to what was finally scored.
class DeliveryReviewScreen extends ConsumerWidget {
  const DeliveryReviewScreen({super.key, required this.matchId, required this.deliveryId});

  final String matchId;
  final String deliveryId;

  static Delivery? _find(MatchBundle bundle, String deliveryId) {
    for (final List<Delivery> list in bundle.deliveriesByInnings.values) {
      for (final Delivery delivery in list) {
        if (delivery.id == deliveryId) {
          return delivery;
        }
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ball review')),
      body: AsyncBody<MatchBundle?>(
        value: ref.watch(matchBundleProvider(matchId)),
        onRetry: () => ref.invalidate(matchBundleProvider(matchId)),
        builder: (BuildContext context, MatchBundle? bundle) {
          if (bundle == null) {
            return const EmptyState(icon: Icons.search_off, title: 'Match not found');
          }
          final Delivery? delivery = _find(bundle, deliveryId);
          if (delivery == null) {
            return const EmptyState(icon: Icons.search_off, title: 'Ball not found');
          }
          return _ReviewBody(bundle: bundle, delivery: delivery);
        },
      ),
    );
  }
}

class _ReviewBody extends ConsumerWidget {
  const _ReviewBody({required this.bundle, required this.delivery});

  final MatchBundle bundle;
  final Delivery delivery;

  WicketDetection? get _wicket {
    final String? id = delivery.wicketDetectionId;
    if (id == null) {
      return null;
    }
    for (final WicketDetection detection in bundle.wicketDetections) {
      if (detection.id == id) {
        return detection;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final TextTheme text = Theme.of(context).textTheme;
    final AsyncValue<TrajectorySnapshot?> trajectoryValue = ref.watch(
      trajectoryProvider(delivery.id),
    );
    final TrajectorySnapshot? trajectory = trajectoryValue.valueOrNull;
    final WicketDetection? wicket = _wicket;
    final List<DecisionRecord> decisions = bundle.decisionsOf(delivery.id);
    final List<Delivery> inningsDeliveries = bundle.deliveriesOf(delivery.inningsId);
    final String label = ballLabel(delivery);
    final colors = ballChipColors(label);
    final bool simulated =
        (trajectory?.isMock ?? false) || (wicket?.modelVersion.startsWith('mock') ?? false);

    final DecisionRecord? heightDecision = decisions
        .where((DecisionRecord d) => d.decisionType == DeliveryDecisionType.noBallHeight)
        .firstOrNull;
    final DecisionRecord? wideDecision = decisions
        .where((DecisionRecord d) => d.decisionType == DeliveryDecisionType.wide)
        .firstOrNull;
    final DecisionRecord? lbwDecision = decisions
        .where((DecisionRecord d) => d.decisionType == DeliveryDecisionType.lbw)
        .firstOrNull;

    return ScreenBody(
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Row(
              children: <Widget>[
                Container(
                  width: 56,
                  height: 56,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: colors.background, shape: BoxShape.circle),
                  child: Text(
                    label,
                    style: TextStyle(
                      color: colors.foreground,
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Over ${overBallLabel(delivery, inningsDeliveries)}',
                        style: text.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(ballSentence(delivery, bundle.playerName), style: text.bodyMedium),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (delivery.isVoided) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          const MessageBanner(
            kind: BannerKind.warning,
            message: 'This ball was undone and does not count towards the score.',
          ),
        ],
        if (simulated) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          const Align(alignment: Alignment.centerLeft, child: SimulationBadge()),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'This ball was analysed by the built-in simulation, not by a real camera model.',
            style: text.bodySmall?.copyWith(color: AppColors.inkMuted),
          ),
        ],
        _ReplayCard(matchId: bundle.match.id, deliveryId: delivery.id),
        const SectionHeader('Assistant and final call'),
        if (decisions.isEmpty)
          const _PlainCard(
            message:
                'The assistant made no suggestion for this ball. The score is the '
                'umpire\'s own call.',
          ),
        for (final DecisionRecord decision in decisions) ...<Widget>[
          _DecisionCard(decision: decision),
          const SizedBox(height: AppSpacing.md),
        ],
        const SectionHeader('Measurements'),
        _MeasurementsCard(
          delivery: delivery,
          heightDecision: heightDecision,
          wideDecision: wideDecision,
        ),
        const SectionHeader('Ball path and LBW review'),
        _BallPathCard(
          value: trajectoryValue,
          wicket: wicket,
          lbwDecision: lbwDecision,
          bounced: heightDecision?.evidence?['bounced'] as bool?,
          ballHeightM: (heightDecision?.evidence?['ball_height_m'] as num?)?.toDouble(),
          ballLateralM: (wideDecision?.evidence?['ball_lateral_m'] as num?)?.toDouble(),
        ),
        const SizedBox(height: AppSpacing.lg),
        Text(
          'These are suggestions to help the umpire. The umpire\'s call is final.',
          style: text.bodySmall?.copyWith(color: AppColors.inkMuted),
        ),
      ],
    );
  }
}

class _PlainCard extends StatelessWidget {
  const _PlainCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Text(
          message,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppColors.inkMuted),
        ),
      ),
    );
  }
}

({Color foreground, Color background}) _statusColors(DecisionStatus status) {
  switch (status) {
    case DecisionStatus.autoCall:
      return (foreground: AppColors.pitchGreenDark, background: AppColors.grassTint);
    case DecisionStatus.reviewRecommended:
      return (foreground: AppColors.creaseAmberInk, background: AppColors.creaseAmberTint);
    case DecisionStatus.inconclusive:
      return (foreground: AppColors.inkMuted, background: AppColors.outline);
    case DecisionStatus.manualOverride:
      return (foreground: AppColors.skyBlueInk, background: AppColors.skyBlueTint);
  }
}

class _DecisionCard extends StatelessWidget {
  const _DecisionCard({required this.decision});

  final DecisionRecord decision;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final colors = _statusColors(decision.decisionStatus);
    final double? confidence = decision.confidence;
    final bool overruled = decision.decisionSource == DecisionSource.manual;
    final lines = evidenceLines(decision.evidence);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    decision.decisionType.label,
                    style: text.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                StatusChip(
                  label: decision.decisionStatus.label,
                  foreground: colors.foreground,
                  background: colors.background,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            _FactRow(
              label: 'Assistant said',
              value: decision.decisionStatus == DecisionStatus.inconclusive
                  ? 'Not sure'
                  : friendlyResult(decision.automatedResult),
            ),
            _FactRow(
              label: 'Final call',
              value: decision.finalResult == null
                  ? 'Not a scoring call'
                  : friendlyResult(decision.finalResult),
            ),
            if (confidence != null)
              _FactRow(label: 'Model score', value: formatPercent(confidence)),
            _FactRow(
              label: 'Decided by',
              value: decision.automatedResult == null
                  ? 'Umpire'
                  : decision.finalResult == null
                  ? 'Review only'
                  : decision.decisionStatus == DecisionStatus.inconclusive
                  ? 'Umpire'
                  : overruled
                  ? 'Umpire (overruled the assistant)'
                  : 'Assistant, agreed by the umpire',
            ),
            if (decision.decisionType == DeliveryDecisionType.edge) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              EdgeSignal(evidence: decision.evidence),
            ],
            if (lines.isNotEmpty) ...<Widget>[
              const Divider(height: AppSpacing.xl),
              Text(
                'Why',
                style: text.labelLarge?.copyWith(
                  color: AppColors.inkMuted,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              for (final line in lines) _FactRow(label: line.label, value: line.value),
            ],
          ],
        ),
      ),
    );
  }
}

class _FactRow extends StatelessWidget {
  const _FactRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            flex: 4,
            child: Text(label, style: text.bodyMedium?.copyWith(color: AppColors.inkMuted)),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            flex: 5,
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _MeasurementsCard extends StatelessWidget {
  const _MeasurementsCard({required this.delivery, this.heightDecision, this.wideDecision});

  final Delivery delivery;
  final DecisionRecord? heightDecision;
  final DecisionRecord? wideDecision;

  @override
  Widget build(BuildContext context) {
    final Map<String, Object?>? hEv = heightDecision?.evidence;
    final Map<String, Object?>? wEv = wideDecision?.evidence;
    final double? ballHeightM = (hEv?['ball_height_m'] as num?)?.toDouble();
    final double? batsmanHeightM = (hEv?['batsman_height_m'] as num?)?.toDouble();
    final bool? bounced = hEv?['bounced'] as bool?;
    final double? lateralM = (wEv?['ball_lateral_m'] as num?)?.toDouble();
    final String? wideSide = wEv?['wide_side'] as String?;

    final double? speed = delivery.speedKmph;
    final double? speedConfidence = delivery.speedConfidence;
    final double? ball = delivery.ballTrackingConfidence;
    final double? pose = delivery.poseTrackingConfidence;
    final double? wicket = delivery.wicketTrackingConfidence;
    final bool any =
        ballHeightM != null ||
        batsmanHeightM != null ||
        bounced != null ||
        lateralM != null ||
        speed != null ||
        ball != null ||
        pose != null ||
        wicket != null;
    if (!any) {
      return const _PlainCard(message: 'Nothing was measured for this ball.');
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          children: <Widget>[
            if (ballHeightM != null)
              _FactRow(
                label: 'Ball height at batter',
                value: '${ballHeightM.toStringAsFixed(2)} m',
              ),
            if (batsmanHeightM != null)
              _FactRow(
                label: 'Batter height used',
                value: '${batsmanHeightM.toStringAsFixed(2)} m',
              ),
            if (bounced != null)
              _FactRow(label: 'Pitch / bounce', value: bounced ? 'Bounced' : 'Full toss'),
            if (lateralM != null)
              _FactRow(
                label: 'Lateral line at batter',
                value:
                    '${lateralM.abs().toStringAsFixed(2)} m'
                    '${wideSide == 'LEG_SIDE' ? ' (leg side)' : (wideSide == 'OFF_SIDE' ? ' (off side)' : '')}',
              ),
            if (speed != null)
              _FactRow(
                label: 'Speed (estimated)',
                value:
                    '${speed.round()} km/h'
                    '${speedConfidence == null ? '' : ' · ${formatPercent(speedConfidence)} quality'}',
              ),
            if (ball != null) _FactRow(label: 'Ball tracking', value: formatPercent(ball)),
            if (pose != null) _FactRow(label: 'Batter tracking', value: formatPercent(pose)),
            if (wicket != null) _FactRow(label: 'Wicket tracking', value: formatPercent(wicket)),
          ],
        ),
      ),
    );
  }
}

/// The microphone supplies peak levels, never an invented audio waveform.
class EdgeSignal extends StatelessWidget {
  const EdgeSignal({super.key, required this.evidence});

  final Map<String, Object?>? evidence;

  @override
  Widget build(BuildContext context) {
    final Object? raw = evidence?['peak_levels_10ms'];
    final levels = <double?>[
      if (raw is List && raw.length == 21)
        for (final Object? v in raw) v is num && v.isFinite && v >= 0 && v <= 255 ? v / 255 : null,
    ];
    final bool hasSignal = levels.any((level) => level != null);
    final Object? angle = evidence?['direction_change_deg'];
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.brandDark,
        borderRadius: BorderRadius.circular(AppSpacing.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text(
            'Edge review',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
          ),
          if (angle is num && angle.isFinite && evidence?['contact_timestamp_ms'] != null)
            Text(
              'Path change  ${angle.toStringAsFixed(1)}°',
              style: const TextStyle(color: Color(0xFF93C5FD)),
            ),
          const SizedBox(height: AppSpacing.sm),
          if (hasSignal) ...<Widget>[
            const Text('Microphone peaks', style: TextStyle(color: Colors.white)),
            TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: 1),
              duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 1100),
              builder: (context, value, _) => Semantics(
                label:
                    'Sound levels around possible contact. ${levels.whereType<double>().length} of 21 samples available.',
                child: SizedBox(
                  height: 86,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      for (int i = 0; i < levels.length; i++)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 1),
                            child: Container(
                              height: levels[i] == null ? 3 : 2 + levels[i]! * 80,
                              decoration: BoxDecoration(
                                color: i > value * 20
                                    ? Colors.transparent
                                    : levels[i] == null
                                    ? Colors.white30
                                    : i == 10
                                    ? const Color(0xFFFBBF24)
                                    : const Color(0xFF5EEAD4),
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            const DefaultTextStyle(
              style: TextStyle(color: Colors.white70, fontSize: 11),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[Text('−100 ms'), Text('0'), Text('+100 ms')],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            const Text(
              'Zero marks possible contact. Grey gaps mean missing samples. '
              'Timing is approximate. A sound can also come from the pad or ground.',
              style: TextStyle(color: Colors.white70),
            ),
          ] else
            Text(
              evidence?['audio_available'] == true
                  ? 'Only a sound score was saved for this ball. Inspect the replay.'
                  : 'No microphone samples available. Check the ball path on replay.',
              style: const TextStyle(color: Colors.white70),
            ),
        ],
      ),
    );
  }
}

/// Reuses the same scrubber before scoring. No review record is persisted here.
class PendingReview extends StatelessWidget {
  const PendingReview({super.key, required this.analysis, required this.wicket});
  final DeliveryAnalysis analysis;
  final WicketDetection? wicket;

  @override
  Widget build(BuildContext context) {
    final edge = analysis.decisions.where((d) => d.type == DeliveryDecisionType.edge).firstOrNull;
    final lbw = analysis.decisions.where((d) => d.type == DeliveryDecisionType.lbw).firstOrNull;
    final trajectory = trajectoryInputFor(analysis);
    final now = DateTime.now();
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text('Review before scoring', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.sm),
            if (edge != null) EdgeSignal(evidence: edge.evidence),
            _BallPathCard(
              value: AsyncData<TrajectorySnapshot?>(
                trajectory == null
                    ? null
                    : TrajectorySnapshot(
                        id: '',
                        deliveryId: '',
                        samplingFps: trajectory.samplingFps,
                        pointsCompressed: trajectory.points,
                        modelVersion: trajectory.modelVersion,
                        createdAt: now,
                      ),
              ),
              wicket: wicket,
              lbwDecision: lbw == null
                  ? null
                  : DecisionRecord(
                      id: '',
                      deliveryId: '',
                      createdAt: now,
                      decisionType: lbw.type,
                      decisionSource: DecisionSource.aiAssist,
                      decisionStatus: lbw.status,
                      evidence: lbw.evidence,
                      automatedResult: lbw.automatedResult,
                    ),
              bounced: analysis.bounced,
              ballHeightM: analysis.ballHeightM,
              ballLateralM: analysis.ballLateralM,
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Back to scoring'),
            ),
          ],
        ),
      ),
    );
  }
}

class _BallPathCard extends StatefulWidget {
  const _BallPathCard({
    required this.value,
    required this.wicket,
    this.lbwDecision,
    this.bounced,
    this.ballHeightM,
    this.ballLateralM,
  });

  final AsyncValue<TrajectorySnapshot?> value;
  final WicketDetection? wicket;
  final DecisionRecord? lbwDecision;
  final bool? bounced;
  final double? ballHeightM;
  final double? ballLateralM;

  @override
  State<_BallPathCard> createState() => _BallPathCardState();
}

class _BallPathCardState extends State<_BallPathCard> with SingleTickerProviderStateMixin {
  int _selectedView = 3; // 0: 3D Hawk-Eye, 1: Side Arc, 2: Pitch Map, 3: 2D Camera
  late final AnimationController _flightController;
  bool _isPlaying = false;
  double _yawRad = 0.0;
  double _pitchRad = 0.0;

  @override
  void initState() {
    super.initState();
    _flightController =
        AnimationController(vsync: this, duration: const Duration(milliseconds: 2600))
          ..addStatusListener((status) {
            if (status == AnimationStatus.completed && mounted && _isPlaying) {
              setState(() => _isPlaying = false);
            }
          });
    _flightController.value = 1;
  }

  @override
  void dispose() {
    _flightController.dispose();
    super.dispose();
  }

  void _togglePlay() {
    setState(() {
      _isPlaying = !_isPlaying;
      if (_isPlaying) {
        if (_flightController.value >= 0.98) {
          _flightController.forward(from: 0.0);
        } else {
          _flightController.forward();
        }
      } else {
        _flightController.stop();
      }
    });
  }

  void _replay() {
    setState(() {
      _isPlaying = true;
      _flightController.forward(from: 0.0);
    });
  }

  @override
  Widget build(BuildContext context) {
    return widget.value.when(
      skipLoadingOnReload: true,
      skipLoadingOnRefresh: true,
      loading: () => const Card(
        child: Padding(
          padding: EdgeInsets.all(AppSpacing.xl),
          child: Center(child: CircularProgressIndicator()),
        ),
      ),
      error: (Object error, StackTrace stackTrace) =>
          const _PlainCard(message: 'The ball path could not be loaded.'),
      data: (TrajectorySnapshot? snapshot) {
        if (snapshot == null) {
          return const _PlainCard(message: 'No ball path was kept for this ball.');
        }
        final List<PathPoint> points = parsePathPoints(snapshot.pointsCompressed);
        if (points.length < 2) {
          return const _PlainCard(message: 'Too few tracked positions to draw a path.');
        }
        final WicketTarget? target = wicketTargetFrom(widget.wicket, includeHistorical: true);
        final Object? tracked = widget.lbwDecision?.evidence?['wicket_outline'];
        final Object? ratio = widget.lbwDecision?.evidence?['aspect_ratio'];
        final double aspect = ratio is num && ratio >= 0.4 && ratio <= 2.5
            ? ratio.toDouble()
            : 4 / 3;
        final List<Offset> measured = <Offset>[
          if (tracked is List)
            for (final Object? item in tracked)
              if (item case {'x': final num x, 'y': final num y})
                if (x >= 0 && x <= 1 && y >= 0 && y <= 1) Offset(x.toDouble(), y.toDouble()),
        ];
        final List<Offset> outline = measured.length == 4
            ? measured
            : <Offset>[
                if (target != null)
                  for (final Point2D vertex in target.polygon.vertices) Offset(vertex.x, vertex.y),
              ];

        return Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: AnimatedBuilder(
              animation: _flightController,
              builder: (BuildContext context, _) {
                final double flightProgress = _flightController.value;

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Wrap(
                      spacing: AppSpacing.xs,
                      children: <Widget>[
                        for (final view in const [
                          (3, 'Camera path'),
                          (0, '3D'),
                          (1, 'Side'),
                          (2, 'Top'),
                        ])
                          ChoiceChip(
                            label: Text(view.$2),
                            selected: _selectedView == view.$1,
                            showCheckmark: false,
                            onSelected: (_) => setState(() => _selectedView = view.$1),
                          ),
                      ],
                    ),
                    Text(
                      _selectedView == 3
                          ? 'Red dots track the ball. Amber marks the wicket. Green marks a bounce, blue marks possible impact and dashes show a projection when available.'
                          : 'Illustration only. Depth, arc and stump positions are approximate. Use the camera path for the marked wicket.',
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Semantics(
                      label: _selectedView != 3
                          ? 'Illustrative projection of the ball trajectory to stumps, ${points.length} points'
                          : 'Drawing of the path of the ball and the wicket, ${points.length} points',
                      child: AspectRatio(
                        aspectRatio: _selectedView == 3 ? aspect : 4 / 3,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(AppSpacing.radius),
                          child: _selectedView != 3
                              ? GestureDetector(
                                  onPanUpdate: _selectedView == 0
                                      ? (DragUpdateDetails details) {
                                          setState(() {
                                            _yawRad = (_yawRad + details.delta.dx * 0.008).clamp(
                                              -0.75,
                                              0.75,
                                            );
                                            _pitchRad = (_pitchRad + details.delta.dy * 0.006)
                                                .clamp(-0.55, 0.55);
                                          });
                                        }
                                      : null,
                                  onDoubleTap: _selectedView == 0
                                      ? () => setState(() {
                                          _yawRad = 0.0;
                                          _pitchRad = 0.0;
                                        })
                                      : null,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: <Widget>[
                                      CustomPaint(
                                        painter: HawkEye3DPainter(
                                          points: points,
                                          wicketOutline: outline,
                                          // The 3D arcs have no measured depth. Keep the
                                          // projection on the camera plane only.
                                          bounced: widget.bounced,
                                          ballHeightM: widget.ballHeightM,
                                          ballLateralM: widget.ballLateralM,
                                          flightProgress: flightProgress,
                                          viewMode: _selectedView,
                                          yawRad: _yawRad,
                                          pitchRad: _pitchRad,
                                        ),
                                        child: const SizedBox.expand(),
                                      ),
                                      if (_selectedView == 0)
                                        Positioned(
                                          right: 8,
                                          bottom: 8,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: const Color(
                                                0xFF070C18,
                                              ).withValues(alpha: 0.72),
                                              borderRadius: BorderRadius.circular(12),
                                            ),
                                            child: Text(
                                              (_yawRad.abs() > 0.02 || _pitchRad.abs() > 0.02)
                                                  ? 'Double-tap to reset 3D'
                                                  : 'Drag to orbit 3D',
                                              style: const TextStyle(
                                                color: Color(0xFFCBD5E1),
                                                fontSize: 9,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                )
                              : CustomPaint(
                                  painter: BallPathPainter(
                                    points: points,
                                    wicketOutline: outline,
                                    progress: flightProgress,
                                    evidence: widget.lbwDecision?.evidence,
                                  ),
                                  child: const SizedBox.expand(),
                                ),
                        ),
                      ),
                    ),
                    ...<Widget>[
                      const SizedBox(height: AppSpacing.xs),
                      // Interactive Slow-Mo Scrubber Bar
                      Row(
                        children: <Widget>[
                          IconButton(
                            iconSize: 22,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                            icon: Icon(
                              _isPlaying ? Icons.pause_circle_filled : Icons.play_circle_fill,
                              color: AppColors.brandPrimary,
                            ),
                            onPressed: _togglePlay,
                            tooltip: _isPlaying ? 'Pause' : 'Play',
                          ),
                          IconButton(
                            iconSize: 18,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                            icon: const Icon(Icons.replay, color: AppColors.inkMuted),
                            onPressed: _replay,
                            tooltip: 'Replay trajectory',
                          ),
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 3.0,
                                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                                overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
                                activeTrackColor: AppColors.brandPrimary,
                                inactiveTrackColor: AppColors.outline,
                                thumbColor: AppColors.brandPrimary,
                              ),
                              child: Slider(
                                value: flightProgress.clamp(0.0, 1.0),
                                onChanged: (double val) {
                                  if (_isPlaying) {
                                    _flightController.stop();
                                    setState(() => _isPlaying = false);
                                  }
                                  _flightController.value = val;
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (widget.lbwDecision != null) ...<Widget>[
                        _HawkEyeSummaryRow(
                          points: points,
                          lbwDecision: widget.lbwDecision,
                          bounced: widget.bounced,
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        const Text(
                          'Check for a no-ball, bat first, pad contact and shot attempt before deciding LBW.',
                        ),
                      ],
                      Text(
                        '${points.length} positions  •  ${snapshot.samplingFps} samples/s',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class _HawkEyeSummaryRow extends StatelessWidget {
  const _HawkEyeSummaryRow({
    required this.points,
    required this.lbwDecision,
    required this.bounced,
  });

  final List<PathPoint> points;
  final DecisionRecord? lbwDecision;
  final bool? bounced;

  @override
  Widget build(BuildContext context) {
    final Map<String, Object?>? ev = lbwDecision?.evidence;
    final bool pitchedOutsideLeg = ev?['pitched_outside_leg'] == true;
    final bool? impactInLine = ev?['impact_in_line'] as bool?;
    final String lbwResult = lbwDecision?.automatedResult ?? '';
    final bool hitting = lbwResult == 'LIKELY_HITTING';
    final bool missing = lbwResult == 'LIKELY_MISSING';

    final Color pitchColor = pitchedOutsideLeg ? AppColors.pitchGreenDark : AppColors.skyBlueInk;
    final String pitchText = pitchedOutsideLeg
        ? 'Outside Leg'
        : (bounced == false
              ? 'Full toss'
              : ev?['pitched_outside_leg'] == false
              ? 'Line / off'
              : 'Unknown');

    final Color impactColor = impactInLine == null
        ? AppColors.inkMuted
        : (impactInLine ? AppColors.creaseAmberInk : AppColors.pitchGreenDark);
    final String impactText = impactInLine == null
        ? 'Unknown'
        : (impactInLine ? 'In-line' : 'Outside');

    final Color wicketColor = hitting
        ? AppColors.ballRed
        : (missing ? AppColors.pitchGreenDark : AppColors.creaseAmberInk);
    final String wicketText = hitting
        ? 'Likely hit'
        : (missing ? (pitchedOutsideLeg ? 'Check leg' : 'Likely miss') : 'Unclear');

    return Row(
      children: <Widget>[
        Expanded(
          child: _HawkEyePill(label: 'Pitching', value: pitchText, color: pitchColor),
        ),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: _HawkEyePill(label: 'Impact', value: impactText, color: impactColor),
        ),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: _HawkEyePill(label: 'Wickets', value: wicketText, color: wicketColor),
        ),
      ],
    );
  }
}

class _HawkEyePill extends StatelessWidget {
  const _HawkEyePill({required this.label, required this.value, required this.color});

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Text(
            label,
            style: const TextStyle(
              fontSize: 10,
              color: AppColors.inkMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            value,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: color),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class HawkEye3DPainter extends CustomPainter {
  const HawkEye3DPainter({
    required this.points,
    required this.wicketOutline,
    this.lbwDecision,
    this.bounced,
    this.ballHeightM,
    this.ballLateralM,
    this.flightProgress = 1.0,
    this.viewMode = 0, // 0: 3D Hawk-Eye, 1: Side Arc, 2: Pitch Map
    this.yawRad = 0.0,
    this.pitchRad = 0.0,
  });

  final List<PathPoint> points;
  final List<Offset> wicketOutline;
  final DecisionRecord? lbwDecision;
  final bool? bounced;
  final double? ballHeightM;
  final double? ballLateralM;
  final double flightProgress;
  final int viewMode;
  final double yawRad;
  final double pitchRad;

  @override
  void paint(Canvas canvas, Size size) {
    if (viewMode == 1) {
      _paintSideElevation(canvas, size);
    } else if (viewMode == 2) {
      _paintTopDownMap(canvas, size);
    } else {
      _paint3DPerspective(canvas, size);
    }
  }

  void _paint3DPerspective(Canvas canvas, Size size) {
    final Rect frame = Offset.zero & size;

    // Deep lush outfield stadium turf gradient
    final Paint turfPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[Color(0xFF091F12), Color(0xFF10331F), Color(0xFF081C10)],
      ).createShader(frame);
    canvas.drawRect(frame, turfPaint);

    // Subtle lawn mowing stripes
    final Paint stripePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.015)
      ..style = PaintingStyle.fill;
    for (double x = 0; x < size.width; x += size.width * 0.12) {
      canvas.drawRect(Rect.fromLTWH(x, 0, size.width * 0.06, size.height), stripePaint);
    }

    // Orbit camera projection around pitch midpoint so dragging spins the 3D scene smoothly
    final double pitchZoomY = (1.0 + pitchRad * 0.35).clamp(0.72, 1.28);
    final double bowlerY = size.height * 0.94;
    final double batterY = (bowlerY - (size.height * 0.64) * pitchZoomY).clamp(
      size.height * 0.16,
      size.height * 0.45,
    );

    double halfWidthAt(double t) => size.width * (0.36 - t * 0.24);
    double groundYAt(double t) => bowlerY - t * (bowlerY - batterY);
    double centerXAt(double t) =>
        size.width * 0.5 + math.sin(yawRad) * (t - 0.5) * (size.width * 0.42);

    Offset groundPoint(double normOffset, double t) {
      return Offset(centerXAt(t) + normOffset * (halfWidthAt(t) * 2.0), groundYAt(t));
    }

    Offset airPoint(double normOffset, double t, double heightFrac) {
      final double persp = 1.0 - t * 0.45;
      final Offset g = groundPoint(normOffset, t);
      return Offset(g.dx, g.dy - heightFrac * (size.height * 0.28) * persp);
    }

    final Offset batterLeft = groundPoint(-0.5, 1.0);
    final Offset batterRight = groundPoint(0.5, 1.0);
    final Offset bowlerLeft = groundPoint(-0.5, 0.0);
    final Offset bowlerRight = groundPoint(0.5, 0.0);

    final Path pitchCorridor = Path()
      ..moveTo(batterLeft.dx, batterLeft.dy)
      ..lineTo(batterRight.dx, batterRight.dy)
      ..lineTo(bowlerRight.dx, bowlerRight.dy)
      ..lineTo(bowlerLeft.dx, bowlerLeft.dy)
      ..close();

    final Paint pitchFill = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[Color(0xFF9E8467), Color(0xFFB59A7A), Color(0xFF9E8467)],
      ).createShader(frame);
    canvas.drawPath(pitchCorridor, pitchFill);

    canvas.drawPath(
      pitchCorridor,
      Paint()
        ..color = const Color(0xFFE2C9A8).withValues(alpha: 0.5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    final Paint creaseLinePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    // Bowling crease at batsman end
    canvas.drawLine(groundPoint(-0.62, 1.0), groundPoint(0.62, 1.0), creaseLinePaint);

    // Popping crease
    canvas.drawLine(groundPoint(-0.62, 0.90), groundPoint(0.62, 0.90), creaseLinePaint);

    // Bowling crease at bowler end
    canvas.drawLine(
      Offset(bowlerLeft.dx - 10, bowlerLeft.dy),
      Offset(bowlerRight.dx + 10, bowlerRight.dy),
      creaseLinePaint,
    );

    final double stumpBaseY = groundYAt(1.0);
    final double stumpTopY = stumpBaseY - (size.height * 0.14 * (1.0 - pitchRad * 0.15));
    final double stumpsCenterX = centerXAt(1.0);
    final double stumpSpacing = size.width * 0.024 * math.cos(yawRad * 0.6).abs().clamp(0.45, 1.0);
    const double stumpRadius = 2.4;

    final Map<String, Object?>? ev = lbwDecision?.evidence;
    final bool pitchedOutsideLeg = ev?['pitched_outside_leg'] == true;
    final bool? impactInLine = ev?['impact_in_line'] as bool?;
    final String lbwResult = lbwDecision?.automatedResult ?? '';
    final bool hasLbwVerdict =
        (lbwResult == 'LIKELY_HITTING' || lbwResult == 'LIKELY_MISSING') &&
        ev?['impact_point'] != null &&
        ev?['pitched_outside_leg'] != true;
    final bool hitting = lbwResult == 'LIKELY_HITTING';
    final bool missing = lbwResult == 'LIKELY_MISSING';
    final bool impactReached = flightProgress >= 0.72;
    final bool illuminateStumps = hasLbwVerdict && hitting && impactReached;

    // 3D Stumps Shading & Ground Shadow
    final List<double> stumpOffsets = <double>[
      stumpsCenterX - stumpSpacing,
      stumpsCenterX,
      stumpsCenterX + stumpSpacing,
    ];

    for (final double sx in stumpOffsets) {
      // Diagonal ground shadow
      canvas.drawLine(
        Offset(sx, stumpBaseY),
        Offset(sx + 9, stumpBaseY + 4.5),
        Paint()
          ..color = Colors.black.withValues(alpha: 0.35)
          ..strokeWidth = 2.4,
      );

      // Stump wood cylinder with 3D highlight (glows red on LBW hitting impact)
      final Rect stumpRect = Rect.fromLTRB(
        sx - stumpRadius,
        stumpTopY,
        sx + stumpRadius,
        stumpBaseY,
      );
      final Paint stumpWoodPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: illuminateStumps
              ? const <Color>[Color(0xFFFCA5A5), Color(0xFFEF4444), Color(0xFF991B1B)]
              : const <Color>[Color(0xFFFDE68A), Color(0xFFD97706), Color(0xFF78350F)],
        ).createShader(stumpRect);

      canvas.drawRRect(
        RRect.fromRectAndRadius(stumpRect, const Radius.circular(1.2)),
        stumpWoodPaint,
      );
    }

    // Cross Bails on top
    final Paint bailsPaint = Paint()
      ..color = illuminateStumps ? const Color(0xFFFCA5A5) : const Color(0xFFFDE047)
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(stumpsCenterX - stumpSpacing - 3, stumpTopY),
      Offset(stumpsCenterX + stumpSpacing + 3, stumpTopY),
      bailsPaint,
    );

    // Illuminated Stumps Aura on projected hit
    if (illuminateStumps) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(stumpsCenterX, (stumpBaseY + stumpTopY) / 2),
          width: stumpSpacing * 3.6,
          height: (stumpBaseY - stumpTopY) * 1.3,
        ),
        Paint()
          ..color = const Color(0xFFEF4444).withValues(alpha: 0.28)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      );
    }

    if (points.length < 2) {
      return;
    }

    final int count = points.length;
    final List<Offset> ballPositions = <Offset>[];
    final List<Offset> shadowPositions = <Offset>[];

    int bounceIdx = -1;
    if (bounced == true) {
      double maxY = -1;
      for (int i = (count * 0.20).round(); i < (count * 0.88).round(); i++) {
        if (points[i].y > maxY) {
          maxY = points[i].y;
          bounceIdx = i;
        }
      }
      if (bounceIdx == -1 && count > 4) {
        bounceIdx = (count * 0.55).round();
      }
    } else if (bounced == null && count > 4) {
      double maxY = -1;
      int candIdx = -1;
      for (int i = (count * 0.20).round(); i < (count * 0.85).round(); i++) {
        if (points[i].y > maxY) {
          maxY = points[i].y;
          candIdx = i;
        }
      }
      if (candIdx != -1 && maxY > points.first.y + 0.05 && maxY > points.last.y + 0.03) {
        bounceIdx = candIdx;
      }
    }

    double wicketCenterX = 0.5;
    if (wicketOutline.isNotEmpty) {
      double sumX = 0;
      for (final Offset v in wicketOutline) {
        sumX += v.dx;
      }
      wicketCenterX = sumX / wicketOutline.length;
    }
    final double arrivalHeightFrac = ballHeightM != null
        ? (ballHeightM! / 1.85).clamp(0.05, 1.05)
        : 0.36;

    for (int i = 0; i < count; i++) {
      final double progress = count <= 1 ? 1.0 : i / (count - 1);
      final double pitchT = progress * 0.90; // Bowler (0.0) -> Popping crease (0.90)
      final double normX = ((points[i].x - wicketCenterX) * 1.4).clamp(-0.65, 0.65);

      final double heightFrac;
      if (bounceIdx != -1) {
        if (i <= bounceIdx) {
          final double arc = (bounceIdx - i) / (bounceIdx == 0 ? 1 : bounceIdx);
          heightFrac = 0.02 + arc * 0.62;
        } else {
          final double arc = (i - bounceIdx) / ((count - bounceIdx) == 0 ? 1 : (count - bounceIdx));
          heightFrac = 0.02 + math.sin(arc * math.pi * 0.65) * arrivalHeightFrac;
        }
      } else {
        // Full toss: smooth elevated flight reaching measured height at batter
        final double startFrac = math.max(0.58, arrivalHeightFrac + 0.12);
        heightFrac =
            startFrac -
            progress * (startFrac - arrivalHeightFrac) +
            math.sin(progress * math.pi) * 0.10;
      }

      shadowPositions.add(groundPoint(normX, pitchT));
      ballPositions.add(airPoint(normX, pitchT, heightFrac));
    }

    final double clampedProgress = flightProgress.clamp(0.0, 1.0);
    final double activeIndex = clampedProgress * (count - 1);
    final int lowerIndex = activeIndex.floor();
    final int upperIndex = (lowerIndex + 1).clamp(0, count - 1);
    final double segFraction = activeIndex - lowerIndex;

    final Offset currentBallPos = Offset.lerp(
      ballPositions[lowerIndex],
      ballPositions[upperIndex],
      segFraction,
    )!;
    final Offset currentShadowPos = Offset.lerp(
      shadowPositions[lowerIndex],
      shadowPositions[upperIndex],
      segFraction,
    )!;

    // Projected Shadow Trail on pitch
    if (lowerIndex > 0 || segFraction > 0) {
      final Path shadowTrail = Path()..moveTo(shadowPositions.first.dx, shadowPositions.first.dy);
      for (int i = 1; i <= lowerIndex; i++) {
        shadowTrail.lineTo(shadowPositions[i].dx, shadowPositions[i].dy);
      }
      shadowTrail.lineTo(currentShadowPos.dx, currentShadowPos.dy);
      canvas.drawPath(
        shadowTrail,
        Paint()
          ..color = Colors.black.withValues(alpha: 0.22)
          ..strokeWidth = 2.2
          ..style = PaintingStyle.stroke,
      );
    }

    // Glowing 3D Trajectory Ribbon
    if (lowerIndex > 0 || segFraction > 0) {
      final Path ribbonPath = Path()..moveTo(ballPositions.first.dx, ballPositions.first.dy);
      for (int i = 1; i <= lowerIndex; i++) {
        ribbonPath.lineTo(ballPositions[i].dx, ballPositions[i].dy);
      }
      ribbonPath.lineTo(currentBallPos.dx, currentBallPos.dy);

      // Outer ambient neon glow
      canvas.drawPath(
        ribbonPath,
        Paint()
          ..color = const Color(0xFFEF4444).withValues(alpha: 0.26)
          ..strokeWidth = 6.5
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke,
      );

      // Sharp core flight trajectory
      canvas.drawPath(
        ribbonPath,
        Paint()
          ..shader = const LinearGradient(
            colors: <Color>[Color(0xFFF97316), Color(0xFFEF4444), Color(0xFFDC2626)],
          ).createShader(frame)
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke,
      );
    }

    // Pitch Bounce Ripple Ring
    final double bounceFrac = bounceIdx != -1 ? (bounceIdx / (count - 1)) : 0.55;
    if (clampedProgress >= bounceFrac && bounceIdx >= 0 && bounceIdx < shadowPositions.length) {
      final Offset bPos = shadowPositions[bounceIdx];
      canvas.drawOval(
        Rect.fromCenter(center: bPos, width: 24, height: 9),
        Paint()
          ..color = const Color(0xFFF59E0B)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8,
      );
      canvas.drawOval(
        Rect.fromCenter(center: bPos, width: 36, height: 14),
        Paint()
          ..color = const Color(0xFFF59E0B).withValues(alpha: 0.35)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );
      canvas.drawCircle(bPos, 3.0, Paint()..color = const Color(0xFFF59E0B));

      final TextPainter pitchTp = TextPainter(
        text: const TextSpan(
          text: 'PITCH',
          style: TextStyle(
            color: Color(0xFFF59E0B),
            fontSize: 7.5,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.5,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      pitchTp.paint(canvas, Offset(bPos.dx - pitchTp.width / 2, bPos.dy + 8));
    }

    // Pad Impact & 5-Ray Projected Uncertainty Cone to Stumps driven by real LBW evidence
    final Offset lastBall = ballPositions.last;
    final Offset lastShadow = shadowPositions.last;

    double targetOffsetNorm = (points.last.x - 0.5).clamp(-0.6, 0.6);
    double targetHeightFrac = hitting ? 0.45 : 0.65;
    final Object? rawProj = ev?['projected_hit_point'];
    if (rawProj is Map && wicketOutline.isNotEmpty) {
      double minWx = wicketOutline.first.dx;
      double maxWx = wicketOutline.first.dx;
      double minWy = wicketOutline.first.dy;
      double maxWy = wicketOutline.first.dy;
      for (final Offset v in wicketOutline) {
        if (v.dx < minWx) minWx = v.dx;
        if (v.dx > maxWx) maxWx = v.dx;
        if (v.dy < minWy) minWy = v.dy;
        if (v.dy > maxWy) maxWy = v.dy;
      }
      final double px = (rawProj['x'] as num?)?.toDouble() ?? points.last.x;
      final double py = (rawProj['y'] as num?)?.toDouble() ?? points.last.y;
      final double midWx = (minWx + maxWx) / 2;
      final double wSpan = math.max(0.02, maxWx - minWx);
      final double hSpan = math.max(0.04, maxWy - minWy);
      targetOffsetNorm =
          ((px - midWx) / wSpan) * (stumpSpacing * 2 / math.max(1.0, halfWidthAt(1.0) * 2));
      targetHeightFrac = (1.0 - ((py - minWy) / hSpan)).clamp(0.05, 1.15);
    }

    final double targetX = hitting
        ? stumpsCenterX + targetOffsetNorm * (stumpSpacing * 2.2)
        : (missing
              ? stumpsCenterX +
                    ((points.last.x - 0.5) >= 0 ? stumpSpacing * 2.8 : -stumpSpacing * 2.8)
              : stumpsCenterX + targetOffsetNorm * stumpSpacing * 1.4);
    final double targetY = hitting
        ? stumpBaseY - (stumpBaseY - stumpTopY) * targetHeightFrac.clamp(0.12, 0.92)
        : (missing ? stumpTopY - 12 : stumpTopY + (stumpBaseY - stumpTopY) * 0.5);

    final Offset projTarget = Offset(targetX, targetY);
    final Offset projShadowTarget = Offset(targetX, stumpBaseY);

    if (hasLbwVerdict && clampedProgress >= 0.72) {
      // Pad impact halo
      canvas.drawCircle(
        lastBall,
        7.5,
        Paint()
          ..color = const Color(0xFF38BDF8).withValues(alpha: 0.45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
      canvas.drawCircle(lastBall, 3.5, Paint()..color = const Color(0xFF38BDF8));

      final Color projColor = hitting
          ? const Color(0xFFEF4444)
          : (missing ? const Color(0xFF22C55E) : const Color(0xFFF59E0B));

      final double coneProgress = ((clampedProgress - 0.72) / 0.28).clamp(0.0, 1.0);
      final Offset currProjTarget = Offset.lerp(lastBall, projTarget, coneProgress)!;
      final Offset currProjShadow = Offset.lerp(lastShadow, projShadowTarget, coneProgress)!;

      // Projected ground shadow
      canvas.drawLine(
        lastShadow,
        currProjShadow,
        Paint()
          ..color = Colors.black.withValues(alpha: 0.3)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );

      // 5-Ray Uncertainty Projection Cone
      final double spreadX = stumpSpacing * 0.55 * coneProgress;
      final double spreadY = (stumpBaseY - stumpTopY) * 0.16 * coneProgress;

      final Offset pUpper = Offset(currProjTarget.dx, currProjTarget.dy - spreadY);
      final Offset pLower = Offset(currProjTarget.dx, currProjTarget.dy + spreadY);
      final Offset pLeft = Offset(currProjTarget.dx - spreadX, currProjTarget.dy);
      final Offset pRight = Offset(currProjTarget.dx + spreadX, currProjTarget.dy);

      // Uncertainty volume gradient fill
      final Path conePath = Path()
        ..moveTo(lastBall.dx, lastBall.dy)
        ..lineTo(pUpper.dx, pUpper.dy)
        ..lineTo(pRight.dx, pRight.dy)
        ..lineTo(pLower.dx, pLower.dy)
        ..lineTo(pLeft.dx, pLeft.dy)
        ..close();

      canvas.drawPath(
        conePath,
        Paint()
          ..color = projColor.withValues(alpha: 0.14)
          ..style = PaintingStyle.fill,
      );

      final Paint rayPaint = Paint()
        ..color = projColor.withValues(alpha: 0.7)
        ..strokeWidth = 1.4
        ..style = PaintingStyle.stroke;

      canvas.drawLine(lastBall, pUpper, rayPaint);
      canvas.drawLine(lastBall, pLower, rayPaint);
      canvas.drawLine(lastBall, pLeft, rayPaint);
      canvas.drawLine(lastBall, pRight, rayPaint);

      // Primary predicted trajectory ray
      final Paint centerRayPaint = Paint()
        ..color = projColor
        ..strokeWidth = 2.6
        ..style = PaintingStyle.stroke;
      canvas.drawLine(lastBall, currProjTarget, centerRayPaint);

      if (coneProgress >= 0.95) {
        canvas.drawCircle(
          projTarget,
          7.5,
          Paint()
            ..color = projColor.withValues(alpha: 0.35)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0,
        );
        canvas.drawCircle(projTarget, 3.5, Paint()..color = projColor);
      }
    }

    // Realistic 3D Shaded Cricket Ball at current head position
    final double perspectiveScale = 1.0 - (clampedProgress * 0.35);
    final double headBallRadius = 6.5 * perspectiveScale;

    // Dynamic ground shadow under ball
    final double heightAboveGround = (currentShadowPos.dy - currentBallPos.dy).clamp(0.0, 100.0);
    final double shadowScale = (1.0 - (heightAboveGround / (size.height * 0.25))).clamp(0.35, 1.0);
    canvas.drawOval(
      Rect.fromCenter(
        center: currentShadowPos,
        width: headBallRadius * 2.3 * shadowScale,
        height: headBallRadius * 0.95 * shadowScale,
      ),
      Paint()..color = Colors.black.withValues(alpha: 0.38 * shadowScale),
    );

    // 3D Ball Sphere with radial specular highlight
    final Paint ballShaderPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.35, -0.40),
        radius: 0.85,
        colors: const <Color>[
          Color(0xFFFF8A80), // Specular highlight
          Color(0xFFE53935), // Pure cricket leather
          Color(0xFFB71C1C), // Shaded contour
          Color(0xFF4A0E17), // Occlusion limb
        ],
        stops: const <double>[0.0, 0.45, 0.85, 1.0],
      ).createShader(Rect.fromCircle(center: currentBallPos, radius: headBallRadius));

    canvas.drawCircle(currentBallPos, headBallRadius, ballShaderPaint);

    // Rotating stitched white seam
    final double seamRotation = clampedProgress * 18.0 * math.pi;
    final double seamTilt = math.sin(seamRotation);
    final Path seamPath = Path()
      ..addOval(
        Rect.fromCenter(
          center: currentBallPos,
          width: headBallRadius * 0.35 * seamTilt.abs() + 1.0,
          height: headBallRadius * 1.8,
        ),
      );
    canvas.save();
    canvas.translate(currentBallPos.dx, currentBallPos.dy);
    canvas.rotate(0.35);
    canvas.translate(-currentBallPos.dx, -currentBallPos.dy);
    canvas.drawPath(
      seamPath,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.85)
        ..strokeWidth = 1.1
        ..style = PaintingStyle.stroke,
    );
    canvas.restore();

    // Broadcast DRS Live Status Banner driven by real LBW evidence
    final TextPainter hudTp = TextPainter(textDirection: TextDirection.ltr);
    String hudText;
    Color hudColor;
    final String pitchLabel = pitchedOutsideLeg
        ? 'OUTSIDE LEG'
        : (bounced == false
              ? 'FULL TOSS'
              : ev?['pitched_outside_leg'] == false
              ? 'LINE / OFF'
              : 'UNKNOWN');
    final String impactLabel = impactInLine == null
        ? 'IMPACT'
        : (impactInLine ? 'IMPACT: IN-LINE' : 'IMPACT: OUTSIDE');
    if (clampedProgress < bounceFrac) {
      hudText = 'TRACKING FLIGHT · ${points.length} SAMPLES';
      hudColor = const Color(0xFF38BDF8);
    } else if (!hasLbwVerdict) {
      hudText = clampedProgress < 0.72
          ? 'PITCHING: $pitchLabel'
          : 'DELIVERY TRAJECTORY · ${points.length} SAMPLES';
      hudColor = const Color(0xFF38BDF8);
    } else if (clampedProgress < 0.72) {
      hudText = 'PITCHING: $pitchLabel';
      hudColor = pitchedOutsideLeg ? const Color(0xFF22C55E) : const Color(0xFFF59E0B);
    } else {
      if (hitting) {
        hudText = '$impactLabel · HITTING STUMPS';
        hudColor = const Color(0xFFEF4444);
      } else if (missing) {
        hudText = pitchedOutsideLeg ? 'CHECK PITCH OUTSIDE LEG' : '$impactLabel · MISSING STUMPS';
        hudColor = const Color(0xFF22C55E);
      } else {
        hudText = '$impactLabel · UMPIRE CALL';
        hudColor = const Color(0xFFF59E0B);
      }
    }

    hudTp.text = TextSpan(
      text: hudText,
      style: TextStyle(
        color: hudColor,
        fontSize: 9,
        fontWeight: FontWeight.w900,
        letterSpacing: 0.5,
      ),
    );
    hudTp.layout();

    final Rect hudBox = Rect.fromLTWH(8, 8, hudTp.width + 14, hudTp.height + 6);
    canvas.drawRRect(
      RRect.fromRectAndRadius(hudBox, const Radius.circular(3)),
      Paint()..color = const Color(0xFF070C18).withValues(alpha: 0.85),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(hudBox, const Radius.circular(3)),
      Paint()
        ..color = hudColor.withValues(alpha: 0.4)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    hudTp.paint(canvas, const Offset(15, 11));

    canvas.drawRect(
      frame.deflate(0.5),
      Paint()
        ..color = AppColors.outline.withValues(alpha: 0.3)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  void _paintSideElevation(Canvas canvas, Size size) {
    final Rect frame = Offset.zero & size;
    // Side profile: stadium evening gradient
    final Paint skyPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[Color(0xFF0F172A), Color(0xFF1E293B), Color(0xFF064E3B)],
      ).createShader(frame);
    canvas.drawRect(frame, skyPaint);

    final double groundY = size.height * 0.82;

    // Pitch Ground Surface
    final Paint groundPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[Color(0xFF9E8467), Color(0xFF78350F)],
      ).createShader(Rect.fromLTWH(0, groundY, size.width, size.height - groundY));
    canvas.drawRect(Rect.fromLTWH(0, groundY, size.width, size.height - groundY), groundPaint);

    canvas.drawLine(
      Offset(0, groundY),
      Offset(size.width, groundY),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.9)
        ..strokeWidth = 1.8,
    );

    // Stumps at Right
    final double stumpsX = size.width * 0.82;
    final double stumpHeight = size.height * 0.36; // 71.1 cm regulation
    final double stumpTopY = groundY - stumpHeight;

    final Map<String, Object?>? ev = lbwDecision?.evidence;
    final String lbwResult = lbwDecision?.automatedResult ?? '';
    final bool hasLbwVerdict =
        (lbwResult == 'LIKELY_HITTING' || lbwResult == 'LIKELY_MISSING') &&
        ev?['impact_point'] != null &&
        ev?['pitched_outside_leg'] != true;
    final bool hitting = lbwResult == 'LIKELY_HITTING';
    final bool missing = lbwResult == 'LIKELY_MISSING';
    final bool impactReached = flightProgress >= 0.72;
    final bool illuminate = hasLbwVerdict && hitting && impactReached;

    final Paint stumpPaint = Paint()
      ..color = illuminate ? const Color(0xFFEF4444) : const Color(0xFFFDE68A)
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;

    // Three Stumps drawn in profile
    canvas.drawLine(Offset(stumpsX - 4, groundY), Offset(stumpsX - 4, stumpTopY), stumpPaint);
    canvas.drawLine(Offset(stumpsX, groundY), Offset(stumpsX, stumpTopY), stumpPaint);
    canvas.drawLine(Offset(stumpsX + 4, groundY), Offset(stumpsX + 4, stumpTopY), stumpPaint);

    // Bail on top
    canvas.drawLine(
      Offset(stumpsX - 7, stumpTopY),
      Offset(stumpsX + 7, stumpTopY),
      Paint()
        ..color = illuminate ? const Color(0xFFFCA5A5) : const Color(0xFFFDE047)
        ..strokeWidth = 2.5,
    );

    // Height measurement lines
    final Paint gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.15)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, stumpTopY), Offset(size.width, stumpTopY), gridPaint);

    final TextPainter bailsTp = TextPainter(
      text: const TextSpan(
        text: 'BAILS 71cm',
        style: TextStyle(color: Color(0xFF94A3B8), fontSize: 8, fontWeight: FontWeight.w700),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    bailsTp.paint(canvas, Offset(stumpsX - bailsTp.width - 10, stumpTopY - 10));

    if (points.length < 2) {
      return;
    }

    final int count = points.length;
    final List<Offset> sidePositions = <Offset>[];
    final double? measuredArrivalY = ballHeightM != null
        ? (groundY - (ballHeightM! / 0.7112) * stumpHeight).clamp(size.height * 0.10, groundY - 4)
        : null;
    final double rawEndY = groundY - ((1.0 - points.last.y.clamp(0.0, 1.0)) * (size.height * 0.55));
    final double heightShiftY = measuredArrivalY != null ? (measuredArrivalY - rawEndY) : 0.0;

    for (int i = 0; i < count; i++) {
      final double progress = count <= 1 ? 1.0 : i / (count - 1);
      final double x = size.width * 0.12 + (progress * (size.width * 0.62));
      final double heightRatio = 1.0 - points[i].y.clamp(0.0, 1.0);
      final double baseY = groundY - (heightRatio * (size.height * 0.55));
      final double y = (baseY + heightShiftY * progress).clamp(size.height * 0.08, groundY);
      sidePositions.add(Offset(x, y));
    }

    // Smoothly interpolated trajectory path
    final double clamped = flightProgress.clamp(0.0, 1.0);
    final double activeFloat = clamped * (count - 1);
    final int activeIdx = activeFloat.floor();
    final int nextIdx = (activeIdx + 1).clamp(0, count - 1);
    final double segT = activeFloat - activeIdx;
    final Offset ballPos = Offset.lerp(sidePositions[activeIdx], sidePositions[nextIdx], segT)!;

    final Path sidePath = Path()..moveTo(sidePositions.first.dx, sidePositions.first.dy);
    for (int i = 1; i <= activeIdx; i++) {
      sidePath.lineTo(sidePositions[i].dx, sidePositions[i].dy);
    }
    sidePath.lineTo(ballPos.dx, ballPos.dy);
    canvas.drawPath(
      sidePath,
      Paint()
        ..color = const Color(0xFFEF4444)
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );

    // Projected continuation to stumps (only when an LBW verdict exists)
    final Offset last = sidePositions.last;
    final double projTargetY = hitting ? stumpTopY + stumpHeight * 0.45 : stumpTopY - 14;
    final Offset projTarget = Offset(stumpsX, projTargetY);

    if (hasLbwVerdict && clamped >= 0.72) {
      final Color projColor = hitting
          ? const Color(0xFFEF4444)
          : (missing ? const Color(0xFF22C55E) : const Color(0xFFF59E0B));
      canvas.drawLine(
        last,
        projTarget,
        Paint()
          ..color = projColor
          ..strokeWidth = 2.2
          ..style = PaintingStyle.stroke,
      );
      canvas.drawCircle(projTarget, 4.0, Paint()..color = projColor);
    }

    // Animated ball in side elevation
    canvas.drawCircle(
      ballPos,
      6.0,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.3, -0.3),
          radius: 0.8,
          colors: const <Color>[Color(0xFFFF8A80), Color(0xFFDC2626), Color(0xFF4A0E17)],
        ).createShader(Rect.fromCircle(center: ballPos, radius: 6.0)),
    );

    // Broadcast HUD label
    final TextPainter hud = TextPainter(
      text: TextSpan(
        text: 'SIDE-ON ELEVATION · VERTICAL ARC',
        style: TextStyle(
          color: hitting
              ? const Color(0xFFEF4444)
              : (missing ? const Color(0xFF22C55E) : const Color(0xFF38BDF8)),
          fontSize: 9,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.5,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    hud.paint(canvas, const Offset(10, 10));
  }

  void _paintTopDownMap(Canvas canvas, Size size) {
    final Rect frame = Offset.zero & size;
    final Paint turfPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: <Color>[Color(0xFF064E3B), Color(0xFF047857), Color(0xFF064E3B)],
      ).createShader(frame);
    canvas.drawRect(frame, turfPaint);

    final double pitchLeft = size.width * 0.28;
    final double pitchRight = size.width * 0.72;
    final double stumpsY = size.height * 0.16;
    final double bowlerY = size.height * 0.88;

    // Pitch Corridor
    canvas.drawRect(
      Rect.fromLTRB(pitchLeft, stumpsY, pitchRight, bowlerY),
      Paint()..color = const Color(0xFFB59A7A),
    );

    // Crease Lines
    final Paint linePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.85)
      ..strokeWidth = 1.5;
    canvas.drawLine(Offset(pitchLeft, stumpsY), Offset(pitchRight, stumpsY), linePaint);
    canvas.drawLine(Offset(pitchLeft, bowlerY), Offset(pitchRight, bowlerY), linePaint);

    // Wide Lines
    final Paint wideLinePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.45)
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(pitchLeft + 12, stumpsY),
      Offset(pitchLeft + 12, stumpsY + 28),
      wideLinePaint,
    );
    canvas.drawLine(
      Offset(pitchRight - 12, stumpsY),
      Offset(pitchRight - 12, stumpsY + 28),
      wideLinePaint,
    );

    // Stumps at top
    final double centerX = size.width * 0.5;
    for (int i = -1; i <= 1; i++) {
      canvas.drawCircle(
        Offset(centerX + i * 8.0, stumpsY),
        2.5,
        Paint()..color = const Color(0xFFFDE68A),
      );
    }

    if (points.length < 2) {
      return;
    }

    double wicketCenterX = 0.5;
    if (wicketOutline.isNotEmpty) {
      double sumX = 0;
      for (final Offset v in wicketOutline) {
        sumX += v.dx;
      }
      wicketCenterX = sumX / wicketOutline.length;
    }

    final int count = points.length;
    final List<Offset> topPositions = <Offset>[];
    for (int i = 0; i < count; i++) {
      final double progress = count <= 1 ? 1.0 : i / (count - 1);
      final double y = bowlerY - progress * (bowlerY - stumpsY);
      // Map normalized lateral offset relative to the marked wicket onto the pitch corridor.
      final double relX = (0.5 + (points[i].x - wicketCenterX) * 1.8).clamp(0.0, 1.0);
      final double x = pitchLeft + relX * (pitchRight - pitchLeft);
      topPositions.add(Offset(x, y));
    }

    final double clamped = flightProgress.clamp(0.0, 1.0);
    final double activeFloat = clamped * (count - 1);
    final int activeIdx = activeFloat.floor();
    final int nextIdx = (activeIdx + 1).clamp(0, count - 1);
    final double segT = activeFloat - activeIdx;
    final Offset ballPos = Offset.lerp(topPositions[activeIdx], topPositions[nextIdx], segT)!;

    final Path topPath = Path()..moveTo(topPositions.first.dx, topPositions.first.dy);
    for (int i = 1; i <= activeIdx; i++) {
      topPath.lineTo(topPositions[i].dx, topPositions[i].dy);
    }
    topPath.lineTo(ballPos.dx, ballPos.dy);
    canvas.drawPath(
      topPath,
      Paint()
        ..color = const Color(0xFFEF4444)
        ..strokeWidth = 2.4
        ..style = PaintingStyle.stroke,
    );

    canvas.drawCircle(ballPos, 5.0, Paint()..color = const Color(0xFFEF4444));

    final TextPainter hud = TextPainter(
      text: const TextSpan(
        text: 'TOP-DOWN PITCH MAP · LINE & SWING',
        style: TextStyle(
          color: Color(0xFF38BDF8),
          fontSize: 9,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.5,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    hud.paint(canvas, const Offset(10, 10));
  }

  @override
  bool shouldRepaint(HawkEye3DPainter oldDelegate) =>
      oldDelegate.flightProgress != flightProgress ||
      oldDelegate.viewMode != viewMode ||
      oldDelegate.yawRad != yawRad ||
      oldDelegate.pitchRad != pitchRad ||
      oldDelegate.lbwDecision != lbwDecision ||
      oldDelegate.bounced != bounced ||
      oldDelegate.ballHeightM != ballHeightM ||
      oldDelegate.ballLateralM != ballLateralM ||
      !listEquals(oldDelegate.points, points) ||
      !listEquals(oldDelegate.wicketOutline, wicketOutline);
}

/// Draws the saved ball path and the wicket on a plain pitch-coloured background.
///
/// Coordinates are fractions of the picture (0..1), so the drawing scales to any size.
class BallPathPainter extends CustomPainter {
  const BallPathPainter({
    required this.points,
    required this.wicketOutline,
    this.progress = 1,
    this.evidence,
  });

  final double progress;
  final Map<String, Object?>? evidence;

  final List<PathPoint> points;

  /// Corners of the wicket in the same 0..1 coordinates (empty when there is none).
  final List<Offset> wicketOutline;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect frame = Offset.zero & size;
    canvas.drawRect(frame, Paint()..color = AppColors.grassTint);

    final Paint grid = Paint()
      ..color = AppColors.outline
      ..strokeWidth = 1;
    for (int i = 1; i < 4; i++) {
      final double dx = size.width * i / 4;
      final double dy = size.height * i / 4;
      canvas.drawLine(Offset(dx, 0), Offset(dx, size.height), grid);
      canvas.drawLine(Offset(0, dy), Offset(size.width, dy), grid);
    }

    Offset scaled(Offset unit) => Offset(unit.dx * size.width, unit.dy * size.height);

    if (wicketOutline.length >= 3) {
      final Path path = Path()
        ..moveTo(scaled(wicketOutline.first).dx, scaled(wicketOutline.first).dy);
      for (final Offset corner in wicketOutline.skip(1)) {
        final Offset point = scaled(corner);
        path.lineTo(point.dx, point.dy);
      }
      path.close();
      canvas
        ..drawPath(path, Paint()..color = AppColors.creaseAmber.withValues(alpha: 0.35))
        ..drawPath(
          path,
          Paint()
            ..color = AppColors.creaseAmber
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
    }

    if (points.isEmpty) return;
    final double cutoff =
        points.first.timeMs + (points.last.timeMs - points.first.timeMs) * progress;
    final List<PathPoint> shown = points.where((p) => p.timeMs <= cutoff).toList();
    if (shown.length > 1) {
      final Path line = Path()..moveTo(points.first.x * size.width, points.first.y * size.height);
      for (final PathPoint point in shown.skip(1)) {
        line.lineTo(point.x * size.width, point.y * size.height);
      }
      canvas.drawPath(
        line,
        Paint()
          ..color = AppColors.ballRed.withValues(alpha: 0.5)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }

    final int last = points.length - 1;
    for (int i = 0; i < shown.length; i++) {
      final PathPoint point = points[i];
      final double growth = last == 0 ? 1 : i / last;
      final double radius = 3 + 4 * growth;
      canvas.drawCircle(
        Offset(point.x * size.width, point.y * size.height),
        radius,
        Paint()..color = AppColors.ballRed.withValues(alpha: 0.35 + 0.65 * point.confidence),
      );
    }

    Offset? marker(String key) {
      final Object? raw = evidence?[key];
      if (raw is! Map) return null;
      final Object? x = raw['x'];
      final Object? y = raw['y'];
      if (x is! num ||
          y is! num ||
          !x.isFinite ||
          !y.isFinite ||
          x < 0 ||
          x > 1 ||
          y < 0 ||
          y > 1) {
        return null;
      }
      return scaled(Offset(x.toDouble(), y.toDouble()));
    }

    if (progress >= 0.999) {
      final Offset? impact = marker('impact_point');
      final Offset? pitch = marker('bounce_point');
      final Offset? target = marker('projected_hit_point');
      final Paint ring = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5;
      if (pitch != null) canvas.drawCircle(pitch, 9, ring..color = AppColors.pitchGreenDark);
      if (impact != null) {
        canvas.drawCircle(impact, 10, ring..color = AppColors.brandPrimary);
        if (target != null) {
          final Offset vector = target - impact;
          final double length = vector.distance;
          for (double d = 0; d < length; d += 9) {
            canvas.drawLine(
              impact + vector * (d / length),
              impact + vector * (math.min(d + 5, length) / length),
              ring,
            );
          }
          canvas.drawCircle(target, 6, ring);
        }
      }
    }
    canvas.drawRect(
      frame.deflate(0.5),
      Paint()
        ..color = AppColors.outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(BallPathPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.evidence != evidence ||
      !listEquals(oldDelegate.points, points) ||
      !listEquals(oldDelegate.wicketOutline, wicketOutline);
}

/// The replay of the ball: a button to watch it when the camera kept one, nothing otherwise.
class _ReplayCard extends ConsumerStatefulWidget {
  const _ReplayCard({required this.matchId, required this.deliveryId});

  final String matchId;
  final String deliveryId;

  @override
  ConsumerState<_ReplayCard> createState() => _ReplayCardState();
}

class _ReplayCardState extends ConsumerState<_ReplayCard> {
  bool _downloading = false;
  String? _error;

  Future<void> _download(String remoteId) async {
    final ReplayStore? store = ref.read(replayStoreProvider);
    final ReplayApi? api = ref.read(replayApiProvider);
    if (store == null || api == null || _downloading) {
      return;
    }
    setState(() {
      _downloading = true;
      _error = null;
    });
    try {
      final String id = await downloadReplay(
        store: store,
        api: api,
        remoteId: remoteId,
        matchId: widget.matchId,
        deliveryId: widget.deliveryId,
      );
      if (!mounted) {
        return;
      }
      ref.invalidate(replayLookupProvider(widget.deliveryId));
      setState(() => _downloading = false);
      await context.push<void>(Routes.replay(widget.matchId, id));
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _downloading = false;
        _error = friendlyError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ReplayLookup? lookup = ref.watch(replayLookupProvider(widget.deliveryId)).valueOrNull;
    if (lookup == null || lookup.availability == ReplayAvailability.none) {
      return const SizedBox.shrink();
    }
    final String? replayId = lookup.replayId;
    if (replayId == null) {
      return const SizedBox.shrink();
    }
    final TextTheme text = Theme.of(context).textTheme;
    final bool local = lookup.availability == ReplayAvailability.onThisPhone;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Icon(Icons.replay_circle_filled_outlined, color: AppColors.pitchGreen),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      'Replay',
                      style: text.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                local
                    ? 'Watch the ball again with its path, the batter’s waist and shoulder lines '
                          'and the measured height.'
                    : 'The replay of this ball is saved online. Download it to watch it here.',
                style: text.bodySmall?.copyWith(color: AppColors.inkMuted),
              ),
              const SizedBox(height: AppSpacing.md),
              FilledButton.icon(
                onPressed: _downloading
                    ? null
                    : () {
                        if (local) {
                          unawaited(context.push<void>(Routes.replay(widget.matchId, replayId)));
                        } else {
                          unawaited(_download(replayId));
                        }
                      },
                icon: _downloading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Icon(local ? Icons.play_arrow : Icons.download),
                label: Text(local ? 'Watch the replay' : 'Download the replay'),
              ),
              if (_error != null) ...<Widget>[
                const SizedBox(height: AppSpacing.sm),
                MessageBanner(kind: BannerKind.error, message: _error!),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
