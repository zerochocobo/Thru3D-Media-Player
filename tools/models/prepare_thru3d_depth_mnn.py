"""The project's own video depth model for the headset player: ONNX exports of the training host to checked MNN files,
installed as assets with their manifests.

The exports take and give the sizes of the ZipDepth graphs they stand
beside and enlarge the picture inside. Run with the Python of the MNN tools:
  venv-mnn/Scripts/python.exe -B tools/models/prepare_thru3d_depth_mnn.py --images FOUR_OR_MORE_PICTURES [--install]
"""
import argparse, hashlib, json, shutil, subprocess, sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "models/source/depth/thru3d"
WEIGHTS = "58bd6b9a"
# asset name: (export, width, height, inside, asset manifest, models/manifest, catalog key, CPU graph)
GRAPHS = {
    "thru3d_depth.mnn": ("thru3d_depth.onnx", 384, 224, [512, 288], "thru3d_manifest.json", "thru3d_depth.json", "thru3d-depth-mnn", False),
    "thru3d_depth_cpu.mnn": ("thru3d_depth_cpu.onnx", 320, 192, [480, 288], "thru3d_cpu_manifest.json", "thru3d_depth_cpu.json", "thru3d-depth-cpu-mnn", True)}
sha = lambda p: hashlib.sha256(Path(p).read_bytes()).hexdigest()
put = lambda p, v: Path(p).write_text(json.dumps(v, indent=2) + "\n", encoding="utf-8", newline="\n")


def check(onnx, mnn, w, h, images):
    """The MNN file against the export it was made from, on pictures and on noise."""
    import MNN, onnxruntime as ort
    from PIL import Image
    reference = ort.InferenceSession(str(onnx), providers=["CPUExecutionProvider"])
    net = MNN.Interpreter(str(mnn)); session = net.createSession(); source = net.getSessionInput(session, "src"); out = []
    inputs = [(Path(p).name, np.asarray(Image.open(p).convert("RGB").resize((w, h), Image.BILINEAR), np.float32).transpose(2, 0, 1)[None] / 255) for p in images]
    inputs.append(("seed42-noise", np.random.default_rng(42).random((1, 3, h, w), np.float32)))
    for name, rgb in inputs:
        rgb = np.ascontiguousarray(rgb)
        source.copyFrom(MNN.Tensor(rgb.shape, MNN.Halide_Type_Float, rgb, MNN.Tensor_DimensionType_Caffe)); net.runSession(session)
        result = net.getSessionOutput(session, "depth"); host = MNN.Tensor(result.getShape(), MNN.Halide_Type_Float, np.zeros((1, 1, h, w), np.float32), MNN.Tensor_DimensionType_Caffe)
        result.copyToHostTensor(host); actual = np.array(host.getData(), np.float32).reshape(1, 1, h, w); expected = reference.run(None, {"src": rgb})[0]
        out.append(dict(input=name, relative_max=float(np.abs(actual - expected).max() / max(float(np.ptp(expected)), 1e-6)),
                        relative_mean=float(np.abs(actual - expected).mean() / max(float(np.ptp(expected)), 1e-6))))
    # Half-precision weights are all of it (a file with 32-bit weights gives the export's own numbers): on one more picture the
    # r4 graph itself was off by .0203 at worst, the next one by .0245 (2026-12-31), over a smooth area and with the same scores.
    if len(out) < 5 or max(e["relative_max"] for e in out) > .03 or max(e["relative_mean"] for e in out) > .004: raise ValueError(f"{mnn}: differs from its export: {out}")
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__); parser.add_argument("--images", nargs="+", required=True); parser.add_argument("--install", action="store_true"); args = parser.parse_args()
    graphs, source, name, weights = GRAPHS, SOURCE, "Thru3D depth b6c", WEIGHTS
    work = ROOT / "build/models/thru3d"; work.mkdir(parents=True, exist_ok=True); assets = ROOT / "android/player-plugin/src/main/assets/depth-mnn"; assets.mkdir(parents=True, exist_ok=True); catalog_path = ROOT / "models/manifest/runtime-assets.json"
    for asset, (export, w, h, inside, asset_manifest, manifest_name, key, cpu) in graphs.items():
        subprocess.run([str(Path(sys.executable).parent / "mnnconvert.exe"), "-f", "ONNX", "--modelFile", str(source / export), "--MNNModel", str(work / asset), "--bizCode", "MNN", "--fp16"], check=True, capture_output=True)
        validation = check(source / export, work / asset, w, h, args.images)
        manifest = dict(schema_version=1, backend="MNN 3.6.1 " + ("CPU" if cpu else "OpenCL/Vulkan"), model=name, weights_sha256_start=weights,
            architecture="MobileNetV4-Conv-Small encoder, project decoder",
            license="project model; notices for its encoder and training material in third_party/player-licenses/thru3d-depth.txt",
            input=f"src float32 1x3x{h}x{w} RGB 0..1 (normalization inside)", output=f"depth float32 1x1x{h}x{w} relative inverse depth (larger = nearer)",
            width=w, height=h, network_size=inside, usage="video", mnn_file=asset, compute_precision="fp16", weight_precision="fp16", gpu_mode=16,
            frozen_onnx_sha256=sha(source / export), mnn_sha256=sha(work / asset), validation=validation)
        print(asset, (work / asset).stat().st_size, manifest["mnn_sha256"], "worst", max(e["relative_max"] for e in validation))
        if not args.install: continue
        shutil.copyfile(work / asset, assets / asset); put(assets / asset_manifest, manifest); put(ROOT / "models/manifest" / manifest_name, manifest)
        catalog = json.loads(catalog_path.read_text(encoding="utf-8")); path = "depth-mnn/" + asset
        catalog["assets"] = [e for e in catalog["assets"] if e["path"] != path] + [dict(path=path, bytes=(assets / asset).stat().st_size, sha256=manifest["mnn_sha256"])]
        catalog["manifests"][key] = manifest; put(catalog_path, catalog)


if __name__ == "__main__":
    main()
