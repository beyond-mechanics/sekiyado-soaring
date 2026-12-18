# Blender で作る機体・小物

`blender/` のスクリプトは、Blender（bpy）で機体や飛行場の小物を**手順として**組み立て、
glTF（`.glb`）に書き出します。手で作ったモデルと同じく、書き出した `.blend` を開けば Blender 上で直接直せます。
スクリプトを直して再実行すれば、何度でも同じものが作り直せます。

| スクリプト | 出力 | 内容 |
|---|---|---|
| `aircraft/duo_discus_t.py` | `assets/data/models/duo_discus_t.glb`（LOD0）・`duo_discus_t_lod1.glb`（LOD1） | 複座グライダー Duo Discus T の外形。主脚（開いた扉 2 枚・鋼管の腕と支柱・車軸）、機首下と主輪の前の曳航フック、翼端のそり、キャノピー左の小窓。表面は補助翼のすき間のテープ・主翼下面のジグザグの乱流テープ・排水口も焼き込み |
| `aircraft/super_dimona.py` | `super_dimona.glb`・`super_dimona_lod1.glb` | モーターグライダー Super Dimona TC100（赤い 2 本線、白いプロペラの先端だけ赤）。カウル前面にスピナーと左右の冷却空気の取り入れ口・あご下の口・着陸灯、前脚は 1 本の支柱とフォーク、翼端の航法灯（左赤・右緑）・垂直尾翼の上の衝突防止灯・左翼下のピトー管・尾部のスキッド |
| `aircraft/extra_330.py` | `godot/data/models/extra_330.glb`・`extra_330_lod1.glb` | 曲技機 Extra 330LX 風の低翼タンデム尾輪機（Godot 専用。白地に赤い翼端・方向舵、登録記号なし）。地上の尾下がり角は AircraftVisual が付ける |
| `aircraft/shinden.py` | `godot/data/models/shinden.glb`・`shinden_lod1.glb` | 九州飛行機 J7W1 震電（1945 年の試作局地戦闘機、エンテ型・推進式。Godot 専用）。先尾翼・後退翼の後ろ寄りに付く垂直尾翼 2 枚と小輪・枠つきの天蓋・胴体側面の空気取り入れ口・幅広の 6 翅プロペラ・引き込み脚と脚カバー。濃緑と明灰白、日の丸と黄色の識別帯（部隊記号・文字は無し）。外板の継ぎ目・鋲の列・塗装の剥げ（地金）・排気のすすは焼き込み。機首上面の機銃口は見た目だけ |
| `aircraft/hondajet.py` | `godot/data/models/hondajet.glb`・`hondajet_lod1.glb` | HondaJet HA-420 風の小型ビジネスジェット（Godot 専用）。主翼の上のエンジン（OTWEM）・T 尾翼・ウイングレット・引き込み脚。白地に銀灰と紺の細線の架空の塗装（メーカーのロゴ・塗装と登録記号は入れない） |
| `props/glider_trailer.py` | `glider_trailer.glb`・`_lod1` | グライダー運搬用の密閉トレーラー（ピストの横に 3 台） |
| `props/windsock.py` | `windsock.glb`・`_lod1` | 吹き流し（風向で回り、風が弱いと垂れる） |
| `props/pist_tent.py` | `pist_tent.glb`・`_lod1` | ピストのワンタッチテント・机・椅子・クーラーボックス・無線機 |
| `cockpit/duo_discus_t_cockpit.py` | `godot/data/models/cockpit_duo_discus_t.glb` | Duo Discus T 前席の内装（Godot のコックピット視点用） |
| `cockpit/super_dimona_cockpit.py` | `godot/data/models/cockpit_super_dimona.glb` | Super Dimona の両席の内装（同上） |
| `cockpit/extra_330_cockpit.py` | `godot/data/models/cockpit_extra_330.glb` | Extra 330LX の後席（機長席）の内装。前席は空席 |
| `cockpit/shinden_cockpit.py` | `godot/data/models/cockpit_shinden.glb` | 震電の操縦席（丸型計器・照準器の形・左の壁のスロットル・右の壁のフラップと脚のレバー） |
| `pilots.py`（`human.py`） | `godot/data/models/pilots_<機体>.glb` | 操縦席に座ったパイロット（MakeHuman の人体、CC0。`third_party/makehuman/`）。骨を回して背もたれに寄りかかり、足はペダル、手は操縦桿・スロットル・太ももへ。Godot の AircraftVisual が機体の glb の簡単な人形（`pilot_1`・`pilot_2`）の中身と差し替える（詳細モデルだけ）。帽子・サングラス・ヘッドセット・革の飛行帽・グライダーの 4 点式ベルト・靴は bpy で足す |
| `cockpit/hondajet_cockpit.py` | `godot/data/models/cockpit_hondajet.glb` | ホンダジェットの左席（大きな画面 3 枚・操縦輪・中央のスロットル 2 本とフラップ・脚のレバー）。画面の中身は Godot が描く |

小物の置き場所は `src/world/props.js` の `PLACES`（滑走路座標）。実際の位置が分かったらここを直します。

## 作り直す

```bash
# Blender 本体で
blender -b --factory-startup -P blender/aircraft/duo_discus_t.py -- --out assets/data/models --blend duo_discus_t.blend --render renders/duo.png
# Python の bpy モジュールでも同じ（pip install bpy==4.2.0、Python 3.11）
python blender/aircraft/duo_discus_t.py --out assets/data/models
```

- `--blend`：編集用の `.blend` を保存（LOD0 と LOD1 が別コレクション）
- `--render`：Cycles でプレビュー画像（`--views front34,side,nose,rear34`、`--samples`）
- シム（three.js）での見え方は `node scripts/model-preview/run.mjs renders/model-preview`（Playwright が必要）で、従来の形と並べて撮れます。`TYPE=dimona` でディモナ、`TYPE=props VIEWS=pist,sock` で小物。

- `--size`：焼き込むテクスチャの大きさ（既定 2048。LOD1 はその 1/4）。`--no-bake` で焼き込みを省くと数十秒で終わります（形だけ確かめるとき）
- Godot での見え方は `godot --path godot -s res://tools/model_preview.gd -- duo_discus_t 出力先 "" agx`（Compatibility 描画、空と太陽は main.gd と同じ）

glb を作り直して Godot に入れるときは、`python3 godot/tools/extract_glb_textures.py godot/data/models/<機体>.glb godot/data/models/<機体>_lod1.glb` で埋め込みのテクスチャを glb の隣（`<機体>_<機体>_base.jpg` など）へ書き出し、`godot/.godot/imported/<機体>*` を消してから `godot --headless --path godot --import` を実行します（Godot は隣に取り出し済みの画像があるとそれを使い続け、消しただけでは取り出しに失敗することがあります）。Duo・Dimona を `node godot/tools/sync_data.mjs` で写すと `godot/data/terrain_*.jpg` も `assets/data` の版で上書きされるので、そちらは `git checkout` で戻します。

GitHub Actions の「Blender models」は手動実行だけです（使用量の節約）。Actions タブから Run workflow で Blender 4.2 LTS と 5.2 LTS の両方で実行し、`.glb` とプレビューを成果物に残します。

## 表面の焼き込み（`surface.py`）

両機とも、塗装面（ガラス・タイヤ・金属・内装以外）を 1 枚のテクスチャにまとめて焼きます。glTF の標準の材質（ベースカラー・ざらつき・法線マップ・クリアコート）だけなので、three.js・Godot・UE5 のどれでも同じに見えます。

1. 塗装面を UV 展開して 1 枚のアトラスに
2. Cycles で位置・法線・接線・部品の種類・元の色・ざらつき・AO をテクセルごとに焼く
3. numpy で、機体ごとの `surface_features(S)` が汚れや線を描く（`S.paint(..., metal=1.0)` で地金も。`S.bugs`（前縁の虫）・`S.line`（パネルラインの溝）・`S.screws`（ビス）・`S.grime`（流れ方向のすじ汚れ）・`S.paint`（テープ・シール・滑り止め））
4. 溝やビスの高さの勾配から接空間の法線マップを作る

細い帯や文字（`stripe_red`・`stripe_blue`）は焼かずに形のまま残します（`keep`。焼くとテクセルの大きさで縁が階段状になるため）。

1 機 2048 px で 10 分ほど（4 コアの CPU）。描く内容の座標はシム座標（m）なので、場所を直すときはスクリプトの数字を変えるだけです。

## 操縦席の中と主翼の骨

- `interior`：キャノピーから見える範囲の内壁・座席・計器盤のフード・パイロット 2 名（`pilot_1`＝本人（前席・左席）、`pilot_2`）。コックピット視点では `pilot_1` の頭を隠す（目が頭の中にあるため）。three.js 版は glTF に `interior` があれば自前の内装を作らない
- パイロットの人体：`python blender/pilots.py --out godot/data/models`（数秒。焼き込みなし）。席ごとの腰・目・膝・足首・握る点は `pilots.py` の `seats()`（内装スクリプトの EYE・`P.legs`・操縦桿に合わせてあるので、内装を変えたらここも直す）。目の位置は「頭がキャノピーに当たらない」ことを優先して内装の EYE より低め・後ろにしてある席がある。`[human] 目の位置のずれ` は狙いに届かなかった量。Godot での確かめ方は `godot --path godot -s res://tools/model_preview.gd -- duo_discus_t 出力先 "" agx cabin`（操縦席に寄った 3 枚）
- `wing_rig`：主翼のしなり用の骨 `wing_L_0..3`・`wing_R_0..3`（根元→翼端）。ローカル Y が翼幅方向（外向き）、**ローカル X まわりの正の回転で翼端が上がる**。補助翼は 3 番目の骨（`_2`）、エアブレーキは Duo が `_1`、Dimona が `_0` に付いて一緒に動く。休みの姿勢は飛行中 1 g のたわみ（Duo は翼端で約 0.34 m 上がった形）

## 決まりごと（ほかの機体・小物を足すとき）

- **座標**：スクリプトの中は「シム座標」（右 +x・上 +y・後ろ +z、機首は -z、単位 m）で書き、`common.sim()` で Blender に渡す。glTF は Y-up で書き出すので、three.js にはそのまま、UE5 には読み込み時の自動変換で入ります。
- **原点**：機体は重心付近。地上では原点が地面から `gearH`（`src/sim/flight.js`）の高さ。小物は接地面の中心。
- **動く部品**：名前つきのノードにし、原点をヒンジ上に、ローカル X（方向舵はローカル Y）をヒンジ軸に合わせる。名前は `aileron_L/R`・`elevator`・`rudder`（`rudder_L/R` のように複数でも可）・`flap_*`（ローカル X まわりにフラップの開度どおり下がる）・`gear_main_L/R`／`gear_nose`（引き込み脚の付け根。子の脚と車輪ごとローカル X まわりに回して引き込む。角度は `godot/scripts/aircraft_visual.gd` の `GEAR_SWING`）・`airbrake_L/R`（ローカル Y にせり上がる。移動量は extras の `travel`）・`wheel_*`・`prop`（ローカル Z が回転軸）・`sock_pivot`／`sock_seg_*`（吹き流し）。
- **共通部品**：`common.py` の `canopy_fuselage`（キャノピーの縁・塗り分け・帯がメッシュの辺に一致する胴体）、`wheel`、`hinge_frame`／`place_hinged`、小物用の `run_object_script`。
- **LOD**：LOD0（近く・コックピット用）と LOD1（遠景・画質「低」用、LOD0 の 1/5 程度）を必ず両方。LOD1 のノード名は `名前_LOD1`（UE5 の命名と同じ）。
- **マテリアル**：Principled BSDF の基本色・粗さ・金属・クリアコート・アルファだけ（glTF の metallic-roughness と KHR_materials_clearcoat に載る範囲）。テクスチャを使うときは 2K まで。キャノピーの材質名は `canopy_glass` にする（Godot はこの名前でフレネルのガラス `godot/materials/canopy_glass.tres` に差し替える）。
- **写真**：参考にした部員の写真はリポジトリにもビルドにも入れない（顔が写っているため）。登録記号（JA…）も入れない。
- **寸法**：公開諸元と写真からの目測で作る近似形状。メーカー図面や市販モデルの複製はしない。

## 操縦席の内装（`cockpit/`）

コックピット視点でだけ使う内装です（LOD1 は作らない）。機体スクリプトの胴体断面とキャノピーの形をそのまま読み込み、
内壁・操縦席の縁・キャノピー枠の内側・計器盤・グレアシールド・座席・ペダル・操縦桿・レバー・自分の脚と胴とハーネスを作ります。
共通部品は `cockpit/parts.py`。出力は Godot 専用なので `godot/data/models/` に直接書き出します。

```bash
python blender/cockpit/duo_discus_t_cockpit.py --out godot/data/models
python blender/cockpit/super_dimona_cockpit.py --out godot/data/models
python blender/aircraft/extra_330.py --out godot/data/models
python blender/cockpit/extra_330_cockpit.py --out godot/data/models
python blender/aircraft/shinden.py --out godot/data/models
python blender/cockpit/shinden_cockpit.py --out godot/data/models
python blender/aircraft/hondajet.py --out godot/data/models
python blender/cockpit/hondajet_cockpit.py --out godot/data/models
godot --headless --path godot --import     # 取り込み直し
```

- 計器は**目印の空ノード**だけを置き、文字盤・針・画面は Godot（`godot/scripts/cockpit.gd`）が描きます。
  `inst_<種類>_<呼び径mm>`（丸型計器：asi・alt・vario・rpm・map・oilt・cht・fuel・slip）、`scr_<種類>_<幅mm>x<高さmm>`（画面：lxvario・flarm・radio・xpdr・engine）。
  ローカル Z が盤面の外向き。計器を足す・動かすときはスクリプトの `inst` の表の数字を変えるだけです。
- 動く部品は回転なしのノードで原点が支点：`stick`／`stick_2`・`pedal_L/R`（`_2`）・`brake_lever`・`trim_lever`・`throttle`・`prop_lever`・`choke`・`compass_card`。右手は `grip_R`、右肩は `shoulder_R`、目は `eye`。
- 色はスクリプト冒頭の `COLORS`、計器盤の位置と傾きは `PANEL_ORIGIN`・`PANEL_TILT`。**実機の写真が届いたら、まずここと計器の表を合わせます。**
