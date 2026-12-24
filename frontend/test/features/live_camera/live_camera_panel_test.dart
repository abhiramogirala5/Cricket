import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gully_umpire/core/di/live_providers.dart';
import 'package:gully_umpire/cv/live/live_analysis.dart';
import 'package:gully_umpire/features/live_camera/presentation/live_camera_panel.dart';

import '../../support/live_fixtures.dart';
import '../../support/flight_fixtures.dart';

void main() {
  late List<String> log;
  late List<FakeFrameSource> cameras;
  late List<FakeLiveSession> sessions;
  late List<bool> awake;

  setUp(() {
    log = <String>[];
    cameras = <FakeFrameSource>[];
    sessions = <FakeLiveSession>[];
    awake = <bool>[];
  });

  Widget buildPanel({
    required LiveInputs inputs,
    required void Function(LiveDeliveryResult) onDelivery,
    Future<void> Function()? onMarkStumps,
    bool awaitingScore = false,
  }) {
    return ProviderScope(
      overrides: [
        frameSourceOpenerProvider.overrideWithValue(() async {
          final FakeFrameSource camera = FakeFrameSource('camera${cameras.length + 1}', log);
          cameras.add(camera);
          log.add('${camera.name}.open');
          return camera;
        }),
        liveSessionOpenerProvider.overrideWithValue((LiveInputs given) async {
          final FakeLiveSession session = FakeLiveSession(
            'session${sessions.length + 1}',
            log,
            given,
          );
          sessions.add(session);
          log.add('${session.name}.open');
          return session;
        }),
        keepAwakeProvider.overrideWithValue((bool enabled) async {
          awake.add(enabled);
        }),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LiveCameraPanel(
              matchId: 'match-1',
              awaitingScore: awaitingScore,
              inputs: inputs,
              onDelivery: onDelivery,
              onMarkStumps: onMarkStumps ?? () async {},
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('a marked wicket never fills in an absent distance or re-arms over a review', (
    tester,
  ) async {
    final input = makeLiveInputs().copyWith(wicket: wicketOutline());
    await tester.pumpWidget(buildPanel(inputs: input, awaitingScore: true, onDelivery: (_) {}));
    await tester.pumpAndSettle();
    expect(sessions.single.inputs.cameraToBatterM, isNull);
    expect(sessions.single.inputs.trackDeliveries, isFalse);
    expect(find.text('START DELIVERY'), findsNothing);
    expect(find.textContaining('Score or dismiss'), findsOneWidget);
  });

  testWidgets('starts with tracking disarmed and shows START DELIVERY button', (
    WidgetTester tester,
  ) async {
    final LiveInputs inputs = makeLiveInputs();
    LiveDeliveryResult? delivered;

    await tester.pumpWidget(
      buildPanel(inputs: inputs, onDelivery: (LiveDeliveryResult r) => delivered = r),
    );
    await tester.pumpAndSettle();

    // Verify session was opened with trackDeliveries == false
    expect(sessions, hasLength(1));
    expect(sessions.single.inputs.trackDeliveries, isFalse);

    // Verify Standby status and Start Delivery button
    expect(find.text('Standby (Tap Start)'), findsOneWidget);
    expect(find.text('START DELIVERY'), findsOneWidget);
    expect(delivered, isNull);
  });

  testWidgets('a large delivery label remains tappable on a narrow phone', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(buildPanel(inputs: makeLiveInputs(), onDelivery: (_) {}));
    await tester.pumpAndSettle();
    await tester.tap(find.text('START DELIVERY'));
    await tester.pump();
    expect(sessions.single.inputs.trackDeliveries, isTrue);
    expect(find.text('Cancel').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping START DELIVERY arms tracking with countdown and cancel button', (
    WidgetTester tester,
  ) async {
    final LiveInputs inputs = makeLiveInputs();
    LiveDeliveryResult? delivered;

    await tester.pumpWidget(
      buildPanel(inputs: inputs, onDelivery: (LiveDeliveryResult r) => delivered = r),
    );
    await tester.pumpAndSettle();

    // Tap Start Delivery
    await tester.tap(find.text('START DELIVERY'));
    await tester.pump();

    // Verify armed state UI
    expect(find.textContaining('RECORDING DELIVERY'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);

    // Verify session received trackDeliveries == true
    expect(sessions.single.inputs.trackDeliveries, isTrue);

    await tester.ensureVisible(find.text('Missed ball? Keep recent frames'));
    await tester.tap(find.text('Missed ball? Keep recent frames'));
    await tester.pump();
    expect(sessions.single.replayRequests, 1);
    expect(find.text('Preparing replay…'), findsOneWidget);
    await tester.ensureVisible(find.text('Cancel'));
    // Tap Cancel
    await tester.tap(find.text('Cancel'));
    await tester.pump();

    // Returns to standby
    expect(find.text('START DELIVERY'), findsOneWidget);
    expect(sessions.single.inputs.trackDeliveries, isFalse);
    expect(delivered, isNull);
  });

  testWidgets('receiving a delivery invokes onDelivery and automatically disarms', (
    WidgetTester tester,
  ) async {
    final LiveInputs inputs = makeLiveInputs();
    LiveDeliveryResult? delivered;

    await tester.pumpWidget(
      buildPanel(inputs: inputs, onDelivery: (LiveDeliveryResult r) => delivered = r),
    );
    await tester.pumpAndSettle();

    // Tap Start Delivery
    await tester.tap(find.text('START DELIVERY'));
    await tester.pump();

    expect(sessions.single.inputs.trackDeliveries, isTrue);

    // Simulate delivery result arriving from camera session
    final LiveDeliveryResult result = makeLiveResult();
    sessions.single.resultController.add(result);
    await tester.pump();

    // Verify delivery callback received result
    expect(delivered, equals(result));

    // Verify automatically disarmed back to Standby and Start Delivery button returns
    expect(find.text('START DELIVERY'), findsOneWidget);
    expect(sessions.single.inputs.trackDeliveries, isFalse);
  });

  testWidgets('delivery window timeout automatically disarms tracking', (
    WidgetTester tester,
  ) async {
    final LiveInputs inputs = makeLiveInputs();
    LiveDeliveryResult? delivered;

    await tester.pumpWidget(
      buildPanel(inputs: inputs, onDelivery: (LiveDeliveryResult r) => delivered = r),
    );
    await tester.pumpAndSettle();

    // Tap Start Delivery
    await tester.tap(find.text('START DELIVERY'));
    await tester.pump();
    expect(sessions.single.inputs.trackDeliveries, isTrue);

    // Fast-forward 8 seconds to trigger timeout
    await tester.pump(const Duration(seconds: 8));

    // Verify automatically disarmed after timeout and snackbar displayed
    expect(find.text('START DELIVERY'), findsOneWidget);
    expect(sessions.single.inputs.trackDeliveries, isFalse);
    expect(delivered, isNull);
    expect(find.textContaining('Delivery timed out'), findsOneWidget);
  });

  testWidgets('continuous auto-arm mode automatically re-arms after delivery cooldown', (
    WidgetTester tester,
  ) async {
    final LiveInputs inputs = makeLiveInputs();
    LiveDeliveryResult? delivered;

    await tester.pumpWidget(
      buildPanel(inputs: inputs, onDelivery: (LiveDeliveryResult r) => delivered = r),
    );
    await tester.pumpAndSettle();

    // Toggle continuous auto-arm mode switch
    await tester.tap(find.byType(Switch));
    await tester.pump();

    // Verify armed in continuous mode
    expect(find.textContaining('CONTINUOUS TRACKING'), findsOneWidget);
    expect(sessions.single.inputs.trackDeliveries, isTrue);

    // Simulate delivery result arriving
    final LiveDeliveryResult result = makeLiveResult();
    sessions.single.resultController.add(result);
    await tester.pump();

    expect(delivered, equals(result));
    // Verify auto-rearming cooldown state
    expect(find.textContaining('Auto-arming next ball'), findsOneWidget);
    expect(sessions.single.inputs.trackDeliveries, isFalse);

    // Fast-forward 3 seconds for turnaround cooldown
    await tester.pump(const Duration(seconds: 3));

    // Verify automatically re-armed without manual intervention
    expect(find.textContaining('CONTINUOUS TRACKING'), findsOneWidget);
    expect(sessions.single.inputs.trackDeliveries, isTrue);
  });
}
