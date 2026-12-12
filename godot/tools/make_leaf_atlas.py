#!/usr/bin/env python3
"""木の葉のテクスチャ（data/scenery/protos_0.png、src/world/trees.js が描いた絵）の葉の部分を、
CC0 の葉の写真（ambientCG LeafSet024・LeafSet013、data/near/leaf_*）を 1 枚ずつ並べ直した絵に置き換えて
data/near/tree_atlas.png（2 倍の解像度）を作る。形（切り抜きの輪郭）は元の絵に合わせるので、木の形と UV はそのまま。
色は元の絵の平均色にそろえる（個体ごとの色＝紅葉・濃淡はシェーダーで掛ける）。

  python3 godot/tools/make_leaf_atlas.py     … bake_scenery.mjs で景観を焼き直したら、もう一度実行する
"""
import math, os, random
import numpy as np
from PIL import Image, ImageFilter, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, '..', 'data')
SCALE = 2


def leaves(name, min_area=400):
    """葉の写真 1 枚ずつを切り出す（RGBA）"""
    col = Image.open(os.path.join(DATA, 'near', f'{name}_albedo.jpg')).convert('RGB')
    al = Image.open(os.path.join(DATA, 'near', f'{name}_alpha.png')).convert('L')
    a = np.asarray(al) > 128
    # 連結成分（簡易：外接矩形を行・列の投影で分ける）
    out = []
    cols = np.where(a.any(0))[0]
    groups = np.split(cols, np.where(np.diff(cols) > 4)[0] + 1)
    for g in groups:
        sub = a[:, g[0]:g[-1] + 1]
        rows = np.where(sub.any(1))[0]
        for rg in np.split(rows, np.where(np.diff(rows) > 4)[0] + 1):
            x0, x1, y0, y1 = g[0], g[-1] + 1, rg[0], rg[-1] + 1
            if (x1 - x0) * (y1 - y0) < min_area:
                continue
            im = col.crop((x0, y0, x1, y1)).convert('RGBA')
            im.putalpha(al.crop((x0, y0, x1, y1)))
            out.append(im)
    return out


def normalize(im, target):
    """葉の写真の平均色を target（元の絵の色）にそろえ、明暗のむらは残す"""
    a = np.asarray(im).astype(np.float32)
    m = a[..., 3] > 128
    mean = a[m][:, :3].mean(0) if m.any() else np.array([128, 128, 128])
    lum = (a[..., :3] @ np.array([0.299, 0.587, 0.114])) / max(1.0, float(mean @ np.array([0.299, 0.587, 0.114])))
    # 明るさ（葉脈・つや）は写真から、色みは元の絵から。写真の色を少しだけ残す
    tgt = np.asarray(target, dtype=np.float32)
    rgb = np.clip(tgt[None, None, :] * lum[..., None] * 0.85 + a[..., :3] * (tgt / np.maximum(mean, 1.0)) * 0.15, 0, 255)
    return Image.fromarray(np.dstack([rgb, a[..., 3]]).astype(np.uint8), 'RGBA')


def scatter(region, mask, pool, n, size, target, rng, outward=True, lance=False):
    """mask（元の絵の切り抜き）の中に葉を n 枚、奥から手前へ重ねる。内側・下側ほど暗く（樹冠の中の陰）"""
    w, h = region.size
    ys, xs = np.where(mask)
    cx, cy = xs.mean(), ys.mean()
    rr = max(1.0, np.sqrt(((xs - cx) ** 2 + (ys - cy) ** 2).max()))
    pts = []
    for _ in range(n):
        i = rng.randrange(len(xs))
        pts.append((xs[i] + rng.uniform(-2, 2), ys[i] + rng.uniform(-2, 2)))
    # 中心に近いもの・上にあるものほど後ろ（先に描く）
    pts.sort(key=lambda p: -math.hypot(p[0] - cx, p[1] - cy) + 0.3 * p[1])
    pts.reverse()
    for (x, y) in pts:
        lf = rng.choice(pool)
        d = math.hypot(x - cx, y - cy) / rr
        s = size * rng.uniform(0.75, 1.2) * (0.85 + 0.3 * d)
        k = s / max(lf.size)
        lf = lf.resize((max(2, int(lf.size[0] * k)), max(2, int(lf.size[1] * k))), Image.LANCZOS)
        ang = math.degrees(math.atan2(-(y - cy), x - cx)) - 90 if outward else rng.uniform(-35, 35)
        ang += rng.uniform(-40, 40)
        if lance:
            ang = rng.uniform(-70, 70) + 180 * (rng.random() < 0.5)
        lf = lf.rotate(ang, expand=True, resample=Image.BICUBIC)
        shade = 0.62 + 0.38 * min(1.0, d * 1.2) - 0.12 * (y / h)
        v = shade * rng.uniform(0.9, 1.08)
        t = tuple(int(c * v) for c in target)
        lf = normalize(lf, t)
        region.alpha_composite(lf, (int(x - lf.size[0] / 2), int(y - lf.size[1] / 2)))


def main():
    src = Image.open(os.path.join(DATA, 'scenery', 'protos_0.png')).convert('RGBA')
    W, H = src.size
    big = src.resize((W * SCALE, H * SCALE), Image.LANCZOS)
    rng = random.Random(7)
    a = np.asarray(src).astype(np.float32)
    jobs = [  # (u0, u1, 葉, 枚数, 大きさ[px], 外向き, 細い葉)
        (0.0, 0.25, leaves('leaf_broad'), 620, 44, True, False),
        (0.5, 0.75, leaves('leaf_lance'), 520, 46, False, True),
    ]
    for u0, u1, pool, n, size, outward, lance in jobs:
        x0, x1 = int(u0 * W), int(u1 * W)
        reg = a[:, x0:x1]
        m = reg[..., 3] > 128
        target = reg[m][:, :3].mean(0)
        # 輪郭：元の切り抜きを少し太らせ、拡大
        mk = Image.fromarray((m * 255).astype(np.uint8)).filter(ImageFilter.MaxFilter(5)).resize(((x1 - x0) * SCALE, H * SCALE), Image.BILINEAR)
        mask_big = np.asarray(mk) > 128
        region = Image.new('RGBA', ((x1 - x0) * SCALE, H * SCALE), tuple(int(c) for c in target) + (0,))
        scatter(region, mask_big, pool, n, size, target, rng, outward, lance)
        # 切り抜きの縁の外は消す（隣の領域へはみ出さない）
        ra = np.asarray(region).copy()
        ra[..., 3] = np.where(np.asarray(mk.filter(ImageFilter.MaxFilter(9))) > 0, ra[..., 3], 0)
        # 透明な所の色を葉の色で埋める（縮小したときに縁が黒くならない）
        ra[ra[..., 3] < 8, :3] = (target * 0.7).astype(np.uint8)
        big.paste(Image.fromarray(ra, 'RGBA'), (x0 * SCALE, 0))
    out = os.path.join(DATA, 'near', 'tree_atlas.png')
    big.save(out, optimize=True)
    print('saved', out, big.size)


def reeds():
    """ヨシ・ススキの株の板（data/scenery/protos_1.png の代わり）。先の細い葉と、上の柔らかい穂。
    葉の明暗のむらは枯れ草の写真（Poly Haven withered_grass、data/near/dry_albedo.jpg）から取る。
    株の輪郭は根元が細く上が広がる扇形にして、遠くで板の四角が見えないようにする。glTF の向きに合わせて上下反転して保存"""
    from PIL import ImageDraw
    S = 512
    rng = random.Random(91)
    dry = np.asarray(Image.open(os.path.join(DATA, 'near', 'dry_albedo.jpg')).convert('L').resize((S, S))).astype(np.float32)
    dry = dry / dry.mean()
    img = Image.new('RGBA', (S, S), (200, 188, 150, 0))
    d = ImageDraw.Draw(img)
    blades = []
    for k in range(150):
        x0 = S * (0.5 + rng.gauss(0, 0.09))
        top = S * (0.04 + rng.random() * 0.4)
        lean = (x0 - S / 2) * rng.uniform(0.8, 2.2) + rng.uniform(-40, 40)
        lean = max(12 - x0, min(S - 12 - x0, lean))   # 先が板の外へ出ない
        blades.append((top, x0, lean, rng.random()))
    blades.sort(key=lambda b: -b[0])   # 低い葉から（奥）
    for top, x0, lean, r in blades:
        l = 0.55 + 0.4 * r
        w0 = rng.uniform(3.0, 6.0)
        n = 14
        pts_l, pts_r = [], []
        for i in range(n + 1):
            t = i / n
            y = S - (S - top) * t
            x = x0 + lean * t * t
            w = w0 * (1 - t) ** 0.8 + 0.4
            pts_l.append((x - w, y)); pts_r.append((x + w, y))
        col = (int(205 * l), int(192 * l), int(150 * l), 255)
        d.polygon(pts_l + pts_r[::-1], fill=col)
        # 葉の中央の明るい筋
        d.line([(x0 + lean * (i / n) ** 2, S - (S - top) * i / n) for i in range(n + 1)], fill=(min(255, int(240 * l)), min(255, int(228 * l)), int(185 * l), 255), width=1)
        if r < 0.4:   # 穂：細い枝の房
            px, py = x0 + lean, top
            for q in range(60):
                sy = py + rng.uniform(0, 45)
                a = math.radians(rng.uniform(200, 340))
                L = rng.uniform(8, 26) * (1.0 - (sy - py) / 70)
                ex = px + math.cos(a) * L * 0.55 + lean * 0.04
                ey = sy - math.sin(a) * L
                c = (min(255, int(230 * l + 25)), min(255, int(214 * l + 20)), min(255, int(190 * l + 15)), 220)
                d.line([(px, sy), (ex, ey)], fill=c, width=2)
    a = np.asarray(img).astype(np.float32)
    a[..., :3] = np.clip(a[..., :3] * dry[..., None] ** 0.7, 0, 255)
    # 根元ほど暗く（株の中の陰）
    yy = np.linspace(0, 1, S)[:, None, None]
    a[..., :3] *= (0.55 + 0.45 * (1 - yy) ** 0.6) * 0.72   # 全体も少し暗く（明るい黄色の塊に見えない）
    out = Image.fromarray(a.astype(np.uint8), 'RGBA').transpose(Image.FLIP_TOP_BOTTOM)
    p = os.path.join(DATA, 'near', 'reed_atlas.png')
    out.save(p, optimize=True)
    print('saved', p)


def twigs():
    """冬の裸木の樹冠：細い枝先が扇形に広がる絵（data/near/twig_atlas.png、512×512、上が梢・下が幹の付け根）。
    遠くでは細い線がミップで平均され、実物のような灰褐色の「枝の霞」になる。色は灰褐色（ケヤキ・ヤナギの冬の枝）"""
    S = 1024
    rng = random.Random(5)
    img = Image.new('RGBA', (S, S), (96, 84, 74, 0))
    d = ImageDraw.Draw(img)

    def branch(x, y, ang, L, w, depth):
        if depth == 0 or L < 6:
            return
        # 少し曲がりながら伸びる
        n = 4
        px, py = x, y
        for k in range(n):
            a = ang + rng.gauss(0, 0.12)
            nx = px + math.cos(a) * L / n
            ny = py - math.sin(a) * L / n
            l = rng.uniform(0.85, 1.15)
            c = (int(92 * l), int(80 * l), int(70 * l), 255)
            d.line([(px, py), (nx, ny)], fill=c, width=max(1, int(round(w))))
            px, py = nx, ny
        kids = 2 if depth > 3 else rng.choice([2, 3, 3])
        for k in range(kids):
            spread = rng.uniform(0.25, 0.6)
            na = ang + (k - (kids - 1) / 2) * spread + rng.gauss(0, 0.1)
            # 枝先は上へ向かう（ケヤキの箒形）
            na = na * 0.85 + math.pi / 2 * 0.15
            branch(px, py, na, L * rng.uniform(0.62, 0.78), w * 0.68, depth - 1)

    for m in range(7):
        ang = math.pi / 2 + (m - 3) * 0.2 + rng.gauss(0, 0.06)
        branch(S / 2 + rng.gauss(0, 10), S - 4, ang, S * rng.uniform(0.23, 0.27), 7.0, 8)
    img = img.resize((512, 512), Image.LANCZOS)
    p = os.path.join(DATA, 'near', 'twig_atlas.png')
    img.save(p, optimize=True)
    print('saved', p)


if __name__ == '__main__':
    main()
    reeds()
    twigs()
