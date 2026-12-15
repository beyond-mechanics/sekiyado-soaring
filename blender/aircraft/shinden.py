"""九州飛行機 J7W1 震電（1945 年の試作局地戦闘機、エンテ型・推進式）を Blender で組み立て、glTF に書き出す。

  python blender/aircraft/shinden.py --out godot/data/models [--blend out.blend] [--render out.png] [--no-bake]

寸法は公開諸元（全幅 11.114 m、全長 9.66 m、全高 3.92 m、主翼面積 20.5 m²、6 翅 直径 3.40 m の推進式プロペラ）と
写真からの近似形状で、図面の複製ではありません。機首に先尾翼（カナード、昇降舵付き）、後退角の付いた主翼の中ほどに
上下に伸びる垂直尾翼 2 枚（下端にプロペラを地面に打たないための小輪）、胴体の後端にプロペラ。
塗装は海軍機の上面濃緑・下面明灰白、日の丸と主翼前縁の黄色の識別帯。登録番号・部隊記号は入れていません。
武装（機首の 30 mm 機銃 4 門）は銃身の見た目だけ（シムに射撃の機能はありません）。
出力：shinden.glb（LOD0）・shinden_lod1.glb（LOD1）
動く部品：aileron_L/R・elevator（先尾翼の昇降舵。機首上げで後縁が下がるようヒンジの向きを逆に）・rudder_L/R・
  flap_L/R（フラップ、ローカル X まわりに下がる）・gear_nose／gear_main_L/R（引き込み脚、原点がヒンジ）・wheel_*・prop
目印：eye_left（操縦席の目）・panel（計器盤の中心）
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

GEAR_H = 2.00                            # 原点（プロペラ軸）の地面からの高さ。src/sim/flight.js の gearH
# 胴体：z, 半幅, 上端, 下端（細長い機首、操縦席の後ろに発動機、後端はプロペラ軸へ絞る）
FUSE = [
    (-5.55, 0.035, 0.030, -0.030),
    (-5.38, 0.150, 0.130, -0.150),
    (-5.05, 0.290, 0.220, -0.300),
    (-4.50, 0.400, 0.310, -0.420),
    (-3.70, 0.480, 0.380, -0.520),
    (-2.80, 0.530, 0.450, -0.580),
    (-2.00, 0.560, 0.530, -0.610),
    (-1.20, 0.590, 0.730, -0.630),
    (-0.40, 0.620, 0.760, -0.640),
    (0.40, 0.650, 0.700, -0.640),
    (1.20, 0.650, 0.640, -0.610),
    (2.00, 0.590, 0.560, -0.540),
    (2.75, 0.450, 0.430, -0.410),
    (3.35, 0.310, 0.300, -0.290),
    (3.78, 0.230, 0.225, -0.215),
]
CANOPY = (-1.90, 0.15)
WY = -0.30                               # 主翼の付け根の高さ（中翼より少し下）
DIHEDRAL = math.radians(2.5)
WING = [
    {'x': 0.55, 'z': 0.00, 'c': 2.60, 'th': 0.150},
    {'x': 2.25, 'z': 0.62, 'c': 2.04, 'th': 0.135},
    {'x': 5.40, 'z': 1.74, 'c': 1.02, 'th': 0.110},
    {'x': 5.557, 'z': 1.80, 'c': 0.95, 'th': 0.105},
]
AIL = (3.35, 5.25, 0.74)                 # 補助翼：内端・外端・ヒンジ位置（翼弦比）
FLAPS = ((0.70, 2.05), (2.45, 3.25))     # フラップ（垂直尾翼の内側と外側）
FLAP_F = 0.76
FIN_X = 2.25                             # 垂直尾翼の位置（翼幅方向）
CANARD = [
    {'x': 0.36, 'z': -4.70, 'c': 1.00, 'th': 0.11},
    {'x': 1.72, 'z': -4.30, 'c': 0.56, 'th': 0.09},
]
CANARD_Y = -0.10
CANARD_EF = 0.62                         # 先尾翼の昇降舵のヒンジ（翼弦比）
PROP_Z, PROP_R = 3.98, 1.70              # 6 翅 直径 3.40 m
GEAR_MAIN = (1.55, 0.88, 0.40, 0.17)     # x, z, 車輪の半径, 幅
GEAR_NOSE = (-3.15, 0.31, 0.12)          # z, 半径, 幅
FIN_WHEEL_R = 0.10


def dihedral(x):
    return WY + max(0.0, x - WING[0]['x']) * math.tan(DIHEDRAL)


def fuse_at(z):
    rx, yt, yb = C.catmull(FUSE, z)
    return max(rx, 0.004), yt, yb


def fuse_point(z, a):
    rx, yt, yb = fuse_at(z)
    yc = yb + 0.50 * (yt - yb)
    c, s = math.cos(a), math.sin(a)
    e = 2.0 if s > 0 else 2.2
    x = rx * math.copysign(abs(c) ** (2 / e), c)
    y = yc + (yt - yc if s > 0 else yc - yb) * math.copysign(abs(s) ** (2 / e), s)
    return V((x, y, z))


def canopy_limit(z):
    """風防＋涙滴形の天蓋（真上から左右への広がり [rad]）。後ろは背中のフェアリングへ低くつながる。"""
    zc, hl = (CANOPY[0] + CANOPY[1]) / 2, (CANOPY[1] - CANOPY[0]) / 2
    u = (z - zc) / hl
    if abs(u) >= 1:
        return 0.0
    p = 1.8 if u < 0 else 3.0
    return 1.05 * (1 - abs(u) ** p) ** (1 / p)


def materials():
    return {
        'green': C.principled('navy_green', (0.016, 0.030, 0.016), rough=0.55),
        'grey': C.principled('navy_grey', (0.36, 0.37, 0.33), rough=0.55),
        'yellow': C.principled('id_yellow', (0.78, 0.42, 0.02), rough=0.5),
        'black': C.principled('cowl_black', (0.015, 0.016, 0.018), rough=0.6),
        'glass': C.principled('canopy_glass', (0.02, 0.028, 0.034), rough=0.02, alpha=0.40),
        'frame': C.principled('canopy_frame', (0.030, 0.050, 0.030), rough=0.5),
        'tire': C.principled('tire_rubber', (0.018, 0.018, 0.02), rough=0.9),
        'metal': C.principled('steel', (0.62, 0.63, 0.64), rough=0.3, metal=1.0),
        'hub': C.principled('hub_metal', (0.30, 0.31, 0.30), rough=0.4, metal=0.6),
        'dark': C.principled('intake_dark', (0.03, 0.03, 0.035), rough=0.7),
        'prop': C.principled('prop_brown', (0.10, 0.06, 0.03), rough=0.5),
        'tip': C.principled('prop_tip_yellow', (0.75, 0.55, 0.03), rough=0.35),
        'spinner': C.principled('spinner_brown', (0.10, 0.06, 0.03), rough=0.45),
        'gun': C.principled('gun_metal', (0.06, 0.06, 0.065), rough=0.35, metal=0.8),
        'antenna': C.principled('antenna_black', (0.02, 0.02, 0.02), rough=0.5),
    }


def build_fuselage(M, kc, kb, rows):
    z0, z1 = FUSE[0][0], FUSE[-1][0]
    zs = [z0 + (z1 - z0) * (1 - math.cos(j / rows * math.pi)) / 2 for j in range(rows + 1)]
    n = rows // 2
    zs += [CANOPY[0] + (CANOPY[1] - CANOPY[0]) * (1 - math.cos(k / n * math.pi)) / 2 for k in range(n + 1)]
    zs = sorted(set(round(z, 5) for z in zs))
    zs = [z for k, z in enumerate(zs) if k == 0 or z - zs[k - 1] > 0.003]
    mats = [M['green'], M['grey'], M['glass'], M['frame'], M['black']]
    split = 1.92                         # 上面濃緑と下面灰の境目（真上からの角度）

    def rule(z, phi, kind):
        if kind == 'glass':
            return 2
        if kind == 'frame':
            return 3
        if kind == 'cap':
            return 4
        return 0 if phi < split else 1
    return C.canopy_fuselage('fuselage', fuse_point, zs, canopy_limit, kc, kb, mats, rule, lines=(split,))


def _upper_lower(base, lower, xs_le):
    """主翼・尾翼の面を上面（濃緑）と下面（灰）に塗り分ける face_mat。c は Blender 座標（c.z がシムの上）。"""
    def f(j, i, c):
        return base if c.z >= xs_le(abs(c.x)) else lower
    return f


def wing_stations(side, x0, x1, n):
    st = []
    for k in range(n + 1):
        x = x0 + (x1 - x0) * k / n
        p = C.lerp_stations(WING, x)
        st.append({'le': V((side * x, dihedral(x), p['z'])), 'c': p['c'], 'th': p['th'], 'camber': 0.015, 'up': V((0, 1, 0))})
    return st


def build_wing(M, side, m, nspan):
    s = 'R' if side > 0 else 'L'
    mats = [M['green'], M['grey'], M['yellow']]
    fm = _upper_lower(0, 1, dihedral)
    a0, a1, hf = AIL
    (f0, f1), (f2, f3) = FLAPS

    def lf(name, x0, x1, n, **kw):
        return C.loft_airfoil(name, wing_stations(side, x0, x1, n), mats=mats, m=m, face_mat=fm, **kw)
    # 前縁の黄色い識別帯（内翼、垂直尾翼まで）は前縁だけ別の面として塗る：表面の焼き込みで描く
    parts = [lf(f'wing_root_{s}', WING[0]['x'], f0, 1),
             lf(f'wing_flap_in_{s}', f0, f1, 2, f1=FLAP_F),
             lf(f'wing_mid_{s}', f1, f2, 1),
             lf(f'wing_flap_out_{s}', f2, f3, 1, f1=FLAP_F),
             lf(f'wing_mid2_{s}', f3, a0, 1),
             lf(f'wing_outer_{s}', a0, a1, max(2, nspan // 2), f1=hf),
             lf(f'wing_tip_{s}', a1, WING[-1]['x'], 1)]
    for k, (x0, x1) in enumerate(FLAPS):
        st = wing_stations(side, x0 + 0.01, x1 - 0.01, 2)
        ha = st[0]['le'] + V((0, 0, FLAP_F * st[0]['c'])); hb = st[-1]['le'] + V((0, 0, FLAP_F * st[-1]['c']))
        fl = C.loft_airfoil(f'flap_{s}{k}', st, mats=mats, m=max(6, m // 2), f0=FLAP_F, face_mat=fm)
        a, b = (ha, hb) if side > 0 else (hb, ha)
        C.place_hinged(fl, (ha + hb) / 2, C.hinge_frame(a, b))
        fl['control'] = 'flap'
        parts.append(fl)
    st = wing_stations(side, a0 + 0.01, a1 - 0.01, max(2, nspan // 2))
    ha = st[0]['le'] + V((0, 0, hf * st[0]['c'])); hb = st[-1]['le'] + V((0, 0, hf * st[-1]['c']))
    ail = C.loft_airfoil(f'aileron_{s}', st, mats=mats, m=max(6, m // 2), f0=hf, face_mat=fm)
    a, b = (ha, hb) if side > 0 else (hb, ha)
    C.place_hinged(ail, (ha + hb) / 2, C.hinge_frame(a, b))
    ail['control'] = 'aileron'; ail['side'] = side
    parts.append(ail)
    for p in parts:
        C.set_auto_smooth(p, 40)
    return parts


def build_fins(M, side, m, detail):
    """主翼の中ほどの垂直尾翼（上は方向舵付き、下は小輪付き）。"""
    s = 'R' if side > 0 else 'L'
    x = side * FIN_X
    wl = C.lerp_stations(WING, FIN_X)
    y0 = dihedral(FIN_X)
    ux = V((1, 0, 0))
    z0 = wl['z'] + 0.05
    z0 = wl['z'] + 0.30
    up = [{'le': V((x, y0, z0)), 'c': 1.62, 'th': 0.09, 'up': ux},
          {'le': V((x, y0 + 0.62, z0 + 0.40)), 'c': 1.22, 'th': 0.09, 'up': ux},
          {'le': V((x, y0 + 1.25, z0 + 0.78)), 'c': 0.86, 'th': 0.09, 'up': ux}]
    hf = 0.66
    parts = [C.loft_airfoil(f'fin_{s}', up, mats=[M['green']], m=m, f1=hf)]
    ha = up[0]['le'] + V((0, 0.05, hf * up[0]['c'])); hb = up[-1]['le'] + V((0, 0, hf * up[-1]['c']))
    rs = [dict(up[0], le=up[0]['le'] + V((0, 0.05, 0))), up[1], up[2]]
    rud = C.loft_airfoil(f'rudder_{s}', rs, mats=[M['green']], m=max(6, m // 2), f0=hf)
    ya = (sim(*hb) - sim(*ha)).normalized(); xa = sim(1, 0, 0) - sim(0, 0, 0)
    za = xa.cross(ya).normalized(); xa = ya.cross(za).normalized()
    C.place_hinged(rud, ha, Matrix((xa, ya, za)).transposed().to_4x4())
    rud['control'] = 'rudder'
    parts.append(rud)
    # 下の垂直尾翼：翼の下へ約 1.1 m、下端に小輪（地面から 0.15 m。機首を約 4° 上げると接地し、プロペラ（約 5.5°）を守る）
    lo = [{'le': V((x, y0 - 0.02, z0 + 0.05)), 'c': 1.50, 'th': 0.09, 'up': ux},
          {'le': V((x, y0 - 1.10, z0 + 0.45)), 'c': 0.95, 'th': 0.09, 'up': ux}]
    parts.append(C.loft_airfoil(f'fin_low_{s}', lo, mats=[M['grey']], m=m))
    wz = z0 + 0.45 + 0.55
    wy = -GEAR_H + FIN_WHEEL_R + 0.15
    parts.append(C.tube(f'fin_strut_{s}', [V((x, y0 - 1.06, wz - 0.12)), V((x, wy + 0.04, wz))], 0.025, 8, M['metal']))
    parts += C.wheel(f'wheel_fin_{s}', V((x, wy, wz)), FIN_WHEEL_R, 0.05, M, 16 if detail else 8, 6)
    for p in parts:
        if p.type == 'MESH':
            C.set_auto_smooth(p, 40)
    return parts


def build_canard(M, m):
    """機首の先尾翼と昇降舵。機首上げ（s.elevator > 0）で後縁が下がるよう、ヒンジを右→左の向きに置く。"""
    mats = [M['green'], M['grey']]
    fm = _upper_lower(0, 1, lambda x: CANARD_Y)
    ef = CANARD_EF
    parts = []
    for side in (-1, 1):
        st = [{'le': V((side * c['x'], CANARD_Y, c['z'])), 'c': c['c'], 'th': c['th'], 'camber': 0.0} for c in CANARD]
        parts.append(C.loft_airfoil('canard_' + ('R' if side > 0 else 'L'), st, mats=mats, m=m, f1=ef, face_mat=fm))
    est = [{'le': V((-c['x'], CANARD_Y, c['z'])), 'c': c['c'], 'th': c['th']} for c in CANARD[::-1]]
    est += [{'le': V((0.0, CANARD_Y, CANARD[0]['z'] - 0.005)), 'c': CANARD[0]['c'], 'th': CANARD[0]['th']}]
    est += [{'le': V((c['x'], CANARD_Y, c['z'])), 'c': c['c'], 'th': c['th']} for c in CANARD]
    elev = C.loft_airfoil('elevator', est, mats=mats, m=max(6, m // 2), f0=ef, face_mat=fm)
    eh = V((0, CANARD_Y, CANARD[0]['z'] + ef * CANARD[0]['c']))
    C.place_hinged(elev, eh, C.hinge_frame(V((1, CANARD_Y, eh.z)), V((-1, CANARD_Y, eh.z))))
    elev['control'] = 'elevator'
    parts.append(elev)
    for p in parts:
        C.set_auto_smooth(p, 40)
    return parts


def gear_node(name, hinge, axis_dir, swing):
    """引き込み脚の付け根（原点＝ヒンジ、ローカル X＝ヒンジ軸 axis_dir）。swing：引き込むときのローカル X まわりの回転 [rad]
    （godot/scripts/aircraft_visual.gd の GEAR_SWING と同じ値）。"""
    g = bpy.data.objects.new(name, None)
    g.empty_display_type = 'PLAIN_AXES'; g.empty_display_size = 0.2
    g.matrix_world = Matrix.Translation(sim(*hinge)) @ C.hinge_frame(-axis_dir, axis_dir)
    g['control'] = 'gear'; g['swing'] = swing
    return g


def attach(children, g):
    """子の見た目の位置を変えずに g の下へ（まだシーンに入れていない物体でも使えるよう逆行列を直接入れる）。"""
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
        top = V((side * gx, dihedral(gx) - 0.05, gz))
        axle = V((side * gx, -GEAR_H + r, gz))
        # 内側へ倒して主翼の付け根へ引き込む（ヒンジは前後方向。右は -z、左は +z 向きの軸で正に回すと内側へ）
        g = gear_node(f'gear_main_{s}', top, V((0, 0, -side)), 1.55)
        leg = C.tube(f'gear_leg_{s}', [top, V((side * gx, (top.y + axle.y) / 2, gz)), axle + V((0, r * 0.2, 0))], 0.065 if detail else 0.07, seg, M['metal'])
        oleo = C.tube(f'gear_oleo_{s}', [top + V((0, -0.05, 0)), V((side * gx, top.y - 0.55, gz))], 0.09, seg, M['grey'])
        w = C.wheel(f'wheel_main_{s}', axle + V((side * 0.02, 0, 0)), r, wd, M, 28 if detail else 12, 10 if detail else 6)
        door = C.box(f'gear_door_{s}', 0.02, 1.00, 0.55, M['grey'], bevel=0.005 if detail else 0.0)
        door.location = sim(side * (gx + 0.11), top.y - 0.55, gz)
        attach([leg, oleo, door, w[0]], g)
        parts += [g, leg, oleo, door] + w
    z, r, wd = GEAR_NOSE
    top = V((0, -0.42, z))
    axle = V((0, -GEAR_H + r, z + 0.10))
    g = gear_node('gear_nose', top, V((1, 0, 0)), -1.62)       # 後ろへ振り上げて胴体の下へ
    leg = C.tube('gear_leg_nose', [top, V((0, (top.y + axle.y) / 2, z + 0.05)), axle + V((0, r * 0.3, 0))], 0.055 if detail else 0.06, seg, M['metal'])
    oleo = C.tube('gear_oleo_nose', [top + V((0, -0.02, 0)), V((0, top.y - 0.55, z + 0.02))], 0.075, seg, M['grey'])
    fork = C.box('gear_fork_nose', 0.18, 0.06, 0.10, M['metal'], bevel=0.01 if detail else 0.0)
    fork.location = sim(0, axle.y + r * 0.35, axle.z)
    w = C.wheel('wheel_nose', axle, r, wd, M, 24 if detail else 10, 8 if detail else 6)
    attach([leg, oleo, fork, w[0]], g)
    parts += [g, leg, oleo, fork] + w
    return parts


def build_tail(M, detail):
    """胴体の後端：プロペラ（ノード prop、ローカル Z が回転軸）とスピナー、冷却空気の出口。"""
    parts = []
    rows = []
    zb = PROP_Z - 0.18
    for k in range(13):
        t = k / 12
        z = zb + 0.42 * t
        r = 0.235 * (1 - t ** 1.6) ** 0.55 + 0.004
        rows.append([sim(r * math.cos(a * math.pi / 12), r * math.sin(a * math.pi / 12), z) for a in range(24)])
    parts.append(C.grid_mesh('spinner', rows, mats=[M['spinner']], cap_ends=True))
    prop = bpy.data.objects.new('prop', None)
    prop.empty_display_type = 'CIRCLE'; prop.empty_display_size = PROP_R
    prop.location = sim(0, 0, PROP_Z)
    prop['control'] = 'prop'
    parts.append(prop)
    m = 14 if detail else 6
    for k in range(6):
        st = []
        for rr, c, tw in ((0.20, 0.20, 0.75), (0.55, 0.24, 0.50), (1.15, 0.20, 0.30), (PROP_R, 0.10, 0.20)):
            st.append({'le': V((rr, 0, -c * 0.4)), 'c': c, 'th': 0.10, 'camber': 0.03, 'up': V((0, math.cos(tw), -math.sin(tw))),
                       'cdir': V((0, math.sin(tw), math.cos(tw)))})
        blade = C.loft_airfoil(f'prop_blade_{k}', st, mats=[M['prop'], M['tip']], m=m,
                               face_mat=lambda j, i, c: 1 if math.hypot(c.x, c.z) > PROP_R - 0.12 else 0)
        blade.data.transform(Matrix.Rotation(k * 2 * math.pi / 6, 4, 'Y'))
        blade.parent = prop
        parts.append(blade)
    return parts


def build_details(M, detail):
    parts = []
    # 機首の 30 mm 機銃 4 門の銃身（見た目だけ）
    for gx, gy, z0 in ((-0.13, 0.10, -5.05), (0.13, 0.10, -5.05), (-0.17, -0.12, -4.95), (0.17, -0.12, -4.95)):
        parts.append(C.tube(f'gun_{len(parts)}', [V((gx, gy, z0 + 0.35)), V((gx * 0.75, gy * 0.8, z0 - 0.62))], 0.024, 10 if detail else 6, M['gun']))
    # 胴体側面の発動機の空気取り入れ口（操縦席の後ろ、主翼の付け根の上）
    for side in (-1, 1):
        s = 'R' if side > 0 else 'L'
        rx, yt, yb = fuse_at(0.30)
        it = C.box(f'intake_{s}', 0.10, 0.42, 1.30, M['dark'], bevel=0.03)
        it.location = sim(side * (rx - 0.02), -0.05, 0.55)
        parts.append(it)
        lip = C.box(f'intake_lip_{s}', 0.13, 0.46, 0.06, M['green'], bevel=0.02)
        lip.location = sim(side * (rx - 0.01), -0.05, -0.10)
        parts.append(lip)
    if detail:
        # 排気管（発動機の上側の 4 気筒は胴体上面の出口へ）
        for k, side in enumerate((-1, 1, -1, 1)):
            z = 1.35 + 0.28 * (k // 2)
            _, yt, _ = fuse_at(z)
            parts.append(C.tube(f'exhaust_{k}', [V((side * 0.22, yt - 0.03, z)), V((side * 0.26, yt + 0.01, z + 0.12))], 0.04, 10, M['black']))
        # 空中線の柱（操縦席の後ろ）
        _, yt, _ = fuse_at(0.55)
        parts.append(C.tube('antenna_mast', [V((0, yt - 0.02, 0.50)), V((0, yt + 0.42, 0.78))], 0.015, 6, M['antenna']))
        # ピトー管（右主翼の前縁）
        p = C.lerp_stations(WING, 4.6)
        parts.append(C.tube('pitot', [V((4.6, dihedral(4.6), p['z'] + 0.1)), V((4.6, dihedral(4.6), p['z'] - 0.45))], 0.008, 6, M['metal']))
    return parts


def part_of(ob):
    n = ob.name.split('.')[0].replace('_LOD1', '')
    if n.startswith('fuselage'):
        return 1
    if n.startswith('wing_'):
        return 2
    if n.startswith(('aileron', 'elevator', 'rudder', 'flap')):
        return 3
    if n.startswith(('fin', 'canard')):
        return 4
    if n.startswith(('intake', 'gear_door')):
        return 5
    if n.startswith(('spinner', 'blade', 'prop')):
        return 8
    return 6


def surface_features(S):
    ss = SF.smoothstep
    x, y, z, N = S.x, S.y, S.z, S.N
    ax = np.abs(x)
    fu, wing, ctrl, tail = S.where(1), S.where(2), S.where(3), S.where(4)
    up, down = N[:, 1] > 0.3, N[:, 1] < -0.3
    side = np.abs(N[:, 0]) > 0.5
    # 主翼前縁の黄色い識別帯（付け根から垂直尾翼の手前まで、上下とも前縁から翼弦の 12 %）
    zl = np.interp(ax, [w['x'] for w in WING], [w['z'] for w in WING])
    c = np.interp(ax, [w['x'] for w in WING], [w['c'] for w in WING])
    f = (z - zl) / np.maximum(c, 0.1)
    S.paint((0.78, 0.42, 0.02), (wing & (ax < FIN_X - 0.12) & (f < 0.12)) * 1.0)
    # 日の丸：主翼の上下（翼端寄り）と胴体の側面（発動機の横）。白縁は胴体だけ
    def disc(d, r, rw):
        return ss(r + 0.006, r - 0.006, d), ss(rw + 0.006, rw - 0.006, d)
    dw = np.hypot(ax - 4.10, f - 0.42) * 0 + np.hypot(ax - 4.10, z - (np.interp(4.10, [w['x'] for w in WING], [w['z'] for w in WING]) + 0.62))
    red, white = disc(dw, 0.42, 0.48)
    S.paint((0.50, 0.02, 0.02), (wing | ctrl) * red)
    df = np.hypot(z - 1.55, y - 0.02)
    red, white = disc(df, 0.36, 0.42)
    S.paint((0.90, 0.90, 0.88), fu * side * white * (1 - red))
    S.paint((0.50, 0.02, 0.02), fu * side * red)
    # パネルライン：胴体の輪切りの継ぎ目、発動機の点検口、翼の点検口
    for zz in (-3.9, -2.6, 0.95, 2.35):
        S.line(z - zz, mask=fu)
    S.line(np.abs(y - 0.30) - 0.0, mask=fu & side & (z > 0.95) & (z < 2.35))
    for hx in (1.30, 3.00, 4.60):
        hz = np.interp(hx, [w['x'] for w in WING], [w['z'] for w in WING]) + 0.40 * np.interp(hx, [w['x'] for w in WING], [w['c'] for w in WING])
        S.line(np.hypot(ax - hx, z - hz) - 0.08, mask=wing & down)
    # 排気のすす（胴体上面、排気管の後ろ）と、機銃口のすす
    soot = ss(2.6, 1.4, z) * ss(1.25, 1.45, z) * np.exp(-((ax - 0.24) / (0.10 + 0.06 * np.clip(z - 1.4, 0, 3))) ** 2)
    S.grime(soot * 0.8 * (fu & (N[:, 1] > -0.2)), color=(0.07, 0.065, 0.06), streak=(40.0, 40.0, 3.0), seed=71)
    S.grime(0.4 * (fu & (z < -4.6)), color=(0.10, 0.09, 0.08), seed=74)
    # 塗装の退色・剥げ（前縁と主翼の付け根の乗り降りする所）
    n = SF.fbm(S.P * 6.0, 4, 5)
    chip = (n > 0.72) * (wing & up & (ax < 1.3)) + (n > 0.80) * (fu & up & (z > -1.0) & (z < 0.3))
    S.paint((0.45, 0.46, 0.45), chip * 0.8, rough=0.35)
    S.gelcoat(1.5)


def build(detail=True):
    M = materials()
    col = C.collection('Shinden_' + ('LOD0' if detail else 'LOD1'))
    root = bpy.data.objects.new('Shinden' + ('' if detail else '_lod1'), None)
    root.empty_display_type = 'ARROWS'
    col.objects.link(root)
    kc, kb, rows, m, nspan = (12, 28, 90, 20, 12) if detail else (4, 12, 30, 8, 4)
    fuse = build_fuselage(M, kc, kb, rows)
    objs = [fuse]
    objs += C.cabin(fuse, [('pilot_1', (0.0, -0.06, -0.55), 'cloth', 'cap')], [((0, 0.24, -1.42), 0.62, 0.22)],
                    (CANOPY[0] - 0.3, CANOPY[1] + 0.3), detail)
    for side in (-1, 1):
        objs += build_wing(M, side, m, nspan)
        objs += build_fins(M, side, m, detail)
    objs += build_canard(M, m)
    objs += build_gear(M, detail)
    objs += build_tail(M, detail)
    objs += build_details(M, detail)
    for o in objs:
        if o.name not in col.objects:
            col.objects.link(o)
        if o.parent is None:
            o.parent = root
    for name, p in (('eye_left', V((0.0, 0.56, -0.66))), ('panel', V((0, 0.22, -1.40)))):
        e = bpy.data.objects.new(name, None); e.location = sim(*p); e.parent = root; col.objects.link(e)
    root['source'] = 'blender/aircraft/shinden.py'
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
        a.tex = tempfile.mkdtemp(prefix='shinden_tex_')
    C.reset_scene()
    r0, c0 = build(True)
    r1, c1 = build(False)
    for o in c1.objects:
        o.name = o.name.split('.')[0].replace('_lod1', '') + '_LOD1'
    if not a.no_bake:
        keep = SF.KEEP + C.CABIN_KEEP + ('antenna_black', 'prop_brown', 'prop_tip_yellow', 'spinner_brown', 'gun_metal', 'intake_dark', 'cowl_black')
        SF.bake([r0], 'shinden', a.tex, a.size, surface_features, part_of, keep=keep, hide=[c1], coat=0.0)
        SF.bake([r1], 'shinden_lod1', a.tex, a.size // 4, surface_features, part_of, keep=keep, normal=False, ao_samples=24, hide=[c0], coat=0.0)
    os.makedirs(a.out, exist_ok=True)
    C.export_glb(os.path.join(a.out, 'shinden.glb'), [r0])
    C.export_glb(os.path.join(a.out, 'shinden_lod1.glb'), [r1])
    print(f'[shinden] LOD0 {C.triangle_count([r0]):,} tris, LOD1 {C.triangle_count([r1]):,} tris')
    if a.blend:
        c1.hide_render = True; c1.hide_viewport = True
        bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(a.blend))
    if a.render:
        c1.hide_render = True
        for p in render_preview(a.render, r0, tuple(a.views.split(',')), samples=a.samples, ground_z=-GEAR_H):
            print('[shinden] render', p)


if __name__ == '__main__':
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
    main(argv)
    sys.stdout.flush()
    os._exit(0)      # bpy モジュールとして動かしたとき、終了処理で落ちることがあるため
