"""九州飛行機 J7W1 震電の操縦席の内装（コックピット視点用）を Blender で組み立て、glTF に書き出す。

  python blender/cockpit/shinden_cockpit.py --out godot/data/models [--blend out.blend]

機体の外形（blender/aircraft/shinden.py）の胴体断面・天蓋の形を使い、計器盤（丸型計器）・照準器・グレアシールド・
中央の操縦桿・左の壁のスロットル（と過給機・プロペラのレバー）・右の壁のフラップと脚の操作レバー・ペダル・座席・
自分の脚と胴とハーネスを作る。計器の文字盤と針は Godot（godot/scripts/cockpit.gd）が inst_* の位置に描く。

配置は同時代の海軍機の操縦席の写真からの近似（架空の構成）。照準器は形だけ。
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
import shinden as SH  # noqa: E402

V = Vector

COLORS = {
    'shell': ((0.10, 0.12, 0.08), 0.8),          # 内部の塗装（青竹色ではなく、くすんだ緑灰）
    'floor': ((0.04, 0.045, 0.035), 0.9),
    'gel': ((0.030, 0.050, 0.030), 0.5),         # 操縦席の縁（外の塗装と同じ濃緑）
    'frame': ((0.030, 0.050, 0.030), 0.5),
    'panel': ((0.025, 0.026, 0.028), 0.7),       # 計器盤（黒）
    'hood': ((0.012, 0.012, 0.013), 0.95),
    'bezel': ((0.010, 0.010, 0.011), 0.4),
    'screw': ((0.55, 0.56, 0.57), 0.35, 1.0),
    'metal': ((0.60, 0.61, 0.62), 0.3, 1.0),
    'grip': ((0.06, 0.04, 0.025), 0.6),          # 木と布巻きの握り
    'black': ((0.01, 0.01, 0.011), 0.5),
    'rubber': ((0.012, 0.012, 0.013), 0.85),
    'red': ((0.55, 0.03, 0.02), 0.4),
    'blue': ((0.03, 0.12, 0.55), 0.4),
    'green': ((0.04, 0.35, 0.06), 0.4),
    'yellow': ((0.80, 0.55, 0.02), 0.4),
    'white': ((0.75, 0.75, 0.72), 0.4),
    'console': ((0.08, 0.09, 0.065), 0.7),
    'seat': ((0.12, 0.13, 0.10), 0.6, 0.3),      # 金属の座席
    'pedal': ((0.08, 0.08, 0.085), 0.5, 0.6),
    'strap': ((0.45, 0.40, 0.28), 0.85),         # 帆布のベルト
    'suit': ((0.20, 0.17, 0.10), 0.9),           # 飛行服（茶）
    'shoe': ((0.05, 0.04, 0.03), 0.7),
    'placard': ((0.32, 0.30, 0.24), 0.6),        # 古びた銘板
    'glass': ((0.04, 0.06, 0.05), 0.05),
}

EYE = V((0.0, 0.56, -0.66))      # 機首越しに前が見える高さ（座席から目まで約 0.8 m）
PANEL_ORIGIN = V((0, 0.20, -1.40))
PANEL_TILT = math.radians(8)


def section(z):
    rx, yt, yb = SH.fuse_at(z)
    yc = yb + 0.50 * (yt - yb)
    return rx, yc, yt - yc, yc - yb, 2.0, 2.2


def canopy_bars(M, kc=12, k=0.990):
    """天蓋の枠の内側（外形の shinden.py と同じ位置：引き戸の桟と前後の枠・後ろの固定部のてっぺんの桟）。"""
    def pt(z, phi):
        q = SH.fuse_point(z, math.pi / 2 - phi)
        yc = SH.fuse_point(z, 0.0).y
        return C.sim(q.x * k, yc + (q.y - yc) * k, z)

    def glass(z):
        return max(SH.canopy_limit(z) - 0.07, 0.0)

    def band(name, rows):
        ob = C.grid_mesh(name, rows, closed_u=False, mats=[M['frame']])
        bpy.context.scene.collection.objects.link(ob)
        P.solidify(ob, 0.006, 0)
        return ob
    out = []
    hw = SH.HOOP_HW
    for i, h in enumerate(SH.HOOPS):
        rows = []
        for j in range(33):
            u = j / 16 - 1
            rows.append([pt(h - hw, u * glass(h - hw)), pt(h + hw, u * glass(h + hw))])
        out.append(band(f'canopy_hoop_{i}', rows))
    spans = (('rail', SH.HOOPS[0], SH.HOOPS[2], kc // 2, (-1, 1)), ('spine', SH.HOOPS[2], SH.CANOPY[1] - 0.06, 0, (1,)))
    for nm, z0, z1, cell, sides in spans:
        for side in sides:
            rows = []
            for j in range(17):
                z = z0 + (z1 - z0) * j / 16
                g = glass(z)
                a, b = (-g / kc, g / kc) if cell == 0 else (side * g * cell / kc, side * g * (cell + 1) / kc)
                rows.append([pt(z, a), pt(z, b)])
            out.append(band(f'canopy_{nm}_{"R" if side > 0 else "L"}', rows))
    return out


def build():
    M = P.materials(COLORS)
    objs = []
    o, _ = P.shell_rim_frame(SH, M, (-2.50, 0.3), frame_w=0.06, floor_y=-0.25, bulkhead_z=-2.45)
    objs += o
    objs += canopy_bars(M)
    F = P.PanelFrame(PANEL_ORIGIN, PANEL_TILT)
    rot = F.rot()

    # ---- 計器盤とグレアシールド
    plate, _ = P.panel_plate('panel_plate', F, section, -0.17, 0.14, M['panel'], margin=0.015, top_round=0.08, max_half=0.40)
    objs.append(plate)
    objs += P.glareshield('glareshield', F, section, 0.14, -1.86, M['hood'], overhang=0.05, rise=0.02, drop_front=0.12)
    # 上段：速度計・旋回計（滑り計）・高度計、中段：昇降計・回転計・ブースト計、下段：油温・筒温・燃料
    inst = [('asi', 80, -0.12, 0.070), ('slip', 80, 0.0, 0.070), ('alt', 80, 0.12, 0.070),
            ('vario', 80, -0.12, -0.035), ('rpm', 80, 0.0, -0.035), ('map', 80, 0.12, -0.035),
            ('oilt', 57, -0.10, -0.125), ('cht', 57, 0.0, -0.125), ('fuel', 57, 0.10, -0.125)]
    for kind, mm, u, v in inst:
        d = mm * 0.001 * 0.9
        objs += P.bezel_round(f'bezel_{kind}', F, u, v, d, M)
        objs.append(P.empty(f'inst_{kind}_{mm}', F.p(u, v, 0.001), rot=rot))
    for k in range(5):
        objs += P.toggle(f'switch_{k}', F, -0.30 + k * 0.03, -0.10, M, up=k % 2 == 0)
    for k in range(3):
        objs += P.knob(f'knob_{k}', F, 0.24 + k * 0.04, -0.10, 0.012, 0.012, M['black'], cap=M['screw'])
    objs += P.placard('placard_l', F, -0.26, 0.04, 0.06, 0.02, M['placard'])
    objs += P.placard('placard_r', F, 0.27, 0.04, 0.06, 0.02, M['placard'])

    # ---- 照準器（グレアシールドの上、形だけ）とコンパス
    top = F.p(0.0, 0.14, 0.06)
    sight = C.box('gunsight_body', 0.07, 0.09, 0.12, M['black'], bevel=0.008)
    P.place(sight, V((0.0, top.y + 0.05, top.z - 0.06)))
    objs.append(sight)
    refl = C.box('gunsight_glass', 0.075, 0.07, 0.004, M['glass'])
    refl.rotation_euler = (-0.6, 0, 0)
    P.place(refl, V((0.0, top.y + 0.12, top.z - 0.04)), refl.rotation_euler.to_matrix().to_4x4())
    objs.append(refl)
    card = V((0.20, top.y + 0.02, top.z - 0.02))
    body = C.cylinder('compass_body', 0.03, 0.045, 28, M['black'], axis='y')
    P.place(body, card + V((0, 0.0, -0.024)))
    objs.append(body)
    objs.append(P.empty('compass_card', card))

    # ---- 左の壁：スロットル・プロペラピッチ・過給機、右の壁：フラップ（brake_lever）と脚のレバー、トリム輪
    for nm, dx, mat, hd in (('throttle', 0.0, M['black'], 'grip'), ('prop_lever', 0.04, M['blue'], 'ball'), ('mixture', 0.08, M['red'], 'ball')):
        objs += P.lever(nm, V((-0.40 + dx * 0.3, -0.02, -0.95 + dx)), V((0, 1, 0.3)), 0.12 if nm == 'throttle' else 0.09, M, mat, handle=hd,
                        slot=(V((-0.40 + dx * 0.3, -0.025, -0.95 + dx)), (0.025, 0.012, 0.15)))
    quad = C.box('throttle_quadrant', 0.07, 0.06, 0.30, M['console'], bevel=0.006)
    P.place(quad, V((-0.40, -0.06, -0.90)))
    objs.append(quad)
    objs += P.lever('brake_lever', V((0.40, -0.02, -0.92)), V((0, 1, 0.25)), 0.10, M, M['yellow'], handle='ball',
                    slot=(V((0.40, -0.025, -0.92)), (0.025, 0.012, 0.14)))
    objs += P.lever('gear_lever', V((0.40, 0.00, -1.10)), V((0, 1, 0.3)), 0.08, M, M['red'], handle='T',
                    slot=(V((0.40, -0.005, -1.10)), (0.025, 0.012, 0.10)))
    wheel = C.torus('trim_wheel', 0.07, 0.012, 24, 8, M['black'])
    P.place(wheel, V((-0.42, -0.12, -0.62)))
    objs.append(wheel)
    objs += P.lever('trim_lever', V((-0.40, -0.12, -0.62)), V((0, 1, 0.0)), 0.06, M, M['white'], handle='ball', ball_r=0.012)

    # ---- 操縦桿・ペダル・座席
    objs += P.stick('stick', V((0.0, -0.48, -0.98)), M, length=0.56, bend=0.04, grip_r=0.022)
    pedals = []
    for i, side in enumerate((-1, 1)):
        pp = P.pedal(f'pedal_{"LR"[i]}', V((side * 0.14, -0.50, -1.72)), M)
        objs += pp
        pedals.append(pp[0])
    seat_pan = C.box('seat_pan', 0.44, 0.06, 0.44, M['seat'], bevel=0.02)
    P.place(seat_pan, V((0.0, -0.20, -0.45)))
    back = C.box('seat_back', 0.46, 0.70, 0.05, M['seat'], bevel=0.02)
    back.rotation_euler = (0.25, 0, 0)
    P.place(back, V((0.0, 0.15, -0.16)), back.rotation_euler.to_matrix().to_4x4())
    objs += [seat_pan, back]
    armor = C.box('head_armor', 0.36, 0.30, 0.06, M['console'], bevel=0.02)
    P.place(armor, V((0.0, 0.56, -0.05)))
    objs.append(armor)

    # ---- 自分の体
    objs += P.legs('self', V((0.0, -0.12, -0.60)), 0.13, V((0.0, -0.02, -1.08)), V((0.0, -0.40, -1.58)), M, pedal_parents=pedals)
    objs += P.torso('self_torso', V((0.0, 0.26, -0.58)), (0.19, 0.27, 0.13), M)
    objs += P.harness('harness', V((0.0, 0.10, -0.72)), [V((-0.21, -0.08, -0.52)), V((0.21, -0.08, -0.52))],
                      [V((-0.10, 0.52, -0.55)), V((0.10, 0.52, -0.55))], M)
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
    P.finish('cockpit_shinden', objs, os.path.join(a.out, 'cockpit_shinden.glb'), 'blender/cockpit/shinden_cockpit.py')
    if a.blend:
        bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(a.blend))


if __name__ == '__main__':
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
    main(argv)
    sys.stdout.flush()
    os._exit(0)
