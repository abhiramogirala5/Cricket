import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gully_umpire/app/app.dart';
import 'package:gully_umpire/core/config/app_config.dart';
import 'package:gully_umpire/core/di/core_providers.dart';
import 'package:gully_umpire/core/di/cv_providers.dart';
import 'package:gully_umpire/core/di/live_providers.dart';
import 'package:gully_umpire/cv/device/device_policy.dart';
import 'package:gully_umpire/cv/live/live_analysis.dart';
import 'package:gully_umpire/cv/live/replay_codec.dart';
import 'package:gully_umpire/cv/live/replay_meta.dart';
import 'package:gully_umpire/data/local/local_database.dart';
import 'package:gully_umpire/data/local/local_store.dart';
import 'package:gully_umpire/domain/decisions/wicket_family.dart';
import 'package:gully_umpire/features/live_camera/presentation/camera_distance_field.dart';
import 'package:gully_umpire/features/live_camera/presentation/live_camera_panel.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../cv/live/live_analysis_test.dart' show captureOf, tinyPack;
import '../support/flight_fixtures.dart';
import '../support/live_fixtures.dart';

void main() {
  if (const bool.fromEnvironment('GULLY_FIELD_TRIAL')) {
    test('trial launch bypasses the server and enables real local analysis', () async {
      final config = await AppConfig.load();
      expect(config.apiBaseUrl, isEmpty);
      expect(config.simulateCv, isFalse);
      expect(config.enableLiveCv && config.enableLbwReview && config.enableEdgeReview, isTrue);
    });
  }
  testWidgets('offline camera match carries setup through scoring, saved replay, review and undo', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    sqfliteFfiInit();
    final db = await tester.runAsync(
      () => LocalDatabase.open(factory: databaseFactoryFfiNoIsolate, path: inMemoryDatabasePath),
    );
    final store = LocalStore(db!);
    final folder = Directory.systemTemp.createTempSync('gu_field_');
    addTearDown(() => folder.deleteSync(recursive: true));
    final log = <String>[];
    final sources = <FakeFrameSource>[];
    final sessions = <FakeLiveSession>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appConfigProvider.overrideWithValue(AppConfig.fieldTrial),
          liveCameraSupportedProvider.overrideWithValue(true),
          deviceProfileProvider.overrideWithValue(DeviceProfile.mid),
          keepAwakeProvider.overrideWithValue((_) async {}),
          replayDirectoryResolverProvider.overrideWithValue((_) async => folder),
          frameSourceOpenerProvider.overrideWithValue(() async {
            final camera = FakeFrameSource('camera${sources.length}', log);
            sources.add(camera);
            return camera;
          }),
          liveSessionOpenerProvider.overrideWithValue((inputs) async {
            final session = FakeLiveSession('session${sessions.length}', log, inputs);
            sessions.add(session);
            return session;
          }),
          storeOpenerProvider.overrideWithValue((_) async => store),
        ],
        child: const GullyUmpireApp(),
      ),
    );
    var step = 'launch';
    Future<void> settle() async {
      await tester.pump();
      for (int i = 0; i < 50 && tester.binding.hasScheduledFrame; i++) {
        if (i > 5) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 12)));
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
      if (tester.binding.hasScheduledFrame) fail('Still animating after $step $log');
    }

    Future<void> tap(String label) async {
      step = label;
      expect(find.text(label), findsWidgets, reason: 'Missing $label');
      final item = find.text(label).last;
      expect(item, findsOneWidget, reason: 'Missing $label');
      await tester.ensureVisible(item);
      await settle();
      await tester.tap(item);
      await settle();
    }

    await settle();
    await tap('Start a new match');
    const names = ['Hawks', 'Ravi', 'Vijay', 'Kings', 'Viraj', 'Rahul'];
    for (int i = 0; i < names.length; i++) {
      await tester.enterText(find.byType(TextField).at(i + 2), names[i]);
    }
    await tap('Create match');
    await tap('Do the toss');
    await tap('Tossed a real coin? Select outcome directly');
    await tap('Real coin: Heads');
    await tap('Save Toss & Continue');
    await tap('Mark the wicket');
    expect(sessions.single.inputs.trackDeliveries, isFalse);
    step = 'camera resume';
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(milliseconds: 20));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle();
    expect(sources.first.disposed, isTrue, reason: log.toString());
    expect(sources.length, 2, reason: log.toString());
    await tap('Find wicket');
    await tap('Chair');
    await tap('Tennis ball · 67 mm');
    final distance = find.descendant(
      of: find.byType(CameraDistanceField),
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(distance);
    await tester.enterText(distance, '30');
    await settle();
    await tap('Confirm outline');
    expect(sources.last.disposed, isTrue);
    await tap('Start first innings');
    tester.view.physicalSize = const Size(390, 844);
    await settle();
    await tap('Choose the opening batters');
    await tap('Ravi');
    await tap('Vijay');
    await tap('Who bowls this over?');
    await tap('Rahul');
    expect(find.byType(LiveCameraPanel), findsOneWidget);
    expect(sessions.last.inputs.wicketFamily, WicketFamily.chair);
    expect(sessions.last.inputs.cameraToBatterM, closeTo(9.144, .001));
    expect(sessions.last.inputs.ballKind.diameterMm, 67);
    expect(sessions.last.inputs.rules.edgeReviewEnabled, isTrue);
    expect(sessions.last.inputs.rules.lbwReviewEnabled, isTrue);
    expect(sessions.last.inputs.rules.wideEnabled, isTrue);
    expect(sessions.last.inputs.rules.noBallEnabled, isTrue);
    final profile = find.textContaining('Set standing height');
    await tester.ensureVisible(profile);
    await tester.tap(profile);
    await settle();
    await tap('Right');
    await tester.enterText(find.byType(TextField).last, '170');
    await tap('Save');
    expect(sessions.last.inputs.hasDeclaredHeight, isTrue);
    expect(sessions.last.inputs.batsmanHeightM, 1.70);
    final start = find.text('START DELIVERY');
    await tester.ensureVisible(start);
    await tester.pumpAndSettle();
    await tester.tap(start);
    await tester.pump();
    expect(sessions.last.inputs.trackDeliveries, isTrue);
    // Exercise the interpreter, encoded replay, SQLite and app routing. Only
    // hardware inputs are controlled here, not a claim about field accuracy.
    final result = await analyseLiveDelivery(
      decoded: captureOf(flight(), replay: tinyPack()),
      poses: standingBatter(),
      inputs: sessions.last.inputs,
      nowMs: 1200,
    );
    expect(result.analysis.isMock, isFalse);
    expect(result.analysis.decisions, isNotEmpty);
    sessions.last.resultController.add(result);
    await tester.pump();
    Future<void> waitFor(Finder item) async {
      for (int i = 0; i < 60 && item.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(item, findsWidgets, reason: step);
    }

    await settle();
    await waitFor(find.text('Watch the replay'));
    expect(sessions.last.inputs.trackDeliveries, isFalse);
    expect(find.text('Camera review').hitTestable(), findsOneWidget);
    expect(find.text('Watch the replay').hitTestable(), findsOneWidget);
    expect(find.text('Review ball path and signals'), findsOneWidget);
    await tap('4');
    final match = (await store.matches()).single;
    final innings = (await store.inningsOf(match.id)).single;
    final saved = (await store.deliveries(innings.id)).single;
    expect(saved.runsBat, 4);
    expect(saved.isVoided, false);
    await waitFor(find.text('REVIEW'));
    final active = sources.last;
    await tap('REVIEW');
    expect(find.text('Ball review'), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect(active.disposed, isTrue, reason: log.toString());
    await waitFor(find.text('Watch the replay'));
    final file = folder.listSync().whereType<File>().single;
    final pack = ReplayReader.parse(file.readAsBytesSync());
    expect(ReplayMeta.fromJson(pack.meta!).ballKind, 'TENNIS_BALL');
    await tester.ensureVisible(find.text('Watch the replay'));
    await tester.pumpAndSettle();
    step = 'open saved replay';
    await tester.tap(find.text('Watch the replay'));
    await tester.pump();
    await waitFor(find.text('Trace ball'));
    await settle();
    await tester.pageBack();
    await settle();
    await tester.pageBack();
    await settle();
    expect(find.text('Live scoring'), findsOneWidget);
    expect(sources.last.disposed, isFalse);
    await tester.tap(find.byTooltip('Undo the last ball'));
    await settle();
    await tap('Undo ball');
    final undone = (await store.deliveries(innings.id)).single;
    expect(undone.id, saved.id);
    expect(undone.isVoided, true);
    expect(find.text('Review last ball (4)'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
