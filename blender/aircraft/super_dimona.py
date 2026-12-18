"""HOAC/Diamond HK36TC Super Dimona（TC100、並列複座のモーターグライダー）を Blender で組み立て、glTF に書き出す。

  blender -b -P blender/aircraft/super_dimona.py -- --out assets/data/models [--blend out.blend] [--render out.png]

寸法は公開諸元（翼幅 16.3 m、全長 7.3 m、T 尾翼、低翼、前輪式）と部員の写真からの目測で、
メーカー図面の複製ではありません。登録記号は入れていません。
出力：super_dimona.glb（LOD0）・super_dimona_lod1.glb（LOD1）
動く部品：aileron_L/R・elevator・rudder・airbrake_L/R・wheel_main_L/R・wheel_nose・prop（ローカル Z＝回転軸）
目印：eye_left（左席の目）・panel（計器盤の中心）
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

# 胴体：z, 半幅, 上端, 下端（機首はエンジンカウル、操縦席は横幅が広い）
FUSE = [
    (-3.08, 0.250, 0.160, -0.300),      # カウル前端：スピナー（半径 0.125）の左右下に空気取り入れ口が並ぶ幅
    (-3.00, 0.335, 0.220, -0.375),
    (-2.80, 0.430, 0.275, -0.445),
    (-2.45, 0.540, 0.340, -0.520),
    (-2.05, 0.595, 0.400, -0.560),
    (-1.65, 0.620, 0.640, -0.580),
    (-1.15, 0.625, 0.820, -0.580),
    (-0.65, 0.610, 0.800, -0.560),
    (-0.20, 0.560, 0.600, -0.510),
    (0.35, 0.455, 0.450, -0.420),
    (1.10, 0.300, 0.320, -0.270),
    (2.00, 0.175, 0.230, -0.110),
    (2.80, 0.115, 0.200, 0.000),
    (3.30, 0.085, 0.200, 0.060),
    (3.56, 0.020, 0.200, 0.110),
]
CANOPY = (-2.02, -0.12)
COWL_PAINT = -2.10                      # これより前はカウル（パネルの継ぎ目を黒い線で）
STRIPES = (1.62, 1.71, 1.745, 1.775)    # 胴体側面の赤い太線・細線（真上からの角度）
STRIPE_Z = (-2.55, 2.95)
WING = [
    {'x': 0.40, 'z': -0.72, 'c': 1.56, 'th': 0.165},
    {'x': 4.00, 'z': -0.60, 'c': 1.27, 'th': 0.155},
    {'x': 7.55, 'z': -0.30, 'c': 0.78, 'th': 0.145},
    {'x': 8.12, 'z': -0.22, 'c': 0.62, 'th': 0.14},
]
AIL = (4.40, 7.70, 0.76)
BRAKE = (1.75, 3.15, 0.47)
GEAR_MAIN = (1.06, -0.97, 0.14, 0.27, 0.14)   # x, y, z, 半径, 幅
GEAR_NOSE = (0.0, -1.04, -2.35, 0.21, 0.12)
PROP_Z, PROP_R = -3.16, 0.86


def dihedral(x):
    return -0.24 + 0.058 * x + 0.0012 * x * x


def fuse_at(z):
    rx, yt, yb = C.catmull(FUSE, z)
    return max(rx, 0.004), yt, yb


def fuse_point(z, a):
    rx, yt, yb = fuse_at(z)
    yc = yb + 0.46 * (yt - yb)
    c, s = math.cos(a), math.sin(a)
    e = 2.0 if s > 0 else 2.7
    x = rx * math.copysign(abs(c) ** (2 / e), c)
    y = yc + (yt - yc if s > 0 else yc - yb) * math.copysign(abs(s) ** (2 / e), s)
    return V((x, y, z))


def canopy_limit(z):
    zc, hl = (CANOPY[0] + CANOPY[1]) / 2, (CANOPY[1] - CANOPY[0]) / 2
    u = (z - zc) / hl
    if abs(u) >= 1:
        return 0.0
    p = 2.0 if u < 0 else 3.0
    return 1.30 * (1 - abs(u) ** p) ** (1 / p)


def materials():
    return {
        'white': C.principled('gelcoat_white', (0.80, 0.80, 0.775), rough=0.18, coat=0.6, coat_rough=0.05),
        'red': C.principled('stripe_red', (0.30, 0.035, 0.025), rough=0.25, coat=0.5),
        'glass': C.principled('canopy_glass', (0.02, 0.028, 0.034), rough=0.02, alpha=0.40),
        'frame': C.principled('canopy_frame', (0.02, 0.02, 0.022), rough=0.45),
        'seam': C.principled('panel_seam', (0.05, 0.05, 0.05), rough=0.6),
        'tire': C.principled('tire_rubber', (0.018, 0.018, 0.02), rough=0.9),
        'metal': C.principled('steel', (0.62, 0.63, 0.64), rough=0.3, metal=1.0),
        'alu': C.principled('airbrake_alu', (0.55, 0.56, 0.57), rough=0.35, metal=1.0),
        'dark': C.principled('intake_dark', (0.03, 0.03, 0.035), rough=0.7),
        'prop': C.principled('prop_white', (0.80, 0.80, 0.78), rough=0.3, coat=0.4),
        'tip': C.principled('prop_tip_red', (0.70, 0.04, 0.03), rough=0.35),
        'antenna': C.principled('antenna_black', (0.02, 0.02, 0.02), rough=0.5),
        'nav_red': C.principled('nav_light_red', (0.85, 0.03, 0.02), rough=0.08, coat=1.0),
        'nav_green': C.principled('nav_light_green', (0.02, 0.70, 0.22), rough=0.08, coat=1.0),
        'lens': C.principled('light_lens', (0.86, 0.88, 0.90), rough=0.05, metal=1.0),
    }


def build_fuselage(M, kc, kb, rows):
    z0, z1 = FUSE[0][0], FUSE[-1][0]
    zs = [z0 + (z1 - z0) * (1 - math.cos(j / rows * math.pi)) / 2 for j in range(rows + 1)]
    n = rows // 2
    zs += [CANOPY[0] + (CANOPY[1] - CANOPY[0]) * (1 - math.cos(k / n * math.pi)) / 2 for k in range(n + 1)]
    zs += [COWL_PAINT, COWL_PAINT + 0.012, *STRIPE_Z]
    zs = sorted(set(round(z, 5) for z in zs))
    zs = [z for k, z in enumerate(zs) if k == 0 or z - zs[k - 1] > 0.003]
    mats = [M['white'], M['red'], M['glass'], M['frame'], M['seam']]

    def rule(z, phi, kind):
        if kind == 'glass':
            return 2
        if kind == 'frame':
            return 3
        if kind == 'cap':
            return 0
        if COWL_PAINT < z < COWL_PAINT + 0.012:
            return 4                              # カウルの継ぎ目
        if STRIPE_Z[0] < z < STRIPE_Z[1] and (STRIPES[0] < phi < STRIPES[1] or STRIPES[2] < phi < STRIPES[3]):
            return 1
        return 0
    return C.canopy_fuselage('fuselage', fuse_point, zs, canopy_limit, kc, kb, mats, rule, lines=STRIPES)


def wing_stations(side, x0, x1, n):
    st = []
    for k in range(n + 1):
        x = x0 + (x1 - x0) * k / n
        p = C.lerp_stations(WING, x)
        slope = 0.058 + 0.0024 * x
        up = V((-side * math.sin(math.atan(slope)), math.cos(math.atan(slope)), 0))
        st.append({'le': V((side * x, dihedral(x), p['z'])), 'c': p['c'], 'th': p['th'], 'camber': 0.035, 'up': up})
    return st


def upper_y(x, f):
    p = C.lerp_stations(WING, x)
    prof = C.airfoil(p['th'], 0.035, 48)[:49]
    y = min(prof, key=lambda q: abs(q[0] - f))[1]
    return dihedral(x) + y * p['c'], p['z'] + f * p['c']


def build_wing(M, side, m, nspan):
    s = 'R' if side > 0 else 'L'
    w = [M['white']]
    a0, a1, hf = AIL
    parts = [C.loft_airfoil(f'wing_inner_{s}', wing_stations(side, WING[0]['x'], a0, max(2, nspan // 2)), mats=w, m=m),
             C.loft_airfoil(f'wing_outer_{s}', wing_stations(side, a0, a1, max(2, nspan // 3)), mats=w, m=m, f1=hf),
             C.loft_airfoil(f'wing_tip_{s}', wing_stations(side, a1, WING[-1]['x'], 2), mats=w, m=m)]
    st = wing_stations(side, a0 + 0.01, a1 - 0.01, max(2, nspan // 3))
    ha = st[0]['le'] + V((0, 0, hf * st[0]['c'])); hb = st[-1]['le'] + V((0, 0, hf * st[-1]['c']))
    ail = C.loft_airfoil(f'aileron_{s}', st, mats=w, m=max(6, m // 2), f0=hf)
    a, b = (ha, hb) if side > 0 else (hb, ha)
    C.place_hinged(ail, (ha + hb) / 2, C.hinge_frame(a, b))
    ail['control'] = 'aileron'; ail['side'] = side
    parts.append(ail)
    # 小さなウイングレット
    tip = WING[-1]
    base = V((side * tip['x'], dihedral(tip['x']), tip['z']))
    cant = 0.30
    wl = [{'le': base + V((side * math.sin(cant) * h, math.cos(cant) * h + 0.01, dz)), 'c': c, 'th': 0.10, 'up': V((side, 0, 0))}
          for h, c, dz in ((0.0, 0.60, 0.0), (0.18, 0.42, 0.14), (0.36, 0.26, 0.30))]
    parts.append(C.loft_airfoil(f'winglet_{s}', wl, mats=w, m=max(6, m // 2)))
    for p in parts:
        C.set_auto_smooth(p, 40)
    return parts


def build_airbrake(M, side, detail):
    s = 'R' if side > 0 else 'L'
    x0, x1, f = BRAKE
    y0, z0 = upper_y(x0, f); y1, z1 = upper_y(x1, f)
    a, b = V((side * x0, y0, z0)), V((side * x1, y1, z1))
    length = (b - a).length
    root = bpy.data.objects.new(f'airbrake_{s}', None)
    root.empty_display_type = 'SINGLE_ARROW'; root.empty_display_size = 0.2
    pa, pb = (a, b) if side > 0 else (b, a)
    root.matrix_world = Matrix.Translation(sim(*((a + b) / 2 + V((0, 0.003, 0))))) @ C.hinge_frame(pa, pb)
    cap = C.box(f'airbrake_cap_{s}', length, 0.012, 0.07, M['white'])
    plate = C.box(f'airbrake_plate_{s}', length - 0.03, 0.12, 0.014, M['alu'])
    plate.location = sim(0, -0.066, 0)
    out = [root, cap, plate]
    if detail:
        # Schempp-Hirth 式：2 枚の板が少し前後にずれて立つ
        plate2 = C.box(f'airbrake_plate2_{s}', length - 0.03, 0.12, 0.010, M['alu'])
        plate2.location = sim(0, -0.066, 0.045)
        slot = C.box(f'airbrake_slot_{s}', length + 0.01, 0.004, 0.08, M['dark'])
        slot.location = sim(0, -0.006, 0)
        out += [plate2, slot]
    for o in out[1:]:
        o.parent = root
    root['control'] = 'airbrake'; root['travel'] = 0.13; root['side'] = side
    return out


def build_tail(M, m):
    w = [M['white']]
    ux = V((1, 0, 0))
    fin = [{'le': V((0, 0.05, 2.42)), 'c': 1.08, 'th': 0.11, 'up': ux},
           {'le': V((0, 0.80, 2.70)), 'c': 0.82, 'th': 0.11, 'up': ux},
           {'le': V((0, 1.50, 2.98)), 'c': 0.58, 'th': 0.11, 'up': ux}]
    hf = 0.68
    parts = [C.loft_airfoil('fin', fin, mats=w, m=m, f1=hf)]
    ha = fin[0]['le'] + V((0, 0, hf * fin[0]['c'])); hb = fin[-1]['le'] + V((0, 0, hf * fin[-1]['c']))
    rud = C.loft_airfoil('rudder', [dict(fin[0], le=fin[0]['le'] + V((0, 0.06, 0))), fin[1], dict(fin[2], le=fin[2]['le'] - V((0, 0.02, 0)))],
                         mats=w, m=max(6, m // 2), f0=hf)
    ya = (sim(*hb) - sim(*ha)).normalized(); xa = sim(1, 0, 0) - sim(0, 0, 0)
    za = xa.cross(ya).normalized(); xa = ya.cross(za).normalized()
    C.place_hinged(rud, ha, Matrix((xa, ya, za)).transposed().to_4x4())
    rud['control'] = 'rudder'
    parts.append(rud)
    ys = 1.545
    stab = lambda side: [{'le': V((0.0, ys, 2.92)), 'c': 0.64, 'th': 0.10}, {'le': V((side * 1.68, ys + 0.01, 3.07)), 'c': 0.42, 'th': 0.09}]
    ef = 0.62
    for side in (-1, 1):
        parts.append(C.loft_airfoil('stab_' + ('R' if side > 0 else 'L'), stab(side), mats=w, m=m, f1=ef))
    est = stab(-1)[::-1] + stab(1)[1:]
    eh = V((0, ys, 2.92 + ef * 0.64))
    elev = C.loft_airfoil('elevator', est, mats=w, m=max(6, m // 2), f0=ef)
    C.place_hinged(elev, eh, C.hinge_frame(V((-1, ys, eh.z)), V((1, ys, eh.z))))
    elev['control'] = 'elevator'
    parts.append(elev)
    rows = []
    for k in range(13):
        z = 2.86 + 0.80 * k / 12
        r = 0.06 * math.sin(math.pi * min(1, (k / 12) * 1.15 + 0.02)) ** 0.6 + 0.004
        rows.append([sim(r * math.cos(t * math.pi / 8), ys + 0.005 + r * 0.8 * math.sin(t * math.pi / 8), z) for t in range(16)])
    parts.append(C.grid_mesh('tail_bullet', rows, mats=w, cap_ends=True))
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
        # ばね鋼の脚：胴体下面から車軸まで弓なりに
        _, _, yb = fuse_at(gz)
        pts = [V((side * (0.30 + 0.75 * t), yb + 0.04 - (gy - yb + 0.04) * -(t ** 1.25), gz)) for t in (0, 0.25, 0.5, 0.75, 1.0)]
        pts[-1] = V((side * (gx - wd * 0.55), gy, gz))
        parts.append(C.tube(f'gear_leg_{s}', pts, 0.035 if detail else 0.04, 8 if detail else 5, M['white']))
    nx, ny, nz, nr, nw = GEAR_NOSE
    parts += C.wheel('wheel_nose', V((nx, ny, nz)), nr, nw, M, 24 if detail else 10, 10 if detail else 6)
    _, _, ybn = fuse_at(nz)
    # 前脚：胴体下面から前へ傾いた 1 本の支柱（ばね鋼）→ フォークの肩 → 車軸の左右
    crown = V((0, ny + nr + 0.045, nz + 0.03))
    parts.append(C.tube('nose_strut', [V((0, ybn + 0.06, nz + 0.20)), V((0, (ybn + crown.y) / 2, nz + 0.10)), crown], 0.026, 10, M['white']))
    for side in (-1, 1):
        sx = side * (nw * 0.5 + 0.035)
        parts.append(C.tube(f'nose_fork_{"R" if side > 0 else "L"}', [crown, V((sx, crown.y - 0.02, nz + 0.02)), V((sx, ny, nz))], 0.016, 8, M['metal']))
    if detail:
        # 主輪のブレーキ円板（内側）と車軸の端のナット
        for side in (-1, 1):
            s = 'R' if side > 0 else 'L'
            disc = C.cylinder(f'brake_disc_{s}', r * 0.50, 0.012, 20, M['metal'], axis='x')
            disc.location = sim(side * (gx - wd * 0.62), gy, gz)
            parts.append(disc)
        # 尾部の保護用スキッド（係留の環を兼ねる）
        _, _, ybt = fuse_at(3.15)
        parts.append(C.tube('tail_skid', [V((0, ybt + 0.01, 2.98)), V((0, ybt - 0.055, 3.10)), V((0, ybt - 0.06, 3.20)), V((0, ybt + 0.01, 3.28))], 0.012, 8, M['metal']))
    return parts


def build_nose(M, detail):
    """スピナー（固定）とプロペラ（ノード prop、ローカル Z が回転軸）、吸気口と排気管。"""
    parts = []
    rows = []
    R_SP = 0.125
    for k in range(17):
        t = k / 16
        z = PROP_Z - 0.27 * (1 - t)
        r = R_SP * math.sin(t * math.pi / 2) ** 0.62          # 先の丸い砲弾形
        rows.append([sim(r * math.cos(a * math.pi / 14), r * math.sin(a * math.pi / 14), z) for a in range(28)])
    rows.append([sim(R_SP * math.cos(a * math.pi / 14), R_SP * math.sin(a * math.pi / 14), PROP_Z + 0.07) for a in range(28)])
    sp = C.grid_mesh('spinner', rows, mats=[M['prop']], cap_ends=True)
    parts.append(sp)
    prop = bpy.data.objects.new('prop', None)
    prop.empty_display_type = 'CIRCLE'; prop.empty_display_size = PROP_R
    prop.location = sim(0, 0, PROP_Z + 0.02)
    # 空ノードのまま Blender の Y 軸（=シムの -Z）回りに回すと、glTF でローカル Z が軸になる
    prop['control'] = 'prop'
    parts.append(prop)
    m = 14 if detail else 6
    for k, ang in enumerate((math.pi / 2, -math.pi / 2)):
        st = []
        for r, c, tw in ((0.12, 0.085, 0.80), (0.24, 0.125, 0.58), (0.45, 0.130, 0.38), (0.70, 0.105, 0.25), (PROP_R - 0.03, 0.070, 0.18), (PROP_R, 0.035, 0.16)):
            st.append({'le': V((r, 0, -c * 0.35)), 'c': c, 'th': 0.12, 'camber': 0.03, 'up': V((0, math.cos(tw), math.sin(tw))),
                       'cdir': V((0, -math.sin(tw), math.cos(tw)))})
        blade = C.loft_airfoil(f'prop_blade_{k}', st, mats=[M['prop'], M['tip']], m=m,
                               face_mat=lambda j, i, c: 1 if Vector((c.x, -c.y, c.z)).length > 0.0 and abs(c.x) > 0.74 else 0)
        blade.data.transform(Matrix.Rotation(ang - math.pi / 2, 4, 'Y'))   # 2 枚目は 180° 反対側
        blade.parent = prop
        parts.append(blade)
    if detail:
        # スピナーの左右下の冷却空気の取り入れ口（楕円、縁つき）と、あご下のラジエーターの口
        for side in (-1, 1):
            s = 'R' if side > 0 else 'L'
            parts.append(C._ellipsoid(f'cowl_inlet_{s}', (side * 0.150, -0.150, FUSE[0][0] + 0.004), (0.060, 0.048, 0.010), M['dark'], 20, 8))
        # スピナーの後ろ板とカウルのすき間（黒い影）
        gap = C.cylinder('spinner_gap', 0.118, 0.05, 28, M['dark'], axis='z')
        gap.location = sim(0, 0, PROP_Z + 0.09)
        parts.append(gap)
        parts += cowl_opening('cowl_chin', -2.90, -math.pi / 2, 0.42, 0.060, M)
        # 着陸灯（カウルの左前、透明カバーの奥の反射鏡）
        parts += cowl_opening('landing_light', -2.80, math.pi + 0.55, 0.075, 0.034, M, mat='lens')
        _, _, yb2 = fuse_at(-2.2)
        parts.append(C.tube('exhaust', [V((0.12, yb2 + 0.05, -2.5)), V((0.14, yb2 - 0.02, -2.25)), V((0.15, yb2 - 0.045, -2.02))], 0.03, 12, M['metal']))
        parts.append(C.tube('exhaust_bore', [V((0.15, yb2 - 0.044, -2.03)), V((0.1505, yb2 - 0.046, -2.017))], 0.024, 12, M['dark']))
    return parts


def cowl_opening(name, z0, a0, da, dz, M, mat='dark'):
    """胴体の表面に沿った楕円の開口（黒い面）。z0・a0＝中心（断面の角度）、da＝角度の半幅、dz＝前後の半幅。"""
    n = 28
    pts = [fuse_point(z0 + dz * math.sin(t), a0 + da * math.cos(t)) for t in (k / n * 2 * math.pi for k in range(n))]
    c = fuse_point(z0, a0)
    ax = V((0, fuse_at(z0)[2] + 0.46 * (fuse_at(z0)[1] - fuse_at(z0)[2]), z0 + 0.25))   # 少し後ろの機軸上の点から外向きを決める
    out = (c - ax).normalized()
    me = bpy.data.meshes.new(name)
    vs = [sim(*(c + out * 0.001))] + [sim(*(p + out * 0.003)) for p in pts]
    me.from_pydata(vs, [], [(0, 1 + k, 1 + (k + 1) % n) for k in range(n)])
    me.materials.append(M[mat])
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return [ob]


def build_lights(M):
    """翼端の航法灯（左＝赤・右＝緑、ウイングレットの付け根の前縁）、左翼下のピトー管、垂直尾翼の上の衝突防止灯。"""
    out = []
    tip = WING[-1]
    for side, mat in ((-1, 'nav_red'), (1, 'nav_green')):
        s = 'R' if side > 0 else 'L'
        out.append(C._ellipsoid(f'nav_light_{s}', (side * (tip['x'] + 0.012), dihedral(tip['x']) + 0.012, tip['z'] + 0.045), (0.022, 0.018, 0.055), M[mat], 12, 8))
    out.append(C._ellipsoid('beacon', (0, 1.625, 3.22), (0.026, 0.030, 0.045), M['nav_red'], 12, 8))
    # ピトー管：左翼の下面から下へ出て前へ曲がる
    px = -3.45
    p = C.lerp_stations(WING, abs(px))
    y0 = dihedral(abs(px)) - 0.045 * p['c']
    z0 = p['z'] + 0.30 * p['c']
    out.append(C.tube('pitot', [V((px, y0 + 0.03, z0)), V((px, y0 - 0.085, z0 - 0.01)), V((px, y0 - 0.105, z0 - 0.05)), V((px, y0 - 0.105, z0 - 0.26))], 0.008, 8, M['metal']))
    return out


def build_decals(M, fuselage):
    out = []
    for side in (-1, 1):
        for text, size, z, y in (('TC100 DIMONA', 0.15, -0.55, -0.02), ('SUPER', 0.075, 0.55, 0.06)):
            bpy.ops.object.text_add()
            t = bpy.context.object
            t.data.body = text; t.data.size = size; t.data.shear = 0.18; t.data.align_x = 'CENTER'
            try:
                t.data.font = bpy.data.fonts.load('<builtin>')
            except Exception:
                pass
            bpy.ops.object.convert(target='MESH')
            t = bpy.context.object
            t.name = f'decal_{text.split()[0].lower()}_' + ('R' if side > 0 else 'L')
            t.data.materials.clear(); t.data.materials.append(M['red'])
            rx, _, _ = fuse_at(z)
            rot = Matrix.Rotation(math.pi / 2 if side > 0 else -math.pi / 2, 4, 'Z') @ Matrix.Rotation(math.pi / 2, 4, 'X')
            t.matrix_world = Matrix.Translation(sim(side * (rx + 0.03), y, z)) @ rot
            sw = t.modifiers.new('onto_fuselage', 'SHRINKWRAP')
            sw.target = fuselage; sw.wrap_method = 'NEAREST_SURFACEPOINT'; sw.offset = 0.0025
            out.append(t)
    return out


# ---------------- 細部（形） ----------------
def build_antenna(M):
    """胴体上面、キャノピーの後ろの VHF アンテナ（後ろへ寝かせた細い棒）。"""
    z0 = 0.55
    _, yt, _ = fuse_at(z0)
    base = C.box('antenna_base', 0.035, 0.012, 0.07, M['antenna'], bevel=0.004)
    base.location = sim(0, yt + 0.004, z0)
    whip = C.tube('antenna_whip', [V((0, yt + 0.005, z0)), V((0, yt + 0.22, z0 + 0.10)), V((0, yt + 0.40, z0 + 0.20))], 0.0035, 6, M['antenna'])
    return [base, whip]


# ---------------- 細部（表面の焼き込み） ----------------
def part_of(ob):
    n = ob.name.split('.')[0].replace('_LOD1', '')
    if n.startswith('fuselage'):
        return 1
    if n.startswith('wing_'):
        return 2
    if n.startswith(('aileron', 'elevator', 'rudder')):
        return 3
    if n.startswith(('fin', 'stab', 'tail_bullet')):
        return 4
    if n.startswith('winglet'):
        return 5
    if n.startswith('airbrake'):
        return 7
    if n.startswith(('spinner', 'blade', 'prop')):
        return 8
    return 6


def _fuse_np(z):
    zs = [f[0] for f in FUSE]
    return (np.interp(z, zs, [f[1] for f in FUSE]), np.interp(z, zs, [f[2] for f in FUSE]), np.interp(z, zs, [f[3] for f in FUSE]))


def _wing_np(ax):
    xs = [w['x'] for w in WING]
    return np.interp(ax, xs, [w['z'] for w in WING]), np.interp(ax, xs, [w['c'] for w in WING])


def surface_features(S):
    ss = SF.smoothstep
    x, y, z, N = S.x, S.y, S.z, S.N
    ax = np.abs(x)
    fu, wing, tail, wl, other, prop = (S.where(1), S.where(2), S.where(4), S.where(5), S.where(6), S.where(8))
    up, down, side = N[:, 1] > 0.35, N[:, 1] < -0.2, np.abs(N[:, 0]) > 0.55
    rx, yt, yb = _fuse_np(z)
    yc = yb + 0.46 * (yt - yb)
    S.bugs(np.where(prop, 1.4, np.where(fu, 0.4, np.where(other, 0.0, 1.0))))
    # カウル：上下の合わせ目（側面の中ほど）とビス
    cowl = fu & (z < COWL_PAINT) & (z > -3.05)
    S.line(y - yc, mask=cowl & side)
    t = np.mod((z + 3.0) / 0.075, 1.0) - 0.5
    S.screws(ss(0.0045, 0.0025, np.hypot(y - yc - 0.016, t * 0.075)), mask=cowl & side)
    # カウル後端の継ぎ目に沿ったビス（周方向に 6 cm おき）
    ang = np.arctan2(y - yc, np.maximum(ax, 1e-4)) * np.maximum(rx, 0.2)
    dz = z - (COWL_PAINT - 0.018)
    d = np.hypot(dz, (np.mod(ang / 0.06, 1.0) - 0.5) * 0.06)
    S.screws(ss(0.0045, 0.0025, d), mask=fu & (np.abs(dz) < 0.01))
    # 給油口（左側、キャノピーの後ろ）とオイル点検口（カウル上面）
    d = np.hypot(y - (yt - 0.08), z - 0.25)
    m = fu & (x < 0) & side
    S.line(d - 0.035, mask=m); S.line(d - 0.022, width=0.0015, mask=m)
    S.paint((0.55, 0.55, 0.56), ss(0.02, 0.018, d) * m, rough=0.35)
    m = cowl & up
    S.line(SF_rect(x, z + 2.55, 0.07, 0.05), mask=m)
    # 静圧孔と救助用の赤い三角
    d = np.hypot(y - yc, z - 1.5)
    S.line(d - 0.009, width=0.0008, mask=fu & side)
    S.paint((0.03, 0.03, 0.03), ss(0.0035, 0.002, d) * (fu & side))
    tz, ty = -1.85, 0.30
    tri = (y > ty - 0.03) & (y < ty + 0.035) & (np.abs(z - tz) < (ty + 0.035 - y) * 0.75)
    S.paint((0.78, 0.06, 0.03), (tri & fu & side) * 1.0, rough=0.3)
    # 主翼付け根：テープと、乗り降りで踏む黒い滑り止め（左右とも）
    zl, c = _wing_np(ax)
    f = (z - zl) / np.maximum(c, 0.1)
    S.paint((0.90, 0.905, 0.91), (wing & (ax < 0.70) & (ax > 0.62)) * 0.9, rough=0.42, height=0.00025)
    walk = wing & up & (ax > 0.72) & (ax < 1.05) & (f > 0.12) & (f < 0.62)
    grit = SF.fbm(S.P * 6.0, 3, 77)
    S.paint((0.05, 0.05, 0.052), walk * 1.0, rough=0.9, height=0.0004)
    S.base = np.where(walk[:, None], S.base * (0.95 + 0.1 * grit[:, None]), S.base)   # 靴ですれたむら
    # 主翼下面の点検口（丸いふたと 6 本のビス）
    for hx in (1.25, 3.70, 5.80):
        hz = np.interp(hx, [w['x'] for w in WING], [w['z'] for w in WING]) + 0.40 * np.interp(hx, [w['x'] for w in WING], [w['c'] for w in WING])
        d = np.hypot(ax - hx, z - hz)
        m = wing & down
        S.line(d - 0.065, mask=m)
        a = np.arctan2(z - hz, ax - hx)
        sd = np.hypot(d - 0.05, (np.mod(a / (np.pi / 3), 1.0) - 0.5) * (np.pi / 3) * 0.05)
        S.screws(ss(0.0045, 0.0025, sd), mask=m)
    # 排気のすす（右下の排気管の出口から後ろへ）と、カウル下面のオイルのにじみ
    soot = ss(2.2, -2.05, z) * ss(-2.15, -1.95, z) * np.exp(-((x - 0.13) / (0.10 + 0.08 * np.clip(z + 2.05, 0, 3))) ** 2)
    S.grime(soot * 0.8 * (fu & (N[:, 1] < 0.1)), color=(0.10, 0.095, 0.09), streak=(40.0, 40.0, 3.0), seed=61)
    S.grime(0.2 * (cowl & down), color=(0.30, 0.24, 0.12), seed=62)
    # 前輪・主輪の泥はね
    S.grime(ss(-0.4, -2.3, z) * ss(-2.45, -2.2, z) * 0.35 * (fu & down), seed=63)
    S.grime(ss(1.5, 0.0, z) * ss(-0.1, 0.15, z) * 0.35 * (fu & down), seed=64)
    S.grime(0.6 * (other & (N[:, 1] < 0.3)), seed=65)
    S.grime(ss(3.0, 0.8, ax) * 0.05 * (wing & down), seed=66)


def SF_rect(u, v, hu, hv):
    qu, qv = np.abs(u) - hu, np.abs(v) - hv
    return np.hypot(np.maximum(qu, 0), np.maximum(qv, 0)) + np.minimum(np.maximum(qu, qv), 0)


def rig(root, col, suf):
    objs = {o.name.split('.')[0]: o for o in col.objects}

    def g(n):
        return objs[n + suf]

    parts = {s: [g(f'wing_inner_{s}'), g(f'wing_outer_{s}'), g(f'wing_tip_{s}'), g(f'winglet_{s}')] for s in 'LR'}
    attach = {s: [(g(f'aileron_{s}'), 2), (g(f'airbrake_{s}'), 0)] for s in 'LR'}

    def z_of(x):
        p = C.lerp_stations(WING, x)
        return p['z'] + 0.4 * p['c']

    arm = SF.wing_rig(root, 'wing_rig' + suf, [WING[0]['x'], BRAKE[1], AIL[0], AIL[1], WING[-1]['x']], parts, attach,
                      WING[-1]['x'], dihedral, z_of)
    for c in list(arm.users_collection):
        c.objects.unlink(arm)
    col.objects.link(arm)
    return arm


def build(detail=True):
    M = materials()
    col = C.collection('SuperDimona_' + ('LOD0' if detail else 'LOD1'))
    root = bpy.data.objects.new('SuperDimona' + ('' if detail else '_lod1'), None)
    root.empty_display_type = 'ARROWS'
    col.objects.link(root)
    kc, kb, rows, m, nspan = (12, 28, 80, 22, 24) if detail else (4, 12, 28, 9, 8)
    fuse = build_fuselage(M, kc, kb, rows)
    objs = [fuse]
    objs += C.cabin(fuse, [('pilot_1', (-0.3, 0.12, -0.85), 'cloth', 'cap'), ('pilot_2', (0.3, 0.12, -0.85), 'cloth2', 'cap2')],
                    [((0, 0.42, -1.5), 0.78, 0.25)], (CANOPY[0] - 0.3, CANOPY[1] + 0.4), detail)
    for side in (-1, 1):
        objs += build_wing(M, side, m, nspan)
        objs += build_airbrake(M, side, detail)
    objs += build_tail(M, m)
    objs += build_gear(M, detail)
    objs += build_nose(M, detail)
    for o in objs:
        if o.name not in col.objects:
            col.objects.link(o)
        if o.parent is None:
            o.parent = root
    if detail:
        for d in build_decals(M, fuse) + build_antenna(M) + build_lights(M):
            for c in d.users_collection:
                c.objects.unlink(d)
            col.objects.link(d); d.parent = root
    for name, p in (('eye_left', V((-0.30, 0.66, -0.90))), ('panel', V((0, 0.47, -1.50)))):
        e = bpy.data.objects.new(name, None); e.location = sim(*p); e.parent = root; col.objects.link(e)
    root['source'] = 'blender/aircraft/super_dimona.py'
    root['span_m'] = 2 * WING[-1]['x']
    return root, col


def main(argv):
    import argparse
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    from duo_discus_t import render_preview
    ap = argparse.ArgumentParser()
    ap.add_argument('--out', default='assets/data/models')
    ap.add_argument('--blend', default=None)
    ap.add_argument('--render', default=None)
    ap.add_argument('--views', default='front34,side,nose,rear34')
    ap.add_argument('--samples', type=int, default=96)
    ap.add_argument('--size', type=int, default=2048)
    ap.add_argument('--tex', default=None)
    ap.add_argument('--no-bake', action='store_true')
    a = ap.parse_args(argv)
    if a.tex is None:
        import tempfile
        a.tex = tempfile.mkdtemp(prefix='dimona_tex_')
    C.reset_scene()
    r0, c0 = build(True)
    r1, c1 = build(False)
    for o in c1.objects:
        o.name = o.name.split('.')[0].replace('_lod1', '') + '_LOD1'
    if not a.no_bake:
        # 赤い帯と文字は焼かずに形のまま残す（テクスチャに焼くと細い線の縁が階段状になる）
        keep = SF.KEEP + C.CABIN_KEEP + ('antenna_black', 'prop_white', 'prop_tip_red', 'stripe_red', 'nav_light_red', 'nav_light_green', 'light_lens', 'intake_dark')
        SF.bake([r0], 'super_dimona', a.tex, a.size, surface_features, part_of, keep=keep, hide=[c1])
        SF.bake([r1], 'super_dimona_lod1', a.tex, a.size // 4, surface_features, part_of, keep=keep, normal=False, ao_samples=24, hide=[c0])
    rig(r0, c0, '')
    rig(r1, c1, '_LOD1')
    os.makedirs(a.out, exist_ok=True)
    C.export_glb(os.path.join(a.out, 'super_dimona.glb'), [r0])
    C.export_glb(os.path.join(a.out, 'super_dimona_lod1.glb'), [r1])
    print(f'[super_dimona] LOD0 {C.triangle_count([r0]):,} tris, LOD1 {C.triangle_count([r1]):,} tris')
    if a.blend:
        c1.hide_render = True; c1.hide_viewport = True
        try:
            bpy.ops.file.pack_all()
        except Exception:
            pass
        bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(a.blend))
    if a.render:
        c1.hide_render = True
        for p in render_preview(a.render, r0, tuple(a.views.split(',')), samples=a.samples, ground_z=-1.24):
            print('[super_dimona] render', p)


if __name__ == '__main__':
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
    main(argv)
    sys.stdout.flush()
    os._exit(0)      # bpy モジュールとして動かしたとき、終了処理で落ちることがあるため
