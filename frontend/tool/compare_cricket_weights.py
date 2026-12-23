"""Evaluate pinned cricket YOLOv8n weights, independent of the Android app.

See docs/BALL_MODEL.md. This measures detection centres, never interpolated points.
"""
import argparse
import collections
import csv
import hashlib
import io
import os
from pathlib import Path
import pickle
import zipfile

import cv2
import numpy as np
import torch

HASHES = {
    "ashish": "2ce15e3ef8dd81f55de08dc0497fdd2d9cad4eb85d00d7d608095aaad6bee18e",
    "edgefleet": "3f27abeb2da79588acd682aed2a85c5b154c06e1fe4446e08e9ac008094a9c11",
    "skalya": "1c04065df9773ece98323adf3d6ab48339d54b8a9ad51a51909c1b1fa88e7064",
}


class Attributes:
    """Inert placeholder for layer metadata. No downloaded classes are imported."""


class TensorReader(pickle.Unpickler):
    def find_class(self, module, name):
        if module.startswith(("ultralytics.nn.", "torch.nn.modules.")):
            return Attributes
        if module == "torch" and name in ("HalfStorage", "LongStorage", "FloatStorage"):
            return {"HalfStorage": "<f2", "LongStorage": "<i8", "FloatStorage": "<f4"}[name]
        table = {
            ("torch._utils", "_rebuild_parameter"): lambda t, *_: t,
            ("torch._utils", "_rebuild_tensor_v2"): lambda storage, offset, shape, *_:
                (storage, offset, shape),
            ("torch", "Size"): tuple,
            ("__builtin__", "set"): set,
            ("collections", "OrderedDict"): collections.OrderedDict,
        }
        return table[module, name]

    def persistent_load(self, tag):
        kind, dtype, key, _, _ = tag
        if kind != "storage":
            raise ValueError(kind)
        return key, dtype


def weights(path):
    if hashlib.sha256(path.read_bytes()).hexdigest() != HASHES[path.stem]:
        raise ValueError(f"Expected the exact published checkpoint for {path.stem}")
    with zipfile.ZipFile(path) as archive:
        data = next(n for n in archive.namelist() if n.endswith("/data.pkl"))
        base = data.removesuffix("data.pkl")
        snapshot = TensorReader(io.BytesIO(archive.read(data))).load()
        model = snapshot["model"]
        if model.names != {0: "ball"}:
            raise ValueError(model.names)
        state = {}

        def read_layer(layer, prefix):
            for source in (layer._parameters, layer._buffers):
                for name, item in source.items():
                    if item is None or name in layer._non_persistent_buffers_set:
                        continue
                    (key, dtype), offset, shape = item
                    array = np.frombuffer(archive.read(base + "data/" + key), dtype=dtype)
                    state[prefix + name] = torch.from_numpy(array[offset:].reshape(shape).copy())
            for name, child in layer._modules.items():
                if child is not None:
                    read_layer(child, prefix + name + ".")
        read_layer(model, "")
        return state


def stills(root, size):
    """One labelled variant per original filename, for a second domain check."""
    with zipfile.ZipFile(root / "patches.zip") as archive:
        files = {Path(entry).name: entry for entry in archive.namelist()}
        with archive.open(files["annotations.csv"]) as source:
            rows = list(csv.DictReader(io.TextIOWrapper(source)))
        groups = set()
        for row in sorted(rows, key=lambda r: r["filename"]):
            name = row["filename"]
            stem = name.split(".rf.")[0]
            if stem in groups:
                continue
            groups.add(stem)
            image = cv2.imdecode(np.frombuffer(archive.read(files[name]), np.uint8), cv2.IMREAD_COLOR)
            h, w = image.shape[:2]
            assert w == h == 416
            x, y, r, b = (float(row[k]) for k in ("xmin", "ymin", "xmax", "ymax"))
            boxes = [[(x+r)/(2*w), (y+b)/(2*h), (r-x)/w, (b-y)/h]]
            rgb = cv2.resize(image, (size, size))[:, :, ::-1].copy()
            yield (torch.from_numpy(rgb).permute(2, 0, 1), (0, 0, size, size),
                   boxes, 0, "stills")


def pictures(root, group, size):
    if group == "stills":
        yield from stills(root, size)
        return
    files = sorted((root / "datasets/cricket_ball2").glob("*/images/" + group + "_*.jpg"),
                   key=lambda p: int(p.name.split("_")[1]))
    if not files:
        raise ValueError("No images for this group")
    for path in files:
        labels = path.parent.parent / "labels" / (path.stem + ".txt")
        boxes = [list(map(float, row.split()[1:])) for row in labels.read_text().splitlines() if row.strip()]
        if not boxes:
            continue
        img = cv2.imread(str(path))
        h, w = img.shape[:2]
        factor = size / max(w, h)
        width, height = round(w * factor), round(h * factor)
        left, top = (size - width) // 2, (size - height) // 2
        rgb = np.full((size, size, 3), 114, np.uint8)
        rgb[top:top+height, left:left+width] = cv2.resize(img, (width, height))[:, :, ::-1]
        yield (torch.from_numpy(rgb).permute(2, 0, 1), (left, top, width, height),
               boxes, int(path.name.split("_")[1]), path.parent.parent.name)


@torch.inference_mode()
def evaluate(net, stream, device, threshold):
    total = correct = wrong = missing = run = longest = 0
    previous = -1
    splits = collections.defaultdict(list)
    for tensor, transform, truth, index, split in stream:
        prediction = net(tensor[None].to(device).float() / 255.0)[0][0]
        if prediction.shape[0] != 5:
            raise ValueError("Expected single-class decoded YOLOv8 output")
        x, y, _, _, score = prediction[:, prediction[4].argmax()].tolist()
        left, top, width, height = transform
        x, y = (x - left) / width, (y - top) / height
        hit = score >= threshold and any(abs(x - cx) <= w/2 and abs(y - cy) <= h/2
                                         for cx, cy, w, h in truth)
        total += 1
        correct += int(hit)
        wrong += int(score >= threshold and not hit)
        missing += int(score < threshold)
        run = (run + 1 if previous == index - 1 else 1) if hit and split != "stills" else 0
        longest = max(run, longest)
        previous = index
        splits[split].append(hit)
    return total, correct, wrong, missing, longest, {s: (sum(v), len(v)) for s, v in splits.items()}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--group", default="Bowler3")
    parser.add_argument("--size", type=int, nargs="+", default=[640, 960, 1280])
    parser.add_argument("--threshold", type=float, default=.25)
    parser.add_argument("--models", nargs="+", choices=HASHES, default=list(HASHES))
    args = parser.parse_args()
    os.environ["YOLO_OFFLINE"] = "true"
    (args.root / "yolo_config").mkdir(exist_ok=True)
    os.environ["YOLO_CONFIG_DIR"] = str(args.root / "yolo_config")
    from ultralytics.nn.tasks import DetectionModel
    torch.set_num_threads(4)
    device = "cuda" if torch.cuda.is_available() else "cpu"
    print("group model pixels labelled correct wrong abstained longest-run splits", flush=True)
    for name in args.models:
        network = DetectionModel("yolov8n.yaml", nc=1, verbose=False)
        network.load_state_dict(weights(args.root / (name + ".pt")), strict=True)
        network.to(device).eval()
        for size in args.size:
            stream = pictures(args.root, args.group, size)
            print(args.group, name, size, *evaluate(network, stream, device, args.threshold),
                  flush=True)
