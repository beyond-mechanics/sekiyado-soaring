"""Super Dimona（並列複座のモーターグライダー）の操縦席の内装（コックピット視点用）を Blender で組み立て、glTF に書き出す。

  python blender/cockpit/super_dimona_cockpit.py --out godot/data/models [--blend out.blend]

機体の外形（blender/aircraft/super_dimona.py）の胴体断面・キャノピーの形を使い、
両席にまたがる計器盤・長いグレアシールド・中央コンソール（スロットル・プロペラ・チョーク・エアブレーキ・トリム）・
左右の座席と操縦桿とペダル・自分の脚と胴とハーネス・右席の同乗者の脚を作る。
計器の文字盤と針・画面は Godot（godot/scripts/cockpit.gd）が inst_* / scr_* の位置に描く。

配置は一般的な HK36 系の写真からの近似。実機の写真が届いたら COLORS と下の数字を合わせる。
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
import super_dimona as SD  # noqa: E402

V = Vector

COLORS = {
    'shell': ((0.06, 0.062, 0.066), 0.85),      # 内張り（濃い灰色の布）
    'floor': ((0.025, 0.026, 0.028), 0.9),
    'gel': ((0.78, 0.78, 0.75), 0.25),
    'frame': ((0.015, 0.015, 0.017), 0.5),
    'panel': ((0.035, 0.036, 0.04), 0.65),      # 計器盤（濃い灰色）
    'hood': ((0.012, 0.012, 0.013), 0.95),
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
    'console': ((0.045, 0.046, 0.05), 0.6),
    'seat': ((0.022, 0.022, 0.025), 0.95),       # 座席（濃い灰色の布）
    'pedal': ((0.08, 0.08, 0.085), 0.5, 0.6),
    'strap': ((0.02, 0.02, 0.025), 0.85),        # ハーネス（黒）
    'suit': ((0.045, 0.06, 0.10), 0.9),          # 自分の服
    'suit2': ((0.20, 0.20, 0.18), 0.9),          # 同乗者（外形の pilot_2 と同じ）
    'shoe': ((0.06, 0.05, 0.045), 0.7),
    'placard': ((0.75, 0.75, 0.70), 0.5),
}

EYE = V((-0.30, 0.66, -0.90))
PANEL_ORIGIN = V((0, 0.40, -1.52))
PANEL_TILT = math.radians(16)


def section(z):
    rx, yt, yb = SD.fuse_at(z)
    yc = yb + 0.46 * (yt - yb)
    return rx, yc, yt - yc, yc - yb, 2.0, 2.7


def build():
    M = P.materials(COLORS)
    objs = []
    o, _ = P.shell_rim_frame(SD, M, (-2.3, 0.1), frame_w=0.07, floor_y=0.05, bulkhead_z=-1.95)
    objs += o
    F = P.PanelFrame(PANEL_ORIGIN, PANEL_TILT)
    rot = F.rot()

    # ---- 計器盤とグレアシールド
    plate, _ = P.panel_plate('panel_plate', F, section, -0.13, 0.13, M['panel'], margin=0.01, top_round=0.08)
    objs.append(plate)
    objs += P.glareshield('glareshield', F, section, 0.13, -1.98, M['hood'], overhang=0.07, rise=0.01, drop_front=0.17)
    # 左席の飛行計器、真ん中にエンジン計器、右寄りに無線機とトランスポンダー
    inst = [('asi', 80, -0.375, 0.060), ('alt', 80, -0.280, 0.060), ('vario', 80, -0.185, 0.060), ('rpm', 80, -0.090, 0.060),
            ('slip', 57, -0.375, -0.045), ('cht', 57, -0.235, -0.045), ('oilt', 57, -0.165, -0.045), ('map', 57, -0.095, -0.045),
            ('fuel', 57, 0.035, -0.075)]
    for kind, mm, u, v in inst:
        d = mm * 0.001 * 0.9
        objs += P.bezel_round(f'bezel_{kind}', F, u, v, d, M)
        objs.append(P.empty(f'inst_{kind}_{mm}', F.p(u, v, 0.001), rot=rot))
    objs += P.bezel_round('bezel_flarm', F, -0.305, -0.045, 0.057 * 0.9, M)
    objs.append(P.empty('scr_flarm_57x57', F.p(-0.305, -0.045, 0.001), rot=rot))
    for nm, v in (('radio', 0.075), ('xpdr', 0.010)):
        objs += P.bezel_rect(f'bezel_{nm}', F, 0.075, v, 0.110, 0.042, M)
        objs.append(P.empty(f'scr_{nm}_110x42', F.p(0.075, v, 0.006), rot=rot))
    # スイッチ列・点火スイッチ・ブレーカー
    for k in range(6):
        objs += P.toggle(f'switch_{k}', F, 0.10 + k * 0.025, -0.075, M, up=k < 3)
    objs += P.knob('ignition', F, 0.29, -0.06, 0.016, 0.012, M['black'], cap=M['screw'])
    for k in range(5):
        objs += P.knob(f'breaker_{k}', F, 0.25 + k * 0.022, 0.06, 0.005, 0.008, M['black'], cap=M['white'])
    objs += P.placard('placard_speeds', F, -0.24, -0.103, 0.09, 0.018, M['placard'])
    objs += P.placard('placard_right', F, 0.33, -0.02, 0.07, 0.03, M['placard'])
    # 右席の前：物入れのふた
    lid = C.box('glovebox', 0.20, 0.08, 0.008, M['console'], bevel=0.003)
    P.place(lid, F.p(0.33, 0.02, 0.004), rot)
    objs.append(lid)

    # ---- コンパス（グレアシールドの上、左席の前）
    top = F.p(-0.18, 0.13, 0.07) + V((0, 0.0, 0))
    card = V((-0.18, top.y + 0.035, top.z - 0.08))
    body = C.cylinder('compass_body', 0.034, 0.05, 28, M['black'], axis='y')
    P.place(body, card + V((0, 0.0, -0.026)))
    objs.append(body)
    foot = C.box('compass_foot', 0.05, 0.03, 0.07, M['black'], bevel=0.003)
    P.place(foot, card + V((0, -0.035, -0.02)))
    objs.append(foot)
    objs.append(P.empty('compass_card', card))

    # ---- 中央コンソール（計器盤の下から座席の間へ）
    con_pts = [(-1.45, 0.25), (-1.25, 0.14), (-0.95, 0.02), (-0.55, -0.10)]
    for k in range(len(con_pts) - 1):
        (z0, y0), (z1, y1) = con_pts[k], con_pts[k + 1]
        L = math.hypot(z1 - z0, y1 - y0)
        b = C.box(f'console_{k}', 0.17, 0.03, L, M['console'], bevel=0.008)
        ang = math.atan2(y0 - y1, z1 - z0)        # 前ほど高い
        b.rotation_euler = (ang, 0, 0)
        P.place(b, V((0, (y0 + y1) / 2, (z0 + z1) / 2)), b.rotation_euler.to_matrix().to_4x4())
        objs.append(b)
        sidebox = C.box(f'console_side_{k}', 0.16, max(0.05, (y0 + y1) / 2 + 0.55), L, M['console'])
        P.place(sidebox, V((0, ((y0 + y1) / 2 - 0.55) / 2 - 0.01, (z0 + z1) / 2)))
        objs.append(sidebox)
    objs += P.lever('throttle', V((-0.035, 0.16, -1.25)), V((0, 1, 0.35)), 0.10, M, M['black'], handle='grip',
                    slot=(V((-0.035, 0.155, -1.25)), (0.025, 0.012, 0.12)))
    objs += P.lever('prop_lever', V((0.02, 0.16, -1.25)), V((0, 1, 0.35)), 0.09, M, M['blue'], handle='ball',
                    slot=(V((0.02, 0.155, -1.25)), (0.025, 0.012, 0.12)))
    objs += P.lever('choke', V((0.06, 0.15, -1.22)), V((0, 1, 0.6)), 0.04, M, M['white'], handle='ball', ball_r=0.011)
    objs += P.lever('brake_lever', V((0.0, 0.04, -0.96)), V((0, 1, 0.25)), 0.13, M, M['blue'], handle='grip',
                    slot=(V((0.0, 0.035, -0.94)), (0.03, 0.012, 0.18)))
    objs += P.lever('trim_lever', V((0.05, -0.04, -0.75)), V((0, 1, 0.2)), 0.07, M, M['green'], handle='ball',
                    slot=(V((0.05, -0.045, -0.75)), (0.025, 0.01, 0.12)))
    objs += P.lever('fuel_valve', V((-0.05, -0.05, -0.72)), V((0, 1, 0)), 0.03, M, M['red'], handle='T')
    objs += P.lever('release', V((-0.10, 0.10, -1.40)), V((0, 0.1, 1)), 0.04, M, M['yellow'], handle='T')

    # ---- 操縦桿とペダル（左右の席、同じ動き）
    pedals = []
    for seat, sx in (('', -0.30), ('_2', 0.30)):
        objs += P.stick('stick' + seat, V((sx, -0.32, -1.18)), M, length=0.46, bend=0.03)
        for i, side in enumerate((-1, 1)):
            pp = P.pedal(f'pedal_{"LR"[i]}{seat}', V((sx + side * 0.115, -0.36, -1.72)), M)
            objs += pp
            if seat == '':
                pedals.append(pp[0])
        # 座席
        seat_pan = C.box('seat_pan' + seat, 0.44, 0.07, 0.46, M['seat'], bevel=0.03)
        P.place(seat_pan, V((sx, -0.17, -0.66)))
        back = C.box('seat_back' + seat, 0.44, 0.66, 0.07, M['seat'], bevel=0.03)
        back.rotation_euler = (0.32, 0, 0)
        P.place(back, V((sx, 0.18, -0.36)), back.rotation_euler.to_matrix().to_4x4())
        objs += [seat_pan, back]

    # ---- 自分（左席）の体と、同乗者（右席）の脚
    objs += P.legs('self', V((-0.30, -0.06, -0.80)), 0.125, V((-0.30, 0.16, -1.26)), V((-0.30, -0.22, -1.62)), M, pedal_parents=pedals)
    objs += P.torso('self_torso', V((-0.30, 0.27, -0.80)), (0.18, 0.26, 0.12), M)
    objs += P.harness('harness', V((-0.30, 0.16, -0.94)), [V((-0.50, -0.02, -0.76)), V((-0.10, -0.02, -0.76))],
                      [V((-0.39, 0.50, -0.80)), V((-0.21, 0.50, -0.80))], M)
    M2 = dict(M, suit=M['suit2'])
    objs += P.legs('passenger', V((0.30, -0.06, -0.80)), 0.125, V((0.30, 0.16, -1.26)), V((0.30, -0.22, -1.62)), M2)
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
    P.finish('cockpit_super_dimona', objs, os.path.join(a.out, 'cockpit_super_dimona.glb'), 'blender/cockpit/super_dimona_cockpit.py')
    if a.blend:
        bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(a.blend))


if __name__ == '__main__':
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
    main(argv)
    sys.stdout.flush()
    os._exit(0)
