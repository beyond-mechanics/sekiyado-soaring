// 街並み（city_skyline.gd：都心・大宮などの中高層の建物）。壁の模様はテクスチャを使わず式で描く。
//   UV  ＝ 壁：x 壁に沿った長さ [m]、y 建物の足元からの高さ [m]／屋根：建物の中の位置 [m]
//   UV2 ＝ x 建物ごとの乱数（0〜1）、y 壁の種類
//          0 事務所（柱と梁の間に窓）  1 ガラス張り（カーテンウォール）  2 集合住宅（バルコニーの帯）
//          3 横連窓（学校・病院・古い事務所）  4 窓なし（倉庫・機械室・塔屋）  8 屋上のヘリポート（UV は −1〜1）
// 遠くでは窓 1 枚が 1 画素より小さくなるので、模様を平均の色へなめらかに置き換える（ちらつき・縞の防止）。
// 夕方（night > 0）は窓に明かりが入る。
shader_type spatial;
render_mode diffuse_burley;

uniform float night = 0.0;           // 0 昼 〜 1 暗い（窓の明かりの入り具合）
uniform float lit_gain = 1.0;        // 窓の明かりの強さ（露出に合わせてスクリプトが決める）
// ガラスに映る空（描画方式によらず同じに見えるよう、環境マップではなく式で映す）
uniform vec3 sky_top = vec3(0.07, 0.20, 0.52);
uniform vec3 sky_horizon = vec3(0.70, 0.77, 0.85);
uniform float fill = 0.30;
uniform vec3 ground_ref = vec3(0.20, 0.21, 0.22);   // 下向きの反射に映る街の色

varying vec3 wpos;
varying vec3 wnrm;

float hash11(float n) {
	return fract(sin(n * 127.1) * 43758.5453);
}

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1, 0)), f.x), mix(hash21(i + vec2(0, 1)), hash21(i + vec2(1, 1)), f.x), f.y);
}

// 区間 [a, b] の中で 1（幅 w でぼかす）
float band(float x, float a, float b, float w) {
	return smoothstep(a - w, a + w, x) * (1.0 - smoothstep(b - w, b + w, x));
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

void fragment() {
	vec3 base = COLOR.rgb;
	float bh = UV2.x;
	int style = int(UV2.y + 0.5);
	float h1 = hash11(bh * 91.7 + 3.1);
	float h2 = hash11(bh * 47.3 + 7.7);
	float h3 = hash11(bh * 13.9 + 1.3);
	vec3 col = base;
	float rough = 0.82;
	float metal = 0.0;
	float spec = 0.35;
	vec3 emit = vec3(0.0);

	if (style == 8) {
		// ヘリポート：緑がかった灰色の床に白い円と H（緊急離着陸場）。R の印の建物もあるが H にそろえる
		vec2 q = UV;
		float r = length(q);
		float w = fwidth(r) * 1.2;
		float ring = band(r, 0.80, 0.90, w);
		float hbar = max(max(band(q.x, -0.42, -0.26, w), band(q.x, 0.26, 0.42, w)) * band(q.y, -0.5, 0.5, w), band(q.x, -0.42, 0.42, w) * band(q.y, -0.08, 0.08, w));
		vec3 floor_c = mix(vec3(0.20, 0.25, 0.22), vec3(0.24, 0.24, 0.25), h1);
		vec3 mark = h2 < 0.25 ? vec3(0.85, 0.70, 0.12) : vec3(0.82);
		col = mix(floor_c, mark, max(ring, hbar));
	} else if (wnrm.y > 0.5) {
		// 屋根：防水シート・コンクリートのむらと、設備の周りの汚れ
		float n = vnoise(wpos.xz * 0.11) * 0.6 + vnoise(wpos.xz * 0.9) * 0.4;
		col = base * (0.86 + 0.28 * n);
	} else if (style <= 3) {
		// ---- 壁 ----
		float fh;      // 階高 [m]
		float bw;      // 柱の間隔（窓 1 つ分の幅）[m]
		float avg;     // 窓ガラスの割合（遠くでの平均）
		if (style == 0) { fh = 3.7 + 0.6 * h1; bw = 1.7 + 2.2 * h2; avg = 0.38; }
		else if (style == 1) { fh = 3.9 + 0.4 * h1; bw = 1.4 + 0.5 * h2; avg = 0.74; }
		else if (style == 2) { fh = 2.95 + 0.15 * h1; bw = 5.6 + 2.4 * h2; avg = 0.30; }
		else { fh = 3.6 + 0.5 * h1; bw = 6.0 + 3.0 * h2; avg = 0.36; }
		vec2 cell = vec2(UV.x / bw, UV.y / fh);
		vec2 id = floor(cell);
		vec2 f = fract(cell);
		vec2 fw = fwidth(cell);
		float lod = smoothstep(0.16, 0.50, max(fw.x, fw.y));   // 1 で模様なし（平均）
		vec2 e = min(fw * 0.75, vec2(0.35));
		// 窓ごとの違い（ブラインド・映り込みの揺れ）は、窓が数画素より小さくなると砂嵐に見えるので早めに消す
		float vary = 1.0 - smoothstep(0.06, 0.22, max(fw.x, fw.y));
		float glass;
		vec3 wall = base;
		if (style == 0) {
			glass = band(f.x, 0.13, 0.87, e.x) * band(f.y, 0.30, 0.80, e.y);
			wall *= 1.0 - 0.10 * (1.0 - smoothstep(0.0, 0.07 + e.y, f.y));        // 床の位置の目地
		} else if (style == 1) {
			glass = smoothstep(0.035 - e.x, 0.035 + e.x, f.x) * smoothstep(0.03 - e.y, 0.03 + e.y, f.y);   // 方立と無目
			wall = base * 0.55;
		} else if (style == 2) {
			// 集合住宅：下 4 割がバルコニーの手すり壁、その上は奥まった掃き出し窓。住戸の境の壁
			float recess = smoothstep(0.40 - e.y, 0.40 + e.y, f.y) * (1.0 - smoothstep(0.94 - e.y, 0.94 + e.y, f.y));
			float pier = band(f.x, 0.04, 0.96, e.x);
			glass = recess * pier * band(fract(f.x * 2.0), 0.14, 0.86, e.x * 2.0);
			wall = mix(base, base * 0.55, recess * pier);                          // 奥まった所は影
			wall *= 1.0 - 0.08 * band(f.y, 0.36, 0.40, e.y);
		} else {
			glass = band(f.y, 0.34, 0.76, e.y) * band(fract(f.x * 4.0), 0.03, 0.97, e.x * 4.0);
		}
		// 1 階（店・玄関）：大きなガラスと庇
		float street = 1.0 - smoothstep(4.2, 4.6, UV.y);
		if (style != 2) {
			glass = mix(glass, band(f.x, 0.06, 0.94, e.x) * band(UV.y, 0.6, 3.6, 0.1), street);
		}
		glass = mix(glass, avg, lod);
		// 窓ごとの違い：ブラインド・カーテン（明るい灰）と、明かり
		float wh = hash21(id * vec2(1.0, 7.31) + bh * 173.0);
		float blind = (style == 1 ? 0.10 : 0.45) * step(style == 1 ? 0.90 : 0.84, wh) * vary;
		vec3 tint = style == 1 ? base * 0.42 : mix(vec3(0.045, 0.06, 0.075), vec3(0.06, 0.07, 0.065), h3);
		vec3 gcol = mix(tint, wall * 0.8 + 0.06, blind);
		// 壁のむら（雨だれ・タイルの色むら）
		wall *= 0.93 + 0.14 * vnoise(vec2(UV.x * 0.35, UV.y * 0.08) + bh * 31.0);
		col = mix(wall, gcol, glass);
		float g = glass * (1.0 - blind);
		rough = mix(0.82, 0.12, g);
		spec = mix(0.35, 0.6, g);
		// 空の映り込み：ガラス張りは反射の強い膜、ふつうの窓は斜めから見たときだけ強く映る
		vec3 nw = normalize(wnrm);
		vec3 vw = normalize(CAMERA_POSITION_WORLD - wpos);
		float ndv = clamp(dot(nw, vw), 0.0, 1.0);
		float fres = (style == 1 ? 0.34 : 0.10) + (style == 1 ? 0.66 : 0.90) * pow(1.0 - ndv, style == 1 ? 3.0 : 5.0);
		vec3 rv = reflect(-vw, nw);
		// 窓ごとにガラスがわずかに傾いているので、映る空の高さが少しずつ違う（一枚の鏡に見えないように）
		rv.y += (wh - 0.5) * 0.05 * vary;
		vec3 skyc = mix(sky_horizon, sky_top, pow(clamp(rv.y, 0.0, 1.0), 0.55));
		vec3 env = mix(ground_ref, skyc, smoothstep(-0.7, 0.05, rv.y));
		col *= 1.0 - fres * g;
		emit += env * fres * g * (style == 1 ? mix(vec3(1.0), base * 2.2, 0.35) : vec3(1.0));
		if (night > 0.001) {
			// 明かりの入っている窓：事務所は白っぽい蛍光灯、集合住宅は電球色がまばらに
			float frac = night * (style == 2 ? 0.42 : (style == 1 ? 0.5 : 0.55)) * (0.6 + 0.8 * h2);
			// 明かりは部屋（窓 3 つ分）ごとにまとまって点く。1 枚ごとの違いは近くだけ
			float lh_room = hash21(floor(id / vec2(style == 2 ? 1.0 : 3.0, 1.0)) * vec2(3.17, 1.0) + bh * 57.0);
			float lh = mix(lh_room, hash21(id * vec2(3.17, 1.0) + bh * 57.0), 0.35 * vary);
			// 事務所は階ごとにまとまって点く
			float floor_on = style == 2 ? 1.0 : step(hash11(id.y * 0.37 + bh * 11.0), 0.55 + 0.45 * night);
			float lit = mix(step(lh, frac) * floor_on, frac * 0.8, lod);
			vec3 warm = mix(vec3(1.0, 0.74, 0.44), vec3(1.0, 0.86, 0.62), hash11(lh * 9.1));
			vec3 cool = mix(vec3(0.92, 0.95, 0.90), vec3(1.0, 0.93, 0.78), hash11(lh * 5.3));
			vec3 lc = style == 2 ? warm : cool;
			emit += lc * glass * lit * lit_gain * (0.7 + 0.6 * hash11(lh * 3.3));
		}
	} else {
		// 窓なし：打ち放し・金属板の目地
		float seam = 1.0 - 0.06 * band(fract(UV.x / 3.0), 0.0, 0.03, fwidth(UV.x / 3.0)) * (1.0 - smoothstep(0.2, 0.6, fwidth(UV.x / 3.0)));
		col = base * seam * (0.93 + 0.14 * vnoise(vec2(UV.x * 0.3, UV.y * 0.1) + bh * 31.0));
	}
	// 日陰の壁が真っ黒に沈まないよう、空と周りの街からの照り返しを少し足す（ヘリポート・屋根も）
	emit += col * sky_horizon * fill;
	ALBEDO = col;
	ROUGHNESS = rough;
	METALLIC = metal;
	SPECULAR = spec;
	EMISSION = emit;
}
