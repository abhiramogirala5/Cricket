"""Audit the public FPVShotDetection labels without extracting images or training models."""
import argparse
import csv
import io
import json
import statistics
import zipfile
from collections import Counter, defaultdict
from itertools import groupby
from pathlib import Path, PurePosixPath
from xml.etree import ElementTree


def audit(archive):
    """Check frame continuity and image scales in the Ball Tracking directory."""
    with zipfile.ZipFile(archive) as data:
        names = {
            path.split("Ball Tracking/", 1)[1]: path
            for path in data.namelist()
            if "Ball Tracking/" in path and not path.endswith("/")
        }

        def index(name):
            with data.open(names[name]) as raw:
                rows = list(csv.reader(io.TextIOWrapper(raw, encoding="utf-8-sig")))
            records = {key: (video, int(frame)) for key, video, frame in rows[1:]}
            if len(records) != len(rows) - 1:
                raise ValueError(f"Duplicate ID in {name}")
            return records

        positives = index("Balls.csv")
        negatives = index("negatives.csv")
        by_size = defaultdict(list)
        by_video = defaultdict(set)
        indexed = set()
        invalid = []
        for name, path in names.items():
            if not name.startswith("balls/") or not name.endswith(".xml"):
                continue
            key = PurePosixPath(name).stem
            video, frame = positives[key]
            indexed.add(key)
            by_video[video].add(frame)
            root = ElementTree.fromstring(data.read(path))
            width, height = (int(root.findtext("size/" + k)) for k in ("width", "height"))
            for obj in root.findall("object"):
                if obj.findtext("name").lower() != "ball":
                    continue
                x1, y1, x2, y2 = (
                    float(obj.findtext("bndbox/" + key))
                    for key in ("xmin", "ymin", "xmax", "ymax")
                )
                # Allow serialization noise at borders (e.g. 396.00000000000006).
                if not (-1e-6 <= x1 < x2 <= width + 1e-6 and -1e-6 <= y1 < y2 <= height + 1e-6):
                    invalid.append(key)
                    continue
                by_size[width, height].append(min(x2 - x1, y2 - y1))
        # Consecutive labels in one video, independent of other videos' frame numbering.
        runs = Counter()
        for frames in by_video.values():
            for _, run in groupby(enumerate(sorted(frames)), key=lambda x: x[1] - x[0]):
                runs[sum(1 for _ in run)] += 1
        return {
            "positiveRows": len(positives),
            "missingPositiveXml": len(positives.keys() - indexed),
            "negativeRows": len(negatives),
            "overlappingVideoFrames": len(set(positives.values()) & set(negatives.values())),
            "sourceVideoCount": len(by_video),
            "positiveRuns": sum(runs.values()),
            "runsWithSixOrMore": sum(n for length, n in runs.items() if length >= 6),
            "longestRun": max(runs),
            "excludedBoxCount": len(invalid),
            "excludedExamples": invalid[:5],
            "boxShortSidePx": {
                f"{w}x{h}": {
                    "n": len(values),
                    "min": round(min(values), 2),
                    "median": round(statistics.median(values), 2),
                    "max": round(max(values), 2),
                }
                for (w, h), values in sorted(by_size.items())
            },
        }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, help="FPVShotDetection repository ZIP")
    print(json.dumps(audit(parser.parse_args().archive), indent=2))
