// 航空障害灯（city_skyline.gd）。高さ 60 m 以上の建物の屋上の角に赤い灯、150 m 以上は中間の高さにも付き、明滅する。
// 塔（スカイツリーなど）は白い閃光。昼はほとんど見えず、夕方から目立つ。
//   VERTEX ＝ 灯の位置（4 頂点とも同じ）、UV ＝ 四隅（−1〜1）、COLOR.r ＝ 種類（0 赤の不動光・0.5 赤の明滅・1 白の閃光）、COLOR.g ＝ 位相
// いつもカメラを向く板で、遠くでも 1 画素より小さくならないよう距離に応じて大きくする。
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform float night = 0.0;
uniform float fog_density = 0.00003;
uniform float gain = 1.0;

varying float dist;
varying float kind;
varying float phase;

void vertex() {
	vec4 c = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	dist = length(c.xyz);
	kind = COLOR.r;
	phase = COLOR.g;
	float size = max(1.2, dist * (0.0011 + 0.0009 * night));
	c.xy += UV * size;
	POSITION = PROJECTION_MATRIX * c;
}

void fragment() {
	float r = length(UV);
	float a = exp(-r * r * 4.5) * (1.0 - smoothstep(0.85, 1.0, r));
	vec3 col = vec3(1.0, 0.10, 0.06);
	float on = 1.0;
	if (kind > 0.75) {
		// 白の閃光：1.5 秒ごとに短く光る
		col = vec3(1.0, 0.97, 0.92);
		on = pow(max(0.0, sin(TIME * 4.19 + phase * 6.28)), 24.0) * 2.2;
	} else if (kind > 0.25) {
		// 赤の明滅：約 1.6 秒の周期でゆっくり
		on = 0.15 + 0.85 * smoothstep(-0.2, 0.6, sin(TIME * 3.9 + phase * 6.28));
	}
	// 昼は弱く（白の閃光だけは昼も見える）、暗くなるほど強く。霞の向こうでは弱まる
	float day = kind > 0.75 ? 0.55 : 0.10;
	// 遠くの灯は霞に埋もれる（地平線が赤い帯にならないように）
	float k = mix(day, 1.3, night) * exp(-dist * fog_density * 3.0) * (1.0 - smoothstep(12000.0, 40000.0, dist) * 0.8) * gain;
	ALBEDO = col * a * on * k;
	ALPHA = 1.0;
}
