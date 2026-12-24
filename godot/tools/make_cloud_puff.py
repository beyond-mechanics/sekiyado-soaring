#!/usr/bin/env python3
"""積雲の綿のかたまり 1 枚（data/clouds/puff.png）を作る。
カリフラワー状の縁：大きなこぶの縁に中くらいのこぶ、その縁にさらに小さなこぶ（3 段の入れ子）。
輪郭は丸い円の重なりに見えないよう、縁を細かな雲のちぎれ（ノイズ）で崩して柔らかく消す。
R＝細かな濃淡（こぶの間のくびれは暗い）、G・B＝こぶの表面の向き（板の上での x・y、0.5 が正面）、A＝不透明度。
表面の向きは、こぶを球の盛り上がりとして重ねた高さの勾配から求める（こぶの付け根で向きが滑らかにつながる）。
使い方：python3 godot/tools/make_cloud_puff.py
"""
import math, os
import numpy as np
from PIL import Image

S = 512
OUT = os.path.join(os.path.dirname(__file__), "..", "data", "clouds", "puff.png")


def value_noise(size, cells, seed):
    rng = np.random.default_rng(seed)
    g = rng.random((cells + 1, cells + 1))
    t = np.linspace(0, cells, size, endpoint=False)
    i = t.astype(int); f = t - i
    f = f * f * (3 - 2 * f)
    a = g[np.ix_(i, i)]; b = g[np.ix_(i, i + 1)]; c = g[np.ix_(i + 1, i)]; d = g[np.ix_(i + 1, i + 1)]
    fy = f[:, None]; fx = f[None, :]
    return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy


def fbm(size, seed, octaves):
    n = sum(value_noise(size, c, seed + k) * w for k, (c, w) in enumerate(octaves))
    return (n - n.min()) / (n.max() - n.min())


def lobes(rng):
    """(x, y, 半径) のこぶ。大→中→小の順に、前の段の縁に次の段を載せる"""
    L = [(0.0, 0.0, 0.42)]
    big = []
    for k in range(6):
        a = k * 2 * math.pi / 6 + rng.uniform(-0.3, 0.3)
        rr = rng.uniform(0.2, 0.3)
        big.append((math.cos(a) * rr, math.sin(a) * rr, rng.uniform(0.26, 0.33)))
    L += big
    mid = []
    for (bx, by, br) in big:
        for k in range(4):
            a = math.atan2(by, bx) + rng.uniform(-1.3, 1.3)
            r = br * rng.uniform(0.35, 0.5)
            d = br + r * rng.uniform(-0.55, -0.15)
            x, y = bx + math.cos(a) * d, by + math.sin(a) * d
            if math.hypot(x, y) + r < 0.78:
                mid.append((x, y, r))
    L += mid
    small = []
    for (mx, my, mr) in mid:
        for k in range(3):
            a = math.atan2(my, mx) + rng.uniform(-1.6, 1.6)
            r = mr * rng.uniform(0.32, 0.48)
            d = mr + r * rng.uniform(-0.6, -0.2)
            x, y = mx + math.cos(a) * d, my + math.sin(a) * d
            if math.hypot(x, y) + r < 0.8:
                small.append((x, y, r))
    L += small
    # 板いっぱいに広げる（綿の大きさは従来の絵と同じくらいに）
    return [(x * 1.22, y * 1.22, r * 1.22) for (x, y, r) in L]


def main():
    rng = np.random.default_rng(23)
    c = (np.arange(S) + 0.5) / S * 2 - 1
    px, py = np.meshgrid(c, c)
    hgt = np.zeros((S, S))          # 球の盛り上がりの高さ（こぶの和集合）
    best = np.full((S, S), -1e9)    # 一番内側に入っているこぶの深さ（輪郭用）
    second = np.full((S, S), -1e9)
    for (lx, ly, lr) in lobes(rng):
        dx = (px - lx) / lr; dy = (py - ly) / lr
        r2 = dx * dx + dy * dy
        h = np.sqrt(np.maximum(0.0, 1.0 - r2)) * lr
        hgt = np.maximum(hgt, h)
        w = (1.0 - np.sqrt(r2)) * lr
        upd = w > best
        second = np.where(upd, best, np.maximum(second, w))
        best = np.where(upd, w, best)
    # 細かなちぎれ：輪郭を崩す（大きいノイズで出入り、細かいノイズで毛羽立ち）
    n_lo = fbm(S, 41, [(6, 0.6), (13, 0.4)])
    n_hi = fbm(S, 71, [(29, 0.5), (61, 0.35), (127, 0.15)])
    edge = best + (n_lo - 0.5) * 0.06 + (n_hi - 0.5) * 0.025
    alpha = np.clip(edge / 0.07, 0, 1)
    alpha = alpha * alpha * (3 - 2 * alpha)
    # 縁の薄いところは少し透ける（中心は不透明）
    alpha *= np.clip(0.55 + hgt / 0.12, 0, 1)
    # 表面の向き：ぼかした高さの勾配（ノイズで細かい凹凸も足す）
    hs = hgt + (n_hi - 0.5) * 0.012
    k = np.array([1, 4, 6, 4, 1], float); k /= k.sum()
    for ax in (0, 1):
        hs = np.apply_along_axis(lambda v: np.convolve(np.pad(v, 2, mode="edge"), k, "valid"), ax, hs)
    gy, gx = np.gradient(hs, 2.0 / S)
    nz = np.ones_like(gx)
    ln = np.sqrt(gx * gx + gy * gy + nz)
    nx = -gx / ln; ny = -gy / ln
    crease = np.where(second > 0, np.clip(1 - np.abs(best - second) * 9, 0, 1), 0)
    shade = np.clip(0.74 + (n_hi - 0.5) * 0.3 + hgt * 0.25 - crease * 0.22, 0, 1)
    rgba = np.stack([shade, nx * 0.5 + 0.5, ny * 0.5 + 0.5, alpha], -1)
    Image.fromarray((np.clip(rgba, 0, 1) * 255 + 0.5).astype(np.uint8), "RGBA").save(OUT)
    print("wrote", OUT)


if __name__ == "__main__":
    main()
