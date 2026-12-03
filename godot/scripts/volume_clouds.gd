# 立体雲（画質「最高」＝ Forward+ だけ）。画面いっぱいの板に shaders/volume_clouds.gdshader を貼る。
# 雲の位置は clouds.gd の雲の中心（上昇気流の真上の積雲＋周りの雲）から分布図を作る（src/world/atmospherePass.js の makeWeather と同じ）。
# 板の雲（ビルボード）はこの間は隠し、雲の影マップはそのまま使う。
class_name VolumeClouds
extends MeshInstance3D

const WEATHER_HALF := 60000.0
const S := 1024

var material := ShaderMaterial.new()
static var _noise: NoiseTexture3D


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
		# 3D ノイズ：反転した細胞ノイズ（Worley）を重ねたもの。64³ で繰り返し可能
		var fn := FastNoiseLite.new()
		fn.noise_type = FastNoiseLite.TYPE_CELLULAR
		fn.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
		fn.fractal_type = FastNoiseLite.FRACTAL_FBM
		fn.fractal_octaves = 3
		fn.frequency = 4.0 / 64.0
		fn.seed = 11
		_noise = NoiseTexture3D.new()
		_noise.width = 64
		_noise.height = 64
		_noise.depth = 64
		_noise.seamless = true
		_noise.invert = true
		_noise.normalize = true
		_noise.noise = fn
	material.set_shader_parameter("noise3", _noise)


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
		var R: float = c.size * 0.95
		var cx: float = (c.x + WEATHER_HALF) / mpp
		var cz: float = (c.z + WEATHER_HALF) / mpp
		var rp := R / mpp + 2.0
		var H: float = c.tall + c.size * 0.45
		var B: float = height.call(c.x, c.z) + atmo.cloud_base
		var th := 1.0 if c.t != null else 0.0
		lo = minf(lo, B)
		hi = maxf(hi, B + H)
		for j in range(maxi(0, floori(cz - rp)), mini(S - 1, ceili(cz + rp)) + 1):
			for i in range(maxi(0, floori(cx - rp)), mini(S - 1, ceili(cx + rp)) + 1):
				var q := (pow(i + 0.5 - cx, 2.0) + pow(j + 0.5 - cz, 2.0)) * mpp * mpp / (R * R)
				if q >= 1.6:
					continue
				var k := j * S + i
				var f := exp(-q * 1.6)
				cov[k] = maxf(cov[k], f * (0.95 + 0.1 * th))
				top[k] += H * f
				base[k] += B * f
				wsum[k] += f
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
	material.set_shader_parameter("slab", Vector2(lo - 30.0, hi + 60.0))
	# 雲は風下へゆっくり流れる（模様だけ。位置は上昇気流と結び付いたまま）
	material.set_shader_parameter("wind", Vector2(atmo.wdx, atmo.wdz) * atmo.wind_speed * 0.6)


# 太陽と霞の色（時刻で変わる）
func set_light(sun: DirectionalLight3D, env: Environment) -> void:
	var d := sun.global_transform.basis.z.normalized()
	material.set_shader_parameter("sun_dir", d)
	var up := clampf(d.y * 1.8, 0.08, 1.0)
	var sc := sun.light_color
	material.set_shader_parameter("sun_col", Vector3(sc.r, sc.g, sc.b) * sun.light_energy * 1.5)
	material.set_shader_parameter("amb_top", Vector3(0.62, 0.72, 0.9) * (0.4 + 1.1 * up) * 0.5)
	var fc := env.fog_light_color
	material.set_shader_parameter("amb_bot", Vector3(fc.r, fc.g, fc.b) * (0.35 + 0.6 * up) * 0.32)
	material.set_shader_parameter("fog_col", Vector3(fc.r, fc.g, fc.b))
	material.set_shader_parameter("fog_density", env.fog_density)
