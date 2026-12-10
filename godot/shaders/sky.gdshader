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
// 本当の太陽の向き（日没後は地平線の下）。DirectionalLight は地平線すれすれで止めてあるので、薄明の空はこちらで描く
uniform vec3 sun_true = vec3(0.0, 1.0, 0.0);
uniform float use_sun_true = 0.0;
// 夕焼け・薄明の作り込み（0 で従来の Preetham だけ）
uniform float sunset_detail = 1.0;
// 太陽のまわりの光の輪（にじみ）の強さ
uniform float aureole = 1.0;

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
	return ONE_OVER_FOURPI * ((1.0 - g2) / pow(max(1.0 - 2.0 * g * c + g2, 1e-6), 1.5));
}

// Preetham の空の色（sun_dir の太陽で）。cubemap=true なら太陽の円盤を入れない
vec3 preetham(vec3 dir, vec3 sun_dir, bool disc, out vec3 fex_out) {
	vec3 up = vec3(0.0, 1.0, 0.0);
	float sun_e = sun_intensity(dot(sun_dir, up));
	vec3 beta_r = TOTAL_RAYLEIGH * rayleigh;
	vec3 beta_m = total_mie(turbidity) * mie_coefficient;
	float zenith = acos(clamp(dot(up, dir), 0.0, 1.0));
	float inv = 1.0 / (cos(zenith) + 0.15 * pow(93.885 - degrees(zenith), -1.253));
	vec3 fex = exp(-(beta_r * RAYLEIGH_ZENITH_LENGTH * inv + beta_m * MIE_ZENITH_LENGTH * inv));
	fex_out = fex;
	float cos_t = dot(dir, sun_dir);
	float r_phase = THREE_OVER_SIXTEENPI * (1.0 + pow(clamp(cos_t * 0.5 + 0.5, 0.0, 1.0), 2.0));
	vec3 beta_theta = beta_r * r_phase + beta_m * hg_phase(cos_t, mie_directional_g);
	vec3 lin = pow(max(sun_e * (beta_theta / (beta_r + beta_m)) * (1.0 - fex), vec3(0.0)), vec3(1.5));
	lin *= mix(vec3(1.0), pow(max(sun_e * (beta_theta / (beta_r + beta_m)) * fex, vec3(0.0)), vec3(0.5)), clamp(pow(max(1.0 - dot(up, sun_dir), 0.0), 5.0), 0.0, 1.0));
	vec3 l0 = vec3(0.1) * fex;
	if (disc) {
		l0 += sun_e * 19000.0 * fex * smoothstep(SUN_ANGULAR_DIAMETER_COS, SUN_ANGULAR_DIAMETER_COS + 0.00002, cos_t) * 0.02;
	}
	vec3 c = (lin + l0) * 0.04 + vec3(0.0, 0.0003, 0.00075);
	return pow(max(c, vec3(0.0)), vec3(1.0 / 2.4));
}

void sky() {
	vec3 up = vec3(0.0, 1.0, 0.0);
	vec3 light_dir = LIGHT0_ENABLED ? normalize(LIGHT0_DIRECTION) : vec3(0.0, 1.0, 0.0);
	vec3 sun_dir = use_sun_true > 0.5 ? normalize(sun_true) : light_dir;
	vec3 dir = EYEDIR;
	float e = asin(clamp(sun_dir.y, -1.0, 1.0));   // 太陽高度 [rad]（負＝日没後）
	vec3 fex;
	vec3 c;
	if (sunset_detail < 0.5) {
		c = preetham(dir, sun_dir, !AT_CUBEMAP_PASS, fex) * brightness;
	} else {
		// 1) 空の地色：太陽が低すぎると Preetham は全体が茶色く濁るので、高度 6° 以上の太陽で計算した青空を地色にし、
		//    薄明が進むほど暗く・深い青へ（天頂は日没後もしばらく青い）
		vec3 sd_body = normalize(vec3(sun_dir.x, 0.0, sun_dir.z) * cos(max(e, 0.105)) + up * sin(max(e, 0.105)));
		vec3 fex_b;
		c = preetham(dir, sd_body, false, fex_b) * brightness;
		float day = smoothstep(-0.17, 0.10, e);
		float low = 1.0 - smoothstep(0.02, 0.45, e);       // 低い太陽（日没前後）
		float h = max(dir.y, 0.0);
		vec3 twilight_zenith = mix(vec3(0.008, 0.012, 0.035), vec3(0.06, 0.11, 0.26), smoothstep(-0.20, 0.0, e));
		c = mix(twilight_zenith * (0.6 + 0.4 * h), c, day);
		// 低い太陽ほど天頂を少し濃い青に（夕方の空は昼より青が深い）
		c *= mix(vec3(1.0), vec3(0.78, 0.86, 1.05), low * smoothstep(0.0, 0.5, h));
		// 2) 地平線の夕焼けの帯：太陽の方角ほど強く、太陽が沈むほど 黄→橙→赤→紫 と色が深くなり、帯は低く細く
		vec2 dh = normalize(dir.xz + vec2(1e-5));
		vec2 sh = normalize(sun_dir.xz + vec2(1e-5));
		// 0〜1 に収める：方角によっては丸め誤差でわずかに負（-6e-8 など）になり、pow(負, 2.2) が Mac（Metal）では NaN になって、
		// 空の光（環境光・霧の色）全体が黒くなっていた（太陽が西南西にある夕方だけ起きる）
		float az = clamp(dot(dh, sh) * 0.5 + 0.5, 0.0, 1.0);   // 1＝太陽の方角、0＝反対
		float glow_amt = smoothstep(-0.20, -0.02, e) * (1.0 - smoothstep(0.05, 0.50, e));
		vec3 col_hi = vec3(1.00, 0.78, 0.48);   // 太陽がまだ高め（黄金色）
		vec3 col_mid = vec3(1.00, 0.50, 0.20);  // 日没（橙）
		vec3 col_lo = vec3(0.80, 0.22, 0.12);   // 日没直後（赤）
		vec3 col_deep = vec3(0.32, 0.10, 0.22); // 薄明の終わり（紫がかった赤）
		vec3 gcol = e > 0.04 ? mix(col_mid, col_hi, smoothstep(0.04, 0.30, e))
			: (e > -0.06 ? mix(col_lo, col_mid, smoothstep(-0.06, 0.04, e)) : mix(col_deep, col_lo, smoothstep(-0.16, -0.06, e)));
		float band_k = mix(5.0, 14.0, smoothstep(0.25, -0.12, e));   // 沈むほど帯が細い
		float band = exp(-h * band_k);
		float side = pow(az, 2.2) * 0.85 + 0.15 * az;
		vec3 glow = gcol * band * side * glow_amt * 0.95;
		// 帯の上の淡い桃色〜すみれ色（太陽側の上空、橙と青の境目）
		float above = exp(-h * 2.6) * (1.0 - band) * pow(az, 1.5);
		glow += vec3(0.55, 0.38, 0.50) * above * glow_amt * 0.22 * smoothstep(0.25, -0.02, e);
		// 3) 反対側：地球の影（青灰色の帯）とその上のビーナスベルト（桃色）。日没前後の 6° ほどだけ
		float anti = pow(1.0 - az, 2.0);
		float belt_t = smoothstep(-0.12, -0.01, e) * (1.0 - smoothstep(0.02, 0.10, e));
		float shadow_top = 0.035 + 0.5 * max(-e, 0.0);    // 影の帯は沈むほど高く上がる
		float belt = smoothstep(shadow_top, shadow_top + 0.03, h) * (1.0 - smoothstep(shadow_top + 0.05, shadow_top + 0.22, h));
		float eshadow = 1.0 - smoothstep(shadow_top - 0.01, shadow_top + 0.02, h);
		c = mix(c, c * vec3(0.55, 0.62, 0.85) + vec3(0.02, 0.025, 0.05), eshadow * anti * belt_t * 0.8);
		glow += vec3(0.62, 0.40, 0.46) * belt * anti * belt_t * 0.35;
		c += glow * sunset_detail;
		// 4) 太陽と光の輪：大気を通る道のりで赤くなる（fex は太陽の方向の透過率）
		vec3 fex_s;
		vec3 tmp = preetham(normalize(vec3(sun_dir.x, max(sun_dir.y, 0.0), sun_dir.z)), sun_dir, false, fex_s);
		vec3 sun_col = normalize(fex_s + vec3(1e-4)) * 1.732;
		float cos_t = dot(dir, sun_dir);
		float above_h = smoothstep(-0.004, 0.004, dir.y);   // 地平線で円盤を切る
		float vis = smoothstep(-0.06, 0.0, e);
		float halo = pow(max(cos_t, 0.0), 6000.0) * mix(1.2, 0.5, smoothstep(0.1, 0.6, e)) + pow(max(cos_t, 0.0), 400.0) * 0.25 + pow(max(cos_t, 0.0), 30.0) * 0.10 + pow(max(cos_t, 0.0), 6.0) * 0.08 * low;
		c += sun_col * halo * aureole * vis * above_h * mix(0.6, 1.0, day);
		if (!AT_CUBEMAP_PASS) {
			// 円盤（見かけは実物の約 1.6 倍：画面の小ささを補う）。周辺減光（縁ほど暗く赤い）
			float d = (1.0 - cos_t) / (1.0 - SUN_ANGULAR_DIAMETER_COS * 0.99999);
			float r = sqrt(max(d, 0.0)) / 1.3;
			float disc = 1.0 - smoothstep(0.92, 1.0, r);
			float limb = 0.55 + 0.45 * sqrt(max(1.0 - r * r, 0.0));
			float intensity = mix(6.0, 30.0, smoothstep(0.0, 0.3, e));
			c += sun_col * mix(vec3(1.0, 0.75, 0.6), vec3(1.0), limb) * limb * disc * intensity * above_h * vis;
		}
	}
	// 地平線より下は地面の色（遠くの霞に溶かす）
	float below = smoothstep(0.0, -0.08, dir.y);
	c = mix(c, mix(c, ground_color * brightness, 0.6), below);
	// 念のため：計算不能値（NaN・無限大）は空の環境光・霧の色を通じて画面全体を黒くするので、出さない
	if (any(isnan(c)) || any(isinf(c))) {
		c = vec3(0.1, 0.12, 0.16);
	}
	COLOR = clamp(c, vec3(0.0), vec3(64.0));
}
