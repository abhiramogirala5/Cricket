"""Replay a local video through the Dart vision worker. Requires opencv-python and Dart."""
import argparse
import json
import math
import shutil
import struct
import subprocess
import tempfile
from contextlib import closing
from pathlib import Path

import cv2


def compare(path, dart, long_sides):
    """Decode once, then start each worker from scratch on the same timed frames."""
    if not long_sides or any(size is not None and size < 8 for size in long_sides):
        raise ValueError("Supply analysis sizes of at least 8 pixels")
    video = cv2.VideoCapture(str(path))
    fps = video.get(cv2.CAP_PROP_FPS)
    if not video.isOpened() or not 0 < fps < 1000:
        video.release()
        raise ValueError(f"Cannot determine frame rate for {path}")
    with tempfile.TemporaryDirectory() as folder:
        raw = Path(folder) / "luma.bin"
        try:
            with raw.open("wb") as output:
                last = -1
                index = 0
                while True:
                    ok, frame = video.read()
                    if not ok:
                        break
                    if index == 0:
                        height, width = frame.shape[:2]
                        output.write(struct.pack(">III", width, height, max(1, round(fps))))
                    if frame.shape[:2] != (height, width):
                        raise ValueError("Video changed dimensions")
                    pts = video.get(cv2.CAP_PROP_POS_MSEC)
                    if not math.isfinite(pts):
                        raise ValueError(f"Missing presentation time at frame {index}")
                    if index == 0:
                        origin = pts
                    stamp = round(pts - origin)
                    if stamp <= last:
                        raise ValueError(f"Non-increasing presentation time at frame {index}")
                    output.write(struct.pack(">I", stamp))
                    output.write(cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY).tobytes())
                    index += 1
                    last = stamp
        finally:
            video.release()
        if not index:
            raise ValueError("No decodable frames")
        for size in long_sides:
            args = [dart, str(Path(__file__).with_name("check_clip.dart")), str(raw)]
            if size is not None:
                args.append(str(size))
            result = subprocess.check_output(args, text=True)
            yield {"clip": path.name, **json.loads(result)}


def check(path, dart):
    with closing(compare(path, dart, [None])) as results:
        return next(results)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("clips", type=Path, nargs="+")
    parser.add_argument("--dart", default=shutil.which("dart") or "dart")
    parser.add_argument("--long-side", type=int, action="append",
                        help="Target analysis pixels on longer side. Repeat to compare resolutions.")
    args = parser.parse_args()
    if any(n < 8 for n in args.long_side or []):
        parser.error("--long-side must be at least 8")
    for clip in args.clips:
        for result in compare(clip, args.dart, args.long_side or [None]):
            print(json.dumps(result), flush=True)
