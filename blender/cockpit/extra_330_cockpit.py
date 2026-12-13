"""Extra 330LX（タンデム複座の曲技機）の後席＝機長席の内装（コックピット視点用）を Blender で組み立て、glTF に書き出す。

  python blender/cockpit/extra_330_cockpit.py --out godot/data/models [--blend out.blend]

機体の外形（blender/aircraft/extra_330.py）の胴体断面・キャノピーの形を使い、
前席の背もたれの後ろの小さな計器盤・グレアシールド・中央の操縦桿・左の壁のスロットルとプロペラレバー・
トリム・ペダル・座席・自分の脚と胴とハーネス（曲技用の 5 点式）を作る。前席の同乗者は外形の pilot_2 がそのまま見える。
計器の文字盤と針・画面は Godot（godot/scripts/cockpit.gd）が inst_* / scr_* の位置に描く。

配置は一般的な曲技機の写真からの近似（架空の構成）。
"""
import math
import os
import sys

import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..'))
sys.path.insert(0, os.path.join(HERE, '..', 'aircraft'))
sys.path.insert(0, HERE)
import common as C  # noqa: E402
import parts as P  # noqa: E402
import extra_330 as EX  # noqa: E402

V = Vector

COLORS = {
    'shell': ((0.05, 0.052, 0.056), 0.85),
    'floor': ((0.02, 0.021, 0.023), 0.9),
    'gel': ((0.78, 0.78, 0.75), 0.25),
    'frame': ((0.015, 0.015, 0.017), 0.5),
    'panel': ((0.03, 0.031, 0.034), 0.6),       # 計器盤（つや消しの黒に近い灰色）
    'hood': ((0.010, 0.010, 0.011), 0.95),
    'bezel': ((0.008, 0.008, 0.009), 0.4),
    'screw': ((0.55, 0.56, 0.57), 0.35, 1.0),
    'metal': ((0.60, 0.61, 0.62), 0.3, 1.0),
    'grip': ((0.02, 0.02, 0.022), 0.6),
    'black': ((0.01, 0.01, 0.011), 0.5),
    'rubber': ((0.012, 0.012, 0.013), 0.85),
    'red': ((0.55, 0.03, 0.02), 0.4),
    'blue': ((0.03, 0.12, 0.55), 0.4),
    'green': ((0.04, 0.35, 0.06), 0.4),
    'yellow': ((0.80, 0.55, 0.02), 0.4),
    'white': ((0.75, 0.75, 0.72), 0.4),
    'console': ((0.04, 0.041, 0.045), 0.6),
    'seat': ((0.03, 0.03, 0.035), 0.95),
    'pedal': ((0.08, 0.08, 0.085), 0.5, 0.6),
    'strap': ((0.35, 0.03, 0.02), 0.85),        # 曲技用ハーネス（赤）
    'suit': ((0.045, 0.06, 0.10), 0.9),
    'shoe': ((0.06, 0.05, 0.045), 0.7),
    'placard': ((0.75, 0.75, 0.70), 0.5),
}

EYE = V((0.0, 0.44, 0.10))
PANEL_ORIGIN = V((0, 0.235, -0.37))
PANEL_TILT = math.radians(12)


def section(z):
    rx, yt, yb = EX.fuse_at(z)
    yc = yb + 0.50 * (yt - yb)
    return rx, yc, yt - yc, yc - yb, 2.0, 2.4


def build():
    M = P.materials(COLORS)
    objs = []
    # 1 枚の長いキャノピーの下に前席もある：内張りは前席の計器盤まで、隔壁はその奥
    o, _ = P.shell_rim_frame(EX, M, (-1.10, 0.85), frame_w=0.06, floor_y=-0.15, bulkhead_z=-1.08)
    objs += o
    F = P.PanelFrame(PANEL_ORIGIN, PANEL_TILT)
    rot = F.rot()

    # ---- 計器盤（前席の背もたれの上の小さな盤）とグレアシールド
    plate, _ = P.panel_plate('panel_plate', F, section, -0.10, 0.10, M['panel'], margin=0.02, top_round=0.06, max_half=0.24)
    objs.append(plate)
    objs += P.glareshield('glareshield', F, section, 0.10, -0.52, M['hood'], overhang=0.05, rise=0.01, drop_front=0.10)
    inst = [('asi', 80, -0.135, 0.040), ('alt', 80, -0.045, 0.040), ('rpm', 80, 0.045, 0.040), ('map', 57, 0.130, 0.050),
            ('slip', 57, -0.150, -0.055), ('oilt', 57, 0.080, -0.055), ('cht', 57, 0.140, -0.055), ('fuel', 57, 0.140, -0.005)]
    for kind, mm, u, v in inst:
        d = mm * 0.001 * 0.9
        objs += P.bezel_round(f'bezel_{kind}', F, u, v, d, M)
        objs.append(P.empty(f'inst_{kind}_{mm}', F.p(u, v, 0.001), rot=rot))
    objs += P.bezel_round('bezel_flarm', F, -0.085, -0.055, 0.057 * 0.9, M)
    objs.append(P.empty('scr_flarm_57x57', F.p(-0.085, -0.055, 0.001), rot=rot))
    objs += P.bezel_rect('bezel_radio', F, 0.005, -0.060, 0.110, 0.042, M)
    objs.append(P.empty('scr_radio_110x42', F.p(0.005, -0.060, 0.006), rot=rot))
    for k in range(4):
        objs += P.toggle(f'switch_{k}', F, -0.20 + k * 0.022, -0.090, M, up=k < 2)
    objs += P.placard('placard_g', F, 0.0, -0.092, 0.08, 0.014, M['placard'])

    # ---- コンパス（グレアシールドの上）
    top = F.p(0.0, 0.10, 0.06)
    card = V((0.0, top.y + 0.035, top.z - 0.06))
    body = C.cylinder('compass_body', 0.03, 0.045, 28, M['black'], axis='y')
    P.place(body, card + V((0, 0.0, -0.024)))
    objs.append(body)
    objs.append(P.empty('compass_card', card))

    # ---- 左の壁：スロットル・プロペラ・混合比、右の壁：トリム
    for nm, dx, mat, hd in (('throttle', 0.0, M['black'], 'grip'), ('prop_lever', 0.035, M['blue'], 'ball'), ('mixture', 0.07, M['red'], 'ball')):
        objs += P.lever(nm, V((-0.33 + dx * 0.3, 0.05, -0.20 + dx)), V((0, 1, 0.3)), 0.10 if nm == 'throttle' else 0.08, M, mat, handle=hd,
                        slot=(V((-0.33 + dx * 0.3, 0.045, -0.20 + dx)), (0.02, 0.01, 0.12)))
    quad = C.box('throttle_quadrant', 0.06, 0.05, 0.22, M['console'], bevel=0.006)
    P.place(quad, V((-0.33, 0.02, -0.17)))
    objs.append(quad)
    objs += P.lever('trim_lever', V((0.31, 0.02, -0.05)), V((0, 1, 0.2)), 0.06, M, M['green'], handle='ball',
                    slot=(V((0.31, 0.015, -0.05)), (0.02, 0.01, 0.10)))

    # ---- 操縦桿・ペダル・座席
    objs += P.stick('stick', V((0.0, -0.36, -0.22)), M, length=0.50, bend=0.02)
    pedals = []
    for i, side in enumerate((-1, 1)):
        pp = P.pedal(f'pedal_{"LR"[i]}', V((side * 0.12, -0.40, -0.85)), M)
        objs += pp
        pedals.append(pp[0])
    seat_pan = C.box('seat_pan', 0.42, 0.06, 0.44, M['seat'], bevel=0.03)
    P.place(seat_pan, V((0.0, -0.20, 0.30)))
    back = C.box('seat_back', 0.42, 0.62, 0.06, M['seat'], bevel=0.03)
    back.rotation_euler = (0.38, 0, 0)
    P.place(back, V((0.0, 0.10, 0.58)), back.rotation_euler.to_matrix().to_4x4())
    objs += [seat_pan, back]
    # 前席の背もたれの裏（計器盤の下、脚の間から見える）
    fback = C.box('front_seatback', 0.46, 0.40, 0.05, M['console'], bevel=0.02)
    P.place(fback, V((0.0, -0.05, -0.47)))
    objs.append(fback)

    # ---- 自分の体
    objs += P.legs('self', V((0.0, -0.10, 0.18)), 0.12, V((0.0, 0.08, -0.30)), V((0.0, -0.26, -0.72)), M, pedal_parents=pedals)
    objs += P.torso('self_torso', V((0.0, 0.22, 0.18)), (0.18, 0.26, 0.12), M)
    objs += P.harness('harness', V((0.0, 0.10, 0.04)), [V((-0.20, -0.06, 0.22)), V((0.20, -0.06, 0.22))],
                      [V((-0.09, 0.46, 0.18)), V((0.09, 0.46, 0.18))], M)
    objs.append(P.empty('shoulder_R', V((EYE.x + 0.17, EYE.y - 0.24, EYE.z + 0.06))))
    objs.append(P.empty('eye', EYE))
    return objs


def main(argv):
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument('--out', default='godot/data/models')
    ap.add_argument('--blend', default=None)
    a = ap.parse_args(argv)
    C.reset_scene()
    objs = build()
    os.makedirs(a.out, exist_ok=True)
    P.finish('cockpit_extra_330', objs, os.path.join(a.out, 'cockpit_extra_330.glb'), 'blender/cockpit/extra_330_cockpit.py')
    if a.blend:
        bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(a.blend))


if __name__ == '__main__':
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
    main(argv)
    sys.stdout.flush()
    os._exit(0)
