// 積雲の綿のかたまり（カメラを向く板）。太陽側が明るく、下側と奥は灰色がかる。逆光では縁が光る。
// INSTANCE_CUSTOM：x, y＝大きさ [m]、z＝板の回転、w＝かたまりの中での高さ（0＝雲底、1＝頂上）
shader_type spatial;
render_mode unshaded, depth_draw_never, cull_disabled, fog_disabled;

uniform sampler2D puff : filter_linear_mipmap;
uniform vec3 sun_dir = vec3(0.0, 1.0, 0.0);
uniform float bright = 1.0;   // 描画方式による明るさの差の補正
uniform vec3 sun_tint = vec3(1.0);   // 太陽光の色×強さ（夕方は暖色で暗く。main.gd の _set_sun から）
uniform vec3 haze = vec3(0.72, 0.79, 0.87);   // 霞の色

varying float hr;
varying vec3 to_cam;
varying vec3 center;

void vertex() {
	vec2 sz = INSTANCE_CUSTOM.xy;
	float rot = INSTANCE_CUSTOM.z;
	hr = INSTANCE_CUSTOM.w;
	vec2 v = VERTEX.xy * sz;
	v = vec2(v.x * cos(rot) - v.y * sin(rot), v.x * sin(rot) + v.y * cos(rot));
	center = MODEL_MATRIX[3].xyz;
	vec3 right = INV_VIEW_MATRIX[0].xyz, up = INV_VIEW_MATRIX[1].xyz;
	vec3 world = center + right * v.x + up * v.y;
	to_cam = normalize(CAMERA_POSITION_WORLD - center);
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(world, 1.0);
}

void fragment() {
	vec4 t = texture(puff, UV);
	if (t.a < 0.01) { discard; }
	float sunUp = clamp(sun_dir.y, 0.05, 1.0);
	// 上ほど明るく、下は灰色（雲底の影）。細かな濃淡（t.r）で立体感
	float lit = mix(0.8, 1.0, smoothstep(0.0, 0.8, hr)) * (0.9 + 0.1 * t.r);
	// 逆光（太陽の方を見ている）では薄い縁が明るくなる
	float back = pow(max(0.0, dot(-to_cam, sun_dir)), 6.0) * (1.0 - t.g) * 0.6;
	vec3 col = (vec3(0.98, 0.98, 1.0) * lit * (0.75 + 0.25 * sunUp) + vec3(1.0, 0.95, 0.85) * back) * sun_tint;
	col = mix(col, haze * 1.05, 0.15);
	// 遠くの雲は空の色に溶ける
	float dist = length(CAMERA_POSITION_WORLD - center);
	col = mix(col, haze, smoothstep(8000.0, 50000.0, dist) * 0.7);
	ALBEDO = col * bright;
	ALPHA = t.a * 0.92;
}
