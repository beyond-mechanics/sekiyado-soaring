// 夕方・薄明の街の灯り（街灯・家や店の明かり）。土地被覆が市街地（ESA WorldCover の 50）の所に、
// 約 30 m ごとの点として灯す。遠くでは点が 1 画素より小さくなるので、ぼんやりした明るさへなめらかに置き換える。
// 使う側は city_night（0 昼 〜 1 夜）と city_gain を渡し、EMISSION に足す（ground.gdshader・far.gdshader）。
uniform float city_night = 0.0;
uniform float city_gain = 1.0;

float cl_hash(vec2 p) {
	return fract(sin(dot(p, vec2(269.5, 183.3))) * 43758.5453);
}

float cl_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(cl_hash(i), cl_hash(i + vec2(1, 0)), f.x), mix(cl_hash(i + vec2(0, 1)), cl_hash(i + vec2(1, 1)), f.x), f.y);
}

// 土地被覆の 1 マスが市街地か（t：分類の画像、i：マス）
float cl_built_at(sampler2D t, ivec2 i) {
	ivec2 mx = textureSize(t, 0) - 1;
	return float(int(round(texelFetch(t, clamp(i, ivec2(0), mx), 0).r * 255.0)) == 50);
}

// 市街地の割合（隣り合う 4 マスをなめらかに）
float cl_built(sampler2D t, vec2 uv) {
	vec2 f = uv * vec2(textureSize(t, 0)) - 0.5;
	ivec2 i = ivec2(floor(f));
	vec2 w = smoothstep(0.0, 1.0, fract(f));
	return mix(mix(cl_built_at(t, i), cl_built_at(t, i + ivec2(1, 0)), w.x), mix(cl_built_at(t, i + ivec2(0, 1)), cl_built_at(t, i + ivec2(1, 1)), w.x), w.y);
}

// 位置 p [m]（世界の x, z）の灯りの色。built：市街地の割合（0〜1）
vec3 city_lights(vec2 p, float built) {
	if (city_night < 0.002 || built < 0.02) {
		return vec3(0.0);
	}
	const float CELL = 30.0;
	vec2 g = p / CELL;
	float fw = max(length(dFdx(g)), length(dFdy(g)));
	// 街の濃淡（駅前・幹線道路沿いは明るく、住宅地は暗め）
	float dens = built * (0.35 + 0.9 * cl_noise(p / 520.0) * cl_noise(p / 1700.0 + 7.3));
	// 平均の明るさ（点が見分けられない遠くで使う）
	vec3 avg_col = vec3(1.0, 0.80, 0.55);
	float avg = 0.030 * dens;
	vec3 sum = vec3(0.0);
	if (fw < 1.2) {
		// 点の半径は画素より小さくならないようにし、その分だけ暗くする（明るさの合計は同じ）
		float r = max(0.07, fw * 0.6);
		float e = (0.07 * 0.07) / (r * r);
		vec2 c0 = floor(g);
		for (int j = -1; j <= 1; j++) {
			for (int i = -1; i <= 1; i++) {
				vec2 c = c0 + vec2(float(i), float(j));
				float h = cl_hash(c);
				if (h > dens * 1.6) {
					continue;
				}
				vec2 q = c + vec2(cl_hash(c + 3.1), cl_hash(c + 7.7));
				vec2 d = g - q;
				float h2 = cl_hash(c + 11.3);
				// 白い LED の街灯、電球色の窓・店、橙のナトリウム灯
				vec3 col = h2 < 0.45 ? vec3(0.92, 0.96, 1.0) : (h2 < 0.85 ? vec3(1.0, 0.78, 0.50) : vec3(1.0, 0.55, 0.22));
				sum += col * exp(-dot(d, d) / (r * r)) * e * (0.6 + 0.8 * cl_hash(c + 5.9));
			}
		}
	}
	float far = smoothstep(0.5, 1.2, fw);
	return mix(sum * 1.3, avg_col * avg * 6.5, far) * city_night * city_gain;
}
