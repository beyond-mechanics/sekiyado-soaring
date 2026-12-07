# 近く〜中距離の航空写真を高解像度にして同梱する（アプリ内の「高解像度の航空写真を取得」と同じ写真を最初から入れておく）。
#   詳細域（滑走路まわり約 2×3 km）：ズーム 18（約 0.48 m/画素）→ godot/data/terrain_detail.jpg
#   広域（約 8 km 四方）：ズーム 16（約 1.9 m/画素）→ godot/data/terrain_wide.jpg
# 範囲は detail.json・terrain.json の地面のメッシュと同じ。霞の除去（0.5〜99.5 % のレベル補正）をしたあと、
# 色の平均・ばらつきを今までの同梱写真に合わせる（画面の色の調整をそのまま使えるように）。
# クラウドの作業環境からは国土地理院に届かないので、GitHub Actions（.github/workflows/fetch-gsi-near.yml）で実行してコミットする。
# 出典：国土地理院（地理院タイル）。利用規約 https://maps.gsi.go.jp/development/ichiran.html
import io, json, math, os, sys, time, urllib.request
from concurrent.futures import ThreadPoolExecutor
from PIL import Image

Image.MAX_IMAGE_PIXELS = None
HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, '..', 'data')
C = 40075016.686
BASE = 'https://cyberjapandata.gsi.go.jp/xyz/seamlessphoto'
MAX = 8192

meta = json.load(open(os.path.join(DATA, 'terrain.json')))
det = json.load(open(os.path.join(DATA, 'detail.json')))
lat, lon = meta['lat'], meta['lon']


def get(z, t):
    url = f'{BASE}/{z}/{t[0]}/{t[1]}.jpg'
    for attempt in range(5):
        try:
            req = urllib.request.Request(url, headers={'User-Agent': 'sekiyado-soaring-sim (aviation club, offline cache)'})
            with urllib.request.urlopen(req, timeout=30) as r:
                body = r.read()
            time.sleep(0.06)   # サーバーへの負荷を抑える
            return t, Image.open(io.BytesIO(body)).convert('RGB')
        except urllib.error.HTTPError as e:
            if e.code == 404:
                return t, None
        except Exception as e:
            print('  再試行', url, e)
        time.sleep(2 ** attempt)
    return t, None


def fetch(z, x, zz, w, d):
    n = 256 * 2 ** z
    mpp = C * math.cos(math.radians(lat)) / n
    ox = (lon + 180) / 360 * n
    oy = (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * n
    p0 = (ox + x / mpp, oy + zz / mpp)
    p1 = (ox + (x + w) / mpp, oy + (zz + d) / mpp)
    t0 = (math.floor(p0[0] / 256), math.floor(p0[1] / 256))
    t1 = (math.ceil(p1[0] / 256), math.ceil(p1[1] / 256))
    tiles = [(tx, ty) for ty in range(t0[1], t1[1]) for tx in range(t0[0], t1[0])]
    print(f'ズーム {z}：{len(tiles)} タイル（{mpp:.2f} m/画素）')
    mosaic = Image.new('RGB', ((t1[0] - t0[0]) * 256, (t1[1] - t0[1]) * 256), (90, 100, 80))
    missing = 0
    with ThreadPoolExecutor(4) as ex:
        for t, img in ex.map(lambda t: get(z, t), tiles):
            if img is None:
                missing += 1
                continue
            mosaic.paste(img, ((t[0] - t0[0]) * 256, (t[1] - t0[1]) * 256))
    if missing > len(tiles) // 20:
        sys.exit(f'取得に失敗したタイルが多すぎます（{missing}）')
    box = (round(p0[0] - t0[0] * 256), round(p0[1] - t0[1] * 256), round(p1[0] - t0[0] * 256), round(p1[1] - t0[1] * 256))
    img = mosaic.crop(box)
    if max(img.size) > MAX:
        k = MAX / max(img.size)
        img = img.resize((round(img.width * k), round(img.height * k)), Image.LANCZOS)
    return img, missing


def levels(imgs):
    """霞の除去：チャンネルごとに 0.5〜99.5 % を 0〜255 へ（fetch-gsi.mjs と同じ。両方の写真で同じ値）"""
    smalls = [im.resize((768, round(768 * im.height / im.width))) for im in imgs]
    out = []
    for c in range(3):
        h = sorted(v for s in smalls for v in s.split()[c].getdata())
        out.append((h[int(len(h) * 0.005)], h[min(len(h) - 1, int(len(h) * 0.995))]))
    return out


def apply(img, lv, ref):
    """レベル補正のあと、今までの同梱写真（ref）と色の平均・ばらつきをチャンネルごとにそろえる"""
    a_img = img.resize((512, 512))
    b_img = ref.resize((512, 512))
    bands = []
    for c, (lo, hi) in enumerate(lv):
        f = lambda v, lo=lo, hi=hi: (v - lo) * 255 / max(1, hi - lo)
        a = [f(v) for v in a_img.split()[c].getdata()]
        b = list(b_img.split()[c].getdata())
        ma, mb = sum(a) / len(a), sum(b) / len(b)
        sa = (sum((v - ma) ** 2 for v in a) / len(a)) ** 0.5
        sb = (sum((v - mb) ** 2 for v in b) / len(b)) ** 0.5
        g = sb / max(1.0, sa)
        print(f'  ch{c}: レベル {lo}〜{hi}、平均 {ma:.1f}→{mb:.1f}、ばらつき ×{g:.2f}')
        bands.append(img.split()[c].point(lambda v, lo=lo, hi=hi, ma=ma, mb=mb, g=g: max(0, min(255, round((f(v, lo, hi) - ma) * g + mb)))))
    return Image.merge('RGB', bands)


if __name__ == '__main__':
    detail, m1 = fetch(18, det['xmin'], det['zmin'], det['width'], det['depth'])
    wide, m2 = fetch(16, meta['xmin'], meta['zmin'], meta['size'], meta['size'])
    lv = levels([detail, wide])
    for name, img in (('terrain_detail.jpg', detail), ('terrain_wide.jpg', wide)):
        path = os.path.join(DATA, name)
        out = apply(img, lv, Image.open(path).convert('RGB'))
        out.save(path, quality=88)
        print('書き出し', name, out.size, os.path.getsize(path) // 1024, 'KB')
    print(f'欠け {m1 + m2} タイル')
