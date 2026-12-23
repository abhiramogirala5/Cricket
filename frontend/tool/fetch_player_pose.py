"""Install the pinned MediaPipe Full pose model for the Android debug build."""
from hashlib import sha256
from pathlib import Path
from tempfile import NamedTemporaryFile
from urllib.request import urlopen

MODEL = (Path(__file__).resolve().parent.parent / "android/app/src/debug/assets"
         / "pose_landmarker_full.task")
URL = ("https://huggingface.co/litert-community/MediaPipe-PoseLandmarker-Full/"
       "resolve/e356612f3ba14ec42a14f14d0d7d0a14d450de59/pose_landmarker_full.task")
DIGEST = "4eaa5eb7a98365221087693fcc286334cf0858e2eb6e15b506aa4a7ecdcec4ad"


def install():
    if MODEL.is_file() and sha256(MODEL.read_bytes()).hexdigest() == DIGEST:
        return MODEL
    with urlopen(URL, timeout=90) as response:
        data = response.read(9398199)
    if sha256(data).hexdigest() != DIGEST:
        raise ValueError("Unexpected pose model checksum")
    MODEL.parent.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(dir=MODEL.parent, delete=False) as temp:
        temp.write(data)
    Path(temp.name).replace(MODEL)
    return MODEL


if __name__ == "__main__":
    print(install())
