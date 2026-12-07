# 最遠景（±150 km の遠景の外側、±400 km まで）の標高グリッドを作る。日本アルプス・八ヶ岳・南アルプス・会津の山々・太平洋の海岸線まで。
# データ：Mapzen/AWS Terrain Tiles（terrarium、ズーム 8 ≈ 500 m/画素）。出典は README を参照（scripts/build-far-dem.mjs と同じ）。
# 形式は far_dem.bin と同じ：先頭 16 バイト（N:uint32, half:float32, 予備）＋ int16 の (N+1)² 点。海は 0 m にそろえる。
#   python3 godot/tools/build_outer_dem.py
import io, math, os, struct, sys, urllib.request
from concurrent.futures import ThreadPoolExecutor
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, '..', 'data', 'outer_dem.bin')
LAT0, LON0 = 36.01565, 139.81657        # build-far-dem.mjs・terrain.json と同じ原点
HALF = 400000.0
N = 512                                 # 約 1.56 km 間隔
Z = 8
M_LON = 111320 * math.cos(math.radians(LAT0))
M_LAT = 110574


def proj(lat, lon):
    n = 2 ** Z * 256
    return (lon + 180) / 360 * n, (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * n


lat_hi, lat_lo = LAT0 + HALF / M_LAT, LAT0 - HALF / M_LAT
lon_lo, lon_hi = LON0 - HALF / M_LON, LON0 + HALF / M_LON
x0, y0 = proj(lat_hi, lon_lo)
x1, y1 = proj(lat_lo, lon_hi)
tx0, ty0, tx1, ty1 = int(x0 // 256) - 1, int(y0 // 256) - 1, int(x1 // 256) + 1, int(y1 // 256) + 1
tiles = [(x, y) for y in range(ty0, ty1 + 1) for x in range(tx0, tx1 + 1)]
print(f'ズーム {Z}：{len(tiles)} タイル')


def get(t):
    url = f'https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{Z}/{t[0]}/{t[1]}.png'
    for attempt in range(5):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers={'User-Agent': 'sekiyado-soaring-sim'}), timeout=30) as r:
                return t, Image.open(io.BytesIO(r.read())).convert('RGB')
        except Exception as e:
            print('  再試行', url, e)
    sys.exit('取得に失敗しました')


W, H = (tx1 - tx0 + 1) * 256, (ty1 - ty0 + 1) * 256
mosaic = Image.new('RGB', (W, H))
with ThreadPoolExecutor(6) as ex:
    for t, img in ex.map(get, tiles):
        mosaic.paste(img, ((t[0] - tx0) * 256, (t[1] - ty0) * 256))
a = np.asarray(mosaic, dtype=np.float64)
elev = np.maximum(0.0, a[..., 0] * 256 + a[..., 1] + a[..., 2] / 256 - 32768)
# 格子 1.56 km に対して 0.5 km の画素なので、3×3 で少しならしてから拾う（ギザギザを防ぐ）
k = np.array([1.0, 2.0, 1.0]) / 4.0
elev = np.apply_along_axis(lambda v: np.convolve(v, k, 'same'), 0, elev)
elev = np.apply_along_axis(lambda v: np.convolve(v, k, 'same'), 1, elev)


def sample(x, y):
    x -= tx0 * 256 + 0.5
    y -= ty0 * 256 + 0.5
    i, j = int(math.floor(x)), int(math.floor(y))
    a, c = x - i, y - j
    return (elev[j, i] * (1 - a) + elev[j, i + 1] * a) * (1 - c) + (elev[j + 1, i] * (1 - a) + elev[j + 1, i + 1] * a) * c


data = []
for j in range(N + 1):
    lat = LAT0 - (-HALF + 2 * HALF * j / N) / M_LAT
    for i in range(N + 1):
        lon = LON0 + (-HALF + 2 * HALF * i / N) / M_LON
        data.append(max(0, min(32767, round(sample(*proj(lat, lon))))))
with open(OUT, 'wb') as f:
    f.write(struct.pack('<If8x', N, HALF))
    f.write(struct.pack(f'<{len(data)}h', *data))
print('書き出し', OUT, '最高', max(data), 'm', os.path.getsize(OUT) // 1024, 'KB')
