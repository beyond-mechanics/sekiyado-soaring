#!/usr/bin/env bash
# 飛行コアの一致テスト：JS 版で参照軌跡を作り、Godot（ヘッドレス）で同じ操作を与えて比べる。
#   GODOT=/path/to/godot ./godot/tests/run.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GODOT="${GODOT:-godot}"
OUT="$ROOT/godot/tests/build/reference"
node "$ROOT/godot/tests/make_reference.mjs" "$OUT"
# クラス名の一覧（.godot/）を作るため、最初に一度インポートする
"$GODOT" --headless --path "$ROOT/godot" --import >/dev/null 2>&1 || true
"$GODOT" --headless --path "$ROOT/godot" -s res://tests/flight_core_test.gd -- "$OUT"
# 曲技（横転・宙返り）の判定
"$GODOT" --headless --path "$ROOT/godot" -s res://tests/figure_judge_test.gd
# 滑翔の道具（最適速度・最終滑空）
"$GODOT" --headless --path "$ROOT/godot" -s res://tests/glide_computer_test.gd
