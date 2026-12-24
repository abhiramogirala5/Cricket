import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gully_umpire/app/app.dart';
import 'package:gully_umpire/core/config/app_config.dart';
import 'package:gully_umpire/core/di/core_providers.dart';
import 'package:gully_umpire/data/local/local_database.dart';
import 'package:gully_umpire/data/local/local_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  testWidgets('offline match from a blank SQLite database through the first review', (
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
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appConfigProvider.overrideWithValue(
            const AppConfig(
              environment: AppEnvironment.development,
              apiBaseUrl: '',
              enableLiveCv: false,
            ),
          ),
          storeOpenerProvider.overrideWithValue((_) async => store),
        ],
        child: const GullyUmpireApp(),
      ),
    );
    var step = 'launch';
    Future<void> settle() async {
      await tester.pump();
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 5),
      );
      final error = tester.takeException();
      if (error != null) fail('After $step $error');
    }

    Future<void> tap(String label) async {
      step = label;
      final item = find.text(label).last;
      expect(item, findsOneWidget, reason: 'Missing $label');
      await tester.ensureVisible(item);
      await settle();
      await tester.tap(item);
      await settle();
    }

    await settle();
    tester.view.physicalSize = const Size(320, 640);
    await settle();
    await tap('Try a practice over');
    await tap('Cancel');
    expect(await store.matches(), isEmpty);
    await tap('Try a practice over');
    await tap('Create practice match');
    final practice = (await store.matches()).single;
    expect(practice.oversPerInnings, 1);
    expect(await store.matchPlayers(practice.id), hasLength(4));
    expect(find.text('Do the toss'), findsOneWidget);
    await tester.pageBack();
    tester.view.physicalSize = const Size(390, 1800);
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
    await tap('Start first innings');
    tester.view.physicalSize = const Size(390, 844);
    await settle();
    await tap('Choose the opening batters');
    await tap('Ravi');
    await tap('Vijay');
    await tap('Who bowls this over?');
    await tap('Rahul');
    await tap('4');
    final match = (await store.matches()).singleWhere((item) => item.id != practice.id);
    final innings = (await store.inningsOf(match.id)).single;
    final saved = (await store.deliveries(innings.id)).single;
    expect(saved.runsBat, 4);
    expect(saved.isVoided, false);
    for (final size in [const Size(320, 640), const Size(740, 360)]) {
      tester.view.physicalSize = size;
      await settle();
      expect(find.text('Wide').hitTestable(), findsOneWidget);
      expect(find.text('Leg bye').hitTestable(), findsOneWidget);
      expect(find.text('REVIEW').hitTestable(), findsOneWidget);
    }
    tester.view.physicalSize = const Size(390, 844);
    await settle();
    await tap('Review last ball (4)');
    expect(find.text('Ball review'), findsOneWidget);
    await tester.pageBack();
    await settle();
    expect(find.text('Live scoring'), findsOneWidget);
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
