# 太陽の光芒（ゴッドレイ）とまぶしさ。画面全体に 1 枚の板を貼り、shaders/sun_rays.gdshader で描く。
# 画質「軽量」は無し、「標準」は少ないサンプル、「高」以上で本気（サンプル数が描画の重さ）。
class_name SunRays
extends CanvasLayer

var rect: ColorRect
var mat: ShaderMaterial
var quality := 1
var _vis := 0.0   # 太陽が見えている度合い（なめらかに変える）


func _ready() -> void:
	layer = 0   # HUD（layer 1）より下：文字は光らない
	rect = ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mat = ShaderMaterial.new()
	mat.shader = load("res://shaders/sun_rays.gdshader")
	rect.material = mat
	add_child(rect)


func set_quality(q: int) -> void:
	quality = q
	visible = q >= 1
	mat.set_shader_parameter("samples", [0, 20, 40, 56][clampi(q, 0, 3)])


# sun_dir：太陽への向き（世界座標）、col：太陽光の色、low：太陽の低さ（0＝高い、1＝地平線）、below：日没後の度合い
func update(camera: Camera3D, sun_dir: Vector3, col: Color, low: float, below: float, dt: float) -> void:
	if not visible or camera == null:
		return
	var vp := get_viewport().get_visible_rect().size
	var fwd := -camera.global_transform.basis.z
	var facing := fwd.dot(sun_dir)
	var p := camera.global_position + sun_dir * 5000.0
	var uv := Vector2(0.5, 0.5)
	if facing > 0.02:
		uv = camera.unproject_position(p) / vp
	# 画面の外でも少し外までは光が差し込む。背を向けたら消す
	var on := smoothstep(0.15, 0.55, facing)
	var edge := maxf(absf(uv.x - 0.5), absf(uv.y - 0.5))
	on *= 1.0 - smoothstep(0.75, 1.3, edge)
	on *= 1.0 - smoothstep(0.0, 0.6, below)
	_vis = lerpf(_vis, on, 1.0 - exp(-dt * 6.0)) if dt > 0.0 else on
	var c := Vector3(col.r, col.g, col.b).normalized() * 1.2
	mat.set_shader_parameter("sun_uv", uv)
	mat.set_shader_parameter("aspect", vp.x / maxf(vp.y, 1.0))
	mat.set_shader_parameter("sun_col", Color(c.x, c.y, c.z))
	# 低い太陽ほど光芒が目立つ（空気中の霞が多い道のり）
	mat.set_shader_parameter("strength", _vis * lerpf(0.35, 0.75, low))
	var inside := 1.0 if (uv.x > 0.0 and uv.x < 1.0 and uv.y > 0.0 and uv.y < 1.0) else 0.0
	mat.set_shader_parameter("glare", _vis * inside * (1.0 if quality >= 2 else 0.6))
