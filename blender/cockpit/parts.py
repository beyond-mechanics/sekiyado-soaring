"""操縦席の内装で共通に使う部品（計器盤・ベゼル・レバー・操縦桿・ペダル・脚・ハーネスなど）。

座標はシム座標（右 +x・上 +y・後ろ +z、機首は -z、単位 m）。common.sim() で Blender に渡す。
計器盤は「盤面座標」(u, v, w)：u＝右、v＝盤面に沿って上、w＝盤面から操縦者の方へ。PanelFrame で変換する。

Godot（godot/scripts/cockpit.gd）が名前で探すノード：
  inst_<種類>_<直径mm>    丸型計器の文字盤の中心（ローカル Z が盤面の外向き、Y が上）。針と文字盤は Godot が描く
  scr_<種類>_<幅mm>x<高さmm>  デジタル画面（無線機・FLARM・トランスポンダーなど）の中心
  stick / stick_2          操縦桿（原点＝付け根の支点、回転なし。ピッチはローカル X、ロールはローカル Z まわり）
  pedal_L / pedal_R（_2）   方向舵ペダル（原点＝下端の軸、ローカル X まわりに倒れる）
  brake_lever / trim_lever / throttle / prop_lever / choke  レバー（原点＝支点、ローカル X まわり）
  compass_card             コンパスのカード（原点＝回転中心、ローカル Y まわり）
  grip_R                   右手で握る位置（操縦桿のグリップ、stick の子）
  shoulder_R               右肩の位置（腕は Godot がここからグリップへ伸ばす）
"""
import math

import bmesh
import bpy
from mathutils import Matrix, Vector

import common as C
from common import sim

V = Vector


# ---------------- マテリアル ----------------
def materials(colors):
    """colors：{名前: (色, 粗さ[, 金属])}。機体ごとのスクリプトの冒頭で決める（写真が来たらそこを直す）。"""
    M = {}
    for k, spec in colors.items():
        col, rough = spec[0], spec[1]
        metal = spec[2] if len(spec) > 2 else 0.0
        M[k] = C.principled('ck_' + k, col, rough=rough, metal=metal)
    return M


def link(ob, parent=None, root=None):
    if ob.name not in bpy.context.scene.collection.objects and not ob.users_collection:
        bpy.context.scene.collection.objects.link(ob)
    if parent is not None:
        # 作ったばかりの物体は matrix_world がまだ更新されていないので、親がなければ matrix_basis（位置・回転）を使う
        mw = ob.matrix_basis.copy() if ob.parent is None else ob.matrix_world.copy()
        ob.parent = parent
        pw = parent.matrix_basis if parent.parent is None else parent.matrix_world
        ob.matrix_parent_inverse = pw.inverted()
        ob.matrix_world = mw
    return ob


def empty(name, p, parent=None, rot=None):
    e = bpy.data.objects.new(name, None)
    e.empty_display_size = 0.03
    bpy.context.scene.collection.objects.link(e)
    e.matrix_world = Matrix.Translation(sim(*p)) @ (rot if rot is not None else Matrix())
    if parent is not None:
        link(e, parent)
    return e


def mesh_from(name, verts, faces, mat=None, smooth=False, mats=None):
    """シム座標の頂点と面からメッシュ。"""
    me = bpy.data.meshes.new(name)
    me.from_pydata([sim(*v) for v in verts], [], faces)
    me.validate()
    for p in me.polygons:
        p.use_smooth = smooth
    ob = bpy.data.objects.new(name, me)
    for m in ([mat] if mat else []) + (mats or []):
        me.materials.append(m)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def place(ob, p, rot=None):
    ob.matrix_world = Matrix.Translation(sim(*p)) @ (rot if rot is not None else Matrix())
    if not ob.users_collection:
        bpy.context.scene.collection.objects.link(ob)
    return ob


def solidify(ob, t, offset=-1.0):
    m = ob.modifiers.new('thick', 'SOLIDIFY')
    m.thickness = t
    m.offset = offset
    m.use_even_offset = True
    return ob


def bevel(ob, w, seg=2, angle=40):
    m = ob.modifiers.new('bevel', 'BEVEL')
    m.width = w
    m.segments = seg
    m.limit_method = 'ANGLE'
    m.angle_limit = math.radians(angle)
    return ob


def subsurf(ob, lv=1):
    m = ob.modifiers.new('sub', 'SUBSURF')
    m.levels = lv
    m.render_levels = lv
    return ob


# ---------------- 盤面の座標 ----------------
class PanelFrame:
    """計器盤の座標系。origin（シム座標）、tilt：上端が前へ倒れる角度 [rad]。"""

    def __init__(self, origin, tilt):
        self.o = V(origin)
        self.t = tilt
        self.U = V((1, 0, 0))
        self.Vv = V((0, math.cos(tilt), -math.sin(tilt)))
        self.N = V((0, math.sin(tilt), math.cos(tilt)))

    def p(self, u, v, w=0.0):
        return self.o + self.U * u + self.Vv * v + self.N * w

    def rot(self):
        """ローカル Z＝盤面の外向き、Y＝盤面の上向きにする Blender の回転（glTF ではシム座標の同じ向き）。"""
        return Matrix.Rotation(-self.t, 4, 'X')


def inner_half_width(section, y, z, shrink=0.955):
    """胴体断面（超楕円）の内側の半幅。section(z) -> (rx, yc, H_top, H_bottom, e_top, e_bottom)。"""
    rx, yc, ht, hb, et, eb = section(z)
    if y >= yc:
        k, e = (y - yc) / ht, et
    else:
        k, e = (yc - y) / hb, eb
    if k >= 1.0:
        return 0.0
    return rx * shrink * (1.0 - k ** e) ** (1.0 / e)


def panel_plate(name, F, section, v0, v1, mat, thick=0.012, margin=0.012, max_half=None, n=18, top_round=0.05):
    """胴体の内側に沿った輪郭の計器盤。v0..v1（盤面の高さ方向）の範囲。"""
    vs = [v0 + (v1 - v0) * k / n for k in range(n + 1)]
    right = []
    for v in vs:
        p = F.p(0, v)
        hw = inner_half_width(section, p.y, p.z) - margin
        if max_half:
            hw = min(hw, max_half)
        right.append((max(hw, 0.02), v))
    # 上端の角を丸く
    hw_top, vt = right[-1]
    top = []
    m = 6
    for k in range(1, m + 1):
        a = k / m * math.pi / 2
        top.append((hw_top - top_round + top_round * math.cos(a), vt - top_round + top_round * math.sin(a)))
    outline = [(u, v) for u, v in right[:-1]] + top
    full = outline + [(-u, v) for u, v in reversed(outline)]
    verts, faces = [], []
    nf = len(full)
    for u, v in full:
        verts.append(F.p(u, v, 0.0))
    for u, v in full:
        verts.append(F.p(u, v, -thick))
    faces.append(list(range(nf)))
    faces.append(list(reversed(range(nf, 2 * nf))))
    for i in range(nf):
        j = (i + 1) % nf
        faces.append([i, nf + i, nf + j, j][::-1])
    ob = mesh_from(name, verts, faces, mat)
    bm = bmesh.new(); bm.from_mesh(ob.data)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(ob.data); bm.free()
    bevel(ob, 0.003, 2, 50)
    return ob, full


def glareshield(name, F, section, v_top, front_z, mat, overhang=0.06, rise=0.035, drop_front=0.0, n=14, rows=10, margin=0.008):
    """計器盤の上にかぶさる庇。盤面の上端から前（キャノピー前端の胴体上面）へ伸びる曲面。"""
    back = F.p(0, v_top, overhang) + V((0, rise, 0))
    out = []
    for j in range(rows + 1):
        t = j / rows
        z = back.z + (front_z - back.z) * t
        y_peak = back.y + (0.02 * math.sin(t * math.pi)) - drop_front * t * t
        hw = inner_half_width(section, y_peak - 0.08, z) - margin
        row = []
        for i in range(n + 1):
            s = -1 + 2 * i / n
            x = s * hw
            y = y_peak - 0.075 * abs(s) ** 2.4
            row.append(sim(x, y, z))
        out.append(row)
    ob = C.grid_mesh(name, out, closed_u=False, mats=[mat])
    bpy.context.scene.collection.objects.link(ob)
    solidify(ob, 0.008)
    # 庇の縁（操縦者側に巻き込んだ丸い縁）
    rim_pts = []
    for i in range(n + 1):
        s = -1 + 2 * i / n
        hw = inner_half_width(section, back.y - 0.08, back.z) - margin
        rim_pts.append(V((s * hw, back.y - 0.075 * abs(s) ** 2.4 - 0.006, back.z)))
    rim = C.tube(name + '_rim', rim_pts, 0.009, 8, mat)
    bpy.context.scene.collection.objects.link(rim)
    return [ob, rim]


# ---------------- 計器の枠 ----------------
def bezel_round(name, F, u, v, d, M, screws=True):
    """丸型計器の枠（黒いリング・ガラスの奥の黒い筒）と 4 本のビス。d：文字盤の直径 [m]。"""
    r = d / 2
    objs = []
    rows = []
    seg = 40
    prof = [(r + 0.0075, 0.0), (r + 0.0075, 0.004), (r + 0.004, 0.0075), (r, 0.0075), (r, -0.004)]
    for ri, wi in prof:
        rows.append([F.p(u + ri * math.cos(a), v + ri * math.sin(a), wi) for a in [k / seg * 2 * math.pi for k in range(seg)]])
    ob = C.grid_mesh(name, [[sim(*p) for p in row] for row in rows], closed_u=True, mats=[M['bezel']])
    bpy.context.scene.collection.objects.link(ob)
    objs.append(ob)
    if screws:
        for k in range(4):
            a = math.pi / 4 + k * math.pi / 2
            rr = r + 0.0125
            if d > 0.07:
                rr = r + 0.011
            s = C.cylinder(f'{name}_screw{k}', 0.0026, 0.003, 10, M['screw'], axis='z')
            place(s, F.p(u + rr * math.cos(a), v + rr * math.sin(a), 0.0012), F.rot())
            objs.append(s)
    return objs


def bezel_rect(name, F, u, v, w, h, M, depth=0.006, lip=0.004, screws=True):
    """四角い機器（無線機・トランスポンダー）の前面パネル。中央に画面の窓。"""
    objs = []
    fr = C.box(name, w + 2 * lip + 0.012, h + 2 * lip + 0.008, depth, M['bezel'], bevel=0.0015)
    place(fr, F.p(u, v, depth / 2), F.rot())
    objs.append(fr)
    if screws:
        for sx in (-1, 1):
            for sy in (-1, 1):
                s = C.cylinder(f'{name}_screw{sx}{sy}', 0.0022, 0.002, 8, M['screw'], axis='z')
                place(s, F.p(u + sx * (w / 2 + lip + 0.003), v + sy * (h / 2 + lip), depth + 0.0008), F.rot())
                objs.append(s)
    return objs


def knob(name, F, u, v, r, h, mat, cap=None):
    ob = C.cylinder(name, r, h, 16, mat, axis='z')
    place(ob, F.p(u, v, h / 2), F.rot())
    objs = [ob]
    if cap:
        c = C.cylinder(name + '_cap', r * 0.55, 0.0015, 12, cap, axis='z')
        place(c, F.p(u, v, h + 0.0007), F.rot())
        objs.append(c)
    return objs


def toggle(name, F, u, v, M, up=True):
    """トグルスイッチ（台座のナットとレバー）。"""
    nut = C.cylinder(name + '_nut', 0.0055, 0.004, 6, M['screw'], axis='z')
    place(nut, F.p(u, v, 0.002), F.rot())
    lev = C.cylinder(name, 0.0016, 0.018, 8, M['screw'], axis='z')
    place(lev, F.p(u, v + (0.004 if up else -0.004), 0.011), F.rot() @ Matrix.Rotation(0.35 if up else -0.35, 4, 'X'))
    return [nut, lev]


def placard(name, F, u, v, w, h, mat):
    ob = C.box(name, w, h, 0.0006, mat)
    place(ob, F.p(u, v, 0.0004), F.rot())
    return [ob]


# ---------------- 操縦装置 ----------------
def stick(name, pivot, M, length=0.50, bend=0.04, grip_len=0.11, grip_r=0.019, boot=True):
    """操縦桿。原点は床の支点。少し後ろへ曲がったパイプと、人差し指の当たるボタン付きのグリップ。"""
    root = empty(name, pivot)
    pts = [V((0, 0.0, 0)), V((0, length * 0.35, 0.0)), V((0, length * 0.7, bend * 0.6)), V((0, length, bend))]
    tubes = C.tube(name + '_tube', [p for p in pts], 0.0115, 12, M['metal'])
    tubes.location = sim(*pivot)
    link(tubes, root)
    g = C.cylinder(name + '_grip', grip_r, grip_len, 18, M['grip'], axis='y')
    gm = Matrix.Rotation(0.12, 4, 'X')
    place(g, V(pivot) + V((0, length + grip_len / 2 - 0.01, bend + 0.004)), gm)
    bm = bmesh.new(); bm.from_mesh(g.data)
    for vtx in bm.verts:          # 上ほど少し太く（握りの形）
        k = (vtx.co.z / grip_len) + 0.5
        f = 0.92 + 0.16 * math.sin(k * math.pi * 0.9)
        vtx.co.x *= f; vtx.co.y *= f
    bm.to_mesh(g.data); bm.free()
    link(g, root)
    top = C._ellipsoid(name + '_top', tuple(V(pivot) + V((0, length + grip_len - 0.012, bend + 0.01))), (grip_r * 1.08, 0.016, grip_r * 1.1), M['grip'], 14, 8)
    link(top, root)
    btn = C.box(name + '_ptt', 0.010, 0.012, 0.008, M['red'], bevel=0.002)
    place(btn, V(pivot) + V((0, length + grip_len - 0.025, bend - grip_r + 0.002)))
    link(btn, root)
    trig = C.box(name + '_trigger', 0.008, 0.03, 0.012, M['black'], bevel=0.002)
    place(trig, V(pivot) + V((0, length + grip_len * 0.45, bend - grip_r - 0.004)))
    link(trig, root)
    gr = empty('grip_R' if name == 'stick' else 'grip_' + name, V(pivot) + V((0, length + grip_len * 0.45, bend)))
    link(gr, root)
    out = [root, tubes, g, top, btn, trig, gr]
    if boot:
        # 床のゴムブーツ（固定。操縦桿が倒れても動かない）
        rows = []
        for k, (rr, yy) in enumerate([(0.07, 0.0), (0.06, 0.02), (0.045, 0.04), (0.03, 0.06), (0.018, 0.075)]):
            rows.append([sim(pivot[0] + rr * math.cos(a), pivot[1] + yy + 0.003 * math.sin(a * 6 + k), pivot[2] + rr * math.sin(a))
                         for a in [i / 24 * 2 * math.pi for i in range(24)]])
        b = C.grid_mesh(name + '_boot', rows, closed_u=True, mats=[M['rubber']])
        bpy.context.scene.collection.objects.link(b)
        out.append(b)
    return out


def lever(name, pivot, direction, length, M, handle_mat, handle='ball', slot=None, ball_r=0.019):
    """支点から direction（シム座標）へ伸びるレバー。原点＝支点、ローカル X まわりに回る（回転なしのノード）。"""
    root = empty(name, pivot)
    d = V(direction).normalized()
    tip = V(pivot) + d * length
    rod = C.tube(name + '_rod', [V(pivot), tip], 0.0055, 8, M['metal'])
    link(rod, root)
    out = [root, rod]
    if handle == 'ball':
        h = C._ellipsoid(name + '_handle', tuple(tip), (ball_r, ball_r, ball_r), handle_mat, 14, 8)
    elif handle == 'T':
        h = C.cylinder(name + '_handle', 0.009, 0.05, 14, handle_mat, axis='x')
        place(h, tip)
    else:   # 'grip'：握りやすい太い筒
        h = C.tube(name + '_handle', [tip - d * 0.01, tip + d * 0.07], 0.014, 12, handle_mat)
        bpy.context.scene.collection.objects.link(h) if not h.users_collection else None
    if not h.users_collection:
        bpy.context.scene.collection.objects.link(h)
    link(h, root)
    out.append(h)
    if slot:
        # レバーが動く溝（側壁や中央コンソールの金属板）。slot＝(中心, 大きさ(x,y,z))
        c, sz = slot
        s = C.box(name + '_slot', *sz, M['console'], bevel=0.002)
        place(s, c)
        out.append(s)
        g = C.box(name + '_gap', sz[0] * 0.25 if sz[0] < sz[2] else sz[0] * 0.8, 0.002, sz[2] * 0.8 if sz[0] < sz[2] else sz[2] * 0.25, M['black'])
        place(g, V(c) + V((0, sz[1] / 2 + 0.0008, 0)))
        out.append(g)
    return out


def pedal(name, axis_pos, M, w=0.085, h=0.16, tilt=0.35):
    """方向舵ペダル。原点＝下端の軸。"""
    root = empty(name, axis_pos)
    plate = C.box(name + '_plate', w, h, 0.012, M['pedal'], bevel=0.003)
    rot = Matrix.Rotation(-tilt, 4, 'X')
    off = V((0, math.cos(tilt) * h / 2, math.sin(tilt) * h / 2 * -1))
    place(plate, V(axis_pos) + off, rot)
    link(plate, root)
    strap = C.box(name + '_strap', w * 1.05, 0.03, 0.004, M['strap'])
    place(strap, V(axis_pos) + off * 1.45 + V((0, 0, 0.012)), rot)
    link(strap, root)
    arm = C.tube(name + '_arm', [V(axis_pos) + V((0, 0.0, -0.01)), V(axis_pos) + off * 2 + V((0, 0, -0.02))], 0.008, 8, M['metal'])
    link(arm, root)
    out = [root, plate, strap, arm]
    return out


# ---------------- 操縦者の体（室内ビューで見える範囲） ----------------
def limb(name, a, b, ra, rb, mat, seg=14):
    """a→b の円錐台（太もも・すね）。端は半球で丸める。"""
    a, b = V(a), V(b)
    t = (b - a).normalized()
    n = t.cross(V((1, 0, 0)))
    if n.length < 1e-3:
        n = t.cross(V((0, 1, 0)))
    n.normalize(); bn = t.cross(n)
    rows = []
    L = (b - a).length
    prof = []
    for k in range(4):                      # 根元の丸み
        ang = (1 - k / 4) * math.pi / 2
        prof.append((-ra * math.sin(ang), ra * math.cos(ang)))
    for k in range(7):
        f = k / 6
        r = ra + (rb - ra) * f
        r *= 1.0 + 0.06 * math.sin(f * math.pi)          # ふくらはぎ・太ももの膨らみ
        prof.append((L * f, r))
    for k in range(1, 5):
        ang = k / 4 * math.pi / 2
        prof.append((L + rb * math.sin(ang), rb * math.cos(ang) + 1e-4))
    for s, r in prof:
        c = a + t * s
        rows.append([sim(*(c + (n * math.cos(i / seg * 2 * math.pi) * 1.05 + bn * math.sin(i / seg * 2 * math.pi)) * r)) for i in range(seg)])
    ob = C.grid_mesh(name, rows, closed_u=True, cap_ends=True, mats=[mat])
    bpy.context.scene.collection.objects.link(ob)
    return ob


def shoe(name, heel, toe_dir, M):
    """靴。heel：かかとの位置、toe_dir：つま先の向き（シム座標）。"""
    d = V(toe_dir).normalized()
    c = V(heel) + d * 0.13
    ob = C._ellipsoid(name, tuple(c), (0.048, 0.05, 0.14), M['shoe'], 16, 10)
    yaw_ = math.atan2(d.x, -d.z)
    pitch = math.asin(max(-1, min(1, d.y)))
    ob.rotation_euler = (pitch, 0, -yaw_)
    sole = C._ellipsoid(name + '_sole', tuple(c + V((0, -0.035, 0))), (0.05, 0.016, 0.145), M['rubber'], 14, 6)
    sole.rotation_euler = (pitch, 0, -yaw_)
    return [ob, sole]


def legs(prefix, hip, knee_dx, knee, ankle, M, pedal_parents=None):
    """両脚。hip・knee・ankle は左右の中心（x は真ん中）、knee_dx：膝の開き。"""
    out = []
    for i, side in enumerate((-1, 1)):
        h = V(hip) + V((side * 0.10, 0, 0))
        k = V(knee) + V((side * knee_dx, 0, 0))
        a = V(ankle) + V((side * (knee_dx - 0.01), 0, 0))
        out.append(limb(f'{prefix}_thigh_{"LR"[i]}', h, k, 0.082, 0.058, M['suit']))
        out.append(limb(f'{prefix}_shin_{"LR"[i]}', k, a, 0.054, 0.04, M['suit']))
        sh = shoe(f'{prefix}_shoe_{"LR"[i]}', a + V((0, -0.03, 0.04)), V((0, 0.28, -1)), M)
        if pedal_parents:
            for s in sh:
                link(s, pedal_parents[i])
        out += sh
    return out


def strap(name, pts, w, mat, up=V((0, 1, 0))):
    """ハーネスのベルト（pts に沿った平たい帯）。"""
    rows = []
    for k, p in enumerate(pts):
        a = V(pts[max(k - 1, 0)]); b = V(pts[min(k + 1, len(pts) - 1)])
        t = (b - a).normalized()
        side = t.cross(V(up)).normalized()
        rows.append([sim(*(V(p) - side * w / 2)), sim(*(V(p) + side * w / 2))])
    me = bpy.data.meshes.new(name)
    bm = bmesh.new()
    vs = [[bm.verts.new(q) for q in r] for r in rows]
    for k in range(len(vs) - 1):
        bm.faces.new((vs[k][0], vs[k][1], vs[k + 1][1], vs[k + 1][0]))
    bm.to_mesh(me); bm.free()
    ob = bpy.data.objects.new(name, me)
    me.materials.append(mat)
    bpy.context.scene.collection.objects.link(ob)
    solidify(ob, 0.003, 0)
    return ob


def harness(prefix, buckle, lap_anchors, shoulder_anchors, M):
    """4 点式ハーネス：腰ベルト 2 本（lap_anchors：左右の付け根）と肩ベルト 2 本（shoulder_anchors：肩の上）が
    腹の上のバックルに集まる。"""
    b = V(buckle)
    out = []
    for i, side in enumerate((-1, 1)):
        a = V(lap_anchors[i])
        mid = (a + b) / 2 + V((0, 0.05, 0))
        out.append(strap(f'{prefix}_lap_{"LR"[i]}', [a, mid, b + V((side * 0.025, 0.004, 0))], 0.045, M['strap']))
        s0 = V(shoulder_anchors[i])
        m1 = s0 + (b - s0) * 0.35 + V((0, 0.03, -0.05))
        out.append(strap(f'{prefix}_sh_{"LR"[i]}', [s0, m1, b + V((side * 0.02, 0.01, -0.01))], 0.045, M['strap'], up=V((0, 0.5, -0.85))))
    bk = C.cylinder(prefix + '_buckle', 0.034, 0.012, 24, M['metal'], axis='z')
    d = (V((0, 0.5, 0)) - b)
    place(bk, b + V((0, 0.012, 0)), Matrix.Rotation(-math.pi / 2 + 0.3, 4, 'X'))
    out.append(bk)
    return out


# ---------------- キャノピーの縁 ----------------
def canopy_rim(name, edge_pts_right, M, inset=0.012):
    """操縦席の縁（白いゲルコートの丸い縁）とゴムのシール、キャノピー枠の内側（黒い帯）。
    edge_pts_right：右側の縁の点（前→後ろ）。左は鏡映して一周させる。"""
    right = [V(p) for p in edge_pts_right]
    loop = right + [V((-p.x, p.y, p.z)) for p in reversed(right)]
    # 縁を少し内側へ
    pts = []
    for p in loop:
        q = V((p.x * (1 - inset / max(abs(p.x), 0.05)) if abs(p.x) > 0.02 else p.x, p.y - 0.004, p.z))
        pts.append(q)
    pts.append(pts[0])
    lip = C.tube(name + '_lip', pts, 0.011, 10, M['gel'])
    bpy.context.scene.collection.objects.link(lip)
    seal = C.tube(name + '_seal', [p + V((0, 0.011, 0)) for p in pts], 0.006, 8, M['rubber'])
    bpy.context.scene.collection.objects.link(seal)
    return [lip, seal]


# ---------------- 胴体から作る内壁・縁・キャノピー枠 ----------------
def shell_rim_frame(mod, M, zrange, frame_w=0.075, n=48, shell_scale=0.955, floor_y=0.0, bulkhead_z=None, bulkhead_top=None, fuse_res=(8, 22, 70), dark_before_z=None):
    """機体スクリプト（mod）の胴体の形から、内壁（キャノピーの開口つき）・操縦席の縁・キャノピー枠の内側の帯を作る。
    fuse_res：内壁の元にする胴体の分割（kc, kb, rows）。胴体の面を窓にする機体は細かくしないと開口の縁が粗いギザギザになる。"""
    fuse = mod.build_fuselage(mod.materials(), *fuse_res)
    bpy.context.scene.collection.objects.link(fuse)
    shell = C.interior_shell('cockpit_shell', fuse, M['shell'], zrange, scale=(shell_scale, shell_scale, 0.995))
    bpy.data.objects.remove(fuse, do_unlink=True)
    if 'floor' in M:
        # 足元の床と側壁の下の方は暗い色（光が届かず、実機でも黒っぽい塗装や布）
        shell.data.materials.append(M['floor'])
        for f in shell.data.polygons:
            c = shell.matrix_world @ f.center
            if c.z < floor_y or (dark_before_z is not None and -c.y < dark_before_z):
                f.material_index = 1      # dark_before_z：それより前（機首の中）も暗く
    c0, c1 = mod.CANOPY
    zs = [c0 + (c1 - c0) * (1 - math.cos(k / n * math.pi)) / 2 for k in range(1, n)]
    edge, band_r = [], []
    for z in zs:
        lim = mod.canopy_limit(z)
        if lim <= 0.01:
            continue
        p = mod.fuse_point(z, math.pi / 2 - lim)
        q = mod.fuse_point(z, math.pi / 2 - max(lim - frame_w, 0.0))
        edge.append(V((p.x * shell_scale, p.y, p.z)))
        # 枠の帯（ガラスの内側に貼る黒い帯）：少し内側に
        yc = mod.fuse_point(z, 0.0).y
        k = 0.992
        band_r.append((V((p.x * k, yc + (p.y - yc) * k, z)), V((q.x * k, yc + (q.y - yc) * k, z))))
    objs = [shell]
    if bulkhead_z is not None:
        # 足元の奥の隔壁（機首の中が見えないように）。胴体断面の内側いっぱいの板
        yc = mod.fuse_point(bulkhead_z, 0.0).y
        ring = []
        for k in range(48):
            q = mod.fuse_point(bulkhead_z, k / 48 * 2 * math.pi)
            yy = yc + (q.y - yc) * shell_scale
            if bulkhead_top is not None:
                yy = min(yy, bulkhead_top)     # 上は切り落とす（風防越しに機首の外が見えるように）
            ring.append(V((q.x * shell_scale, yy, bulkhead_z)))
        bh = mesh_from('bulkhead', ring, [list(range(len(ring)))], M.get('floor', M['shell']))
        objs.append(bh)
    if not edge:
        return objs, edge          # ふくらんだキャノピーの無い機体（胴体の面が窓：ホンダジェット）は縁も枠も無し
    objs += canopy_rim('cockpit_rim', edge, M)
    for side in (1, -1):
        rows = [[sim(side * a.x, a.y, a.z), sim(side * b.x, b.y, b.z)] for a, b in band_r]
        ob = C.grid_mesh(f'canopy_frame_in_{"R" if side > 0 else "L"}', rows, closed_u=False, mats=[M['frame']])
        bpy.context.scene.collection.objects.link(ob)
        solidify(ob, 0.004, 0)
        objs.append(ob)
    return objs, edge


def torso(name, center, radii, M):
    """自分の胴体（見下ろすと見える胸・腹）。"""
    t = C._ellipsoid(name, tuple(center), tuple(radii), M['suit'], 20, 12)
    t.rotation_euler = (0.35, 0, 0)
    return [t]


def finish(root_name, objs, out_path, source):
    root = bpy.data.objects.new(root_name, None)
    bpy.context.scene.collection.objects.link(root)
    for o in objs:
        if not o.users_collection:
            bpy.context.scene.collection.objects.link(o)
        if o.parent is None and o is not root:
            o.parent = root
    root['source'] = source
    C.export_glb(out_path, [root])
    print(f'[{root_name}] {C.triangle_count([root]):,} tris → {out_path}')
    return root
