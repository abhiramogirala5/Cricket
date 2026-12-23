"""Check the Android detector on labelled NV21 frames and saved luma replays."""
import argparse
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile

import cv2
import numpy as np


def compare(root, dart, group, cache=None):
    files = sorted((root / "datasets/cricket_ball2").glob("*/images/" + group + "_*.jpg"),
                   key=lambda f: int(f.name.split("_")[1]))
    if not files:
        raise ValueError("No images found")
    truth = []
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp)
        rgb = path / "nv21.bin"
        original = path / "luma.bin"
        grey = path / "replay.bin"
        with rgb.open("wb") as color, original.open("wb") as luma:
            # Simulate a 720p sensor held in portrait. Keep missing frame numbers.
            color.write(struct.pack(">4i", 1280, 720, 90, 1))
            luma.write(struct.pack(">4i", 360, 640, 0, 0))
            for f in files:
                img = cv2.imread(str(f))
                label = (f.parent.parent / "labels" / (f.stem+".txt")).read_text().split()
                index = int(f.name.split("_")[1])
                truth.append((round(index * 1000 / 30), list(map(float, label[1:]))))
                img = cv2.resize(img, (720, 1280), interpolation=cv2.INTER_AREA)
                raw = cv2.rotate(img, cv2.ROTATE_90_COUNTERCLOCKWISE)
                planar = cv2.cvtColor(raw, cv2.COLOR_BGR2YUV_I420).flatten()
                y = planar[:720*1280]
                u, v = np.split(planar[720*1280:], 2)
                color.write(b"\x01"+y.tobytes()+np.column_stack([v, u]).tobytes())
                y = cv2.rotate(y.reshape(720, 1280), cv2.ROTATE_90_CLOCKWISE)
                luma.write(b"\x01"+cv2.resize(y, (360, 640), interpolation=cv2.INTER_AREA).tobytes())
        runner = [dart, "tool/check_cricket_track.dart"]
        times = path / "times.json"
        times.write_text(json.dumps([t for t, _ in truth]))
        subprocess.run(runner + ["pack", str(original), str(times), str(grey)], check=True)
        for data in (rgb, grey):
            raw = subprocess.check_output(["java", "-cp", os.pathsep.join([str(root), str(root/"ort.jar")]),
                                           "CheckCricketDetector",
                                           "android/app/src/debug/assets/ball-local.onnx", str(data)],
                                          text=True)
            boxes = [json.loads(line) for line in raw.splitlines() if line.startswith("[")]
            assert len(boxes) == len(files)
            if cache:
                cache.mkdir(exist_ok=True, parents=True)
                record = dict(times=[t for t, _ in truth], truth=truth, boxes=boxes)
                (cache / (group + ("-color" if data == rgb else "-gray") + ".json")).write_text(json.dumps(record))
            results = path / "boxes.json"
            results.write_text(json.dumps(boxes))
            mode = "color" if data == rgb else "gray"
            kept = json.loads(subprocess.check_output(runner + [mode, str(results), str(times)], text=True))
            for stage in ["raw", "tracked"]:
                hits = wrong = missed = 0
                recovered = 0
                floor = .25 if mode == "color" else .40
                for (time, box), candidates in zip(truth, boxes):
                    if not box:
                        continue
                    cx, cy, w, h = box
                    if stage == "tracked":
                        if str(time) not in kept:
                            missed += 1
                            continue
                        x, y, score = kept[str(time)]
                        recovered += int(score < floor)
                    elif not candidates or candidates[3] < floor:
                        missed += 1
                        continue
                    else:
                        x, y = candidates[:2]
                    if abs(x-cx) <= w/2 and abs(y-cy) <= h/2:
                        hits += 1
                    else:
                        wrong += 1
                print(group, mode, stage, hits, "correct", wrong, "wrong", missed, "missed", recovered, "weak", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--dart", default="dart")
    parser.add_argument("--group", default="Bowler3")
    parser.add_argument("--cache", type=Path, help="Optional local evaluation directory")
    args = parser.parse_args()
    compare(args.root, args.dart, args.group, args.cache)
