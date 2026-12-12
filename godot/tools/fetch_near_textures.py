#!/usr/bin/env python3
"""近景用の写真素材（CC0）を取得する。クラウドの作業環境からは Poly Haven・ambientCG に届かないので、
GitHub Actions（.github/workflows/fetch-near-textures.yml）で実行してブランチにコミットする。

  python3 godot/tools/fetch_near_textures.py --catalog   … 候補の一覧と見本の画像（godot/tools/_catalog/、作業用）
  python3 godot/tools/fetch_near_textures.py             … WANT の素材を godot/data/near/ へ（1k、CREDITS.json に出典）
"""
import io, json, os, sys, urllib.request, urllib.parse, zipfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
UA = {'User-Agent': 'sekiyado-soaring-near-textures'}

def get(url):
    req = urllib.request.Request(url, headers=UA)
    with urllib.request.urlopen(req, timeout=120) as r:
        return r.read()

def get_json(url):
    return json.loads(get(url))

KEYS = ['grass', 'lawn', 'meadow', 'ground', 'soil', 'mud', 'dirt', 'field', 'farm', 'asphalt', 'road', 'gravel',
        'roof', 'tile', 'plaster', 'stucco', 'wall', 'facade', 'siding', 'concrete', 'bark', 'leaves', 'leaf', 'hay', 'straw', 'reed']

def catalog_leaves():
    """葉の切り抜き素材の候補：ambientCG の Atlas（LeafSet など）と、Poly Haven の植物モデル"""
    items = []
    for q in ['leaf', 'leafset', 'foliage', 'branch', 'grass', 'plant']:
        url = 'https://ambientcg.com/api/v2/full_json?' + urllib.parse.urlencode({'type': 'Atlas', 'q': q, 'limit': 100, 'include': 'imageData,tagData'})
        try:
            j = get_json(url)
        except Exception as e:
            print('ambientCG', q, e); continue
        for a in j.get('foundAssets', []):
            pi = a.get('previewImage') or {}
            th = pi.get('128-PNG') or pi.get('256-PNG') or next(iter(pi.values()), None)
            items.append({'src': 'acg', 'id': a.get('assetId'), 'name': a.get('displayName'), 'cats': a.get('displayCategory'), 'tags': a.get('tags'), 'thumb': th})
    pm = get_json('https://api.polyhaven.com/assets?t=models')
    for k, a in pm.items():
        cats = [str(c).lower() for c in a.get('categories', [])]
        if any(c in cats for c in ['plants', 'nature', 'vegetation', 'trees']):
            items.append({'src': 'phm', 'id': k, 'name': a.get('name'), 'cats': a.get('categories'), 'tags': a.get('tags'),
                          'thumb': a.get('thumbnail_url') or f'https://cdn.polyhaven.com/asset_img/thumbs/{k}.png?width=128&height=128'})
    return items

def catalog():
    from PIL import Image, ImageDraw
    out = os.path.join(ROOT, 'godot', 'tools', '_catalog')
    os.makedirs(out, exist_ok=True)
    if os.environ.get('CATALOG') == 'leaves':
        return _sheets(catalog_leaves(), out)
    items = []
    ph = get_json('https://api.polyhaven.com/assets?t=textures')
    for k, a in ph.items():
        words = ' '.join([k] + [str(t) for t in a.get('tags', []) + a.get('categories', [])]).lower()
        if any(w in words for w in KEYS):
            items.append({'src': 'ph', 'id': k, 'name': a.get('name'), 'cats': a.get('categories'), 'tags': a.get('tags'),
                          'thumb': a.get('thumbnail_url') or f'https://cdn.polyhaven.com/asset_img/thumbs/{k}.png?width=128&height=128'})
    acg_raw = []
    for q in ['grass', 'ground', 'asphalt', 'roofing', 'plaster', 'facade', 'bark', 'gravel', 'concrete', 'leaf', 'wood siding', 'planks']:
        url = 'https://ambientcg.com/api/v2/full_json?' + urllib.parse.urlencode({'type': 'Material', 'q': q, 'limit': 120, 'include': 'imageData,tagData'})
        try:
            j = get_json(url)
        except Exception as e:
            print('ambientCG', q, e); continue
        for a in j.get('foundAssets', []):
            acg_raw.append(a)
            pi = a.get('previewImage') or {}
            th = pi.get('128-PNG') or pi.get('128-JPG-242424') or pi.get('256-PNG') or next(iter(pi.values()), None)
            items.append({'src': 'acg', 'id': a.get('assetId'), 'name': a.get('displayName'), 'cats': a.get('displayCategory'),
                          'tags': a.get('tags'), 'thumb': th})
    _sheets(items, out, acg_raw)

def _sheets(items, out, acg_raw=None):
    from PIL import Image, ImageDraw
    seen = set(); uniq = []
    for it in items:
        key = (it['src'], it['id'])
        if key in seen: continue
        seen.add(key); uniq.append(it)
    json.dump(uniq, open(os.path.join(out, 'catalog.json'), 'w'), ensure_ascii=False, indent=0)
    if acg_raw:
        json.dump(acg_raw[:3], open(os.path.join(out, 'acg_sample.json'), 'w'), indent=1)
    # 見本：1 枚に 8×8＝64 個
    S, PER = 160, 64
    for page in range(0, len(uniq), PER):
        sheet = Image.new('RGB', (8 * S, 8 * (S + 14)), (40, 40, 40))
        d = ImageDraw.Draw(sheet)
        for n, it in enumerate(uniq[page:page + PER]):
            x, y = (n % 8) * S, (n // 8) * (S + 14)
            try:
                im = Image.open(io.BytesIO(get(it['thumb']))).convert('RGB').resize((S - 4, S - 4))
                sheet.paste(im, (x + 2, y + 2))
            except Exception as e:
                d.text((x + 4, y + 40), 'no thumb', fill=(255, 0, 0))
            d.text((x + 2, y + S), f"{it['src']}:{it['id']}"[:26], fill=(255, 255, 255))
        sheet.save(os.path.join(out, f'sheet_{page // PER:02d}.jpg'), quality=85)
    print(len(uniq), 'candidates')

# 使う素材（src: ph=Poly Haven, acg=ambientCG）。--catalog の結果を見て決める
WANT = json.load(open(os.path.join(os.path.dirname(__file__), 'near_textures.json')))['materials'] if os.path.exists(os.path.join(os.path.dirname(__file__), 'near_textures.json')) else {}

def fetch():
    out = os.path.join(ROOT, 'godot', 'data', 'near')
    os.makedirs(out, exist_ok=True)
    from PIL import Image
    credits = {}
    for name, w in WANT.items():
        res = w.get('res', '1k')
        maps = {}
        if w['src'] == 'phm':
            # Poly Haven のモデル：glTF に含まれるテクスチャのうち、名前が filter に合うものを作業用フォルダへ（中身を見て使う部分を選ぶ）
            import re
            info = get_json(f"https://api.polyhaven.com/info/{w['id']}")
            files = get_json(f"https://api.polyhaven.com/files/{w['id']}")
            inc = files['gltf'][res]['gltf'].get('include', {})
            raw = os.path.join(ROOT, 'godot', 'tools', '_catalog', 'phm', w['id'])
            os.makedirs(raw, exist_ok=True)
            for path, f in inc.items():
                if re.search(w.get('filter', '.'), path, re.I) and path.lower().endswith(('.jpg', '.png')):
                    open(os.path.join(raw, os.path.basename(path)), 'wb').write(get(f['url']))
                    print('raw', path)
            credits[name] = {'source': 'Poly Haven', 'id': w['id'], 'name': info.get('name'), 'authors': list((info.get('authors') or {}).keys()),
                             'license': 'CC0 1.0', 'url': f"https://polyhaven.com/a/{w['id']}", 'used_for': w.get('note', '')}
            continue
        if w['src'] == 'ph':
            info = get_json(f"https://api.polyhaven.com/info/{w['id']}")
            files = get_json(f"https://api.polyhaven.com/files/{w['id']}")
            low = {k.lower(): v for k, v in files.items()}
            for kind, keys in {'albedo': ['diffuse', 'diff', 'albedo', 'col'], 'normal': ['nor_gl', 'normal'], 'rough': ['rough', 'roughness'], 'ao': ['ao'], 'alpha': ['alpha', 'opacity', 'mask']}.items():
                for k in keys:
                    if k in low and res in low[k]:
                        f = low[k][res].get('png') or low[k][res].get('jpg')
                        maps[kind] = get(f['url']); break
            credits[name] = {'source': 'Poly Haven', 'id': w['id'], 'name': info.get('name'), 'authors': list((info.get('authors') or {}).keys()),
                             'license': 'CC0 1.0', 'url': f"https://polyhaven.com/a/{w['id']}"}
        else:
            try:
                z = zipfile.ZipFile(io.BytesIO(get(f"https://ambientcg.com/get?file={w['id']}_{res.upper()}-JPG.zip")))
            except Exception:
                z = zipfile.ZipFile(io.BytesIO(get(f"https://ambientcg.com/get?file={w['id']}_{res.upper()}-PNG.zip")))
            for nm in z.namelist():
                low = nm.lower()
                for kind, tag in [('albedo', '_color'), ('normal', '_normalgl'), ('rough', '_roughness'), ('ao', '_ambientocclusion'), ('alpha', '_opacity')]:
                    if tag in low:
                        maps[kind] = z.read(nm)
            credits[name] = {'source': 'ambientCG', 'id': w['id'], 'authors': ['ambientCG (Lennart Demes)'], 'license': 'CC0 1.0',
                             'url': f"https://ambientcg.com/view?id={w['id']}"}
        for kind in w.get('maps', ['albedo', 'normal']):
            if kind not in maps:
                raise SystemExit(f'{name}: {kind} がありません（{w}）')
            im = Image.open(io.BytesIO(maps[kind]))
            size = w.get('size', 1024)
            if kind == 'alpha' or w.get('rgba') and kind == 'albedo':
                im = im.convert('RGBA' if kind == 'albedo' else 'L')
            else:
                im = im.convert('RGB')
            if im.size[0] > size:
                im = im.resize((size, size * im.size[1] // im.size[0]), Image.LANCZOS)
            ext = 'png' if im.mode in ('RGBA', 'L') else 'jpg'
            p = os.path.join(out, f'{name}_{kind}.{ext}')
            im.save(p, quality=90) if ext == 'jpg' else im.save(p, optimize=True)
            print(p, im.size)
        credits[name]['used_for'] = w.get('note', '')
    old = os.path.join(out, 'CREDITS.json')
    if os.path.exists(old):   # 以前に取った素材の出典は残す
        prev = json.load(open(old)).get('materials', {})
        prev.update(credits)
        credits = prev
    json.dump({'note': '近景の質感（すべて CC0 1.0。出典の表示義務は無いが記録しておく）', 'materials': credits},
              open(os.path.join(out, 'CREDITS.json'), 'w'), ensure_ascii=False, indent=2)

if __name__ == '__main__':
    catalog() if '--catalog' in sys.argv else fetch()
