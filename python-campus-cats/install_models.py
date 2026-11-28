"""Install the exact two ONNX weights used to build the atlas index."""

import argparse
import hashlib
import os
import shutil
import tempfile
from pathlib import Path
from urllib.request import urlopen

MODELS = {
    "dinov2-small-q8.onnx": (
        "https://huggingface.co/Xenova/dinov2-small/resolve/main/onnx/model_quantized.onnx",
        "3afdc8bc63b50558d6e5770f5b799bb82455c2311183a2de43803f343a29d917",
        24451943,
    ),
    "yolov8n.onnx": (
        "https://huggingface.co/salim4n/yolov8n-detect-onnx/resolve/main/yolov8n-onnx-web/yolov8n.onnx",
        "162ec5e9d2886fc411e4b81811c731e81a72c8f85571de1e0ab040833d92d4f2",
        12823637,
    ),
}
DESTINATION = Path(__file__).resolve().parent / "models"


def verify(path, digest, size):
    if not path.is_file() or path.stat().st_size != size:
        return False
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest() == digest


def install(source_dir, check):
    for name, (url, digest, size) in MODELS.items():
        target = DESTINATION / name
        if not verify(target, digest, size):
            if check:
                raise ValueError(f"模型缺失或校验失败：{name}")
            DESTINATION.mkdir(exist_ok=True)
            fd, temp_name = tempfile.mkstemp(dir=DESTINATION)
            temporary = Path(temp_name)
            try:
                with os.fdopen(fd, "wb") as output:
                    if source_dir:
                        with (source_dir / name).open("rb") as source:
                            shutil.copyfileobj(source, output)
                    else:
                        with urlopen(url, timeout=60) as source:
                            output.write(source.read(size + 1))
                if not verify(temporary, digest, size):
                    raise ValueError(f"模型校验失败：{name}")
                os.replace(temporary, target)
            finally:
                temporary.unlink(missing_ok=True)
        print(f"{name} 已校验")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-dir", type=Path, help="从离线权重目录复制")
    parser.add_argument("--check", action="store_true", help="只核对已安装文件")
    args = parser.parse_args()
    install(args.source_dir, args.check)
