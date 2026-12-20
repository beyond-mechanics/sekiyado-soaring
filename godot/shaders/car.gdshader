// 道路を走る車（road_traffic.gd）。塗装の色は車ごと（INSTANCE_CUSTOM）、窓・タイヤ・荷台は頂点色のまま。
// 頂点色の a：1 塗装・0.75 そのまま・0.5 前照灯・0.25 尾灯。夕方は灯火が光る。
shader_type spatial;
render_mode diffuse_burley;

uniform float night = 0.0;
uniform float gain = 1.0;

varying vec3 body;

void vertex() {
	body = INSTANCE_CUSTOM.rgb;
}

void fragment() {
	float f = COLOR.a;
	bool paint = f > 0.9;
	ALBEDO = paint ? body : COLOR.rgb;
	ROUGHNESS = paint ? 0.35 : (f > 0.6 && COLOR.r < 0.1 ? 0.25 : 0.7);
	METALLIC = paint ? 0.25 : 0.0;
	SPECULAR = 0.5;
	if (f < 0.6 && f > 0.4) {
		EMISSION = vec3(1.0, 0.95, 0.80) * (0.15 + 4.0 * night) * gain;
	} else if (f < 0.4) {
		EMISSION = vec3(1.0, 0.06, 0.04) * (0.10 + 2.0 * night) * gain;
	}
}
