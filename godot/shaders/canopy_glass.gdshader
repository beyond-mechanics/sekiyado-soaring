// キャノピーのガラス：正面からは透け、斜めから見るほど空を映す（フレネル）。
// glTF の canopy_glass 材質を、取り込み設定（*.glb.import）でこれに差し替えています。
//
// 2026-12-19：本物のキャノピー越しの眺めに近づける
//  ・太陽の映り込み（ガラスの表面での鋭いきらめき）
//  ・太陽の方を向くと、ガラスに付いた細かなほこり・すり傷・拭き跡が光って浮かび上がる（前方散乱）。
//    順光ではほとんど見えない（実機と同じ）。dust = 0 で従来の見た目（比較用）
//  ・色は premultiplied alpha で出す：映り込みとほこりの光は、ガラスの透け具合で薄まらない
shader_type spatial;
render_mode blend_premul_alpha, cull_disabled, depth_draw_never, specular_schlick_ggx;

uniform vec3 tint : source_color = vec3(0.10, 0.13, 0.14);
uniform float alpha_face : hint_range(0.0, 1.0) = 0.16;   // 正面から見たときの不透明さ
uniform float alpha_edge : hint_range(0.0, 1.0) = 0.92;   // かすめて見たとき
uniform float fresnel_power = 4.0;
uniform float dust : hint_range(0.0, 2.0) = 1.0;          // ほこり・すり傷の量
uniform vec3 sun_dir_w = vec3(0.0, 1.0, 0.0);             // 太陽の向き（世界座標、main.gd が毎回入れる）

varying vec3 opos;       // 機体の座標での位置 [m]（ほこりの模様を機体に貼り付ける）
varying float dust_m;    // この画素のほこり・すり傷の濃さ（fragment → light）
varying float fres;
varying float glint_k;   // 太陽の光に掛ける量（映り込み＋ほこりの光）。向きの計算は世界座標で fragment で済ませる
varying vec3 wpos_v;

void vertex() {
	opos = VERTEX;
	wpos_v = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float hash3(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.x + p.y) * p.z);
}

float vnoise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash3(i), hash3(i + vec3(1, 0, 0)), f.x), mix(hash3(i + vec3(0, 1, 0)), hash3(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash3(i + vec3(0, 0, 1)), hash3(i + vec3(1, 0, 1)), f.x), mix(hash3(i + vec3(0, 1, 1)), hash3(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

void fragment() {
	float ndv = clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0);
	float f = pow(1.0 - ndv, fresnel_power);
	float a = mix(alpha_face, alpha_edge, f);
	fres = f;
	ALBEDO = tint * a;
	METALLIC = 0.0;
	ROUGHNESS = 0.02;
	// 空の映り込み（環境光の反射）は従来どおり透け具合で薄める。premultiplied では薄まらず、太陽側の空が画面いっぱいに白くにじんだ
	SPECULAR = 0.9 * a;
	ALPHA = a;
	// ほこり：数 mm の粒（画素より細かくなる遠目では薄い霞に置き換えて、ちらつかないように）
	float px = length(fwidth(opos));                         // 1 画素の大きさ [m]
	float specks = smoothstep(0.90, 0.97, vnoise(opos * 750.0));
	specks = mix(specks, 0.015, smoothstep(0.0006, 0.003, px));
	// 拭き跡：大きな弧を描くうっすらした筋（布で拭いた向き）と、ムラのある曇り
	float swirl = sin(length(opos.xy - vec2(0.15, 0.9)) * 900.0 + vnoise(opos * 9.0) * 6.0);
	float wipe = smoothstep(0.8, 1.0, swirl) * smoothstep(0.45, 0.85, vnoise(opos * 4.0 + 7.0));
	wipe = mix(wipe, 0.03, smoothstep(0.0005, 0.002, px));
	float haze = vnoise(opos * 2.5 + 3.0) * vnoise(opos * 11.0);
	dust_m = dust * (specks * 0.8 + wipe * 0.12 + haze * 0.05);
	// 向きは世界座標で求める（light() の VIEW・LIGHT の扱いが描画方式で違い、画質「高」では太陽が背中にあってもほこりが光っていた）
	vec3 nw = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec3 to_eye = normalize(CAMERA_POSITION_WORLD - wpos_v);
	vec3 L = normalize(sun_dir_w);
	vec3 h = normalize(to_eye + L);
	float same_side = smoothstep(0.0, 0.05, dot(nw, L)) * smoothstep(0.0, 0.05, dot(nw, to_eye));
	float spec = pow(max(dot(nw, h), 0.0), 1800.0) * 60.0 * (0.04 + 0.96 * f) * same_side;
	// ほこりの前方散乱：視線が太陽に近いほど強く光る（太陽から 30° ほど外れるとほぼ消える）
	float fwd = max(dot(-to_eye, L), 0.0);
	float glow = pow(fwd, 12.0) * 0.8 + pow(fwd, 80.0) * 1.2;
	glint_k = spec + dust_m * glow;
}

void light() {
	// 太陽（DirectionalLight）の色・強さ・影だけをここで掛ける
	if (LIGHT_IS_DIRECTIONAL) {
		SPECULAR_LIGHT += LIGHT_COLOR * ATTENUATION * glint_k;
	}
}
