#!/usr/bin/env python3
"""積雲の綿のかたまり 1 枚（data/clouds/puff.png）を作る。
カリフラワー状の縁＝小さな丸いこぶの集まり。
R＝細かな濃淡（こぶの間のくびれは暗い）、G・B＝こぶの表面の向き（板の上での x・y、0.5 が正面）、A＝不透明度。
使い方：python3 godot/tools/make_cloud_puff.py
"""
import math, os
import numpy as np
from PIL import Image

S = 256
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


def noise(size):
    n = sum(value_noise(size, c, 17 + k) * w for k, (c, w) in enumerate([(5, 0.5), (11, 0.25), (23, 0.15), (47, 0.1)]))
    return n


def lobes():
    L = [(0.0, 0.05, 0.5)]
    for k in range(7):
        a = k * 2 * math.pi / 7 + 0.4
        L.append((math.cos(a) * 0.36, math.sin(a) * 0.3 + 0.04, 0.3 + 0.06 * math.sin(k * 2.3)))
    for k in range(11):
        a = k * 2 * math.pi / 11 + 0.1
        rr = 0.62 + 0.06 * math.sin(k * 3.1)
        L.append((math.cos(a) * rr, math.sin(a) * rr * 0.85 + 0.02, 0.17 + 0.05 * math.cos(k * 1.7)))
    rng = np.random.default_rng(11)
    for k in range(6):
        a = rng.random() * 2 * math.pi
        rr = 0.2 + rng.random() * 0.3
        L.append((math.cos(a) * rr, math.sin(a) * rr, 0.24))
    return L


def main():
    c = (np.arange(S) + 0.5) / S * 2 - 1
    px, py = np.meshgrid(c, c)
    best = np.full((S, S), -1e9); second = np.full((S, S), -1e9)
    nx = np.zeros((S, S)); ny = np.zeros((S, S))
    for (lx, ly, lr) in lobes():
        dx = (px - lx) / lr; dy = (py - ly) / lr
        r = np.sqrt(dx * dx + dy * dy)
        depth = 1 - r
        w = depth * lr
        rn = np.maximum(r, 1e-3)
        k = np.clip(r, 0, 1)   # 縁ほど横を向く
        cx = dx / rn * k; cy = dy / rn * k
        upd = w > best
        second = np.where(upd, best, np.maximum(second, w))
        best = np.where(upd, w, best)
        nx = np.where(upd, cx, nx); ny = np.where(upd, cy, ny)
    n = noise(S)
    n = (n - n.min()) / (n.max() - n.min())
    edge = best + (n - 0.5) * 0.05
    alpha = np.clip((edge - 0.0) / 0.05, 0, 1); alpha = alpha * alpha * (3 - 2 * alpha)
    crease = np.where(second > 0, np.clip(1 - np.abs(best - second) * 5, 0, 1), 0)
    shade = np.clip(n * 0.5 + 0.5 - crease * 0.16, 0, 1)
    rgba = np.stack([shade, nx * 0.5 + 0.5, ny * 0.5 + 0.5, alpha], -1)
    Image.fromarray((rgba * 255 + 0.5).astype(np.uint8), "RGBA").save(OUT)
    print("wrote", OUT)


if __name__ == "__main__":
    main()
