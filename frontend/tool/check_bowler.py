"""Compare motion and hybrid candidates on a held-out, labelled phone sequence."""
import argparse
import json
import shutil
import struct
import subprocess
import tempfile
from pathlib import Path

import cv2


def evaluate(root, dart, group):
    files = sorted((root / "datasets/cricket_ball2").glob("*/images/" + group + "_*.jpg"),
                   key=lambda p: int(p.name.split("_")[1]))
    if not files:
        raise ValueError("No images found for this bowler")
    truth = []
    with tempfile.TemporaryDirectory() as tmp:
        raw = Path(tmp)/"judgement.bin"
        with raw.open("wb") as output:
            for i, path in enumerate(files):
                frame = cv2.imread(str(path), cv2.IMREAD_GRAYSCALE)
                if i == 0:
                    h, w = frame.shape
                    output.write(struct.pack(">III", w, h, 30))
                if frame.shape != (h, w):
                    raise ValueError("Image dimensions changed")
                index = int(path.name.split("_")[1])
                output.write(struct.pack(">I", round(index*1000/30)))
                output.write(frame.tobytes())
                labels = path.parent.parent / "labels" / (path.stem+".txt")
                truth.append([list(map(float, row.split()[1:]))
                              for row in labels.read_text().splitlines()])

        def hit(index, x, y):
            return any(abs(x-cx) <= width/2 and abs(y-cy) <= height/2
                       for cx, cy, width, height in truth[index])
        for mode in ["motion", "hybrid"]:
            command = [dart, str(Path(__file__).with_name("check_clip.dart")), str(raw), "--trace"]
            if mode == "motion":
                command.append("--motion-only")
            result = json.loads(subprocess.check_output(command, text=True))
            detected = result["candidates"]
            print(group, mode, "labelled frames", sum(bool(t) for t in truth))
            for limit in (1, 6):
                hits = sum(any(hit(i, p[0], p[1]) for p in frame[:limit])
                           for i, frame in enumerate(detected))
                print("top", limit, "inside boxes", hits)
            for track in result["captures"]:
                matched = sum(hit(frame, row[1], row[2])
                              for frame, row in zip(track["sourceFrameIndices"], track["track"]))
                print("Final track points inside boxes", matched, "/", len(track["track"]))
            print("Completed tracks", len(result["captures"]))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--dart", default=shutil.which("dart") or "dart")
    parser.add_argument("--group", default="Bowler3")
    args = parser.parse_args()
    evaluate(args.root, args.dart, args.group)
