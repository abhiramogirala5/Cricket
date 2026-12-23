"""Score blinded field labels against frozen model output, including missed balls."""

import argparse
import csv
import json
import math
import statistics
from collections import defaultdict
from pathlib import Path

BINARY = {"wide", "height_no_ball", "bouncer", "edge", "lbw", "wicket_hit"}
NUMERIC = {"pitch_m", "camera_m", "speed_kmh", "height_cm", "stance_cm", "wicket_iou"}
COLUMNS = {"session", "ball", "venue", "device", "wicket", "feature", "truth", "prediction"}


def parse_value(feature, value):
    if feature in BINARY:
        if value not in ("0", "1"):
            raise ValueError("binary values must be 0 or 1")
        return int(value)
    number = float(value)
    if not math.isfinite(number):
        raise ValueError("measurement must be finite")
    if feature != "stance_cm" and number < 0:
        raise ValueError("negative measurement")
    if feature == "wicket_iou" and number > 1:
        raise ValueError("IoU must be in [0,1]")
    return number


def summarize(feature, pairs):
    calls = [(y, p) for y, p in pairs if p is not None]
    total, n = len(pairs), len(calls)
    result = {"eligible": total, "answered": n, "coverage": n / total}
    if feature in BINARY:
        hits = sum(y == p for y, p in calls)
        tp = sum(y == p == 1 for y, p in calls)
        positives = sum(y for y, _ in pairs)
        predicted = sum(p for _, p in calls)
        result.update(
            correct_all=hits / total,
            accuracy_answered=hits / n if n else None,
            false_positives=predicted - tp,
            false_negatives=sum(y == 1 and p == 0 for y, p in calls),
            missed_positives=sum(y == 1 and p is None for y, p in pairs),
            precision=tp / predicted if predicted else None,
            recall_all=tp / positives if positives else None,
        )
        # Exact one-sided lower bound only for the zero-error case.
        if hits == total:
            result["iid_lower_95_if_independent"] = 0.05 ** (1 / total)
    elif n:
        errors = sorted(abs(y - p) for y, p in calls)
        result.update(mae=statistics.mean(errors),
                      p95_absolute_error=errors[math.ceil(n * 0.95) - 1],
                      bias=statistics.mean(p - y for y, p in calls))
        if feature == "wicket_iou":
            result["mean_iou"] = statistics.mean(p for _, p in calls)
    return result


def evaluate(stream):
    reader = csv.DictReader(stream)
    if not reader.fieldnames or set(reader.fieldnames) != COLUMNS or len(reader.fieldnames) != len(COLUMNS):
        raise ValueError("expected columns " + ", ".join(sorted(COLUMNS)))
    groups = defaultdict(list)
    seen = set()
    for i, raw in enumerate(reader, 2):
        try:
            if None in raw or None in raw.values():
                raise ValueError("incomplete or extra fields")
            row = {k: v.strip() for k, v in raw.items()}
            if any(not v for k, v in row.items() if k != "prediction"):
                raise ValueError("missing metadata or ground truth")
            feature = row["feature"]
            if feature not in BINARY | NUMERIC:
                raise ValueError("unknown feature")
            key = (row["session"], row["ball"], feature)
            if key in seen:
                raise ValueError("duplicate session/ball/feature")
            seen.add(key)
            y = parse_value(feature, row["truth"])
            if feature == "wicket_iou" and y != 1:
                raise ValueError("IoU uses 1 as the ideal reference")
            value = row["prediction"]
            pred = None if value in {"", "INCONCLUSIVE"} else parse_value(feature, value)
            for dimension in ("all", "venue", "device", "wicket"):
                group = (feature, dimension, row.get(dimension, "all"))
                groups[group].append((y, pred))
        except ValueError as error:
            raise ValueError(f"line {i}: {error}") from error
    if not groups:
        raise ValueError("no observations")
    return [dict(feature=f, group=d, value=v, **summarize(f, pairs))
            for (f, d, v), pairs in sorted(groups.items())]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv_file", type=Path)
    args = parser.parse_args()
    with args.csv_file.open(encoding="utf-8-sig", newline="") as stream:
        print(json.dumps(evaluate(stream), indent=2, allow_nan=False))
