# 関宿SIM Godot 4 版（試作 6.0.0-alpha.1）

部活で安心して使えるよう、ライセンス上の心配がない完全無料のエンジン **Godot 4（MIT ライセンス）** で作り直している版です。
ロイヤリティ・利用者登録・売上報告などは一切ありません。書き出した実行ファイルも自由に配れます（Godot の著作権表示を同梱するだけ）。

既存の Electron＋three.js 版（リポジトリ直下）には手を入れず、ここで並行開発します。

## 構成

| 場所 | 中身 |
| --- | --- |
| `core/` | 飛行コア（大気・飛行モデル・航空機曳航・ウインチ曳航）。`src/sim/*.js` の 1 対 1 移植（GDScript） |
| `scripts/terrain.gd` | 地形。高さの補間は `src/world/terrain.js` と同じ式（滑走路周辺 DEM5＋8 km 四方＋約 300 km 四方の遠景、地球の丸み付き） |
| `scripts/thermal_sources.gd` | 土地被覆から上昇気流の発生源を選ぶ（`src/world/thermalSources.js` の移植） |
| `scripts/scenery.gd` | 建物（OSM 約 15,000 棟）・樹木（約 42,000 本）・川面・ヨシ・送電線・橋・目印。Electron 版の生成コードで作って書き出したものを読む |
| `scripts/clouds.gd` | 積雲（上昇気流の寿命に合わせて育って消える）と、地面に落ちる雲の影 |
| `scripts/cockpit.gd`・`panel_2d.gd` | 室内ビューの計器盤（速度計・バリオ・高度計・コンパス・デジタル昇降計）、操縦桿・レバー・ヨーストリング |
| `scripts/sim_audio.gd` | 効果音（風切り音・バリオ・エンジン・車輪・バフェット・索の離脱音）。音源ファイルは使わず起動時に合成 |
| `scripts/aircraft_visual.gd` | Blender 製の機体（glTF）を置き、舵面・エアブレーキ・車輪・プロペラを動かす |
| `scripts/main.gd` | 景色・カメラ・計器・メニュー。飛行コアを 120 Hz で回す |
| `shaders/` | 地面（航空写真）と遠景（土地被覆の色分け） |
| `data/` | `assets/data` から写した地図と機体（`node godot/tools/sync_data.mjs` で更新） |
| `data/scenery/` | 景観の書き出し（`node godot/tools/bake_scenery.mjs --quality 3`。Playwright の Chromium の中で `src/world` をそのまま動かし、glTF と置き場所の bin にする） |
| `tests/` | JS 版との一致テスト（10 シナリオ） |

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
現状の実測差は位置 6e-6〜5e-4 m 程度です。`src/sim/` の JS を変えたら `godot/core/` も同じように直してください（Actions の `godot-flightcore.yml` が PR のたびに Linux で確かめます）。

## 操作（Electron 版と同じ）

| キー | 操作 |
| --- | --- |
| ← → | 補助翼 |
| ↑ ↓ | 昇降舵（↓ で機首上げ） |
| Z / X | 方向舵 |
| [ / ] | トリム −/+ 5 km/h |
| B | エアブレーキ |
| R | 曳航索・ウインチ索の切り離し |
| E / W / S | エンジン、スロットル（ダイモナ） |
| C | 視点（追尾／コックピット／外部／地上） |
| G | 上昇気流ガイド |
| M | 音の ON／OFF（風切り音・バリオ・エンジンなど） |
| マウスドラッグ・ホイール | 見回し・ズーム |
| Esc | 一時停止／メニュー |
| Backspace | やり直し |

ゲームパッド・ジョイスティックの左スティックでも操縦できます。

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

- 立体雲（レイマーチング）、主翼のしなり（機体モデルに骨組みが入ったら）
- 地図、録画、高解像度写真（fetch-gsi）の読み込み
