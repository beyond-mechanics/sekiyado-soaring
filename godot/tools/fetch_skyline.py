#!/usr/bin/env python3
"""関東一円の「高い建物」と駅舎の形と高さを OpenStreetMap（Overpass API）から取り、
godot/data/kanto/skyline.bin にまとめる（city_skyline.gd が読む）。

- 関東全体：高さ 25 m 以上か 8 階以上の建物、駅舎（building=train_station）、高さのある塔（man_made=tower）
- 都心・大宮・横浜などの「中心部」：高さ 12 m 以上か 4 階以上の建物まで
- 地理院のベクトルタイル（gsi_buildings.gd）には高さが無いので、同じ場所の建物はこちらの高さで描く

入力は Geofabrik の関東の抽出（kanto-latest.osm.pbf）を osmium tags-filter で建物と塔だけにしたもの（--pbf）。
Overpass API の正規表現の問い合わせは遅く、関東全体では時間切れになったので使わない。
クラウドの作業環境からは Geofabrik に届かないので GitHub Actions（fetch-skyline.yml）で動かす（pip install osmium）。
出典：© OpenStreetMap contributors（ODbL 1.0）。godot/licenses/DATA_NOTICES.md 参照。

skyline.bin の形式（リトルエンディアン）：
  "SKY1", u32 件数
  件ごと：f32 高さ[m], u8 種類(0 建物 1 駅舎 2 塔), u8 階数(0=不明), u16 頂点数 n, f32×2n（x 東・z 南、m、関宿の原点から）
"""
import argparse
import json
import math
import os
import struct
import sys
import time

LAT0, LON0 = 36.01565, 139.81657
M_LAT = 110574.0
M_LON = 111320.0 * math.cos(math.radians(LAT0))
X0, X1, Z0, Z1 = -128000.0, 96000.0, -128000.0, 128000.0
OUT = os.path.join(os.path.dirname(__file__), "..", "data", "kanto")

# 中心部（南, 西, 北, 東）：ここは低めの建物まで取る
CORE = [
    ("都区部", 35.52, 139.56, 35.82, 139.92),
    ("さいたま（大宮・浦和）", 35.83, 139.56, 35.95, 139.70),
    ("横浜・川崎", 35.43, 139.58, 35.56, 139.72),
    ("千葉", 35.57, 140.07, 35.64, 140.15),
    ("柏・松戸", 35.77, 139.89, 35.88, 140.00),
    ("春日部・越谷", 35.86, 139.74, 35.99, 139.80),
    ("古河", 36.17, 139.69, 36.21, 139.72),
    ("つくば", 36.06, 140.09, 36.10, 140.13),
    ("立川・八王子", 35.64, 139.30, 35.72, 139.42),
]


def in_core(lat, lon):
    return any(s <= lat <= n and w <= lon <= e for _, s, w, n, e in CORE)


def read_pbf(path):
    """建物（閉じた道・マルチポリゴン）と塔の外周を [(tags, [[(lat, lon), …], …])] で返す"""
    import osmium

    out = []

    class H(osmium.SimpleHandler):
        def area(self, a):
            t = a.tags
            bld = t.get("building")
            tower = t.get("man_made") == "tower"
            if not bld and not tower:
                return
            h = num(t.get("height"))
            lv = num(t.get("building:levels"))
            if bld == "train_station" or t.get("railway") == "station":
                pass
            elif tower and not bld:
                if h is None or h < 40:
                    return
            elif h is None and lv is None:
                return
            elif (h or 0) < 12 and (lv or 0) < 4:
                return
            rings = []
            try:
                for outer in a.outer_rings():
                    rings.append([(n.lat, n.lon) for n in outer])
            except Exception:
                return
            if not rings:
                return
            la, lo = rings[0][0]
            core = in_core(la, lo)
            if bld != "train_station" and not (tower and not bld) and not core and (h or 0) < 25 and (lv or 0) < 8:
                return
            out.append(({k: t.get(k) for k in ("building", "height", "building:levels", "man_made", "railway") if t.get(k)}, rings))

    H().apply_file(path, locations=True, idx="flex_mem")
    return out


def num(v):
    if v is None:
        return None
    v = v.replace(",", ".").replace("m", "").strip().split(";")[0]
    try:
        return float(v)
    except ValueError:
        return None


def to_local(lat, lon):
    return ((lon - LON0) * M_LON, -(lat - LAT0) * M_LAT)


def simplify(pts, tol=0.6):
    """Douglas–Peucker（閉じていない点列、最初と最後は残す）"""
    if len(pts) < 3:
        return pts
    a, b = pts[0], pts[-1]
    dx, dz = b[0] - a[0], b[1] - a[1]
    L = math.hypot(dx, dz) or 1e-9
    best, bi = 0.0, 0
    for i in range(1, len(pts) - 1):
        p = pts[i]
        d = abs((p[0] - a[0]) * dz - (p[1] - a[1]) * dx) / L
        if d > best:
            best, bi = d, i
    if best <= tol:
        return [a, b]
    return simplify(pts[: bi + 1], tol)[:-1] + simplify(pts[bi:], tol)


def area(p):
    return 0.5 * sum(p[i][0] * p[(i + 1) % len(p)][1] - p[(i + 1) % len(p)][0] * p[i][1] for i in range(len(p)))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--pbf", required=True, help="osmium tags-filter で絞った関東の .osm.pbf")
    args = ap.parse_args()
    feats = read_pbf(args.pbf)
    print("candidates", len(feats), flush=True)
    out = []
    kinds = [0, 0, 0]
    for t, rings in feats:
        h = num(t.get("height"))
        lv = num(t.get("building:levels"))
        kind = 2 if t.get("man_made") == "tower" and not t.get("building") else (1 if t.get("building") == "train_station" or t.get("railway") == "station" else 0)
        if h is None:
            h = lv * 3.4 + 1.0 if lv else (12.0 if kind == 1 else None)
        if h is None or h < 4.0 or h > 700.0:
            continue
        for ring in rings:
            pts = [to_local(la, lo) for la, lo in ring[:-1]]
            if not pts:
                continue
            cx = sum(p[0] for p in pts) / len(pts)
            cz = sum(p[1] for p in pts) / len(pts)
            if not (X0 + 2000 < cx < X1 - 2000 and Z0 + 2000 < cz < Z1 - 2000):
                continue
            # 単純化（閉じた輪を 2 つに分けて）
            k = max(range(len(pts)), key=lambda i: (pts[i][0] - pts[0][0]) ** 2 + (pts[i][1] - pts[0][1]) ** 2)
            sp = simplify(pts[: k + 1])[:-1] + simplify(pts[k:] + [pts[0]])[:-1] if k > 0 else pts
            if len(sp) < 3:
                continue
            a = area(sp)
            if abs(a) < (4.0 if kind == 2 else 30.0) or abs(a) > 400000.0:
                continue
            if len(sp) > 400:
                continue
            out.append((h, kind, int(lv or 0), sp))
            kinds[kind] += 1
    out.sort(key=lambda r: (round(r[3][0][0] / 2000), round(r[3][0][1] / 2000)))
    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, "skyline.bin"), "wb") as f:
        f.write(b"SKY1")
        f.write(struct.pack("<I", len(out)))
        for h, kind, lv, sp in out:
            f.write(struct.pack("<fBBH", h, kind, min(lv, 255), len(sp)))
            f.write(struct.pack("<%df" % (2 * len(sp)), *[c for p in sp for c in (round(p[0], 2), round(p[1], 2))]))
    hs = sorted(r[0] for r in out)
    meta = {
        "count": len(out), "buildings": kinds[0], "stations": kinds[1], "towers": kinds[2],
        "over_100m": sum(1 for x in hs if x >= 100), "max_height": hs[-1] if hs else 0,
        "core": [c[0] for c in CORE],
        "fetched": time.strftime("%Y-%m-%d"),
        "source": "© OpenStreetMap contributors (ODbL 1.0) — Geofabrik の関東の抽出を加工",
    }
    with open(os.path.join(OUT, "skyline.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False, indent=1)
    print(json.dumps(meta, ensure_ascii=False))


if __name__ == "__main__":
    sys.exit(main())
