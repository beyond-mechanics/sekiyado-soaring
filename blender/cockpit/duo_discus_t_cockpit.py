"""Duo Discus T の前席の内装（コックピット視点用）を Blender で組み立て、glTF に書き出す。

  python blender/cockpit/duo_discus_t_cockpit.py --out godot/data/models [--blend out.blend]

機体の外形（blender/aircraft/duo_discus_t.py）の胴体断面・キャノピーの形をそのまま使い、
内壁・操縦席の縁・キャノピー枠・計器盤・グレアシールド・座席・ペダル・操縦桿・レバー・脚とハーネスを作る。
計器の文字盤と針・画面の表示は Godot（godot/scripts/cockpit.gd）が inst_* / scr_* の位置に描く。

寸法・配置は公開写真程度の一般的な配置からの近似で、実機の写真が届いたら下の COLORS・LAYOUT の数字を合わせる。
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
import duo_discus_t as DUO  # noqa: E402

V = Vector

# ---- 色（基本色はリニア、粗さ、金属）。写真が来たらここを直す
COLORS = {
    'shell': ((0.10, 0.10, 0.098), 0.6),        # 内壁（灰色のゲルコート）
    'floor': ((0.035, 0.036, 0.04), 0.8),       # 足元・側壁の下（暗い灰色）
    'gel': ((0.78, 0.78, 0.75), 0.25),          # 縁の白いゲルコート
    'frame': ((0.015, 0.015, 0.017), 0.5),      # キャノピー枠の内側
    'panel': ((0.022, 0.023, 0.025), 0.7),      # 計器盤（つや消しの黒）
    'hood': ((0.012, 0.012, 0.013), 0.95),      # グレアシールド（起毛の黒）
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
    'console': ((0.05, 0.05, 0.055), 0.6),
    'seat': ((0.04, 0.05, 0.08), 0.95),         # 座席のクッション（紺の布）
    'pedal': ((0.08, 0.08, 0.085), 0.5, 0.6),
    'strap': ((0.03, 0.04, 0.10), 0.85),        # ハーネス（紺）
    'suit': ((0.045, 0.06, 0.10), 0.9),         # 自分の服（紺のつなぎ）
    'shoe': ((0.06, 0.05, 0.045), 0.7),
    'placard': ((0.75, 0.75, 0.70), 0.5),
}

EYE = V((0, 0.50, -2.55))
PANEL_ORIGIN = V((0, 0.27, -3.06))
PANEL_TILT = math.radians(20)


def section(z):
    rx, yt, yb = DUO.fuse_at(z)
    yc = yb + 0.52 * (yt - yb)
    return rx, yc, yt - yc, yc - yb, 2.15, 2.6


def build():
    M = P.materials(COLORS)
    objs = []
    o, _ = P.shell_rim_frame(DUO, M, (-3.75, -0.75), frame_w=0.075, floor_y=-9.0, bulkhead_z=-3.62)
    objs += o
    F = P.PanelFrame(PANEL_ORIGIN, PANEL_TILT)
    rot = F.rot()

    # ---- 計器盤
    plate, _ = P.panel_plate('panel_plate', F, section, -0.105, 0.125, M['panel'], margin=0.006)
    objs.append(plate)
    objs += P.glareshield('glareshield', F, section, 0.125, -3.34, M['hood'], overhang=0.055, rise=0.012, drop_front=0.13)
    # 丸型計器（名前 inst_<種類>_<呼び径mm>）
    inst = [('asi', 80, -0.096, 0.050), ('lxvario', 80, 0.0, 0.050), ('alt', 80, 0.096, 0.050),
            ('flarm', 57, -0.140, -0.050), ('vario', 57, 0.140, -0.050)]
    for kind, mm, u, v in inst:
        d = mm * 0.001 * 0.9
        objs += P.bezel_round(f'bezel_{kind}', F, u, v, d, M)
        if kind in ('lxvario', 'flarm'):
            objs.append(P.empty(f'scr_{kind}_{mm}x{mm}', F.p(u, v, 0.001), rot=rot))
        else:
            objs.append(P.empty(f'inst_{kind}_{mm}', F.p(u, v, 0.001), rot=rot))
    # 無線機（四角）とエンジン操作盤（ターボの出し入れ・点火）
    objs += P.bezel_rect('bezel_radio', F, 0.0, -0.045, 0.110, 0.042, M)
    objs.append(P.empty('scr_radio_110x42', F.p(0.0, -0.045, 0.006), rot=rot))
    objs += P.bezel_rect('bezel_engine', F, 0.0, -0.088, 0.060, 0.022, M, depth=0.004)
    objs.append(P.empty('scr_engine_60x22', F.p(0.0, -0.088, 0.004), rot=rot))
    for k, u in enumerate((-0.085, -0.06, 0.06, 0.085)):
        objs += P.toggle(f'switch_{k}', F, u, -0.088, M, up=k != 2)
    objs += P.knob('knob_vent', F, -0.19, -0.075, 0.009, 0.012, M['black'])
    objs += P.placard('placard_speeds', F, 0.19, -0.082, 0.05, 0.022, M['placard'])
    objs += P.placard('placard_left', F, -0.135, -0.093, 0.03, 0.008, M['placard'])

    # ---- コンパス（グレアシールドの上、中央）。カードは Godot が回す
    hood_top = F.p(0, 0.125, 0.055) + V((0, 0.012 + 0.02, 0))
    cbase = V((0, hood_top.y - 0.012, hood_top.z - 0.07))
    card = cbase + V((0, 0.03, 0))
    body = C.cylinder('compass_body', 0.034, 0.05, 28, M['black'], axis='y')
    P.place(body, card + V((0, 0.0, -0.026)))
    objs.append(body)
    foot = C.box('compass_foot', 0.05, 0.012, 0.07, M['black'], bevel=0.003)
    P.place(foot, cbase + V((0, 0.0, -0.02)))
    objs.append(foot)
    objs.append(P.empty('compass_card', card))

    # ---- 曳航索の離脱ノブ（黄、計器盤の左下）
    objs += P.lever('release', V((-0.17, 0.08, -3.03)), V((0, 0.05, 1)), 0.04, M, M['yellow'], handle='T')

    # ---- 左の側壁：エアブレーキ（青）・トリム（緑）・キャノピーのロック（赤）
    objs += P.lever('brake_lever', V((-0.262, 0.0, -2.66)), V((0.25, 1, 0.15)), 0.13, M, M['blue'], handle='grip',
                    slot=(V((-0.265, -0.005, -2.62)), (0.035, 0.012, 0.22)))
    objs += P.lever('trim_lever', V((-0.250, -0.04, -2.42)), V((0.3, 1, 0.0)), 0.07, M, M['green'], handle='ball',
                    slot=(V((-0.252, -0.045, -2.42)), (0.03, 0.01, 0.12)))
    for i, side in enumerate((-1, 1)):
        objs += P.lever('canopy_lock_' + 'LR'[i], V((side * 0.262, 0.20, -3.0)), V((-side * 0.5, 0.15, 1)), 0.045, M, M['red'], handle='ball', ball_r=0.011)
    # 右の側壁：車輪の出し入れレバー（黒）
    objs += P.lever('gear_lever', V((0.262, -0.02, -2.60)), V((-0.2, 1, 0.3)), 0.15, M, M['black'], handle='grip',
                    slot=(V((0.265, -0.025, -2.56)), (0.035, 0.012, 0.20)))
    # 側面の物入れ（ポケット）
    for side in (-1, 1):
        pk = C.box(f'pocket_{side:+d}', 0.02, 0.10, 0.30, M['seat'], bevel=0.006)
        P.place(pk, V((side * 0.28, 0.08, -2.25)))
        objs.append(pk)

    # ---- 操縦桿とペダル
    objs += P.stick('stick', V((0, -0.31, -2.80)), M, length=0.43, bend=0.035)
    pedals = []
    for i, side in enumerate((-1, 1)):
        pp = P.pedal('pedal_' + 'LR'[i], V((side * 0.125, -0.335, -3.30)), M)
        pedals.append(pp[0])
        objs += pp
    # ペダルの奥の隔壁と足元のバー
    bar = C.tube('pedal_bar', [V((-0.2, -0.36, -3.33)), V((0.2, -0.36, -3.33))], 0.012, 10, M['metal'])
    bpy.context.scene.collection.objects.link(bar)
    objs.append(bar)

    # ---- 座席（腰の下と背もたれ）
    seat = C.box('seat_pan', 0.42, 0.06, 0.44, M['seat'], bevel=0.025)
    P.place(seat, V((0, -0.24, -2.30)))
    objs.append(seat)
    back = C.box('seat_back', 0.42, 0.62, 0.06, M['seat'], bevel=0.025)
    back.rotation_euler = (0.55, 0, 0)
    P.place(back, V((0, 0.06, -2.02)), back.rotation_euler.to_matrix().to_4x4())
    objs.append(back)
    cushion = C.box('seat_front', 0.36, 0.08, 0.10, M['seat'], bevel=0.03)
    P.place(cushion, V((0, -0.20, -2.56)))
    objs.append(cushion)

    # ---- 自分の体：脚（靴はペダルと一緒に動く）・胴・ハーネス
    objs += P.legs('self', V((0, -0.17, -2.45)), 0.135, V((0, 0.11, -2.90)), V((0, -0.21, -3.23)), M, pedal_parents=pedals)
    objs += P.torso('self_torso', V((0, 0.12, -2.46)), (0.18, 0.26, 0.12), M)
    objs += P.harness('harness', V((0, 0.035, -2.585)), [V((-0.2, -0.13, -2.42)), V((0.2, -0.13, -2.42))],
                      [V((-0.09, 0.36, -2.43)), V((0.09, 0.36, -2.43))], M)
    objs.append(P.empty('shoulder_R', V((0.17, EYE.y - 0.24, EYE.z + 0.06))))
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
    P.finish('cockpit_duo_discus_t', objs, os.path.join(a.out, 'cockpit_duo_discus_t.glb'), 'blender/cockpit/duo_discus_t_cockpit.py')
    if a.blend:
        bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(a.blend))


if __name__ == '__main__':
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
    main(argv)
    sys.stdout.flush()
    os._exit(0)
