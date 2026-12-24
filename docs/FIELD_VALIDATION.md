# Gully Umpire field validation and release checklist

**Development status on 24 December 2026** — Suitable for a supervised Android trial with a human scorer. Camera accuracy and reliability in real matches remain unmeasured. No held-out phone recordings with independent decisions, contact times and speeds were supplied. The live pipeline version is `live-hybrid-6`. See [current model checks](BALL_MODEL.md) for real-video results and limitations.

## Quick apartment trial

If the camera misses a delivery, tap **Keep recent frames** as soon as the ball passes, while recording is still active. In the replay, use **Find ball** for gold rings. If that misses the ball, choose **Trace ball**, mark the ball on two pictures 2–12 frames apart within half a second, then tap **Track between marks**. Review the blue rings against the actual ball. Speed needs two measured line crossings and a normal-speed recording. Check it separately against a reference reading.

Use the [six-delivery worksheet](apartment-trial.csv) to record your first observations. It has two rows per attempt so a missed ball still counts. Replace the sample device and wicket names as needed. Use a soft ball and start with the phone fixed behind the bowling line. The manual phone-to-batter field accepts **10 to 130 feet**. If you have less space, clear the distance, skip speed checks and concentrate on the score and replay.

Write the observer's answer in `truth` before looking at the app. Use 1 for a wide or edge and 0 for a clear negative. In `prediction`, record the app's original suggestion before correcting the score. Use 1 for a positive suggestion, 0 for a negative and `INCONCLUSIVE` or a blank for a missed track or a review with no clear answer. Remove unused rows or rows where the observer cannot establish the answer. Copy the two rows with a new attempt number for every extra ball. See [scoring the field trial](#scoring-the-field-trial) for the reporting command.

Use the offline Android debug build described in the [app README](../frontend/README.md). It uses local storage and skips server sign-in and sync. Keep the app installed to retain local trial data. Use the real camera in a clear area, with a stationary phone outside the path of the ball. Ask everyone in view for permission before recording.

1. Turn on airplane mode. Choose **Try a practice over** and then **Create practice match**. The app saves two sample players per team locally and reuses them for future practice matches. Each innings lasts up to six legal balls or one wicket. To use your own roster or house rules, choose **Start a new match** instead. Complete the toss, mark the wicket and check all four corners. Enter the measured phone-to-batter distance if available and set the striker’s standing height.
2. Allow camera access, then microphone access for edge review. Check the expanded preview for the microphone signal and the batter guide. Start with **Start delivery** for each attempt.
3. Try gentle deliveries with a clear path, a wide, a bounce, a visible bat contact and a clear miss. Check the path and any audio against what two people saw. Skip dangerous deliveries. A change in direction or a sound alone cannot confirm an edge. A single camera may leave LBW inconclusive.
4. Save the score and tap **Review** or the ball in the over strip. Open the replay, step through frames and try **Trace ball**. Return, undo and score again. Try **Auto-start after scoring** and confirm the next ball starts only when the previous review is cleared. Background the app and reopen it. Check framing again before continuing.
5. Change one thing at a time, such as ball, wicket, lighting or phone position. Recalibrate after moving the phone. Compare the ground estimate with a tape measurement. Check speed only against an independent reading. An unmeasured speed is unverified.

| Attempt | Ball and wicket | What people saw | App suggestion or missed track | Replay saved | Notes |
| --- | --- | --- | --- | --- | --- |
| 1 | | | | | |

Keep missed deliveries and inconclusive calls in the count. A short session can identify problems but cannot establish an accuracy percentage for other settings.

## Using it on a street, in a courtyard or at a turf

1. Add the teams, enter standing heights and batting hands, and agree on house rules. Choose Cricket (72 mm), Tennis (67 mm) or **Stumper, taped or other** during wicket setup. Measure the outside diameter between two books in millimetres, including any tape. The supported input range is 30–120 mm. The choice is saved locally for that match. It calibrates geometry and does not guarantee tracking.
2. Do the toss. Mount the phone behind the bowler facing the striker. On eligible phones, choose **Fast camera** to request up to 60 fps. Set zoom and keep the full batter in view. Hold steady for a suggestion from two matching frames, or tap the wicket. Check the suggested object type and drag all four corners around the area that counts as a hit. A chair seat, a stack of bricks or a painted patch can each have different scoring boundaries. The umpire defines them.
3. For speed, enter a tape measurement from the phone to the batting line in feet or use **Estimate pitch length** below. A saved measurement takes priority. Clear it for automatic estimation. Leave both unset to score without speed. Repeat setup after moving the phone, rotating it, changing zoom or switching ends.
4. Select the batters and bowler. Tap the striker above the camera to correct height and hand during the scoring session. These edits expire when the screen closes. Watch the blue guide and make sure it follows the striker. If it follows a keeper or bowler, expand the camera and tap the striker’s chest. Reframe if the guide is still wrong. Keep a human scorer in control if the ball is hard to see.
5. Start a delivery. Check the suggestion and open **Review ball path and signals** or the actual replay before scoring. If tracking misses a delivery, tap **Missed ball? Keep recent frames** while recording, before the countdown expires. This requests up to three seconds of buffered video, limited by phone memory and frame rate. Tap **Watch the replay** to step frame by frame. The camera waits on the current ball. With a bouncer limit, mark or clear the bouncer checkbox, then score the correct extra separately. Tap a ball in the over strip to review it later. Undo the last delivery and rescore to correct it.

## Measuring a ground point during setup

1. Place the rear lens directly over or behind the bowling line, pointing along a flat pitch. Mark the wicket. Choose **Batter** to tap the striker’s chest if the blue guide is wrong.
2. Clear any saved distance to reveal **Ground point**. Enter the lens height above the surface in centimetres and the phone’s setback behind the bowling line in feet. Tap the centre of the batting line at ground level. The top of a chair or brick cannot serve as the ground point.
3. Fine-tune the marker with the arrows. Check the horizontal distance, sensitivity range and pitch length. Tap **Use ground estimate** only after checking the line. The app can show approximate standing height when a player stands upright there. Verify that height separately. A declared striker height and consistent view are required for speed with an estimated range.
4. Record the measured phone range, pitch, height, angle, phone model, missed readings and any wrong player selections. Repeat with a keeper, a moving bowler, low wickets, slopes, changing light and different pitch lengths. Do not treat results on a slope as a valid level-plane measurement. See [the evaluation notes](BATTER_AND_PITCH_RESEARCH.md).

### When both playing lines are visible

After tapping the batting line near the wicket in **Ground point**, turn on **Both lines visible**. Tap the centre of the bowling line in the same stationary view. Yellow marks the batting end. Cyan marks the bowling end. The phone projects both rays onto the same ground plane and measures between them. This replaces the setback field. Turn the switch off to replace the first tap. The [pinhole projection](https://docs.opencv.org/4.x/d9/d0c/group__calib3d.html) uses Android lens and gravity data. Oblique views may give a distance while speed stays disabled. No metric result is available from an arbitrary imported clip with unknown scale.

### Checking a possible deflection

Use **Trace ball** in a saved or imported replay. **Find ball** is available in the Android development build. Pause on the suspected contact picture and select **Check direction here**. The comparison needs three positions before, one at and three after the selected picture. When the app offers **Go to seven visible points**, use it to return to an uninterrupted section of the trace. Check that the middle picture actually shows the suspected contact. If the suggestions are missing or inconsistent, mark all seven by hand and return to the middle picture. Dashed pink shows the incoming direction extended, blue follows the next three points. A sideways break can prompt review of pad contact, camera movement or bounce. No edge or dismissal is awarded. See [the measurement notes](BALL_MODEL.md).

## Reviewing an existing clip on Android

Open **Review a recorded ball** from Home, enter the start time in seconds just before release and choose a local video. The system picker gives the app access to that clip. The decoder extracts a silent greyscale segment for local playback, limited to four seconds, 180 frames or approximately 28 MiB of raw image data, whichever comes first. The app removes the temporary file after conversion. The original is unchanged. If the delivery is cut short, choose a later start. Some phone decoders may be unable to output compatible frames.

In the Android debug app, select **Find ball** to scan the replay offline. The progress bar shows how many frames have been checked. **First detection** jumps to the earliest gold ring. Gaps mean the model did not establish a position. Treat all gold rings as suggestions and check them against the original. Colour detections from live capture are also available under **Trace ball** when their source frames were saved. Model positions do not change the match result.

In an imported clip or a match replay, choose **Trace ball**, pinch to zoom and tap a visible ball to mark it and advance. Use the forward button to skip hidden frames. The overlay leaves gaps and clears when you exit. **Original replay** returns to the unmarked view. No trace changes the match.

To time the delivery, use normal-speed footage and mark the ball as it crosses two visible lines at least four frame intervals apart. Enter the measured distance between the first and last marks in metres. The estimate uses the frame timestamps and shows sensitivity to a timing shift of the first and last frame intervals combined. It measures average speed along the pitch. Perspective, dropped frames, variable capture rate, edited slow motion and incorrect lines can distort it. Imported recordings have no automatic pitch scale, pose, audio or umpiring decisions.

## Estimating the playing distance

1. Agree on the bowling and batting lines. For a wicket-to-wicket measurement use those two locations instead. Keep the phone steady on the line through the two targets, facing the batter from behind the bowler and clear of play. Use the rear camera. Keep the screen level sideways. The setup follows moderate up or down tilt. A side view, diagonal view or a moving phone can give a wrong distance.
2. Set the zoom before marking the wicket. Ask one player of known height to stand upright at the far line with their feet and head visible. Select their height from the roster or enter it in centimetres. Check the blue guide. If it follows the keeper, clear the area and try again. On a long pitch zoom in enough to resolve the full player. A chair or bricks only locate the target.
3. Enter how many feet the phone is behind the bowling line. Blank means zero. The app estimates horizontal phone-to-player distance and subtracts that setback for the line-to-line pitch length. A single image cannot tell the phone's offset from an unseen line. There is no fixed regulation-length assumption.
4. Wait for five stable pose readings. Check both distances before tapping **Use estimate for speed**, then **Confirm outline**. A tape measurement is preferable. The estimate stays in memory for this wicket scan. It expires when the app exits or the account changes. The app checks framing and striker scale again for speed. A new scan is needed after a detected change of view. A saved replay can show the original calibration in its notes.
5. If camera data is missing, the view is unsuitable or the player cannot be seen clearly, use a tape measure or skip speed. This workflow runs while the app records. Old clips without a reliable scale, camera pose and lens information cannot be calibrated this way.

### How to verify distance

The Android path uses the selected rear camera's [lens and active sensor dimensions](https://developer.android.com/reference/android/hardware/camera2/CameraCharacteristics) and [gravity readings](https://developer.android.com/reference/android/hardware/SensorEvent). It requires one reported focal length. It assumes a centred sensor crop, known zoom and a nearly centred, upright player. The difference between the vertical slopes of the foot and head rays gives standing height divided by horizontal range. The head is estimated from the nose. Posture, incorrect height, lens switching, stabilisation, digital cropping, sideways displacement and camera motion can bias every reading in the same direction.

The current guards include 3–40 m phone range, at least 2 m between lines, tilt within 22°, roll within 5°, at least 100 pixels of player height and a minimum 600 ms sampling window. For speed the extra distance uncertainty allowance is 15% for an optical estimate versus 4% for manual entry. These are engineering settings. Neither percentage is a measured error bound.

Before relying on this feature, measure several short, medium and full-length setups with a tape. Include offsets of zero and several feet, varied phone heights, portrait and landscape frames, different zoom settings and several phone models. Record the estimate before checking the tape. Count failures to return an estimate and compare both distances separately. Use one CSV identifier per independent setup. Regression tests use projected geometry and controlled inputs. There is no physical-device distance benchmark yet.

## What the evidence supports

| Feature | Method | Residual limitation |
| --- | --- | --- |
| Wicket | Optical proposal, confirmed polygon and camera-motion tracking | A proposal can be a fallback shape. The app cannot infer local chair or brick rules. Occlusion and phone motion can displace the outline. |
| Striker | MediaPipe pose near the marked area, ML Kit fallback on platform failure, standing-height input and median samples | The scorekeeper selects the player. The app has no identity verification. Optical scale without entered height is restricted to standard stumps and assumes a standard crease offset. Enter height even for stumps if dimensions differ. |
| Wide | Height-based reach, wicket position and handedness. Unknown hand uses symmetric reach. | This is a local reach rule. It cannot read a chalk wide line, infer every shot or establish every touch. Check movement and contact. |
| High full toss and bouncer | Bounce estimate, waist at 55% of standing height, shoulders at 82%, head and configured limits | These are approximations. The 0.30 m uncertainty setting is unvalidated. Front-foot no-balls require a person. |
| Edge | A change of direction and optional microphone peaks. The chart uses 10 ms bins around possible contact. | Sound propagation is estimated when distance is known. Phone buffering and background noise can shift peaks. A sound alone cannot identify bat, pad, ground or glove. The app has no commercial UltraEdge integration. |
| LBW and wicket hit | Post-bounce image-plane projection and marked target, reviewed by a person | Depth, earlier bat contact, actual pad impact and shot intent remain unresolved. The other camera angles are illustrations. A missed track cannot establish a dismissal. |
| Speed | Fit to apparent size before the bounce, with measured or confirmed estimated phone range and a known ball size | Blur, small diameters, timing and scale errors affect the estimate. Compare with a synchronized reference over the same flight segment. No radar accuracy claim. |
| Review and scoring | Human confirmation, undo, saved evidence and optional compressed replay | A missed capture may leave no replay. Exercise storage, interruption and sync on physical devices. |

## Initial recorded-video check with `live-motion-4`

The [16 December research and resolution comparison](TRACKING_RESEARCH.md) includes the follow-up nine-run test, source frame checks and the cricket label audit.

I ran three original [public cricket test clips](https://github.com/hemanth-sunkireddy/Cricket-Ball-Tracking/tree/HEAD/test_dataset) through the Dart vision worker. The clips use distant views with players and graphics. They are useful for finding tracking failures. They do not substitute for local phone footage or labelled match data.

| Clip | Decoded frames | Automatic captures before changes | Automatic captures after changes | Frames decoded from manual replay |
| --- | ---: | ---: | ---: | ---: |
| 1.mp4 | 31 | 0 | 0 | 31 |
| 8.mov | 209 | 2 | 0 | 109 |
| 12.mov | 138 | 1 | 0 | 109 |

The initial tracks included stationary player details and abrupt jumps between unrelated points. The updated detector checks for recent motion inside each candidate and requires movement over several observations. The false captures were suppressed. **The revised tracker still missed all three deliveries.** A candidate or short trail is insufficient for a call. The replay fallback was requested at clip end and every returned frame was decoded. Its window can exclude an earlier delivery, so tap it promptly. Short clips may also end before the automatic quiet period. The worker has no access to the batter pose or audio in this check. Neither edge accuracy nor a particular ball type was verified. Keep manual scoring available throughout a match.

To reproduce with any short local video, install OpenCV for Python and run `python tool/check_clip.py path/to/clip.mp4` from `frontend` with Dart on PATH. Use `--dart` to point at the Flutter SDK's Dart executable if required. The tool decodes luminance frames and timestamps and runs the same worker as the phone, without live scheduling drops. It writes a temporary raw file of approximately width × height × frame count bytes. The JSON output separates candidate frames, completed tracks and manual replay frame counts. Validate every returned path against the actual video. No public footage is bundled.

For a small possible edge, the assistant checks the path near the batter after any detected bounce. It fits six preceding observations and requires successive deviations on the same side beyond the estimated tracking noise. The prompt is for review only. It cannot distinguish bat, pad, glove, natural movement or some tracking errors. This fallback is disabled when the bounce is uncertain, the frame gaps are too large or the track is weak. The thresholds are provisional.

## Field protocol

Choose acceptance tolerances and minimum coverage per feature before collecting results. Keep a separate evaluation set split by venue, session, device and batter. Do not tune thresholds on it. Record the app version, match rules, calibration, lighting, surface and ball type for each session. Use consented footage and keep identifying information out of the CSV.

- Collect complete overs, including untracked balls and quiet negatives. Include close boundaries, left- and right-handed batters, varied heights, crouches, occlusions, bystanders, camera bumps, short pitches, night lighting and net shadows.
- Obtain independent labels before inspecting app results. Have two reviewers resolve disagreements against synchronized side and end-on footage. Use a measured scale for stance and height, marked polygons for target overlap, separately timed contact audio for edges and radar or timed gates for speed. For LBW, evaluate the projected hit separately from the human dismissal call.
- Compare frozen assistant results before scorer overrides. Keep blanks for missing readings, inconclusive calls, ambiguous reviews and tracking failures. Separate disputed ground truth and report how often it occurs. Count spurious detections between real deliveries separately.
- Repeat on slower Android hardware. Log dropped frames, thermal slowdown, battery use, camera and mic permission denial, offline score and replay recovery, app backgrounding, over changes and the second innings. Verify edits and replays survive reconnecting on a second device.

### Scoring the field trial

Run `python tool/field_accuracy.py field.csv` from `frontend`. The tool uses Python's standard library. This illustrative CSV shows the input layout. Its rows are fictional.

```csv
session,ball,venue,device,wicket,feature,truth,prediction
s1,1,street,phoneA,chair,wide,0,0
s1,1,street,phoneA,chair,edge,1,INCONCLUSIVE
s1,1,street,phoneA,chair,speed_kmh,62.1,59.8
s1,2,street,phoneA,chair,wide,1,
```

Use one row per eligible delivery and feature. Ball IDs must be unique within a session, including illegal balls. The tool accepts binary `wide`, `height_no_ball`, `bouncer`, `edge`, `lbw` and `wicket_hit` labels. For `lbw`, label projected interception with the target, using only cases where the reference can resolve it. Keep the final dismissal decision separate. Measurements use `pitch_m` (line to line), `camera_m` (phone to batting line), `speed_kmh`, `height_cm`, `stance_cm` (signed from wicket centre, positive to image right), or `wicket_iou` (truth 1, prediction the intersection-over-union of marked and reference polygons). Label compilation is external to the app.

Coverage reports the fraction answered. `correct_all` includes every eligible example in the denominator. Review precision, recall, false calls, missed positives and errors by device, venue and wicket. For measurements inspect mean absolute error, systematic bias and the 95th percentile absolute error. The tool cannot find eligible balls omitted entirely from the CSV. Reconcile the manifest with an independent ball count.

For a single binary metric with independent representative trials and zero errors or abstentions, the one-sided 95% exact lower bound is `0.05 ** (1 / n)`. Reaching 99.99% on that bound needs at least **29,956** such trials for that metric. Consecutive frames and deliveries from the same match are correlated. Use session-level uncertainty estimates and adequate positive examples in each critical subgroup. A pooled percentage cannot establish performance for each feature or phone.

## Open training data candidates

- [Cricket Dataset by Cricket Ball Tracking DATASET](https://universe.roboflow.com/cricket-ball-tracking-dataset/cricket-dataset-z2wkt) lists 7,452 images, ball and stump classes, and CC BY 4.0. Audit small-ball labels and duplicate frames before splitting.
- [Cricket bat keypoints by trainmatricx](https://huggingface.co/datasets/trainmatricx/cricket-bat-keypoint-detection) lists an MIT license. Bat landmarks could help restrict contact candidates. They do not label acoustic edges.
- [Open Images V7](https://storage.googleapis.com/openimages/web/download_v7.html) provides general object annotations for a baseline. Check individual image provenance, attribution and license terms before reuse.

These are research candidates for comparison with the [local patch classifier](BALL_MODEL.md). Verify redistribution rights and domain coverage before training. None of these sources establishes accuracy for improvised wickets, field audio, LBW or speed. Collect separate local labels. Compare a lightweight ball detector plus temporal tracking against the existing pipeline on identical held-out clips, including battery cost and abstentions. For unresolved depth or contact, test a synchronized side camera or a nearer microphone against the single-phone baseline.

## Engineering checks

On 24 December 2026, Flutter analysis reported no issues. All 1,569 Flutter checks passed with the offline trial flag, including the separate FastAPI round-trip test. The backend suite passed 529 tests on SQLite. Ruff, strict mypy on the backend app and 23 Python tool tests also passed.

The scoring tests check the keypad and review controls at 320 × 640 and 740 × 360 logical pixels. A separate test checks the camera start button at 160% text size. Additional checks cover replay cleanup after scoring, oversized files, a decimal comma in the distance field, and standby followed by an armed synthetic delivery.

Standby still learns the background and updates the batter guide. It skips ball detection, path tracking and replay buffering. In two desktop runs after the build, median standby processing time in the Dart tracker fell from 0.657 to 0.530 ms per frame and from 0.714 to 0.586 ms per frame compared with commit `a2c4270`. Each run alternated the order of the two implementations over ten trials, timing 360 frames after 40 warm-up frames per trial. Inputs were the same 180 × 320 synthetic frames with noise, a moving rectangle and a moving disc. This measures the tracker alone. Phone battery use, camera frame rate and tracking accuracy remain unmeasured.

### Integration checks without recordings

From `frontend`, after installing the backend development dependencies in `backend/.venv`, run

```sh
flutter test --no-pub --dart-define=GULLY_FIELD_TRIAL=true test tool/sync_roundtrip_test.dart
```

The extra test uses a private subprocess and FastAPI's in-memory ASGI transport. It registers a temporary scorer, creates two squads, saves a toss and wicket, undoes a six, scores a four with a decision and a path, and completes a successful chase. The test sends the offline queue in one push, repeats it to verify duplicate handling and restores the match to an empty phone database. It checks the winner, both totals, the voided ball, player count, toss, wicket, evidence and trajectory. The test opens no network port and uses no configured server credentials.

| Scenario | Previous behaviour | Verified behaviour |
| --- | --- | --- |
| Register a new account | Register and read three empty lists | One registration request. Existing-account login and manual restore still fetch data. |
| A 100-event push exceeds the request limit but 50 events fit | One rejected request and 100 individual retries | One rejected request and two ordered 50-event retries |
| Server checks duplicate IDs for a normal 100-event push | 100 ledger reads | One ledger read. An integrity error still triggers a separate race check. |
| Two expired requests return at different times | A second token rotation was possible | One shared rotation, including a late response |
| Server confirms the replay is already stored | Announce and complete | One announcement after checking the returned replay details |
| Load a match's player profiles | One query per player | One SQLite join for the entire squad |
| Server inserts a ball | Two reads of the innings delivery history | One read under the innings lock, then include the new ball when computing totals |
| Score a ball with a pending replay | Link the replay after committing the score | Commit the score and link together in SQLite |

The offline build skips account requests and sync. The Android debug APK was checked for a valid signature and copies of both local model files. The real camera, audio timing, sensor calibration, live Supabase uploads, PostgreSQL and iOS still require separate validation. Deleting a match removes replay records and cancels queued uploads. File removal is best effort after database commit. A storage failure or a transfer already in flight can leave a file behind.

The camera workflow check runs the app with a controlled frame source and session. It goes through team creation, toss, wicket marking, pause and resume, chair selection, a 67 mm tennis ball, 30 ft of measured range, a 170 cm right-handed batter and delivery arming. Known motion and pose samples feed the interpreter. The app writes an encoded replay and a four to local storage, opens the saved review, releases the camera, reads the replay, returns to scoring and voids the original delivery on undo. The test verifies that wide, no-ball, edge and LBW rules reach the session. It cannot measure real sensor behaviour or decision accuracy.

The bowler's figures now wrap below the name after a layout overflow at 390 logical pixels. The sign-in screen and home now share a cricket theme. There has been no usability study with players.

The previous unsigned release APK was built with development configuration before the recorded-video changes. A fresh production build and physical phone checks are still needed.

## Release checks

- The working configuration is development. Use production configuration with a real HTTPS endpoint and simulation off before distribution. Live camera analysis currently runs on supported Android devices. Other platforms provide scoring.
- Android release signing uses an untracked `frontend/android/key.properties` file with `storeFile`, `storePassword`, `keyAlias` and `keyPassword`. The path is relative to the Android root or absolute. Without this file the release is unsigned. Keep signing material private. Verify the intended Android application ID and existing key lineage before an update.
- Run the backend suite against staging PostgreSQL, verify replay storage and expiry, and test actual upgrade and restore flows. Confirm retention, deletion and consent procedures for replay images and derived microphone peaks.
- The builds reported a Kotlin plugin compatibility warning for `package_info_plus` and `wakelock_plus`. Recheck both before upgrading Flutter. Release also warned about a missing Cupertino icon font and obsolete Java 8 source and target settings in dependencies. Check system controls and icons in a device smoke test.
