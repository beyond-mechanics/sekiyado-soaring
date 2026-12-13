# 滑走路のまわり（場周経路・両方向の最終進入）の航空写真を約 1 m/画素（ズーム 17）で同梱する。
#   範囲：x −1800〜+1800 m、z −2800〜+2800 m（東西の場周経路と、RWY 18・36 の最終進入を含む）
#   → godot/data/terrain_ring.jpg と ring.json。詳細域（約 0.5 m/画素）の外側、8 km 四方（約 1.9 m/画素）の内側に貼る（terrain.gd）。
# 色は、同じ範囲の今の 8 km 四方の写真（terrain_wide.jpg）に平均・ばらつきを合わせて、境目で色が変わらないようにする。
# クラウドの作業環境からは国土地理院に届かないので、GitHub Actions（.github/workflows/fetch-gsi-ring.yml）で実行してコミットする。
# 出典：国土地理院（地理院タイル）。利用規約 https://maps.gsi.go.jp/development/ichiran.html
import json, os
from PIL import Image
from fetch_gsi_near import fetch, levels, apply, meta, DATA

RING = {"xmin": -1800.0, "zmin": -2800.0, "width": 3600.0, "depth": 5600.0}

if __name__ == '__main__':
    img, missing = fetch(17, RING['xmin'], RING['zmin'], RING['width'], RING['depth'])
    wide = Image.open(os.path.join(DATA, 'terrain_wide.jpg')).convert('RGB')
    k = wide.width / meta['size']
    box = (round((RING['xmin'] - meta['xmin']) * k), round((RING['zmin'] - meta['zmin']) * k),
           round((RING['xmin'] + RING['width'] - meta['xmin']) * k), round((RING['zmin'] + RING['depth'] - meta['zmin']) * k))
    ref = wide.crop(box)
    out = apply(img, levels([img]), ref)
    path = os.path.join(DATA, 'terrain_ring.jpg')
    out.save(path, quality=86)
    json.dump(dict(RING, zoom=17, px=list(out.size)), open(os.path.join(DATA, 'ring.json'), 'w'))
    print('書き出し terrain_ring.jpg', out.size, os.path.getsize(path) // 1024, 'KB、欠け', missing, 'タイル')
