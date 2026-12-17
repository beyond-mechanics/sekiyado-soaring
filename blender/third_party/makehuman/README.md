# MakeHuman の人体（CC0）

`blender/human.py`・`blender/pilots.py` が操縦席のパイロットを作るときに読む、MakeHuman の基本データです。

| ファイル | 中身 |
|---|---|
| `base.obj` | 基本メッシュ（体・目などの補助形状を含む。dm 単位、+Z が顔の向き） |
| `default.mhskel` | 既定の骨格（163 本の骨、関節は頂点の平均で決まる） |
| `default_weights.mhw` | 骨ごとの頂点ウェイト |
| `LICENSE.ASSETS.md` | CC0 1.0 の全文 |

- 出所：<https://github.com/makehumancommunity/makehuman>（コミット a8bc2d54ff0ac92e78ff71431b1023eda42bf482、2024-06-26）の `makehuman/data/3dobjs/` と `makehuman/data/rigs/`。
- ライセンス：MakeHuman のプログラムは AGPL ですが、**基本メッシュ・骨格・ウェイトなどの素材は CC0 1.0**（2020 年 9 月に CC0 で公開）。MakeHuman 公式の LICENSE.md は「書き出したモデルや描画結果に MakeHuman は何の権利も主張しない」と明記しています。ここでは AGPL のプログラムは使わず、素材の数値だけを読んでいます。インストーラーに入るのはポーズを付けて減らしたメッシュ（`godot/data/models/pilots_*.glb`）だけです。
- 実在の人物には似せていません（基本メッシュの中性的な顔のまま、サングラスと帽子・ヘッドセット）。

取得し直すとき：

```bash
git clone --depth 1 --filter=blob:none --sparse https://github.com/makehumancommunity/makehuman mh
cd mh && git sparse-checkout set --no-cone '/LICENSE*' '/makehuman/data/3dobjs/base.obj' '/makehuman/data/rigs/default*'
```

参考：Humanoit（ブラウザの人体エディタ）も検討しましたが、人体メッシュ・骨格・肌の絵が Epic Games（MetaHuman）由来で Unreal Engine の使用許諾が付くため使っていません（2026-12-17）。
