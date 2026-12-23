import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gully_umpire/cv/engine/cv_engine.dart';
import 'package:gully_umpire/cv/live/ball_kind.dart';
import 'package:gully_umpire/features/live_camera/presentation/ball_size_picker.dart';
import 'package:gully_umpire/cv/pipelines/delivery_context.dart';
import 'package:gully_umpire/cv/tracking/ball_track_point.dart';
import 'package:gully_umpire/domain/decisions/decisions.dart';
import 'package:gully_umpire/features/home/presentation/home_screen.dart';
import 'package:gully_umpire/features/live_scoring/presentation/umpire_suggestion_card.dart';
import 'package:gully_umpire/features/review/presentation/delivery_review_screen.dart';

import '../../support/live_fixtures.dart';

void main() {
  Widget narrow(Widget body) => MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(child: SizedBox(width: 288, child: body)),
    ),
  );

  testWidgets('calibrate a stumper with a measured diameter on a narrow phone', (tester) async {
    BallKind selected = BallKind.tennisBall;
    await tester.pumpWidget(
      narrow(BallSizePicker(ball: selected, onChanged: (ball) => selected = ball)),
    );
    await tester.tap(find.text('Stumper, taped or other'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '0');
    await tester.tap(find.text('Use size'));
    await tester.pumpAndSettle();
    expect(find.text('Enter 30 to 120 mm'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '64');
    await tester.tap(find.text('Use size'));
    await tester.pumpAndSettle();
    expect(selected, BallKind.custom(64));
  });

  testWidgets('no camera evidence never confirms a legal dot', (tester) async {
    await tester.pumpWidget(
      narrow(
        UmpireSuggestionCard(
          analysis: makeLiveResult().analysis,
          onApply: (_) {},
          onDismiss: () {},
          onConfirmLegal: () {},
        ),
      ),
    );
    expect(find.text('CHECK BALL'), findsOneWidget);
    expect(find.text('Confirm Dot (0)'), findsNothing);
    expect(find.text('LEGAL BALL'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('edge review shows only measured levels and handles older data', (tester) async {
    await tester.pumpWidget(narrow(const EdgeSignal(evidence: {'audio_available': false})));
    expect(find.textContaining('No microphone samples'), findsOneWidget);
    await tester.pumpWidget(
      narrow(const EdgeSignal(evidence: {'audio_available': true, 'audio_score': 1.0})),
    );
    expect(find.text('Microphone peaks'), findsNothing);
    await tester.pumpWidget(
      narrow(EdgeSignal(evidence: {'peak_levels_10ms': List<int?>.filled(21, 0)..[10] = 225})),
    );
    await tester.pumpAndSettle();
    expect(find.text('Microphone peaks'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('review plays the camera path before scoring and labels reconstructions', (
    tester,
  ) async {
    final delivery = DeliveryAnalysis(
      trajectory: const [
        BallTrackPoint(timestampMs: 100, x: .4, y: .2, confidence: .9),
        BallTrackPoint(timestampMs: 160, x: .5, y: .4, confidence: .9),
        BallTrackPoint(timestampMs: 220, x: .6, y: .5, confidence: .9),
      ],
      decisions: [
        DeliveryDecision(
          type: DeliveryDecisionType.lbw,
          automatedResult: 'INCONCLUSIVE',
          confidence: 0,
          status: DecisionStatus.inconclusive,
          summary: 'Check',
          evidence: const {
            'impact_point': {'x': .6, 'y': .5},
            'projected_hit_point': {'x': .6, 'y': .5},
          },
        ),
      ],
      isMock: false,
      trackingConfidence: .9,
      poseConfidence: .8,
      samplingFps: 17,
      framesProcessed: 3,
      modelVersion: 'test',
    );
    await tester.pumpWidget(narrow(PendingReview(analysis: delivery, wicket: null)));
    expect(find.text('Unknown'), findsWidgets);
    await tester.ensureVisible(find.byTooltip('Play'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Play'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byTooltip('Pause'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Play'), findsOneWidget);
    await tester.ensureVisible(find.text('3D'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Illustration only'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('match launcher follows camera availability on a narrow phone', (tester) async {
    bool started = false;
    for (final mode in [CvMode.live, CvMode.scoreOnly]) {
      await tester.pumpWidget(
        narrow(
          MatchLauncher(greeting: 'Ready to play?', mode: mode, onStart: () => started = true),
        ),
      );
      expect(find.text('Wicket'), mode == CvMode.live ? findsOneWidget : findsNothing);
      await tester.tap(find.text('Start a new match'));
      expect(started, isTrue);
      expect(tester.takeException(), isNull);
    }
  });
}
