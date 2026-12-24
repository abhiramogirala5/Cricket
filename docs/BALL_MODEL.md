# Ball tracking in the Android development build

24 December 2026 · `live-hybrid-6`

## Android development integration

The Android debug build uses the Skalya-23 YOLOv8n checkpoint for visual review and a disagreement check. A model position cannot trigger an umpiring call or supply a speed. If at least three exactly paired frames disagree and those account for at least two thirds of all pairs, the app withholds speed and asks for manual scoring. Disagreement means the centres differ by over two observed motion diameters and over 2% of frame height. This conservative check has no measured field error rate. When there are too few paired observations the original motion and batter checks still apply.

- In a live match the mid and high device profiles send upright-corrected NV21 colour frames to a background Android worker during the armed delivery. Only one model request is outstanding at a time. The original motion worker continues separately. Gold dots in the expanded camera preview show accepted observations. Slow phones may not produce enough observations for a trail.
- Live observations are paired only to frames that made it into the replay, using the original frame timestamp before smoothing. **Trace ball** shows these gold rings. A result still pending when the delivery closes can be omitted.
- **Find ball** tries a mirrored view when a greyscale frame lacks a primary box. It maps the winning view back to the original image before tracking. This adapts [test-time augmentation](https://github.com/ultralytics/yolov5/issues/303). A difficult replay can take nearly twice as many inference passes. Live colour uses one pass and skips frames the motion worker dropped. **Stop scan** keeps the last completed results.
- **Trace ball** lets you mark two frames 2–12 intervals apart within 500 ms. **Track between marks** compares real image patches to both marks using [normalized correlation](https://github.com/opencv/opencv/blob/4.x/modules/imgproc/src/templmatch.cpp). Blue rings show distinctive matches near the line between marks. Check them visually. This method can lose a bounce, a blurred ball or a ball against a similar background. These rings never feed contact analysis, timing or scoring.
- Inference requires no server or model download. An unavailable model leaves manual tracing and the motion worker operational. Loading or running this network on a phone has not been timed. The 12,109,718-byte graph and the ONNX Runtime libraries are debug-only. The complete debug APK includes all supported ABIs.

### Association and visual review

The [Android detector](../frontend/android/app/src/debug/java/com/gullyumpire/gully_umpire/CricketDetector.java) now retains up to six distinct candidates per picture after suppressing nearby duplicates. The [tracker](../frontend/lib/cv/tracking/cricket_track.dart) adapts the high and low confidence passes from [ByteTrack](https://arxiv.org/abs/2110.06864) and its [reference implementation](https://github.com/FoundationVision/ByteTrack/blob/main/yolox/tracker/byte_tracker.py). The implementation is local Dart and Java. Tiny balls can move farther than their width between pictures, so association uses Kalman prediction, apparent diameter, distance and elapsed time. The primary pass needs three consistent measurements before showing a trail. Colour scores of at least 0.25 and replay scores of at least 0.40 are primary. Several lower scores (at least 0.10 or 0.18 respectively) can be recovered between the same two strong anchors. Each frame needs a unique candidate that agrees with the expected position and size. The display uses the measured centre. Predicted centres are never drawn as observations. Ties, prolonged gaps and stationary distractions can leave blank frames.

The [seven-picture comparison](../frontend/lib/cv/tracking/contact_window.dart) uses the idea of separating flight at a possible event from [this ball trajectory study](https://lukaszgrad.github.io/soccer-ball3d/). It is a new 2D image-space test. The reviewer chooses the pivot. The app compares a smooth quadratic with a continuous fit that allows one velocity change. Both have three parameters per coordinate. The change must improve the fit and show sustained sideways displacement above estimated noise. All seven positions must be consecutive and from one source. Missing points, low motion or unreliable timing can leave the answer inconclusive. An apparent turn cannot identify bat contact, glove contact, a bounce or camera movement. No projected point contributes to speed, umpiring decisions or score.

### Real footage checks on 24 December

The final Android Java detector, replay codec and Dart tracker were run on the same four sequences described below. A centre inside the labelled rectangle counts as a hit. Unlabelled images are excluded. The 30 fps indexing assumption only orders the pictures for association. **These are development results with training overlap.** They do not measure phone throughput or decision accuracy.

| Sequence | Labelled | Colour hits | Earlier replay hits | Updated replay hits |
| --- | ---: | ---: | ---: | ---: |
| Bowler3 | 54 | 32 | 12 | 18 |
| Bowler4 | 59 | 44 | 34 | 38 |
| Bowler5 | 6 | 5 | 3 | 3 |
| Bowler6 | 63 | 51 | 38 | 47 |
| Total | 182 | 132 | 87 | 106 |

The final tracker missed 50 colour and 76 replay positions. Neither pass put a selected centre outside a labelled box. The raw replay top primary box had 108 hits and one outside. An alternate [train3 ONNX model](https://github.com/kushagra3204/Cricket-Ball-Trajectory-Prediction/tree/247ec12cc1e12933838ea447252674355b3a33ca/runs/detect/train3/weights) gave 5 hits and 55 outside with its top box at a 0.25 threshold on the original images letterboxed to 640 square. Just three correct points survived association. The alternative weights are excluded from the build.

The motion worker completed no automatic deliveries on these sequences or on the three separate match videos below. Full-frame replay detection also produced no confirmed tracks in those match videos at 640 × 360. In a guided check on `1.mp4`, tapping the visible ball on pictures 2 and 8 yielded five intermediate matches, checked visually. This example was used during development. Across Bowler3, 4 and 6, using labelled centres every six pictures as anchors, the same guided search found 17 of 139 eligible intermediate labels, with no outside centres. This is a short-gap aid and can often leave frames blank.

**Speed remains unverified.** The [3D-track method](https://github.com/Raghaverma/3D-track) also needs a measured distance for its time-of-flight estimate. No paired radar data were available. For live depth estimates the app checks how far the fitted slope would move if each individual observation were removed. A single influential box can now suppress an unstable estimate. For imported clips, confirm real-time playback of the original file before entering a measured distance. The average uses the actual timestamp difference. The displayed range moves the endpoints by one frame in each direction using the surrounding timestamps, with the available neighbour at clip edges. It excludes uncertainty in the distance or the exact crossing point.

### Desktop baseline on 21 December

The Android Java detector ran with ONNX Runtime 1.22.0 on a desktop JVM. Each supplied image was converted to 1280 × 720 NV21 with 90° rotation, plus a separate 360 × 640 luminance pass through the Dart replay encoder and decoder. The model uses an 832-pixel long side, bilinear luma and stride-32 padding. Times use source indices at an assumed 30 fps. The scoring script checks the actual selected centre against the labelled rectangle. Two images without boxes are excluded. A low-score recovery counts only if the measured centre is inside the label.

| Sequence | Labelled | Colour inside | Colour missed | Replay inside | Replay missed |
| --- | ---: | ---: | ---: | ---: | ---: |
| Bowler3 | 54 | 32 | 22 | 12 | 42 |
| Bowler4 | 59 | 44 | 15 | 34 | 25 |
| Bowler5 | 6 | 5 | 1 | 3 | 3 |
| Bowler6 | 63 | 51 | 12 | 38 | 25 |
| Total | 182 | 132 | 50 | 87 | 95 |

The tracked centres had zero out-of-box results on these labelled frames. Nine colour points and five replay points used the second pass. Before tracking, the top primary candidate yielded 126 inside and one outside in colour and 92 inside and one outside in replay. Filtering can remove good observations too. The previous single-box tracker had 30 colour and 11 replay matches on Bowler3. The sequences overlap training and development. These figures cannot establish field accuracy, false positives in empty scenes, identification during an entire delivery or phone throughput. The network is a cricket YOLO checkpoint. No trained TrackNetV4 network is included.

### Rebuilding locally

Use the DATA layout and pinned `skalya.pt` linked below. The converter uses the comparison script's digest checks. From `frontend` with PyTorch, Ultralytics, NumPy, OpenCV, ONNX and ONNX Runtime installed, run the following.

```sh
python tool/export_cricket_detector.py DATA
flutter build apk --debug
```

For the desktop check place the ONNX Runtime 1.22.0 Java jar in DATA as `ort.jar`. On Windows use Python, Dart and a JDK with compatible native ONNX Runtime libraries. This desktop run compiled with JDK 17 and executed with JDK 26.0.2. The local JDK 17 runtime could not initialise the Windows ONNX library. The test never runs model repository scripts.

```powershell
javac -cp DATA/ort.jar -d DATA android/app/src/main/java/com/gullyumpire/gully_umpire/BallEngine.java android/app/src/debug/java/com/gullyumpire/gully_umpire/CricketDetector.java tool/CheckCricketDetector.java
foreach ($group in 'Bowler3', 'Bowler4', 'Bowler5', 'Bowler6') {
    python tool/check_android_detector.py DATA --group $group --cache DATA/association
}
dart tool/benchmark_tracks.dart DATA/association
flutter test --dart-define=REAL_CLIP=DATA/1.mp4 tool/real_replay_test.dart
```

The generated model is ignored by Git. The Skalya snapshot has no verified reuse licence. Keep this experiment local pending rights review and check upstream terms before distribution.

## Baseline motion worker

**A human scorer is still needed.** The system finds some ball positions, but the real clips below yielded no completed automatic deliveries. Treat all suggested calls and visual reconstructions as review aids. A small change in direction may be tracking noise or contact with a pad. It cannot prove bat contact.

## How it works

The worker looks for recent movement against an adaptive background. It scores shape, size, contrast and fill on a reduced image. For up to 18 promising patches per mask a small network checks a 9 × 9 grid of samples from the original luminance plane. It can change a candidate's rank by up to 0.14. It cannot create missing observations. The six highest ranked distinct primary observations go to the tracker.

A second search for compact local changes can help an established path across one frame. It must fit both the size and predicted motion. It cannot initiate a path or supply consecutive recovery points. Tests during development found a spurious 13-point path with zero points inside the labelled ball when this second search could independently initiate a delivery. That path no longer completes. The tracker also checks movement consistency and apparent shrinkage before accepting a flight from a camera behind the bowler.

The 81 → 32 → 16 → 1 classifier uses 3,169 float32 values, or 12,676 bytes of raw weights. This excludes encoding, buffers, app code and the separate pose detector. It runs locally in Dart and needs no network connection or model download. There is extra computation per candidate. Phone latency, heat, power and frame loss require hardware measurements. The default live camera request is 30 fps. The optional 60 fps request on higher profiles raises the replay buffer limit from 24 to 42 MiB. These limits do not include other app memory. Unsupported camera requests may fall back to 30. Use the processed frame rate on the live screen.

## Training material and credit

Both datasets carry [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) in the downloaded dataset metadata. No original images or third-party repository code are included in this model. Changes include luminance conversion, crops, resizing, shifts, scale, rotation and polarity augmentation, mining background patches and learning new weights.

- [Cricket Ball Detection](https://universe.roboflow.com/object-detection/cricket-ball-detection) by object-detection, provided by Roboflow, exported 28 May 2022. [Source snapshot](https://github.com/Hitarth-Kothari/Cricket_ball_detection/tree/029b44ed6ca04084869c9edec015e57a72c598de/Data). The CSV includes 175 annotations, with variants of the same source frames.
- [Cricket_Ball v2](https://universe.roboflow.com/cricketball-sqfmg/cricket_ball-coxn8/dataset/2) by cricketball-sqfmg, hosted on Roboflow. [Source snapshot](https://github.com/Skalya-23/ai-fastbowling-analysis/tree/0a95cbe0a5c2d77c3a889e505f431a81b02d3691/datasets/cricket_ball2). The snapshot contains 184 images, including two without boxes. All Bowler3 frames were excluded from fitting the network.

Keep attribution with the app. Credits are also in Profile under **About this app**. Confirm the underlying video rights and player consent before distributing a model or sharing images.

## Reproducing the experiment

From `frontend`, use Python with NumPy, OpenCV and CPU PyTorch. Store [the first repository archive](https://codeload.github.com/Hitarth-Kothari/Cricket_ball_detection/zip/029b44ed6ca04084869c9edec015e57a72c598de) as `DATA/patches.zip`. Copy the second snapshot's `datasets/cricket_ball2` folder under `DATA/datasets`, preserving the train, valid and test folders. Keep video data outside the app. Training replaces the Dart weights unless an alternate `--output` is supplied.

```sh
python tool/train_ball.py DATA --output candidate_weights.dart
python tool/check_bowler.py DATA --group Bowler3
python tool/check_clip.py 1.mp4 8.mov 12.mov --long-side 640 --long-side 960 --long-side 1280
```

The checks use the app's checked-in weights with Dart on PATH. The training run used 303 labelled images and 21,543 patches. For the excluded group, at threshold 0.5 the classifier recognised 33 of 54 already centred ball patches and accepted 88 of 648 sampled background patches. The background labels are inferred from distance to the supplied annotations. This test gives the classifier the position and approximate diameter. Finding a ball in an entire frame is much harder.

## End-to-end development checks

The Bowler3 files are sorted numerically with original index gaps. Timestamps are unavailable, so the check assumes 30 fps. This sequence includes the ball in hand and has no batter or match decision labels. It informed tracker changes and is no longer an independent evaluation set. A hit means a candidate centre falls inside a supplied box.

| Bowler3, 54 labelled frames | First candidate hits | Any of six hits | Complete deliveries |
| --- | ---: | ---: | ---: |
| Motion only | 2 | 3 | 0 |
| Motion and appearance | 3 | 3 | 0 |

Using [three public videos](https://github.com/hemanth-sunkireddy/Cricket-Ball-Tracking/tree/b0f1002694944abaedfe659bded72e1715c46faa/test_dataset), the worker completed zero automatic deliveries across nine runs. A candidate may be a moving player. Frame counts below do not measure accuracy.

| Video | Frames | Candidate frames at targets 640 / 960 / 1280 | Manual replay frames at 640 |
| --- | ---: | ---: | ---: |
| 1.mp4 | 31 | 29 / 29 / 29 | 31 |
| 8.mov | 209 | 113 / 123 / 152 | 109 |
| 12.mov | 138 | 99 / 99 / 101 | 109 |

Separately, 31, 128 and 128 frames from these videos were decoded by OpenCV and sent through the imported-clip packer and replay reader. All 287 timestamps matched and reconstructed brightness values stayed within the codec limit of four levels. Android document picking, hardware decoding, live capture and sensor synchronisation remain unverified on a phone.

The next useful training target is full-frame ball localisation across multiple adjacent images, with source-separated footage from actual games. See [tracking research](TRACKING_RESEARCH.md) and the [field protocol](FIELD_VALIDATION.md). No percentage for real match calls follows from these checks.

## Can we reuse a public cricket model?

I tested three published YOLOv8n checkpoints on the desktop using the same input preparation and scoring method for each model. This is a detector comparison. It does not test the authors' Python trackers, continuous delivery accuracy, phone throughput or umpiring decisions. This initial comparison preceded the local Skalya debug integration above.

| Checkpoint | Bowler3 at 640 | At 960 | At 1280 | Longest consecutive hits at 1280 | Other stills at 640 |
| --- | ---: | ---: | ---: | ---: | ---: |
| [ashishgimekar](https://huggingface.co/ashishgimekar/cricket-ball-yolo) | 0 / 2 / 52 | 2 / 13 / 39 | 3 / 46 / 5 | 2 | 62 / 0 / 11 |
| [Edgefleet](https://github.com/13himanshukumar/edgefleet_ball_tracking/tree/7be43ab14294d7a769a0fba6bb043c2ea9c5b9d9) | 0 / 0 / 54 | 0 / 0 / 54 | 0 / 2 / 52 | 0 | 19 / 2 / 52 |
| [Skalya](https://github.com/Skalya-23/ai-fastbowling-analysis/tree/0a95cbe0a5c2d77c3a889e505f431a81b02d3691) | 18 / 0 / 36 | 32 / 1 / 21 | 41 / 1 / 12 | 14 | 3 / 1 / 69 |

Entries give correct centres / wrong centres / no detection. The inputs are RGB, letterboxed to a square of the indicated side. The highest scoring raw box must score at least 0.25 and have its centre inside the annotation to count as correct. A missing source frame breaks a run. The 54 frames include the ball in hand. The other 73 images are one variant per filename group from the 416-pixel Cricket Ball Detection archive above. They do not form a video and are not guaranteed independent of any model's training. At 1280 the still-image results were 43 / 11 / 19, 14 / 6 / 53 and 0 / 2 / 71 respectively.

**Training overlap matters.** Skalya's checkpoint names the same cricket_ball2 training configuration. Of 54 labelled Bowler3 images, 33 are in its train directory, 14 in validation and only seven in test. At 1280, hits split 25/33, 11/14 and 5/7 respectively. Even test frames have neighbours from the same recording in training. At 832 the overall count was 30 / 1 / 23. The earlier app experiment used luminance, a different proposal method and no Bowler3 fitting. The numbers support further experiments with domain-specific detectors. They do not establish a gain on new matches.

### Repeat the comparison

Use the data layout above and place each downloaded file under DATA using the corresponding filename. The [comparison script](../frontend/tool/compare_cricket_weights.py) checks SHA-256 digests and reconstructs tensors for a locally installed YOLOv8n architecture. It does not run a downloaded repository or use remote model code. The development environment used Python 3.12, PyTorch 2.5.1, Ultralytics 8.4.83, OpenCV and NumPy. Use an isolated development environment.

- [ashish.pt](https://huggingface.co/ashishgimekar/cricket-ball-yolo/resolve/12e7dedd04cca59ee252540fa5cb26886f226362/best.pt)
- [edgefleet.pt](https://github.com/13himanshukumar/edgefleet_ball_tracking/blob/7be43ab14294d7a769a0fba6bb043c2ea9c5b9d9/models/yolov8_ball.pt)
- [skalya.pt](https://github.com/Skalya-23/ai-fastbowling-analysis/blob/0a95cbe0a5c2d77c3a889e505f431a81b02d3691/runs/detect/ball_ft_v4_832x4/weights/best.pt)

```sh
python tool/compare_cricket_weights.py DATA
python tool/compare_cricket_weights.py DATA --group stills --size 640 1280
python tool/compare_cricket_weights.py DATA --models skalya --size 832
```

### Reuse decision

For a three-frame alternative, [TrackNetV4](https://github.com/TrackNetV4/TrackNetV4) publishes MIT-licensed TensorFlow code and [tennis and badminton results and checkpoints](https://github.com/TrackNetV4/TrackNetV4/blob/main/docs/RESULT.md). Cricket training and testing would be necessary. The Skalya and Edgefleet repository snapshots contained no explicit licence file that I could verify. The ashishgimekar model card lists MIT. Check the model, data and [upstream Ultralytics licensing terms](https://www.ultralytics.com/license) separately before distributing any of these checkpoints. The Android release build excludes the experiment. A trajectory drawn across missed frames should never be treated as observed evidence of contact.
