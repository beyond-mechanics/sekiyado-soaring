# 滑翔の道具（最適速度・最終滑空）の確かめ。公表値：Duo Discus T は最良滑空比 45（約 100 km/h）。
#   godot --headless --path godot -s res://tests/glide_computer_test.gd
extends SceneTree

var failed := 0


func _check(name: String, v: float, lo: float, hi: float) -> void:
	var ok := v >= lo and v <= hi
	print("%s %s = %.2f（%.2f〜%.2f）" % ["OK" if ok else "NG", name, v, lo, hi])
	if not ok:
		failed += 1


func _init() -> void:
	var a := FlightModel.aircraft("glider")
	var bg := GlideComputer.best_glide(a, a.mass)
	_check("最良滑空比", bg.y, 44.0, 46.0)
	_check("最良滑空速度 km/h", bg.x * 3.6, 93.0, 107.0)
	_check("90 km/h の沈下率", GlideComputer.sink(a, a.mass, 25.0), 0.54, 0.60)
	# マクレディ値を上げるほど、また下降気流の中ほど、速く飛ぶ
	var v0 := GlideComputer.speed_to_fly(a, a.mass, 0.0)
	var v1 := GlideComputer.speed_to_fly(a, a.mass, 1.0)
	var v2 := GlideComputer.speed_to_fly(a, a.mass, 2.0)
	_check("MC 1 の最適速度 km/h", v1 * 3.6, 115.0, 140.0)
	_check("MC 2 − MC 1 km/h", (v2 - v1) * 3.6, 5.0, 40.0)
	_check("下降気流 2 m/s の中（MC 0）km/h", GlideComputer.speed_to_fly(a, a.mass, 0.0, -2.0) * 3.6, v2 * 3.6 - 0.1, v2 * 3.6 + 0.1)
	# 水バラスト 80 kg：最良滑空比は同じで、速度が √(700/620) 倍になる
	var bw := GlideComputer.best_glide(a, a.mass + 80.0)
	_check("バラストありの最良滑空比", bw.y, bg.y - 0.5, bg.y + 0.5)
	_check("バラストありの速度の比", bw.x / bg.x, 1.03, 1.10)
	_check("160 km/h の沈下率の差（バラストなし − あり）", GlideComputer.sink(a, a.mass, 44.4) - GlideComputer.sink(a, a.mass + 80.0, 44.4), 0.05, 0.40)
	# 最終滑空：無風で 10 km を最良滑空比で飛ぶと約 222 m 使う。向かい風 5 m/s では多く使う
	_check("無風 10 km の高度の消費", 1000.0 - GlideComputer.arrival_height(a, a.mass, v0, 1000.0, 10000.0, 0.0), 215.0, 230.0)
	_check("向かい風 5 m/s での消費", 1000.0 - GlideComputer.arrival_height(a, a.mass, v0, 1000.0, 10000.0, 5.0), 260.0, 290.0)
	_check("追い風 5 m/s での消費", 1000.0 - GlideComputer.arrival_height(a, a.mass, v0, 1000.0, 10000.0, -5.0), 180.0, 200.0)
	print("OK 滑翔の道具" if failed == 0 else "%d 件が範囲外" % failed)
	quit(1 if failed else 0)
