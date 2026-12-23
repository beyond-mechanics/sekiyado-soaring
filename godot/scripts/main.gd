# SEKIYADO SOARING（Godot 4 版）本体：景色・機体・カメラ・計器・メニューを組み立て、飛行コアを 120 Hz で回す。
# 飛行の計算は godot/core（src/sim の JS 版と一致テスト済み）。ここは見た目と操作だけ。
extends Node3D

const APP_VERSION := "6.0.0-alpha.1"
const CAM_NAMES := ["追尾", "コックピット", "外部", "地上"]
const MODES := {
	"winch": "ウインチ曳航", "winchfail": "ウインチ曳航・索切れの訓練（高度はランダム）", "tow": "航空機曳航", "air": "空中スタート（上空 600 m）", "approach": "着陸進入（RWY 18）",
	"pattern": "場周経路（ダウンウインドから）", "powered": "自力離陸（エンジン）",
}

var settings := {
	"aircraft": "glider", "mode": "winch", "wind_dir": 0.0, "wind_speed": 3.0, "thermals": 1.0, "thermal_mode": "natural",
	"turbulence": 0.5, "hour": 12.0, "assist": true, "guide": true, "quality": 1, "stream": true, "pattern": "east", "traffic": 3, "units": "metric",
}
const SETTINGS_FILE := "user://settings.json"

var terrain: Terrain
var scenery: Scenery
var grass: GrassField
var photo_stream: PhotoStream = null
var photo_stream2: PhotoStream = null   # 機体のすぐ周りの約 2 m/画素（画質「標準」以上）
var auto_scenery: AutoScenery = null
var gsi_buildings: GsiBuildings = null
var city_skyline: CitySkyline = null
var road_traffic: RoadTraffic = null   # 道路を走る車
var clouds: Clouds
var volume_clouds: VolumeClouds
var atmo: Atmo
var s: FlightModel.State
var tow: Tow.State = null
var winch: Winch.State = null
var winch_force := Vector3.ZERO
var cable_break_at := -1.0   # 索切れ訓練：この対地高度で索が切れる（訓練でないときは -1）
var break_note_until := -1.0
var smoke: SmokeTrail                  # 曲技機のスモーク（K キー）
var smoke_on := false
var prop_strike_note := -1.0          # 震電：プロペラが地面を叩いた時刻（一度だけ知らせる）
var judge := FigureJudge.new()         # 曲技（横転・宙返り）の判定
var g_vignette: GVignette              # 大きな荷重で視界が狭くなる（室内ビューだけ）
var height: Callable

var models := {}
var tow_model: AircraftVisual
var winch_truck: Node3D
var line_mesh: ImmediateMesh
var camera: Camera3D
var sun: DirectionalLight3D
var cockpit_sun: DirectionalLight3D   # 操縦席の内装だけを照らす太陽（近くだけの細かい影）
var world_env: WorldEnvironment
var sky_mat: ShaderMaterial
var sun_rays: SunRays
var _sun_low := 0.0
var _twilight := 0.0   # 日没後の暗さ（0＝昼〜日没、1＝薄明の終わり）
var _base_exposure := 0.8
var _cloud_light := Vector3.ONE
var thermal_guide: ThermalGuide
var socks := []   # 吹き流しの回転部と布の輪
var traffic: Traffic   # ほかのグライダー
var _flarm_t := 0.0
var mini_map: MiniMap
var thermal_panel: Label
var pattern_guide: PatternGuide
var pattern_panel: Label
var pattern_on := true   # L キーで切り替え

var active := false
var paused := false
var cam_mode := 0
var cockpits := {}
var sound: SimAudio
var recorder := FlightRecorder.new()
var look := Vector3(0, 0, 1)   # 視点の向き（yaw, pitch）とズーム
var dragging := false
var _turn_look := 0.0   # 旋回側へ向ける顔の向き [rad]
var ctl := FlightModel.Input3.new()
# 滑翔の道具：マクレディ値（1／2 キー）、水バラスト（T キー。地上で積む、空中で捨てる）、空気の上下（ネットー）のならし
var mc := 1.0
var ballast_fill := false
var ballast_dump := false
var _netto := 0.0
var _spin_note := -1.0   # 自転に入ったことを知らせた時刻
var brake_target := 0.0   # エアブレーキのレバーの目標（B で全開・全閉、A/Q で少しずつ。実機のように途中の開度で降下角を調整）
var flash_text := ""
var flash_until := 0.0
var result_shown := false

# UI
var menu: Control
var hud: Label
var hud_right: Label
var flash_label: Label
var result_panel: PanelContainer
var result_label: Label
var track_view: TrackView
var track := PackedVector3Array()   # 航跡（x, 対地高度, z）。結果画面の図に使う
var _track_t := 0.0
var touch_pos := Vector3.INF
var menu_controls := {}

# 画面確認用（godot ... -- --shot=out.png --after=20 --cam=0 --mode=winch）
var shot_args := {}
var shot_time := 0.0


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			shot_args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	_load_settings()
	if _relaunch_if_needed():
		return
	for k in ["aircraft", "mode", "quality", "hour", "wind_speed", "wind_dir", "thermal_mode", "units"]:
		if shot_args.has(k):
			settings[k] = shot_args[k] if typeof(settings[k]) == TYPE_STRING else float(shot_args[k])
	settings.quality = int(settings.quality)
	smoke_on = shot_args.has("smoke")

	terrain = Terrain.new()
	terrain.name = "Terrain"
	terrain.load_data()
	terrain.build(settings.quality)
	add_child(terrain)
	height = terrain.height
	# 機体の周りの高解像度の航空写真（関東の範囲、飛行中に国土地理院から取得してキャッシュ）
	if terrain.kanto and terrain.far_material:
		photo_stream = PhotoStream.new()
		photo_stream.name = "PhotoStream"
		if shot_args.has("stream-base"):
			photo_stream.base_url = shot_args["stream-base"]
		photo_stream.setup(terrain.far_material, int(settings.quality), terrain.kanto.rect())
		photo_stream.set_enabled(bool(settings.get("stream", true)))
		add_child(photo_stream)
		if int(settings.quality) >= 1:
			photo_stream2 = PhotoStream.new()
			photo_stream2.name = "PhotoStream2"
			photo_stream2.base_url = photo_stream.base_url
			photo_stream2.setup(terrain.far_material, int(settings.quality), terrain.kanto.rect(), 16, 6 if int(settings.quality) == 1 else 8, "stream2")
			photo_stream2.set_enabled(bool(settings.get("stream", true)))
			add_child(photo_stream2)
	scenery = Scenery.new()
	scenery.name = "Scenery"
	scenery.build(settings.quality)
	add_child(scenery)
	# 8 km 四方の外の家と木（関東の範囲、航空写真と土地被覆から自動で置く）
	if terrain.kanto and not shot_args.has("nobldg"):
		# 8 km 四方の外の建物：国土地理院のベクトルタイルから実際の形で（飛行中に取得）
		gsi_buildings = GsiBuildings.new()
		gsi_buildings.name = "GsiBuildings"
		if shot_args.has("stream-base"):
			gsi_buildings.base_url = shot_args["stream-base"]
		var bmat: Material = scenery.building_material
		if bmat == null:
			# 画質「軽量」：窓や質感なしの頂点色だけ
			var sm := StandardMaterial3D.new()
			sm.vertex_color_use_as_albedo = true
			sm.roughness = 0.85
			bmat = sm
		gsi_buildings.setup(terrain, photo_stream, bmat, int(settings.quality))
		# 都心・大宮などの街並みと関東の高い建物（OSM の実際の高さ）、スカイツリー・東京タワー
		city_skyline = CitySkyline.new()
		city_skyline.name = "CitySkyline"
		city_skyline.setup(terrain, int(settings.quality))
		add_child(city_skyline)
		city_skyline.hide_baked(scenery)
		gsi_buildings.skyline = city_skyline
		gsi_buildings.set_enabled(bool(settings.get("stream", true)))
		add_child(gsi_buildings)
	if terrain.kanto and not shot_args.has("noauto"):
		auto_scenery = AutoScenery.new()
		auto_scenery.name = "AutoScenery"
		auto_scenery.setup(terrain, photo_stream, scenery, int(settings.quality))
		auto_scenery.buildings = gsi_buildings
		add_child(auto_scenery)
	# 道路を走る車（8 km 四方の幹線。画質「軽量」は無し）
	if not shot_args.has("nocars"):
		road_traffic = RoadTraffic.new()
		road_traffic.name = "RoadTraffic"
		road_traffic.setup(terrain, int(settings.quality))
		add_child(road_traffic)
	grass = GrassField.new()
	grass.name = "Grass"
	grass.setup(terrain)
	add_child(grass)
	clouds = Clouds.new()
	clouds.name = "Clouds"
	add_child(clouds)
	volume_clouds = VolumeClouds.new()
	volume_clouds.name = "VolumeClouds"
	add_child(volume_clouds)

	_build_environment()
	_build_props()
	# 自機は画質「軽量」でも詳細モデル：簡略モデル（_lod1）の胴体はコックピット内装と面が重なり、室内視点で縞（Z ファイティング）になる
	for k in ["glider", "dimona", "extra", "shinden", "hondajet"]:
		models[k] = AircraftVisual.create(Cockpit.MODELS[k], 1)
		add_child(models[k])
		cockpits[k] = Cockpit.create(models[k], k)
	sound = SimAudio.new()
	sound.name = "Sound"
	add_child(sound)
	tow_model = AircraftVisual.create("super_dimona", 0)
	tow_model.name = "TowPlane"
	add_child(tow_model)

	camera = Camera3D.new()
	camera.far = 500000.0
	camera.near = 0.15
	add_child(camera)
	camera.make_current()

	sun_rays = SunRays.new()
	sun_rays.name = "SunRays"
	add_child(sun_rays)
	_build_ui()
	if shot_args.has("hires-test"):
		# 試験用：高解像度写真の取得だけ行って終わる（--hires-base=テスト用サーバー）
		var ok := await _fetch_hires(func(t: String) -> void: print(t))
		print("hires ok=", ok, " ", HiresPhoto.info())
		get_tree().quit()
		return
	_apply_quality()
	reset_flight(shot_args.has("shot") and not shot_args.has("menu"))


# ---------------- 景色 ----------------

func _build_environment() -> void:
	world_env = WorldEnvironment.new()
	var env := Environment.new()
	var sky := Sky.new()
	# 大気散乱の空（Preetham モデル、Electron 版の three.js Sky と同じ式）。太陽が低いと地平線が暖色に
	var sm := ShaderMaterial.new()
	sm.shader = load("res://shaders/sky.gdshader")
	sky_mat = sm
	sky.sky_material = sm
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	# 環境光は空の青を拾いすぎると航空写真が青白くなるので、少し暖かい灰色を混ぜる
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_color = Color(0.78, 0.76, 0.72)
	env.ambient_light_sky_contribution = 0.45
	env.ambient_light_energy = 0.7
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.0
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.70, 0.77, 0.85)
	# 霞（空気遠近）：関東の冬の視程 30 km 前後に合わせて、遠くの地面ほど空の色に溶ける（2026-12-16 に 0.00001 から濃く）
	env.fog_density = 0.00003
	env.fog_sky_affect = 0.25
	env.fog_aerial_perspective = 0.75
	world_env.environment = env
	if shot_args.get("tonemap", "") == "agx":
		env.tonemap_mode = Environment.TONE_MAPPER_AGX
	if shot_args.has("nofog"):
		env.fog_enabled = false
	if shot_args.has("fog"):   # 画面確認用：霞の濃さ [1/m]
		env.fog_density = float(shot_args.fog)
	if shot_args.has("aerial"):
		env.fog_aerial_perspective = float(shot_args.aerial)
	add_child(world_env)

	sun = DirectionalLight3D.new()
	sun.light_energy = 1.15
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 600.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	# 操縦席の内装（第 2 層）は、すぐ近くだけを細かく影付けする専用の太陽で照らす。
	# 地形用の影は 600〜1200 m 先までを 1 枚に収めるので 1 画素が数 cm になり、内装に影を付けるとぼやけた斑になっていた（以前は内装の影なし）。
	# 本物の操縦席では、キャノピー枠・計器盤の庇・自分の体の影が日なたの上にくっきり落ちて、旋回で動く
	sun.light_cull_mask = 0xFFFFF & ~Cockpit.LAYER
	add_child(sun)
	cockpit_sun = DirectionalLight3D.new()
	cockpit_sun.name = "CockpitSun"
	cockpit_sun.light_cull_mask = Cockpit.LAYER
	cockpit_sun.shadow_enabled = true
	cockpit_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	cockpit_sun.directional_shadow_max_distance = 6.0
	cockpit_sun.shadow_bias = 0.02
	cockpit_sun.shadow_normal_bias = 0.6
	cockpit_sun.shadow_blur = 0.6
	cockpit_sun.visible = false
	add_child(cockpit_sun)
	if shot_args.has("nocksun"):   # 画面確認用：従来どおり（内装も本物の太陽で照らし、内装の影なし）
		sun.light_cull_mask = 0xFFFFF


# 太陽の位置：関宿の緯度経度と今日の日付・時刻から（src/world/sky.js の sunPosition と同じ式）
static func sun_position(hour: float) -> Vector2:
	const LAT := 36.0157
	const LON := 139.8166
	var d := Time.get_datetime_dict_from_system()
	var n := int(Time.get_unix_time_from_datetime_dict({"year": d.year, "month": d.month, "day": d.day}) - Time.get_unix_time_from_datetime_dict({"year": d.year, "month": 1, "day": 1})) / 86400 + 1
	var B := TAU * (n - 81) / 364.0
	var eot := 9.87 * sin(2.0 * B) - 7.53 * cos(B) - 1.5 * sin(B)   # 均時差 [分]
	var solar := hour + (LON - 135.0) / 15.0 + eot / 60.0
	var decl := deg_to_rad(23.44 * sin(TAU * (284 + n) / 365.0))
	var H := deg_to_rad((solar - 12.0) * 15.0)
	var phi := deg_to_rad(LAT)
	var el := asin(sin(phi) * sin(decl) + cos(phi) * cos(decl) * cos(H))
	var az := atan2(sin(H), cos(H) * sin(phi) - tan(decl) * cos(phi)) + PI   # 北から時計回り
	return Vector2(el, az)


func _set_sun(hour: float) -> void:
	var sp := sun_position(hour)
	var elev := maxf(sp.x, deg_to_rad(1.0))   # 日の出前・日没後は地平線すれすれで代用
	var az := sp.y
	var d := Vector3(sin(az) * cos(elev), sin(elev), -cos(az) * cos(elev))
	sun.look_at_from_position(Vector3.ZERO, -d, Vector3.UP)
	# 太陽光：低いほど暖色で弱く（sky.js と同じ傾向。強さは Godot の露出に合わせて縮めてある）
	var t := clampf(elev / 0.6, 0.0, 1.0)
	sun.light_color = Color(1.0, 0.62 + 0.36 * t, 0.38 + 0.55 * t)
	sun.light_energy = 0.35 + 0.95 * pow(clampf(elev / 0.9, 0.0, 1.0), 0.6)
	# 日没後（本当の高度が負）：直射は赤く弱まり、空からの光（薄明）だけが残る。高度 -10° でほぼ夜
	var true_el := sp.x
	_twilight = 1.0 - smoothstep(-0.17, 0.0, true_el)
	var dusk := smoothstep(-0.08, 0.0, true_el)
	sun.light_energy *= dusk
	sun.light_color = sun.light_color.lerp(Color(1.0, 0.45, 0.30), 1.0 - smoothstep(0.0, 0.08, true_el))
	if sky_mat:
		sky_mat.set_shader_parameter("rayleigh", 2.6 if elev < 0.25 else 2.0)
		var dt := Vector3(sin(az) * cos(true_el), sin(true_el), -cos(az) * cos(true_el))
		sky_mat.set_shader_parameter("sun_true", dt)
		sky_mat.set_shader_parameter("use_sun_true", 1.0)
		var gc := Color(0.30, 0.31, 0.29).lerp(Color(0.10, 0.10, 0.14), _twilight)
		sky_mat.set_shader_parameter("ground_color", Vector3(gc.r, gc.g, gc.b))
	# 霞の色：地平線付近の空の色に合わせる（低い太陽では暖色を混ぜる）
	var env := world_env.environment
	var low := 1.0 - smoothstep(0.05, 0.4, elev)
	env.fog_light_color = Color(0.70, 0.77, 0.85).lerp(Color(0.86, 0.72, 0.58), low * 0.6) * (0.55 + 0.45 * t)
	# 薄明：霞は青紫に暗く。環境光は空から多めに取る（夕焼けの空の色が地面に乗る）
	env.fog_light_color = env.fog_light_color.lerp(Color(0.22, 0.22, 0.32), _twilight * 0.85)
	env.ambient_light_energy = 0.45 + 0.3 * t + 0.25 * low * (1.0 - _twilight) + 0.35 * _twilight * (1.0 - 0.7 * smoothstep(0.5, 1.0, _twilight))
	env.ambient_light_sky_contribution = clampf(0.45 + 0.3 * low - 0.45 * _twilight, 0.2, 1.0)
	env.ambient_light_color = Color(0.78, 0.76, 0.72).lerp(Color(0.50, 0.50, 0.66), _twilight)
	# 板の雲も太陽の色で照らす（昼は白、夕方は暖色で少し暗く）
	# 昼はほぼ白（空より明るく）、太陽が低いほど太陽光の暖色に寄せて少し暗く
	_cloud_light = Vector3(1.0, 0.98, 0.96).lerp(Vector3(sun.light_color.r, sun.light_color.g, sun.light_color.b), 1.0 - 0.85 * t) * lerpf(0.82, 1.12, t)
	# 日没後：雲（高さ 1〜2 km）は太陽が約 2° 沈むまで下から赤く照らされ、その後は青灰色の影に沈む
	var lit := smoothstep(-0.06, -0.018, true_el)
	var afterglow := Vector3(1.0, 0.55, 0.45) * 0.9
	var lit_col := _cloud_light.lerp(afterglow, 1.0 - smoothstep(-0.02, 0.03, true_el))
	_cloud_light = Vector3(0.30, 0.29, 0.40).lerp(lit_col, lit)
	_sun_low = low
	_apply_golden()


# 夕方（太陽が低い時）の空撮らしさ：太陽側の霞が光る、影が長く遠くまで、コントラストと彩度を少し上げる
func _apply_golden() -> void:
	if world_env == null or sun == null:
		return
	var env := world_env.environment
	var fp := RenderingServer.get_current_rendering_method() == "forward_plus"
	var low := _sun_low
	env.fog_sun_scatter = 0.15 + 0.45 * low
	# 目の慣れ（露出）：低い太陽・薄明では少し明るく撮る（夕方の空撮写真のように地面が黒くつぶれない）
	# Forward+ はグローと SSIL で夕方の空が白っぽく飛びやすいので、持ち上げは控えめに
	env.tonemap_exposure = _base_exposure * (1.0 + (0.12 if fp else 0.35) * low + 0.9 * _twilight)
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.0 + 0.10 * low
	env.adjustment_saturation = 1.0 + 0.12 * low
	env.adjustment_brightness = 1.0
	# 低い太陽の影は長いので、影を描く距離を延ばす（画質「低」は影なし）
	var base := 1200.0 if fp else 600.0
	if int(settings.quality) >= 2:
		base *= 1.0 + 1.5 * low
	sun.directional_shadow_max_distance = base
	sun.shadow_blur = (1.5 if fp else 1.0) * (1.0 + 0.6 * low)
	if terrain:
		for m in terrain.materials:
			m.set_shader_parameter("sun_low", low)
	# 水面に映す空の色と太陽（川・遠くの湖や海）
	var sd := sun.global_transform.basis.z.normalized()
	var t := 1.0 - low
	var top := Color(0.30, 0.26, 0.34).lerp(Color(0.07, 0.20, 0.52), t)
	var hz := env.fog_light_color * 1.05
	var sc := Vector3(sun.light_color.r, sun.light_color.g, sun.light_color.b) * sun.light_energy
	var mats: Array = terrain.materials.duplicate() if terrain else []
	if scenery and scenery.water_material:
		mats.append(scenery.water_material)
	(load("res://materials/canopy_glass.tres") as ShaderMaterial).set_shader_parameter("sun_dir_w", sd)
	for m in mats:
		m.set_shader_parameter("sun_dir", sd)
		m.set_shader_parameter("sun_col", sc)
		m.set_shader_parameter("sky_top", Vector3(top.r, top.g, top.b))
		m.set_shader_parameter("sky_horizon", Vector3(hz.r, hz.g, hz.b))
	# 街の灯り（地面の市街地に街灯・家の明かり）
	var night := CitySkyline.night_level(_twilight, low)
	for m in mats:
		m.set_shader_parameter("city_night", night)
		m.set_shader_parameter("city_gain", 1.0 / maxf(0.5, env.tonemap_exposure))
	if road_traffic:
		road_traffic.set_night(night, env.tonemap_exposure)
	# 街並み：窓の明かり・航空障害灯・ガラスに映る空
	if city_skyline:
		city_skyline.set_light(_twilight, low, env.fog_density, env.tonemap_exposure, top, hz)


func _build_props() -> void:
	# ウインチ車（トラックの荷台に 2 本ドラムのウインチ。Electron 版の makeWinchTruck と同じ寸法の簡略形）
	winch_truck = Node3D.new()
	winch_truck.name = "WinchTruck"
	var box := func(size: Vector3, pos: Vector3, col: Color) -> void:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = size
		var mat := StandardMaterial3D.new()
		mat.albedo_color = col
		mat.roughness = 0.7
		bm.material = mat
		mi.mesh = bm
		mi.position = pos
		winch_truck.add_child(mi)
	box.call(Vector3(2.3, 0.5, 7.5), Vector3(0, 0.9, 0), Color("2b2d2f"))
	box.call(Vector3(2.3, 2.0, 1.8), Vector3(0, 2.0, 3.0), Color("d9d4c3"))
	box.call(Vector3(2.3, 2.2, 3.6), Vector3(0, 2.3, -1.0), Color("c9a227"))
	for z in [-2.6, 2.4]:
		for x in [-1.1, 1.1]:
			box.call(Vector3(0.35, 1.0, 1.0), Vector3(x, 0.5, z), Color("1d1e1f"))
	add_child(winch_truck)
	# 飛行場の小物（吹き流し・ピストのテント・トレーラー）。位置は src/world/props.js と同じ考え方（滑走路の東側の草地）
	var place := func(model: String, along: float, cross: float, yaw: float) -> Node3D:
		var sc: PackedScene = load("res://data/models/%s.glb" % model)
		var n: Node3D = sc.instantiate()
		var hs := sin(FlightModel.RUNWAY_HEADING)
		var hc := cos(FlightModel.RUNWAY_HEADING)
		var x := along * hs + cross * hc
		var z := -along * hc + cross * hs
		n.position = Vector3(x, terrain.height(x, z), z)
		n.rotation.y = -FlightModel.RUNWAY_HEADING + yaw
		add_child(n)
		return n
	# 吹き流し：回転部 sock_pivot を風向で回し、風が弱いと布の輪を下げて垂れさせる（src/world/props.js と同じ式）
	var ws: Node3D = place.call("windsock", 620.0, 70.0, 0.0)
	ws.rotation.y = 0.0
	for pv in ws.find_children("sock_pivot*", "Node3D", true, false):
		var segs := []
		for sg in pv.find_children("sock_seg_*", "Node3D", true, false):
			segs.append({"n": sg, "p0": (sg as Node3D).position})
		segs.sort_custom(func(a, b): return a.p0.z < b.p0.z)
		socks.append({"pivot": pv, "segs": segs})
	place.call("pist_tent", 560.0, 62.0, PI / 2)
	place.call("glider_trailer", 520.0, 75.0, PI / 2)
	# 発航点の横で順番を待つグライダー 2 機（片翼を地面に着けて）と、ピストの脇に止めたモーターグライダー。
	# 飛行日の滑空場らしさのための飾り（当たり判定なし、滑走路の幅 90 m の外）
	var gh: float = FlightModel.aircraft("glider").gearH
	for q in [[652.0, 52.0, 0.085], [676.0, 55.0, -0.085]]:
		var g: Node3D = place.call("duo_discus_t_lod1", q[0], q[1], PI)
		g.position.y += gh - 0.25
		g.basis = Basis.from_euler(Vector3(0.0, g.rotation.y, float(q[2])), EULER_ORDER_YXZ)
	var dm: Node3D = place.call("super_dimona_lod1", 598.0, 84.0, -PI / 2)
	dm.position.y += float(FlightModel.aircraft("dimona").gearH)
	# 索・曳航索を描く線
	line_mesh = ImmediateMesh.new()
	var lm := MeshInstance3D.new()
	lm.mesh = line_mesh
	var lmat := StandardMaterial3D.new()
	lmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lmat.albedo_color = Color("e8e2cf")
	lm.material_override = lmat
	lm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(lm)
	thermal_guide = ThermalGuide.new()
	thermal_guide.name = "ThermalGuide"
	add_child(thermal_guide)
	traffic = Traffic.new()
	traffic.name = "Traffic"
	add_child(traffic)
	pattern_guide = PatternGuide.new()
	pattern_guide.name = "PatternGuide"
	add_child(pattern_guide)


func _apply_weather() -> void:
	var natural: bool = settings.thermal_mode == "natural"
	var thermals = ThermalSources.generate(terrain, float(shot_args.seed) if shot_args.has("seed") else fmod(Time.get_unix_time_from_system(), 100000.0),
		float(settings.wind_speed), float(settings.wind_dir), Atmo.cloud_base_for_hour(float(settings.hour))) if natural else null
	var cfg := {"wind_speed": settings.wind_speed, "wind_from": settings.wind_dir, "thermal_scale": settings.thermals, "turbulence": settings.turbulence}
	if natural:
		cfg.hour = settings.hour
		cfg.thermals = thermals
	atmo = Atmo.new(cfg)
	scenery.set_wind(atmo.wind_from + PI, atmo.wind_speed)
	_set_sun(settings.hour)
	# 画質「最高」（Forward+）は立体雲で描き、板の雲は隠す（雲の影マップはそのまま使う）
	var vol: bool = int(settings.quality) >= 3 and RenderingServer.get_current_rendering_method() == "forward_plus" and not shot_args.has("novol")
	clouds.show_billboards = not vol
	clouds.build(atmo, height, settings.quality, sun.global_transform.basis.z)
	clouds.material.set_shader_parameter("sun_tint", _cloud_light)
	var fc := world_env.environment.fog_light_color
	clouds.material.set_shader_parameter("haze", Vector3(fc.r, fc.g, fc.b))
	volume_clouds.visible = vol
	if vol:
		volume_clouds.build(clouds, atmo, height)
		volume_clouds.set_light(sun, world_env.environment, _twilight)
		if shot_args.has("oldclouds"):   # 画面確認用：2026-12-18 までの丸いドームの形（比較用）
			volume_clouds.material.set_shader_parameter("tower", 0.0)
	terrain.set_cloud_shadow(clouds.shadow_tex, clouds.shadow_params())
	grass.sync_params(terrain.materials[0], Vector2(sin(atmo.wind_from + PI), -cos(atmo.wind_from + PI)) * atmo.wind_speed)
	thermal_guide.build(atmo, height)
	traffic.build(atmo, height, int(settings.get("traffic", 3)), s.time if s != null else 0.0, int(settings.quality))
	mini_map.atmo = atmo


func _update_guide(dt: float) -> void:
	thermal_guide.visible = settings.guide and active and (tow == null or not tow.attached) and (winch == null or not winch.attached)
	thermal_guide.update(s.time, 0.0 if paused else dt)


# ---------------- フライト ----------------

func reset_flight(fly: bool) -> void:
	if recorder.recording:
		_stop_rec("")
	judge.reset()
	for k in models:
		models[k]._flex_started = false   # 主翼のしなりを新しい状態からやり直す
	_apply_weather()
	var type: String = settings.aircraft
	var mode: String = settings.mode
	# 索切れ訓練（Electron 版と同じ）：40〜150 m のどこかで索が切れる
	var fail := mode == "winchfail"
	if fail:
		mode = "winch"
	if type != "glider" and mode in ["winch", "tow"]:   # エンジン付きは自力離陸
		mode = "powered"
	if type == "glider" and mode == "powered":
		mode = "winch"
	for k in models:
		models[k].visible = k == type
	# 離陸・進入は RWY 18（北端から南向き）
	var hs := sin(FlightModel.TAKEOFF_HEADING)
	var hc := cos(FlightModel.TAKEOFF_HEADING)
	var x := 600.0
	var z := 1700.0
	var heading := -0.31
	var on_ground := false
	if mode in ["powered", "tow", "winch"]:
		x = -hs * 640.0
		z = hc * 640.0
		heading = FlightModel.TAKEOFF_HEADING
		on_ground = true
	elif mode == "approach":
		x = -hs * 1900.0
		z = hc * 1900.0
		heading = FlightModel.TAKEOFF_HEADING
	pattern_guide.build(height, str(settings.pattern))
	pattern_guide.visible = false   # 飛行中だけ _update_pattern が出す（メニューの背景に透けないように）
	pattern_panel.visible = false
	if mode == "pattern":   # ダウンウインドの手前から、北向き（RWY 36 の向き）に
		var sp := pattern_guide.start_point()
		x = sp.x
		z = sp.z
		heading = FlightModel.RUNWAY_HEADING
	if shot_args.has("pos"):
		var pv: PackedFloat64Array = str(shot_args.pos).split_floats(",")   # 画面確認用：位置 x（東）, z（南）[m]
		x = pv[0]
		z = pv[1]
	if shot_args.has("hdg"):
		heading = deg_to_rad(float(shot_args.hdg))   # 画面確認用：機首方位 [度]
	var a := FlightModel.aircraft(type)
	var y := terrain.height(x, z) + a.gearH + (0.0 if on_ground else (110.0 if mode == "approach" else 220.0 if mode == "pattern" else float(shot_args.get("alt", "600"))))
	s = FlightModel.create_state(type, x, y, z, heading, on_ground)
	# 水バラスト：前のフライトで積んでいたら、同じように積んで始める
	ballast_dump = false
	_spin_note = -1.0
	_netto = 0.0
	if ballast_fill and s.a.ballastMax > 0.0:
		s.ballast = s.a.ballastMax
		FlightModel.clamp_trim(s, s.trim)
	brake_target = 0.0
	track.clear()
	_track_t = 0.0
	touch_pos = Vector3.INF
	var flapped := s.a.flapCL > 0.0
	if not on_ground:
		# 進入：フラップのある機体はフラップ 6 割・脚を出して、失速速度の約 1.4 倍で
		var v_app := 25.0
		if flapped and mode == "approach":
			s.brake = 0.6
			brake_target = 0.6
			v_app = sqrt(2.0 * FlightModel.total_mass(s) * FlightModel.G / (FlightModel.RHO * s.a.S * (s.a.CLmax + 0.6 * s.a.flapCL))) * 1.4
		FlightModel.launch(s, v_app if mode == "approach" else s.trim)
		# 空中スタートは対気速度で始める（その高さの風に乗せる）。風が強い日に、追い風で失速しかけたり向かい風で跳ね上がったりしていた
		var w0 := atmo.mean_wind(maxf(0.0, y - terrain.height(x, z) - a.gearH))
		s.vx += w0.x
		s.vz += w0.y
	if s.a.power > 0.0:
		s.engine_on = on_ground or type != "dimona"   # モーターグライダー以外は空中でもエンジンをかけたまま
		if not on_ground and type in ["shinden", "hondajet"]:
			s.throttle = 0.35 if mode == "approach" else 0.75
	# 引き込み脚：空中スタート（進入・場周以外）は脚を上げた状態から
	s.gear_up = s.a.CDgear > 0.0 and not on_ground and mode not in ["approach", "pattern"]
	prop_strike_note = -1.0
	tow = null
	winch = null
	if mode == "tow":
		tow = Tow.create(height)
		s.x = tow.x + hs * 55.0
		s.z = tow.z - hc * 55.0
	cable_break_at = -1.0
	break_note_until = -1.0
	if mode == "winch":
		winch = Winch.create(height, s.x, s.z)
		if fail:
			cable_break_at = float(shot_args.breakat) if shot_args.has("breakat") else 40.0 + randf() * 110.0
	winch_truck.visible = winch != null
	if winch:
		winch_truck.position = Vector3(winch.x, terrain.height(winch.x, winch.z), winch.z)
		winch_truck.rotation.y = -FlightModel.TAKEOFF_HEADING
	result_shown = false
	result_panel.visible = false
	active = fly
	paused = false
	ctl = FlightModel.Input3.new()
	look = Vector3(0, 0, 1)
	menu.visible = not fly
	hud.visible = fly
	hud_right.visible = fly
	mini_map.visible = fly
	thermal_panel.visible = fly
	recorder.reset()
	recorder.set_info(settings, atmo, sun.global_transform.basis.z, APP_VERSION)
	mini_map.s = s
	mini_map.reset_path()


func _physics_process(dt: float) -> void:
	if s == null:
		return
	_poll_controls(dt)
	if not active or paused:
		return
	_update_airbrake(dt)
	# フラップのある機体の車輪ブレーキ：接地してスロットルを絞ると自動でかかる（S キーで絞り切る）
	if s.a.flapCL > 0.0:
		s.wheel_brake = 1.0 if s.on_ground and s.has_flown and s.throttle < 0.12 else (1.0 if s.on_ground and Input.is_key_pressed(KEY_PERIOD) else 0.0)
	if s.a.power > 0.0:
		s.throttle = clampf(s.throttle + ((1.0 if Input.is_key_pressed(KEY_W) else 0.0) - (1.0 if Input.is_key_pressed(KEY_S) else 0.0)) * dt * 0.5, 0.0, 1.0)
		# ゲームパッドの右トリガー＝スロットル（一度引いたら以後はトリガーの位置どおり）
		var pads := Input.get_connected_joypads()
		if not pads.is_empty():
			var rt := Input.get_joy_axis(pads[0], JOY_AXIS_TRIGGER_RIGHT)
			if rt > 0.02 or _pad_throttle:
				_pad_throttle = true
				s.throttle = clampf(rt, 0.0, 1.0)
	if tow != null and tow.attached:
		if Tow.step(tow, s, dt, height):
			_detach(true)
	elif winch != null and winch.attached:
		winch_force = Winch.step(winch, s, dt)
		if not winch.attached:
			_flash("索が外れました（自動離脱）")
		elif cable_break_at > 0.0 and not s.on_ground and s.y - winch.y > cable_break_at:
			Winch.release(winch, s, "break")
			winch_force = Vector3.ZERO
			sound.clunk(1.0)
			_flash("索切れ！ 機首を下げて速度を確保")
			break_note_until = s.time + 10.0
		var pitch := (Winch.assist_pitch(winch, s) if settings.assist and absf(ctl.pitch) < 0.05 else ctl.pitch) + Winch.pitch_bias(winch, s)
		FlightModel.step(s, FlightModel.Input3.new(ctl.roll, pitch, ctl.yaw), dt, atmo, height, settings.assist, winch_force)
	else:
		FlightModel.step(s, ctl, dt, atmo, height, settings.assist)
		if tow != null:
			Tow.step_departure(tow, dt)
	# 水バラストを捨てる（毎秒約 0.65 kg。80 kg で約 2 分）
	if ballast_dump and s.ballast > 0.0:
		s.ballast = maxf(0.0, s.ballast - 0.65 * dt)
		if s.ballast == 0.0:
			ballast_dump = false
			_flash("水バラストを捨て終わりました")
	_netto = lerpf(_netto, s.lift, minf(1.0, dt / 2.0))
	# 自転（スピン）に入ったら一度だけ回復の手順を知らせる
	if not s.on_ground and absf(s.spin) > 0.6 and s.time - _spin_note > 8.0:
		_spin_note = s.time
		_flash("スピン！ %sラダーを踏み、操縦桿を前へ。回転が止まったらラダーを戻して引き起こし" % ("左（Z）" if s.spin > 0.0 else "右（X）"), 5.0)
	var fig := judge.step(s, dt)
	if fig != "":
		_flash(fig, 5.0)
	# 航跡（0.5 秒ごと）と接地点
	_track_t += dt
	if _track_t >= 0.5 and not s.on_ground:
		_track_t = 0.0
		track.append(Vector3(s.x, s.y - terrain.height(s.x, s.z), s.z))
		if track.size() > 7200:
			track.remove_at(0)
	if s.on_ground and s.has_flown and s.touchdown != null and touch_pos == Vector3.INF:
		touch_pos = Vector3(s.x, 0.0, s.z)
		track.append(Vector3(s.x, 0.0, s.z))
	# 着陸後に止まったら評価
	if s.on_ground and s.has_flown and s.touchdown != null:
		var td: Dictionary = s.touchdown
		if -td.vs > 3.5 or absf(td.bank) > 0.35 or Vector2(s.vx, s.vz).length() < 1.0:
			_evaluate()
	# 関東の詳細地形があれば関東一円と富士山まで飛べる（範囲の外周 3 km は遠景へつなぐ帯なので手前で終える）
	if terrain.kanto:
		if not terrain.kanto.rect().grow(-3000.0).has_point(Vector2(s.x, s.z)):
			_finish("再現エリアの外へ", "関東の再現範囲（富士山・日光・銚子・房総の先まで）の外に出ました。")
	elif Vector2(s.x, s.z).length() > 40000.0:
		_finish("再現エリアの外へ", "滑空場から 40 km 以上離れました。")


# キーボードは舵を徐々に当て、離すと速めに戻す（src/input.js と同じ）
func _poll_controls(dt: float) -> void:
	var tr := (1.0 if Input.is_key_pressed(KEY_RIGHT) else 0.0) - (1.0 if Input.is_key_pressed(KEY_LEFT) else 0.0)
	var tp := (1.0 if Input.is_key_pressed(KEY_DOWN) else 0.0) - (1.0 if Input.is_key_pressed(KEY_UP) else 0.0)
	var ty := (1.0 if Input.is_key_pressed(KEY_X) else 0.0) - (1.0 if Input.is_key_pressed(KEY_Z) else 0.0)
	var ramp := func(v: float, t: float, up: float, down: float) -> float:
		var r := down if (t == 0.0 or signf(t) != signf(v)) else up
		return v + clampf(t - v, -r * dt, r * dt)
	ctl.roll = ramp.call(ctl.roll, tr, 2.5, 5.0)
	ctl.pitch = ramp.call(ctl.pitch, tp, 1.8, 4.0)
	ctl.yaw = ramp.call(ctl.yaw, ty, 3.0, 5.0)
	# ゲームパッド・ジョイスティック（最初の 1 台）
	var pads := Input.get_connected_joypads()
	if not pads.is_empty():
		var dz := func(v: float) -> float:
			return 0.0 if absf(v) < 0.08 else (v - signf(v) * 0.08) / 0.92
		var jr: float = dz.call(Input.get_joy_axis(pads[0], JOY_AXIS_LEFT_X))
		var jp: float = dz.call(Input.get_joy_axis(pads[0], JOY_AXIS_LEFT_Y))
		if jr != 0.0 or jp != 0.0:
			ctl.roll = jr
			ctl.pitch = jp
		var jy: float = dz.call(Input.get_joy_axis(pads[0], JOY_AXIS_RIGHT_X))
		if jy != 0.0:
			ctl.yaw = jy


# エアブレーキ：A で開く・Q で閉じる（押している間、約 1.5 秒で全開）。ゲームパッドは左トリガーの引き具合。
# レバーは急には動かないので、目標の開度へ毎秒 2.5 の速さで近づける。曳航中は開かない
func _update_airbrake(dt: float) -> void:
	var towing := (tow != null and tow.attached) or (winch != null and winch.attached)
	if towing:
		brake_target = 0.0
	else:
		var d := (1.0 if Input.is_physical_key_pressed(KEY_A) else 0.0) - (1.0 if Input.is_physical_key_pressed(KEY_Q) else 0.0)
		if d != 0.0:
			brake_target = clampf(brake_target + d * dt * 0.7, 0.0, 1.0)
		var pads := Input.get_connected_joypads()
		if not pads.is_empty():
			var tr := Input.get_joy_axis(pads[0], JOY_AXIS_TRIGGER_LEFT)
			if tr > 0.05 or _pad_brake:
				brake_target = clampf((tr - 0.05) / 0.9, 0.0, 1.0)
				_pad_brake = tr > 0.05
	if shot_args.has("brake"):
		return
	s.brake = move_toward(s.brake, brake_target, dt * 2.5)


var _pad_brake := false
var _pad_throttle := false


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			dragging = mb.pressed
			if mb.double_click:
				look = Vector3(0, 0, 1)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			look.z = maxf(0.35, look.z * 0.9)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			look.z = minf(4.0, look.z * 1.1)
	elif e is InputEventMouseMotion and dragging:
		var mm := e as InputEventMouseMotion
		look.x -= mm.relative.x * 0.005
		look.y = clampf(look.y - mm.relative.y * 0.004, -1.2, 1.2)
	# ゲームパッドのボタンはキーに置き換える（Electron 版と同じ割り当て）：
	# A＝エアブレーキ全開・閉、B＝索の切り離し、X＝エンジン、Y＝視点、スタート＝一時停止、LB／RB＝トリム
	if e is InputEventJoypadButton:
		var jb := e as InputEventJoypadButton
		if not jb.pressed or not PAD_KEYS.has(jb.button_index):
			return
		_key_action(PAD_KEYS[jb.button_index], false)
		return
	if not (e is InputEventKey) or not e.pressed or e.echo:
		return
	_key_action((e as InputEventKey).physical_keycode, (e as InputEventKey).shift_pressed)


const PAD_KEYS := {
	JOY_BUTTON_A: KEY_B, JOY_BUTTON_B: KEY_R, JOY_BUTTON_X: KEY_E, JOY_BUTTON_Y: KEY_C,
	JOY_BUTTON_START: KEY_P, JOY_BUTTON_LEFT_SHOULDER: KEY_BRACKETLEFT, JOY_BUTTON_RIGHT_SHOULDER: KEY_BRACKETRIGHT,
}


func _key_action(key: int, shift: bool) -> void:
	if key == KEY_ESCAPE:
		if active:
			paused = not paused
			_flash("一時停止" if paused else "再開")
		else:
			reset_flight(false)
		return
	# もう一度：Backspace。Mac のキーボードでは「delete」キーが Backspace に当たり、
	# fn＋delete は Delete になるので両方受け付ける。結果画面（active＝false）でも効かせる。
	if key == KEY_BACKSPACE or key == KEY_DELETE:
		if active or result_shown:
			reset_flight(true)
		return
	if not active:
		return
	match key:
		KEY_P, KEY_SPACE:
			paused = not paused
		KEY_C:
			cam_mode = (cam_mode + 1) % 4
			look = Vector3(0, 0, 1)
			_flash("視点：" + CAM_NAMES[cam_mode])
		KEY_H:
			hud.visible = not hud.visible
			hud_right.visible = hud.visible
			mini_map.visible = hud.visible
			thermal_panel.visible = hud.visible
		KEY_B:
			if (tow == null or not tow.attached) and (winch == null or not winch.attached):
				brake_target = 0.0 if brake_target > 0.0 else 1.0
				if s.a.flapCL > 0.0:
					_flash("フラップ " + ("着陸（全開）" if brake_target > 0.0 else "上げ"))
				else:
					_flash("エアブレーキ " + ("全開" if brake_target > 0.0 else "閉"))
		KEY_R:
			_detach(false)
		KEY_E:
			if s.a.power > 0.0:
				s.engine_on = not s.engine_on
				_flash("エンジン " + ("始動" if s.engine_on else "停止"))
		KEY_BRACKETLEFT, KEY_BRACKETRIGHT:
			FlightModel.clamp_trim(s, s.trim + (1.39 if key == KEY_BRACKETRIGHT else -1.39))
			_flash("トリム " + _spd(s.trim))
		KEY_1, KEY_2:
			mc = clampf(mc + (0.5 if key == KEY_2 else -0.5), 0.0, 4.0)
			_flash("マクレディ値 %.1f m/s（次の上昇気流で見込む上昇率。大きいほど速く飛ぶ）" % mc, 2.5)
		KEY_T:
			if s.a.ballastMax <= 0.0:
				_flash("この機体に水バラストはありません")
			elif s.on_ground and not s.has_flown:
				ballast_fill = s.ballast <= 0.0
				s.ballast = s.a.ballastMax if ballast_fill else 0.0
				FlightModel.clamp_trim(s, s.trim)
				_flash("水バラスト %d kg を積みました（全備 %d kg。速く飛ぶ日向け。着陸前に T で捨てる）" % [roundi(s.ballast), roundi(FlightModel.total_mass(s))] if ballast_fill else "水バラストなし", 3.0)
			elif s.ballast > 0.0:
				ballast_dump = not ballast_dump
				_flash("水バラストを捨てています（約 2 分）" if ballast_dump else "水バラストの放出を止めました")
			else:
				_flash("水バラストは地上（発航前）で積みます")
		KEY_M:
			_flash("音 " + ("ON" if sound.toggle() else "OFF"))
		KEY_V:
			if shift:
				var path := FlightRecorder.save(recorder.clip(), "clip30s")
				_flash(("直近 30 秒を保存しました：" + path.get_file()) if path != "" else "保存できる録画がまだありません")
			elif not recorder.recording:
				recorder.start()
				_flash("フライト録画を開始しました（V で停止・保存）")
			else:
				_stop_rec("")
		KEY_L:
			pattern_on = not pattern_on
			_flash("場周ガイド " + ("ON" if pattern_on else "OFF"))
		KEY_U:
			if s.a.CDgear > 0.0:
				if s.on_ground and not s.gear_up:
					_flash("地上では脚を上げられません")
				else:
					s.gear_up = not s.gear_up
					_flash("脚 " + ("上げ" if s.gear_up else "下げ"))
		KEY_K:
			if s.type == "extra":
				smoke_on = not smoke_on
				_flash("スモーク " + ("ON" if smoke_on else "OFF"))
		KEY_G:
			settings.guide = not settings.guide
			_flash("上昇気流ガイド " + ("ON" if settings.guide else "OFF"))
			if menu_controls.has("guide"):
				(menu_controls.guide as OptionButton).select(0 if settings.guide else 1)


func _stop_rec(msg: String) -> void:
	var path := FlightRecorder.save(recorder.stop(), "flight")
	_flash((msg if msg != "" else "録画を保存しました：") + path.get_file() if path != "" else "録画が短すぎるため保存しませんでした")


func _detach(auto: bool) -> void:
	if winch != null and winch.attached and active:
		Winch.release(winch, s, "pilot")
		winch_force = Vector3.ZERO
		sound.clunk()
		_flash("索を離脱しました")
		return
	if tow == null or not tow.attached or not active:
		return
	if not Tow.release(tow, s, height):
		if not auto:
			_flash("高度 30 m 以上で切り離せます")
		return
	s.trim = s.a.trim
	s.alpha = 0.05
	sound.clunk()
	_flash("曳航索を切り離しました")


func _evaluate() -> void:
	var td: Dictionary = s.touchdown
	var t := "飛行時間 %d分%d秒 / 最高高度 %d m / 飛行距離 %.1f km" % [int(s.time / 60.0), int(fmod(s.time, 60.0)), roundi(s.max_agl), s.distance / 1000.0]
	var vs: float = -td.vs
	if td.get("gear_up", false):
		_finish("胴体着陸", "脚を上げたまま接地しました（U で脚を下げます）。進入では脚とフラップを確かめましょう。\n%s" % t)
		return
	if vs > 3.5 or absf(td.bank) > 0.35:
		_finish("機体損傷", "接地時の沈下率 %.1f m/s、バンク %d°。速度を保ち、翼を水平にしてフレアをかけましょう。\n%s" % [vs, roundi(absf(td.bank) * 57.3), t])
		return
	var where := "滑走路内（中心線から %d m、北端から %d m）" % [roundi(absf(td.cross)), roundi(750.0 - td.along)] if td.on_runway else "滑走路の外（場外着陸）"
	var grade := "場外着陸" if not td.on_runway else ("ナイスランディング" if vs < 1.0 else ("着陸成功" if vs < 2.0 else "ハードランディング"))
	# 接地と滑走の様子：跳ねた回数、偏流（機首と進む向きのずれ）、グラウンドループ、翼端の接地
	var notes := PackedStringArray()
	var looped: bool = td.swing > 0.52
	if looped:
		grade = "グラウンドループ"
		notes.append("滑走中に機首が %d° 振られました。接地の前にラダーで機首を進む向きに合わせ、接地後もラダーでまっすぐを保ちましょう" % roundi(rad_to_deg(td.swing)))
	if td.bounces > 0:
		if not looped and td.on_runway and grade != "ハードランディング":
			grade = "バウンド"
		notes.append("%d 回跳ねました（接地の沈下率が大きい）。跳ねたら操縦桿を押さずに姿勢を保ち、もう一度ゆっくり降ろします" % td.bounces)
	if absf(td.drift) > 0.07:
		notes.append("接地時の偏流 %d°（機首が進む向きの%s）。横風では風上の翼を少し下げ、反対のラダーで機首を滑走路に合わせます" % [roundi(rad_to_deg(absf(td.drift))), "左" if td.drift > 0.0 else "右"])
	if td.wing_drag and not looped:
		notes.append("まだ速いうちに翼端が地面に着きました。止まるまで補助翼で翼を水平に保ちましょう")
	if s.ballast > 20.0:
		notes.append("水バラスト %d kg を積んだまま着陸しました（実機では着陸前に捨てます）" % roundi(s.ballast))
	var pat := pattern_guide.summary()
	if td.on_runway and str(settings.pattern) != "off":
		# 接地目標（北端から 150 m）との差。RWY 18 は南向きなので along が大きいほど手前
		var aim: float = PatternGuide.POINTS[4].along
		var dd: float = td.along - aim
		pat += ("\n" if pat != "" else "") + ("接地目標どおり" if absf(dd) < 15.0 else "接地目標の %d m %s" % [roundi(absf(dd)), "手前" if dd > 0.0 else "先"])
	_finish(grade, "接地 %s / 接地速度 %d km/h / 沈下率 %.1f m/s\n%s%s%s" % [where, roundi(td.speed * 3.6), vs, t, ("\n" + pat) if pat != "" else "",
		("\n" + "\n".join(notes)) if not notes.is_empty() else ""])


func _finish(title: String, text: String) -> void:
	if result_shown:
		return
	result_shown = true
	active = false
	result_label.text = title + "\n\n" + text + "\n\nEsc：メニューへ　Backspace（Mac は delete）：もう一度"
	track_view.visible = track.size() >= 2
	if track_view.visible:
		var pts := pattern_guide.pts if str(settings.pattern) != "off" else PackedVector3Array()
		track_view.setup(mini_map.layers(), track, pts, pts[pts.size() - 1] if pts.size() > 0 else Vector3.INF, touch_pos)
	result_panel.visible = true


func _flash(t: String, sec := 1.8) -> void:
	flash_text = t
	flash_until = Time.get_ticks_msec() / 1000.0 + sec


# ---------------- 描画 ----------------

func _process(dt: float) -> void:
	if s == null:
		return
	var plane: AircraftVisual = models[s.type]
	if not active and menu.visible:
		# メニュー画面：駐機中の機体の周りをゆっくり回る
		var t := Time.get_ticks_msec() * 0.00008
		plane.apply(s, 0.0)
		var p := plane.position
		camera.fov = 50.0
		camera.near = 0.15
		camera.look_at_from_position(p + Vector3(cos(t) * 16.0, 3.2, sin(t) * 16.0), p + Vector3(0, 0.8, 0), Vector3.UP)
	else:
		plane.apply(s, 0.0 if paused else dt)
		if smoke == null:
			smoke = SmokeTrail.create()
			add_child(smoke)
		smoke.follow(plane.to_global(Vector3(0, 0.15, 3.75)), smoke_on and s.type == "extra" and not s.on_ground and active)
		smoke.speed_scale = 0.0 if paused else 1.0
		if g_vignette == null:
			g_vignette = GVignette.new()
			add_child(g_vignette)
		g_vignette.update(s.g, 0.0 if paused else dt, cam_mode == 1 and active and not s.on_ground)
		for k in cockpits:
			cockpits[k].visible = cam_mode == 1 and k == s.type
			models[k].set_cockpit_view(cam_mode == 1)
		# 内装用の太陽は本物の太陽と同じ向き・色・強さ（操縦席の視点の間だけ影の地図を使う）
		cockpit_sun.visible = cam_mode == 1 and not shot_args.has("nocksun")
		# 影は Forward+（画質「最高」）だけ：Compatibility では内装の影が染みのような斑になった
		cockpit_sun.shadow_enabled = sun.shadow_enabled and RenderingServer.get_current_rendering_method() == "forward_plus"
		cockpit_sun.global_transform = sun.global_transform
		cockpit_sun.light_color = sun.light_color
		cockpit_sun.light_energy = sun.light_energy
		# 高度計は滑空場の気圧に合わせた QFE
		cockpits[s.type].animate(s, 0.0 if paused else dt, s.y - s.a.gearH - terrain.field_elevation)
		var gs := Vector2(s.vx, s.vz).length() if s.on_ground else 0.0
		# 音の回転数：Extra は 6 気筒（点火周波数 = rpm/20）で実回転は表示の 2700/5500 倍。Rotax（rpm/30）の式に合わせて 0.736 倍。
		# 震電（ハ43、18 気筒）は低く太い音にするため 1.6 倍。ジェットはエンジン音の代わりにタービンの音（SimAudio.jet）
		var hooked := (tow != null and tow.attached) or (winch != null and winch.attached)
		sound.jet = s.a.jet
		sound.update(dt, active and not paused, s.ias, s.rpm * float({"extra": 0.736, "shinden": 1.6}.get(s.type, 1.0)), s.on_ground and Vector2(s.vx, s.vz).length() > 1.0, s.te, cam_mode == 1,
			not s.on_ground and not hooked, s.beta, s.stall, s.brake * (0.0 if s.on_ground else 1.0), winch.tension if winch != null and winch.attached else 0.0, gs)
		_update_camera(dt, plane)
		if active and not paused:
			var was := recorder.recording
			recorder.capture(dt, camera, cam_mode, plane, s, maxf(0.0, s.y - terrain.height(s.x, s.z) - s.a.gearH), tow_model, tow != null and tow.attached)
			if was and not recorder.recording:
				_stop_rec("録画が上限（30 分）に達したので保存しました：")
	# 曳航機
	tow_model.visible = tow != null and (tow.attached or tow.depart_time < 25.0)
	if tow_model.visible:
		tow_model.position = Vector3(tow.x, tow.y, tow.z)
		tow_model.basis = Basis.from_euler(Vector3(tow.pitch, -tow.heading, -tow.bank), EULER_ORDER_YXZ)
		for p in tow_model.props:
			p.rotate_object_local(Vector3.BACK, dt * 50.0)
	_draw_lines(plane)
	if sun_rays:
		sun_rays.update(camera, sun.global_transform.basis.z.normalized(), sun.light_color, _sun_low, _twilight, dt)
	clouds.update(s.time, dt)
	_update_socks()
	traffic.update(s.time, dt if active and not paused else 0.0)
	if road_traffic:
		road_traffic.update(dt if not paused else 0.0)
	var tp := traffic.positions()
	mini_map.traffic = tp
	if cockpits.has(s.type) and cockpits[s.type].screens:
		cockpits[s.type].screens.traffic = tp
	# FLARM の接近警報（500 m 以内・高度差 150 m 以内）：音と「何時の方向」
	if active and not paused:
		_flarm_t -= dt
		for q in tp:
			var d := Vector2(q.x - s.x, q.z - s.z)
			if d.length() < 500.0 and absf(q.y - s.y) < 150.0 and _flarm_t <= 0.0:
				_flarm_t = 2.0
				if shot_args.has("dbgtraffic"): print("FLARM warn ", d.length())
				sound.flarm_beep()
				var clock := posmod(roundi(wrapf(atan2(d.x, -d.y) - s.heading, 0.0, TAU) / (TAU / 12.0)), 12)
				_flash("FLARM：%d 時の方向 %d m に機体（%s）" % [12 if clock == 0 else clock, roundi(d.length()), "上" if q.y > s.y + 20.0 else "下" if q.y < s.y - 20.0 else "同じ高さ"])
				break
	grass.update(camera.global_position, 64 if shot_args.has("shot") else 3)
	_update_guide(dt)
	_update_hud()
	if shot_args.has("shot"):
		_screenshot_tick(dt)


func _update_camera(dt: float, plane: AircraftVisual) -> void:
	var P := plane.position
	camera.fov = 60.0 / look.z
	var cam_agl := camera.position.y - terrain.height(camera.position.x, camera.position.z)
	camera.near = 0.03 if cam_mode == 1 else (1.0 if cam_agl > 300.0 else 0.15)
	match cam_mode:
		1:
			# コックピット
			camera.fov = 72.0 / look.z
			camera.position = plane.to_global(plane.eye + cockpits[s.type].head_offset(s))
			# 旋回中は旋回する側へ顔を向ける（見張りと、場周で滑走路を目で追う動き）。地上・マウスで見回し中は向けない
			var want := 0.0 if s.on_ground or dragging or absf(s.bank) > 1.4 else clampf(s.bank * 0.8, -0.6, 0.6)
			_turn_look += (want - _turn_look) * (1.0 - exp(-dt * 1.2))
			camera.basis = plane.basis * Basis.from_euler(Vector3(look.y - 0.14, look.x - _turn_look, 0.0), EULER_ORDER_YXZ)
		2:
			# 外部：マウスで機体の周りを回る
			var r := 18.0 * look.z
			var yaw := -s.heading + look.x + PI
			var pitch := 0.25 + look.y
			var cp := P + Vector3(sin(yaw) * cos(pitch) * r, sin(pitch) * r, cos(yaw) * cos(pitch) * r)
			cp.y = maxf(cp.y, terrain.height(cp.x, cp.z) + 1.0)
			camera.fov = 55.0
			camera.look_at_from_position(cp, P, Vector3.UP)
		3:
			# 地上の観客視点：滑走路の東の縁、ピストのテントの近くに立って見上げる（進入してくる機体が林に隠れにくい）。
			# 以前の位置（x 330, z −300）は林の中で、木の幹に視界をふさがれていた
			var hs3 := sin(FlightModel.RUNWAY_HEADING)
			var hc3 := cos(FlightModel.RUNWAY_HEADING)
			var gx := 530.0 * hs3 + 50.0 * hc3
			var gz := -530.0 * hc3 + 50.0 * hs3
			var gp := Vector3(gx, terrain.height(gx, gz) + 1.7, gz)
			var d := gp.distance_to(P)
			camera.fov = clampf(2.0 * atan(30.0 / maxf(d, 1.0)) * 57.3, 4.0, 60.0) / look.z
			camera.look_at_from_position(gp, P, Vector3.UP)
		_:
			# 追尾
			var dist := 22.0 * look.z
			var yaw := s.heading + look.x
			var target := Vector3(P.x - sin(yaw) * dist * cos(look.y + 0.12), P.y + 5.0 + sin(look.y + 0.12) * dist, P.z + cos(yaw) * dist * cos(look.y + 0.12))
			var ahead := Vector3(P.x + sin(s.heading) * 12.0, P.y + 1.0, P.z - cos(s.heading) * 12.0)
			if s.a.aerobatic:
				# 曲技機：飛行方向（上下も含む）の後ろから追う。宙返りの頂点で機首方位が反転してもカメラが跳ばない
				var vd := Vector3(s.vx, s.vy, s.vz)
				vd = vd.normalized() if vd.length() > 1.0 else Vector3(sin(s.heading), 0, -cos(s.heading))
				vd = vd.rotated(Vector3.UP, -look.x)
				target = P - vd * dist * cos(look.y + 0.12) + Vector3.UP * (5.0 + sin(look.y + 0.12) * dist)
				ahead = P + vd * 12.0
			target.y = maxf(target.y, terrain.height(target.x, target.z) + 1.2)
			var cp := camera.position.lerp(target, 1.0 - exp(-dt * 4.0))
			if camera.position.distance_to(target) > 200.0:
				cp = target
			var cam_up := Vector3.UP
			if s.a.aerobatic and absf((ahead - cp).normalized().y) > 0.95:
				cam_up = plane.basis.y   # 真上・真下を見るときは機体の上を画面の上に
			camera.look_at_from_position(cp, ahead, cam_up)


func _draw_lines(plane: AircraftVisual) -> void:
	line_mesh.clear_surfaces()
	var pts := []
	if tow != null and tow.attached:
		var a := tow_model.to_global(Vector3(0, -0.2, 3.6))
		var b := plane.to_global(plane.tow_hook)
		for i in 20:
			var f := i / 19.0
			pts.append(a.lerp(b, f) - Vector3(0, sin(f * PI) * (1.2 if tow.airborne else 0.3), 0))
	elif winch != null and winch.attached:
		var a := Vector3(winch.x, winch.y + 0.8, winch.z)
		var b := plane.to_global(plane.tow_hook)
		var sag := clampf(1.0 - winch.tension / 4000.0, 0.05, 1.0) * a.distance_to(b) * 0.02
		for i in 32:
			var f := i / 31.0
			pts.append(a.lerp(b, f) - Vector3(0, sin(f * PI) * sag, 0))
	if pts.size() < 2:
		return
	line_mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	for p in pts:
		line_mesh.surface_add_vertex(p)
	line_mesh.surface_end()


# ---------------- 計器（文字表示） ----------------

func _update_hud() -> void:
	if not hud.visible or s == null:
		return
	var agl := maxf(0.0, s.y - terrain.height(s.x, s.z) - s.a.gearH)
	var vario := s.te
	var bar := ""
	var n := clampi(roundi(absf(vario) * 2.0), 0, 10)
	bar = ("▲" if vario >= 0.0 else "▼").repeat(n)
	var lines := PackedStringArray([
		"速度  %s   トリム %s" % [_spd(s.airspeed if tow != null and tow.attached else s.ias, 3), _spd(s.trim)],
		"高度  %s（対地）  %s（標高）" % [_alt(agl, 4), _alt(s.y + (s.x * s.x + s.z * s.z) / (2.0 * Terrain.R_EARTH), 4)],   # 地球の丸みで下げた分を戻して海抜に
		"昇降  %+.1f m/s  %s" % [vario, bar],
		"バンク %+3d°  機首方位 %03d°" % [roundi(rad_to_deg(s.bank)), posmod(roundi(rad_to_deg(s.heading)), 360)],
	])
	if not s.on_ground and absf(s.spin) > 0.5:
		lines.append("！ スピン（%s回り）  %sラダー → 操縦桿を前へ" % ["右" if s.spin > 0.0 else "左", "左（Z）" if s.spin > 0.0 else "右（X）"])
	elif s.stall > 0.3:
		lines.append("！ 失速")
	if s.on_ground and s.a.monoWheel and s.touchdown != null and Vector2(s.vx, s.vz).length() > 3.0 and not bool(settings.assist):
		lines.append("補助翼で翼を水平に、ラダー（Z/X）でまっすぐ")
	if s.ballast > 0.0:
		lines.append("水バラスト %d kg%s" % [roundi(s.ballast), "（放出中）" if ballast_dump else ""])
	if not s.on_ground and s.ias > s.a.vne:
		lines.append("！ 超過禁止速度（VNE %s）を超えています。機首を上げ、%sゆっくり減速" % [_spd(s.a.vne), "スロットルを絞って" if s.a.power > 0.0 else "エアブレーキは控えめに、"])
	# 荷重：曲技機は常に、ほかは 1 G から大きく外れたときだけ出す。制限荷重の目安は Extra 330LX の 1 人乗り ±10 G、グライダー・モーターグライダーは実用類別の +5.3/−2.65 G
	var g_lim := Vector2(-10.0, 10.0) if s.a.aerobatic else Vector2(-2.65, 5.3)
	if not s.on_ground and (s.a.aerobatic or absf(s.g - 1.0) > 1.0):
		var over := s.g > g_lim.y or s.g < g_lim.x
		lines.append("荷重 %+.1f G%s" % [s.g, "  ！ 制限荷重（%+.1f / %+.1f G）を超えています" % [g_lim.y, g_lim.x] if over else ""])
	if s.time < break_note_until:
		lines.append("索切れ！ すぐ機首を下げて速度を確保 → 高度と残りの滑走路で、前方に着陸か場周か判断")
	if s.brake > 0.01:
		lines.append(("フラップ %d%%" if s.a.flapCL > 0.0 else "エアブレーキ %d%%") % roundi(s.brake * 100.0))
	if s.a.CDgear > 0.0:
		lines.append("脚 " + ("上げ（U で下げ）" if s.gear_up else "下げ") + ("  車輪ブレーキ" if s.wheel_brake > 0.0 else ""))
		if s.gear_up and not s.on_ground and s.y - terrain.height(s.x, s.z) - s.a.gearH < 150.0 and s.vy < -1.0:
			lines.append("⚠ 脚が上がっています（U で下げる）")
	if s.type == "shinden" and s.on_ground:
		# 推進式で地面とプロペラの隙間が小さい：機首を上げすぎると垂直尾翼の小輪、さらにプロペラの先が地面に当たる
		var rot := s.alpha - s.a.groundAlpha
		if rot > 0.097:
			lines.append("✖ プロペラが地面を叩きました（機首の上げすぎ）")
			if prop_strike_note < 0.0:
				prop_strike_note = s.time
				sound.clunk(1.0)
				_flash("プロペラが地面を叩いた！ 試作 1 号機の滑走試験でも起きたこと（1945 年 7 月）", 4.0)
		elif rot > 0.075:
			lines.append("⚠ 垂直尾翼の小輪が接地（機首を上げすぎ）")
	if smoke_on and s.a.aerobatic:
		lines.append("スモーク ON（K）")
	if s.a.power > 0.0:
		if s.a.jet:
			lines.append("エンジン %s  N1 %d%%  スロットル %d%%" % ["ON" if s.engine_on else "OFF", roundi(s.rpm * 100.0 / 5500.0), roundi(s.throttle * 100.0)])
		else:
			lines.append("エンジン %s  %d rpm  スロットル %d%%" % ["ON" if s.engine_on else "OFF", roundi(s.rpm * float(Cockpit.RPM_SCALE.get(s.type, 1.0))), roundi(s.throttle * 100.0)])
	if winch != null and winch.attached:
		lines.append("ウインチ曳航  張力 %.1f kN  索角 %d°" % [winch.tension / 1000.0, roundi(rad_to_deg(winch.angle))])
	elif tow != null and tow.attached:
		lines.append("航空機曳航  R で切り離し（対地 30 m 以上）")
	hud.text = "\n".join(lines)
	# 行が増えた機体（脚・フラップ・エンジン）では、下の上昇気流と場周ガイドの欄を押し下げて重ならないように
	var bottom := hud.position.y + hud.get_minimum_size().y + 14.0
	thermal_panel.position.y = maxf(250.0, bottom)
	pattern_panel.position.y = thermal_panel.position.y + 170.0
	# 上昇気流の表示（src/main.js と同じ言い回し）。曳航中は出さない
	var hooked := (tow != null and tow.attached) or (winch != null and winch.attached)
	thermal_panel.visible = not hooked
	if thermal_panel.visible:
		var inside := s.lift > 0.6
		var rising := inside and s.te > 0.2
		var label := "上昇気流：なし" if settings.thermals <= 0.0 else \
			"上昇気流内 · エンジン併用" if s.a.power > 0.0 and s.engine_on and inside else \
			"上昇気流を探そう" if not inside else \
			"上昇気流に乗っています" if rising else "上昇気流内 · 旋回を締めて中心へ"
		var nbar := clampi(roundi(s.lift / 4.0 * 12.0), 0, 12)
		thermal_panel.text = "THERMAL / 上昇気流\n%s\n空気の上昇 %+.1f m/s　総エネルギー %+.1f m/s\n%s%s" % [label, s.lift, s.te, "●".repeat(nbar) + "・".repeat(12 - nbar), _glide_text(agl)]
		thermal_panel.add_theme_color_override("font_color", Color("#dbed97") if rising else Color("#f3e6a8") if inside else Color.WHITE)
	_update_pattern(agl, hooked)
	mini_map.show_thermals = settings.guide
	mini_map.tick(0.0 if paused else get_process_delta_time())
	var wind := "風 %03d° %.0f m/s" % [roundi(settings.wind_dir), settings.wind_speed]
	# 上空の風（高度とともに強まり、時計回りに向きが変わる）。対地 100 m より上で、地表と違うときだけ
	if agl > 100.0 and float(settings.wind_speed) >= 0.5:
		var mw := atmo.mean_wind(agl)
		wind += "\nこの高度 %03d° %.0f m/s" % [posmod(roundi(rad_to_deg(atan2(-mw.x, mw.y))), 360), mw.length()]
	var rec := ("● 録画中 %d:%02d（V で停止）" % [int(recorder.duration()) / 60, int(recorder.duration()) % 60]) if recorder.recording else ""
	hud_right.text = "%s\n視点：%s（C）\n%d FPS\n%s%s" % [wind, CAM_NAMES[cam_mode], Engine.get_frames_per_second(), "一時停止中（Esc）\n" if paused else "", rec]
	flash_label.text = flash_text if Time.get_ticks_msec() / 1000.0 < flash_until else ""


# 滑翔の道具の表示（グライダー・エンジンを止めたモーターグライダー）：マクレディ値と最適速度、滑走路までの最終滑空。
# 到達高度は、いまの高度からマクレディの速度で滑走路の中心までまっすぐ飛んだときに、滑走路の標高からどれだけ上に着くか
# （経路に沿った平均の風込み。場周に入るには 200 m ほど欲しい）
func _glide_text(agl: float) -> String:
	if s.a.aerobatic or s.a.jet or s.on_ground or (s.a.power > 0.0 and s.engine_on):
		return ""
	var m := FlightModel.total_mass(s)
	var stf := GlideComputer.speed_to_fly(s.a, m, mc, _netto)
	var d := s.ias - stf
	var hint := "　速く ▶" if d < -2.2 else ("　◀ 遅く" if d > 2.2 else "　◎")
	var txt := "\nMC %.1f（1/2）　最適 %s%s" % [mc, _spd(stf), hint]
	var dist := Vector2(s.x, s.z).length()
	if dist > 1500.0:
		# 経路に沿った向かい風：いまの高さの半分での平均風を、滑走路への向きに投影
		var to := -Vector2(s.x, s.z) / dist
		var head := -atmo.mean_wind(agl * 0.5).dot(to)
		var sigma := sqrt(Atmo.air_density(s.y) / FlightModel.RHO)
		var h := s.y - (terrain.height(0.0, 0.0) + s.a.gearH)
		var v := GlideComputer.speed_to_fly(s.a, m, mc, 0.0)
		var arr := GlideComputer.arrival_height(s.a, m, v, h, dist, head, sigma)
		var wtxt := "" if absf(head) < 0.5 else "、%s %.0f m/s" % ["向かい風" if head > 0.0 else "追い風", absf(head)]
		if arr == -INF:
			txt += "\n滑走路まで %.1f km　届きません（向かい風が強い）" % (dist / 1000.0)
		else:
			txt += "\n滑走路まで %.1f km　到達高度 %s%s%s" % [dist / 1000.0, "+" if arr >= 0.0 else "−", _alt(absf(arr)), wtxt]
			txt += "　届く" if arr >= 200.0 else ("　ぎりぎり" if arr >= 0.0 else "　届かない")
	return txt


# 単位：メニューの「単位」で km/h・m か kt・ft（Electron 版と同じ。昇降計は m/s のまま）
func _spd(v: float, w := 0) -> String:
	var av := str(settings.units) == "aviation"
	return ("%*d kt" if av else "%*d km/h") % [w, roundi(v * (1.944 if av else 3.6))]


func _alt(h: float, w := 0) -> String:
	var av := str(settings.units) == "aviation"
	return ("%*d ft" if av else "%*d m") % [w, roundi(h * (3.281 if av else 1.0))]


# 場周ガイド：曳航中と索切れ直後（10 秒）は出さず、対地 450 m より下（「場周経路」「着陸進入」では常に）で出す
func _update_pattern(agl: float, hooked: bool) -> void:
	var show: bool = pattern_on and str(settings.pattern) != "off" and active and not hooked and not s.on_ground \
		and (agl < 450.0 or settings.mode in ["pattern", "approach"]) and s.time >= break_note_until \
		and Vector2(s.x, s.z).length() < 4500.0   # 滑走路から遠い（場外・帰る途中）ときと索切れ直後は出さない
	pattern_guide.visible = show
	mini_map.zoom_in = show
	mini_map.pattern_pts = pattern_guide.pts
	pattern_panel.visible = show and hud.visible
	if show:
		# 進入速度の目安：機体ごとの基準 ＋ 風速の半分
		# 震電は着陸フラップで失速 約 160 km/h、ホンダジェットは進入 106 kt ≒ 196 km/h（公表値）
		var vt: float = float({"dimona": 100.0, "extra": 140.0, "shinden": 215.0, "hondajet": 196.0}.get(s.type, 95.0)) + float(settings.wind_speed) * 3.6 * 0.5
		# RWY 18 に対する風：向かい風・追い風と横風
		var wf := deg_to_rad(float(settings.wind_dir))   # 吹いてくる方位
		var rel := wf - FlightModel.TAKEOFF_HEADING
		var head := float(settings.wind_speed) * cos(rel)
		var cross := float(settings.wind_speed) * sin(rel)
		var wtxt := "無風" if float(settings.wind_speed) < 0.5 else "%s %.0f m/s・横風 %.0f m/s%s" % ["向かい風" if head >= 0.0 else "追い風", absf(head), absf(cross), ("（右から）" if cross > 0.0 else "（左から）") if absf(cross) >= 0.5 else ""]
		pattern_panel.text = pattern_guide.update(Vector3(s.x, s.y, s.z), agl, s.ias * 3.6, vt) + "\nRWY 18 の風：" + wtxt


# 吹き流し：15 kt（7.7 m/s）で水平。乱気流の設定に応じて風速と向きが少し揺れる
func _update_socks() -> void:
	if socks.is_empty() or atmo == null:
		return
	var t := Time.get_ticks_msec() / 1000.0
	var gust := 1.0 + float(settings.turbulence) * 0.3 * Atmo.noise1(t * 0.6, 7.0)
	var ws := maxf(0.0, atmo.wind_speed * gust)
	var lift := minf(1.0, ws / 7.7)
	var to := atan2(atmo.wdx, -atmo.wdz) + float(settings.turbulence) * 0.12 * Atmo.noise1(t * 0.4, 11.0) * (1.0 - 0.5 * lift)
	for sk in socks:
		(sk.pivot as Node3D).rotation.y = -to + PI
		var i := 0
		for sg in sk.segs:
			var p0: Vector3 = sg.p0
			var d := p0.z
			(sg.n as Node3D).position = Vector3(p0.x, p0.y - (1.0 - lift) * d * 0.9, d * (0.35 + 0.65 * lift) + 0.1 * (1.0 - lift))
			(sg.n as Node3D).rotation = Vector3(-(1.0 - lift) * 1.1, 0.0, sin(t * 6.0 + i) * 0.05 * lift)
			i += 1


# ---------------- メニュー ----------------

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var theme := Theme.new()
	theme.default_font_size = 18
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = theme
	layer.add_child(root)

	hud = Label.new()
	hud.position = Vector2(24, 20)
	hud.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	hud.add_theme_constant_override("shadow_offset_x", 1)
	hud.add_theme_constant_override("shadow_offset_y", 1)
	hud.add_theme_font_size_override("font_size", 20)
	root.add_child(hud)
	hud_right = hud.duplicate()
	hud_right.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	hud_right.position = Vector2(-260, 20)
	hud_right.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hud_right.size = Vector2(236, 120)
	root.add_child(hud_right)
	thermal_panel = hud.duplicate()
	thermal_panel.add_theme_font_size_override("font_size", 16)
	thermal_panel.position = Vector2(24, 250)
	root.add_child(thermal_panel)
	pattern_panel = thermal_panel.duplicate()
	pattern_panel.position = Vector2(24, 370)
	pattern_panel.add_theme_color_override("font_color", Color("#ffe9a0"))
	pattern_panel.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	pattern_panel.add_theme_constant_override("outline_size", 5)
	pattern_panel.visible = false
	root.add_child(pattern_panel)
	mini_map = MiniMap.new()
	mini_map.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	mini_map.position = Vector2(-304, 140)
	mini_map.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mini_map.setup(load(Terrain.DATA + "terrain_wide.jpg"), terrain.meta_json)
	root.add_child(mini_map)
	flash_label = hud.duplicate()
	flash_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	flash_label.position = Vector2(-300, 80)
	flash_label.size = Vector2(600, 40)
	flash_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	flash_label.add_theme_font_size_override("font_size", 26)
	root.add_child(flash_label)

	result_panel = PanelContainer.new()
	result_panel.set_anchors_preset(Control.PRESET_CENTER)
	result_panel.position = Vector2(-340, -300)
	result_panel.custom_minimum_size = Vector2(680, 0)
	var rbox := VBoxContainer.new()
	rbox.add_theme_constant_override("separation", 10)
	result_panel.add_child(rbox)
	result_label = Label.new()
	result_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	result_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rbox.add_child(result_label)
	track_view = TrackView.new()
	track_view.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	rbox.add_child(track_view)
	result_panel.visible = false
	root.add_child(result_panel)

	# 開始メニュー
	var panel := PanelContainer.new()
	panel.position = Vector2(40, 40)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.09, 0.13, 0.86)
	sb.set_corner_radius_all(12)
	sb.set_content_margin_all(22)
	panel.add_theme_stylebox_override("panel", sb)
	menu = panel
	root.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	var title := Label.new()
	title.text = "SEKIYADO SOARING\n関宿滑空場 グライダーシミュレーター（Godot 版 %s）" % APP_VERSION
	title.add_theme_font_size_override("font_size", 24)
	box.add_child(title)
	var grid := GridContainer.new()
	grid.columns = 4   # 項目が増えたので 2 列に並べる（1366×768 のノート PC でも画面に収まるように）
	grid.add_theme_constant_override("h_separation", 16)
	box.add_child(grid)
	_option(grid, "aircraft", "機体", {"glider": "Duo Discus T（グライダー）", "dimona": "Super Dimona（モーターグライダー）", "extra": "Extra 330LX（曲技機・最高 約 340 km/h・横転と宙返りができる）",
		"shinden": "震電 J7W1（1945 年の試作戦闘機・推進式・計画 750 km/h）", "hondajet": "HondaJet HA-420（ビジネスジェット・巡航 約 780 km/h）"})
	_option(grid, "mode", "発航", MODES)
	_option(grid, "hour", "時刻", {7.5: "7 時半（朝）", 9.0: "9 時", 10.0: "10 時", 12.0: "12 時", 13.5: "13 時半", 15.0: "15 時", 16.0: "16 時", 16.3: "16 時 20 分（冬は夕焼け）"})
	_option(grid, "wind_dir", "風向（吹いてくる方位）", {0.0: "北", 45.0: "北東", 90.0: "東", 135.0: "南東", 180.0: "南", 225.0: "南西", 270.0: "西", 315.0: "北西"})
	_option(grid, "wind_speed", "風速", {0.0: "無風", 3.0: "3 m/s", 5.0: "5 m/s", 8.0: "8 m/s", 12.0: "12 m/s（強風）"})
	_option(grid, "turbulence", "乱気流", {0.0: "なし", 0.5: "弱い", 1.0: "普通", 1.8: "強い"})
	_option(grid, "thermals", "上昇気流の強さ", {0.0: "なし", 0.7: "弱い", 1.0: "普通", 1.5: "強い"})
	_option(grid, "thermal_mode", "上昇気流の出方", {"natural": "地形から自然に（毎回変わる）", "fixed": "練習用（固定 6 か所）"})
	_option(grid, "pattern", "場周ガイド（RWY 18）", {"east": "東側の経路（左回り）", "west": "西側の経路（右回り）", "off": "表示しない"})
	_option(grid, "traffic", "ほかのグライダー", {0: "なし", 3: "3 機", 6: "6 機"})
	_option(grid, "guide", "上昇気流ガイド（G）", {true: "表示する", false: "表示しない（雲を頼りに）"})
	_option(grid, "assist", "操縦アシスト", {true: "あり（初心者向け）", false: "なし"})
	_option(grid, "stream", "8 km より外の写真", {true: "ネットから取得（写真 約 2〜4 m/画素）", false: "同梱のみ（約 31 m/画素、通信なし）"})
	_option(grid, "units", "単位", {"metric": "km/h・m", "aviation": "kt・ft"})
	_option(grid, "quality", "画質", {0: "軽量（ノート PC）", 1: "標準", 2: "高", 3: "最高（強い GPU、Vulkan）"})
	var start := Button.new()
	start.text = "フライトを始める　↗"
	start.pressed.connect(func() -> void:
		_save_settings()
		if _relaunch_if_needed():
			return
		_apply_quality()
		if photo_stream:
			photo_stream.set_enabled(bool(settings.stream))
		if photo_stream2:
			photo_stream2.set_enabled(bool(settings.stream))
		if gsi_buildings:
			gsi_buildings.set_enabled(bool(settings.stream))
		reset_flight(true))
	box.add_child(start)
	# 高解像度の航空写真（国土地理院のタイルをこのアプリが取得して保存。初回だけ、1〜3 分）
	var hb := HBoxContainer.new()
	var hbtn := Button.new()
	var hlab := Label.new()
	hlab.add_theme_font_size_override("font_size", 14)
	hlab.modulate = Color(1, 1, 1, 0.8)
	hbtn.text = "高解像度の航空写真と標高を取り直す" if HiresPhoto.available() else "高解像度の航空写真と標高を取得（国土地理院、約 25 MB）"
	hlab.text = ("使用中" if terrain.using_hires else "取得済み（次の起動から使います）") if HiresPhoto.available() else "写真は滑走路周辺 約 0.5 m/画素・8 km 四方 約 2 m/画素・遠景 50 km 四方 約 16 m/画素、標高は約 4 m 間隔になります"
	hbtn.pressed.connect(func() -> void:
		hbtn.disabled = true
		var ok := await _fetch_hires(func(t: String) -> void: hlab.text = t)
		hbtn.disabled = false
		if ok:
			hbtn.text = "高解像度の航空写真と標高を取り直す")
	hb.add_child(hbtn)
	hb.add_child(hlab)
	box.add_child(hb)
	var help := Label.new()
	help.text = "操作：←→ 補助翼　↑↓ 昇降舵（↓で機首上げ）　Z/X 方向舵　[ ] トリム\nB エアブレーキ（A/Q で少しずつ）　R 索の切り離し　E エンジン　W/S スロットル　C 視点\nG 上昇気流ガイド　L 場周ガイド　H 計器表示　V 録画　Shift+V 直近 30 秒を保存\n1/2 マクレディ値　T 水バラスト（Duo。地上で積む・空中で捨てる）　地上の向きは Z/X（アシスト時は ←→ でも）\nEsc 一時停止　Backspace（Mac は delete）やり直し"
	help.add_theme_font_size_override("font_size", 15)
	help.modulate = Color(1, 1, 1, 0.8)
	box.add_child(help)
	var credit := Label.new()
	credit.text = "地図：国土地理院（航空写真・DEM5A・DEM10B）、© OpenStreetMap contributors（ODbL）、国交省 PLATEAU、ESA WorldCover、Terrain Tiles　エンジン：Godot Engine（MIT）\n出典とライセンスの全文は licenses/ フォルダ。体験用の簡易モデルで、実機訓練には使えません。"
	credit.add_theme_font_size_override("font_size", 13)
	credit.modulate = Color(1, 1, 1, 0.6)
	box.add_child(credit)


func _fetch_hires(on_text: Callable) -> bool:
	var hp := HiresPhoto.new()
	if shot_args.has("hires-base"):
		hp.base_url = shot_args["hires-base"]
	add_child(hp)
	hp.progress.connect(func(_d: int, _t: int, text: String) -> void: on_text.call(text))
	var ok: bool = await hp.fetch(terrain.meta_json, terrain.detail_json)
	hp.queue_free()
	return ok


func _option(grid: GridContainer, key: String, label: String, items: Dictionary) -> void:
	var l := Label.new()
	l.text = label
	grid.add_child(l)
	var ob := OptionButton.new()
	var keys := items.keys()
	for i in keys.size():
		ob.add_item(items[keys[i]], i)
		var num := typeof(keys[i]) in [TYPE_INT, TYPE_FLOAT] and typeof(settings[key]) in [TYPE_INT, TYPE_FLOAT]
		if (num and is_equal_approx(float(keys[i]), float(settings[key]))) or (not num and str(keys[i]) == str(settings[key])):
			ob.select(i)   # 保存した設定は JSON で読み直すと数が小数になるので、数どうしは値で比べる
	ob.item_selected.connect(func(i: int) -> void:
		settings[key] = keys[i]
		if key in ["aircraft", "mode", "hour", "wind_dir", "wind_speed", "thermal_mode", "pattern", "traffic", "thermals", "turbulence"]:
			reset_flight(false))
	grid.add_child(ob)
	menu_controls[key] = ob


# 画質「最高」は描画方式 Forward+（Vulkan）で動かす。描画方式は起動時にしか選べないので、
# 違っていれば自分自身を起動し直す（Vulkan が使えない PC では Godot が自動で OpenGL に戻るので、2 回目は起動し直さない）
func _relaunch_if_needed() -> bool:
	if OS.has_feature("editor") or shot_args.has("shot") or shot_args.has("relaunched"):
		return false
	var want_fp := int(settings.quality) >= 3
	var is_fp := RenderingServer.get_current_rendering_method() == "forward_plus"
	if want_fp == is_fp:
		return false
	var args := PackedStringArray()
	if want_fp:
		args.append_array(["--rendering-method", "forward_plus"])
	args.append_array(["--", "--relaunched"])
	OS.create_process(OS.get_executable_path(), args)
	get_tree().quit()
	return true


func _apply_quality() -> void:
	var q := int(settings.quality)
	var fp := RenderingServer.get_current_rendering_method() == "forward_plus"
	var env := world_env.environment
	# Forward+ だけの効果：遮蔽（SSAO）、間接光（SSIL）、まぶしさのにじみ（グロー）、空気遠近（ボリュームフォグ）
	# Electron 版（露出 0.42〜0.54）より地面が明るく白っぽく見えていたので露出を下げる。Compatibility はさらに明るく出るので強めに
	_base_exposure = 0.88 if fp else 0.8
	for m in terrain.materials:
		m.set_shader_parameter("photo_grade", Vector3(1.08, 1.0, 1.0) if fp else Vector3(1.1, 0.72, 0.95))
		m.set_shader_parameter("grade", 1.6 if fp else 1.2)   # 遠景（土地被覆の色）を近くの写真の明るさにそろえる
	env.ssao_enabled = fp
	env.ssao_radius = 1.5
	env.ssao_intensity = 1.6
	env.ssil_enabled = fp
	env.glow_enabled = fp or q >= 2   # 水面のきらめき・太陽のにじみ（Compatibility でも画質「高」以上）
	env.glow_intensity = 0.35
	env.glow_bloom = 0.05
	env.volumetric_fog_enabled = fp
	env.volumetric_fog_density = 0.00012
	env.volumetric_fog_albedo = Color(0.82, 0.86, 0.92)
	env.volumetric_fog_length = 2000.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if fp else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 1200.0 if fp else 600.0
	sun.shadow_blur = 1.5 if fp else 1.0
	sun.shadow_enabled = q > 0
	for m in terrain.materials:
		m.set_shader_parameter("sharpen", 0.0 if q == 0 else (0.6 if q == 1 else 0.9))
		if shot_args.has("norelief"):
			m.set_shader_parameter("relief", 0.0)
		if shot_args.has("noforest"):
			m.set_shader_parameter("forest_steps", 0)
		if shot_args.has("nomid"):
			m.set_shader_parameter("mid_on", 0.0)   # 画面確認用：50 km 四方の写真を使わず関東の写真で描く
	grass.set_quality(0 if shot_args.has("nograss") else q)
	grass.sync_params(terrain.materials[0], Vector2.ZERO if atmo == null else Vector2(sin(atmo.wind_from + PI), -cos(atmo.wind_from + PI)) * atmo.wind_speed)
	_apply_golden()
	if sun_rays:
		sun_rays.set_quality(q if not shot_args.has("norays") else 0)
	if shot_args.has("nodust"):   # 画面確認用：キャノピーのほこり・すり傷なし（従来の見た目）
		(load("res://materials/canopy_glass.tres") as ShaderMaterial).set_shader_parameter("dust", 0.0)
	if shot_args.has("nocoredark") and clouds and clouds.material:
		clouds.material.set_shader_parameter("core_dark", 0.0)
	get_viewport().scaling_3d_scale = 0.75 if q == 0 else 1.0
	get_viewport().msaa_3d = Viewport.MSAA_4X if q >= 2 else (Viewport.MSAA_2X if q == 1 else Viewport.MSAA_DISABLED)
	# 画質「最高」：時間方向のなめらかさ（TAA）。立体雲のレイマーチの粒々（毎フレーム位置をずらしている）を数フレームで平均して消し、
	# 電線・草・葉の輪郭のちらつきも抑える（--notaa で無効、比較用）
	# TAA が輪郭も滑らかにするので、その間は MSAA を切って重さを相殺する。
	# MSAA 2 倍は不可：深度テクスチャがおかしくなり、立体雲が操縦席のコンパスや庇の上に描かれていた（2026-12-20 版の不具合）
	var taa := fp and q >= 3 and not shot_args.has("notaa")
	get_viewport().use_taa = taa
	if taa:
		get_viewport().msaa_3d = Viewport.MSAA_DISABLED
	RenderingServer.directional_shadow_atlas_set_size(4096 if q >= 2 else 2048, true)


func _load_settings() -> void:
	var f := FileAccess.open(SETTINGS_FILE, FileAccess.READ)
	if f == null:
		return
	var d = JSON.parse_string(f.get_as_text())
	if d is Dictionary:
		for k in d:
			if settings.has(k) and typeof(d[k]) in [typeof(settings[k]), TYPE_FLOAT]:
				settings[k] = d[k]
		settings.quality = int(settings.quality)


func _save_settings() -> void:
	var f := FileAccess.open(SETTINGS_FILE, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(settings))


# ---------------- 画面確認用 ----------------
# 例：godot --path godot -- --shot=/tmp/a.png --after=25 --cam=0 --mode=winch
func _screenshot_tick(dt: float) -> void:
	shot_time += dt
	if shot_args.has("cam"):
		cam_mode = int(shot_args.cam)
	if shot_args.has("look"):          # 見回し：--look=左右,上下[,ズーム]（ラジアン）
		var lv: PackedFloat64Array = str(shot_args.look).split_floats(",")
		look = Vector3(lv[0], lv[1], lv[2] if lv.size() > 2 else 1.0)
	if shot_args.has("pitch") and active:
		ctl.pitch = float(shot_args.pitch)
	if shot_args.has("brake") and active:   # 画面確認用：エアブレーキ（0〜1）
		s.brake = float(shot_args.brake)
	if shot_args.has("roll") and active:   # 画面確認用：補助翼を当て続ける（−1〜1、正で右）
		ctl.roll = float(shot_args.roll)
	if shot_args.has("nohud"):   # 画面確認用：文字・地図を消す（風景の前後比較）
		for n in [hud, hud_right, mini_map, thermal_panel, pattern_panel]:
			if n: n.visible = false
	var after := float(shot_args.get("after", "3"))
	if shot_time >= after:
		var img := get_viewport().get_texture().get_image()
		img.save_png(shot_args.shot)
		if shot_args.has("rec-test"):
			print("rec saved: ", FlightRecorder.save(recorder.clip(), "clip30s"))
		if terrain.kanto:
			terrain.kanto.print_stats()
		if photo_stream:
			print("photo stream slots loaded: ", photo_stream.loaded_count, " z16: ", photo_stream2.loaded_count if photo_stream2 else -1)
		if gsi_buildings:
			print("gsi buildings=", gsi_buildings.total)
		if city_skyline:
			print("city skyline=", city_skyline.count, " meshes=", city_skyline.get_child_count())
		if road_traffic:
			print("road traffic cars=", road_traffic.count(), " ways=", road_traffic.ways.size())
		if auto_scenery:
			print("auto scenery houses=", auto_scenery.total_houses, " trees=", auto_scenery.total_trees)
		if shot_args.has("dbgtraffic"):
			print("traffic ", traffic.positions(), " heading ", s.heading)
		print("screenshot ", shot_args.shot, " prims=", RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME), " draws=", RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), " t=", s.time, " pos=", Vector3(s.x, s.y, s.z), " ias=", s.ias * 3.6, " agl=", s.y - terrain.height(s.x, s.z))
		get_tree().quit()
