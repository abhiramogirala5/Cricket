"""Compare raw full frame and approximate wicket crops on the three evaluation clips."""
import json
import sys
from pathlib import Path

import cv2
import mediapipe as mp
from fetch_player_pose import install

# Estimated centre, base, height in first frame pixels. Third wicket is obscured.
MARKS = {"1.mp4": (980, 364, 116), "8.mov": (1370, 520, 116), "12.mov": (1130, 620, 160)}


def run(model, clip, mark, out):
    import math
    cx, base, h = mark
    half = math.ceil(h * 1.7)
    left, right = cx - half, cx + half
    top, bottom = max(0, base - math.ceil(3.6 * h)), base + math.ceil(.65 * h)
    cap = cv2.VideoCapture(str(clip))
    if not cap.isOpened():
        raise ValueError(clip)
    fps = cap.get(cv2.CAP_PROP_FPS)
    frame = 0
    while True:
        ok, image = cap.read()
        if not ok:
            break
        if frame % 5 == 0:
            def poses(region):
                rgb = cv2.cvtColor(region, cv2.COLOR_BGR2RGB)
                return model.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb)).pose_landmarks
            full = poses(image)
            crop = poses(image[top:bottom, left:right])
            print(json.dumps(dict(clip=clip.name, ms=round(1000 * frame / fps),
                                  full=len(full), mark=mark, width=image.shape[1], height=image.shape[0],
                                  rect=[left, top, right, bottom],
                                  people=[[[p.x, p.y, min(p.visibility, p.presence)] for p in pose]
                                          for pose in crop])), file=out)
        frame += 1
    cap.release()


if __name__ == "__main__":
    options = mp.tasks.vision.PoseLandmarkerOptions(
        base_options=mp.tasks.BaseOptions(model_asset_path=str(install())), num_poses=3,
        min_pose_detection_confidence=.55, min_pose_presence_confidence=.55)
    with mp.tasks.vision.PoseLandmarker.create_from_options(options) as engine:
        with Path(sys.argv[2]).open("x", encoding="utf8") as output:
            for name, wicket in MARKS.items():
                run(engine, Path(sys.argv[1]) / name, wicket, output)
