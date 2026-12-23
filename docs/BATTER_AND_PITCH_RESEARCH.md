# Finding the striker and measuring a local cricket pitch

17 December 2026 · Android development research

## What works in the current project

The Android debug app runs [MediaPipe Pose Landmarker Full](https://github.com/google-ai-edge/mediapipe-samples/tree/main/examples/pose_landmarker/android) on the [wicket crop](../frontend/lib/cv/live/batter_pose_estimator.dart) with up to three poses. The traditional stump crop extends 1.7 wicket heights to either side or 3.5 widths, whichever is larger. Short objects get extra headroom. [Selection](../frontend/lib/cv/live/batter_selector.dart) checks the player's feet, lateral position, confidence, motion and scale. A close tie or losing the player for 1.1 seconds requires another tap. Tap the striker's chest to correct the guide. This tracks a role and does not identify a person by face. A lone wrong candidate is possible. [ML Kit](https://developers.google.com/ml-kit/vision/pose-detection) is the single-person fallback when the debug engine is unavailable.

[PitchSensors](../frontend/android/app/src/main/kotlin/com/gullyumpire/gully_umpire/PitchSensors.kt) reads the lens geometry and gravity. [PitchView and PitchSampler](../frontend/lib/cv/live/pitch_calibration.dart) require five usable samples of a standing player at least 100 pixels tall. Bent knees, lean and missing shoes can block calibration. The height reference uses the nose as a proxy for the head and assumes average proportions. A measured camera range or a separate ground estimate allows a standing height suggestion. The user must verify it. The app does not feed that suggestion back into its own scale or change player records.

[Ground point](../frontend/lib/cv/live/ground_measurement.dart) intersects a tap with a level plane using measured rear lens height, zoom, tilt, roll and aspect ratio. It reports horizontal distance. Six distinct stable readings are required. The range around the result varies tilt by 0.5 degrees, vertical placement by two logical pixels and lens height by 2 cm. Speed setup rejects off-axis points and changes over 15% of either camera or pitch distance under this scenario. This is a sensitivity check. Slope, camera cropping, sensor bias, distortion and an incorrect tap can cause larger errors. The pitch is only valid when the user verifies the correct line, phone alignment and setback. Use a tape when possible, especially on longer pitches.

### Local development and repeatable video check

Run `python tool/fetch_player_pose.py` in `frontend` before the Android debug build. It caches a 9,398,198-byte [pinned task](https://huggingface.co/litert-community/MediaPipe-PoseLandmarker-Full/tree/e356612f3ba14ec42a14f14d0d7d0a14d450de59) with SHA-256 `4eaa5eb7a98365221087693fcc286334cf0858e2eb6e15b506aa4a7ecdcec4ad`. See the [Google sample download configuration](https://github.com/google-ai-edge/mediapipe-samples/blob/main/examples/pose_landmarker/android/app/download_tasks.gradle.kts). Native dependencies add further size. The weights are excluded from Git. The device does inference locally. The pose model and ball model are separate. Review model redistribution terms before any release.

Use the three cricket clips from [the ball evaluation](BALL_MODEL.md), Python with OpenCV and MediaPipe 0.10.32 and a new output path. The optional JSONL file contains poses and stays on your computer.

```sh
python tool/check_player_poses.py PATH_TO_CLIPS poses.jsonl
dart tool/check_player_poses.dart poses.jsonl
```

Every fifth frame from frame zero, desktop RGB inference with 0.55 detection and presence thresholds, fixed approximate wicket boxes marked from the first frame, and the app's Dart selector without manual corrections. The wicket in the third clip was obscured. The camera's NV21 conversion, crop rounding, phone scheduling and sensor stream are outside this test.

| Clip | Sampled | Any full-frame pose | Any cropped pose | Multiple cropped poses | Selected | Passed posture check |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1.mp4 | 7 | 4 | 6 | 0 | 4 | 0 |
| 8.mov | 42 | 7 | 40 | 0 | 40 | 13 |
| 12.mov | 28 | 19 | 24 | 2 | 17 | 0 |
| Total | 77 | 30 | 70 | 2 | 61 | 13 |

The earlier wider crop yielded 67 frames with a pose and 47 selections (6, 40, 1). The tighter crop helped on the third sequence and lost two selections on the first. This comparison informed tuning. Multiple results can include duplicate detections. Selection is availability, not verified identity. Passing posture alone does not establish a calibration. The footage has no reference body heights, lens measurements, pitch lengths or per-frame identity labels.

## Repository findings

| Need | Code and evidence | Application and limits |
| --- | --- | --- |
| Find multiple players | [MediaPipe Android sample](https://github.com/google-ai-edge/mediapipe-samples/tree/main/examples/pose_landmarker/android) · [pose configuration](https://developers.google.com/edge/api/mediapipe/java/com/google/mediapipe/tasks/vision/poselandmarker/PoseLandmarker.PoseLandmarkerOptions.Builder) | The Android example includes Lite, Full and Heavy model downloads. Configure several poses and try Lite first. Compare full-frame and enlarged wicket crops. Use head, hip, knee and foot visibility. Hip-relative landmark coordinates do not measure distance to the phone. |
| Keep the striker selected | [ByteTrack](https://github.com/FoundationVision/ByteTrack) | MIT code for associating person boxes between frames. Form boxes from poses or use a person detector. Use a temporary track identifier and show the selected player. After occlusion or when two people overlap, request a tap if ambiguous. A track ID is temporary and can switch. |
| Measure a ground tap and standing height | [CameraTransform](https://github.com/rgerum/cameratransform) · [implementation](https://github.com/rgerum/cameratransform/blob/master/cameratransform/camera.py) | MIT Python geometry reference. Compare a Dart implementation against spaceFromImage with ground Z=0 and getObjectHeight with feet and crown. Requires calibrated image rays and a metric reference such as camera height. |
| Recover height with a measured ground reference | [Monocular height estimation](https://github.com/Saito912/monocular-height-estimation) | Fixed-camera demonstration using checkerboard calibration and a ground tile of known dimensions. The foot ray intersects the ground, and the crown ray is fitted to a vertical through the feet. Useful geometry example. No reuse licence verified. |
| Point selection on supported Android phones | [Google Hello AR renderer](https://github.com/google-ar/arcore-android-sdk/blob/main/samples/hello_ar_kotlin/app/src/main/java/com/google/ar/core/examples/kotlin/helloar/HelloArRenderer.kt) · [StreetMeasure](https://github.com/streetcomplete/StreetMeasure) · [Flutter A/B measurement example](https://github.com/LeongYuHen/mobile-ar-tape-measurement) | Reference for an optional setup mode. Walk to each line, place a ground anchor nearby and compute horizontal separation in a shared coordinate system. Reject lost tracking, inconsistent ground planes or approximate instant placement. [Google's depth guidance](https://developers.google.com/ar/develop/depth) identifies roughly 0.5–5 m as the best depth range. A long baseline can also accumulate tracking drift. |
| Supply scale with a marker | [AprilTag](https://github.com/AprilRobotics/apriltag#pose-estimation) | A known tag size and calibrated camera support pose estimation. A measured board can sit beside a chair or bricks. Check the tag is large enough to resolve, and measure its offset from the line. |
| Imported video | [GeoCalib](https://github.com/cvg/GeoCalib) · [Depth Anything V2 metric models](https://github.com/DepthAnything/Depth-Anything-V2/tree/main/metric_depth) | GeoCalib can estimate intrinsics and gravity. The absolute scale still needs a reference. Learned metric depth can give a rough estimate for a visible surface. Its outdoor training on Virtual KITTI does not establish accuracy on a cricket turf. Start with a measured reference in the recording. |

These are source and method reviews. No new person model or AR library was installed or benchmarked. Check code, checkpoint and data terms separately before distribution.

## Proposed setup

1. Set zoom, keep the phone stable and mark the actual agreed bowling and batting lines. If the bowling line is out of view, record the camera's measured offset behind it. The batter may stand in front of the wicket.
2. Use a tape measurement if available. Otherwise use the existing known-height player method, a measured ground reference or the phone lens height above level ground. Without a reliable scale, keep distances unset. If a point is above the ground, use a separate depth observation or known 3D reference.
3. Map selected pixels through the actual preview crop, rotation, zoom, lens distortion and camera intrinsics. Rotate the ray into gravity-aligned coordinates. Intersect only downward rays with the ground. Reject rays near the horizon and significant slopes. If both endpoints are visible, compute the distance between their ground coordinates. With only one endpoint and a measured setback, subtraction is valid for a camera aligned with the pitch. An off-axis camera requires the lateral offset or two visible endpoints.
4. Ask the striker to stand tall once. Use multiple frames to find ground contact and the crown, flagging helmets and occlusion. If the player's declared height supplied scale, it cannot independently verify that same height. Use live anatomical landmarks for stance relative to the wicket. Preserve the standing reference through crouches.
5. Show the highlighted striker and both phone-to-line and line-to-line estimates for confirmation. Recalibrate after changing ends, lens or zoom, or moving the phone. If uncertain, allow manual review and disable dependent numeric results.

## Why angle errors matter

For a level surface with lens height h and a ray pointing down by angle a from horizontal, the horizontal distance is h / tan(a). For h = 1.40 m the table shows what happens if the ray angle is off by one degree. The columns are calculated examples, not measured phone errors.

| True ground distance | Estimate with 1° steeper ray | Estimate with 1° shallower ray |
| ---: | ---: | ---: |
| 5 m | 4.68 m | 5.36 m |
| 10 m | 8.87 m | 11.45 m |
| 15 m | 12.62 m | 18.48 m |
| 20 m | 15.99 m | 26.68 m |

The [2026 Temporal SegPose study](https://www.mdpi.com/1424-8220/26/16/5252) reported 1.42 cm mean absolute height error for 95 volunteers at 6–12 m with structured playground calibration. Its scene geometry and subjects differ from local cricket.

For validation, record independent tape distances, lens height, player height and camera placement. Include a keeper, bowler crossing, obscured shoes, helmets, short pitches, full-length pitches, varied zoom and nonstandard wickets. Report wrong-player selections, missed readings, absolute and relative distance error, and height error separately by distance and phone. Hold back complete grounds and players for independent evaluation.
