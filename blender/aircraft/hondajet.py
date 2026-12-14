"""HondaJet HA-420（ホンダの小型ビジネスジェット）を Blender で組み立て、glTF に書き出す。

  python blender/aircraft/hondajet.py --out godot/data/models [--blend out.blend] [--render out.png] [--no-bake]

寸法は公開諸元（全幅 12.12 m、全長 12.99 m、全高 4.54 m、縦横比 8.5・テーパー比 0.38 の主翼、翼端のウイングレット、
T 尾翼、主翼の上のパイロンに載せたエンジン（OTWEM）、層流の機首）と写真からの近似形状で、図面の複製ではありません。
塗装は白地に下面の銀灰と紺の細線の架空のもの。メーカーのロゴ・塗装（商標）と登録記号は入れていません。
出力：hondajet.glb（LOD0）・hondajet_lod1.glb（LOD1）
動く部品：aileron_L/R・elevator・rudder・flap_L/R（二重隙間フラップ）・gear_nose／gear_main_L/R（引き込み脚、原点がヒンジ）・wheel_*
目印：eye_left（左席＝機長席の目）・panel（計器盤の中心）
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

GEAR_H = 1.25                            # 原点（胴体の中心線）の地面からの高さ。src/sim/flight.js の gearH
# 胴体：z, 半幅, 上端, 下端（下がり気味に尖った層流の機首、太い客室、上へ跳ね上がる尾部）
FUSE = [
    (-5.95, 0.030, -0.100, -0.170),
    (-5.75, 0.200, 0.040, -0.360),
    (-5.30, 0.400, 0.200, -0.560),
    (-4.70, 0.560, 0.370, -0.700),
    (-4.00, 0.680, 0.560, -0.770),
    (-3.30, 0.750, 0.730, -0.790),
    (-2.50, 0.770, 0.800, -0.790),
    (0.00, 0.770, 0.800, -0.790),
    (2.60, 0.760, 0.790, -0.760),
    (3.40, 0.700, 0.760, -0.620),
    (4.30, 0.560, 0.710, -0.390),
    (5.20, 0.360, 0.640, -0.090),
    (5.85, 0.140, 0.540, 0.170),
    (6.05, 0.035, 0.480, 0.300),
]
CANOPY = (-4.12, -3.12)                  # 風防
SIDE_WIN = (-3.08, -2.66, 0.98, 1.52)     # 操縦席の側窓：z の範囲と真上からの角度の範囲（胴体の面をガラスにする）
STRIPES = (1.88, 1.93, 1.98)             # 胴体側面の紺の細線（真上からの角度）と下面の銀灰の境目
STRIPE_Z = (-5.20, 5.40)
WY = -0.50                               # 主翼の付け根の高さ（低翼）
DIHEDRAL = math.radians(4.0)
WING = [
    {'x': 0.70, 'z': -0.35, 'c': 2.07, 'th': 0.150},
    {'x': 5.90, 'z': 0.20, 'c': 0.82, 'th': 0.120},
    {'x': 6.06, 'z': 0.22, 'c': 0.79, 'th': 0.120},
]
AIL = (4.05, 5.85, 0.74)
FLAP = (0.85, 3.95, 0.70)
NACELLE_X, NACELLE_Y, NACELLE_R = 2.05, 0.30, 0.41
NACELLE_Z = (0.70, 3.20)
GEAR_MAIN = (1.30, 0.95, 0.28, 0.16)     # x, z, 車輪の半径, 幅
GEAR_NOSE = (-4.05, 0.20, 0.11)


def dihedral(x):
    return WY + max(0.0, x - WING[0]['x']) * math.tan(DIHEDRAL)


def fuse_at(z):
    rx, yt, yb = C.catmull(FUSE, z)
    return max(rx, 0.004), yt, yb


def fuse_point(z, a):
    rx, yt, yb = fuse_at(z)
    yc = yb + 0.52 * (yt - yb)
    c, s = math.cos(a), math.sin(a)
    e = 2.15 if s > 0 else 2.3
    x = rx * math.copysign(abs(c) ** (2 / e), c)
    y = yc + (yt - yc if s > 0 else yc - yb) * math.copysign(abs(s) ** (2 / e), s)
    return V((x, y, z))


def canopy_limit(z):
    """風防（前は細く、操縦席の横で横窓まで広がる）。"""
    zc, hl = (CANOPY[0] + CANOPY[1]) / 2, (CANOPY[1] - CANOPY[0]) / 2
    u = (z - zc) / hl
    if abs(u) >= 1:
        return 0.0
    p = 1.5 if u < 0 else 5.0
    return 1.22 * (1 - abs(u) ** p) ** (1 / p)


def materials():
    return {
        'white': C.principled('paint_white', (0.82, 0.82, 0.80), rough=0.18, coat=0.8, coat_rough=0.04),
        'silver': C.principled('paint_silver', (0.42, 0.43, 0.44), rough=0.25, metal=0.4, coat=0.7),
        'navy': C.principled('stripe_navy', (0.02, 0.03, 0.09), rough=0.22, coat=0.7),
        'glass': C.principled('canopy_glass', (0.02, 0.028, 0.034), rough=0.02, alpha=0.40),
        'frame': C.principled('canopy_frame', (0.04, 0.04, 0.045), rough=0.4),
        'tire': C.principled('tire_rubber', (0.018, 0.018, 0.02), rough=0.9),
        'metal': C.principled('steel', (0.62, 0.63, 0.64), rough=0.3, metal=1.0),
        'hub': C.principled('hub_metal', (0.30, 0.31, 0.30), rough=0.4, metal=0.6),
        'dark': C.principled('intake_dark', (0.03, 0.03, 0.035), rough=0.7),
        'fan': C.principled('fan_metal', (0.25, 0.26, 0.27), rough=0.35, metal=0.9),
        'exhaust': C.principled('exhaust_metal', (0.12, 0.11, 0.10), rough=0.5, metal=0.8),
        'lip': C.principled('inlet_lip', (0.60, 0.61, 0.62), rough=0.2, metal=1.0),
        'antenna': C.principled('antenna_black', (0.02, 0.02, 0.02), rough=0.5),
    }


def build_fuselage(M, kc, kb, rows):
    z0, z1 = FUSE[0][0], FUSE[-1][0]
    zs = [z0 + (z1 - z0) * (1 - math.cos(j / rows * math.pi)) / 2 for j in range(rows + 1)]
    n = rows // 3
    zs += [CANOPY[0] + (CANOPY[1] - CANOPY[0]) * (1 - math.cos(k / n * math.pi)) / 2 for k in range(n + 1)]
    zs += list(STRIPE_Z) + list(SIDE_WIN[:2])
    zs = sorted(set(round(z, 5) for z in zs))
    zs = [z for k, z in enumerate(zs) if k == 0 or z - zs[k - 1] > 0.003]
    mats = [M['white'], M['navy'], M['glass'], M['frame'], M['silver']]

    def rule(z, phi, kind):
        if kind == 'glass':
            return 2
        if kind == 'frame':
            return 3
        if kind == 'cap':
            return 0
        if SIDE_WIN[0] < z < SIDE_WIN[1] and SIDE_WIN[2] < phi < SIDE_WIN[3]:
            return 2
        if phi > STRIPES[2]:
            return 4
        if STRIPE_Z[0] < z < STRIPE_Z[1] and STRIPES[0] < phi < STRIPES[1]:
            return 1
        return 0
    return C.canopy_fuselage('fuselage', fuse_point, zs, canopy_limit, kc, kb, mats, rule, lines=tuple(sorted(STRIPES + SIDE_WIN[2:])))


def wing_stations(side, x0, x1, n):
    st = []
    for k in range(n + 1):
        x = x0 + (x1 - x0) * k / n
        p = C.lerp_stations(WING, x)
        st.append({'le': V((side * x, dihedral(x), p['z'])), 'c': p['c'], 'th': p['th'], 'camber': 0.02, 'up': V((0, 1, 0))})
    return st


def _hinged(name, st, f, mats, m, side, control, face_mat=None):
    ha = st[0]['le'] + V((0, 0, f * st[0]['c'])); hb = st[-1]['le'] + V((0, 0, f * st[-1]['c']))
    ob = C.loft_airfoil(name, st, mats=mats, m=m, f0=f, face_mat=face_mat)
    a, b = (ha, hb) if side > 0 else (hb, ha)
    C.place_hinged(ob, (ha + hb) / 2, C.hinge_frame(a, b))
    ob['control'] = control
    return ob


def build_wing(M, side, m, nspan):
    s = 'R' if side > 0 else 'L'
    mats = [M['white'], M['silver']]
    fm = lambda j, i, c: 0 if c.z >= dihedral(abs(c.x)) else 1   # 下面は銀灰
    f0, f1, ff = FLAP
    a0, a1, hf = AIL
    parts = [C.loft_airfoil(f'wing_root_{s}', wing_stations(side, WING[0]['x'], f0, 1), mats=mats, m=m, face_mat=fm),
             C.loft_airfoil(f'wing_flap_{s}', wing_stations(side, f0, f1, max(2, nspan // 2)), mats=mats, m=m, f1=ff, face_mat=fm),
             C.loft_airfoil(f'wing_mid_{s}', wing_stations(side, f1, a0, 1), mats=mats, m=m, face_mat=fm),
             C.loft_airfoil(f'wing_outer_{s}', wing_stations(side, a0, a1, max(2, nspan // 2)), mats=mats, m=m, f1=hf, face_mat=fm),
             C.loft_airfoil(f'wing_tip_{s}', wing_stations(side, a1, WING[-1]['x'], 1), mats=mats, m=m, face_mat=fm)]
    parts.append(_hinged(f'flap_{s}', wing_stations(side, f0 + 0.01, f1 - 0.01, max(2, nspan // 2)), ff, mats, max(6, m // 2), side, 'flap', fm))
    ail = _hinged(f'aileron_{s}', wing_stations(side, a0 + 0.01, a1 - 0.01, max(2, nspan // 2)), hf, mats, max(6, m // 2), side, 'aileron', fm)
    ail['side'] = side
    parts.append(ail)
    # ウイングレット：翼端から上へ約 0.6 m、後退して外へ少し傾ける
    xt = WING[-1]['x']
    pt = C.lerp_stations(WING, xt)
    yt = dihedral(xt)
    wl = [{'le': V((side * (xt - 0.02), yt, pt['z'])), 'c': pt['c'], 'th': 0.10, 'up': V((side, 0, 0))},
          {'le': V((side * (xt + 0.06), yt + 0.30, pt['z'] + 0.30)), 'c': 0.55, 'th': 0.09, 'up': V((side, -0.15, 0))},
          {'le': V((side * (xt + 0.12), yt + 0.62, pt['z'] + 0.60)), 'c': 0.30, 'th': 0.08, 'up': V((side, -0.2, 0))}]
    parts.append(C.loft_airfoil(f'winglet_{s}', wl, mats=[M['white']], m=m))
    for p in parts:
        C.set_auto_smooth(p, 40)
    return parts


def build_nacelle(M, side, detail):
    """主翼の上のエンジン（OTWEM）：ナセル・パイロン・吸気口の唇とファン・排気口。"""
    s = 'R' if side > 0 else 'L'
    x, y, R = side * NACELLE_X, NACELLE_Y, NACELLE_R
    z0, z1 = NACELLE_Z
    n = 32 if detail else 12
    rows = []
    nr = 22 if detail else 8
    for k in range(nr + 1):
        t = k / nr
        z = z0 + (z1 - z0) * t
        # 吸気口の唇（少し細い）→ 最大径 → 排気口へ絞る
        r = R * (0.80 + 0.20 * math.sin(min(1.0, t / 0.35) * math.pi / 2)) if t < 0.35 else R * (1.0 - 0.38 * ((t - 0.35) / 0.65) ** 1.6)
        rows.append([sim(x + r * math.cos(a * 2 * math.pi / n), y + r * math.sin(a * 2 * math.pi / n), z) for a in range(n)])
    parts = [C.grid_mesh(f'nacelle_{s}', rows, mats=[M['white']])]
    lip = C.torus(f'inlet_lip_{s}', R * 0.80, 0.035, n, 8, M['lip'])
    lip.rotation_euler = (0, 0, 0)
    lip.data.transform(Matrix.Rotation(math.pi / 2, 4, 'Z'))
    lip.location = sim(x, y, z0)
    parts.append(lip)
    fan = C.cylinder(f'fan_{s}', R * 0.76, 0.02, n, M['fan'], axis='z')
    fan.location = sim(x, y, z0 + 0.22)
    parts.append(fan)
    if detail:
        spin = C.grid_mesh(f'fan_spinner_{s}', [[sim(x + r * math.cos(a * 2 * math.pi / 16), y + r * math.sin(a * 2 * math.pi / 16), z0 + 0.22 - 0.16 * (1 - r / 0.13) ** 0.7) for a in range(16)] for r in (0.004, 0.06, 0.11, 0.13)],
                           mats=[M['fan']], cap_ends=True)
        parts.append(spin)
    ex = C.cylinder(f'exhaust_{s}', R * 0.58, 0.05, n, M['exhaust'], axis='z')
    ex.location = sim(x, y, z1 - 0.02)
    parts.append(ex)
    # パイロン：主翼の上面から斜め前へ伸びてナセルの下面に付く薄い板
    yw = dihedral(NACELLE_X) + 0.05
    py = [{'le': V((x, yw, 0.95)), 'c': 1.25, 'th': 0.12, 'up': V((1, 0, 0))},
          {'le': V((x, y - R * 0.85, 1.20)), 'c': 1.45, 'th': 0.12, 'up': V((1, 0, 0))}]
    parts.append(C.loft_airfoil(f'pylon_{s}', py, mats=[M['white']], m=12 if detail else 6))
    for p in parts:
        if p.type == 'MESH':
            C.set_auto_smooth(p, 40)
    return parts


def build_tail(M, m):
    w = [M['white']]
    ux = V((1, 0, 0))
    _, yt0, _ = fuse_at(3.90)
    fin = [{'le': V((0, yt0 - 0.08, 3.85)), 'c': 2.25, 'th': 0.11, 'up': ux},
           {'le': V((0, 1.95, 4.95)), 'c': 1.62, 'th': 0.10, 'up': ux},
           {'le': V((0, 3.22, 5.95)), 'c': 1.10, 'th': 0.10, 'up': ux}]
    hf = 0.68
    parts = [C.loft_airfoil('fin', fin, mats=w, m=m, f1=hf)]
    ha = fin[0]['le'] + V((0, 0.10, hf * fin[0]['c'])); hb = fin[-1]['le'] + V((0, -0.05, hf * fin[-1]['c']))
    rs = [dict(fin[0], le=fin[0]['le'] + V((0, 0.10, 0))), fin[1], dict(fin[2], le=fin[2]['le'] + V((0, -0.05, 0)))]
    rud = C.loft_airfoil('rudder', rs, mats=w, m=max(6, m // 2), f0=hf)
    ya = (sim(*hb) - sim(*ha)).normalized(); xa = sim(1, 0, 0) - sim(0, 0, 0)
    za = xa.cross(ya).normalized(); xa = ya.cross(za).normalized()
    C.place_hinged(rud, ha, Matrix((xa, ya, za)).transposed().to_4x4())
    rud['control'] = 'rudder'
    parts.append(rud)
    # T 尾翼の水平尾翼（垂直尾翼の上）と昇降舵
    ys, zs = 3.22, 5.88
    stab = lambda side: [{'le': V((0.0, ys, zs)), 'c': 1.20, 'th': 0.10}, {'le': V((side * 2.60, ys + 0.10, zs + 1.05)), 'c': 0.58, 'th': 0.09}]
    ef = 0.66
    for side in (-1, 1):
        parts.append(C.loft_airfoil('stab_' + ('R' if side > 0 else 'L'), stab(side), mats=w, m=m, f1=ef))
    est = stab(-1)[::-1] + stab(1)[1:]
    eh = V((0, ys, zs + ef * 1.20))
    elev = C.loft_airfoil('elevator', est, mats=w, m=max(6, m // 2), f0=ef)
    C.place_hinged(elev, eh, C.hinge_frame(V((-1, ys, eh.z)), V((1, ys, eh.z))))
    elev['control'] = 'elevator'
    parts.append(elev)
    # 尾部の下の小さなストレーキ 2 枚
    for side in (-1, 1):
        _, _, yb = fuse_at(4.9)
        st = [{'le': V((side * 0.18, yb + 0.06, 4.55)), 'c': 0.95, 'th': 0.08, 'up': V((1, 0, 0))},
              {'le': V((side * 0.42, yb - 0.30, 5.05)), 'c': 0.45, 'th': 0.08, 'up': V((1, 0, 0))}]
        parts.append(C.loft_airfoil('strake_' + ('R' if side > 0 else 'L'), st, mats=[M['silver']], m=max(6, m // 2)))
    for p in parts:
        if p.type == 'MESH':
            C.set_auto_smooth(p, 40)
    return parts


def gear_node(name, hinge, axis_dir, swing):
    """引き込み脚の付け根（原点＝ヒンジ、ローカル X＝ヒンジ軸）。swing は godot/scripts/aircraft_visual.gd の GEAR_SWING と同じ値。"""
    g = bpy.data.objects.new(name, None)
    g.empty_display_type = 'PLAIN_AXES'; g.empty_display_size = 0.2
    g.matrix_world = Matrix.Translation(sim(*hinge)) @ C.hinge_frame(-axis_dir, axis_dir)
    g['control'] = 'gear'; g['swing'] = swing
    return g


def attach(children, g):
    inv = g.matrix_world.inverted()
    for o in children:
        o.parent = g
        o.matrix_parent_inverse = inv


def build_gear(M, detail):
    parts = []
    gx, gz, r, wd = GEAR_MAIN
    seg = 10 if detail else 6
    for side in (-1, 1):
        s = 'R' if side > 0 else 'L'
        top = V((side * gx, dihedral(gx) - 0.02, gz - 0.25))
        axle = V((side * gx, -GEAR_H + r, gz))
        g = gear_node(f'gear_main_{s}', top, V((0, 0, -side)), 1.50)     # 内側へ倒して胴体の下面へ
        # 後ろへ引いた脚（トレーリングリンク）
        leg = C.tube(f'gear_leg_{s}', [top, V((side * gx, axle.y + 0.30, gz - 0.25)), V((side * (gx - 0.02), axle.y + 0.05, gz - 0.05)), axle], 0.05 if detail else 0.055, seg, M['metal'])
        w = C.wheel(f'wheel_main_{s}', axle + V((side * 0.06, 0, 0)), r, wd, M, 24 if detail else 10, 8 if detail else 6)
        door = C.box(f'gear_door_{s}', 0.015, 0.50, 0.42, M['silver'], bevel=0.004 if detail else 0.0)
        door.location = sim(side * (gx + 0.10), top.y - 0.25, gz - 0.25)
        attach([leg, door, w[0]], g)
        parts += [g, leg, door] + w
    z, r, wd = GEAR_NOSE
    _, _, yb = fuse_at(z)
    top = V((0, yb + 0.10, z))
    axle = V((0, -GEAR_H + r, z - 0.06))
    g = gear_node('gear_nose', top, V((1, 0, 0)), 1.60)                  # 前へ振り上げて機首の下へ
    leg = C.tube('gear_leg_nose', [top, V((0, (top.y + axle.y) / 2, z - 0.02)), axle + V((0, r * 0.4, 0))], 0.04 if detail else 0.045, seg, M['metal'])
    w = C.wheel('wheel_nose', axle, r, wd, M, 20 if detail else 10, 8 if detail else 6)
    attach([leg, w[0]], g)
    parts += [g, leg] + w
    return parts


def build_details(M, detail):
    parts = []
    if not detail:
        return parts
    # 操縦席の窓の中柱（風防の 2 枚の合わせ目）
    pts = [fuse_point(z, math.pi / 2) + V((0, 0.006, 0)) for z in (-3.98, -3.70, -3.40)]
    parts.append(C.tube('windshield_post', pts, 0.018, 6, M['frame']))
    # アンテナ（胴体の上下）と、ピトー管（機首の左右）
    for k, (z, top) in enumerate(((-1.2, True), (1.6, True), (0.2, False))):
        _, yt, yb = fuse_at(z)
        y0 = yt if top else yb
        d = 1 if top else -1
        parts.append(C.tube(f'antenna_{k}', [V((0, y0, z)), V((0, y0 + d * 0.16, z + 0.12))], 0.012, 6, M['antenna']))
    for side in (-1, 1):
        p = fuse_point(-4.60, 0.0 if side > 0 else math.pi)
        parts.append(C.tube(f'pitot_{"R" if side > 0 else "L"}', [p, p + V((side * 0.06, 0.0, -0.05)), p + V((side * 0.07, 0.0, -0.20))], 0.008, 6, M['metal']))
    return parts


def part_of(ob):
    n = ob.name.split('.')[0].replace('_LOD1', '')
    if n.startswith('fuselage'):
        return 1
    if n.startswith(('wing_', 'winglet')):
        return 2
    if n.startswith(('aileron', 'elevator', 'rudder', 'flap')):
        return 3
    if n.startswith(('fin', 'stab', 'strake')):
        return 4
    if n.startswith(('nacelle', 'pylon')):
        return 5
    return 6


def surface_features(S):
    ss = SF.smoothstep
    x, y, z, N = S.x, S.y, S.z, S.N
    ax = np.abs(x)
    fu, wing, ctrl, tail, nac = S.where(1), S.where(2), S.where(3), S.where(4), S.where(5)
    up, down = N[:, 1] > 0.35, N[:, 1] < -0.3
    side = np.abs(N[:, 0]) > 0.55
    S.bugs(np.where(fu, 0.4, np.where(wing | nac, 0.8, 0.3)))
    # 客室の窓（片側 5 枚、角の丸い四角）を濃い色で描く。左前は乗降口（エアステア）の扉
    for zc in (-1.70, -0.85, 0.0, 0.85, 1.70):
        d = np.maximum(np.abs(z - zc) / 0.20, np.abs(y - 0.30) / 0.24)
        w = ss(1.04, 0.96, d) * fu * side
        S.paint((0.02, 0.025, 0.03), w, rough=0.05, height=-0.0004)
        S.line(d - 1.10, mask=fu * side, width=0.002)
    door = fu & (x < 0) & side
    dd = np.maximum(np.abs(z + 2.35) / 0.36, np.abs(y - 0.05) / 0.62)
    S.line(dd - 1.0, mask=door)
    S.line(np.hypot(z + 2.35, y - 0.30) - 0.09, mask=door)          # 扉の窓
    S.paint((0.02, 0.025, 0.03), door * ss(0.095, 0.085, np.hypot(z + 2.35, y - 0.30)), rough=0.05)
    # パネルライン：胴体の輪切りの継ぎ目、機首の点検口、主翼の燃料口
    for zz in (-4.3, -2.75, 2.45, 3.55, 4.6):
        S.line(z - zz, mask=fu)
    S.line(np.abs(z + 4.9) - 0.30, mask=fu & side & (np.abs(y + 0.25) < 0.18))
    S.line(np.hypot(ax - 4.6, z - 0.15) - 0.05, mask=wing & up)
    # 主翼の上面の付け根の滑り止め（乗り降りはしないが整備で踏む所）は描かない。ナセルの排気のすすと前縁の除氷ブーツ（灰）
    zl = np.interp(ax, [w['x'] for w in WING], [w['z'] for w in WING])
    c = np.interp(ax, [w['x'] for w in WING], [w['c'] for w in WING])
    f = (z - zl) / np.maximum(c, 0.1)
    S.paint((0.30, 0.31, 0.32), ((wing | tail) & (f < 0.06) & (ax > 0.8)) * 0.7, rough=0.5)
    S.grime(nac * ss(2.6, 3.2, z) * 0.8, color=(0.10, 0.09, 0.08), streak=(40.0, 40.0, 3.0), seed=71)
    S.grime(0.3 * (wing & up & (np.abs(ax - NACELLE_X) < 0.5) & (f > 0.85)), color=(0.18, 0.16, 0.13), seed=72)
    S.gelcoat(0.6)


def build(detail=True):
    M = materials()
    col = C.collection('HondaJet_' + ('LOD0' if detail else 'LOD1'))
    root = bpy.data.objects.new('HondaJet' + ('' if detail else '_lod1'), None)
    root.empty_display_type = 'ARROWS'
    col.objects.link(root)
    kc, kb, rows, m, nspan = (12, 30, 110, 20, 12) if detail else (4, 12, 34, 8, 4)
    fuse = build_fuselage(M, kc, kb, rows)
    objs = [fuse]
    # 並列複座：左席が機長（本人、pilot_1）、右席に副操縦士
    objs += C.cabin(fuse, [('pilot_1', (-0.34, -0.30, -2.70), 'cloth', 'cap'), ('pilot_2', (0.34, -0.30, -2.70), 'cloth2', 'cap2')],
                    [((0, 0.10, -3.40), 1.20, 0.30)], (CANOPY[0] - 0.4, CANOPY[1] + 0.6), detail)
    for side in (-1, 1):
        objs += build_wing(M, side, m, nspan)
        objs += build_nacelle(M, side, detail)
    objs += build_tail(M, m)
    objs += build_gear(M, detail)
    objs += build_details(M, detail)
    for o in objs:
        if o.name not in col.objects:
            col.objects.link(o)
        if o.parent is None:
            o.parent = root
    for name, p in (('eye_left', V((-0.34, 0.30, -2.82))), ('panel', V((0, 0.02, -3.38)))):
        e = bpy.data.objects.new(name, None); e.location = sim(*p); e.parent = root; col.objects.link(e)
    root['source'] = 'blender/aircraft/hondajet.py'
    root['span_m'] = 2 * WING[-1]['x']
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
        a.tex = tempfile.mkdtemp(prefix='hondajet_tex_')
    C.reset_scene()
    r0, c0 = build(True)
    r1, c1 = build(False)
    for o in c1.objects:
        o.name = o.name.split('.')[0].replace('_lod1', '') + '_LOD1'
    if not a.no_bake:
        keep = SF.KEEP + C.CABIN_KEEP + ('antenna_black', 'intake_dark', 'fan_metal', 'exhaust_metal', 'inlet_lip')
        SF.bake([r0], 'hondajet', a.tex, a.size, surface_features, part_of, keep=keep, hide=[c1])
        SF.bake([r1], 'hondajet_lod1', a.tex, a.size // 4, surface_features, part_of, keep=keep, normal=False, ao_samples=24, hide=[c0])
    os.makedirs(a.out, exist_ok=True)
    C.export_glb(os.path.join(a.out, 'hondajet.glb'), [r0])
    C.export_glb(os.path.join(a.out, 'hondajet_lod1.glb'), [r1])
    print(f'[hondajet] LOD0 {C.triangle_count([r0]):,} tris, LOD1 {C.triangle_count([r1]):,} tris')
    if a.blend:
        c1.hide_render = True; c1.hide_viewport = True
        bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(a.blend))
    if a.render:
        c1.hide_render = True
        for p in render_preview(a.render, r0, tuple(a.views.split(',')), samples=a.samples, ground_z=-GEAR_H):
            print('[hondajet] render', p)


if __name__ == '__main__':
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
    main(argv)
    sys.stdout.flush()
    os._exit(0)      # bpy モジュールとして動かしたとき、終了処理で落ちることがあるため
