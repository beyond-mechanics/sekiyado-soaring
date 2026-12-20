#!/usr/bin/env python3
"""機体の glb に埋め込まれたテクスチャを、Godot が取り込み時に置くのと同じ名前（<glb 名>_<画像名>.<拡張子>）で書き出す。

  python3 godot/tools/extract_glb_textures.py godot/data/models/duo_discus_t.glb [ほかの glb ...]

Godot は glb を取り込み直しても、隣に取り出し済みの画像があるとそれを使い続ける（消しただけだと取り出しに失敗することがある）。
blender/ のスクリプトで glb を作り直したら、これで画像を書き出してから `godot --headless --path godot --import` を実行する。
"""
import json
import os
import struct
import sys

EXT = {'image/jpeg': 'jpg', 'image/png': 'png'}


def extract(path):
    with open(path, 'rb') as f:
        data = f.read()
    magic, _, _ = struct.unpack_from('<4sII', data, 0)
    assert magic == b'glTF', path
    off, js, bin_ = 12, None, None
    while off < len(data):
        n, kind = struct.unpack_from('<II', data, off)
        chunk = data[off + 8:off + 8 + n]
        if kind == 0x4E4F534A:
            js = json.loads(chunk)
        elif kind == 0x004E4942:
            bin_ = chunk
        off += 8 + n
    base = os.path.splitext(path)[0]
    out = []
    for im in js.get('images', []):
        bv = js['bufferViews'][im['bufferView']]
        o = bv.get('byteOffset', 0)
        dst = f"{base}_{im['name']}.{EXT[im['mimeType']]}"
        with open(dst, 'wb') as f:
            f.write(bin_[o:o + bv['byteLength']])
        out.append(dst)
    return out


if __name__ == '__main__':
    for p in sys.argv[1:]:
        for d in extract(p):
            print(d)
