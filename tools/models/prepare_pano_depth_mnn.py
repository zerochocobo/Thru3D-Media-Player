"""Convert and validate the exported DA360 panorama graph using ONNX Runtime, onnxsim and MNN. Supply licensed samples via --samples; mnnconvert must be on PATH or selected with THRU3D_MNNCONVERT. The graph input/output contract and 8-bit weight conversion remain unchanged; no model payload is distributed."""
import argparse
import os
import shutil
import hashlib
import json
import subprocess
import sys
from pathlib import Path

import numpy as np
import onnx
import onnxruntime as ort

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))
from prepare_depth_mnn import split_patch_embedding  # noqa: E402

OUT = ROOT / 'build/depth'
ASSETS = ROOT / 'android/player-plugin/src/main/assets/depth-mnn'
MNNCONVERT = Path(os.environ.get('THRU3D_MNNCONVERT') or shutil.which('mnnconvert') or 'mnnconvert')
WIDTH, HEIGHT = 1036, 518
MNN_FILE = 'pano_depth.mnn'
VULKAN_FILE = 'pano_depth_vulkan.mnn'


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def samples(folder):
    from PIL import Image
    Image.MAX_IMAGE_PIXELS = None
    out = []
    for path in sorted(Path(folder).glob('*.jpg')):
        image = Image.open(path).convert('RGB').resize((WIDTH, HEIGHT), Image.BILINEAR)
        out.append(np.asarray(image, np.float32).transpose(2, 0, 1)[None] / 255.0)
    return out


def near(disparity):
    """The player's near map: 1st..99th percentile of the band within 60 degrees of the horizon."""
    lat = np.pi / 2 - (np.arange(HEIGHT) + 0.5) / HEIGHT * np.pi
    band = np.abs(lat) < np.radians(60)
    lo, hi = np.percentile(disparity[band], [1, 99])
    return np.clip((disparity - lo) / max(hi - lo, 1e-6), 0, 1)


def run_mnn(path, src):
    import MNN
    interpreter = MNN.Interpreter(str(path))
    session = interpreter.createSession({'numThread': 8, 'precision': 'high'})
    interpreter.getSessionInput(session, 'src').copyFrom(
        MNN.Tensor((1, 3, HEIGHT, WIDTH), MNN.Halide_Type_Float, src.copy(), MNN.Tensor_DimensionType_Caffe))
    interpreter.runSession(session)
    output = interpreter.getSessionOutput(session, 'depth')
    host = MNN.Tensor(output.getShape(), MNN.Halide_Type_Float, np.zeros(output.getShape(), np.float32), MNN.Tensor_DimensionType_Caffe)
    output.copyToHostTensor(host)
    return np.array(host.getData(), np.float32).reshape(HEIGHT, WIDTH)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--export', default='')
    parser.add_argument('--vulkan', action='store_true', help='the graph for Vulkan headsets (export_pano_depth_onnx.py --vulkan)')
    parser.add_argument('--samples', required=True)
    parser.add_argument('--install', action='store_true', help='copy the verified model into the plugin assets and the catalog')
    args = parser.parse_args()
    vulkan = args.vulkan
    args.export = args.export or str(OUT / ('pano_depth_vulkan_export.onnx' if vulkan else 'pano_depth_export.onnx'))
    mnn_file = VULKAN_FILE if vulkan else MNN_FILE
    tag = 'pano_depth_vulkan' if vulkan else 'pano_depth'
    from onnxsim import simplify
    exported = Path(args.export)
    model, ok = simplify(onnx.load(str(exported)))
    if not ok:
        raise SystemExit('onnxsim could not validate the panorama graph')
    if split_patch_embedding(model, *((728, 364) if vulkan else (WIDTH, HEIGHT))) != 1:
        raise SystemExit('Patch embedding convolution not found')
    ranks = {}
    for info in list(model.graph.value_info) + list(model.graph.output):
        ranks[info.name] = len(info.type.tensor_type.shape.dim)
    five = sorted({n.op_type for n in model.graph.node if any(ranks.get(o, 0) > 4 for o in n.output)})
    leftovers = sorted({n.op_type for n in model.graph.node} & {'Shape', 'Gather', 'Resize', 'Where', 'Expand', 'Equal'})
    if vulkan:
        ops = [n.op_type for n in model.graph.node]
        wide = [n.name for n in model.graph.node if n.op_type == 'MatMul' and ranks.get(n.output[0], 0) > 2
                and not any(i.name == n.input[1] for i in model.graph.initializer)]
        if 'LayerNormalization' in ops or 'Pow' in ops or wide:
            raise SystemExit(f'Vulkan panorama graph keeps ops MNN Vulkan runs on the CPU: '
                             f'LayerNormalization={ops.count("LayerNormalization")} Pow={ops.count("Pow")} wide attention={wide[:4]}')
    frozen = OUT / f'{tag}_frozen.onnx'
    onnx.save(model, str(frozen))
    frames = samples(args.samples)
    reference = ort.InferenceSession(str(exported), providers=['CPUExecutionProvider'])
    rewritten = ort.InferenceSession(str(frozen), providers=['CPUExecutionProvider'])
    graph_error = 0.0
    for src in frames[:2]:
        a = reference.run(None, {'src': src})[0]; b = rewritten.run(None, {'src': src})[0]
        graph_error = max(graph_error, float(np.abs(a - b).max() / np.abs(a).max()))
    if graph_error > 1e-4:
        raise SystemExit(f'Rewritten panorama graph differs from the export: {graph_error}')
    mnn_path = OUT / mnn_file
    log = subprocess.run([str(MNNCONVERT), '-f', 'ONNX', '--modelFile', str(frozen), '--MNNModel', str(mnn_path), '--bizCode', 'depth',
                          '--weightQuantBits', '8', '--weightQuantAsymmetric'], capture_output=True, text=True)
    if log.returncode != 0 or not mnn_path.is_file():
        raise SystemExit('mnnconvert failed:\n' + log.stdout + log.stderr)
    rows = []
    for src in frames:
        expected = rewritten.run(None, {'src': src})[0].reshape(HEIGHT, WIDTH)
        got = run_mnn(mnn_path, src)
        a, b = near(expected), near(got)
        rows.append(dict(corr=float(np.corrcoef(expected.ravel(), got.ravel())[0, 1]), mae=float(np.abs(a - b).mean()),
                         p99=float(np.percentile(np.abs(a - b), 99))))
    quality = dict(samples=len(rows), corr_min=min(r['corr'] for r in rows), near_mae_mean=float(np.mean([r['mae'] for r in rows])),
                   near_p99_max=max(r['p99'] for r in rows))
    if quality['corr_min'] < 0.999 or quality['near_mae_mean'] > 0.005:
        raise SystemExit(f'8-bit panorama model differs from the graph: {quality}')
    manifest = dict(schema_version=1, backend='MNN 3.6.1 Vulkan' if vulkan else 'MNN 3.6.1 OpenCL', model='DA360 Small', license='MIT (code), Apache-2.0 (weights)',
                    source='github.com/antigravity-tech/DA360 ' + (ROOT / 'models/source/depth/da360/COMMIT').read_text().strip(),
                    weights='huggingface.co/hljiang/DA360 DA360_small.pth', weights_sha256=sha(ROOT / 'models/source/depth/DA360_small.pth'),
                    input='src float32 1x3x518x1036 RGB 0..1 (ImageNet normalization folded), whole 2:1 equirectangular picture',
                    output='depth float32 1x1x518x1036 scale-invariant disparity (larger = nearer)',
                    width=WIDTH, height=HEIGHT, network_size=[728, 364] if vulkan else [WIDTH, HEIGHT], weights_bits=8, frozen_onnx_sha256=sha(frozen), mnn_sha256=sha(mnn_path),
                    mnn_file=mnn_file, usage='panorama_vulkan' if vulkan else 'panorama', dynamic_ops_left=leftovers, five_d_ops=five,
                    graph_vs_export_rel_max=graph_error, mnn_8bit_vs_graph=quality)
    manifest_name = 'pano_vulkan_manifest.json' if vulkan else 'pano_manifest.json'
    (OUT / manifest_name).write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    print(json.dumps(manifest, indent=2), f'\n{mnn_path.stat().st_size / 1e6:.1f} MB')
    if args.install:
        ASSETS.mkdir(parents=True, exist_ok=True)
        (ASSETS / mnn_file).write_bytes(mnn_path.read_bytes())
        (ASSETS / manifest_name).write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
        (ASSETS / 'LICENSE-DA360.txt').write_bytes((ROOT / 'models/source/depth/da360/LICENSE').read_bytes())
        # Committed copies: the deployment contract Build-Player checks the APK against, and the code license.
        (ROOT / ('models/manifest/da360_panorama_vulkan.json' if vulkan else 'models/manifest/da360_panorama.json')).write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
        (ROOT / 'models/licenses/DA360_MIT.txt').write_bytes((ROOT / 'models/source/depth/da360/LICENSE').read_bytes())
        catalog_path = ROOT / 'models/manifest/runtime-assets.json'
        catalog = json.loads(catalog_path.read_text(encoding='utf-8'))
        asset_path = 'depth-mnn/' + mnn_file
        catalog['assets'] = [entry for entry in catalog['assets'] if entry['path'] != asset_path]
        catalog['assets'].append(dict(path=asset_path, bytes=mnn_path.stat().st_size, sha256=manifest['mnn_sha256']))
        catalog['manifests']['pano-depth-vulkan-mnn' if vulkan else 'pano-depth-mnn'] = manifest
        catalog_path.write_text(json.dumps(catalog, indent=2) + '\n', encoding='utf-8')
        print(f'Installed panorama depth model {manifest["mnn_sha256"][:12]} -> {ASSETS}')


if __name__ == '__main__':
    main()
