// 8 km 四方の外に自動で並べる家（auto_scenery.gd）。壁の色はインスタンスの色、屋根の色は INSTANCE_CUSTOM（航空写真から取った色）。
// 屋根の頂点は UV.y = 1。近くでは写真素材（瓦・モルタル、data/near）の明るさのむらを少し足す。
shader_type spatial;
render_mode diffuse_burley, cull_disabled;

uniform sampler2D roof_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D wall_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float detail_on = 0.0;

varying vec3 roof_col;
varying float roof;
varying vec3 wpos;
varying vec3 wnrm;

void vertex() {
	roof_col = INSTANCE_CUSTOM.rgb;
	roof = UV.y;
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

vec3 ratio(sampler2D t, vec2 uv) {
	vec3 avg = textureLod(t, vec2(0.5), 12.0).rgb;
	float r = dot(texture(t, uv).rgb / (avg + 1e-3), vec3(0.333));
	return vec3(mix(1.0, r, 0.6));
}

void fragment() {
	vec3 c = mix(COLOR.rgb, roof_col, roof);
	float d = length(wpos - CAMERA_POSITION_WORLD);
	float k = detail_on * (1.0 - smoothstep(300.0, 900.0, d));
	if (k > 0.0) {
		vec3 n = normalize(wnrm);
		vec2 uv = abs(n.x) > abs(n.z) ? wpos.zy : wpos.xy;
		if (roof > 0.5) uv = wpos.xz;
		c *= mix(vec3(1.0), roof > 0.5 ? ratio(roof_tex, uv * 0.3) : ratio(wall_tex, uv * 0.4), k);
	}
	// 軒下・壁の下ほど少し暗く（遠くからでも立体に見えるように）
	c *= roof > 0.5 ? 1.0 : mix(0.78, 1.0, clamp(UV.x, 0.0, 1.0));
	ALBEDO = c;
	ROUGHNESS = 0.85;
}
