# 遠景用の航空写真（滑走路を中心に約 50 km 四方、地理院タイル「全国最新写真（シームレス）」ズーム 13、約 16 m/画素）を
# 取得して 1 枚に合成し、godot/data/terrain_mid.jpg に書き出す。
# クラウドの作業環境からは国土地理院に届かないので、GitHub Actions（.github/workflows/fetch-gsi-mid.yml）で実行してコミットする。
# 座標の換算は godot/scripts/hires_photo.gd・scripts/fetch-gsi.mjs と同じ（Web メルカトルの画素を原点の緯度での地上距離に）。
# 出典：国土地理院（地理院タイル）。利用規約 https://maps.gsi.go.jp/development/ichiran.html
import io, json, math, os, sys, time, urllib.request
from concurrent.futures import ThreadPoolExecutor
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, '..', 'data')
Z = 13
HALF = 25000.0
C = 40075016.686
BASE = 'https://cyberjapandata.gsi.go.jp/xyz/seamlessphoto'

meta = json.load(open(os.path.join(DATA, 'terrain.json')))
lat, lon = meta['lat'], meta['lon']
n = 256 * 2 ** Z
mpp = C * math.cos(math.radians(lat)) / n
ox = (lon + 180) / 360 * n
oy = (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * n
p0 = (ox - HALF / mpp, oy - HALF / mpp)
p1 = (ox + HALF / mpp, oy + HALF / mpp)
t0 = (math.floor(p0[0] / 256), math.floor(p0[1] / 256))
t1 = (math.ceil(p1[0] / 256), math.ceil(p1[1] / 256))
tiles = [(x, y) for y in range(t0[1], t1[1]) for x in range(t0[0], t1[0])]
print(f'ズーム {Z}：{len(tiles)} タイル（{mpp:.1f} m/画素）')


def get(t):
    url = f'{BASE}/{Z}/{t[0]}/{t[1]}.jpg'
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


def match_wide(img):
    """8 km 四方の写真（terrain_wide.jpg）と重なる部分の色の平均・ばらつきを、チャンネルごとにそちらへ合わせる
    （境目で色や明るさが急に変わらないように）。"""
    wide = Image.open(os.path.join(DATA, 'terrain_wide.jpg')).convert('RGB').resize((512, 512))
    W = img.width
    k = W / (2 * HALF)
    box = (round((meta['xmin'] + HALF) * k), round((meta['zmin'] + HALF) * k),
           round((meta['xmin'] + meta['size'] + HALF) * k), round((meta['zmin'] + meta['size'] + HALF) * k))
    part = img.crop(box).resize((512, 512))
    bands = []
    for c in range(3):
        a = list(part.split()[c].getdata())
        b = list(wide.split()[c].getdata())
        ma, mb = sum(a) / len(a), sum(b) / len(b)
        sa = (sum((v - ma) ** 2 for v in a) / len(a)) ** 0.5
        sb = (sum((v - mb) ** 2 for v in b) / len(b)) ** 0.5
        g = sb / max(1.0, sa)
        print(f'  色合わせ ch{c}: 平均 {ma:.1f}→{mb:.1f}、ばらつき ×{g:.2f}')
        bands.append(img.split()[c].point(lambda v, ma=ma, mb=mb, g=g: max(0, min(255, round((v - ma) * g + mb)))))
    return Image.merge('RGB', bands)


if __name__ != '__main__':
    raise SystemExit


mosaic = Image.new('RGB', ((t1[0] - t0[0]) * 256, (t1[1] - t0[1]) * 256), (90, 100, 80))
missing = 0
with ThreadPoolExecutor(4) as ex:
    for t, img in ex.map(get, tiles):
        if img is None:
            missing += 1
            continue
        mosaic.paste(img, ((t[0] - t0[0]) * 256, (t[1] - t0[1]) * 256))
if missing > len(tiles) // 10:
    sys.exit(f'取得に失敗したタイルが多すぎます（{missing}）')
box = (round(p0[0] - t0[0] * 256), round(p0[1] - t0[1] * 256), round(p1[0] - t0[0] * 256), round(p1[1] - t0[1] * 256))
img = mosaic.crop(box)
# 霞の除去（チャンネルごとに 0.5〜99.5 % を 0〜255 へ。fetch-gsi.mjs と同じ）
small = img.resize((512, 512))
bands = []
for c, band in enumerate(img.split()):
    h = sorted(small.split()[c].getdata())
    lo, hi = h[int(len(h) * 0.005)], h[min(len(h) - 1, int(len(h) * 0.995))]
    bands.append(band.point(lambda v, lo=lo, hi=hi: max(0, min(255, round((v - lo) * 255 / max(1, hi - lo))))))
img = Image.merge('RGB', bands)
img = match_wide(img)
out = os.path.join(DATA, 'terrain_mid.jpg')
img.save(out, quality=88)
json.dump({'file': 'terrain_mid.jpg', 'zoom': Z, 'rect': [-HALF, -HALF, 2 * HALF], 'width': img.width, 'height': img.height,
           'source': '国土地理院 地理院タイル（全国最新写真（シームレス））を加工'},
          open(os.path.join(DATA, 'terrain_mid.json'), 'w'), ensure_ascii=False)
print('書き出し', out, img.size, f'欠け {missing} タイル')
