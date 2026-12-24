# Gully Umpire — Flutter app

Offline-first cricket scoring for gully cricket, with an umpire assistant that watches the delivery through the phone's
camera. The scoring works on Android and iOS; the live camera assistant is Android-only for now.

In replay, choose **Trace ball**, pause on a possible touch and select **Check direction here**. The comparison uses seven consecutive positions. Follow the [field instructions](../docs/FIELD_VALIDATION.md) for pitch setup and replay.

For multi-person tracking on Android, run `python tool/fetch_player_pose.py` before building in debug mode. See [setup and real-clip checks](../docs/BATTER_AND_PITCH_RESEARCH.md). The model runs offline. If unavailable, the app can still use single-person pose detection.

The app keeps every match in a database on the phone, so scoring works with no signal. When an account and a server
are configured it signs in, sends the changes in the background and can fetch matches onto a new phone.
The HTTP contract is [`../docs/API_CONTRACT.md`](../docs/API_CONTRACT.md); the scoring rules are
[`../docs/SCORING_RULES.md`](../docs/SCORING_RULES.md), and both the app and the backend are checked against the shared
vectors in `../docs/scoring_test_vectors.json`.

## Offline Android trial

On the offline home screen, tap **Try a practice over** and confirm. Each side gets two sample players and one over. The app saves the match locally and reuses its sample players on the next practice run. Choose **Start a new match** for custom names or house rules.

Set up the pose model above and the [optional local ball detector](../docs/BALL_MODEL.md#android-development-integration) for replay assistance. Run these commands from `frontend`.

```sh
flutter test --dart-define=GULLY_FIELD_TRIAL=true test/app/field_match_test.dart
flutter build apk --debug --dart-define=GULLY_FIELD_TRIAL=true
```

The debug flag bypasses server login and sync while using the live Android camera and enabling edge and LBW review. It leaves the normal configuration unchanged. The APK is at `build/app/outputs/flutter-apk/app-debug.apk`. This build shares the normal Android package name. Keep any existing local match data before switching builds. See the [apartment trial steps](../docs/FIELD_VALIDATION.md#quick-apartment-trial).

The automated match uses controlled camera inputs with real navigation, scoring, SQLite storage and replay files. Physical tracking, speed and decision accuracy require independent observations on a phone.

## Local Android detector experiment

The Android debug app can show gold ball detections during live play and rescan replays with **Find ball**. The model is a local, ignored file. See [setup and benchmark](../docs/BALL_MODEL.md#android-development-integration) for the export step, training overlap and limitations. The detector assists visual review only.

## Testing the Android assistant

See [field setup and replay instructions](../docs/FIELD_VALIDATION.md) and [real-video results and model credits](../docs/BALL_MODEL.md). Keep a human scorer. Continuous ball tracking still misses deliveries.

- For live play, face the striker from the bowling line and check the proposed wicket outline. The optional fast camera setting requests up to 60 fps on eligible phones. Confirm the playing distance before using automatic speed estimates.
- On a missed delivery, use **Missed ball? Keep recent frames** while recording. Open the replay and select **Trace ball** to inspect the ball manually.
- From Home, open **Review a recorded ball** for a short local clip. Select the start time, step between frames and use two measured lines for an average speed estimate.

## First run

Requires the Flutter SDK (Dart 3.9+, Flutter 3.35+) and, for tests, the system library `libsqlite3`.

```bash
cd frontend
python3 tool/bootstrap_platforms.py   # creates .env, android/ and ios/, applies the platform settings
flutter pub get
flutter analyze
flutter test
flutter run
```

`tool/bootstrap_platforms.py` is safe to run again (`--skip-create` when `android/` and `ios/` already exist). It adds the
camera permission, raises the minimum Android version to 24 (what the camera and body-pose plug-ins need) and tells you
about lines in an old `.env` that changed. If you prefer to do it by hand: `cp .env.example .env`, then
`flutter create . --project-name gully_umpire --org com.gullyumpire --platforms android,ios`, add the `INTERNET`,
`ACCESS_NETWORK_STATE` and `CAMERA` permissions to `android/app/src/main/AndroidManifest.xml` and set `minSdk` to 24 in
`android/app/build.gradle(.kts)`. **`.env` must exist**, because it is declared as an asset in `pubspec.yaml`.
The tests of the script itself: `python3 -m unittest discover -s tool`.

## Configuration (`.env`)

`.env` is bundled into the app, so it holds **non-secret values only**. Real secrets (JWT key, database password, Sentry
DSN) live in `backend/.env`. The only code that reads `.env` is `lib/core/config/app_config.dart`.

| Key | Meaning |
|---|---|
| `APP_ENV` | `development`, `staging` or `production` |
| `API_BASE_URL` | server address without `/api/v1`. Android emulator → `http://10.0.2.2:8000`, iOS simulator → `http://localhost:8000`. **Empty = local-only mode** (no account, no sync; not allowed in production) |
| `ENABLE_LIVE_CV` | the live camera umpire assistant (Android). On unless you set it to `false`, which makes the app a plain scorer |
| `DEV_SIMULATE_CV` | **development only**: play back simulated detections instead of using the camera. Everything it shows is labelled "Simulated". An old `ENABLE_MOCK_CV` line is ignored on purpose, so an old `.env` cannot switch the demo engine on |
| `ENABLE_EDGE_REVIEW`, `ENABLE_LBW_REVIEW` | review aids drawn from the tracked ball path (`ENABLE_LBW_REVIEW` also turns on the wicket-hit check). A match must also switch the rule on |
| `HTTP_TIMEOUT_SECONDS` | 3–120 |

A **production** build refuses to start unless `API_BASE_URL` is an `https://` address and `DEV_SIMULATE_CV` is `false`.
For a release build write a production `.env` first (for example in your CI), then `flutter build appbundle` or
`flutter build ipa`.

Plain `http://` is only allowed in debug and profile builds on Android; release builds are HTTPS-only.

## The umpire assistant (live camera)

The camera combines frame-by-frame motion with a small trained classifier that ranks moving patches.
Frames can be dropped when the phone is busy. The scorer remains responsible for every decision.

1. **Mark the wicket.** After the toss, place the phone behind the bowler facing the striker.
   Set the zoom and include the full batter. Tap the wicket, then drag the corners around the scoring
   area, including a chair or stack of bricks. Confirm the ball diameter for this match. For a Stumper,
   taped or other ball, measure its diameter between two books and enter it in millimetres.
   **Ground point** lets you tap the batting line on level ground after entering lens height and phone setback. Clear any saved distance to see it. Confirm the estimate after checking the error range.
   When both ends fit the same live view, switch on **Both lines visible** and tap the bowling line. The range is measured between the taps. Side views can disable speed.
   **Estimate pitch length** uses a standing player at the batting line. Pick their saved height or
   type it in centimetres. Enter how far the phone stands behind the bowling line in feet (blank
   means zero). Wait for a steady reading, verify the blue guide and tap **Use estimate for speed**
   before confirming the outline. A measured phone-to-batter distance overrides the estimate.
   Repeat setup after moving the phone. See the [field guide](../docs/FIELD_VALIDATION.md).
2. **Learn the scene.** Standby updates the background without tracking the ball or buffering replay pictures. Tap **Start delivery** before bowling. The background worker compares
   each brightness frame with both the previous picture and a longer-term background. It ranks moving
   patches and follows several possible paths with Kalman filters. A player, a shadow or another moving
   object can still distract it. See the [recorded-video results](../docs/BALL_MODEL.md#end-to-end-development-checks).
3. **Check the batter.** The Android debug build can check up to three poses near the wicket. Tap **Batter** during setup or expand the live camera and tap the striker’s chest to correct the guide. Enter each player's standing
   height and batting hand in team setup. Tap the striker above the camera to adjust them for this scoring
   session. The blue guide marks estimated head, shoulder, waist and foot positions. With improvised wickets,
   the app needs the player's height for metric decisions. Standard stumps allow a rough optical estimate.
4. **Decide from the path.** When a delivery ends, its path is turned into a height above the ground at the batter
   (using the ball's apparent size to estimate depth), whether and where it bounced, and how far to the side
   it passed. Those are compared with the batter's waist, shoulder and head and with the rules of the match to suggest
   *wide*, *no-ball* (height), and, when the review aids are on, edge / LBW / wicket-hit evidence.
5. **Replay.** If tracking misses a ball, tap **Missed ball? Keep recent frames** while recording.
   Open **Watch the replay** and step through the buffered pictures. This preserves up to three seconds
   of footage without a calculated path. When capture succeeds the app keeps a short replay (compressed brightness pictures plus the measurements). The
   replay screen draws the path, the bounce, the batter's lines and the wicket on top, with slow motion and *Go to the
   bounce* / *Go to the batter*. Scoring links the replay to the ball. Tap **Review** above the keypad
   or tap a ball in the over to open it again. Offline practice stays on this device. Signed-in accounts
   can upload replays in the background and download them on another phone.

Suggestions are only ever suggestions: the scorer decides, and every ball can be undone.

Things to know:

* A phone camera at ~30 pictures a second sees a fast ball only a few times. The 0.30 m height allowance is an unvalidated tuning parameter. Live suggestions require umpire review.
* A dark or low-contrast ball (a black ball at night) is tracked poorly. A white or bright ball against a darker
  background works best.
* **Speed needs the phone-to-batter distance.** The app fits the change in apparent ball size before
  the bounce. For the best scale, use a tape measure and enter the distance in feet. A confirmed
  camera estimate is available on supported Android phones for the current scan while the app is
  open. It needs a striker height and consistent framing. Without a usable distance or a clear enough
  track, speed stays off. Replay notes show which distance was available. Field accuracy is unverified.
* Edge review uses possible deflections and, with permission, short microphone peaks. Only the peak levels
  and derived evidence are retained for review. A sound alone cannot identify a bat touch.
* Open **Review ball path and signals** before scoring or tap a scored ball to review later. The camera
  path shows tracked positions. The 3D, side and top views illustrate the flight. Check no-ball, bat first,
  pad contact, pitching, impact and shot attempt yourself before recording LBW.
* If a bouncer limit is selected, check the bouncer box for the current delivery before scoring. A bouncer
  flag and a no-ball extra are separate decisions. Undoing a ball removes its contribution to the count.
* Moving the phone or a big change of light makes the assistant learn the scene again and asks you to check the stumps.
* `DEV_SIMULATE_CV=true` is for developing the screens without a camera. It is refused in production builds and its
  results always carry a "Simulated" badge.

See `../docs/SPEC_ADAPTATIONS.md` §5 for the design notes and the limits.

## Layout

```
lib/
├── main.dart            bootstrap only
├── app/                 App widget, router (routes.dart, app_router.dart), shell with the three tabs, theme
├── core/                config, DI wiring (di/), errors, utils, shared widgets
├── domain/              pure Dart: models, scoring engine, scorecard, decisions, setup rules
├── cv/                  pure Dart: contracts, geometry, tracking, scene scan, pipelines, the live tracker (cv/live,
│                        cv/vision, cv/tracking) and its camera / body-pose plug-in glue (cv/live/platform)
├── data/                local (sqflite), remote (dio), repositories, session, sync outbox, replay files and uploads
└── features/<feature>/  screens (presentation/) and the pure helpers beside them
test/                    mirrors lib/; test/support/ holds fixtures
tool/                    developer scripts
```

Dependencies point one way: `features` → `data` / `domain` / `cv` / `core`; `data` → `domain`; `domain` imports no Flutter
code. Naming and structure rules are in [`../docs/CONVENTIONS.md`](../docs/CONVENTIONS.md).

Screens: sign in / sign up, Home, Matches, New match, Toss, Mark the wicket, Live scoring (with the umpire camera),
Replay, Scorecard, Delivery review, Saved players, Profile and Sync issues.

## How data flows

1. Every change (a ball, an undo, a new player) is written to the local database and, in the same transaction, to an
   **outbox**.
2. The sync engine sends the outbox oldest-first in batches; the server answers per event. Accepted and duplicate events
   leave the outbox. A refused event waits on the *Sync issues* page and holds back later changes to the same match.
3. Network errors and server errors keep everything queued and retry with back-off.
4. Each account has its own database file, so signing in as someone else never mixes data. Signing out keeps the file.

## Useful commands

| Command | What it does |
|---|---|
| `make bootstrap` | `python3 tool/bootstrap_platforms.py` |
| `make check` | `flutter analyze` and `flutter test` |
| `make run` | `flutter run` |
| `dart format lib test` | format the code |
