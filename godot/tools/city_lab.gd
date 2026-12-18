# 街並み（city_skyline.gd）だけを手早く撮る実験台（近景の建物・木・雲なし。地面は標高だけの灰緑の面）。
# 例：godot --path godot -s tools/city_lab.gd -- --out=/tmp/c.png --pos=-9000,34000 --alt=350 --yaw=215 --pitch=-12 --hour=13
extends SceneTree

var args := {}
var frames := 0
var sky_line: CitySkyline
var cam: Camera3D


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var root3 := Node3D.new()
	get_root().add_child(root3)
	var terrain := Terrain.new()
	terrain.load_data()
	var hour := float(args.get("hour", "13"))
	var sp: Vector2 = (load("res://scripts/main.gd") as GDScript).sun_position(hour)
	var el := maxf(sp.x, deg_to_rad(1.0))
	var env := Environment.new()
	var sky := Sky.new()
	var sm := ShaderMaterial.new()
	sm.shader = load("res://shaders/sky.gdshader")
	var dt := Vector3(sin(sp.y) * cos(sp.x), sin(sp.x), -cos(sp.y) * cos(sp.x))
	sm.set_shader_parameter("sun_true", dt)
	sm.set_shader_parameter("use_sun_true", 1.0)
	sky.sky_material = sm
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_color = Color(0.78, 0.76, 0.72)
	env.ambient_light_sky_contribution = 0.45
	var twilight := 1.0 - smoothstep(-0.17, 0.0, sp.x)
	var t := clampf(el / 0.6, 0.0, 1.0)
	var low := 1.0 - smoothstep(0.05, 0.4, el)
	env.ambient_light_energy = 0.45 + 0.3 * t + 0.25 * low * (1.0 - twilight) + 0.35 * twilight * (1.0 - 0.7 * smoothstep(0.5, 1.0, twilight))
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.88 * (1.0 + 0.35 * low + 0.9 * twilight)
	env.fog_enabled = true
	env.fog_light_color = Color(0.70, 0.77, 0.85).lerp(Color(0.22, 0.22, 0.32), twilight * 0.85)
	env.fog_density = 0.00003
	env.fog_sky_affect = 0.25
	env.fog_aerial_perspective = 0.75
	var we := WorldEnvironment.new()
	we.environment = env
	root3.add_child(we)
	var sun := DirectionalLight3D.new()
	root3.add_child(sun)
	var d := Vector3(sin(sp.y) * cos(el), sin(el), -cos(sp.y) * cos(el))
	sun.transform = Transform3D(Basis.looking_at(-d, Vector3.UP), Vector3.ZERO)
	sun.light_color = Color(1.0, 0.62 + 0.36 * t, 0.38 + 0.55 * t).lerp(Color(1.0, 0.45, 0.30), 1.0 - smoothstep(0.0, 0.08, sp.x))
	sun.light_energy = (0.35 + 0.95 * pow(clampf(el / 0.9, 0.0, 1.0), 0.6)) * smoothstep(-0.08, 0.0, sp.x)
	var pv: PackedFloat64Array = str(args.get("pos", "-9000,34000")).split_floats(",")
	var px := pv[0]
	var pz := pv[1]
	# 地面：カメラの周り 24 km 四方を 120 m の格子で
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var N := 200
	var step := 120.0
	var gcol := Color(0.30, 0.31, 0.27).lerp(Color(0.10, 0.10, 0.13), twilight)
	for iz in N:
		for ix in N:
			var x0 := px + (ix - N / 2) * step
			var z0 := pz + (iz - N / 2) * step
			var p := [Vector3(x0, 0, z0), Vector3(x0 + step, 0, z0), Vector3(x0 + step, 0, z0 + step), Vector3(x0, 0, z0 + step)]
			for q in 4:
				p[q].y = terrain.height(p[q].x, p[q].z)
			for k in [0, 1, 2, 0, 2, 3]:
				st.set_normal(Vector3.UP)
				st.set_color(gcol * (0.9 + 0.2 * fmod(absf(sin(x0 * 0.013) * cos(z0 * 0.017)) * 7.0, 1.0)))
				st.add_vertex(p[k])
	var gm := StandardMaterial3D.new()
	gm.vertex_color_use_as_albedo = true
	gm.roughness = 1.0
	var ground := MeshInstance3D.new()
	ground.mesh = st.commit()
	ground.material_override = gm
	root3.add_child(ground)
	sky_line = CitySkyline.new()
	sky_line.setup(terrain, int(args.get("quality", "2")))
	root3.add_child(sky_line)
	sky_line.set_light(twilight, low, env.fog_density, env.tonemap_exposure, Color(0.30, 0.26, 0.34).lerp(Color(0.07, 0.20, 0.52), 1.0 - low), env.fog_light_color * 1.05)
	cam = Camera3D.new()
	cam.fov = float(args.get("fov", "60"))
	cam.near = 1.0
	cam.far = 150000.0
	root3.add_child(cam)
	var alt := float(args.get("alt", "350"))
	cam.position = Vector3(px, terrain.height(px, pz) + alt, pz)
	cam.rotation = Vector3(deg_to_rad(float(args.get("pitch", "-10"))), -deg_to_rad(float(args.get("yaw", "215"))), 0)
	cam.make_current()


func _process(_dt: float) -> bool:
	if sky_line._task >= 0:
		return false
	frames += 1
	if frames == 6:
		var img := get_root().get_texture().get_image()
		img.save_png(args.get("out", "user://city.png"))
		print("saved ", args.get("out", ""), " prims=", RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME), " n=", sky_line.count)
		return true
	return false
