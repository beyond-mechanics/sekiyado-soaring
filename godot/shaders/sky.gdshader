// 大気散乱の空（Preetham モデル）。Electron 版が使う three.js の Sky（examples/jsm/objects/Sky.js）と同じ式。
// Godot の PhysicalSkyMaterial は明るさが物理単位前提で、この SIM の露出だと灰色・夕方は真っ暗になったため、自前で持つ。
// 太陽の向きは DirectionalLight（LIGHT0）から取る。
shader_type sky;
render_mode use_debanding;

uniform float turbidity = 4.0;
uniform float rayleigh = 2.0;
uniform float mie_coefficient = 0.004;
uniform float mie_directional_g = 0.82;
uniform float brightness = 0.42;   // Electron 版の露出（0.42〜0.54）とこちらの露出（0.8〜0.88）の差を埋める
uniform vec3 ground_color = vec3(0.30, 0.31, 0.29);

const vec3 TOTAL_RAYLEIGH = vec3(5.804542996261093E-6, 1.3562911419845635E-5, 3.0265902468824876E-5);
const vec3 MIE_CONST = vec3(1.8399918514433978E14, 2.7798023919660528E14, 4.0790479543861094E14);
const float CUTOFF_ANGLE = 1.6110731556870734;
const float STEEPNESS = 1.5;
const float EE = 1000.0;
const float RAYLEIGH_ZENITH_LENGTH = 8.4E3;
const float MIE_ZENITH_LENGTH = 1.25E3;
const float SUN_ANGULAR_DIAMETER_COS = 0.99995667694644844;
const float THREE_OVER_SIXTEENPI = 0.05968310365946075;
const float ONE_OVER_FOURPI = 0.07957747154594767;

float sun_intensity(float zenith_cos) {
	zenith_cos = clamp(zenith_cos, -1.0, 1.0);
	return EE * max(0.0, 1.0 - exp(-((CUTOFF_ANGLE - acos(zenith_cos)) / STEEPNESS)));
}

vec3 total_mie(float T) {
	float c = (0.2 * T) * 10E-18;
	return 0.434 * c * MIE_CONST;
}

float hg_phase(float c, float g) {
	float g2 = g * g;
	return ONE_OVER_FOURPI * ((1.0 - g2) / pow(1.0 - 2.0 * g * c + g2, 1.5));
}

void sky() {
	vec3 up = vec3(0.0, 1.0, 0.0);
	vec3 sun_dir = LIGHT0_ENABLED ? normalize(LIGHT0_DIRECTION) : vec3(0.0, 1.0, 0.0);
	float sun_e = sun_intensity(dot(sun_dir, up));
	vec3 beta_r = TOTAL_RAYLEIGH * rayleigh;
	vec3 beta_m = total_mie(turbidity) * mie_coefficient;
	vec3 dir = EYEDIR;
	float zenith = acos(max(0.0, dot(up, dir)));
	float inv = 1.0 / (cos(zenith) + 0.15 * pow(93.885 - degrees(zenith), -1.253));
	vec3 fex = exp(-(beta_r * RAYLEIGH_ZENITH_LENGTH * inv + beta_m * MIE_ZENITH_LENGTH * inv));
	float cos_t = dot(dir, sun_dir);
	float r_phase = THREE_OVER_SIXTEENPI * (1.0 + pow(cos_t * 0.5 + 0.5, 2.0));
	vec3 beta_theta = beta_r * r_phase + beta_m * hg_phase(cos_t, mie_directional_g);
	vec3 lin = pow(sun_e * (beta_theta / (beta_r + beta_m)) * (1.0 - fex), vec3(1.5));
	lin *= mix(vec3(1.0), pow(sun_e * (beta_theta / (beta_r + beta_m)) * fex, vec3(0.5)), clamp(pow(1.0 - dot(up, sun_dir), 5.0), 0.0, 1.0));
	vec3 l0 = vec3(0.1) * fex;
	if (AT_CUBEMAP_PASS) {
		// 環境光（反射・間接光）には太陽の円盤を入れない（白飛びの元になる）
	} else {
		l0 += sun_e * 19000.0 * fex * smoothstep(SUN_ANGULAR_DIAMETER_COS, SUN_ANGULAR_DIAMETER_COS + 0.00002, cos_t) * 0.02;
	}
	vec3 c = (lin + l0) * 0.04 + vec3(0.0, 0.0003, 0.00075);
	c = pow(c, vec3(1.0 / 2.4));   // three.js の Sky と同じ（太陽が普通の高さのとき）
	// 地平線より下は地面の色（遠くの霞に溶かす）
	float below = smoothstep(0.0, -0.08, dir.y);
	c = mix(c, mix(c, ground_color, 0.6), below);
	COLOR = c * brightness;
}
