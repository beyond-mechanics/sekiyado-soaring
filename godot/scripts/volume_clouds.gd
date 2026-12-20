# 立体雲（画質「最高」＝ Forward+ だけ）。画面いっぱいの板に shaders/volume_clouds.gdshader を貼る。
# 雲の位置は clouds.gd の雲の中心（上昇気流の真上の積雲＋周りの雲）から分布図を作る（src/world/atmospherePass.js の makeWeather と同じ）。
# 板の雲（ビルボード）はこの間は隠し、雲の影マップはそのまま使う。
class_name VolumeClouds
extends MeshInstance3D

const WEATHER_HALF := 60000.0
const S := 1024

var material := ShaderMaterial.new()
static var _noise: NoiseTexture3D
static var _big: NoiseTexture3D
static var _detail: NoiseTexture3D


func _init() -> void:
	var q := QuadMesh.new()
	q.size = Vector2(1, 1)
	mesh = q
	material.shader = load("res://shaders/volume_clouds.gdshader")
	material_override = material
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	extra_cull_margin = 16384.0
	ignore_occlusion_culling = true
	visible = false
	if _noise == null:
		# 3D ノイズ 3 種（どれも繰り返し可能）：大きなうねり（Perlin）、もくもく（逆 Worley）、縁の細かいこぶ（逆 Worley）
		_big = _make_noise(64, FastNoiseLite.TYPE_PERLIN, 3, 3.0, 21, false)
		_noise = _make_noise(128, FastNoiseLite.TYPE_CELLULAR, 3, 5.0, 11, true)
		_detail = _make_noise(64, FastNoiseLite.TYPE_CELLULAR, 2, 4.0, 5, true)
	material.set_shader_parameter("big3", _big)
	material.set_shader_parameter("detail3", _detail)
	material.set_shader_parameter("noise3", _noise)


static func _make_noise(n: int, type: int, octaves: int, cells: float, sd: int, inv: bool) -> NoiseTexture3D:
	var fn := FastNoiseLite.new()
	fn.noise_type = type
	if type == FastNoiseLite.TYPE_CELLULAR:
		fn.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
	fn.fractal_type = FastNoiseLite.FRACTAL_FBM
	fn.fractal_octaves = octaves
	fn.frequency = cells / float(n)
	fn.seed = sd
	var t := NoiseTexture3D.new()
	t.width = n
	t.height = n
	t.depth = n
	t.seamless = true
	t.invert = inv
	t.normalize = true
	t.noise = fn
	return t


func build(clouds: Clouds, atmo: Atmo, height: Callable) -> void:
	var mpp := 2.0 * WEATHER_HALF / S
	var cov := PackedFloat32Array()
	cov.resize(S * S)
	var top := PackedFloat32Array()
	top.resize(S * S)
	var base := PackedFloat32Array()
	base.resize(S * S)
	var wsum := PackedFloat32Array()
	wsum.resize(S * S)
	var lo := INF
	var hi := -INF
	for c in clouds.centers:
		if c.size < 20.0:
			continue
		var R0: float = c.size * 0.95
		var H0: float = c.tall + c.size * 0.45
		var B: float = height.call(c.x, c.z) + atmo.cloud_base
		var th := 1.0 if c.t != null else 0.0
		lo = minf(lo, B)
		hi = maxf(hi, B + H0)
		# 1 つの雲を、真ん中の高い塔と周りの低いこぶ 3〜5 個に分ける（形が丸い山 1 つにならないように）
		var rs := absi(int(c.x * 7.13 + c.z * 3.71)) % 2147483646 + 1
		var lumps := [[0.0, 0.0, R0 * 0.85, H0]]
		var nl := 3 + rs % 3
		var a0 := float(rs % 628) / 100.0
		for li in nl:
			rs = (rs * 16807) % 2147483647
			var u := float(rs) / 2147483647.0
			var ang := a0 + TAU * (li + 0.3 * u) / nl
			var off := R0 * (0.38 + 0.3 * u)
			lumps.append([cos(ang) * off, sin(ang) * off, R0 * (0.42 + 0.2 * u), H0 * (0.45 + 0.4 * u)])
		for L in lumps:
			var R: float = L[2]
			var H: float = L[3]
			var cx: float = (c.x + L[0] + WEATHER_HALF) / mpp
			var cz: float = (c.z + L[1] + WEATHER_HALF) / mpp
			var rp := R / mpp * 1.3 + 2.0
			for j in range(maxi(0, floori(cz - rp)), mini(S - 1, ceili(cz + rp)) + 1):
				for i in range(maxi(0, floori(cx - rp)), mini(S - 1, ceili(cx + rp)) + 1):
					var q := (pow(i + 0.5 - cx, 2.0) + pow(j + 0.5 - cz, 2.0)) * mpp * mpp / (R * R)
					if q >= 1.6:
						continue
					var k := j * S + i
					var f := exp(-q * 1.6)
					cov[k] = maxf(cov[k], f * (0.95 + 0.1 * th))
					top[k] += H * f * f
					base[k] += B * f * f
					wsum[k] += f * f
	var data := PackedByteArray()
	data.resize(S * S * 3)
	for k in S * S:
		var ws := wsum[k] if wsum[k] > 0.0 else 1.0
		data[k * 3] = roundi(255.0 * minf(1.0, cov[k]))
		data[k * 3 + 1] = roundi(255.0 * minf(1.0, (top[k] / ws if wsum[k] > 0.0 else 600.0) / 3000.0))
		data[k * 3 + 2] = roundi(255.0 * minf(1.0, (base[k] / ws if wsum[k] > 0.0 else 1400.0) / 4000.0))
	var img := Image.create_from_data(S, S, false, Image.FORMAT_RGB8, data)
	material.set_shader_parameter("weather", ImageTexture.create_from_image(img))
	material.set_shader_parameter("weather_rect", Vector3(-WEATHER_HALF, -WEATHER_HALF, 1.0 / (2.0 * WEATHER_HALF)))
	if lo == INF:
		lo = 1000.0
		hi = 1100.0
	material.set_shader_parameter("slab", Vector2(lo - 30.0, lo + (hi - lo) * 1.15 + 60.0))
	# 雲は風下へゆっくり流れる（模様だけ。位置は上昇気流と結び付いたまま）
	material.set_shader_parameter("wind", atmo.mean_wind(atmo.cloud_base).normalized() * atmo.wind_speed * 0.6)   # 雲底の高さの風向


# 太陽と霞の色（時刻で変わる）
# twilight：日没後の暗さ（0＝昼〜1＝夜、main.gd の _twilight）。直射が消えた後の雲は空の光だけで、青灰色の影絵になる
func set_light(sun: DirectionalLight3D, env: Environment, twilight := 0.0) -> void:
	var d := sun.global_transform.basis.z.normalized()
	material.set_shader_parameter("sun_dir", d)
	var up := clampf(d.y * 1.8, 0.08, 1.0)
	var sc := sun.light_color
	material.set_shader_parameter("sun_col", Vector3(sc.r, sc.g, sc.b) * sun.light_energy * 1.5)
	# 日没後は天頂の空が暗く青くなる分だけ、雲の上から当たる空の光も暗く青く（以前は昼と同じで、薄明の空に白い雲が浮いていた）
	var amb := Vector3(0.62, 0.72, 0.9).lerp(Vector3(0.36, 0.42, 0.66), twilight) * (0.55 + 1.0 * up) * 0.36 * (1.0 - 0.9 * pow(twilight, 0.6))
	material.set_shader_parameter("amb_top", amb)
	var fc := env.fog_light_color
	# 雲の下側・影：空の青と霞の色の中間（影が茶色く汚れて見えないように）
	material.set_shader_parameter("amb_bot", Vector3(fc.r, fc.g, fc.b).lerp(Vector3(0.55, 0.64, 0.82), 0.5) * (0.4 + 0.6 * up) * 0.28)
	# 遠くの雲が溶ける霞の色：薄明では、光る地平線の帯より雲が暗い影絵に見えるよう抑える（以前は遠くの雲だけ白く浮いた）
	material.set_shader_parameter("fog_col", Vector3(fc.r, fc.g, fc.b) * (1.0 - 0.6 * twilight))
	# 雲底に当たる地面の照り返し（田畑と街の平均的な色 × 日の強さ）
	material.set_shader_parameter("ground_col", Vector3(0.20, 0.18, 0.14) * sun.light_energy * up)
	# 太陽が低い（高度 25° 未満）ほど雲の上側を金色に
	material.set_shader_parameter("golden", 1.0 - smoothstep(0.08, 0.42, d.y))
	material.set_shader_parameter("fog_density", env.fog_density)
