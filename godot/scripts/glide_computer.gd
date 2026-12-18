# 滑翔の道具：極曲線から、マクレディ値に合わせた最適速度（speed-to-fly）と、目的地までの最終滑空の到達高度を求める。
# 極曲線は飛行コアと同じ係数（FlightModel.profile_cd と誘導抗力）から作るので、水バラストを積むと速度側へずれる。
# 速度は指示対気速度（IAS）[m/s]、沈下率は正で下向き [m/s]。
class_name GlideComputer
extends RefCounted


# 定常滑空の沈下率（海面上の密度での値。同じ IAS なら、高度が上がると真の沈下率は 1/σ 倍、滑空比は同じ）
static func sink(a: FlightModel.Aircraft, mass: float, v: float) -> float:
	var CL := 2.0 * mass * FlightModel.G / (FlightModel.RHO * a.S * v * v)
	var CD := FlightModel.profile_cd(a, CL) + a.k * CL * CL
	return v * CD / CL


# マクレディの最適速度：次の上昇気流で mc [m/s] で上がれると見込み、いま空気が air_w [m/s]（上向きが正）で動いているとき、
# 平均速度がいちばん高くなる巡航速度。（沈下率 + mc − air_w）／速度 が最小になる速度（極曲線への接線）。
# 失速速度の 1.1 倍から超過禁止速度の 9 割までを 0.25 m/s 刻みで探す
static func speed_to_fly(a: FlightModel.Aircraft, mass: float, mc: float, air_w := 0.0) -> float:
	var v := FlightModel.stall_speed(a, mass) * 1.1
	var v_max := a.vne * 0.9
	var best := v
	var best_k := INF
	while v <= v_max:
		var k := (sink(a, mass, v) + mc - air_w) / v
		if k < best_k:
			best_k = k
			best = v
		v += 0.25
	return best


# 最良滑空比とその速度（x＝速度、y＝滑空比）
static func best_glide(a: FlightModel.Aircraft, mass: float) -> Vector2:
	var v := speed_to_fly(a, mass, 0.0)
	return Vector2(v, v / sink(a, mass, v))


# 最終滑空：いまの高さ height [m]（目的地の標高からの高さ）から、距離 dist [m] 先へ速度 v（IAS）で滑空したときの到達高度 [m]。
# headwind：経路に沿った向かい風 [m/s]（追い風は負）、sigma：√(空気密度比)（真対気速度 = IAS / sigma）。
# 対地速度が 2 m/s を切るほどの向かい風では届かない（−INF）
static func arrival_height(a: FlightModel.Aircraft, mass: float, v: float, height: float, dist: float, headwind: float, sigma := 1.0) -> float:
	var vt := v / sigma
	var vg := vt - headwind
	if vg < 2.0:
		return -INF
	return height - dist * (sink(a, mass, v) / sigma) / vg
