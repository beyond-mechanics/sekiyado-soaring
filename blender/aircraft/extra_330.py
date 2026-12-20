"""Extra 330LX（タンデム複座の曲技機）を Blender で組み立て、glTF に書き出す。

  python blender/aircraft/extra_330.py --out godot/data/models [--blend out.blend] [--render out.png] [--no-bake]

寸法は公開諸元（翼幅 7.5 m、全長 7.0 m、翼面積 10.7 m²、低翼・上反角なし・対称翼、尾輪式、3 枚プロペラ）からの近似形状で、
メーカー図面の複製ではありません。塗装は白地に赤と紺の帯の架空のもの。登録記号は入れていません。
出力：extra_330.glb（LOD0）・extra_330_lod1.glb（LOD1）
動く部品：aileron_L/R・elevator・rudder・wheel_main_L/R・wheel_tail・prop（ローカル Z＝回転軸）
目印：eye_left（後席＝機長席の目）・panel（後席の計器盤の中心）
地上では尾輪が接地して機首が約 11° 上がる（シムの飛行モデルは水平のまま。godot/scripts/aircraft_visual.gd が見た目だけ傾ける）。
"""
import math
import os
import sys

import bpy
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
import common as C  # noqa: E402
import surface as SF  # noqa: E402
from common import sim  # noqa: E402
import numpy as np  # noqa: E402

V = Vector

# 胴体：z, 半幅, 上端, 下端（太い丸カウル、涙滴形の長いキャノピー、細く絞った尾部）
FUSE = [
    (-2.80, 0.170, 0.075, -0.205),
    (-2.72, 0.330, 0.175, -0.330),
    (-2.52, 0.450, 0.255, -0.420),
    (-2.15, 0.500, 0.305, -0.460),
    (-1.60, 0.500, 0.350, -0.480),
    (-1.10, 0.470, 0.420, -0.470),
    (-0.70, 0.450, 0.600, -0.460),
    (-0.20, 0.430, 0.665, -0.430),
    (0.30, 0.400, 0.635, -0.390),
    (0.80, 0.340, 0.470, -0.320),
    (1.30, 0.280, 0.360, -0.250),
    (2.10, 0.200, 0.280, -0.150),
    (2.90, 0.130, 0.220, -0.050),
    (3.60, 0.080, 0.190, 0.030),
    (3.95, 0.025, 0.180, 0.080),
]
CANOPY = (-1.12, 0.92)
COWL_PAINT = -1.62                      # これより前はカウル
STRIPES = (1.52, 1.66, 1.70, 1.76)      # 胴体側面の赤い太線・紺の細線（真上からの角度）
STRIPE_Z = (-2.40, 3.70)
WY = -0.335                             # 主翼の付け根の高さ（低翼、上反角なし）
WING = [
    {'x': 0.42, 'z': -0.98, 'c': 1.92, 'th': 0.160},
    {'x': 1.80, 'z': -0.80, 'c': 1.58, 'th': 0.150},
    {'x': 3.55, 'z': -0.56, 'c': 1.12, 'th': 0.130},
    {'x': 3.75, 'z': -0.53, 'c': 1.05, 'th': 0.125},
]
AIL = (0.95, 3.50, 0.70)                # 曲技機らしい翼幅いっぱいの補助翼
GEAR_MAIN = (0.88, -0.92, -0.92, 0.20, 0.12)   # x, y, z, 半径, 幅（車軸）
GEAR_TAIL = (0.0, -0.12, 3.72, 0.065, 0.04)
PROP_Z, PROP_R = -2.86, 0.95
GROUND_PITCH = 0.20                     # 尾輪が接地したときの機首上げ [rad]


def dihedral(x):
    return WY


def fuse_at(z):
    rx, yt, yb = C.catmull(FUSE, z)
    return max(rx, 0.004), yt, yb


def fuse_point(z, a):
    rx, yt, yb = fuse_at(z)
    yc = yb + 0.50 * (yt - yb)
    c, s = math.cos(a), math.sin(a)
    e = 2.0 if s > 0 else 2.4
    x = rx * math.copysign(abs(c) ** (2 / e), c)
    y = yc + (yt - yc if s > 0 else yc - yb) * math.copysign(abs(s) ** (2 / e), s)
    return V((x, y, z))


def canopy_limit(z):
    zc, hl = (CANOPY[0] + CANOPY[1]) / 2, (CANOPY[1] - CANOPY[0]) / 2
    u = (z - zc) / hl
    if abs(u) >= 1:
        return 0.0
    p = 2.0 if u < 0 else 2.6
    return 1.22 * (1 - abs(u) ** p) ** (1 / p)


def materials():
    return {
        'white': C.principled('gelcoat_white', (0.80, 0.80, 0.78), rough=0.16, coat=0.7, coat_rough=0.04),
        'red': C.principled('stripe_red', (0.42, 0.03, 0.025), rough=0.22, coat=0.6),
        'blue': C.principled('stripe_blue', (0.02, 0.035, 0.12), rough=0.22, coat=0.6),
        'glass': C.principled('canopy_glass', (0.02, 0.028, 0.034), rough=0.02, alpha=0.40),
        'frame': C.principled('canopy_frame', (0.02, 0.02, 0.022), rough=0.45),
        'seam': C.principled('panel_seam', (0.05, 0.05, 0.05), rough=0.6),
        'tire': C.principled('tire_rubber', (0.018, 0.018, 0.02), rough=0.9),
        'metal': C.principled('steel', (0.62, 0.63, 0.64), rough=0.3, metal=1.0),
        'dark': C.principled('intake_dark', (0.03, 0.03, 0.035), rough=0.7),
        'prop': C.principled('prop_black', (0.03, 0.03, 0.032), rough=0.45, coat=0.3),
        'tip': C.principled('prop_tip_yellow', (0.75, 0.55, 0.03), rough=0.35),
        'spinner': C.principled('spinner_red', (0.42, 0.03, 0.025), rough=0.2, coat=0.6),
        'antenna': C.principled('antenna_black', (0.02, 0.02, 0.02), rough=0.5),
    }


def build_fuselage(M, kc, kb, rows):
    z0, z1 = FUSE[0][0], FUSE[-1][0]
    zs = [z0 + (z1 - z0) * (1 - math.cos(j / rows * math.pi)) / 2 for j in range(rows + 1)]
    n = rows // 2
    zs += [CANOPY[0] + (CANOPY[1] - CANOPY[0]) * (1 - math.cos(k / n * math.pi)) / 2 for k in range(n + 1)]
    zs += [COWL_PAINT, COWL_PAINT + 0.012, *STRIPE_Z]
    zs = sorted(set(round(z, 5) for z in zs))
    zs = [z for k, z in enumerate(zs) if k == 0 or z - zs[k - 1] > 0.003]
    mats = [M['white'], M['red'], M['glass'], M['frame'], M['seam'], M['blue']]

    def rule(z, phi, kind):
        if kind == 'glass':
            return 2
        if kind == 'frame':
            return 3
        if kind == 'cap':
            return 0
        if COWL_PAINT < z < COWL_PAINT + 0.012:
            return 4
        if STRIPE_Z[0] < z < STRIPE_Z[1]:
            if STRIPES[0] < phi < STRIPES[1]:
                return 1
            if STRIPES[2] < phi < STRIPES[3]:
                return 5
        return 0
    return C.canopy_fuselage('fuselage', fuse_point, zs, canopy_limit, kc, kb, mats, rule, lines=STRIPES)


def wing_stations(side, x0, x1, n):
    st = []
    for k in range(n + 1):
        x = x0 + (x1 - x0) * k / n
        p = C.lerp_stations(WING, x)
        st.append({'le': V((side * x, dihedral(x), p['z'])), 'c': p['c'], 'th': p['th'], 'camber': 0.0, 'up': V((0, 1, 0))})
    return st


def build_wing(M, side, m, nspan):
    s = 'R' if side > 0 else 'L'
    w = [M['white']]
    a0, a1, hf = AIL
    parts = [C.loft_airfoil(f'wing_inner_{s}', wing_stations(side, WING[0]['x'], a0, 2), mats=w, m=m),
             C.loft_airfoil(f'wing_outer_{s}', wing_stations(side, a0, a1, max(2, nspan // 2)), mats=w, m=m, f1=hf),
             C.loft_airfoil(f'wing_tip_{s}', wing_stations(side, a1, WING[-1]['x'], 1), mats=[M['red']], m=m)]
    st = wing_stations(side, a0 + 0.01, a1 - 0.01, max(2, nspan // 2))
    ha = st[0]['le'] + V((0, 0, hf * st[0]['c'])); hb = st[-1]['le'] + V((0, 0, hf * st[-1]['c']))
    ail = C.loft_airfoil(f'aileron_{s}', st, mats=w, m=max(6, m // 2), f0=hf)
    a, b = (ha, hb) if side > 0 else (hb, ha)
    C.place_hinged(ail, (ha + hb) / 2, C.hinge_frame(a, b))
    ail['control'] = 'aileron'; ail['side'] = side
    parts.append(ail)
    for p in parts:
        C.set_auto_smooth(p, 40)
    return parts


def build_tail(M, m):
    w = [M['white']]
    ux = V((1, 0, 0))
    fin = [{'le': V((0, 0.17, 2.70)), 'c': 1.25, 'th': 0.10, 'up': ux},
           {'le': V((0, 0.62, 3.18)), 'c': 0.82, 'th': 0.10, 'up': ux},
           {'le': V((0, 1.08, 3.48)), 'c': 0.56, 'th': 0.10, 'up': ux}]
    hf = 0.55
    parts = [C.loft_airfoil('fin', fin, mats=w, m=m, f1=hf)]
    ha = fin[0]['le'] + V((0, 0, hf * fin[0]['c'])); hb = fin[-1]['le'] + V((0, 0, hf * fin[-1]['c']))
    rud = C.loft_airfoil('rudder', [dict(fin[0], le=fin[0]['le'] + V((0, 0.0, 0))), fin[1], dict(fin[2], le=fin[2]['le'] + V((0, 0.06, 0)))],
                         mats=[M['red']], m=max(6, m // 2), f0=hf)
    ya = (sim(*hb) - sim(*ha)).normalized(); xa = sim(1, 0, 0) - sim(0, 0, 0)
    za = xa.cross(ya).normalized(); xa = ya.cross(za).normalized()
    C.place_hinged(rud, ha, Matrix((xa, ya, za)).transposed().to_4x4())
    rud['control'] = 'rudder'
    parts.append(rud)
    ys = 0.16
    stab = lambda side: [{'le': V((0.0, ys, 3.02)), 'c': 0.86, 'th': 0.09}, {'le': V((side * 1.55, ys, 3.22)), 'c': 0.58, 'th': 0.08}]
    ef = 0.55
    for side in (-1, 1):
        parts.append(C.loft_airfoil('stab_' + ('R' if side > 0 else 'L'), stab(side), mats=w, m=m, f1=ef))
    est = stab(-1)[::-1] + stab(1)[1:]
    eh = V((0, ys, 3.02 + ef * 0.86))
    elev = C.loft_airfoil('elevator', est, mats=w, m=max(6, m // 2), f0=ef)
    C.place_hinged(elev, eh, C.hinge_frame(V((-1, ys, eh.z)), V((1, ys, eh.z))))
    elev['control'] = 'elevator'
    parts.append(elev)
    for p in parts:
        if p.type == 'MESH':
            C.set_auto_smooth(p, 40)
    return parts


def build_gear(M, detail):
    gx, gy, gz, r, wd = GEAR_MAIN
    parts = []
    for side in (-1, 1):
        s = 'R' if side > 0 else 'L'
        parts += C.wheel(f'wheel_main_{s}', V((side * gx, gy, gz)), r, wd, M, 28 if detail else 12, 10 if detail else 6)
        # ばね鋼（チタン）の 1 本脚：胴体下面から斜めに車軸へ
        _, _, yb = fuse_at(gz)
        pts = [V((side * 0.25, yb + 0.03, gz)), V((side * 0.55, yb - 0.20, gz)), V((side * (gx - wd * 0.7), gy + 0.05, gz))]
        parts.append(C.tube(f'gear_leg_{s}', pts, 0.03 if detail else 0.035, 8 if detail else 5, M['white']))
        # 車輪のスパッツ（流線形のカバー、外側から見える部分）
        rows = []
        for k in range(15):
            t = k / 14
            z = gz - 0.42 + 0.95 * t
            rr = 0.20 * math.sin(math.pi * min(1.0, t * 1.05 + 0.02)) ** 0.7 + 0.01
            rows.append([sim(side * gx + rr * 0.62 * math.cos(a * math.pi / 8), gy + 0.03 + rr * math.sin(a * math.pi / 8), z) for a in range(16)])
        parts.append(C.grid_mesh(f'wheel_pant_{s}', rows, mats=[M['white']], cap_ends=True))
    tx, ty, tz, tr, tw = GEAR_TAIL
    parts += C.wheel('wheel_tail', V((tx, ty, tz)), tr, tw, M, 16 if detail else 8, 6)
    _, _, ybt = fuse_at(tz - 0.25)
    parts.append(C.tube('tail_spring', [V((0, ybt + 0.02, tz - 0.25)), V((0, ty + 0.03, tz - 0.05)), V((0, ty, tz))], 0.018, 6, M['metal']))
    return parts


def build_nose(M, detail):
    """スピナー（固定）と 3 枚プロペラ（ノード prop、ローカル Z が回転軸）、カウル下の吸気口と排気管。"""
    parts = []
    rows = []
    for k in range(13):
        t = k / 12
        z = PROP_Z - 0.32 * (1 - t)
        r = 0.17 * t ** 0.7 * (1.0 - 0.05 * t)
        rows.append([sim(r * math.cos(a * math.pi / 12), r * math.sin(a * math.pi / 12), z) for a in range(24)])
    rows.append([sim(0.175 * math.cos(a * math.pi / 12), 0.175 * math.sin(a * math.pi / 12), PROP_Z + 0.08) for a in range(24)])
    parts.append(C.grid_mesh('spinner', rows, mats=[M['spinner']], cap_ends=True))
    prop = bpy.data.objects.new('prop', None)
    prop.empty_display_type = 'CIRCLE'; prop.empty_display_size = PROP_R
    prop.location = sim(0, 0, PROP_Z + 0.02)
    prop['control'] = 'prop'
    parts.append(prop)
    m = 14 if detail else 6
    for k in range(3):
        st = []
        for r, c, tw in ((0.18, 0.16, 0.60), (0.40, 0.17, 0.40), (0.72, 0.13, 0.25), (PROP_R, 0.07, 0.17)):
            st.append({'le': V((r, 0, -c * 0.35)), 'c': c, 'th': 0.11, 'camber': 0.03, 'up': V((0, math.cos(tw), math.sin(tw))),
                       'cdir': V((0, -math.sin(tw), math.cos(tw)))})
        blade = C.loft_airfoil(f'prop_blade_{k}', st, mats=[M['prop'], M['tip']], m=m,
                               face_mat=lambda j, i, c: 1 if abs(c.x) > 0.84 else 0)
        blade.data.transform(Matrix.Rotation(k * 2 * math.pi / 3, 4, 'Y'))
        blade.parent = prop
        parts.append(blade)
    if detail:
        _, _, yb = fuse_at(-2.6)
        for side in (-1, 1):
            intake = C.box(f'cowl_intake_{"R" if side > 0 else "L"}', 0.16, 0.10, 0.06, M['dark'], bevel=0.02)
            intake.location = sim(side * 0.22, 0.02, -2.70)
            parts.append(intake)
        _, _, yb2 = fuse_at(-1.9)
        for side in (-1, 1):
            parts.append(C.tube(f'exhaust_{"R" if side > 0 else "L"}', [V((side * 0.30, yb2 + 0.10, -2.0)), V((side * 0.36, yb2 + 0.02, -1.80)), V((side * 0.37, yb2, -1.70))], 0.035, 10, M['metal']))
    return parts


def build_antenna(M):
    z0 = 1.30
    _, yt, _ = fuse_at(z0)
    base = C.box('antenna_base', 0.03, 0.012, 0.06, M['antenna'], bevel=0.004)
    base.location = sim(0, yt + 0.004, z0)
    whip = C.tube('antenna_whip', [V((0, yt + 0.005, z0)), V((0, yt + 0.16, z0 + 0.08)), V((0, yt + 0.28, z0 + 0.15))], 0.003, 6, M['antenna'])
    return [base, whip]


def part_of(ob):
    n = ob.name.split('.')[0].replace('_LOD1', '')
    if n.startswith('fuselage'):
        return 1
    if n.startswith('wing_'):
        return 2
    if n.startswith(('aileron', 'elevator', 'rudder')):
        return 3
    if n.startswith(('fin', 'stab')):
        return 4
    if n.startswith('wheel_pant'):
        return 5
    if n.startswith(('spinner', 'blade', 'prop')):
        return 8
    return 6


def _fuse_np(z):
    zs = [f[0] for f in FUSE]
    return (np.interp(z, zs, [f[1] for f in FUSE]), np.interp(z, zs, [f[2] for f in FUSE]), np.interp(z, zs, [f[3] for f in FUSE]))


def surface_features(S):
    ss = SF.smoothstep
    x, y, z, N = S.x, S.y, S.z, S.N
    ax = np.abs(x)
    fu, wing, ctrl, tail, other = S.where(1), S.where(2), S.where(3), S.where(4), S.where(6)
    up, down, side = N[:, 1] > 0.35, N[:, 1] < -0.2, np.abs(N[:, 0]) > 0.55
    rx, yt, yb = _fuse_np(z)
    yc = yb + 0.5 * (yt - yb)
    S.bugs(np.where(fu, 0.5, np.where(other, 0.0, 1.0)))
    # カウル：上下の合わせ目とビス、点検口
    cowl = fu & (z < COWL_PAINT) & (z > -2.78)
    S.line(y - yc, mask=cowl & side)
    t = np.mod((z + 2.7) / 0.07, 1.0) - 0.5
    S.screws(ss(0.0045, 0.0025, np.hypot(y - yc - 0.016, t * 0.07)), mask=cowl & side)
    S.line(np.hypot(ax - 0.0, z + 2.05) - 0.06, mask=cowl & up)
    # 主翼：付け根のテープ、上面の滑り止め（左のみ乗り降り）、下面の点検口
    zl = np.interp(ax, [w['x'] for w in WING], [w['z'] for w in WING])
    c = np.interp(ax, [w['x'] for w in WING], [w['c'] for w in WING])
    f = (z - zl) / np.maximum(c, 0.1)
    S.paint((0.90, 0.905, 0.91), (wing & (ax < 0.68) & (ax > 0.60)) * 0.9, rough=0.42, height=0.00025)
    walk = wing & up & (x < -0.70) & (x > -1.05) & (f > 0.15) & (f < 0.60)
    S.paint((0.05, 0.05, 0.052), walk * 1.0, rough=0.9, height=0.0004)
    for hx in (1.30, 2.60):
        hz = np.interp(hx, [w['x'] for w in WING], [w['z'] for w in WING]) + 0.35 * np.interp(hx, [w['x'] for w in WING], [w['c'] for w in WING])
        d = np.hypot(ax - hx, z - hz)
        S.line(d - 0.06, mask=wing & down)
    # 胴体のパネルライン（後部胴体の継ぎ目）
    S.line(z - 1.0, mask=fu & (z > 0.9) & (z < 1.1))
    # 排気のすす（左右の排気管から後ろへ）とカウル下のオイル
    soot = ss(1.2, -1.7, z) * ss(-1.75, -1.55, z) * np.exp(-((ax - 0.37) / (0.08 + 0.06 * np.clip(z + 1.7, 0, 3))) ** 2)
    S.grime(soot * 0.7 * (fu & (N[:, 1] < 0.2)), color=(0.10, 0.095, 0.09), streak=(40.0, 40.0, 3.0), seed=71)
    S.grime(0.25 * (cowl & down), color=(0.30, 0.24, 0.12), seed=72)
    S.grime(0.5 * (other & (N[:, 1] < 0.3)), seed=73)


def build(detail=True):
    M = materials()
    col = C.collection('Extra330_' + ('LOD0' if detail else 'LOD1'))
    root = bpy.data.objects.new('Extra330' + ('' if detail else '_lod1'), None)
    root.empty_display_type = 'ARROWS'
    col.objects.link(root)
    kc, kb, rows, m, nspan = (12, 28, 80, 20, 12) if detail else (4, 12, 28, 8, 4)
    fuse = build_fuselage(M, kc, kb, rows)
    objs = [fuse]
    # タンデム：後席が機長（本人、pilot_1）、前席に同乗者
    objs += C.cabin(fuse, [('pilot_1', (0.0, -0.10, 0.18), 'cloth', 'cap'), ('pilot_2', (0.0, -0.06, -0.72), 'cloth2', 'cap2')],
                    [((0, 0.30, -0.30), 0.55, 0.20), ((0, 0.28, -1.12), 0.55, 0.18)], (CANOPY[0] - 0.3, CANOPY[1] + 0.3), detail)
    for side in (-1, 1):
        objs += build_wing(M, side, m, nspan)
    objs += build_tail(M, m)
    objs += build_gear(M, detail)
    objs += build_nose(M, detail)
    for o in objs:
        if o.name not in col.objects:
            col.objects.link(o)
        if o.parent is None:
            o.parent = root
    if detail:
        for d in build_antenna(M):
            for c in d.users_collection:
                c.objects.unlink(d)
            col.objects.link(d); d.parent = root
    for name, p in (('eye_left', V((0.0, 0.44, 0.10))), ('panel', V((0, 0.26, -0.38)))):
        e = bpy.data.objects.new(name, None); e.location = sim(*p); e.parent = root; col.objects.link(e)
    root['source'] = 'blender/aircraft/extra_330.py'
    root['span_m'] = 2 * WING[-1]['x']
    root['ground_pitch'] = GROUND_PITCH
    return root, col


def main(argv):
    import argparse
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    from duo_discus_t import render_preview
    ap = argparse.ArgumentParser()
    ap.add_argument('--out', default='godot/data/models')
    ap.add_argument('--blend', default=None)
    ap.add_argument('--render', default=None)
    ap.add_argument('--views', default='front34,side,nose,rear34')
    ap.add_argument('--samples', type=int, default=64)
    ap.add_argument('--size', type=int, default=2048)
    ap.add_argument('--tex', default=None)
    ap.add_argument('--no-bake', action='store_true')
    a = ap.parse_args(argv)
    if a.tex is None:
        import tempfile
        a.tex = tempfile.mkdtemp(prefix='extra_tex_')
    C.reset_scene()
    r0, c0 = build(True)
    r1, c1 = build(False)
    for o in c1.objects:
        o.name = o.name.split('.')[0].replace('_lod1', '') + '_LOD1'
    if not a.no_bake:
        # 帯（赤・紺）は焼かずに形のまま残す（テクスチャに焼くと細い線の縁が階段状になる）
        keep = SF.KEEP + C.CABIN_KEEP + ('antenna_black', 'prop_black', 'prop_tip_yellow', 'spinner_red', 'stripe_red', 'stripe_blue')
        SF.bake([r0], 'extra_330', a.tex, a.size, surface_features, part_of, keep=keep, hide=[c1])
        SF.bake([r1], 'extra_330_lod1', a.tex, a.size // 4, surface_features, part_of, keep=keep, normal=False, ao_samples=24, hide=[c0])
    os.makedirs(a.out, exist_ok=True)
    C.export_glb(os.path.join(a.out, 'extra_330.glb'), [r0])
    C.export_glb(os.path.join(a.out, 'extra_330_lod1.glb'), [r1])
    print(f'[extra_330] LOD0 {C.triangle_count([r0]):,} tris, LOD1 {C.triangle_count([r1]):,} tris')
    if a.blend:
        c1.hide_render = True; c1.hide_viewport = True
        bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(a.blend))
    if a.render:
        c1.hide_render = True
        for p in render_preview(a.render, r0, tuple(a.views.split(',')), samples=a.samples, ground_z=-1.12):
            print('[extra_330] render', p)


if __name__ == '__main__':
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
    main(argv)
    sys.stdout.flush()
    os._exit(0)      # bpy モジュールとして動かしたとき、終了処理で落ちることがあるため
