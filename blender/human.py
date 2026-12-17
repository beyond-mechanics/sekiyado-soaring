"""座ったパイロットの人体（MakeHuman の基本メッシュ・骨格・ウェイト、CC0）。

third_party/makehuman/ の base.obj・default.mhskel・default_weights.mhw を読み、
骨を回して操縦席の姿勢（背もたれに寄りかかり、足はペダル、右手は操縦桿）にしてから
Blender のメッシュにします。骨の回し方は「立った姿勢（休みの姿勢）の世界座標での回転」を
親から順に掛ける線形ブレンドスキニングで、Blender のアーマチュアは使いません（書き出す glb は
ポーズ済みの固いメッシュ）。

座標はシム座標（右 +x、上 +y、後ろ +z、機首は -z）。MakeHuman は +z が顔の向き・単位 dm なので
y 軸まわりに 180° 回して 0.1 倍します。
"""
import json
import math
import os

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

import common as C

MH = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'third_party', 'makehuman')
HEIGHT = 1.72                       # 身長 [m]

# 顔・頭として肌の色にする骨（顔の表情用の骨は名前の頭で見分ける）
FACE_PREFIX = ('head', 'jaw', 'eye', 'levator', 'oculi', 'orbicularis', 'oris', 'risorius', 'special', 'temporalis', 'tongue')
HAND_PREFIX = ('finger', 'metacarpal')
FOOT_PREFIX = ('foot', 'toe')


# ---------- 回転 ----------
def axis_angle(axis, ang):
    a = np.asarray(axis, float)
    a = a / np.linalg.norm(a)
    x, y, z = a
    c, s = math.cos(ang), math.sin(ang)
    t = 1 - c
    return np.array([[t * x * x + c, t * x * y - s * z, t * x * z + s * y],
                     [t * x * y + s * z, t * y * y + c, t * y * z - s * x],
                     [t * x * z - s * y, t * y * z + s * x, t * z * z + c]])


def rot_between(a, b):
    """a の向きを b の向きへ回す最小の回転。"""
    a = np.asarray(a, float) / np.linalg.norm(a)
    b = np.asarray(b, float) / np.linalg.norm(b)
    v = np.cross(a, b)
    s = np.linalg.norm(v)
    c = float(np.dot(a, b))
    if s < 1e-9:
        if c > 0:
            return np.eye(3)
        p = np.cross(a, [1, 0, 0]) if abs(a[0]) < 0.9 else np.cross(a, [0, 1, 0])
        return axis_angle(p, math.pi)
    return axis_angle(v, math.atan2(s, c))


def unit(v):
    v = np.asarray(v, float)
    return v / np.linalg.norm(v)


# ---------- MakeHuman の読み込み ----------
class Body:
    """立った姿勢の人体。verts（シム座標 m）、faces（body と目）、骨（head・tail・親・ウェイト）。"""

    def __init__(self, height=HEIGHT):
        verts, faces, groups = [], [], []
        g = None
        with open(os.path.join(MH, 'base.obj'), encoding='utf-8') as f:
            for line in f:
                if line.startswith('v '):
                    verts.append([float(t) for t in line.split()[1:4]])
                elif line.startswith('g '):
                    g = line.split()[1]
                elif line.startswith('f ') and g in ('body', 'helper-l-eye', 'helper-r-eye'):
                    faces.append([int(t.split('/')[0]) - 1 for t in line.split()[1:]])
                    groups.append(g)
        v = np.array(verts) * 0.1
        v[:, 0] *= -1; v[:, 2] *= -1            # 180° 回して顔を -z へ
        used = sorted({i for fc in faces for i in fc})
        lo, hi = v[used, 1].min(), v[used, 1].max()
        s = height / (hi - lo)
        v = (v - np.array([0, lo, 0])) * s      # 足の裏が y=0
        self.v = v
        self.faces, self.face_group = faces, groups
        self.used = used
        sk = json.load(open(os.path.join(MH, 'default.mhskel'), encoding='utf-8'))
        jp = {k: v[idx].mean(axis=0) for k, idx in sk['joints'].items()}
        bones = sk['bones']
        order, seen = [], set()

        def visit(b):
            if b in seen:
                return
            p = bones[b]['parent']
            if p:
                visit(p)
            seen.add(b); order.append(b)
        for b in bones:
            visit(b)
        self.order = order
        self.parent = {b: bones[b]['parent'] for b in bones}
        self.head = {b: jp[bones[b]['head']] for b in bones}
        self.tail = {b: jp[bones[b]['tail']] for b in bones}
        wt = json.load(open(os.path.join(MH, 'default_weights.mhw'), encoding='utf-8'))['weights']
        n = len(v)
        self.bone_index = {b: i for i, b in enumerate(order)}
        W = np.zeros((n, len(order)), np.float32)
        for b, lst in wt.items():
            if b in self.bone_index:
                a = np.array(lst)
                W[a[:, 0].astype(int), self.bone_index[b]] = a[:, 1]
        tot = W.sum(axis=1)
        W[tot < 1e-6, self.bone_index['root']] = 1.0
        self.W = W / W.sum(axis=1, keepdims=True)

    def weight_of(self, prefixes):
        cols = [i for b, i in self.bone_index.items() if b.startswith(prefixes)]
        return self.W[:, cols].sum(axis=1)


# ---------- ポーズ ----------
class Pose:
    """骨ごとの回転（休みの姿勢の世界座標、骨の head まわり）と全体の平行移動。"""

    def __init__(self, body):
        self.b = body
        self.R = {}
        self.offset = np.zeros(3)
        self.G = None

    def solve(self):
        """親から順に骨の大域変換（4x4）を作る。"""
        b = self.b
        G = {}
        for n in b.order:
            h = b.head[n]
            L = np.eye(4)
            R = self.R.get(n, np.eye(3))
            L[:3, :3] = R
            L[:3, 3] = h - R @ h
            p = b.parent[n]
            G[n] = (G[p] if p else np.eye(4)) @ L
        T = np.eye(4); T[:3, 3] = self.offset
        self.G = {n: T @ g for n, g in G.items()}
        return self.G

    def point(self, bone, p):
        g = self.G[bone]
        return g[:3, :3] @ p + g[:3, 3]

    def joint(self, bone):
        """骨の head のポーズ後の位置。"""
        return self.point(self.b.parent[bone] or bone, self.b.head[bone])

    def aim(self, bone, child_point, target_dir):
        """bone の head から child_point（休みの位置）への向きを、世界の target_dir に向ける。"""
        b = self.b
        p = b.parent[bone]
        Qp = self.G[p][:3, :3] if p else np.eye(3)
        rest = child_point - b.head[bone]
        self.R[bone] = rot_between(rest, Qp.T @ np.asarray(target_dir, float))
        self.solve()

    def two_bone(self, upper, lower, end_bone, target, pole):
        """2 本の骨（上腕・前腕 / 太もも・すね）の先を target へ。関節は pole の側に曲がる。"""
        b = self.b
        A = self.joint(upper)
        L1 = np.linalg.norm(b.head[lower] - b.head[upper])
        L2 = np.linalg.norm(b.head[end_bone] - b.head[lower])
        d = np.asarray(target, float) - A
        dist = min(np.linalg.norm(d), (L1 + L2) * 0.999)
        u = unit(d)
        pv = np.asarray(pole, float) - np.dot(pole, u) * u
        pv = unit(pv)
        a = (L1 * L1 - L2 * L2 + dist * dist) / (2 * dist)
        h = math.sqrt(max(L1 * L1 - a * a, 0.0))
        K = A + u * a + pv * h
        self.aim(upper, b.head[lower], K - A)
        T = A + u * dist
        self.aim(lower, b.head[end_bone], T - self.joint(lower))

    def skin(self):
        b = self.b
        v = b.v
        out = np.zeros_like(v)
        for n, i in b.bone_index.items():
            w = b.W[:, i]
            m = w > 0
            if not m.any():
                continue
            g = self.G[n]
            out[m] += w[m, None] * (v[m] @ g[:3, :3].T + g[:3, 3])
        return out


def seated(body, hip, eye, knee, ankle, grip_R=None, hand_L=None, knee_dx=0.13, foot_dir=(0, 0.28, -1), curl=(1.0, 0.45)):
    """操縦席に座った姿勢を作る。hip・knee・ankle は左右の中心（シム座標）、eye は両目の中点、
    grip_R は右手で握る点、hand_L は左手の置き場（None ならそれぞれの太ももの上）。curl：指の握り（右、左）。"""
    b = body
    P = Pose(b)
    P.solve()
    hip, eye, knee, ankle = (np.asarray(x, float) for x in (hip, eye, knee, ankle))
    hip_c = (b.head['upperleg01.L'] + b.head['upperleg01.R']) / 2
    eye_c = (b.head['eye.L'] + b.head['eye.R']) / 2
    spine = ['spine05', 'spine04', 'spine03', 'spine02', 'spine01']
    neck = ['neck01', 'neck02', 'neck03']
    X = np.array([1.0, 0, 0])

    # 胴：根元で後ろへ倒す角度 a と、背骨を前へ丸める角度 f を、目が eye に来るように探す
    want = eye - hip
    best = None
    for a in np.linspace(-0.3, 1.1, 57):
        for f in np.linspace(0.0, 0.9, 37):
            P.R = {'root': axis_angle(X, a)}
            for s in spine:
                P.R[s] = axis_angle(X, -f / len(spine))
            for s in neck:                          # 顔はほぼ前を向くように首で戻す（少し上向き）
                P.R[s] = axis_angle(X, -(a - f) * 0.85 / len(neck))
            P.solve()
            e = (P.point('head', eye_c) - P.point('root', hip_c))
            # 目が target より上に出るのは強く嫌う（頭がキャノピーに当たる）。前後のずれは軽め
            dy = e[1] - want[1]
            err = 1.5 * max(dy, 0.0) + max(-dy, 0.0) + abs(e[2] - want[2]) + abs(e[0] - want[0]) + 0.03 * f
            if best is None or err < best[0]:
                best = (err, a, f)
    err, a, f = best
    if err > 0.03:
        print(f'[human] 目の位置のずれ {err:.2f}（倒し {a:.2f}・丸め {f:.2f}）')
    P.R = {'root': axis_angle(X, a)}
    for s in spine:
        P.R[s] = axis_angle(X, -f / len(spine))
    for s in neck:
        P.R[s] = axis_angle(X, -(a - f) * 0.85 / len(neck))
    P.solve()
    P.offset = hip - P.point('root', hip_c)
    P.solve()

    # 脚：足首をペダルへ、膝は cockpit の膝の側へ
    for side, sx in (('L', -1), ('R', 1)):
        kd = np.array([sx * knee_dx, 0, 0])
        a_t = ankle + np.array([sx * (knee_dx - 0.01), 0, 0])
        P.two_bone('upperleg01.' + side, 'lowerleg01.' + side, 'foot.' + side, a_t, knee + kd - P.joint('upperleg01.' + side))
        toe = b.head['toe3-1.' + side]
        P.aim('foot.' + side, toe, unit(foot_dir))

    # 腕：右手は操縦桿、左手は太ももの上か指定の場所
    def on_thigh(side):
        return P.joint('upperleg01.' + side) * 0.4 + P.joint('lowerleg01.' + side) * 0.6 + np.array([0.0, 0.075, 0.0])
    grip_R = on_thigh('R') if grip_R is None else np.asarray(grip_R, float)
    hand_L = on_thigh('L') if hand_L is None else np.asarray(hand_L, float)
    for side, sx, tgt in (('R', 1, grip_R), ('L', -1, hand_L)):
        wrist_t = tgt + np.array([0, -0.01, 0.075])          # 手首は握る点の少し手前
        P.two_bone('upperarm01.' + side, 'lowerarm01.' + side, 'wrist.' + side, wrist_t,
                   np.array([sx * 0.7, -0.5, 0.5]))
        # 手の甲を上・外へ：手首から中指の付け根を、前腕の延長から少し下へ
        fore = unit(wrist_t - P.joint('lowerarm01.' + side))
        P.aim('wrist.' + side, b.head['finger3-1.' + side], unit(fore + np.array([0, -0.35, 0])))
        # 指を握る（右手は操縦桿、左手は軽く）
        k = curl[0] if side == 'R' else curl[1]
        across = unit(b.head['finger5-1.' + side] - b.head['finger2-1.' + side])
        palm = b.head['finger1-3.' + side] - b.head['finger3-1.' + side]
        tip = b.tail['finger3-3.' + side] - b.head['finger3-1.' + side]
        sgn = 1.0 if np.dot(np.cross(across, tip), palm) > 0 else -1.0
        for fi in (2, 3, 4, 5):
            for j, ang in ((1, 0.9), (2, 1.0), (3, 0.7)):
                P.R[f'finger{fi}-{j}.{side}'] = axis_angle(across, sgn * ang * k)
        P.solve()
    return P


# ---------- メッシュ ----------
def _labels(body):
    """頂点ごとの区分：0 服、1 肌、2 靴、3 髪（帽子をかぶらない人用）、4 目。"""
    b = body
    lab = np.zeros(len(b.v), np.int8)
    v = b.v
    # 首：襟の線（neck02 の付け根の高さ）より上は肌。重みの多数決だと襟がぎざぎざになるので高さで切る
    neck_all = b.weight_of(FACE_PREFIX) + b.weight_of(('neck',))
    collar_y = b.head['neck02'][1]
    lab[(neck_all > 0.4) & (v[:, 1] > collar_y)] = 1
    lab[b.weight_of(FACE_PREFIX) > 0.5] = 1
    # 手：手首の関節より先（前腕の向きに測る）
    for side in ('L', 'R'):
        w0 = b.head['wrist.' + side]
        d = unit(w0 - b.head['lowerarm01.' + side])
        arm = b.weight_of(HAND_PREFIX + ('wrist.' + side, 'lowerarm'))
        near = np.linalg.norm(v - w0, axis=1) < 0.25
        lab[near & (arm > 0.5) & ((v - w0) @ d > 0.005)] = 1
    lab[(b.weight_of(FOOT_PREFIX) > 0.3) & (v[:, 1] < b.head['foot.L'][1] - 0.015)] = 2     # 靴（足首で水平に切る）
    # 髪：頭の上と後ろ（額・顔・耳の前は除く）
    eye_c = (b.head['eye.L'] + b.head['eye.R']) / 2
    head = b.weight_of(('head',)) > 0.5
    top = v[:, 1] > eye_c[1] + 0.045
    back = (v[:, 2] > eye_c[2] + 0.085) & (v[:, 1] > eye_c[1] - 0.06)
    forehead = (v[:, 2] < eye_c[2] + 0.03) & (v[:, 1] < eye_c[1] + 0.075)
    lab[head & (top | back) & ~forehead] = 3
    return lab


def _materials(style):
    m = {
        'cloth': C.principled('pilot_cloth', (0.10, 0.13, 0.20), rough=0.9),
        'cloth2': C.principled('pilot_cloth2', (0.20, 0.20, 0.18), rough=0.9),
        'cloth3': C.principled('pilot_cloth3', (0.22, 0.20, 0.13), rough=0.9),     # 震電：茶色がかった飛行服
        'skin': C.principled('pilot_skin', (0.55, 0.38, 0.28), rough=0.6),
        'shoes': C.principled('pilot_shoes', (0.03, 0.03, 0.03), rough=0.7),
        'hair': C.principled('pilot_hair', (0.025, 0.02, 0.018), rough=0.75),
        'eye': C.principled('pilot_eye', (0.02, 0.02, 0.02), rough=0.2),
        'cap': C.principled('pilot_cap', (0.80, 0.80, 0.76), rough=0.7),
        'cap2': C.principled('pilot_cap2', (0.55, 0.06, 0.05), rough=0.7),
        'lens': C.principled('pilot_lens', (0.01, 0.012, 0.015), rough=0.08, metal=0.3),
        'frame': C.principled('pilot_glasses', (0.02, 0.02, 0.02), rough=0.4),
        'leather': C.principled('pilot_leather', (0.16, 0.08, 0.035), rough=0.6),
        'headset': C.principled('pilot_headset', (0.04, 0.045, 0.05), rough=0.5),
        'harness': C.principled('pilot_harness', (0.05, 0.06, 0.09), rough=0.8),
    }
    return m


_BODY = {}


def body(height=HEIGHT):
    if height not in _BODY:
        _BODY[height] = Body(height)
    return _BODY[height]


def _tube(name, pts, r, seg, mat):
    ob = C.tube(name, [Vector(tuple(float(t) for t in p)) for p in pts], r, seg, mat)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def _mesh_from(name, verts, faces, mats, face_mat):
    me = bpy.data.meshes.new(name)
    me.from_pydata([C.sim(*p) for p in verts], [], faces)
    for m in mats:
        me.materials.append(m)
    for p, k in zip(me.polygons, face_mat):
        p.material_index = k
        p.use_smooth = True
    me.validate()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def _sphere(name, center, radii, mat, seg=16, rings=8, cut_below=None, M=None):
    """楕円体（cut_below：中心からの高さ比でこれより下を切る＝帽子のお椀）。M（4x4、シム座標）で頭に付ける。"""
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=seg, v_segments=rings, radius=1.0)
    if cut_below is not None:
        bmesh.ops.delete(bm, geom=[v for v in bm.verts if v.co.z < cut_below - 1e-4], context='VERTS')
    for v in bm.verts:       # bmesh の z が上 → シム座標の y
        p = np.array([v.co.x * radii[0], v.co.z * radii[1], -v.co.y * radii[2]]) + center
        if M is not None:
            p = M[:3, :3] @ p + M[:3, 3]
        v.co = C.sim(*p)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me); bm.free()
    for p in me.polygons:
        p.use_smooth = True
    me.materials.append(mat)
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    if cut_below is not None:
        mod = ob.modifiers.new('thick', 'SOLIDIFY'); mod.thickness = 0.006; mod.offset = 1
    return ob


def _head_frame(body):
    """頭の寸法（休みの姿勢）：目の中点、頭頂、頭の中心、左右の幅、後頭部。"""
    b = body
    v = b.v
    head = (b.weight_of(('head',)) > 0.5)
    hv = v[head]
    eye_c = (b.head['eye.L'] + b.head['eye.R']) / 2
    top = hv[:, 1].max()
    cx = 0.0
    half_w = np.abs(hv[hv[:, 1] > eye_c[1], 0]).max()
    back = hv[:, 2].max()
    front = hv[hv[:, 1] > eye_c[1] + 0.03, 2].min()
    cz = (back + front) / 2
    return dict(eye=eye_c, top=top, cx=cx, cz=cz, half_w=half_w, back=back, front=front,
                eye_half=abs(b.head['eye.L'][0] - b.head['eye.R'][0]) / 2)


def _accessories(name, body, P, style, m, cap_mat):
    """帽子・サングラス・ヘッドセットなど（休みの頭に合わせて作り、頭の骨の変換で動かす）。"""
    hf = _head_frame(body)
    G = P.G['head']
    out = []
    e = hf['eye']
    hw = hf['half_w']
    cy = hf['top'] - 0.095                          # 頭の丸みの中心の高さ
    cz = hf['cz']
    depth = (hf['back'] - hf['front']) / 2
    if style in ('cap', 'headset'):
        if style == 'cap':
            out.append(_sphere(name + '_cap', np.array([0, cy, cz]), (hw + 0.012, 0.112, depth + 0.012), cap_mat, 20, 10, cut_below=0.08, M=G))
            vis = _sphere(name + '_visor', np.array([0, cy + 0.035, hf['front'] - 0.035]), (hw * 0.85, 0.012, 0.07), cap_mat, 14, 4, M=G)
            out.append(vis)
        # ヘッドセット（動力機）：頭頂のバンドと左右の耳当て
        if style == 'headset':
            arc = [np.array([math.sin(t) * (hw + 0.022), cy + math.cos(t) * 0.12 - 0.005, cz + 0.01]) for t in np.linspace(-1.75, 1.75, 15)]
            out.append(_tube(name + '_band', [G[:3, :3] @ p + G[:3, 3] for p in arc], 0.008, 8, m['headset']))
            for sx in (-1, 1):
                out.append(_sphere(f'{name}_ear_{"LR"[sx > 0]}', np.array([sx * (hw + 0.018), e[1] - 0.02, cz + 0.01]), (0.022, 0.045, 0.04), m['headset'], 12, 6, M=G))
            mic = _tube(name + '_mic', [G[:3, :3] @ p + G[:3, 3] for p in (
                np.array([-(hw + 0.03), e[1] - 0.03, cz]), np.array([-(hw * 0.7), e[1] - 0.085, hf['front'] + 0.01]),
                np.array([-0.025, e[1] - 0.10, hf['front'] - 0.015]))], 0.004, 6, m['headset'])
            out.append(mic)
    elif style == 'helmet':
        # 革の飛行帽（耳まで覆う）と額に上げたゴーグル
        out.append(_sphere(name + '_helmet', np.array([0, cy - 0.005, cz]), (hw + 0.016, 0.125, depth + 0.016), m['leather'], 20, 10, cut_below=-0.25, M=G))
        for sx in (-1, 1):
            out.append(_sphere(f'{name}_goggle_{"LR"[sx > 0]}', np.array([sx * hf['eye_half'], e[1] + 0.065, hf['front'] - 0.005]), (0.026, 0.02, 0.012), m['lens'], 12, 6, M=G))
    if style in ('cap', 'headset'):
        # サングラス
        for sx in (-1, 1):
            out.append(_sphere(f'{name}_lens_{"LR"[sx > 0]}', np.array([sx * hf['eye_half'], e[1] - 0.002, e[2] - 0.022]), (0.024, 0.019, 0.006), m['lens'], 12, 6, M=G))
        out.append(_tube(name + '_glasses', [G[:3, :3] @ p + G[:3, 3] for p in (
            np.array([-(hw + 0.004), e[1] + 0.005, cz - 0.01]), np.array([-(hw - 0.01), e[1] + 0.008, e[2] - 0.01]),
            np.array([-hf['eye_half'] * 1.9, e[1] + 0.01, e[2] - 0.022]), np.array([0, e[1] + 0.008, e[2] - 0.03]),
            np.array([hf['eye_half'] * 1.9, e[1] + 0.01, e[2] - 0.022]), np.array([hw - 0.01, e[1] + 0.008, e[2] - 0.01]),
            np.array([hw + 0.004, e[1] + 0.005, cz - 0.01]))], 0.0022, 5, m['frame']))
    return out


def pilot(name, seat, cloth='cloth', cap='cap', style='cap', detail=True, harness=False, seat_detail=0.25):
    """座ったパイロット 1 人。seat：dict(hip, eye, knee, ankle, grip_R, hand_L, knee_dx)。
    戻り値：[根元の空ノード, 体, 小物...]。根元は seat['root']（旧来の pilot_figure と同じ場所）に置き、
    子の位置はその相対。"""
    b = body(seat.get('height', HEIGHT))
    P = seated(b, seat['hip'], seat['eye'], seat['knee'], seat['ankle'], seat.get('grip_R'), seat.get('hand_L'),
               seat.get('knee_dx', 0.13), seat.get('foot_dir', (0, 0.28, -1)), seat.get('curl', (1.0, 0.45)))
    pv = P.skin()
    m = _materials(style)
    lab = _labels(b)
    if style == 'helmet':
        lab[lab == 3] = 1                        # 飛行帽の下は肌（見えない）
    # 面の区分：目の面は目、ほかは頂点の区分の多数決（髪 > 肌 > 靴 > 服 の順に強い）
    mats = [m[cloth], m['skin'], m['shoes'], m['hair'], m['eye']]
    face_mat = []
    keep = []
    ankle_y = b.head['foot.L'][1]
    for fc, g in zip(b.faces, b.face_group):
        if g != 'body':
            face_mat.append(4); keep.append(fc)
            continue
        ls = [int(lab[i]) for i in fc]
        k = max(set(ls), key=lambda t: (ls.count(t), t))
        if k == 2 and min(ls) == 2 and max(b.v[i, 1] for i in fc) < ankle_y - 0.03:   # 足は靴で覆うので消す（指が出ないように）
            continue
        face_mat.append(k); keep.append(fc)
    used = sorted({i for fc in keep for i in fc})
    remap = {o: i for i, o in enumerate(used)}
    faces = [[remap[i] for i in fc] for fc in keep]
    root_pos = np.asarray(seat['root'], float)
    verts = pv[used] - root_pos
    body_ob = _mesh_from(name + '_body', verts, faces, mats, face_mat)
    # 減らす（均一に。頂点グループで顔を守ると胴が角ばる）
    dec = body_ob.modifiers.new('decimate', 'DECIMATE')
    dec.ratio = seat_detail if detail else 0.06
    # 減らした形を確定して、面を滑らかな陰影に戻す（モディファイアのままだと書き出しで角ばることがある）
    dg = bpy.context.evaluated_depsgraph_get()
    me = bpy.data.meshes.new_from_object(body_ob.evaluated_get(dg))
    body_ob.modifiers.clear()
    old = body_ob.data
    body_ob.data = me
    bpy.data.meshes.remove(old)
    for p in me.polygons:
        p.use_smooth = True
    if 'sharp_face' in me.attributes:
        me.attributes.remove(me.attributes['sharp_face'])
    P.offset = P.offset - root_pos            # 小物も根元からの相対で
    P.solve()
    acc = _accessories(name, b, P, style, m, m[cap])
    acc += _shoes(name, b, P, m['shoes'])
    if harness:
        acc += _harness(name, P, m['harness'], pv - root_pos)
    root = bpy.data.objects.new(name, None)
    bpy.context.scene.collection.objects.link(root)
    root.location = C.sim(*root_pos)
    for o in [body_ob, *acc]:
        o.parent = root
    return [root, body_ob, *acc]


def _shoes(name, b, P, mat):
    """靴：足の頂点の外接箱に合わせた楕円体を足の骨に付ける（足の面は消してある）。"""
    out = []
    lab = b.weight_of(FOOT_PREFIX) > 0.5
    for side, sx in (('L', -1), ('R', 1)):
        ank = b.head['foot.' + side]
        fv = b.v[lab & (np.sign(b.v[:, 0]) == sx) & (b.v[:, 1] < ank[1] + 0.01)]
        lo, hi = fv.min(axis=0), fv.max(axis=0)
        c = (lo + hi) / 2
        r = (hi - lo) / 2 * np.array([1.12, 0.9, 1.04]) + np.array([0.004, 0.006, 0.004])
        c[1] = lo[1] + r[1] * 0.95
        A = np.eye(4); A[:3, 3] = c
        out.append(_sphere(f'{name}_shoe_{side}', np.zeros(3), tuple(r), mat, 16, 10, M=P.G['foot.' + side] @ A))
    return out


def _on_surface(pv, p, d, gap=0.012, mask=None):
    """p から向き d に体の表面まで出した点（d の線から 3 cm 以内の頂点のうち、いちばん d の側）。"""
    rel = pv - p
    t = rel @ d
    off = np.linalg.norm(rel - np.outer(t, d), axis=1)
    m = (off < 0.03) & (t > -0.05)
    if mask is not None:
        m &= mask
    return p + d * ((t[m].max() if m.any() else 0.0) + gap)


def _harness(name, P, mat, pv):
    """グライダーの 4 点式ベルト：肩の 2 本と腰の 2 本が下腹のバックルに集まる。体の表面に沿わせる。"""
    b = P.b
    j = P.joint
    fwd = unit(P.G['spine02'][:3, :3] @ np.array([0, 0, -1.0]))
    up = unit(j('neck01') - j('spine04'))
    buckle0 = P.point('spine05', b.head['spine05']) + up * 0.04
    torso = b.weight_of(('spine', 'clavicle', 'breast', 'root', 'pelvis', 'neck01', 'shoulder')) > 0.5
    lap_m = torso | (b.weight_of(('upperleg01',)) > 0.5)
    out = []
    for side in ('L', 'R'):
        sh = j('clavicle.' + side) * 0.45 + j('upperarm01.' + side) * 0.55
        pts = []
        for t in np.linspace(0.0, 1.0, 7):
            q = sh * (1 - t) + buckle0 * t
            pts.append(_on_surface(pv, q - fwd * 0.2, fwd, mask=torso))
        out.append(_tube(f'{name}_strap_{side}', pts, 0.011, 6, mat))
        hip = j('upperleg01.' + side)
        lap = []
        for t in np.linspace(0.0, 1.0, 5):
            q = (hip + up * 0.06) * (1 - t) + buckle0 * t
            lap.append(_on_surface(pv, q - fwd * 0.2, fwd, mask=lap_m))
        out.append(_tube(f'{name}_lap_{side}', lap, 0.011, 6, mat))
    return out
