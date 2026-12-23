// Run explicitly with flutter test --no-pub tool/sync_roundtrip_test.dart.
// Dart and FastAPI use separate temporary SQLite databases. No network is used.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gully_umpire/core/utils/id_generator.dart';
import 'package:gully_umpire/data/remote/api_client.dart';
import 'package:gully_umpire/data/remote/auth_api.dart';
import 'package:gully_umpire/data/remote/remote_read_api.dart';
import 'package:gully_umpire/data/remote/sync_api.dart';
import 'package:gully_umpire/data/repositories/match_repository.dart';
import 'package:gully_umpire/data/repositories/repository_inputs.dart';
import 'package:gully_umpire/data/session/session_keeper.dart';
import 'package:gully_umpire/data/session/session_models.dart';
import 'package:gully_umpire/data/session/session_storage.dart';
import 'package:gully_umpire/data/sync/restore_service.dart';
import 'package:gully_umpire/data/sync/sync_engine.dart';
import 'package:gully_umpire/domain/decisions/decisions.dart';
import 'package:gully_umpire/domain/models/models.dart';
import 'package:gully_umpire/domain/sync/sync.dart';

import '../test/data/remote/scripted_adapter.dart';
import '../test/data/repositories/match_repository_test.dart'
    show Game, basicInput, scanFor, wicketFor;
import '../test/support/data_test_support.dart';

void main() {
  test(
    'two innings, review and undo survive FastAPI sync, duplicate retry and restore',
    () async {
      final python = File(
        Platform.isWindows
            ? '../backend/.venv/Scripts/python.exe'
            : '../backend/.venv/bin/python',
      );
      final process = await Process.start(
        python.existsSync()
            ? python.absolute.path
            : (Platform.isWindows ? 'python' : 'python3'),
        ['-m', 'tests.roundtrip'],
        workingDirectory: '../backend',
        environment: {'PYTHONUTF8': '1'},
      );
      final errors = process.stderr.transform(utf8.decoder).join();
      final lines = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      );
      addTearDown(() async {
        await process.stdin.close();
        final exit = await process.exitCode.timeout(
          const Duration(seconds: 10),
          onTimeout: () {
            process.kill();
            return -1;
          },
        );
        await lines.cancel();
        expect(exit, 0, reason: await errors);
      });
      final adapter = ScriptedAdapter((request) async {
        process.stdin.writeln(
          jsonEncode({
            'method': request.method,
            'url': request.uri.toString(),
            'headers': {
              'Content-Type': 'application/json',
              if (request.headers.containsKey('Authorization'))
                'Authorization': request.headers['Authorization'],
            },
            'body': request.data,
          }),
        );
        if (!await lines.moveNext()) fail(await errors);
        final reply = jsonDecode(lines.current) as List<Object?>;
        return textReply(reply.first! as int, reply.last! as String);
      });
      final keeper = SessionKeeper(MemorySessionStorage());
      addTearDown(keeper.dispose);
      final ids = UuidGenerator();
      final client = ApiClient(
        baseUrl: 'http://test/api/v1',
        session: keeper,
        ids: ids,
        dio: Dio()..httpClientAdapter = adapter,
      );
      addTearDown(client.close);
      final auth = await AccountApi(client).register(
        email: 'trial@example.com',
        password: 'offline trial password',
        displayName: 'Scorer',
      );
      await keeper.save(StoredSession(tokens: auth.tokens, user: auth.user));
      final phone = await openMemoryStore();
      addTearDown(phone.close);
      final clock = FakeClock();
      final repo = MatchRepository(
        store: phone,
        clock: clock,
        ids: ids,
        syncEnabled: true,
      );
      final match = await repo.createMatch(basicInput(overs: 1));
      final id = match.match.id;
      await repo.recordToss(
        matchId: id,
        callChoice: TossSide.heads,
        result: TossSide.heads,
        winnerTeamId: match.teamA.id,
        winnerDecision: TossDecision.bat,
      );
      final scan = scanFor(id, id: ids.newId());
      final wicket = wicketFor(id, scan.id, id: ids.newId());
      await repo.saveScan(matchId: id, scan: scan, wicket: wicket);
      DeliveryDraft ball(Game g, int runs) => DeliveryDraft(
        strikerId: g.batters.first,
        nonStrikerId: g.batters[1],
        bowlerId: g.bowlers.first,
        runsBat: runs,
        wicketDetectionId: wicket.id,
      );
      final first = Game(
        match,
        await repo.startInnings(matchId: id, battingTeamId: match.teamA.id),
      );
      await repo.recordDelivery(
        inningsId: first.innings.id,
        draft: ball(first, 6),
      );
      await repo.undoLastDelivery(first.innings.id, reason: 'Correction');
      final scored = await repo.recordDelivery(
        inningsId: first.innings.id,
        draft: ball(first, 4),
        decisions: const [
          DecisionInput(
            type: DeliveryDecisionType.edge,
            status: DecisionStatus.inconclusive,
            source: DecisionSource.aiAssist,
            evidence: {'sample': true},
          ),
        ],
        trajectory: const TrajectoryInput(
          samplingFps: 30,
          points: [
            [0, .5, .2, .9],
            [33, .55, .4, .8],
          ],
          modelVersion: 'trial',
        ),
      );
      await repo.closeInnings(first.innings.id);
      final second = Game(
        match,
        await repo.startInnings(matchId: id, battingTeamId: match.teamB.id),
      );
      await repo.recordDelivery(
        inningsId: second.innings.id,
        draft: ball(second, 6),
      );
      await repo.completeMatch(id);
      final events = await phone.allOutboxEvents();
      final api = HttpSyncApi(client);
      final engine = SyncEngine(store: phone, api: api, clock: clock);
      addTearDown(engine.dispose);
      final run = await engine.syncNow();
      expect(
        run.accepted,
        events.length,
        reason: (await phone.failedOutboxEvents())
            .map((e) => '${e.entityType}: ${e.errorMessage}')
            .join('\n'),
      );
      expect(
        adapter.paths.where((p) => p.endsWith('/sync/push')),
        hasLength(1),
      );
      final retry = await api.push(events);
      expect(
        retry.results.map((r) => r.status),
        everyElement(SyncResultStatus.duplicate),
      );
      final other = await openMemoryStore();
      addTearDown(other.close);
      final restore = RestoreService(
        store: other,
        api: HttpRemoteReadApi(client),
      );
      expect((await restore.restoreMissing()).matchesRestored, 1);
      final restored = (await other.bundle(id))!;
      expect(restored.match.winnerTeamId, match.teamB.id);
      expect(restored.innings.map((i) => i.totalRuns), [4, 6]);
      expect(restored.deliveriesOf(first.innings.id).first.isVoided, isTrue);
      expect(restored.players.length, 6);
      expect(restored.toss!.winnerTeamId, match.teamA.id);
      expect(restored.wicketDetections.single.id, wicket.id);
      expect(restored.decisions.single.evidence, {'sample': true});
      expect(
        (await other.trajectoryOfDelivery(scored.id))!.pointsCompressed,
        hasLength(2),
      );
      expect(await other.pendingOutboxCount(), 0);
    },
  );
}
