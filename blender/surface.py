"""機体表面の作り込みを焼いてテクスチャにする（AO・汚れ・虫・パネルライン・ビス・テープ）。

  surface.bake(objects, name, out_dir, size, features, keep=..., normal=True)

手順：
  1. 塗装面（ガラス・タイヤ・金属以外）に UV を展開し、全部品で 1 枚のアトラスにまとめる
  2. Cycles で「位置・法線・部品の種類・元の色・ざらつき・AO」をテクセルごとに焼く
  3. numpy で、位置と法線から汚れや線を計算する（features 関数。機体ごとに定義）
  4. 高さ（溝やビスの盛り上がり）から接空間の法線マップを Cycles で焼く
  5. 塗装面の材質を 1 つ（ベースカラー・ざらつき・法線マップ）に置き換える
glTF の標準の材質だけを使うので、three.js・Godot・UE5 のどれでも同じ見た目になります。
座標は機体の座標（シム座標：右 +x・上 +y・後ろ +z、m）で扱います。
"""
import math
import os

import bpy
import numpy as np

KEEP = ('canopy_glass', 'tire_rubber', 'hub_metal', 'steel', 'airbrake_alu', 'canopy_frame')


# ---------------- 乱数・ノイズ（ベクトル化） ----------------
def hash3(ix, iy, iz, seed=0):
    h = (ix.astype(np.int64) * 73856093) ^ (iy.astype(np.int64) * 19349663) ^ (iz.astype(np.int64) * 83492791) ^ (seed * 2654435761)
    h = (h ^ (h >> 13)) * 1274126177
    h = h ^ (h >> 16)
    return (h & 0xFFFFFF).astype(np.float64) / float(0x1000000)


def vnoise(p, seed=0):
    """3 次元の値ノイズ（0〜1）。p は (n,3)。"""
    i = np.floor(p).astype(np.int64)
    f = p - i
    u = f * f * (3 - 2 * f)
    out = 0.0
    for dx in (0, 1):
        for dy in (0, 1):
            for dz in (0, 1):
                w = (u[:, 0] if dx else 1 - u[:, 0]) * (u[:, 1] if dy else 1 - u[:, 1]) * (u[:, 2] if dz else 1 - u[:, 2])
                out = out + w * hash3(i[:, 0] + dx, i[:, 1] + dy, i[:, 2] + dz, seed)
    return out


def fbm(p, octaves=4, seed=0):
    a, s, t = 0.5, 1.0, 0.0
    for k in range(octaves):
        t = t + a * vnoise(p * s, seed + k)
        s *= 2.03
        a *= 0.5
    return t / (1 - 0.5 ** octaves)


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def dots(p, cell, prob, rmin, rmax, seed=0):
    """セルごとに 1 個までの丸い点。戻り値：(重み 0〜1、点ごとの乱数 0〜1)。"""
    q = p / cell
    i = np.floor(q).astype(np.int64)
    f = q - i
    present = hash3(i[:, 0], i[:, 1], i[:, 2], seed) < prob
    r = (rmin + (rmax - rmin) * hash3(i[:, 0], i[:, 1], i[:, 2], seed + 1)) / cell
    c = np.stack([0.5 + (hash3(i[:, 0], i[:, 1], i[:, 2], seed + 2 + k) - 0.5) * (1 - 2 * r) for k in range(3)], 1)
    d = np.linalg.norm(f - c, axis=1)
    w = smoothstep(r, r * 0.55, d) * present
    return w, hash3(i[:, 0], i[:, 1], i[:, 2], seed + 7)


def groove(d, width, depth=0.0007):
    """パネルラインの溝：中心からの距離 d（m）→（高さ, 線の濃さ）。"""
    k = smoothstep(width, 0.0, np.abs(d))
    return -depth * k, k


def blend(base, color, a):
    return base * (1 - a[:, None]) + np.asarray(color)[None, :] * a[:, None]


class Surface:
    """features 関数に渡すテクセルの情報（覆われたテクセルだけの配列）。"""

    def __init__(self, P, N, part, base, rough, ao):
        self.P, self.N, self.part = P, N, part
        self.x, self.y, self.z = P[:, 0], P[:, 1], P[:, 2]
        self.base, self.rough, self.ao = base, rough, ao
        self.height = np.zeros(len(P))
        self.metal = np.zeros(len(P))          # 金属（塗装が剥げた地金など）。glTF の metallic

    def where(self, *parts):
        return np.isin(self.part, parts)

    def paint(self, color, a, rough=None, height=None, metal=None):
        a = np.clip(a, 0, 1)
        self.base = blend(self.base, color, a)
        if rough is not None:
            self.rough = self.rough * (1 - a) + rough * a
        if metal is not None:
            self.metal = self.metal * (1 - a) + metal * a
        if height is not None:
            self.height = self.height + height * a

    def line(self, d, width=0.003, mask=1.0, dark=0.45, depth=0.0006):
        h, k = groove(d, width, depth)
        k = k * mask
        self.height = self.height + h * mask
        self.base = self.base * (1 - k[:, None] * (1 - dark))

    def screws(self, w, mask=1.0):
        """皿ビス：外周に細い溝、中心がわずかに暗い。w は dots() の重み。"""
        w = w * mask
        ring = np.clip(w * (1 - w) * 4, 0, 1)
        self.height = self.height - 0.0003 * ring
        self.base = self.base * (1 - 0.35 * ring[:, None]) * (1 - 0.08 * w[:, None])

    def bugs(self, amount, seed=11):
        """前縁の虫の跡：前を向いた面ほど多い。"""
        fwd = -self.N[:, 2]
        dens = smoothstep(0.55, 0.95, fwd) * amount
        for cell, r0, r1, s in ((0.012, 0.0012, 0.0030, seed), (0.022, 0.002, 0.0045, seed + 20)):
            w, rnd = dots(self.P, cell, 0.32 * dens, r0, r1, s)
            col = np.where(rnd[:, None] < 0.6, np.array([[0.10, 0.075, 0.04]]), np.array([[0.42, 0.36, 0.16]]))
            a = w * 0.85
            self.base = self.base * (1 - a[:, None]) + col * a[:, None]
            self.rough = self.rough * (1 - a) + 0.55 * a
            self.height = self.height + 0.00015 * w
        # 前縁全体のうっすらした黄ばみ
        self.paint((0.62, 0.58, 0.45), smoothstep(0.75, 1.0, fwd) * 0.10 * amount)

    def grime(self, a, color=(0.24, 0.20, 0.14), streak=(30.0, 30.0, 2.5), seed=31):
        """流れ方向（+z）に伸びたすじ汚れ。"""
        n = fbm(self.P * np.array(streak), 4, seed)
        k = np.clip(a * smoothstep(0.25, 0.85, n) * 1.3, 0, 1)
        self.paint(color, k, rough=0.55)

    def gelcoat(self, amount=1.0, seed=3):
        """ゲルコートのわずかなむらと、ざらつきのばらつき。"""
        n = fbm(self.P * 1.7, 4, seed) - 0.5
        self.base = self.base * (1 + 0.035 * amount * n)[:, None]
        n2 = fbm(self.P * 9.0, 3, seed + 5)
        self.rough = np.clip(self.rough + 0.05 * amount * (n2 - 0.4), 0.05, 1)


# ---------------- Blender 側 ----------------
def _targets(objects, keep):
    out = []
    for o in objects:
        for ob in [o, *o.children_recursive]:
            if ob.type != 'MESH' or ob in out or ob.name.startswith('decal_'):
                continue
            mats = [s.material for s in ob.material_slots if s.material]
            if mats and all(m.name.split('.')[0] in keep for m in mats):
                continue
            out.append(ob)
    return out


def _unwrap(targets):
    for ob in targets:
        if ob.data.users > 1:
            ob.data = ob.data.copy()
        while ob.data.uv_layers:
            ob.data.uv_layers.remove(ob.data.uv_layers[0])
        ob.data.uv_layers.new(name='UVMap')
    bpy.ops.object.select_all(action='DESELECT')
    for ob in targets:
        ob.hide_set(False)
        ob.select_set(True)
    bpy.context.view_layer.objects.active = targets[0]
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.uv.smart_project(angle_limit=math.radians(50), island_margin=0.004, area_weight=0.0, correct_aspect=True, scale_to_bounds=False)
    try:
        bpy.ops.uv.pack_islands(rotate=True, margin=0.004)
    except TypeError:
        bpy.ops.uv.pack_islands(margin=0.004)
    bpy.ops.object.mode_set(mode='OBJECT')


def _image(name, size, float_buffer=True):
    img = bpy.data.images.new(name, size, size, alpha=True, float_buffer=float_buffer)
    img.colorspace_settings.name = 'Non-Color'
    img.generated_color = (0, 0, 0, 0)
    return img


def _emit_material(name, build):
    """ノードで値を作って Emission に出す一時的な材質。build(nt) が出力ソケットを返す。"""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    out = nt.nodes.new('ShaderNodeOutputMaterial')
    em = nt.nodes.new('ShaderNodeEmission')
    nt.links.new(build(nt), em.inputs['Color'])
    nt.links.new(em.outputs[0], out.inputs['Surface'])
    return m


def _with_image_node(mat, img):
    nt = mat.node_tree
    n = nt.nodes.get('__bake__') or nt.nodes.new('ShaderNodeTexImage')
    n.name = '__bake__'
    n.image = img
    for x in nt.nodes:
        x.select = False
    n.select = True
    nt.nodes.active = n
    return n


def _bake(targets, img, kind, margin, **kw):
    for ob in targets:
        for s in ob.material_slots:
            if s.material:
                _with_image_node(s.material, img)
    bpy.ops.object.select_all(action='DESELECT')
    for ob in targets:
        ob.select_set(True)
    bpy.context.view_layer.objects.active = targets[0]
    bpy.ops.object.bake(type=kind, margin=margin, use_clear=True, **kw)
    return np.array(img.pixels[:], dtype=np.float32).reshape(-1, 4)


def _swap_all(targets, mat):
    saved = {}
    for ob in targets:
        saved[ob] = [s.material for s in ob.material_slots]
        if not ob.material_slots:
            ob.data.materials.append(mat)
            saved[ob] = None
        for s in ob.material_slots:
            s.material = mat
    return saved


def _restore(saved):
    for ob, mats in saved.items():
        if mats is None:
            ob.data.materials.clear()
            continue
        for s, m in zip(ob.material_slots, mats):
            s.material = m


def _cleanup_bake_nodes():
    for m in bpy.data.materials:
        if m.node_tree and '__bake__' in m.node_tree.nodes:
            m.node_tree.nodes.remove(m.node_tree.nodes['__bake__'])


def _srgb(x):
    x = np.clip(x, 0, 1)
    return np.where(x <= 0.0031308, 12.92 * x, 1.055 * np.power(x, 1 / 2.4) - 0.055)


def _save(name, arr, size, path, fmt, srgb=False):
    img = bpy.data.images.new(name, size, size, alpha=False)
    img.colorspace_settings.name = 'sRGB' if srgb else 'Non-Color'
    img.pixels[:] = arr.astype(np.float32).ravel()
    img.filepath_raw = path
    img.file_format = fmt
    try:
        img.save(quality=90)
    except TypeError:
        img.save()
    bpy.data.images.remove(img)
    out = bpy.data.images.load(path, check_existing=False)
    out.name = name
    out.colorspace_settings.name = 'sRGB' if srgb else 'Non-Color'
    return out


def bake(objects, name, out_dir, size, features, part_of, keep=KEEP, normal=True, ao_samples=32,
         coat=0.5, coat_rough=0.05, margin=8, hide=()):
    """objects 以下の塗装面を 1 枚のテクスチャにまとめて焼く。part_of(obj)→部品の種類（整数）。"""
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'
    sc.cycles.device = 'CPU'
    sc.cycles.samples = ao_samples
    try:
        sc.cycles.use_denoising = False
    except Exception:
        pass
    if sc.world is None:
        sc.world = bpy.data.worlds.new('bake_world')
    sc.world.light_settings.distance = 0.5
    hidden = []
    for c in hide:
        hidden.append((c, c.hide_render))
        c.hide_render = True
    targets = _targets(objects, keep)
    _unwrap(targets)
    for ob in targets:
        ob.pass_index = int(part_of(ob))
    os.makedirs(out_dir, exist_ok=True)

    # 1) 位置・法線・部品（Emission で float 画像に）
    def pos(nt):
        g = nt.nodes.new('ShaderNodeNewGeometry')
        return g.outputs['Position']

    def nor(nt):
        g = nt.nodes.new('ShaderNodeNewGeometry')
        return g.outputs['Normal']

    def tan(nt):
        t = nt.nodes.new('ShaderNodeTangent')
        t.direction_type = 'UV_MAP'
        t.uv_map = 'UVMap'
        return t.outputs['Tangent']

    def info(nt):
        oi = nt.nodes.new('ShaderNodeObjectInfo')
        cx = nt.nodes.new('ShaderNodeCombineXYZ')
        cx.inputs[1].default_value = 1.0
        nt.links.new(oi.outputs['Object Index'], cx.inputs[0])
        return cx.outputs[0]

    # 描く内容だけを調整するとき用：環境変数 SURFACE_CACHE のフォルダに Cycles の焼き結果を取っておき、次からは読むだけにする
    # （形・UV を変えたら消すこと）
    cache = os.environ.get('SURFACE_CACHE')
    cache = os.path.join(cache, f'{name}_{size}.npz') if cache else None
    if cache and os.path.exists(cache):
        maps = dict(np.load(cache))
    else:
        maps = {}
        for key, fn in (('P', pos), ('N', nor), ('T', tan), ('I', info)):
            m = _emit_material('__bake_' + key, fn)
            saved = _swap_all(targets, m)
            img = _image('__' + key, size)
            maps[key] = _bake(targets, img, 'EMIT', 0)
            _restore(saved)
            bpy.data.materials.remove(m)
            bpy.data.images.remove(img)
        # 2) 元の色・ざらつき・AO（材質はそのまま。文字の板は AO に影を落とさないよう隠す）
        decals = [d for o in objects for d in [o, *o.children_recursive] if d.name.startswith('decal_') and not d.hide_render]
        for d in decals:
            d.hide_render = True
        for key, kind, kw in (('C', 'DIFFUSE', dict(pass_filter={'COLOR'})), ('R', 'ROUGHNESS', {}), ('A', 'AO', {})):
            img = _image('__' + key, size)
            maps[key] = _bake(targets, img, kind, margin, **kw)
            bpy.data.images.remove(img)
        _cleanup_bake_nodes()
        for d in decals:
            d.hide_render = False

        if cache:
            os.makedirs(os.path.dirname(cache), exist_ok=True)
            np.savez(cache, **maps)

    cover = maps['I'][:, 1] > 0.5
    idx = np.nonzero(cover)[0]
    Pb, Nb = maps['P'][idx, :3].astype(np.float64), maps['N'][idx, :3].astype(np.float64)
    P = np.stack([Pb[:, 0], Pb[:, 2], -Pb[:, 1]], 1)            # Blender → シム座標
    N = np.stack([Nb[:, 0], Nb[:, 2], -Nb[:, 1]], 1)
    N /= np.maximum(np.linalg.norm(N, axis=1, keepdims=True), 1e-6)
    Tb = maps['T'][idx, :3].astype(np.float64)
    T = np.stack([Tb[:, 0], Tb[:, 2], -Tb[:, 1]], 1)
    T -= N * np.sum(T * N, 1, keepdims=True)
    T /= np.maximum(np.linalg.norm(T, axis=1, keepdims=True), 1e-6)
    B = np.cross(N, T)
    part = np.round(maps['I'][idx, 0]).astype(int)

    def run(p):
        s_ = Surface(p, N, part, maps['C'][idx, :3].astype(np.float64), maps['R'][idx, 0].astype(np.float64),
                     maps['A'][idx, 0].astype(np.float64))
        s_.gelcoat()
        features(s_)
        return s_

    S = run(P)
    ao = 0.35 + 0.65 * np.clip(S.ao, 0, 1) ** 1.2                    # 色に入れる AO（弱め）
    rgb = np.zeros((size * size, 3)); rough = np.full(size * size, 0.3); height = np.zeros(size * size)
    rgb[idx] = np.clip(S.base * ao[:, None], 0, 1)
    rough[idx] = np.clip(S.rough, 0.04, 1)
    height[idx] = S.height
    rgb, rough, height = _dilate(rgb, rough, height, cover, size, margin)
    metal = np.zeros(size * size)
    if np.any(S.metal > 0):
        metal[idx] = np.clip(S.metal, 0, 1)
        metal = _dilate(np.zeros((size * size, 3)), metal, np.zeros(size * size), cover, size, margin)[1]

    def rgba(c3):
        return np.concatenate([c3, np.ones((len(c3), 1))], 1)

    base_img = _save(f'{name}_base', rgba(_srgb(rgb)), size, os.path.join(out_dir, f'{name}_base.jpg'), 'JPEG', srgb=True)
    orm = np.stack([np.ones(size * size), rough, metal], 1)
    orm_img = _save(f'{name}_orm', rgba(orm), size, os.path.join(out_dir, f'{name}_orm.jpg'), 'JPEG')
    nrm_img = None
    if normal:
        # 3) 高さの勾配 → 接空間の法線マップ。位置を接線・従法線の方向に少しずらして同じ計算をし、差を取る
        eps = 0.0006
        ht, hb = run(P + eps * T).height, run(P + eps * B).height
        gx, gy = (ht - S.height) / eps, (hb - S.height) / eps
        n = np.stack([-gx, -gy, np.ones_like(gx)], 1)
        n /= np.linalg.norm(n, axis=1, keepdims=True)
        nm = np.tile(np.array([0.5, 0.5, 1.0]), (size * size, 1))
        nm[idx] = n * 0.5 + 0.5
        nm = _dilate(nm, np.zeros(size * size), np.zeros(size * size), cover, size, margin)[0]
        nrm_img = _save(f'{name}_normal', rgba(nm), size, os.path.join(out_dir, f'{name}_normal.png'), 'PNG')
    _cleanup_bake_nodes()

    # 4) 塗装面の材質を 1 つにまとめる
    mat = airframe_material(name, base_img, orm_img, nrm_img, coat, coat_rough)
    for ob in targets:
        for s in ob.material_slots:
            if s.material is None or s.material.name.split('.')[0] not in keep:
                s.material = mat
    for c, h in hidden:
        c.hide_render = h
    return mat


def _dilate(rgb, rough, height, cover, size, n):
    """島の外側へ色を広げる（ミップマップでのにじみ防止）。"""
    rgb = rgb.reshape(size, size, 3); rough = rough.reshape(size, size); height = height.reshape(size, size)
    m = cover.reshape(size, size).copy()
    for _ in range(n):
        acc = np.zeros_like(rgb); accr = np.zeros_like(rough); acch = np.zeros_like(height); cnt = np.zeros_like(rough)
        for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0)):
            mm = np.roll(m, (dy, dx), (0, 1))
            acc += np.roll(rgb, (dy, dx), (0, 1)) * mm[..., None]
            accr += np.roll(rough, (dy, dx), (0, 1)) * mm
            acch += np.roll(height, (dy, dx), (0, 1)) * mm
            cnt += mm
        grow = (~m) & (cnt > 0)
        rgb[grow] = acc[grow] / cnt[grow][:, None]
        rough[grow] = accr[grow] / cnt[grow]
        height[grow] = acch[grow] / cnt[grow]
        m = m | grow
    return rgb.reshape(-1, 3), rough.ravel(), height.ravel()


def airframe_material(name, base_img, orm_img, nrm_img, coat, coat_rough):
    m = bpy.data.materials.new(f'{name}_airframe')
    m.use_nodes = True
    nt = m.node_tree
    b = nt.nodes['Principled BSDF']
    tb = nt.nodes.new('ShaderNodeTexImage'); tb.image = base_img
    nt.links.new(tb.outputs['Color'], b.inputs['Base Color'])
    to = nt.nodes.new('ShaderNodeTexImage'); to.image = orm_img
    sep = nt.nodes.new('ShaderNodeSeparateColor') if 'ShaderNodeSeparateColor' in dir(bpy.types) else nt.nodes.new('ShaderNodeSeparateRGB')
    nt.links.new(to.outputs['Color'], sep.inputs[0])
    nt.links.new(sep.outputs[1], b.inputs['Roughness'])
    nt.links.new(sep.outputs[2], b.inputs['Metallic'])
    if nrm_img is not None:
        tn = nt.nodes.new('ShaderNodeTexImage'); tn.image = nrm_img
        nm = nt.nodes.new('ShaderNodeNormalMap')
        nt.links.new(tn.outputs['Color'], nm.inputs['Color'])
        nt.links.new(nm.outputs['Normal'], b.inputs['Normal'])
    for key in ('Coat Weight', 'Clearcoat'):
        if key in b.inputs:
            b.inputs[key].default_value = coat
            break
    for key in ('Coat Roughness', 'Clearcoat Roughness'):
        if key in b.inputs:
            b.inputs[key].default_value = coat_rough
            break
    m.diffuse_color = (0.85, 0.85, 0.83, 1)
    return m


# ---------------- 主翼のしなり用の骨 ----------------
def wing_rig(root, name, joints, parts, attach, tip_x, y_of, z_of, blend_w=0.2):
    """左右の主翼に骨 wing_L_0..3 / wing_R_0..3 を入れる。

    joints：骨の境目の |x|（根元・境目 3 つ・翼端の 5 値）。parts：側→しなるメッシュの一覧、
    attach：側→[(部品, 骨番号)]（補助翼やエアブレーキは骨に付いて一緒に動く）。
    骨のローカル Y＝翼幅方向（外向き）、ローカル Z＝上、ローカル X まわりの正の回転で翼端が上がる。
    """
    arm = bpy.data.armatures.new(name)
    ob = bpy.data.objects.new(name, arm)
    for c in root.users_collection:
        c.objects.link(ob)
    ob.parent = root
    bpy.context.view_layer.objects.active = ob
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    ob.select_set(True)
    bpy.ops.object.mode_set(mode='EDIT')
    from common import sim
    for side, s in ((-1, 'L'), (1, 'R')):
        prev = None
        for k in range(4):
            x0, x1 = joints[k], joints[k + 1]
            b = arm.edit_bones.new(f'wing_{s}_{k}')
            b.head = sim(side * x0, y_of(x0), z_of(x0))
            b.tail = sim(side * x1, y_of(x1), z_of(x1))
            b.align_roll(sim(0, 1, 0) - sim(0, 0, 0))
            if prev is not None:
                b.parent = prev
                b.use_connect = True
            prev = b
    bpy.ops.object.mode_set(mode='OBJECT')
    bpy.context.view_layer.update()

    def ramp(x, j):
        return np.clip((x - j + blend_w) / (2 * blend_w), 0, 1)

    for side, s in ((-1, 'L'), (1, 'R')):
        for part in parts[s]:
            mw = part.matrix_world.copy()
            part.parent = ob
            part.matrix_world = mw
            for k in range(4):
                part.vertex_groups.new(name=f'wing_{s}_{k}')
            co = np.array([(part.matrix_world @ v.co) for v in part.data.vertices])
            ax = np.abs(co[:, 0]) if len(co) else np.zeros(0)
            if part.name.startswith('winglet'):
                ax = np.full(len(co), tip_x + 1.0)
            w = []
            for k in range(4):
                lo = 1.0 if k == 0 else ramp(ax, joints[k])
                hi = 0.0 if k == 3 else ramp(ax, joints[k + 1])
                w.append(lo - hi)
            for k in range(4):
                g = part.vertex_groups[f'wing_{s}_{k}']
                for i in np.nonzero(w[k] > 1e-4)[0]:
                    g.add([int(i)], float(w[k][i]), 'REPLACE')
            md = part.modifiers.new('wing_flex', 'ARMATURE')
            md.object = ob
        for part, k in attach[s]:
            mw = part.matrix_world.copy()
            part.parent = ob
            part.parent_type = 'BONE'
            part.parent_bone = f'wing_{s}_{k}'
            bpy.context.view_layer.update()
            part.matrix_world = mw
    ob['bones'] = 'wing_L_0..3 / wing_R_0..3：ローカル X まわりの正の回転で翼端が上がる'
    return ob
