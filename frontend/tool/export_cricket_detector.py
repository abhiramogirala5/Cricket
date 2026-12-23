"""Build local Android debug weights from the hash-pinned research checkpoint."""
import argparse
import os
from pathlib import Path
import torch
from compare_cricket_weights import weights


class BallBox(torch.nn.Module):
    def __init__(self, net):
        super().__init__()
        self.net = net

    def forward(self, rgb):
        # Keep all candidate centres. Native suppression and association run on the phone.
        return self.net(rgb)[0]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    os.environ["YOLO_OFFLINE"] = "true"
    config = args.root / "yolo_config"
    config.mkdir(exist_ok=True)
    os.environ["YOLO_CONFIG_DIR"] = str(config)
    from ultralytics.nn.tasks import DetectionModel
    import onnx
    import onnxruntime as ort
    import numpy as np

    torch.set_num_threads(4)
    net = DetectionModel("yolov8n.yaml", nc=1, verbose=False)
    net.load_state_dict(weights(args.root / "skalya.pt"), strict=True)
    net.eval().fuse(verbose=False)
    head = net.model[-1]
    head.export, head.format, head.dynamic = True, "onnx", True
    model = BallBox(net).eval()
    dest = Path("android/app/src/debug/assets/ball-local.onnx")
    dest.parent.mkdir(exist_ok=True, parents=True)
    example = torch.zeros(1, 3, 832, 480)
    with torch.no_grad():
        torch.onnx.export(model, example, str(dest), opset_version=17,
                          input_names=["rgb"], output_names=["boxes"],
                          dynamic_axes={"rgb": {2: "height", 3: "width"}, "boxes": {1: "anchors"}})
        onnx.checker.check_model(str(dest))
        session = ort.InferenceSession(str(dest), providers=["CPUExecutionProvider"])
        for h, w in [(832, 480), (480, 832), (1280, 736), (736, 1280)]:
            frame = torch.full((1, 3, h, w), 114/255)
            ref = model(frame).numpy()
            result = session.run(None, {"rgb": frame.numpy()})[0]
            np.testing.assert_allclose(result, ref, rtol=0.002, atol=0.05)
        print(dest, dest.stat().st_size)
