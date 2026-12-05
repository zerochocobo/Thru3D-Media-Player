"""Export pinned DA360 Small into the panorama depth graph. Supply the MIT upstream code and Apache-2.0 checkpoint in models/source/depth, a Python environment with PyTorch/ONNX, and licensed 2:1 panoramas via --samples. --vulkan uses reduced internal resolution and per-head 2D attention. No weights or test photos are distributed."""
import argparse
import sys
from pathlib import Path

import numpy as np
import torch

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / 'models/source/depth'
WIDTH, HEIGHT = 1036, 518
VULKAN_WIDTH, VULKAN_HEIGHT = 728, 364  # multiples of the 14-pixel patch
MEAN = np.array([0.485, 0.456, 0.406], np.float32)
STD = np.array([0.229, 0.224, 0.225], np.float32)


def attention_4d(self, x):
    b, n, c = x.shape
    heads = self.num_heads
    qkv = self.qkv(x)
    q = qkv[:, :, :c].reshape(b, n, heads, c // heads).transpose(1, 2) * self.scale
    k = qkv[:, :, c:2 * c].reshape(b, n, heads, c // heads).transpose(1, 2)
    v = qkv[:, :, 2 * c:].reshape(b, n, heads, c // heads).transpose(1, 2)
    attn = (q @ k.transpose(-2, -1)).softmax(dim=-1)
    x = (attn @ v).transpose(1, 2).reshape(b, n, c)
    return self.proj(x)


def attention_2d(self, x):
    """Batch 1: every product 2D, one head at a time, heads joined by columns."""
    b, n, c = x.shape
    heads = self.num_heads
    d = c // heads
    qkv = self.qkv(x).reshape(n, 3 * c)
    out = []
    for h in range(heads):
        q = qkv[:, h * d:(h + 1) * d] * self.scale
        k = qkv[:, c + h * d:c + (h + 1) * d]
        v = qkv[:, 2 * c + h * d:2 * c + (h + 1) * d]
        out.append((q @ k.transpose(0, 1)).softmax(dim=-1) @ v)
    return self.proj(torch.cat(out, 1).reshape(b, n, c))


def layer_norm_spelt(self, x):
    mean = x.mean(-1, keepdim=True)
    centred = x - mean
    variance = (centred * centred).mean(-1, keepdim=True)
    return centred / torch.sqrt(variance + self.eps) * self.weight + self.bias


def wrap_rows(rows, width):
    """torch.roll(rows, width // 2, -1) as two slices: the row across the pole."""
    shift = width // 2
    return torch.cat([rows[..., width - shift:], rows[..., :width - shift]], -1)


def flip_rows(rows):
    """torch.flip(rows, [-2]) without a negative-step slice (a 1-row pad is its own flip)."""
    count = rows.shape[-2]
    return rows if count == 1 else torch.cat([rows[:, :, i:i + 1] for i in reversed(range(count))], -2)


def erp_pad(x, pad_h, pad_w):
    """DA360's equirectangular padding (ERPCircularConv2d, CirPad2d) built with Slice and Concat only.
    The original writes into a zero-padded copy in place, which exports as 84 ScatterND with ~9 MB of
    int32 index tables that 8-bit weights cannot shrink. Rows above a pole come from across it (half a
    turn round, mirrored); the columns wrap round, corners included."""
    width = x.shape[-1]
    if pad_h:
        x = torch.cat([flip_rows(wrap_rows(x[:, :, :pad_h], width)), x, flip_rows(wrap_rows(x[:, :, -pad_h:], width))], -2)
    if pad_w:
        x = torch.cat([x[..., -pad_w:], x, x[..., :pad_w]], -1)
    return x


def erp_conv_forward(self, x):
    pad_h, pad_w = self._original_padding
    return self.conv(erp_pad(x, pad_h, pad_w) if pad_h or pad_w else x)


def cir_pad_forward(self, x):
    return erp_pad(x, self.pad, self.pad)


class Player(torch.nn.Module):
    def __init__(self, net, inner=None):
        super().__init__()
        self.net = net
        self.inner = inner  # (height, width) the network runs at, or None for the input's size
        self.register_buffer('mean', torch.from_numpy(MEAN).reshape(1, 3, 1, 1))
        self.register_buffer('std', torch.from_numpy(STD).reshape(1, 3, 1, 1))

    def forward(self, src):
        x = (src - self.mean) / self.std
        if self.inner is None:
            return self.net(x)['pred_disp']
        x = torch.nn.functional.interpolate(x, self.inner, mode='bilinear', align_corners=False)
        depth = self.net(x)['pred_disp']
        return torch.nn.functional.interpolate(depth, (HEIGHT, WIDTH), mode='bilinear', align_corners=False)


def network():
    sys.path.insert(0, str(SOURCE / 'da360'))
    import networks
    state = torch.load(SOURCE / 'DA360_small.pth', map_location='cpu', weights_only=True)
    net = networks.DA360(state['height'], state['width'], dinov2_encoder=state['dinov2_encoder'])
    own = net.state_dict()
    result = net.load_state_dict({k: v for k, v in state.items() if k in own}, strict=False)
    if result.missing_keys:
        raise SystemExit(f'DA360 weights miss {result.missing_keys[:5]}')
    return net.eval()


def samples(folder):
    from PIL import Image
    Image.MAX_IMAGE_PIXELS = None
    out = []
    for path in sorted(Path(folder).glob('*.jpg'))[:3]:
        image = Image.open(path).convert('RGB').resize((WIDTH, HEIGHT), Image.BILINEAR)
        out.append(np.asarray(image, np.float32).transpose(2, 0, 1)[None] / 255.0)
    out.append(np.random.default_rng(7).random((1, 3, HEIGHT, WIDTH), dtype=np.float32))
    return out


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--samples', required=True, help='folder of 2:1 panoramas for the check')
    parser.add_argument('--out', default='')
    parser.add_argument('--vulkan', action='store_true', help='the graph for Vulkan headsets (2D attention, spelt-out LayerNorm)')
    args = parser.parse_args()
    args.out = args.out or str(ROOT / ('build/depth/pano_depth_vulkan_export.onnx' if args.vulkan else 'build/depth/pano_depth_export.onnx'))
    net = network()
    frames = samples(args.samples)
    model = Player(net, (VULKAN_HEIGHT, VULKAN_WIDTH) if args.vulkan else None).eval()
    reference = []
    with torch.no_grad():
        for src in frames:
            reference.append(model(torch.from_numpy(src)).numpy())
    sys.path.insert(0, str(SOURCE / 'da360'))
    from depth_anything_v2.dinov2_layers.attention import Attention
    Attention.forward = attention_2d if args.vulkan else attention_4d  # MemEffAttention falls back to it without xFormers
    if args.vulkan:
        torch.nn.LayerNorm.forward = layer_norm_spelt
    from networks.layers import CirPad2d, ERPCircularConv2d
    ERPCircularConv2d.forward = erp_conv_forward
    CirPad2d.forward = cir_pad_forward
    worst = 0.0
    with torch.no_grad():
        for src, expected in zip(frames, reference):
            got = model(torch.from_numpy(src)).numpy()
            worst = max(worst, float(np.abs(got - expected).max() / np.abs(expected).max()))
    if worst > 1e-4:
        raise SystemExit(f'Rewritten attention and padding differ from the network: {worst}')
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    with torch.no_grad():
        torch.onnx.export(model, (torch.from_numpy(frames[0]),), str(out), opset_version=17, input_names=['src'],
                          output_names=['depth'], dynamo=False, do_constant_folding=True)
    import onnxruntime as ort
    session = ort.InferenceSession(str(out), providers=['CPUExecutionProvider'])
    exported = 0.0
    for src, expected in zip(frames, reference):
        got = session.run(None, {'src': src})[0]
        exported = max(exported, float(np.abs(got - expected).max() / np.abs(expected).max()))
    if exported > 1e-4:
        raise SystemExit(f'Exported graph differs from the network: {exported}')
    print(f'exported {out} ({out.stat().st_size // 1024 // 1024} MB) rewritten_rel_max={worst:.2e} onnx_rel_max={exported:.2e}')


if __name__ == '__main__':
    main()
