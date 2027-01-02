"""Reads a TinyASR model file (.tzf, versions 1 to 7): settings, text settings, tensors, word pieces."""
import gzip
import struct

import numpy as np


class Packed:
    """Whole-number weights with one scale per `group` of a row; rows are padded with zeros to whole groups."""

    def __init__(self, dims, bits, group, codes, scale):
        self.dims, self.bits, self.group, self.codes, self.scale = dims, bits, group, codes, scale

    def dense(self):
        rows, width = self.dims[0], int(np.prod(self.dims[1:]))
        values = self.codes.reshape(rows, -1, self.group).astype(np.float32) * self.scale.astype(np.float32).reshape(rows, -1, 1)
        return values.reshape(rows, -1)[:, :width].reshape(self.dims)


class Model:
    def __init__(self, data):
        if data[:2] == b"\x1f\x8b":
            data = gzip.decompress(data)
        self.data, self.at = data, 4
        version = data[:4]
        if version[:3] != b"TZF" or version[3:] not in {b"1", b"2", b"3", b"4", b"5", b"6", b"7"}:
            raise ValueError("not a TinyASR model")
        whole, texts = version != b"TZF1", version not in {b"TZF1", b"TZF2"}
        self.settings = {}
        for _ in range(self._u32()):
            key = self._text()
            self.settings[key] = self._number("<i")
        self.texts = {}
        if texts:
            for _ in range(self._u32()):
                key = self._text()
                self.texts[key] = self._text()
        self.tensors = {}
        for _ in range(self._u32()):
            key = self._text()
            self.tensors[key] = self._tensor(whole)
        self.pieces = [self._text() for _ in range(self._u32())]
        if self.at != len(data):
            raise ValueError("unread bytes at the end")

    def dense(self, key):
        value = self.tensors[key]
        return value.dense() if isinstance(value, Packed) else value

    def languages(self):
        """The codes of the languages, in the model's order, with their writing rules."""
        count = self.settings["n_langs"]
        if not self.texts:  # versions 1 and 2 name them by number
            known = ["en", "ru", "uk", "es", "it", "pt", "uz", "fa", "km"]
            order = [known[self.settings[f"lang.{i}"]] for i in range(count)] if "lang.0" in self.settings else {3: ["en", "ru", "uk"], 4: ["en", "es", "it", "pt"]}[count]
            return [{"code": code, "own": "ґҐ" if code == "uk" else "", "quotes": "“”" if code == "km" else ""} for code in order]
        return [{"code": self.texts[f"lang.{i}"], "own": self.texts.get(f"lang.{i}.own", ""), "quotes": self.texts.get(f"lang.{i}.quotes", "")} for i in range(count)]

    def _raw(self, count):
        if count > len(self.data) - self.at:
            raise ValueError("the file ends early")
        self.at += count
        return self.data[self.at - count:self.at]

    def _number(self, kind):
        return struct.unpack(kind, self._raw(struct.calcsize(kind)))[0]

    def _u32(self):
        return self._number("<I")

    def _text(self):
        return self._raw(self._number("<H")).decode("utf-8")

    def _align(self):
        self.at = (self.at + 3) & ~3

    def _tensor(self, whole):
        packed = whole and self._number("<B") == 1
        dims = [self._u32() for _ in range(self._number("<B"))]
        count = int(np.prod(dims)) if dims else 1
        if not packed:
            self._align()
            return np.frombuffer(self._raw(4 * count), "<f4").reshape(dims)
        bits, group, half = self._number("<B"), self._u32(), self._number("<B") == 1
        self._align()
        rows = dims[0]
        row = -(-(count // rows) // group) * group
        total = rows * row
        if bits == 8:
            codes = np.frombuffer(self._raw(total), np.int8)
        elif bits == 4:
            pairs = np.frombuffer(self._raw((total + 1) // 2), np.uint8)
            codes = np.empty(pairs.size * 2, np.int8)
            codes[0::2], codes[1::2] = (pairs & 15).astype(np.int8) - 8, (pairs >> 4).astype(np.int8) - 8
            codes = codes[:total]
        else:
            raise ValueError("unknown weight width")
        self._align()
        scale = np.frombuffer(self._raw(total // group * (2 if half else 4)), "<f2" if half else "<f4")
        return Packed(dims, bits, group, codes.reshape(rows, row), scale.reshape(rows, -1))
