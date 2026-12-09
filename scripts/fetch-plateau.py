#!/usr/bin/env python3
# 国土交通省 PLATEAU（3D 都市モデル）の建物（bldg）から、滑空場まわりの建物の輪郭と高さを取り出し、
# SIM の座標（x = 東, z = 南 [m]、原点は滑走路中心）に直した assets/data/plateau.json を作る。
# 野田市（関宿）は未整備なので、近くの市町を使う。範囲（約 8 km 四方）に入るのは江戸川の西の幸手市・杉戸町で、
# 利根川対岸の境町は範囲の北の外（0 棟。範囲を広げたとき用に残す）。
# クラウドの作業環境からは G 空間情報センターに届かないので、GitHub Actions（fetch-plateau.yml）で実行する。
#
#   python scripts/fetch-plateau.py [--keep DIR]
#
# 出典：「3D都市モデル（Project PLATEAU）」（国土交通省）を加工して作成。利用規約は CC BY 4.0 と互換。
# https://www.mlit.go.jp/plateau/site-policy/
import json
import math
import os
import re
import sys
import urllib.request
import zipfile
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, '..', 'assets', 'data')
CKAN = 'https://www.geospatial.jp/ckan/api/3/action/package_show?id='
DATASETS = ['plateau-08546-sakai-machi-2023', 'plateau-11240-satte-shi-2024', 'plateau-11464-sugito-machi-2023']
UA = {'User-Agent': 'sekiyado-soaring-data-fetch/1.0'}

meta = json.load(open(os.path.join(DATA, 'terrain.json'), encoding='utf-8'))
# 座標：Web メルカトルを原点の緯度での地上距離に換算（scripts/fetch-osm.mjs と同じ）
C, Z = 40075016.686, 20
def merc_x(lon): return (lon + 180) / 360 * 256 * 2 ** Z
def merc_y(lat): return (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * 256 * 2 ** Z
MPP = C * math.cos(math.radians(meta['lat'])) / (256 * 2 ** Z)
X0, Y0 = merc_x(meta['lon']), merc_y(meta['lat'])
def to_local(lat, lon): return (round((merc_x(lon) - X0) * MPP, 1), round((merc_y(lat) - Y0) * MPP, 1))
XMIN, ZMIN, SIZE = meta['xmin'], meta['zmin'], meta['size']
def inside(x, z, pad=0.0): return XMIN - pad <= x <= XMIN + SIZE + pad and ZMIN - pad <= z <= ZMIN + SIZE + pad


def mesh_bounds(code):
    """地域メッシュコード（1〜3 次、6・8 桁）→ (lat0, lon0, lat1, lon1)"""
    lat = int(code[0:2]) / 1.5
    lon = int(code[2:4]) + 100
    dlat, dlon = 1 / 1.5, 1.0
    if len(code) >= 6:
        dlat, dlon = dlat / 8, dlon / 8
        lat += int(code[4]) * dlat
        lon += int(code[5]) * dlon
    if len(code) >= 8:
        dlat, dlon = dlat / 10, dlon / 10
        lat += int(code[6]) * dlat
        lon += int(code[7]) * dlon
    return lat, lon, lat + dlat, lon + dlon


def mesh_hits(code):
    lat0, lon0, lat1, lon1 = mesh_bounds(code)
    xs, zs = zip(*[to_local(a, b) for a in (lat0, lat1) for b in (lon0, lon1)])
    return not (max(xs) < XMIN or min(xs) > XMIN + SIZE or max(zs) < ZMIN or min(zs) > ZMIN + SIZE)


def get_json(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=120) as r:
        return json.load(r)


def download(url, path):
    if os.path.exists(path) and os.path.getsize(path) > 0:
        return
    print('download', url, flush=True)
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=600) as r, open(path + '.part', 'wb') as f:
        while True:
            b = r.read(1 << 20)
            if not b:
                break
            f.write(b)
    os.replace(path + '.part', path)


def pick_citygml(pkg):
    res = pkg['result']['resources']
    for r in res:
        print('  resource:', r.get('format'), '|', r.get('name'), '|', r.get('url'), flush=True)
    for r in res:
        u = (r.get('url') or '').lower()
        n = (r.get('name') or '') + ' ' + (r.get('format') or '')
        if u.endswith('.zip') and ('citygml' in u or 'CityGML' in n):
            return r['url']
    raise SystemExit('CityGML の zip が見つかりません')


NS_BLDG = '{http://www.opengis.net/citygml/building/2.0}'
NS_GML = '{http://www.opengis.net/gml}'


def ring_coords(text):
    v = [float(t) for t in text.split()]
    return [(v[i], v[i + 1], v[i + 2]) for i in range(0, len(v) - 2, 3)]   # EPSG:6697（緯度, 経度, 標高）


def parse_building(b):
    h = None
    mh = b.find(NS_BLDG + 'measuredHeight')
    if mh is not None and mh.text:
        try:
            h = float(mh.text)
        except ValueError:
            h = None
    storeys = None
    st = b.find(NS_BLDG + 'storeysAboveGround')
    if st is not None and st.text and st.text.strip().isdigit():
        storeys = int(st.text)
    # 輪郭：LOD0 の footprint／roofEdge、なければ LOD1 立体の一番低い面
    ring = None
    for tag in ('lod0FootPrint', 'lod0RoofEdge'):
        e = b.find('.//' + NS_BLDG + tag)
        if e is not None:
            p = e.find('.//' + NS_GML + 'posList')
            if p is not None:
                ring = ring_coords(p.text)
                break
    zmin = zmax = None
    solid = b.find('.//' + NS_BLDG + 'lod1Solid')
    if solid is not None:
        rings = [ring_coords(p.text) for p in solid.iter(NS_GML + 'posList')]
        allz = [c[2] for r in rings for c in r]
        if allz:
            zmin, zmax = min(allz), max(allz)
            if ring is None:
                ring = min(rings, key=lambda r: sum(c[2] for c in r) / len(r))
    if ring is None or len(ring) < 4:
        return None
    if (h is None or h <= 0) and zmin is not None:
        h = zmax - zmin
    lod2 = b.find('.//' + NS_BLDG + 'lod2Solid') is not None or b.find('.//' + NS_BLDG + 'lod2MultiSurface') is not None
    pts = [list(to_local(c[0], c[1])) for c in ring]
    cx = sum(p[0] for p in pts) / len(pts)
    cz = sum(p[1] for p in pts) / len(pts)
    if not inside(cx, cz):
        return None
    out = {'pts': pts}
    if h and h > 0:
        out['h'] = round(h, 1)
    if storeys:
        out['storeys'] = storeys
    if lod2:
        out['lod2'] = 1
    usage = b.find(NS_BLDG + 'usage')
    if usage is not None and usage.text:
        out['usage'] = usage.text.strip()
    return out


def main():
    keep = sys.argv[sys.argv.index('--keep') + 1] if '--keep' in sys.argv else '/tmp/plateau'
    os.makedirs(keep, exist_ok=True)
    buildings = []
    sources = []
    for ds in DATASETS:
        print('dataset', ds, flush=True)
        pkg = get_json(CKAN + ds)
        url = pick_citygml(pkg)
        zp = os.path.join(keep, ds + '.zip')
        download(url, zp)
        sources.append(ds)
        with zipfile.ZipFile(zp) as z:
            names = [n for n in z.namelist() if re.search(r'/bldg/[^/]*\.gml$', n)]
            print('  bldg files:', len(names), flush=True)
            for n in names:
                code = os.path.basename(n).split('_')[0]
                if code.isdigit() and not mesh_hits(code):
                    continue
                with z.open(n) as f:
                    for ev, el in ET.iterparse(f, events=('end',)):
                        if el.tag == NS_BLDG + 'Building':
                            r = parse_building(el)
                            if r:
                                buildings.append(r)
                            el.clear()
                print('  ', n, len(buildings), flush=True)
    out = {
        'source': '「3D都市モデル（Project PLATEAU）」（国土交通省）を加工して作成 https://www.mlit.go.jp/plateau/',
        'datasets': sources,
        'axes': 'x=east, z=south [m], origin = runway centre; h = measuredHeight [m]',
        'buildings': buildings,
    }
    with open(os.path.join(DATA, 'plateau.json'), 'w', encoding='utf-8') as f:
        json.dump(out, f, ensure_ascii=False, separators=(',', ':'))
    print('buildings', len(buildings))


if __name__ == '__main__':
    main()
