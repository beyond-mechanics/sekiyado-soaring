# 関東一円と富士山（東西約 224 km × 南北約 256 km）の航空写真と標高を取得し、32 km 四方のタイルに分けて godot/data/kanto/ に置く。
#   写真：地理院タイル「全国最新写真（シームレス）」ズーム 12（約 31 m/画素）→ kanto_photo.jpg（タイルを並べたアトラス、各 1024 画素四方）
#   標高：地理院タイル「標高タイル（dem_png）」ズーム 12（DEM10B から、約 31 m 間隔）→ dem_C_R.bin（中身は PNG、(N+1)² 点）
# 標高 PNG は 2 チャンネル（L=下位バイト、A=上位バイト）の 16 ビット値 v で、標高 = v × dem_step − 100 m（既定 0.5 m 刻み）。
# Godot は PNG を C++ で読めるので速く、PNG の行フィルタで差分圧縮もかかる。拡張子を .bin にして画像として取り込まれないようにする。
# 座標はほかの遠景データ（scripts/build-far-dem.mjs・tools/build_outer_dem.py）と同じ正距円筒（原点の緯度で経度を縮める）。
# クラウドの作業環境からは国土地理院に届かないので GitHub Actions（.github/workflows/fetch-kanto.yml）で動かしてコミットする。
#   python3 godot/tools/fetch_kanto.py [--dem-source terrarium] [--photo-zoom 12] [--only C_R ...]
# 出典：国土地理院（地理院タイル）。利用規約 https://maps.gsi.go.jp/development/ichiran.html
import argparse, io, json, math, os, sys, time, urllib.request, urllib.error
from concurrent.futures import ThreadPoolExecutor
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, '..', 'data', 'kanto')
LAT0, LON0 = 36.01565, 139.81657
M_LON = 111320 * math.cos(math.radians(LAT0))
M_LAT = 110574
TILE = 32000.0
# 範囲（原点＝滑走路から m、x=東・z=南）。西は群馬の西端・富士山、東は銚子、北は日光・尾瀬、南は房総半島の先端
X0, X1 = -128000.0, 96000.0
Z0, Z1 = -128000.0, 128000.0
GSI = 'https://cyberjapandata.gsi.go.jp/xyz'
UA = {'User-Agent': 'sekiyado-soaring-sim (aviation club flight simulator, one-time offline cache)'}

ap = argparse.ArgumentParser()
ap.add_argument('--photo-zoom', type=int, default=12)
ap.add_argument('--dem-zoom', type=int, default=12)
ap.add_argument('--photo-px', type=int, default=1024)     # 1 タイル（32 km）の写真の画素数
ap.add_argument('--dem-n', type=int, default=1024)        # 1 タイルの標高の区間数（点は N+1）
ap.add_argument('--dem-step', type=float, default=0.5)    # 標高の刻み [m]（細かいほどファイルが大きい。0.5 m で 32 km 四方 約 0.5 MB）
ap.add_argument('--dem-source', choices=['gsi', 'terrarium'], default='gsi')
ap.add_argument('--no-photo', action='store_true')
ap.add_argument('--only', nargs='*', default=None)
args = ap.parse_args()
os.makedirs(OUT, exist_ok=True)


def fetch(url, retries=5):
    for attempt in range(retries):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=40) as r:
                body = r.read()
            time.sleep(0.05)   # サーバーへの負荷を抑える
            return body
        except urllib.error.HTTPError as e:
            if e.code == 404:
                return None
            print('  再試行', url, e, flush=True)
        except Exception as e:
            print('  再試行', url, e, flush=True)
        time.sleep(2 ** attempt)
    raise SystemExit('取得に失敗しました: ' + url)


def merc(lat, lon, z):
    n = 256 * 2 ** z
    return (lon + 180) / 360 * n, (1 - np.arcsinh(np.tan(np.radians(lat))) / np.pi) / 2 * n


class Mosaic:
    """ズーム z のタイルを必要な範囲だけ取得して 1 枚の配列にする。kind='photo'|'dem'"""
    def __init__(self, kind, z):
        self.kind, self.z = kind, z
        lat_n, lat_s = LAT0 - Z0 / M_LAT, LAT0 - Z1 / M_LAT
        lon_w, lon_e = LON0 + X0 / M_LON, LON0 + X1 / M_LON
        px0, py0 = merc(lat_n, lon_w, z)
        px1, py1 = merc(lat_s, lon_e, z)
        self.tx0, self.ty0 = int(px0 // 256) - 1, int(py0 // 256) - 1
        self.tx1, self.ty1 = int(px1 // 256) + 1, int(py1 // 256) + 1
        tiles = [(x, y) for y in range(self.ty0, self.ty1 + 1) for x in range(self.tx0, self.tx1 + 1)]
        W, H = (self.tx1 - self.tx0 + 1) * 256, (self.ty1 - self.ty0 + 1) * 256
        # 写真は 8 ビットのまま持つ（ズーム 12 でも約 8000×9000 画素あるので、float だとメモリが足りない）
        if kind == 'photo':
            self.a = np.zeros((H, W, 3), np.uint8)
            self.valid = np.zeros((H, W), bool)
        else:
            self.a = np.zeros((H, W), np.float32)
        print(f'{kind} ズーム {z}：{len(tiles)} タイル', flush=True)
        done = 0
        with ThreadPoolExecutor(4) as ex:
            for t, arr in ex.map(self.get, tiles):
                done += 1
                if done % 200 == 0:
                    print(f'  {done}/{len(tiles)}', flush=True)
                if arr is not None:
                    y, x = (t[1] - self.ty0) * 256, (t[0] - self.tx0) * 256
                    self.a[y:y + 256, x:x + 256] = arr
                    if kind == 'photo':
                        self.valid[y:y + 256, x:x + 256] = True

    def get(self, t):
        x, y = t
        if self.kind == 'photo':
            b = fetch(f'{GSI}/seamlessphoto/{self.z}/{x}/{y}.jpg')
            if b is None:
                return t, None
            return t, np.asarray(Image.open(io.BytesIO(b)).convert('RGB'), np.uint8)
        if args.dem_source == 'terrarium':
            b = fetch(f'https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{self.z}/{x}/{y}.png')
            if b is None:
                return t, None
            a = np.asarray(Image.open(io.BytesIO(b)).convert('RGB'), np.float64)
            return t, np.maximum(a[..., 0] * 256 + a[..., 1] + a[..., 2] / 256 - 32768, 0.0).astype(np.float32)
        b = fetch(f'{GSI}/dem_png/{self.z}/{x}/{y}.png')
        if b is None:
            return t, np.zeros((256, 256), np.float32)   # 海の上など、データの無いタイル
        a = np.asarray(Image.open(io.BytesIO(b)).convert('RGB'), np.int64)
        v = a[..., 0] * 65536 + a[..., 1] * 256 + a[..., 2]
        h = np.where(v < 2 ** 23, v, v - 2 ** 24) * 0.01
        h[v == 2 ** 23] = 0.0           # 無効値（海）は 0 m
        return t, h.astype(np.float32)

    def sample(self, x, z):
        """ローカル座標 (x, z)（配列可）を双線形で読む"""
        lat = LAT0 - z / M_LAT
        lon = LON0 + x / M_LON
        px, py = merc(lat, lon, self.z)
        u = px - self.tx0 * 256 - 0.5
        v = py - self.ty0 * 256 - 0.5
        i = np.clip(np.floor(u).astype(np.int64), 0, self.a.shape[1] - 2)
        j = np.clip(np.floor(v).astype(np.int64), 0, self.a.shape[0] - 2)
        fu = np.clip(u - i, 0, 1)
        fv = np.clip(v - j, 0, 1)
        if self.a.ndim == 3:
            fu, fv = fu[..., None], fv[..., None]
        a = self.a

        def g(jj, ii):
            return a[jj, ii].astype(np.float32)
        return (g(j, i) * (1 - fu) + g(j, i + 1) * fu) * (1 - fv) + (g(j + 1, i) * (1 - fu) + g(j + 1, i + 1) * fu) * fv


SEA = (28, 44, 58)


def valid_at(m, x, z):
    """写真のタイルがあった所か（最寄りの画素で判定）"""
    lat = LAT0 - z / M_LAT
    lon = LON0 + x / M_LON
    px, py = merc(lat, lon, m.z)
    i = np.clip(np.round(px - m.tx0 * 256 - 0.5).astype(np.int64), 0, m.valid.shape[1] - 1)
    j = np.clip(np.round(py - m.ty0 * 256 - 0.5).astype(np.int64), 0, m.valid.shape[0] - 1)
    return m.valid[j, i]


cols = int(round((X1 - X0) / TILE))
rows = int(round((Z1 - Z0) / TILE))
want = [(c, r) for r in range(rows) for c in range(cols) if args.only is None or f'{c}_{r}' in args.only]

# ---- 標高 ----
dem = Mosaic('dem', args.dem_zoom)
N = args.dem_n
dem_bytes = 0
for c, r in want:
    xs = X0 + c * TILE + TILE * np.arange(N + 1) / N
    zs = Z0 + r * TILE + TILE * np.arange(N + 1) / N
    X, Zg = np.meshgrid(xs, zs)
    h = np.nan_to_num(dem.sample(X, Zg), nan=0.0)
    v = np.clip(np.round((h + 100.0) / args.dem_step), 0, 65535).astype(np.uint16)
    la = np.stack([(v & 255).astype(np.uint8), (v >> 8).astype(np.uint8)], -1)
    buf = io.BytesIO()
    Image.fromarray(la, 'LA').save(buf, 'PNG', optimize=True)
    open(os.path.join(OUT, f'dem_{c}_{r}.bin'), 'wb').write(buf.getvalue())
    dem_bytes += buf.tell()
print(f'標高 {len(want)} タイル、計 {dem_bytes / 1e6:.1f} MB', flush=True)
del dem

# ---- 写真 ----
photo_bytes = 0
if not args.no_photo:
    ph = Mosaic('photo', args.photo_zoom)
    valid = ph.valid
    # 霞の除去（チャンネルごとに 0.5〜99.5 % を 0〜255 へ。fetch_gsi_mid.py と同じ考え方、範囲全体で 1 組）
    sub = ph.a[::8, ::8][valid[::8, ::8]].astype(np.float32)
    lo = np.percentile(sub, 0.5, axis=0)
    hi = np.percentile(sub, 99.5, axis=0)
    print('  霞の補正', lo, hi, flush=True)
    P = args.photo_px
    # 1 枚のアトラス（横 cols × 縦 rows 枚、各 P 画素四方）にまとめる。Godot では Texture2DArray として取り込み（VRAM 圧縮＋ミップマップ）、
    # 遠景のシェーダーが 1 回の描画で全タイルを読めるようにする
    atlas = Image.new('RGB', (cols * P, rows * P))
    for c, r in want:
        xs = X0 + c * TILE + TILE * (np.arange(P) + 0.5) / P
        zs = Z0 + r * TILE + TILE * (np.arange(P) + 0.5) / P
        X, Zg = np.meshgrid(xs, zs)
        rgb = ph.sample(X, Zg)
        rgb = np.clip((rgb - lo) * 255.0 / np.maximum(hi - lo, 1.0), 0, 255)
        # 写真の無い所（沖合）は、海の色で埋める（遠景のシェーダーが水面として描き直す）
        ok = valid_at(ph, X, Zg)
        rgb[~ok] = SEA
        atlas.paste(Image.fromarray(rgb.astype(np.uint8), 'RGB'), (c * P, r * P))
    path = os.path.join(OUT, 'kanto_photo.jpg')
    atlas.save(path, quality=85)
    photo_bytes = os.path.getsize(path)
    print(f'写真 {cols}×{rows} タイル（{atlas.width}×{atlas.height} 画素）、{photo_bytes / 1e6:.1f} MB', flush=True)

json.dump({
    'origin': [LAT0, LON0], 'x0': X0, 'z0': Z0, 'tile': TILE, 'cols': cols, 'rows': rows,
    'dem_n': N, 'dem_zoom': args.dem_zoom, 'dem_source': args.dem_source,
    'photo_px': args.photo_px, 'photo_zoom': args.photo_zoom, 'has_photo': not args.no_photo,
    'dem_step': args.dem_step, 'dem_encoding': 'PNG LA8: v = L + 256*A, height_m = v*dem_step - 100',
    'source': '国土地理院 地理院タイル（全国最新写真（シームレス）・標高タイル）を加工',
}, open(os.path.join(OUT, 'kanto.json'), 'w'), ensure_ascii=False, indent=1)
print('書き出し', OUT)
