"""操縦席に座ったパイロット（MakeHuman の人体、CC0）を機体ごとに作り、godot/data/models/pilots_<機体>.glb に書き出す。

機体の glb にある簡単な人形（pilot_1・pilot_2：胴と頭だけ）の代わりに、Godot の AircraftVisual が
同じ名前のノードの下へこの人を差し込みます（詳細モデルのときだけ。遠くの _lod1 は従来の人形のまま）。
根元の位置は機体スクリプトの cabin() に渡す腰の位置と同じ、子はその相対です。

手足の置き場所は blender/cockpit/*_cockpit.py の目（EYE）・脚（P.legs）・操縦桿（P.stick の握り）に合わせています。
内装の数字を変えたらここも直してください。

  python blender/pilots.py --out godot/data/models [--only duo_discus_t] [--render renders/pilots.png]
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import bpy  # noqa: E402
from mathutils import Vector  # noqa: E402

import common as C  # noqa: E402
import human as H  # noqa: E402


def V(*a):
    return Vector(a)


def stick_grip(pivot, length, bend, grip_len=0.11):
    """P.stick の握りの中ほど（grip_R の目印と同じ）。"""
    return V(*pivot) + V(0, length + grip_len * 0.45, bend)


def lever_tip(pivot, direction, length):
    return V(*pivot) + V(*direction).normalized() * length


def shifted(seat, d):
    """前席の寸法を後席などへずらす。"""
    out = dict(seat)
    for k in ('root', 'hip', 'eye', 'knee', 'ankle', 'grip_R', 'hand_L'):
        if out.get(k) is not None:
            out[k] = V(*out[k]) + V(*d)
    return out


def seat(root, eye, hip_z, knee, ankle, knee_dx, **kw):
    """root：cabin() の腰の位置。腰の関節は座面（root.y − 0.135）の 9 cm 上、前後は hip_z。"""
    s = dict(root=V(*root), eye=V(*eye), hip=V(root[0], root[1] - 0.045, hip_z), knee=V(*knee), ankle=V(*ankle), knee_dx=knee_dx)
    s.update(kw)
    return s


# ---- 機体ごとの席 ----
def seats():
    duo = seat((0, 0.0, -2.55), (0, 0.50, -2.17), -2.45,       # 外形では背もたれに 40° ほど寄りかかる（内装の EYE より後ろ。頭がキャノピーに当たらないように）
                (0, 0.11, -2.90), (0, -0.21, -3.23), 0.135,
               grip_R=stick_grip((0, -0.31, -2.80), 0.43, 0.035), harness=True)
    duo2 = shifted(duo, (0, 0.08, 1.10))
    # 後席はキャノピーの後ろ寄りで低いので、少し小柄にして腰を前へずらし沈める（脚は前席の下へ）
    duo2 = shifted(duo2, (0, 0, -0.28))
    duo2.update(root=V(0, 0.08, -1.45), eye=V(0, 0.42, -1.42), hip=duo2['hip'] + V(0, -0.04, 0.0), height=1.62)
    dim = seat((-0.3, 0.12, -0.85), (-0.30, 0.66, -0.90), -0.80, (-0.30, 0.16, -1.26), (-0.30, -0.22, -1.62), 0.125,
               grip_R=stick_grip((-0.30, -0.32, -1.18), 0.46, 0.03), harness=True)
    dim2 = seat((0.3, 0.12, -0.85), (0.30, 0.66, -0.90), -0.80, (0.30, 0.16, -1.26), (0.30, -0.22, -1.62), 0.125,
                curl=(0.45, 0.45), harness=True, near=True)
    ext = seat((0.0, -0.10, 0.18), (0.0, 0.44, 0.10), 0.18, (0.0, 0.08, -0.30), (0.0, -0.26, -0.72), 0.12,
               grip_R=stick_grip((0.0, -0.36, -0.22), 0.50, 0.02), hand_L=lever_tip((-0.33, 0.05, -0.20), (0, 1, 0.3), 0.09), harness=True)
    hub = V(-0.34, -0.08, -3.38) + V(0, 0.04, 0.22)
    hj = seat((-0.34, -0.30, -2.70), (-0.34, 0.30, -2.82), -2.66, (-0.34, -0.20, -3.22), (-0.34, -0.58, -3.66), 0.13,
              grip_R=lever_tip((-0.03, -0.17, -3.02), (0, 1, 0.35), 0.14), hand_L=hub + V(-0.15, 0.12, 0.015), curl=(0.9, 1.0))
    hj2 = seat((0.34, -0.30, -2.70), (0.34, 0.30, -2.82), -2.66, (0.34, -0.20, -3.22), (0.34, -0.58, -3.66), 0.13,
               grip_R=V(0.34, -0.08, -3.38) + V(0, 0.04, 0.22) + V(0.15, 0.12, 0.015), curl=(1.0, 0.45), near=True)
    shin = seat((0.0, -0.06, -0.55), (0.0, 0.56, -0.66), -0.52, (0.0, -0.02, -1.08), (0.0, -0.40, -1.58), 0.13,
                grip_R=stick_grip((0.0, -0.48, -0.98), 0.56, 0.04), hand_L=lever_tip((-0.40, -0.02, -0.95), (0, 1, 0.3), 0.10))
    return {
        'duo_discus_t': [('pilot_1', duo, 'cloth', 'cap', 'cap'), ('pilot_2', duo2, 'cloth2', 'cap2', 'cap')],
        'super_dimona': [('pilot_1', dim, 'cloth', 'cap', 'headset'), ('pilot_2', dim2, 'cloth2', 'cap2', 'headset')],
        'extra_330': [('pilot_1', ext, 'cloth', 'cap', 'headset')],     # 前席は空席（AircraftVisual が pilot_2 を隠す）
        'hondajet': [('pilot_1', hj, 'cloth', 'cap', 'headset'), ('pilot_2', hj2, 'cloth2', 'cap2', 'headset')],
        'shinden': [('pilot_1', shin, 'cloth3', 'cap', 'helmet')],
    }


def build(model, spec):
    root = bpy.data.objects.new('pilots', None)
    bpy.context.scene.collection.objects.link(root)
    objs = [root]
    for name, s, cloth, cap, style in spec:
        s = dict(s)
        harness = s.pop('harness', False)
        near = s.pop('near', False)             # 操縦席から近くに見える隣の席の人は細かく
        figs = H.pilot(name, s, cloth=cloth, cap=cap, style=style, harness=harness, seat_detail=0.5 if near else 0.28)
        figs[0].parent = root
        objs += figs
    return root, objs


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument('--out', default='godot/data/models')
    ap.add_argument('--only', default=None)
    ap.add_argument('--render', default=None)
    ap.add_argument('--blend', default=None)
    a = ap.parse_args(argv)
    os.makedirs(a.out, exist_ok=True)
    for model, spec in seats().items():
        if a.only and model not in a.only.split(','):
            continue
        C.reset_scene()
        root, objs = build(model, spec)
        path = os.path.join(a.out, f'pilots_{model}.glb')
        C.export_glb(path, [root])
        print(f'[pilots] {model}: {C.triangle_count([root]):,} tris → {path}')
        if a.blend:
            bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(a.blend.replace('.blend', f'_{model}.blend')))
        if a.render:
            for p in C.render_props(a.render.replace('.png', f'_{model}.png'), ('front34', 'side'), 32, ground_z=-1.0):
                print('[pilots] render', p)


if __name__ == '__main__':
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
    main(argv)
    os._exit(0)
