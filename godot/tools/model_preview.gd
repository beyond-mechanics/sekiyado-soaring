# 機体の見た目を Godot で撮る（Compatibility 描画、main.gd と同じ空と太陽）。
#   godot --path godot -s res://tools/model_preview.gd -- duo_discus_t out_dir [lod1]
extends SceneTree

const VIEWS := {
	"front34": [Vector3(-9.5, 2.2, -10.5), Vector3(0, 0.2, -0.6), 38.0],
	"side": [Vector3(-15, 0.6, -0.5), Vector3(0, 0.1, -0.5), 40.0],
	"rear34": [Vector3(9, 3.2, 11), Vector3(0, 0.3, 0.6), 38.0],
	"nose": [Vector3(-2.4, 0.9, -6.6), Vector3(0, 0.2, -2.6), 34.0],
	"wing": [Vector3(4.4, 0.62, -2.0), Vector3(5.7, 0.42, -0.45), 40.0],
	"top": [Vector3(1.3, 2.0, -0.9), Vector3(0, 0.2, 0.5), 45.0],
	"belly": [Vector3(-1.8, -0.8, 2.6), Vector3(0, -0.35, 0.3), 50.0],
	"gear": [Vector3(-5.2, -1.2, -3.6), Vector3(0.3, -1.0, 0.2), 36.0],
	"tail": [Vector3(3.6, 0.9, 7.6), Vector3(0.6, -0.1, 3.0), 36.0],
	"above": [Vector3(-4.5, 7.5, -6.5), Vector3(0, 0, -0.2), 44.0],
	"front": [Vector3(0, 0.1, -26), Vector3(0, 0.7, 0), 30.0],
	"rear": [Vector3(0, 0.5, 26), Vector3(0, 0.7, 0), 30.0],
}

# 原点から地面までの高さ（脚の長い機体。無い機体は 1.0）
const GROUND := {"shinden": 2.0, "hondajet": 1.25}

func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var model := a[0] if a.size() > 0 else "duo_discus_t"
	var out := a[1] if a.size() > 1 else "user://"
	var lod := "_lod1" if a.size() > 2 and a[2] == "lod1" else ""
	var root := Node3D.new()
	get_root().add_child(root)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.28, 0.47, 0.78)
	sm.sky_horizon_color = Color(0.70, 0.78, 0.86)
	sm.ground_horizon_color = Color(0.66, 0.70, 0.72)
	sm.ground_bottom_color = Color(0.35, 0.36, 0.33)
	sky.sky_material = sm
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.9
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX if a.has("agx") else Environment.TONE_MAPPER_FILMIC
	we.environment = env
	root.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.15
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 60.0
	sun.rotation = Vector3(deg_to_rad(-32), deg_to_rad(215), 0)
	root.add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(200, 200)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.36, 0.43, 0.27)
	gm.roughness = 1.0
	ground.material_override = gm
	ground.position.y = -float(GROUND.get(model, 1.0))
	root.add_child(ground)
	var ac := AircraftVisual.create(model, 0 if lod != "" else 2)
	root.add_child(ac)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.current = true
	get_root().size = Vector2i(1280, 800)
	await process_frame
	# 操縦席の人を見る寄りの絵（目の位置を基準に）。引数 cabin でこれだけ撮る
	var e := ac.eye
	var views := VIEWS.duplicate()
	views["cabin34"] = [e + Vector3(-1.9, 0.9, -2.6), e + Vector3(0.0, -0.25, 0.3), 34.0]
	views["cabin_side"] = [e + Vector3(-3.2, 0.5, -0.2), e + Vector3(0.0, -0.3, 0.35), 34.0]
	views["cabin_top"] = [e + Vector3(-0.6, 2.6, -1.4), e + Vector3(0.0, -0.3, 0.45), 40.0]
	if a.has("cabin"):
		views = {"cabin34": views.cabin34, "cabin_side": views.cabin_side, "cabin_top": views.cabin_top}
	for v in views:
		var p: Array = views[v]
		cam.look_at_from_position(p[0], p[1])
		cam.fov = p[2]
		for i in 4:
			await process_frame
		await RenderingServer.frame_post_draw
		var img := get_root().get_texture().get_image()
		img.save_png("%s/%s%s_%s.png" % [out, model, lod, v])
	quit()
