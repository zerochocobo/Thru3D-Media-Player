"""Turns a TinyASR model (.tzf) into ONNX files for the player's ONNX Runtime.

python -I -B tools/tinyasr/export_onnx.py MODEL.tzf[.gz] OUT_DIR [--languages en,ru]

OUT_DIR gets
  encoder.onnx          features (frames x 80), language -> sound (steps x width), 40 ms a step
  decoder.onnx          the last tokens, memory h and c, language -> text (width), h, c
  joiner.<language>.onnx  one step of sound, text, cost of silence -> token, steps to move on
The weights are the ones of the model file, unchanged: 4 and 8 bits stay 4 and 8 bits (MatMulNBits). What the
networks compute follows native code of https://github.com/dkaraush/tinyasr (388ffb2e, Apache 2.0): model.rs for
Zipformer2, zapformer.rs for Zapformer.
"""
import argparse
import json
import math
from pathlib import Path
import sys
import unicodedata

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper

sys.path.insert(0, str(Path(__file__).resolve().parent))
from tzf import Model, Packed  # noqa: E402

OPSET, IR = 17, 8
# The start of every training sample: no token at all. decoder.onnx takes the number after the last token for it.
SOUND_BANDS, WIDTH, CHANNELS = 80, 19, 128
FREQUENCIES = 64


class Graph:
    def __init__(self, model):
        self.model, self.nodes, self.weights, self.known, self.count = model, [], [], {}, 0

    def op(self, kind, *inputs, outputs=1, **attributes):
        self.count += 1
        names = [f"{kind}_{self.count}" + (f"_{i}" if outputs > 1 else "") for i in range(outputs)]
        domain = "com.microsoft" if kind == "MatMulNBits" else ""
        inputs = [self.const(value) if not isinstance(value, str) else value for value in inputs]
        self.nodes.append(helper.make_node(kind, inputs, names, name=names[0], domain=domain, **attributes))
        return names[0] if outputs == 1 else names

    def const(self, value):
        if isinstance(value, (float, np.floating)):
            value = np.array(value, np.float32)
        value = np.array(value, np.int64) if isinstance(value, (int, list, tuple)) else np.array(value)
        key = (value.dtype.str, value.shape, value.tobytes())
        if key not in self.known:
            self.known[key] = f"w{len(self.weights)}"
            self.weights.append(numpy_helper.from_array(value, self.known[key]))
        return self.known[key]

    # Weights

    def scales(self, values):
        """Half-width scales stay half width in the file; the runtime widens them once, while it loads."""
        return self.op("Cast", self.const(values), to=TensorProto.FLOAT) if values.dtype == np.float16 else self.const(values.astype(np.float32))

    def plain(self, key, shape, order=None):
        """A small weight as ordinary numbers; packed ones are unpacked while the model loads."""
        value = self.model.tensors[key]
        if not isinstance(value, Packed):
            value = np.asarray(value).reshape(shape)
            return self.const(value if order is None else value.transpose(order))
        rows, width = value.dims[0], int(np.prod(value.dims[1:]))
        blocks = value.scale.shape[1]
        codes = self.op("Cast", self.const(value.codes.reshape(rows, blocks, value.group)), to=TensorProto.FLOAT)
        out = self.op("Mul", codes, self.op("Unsqueeze", self.scales(value.scale), [2]))
        out = self.op("Reshape", out, [rows, -1])
        if value.codes.shape[1] != width:
            out = self.op("Slice", out, [0], [width], [1])
        out = self.op("Reshape", out, list(shape))
        return out if order is None else self.op("Transpose", out, perm=list(order))

    def matmul(self, x, value, bias=None, columns=None):
        """x (.. x inputs) times the rows of a weight (outputs x inputs)."""
        if isinstance(value, Packed) and not (value.bits == 4 and value.group % 16):
            rows, width = value.dims[0], int(np.prod(value.dims[1:]))
            codes, scale, group = value.codes, value.scale, value.group
            if columns is not None:
                if scale.shape[1] != 1:
                    raise ValueError("columns of a grouped weight cannot move")
                codes = codes[:, columns]
            if scale.shape[1] == 1:  # one scale a row: the same one for every block of it
                group = 64
                blocks = -(-width // group)
                padded = np.zeros((rows, blocks * group), np.int8)
                padded[:, :width] = codes[:, :width]
                codes, scale = padded, np.repeat(scale, blocks, axis=1)
            blocks = codes.shape[1] // group
            unsigned = (codes.astype(np.int16) + (1 << (value.bits - 1))).astype(np.uint8)
            if value.bits == 4:
                unsigned = unsigned[:, 0::2] | (unsigned[:, 1::2] << 4)
            inputs = [x, unsigned.reshape(rows, blocks, -1), self.scales(scale)]
            if bias is not None:
                inputs += ["", "", bias]
            return self.op("MatMulNBits", *inputs, K=width, N=rows, bits=value.bits, block_size=group, accuracy_level=4)
        dense = value.dense() if isinstance(value, Packed) else value
        dense = dense.reshape(dense.shape[0], -1)
        y = self.op("MatMul", x, np.ascontiguousarray((dense if columns is None else dense[:, columns]).T))
        return y if bias is None else self.op("Add", y, bias)

    def linear(self, x, key, bias=True):
        return self.matmul(x, self.model.tensors[key + ".weight"], np.array(self.model.dense(key + ".bias")) if bias else None)

    def scalar(self, key):
        return float(np.asarray(self.model.dense(key)).reshape(-1)[0])

    def vector(self, key):
        return np.array(self.model.dense(key)).reshape(-1)

    # Small steps shared by the networks

    def size(self, x, axis=0):
        """How long an axis is, as a one-number list for Slice, Reshape and Concat."""
        return self.op("Slice", self.op("Shape", x), [axis], [axis + 1])

    def join(self, *values, axis=0):
        return self.op("Concat", *values, axis=axis)

    def split(self, x, sizes):
        return self.op("Split", x, sizes, outputs=len(sizes), axis=1)

    def swoosh(self, x, shift, offset):
        y = self.op("Softplus", self.op("Sub", x, shift))
        return self.op("Sub", self.op("Sub", y, self.op("Mul", x, 0.08)), offset)

    def swoosh_l(self, x):
        return self.swoosh(x, 4.0, 0.035)

    def swoosh_r(self, x):
        return self.swoosh(x, 1.0, 0.3132617)

    def swash(self, x):
        y = self.op("Softplus", self.op("Sub", self.op("Mul", x, 4.0), 1.0))
        return self.op("Sub", self.op("Sub", self.op("Mul", y, 0.25), self.op("Mul", x, 0.08)), 0.07831542)

    def silu(self, x):
        return self.op("Mul", x, self.op("Sigmoid", x))

    def mix(self, before, after, scale):
        return self.op("Add", before, self.op("Mul", self.op("Sub", after, before), scale))

    def mean_square(self, x):
        return self.op("ReduceMean", self.op("Mul", x, x), axes=[-1], keepdims=1)

    def bias_norm(self, x, key):
        spread = self.op("Sqrt", self.mean_square(self.op("Sub", x, self.vector(key + ".bias"))))
        return self.op("Mul", x, self.op("Div", math.exp(self.scalar(key + ".log_scale")), spread))

    def heads(self, x, heads, width, last=False):
        """steps x (heads * width) -> heads x steps x width, or heads x width x steps."""
        return self.op("Transpose", self.op("Reshape", x, [0, heads, width]), perm=[1, 2, 0] if last else [1, 0, 2])

    def whole(self, x):
        """heads x steps x width -> steps x (heads * width)."""
        return self.op("Reshape", self.op("Transpose", x, perm=[1, 0, 2]), [0, -1])

    def by_distance(self, x, steps):
        """heads x steps x (2 steps - 1), a column for each distance -> heads x steps x steps: row i, column j takes distance j - i."""
        long = self.op("Pad", x, [0, 0, 0, 0, 0, 1])
        long = self.op("Reshape", long, [0, -1])
        first = self.op("Sub", steps, [1])
        row = self.op("Sub", self.op("Mul", steps, [2]), [1])
        long = self.op("Slice", long, first, self.op("Add", first, self.op("Mul", steps, row)), [1])
        long = self.op("Reshape", long, self.join([0], steps, row))
        return self.op("Slice", long, [0], steps, [2])

    def along(self, x, weight, groups, left, right, bias=None):
        """A convolution over the steps of x (steps x channels)."""
        y = self.op("Unsqueeze", self.op("Transpose", x, perm=[1, 0]), [0])
        inputs = [y, weight] + ([bias] if bias is not None else [])
        y = self.op("Conv", *inputs, group=groups, pads=[left, right])
        return self.op("Transpose", self.op("Squeeze", y, [0]), perm=[1, 0])

    def repeat_last(self, x, steps, multiple):
        """x (steps x width) with its last row repeated until the steps are a multiple."""
        if multiple == 1:
            return x, steps
        more = self.op("Mod", self.op("Sub", [multiple], self.op("Mod", steps, [multiple])), [multiple])
        last = self.op("Slice", x, [-1], [1 << 62], [0])
        x = self.join(x, self.op("Expand", last, self.join(more, [1])))
        return x, self.op("Add", steps, more)

    def save(self, path, name, inputs, outputs, notes=None):
        graph = helper.make_graph(self.nodes, name, inputs, outputs, self.weights)
        model = helper.make_model(graph, opset_imports=[helper.make_opsetid("", OPSET), helper.make_opsetid("com.microsoft", 1)],
                                  producer_name="thru3d-tinyasr", ir_version=IR)
        for key, value in (notes or {}).items():
            model.metadata_props.add(key=key, value=value)
        onnx.checker.check_model(model)
        path.write_bytes(model.SerializeToString())


def front(g, x, first, second, third, act, out_act):
    """Three convolutions and ConvNeXt: features (frames x 80) -> steps x (19 * 128), and the steps."""
    t = g.model.tensors
    channels = [t[f"encoder_embed.conv.{n}.weight"].dims[0] if isinstance(t[f"encoder_embed.conv.{n}.weight"], Packed) else t[f"encoder_embed.conv.{n}.weight"].shape[0] for n in (first, second, third)]
    x = g.op("Unsqueeze", x, [0, 1])
    before = 1
    for n, c, strides, pads in zip((first, second, third), channels, ([1, 1], [2, 2], [1, 2]), ([0, 1, 0, 1], [0] * 4, [0] * 4)):
        key = f"encoder_embed.conv.{n}"
        x = act(g.op("Conv", x, g.plain(key + ".weight", (c, before, 3, 3)), g.vector(key + ".bias"), strides=strides, pads=pads))
        before = c
    key = "encoder_embed.convnext."
    y = g.op("Conv", x, g.plain(key + "depthwise_conv.weight", (CHANNELS, 1, 7, 7)), g.vector(key + "depthwise_conv.bias"), group=CHANNELS, pads=[3] * 4)
    rows = lambda v: g.op("Transpose", g.op("Squeeze", v, [0]), perm=[1, 2, 0])  # noqa: E731  steps x 19 x 128
    y = g.linear(out_act(g.linear(rows(y), key + "pointwise_conv1")), key + "pointwise_conv2")
    x = g.op("Reshape", g.op("Add", y, rows(x)), [0, WIDTH * CHANNELS])
    # The weight counts channel by channel, x band by band.
    order = np.arange(CHANNELS * WIDTH).reshape(CHANNELS, WIDTH).T.reshape(-1)
    x = g.matmul(x, t["encoder_embed.out.weight"], g.vector("encoder_embed.out.bias"), order)
    return x, g.size(x)


def zipformer(g, x, language):
    s, vector = g.model.settings, g.vector
    x, full = front(g, x, 0, 4, 7, g.swoosh_r, g.swoosh_l)
    x = g.bias_norm(x, "encoder_embed.out_norm")
    count = s["n_stacks"]
    dims = [s[f"encoder_dim.{i}"] for i in range(count)]
    x = g.op("Add", x, g.op("Gather", g.model.dense("lang_embed.weight").reshape(-1, dims[0])[:s["n_langs"]].copy(), language))
    outs = []
    width = dims[0]

    def shrink(y, steps, key, factor, d):
        weights = vector(key)
        weights = np.exp(weights - weights.max())
        weights = (weights / weights.sum()).astype(np.float32)
        y, _ = g.repeat_last(y, steps, factor)
        y = g.op("Reshape", y, [-1, factor, d])
        return g.op("ReduceSum", g.op("Mul", y, weights.reshape(1, factor, 1)), [1], keepdims=0)

    for i in range(count):
        d, factor = dims[i], s[f"downsampling_factor.{i}"]
        if d < width:
            x = g.op("Slice", x, [0], [d], [1])
        elif d > width:
            x = g.op("Pad", x, [0, 0, 0, d - width])
        width = d
        base = f"encoder.encoders.{i}"
        before, steps = x, full
        if factor > 1:
            x = shrink(x, full, base + ".downsample.bias", factor, d)
            steps = g.size(x)
        positions = distances(g, steps, s["pos_dim"])
        for layer in range(s[f"num_encoder_layers.{i}"]):
            x = zip_layer(g, x, steps, positions, base + ("" if factor == 1 else ".encoder") + f".layers.{layer}", d, s, i)
        if factor > 1:
            x = g.op("Expand", g.op("Unsqueeze", x, [1]), [1, factor, 1])
            x = g.op("Slice", g.op("Reshape", x, [-1, d]), [0], full, [0])
            x = g.mix(before, x, vector(base + ".out_combiner.bypass_scale"))
        outs.append(x)
    # The last stack, then the channels only wider, earlier stacks have.
    parts, width = [outs[-1]], dims[-1]
    for i in reversed(range(count - 1)):
        if dims[i] > width:
            parts.append(g.op("Slice", outs[i], [width], [dims[i]], [1]))
            width = dims[i]
    factor = vector("encoder.downsample_output.bias").size
    return shrink(g.join(*parts, axis=1) if len(parts) > 1 else parts[0], full, "encoder.downsample_output.bias", factor, width)


def distances(g, steps, width):
    """What the attention knows about each distance -(steps - 1) .. steps - 1: 2 steps - 1 rows."""
    last = g.op("Squeeze", steps, [0])
    at = g.op("Cast", g.op("Range", g.op("Sub", 1, last), last, 1), to=TensorProto.FLOAT)
    root = math.sqrt(width)
    near = g.op("Sub", g.op("Log", g.op("Add", g.op("Abs", at), root)), math.log(root))
    angle = g.op("Atan", g.op("Mul", g.op("Mul", g.op("Sign", at), near), root / (width / (2 * math.pi))))
    angles = g.op("Mul", g.op("Unsqueeze", angle, [1]), np.arange(1, width // 2 + 1, dtype=np.float32).reshape(1, -1))
    pairs = g.op("Reshape", g.join(g.op("Unsqueeze", g.op("Cos", angles), [2]), g.op("Unsqueeze", g.op("Sin", angles), [2]), axis=2), [0, width])
    rows = g.size(pairs)
    return g.join(g.op("Slice", pairs, [0], [width - 1], [1]), g.op("Expand", np.ones((1, 1), np.float32), g.join(rows, [1])), axis=1)


def zip_layer(g, x, steps, positions, key, d, s, i):
    heads, q, p, kernel = (s[f"{name}.{i}"] for name in ("num_heads", "query_head_dim", "pos_head_dim", "cnn_module_kernel"))
    key += "."
    before = x
    content, keys, places = g.split(g.linear(x, key + "self_attn_weights.in_proj"), [heads * q, heads * q, heads * p])
    scores = g.op("MatMul", g.heads(content, heads, q), g.heads(keys, heads, q, last=True))
    table = g.heads(g.linear(positions, key + "self_attn_weights.linear_pos", bias=False), heads, p, last=True)
    scores = g.op("Add", scores, g.by_distance(g.op("MatMul", g.heads(places, heads, p), table), steps))
    weights = g.op("Softmax", scores, axis=-1)
    add = lambda a, b: g.op("Add", a, b)  # noqa: E731

    def forward(x, name):
        return add(x, g.linear(g.swoosh_l(g.linear(x, key + name + ".in_proj")), key + name + ".out_proj"))

    def attend(x, name):
        values = g.linear(x, key + name + ".in_proj")
        width = g.model.tensors[key + name + ".in_proj.bias"].size // heads
        return add(x, g.linear(g.whole(g.op("MatMul", weights, g.heads(values, heads, width))), key + name + ".out_proj"))

    def gated(x):
        hidden = 3 * d // 4
        gate, value, after = g.split(g.linear(x, key + "nonlin_attention.in_proj"), [hidden] * 3)
        y = g.op("MatMul", g.op("Gather", weights, 0, axis=0), g.op("Mul", value, g.op("Tanh", gate)))
        return add(x, g.linear(g.op("Mul", y, after), key + "nonlin_attention.out_proj"))

    def convolve(x, name):
        name = key + name + "."
        part = name + "depthwise_conv."
        value, gate = g.split(g.linear(x, name + "in_proj"), [d, d])
        y = g.op("Mul", value, g.op("Sigmoid", gate))
        half = kernel // 2
        past = g.along(y, g.plain(part + "causal_conv.weight", (d, 1, half + 1)), d, half, 0, g.vector(part + "causal_conv.bias"))
        around = g.along(y, g.plain(part + "chunkwise_conv.weight", (d, 1, kernel)), d, half, half, g.vector(part + "chunkwise_conv.bias"))
        # The first and last `kernel` steps, where part of the kernel lies outside, are scaled.
        edges = g.plain(part + "chunkwise_conv_scale", (2, d, kernel), (0, 2, 1))
        rest = g.op("Expand", np.zeros((1, 1), np.float32), g.join(steps, [d]))
        start = g.op("Slice", g.join(g.op("Gather", edges, 0, axis=0), rest), [0], steps, [0])
        end = g.op("Slice", g.join(rest, g.op("Gather", edges, 1, axis=0)), g.op("Neg", steps), [1 << 62], [0])
        around = g.op("Mul", around, g.op("Add", g.op("Add", start, end), 1.0))
        return add(x, g.linear(g.swoosh_r(add(past, around)), name + "out_proj"))

    x = convolve(attend(gated(forward(x, "feed_forward1")), "self_attn1"), "conv_module1")
    x = g.mix(before, forward(x, "feed_forward2"), g.vector(key + "bypass_mid.bypass_scale"))
    x = forward(convolve(attend(x, "self_attn2"), "conv_module2"), "feed_forward3")
    return g.mix(before, g.bias_norm(x, key + "norm"), g.vector(key + "bypass.bypass_scale"))


def zapformer(g, x, language):
    s, t, vector, scalar = g.model.settings, g.model.tensors, g.vector, g.scalar
    x, steps = front(g, x, 0, 3, 5, g.swash, g.swash)
    x = g.op("Mul", x, 0.15)
    count, base = s["n_stacks"], s["encoder_dim.0"]
    factors = [s[f"downsampling_factor.{i}"] for i in range(count)]
    x = g.op("Add", x, g.op("Gather", g.model.dense("lang_embed.weight").reshape(-1, base)[:s["n_langs"]].copy(), language))
    x, padded = g.repeat_last(x, steps, max(factors))
    table = rhythm(g, padded)

    def rms(x, key):
        floor = max(scalar(key + ".eps") ** 2, 1e-12)
        return g.op("Mul", x, g.op("Div", scalar(key + ".scale"), g.op("Sqrt", g.op("Add", g.mean_square(x), floor))))

    for i, factor in enumerate(factors):
        d = s[f"encoder_dim.{i}"]
        heads, q, v, p, kernel = (s[f"{name}.{i}"] for name in ("num_heads", "query_head_dim", "value_head_dim", "pos_head_dim", "cnn_module_kernel"))
        stack = f"encoder.encoders.{i}."
        n = padded if factor == 1 else g.op("Div", padded, [factor])
        counted = g.op("Unsqueeze", g.op("Cast", g.op("Range", 1, g.op("Add", g.op("Squeeze", n, [0]), 1), 1), to=TensorProto.FLOAT), [1])
        places = g.op("Slice", table, g.op("Sub", padded, n), g.op("Sub", g.op("Add", padded, n), [1]), [1])
        project = t[stack + "proj.weight"]
        y = g.matmul(g.op("Reshape", x, [-1, base * factor]), project)
        mix = vector(stack + "residual_scales")
        total = g.op("Mul", y, float(mix[0]))
        y = g.op("Mul", y, scalar(stack + "input_scale"))

        def so_far(x, key):
            return g.op("Mul", g.op("Div", g.op("CumSum", x, 0), counted), vector(key + ".weighted_mean.weights"))

        def forward(x, key):
            return g.linear(g.silu(g.linear(x, key + ".in_proj")), key + ".out_proj")

        def attend(quiet, x, key):
            content, keys, spots = g.split(g.linear(rms(quiet, key + ".in_norm"), key + ".qkp_in_proj"), [heads * q, heads * q, heads * p])
            scores = g.op("MatMul", g.op("Mul", g.heads(content, heads, q), 1 / math.sqrt(q)), g.heads(keys, heads, q, last=True))
            learned = g.op("MatMul", g.plain(key + ".rel_pos.weight", (heads, p, 2 * FREQUENCIES)), places)
            scores = g.op("Add", scores, g.by_distance(g.op("MatMul", g.heads(spots, heads, p), learned), n))
            value, enter, leave = g.split(g.linear(x, key + ".vg_in_proj"), [heads * v] * 3)
            value = g.op("Mul", value, g.op("Sigmoid", enter))
            seen = g.whole(g.op("MatMul", g.op("Softmax", scores, axis=-1), g.heads(value, heads, v)))
            return g.linear(g.op("Mul", g.op("Add", seen, so_far(value, key)), g.op("Sigmoid", leave)), key + ".out_proj")

        def convolve(x, key):
            value, gate = g.split(g.linear(g.op("Mul", x, 3.0), key + ".in_proj"), [d, d])
            z = g.op("Add", g.along(value, g.plain(key + ".depthwise_conv.weight", (d, 1, kernel)), d, kernel - 1, 0), so_far(value, key))
            return g.linear(g.silu(g.op("Mul", z, g.op("Sigmoid", gate))), key + ".out_proj")

        for layer in range(s[f"num_encoder_layers.{i}"]):
            key = f"{stack}layers.{layer}."
            before = y
            y = g.op("Add", y, forward(y, key + "feed_forward1"))
            y = g.op("Add", y, attend(before, y, key + "self_attn"))
            if kernel:
                y = g.op("Add", y, convolve(y, key + "conv_module"))
                y = g.op("Add", y, forward(y, key + "feed_forward2"))
            y = g.mix(before, y, 0.25)
            frames = 100.0 * abs(scalar(key + "norm.ballast_frames"))
            power = g.op("Add", g.op("CumSum", g.mean_square(y), 0), frames * scalar(key + "norm.ballast_rms") ** 2)
            level = g.op("Sqrt", g.op("Div", g.op("Add", counted, frames), g.op("Max", power, 1e-12)))
            y = g.op("Mul", y, g.op("Add", g.op("Mul", level, scalar(key + "norm.scale")), scalar(key + "norm.offset")))
            y = g.op("Clip", y, -5.0, 5.0)
            total = g.op("Add", total, g.op("Mul", y, float(mix[layer + 1])))
        dense = project.dense() if isinstance(project, Packed) else project
        x = g.op("Add", x, g.op("Reshape", g.op("MatMul", total, np.array(dense).reshape(d, -1)), [-1, base]))
    step = s.get("output_downsampling_factor", 2)
    kept = g.op("Div", g.op("Add", steps, [step - 1]), [step])
    x = g.op("Slice", g.op("Reshape", x, [-1, base * step]), [0], kept, [0])
    return rms(x, "encoder.out_norm")


def rhythm(g, steps):
    """The triangular waves Zapformer tells distances by: (2 x 64) x (2 steps - 1), worked out in double precision."""
    low = 0.001
    edge, top = math.log(low), math.log(1 + low)
    f = np.array([0.0] + [math.pi * (math.exp(edge + (top - edge) * k / (FREQUENCIES - 1)) - low) for k in range(1, FREQUENCIES)])
    left, right = np.empty_like(f), np.empty_like(f)
    left[0], left[1:] = f[1] - f[0], f[1:] - f[:-1]
    right[-1], right[:-1] = f[-1] - f[-2], f[1:] - f[:-1]
    middle = 0.5 * (left + right)
    column = lambda v: v.reshape(-1, 1)  # noqa: E731
    at = g.op("Cast", g.op("Range", 1, g.op("Squeeze", steps, [0]), 1), to=TensorProto.DOUBLE)
    square = g.op("Mul", at, at)

    def waves(turn):  # the runtime has Sin for double numbers, not Cos
        centre, before, after = (g.op("Sin", g.op("Add", g.op("Mul", column(v), at), turn)) for v in (f, f - right, f + left))
        value = g.op("Add", g.op("Mul", g.op("Sub", centre, before), column(1 / (right * middle))), g.op("Mul", g.op("Sub", centre, after), column(1 / (left * middle))))
        return g.op("Cast", g.op("Div", value, square), to=TensorProto.FLOAT)

    even, odd = waves(np.array([math.pi / 2])), waves(np.array([0.0]))
    back = lambda v: g.op("Slice", v, [-1], [-(1 << 62)], [1], [-1])  # noqa: E731
    centre = np.concatenate([np.ones((FREQUENCIES, 1), np.float32), np.zeros((FREQUENCIES, 1), np.float32)])
    return g.join(g.join(back(even), g.op("Neg", back(odd))), centre, g.join(even, odd), axis=1)


def tensor(name, kind, shape):
    return helper.make_tensor_value_info(name, kind, shape)


def rename(g, pairs):
    return [g.nodes.append(helper.make_node("Identity", [value], [name])) for value, name in pairs]


def encoder(model, path):
    g = Graph(model)
    zap = model.texts.get("arch") == "zapformer" or model.settings.get("arch") == 1
    x = (zapformer if zap else zipformer)(g, "features", "language")
    x = g.linear(x, "joiner.encoder_proj")
    rename(g, [(x, "sound")])
    width = model.dense("joiner.encoder_proj.bias").size
    g.save(path, "encoder", [tensor("features", TensorProto.FLOAT, ["frames", SOUND_BANDS]), tensor("language", TensorProto.INT64, [])],
           [tensor("sound", TensorProto.FLOAT, ["steps", width])])
    return width


def decoder(model, path, width):
    g = Graph(model)
    s, t = model.settings, model.tensors
    context = s["context"]
    table = t["decoder.embedding.weight"]
    # One more row, all zero: no token.
    if isinstance(table, Packed) and table.scale.shape[1] == 1:
        d = table.dims[1]
        codes = np.concatenate([table.codes[:, :d], np.zeros((1, d), np.int8)])
        scale = np.concatenate([table.scale, np.zeros((1, 1), table.scale.dtype)])
        rows = g.op("Mul", g.op("Cast", g.op("Gather", codes, "tokens"), to=TensorProto.FLOAT), g.op("Cast", g.op("Gather", scale, "tokens"), to=TensorProto.FLOAT))
    else:
        dense = model.dense("decoder.embedding.weight")
        d = dense.shape[1]
        rows = g.op("Gather", np.concatenate([dense, np.zeros((1, d), np.float32)]), "tokens")
    second = s.get("dec_conv2_k", 0)
    first = context + 1 - second if second > 1 else context
    y = g.op("Relu", g.along(rows, g.plain("decoder.conv.weight", (d, 4, first)), d // 4, 0, 0))
    if second > 1:
        z = g.along(y, g.plain("decoder.conv2_dw.weight", (d, 1, second)), d, 0, 0, g.vector("decoder.conv2_dw.bias"))
        value, gate = g.split(g.linear(z, "decoder.conv2_in"), [d // 2] * 2)
        z = g.linear(g.op("Mul", value, g.silu(gate)), "decoder.conv2_out", bias=False)
        y = g.op("Add", g.op("Slice", y, [-1], [1 << 62], [0]), g.op("Mul", z, g.scalar("decoder.conv2_gate.g")))
    memory = 0
    inputs = [tensor("tokens", TensorProto.INT64, [context]), tensor("language", TensorProto.INT64, [])]
    outputs = [tensor("text", TensorProto.FLOAT, [1, width])]
    if "decoder.lstm.weight_ih_l0" in t:
        memory = g.vector("decoder.lstm.bias_hh_l0").size // 4
        last = g.op("Slice", rows, [-1], [1 << 62], [0])
        gates = g.op("Add", g.matmul(last, t["decoder.lstm.weight_ih_l0"], g.vector("decoder.lstm.bias_ih_l0") + g.vector("decoder.lstm.bias_hh_l0")),
                     g.matmul("h", t["decoder.lstm.weight_hh_l0"]))
        enter, keep, new, show = g.split(gates, [memory] * 4)
        c = g.op("Add", g.op("Mul", g.op("Sigmoid", keep), "c"), g.op("Mul", g.op("Sigmoid", enter), g.op("Tanh", new)))
        h = g.op("Mul", g.op("Sigmoid", show), g.op("Tanh", c))
        y = g.op("Add", y, g.op("Mul", g.matmul(h, t["decoder.lstm_proj.weight"]), g.scalar("decoder.lstm_gate_m.g")))
        rename(g, [(h, "next_h"), (c, "next_c")])
        inputs += [tensor(name, TensorProto.FLOAT, [1, memory]) for name in ("h", "c")]
        outputs += [tensor(name, TensorProto.FLOAT, [1, memory]) for name in ("next_h", "next_c")]
    if "lang_dec.weight" in t:
        y = g.op("Add", y, g.op("Gather", model.dense("lang_dec.weight").reshape(-1, d)[:s["n_langs"]].copy(), "language"))
    rename(g, [(g.linear(y, "joiner.decoder_proj"), "text")])
    g.save(path, "decoder", inputs, outputs)
    return {"context": context, "memory": memory, "nothing": table.dims[0] if isinstance(table, Packed) else table.shape[0]}


def allowed(model, index):
    """The tokens one language may write: the shared ones, the first block unless it is another language's own, its
    own block, and no piece with a letter that belongs to another language."""
    s, languages = model.settings, model.languages()
    shared, size = s["shared"], s["lang_size"]
    ids = list(range(shared + size if s.get("first_block_all", 1) or index == 0 else shared))
    if index:
        ids += range(shared + index * size, shared + (index + 1) * size)
    theirs = {letter for other in languages for letter in other["own"]} - set(languages[index]["own"])
    return [i for i in ids if i >= len(model.pieces) or not theirs & set(model.pieces[i])]


def joiner(model, path, width, index, facts):
    g = Graph(model)
    ids = np.array(allowed(model, index), np.int64)
    if ids[0]:
        raise ValueError("silence is not the first token")
    table = model.tensors["joiner.output_linear.weight"]
    rows = Packed([len(ids)] + list(table.dims[1:]), table.bits, table.group, table.codes[ids], table.scale[ids]) if isinstance(table, Packed) else table[ids]
    both = g.op("Tanh", g.op("Add", "sound", "text"))
    scores = g.matmul(both, rows, model.dense("joiner.output_linear.bias")[ids].copy())
    cost = np.zeros((1, len(ids)), np.float32)
    cost[0, 0] = 1
    best = g.op("ArgMax", g.op("Sub", scores, g.op("Mul", cost, "silence_cost")), axis=1, keepdims=0)
    timed = "joiner.duration_linear.bias" in model.tensors
    silent = g.op("Equal", best, 0)
    if timed:  # silence always moves on
        length = g.linear(both, "joiner.duration_linear")
        count = model.dense("joiner.duration_linear.bias").size
        after = g.op("Add", g.op("ArgMax", g.op("Slice", length, [1], [count], [1]), axis=1, keepdims=0), 1)
        move = g.op("Where", silent, after, g.op("ArgMax", length, axis=1, keepdims=0))
    else:
        move = g.op("Cast", silent, to=TensorProto.INT64)
    rename(g, [(g.op("Gather", ids, best), "token"), (move, "move")])
    language = model.languages()[index]
    notes = {"language": str(index), "code": language["code"], "quotes": language["quotes"], "most": "5" if timed else "3",
             "context": str(facts["context"]), "memory": str(facts["memory"]), "nothing": str(facts["nothing"]),
             "pieces": "\n".join(f"{i} {model.pieces[i]}" for i in ids if i < len(model.pieces))}
    if any("\n" in piece for piece in model.pieces):
        raise ValueError("a piece holds a line end")
    g.save(path, "joiner", [tensor(name, TensorProto.FLOAT, [1, width]) for name in ("sound", "text")] + [tensor("silence_cost", TensorProto.FLOAT, [])],
           [tensor(name, TensorProto.INT64, [1]) for name in ("token", "move")], notes)


def plain(code):
    """How a language is called in file names and lists: no-Bokmål is no-Bokmal."""
    return unicodedata.normalize("NFKD", code).encode("ascii", "ignore").decode()


def export(source, out, languages=None):
    model = Model(Path(source).read_bytes())
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    codes = [plain(language["code"]) for language in model.languages()]
    wanted = languages or codes
    width = encoder(model, out / "encoder.onnx")
    facts = decoder(model, out / "decoder.onnx", width)
    for code in wanted:
        joiner(model, out / f"joiner.{code}.onnx", width, codes.index(code), facts)
    return {"languages": codes, "exported": wanted, **facts}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("model")
    parser.add_argument("out")
    parser.add_argument("--languages", type=lambda value: value.split(","))
    args = parser.parse_args()
    print(json.dumps(export(args.model, args.out, args.languages), ensure_ascii=False))
