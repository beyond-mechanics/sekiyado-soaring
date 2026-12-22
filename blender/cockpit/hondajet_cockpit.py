"""HondaJet HA-420 の操縦席（左席＝機長席）の内装（コックピット視点用）を Blender で組み立て、glTF に書き出す。

  python blender/cockpit/hondajet_cockpit.py --out godot/data/models [--blend out.blend]

機体の外形（blender/aircraft/hondajet.py）の胴体断面・風防の形を使い、大きな画面 3 枚の計器盤（グラスコックピット）・
グレアシールドの自動操縦パネル・左右の操縦輪・中央のペデスタル（スロットル 2 本・フラップ）・脚のレバー・ペダル・
革の座席・自分の脚と胴とハーネス・副操縦士の脚を作る。画面の中身は Godot（godot/scripts/cockpit_screens.gd）が
scr_pfd / scr_mfd / scr_pfd2 の位置に描く。

配置は一般的な小型ジェットの操縦席の写真からの近似（架空の構成）。メーカーのロゴは入れていません。
"""
import math
import os
import sys

import bpy
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..'))
sys.path.insert(0, os.path.join(HERE, '..', 'aircraft'))
sys.path.insert(0, HERE)
import common as C  # noqa: E402
from common import sim  # noqa: E402
import parts as P  # noqa: E402
import hondajet as HJ  # noqa: E402

V = Vector

COLORS = {
    'shell': ((0.30, 0.30, 0.29), 0.7),          # 内張り（明るい灰）
    'floor': ((0.05, 0.05, 0.055), 0.9),
    'gel': ((0.30, 0.30, 0.29), 0.6),
    'frame': ((0.04, 0.04, 0.045), 0.5),
    'panel': ((0.025, 0.026, 0.03), 0.6),
    'hood': ((0.015, 0.015, 0.017), 0.9),
    'bezel': ((0.010, 0.010, 0.011), 0.35),
    'screw': ((0.55, 0.56, 0.57), 0.35, 1.0),
    'metal': ((0.60, 0.61, 0.62), 0.3, 1.0),
    'grip': ((0.03, 0.03, 0.033), 0.5),
    'black': ((0.01, 0.01, 0.011), 0.5),
    'rubber': ((0.012, 0.012, 0.013), 0.85),
    'red': ((0.55, 0.03, 0.02), 0.4),
    'blue': ((0.03, 0.12, 0.55), 0.4),
    'green': ((0.04, 0.35, 0.06), 0.4),
    'yellow': ((0.80, 0.55, 0.02), 0.4),
    'white': ((0.75, 0.75, 0.72), 0.4),
    'console': ((0.05, 0.05, 0.055), 0.6),
    'seat': ((0.45, 0.38, 0.30), 0.55),          # 革の座席（明るい茶）
    'pedal': ((0.08, 0.08, 0.085), 0.5, 0.6),
    'strap': ((0.05, 0.05, 0.06), 0.85),
    'suit': ((0.045, 0.06, 0.10), 0.9),          # 紺のシャツ
    'suit2': ((0.20, 0.20, 0.18), 0.9),
    'shoe': ((0.03, 0.03, 0.03), 0.6),
    'placard': ((0.75, 0.75, 0.70), 0.5),
    'glass': ((0.02, 0.02, 0.025), 0.05),
}

# 2026-12-17：外形を実機の写真に合わせて客室の床・天井が約 0.2 m 上がったので、内装（窓枠と内壁を除く）を DY だけ上げる
DY = 0.18
EYE = V((-0.34, 0.50, -2.82))   # DY を足す前の目の位置（足した後 0.68：屋根まで約 35 cm、機首越しに前が見える）
SEAT_DY = 0.12                  # 座席を上げた分（目を 0.30 → 0.50 に上げたので体も上げる。膝が操縦輪の軸に当たらない所まで）
PANEL_ORIGIN = V((0, 0.10, -3.40))     # DY を足すと 0.28：グレアシールドの上（約 0.45）が風防の下の縁のすぐ下
PANEL_TILT = math.radians(14)


def section(z):
    rx, yt, yb = HJ.fuse_at(z)
    yc = yb + 0.52 * (yt - yb)
    return rx, yc, yt - yc, yc - yb, HJ.e_top(z), 2.3


def yoke(name, pivot, M):
    """操縦輪（ヨーク）：計器盤の下から手前へ出た軸と、左右に角の付いた輪。cockpit.gd は stick と同じに動かす
    （ピッチはローカル X、ロールはローカル Z まわり）。"""
    root = P.empty(name, pivot)
    hub = V(pivot) + V((0, 0.04, 0.22))
    col = C.tube(name + '_column', [V(pivot), hub], 0.018, 12, M['metal'])
    P.link(col, root)
    out = [root, col]
    bar = C.box(name + '_bar', 0.30, 0.035, 0.03, M['grip'], bevel=0.008)
    P.place(bar, hub)
    P.link(bar, root)
    out.append(bar)
    for side in (-1, 1):
        h = C.tube(f'{name}_horn_{"R" if side > 0 else "L"}', [hub + V((side * 0.14, 0, 0)), hub + V((side * 0.16, 0.10, 0.01)), hub + V((side * 0.15, 0.14, 0.015))], 0.016, 10, M['grip'])
        P.link(h, root)
        out.append(h)
    badge = C.cylinder(name + '_badge', 0.03, 0.012, 20, M['console'], axis='z')
    P.place(badge, hub + V((0, 0.0, 0.02)))
    P.link(badge, root)
    out.append(badge)
    gr = P.empty('grip_R' if name == 'stick' else 'grip_' + name, hub + V((0.15, 0.08, 0.01)))
    P.link(gr, root)
    out.append(gr)
    return out


# 窓の内側の縁（窓枠の内張り）。外形の窓は胴体の面ごとにガラスにするので、縁が面の大きさのギザギザになる
# （外からは黒い塗りに隠れるが、室内からは見える）。その上に、角を丸めた滑らかな形の帯を内側から貼って隠す。
TRIM_IN = 0.040       # 帯の窓側の縁：win_d がこの値の線（ガラスの面は win_d > 0.01、面の大きさは約 5 cm）
TRIM_OUT = -0.05      # 帯の外側の縁（黒い塗り win_d > -0.02 の外まで）
TRIM_ROUND = 0.015    # 角の丸み [m]（4 つの縁までの距離を滑らかな最小値でまとめる）
TRIM_POST = 0.025     # 風防の真ん中の柱：中心線から窓側の縁まで TRIM_IN - TRIM_POST ≒ 4 cm
TRIM_SCALE = 0.935    # 内壁（0.955、原点まわりに縮める）より 1〜2 cm 内側（近すぎると窓の下の縁で内壁が手前に出る）
TRIM_CENTER = {'front': (-3.86, 0.41), 'side': (-3.24, 0.65)}  # 窓ごとの中ほど（z, 真上からの角度。_trim_d が最大の所の近く）。ここから放射状に縁を探す


def _trim_d(z, a, part):
    """片側の窓（part='front' は風防、'side' は側窓）の内側までの距離のめやす（角を丸めた win_d と、中心線の柱）。
    a は真上からの角度（負は反対側へ越えた所）。風防と側窓は柱で分かれているので、窓ごとに縁を探す（ひと続きだと放射状に探せない）。"""
    p = HJ.fuse_point(z, math.pi / 2 - abs(a))
    t = [float(x) for x in HJ.win_terms(z, p.y, HJ.normal_y(z, abs(a)))]
    t.append(a * HJ.fuse_at(z)[0] + TRIM_POST)
    zp = float(HJ.post_z(p.y))
    t.append((zp - z if part == 'front' else z - zp) - HJ.POST_HW)
    k = TRIM_ROUND
    m = min(t)
    return m - k * math.log(sum(math.exp(-(x - m) / k) for x in t))


def _ray_hit(dz, da, c, part, t0=0.0, t1=2.0):
    """窓の中ほどから (dz, da) の向きに進み、_trim_d が c になる所（二分法）。"""
    z0, a0 = TRIM_CENTER[part]
    f = lambda t: _trim_d(z0 + dz * t, a0 + da * t, part) - c
    if f(t0) < 0:
        return None
    lo, hi = t0, t1
    while f(hi) > 0:
        hi *= 1.5
    for _ in range(40):
        mid = (lo + hi) / 2
        lo, hi = (mid, hi) if f(mid) > 0 else (lo, mid)
    return lo          # 窓側に残る方（屋根の後ろの縁のような段差でも内側の値を返す）


def window_trim(M, n=360):
    """左右の窓の内側の縁の帯。中心から放射状に、窓側の縁（TRIM_IN）と外側の縁（TRIM_OUT）を探して帯にする。"""
    objs = []
    for part in ('front', 'side'):
        objs += _trim_part(M, part, n)
    return objs


def _trim_part(M, part, n):
    zc, ac = TRIM_CENTER[part]
    r = HJ.fuse_at(zc)[0]
    pairs = []
    for k in range(n):
        th = 2 * math.pi * k / n
        dz, da = math.cos(th), math.sin(th) / r      # z と弧の長さで等方的な向き
        ti = _ray_hit(dz, da, TRIM_IN, part)
        to = _ray_hit(dz, da, TRIM_OUT, part, t0=ti)
        pairs.append(((zc + dz * ti, ac + da * ti), (zc + dz * to, ac + da * to)))

    def pt(z, a, side):
        q = HJ.fuse_point(z, math.pi / 2 - a)
        yc = HJ.fuse_point(z, 0.0).y
        return sim(side * q.x * TRIM_SCALE, yc + (q.y - yc) * TRIM_SCALE, z)
    objs = []
    for side in (1, -1):
        rows = [[pt(*a, side), pt(*b, side)] for a, b in pairs]
        rows.append(rows[0])
        if side < 0:
            rows = [list(reversed(rw)) for rw in rows]
        ob = C.grid_mesh(f'window_trim_{part}_{"R" if side > 0 else "L"}', rows, closed_u=False, mats=[M['frame']])
        bpy.context.scene.collection.objects.link(ob)
        P.solidify(ob, 0.004, 0)
        objs.append(ob)
    return objs


def _phi_at(z, y):
    """胴体の断面で高さ y になる真上からの角度（上半分、二分法）。"""
    lo, hi = 0.0, math.pi / 2
    for _ in range(40):
        mid = (lo + hi) / 2
        lo, hi = (mid, hi) if HJ.fuse_point(z, math.pi / 2 - mid).y > y else (lo, mid)
    return lo


def window_posts(M, n=24):
    """風防と側窓の間の柱（外形の post_d と同じ位置）を内側から見せる帯。外形の柱は室内ビューでは裏面で描かないため。"""
    objs = []
    w = HJ.POST_HW + 0.015
    for side in (1, -1):
        rows = []
        for k in range(n + 1):
            y = 0.44 + (0.97 - 0.44) * k / n
            zc = float(HJ.post_z(y))
            row = []
            if min(_phi_at(zc - w, y), _phi_at(zc + w, y)) < 0.45:
                break          # 屋根の近く（外形でも柱は屋根の不透明な所に入る）。中心線へ回り込ませない
            for dz in (-w, w):
                z = zc + dz
                a = _phi_at(z, y)
                q = HJ.fuse_point(z, math.pi / 2 - a)
                yc = HJ.fuse_point(z, 0.0).y
                row.append(sim(side * q.x * TRIM_SCALE, yc + (q.y - yc) * TRIM_SCALE, z))
            rows.append(row if side > 0 else row[::-1])
        ob = C.grid_mesh(f'window_post_{"R" if side > 0 else "L"}', rows, closed_u=False, mats=[M['frame']])
        bpy.context.scene.collection.objects.link(ob)
        P.solidify(ob, 0.004, 0)
        objs.append(ob)
    return objs


def build():
    M = P.materials(COLORS)
    objs = []
    # 内壁は機首の先まで（風防の前の縁は目より高く、その前の機首は外からは見えない。胴体の内側の白い面が見えていた）。
    # グレアシールドより前は暗い色
    o, _ = P.shell_rim_frame(HJ, M, (-6.0, -2.2), frame_w=0.07, floor_y=-0.20, bulkhead_z=-4.05, bulkhead_top=0.38,
                             fuse_res=(12, 80, 140), dark_before_z=-4.10)
    objs += o
    objs += window_trim(M)
    objs += window_posts(M)
    fixed = {ob.name for ob in objs}            # 胴体から作った内壁・隔壁・窓枠は動かさない
    F = P.PanelFrame(PANEL_ORIGIN, PANEL_TILT)
    rot = F.rot()

    # ---- 計器盤：大きな画面 3 枚（左右に主飛行表示、真ん中に地図と多機能）、下に予備の計器
    plate, _ = P.panel_plate('panel_plate', F, section, -0.20, 0.13, M['panel'], margin=0.02, top_round=0.08)
    objs.append(plate)
    objs += P.glareshield('glareshield', F, section, 0.13, -4.05, M['hood'], overhang=0.08, rise=0.02, drop_front=0.15)
    for nm, u in (('pfd', -0.40), ('mfd', 0.0), ('pfd2', 0.40)):
        objs += P.bezel_rect(f'bezel_{nm}', F, u, -0.035, 0.31, 0.20, M, depth=0.012, lip=0.008)
        objs.append(P.empty(f'scr_{nm}_290x185', F.p(u, -0.035, 0.013), rot=rot))
    objs += P.bezel_round('bezel_asi', F, -0.20, -0.165, 0.057 * 0.9, M)
    objs.append(P.empty('inst_asi_57', F.p(-0.20, -0.165, 0.001), rot=rot))
    objs += P.bezel_round('bezel_alt', F, 0.20, -0.165, 0.057 * 0.9, M)
    objs.append(P.empty('inst_alt_57', F.p(0.20, -0.165, 0.001), rot=rot))
    for k in range(8):
        objs += P.toggle(f'switch_{k}', F, -0.10 + k * 0.028, -0.165, M, up=k % 3 != 1)
    # 脚のレバー（車輪の形の握り）は計器盤の右寄り
    objs += P.lever('gear_lever', F.p(0.60, -0.12, 0.01), V((0, 0.2, 1)), 0.06, M, M['white'], handle='ball', ball_r=0.016)
    # グレアシールドの自動操縦の操作パネル
    ap = C.box('autopilot_panel', 0.46, 0.04, 0.05, M['console'], bevel=0.005)
    P.place(ap, F.p(0.0, 0.135, 0.02))
    objs.append(ap)
    for k in range(10):
        objs += P.knob(f'ap_btn_{k}', F, -0.20 + k * 0.045, 0.135, 0.008, 0.005, M['black'], cap=M['white'])

    # ---- 中央のペデスタル：スロットル 2 本（throttle）・フラップ（brake_lever）・タッチパネル
    ped = C.box('pedestal', 0.24, 0.30, 0.55, M['console'], bevel=0.01)
    P.place(ped, V((0.0, -0.32, -3.05)))
    objs.append(ped)
    th = P.lever('throttle', V((-0.03, -0.17, -3.02)), V((0, 1, 0.35)), 0.11, M, M['black'], handle='grip',
                 slot=(V((-0.03, -0.172, -3.02)), (0.03, 0.01, 0.14)))
    objs += th
    rod2 = C.tube('throttle_rod_2', [V((0.03, -0.17, -3.02)), V((0.03, -0.17, -3.02)) + V((0, 1, 0.35)).normalized() * 0.11], 0.0055, 8, M['metal'])
    P.link(rod2, th[0])
    h2 = C.tube('throttle_handle_2', [V((0.03, -0.17, -3.02)) + V((0, 1, 0.35)).normalized() * 0.10, V((0.03, -0.17, -3.02)) + V((0, 1, 0.35)).normalized() * 0.17], 0.014, 12, M['black'])
    bpy.context.scene.collection.objects.link(h2)
    P.link(h2, th[0])
    objs += [rod2, h2]
    objs += P.lever('brake_lever', V((0.09, -0.17, -3.00)), V((0, 1, 0.2)), 0.07, M, M['white'], handle='T',
                    slot=(V((0.09, -0.172, -3.00)), (0.02, 0.01, 0.12)))
    objs += P.lever('trim_lever', V((-0.09, -0.17, -2.90)), V((0, 1, 0.0)), 0.03, M, M['black'], handle='ball', ball_r=0.012)

    # ---- 操縦輪とペダル（左右の席）、座席
    pedals = []
    for seat, sx in (('', -0.34), ('_2', 0.34)):
        objs += yoke('stick' + seat, V((sx, -0.08, -3.38)), M)
        for i, side in enumerate((-1, 1)):
            pp = P.pedal(f'pedal_{"LR"[i]}{seat}', V((sx + side * 0.11, -0.62, -3.75)), M)
            objs += pp
            if seat == '':
                pedals.append(pp[0])
        seat_pan = C.box('seat_pan' + seat, 0.48, 0.10, 0.50, M['seat'], bevel=0.04)
        P.place(seat_pan, V((sx, -0.42 + SEAT_DY, -2.62)))
        back = C.box('seat_back' + seat, 0.50, 0.75, 0.10, M['seat'], bevel=0.04)
        back.rotation_euler = (0.22, 0, 0)
        P.place(back, V((sx, -0.02 + SEAT_DY, -2.32)), back.rotation_euler.to_matrix().to_4x4())
        head = C.box('seat_head' + seat, 0.28, 0.20, 0.10, M['seat'], bevel=0.04)
        P.place(head, V((sx, 0.45 + SEAT_DY, -2.22)))
        objs += [seat_pan, back, head]

    # ---- 自分（左席）の体と、副操縦士（右席）の脚
    objs += P.legs('self', V((-0.34, -0.34 + SEAT_DY, -2.72)), 0.13, V((-0.34, -0.20 + SEAT_DY * 0.6, -3.22)), V((-0.34, -0.58, -3.66)), M, pedal_parents=pedals)
    objs += P.torso('self_torso', V((-0.34, 0.02 + SEAT_DY, -2.70)), (0.19, 0.27, 0.13), M)
    objs += P.harness('harness', V((-0.34, -0.12 + SEAT_DY, -2.84)), [V((-0.56, -0.32 + SEAT_DY, -2.64)), V((-0.12, -0.32 + SEAT_DY, -2.64))],
                      [V((-0.44, 0.28 + SEAT_DY, -2.66)), V((-0.24, 0.28 + SEAT_DY, -2.66))], M)
    M2 = dict(M, suit=M['suit2'])
    objs += P.legs('copilot', V((0.34, -0.34 + SEAT_DY, -2.72)), 0.13, V((0.34, -0.20 + SEAT_DY * 0.6, -3.22)), V((0.34, -0.58, -3.66)), M2)
    objs.append(P.empty('shoulder_R', V((EYE.x + 0.17, EYE.y - 0.24, EYE.z + 0.06))))
    objs.append(P.empty('eye', EYE))
    for ob in bpy.context.scene.objects:
        if ob.parent is None and ob.name not in fixed:
            ob.location.z += DY                      # Blender の Z ＝ シムの y（上）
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
    P.finish('cockpit_hondajet', objs, os.path.join(a.out, 'cockpit_hondajet.glb'), 'blender/cockpit/hondajet_cockpit.py')
    if a.blend:
        bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(a.blend))


if __name__ == '__main__':
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
    main(argv)
    sys.stdout.flush()
    os._exit(0)
