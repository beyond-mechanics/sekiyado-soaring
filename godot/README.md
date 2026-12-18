# 関宿SIM Godot 4 版（試作 6.0.0-alpha.1）

部活で安心して使えるよう、ライセンス上の心配がない完全無料のエンジン **Godot 4（MIT ライセンス）** で作り直している版です。
ロイヤリティ・利用者登録・売上報告などは一切ありません。書き出した実行ファイルも自由に配れます（Godot の著作権表示を同梱するだけ）。

既存の Electron＋three.js 版（リポジトリ直下）には手を入れず、ここで並行開発します。

## 構成

| 場所 | 中身 |
| --- | --- |
| `core/` | 飛行コア（大気・飛行モデル・航空機曳航・ウインチ曳航）。`src/sim/*.js` の 1 対 1 移植（GDScript） |
| `scripts/terrain.gd` | 地形。高さの補間は `src/world/terrain.js` と同じ式（滑走路周辺 DEM5＋8 km 四方＋約 300 km 四方の遠景＋約 800 km 四方の最遠景、地球の丸み付き） |
| `scripts/kanto_terrain.gd` | 関東一円と富士山（東西約 224 km × 南北約 256 km）の地形。約 31 m の標高（`data/kanto/dem_*.bin`）を 32 km → 2 km 四方の四分木で、カメラに近いほど細かく描く。写真は `data/kanto/kanto_photo.jpg`（Texture2DArray）。取り直しは `tools/fetch_kanto.py`（Actions の `fetch-kanto.yml`） |
| `scripts/photo_stream.gd` | 機体の周り（約 8〜16 km 四方）の航空写真を、飛行中に地理院タイル（ズーム 15、約 4 m/画素。すぐ周りの 3〜4 km 四方はズーム 16、約 2 m/画素）から取得して差し込む。取得したタイルは `user://gsi_cache/` に保存。メニューの「8 km より外の航空写真」で切れる |
| `scripts/gsi_buildings.gd` | 8 km 四方の外の建物を、国土地理院の最適化ベクトルタイル（建築物、ズーム 16）から飛行中に取得し、実際の形で立体にする（壁・窓・屋根の作り方は 8 km 四方の中と同じ。高さは種類と面積から推定）。試験用の見本は `tests/fixtures/gsi/`（`tools/fetch_gsi_samples.py`） |
| `scripts/city_skyline.gd` | 都心・大宮・横浜などの街並み（4 階以上）と関東一円の高い建物（25 m・8 階以上）・駅舎を、OpenStreetMap の実際の輪郭と高さで描く（`data/kanto/skyline.bin`、`tools/fetch_skyline.py` を Actions `fetch-skyline.yml` で）。高層は画質に応じて 20〜70 km 先まで見える。東京スカイツリー・東京タワーは形を作って置く。同じ建物は `gsi_buildings.gd` では作らない |
| `shaders/city.gdshader`・`shaders/city_beacon.gdshader` | 上の街並みの外壁。壁の寸法（m）から階・窓割りを式で描く（事務所・ガラス張り・集合住宅のベランダ・横連窓・窓なしの 5 種。建物ごとに色と窓割りが変わる）。遠くでは窓の模様を平均の色へ溶かしてちらつきを防ぐ。ガラスは空の色を式で映す。夕方は部屋ごとに窓明かりが灯り、高さ 60 m 以上には航空障害灯（赤の不動・明滅、150 m 以上は白の閃光）が付く。100 m 以上の屋上にはヘリポートの標識 |
| `shaders/city_lights.gdshaderinc` | 夕方、土地被覆の「市街地」に街の明かりを式で灯す（`ground.gdshader`・`far.gdshader` から使う） |
| `scripts/road_traffic.gd`・`shaders/car.gdshader` | 8 km 四方の国道・県道など約 180 km を走る車（乗用車とトラック、左側通行、橋の上は桁の高さ）。道路の線は `data/roads.json`（`tools/build_roads.mjs` が `assets/data/osm.json` から作る。© OpenStreetMap contributors）。夕方は前照灯と尾灯が光る。画質「軽量」と `--nocars` では出さない |
| `tools/city_lab.gd` | 街並みだけを素早く描いて確かめる道具（`godot --path godot -s tools/city_lab.gd -- --out=a.png --pos=x,z --alt= --yaw= --pitch= --hour=`） |
| `scripts/auto_scenery.gd` | 8 km 四方の外に、土地被覆と航空写真の色から木（通信できないときは家も）を自動で置く（機体の周り 1.2〜3.5 km） |
| `scripts/thermal_sources.gd` | 土地被覆から上昇気流の発生源を選ぶ（`src/world/thermalSources.js` の移植） |
| `scripts/scenery.gd` | 建物（OSM 約 15,000 棟）・樹木（約 42,000 本）・川面・ヨシ・送電線・橋・目印。Electron 版の生成コードで作って書き出したものを読む |
| `scripts/grass_field.gd`・`shaders/grass.gdshader` | 低空・地上でカメラの周り（画質「標準」28 m／「高」45 m／「最高」60 m、「軽量」は無し）に生やす立体の草の株。色は根元の航空写真から取り、舗装・畑・水の上には生やさない |
| `data/near/` | 近景の写真素材（CC0：ambientCG・Poly Haven）。芝・枯れ草・畑の土は地面（`shaders/ground.gdshader`）、瓦・モルタルは建物（`shaders/building.gdshader`）、樹皮は木の幹。色は今までどおり航空写真・頂点色で、素材からは明るさのむらと凹凸だけを足す。取り直しは `tools/fetch_near_textures.py`（Actions の `fetch-near-textures.yml`）、出典は `data/near/CREDITS.json` |
| `scripts/pattern_guide.gd` | 場周経路ガイド（RWY 18 に降りる練習用）。空に点線の経路と、チェックポイント（200 m）・ベース旋回（150 m）・最終旋回（110 m）の門（目標高度 ±15 m の枠）、接地目標の十字。画面に今の区間・目標高度との差・進入速度の目安を出し、門を通った高度を着陸後の評価に載せる。東側（左回り）・西側（右回り）をメニューで選ぶ。チェックポイント 200 m は運輸安全委員会の報告書（AA2006-2-2）の記述から、ほかの位置・高度は練習用の目安（実際の運用はクラブの規定に従う） |
| `scripts/track_view.gd` | 着陸後の結果画面の図：着陸前の数分間の航跡を航空写真に高度で色分けして描き、場周ガイドの点線・接地目標・接地点を重ねる。右に接地点までの距離と高度の縦断図 |
| `scripts/traffic.gd` | ほかのグライダー（メニューで 0・3・6 機）。生きている上昇気流の中を半径 60〜120 m で旋回して昇り、雲底の手前か気流が弱まるとほかの気流へ移る（同じ気流の中は同じ向きに回る）。FLARM の LED（3 km 以内の向き、500 m 以内は赤く点滅）と地図にも出す。飛行の計算とは別で、自機とはぶつからない |
| `scripts/clouds.gd` | 積雲（上昇気流の寿命に合わせて育って消える）と、地面に落ちる雲の影 |
| `scripts/cockpit.gd`・`instrument_faces.gd`・`cockpit_screens.gd` | 室内ビュー。内装は Blender 製（`data/models/cockpit_*.glb`、`blender/cockpit/`）。丸型計器は文字盤の上に立体の針（速度計・高度計 2 針・昇降計・コンパスカード、ディモナ・Extra・震電は回転計・吸気圧・油温・CHT・燃料・旋回計も）、デジタル昇降計・FLARM・無線機・トランスポンダーは画面。ホンダジェットは大きな画面 3 枚（主飛行表示 2 枚：姿勢・速度 kt・高度 ft・方位、多機能表示：N1・地図）。操縦桿・ペダル・レバー・腕・ヨーストリングが動く。計器盤の白い札（内装の `placard_*`）には制限速度などの文字を載せる（`cockpit.gd` の `PLACARDS`） |
| `scripts/sim_audio.gd` | 効果音（風切り音・バリオ・エンジン・車輪・バフェット・索の離脱音）。音源ファイルは使わず起動時に合成 |
| `scripts/aircraft_visual.gd` | Blender 製の機体（glTF）を置き、舵面・エアブレーキ・車輪・プロペラを動かす。機体は Duo Discus T・Super Dimona・Extra 330LX（曲技機、尾輪式なので地上では尾を下げて見せ、前席は空席。横転・宙返りができ、追尾カメラは飛行方向の後ろから追う） |
| `scripts/smoke_trail.gd` | 曲技機のスモーク（CPUParticles3D、煙の粒は丸くぼかした板。濃さは color_ramp の不透明度、色はシェーダーで白に固定） |
| `scripts/figure_judge.gd` | 曲技の判定（横転・宙返り）。終わったときに出来ばえ（高度・方位のずれ・最大荷重）を画面中央に出す。試験は `tests/figure_judge_test.gd`（`tests/run.sh` から） |
| `scripts/g_vignette.gd` | 室内ビューで大きな荷重が続くと視界が狭く暗くなる（+5 G から）、マイナス荷重で赤くかすむ（−2.5 G から） |
| `scripts/glide_computer.gd` | 滑翔の道具：極曲線（飛行コアと同じ係数、水バラスト込み）から、マクレディ値に合わせた最適速度と、滑走路までの最終滑空の到達高度（経路に沿った風込み）を求める。画面左の上昇気流の欄の下に「MC・最適速度・速く／遅く」と「滑走路まで ○ km 到達高度 ±○ m」を出す（滑空場から 1.5 km 以上離れたとき）。試験は `tests/glide_computer_test.gd` |
| `scripts/main.gd` | 景色・カメラ・計器・メニュー。飛行コアを 120 Hz で回す |
| `shaders/` | 地面（航空写真）と遠景（土地被覆の色分け） |
| `data/` | `assets/data` から写した地図と機体（`node godot/tools/sync_data.mjs` で更新） |
| `data/scenery/` | 景観の書き出し（`node godot/tools/bake_scenery.mjs --quality 3`。Playwright の Chromium の中で `src/world` をそのまま動かし、glTF と置き場所の bin にする） |
| `tests/` | JS 版との一致テスト（23 シナリオ：滑空・旋回・失速・スピンと回復・最終旋回でのスピン・横風着陸・バウンド・水バラスト・風の層・離陸・曳航など）、曲技の判定、滑翔の道具 |

座標：x=東・y=上・z=南（m）。JS 版の飛行コアと Godot の座標系が同じなので、変換はありません。

## 動かし方

1. https://godotengine.org/download から **Godot 4.7**（標準版、.NET 版ではない方）を入れる。インストール不要で、展開して起動するだけです。
2. Godot を起動 →「インポート」→ このフォルダの `project.godot` を選ぶ → 「インポートして編集」。初回は写真と機体の取り込みに 1 分ほどかかります。
3. 右上の ▶（F5）で起動。

配布用の実行ファイルは GitHub の Actions →「Godot build」→ Run workflow で Windows・Mac・Linux 分が一度に作れます（Linux の実行環境だけで書き出すので安い）。PR では動きません。

## 一致テスト

```
./godot/tests/run.sh          # GODOT=/path/to/godot で Godot の場所を指定できます
```

JS 版で参照軌跡を作り、Godot（ヘッドレス）で同じ操作を与えて位置・速度・角度の差を比べます。許容誤差は UE5 版と同じ位置 5 cm・速度 1 cm/s・角度 0.001 rad。
現状の実測差は位置 1e-12〜1e-6 m 程度です（ウインチの索の張力だけ 32 bit の Vector3 を通るので 1e-7 m 台）。`src/sim/` の JS を変えたら `godot/core/` も同じように直してください（Actions の `godot-flightcore.yml` が PR のたびに Linux で確かめます）。

## 操作（Electron 版と同じ）

| キー | 操作 |
| --- | --- |
| ← → | 補助翼 |
| ↑ ↓ | 昇降舵（↓ で機首上げ） |
| Z / X | 方向舵。地上の向きもこれで変える（アシスト時は ← → でも曲がる） |
| [ / ] | トリム −/+ 5 km/h |
| B ／ A・Q | エアブレーキ（B で全開・閉、A で少しずつ開く・Q で少しずつ閉じる。ゲームパッドは左トリガー）。震電・ホンダジェットはフラップ |
| U | 脚の上げ下げ（震電・ホンダジェット。脚を上げたまま接地すると胴体着陸） |
| . | 車輪ブレーキ（震電・ホンダジェット。接地してスロットルを絞り切ると自動でもかかる） |
| K | スモーク（Extra 330LX だけ。空中に白い煙を残す） |
| R | 曳航索・ウインチ索の切り離し |
| 1 / 2 | マクレディ値 −/+ 0.5 m/s（次の上昇気流で見込む上昇率。最適速度と最終滑空の計算に使う） |
| T | 水バラスト（Duo Discus T だけ）。発航前の地上で 80 kg を積む／降ろす。空中では捨て始める／止める（約 2 分で空になる） |
| E / W / S | エンジン、スロットル（ディモナ・Extra・震電・ホンダジェット） |
| C | 視点（追尾／コックピット／外部／地上） |
| G | 上昇気流ガイド |
| L | 場周経路ガイド（対地 450 m より下で表示。発航「場周経路（ダウンウインドから）」で場周だけを練習できる） |
| M | 音の ON／OFF（風切り音・バリオ・エンジンなど） |
| V / Shift+V | フライト録画の開始・停止／直近 30 秒を保存（ダウンロードフォルダーに JSON。`scripts/blender_import_flight.py` で Blender に読み込める） |
| マウスドラッグ・ホイール | 見回し・ズーム |
| Esc | 一時停止／メニュー |
| Backspace | やり直し |

ゲームパッド・ジョイスティックの左スティックで補助翼・昇降舵、右スティックで方向舵。左トリガー＝エアブレーキ、右トリガー＝スロットル（モーターグライダー）、A＝エアブレーキ全開・閉、B＝索の切り離し、X＝エンジン、Y＝視点、スタート＝一時停止、LB／RB＝トリム。

## 同梱の航空写真と遠くの地形

- 滑走路周辺（約 2×3 km）約 0.5 m/画素、そのまわりの場周経路・最終進入の範囲（約 3.6×5.6 km、`data/terrain_ring.jpg`、`tools/fetch_gsi_ring.py`）約 1 m/画素、8 km 四方 約 1.9 m/画素、遠景の 50 km 四方 約 16 m/画素の航空写真を同梱しています
  （国土地理院 地理院タイルを加工。`tools/fetch_gsi_near.py`・`tools/fetch_gsi_mid.py` を GitHub Actions の `fetch-gsi-near.yml`・`fetch-gsi-mid.yml` で実行して取得）。
- 地形は約 300 km 四方の遠景の外側に、約 800 km 四方の最遠景（`data/outer_dem.bin`、約 1.6 km 間隔）があります。
  日本アルプス・八ヶ岳・会津の山々・太平洋の海岸線まで地平線に見えます。色は標高から（海・平地・山の森・2300 m より上の雪）。
  `python3 tools/build_outer_dem.py` で作り直せます（Mapzen/AWS Terrain Tiles、遠景と同じ出典）。

## 高解像度の航空写真と標高

メニューの「高解像度の航空写真と標高を取得」を押すと、国土地理院の地理院タイル（全国最新写真・DEM5A）をこのアプリが直接取得して、
滑走路周辺 約 0.5 m/画素・8 km 四方 約 2 m/画素・遠景の 50 km 四方 約 16 m/画素の写真と、滑走路周辺の約 4 m 間隔の標高を作ります（約 900 タイル、1〜3 分、インターネット接続が必要）。
標高は飛行の計算にも使うので、堤防や土手の高さが地面の見た目と一致します（欠測の点は同梱の標高で補います）。
保存先はユーザーデータフォルダーの `hires/`（Windows：`%APPDATA%\Godot\app_userdata\<アプリ名>\hires`）で、次の起動から使われます。
「軽量」では滑走路周辺の写真は同梱のまま（メモリ節約）です。出典の表示は国土地理院の利用規約に従ってメニューに出しています。

## 画質

ノート PC（内蔵 GPU）でも動くよう、普段の描画は Godot の **Compatibility（OpenGL 3.3）** です。メニューの「画質」で選べます。

| 画質 | 中身 |
| --- | --- |
| 軽量（ノート PC） | 影なし、内部解像度 75%、木を 45% に間引く、建物は 3 km まで |
| 標準 | 影あり、木 75%、建物 5.5 km まで |
| 高 | 影 4096・MSAA 4x、木はすべて、建物 8 km まで |
| 最高（強い GPU） | 描画方式を **Forward+（Vulkan）** に切り替えて起動し直す。遮蔽（SSAO）・間接光（SSIL）・グロー・ボリュームフォグ・影 4 段 |

「最高」は Vulkan が使えない PC では自動で OpenGL に戻ります（その場合は「高」と同じ見た目）。

## Electron 版からまだ移していないもの

- 録画の書き出し先の選択（いまはダウンロードフォルダー固定）
