"""The project's own video depth model with a memory of the frames before (videos and pages since 2027-01-01): ONNX exports of the
training host to checked MNN files, installed as assets with their manifests.

Checked over a run of frames, each graph fed its own memory, which is emptied half way as at a scene cut:
  venv-mnn/Scripts/python.exe -B tools/models/prepare_thru3d_memory_mnn.py --frames RUN.npy [--install]     (uint8, NxHxWx3, N >= 48)
"""
import argparse, hashlib, json, shutil, subprocess, sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "models/source/depth/thru3d-memory"
WEIGHTS = "73eb9f3f"
GRAPHS = {"thru3d_memory": (384, 224, [512, 288], False), "thru3d_memory_cpu": (320, 192, [480, 288], True)}  # assets: NAME.mnn, NAME_manifest.json
put = lambda p, value: Path(p).write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8", newline="\n")
sha = lambda p: hashlib.sha256(Path(p).read_bytes()).hexdigest()


def check(onnx, mnn, w, h, frames):
    import MNN, onnxruntime as ort
    reference = ort.InferenceSession(str(onnx), providers=["CPUExecutionProvider"]); net = MNN.Interpreter(str(mnn)); session = net.createSession({"numThread": 4})
    given = net.getSessionInputAll(session); shapes = {i.name: tuple(i.shape) for i in reference.get_inputs()}; outputs = [(o.name, tuple(o.shape)) for o in reference.get_outputs()]
    kept = [n for n in shapes if n not in ("src", "alive")]
    if kept != ["r1i", "r2i", "r3i"] or [n for n, _ in outputs] != ["depth", "r1o", "r2o", "r3o"] or shapes["src"] != (1, 3, h, w): raise ValueError(f"{onnx}: other inputs or outputs")

    def put(name, value):
        value = np.ascontiguousarray(value, np.float32); given[name].copyFrom(MNN.Tensor(value.shape, MNN.Halide_Type_Float, value, MNN.Tensor_DimensionType_Caffe))

    def get(name, shape):
        host = MNN.Tensor(shape, MNN.Halide_Type_Float, np.zeros(shape, np.float32), MNN.Tensor_DimensionType_Caffe); net.getSessionOutput(session, name).copyToHostTensor(host)
        return np.array(host.getData(), np.float32).reshape(shape)

    a = [np.zeros(shapes[n], np.float32) for n in kept]; b = [v.copy() for v in a]; worst = mean = 0
    rows = np.arange(h) * frames.shape[1] // h; columns = np.arange(w) * frames.shape[2] // w
    for t in range(48):
        src = frames[t][rows][:, columns].transpose(2, 0, 1)[None].astype(np.float32) / 255; alive = np.full(shapes["alive"], float(t not in (0, 24)), np.float32)
        expected = reference.run([n for n, _ in outputs], {"src": src, "alive": alive, **dict(zip(kept, a))}); a = expected[1:]
        put("src", src); put("alive", alive); [put(n, v) for n, v in zip(kept, b)]; net.runSession(session); actual = [get(*o) for o in outputs]; b = actual[1:]
        off = np.abs(actual[0] - expected[0]) / np.subtract(*np.percentile(expected[0], [95, 5])); worst = max(worst, float(off.max())); mean = max(mean, float(off.mean()))
    if worst > .03 or mean > .004: raise ValueError(f"{mnn}: differs from its export: {worst} {mean}")
    return dict(input="48 frames, the memory emptied at the 25th", relative_max=worst, relative_mean=mean)


def main():
    parser = argparse.ArgumentParser(description=__doc__); parser.add_argument("--frames", required=True); parser.add_argument("--install", action="store_true"); args = parser.parse_args()
    frames = np.load(args.frames); work = ROOT / "build/models/thru3d"; work.mkdir(parents=True, exist_ok=True); assets = ROOT / "android/player-plugin/src/main/assets/depth-mnn"; catalog_path = ROOT / "models/manifest/runtime-assets.json"
    for name, (w, h, inside, cpu) in GRAPHS.items():
        onnx, mnn = SOURCE / f"{name}.onnx", work / f"{name}.mnn"
        subprocess.run([str(Path(sys.executable).parent / "mnnconvert.exe"), "-f", "ONNX", "--modelFile", str(onnx), "--MNNModel", str(mnn), "--bizCode", "MNN", "--fp16"], check=True, capture_output=True)
        manifest = dict(schema_version=1, backend="MNN 3.6.1 " + ("CPU" if cpu else "OpenCL/Vulkan"), model="Thru3D depth b6m", weights_sha256_start=WEIGHTS,
            architecture="MobileNetV4-Conv-Small encoder, project decoder with a memory at three scales",
            license="project model; notices for its encoder and training material in third_party/player-licenses/thru3d-depth.txt",
            input=f"src float32 1x3x{h}x{w} RGB 0..1; r1i..r3i the r1o..r3o of the frame before; alive 1, or 0 to ignore them", output=f"depth float32 1x1x{h}x{w} relative inverse depth (larger = nearer); r1o..r3o",
            width=w, height=h, network_size=inside, usage="video", mnn_file=mnn.name, compute_precision="fp16", weight_precision="fp16", gpu_mode=16,
            frozen_onnx_sha256=sha(onnx), mnn_sha256=sha(mnn), validation=check(onnx, mnn, w, h, frames))
        print(name, mnn.stat().st_size, manifest["mnn_sha256"][:12], manifest["validation"])
        if not args.install: continue
        assets.mkdir(parents=True, exist_ok=True); shutil.copyfile(mnn, assets / mnn.name); put(assets / f"{name}_manifest.json", manifest); put(ROOT / f"models/manifest/{name}.json", manifest)
        catalog = json.loads(catalog_path.read_text(encoding="utf-8")); path = "depth-mnn/" + mnn.name
        catalog["assets"] = [e for e in catalog["assets"] if e["path"] != path] + [dict(path=path, bytes=mnn.stat().st_size, sha256=manifest["mnn_sha256"])]
        catalog["manifests"][name.replace("_", "-") + "-mnn"] = manifest; put(catalog_path, catalog)


if __name__ == "__main__":
    main()
