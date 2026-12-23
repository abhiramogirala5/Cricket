# Single-phone cricket tracking research and test results

16 December 2026 · Gully Umpire · Baseline Android pipeline `live-motion-4`

**Development update** — The [follow-up experiment](BALL_MODEL.md) documents the trained offline candidate classifier and repeated checks with `live-hybrid-5`. The resolution table below records the earlier baseline. The new model ranks existing detections and still misses most labelled positions.

**Recommendation** — Keep assisted scoring and manual replay available. Prototype a cricket-trained ball detector that uses consecutive frames alongside the current motion tracker. Require the two methods to agree on the ball near critical events or show the evidence for review. Start with the existing phone view from behind the bowling line. Changes to resolution alone produced false tracks in this audit.

This is an engineering review. The papers and repositories below were inspected, and the existing Dart worker was run on public videos. No external model was trained, benchmarked against the app, included in the APK or deployed. All model results below are attributed to their authors. Repository and dataset licenses are the terms displayed at review time. Check code, pretrained weights, training material and media provenance separately before distribution.

## What happened on real footage

I decoded the same [three public videos](https://github.com/hemanth-sunkireddy/Cricket-Ball-Tracking/tree/b0f1002694944abaedfe659bded72e1715c46faa/test_dataset) at their recorded timestamps and ran each through a fresh `VisionWorkerCore` at three target resolutions. The current Android setting is 640 pixels on the long side. Each row shows frames with at least one candidate, then completed automatic captures. Candidates include people and other moving objects. A completed capture still needs verification.

| Clip | Source pixels | Frames | Target 640 | Target 960 | Target 1280 |
|---|---|---:|---:|---:|---:|
| 1.mp4 | 1920 × 1080 | 31 | 29 / 0 | 29 / 1 | 29 / 1 |
| 8.mov | 2560 × 1440 | 209 | 113 / 0 | 123 / 1 | 152 / 1 |
| 12.mov | 2560 × 1440 | 138 | 99 / 0 | 99 / 0 | 101 / 0 |

**No completed capture I checked followed the ball consistently.** I inspected the original pixels around reported positions using zero-based source frame indices.

- In `1.mp4`, both higher settings gave the same 13-point track. Frame 5 centred on the wicket between a person's legs, frame 9 was still there and frame 16 landed on the playing surface. The worker uses integer reduction factors, so both settings actually analysed 960 × 540 pixels.
- In `8.mov` at target 960 (853 × 480), the 19-point track contained the white ball around frames 81, 93 and 109, then jumped to the umpire at frame 112. At 1280 (1280 × 720), the 11-point track included the crease, the umpire and a player. At frame 49 the ball was visibly separated from the predicted centre.
- In `12.mov`, none of the three runs completed a capture. The fallback replay retained 109, 61 and 27 frames respectively at clip end. Increasing resolution uses up the replay memory budget faster.

These are **three broadcast-style clips**, 378 distinct decoded frames and nine runs. They offer useful failure examples. They cannot measure local match accuracy, speed, LBW or edge performance. A short clip can end before capture finalisation. The repository's [annotation CSVs are inference outputs](https://github.com/hemanth-sunkireddy/Cricket-Ball-Tracking/blob/main/Report.md), so they were excluded as independent truth. The offline worker receives all decoded frames with no device scheduling, pose inference or microphone feed. No external footage is bundled here.

## Which research to use

### 1. Keep the ball's identity through blur and occlusion

| Candidate | Evidence and availability | Use in Gully Umpire |
|---|---|---|
| [TrackNetV4 paper](https://arxiv.org/abs/2409.14543) · [official TensorFlow code](https://github.com/TrackNetV4/TrackNetV4) · ICASSP 2025 | MIT code. The [authors' tennis benchmark](https://github.com/TrackNetV4/TrackNetV4/blob/main/docs/RESULT.md) reports F1 of 97.5% with motion fusion versus 97.3% for the baseline. Other evaluations include badminton. | First experiment. Learn a probability map for the ball across a short sequence. Use latest-frame outputs for live play and allow additional frames only in replay. Measure inference time on the actual Android device. |
| [TOTNet paper](https://arxiv.org/abs/2508.09650) · [implementation](https://github.com/AugustRushG/TOTNet) · 2025 preprint | MIT code. The TTA table-tennis data needs an agreement and is restricted to research. The paper targets offline analysis with occlusion training. | Test reacquisition after the ball passes a player. A predicted location behind an occluder cannot confirm a bounce or bat touch. |
| [Pocket DRS](https://github.com/kafle1/pocket-drs) · single-phone cricket | AGPL-3.0 repository. Uses camera calibration, candidate search, separate flight segments and uncertainty. Assumes visible stumps at both ends, known dimensions, pitch inputs and a server. The [real-clip experiment](https://github.com/kafle1/pocket-drs/blob/main/paper/experiments/exp3_real.py) explicitly lacks metric ground truth. | Closest design reference. Test several plausible tracks before accepting a complete delivery. A street setup may have just one target and unknown dimensions. |
| [MAGNUS](https://github.com/Ranvin36/MAGNUS) · cricket | Its README describes runnable detection and tracking and an intended physics pipeline. I did not verify a complete real-world LBW benchmark or a permissive license for the repository. | Useful for preserving missing detections and splitting trajectories at a bounce. Evaluate separate stages before relying on downstream decisions. |

In the app, [motion detection](../frontend/lib/cv/vision/motion_ball_detector.dart) uses brightness differences and returns up to six candidates. [LiveTracker](../frontend/lib/cv/live/live_tracker.dart) checks travel, apparent shrinkage and track quality. At the current 30 fps request a 90 km/h ball travels about 83 cm per frame. At 60 fps that is about 42 cm. This measures distance along the flight. Image displacement depends on camera angle. At 30 fps a 5 m flight at 120 km/h lasts only 150 ms, about 4.5 frame intervals. The [speed fit](../frontend/lib/cv/pipelines/delivery_speed.dart) requires at least six points and 150 ms **before** bounce or arrival. In that example even perfect tracking cannot supply six regularly spaced pre-bounce frames.

**First implementation experiment** — Keep the inexpensive full-frame search. Inspect candidate regions in the original camera pixels before averaging them down. Compare the learned heatmap, motion contrast, shape, apparent size and recent direction. Retain multiple candidates during crossings and reacquire over the whole image after a loss. Penalise impossible jumps and scale discontinuities. Test both with and without the motion filter so it cannot silently remove all blurred positives. Label each replay point observed, predicted or missing. Exclude predicted points from speed fits and contact evidence. Measure actual frame timestamps and exposure, dropped frames, memory, battery and replay duration before enabling higher rates.

### 2. Measure pitch length and standing height

- [GeoCalib, ECCV 2024](https://arxiv.org/abs/2409.06704) estimates focal length and gravity from scene cues. The [code](https://github.com/cvg/GeoCalib) is Apache-2.0 and the [weights](https://github.com/cvg/GeoCalib/blob/main/LICENSE-WEIGHTS) use CC BY 4.0. Test it as a fallback for clips without reliable camera metadata. Lens and tilt alone leave physical scale ambiguous.
- [PnLCalib, 2026](https://www.sciencedirect.com/science/article/pii/S1077314226000792) uses known field geometry and lines to refine camera pose. The [repository](https://github.com/mguti97/PnLCalib) lists GPL-2.0-or-later code and CC BY 4.0 released weights. Its soccer field geometry does not apply directly to a street or a short turf. A [cricket broadcast study](https://arxiv.org/abs/2510.18405) detects a pitch region. Its detection metric cannot tell us the distance between local playing lines.
- Keep the [existing known-height setup](../frontend/lib/cv/live/pitch_calibration.dart) and phone setback. For repeat games consider a rigid, measured board with [OpenCV ArUco markers](https://docs.opencv.org/4.x/d5/dae/tutorial_aruco_detection.html) at the agreed batting line. Check marker corners at full resolution and reject unstable estimates. A tiny paper marker at the far end can be unreadable. For cameras off the centre line, record both endpoints in a calibrated coordinate system. Subtracting a setback from a diagonal range biases pitch length.
- [Temporal SegPose, Sensors 2026](https://www.mdpi.com/1424-8220/26/16/5252) reports 1.42 cm mean absolute error for 95 volunteers at 6–12 m on a calibrated playground with markings and goalposts. Those results do not establish accuracy for a crouching batter at 20 m. Use a standing reference, stable feet, a head silhouette and multiple frames. Check the **actual crop** against [ML Kit input guidance](https://developers.google.com/ml-kit/vision/pose-detection/android). Increasing the size of a blurry crop cannot recover detail.
- Keep standing height and instantaneous stance separate. Record foot position relative to the marked wicket and apply the agreed wide line and height rules. If height supplied the distance scale, an independent measurement is needed to validate the same player's height. An unknown chair or brick stack is an unreliable ruler.

### 3. Find the wicket and preserve local rules

Use [RF-DETR Nano](https://github.com/roboflow/rf-detr) as a training baseline for proposed boxes during setup. The ICLR 2026 repository lists Apache-2.0 for this variant. Train on local examples of standard wickets, chair backs, chair seats, stacked bricks, buckets and painted targets. Include nearby furniture, spare bricks, fences, batters, keepers and empty scenes as negatives. Rank objects using the batting end, ground contact and player location, with an explicit option to reject all candidates.

[EdgeTAM, CVPR 2025](https://arxiv.org/abs/2501.07256) offers prompted segmentation. Its [code and checkpoints](https://github.com/facebookresearch/EdgeTAM) use Apache-2.0. The authors' 16 fps result is on an iPhone 15 Pro Max. Android latency needs measurement. Prompt with the proposed box or a tap, preview the mask and let the scorer set the exact scoring polygon. The group may count the chair back alone, the full chair or the gap between two bricks. A visual model cannot infer that agreement. Save the approved region, detect camera movement and request confirmation after drift.

### 4. Ball speed, edge and LBW

- **Speed** — A [2025 study of 1,081 cricket deliveries](https://researchmgt.monash.edu/ws/portalfiles/portal/709775762/709775366-oa.pdf) found positive speed bias in Fulltrack AI against radar for both pace and spin. These results apply to that app. Measure Gully Umpire separately for each ball type. Fit observations in camera coordinates with calibrated scale and separate motion before and after bounce. Validate against a synchronized reference measuring the same flight segment. Average pre-bounce speed and peak release speed are different quantities.
- **LBW** — [Ball3D, CVPR workshop 2026](https://lukaszgrad.github.io/soccer-ball3d/) models separate flight arcs and rejects invalid segments. The [soccer implementation](https://github.com/lukaszgrad/ball3d) lists CC BY-NC-SA 4.0. Treat it as research only for a commercial app. Test how much the projected intersection changes when bounce location, calibration and contact frame vary. If plausible projections disagree, show inconclusive. Pad contact, prior bat contact and shot intent still need review.
- **Possible edge** — Check a change in direction against tracking noise, bat proximity and a synchronized sound after correcting for phone distance. Compare bounce, glove, pad, bat on ground and background noise as competing explanations. An [earlier snick study](https://journals.tubitak.gov.tr/elektrik/vol27/iss6/7/) reported 98.3% on collected data and 85.7% in real scenarios. This is a warning about generalisation. Preserve replay and human review when a deviation is the only evidence.
- **Front-foot no-ball** — A [December 2026 grassroots preprint](https://arxiv.org/abs/2612.13816) explores foot plant and crease detection in side-on phone video. The main camera facing the batter may never see the bowler's foot. Keep that check separate from the striker-height full-toss rule. Avoid transferring results from the side view to the main phone.

## Data and annotation audit

| Resource | What it provides | Limits |
|---|---|---|
| [Cricket ball and stump dataset](https://universe.roboflow.com/cricket-ball-tracking-dataset/cricket-dataset-z2wkt) | 7,452 images, CC BY 4.0 listed | Check box quality and adjacent-frame duplicates. Standalone images offer no continuous identity guarantee. |
| [Chairs by Expo](https://universe.roboflow.com/expo-mesi1/chairs-yaeiv) · [construction bricks](https://universe.roboflow.com/hri-kent-state-uni/construction-brick) | 506 chair images with masks and 3,220 brick images with boxes, both listed CC BY 4.0 | Object appearance only. Neither specifies the part that counts as a wicket. |
| [Cricket bat keypoints](https://huggingface.co/datasets/trainmatricx/cricket-bat-keypoint-detection) | MIT listed, bat landmarks | Check underlying footage terms. No verified contact timing. |
| [Cricket-synth](https://huggingface.co/datasets/Ranvin36/cricket-synth) | MIT listed, simulated 3D locations, visibility and shutter streaks from the bowling end | Useful for geometry tests only. The card describes a fixed angle. Exclude from field-accuracy estimates. |
| [FPVShotDetection](https://github.com/KumailAbb/FPVShotDetection/tree/a387569208d666ac3ba87fdb5937daa7fb49de05) | XML and frame references for cricket broadcasts | No clear reuse license located in the repository. Only aggregate label statistics were analysed. |

I checked the FPV archive directly. Its two source videos contribute 3,000 positive rows and 6,974 negative rows in the CSVs. **18 source video and frame pairs appear in both lists.** Check whether the images represent different crops before treating these as conflicting annotations. The positives form 1,802 runs of consecutive frame numbers within each source. Only 64 runs span six or more frames, with a maximum of 19. This is label continuity, independent of tracking success.

| XML image size | Ball boxes | Minimum short side | Median short side |
|---|---:|---:|---:|
| 512 × 396 | 1,545 | 7.12 px | 17.47 px |
| 768 × 396 | 744 | 9.34 px | 15.57 px |
| 768 × 594 | 711 | 10.68 px | 26.21 px |

These values refer to annotation boxes in the XML images. They cannot establish the ball diameter in full camera frames. The [converter](../frontend/lib/cv/vision/luma_frame.dart) rounds the ratio of source long side to target size to a whole factor. All three XML sizes would retain factor one at target 640. For comparison, a 1.70 m player only 100 pixels tall in a raw 1280 × 720 frame gives an ideal 67 mm ball about 3.94 pixels across at that depth. After 2× reduction that leaves about 1.97 pixels. The [current framing guide](../frontend/lib/cv/live/zoom_advice.dart) already warns below 2.8 pixels. Visible motion, blur and contrast still determine whether a usable observation survives.

## Reproduce and decide

Run from `frontend` with Python, OpenCV for Python, Dart and the resolved Flutter dependencies. Use the original [public clip directory](https://github.com/hemanth-sunkireddy/Cricket-Ball-Tracking/tree/b0f1002694944abaedfe659bded72e1715c46faa/test_dataset) and the [FPV ZIP at the audited revision](https://codeload.github.com/KumailAbb/FPVShotDetection/zip/a387569208d666ac3ba87fdb5937daa7fb49de05). Supply local paths. The clip tool writes temporary uncompressed luminance data for one clip at a time.

```powershell
python tool/check_clip.py 1.mp4 8.mov 12.mov --long-side 640 --long-side 960 --long-side 1280
python tool/audit_fpv.py fpv.zip
```

The clip tool prints one JSON record per clip and setting. `analysisPx` is the actual worker input. `captures[].sourceFrameIndices` matches the order of `captures[].track`. Use those indices for inspection because the phone worker smooths timestamps. Omit the resolution arguments to use the current worker default.

**Promotion criteria for the next experiment**

1. Collect complete local overs with independent frame labels for ball visibility, centre, diameter, occlusion, bounce, contact and arrival. Include missed deliveries, quiet periods and near misses. Split by venue, session and device before cropping. Keep video permissions and release rights recorded.
2. On the same videos compare the current worker, selective native-resolution inspection, a motion-aware detector, and their combination. Report visible-frame recall, centre error in pixels and ball diameters, longest missing interval, wrong-object switches, false captures per over and fraction of complete usable deliveries. Report results by apparent diameter, speed, lighting, ball type and camera angle.
3. Measure distance and height against tape, speed against synchronized timing or radar, wicket area against the agreed polygon and decisions against independent review. Use the [field protocol and measurement tool](FIELD_VALIDATION.md). Include abstentions. An image benchmark cannot support a 99.99% umpiring claim.
4. Run sustained Android tests on budget and mid-range hardware. Compare capture timestamps, latency, dropped frames, replay retention, heat and battery. Promote a method only after blind field testing demonstrates improvement without more false calls or unacceptable loss of replay. Keep a human scorer in control.
