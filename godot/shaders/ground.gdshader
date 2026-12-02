// 地面：航空写真に、近くだけ草地のざらつきを足す。
shader_type spatial;
render_mode diffuse_burley, specular_disabled;

uniform sampler2D photo : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D grain : filter_linear_mipmap, repeat_enable;
uniform float grain_scale = 0.03;      // 1 / 模様の大きさ [1/m]
uniform float grain_strength = 0.07;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 c = texture(photo, UV).rgb;
	float dist = length(world_pos - CAMERA_POSITION_WORLD);
	float fade = 1.0 - smoothstep(60.0, 500.0, dist);
	float g = texture(grain, world_pos.xz * grain_scale).r * 0.6 + texture(grain, world_pos.xz * grain_scale * 4.1).r * 0.4;
	c *= 1.0 + (g - 0.5) * 2.0 * grain_strength * fade;
	ALBEDO = c;
	ROUGHNESS = 0.95;
}
