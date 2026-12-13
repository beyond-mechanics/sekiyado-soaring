# 試験用の見本：8 km 四方の外（古河の市街、滑走路の北北西 約 20 km）の地理院タイルを少しだけ取得して godot/tests/fixtures/gsi/ に置く。
#   ・最適化ベクトルタイル（optimal_bvmap-v1、ズーム 16、建物 BldA など）… 建物の形の読み込み（scripts/gsi_buildings.gd）の試験
#   ・全国最新写真（seamlessphoto、ズーム 15）… 飛行中の写真の差し込み（photo_stream.gd）の試験
# クラウドの作業環境からは国土地理院に届かないので GitHub Actions（fetch-gsi-samples.yml）で動かしてコミットする。書き出すアプリには入らない（tests/ は除外）。
import json, math, os, time, urllib.request, urllib.error

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, '..', 'tests', 'fixtures', 'gsi')
LAT, LON = 36.192, 139.705     # 古河駅の周り
HALF = 1500.0                  # ±1.5 km
UA = {'User-Agent': 'sekiyado-soaring-sim (aviation club flight simulator, test fixtures)'}


def tile_range(z):
    n = 2 ** z
    dlat = HALF / 110574
    dlon = HALF / (111320 * math.cos(math.radians(LAT)))
    def t(lat, lon):
        x = (lon + 180) / 360 * n
        y = (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * n
        return int(x), int(y)
    x0, y0 = t(LAT + dlat, LON - dlon)
    x1, y1 = t(LAT - dlat, LON + dlon)
    return [(x, y) for y in range(y0, y1 + 1) for x in range(x0, x1 + 1)]


got = {}
for layer, z, ext in [('optimal_bvmap-v1', 16, 'pbf'), ('seamlessphoto', 15, 'jpg'), ('seamlessphoto', 16, 'jpg')]:
    d = os.path.join(OUT, layer, str(z))
    os.makedirs(d, exist_ok=True)
    n = 0
    for x, y in tile_range(z):
        url = f'https://cyberjapandata.gsi.go.jp/xyz/{layer}/{z}/{x}/{y}.{ext}'
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=30) as r:
                body = r.read()
            open(os.path.join(d, f'{x}_{y}.{ext}'), 'wb').write(body)
            n += 1
        except urllib.error.HTTPError as e:
            print('  ', e.code, url)
        time.sleep(0.1)
    got[f'{layer}/{z}'] = n
    print(layer, z, n, 'tiles')
json.dump({'center': [LAT, LON], 'half_m': HALF, 'tiles': got}, open(os.path.join(OUT, 'samples.json'), 'w'), indent=1)
