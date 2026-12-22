# 立体雲だけを手早く撮る実験台（地形・建物なし、Forward+ 専用）。
# 例：godot --rendering-method forward_plus --path godot -s tools/cloud_lab.gd -- --out=/tmp/c.png --sun=8 --az=235 --yaw=235 --pitch=2 --alt=1500
extends SceneTree

var args := {}
var frames := 0
var vc: VolumeClouds
var _sun: DirectionalLight3D
var _env: Environment


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var root3 := Node3D.new()
	get_root().add_child(root3)
	var env := Environment.new()
	var sky := Sky.new()
	var sm := ShaderMaterial.new()
	sm.shader = load("res://shaders/sky.gdshader")
	sky.sky_material = sm
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = float(args.get("exp", "0.88"))
	env.fog_enabled = true
	env.fog_light_color = Color(0.86, 0.76, 0.66)
	env.fog_density = float(args.get("fog", "0.00002"))
	env.fog_sky_affect = 0.25
	env.fog_aerial_perspective = 0.5
	env.fog_sun_scatter = 0.5
	env.glow_enabled = true
	env.glow_intensity = 0.35
	env.glow_bloom = 0.05
	var we := WorldEnvironment.new()
	we.environment = env
	root3.add_child(we)
	var el := deg_to_rad(float(args.get("sun", "8")))
	var az := deg_to_rad(float(args.get("az", "235")))
	var sun := DirectionalLight3D.new()
	root3.add_child(sun)
	var d := Vector3(sin(az) * cos(el), sin(el), -cos(az) * cos(el))
	sun.transform = Transform3D(Basis.looking_at(-d, Vector3.UP), Vector3.ZERO)
	var t := clampf(el / 0.6, 0.0, 1.0)
	sun.light_color = Color(1.0, 0.62 + 0.36 * t, 0.38 + 0.55 * t)
	sun.light_energy = 0.35 + 0.95 * pow(clampf(el / 0.9, 0.0, 1.0), 0.6)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(200000, 200000)
	ground.mesh = pm
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.22, 0.24, 0.17)
	ground.material_override = gmat
	root3.add_child(ground)
	var cam := Camera3D.new()
	cam.far = 120000.0
	cam.fov = float(args.get("fov", "70"))
	root3.add_child(cam)
	cam.position = Vector3(0, float(args.get("alt", "1500")), 0)
	cam.rotation = Vector3(deg_to_rad(float(args.get("pitch", "2"))), -deg_to_rad(float(args.get("yaw", "235"))), 0)
	# 雲：前方 2〜12 km に散らした積雲
	var atmo := Atmo.new({})
	atmo.cloud_base = float(args.get("base", "1350"))
	var cl := Clouds.new()
	var seed := 3
	var yaw := deg_to_rad(float(args.get("yaw", "235")))
	for i in int(args.get("n", "40")):
		seed = (seed * 16807) % 2147483647
		var r1 := float(seed) / 2147483647.0
		seed = (seed * 16807) % 2147483647
		var r2 := float(seed) / 2147483647.0
		seed = (seed * 16807) % 2147483647
		var r3 := float(seed) / 2147483647.0
		var ang := yaw + (r1 - 0.5) * 2.4
		var dist := 1500.0 + r2 * 14000.0
		cl.centers.append({"x": sin(ang) * dist, "z": -cos(ang) * dist, "size": 350.0 + r3 * 700.0, "tall": 250.0 + r1 * 450.0, "t": null, "grow": 1.0})
	vc = VolumeClouds.new()
	root3.add_child(vc)
	vc.build(cl, atmo, func(_x, _z): return 0.0)
	vc.visible = true
	vc.material.set_shader_parameter("tower", float(args.get("tower", "0.5")))
	if args.has("sigma"):
		vc.material.set_shader_parameter("sigma", float(args.sigma))
	_sun = sun
	_env = env
	# 深度の確認用：カメラのすぐ前に黒い箱（--box）、TAA（--taa）、MSAA（--msaa=0..3）
	if args.has("box"):
		var bm := MeshInstance3D.new()
		var bx := BoxMesh.new()
		bx.size = Vector3(0.3, 0.15, 0.1)
		bm.mesh = bx
		var bmat := StandardMaterial3D.new()
		bmat.albedo_color = Color(0.05, 0.05, 0.05)
		bm.material_override = bmat
		cam.add_child(bm)
		bm.position = Vector3(0, 0, -0.7)
	get_root().use_taa = args.has("taa")
	get_root().msaa_3d = int(args.get("msaa", "0")) as Viewport.MSAA


func _process(_dt: float) -> bool:
	frames += 1
	if frames == 1:
		vc.set_light(_sun, _env)
	if frames == int(args.get("frames", "40")):
		var img := get_root().get_texture().get_image()
		img.save_png(args.get("out", "/tmp/cloud_lab.png"))
		print("saved ", args.get("out"))
		quit()
	return false
