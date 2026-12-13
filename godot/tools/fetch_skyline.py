#!/usr/bin/env python3
"""関東一円の「高い建物」と駅舎の形と高さを OpenStreetMap（Overpass API）から取り、
godot/data/kanto/skyline.bin にまとめる（city_skyline.gd が読む）。

- 関東全体：高さ 25 m 以上か 8 階以上の建物、駅舎（building=train_station）、高さのある塔（man_made=tower）
- 都心・大宮・横浜などの「中心部」：高さ 12 m 以上か 4 階以上の建物まで
- 地理院のベクトルタイル（gsi_buildings.gd）には高さが無いので、同じ場所の建物はこちらの高さで描く

クラウドの作業環境からは Overpass に届かないので GitHub Actions（fetch-skyline.yml）で動かす。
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
import urllib.parse
import urllib.request

LAT0, LON0 = 36.01565, 139.81657
M_LAT = 110574.0
M_LON = 111320.0 * math.cos(math.radians(LAT0))
X0, X1, Z0, Z1 = -128000.0, 96000.0, -128000.0, 128000.0
OUT = os.path.join(os.path.dirname(__file__), "..", "data", "kanto")
ENDPOINTS = ["https://overpass-api.de/api/interpreter", "https://maps.mail.ru/osm/tools/overpass/api/interpreter"]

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
H25 = r"^(2[5-9]|[3-9][0-9]|[1-9][0-9][0-9])([.,][0-9]+)? ?m?$"
L8 = r"^([89]|[1-9][0-9])$"
H12 = r"^(1[2-9]|[2-9][0-9]|[1-9][0-9][0-9])([.,][0-9]+)? ?m?$"
L4 = r"^([4-9]|[1-9][0-9])$"


def query(bbox, core):
    s, w, n, e = bbox
    b = f"({s},{w},{n},{e})"
    h, lv = (H12, L4) if core else (H25, L8)
    q = f"""[out:json][timeout:300];
(
 way["building"]["height"~"{h}"]{b};
 way["building"]["building:levels"~"{lv}"]{b};
 relation["building"]["height"~"{h}"]{b};
 relation["building"]["building:levels"~"{lv}"]{b};
 way["building"="train_station"]{b};
 way["man_made"="tower"]["height"]{b};
);
out tags geom;"""
    data = urllib.parse.urlencode({"data": q}).encode()
    last = None
    for attempt in range(6):
        url = ENDPOINTS[attempt % len(ENDPOINTS)]
        try:
            req = urllib.request.Request(url, data=data, headers={"User-Agent": "sekiyado-soaring-skyline/1.0"})
            with urllib.request.urlopen(req, timeout=400) as r:
                return json.loads(r.read())["elements"]
        except Exception as ex:  # 混雑（429・504）は待って別の窓口へ
            last = ex
            print("  retry", attempt, url, ex, flush=True)
            time.sleep(20 + 30 * attempt)
    raise RuntimeError(f"Overpass failed: {last}")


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


def join_rings(segs):
    """relation の outer の道をつないで閉じた輪にする"""
    rings = []
    segs = [list(s) for s in segs if len(s) >= 2]
    while segs:
        cur = segs.pop(0)
        changed = True
        while cur[0] != cur[-1] and changed:
            changed = False
            for i, s in enumerate(segs):
                if s[0] == cur[-1]:
                    cur += s[1:]
                elif s[-1] == cur[-1]:
                    cur += s[::-1][1:]
                elif s[-1] == cur[0]:
                    cur = s[:-1] + cur
                elif s[0] == cur[0]:
                    cur = s[::-1][:-1] + cur
                else:
                    continue
                segs.pop(i)
                changed = True
                break
        if cur[0] == cur[-1] and len(cur) >= 4:
            rings.append(cur)
    return rings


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
    ap.add_argument("--step", type=float, default=0.25, help="問い合わせの区画 [度]")
    ap.add_argument("--only-core", action="store_true")
    args = ap.parse_args()
    lat_s, lat_n = LAT0 - Z1 / M_LAT, LAT0 - Z0 / M_LAT
    lon_w, lon_e = LON0 + X0 / M_LON, LON0 + X1 / M_LON
    boxes = []
    if not args.only_core:
        lat = lat_s
        while lat < lat_n:
            lon = lon_w
            while lon < lon_e:
                boxes.append(((round(lat, 4), round(lon, 4), round(min(lat + args.step, lat_n), 4), round(min(lon + args.step, lon_e), 4)), False, "関東"))
                lon += args.step
            lat += args.step
    for name, s, w, n, e in CORE:
        boxes.append(((s, w, n, e), True, name))
    feats = {}
    for i, (bb, core, name) in enumerate(boxes):
        els = query(bb, core)
        print(f"[{i + 1}/{len(boxes)}] {name} {bb} → {len(els)}", flush=True)
        for el in els:
            key = (el["type"], el["id"])
            if key not in feats:
                feats[key] = el
        time.sleep(2)
    out = []
    kinds = [0, 0, 0]
    for (typ, _id), el in feats.items():
        t = el.get("tags", {})
        if typ == "way":
            g = el.get("geometry") or []
            rings = [[(p["lat"], p["lon"]) for p in g]] if len(g) >= 4 and g[0] == g[-1] else []
        else:
            segs = [[(p["lat"], p["lon"]) for p in m.get("geometry") or []] for m in el.get("members", []) if m.get("role") == "outer" and m.get("type") == "way"]
            rings = join_rings(segs)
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
        "source": "© OpenStreetMap contributors (ODbL 1.0) — Overpass API で取得し加工",
    }
    with open(os.path.join(OUT, "skyline.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False, indent=1)
    print(json.dumps(meta, ensure_ascii=False))


if __name__ == "__main__":
    sys.exit(main())
