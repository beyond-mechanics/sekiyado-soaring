# 出典とライセンス

- **地理院タイル**（国土地理院）：全国最新写真（シームレス）、数値標高モデル DEM5A・DEM10B を加工して使用。
  https://maps.gsi.go.jp/development/ichiran.html
  航空写真は霞を減らすため色調補正（レベル補正）しています。樹木の位置は航空写真の色から自動推定した近似です。
  関東一円と富士山の範囲は標高タイル（DEM10B 由来、ズーム 12）と写真（ズーム 12）を同梱し（`data/kanto/`）、
  機体の周りの写真（ズーム 15・16）と建物の形（最適化ベクトルタイル optimal_bvmap-v1 の建築物）は、飛行中にアプリが取得してパソコンに保存します。
  建物の高さはデータに無いため、種類（普通・堅ろう・高層）と面積から推定した近似です。通信できないときの家と、8 km 四方の外の木は、航空写真の色と土地被覆から自動で置いた近似です。
- **Terrain Tiles**（Mapzen / AWS Open Data、terrarium 形式）：遠景（約300km四方）の標高に使用。
  元データの出典：SRTM、GMTED2010、ETOPO1 ほか。https://github.com/tilezen/joerd/blob/master/docs/attribution.md
- **ESA WorldCover 10 m 2021 v200**（CC BY 4.0、AWS Open Data）：遠景（約300km四方）の土地被覆（森・畑・市街地・水面など）に使用。
  © ESA WorldCover project 2021 / Contains modified Copernicus Sentinel data (2021) processed by ESA WorldCover consortium.
  https://esa-worldcover.org/ 　縮小・分類ごとの色付けを加えて使用（scripts/build-far-landcover.mjs）。
- **OpenStreetMap**（© OpenStreetMap contributors、ODbL 1.0）：建物の輪郭・道路・川と池・樹林・送電線と鉄塔・橋の位置に使用。関東一円の高い建物・駅舎の輪郭と高さ（`data/kanto/skyline.bin`、Overpass API で取得し加工）にも使用。https://www.openstreetmap.org/copyright
  Godot 版の景観（godot/data/scenery）は、この OSM データから Electron 版と同じ生成コードで作った派生物です。
  車が走る道路の線（godot/data/roads.json）も、同じ OSM データから取り出した派生物です。
- **3D都市モデル（Project PLATEAU）**（国土交通省、PLATEAU サイトポリシーに基づき CC BY 4.0 互換）：幸手市（2024 年度）・杉戸町（2023 年度）の建築物モデル（LOD1）の輪郭と実測の高さを加工して使用（scripts/fetch-plateau.py → assets/data/plateau.json）。
  「3D都市モデル（Project PLATEAU）」（国土交通省）を加工して作成。https://www.mlit.go.jp/plateau/
- **関宿滑空場 ご利用の手引き**：滑走路の配置の参考。https://www.sekiyado-gf.jp/?page_id=39
- **Godot Engine**（MIT License）© Godot Engine contributors。全文は GODOT_LICENSES.txt
- **three.js**（MIT License）© 2010-2024 three.js authors
- **Electron**（MIT License）© Electron contributors / GitHub Inc.

機体の3Dモデルは写真や一般的な形状を参考にした近似で、実機の CAD データではありません。
本ソフトは簡易的な飛行モデルによる体験用です。実機訓練や航法には使用できません。

## 地面の PBR 素材（assets/data/pbr）

Poly Haven（https://polyhaven.com）の CC0 素材を 1K に縮小して同梱しています（aerial_grass_rock、brown_mud_leaves_01、asphalt_02。作者 Rob Tuytel）。CC0 のため表示義務はありませんが、出典として記します。詳細は assets/data/pbr/CREDITS.json。

## 近景の写真素材（godot/data/near）

低空・地上で近くに見える芝・枯れ草・畑の土・瓦・外壁・樹皮の質感に、次の CC0 素材を 1K（1024 px）で同梱しています。CC0 のため表示義務はありませんが、出典として記します。詳細は godot/data/near/CREDITS.json（取得は godot/tools/fetch_near_textures.py を GitHub Actions の fetch-near-textures.yml で実行）。

- 刈った草地（滑走路の芝・河川敷）：ambientCG `Grass004`（ambientCG (Lennart Demes)、CC0 1.0）https://ambientcg.com/view?id=Grass004
- 枯れ草（冬の土手・草地の明るい所）：Poly Haven `withered_grass`（Charlotte Baglioni、CC0 1.0）https://polyhaven.com/a/withered_grass
- 畑の土：Poly Haven `farm_soil`（Amal Kumar、CC0 1.0）https://polyhaven.com/a/farm_soil
- 勾配屋根の瓦（色は航空写真のまま、模様と凹凸だけ）：Poly Haven `grey_roof_tiles`（Rob Tuytel、CC0 1.0）https://polyhaven.com/a/grey_roof_tiles
- 外壁のモルタル（色は元のまま、むらと凹凸だけ）：Poly Haven `grey_plaster`（Rob Tuytel、CC0 1.0）https://polyhaven.com/a/grey_plaster
- 樹皮（ケヤキ）：Poly Haven `japanese_zelkova_bark`（Charlotte Baglioni、CC0 1.0）https://polyhaven.com/a/japanese_zelkova_bark
- 広葉樹の葉（1 枚ずつの写真を樹冠の形に並べ直して tree_atlas.png に）：ambientCG `LeafSet024`（ambientCG (Lennart Demes)、CC0 1.0）https://ambientcg.com/view?id=LeafSet024
- 竹・細い葉：ambientCG `LeafSet013`（ambientCG (Lennart Demes)、CC0 1.0）https://ambientcg.com/view?id=LeafSet013

ヨシ・ススキの株の絵（reed_atlas.png）は自前で描き、明暗のむらに上の枯れ草（withered_grass）を使っています。
