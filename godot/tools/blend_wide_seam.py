# 広域写真（terrain_wide.jpg）の中に貼られた冬の写真の区画（詳細域のまわり）の縁を、外側の夏の写真の色へなじませる。
# 区画の縁（x=1487 px の縦線、y=3337 px の横線）では外側と同じ色合い、詳細域（広域地形ではくり抜かれる）の縁で元の色に戻す。
# 使い方：python3 godot/tools/blend_wide_seam.py godot/data/terrain_wide.jpg（1 回だけ。元に戻すときは git checkout）
import sys
import numpy as np
from PIL import Image

src = sys.argv[1]
im = np.asarray(Image.open(src).convert("RGB")).astype(np.float32)
H, W, _ = im.shape
X0, X1, Y1 = 1487, 2300, 3337      # 区画：x in [X0, X1)、y < Y1（上の縁は家並みに紛れて目立たないので扱わない）
HX, HY = 1664, 3200                # 詳細域（くり抜き）の左端・下端 [px]
yy, xx = np.mgrid[0:H, 0:W]
inside = (xx >= X0) & (xx < X1) & (yy < Y1) & (yy > 1250)


def stats(mask):
    v = im[mask]
    return v.mean(0), v.std(0)


band = (yy > 1300) & (yy < 3300)
mi, si = stats(inside & band & (xx < X0 + 150))
mo, so = stats(band & (xx < X0) & (xx >= X0 - 150))
mi2, si2 = stats(inside & (yy >= Y1 - 120) & (xx < 2250))
mo2, so2 = stats((yy >= Y1) & (yy < Y1 + 120) & (xx >= X0) & (xx < 2250))


def sstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


wl = np.where(inside, 1.0 - sstep(X0, HX, xx), 0.0)
wb = np.where(inside, sstep(HY, Y1, yy), 0.0)
cl = (im - mi) / si * so + mo
cb = (im - mi2) / si2 * so2 + mo2
w = np.maximum(wl, wb)
corr = np.where((wl >= wb)[..., None], cl, cb)
out = im * (1.0 - w[..., None]) + corr * w[..., None]
Image.fromarray(np.clip(out, 0, 255).astype(np.uint8)).save(src, quality=92)
print("left", mi.round(1), "->", mo.round(1), " bottom", mi2.round(1), "->", mo2.round(1))
