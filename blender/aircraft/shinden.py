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
# 胴体：z, 半幅, 上端, 下端（丸い機首、操縦席の後ろに発動機、背中は天蓋の後ろから尾部まで背びれ状に続く。
# 後端は太いまま終わり、スピナーとのすき間が冷却空気の出口）
FUSE = [
    (-5.55, 0.050, 0.045, -0.050),
    (-5.47, 0.150, 0.130, -0.150),
    (-5.25, 0.260, 0.215, -0.270),
    (-4.85, 0.350, 0.290, -0.375),
    (-4.30, 0.425, 0.345, -0.455),
    (-3.60, 0.490, 0.405, -0.535),
    (-2.80, 0.540, 0.470, -0.590),
    (-2.00, 0.575, 0.560, -0.620),
    (-1.20, 0.600, 0.790, -0.640),
    (-0.40, 0.630, 0.840, -0.650),
    (0.40, 0.655, 0.780, -0.650),
    (1.20, 0.655, 0.700, -0.630),
    (2.00, 0.615, 0.615, -0.580),
    (2.70, 0.530, 0.525, -0.505),
    (3.20, 0.440, 0.435, -0.425),
    (3.56, 0.365, 0.360, -0.355),
]
CANOPY = (-1.90, 0.15)
HOOPS = (-1.42, -0.92, -0.42)            # 天蓋の枠（風防の後ろの枠、引き戸の中ほど、引き戸の後ろの枠）
HOOP_HW = 0.022                          # 枠の幅の半分
WY = -0.42                               # 主翼の付け根の高さ（低翼）
DIHEDRAL = math.radians(2.5)
WING = [                                 # 前縁の後退角は約 23°（1/4 翼弦で約 20°）
    {'x': 0.55, 'z': 0.10, 'c': 2.60, 'th': 0.150},
    {'x': 2.25, 'z': 0.84, 'c': 2.04, 'th': 0.135},
    {'x': 5.25, 'z': 2.14, 'c': 1.07, 'th': 0.110},
    {'x': 5.557, 'z': 2.27, 'c': 0.97, 'th': 0.105},
]
AIL = (3.35, 5.25, 0.74)                 # 補助翼：内端・外端・ヒンジ位置（翼弦比）
FLAPS = ((0.70, 2.05), (2.45, 3.25))     # フラップ（垂直尾翼の内側と外側）
FLAP_F = 0.76
FIN_X = 2.25                             # 垂直尾翼の位置（翼幅方向）
FIN_F = 0.62                             # 垂直尾翼の前縁が主翼の翼弦のどこから始まるか（後ろへ大きくはみ出す）
FIN_C = 1.50                             # 垂直尾翼の付け根の翼弦
FIN_UP, FIN_DOWN = 1.15, 1.30            # 主翼から上・下への高さ
FIN_HF = 0.62                            # 方向舵のヒンジ（翼弦比）
CANARD = [
    {'x': 0.20, 'z': -5.06, 'c': 1.08, 'th': 0.11},
    {'x': 1.62, 'z': -4.70, 'c': 0.60, 'th': 0.09},
]
CANARD_TIP = 1.80
CANARD_Y = -0.08
CANARD_EF = 0.62                         # 先尾翼の昇降舵のヒンジ（翼弦比）
PROP_Z, PROP_R = 3.80, 1.70              # 6 翅 直径 3.40 m
SPINNER = (3.58, 4.11, 0.290)            # 前端・後端（全長 9.66 m の後端）・付け根の半径
GEAR_MAIN = (1.55, 0.62, 0.37, 0.19)     # x, 車軸の z, 車輪の半径, 幅
GEAR_MAIN_TOP_Z = 0.98                   # 主脚の付け根（脚は前へ傾いている）
GEAR_NOSE = (-2.62, 0.28, 0.14)          # z, 半径, 幅
FIN_WHEEL_R = 0.10
SCOOP = (-0.04, 2.70)                    # 胴体側面の空気取り入れ口のふくらみ（前端＝斜めの口、後ろへ細くなる）
GUNS = ((0.13, -4.45), (-0.13, -4.45), (0.25, -3.85), (-0.25, -3.85))   # 機首上面の機銃口（x, z）
EXH_Z = 3.20                             # 排気管の位置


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


def fuse_top_at(x, z):
    """胴体の上面の高さ（横位置 x で）。"""
    rx, yt, yb = fuse_at(z)
    yc = yb + 0.50 * (yt - yb)
    t = min(abs(x) / rx, 0.999)
    return yc + (yt - yc) * math.sqrt(1 - t * t)


def canopy_limit(z):
    """風防＋枠つきの天蓋（真上から左右への広がり [rad]）。後ろは背中のフェアリングへ低くつながる。"""
    zc, hl = (CANOPY[0] + CANOPY[1]) / 2, (CANOPY[1] - CANOPY[0]) / 2
    u = (z - zc) / hl
    if abs(u) >= 1:
        return 0.0
    p = 1.8 if u < 0 else 3.0
    return 1.05 * (1 - abs(u) ** p) ** (1 / p)


def materials():
    return {
        'green': C.principled('navy_green', (0.030, 0.058, 0.036), rough=0.62),
        'grey': C.principled('navy_grey', (0.40, 0.41, 0.37), rough=0.58),
        'yellow': C.principled('id_yellow', (0.78, 0.42, 0.02), rough=0.5),
        'black': C.principled('cowl_black', (0.015, 0.016, 0.018), rough=0.6),
        'glass': C.principled('canopy_glass', (0.02, 0.028, 0.034), rough=0.02, alpha=0.40),
        'frame': C.principled('canopy_frame', (0.030, 0.058, 0.036), rough=0.62),
        'tire': C.principled('tire_rubber', (0.018, 0.018, 0.02), rough=0.9),
        'metal': C.principled('steel', (0.62, 0.63, 0.64), rough=0.3, metal=1.0),
        'hub': C.principled('hub_metal', (0.30, 0.31, 0.30), rough=0.4, metal=0.6),
        'dark': C.principled('intake_dark', (0.012, 0.012, 0.014), rough=0.8),
        'prop': C.principled('prop_brown', (0.085, 0.040, 0.026), rough=0.42),
        'tip': C.principled('prop_tip_yellow', (0.75, 0.50, 0.03), rough=0.40),
        'spinner': C.principled('spinner_brown', (0.085, 0.040, 0.026), rough=0.38),
        'gun': C.principled('gun_metal', (0.06, 0.06, 0.065), rough=0.35, metal=0.8),
        'antenna': C.principled('antenna_black', (0.02, 0.02, 0.02), rough=0.5),
        'leg': C.principled('gear_leg_black', (0.020, 0.021, 0.022), rough=0.45, metal=0.3),
        'exhaust': C.principled('exhaust_steel', (0.16, 0.10, 0.07), rough=0.6, metal=0.8),
    }


def build_fuselage(M, kc, kb, rows):
    z0, z1 = FUSE[0][0], FUSE[-1][0]
    zs = [z0 + (z1 - z0) * (1 - math.cos(j / rows * math.pi)) / 2 for j in range(rows + 1)]
    n = rows // 2
    zs += [CANOPY[0] + (CANOPY[1] - CANOPY[0]) * (1 - math.cos(k / n * math.pi)) / 2 for k in range(n + 1)]
    framed = kc >= 8                     # 枠は詳細モデル（と内装の元の胴体）だけ。LOD1 はガラス 1 枚
    if framed:
        near = [h + d for h in HOOPS for d in (-HOOP_HW, HOOP_HW)]
        zs = [z for z in zs if all(abs(z - q) > 0.012 for q in near)] + near
    zs = sorted(set(round(z, 5) for z in zs))
    zs = [z for k, z in enumerate(zs) if k == 0 or z - zs[k - 1] > 0.003]
    mats = [M['green'], M['grey'], M['glass'], M['frame'], M['black']]
    split = 2.20                         # 上面濃緑と下面灰の境目（真上からの角度。灰色は腹だけ）

    def rule(z, phi, kind):
        if kind == 'glass':
            if framed:
                if any(abs(z - h) < HOOP_HW for h in HOOPS):
                    return 3
                glass = max(canopy_limit(z) - 0.07, 1e-3)
                k = int(phi / glass * kc)
                if z < HOOPS[0]:
                    pass                         # 風防は 1 枚（柱を入れると操縦席からの前方視界の真ん中で交わる）
                elif z < HOOPS[2]:
                    if k == kc // 2:             # 引き戸：側面の中ほどの桟
                        return 3
                elif k == 0:                     # 後ろの固定部：てっぺんの桟
                    return 3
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


def wing_station(side, x):
    p = C.lerp_stations(WING, x)
    return {'le': V((side * x, dihedral(x), p['z'])), 'c': p['c'], 'th': p['th'], 'camber': 0.015, 'up': V((0, 1, 0))}


def wing_stations(side, x0, x1, n):
    return [wing_station(side, x0 + (x1 - x0) * k / n) for k in range(n + 1)]


def round_tip(make, x0, x1, n, keep=0.50):
    """翼端を丸める：x0 から x1 へ向けて翼弦を楕円状に縮める（make(x) が断面を返す。keep＝縮める中心の翼弦比）。"""
    st = []
    for k in range(n + 1):
        u = math.sin(k / n * math.pi / 2)
        s = make(x0 + (x1 - x0) * u)
        f = max(math.sqrt(max(1 - u * u, 0.0)), 0.10)
        c = s['c'] * f
        s['le'] = s['le'] + s.get('cdir', V((0, 0, 1))) * ((s['c'] - c) * keep)
        s['c'] = c
        st.append(s)
    return st


def build_wing(M, side, m, nspan):
    s = 'R' if side > 0 else 'L'
    mats = [M['green'], M['grey'], M['yellow']]
    fm = _upper_lower(0, 1, dihedral)
    a0, a1, hf = AIL
    (f0, f1), (f2, f3) = FLAPS

    def lf(name, x0, x1, n, **kw):
        return C.loft_airfoil(name, wing_stations(side, x0, x1, n), mats=mats, m=m, face_mat=fm, **kw)
    # 前縁の黄色い識別帯は表面の焼き込みで描く
    parts = [lf(f'wing_root_{s}', WING[0]['x'], f0, 1),
             lf(f'wing_flap_in_{s}', f0, f1, 2, f1=FLAP_F),
             lf(f'wing_mid_{s}', f1, f2, 1),
             lf(f'wing_flap_out_{s}', f2, f3, 1, f1=FLAP_F),
             lf(f'wing_mid2_{s}', f3, a0, 1),
             lf(f'wing_outer_{s}', a0, a1, max(2, nspan // 2), f1=hf),
             C.loft_airfoil(f'wing_tip_{s}', round_tip(lambda x: wing_station(side, x), a1, WING[-1]['x'], 7 if nspan > 6 else 2),
                            mats=mats, m=m, face_mat=fm)]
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


def fin_base():
    """垂直尾翼の付け根：(主翼の高さ, 前縁の z)。主翼の後ろ寄りから始まり、後縁より後ろへ大きくはみ出す。"""
    wl = C.lerp_stations(WING, FIN_X)
    return dihedral(FIN_X), wl['z'] + FIN_F * wl['c']


def build_fins(M, side, m, detail):
    """主翼の中ほどの垂直尾翼。主翼をはさんで上（方向舵付き、後退した前縁と丸い頂部）と下（先細り、下端に小輪）。"""
    s = 'R' if side > 0 else 'L'
    x = side * FIN_X
    y0, z0 = fin_base()
    ux = V((1, 0, 0))

    def up_st(h):
        return {'le': V((x, y0 + h, z0 + 0.95 * h)), 'c': FIN_C - 0.80 * h, 'th': 0.085, 'up': ux}

    def lo_st(h):
        return {'le': V((x, y0 - h, z0 + 0.06 + 0.50 * h)), 'c': FIN_C - 0.06 - 0.64 * h, 'th': 0.085, 'up': ux}
    n = 4 if detail else 2
    hs = [FIN_UP * k / n for k in range(n + 1)]
    up = [up_st(h) for h in hs]
    hf = FIN_HF
    parts = [C.loft_airfoil(f'fin_{s}', up, mats=[M['green']], m=m, f1=hf, cap=False)]
    # 丸い頂部（方向舵の上）
    cap = round_tip(lambda h: up_st(h), FIN_UP, FIN_UP + 0.13, 4 if detail else 2, keep=0.55)
    parts.append(C.loft_airfoil(f'fin_cap_{s}', cap, mats=[M['green']], m=m))
    rs = [up_st(h) for h in [0.06] + hs[1:]]
    ha = rs[0]['le'] + V((0, 0, hf * rs[0]['c'])); hb = rs[-1]['le'] + V((0, 0, hf * rs[-1]['c']))
    rud = C.loft_airfoil(f'rudder_{s}', rs, mats=[M['green']], m=max(6, m // 2), f0=hf)
    ya = (sim(*hb) - sim(*ha)).normalized(); xa = sim(1, 0, 0) - sim(0, 0, 0)
    za = xa.cross(ya).normalized(); xa = ya.cross(za).normalized()
    C.place_hinged(rud, ha, Matrix((xa, ya, za)).transposed().to_4x4())
    rud['control'] = 'rudder'
    parts.append(rud)
    # 下の垂直尾翼：下端に小輪（地面から 0.15 m。機首を約 4° 上げると接地し、プロペラを守る）
    lo = [lo_st(FIN_DOWN * k / n) for k in range(n + 1)]
    parts.append(C.loft_airfoil(f'fin_low_{s}', lo, mats=[M['green']], m=m))
    wy = -GEAR_H + FIN_WHEEL_R + 0.15
    wz = lo[-1]['le'].z + 0.50 * lo[-1]['c']
    parts.append(C.tube(f'fin_strut_{s}', [V((x, y0 - FIN_DOWN + 0.10, wz)), V((x, wy, wz))], 0.028, 8, M['leg']))
    parts += C.wheel(f'wheel_fin_{s}', V((x, wy, wz)), FIN_WHEEL_R, 0.05, M, 16 if detail else 8, 6)
    for p in parts:
        if p.type == 'MESH':
            C.set_auto_smooth(p, 40)
    return parts


def canard_station(side, x):
    c = C.lerp_stations(CANARD, min(x, CANARD[-1]['x']))
    k = (CANARD[1]['z'] - CANARD[0]['z']) / (CANARD[1]['x'] - CANARD[0]['x'])
    return {'le': V((side * x, CANARD_Y, CANARD[0]['z'] + k * (x - CANARD[0]['x']))), 'c': c['c'], 'th': c['th'], 'camber': 0.0}


def build_canard(M, m):
    """機首の先尾翼と昇降舵。機首上げ（s.elevator > 0）で後縁が下がるよう、ヒンジを右→左の向きに置く。"""
    mats = [M['green'], M['grey']]
    fm = _upper_lower(0, 1, lambda x: CANARD_Y)
    ef = CANARD_EF
    xt = CANARD[-1]['x']
    parts = []
    for side in (-1, 1):
        s = 'R' if side > 0 else 'L'
        st = [canard_station(side, c['x']) for c in CANARD]
        parts.append(C.loft_airfoil('canard_' + s, st, mats=mats, m=m, f1=ef, face_mat=fm, cap=False))
        tip = round_tip(lambda x: canard_station(side, x), xt, CANARD_TIP, 7 if m > 10 else 2, keep=0.45)
        parts.append(C.loft_airfoil('canard_tip_' + s, tip, mats=mats, m=m, face_mat=fm))
    est = [canard_station(-1, c['x'] - (0.01 if c is CANARD[-1] else 0)) for c in CANARD[::-1]]
    mid = canard_station(1, 0.0); mid['le'] = V((0.0, CANARD_Y, CANARD[0]['z'] - 0.005)); mid['c'] = CANARD[0]['c']
    est += [mid]
    est += [canard_station(1, c['x'] - (0.01 if c is CANARD[-1] else 0)) for c in CANARD]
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


def plate(name, a, b, widths, normal, thick, mat, n=6):
    """a→b に沿った薄い板（脚カバー）。widths(s)→幅（板の面内で a→b と直交する向き）、normal＝板の面の法線。"""
    t = (b - a).normalized()
    w = t.cross(normal).normalized()
    rows = []
    for k in range(n + 1):
        s = k / n
        c = a + (b - a) * s
        hw = widths(s) / 2
        rows.append([sim(*(c + w * hw + normal * thick / 2)), sim(*(c - w * hw + normal * thick / 2)),
                     sim(*(c - w * hw - normal * thick / 2)), sim(*(c + w * hw - normal * thick / 2))])
    return C.grid_mesh(name, rows, closed_u=True, cap_ends=True, mats=[mat], smooth=False)


def build_gear(M, detail):
    parts = []
    gx, gz, r, wd = GEAR_MAIN
    seg = 12 if detail else 6
    for side in (-1, 1):
        s = 'R' if side > 0 else 'L'
        top = V((side * gx, dihedral(gx) - 0.06, GEAR_MAIN_TOP_Z))
        foot = V((side * gx, -GEAR_H + r, gz))                    # 脚の下端（車軸の高さ）
        axle = foot + V((-side * 0.17, 0, 0))                     # 車輪は脚の内側
        # 内側へ倒して主翼の付け根へ引き込む（ヒンジは前後方向。右は -z、左は +z 向きの軸で正に回すと内側へ）
        g = gear_node(f'gear_main_{s}', top, V((0, 0, -side)), 1.55)
        mid = top + (foot - top) * 0.58
        ch = [C.tube(f'gear_leg_{s}', [top, mid], 0.062 if detail else 0.065, seg, M['leg']),
              C.tube(f'gear_oleo_{s}', [top + (foot - top) * 0.50, foot], 0.040 if detail else 0.045, seg, M['metal'])]
        w = C.wheel(f'wheel_main_{s}', axle, r, wd, dict(M, metal=M['hub']), 32 if detail else 12, 12 if detail else 6, hub_r=0.50)
        if detail:
            ch.append(C.tube(f'gear_collar_{s}', [mid + V((0, 0.05, 0)), mid - V((0, 0.03, 0))], 0.075, seg, M['leg']))
            ch.append(C.tube(f'gear_axle_{s}', [foot + V((side * 0.05, 0, 0)), axle], 0.035, 10, M['metal']))
            # トルクリンク（脚の後ろの「く」の字）
            k1, k2 = top + (foot - top) * 0.52, top + (foot - top) * 0.92
            knee = (k1 + k2) / 2 + V((0, 0, 0.17))
            ch.append(C.tube(f'gear_link_{s}', [k1 + V((0, 0, 0.05)), knee, k2 + V((0, 0, 0.04))], 0.016, 6, M['leg']))
            cap = C.cylinder(f'wheel_main_{s}_cap', r * 0.16, wd * 1.02, 12, M['leg'], axis='x')
            cap.parent = w[0]
            parts.append(cap)
        # 脚カバー：脚の外側の長い板（上は翼の下面、下は車輪の上半分まで覆う）
        out = V((side, 0, 0))
        door = plate(f'gear_door_{s}', top + out * 0.10 + V((0, -0.02, 0)), foot + out * 0.10 + V((0, 0.10, 0)),
                     lambda q: 0.34 + 0.34 * SF_smooth(0.45, 1.0, q), out, 0.014, M['grey'], 8 if detail else 3)
        attach(ch + [door, w[0]], g)
        parts += [g, door] + ch + w
    z, r, wd = GEAR_NOSE
    top = V((0, -0.44, z + 0.14))
    foot = V((0, -GEAR_H + r, z))
    g = gear_node('gear_nose', top, V((1, 0, 0)), -1.62)       # 後ろへ振り上げて胴体の下へ
    mid = top + (foot - top) * 0.55
    fk = foot + V((0.10, r * 0.95, 0))
    ch = [C.tube('gear_leg_nose', [top, mid], 0.050 if detail else 0.055, seg, M['leg']),
          C.tube('gear_oleo_nose', [top + (foot - top) * 0.48, top + (foot - top) * 0.80], 0.034 if detail else 0.04, seg, M['metal']),
          C.tube('gear_fork_nose', [top + (foot - top) * 0.78, fk, foot + V((0.10, 0, 0))], 0.030, 8 if detail else 6, M['leg'])]
    w = C.wheel('wheel_nose', foot, r, wd, dict(M, metal=M['hub']), 28 if detail else 10, 10 if detail else 6, hub_r=0.50)
    if detail:
        ch.append(C.tube('gear_axle_nose', [foot + V((0.11, 0, 0)), foot - V((0.02, 0, 0))], 0.026, 8, M['metal']))
        k1, k2 = top + (foot - top) * 0.50, top + (foot - top) * 0.78
        ch.append(C.tube('gear_link_nose', [k1 + V((0, 0, 0.04)), (k1 + k2) / 2 + V((0, 0, 0.14)), k2 + V((0, 0, 0.03))], 0.014, 6, M['leg']))
        # 前の脚カバー（脚の前に付く細長い板）
        ch.append(plate('gear_door_nose', top + V((0, -0.03, -0.08)), top + (foot - top) * 0.62 + V((0, 0, -0.08)),
                        lambda q: 0.24 - 0.06 * q, V((0, 0, -1)), 0.012, M['grey'], 3))
    attach(ch + [w[0]], g)
    parts += [g] + ch + w
    return parts


def SF_smooth(e0, e1, x):
    t = min(max((x - e0) / (e1 - e0), 0.0), 1.0)
    return t * t * (3 - 2 * t)


BLADE = (  # 半径, 翼弦, 厚さ比, 羽根角（回転面からの角度 [度]）：付け根は立ち、先端ほど寝る幅広の羽根
    (0.18, 0.13, 0.60, 68), (0.34, 0.16, 0.36, 62), (0.52, 0.24, 0.17, 52), (0.80, 0.30, 0.11, 42),
    (1.10, 0.31, 0.085, 34), (1.34, 0.28, 0.07, 29), (1.44, 0.26, 0.065, 27.5), (1.50, 0.245, 0.062, 26.5),
    (1.56, 0.225, 0.06, 25.5), (1.62, 0.19, 0.06, 24.5), (1.67, 0.13, 0.06, 24), (PROP_R, 0.05, 0.06, 23.5))
STRIPES = ((1.44, 1.50), (1.56, 1.62))   # 先端近くの黄色い 2 本線（半径の範囲）


def build_tail(M, detail):
    """胴体の後端：プロペラ（ノード prop、ローカル Z が回転軸）とスピナー、冷却空気の出口、排気管。"""
    parts = []
    z0, z1, r0 = SPINNER
    n, seg = (16, 32) if detail else (6, 12)
    rows = []
    for k in range(n + 1):
        t = k / n
        r = r0 * (1 - t ** 1.9) ** 0.62 + 0.003
        rows.append([sim(r * math.cos(a * 2 * math.pi / seg), r * math.sin(a * 2 * math.pi / seg), z0 + (z1 - z0) * t) for a in range(seg)])
    parts.append(C.grid_mesh('spinner', rows, mats=[M['spinner']], cap_ends=True))
    # 冷却空気の出口（胴体の後端とスピナーの間の暗い環）
    _, yt, yb = fuse_at(FUSE[-1][0])
    ring = C.cylinder('cooling_exit', 0.34, 0.05, seg, M['dark'], axis='z')
    ring.location = sim(0, (yt + yb) / 2, FUSE[-1][0] + 0.005)
    parts.append(ring)
    prop = bpy.data.objects.new('prop', None)
    prop.empty_display_type = 'CIRCLE'; prop.empty_display_size = PROP_R
    prop.location = sim(0, 0, PROP_Z)
    prop['control'] = 'prop'
    parts.append(prop)
    m = 14 if detail else 6
    sts = BLADE if detail else BLADE[::2] + (BLADE[-1],)
    for k in range(6):
        st = []
        for rr, c, th, deg in sts:
            b = math.radians(deg)
            cd = V((0, math.cos(b), math.sin(b)))             # 翼弦の向き（回転面から b だけ軸方向へ）
            st.append({'le': V((rr, 0, 0)) - cd * (c * 0.42), 'c': c, 'th': th, 'camber': 0.025,
                       'up': V((0, -math.sin(b), math.cos(b))), 'cdir': cd})
        blade = C.loft_airfoil(f'prop_blade_{k}', st, mats=[M['prop'], M['tip']], m=m,
                               face_mat=lambda j, i, c: 1 if any(a < math.hypot(c.x, c.z) < b for a, b in STRIPES) else 0)
        blade.data.transform(Matrix.Rotation(k * 2 * math.pi / 6, 4, 'Y'))
        blade.parent = prop
        C.set_auto_smooth(blade, 40)
        parts.append(blade)
    # 排気管：後部胴体のまわりに短い管（片側 4 本）
    if detail:
        for k, a in enumerate((0.95, 0.45, -0.45, -0.95)):
            for side in (-1, 1):
                p = fuse_point(EXH_Z, a); q = fuse_point(EXH_Z + 0.20, a)
                p.x *= side; q.x *= side
                nrm = V((p.x, p.y, 0)).normalized()
                parts.append(C.tube(f'exhaust_{k}_{"R" if side > 0 else "L"}', [p - nrm * 0.03, q + nrm * 0.035, q + nrm * 0.04 + V((0, 0, 0.10))],
                                    0.034, 8, M['exhaust']))
    return parts


def build_scoop(M, side, detail):
    """胴体側面の発動機の空気取り入れ口：操縦席のすぐ後ろに斜めの口が開き、後ろへ細くなる長いふくらみ。"""
    s = 'R' if side > 0 else 'L'
    z0, z1 = SCOOP
    n, m = (26, 12) if detail else (8, 5)
    a_hi, a_lo = 0.52, -0.10             # ふくらみの上端・下端（断面の角度。0＝真横）

    def pt(z, t, k=1.0):
        u = min(max((z - z0) / (z1 - z0), 0.0), 1.0)
        zz = z + 0.34 * t * (1 - u) ** 3                          # 口は斜め（上の縁が前、下の縁が後ろ）
        p = fuse_point(zz, a_hi + (a_lo - a_hi) * t)
        out = 0.175 * (1 - u ** 2.0) ** 0.8 * math.sin(math.pi * t) ** 0.55 * k
        return sim(side * (p.x * 0.975 + out), p.y, zz)
    rows = [[pt(z0 + 0.16, j / m, 0.70) for j in range(m + 1)],     # 口の奥（暗い）
            [pt(z0 + 0.012, j / m, 0.86) for j in range(m + 1)],    # 縁の内側
            [pt(z0, j / m, 0.94) for j in range(m + 1)]]            # 縁
    rows += [[pt(z0 + (z1 - z0) * ((k / n) ** 1.3) + (0.03 if k == 1 else 0), j / m) for j in range(m + 1)] for k in range(1, n + 1)]
    zc = z0 + 0.6

    def fm(j, i, c):
        if j < 0:
            return 1 if -c.y < zc else 0
        return 1 if j == 0 else 0
    ob = C.grid_mesh(f'intake_scoop_{s}', rows, closed_u=False, cap_ends=True, mats=[M['green'], M['dark']], face_mat=fm)
    C.set_auto_smooth(ob, 50)
    return [ob]


def build_details(M, detail):
    parts = []
    for side in (-1, 1):
        parts += build_scoop(M, side, detail)
    if detail:
        # 機首上面の 30 mm 機銃 4 門の銃口（溝の中に銃身の先がのぞく。見た目だけ）
        for k, (gx, gz) in enumerate(GUNS):
            ya, yb_ = fuse_top_at(gx, gz + 0.16), fuse_top_at(gx, gz - 0.10)
            parts.append(C.tube(f'gun_{k}', [V((gx, ya - 0.030, gz + 0.16)), V((gx, yb_ - 0.012, gz - 0.10))], 0.021, 10, M['gun']))
        # 空中線の柱（操縦席の後ろ）
        _, yt, _ = fuse_at(0.55)
        parts.append(C.tube('antenna_mast', [V((0, yt - 0.02, 0.50)), V((0, yt + 0.42, 0.78))], 0.015, 6, M['antenna']))
        # ピトー管（左主翼の前縁）
        px = -4.75
        p = C.lerp_stations(WING, abs(px))
        parts.append(C.tube('pitot', [V((px, dihedral(abs(px)), p['z'] + 0.1)), V((px, dihedral(abs(px)), p['z'] - 0.45))], 0.008, 6, M['metal']))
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
    if n.startswith(('intake', 'gear_door')):       # 空気取り入れ口のふくらみ・脚カバー
        return 5
    if n.startswith(('spinner', 'blade', 'prop')):
        return 8
    return 6


def _rivets(S, d, along, mask, pitch=0.048, off=0.014, r=0.0065):
    """線の両側に並ぶ沈頭鋲の列（d＝線からの距離、along＝線に沿った距離）。"""
    fu = (along / pitch - np.round(along / pitch)) * pitch
    w = SF.smoothstep(r, r * 0.35, np.hypot(fu, np.abs(d) - off)) * mask
    S.height = S.height - 0.00030 * w
    S.base = S.base * (1 - 0.20 * w[:, None])
    S.rough = S.rough * (1 - 0.25 * w) + 0.38 * 0.25 * w


def surface_features(S):
    ss = SF.smoothstep
    x, y, z, N, P = S.x, S.y, S.z, S.N, S.P
    ax = np.abs(x)
    fu, wing, ctrl, tail, misc = S.where(1), S.where(2), S.where(3), S.where(4), S.where(5)
    up, down = N[:, 1] > 0.3, N[:, 1] < -0.3
    side = np.abs(N[:, 0]) > 0.5
    wx = [w['x'] for w in WING]
    zl = np.interp(ax, wx, [w['z'] for w in WING])
    c = np.interp(ax, wx, [w['c'] for w in WING])
    f = (z - zl) / np.maximum(c, 0.1)                 # 主翼の翼弦比
    fz = [q[0] for q in FUSE]
    yc = np.interp(z, fz, [(q[2] + q[3]) / 2 for q in FUSE])
    rr = np.hypot(ax, y - yc)
    ang = np.arctan2(y - yc, ax)                      # 胴体断面の角度（0＝真横、+ が上）
    green = S.base[:, 1] > S.base[:, 0] * 1.25        # 濃緑の面（灰色の下面でない）
    canard = tail & (z < -3.0)
    fin = tail & (z > 0.0)
    rudder = ctrl & (z > 2.4) & (ax > FIN_X - 0.2) & (ax < FIN_X + 0.2) & side
    elev = ctrl & (z < -3.0)
    ail = ctrl & (ax > AIL[0] - 0.05) & ~rudder
    flap = ctrl & ~rudder & ~elev & ~ail
    fabric = rudder | elev | ail                      # 羽布張りの舵面
    lift = wing | flap | ail                          # 主翼の面（舵面を含む）

    # ---- 塗装の色むら：上面は日に焼けて所々白っぽく、面ごとにわずかに色が違う
    n1 = SF.fbm(P * 0.9, 4, 21)
    n2 = SF.fbm(P * np.array([5.0, 5.0, 1.6]), 4, 23)
    fade = np.clip((n1 - 0.38) * 2.2, 0, 1) * (0.25 + 0.75 * np.clip(N[:, 1], 0, 1))
    S.paint((0.070, 0.105, 0.070), green * fade * 0.42, rough=0.72)
    S.base = S.base * (0.90 + 0.22 * n2)[:, None]
    panel_id = np.floor((z + 6.0) / 0.45) + 7 * np.floor((ang + 4) / 0.7)
    tone = SF.hash3(panel_id, np.zeros_like(panel_id), np.zeros_like(panel_id), 5)
    S.base = np.where(fu[:, None], S.base * (0.94 + 0.12 * tone)[:, None], S.base)

    # ---- 主翼前縁の黄色い識別帯（付け根から内翼の中ほどまで、前縁から翼弦の 10 %）
    S.paint((0.66, 0.36, 0.02), (wing & (ax < 2.95) & (f < 0.10)) * 1.0)
    # ---- 日の丸：主翼の上下と胴体の側面（操縦席の下）
    hx = 3.95
    hz = np.interp(hx, wx, [w['z'] for w in WING]) + 0.50 * np.interp(hx, wx, [w['c'] for w in WING])
    red = (0.25, 0.022, 0.020)
    S.paint(red, lift * ss(0.506, 0.494, np.hypot(ax - hx, z - hz)) * (0.92 + 0.08 * n2))
    S.paint(red, fu * side * ss(0.416, 0.404, np.hypot(z + 1.34, y - 0.02)) * (0.92 + 0.08 * n2))
    # ---- 「ノルナ」の赤枠（内側のフラップの上面。文字は入れない）
    bx0, bx1, bf0, bf1 = FLAPS[0][0] + 0.10, FLAPS[0][1] - 0.10, FLAP_F + 0.035, 0.955
    inside = (ax > bx0) & (ax < bx1) & (f > bf0) & (f < bf1)
    edge = np.minimum(np.minimum(ax - bx0, bx1 - ax), np.minimum(f - bf0, bf1 - f) * c)
    S.paint((0.55, 0.04, 0.03), (flap & up & inside) * ss(0.016, 0.012, edge))

    # ---- 機銃口の溝（機首の上面、4 か所）
    for gx, gz in GUNS:
        e = np.hypot((x - gx) / 0.050, (z - gz + 0.03) / 0.21)
        k = ss(1.0, 0.80, e) * (fu & up)
        S.paint((0.012, 0.012, 0.014), k, rough=0.75, height=-0.006)
        S.grime(0.55 * (fu & up) * np.exp(-((x - gx) / 0.09) ** 2) * ss(-0.25, 0.0, z - gz) * ss(1.1, 0.15, z - gz), color=(0.05, 0.048, 0.045),
                streak=(50.0, 50.0, 4.0), seed=74)

    # ---- パネルライン（外板の継ぎ目）と鋲の列
    arc = ang * 0.62                                  # 断面まわりの長さ（近似）
    FR = (-5.05, -4.62, -4.18, -3.72, -3.26, -2.80, -2.34, -1.90, -1.42, -0.92, -0.42, 0.15, 0.56, 0.98, 1.42, 1.86, 2.30, 2.72, 3.12, 3.40)
    dz = np.full(len(z), 9.0)
    for zz in FR:
        dz = np.where(np.abs(z - zz) < np.abs(dz), z - zz, dz)
    S.line(dz, width=0.0045, mask=fu, dark=0.40, depth=0.0008)
    _rivets(S, dz, arc, fu)
    for a0 in (0.62, 0.05, -0.55, -1.15):             # 縦通材の線（左右とも）
        d = (ang - a0) * np.maximum(rr, 0.1)
        S.line(d, width=0.0045, mask=fu & (z > -5.2), dark=0.45, depth=0.0007)
        _rivets(S, d, z, fu & (z > -5.2))
    # 発動機の点検パネル（外せるカウル）：留め具の列
    cowl = fu & (z > 0.98) & (z < 2.72)
    for a0 in (0.33, -0.25):
        d = (ang - a0) * np.maximum(rr, 0.1)
        S.line(d, width=0.0045, mask=cowl, dark=0.40, depth=0.0008)
    fa = (z / 0.19 - np.round(z / 0.19)) * 0.19
    for a0 in (0.62, 0.33, 0.05, -0.25):
        d = (ang - a0) * np.maximum(rr, 0.1)
        w = ss(0.013, 0.008, np.hypot(fa, d - 0.022)) * cowl
        S.screws(w)
        S.paint((0.36, 0.37, 0.36), w * 0.55, rough=0.35, metal=0.8)
    # 主翼：桁（翼弦比が一定の線）と小骨（翼幅方向に等間隔）
    for f0 in (0.10, 0.30, 0.52, FLAP_F - 0.035):
        d = (f - f0) * c
        S.line(d, width=0.0045, mask=wing, dark=0.42, depth=0.0008)
        _rivets(S, d, ax, wing)
    dr = (ax - 0.70) / 0.42
    dr = (dr - np.round(dr)) * 0.42
    S.line(dr, width=0.0040, mask=(wing | flap) & (ax > 0.6), dark=0.50, depth=0.0006)
    _rivets(S, dr, z, (wing | flap) & (ax > 0.6), pitch=0.055)
    for hx2 in (1.20, 3.05, 4.55):                    # 下面の点検口
        hz2 = np.interp(hx2, wx, [w['z'] for w in WING]) + 0.40 * np.interp(hx2, wx, [w['c'] for w in WING])
        S.line(np.hypot(ax - hx2, z - hz2) - 0.085, width=0.004, mask=wing & down)
    # 先尾翼と垂直尾翼
    dcn = (ax - 0.45) / 0.30
    dcn = (dcn - np.round(dcn)) * 0.30
    S.line(dcn, width=0.004, mask=canard, dark=0.50)
    _rivets(S, dcn, z, canard, pitch=0.055)
    dfn = (y + 0.05) / 0.31
    dfn = (dfn - np.round(dfn)) * 0.31
    S.line(dfn, width=0.004, mask=fin, dark=0.50)
    _rivets(S, dfn, z, fin, pitch=0.055)
    # 羽布張りの舵面：小骨のテープがわずかに盛り上がり、布目でつやが無い
    for m_, coord, pitch in ((ail, ax, 0.155), (elev, ax, 0.14), (rudder, y, 0.15)):
        d = coord / pitch
        d = (d - np.round(d)) * pitch
        k = ss(0.016, 0.006, np.abs(d)) * m_
        S.height = S.height + 0.0006 * k
        S.base = S.base * (1 + 0.10 * k)[:, None]
    S.base = np.where(fabric[:, None], S.base * 1.10 + 0.004, S.base)
    S.rough = np.where(fabric, np.minimum(S.rough + 0.14, 1.0), S.rough)

    # ---- 塗装の剥げ（下地のジュラルミンが出る）：前縁・乗り降りする翼の付け根・操縦席の縁・カウルの継ぎ目・機首
    n3 = SF.fbm(P * 16.0, 3, 51) * 0.65 + SF.fbm(P * 55.0, 2, 57) * 0.35
    le = np.clip(-N[:, 2], 0, 1)
    want = (0.115 * ss(0.70, 0.98, le) * (lift | canard | fin)
            + 0.105 * (wing & up & (ax < 1.15) & (f > 0.30) & (f < 0.74)) * ss(1.15, 0.80, ax)
            + 0.085 * (fu & (z > CANOPY[0] + 0.3) & (z < CANOPY[1] - 0.3) & (ang > 0.62) & (ang < 0.85))
            + 0.075 * cowl * ss(0.025, 0.0, np.abs(dz))
            + 0.070 * (fu & (z < -5.35))
            + 0.040 * (misc & (z < SCOOP[0] + 0.12)))
    chip = ss(0.775 - want, 0.800 - want, n3) * green
    S.paint((0.50, 0.51, 0.52), chip * 0.9, rough=0.32, metal=1.0, height=-0.00012)
    # 剥げのまわりは塗装が薄れて白っぽい
    S.paint((0.10, 0.14, 0.10), ss(0.735 - want, 0.775 - want, n3) * green * (1 - chip) * 0.5, rough=0.6)

    # ---- 汚れ：排気のすす（排気管の後ろ）、腹の油のすじ、脚まわりの泥はね、下の垂直尾翼の土ぼこり
    for a0 in (0.95, 0.45, -0.45, -0.95):
        w = np.exp(-(((ang - a0) * rr) / (0.07 + 0.10 * np.clip(z - EXH_Z, 0, 1))) ** 2) * ss(EXH_Z + 0.12, EXH_Z + 0.30, z)
        S.grime(0.85 * w * fu, color=(0.045, 0.042, 0.040), streak=(40.0, 40.0, 3.0), seed=71)
    S.grime(0.55 * (fu & (ang < -0.9) & (z > 0.3)) * ss(0.3, 1.2, z), color=(0.10, 0.085, 0.06), streak=(45.0, 45.0, 1.2), seed=77)
    S.grime(0.35 * (wing & down & (ax < 2.2)), color=(0.16, 0.14, 0.10), streak=(35.0, 35.0, 1.5), seed=79)
    S.grime(0.5 * (fin & (y < -1.0)) * ss(-0.9, -1.6, y), color=(0.26, 0.22, 0.15), streak=(20.0, 20.0, 20.0), seed=81)
    S.grime(0.30 * (lift & up) * ss(0.55, 1.0, f), color=(0.05, 0.055, 0.045), streak=(38.0, 38.0, 1.6), seed=83)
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
        keep = SF.KEEP + C.CABIN_KEEP + ('antenna_black', 'prop_brown', 'prop_tip_yellow', 'spinner_brown', 'gun_metal', 'intake_dark', 'cowl_black',
                                         'gear_leg_black', 'exhaust_steel')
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
