// 積雲の綿のかたまり（カメラを向く板）。太陽側が明るく、下側と奥は灰色がかる。逆光では縁が光る。
// INSTANCE_CUSTOM：x, y＝大きさ [m]、z＝板の回転、w＝かたまりの中での高さ（0＝雲底、1＝頂上）
shader_type spatial;
render_mode unshaded, depth_draw_never, cull_disabled, fog_disabled;

uniform sampler2D puff : filter_linear_mipmap;
uniform vec3 sun_dir = vec3(0.0, 1.0, 0.0);
uniform float bright = 1.0;   // 描画方式による明るさの差の補正
uniform vec3 sun_tint = vec3(1.0);   // 太陽光の色×強さ（夕方は暖色で暗く。main.gd の _set_sun から）
uniform vec3 haze = vec3(0.72, 0.79, 0.87);   // 霞の色
uniform float lobe = 0.75;   // こぶの陰の強さ（0 で雲全体の陰だけ）
uniform float core_dark = 1.0;
uniform float hi_gain = 1.45;   // 日なたの白さ（1 で従来）   // 逆光で芯を暗くする度合い（0 で従来どおり、比較用）

varying float hr;
varying vec3 to_cam;
varying vec3 center;
varying float py;   // 板の中心からの高さ [m]（画素ごとの高さで陰を付け、板ごとの段差をなくす）
varying float psz;
varying vec3 wpix;     // 板の上の画素の位置
varying vec4 cloud;    // 雲全体の中心（世界座標）と半径
varying float cbase;   // 雲底の高さ [m]
varying float prot;    // 板の回転（こぶの向きを世界の向きに戻す）
varying vec3 cright;
varying vec3 cup;

void vertex() {
	vec2 sz = INSTANCE_CUSTOM.xy;
	float rot = INSTANCE_CUSTOM.z;
	hr = INSTANCE_CUSTOM.w;
	vec2 v = VERTEX.xy * sz;
	v = vec2(v.x * cos(rot) - v.y * sin(rot), v.x * sin(rot) + v.y * cos(rot));
	center = MODEL_MATRIX[3].xyz;
	vec3 right = INV_VIEW_MATRIX[0].xyz, up = INV_VIEW_MATRIX[1].xyz;
	prot = rot;
	cright = right;
	cup = up;
	vec3 world = center + right * v.x + up * v.y;
	py = world.y - center.y;
	psz = sz.y;
	wpix = world;
	cloud = vec4(center + COLOR.xyz, max(COLOR.w, 1.0));
	cbase = cloud.y;
	cloud.y += cloud.w * 0.45;   // 陰の基準は雲底より少し上（雲の塊の中心）
	to_cam = normalize(CAMERA_POSITION_WORLD - center);
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(world, 1.0);
}

void fragment() {
	vec4 t = texture(puff, UV);
	if (t.a < 0.01) { discard; }
	float sunUp = clamp(sun_dir.y, 0.05, 1.0);
	// 雲全体を 1 つの塊とみなした法線：画素（綿の球の表面まで手前に出す）と雲の中心を結ぶ向き。
	// 綿ひとつひとつに陰を付けると水玉模様になるので、雲全体で日の当たる側・影の側を分ける
	vec2 q = UV * 2.0 - 1.0;
	float bulge = sqrt(max(0.0, 1.0 - min(dot(q, q), 1.0)));
	vec3 ps = wpix + to_cam * (bulge - 0.5) * psz * 0.15;
	vec3 d = (ps - cloud.xyz) / cloud.w;
	d.y *= 1.5;   // 雲底は平ら、上は丸く
	vec3 n = normalize(d + vec3(0.0, 0.15, 0.0));
	// こぶ（カリフラワー）の表面の向き：絵の G・B（板の上の向き）を板の回転で戻し、カメラ向きの成分を足して世界の向きに。
	// 雲全体の向きに足すので、日の当たる側では各こぶの上側が明るく、こぶの付け根に陰ができる
	vec2 lq = t.gb * 2.0 - 1.0;
	lq.y = -lq.y;   // 絵の y は下向き、板の y は上向き
	lq = vec2(lq.x * cos(prot) - lq.y * sin(prot), lq.x * sin(prot) + lq.y * cos(prot));
	float lz = sqrt(max(0.0, 1.0 - dot(lq, lq)));
	vec3 nl = normalize(cright * lq.x + cup * lq.y + to_cam * lz);
	n = normalize(n + nl * lobe);
	float ndl = dot(n, sun_dir);
	float wrap = clamp(ndl * 0.5 + 0.55, 0.0, 1.0);
	// 高さ：板ごとの高さに画素の高さを足す（下ほど影になる雲底）
	float h = clamp(hr + py / (psz * 3.0), 0.0, 1.0);
	// 逆光の度合い（太陽の方を向いて見ているほど 1）
	float back = pow(max(0.0, dot(-to_cam, sun_dir)), 4.0);
	// 雲底の灰色。逆光では芯の暗さ（下で）が効くので、雲底はそれ以上暗くしない
	float base_shade = mix(mix(0.66, 0.82, back), 1.0, smoothstep(0.0, 0.5, h));
	// 日の当たる面は空より明るい白（ACES のトーンマップで灰色に沈まないよう 1 より明るく。hi_gain は描画方式の差の補正）
	vec3 lit_col = vec3(1.0, 0.99, 0.97) * (0.55 + 0.45 * wrap) * mix(1.0, hi_gain, smoothstep(0.35, 0.9, wrap));
	vec3 shade_col = vec3(0.66, 0.72, 0.84);   // 空の青を映した影
	vec3 col = mix(shade_col, lit_col, wrap) * base_shade * (0.78 + 0.22 * t.r);
	col *= (0.78 + 0.22 * sunUp);
	// 逆光：厚い芯は太陽をさえぎって灰色に沈み、薄い縁だけが太陽の色で輝く（シルバーライニング）。
	// 芯が空より暗いことで、雲のすき間から光芒（sun_rays）が筋になって出る
	vec3 dl = (wpix - cloud.xyz) / cloud.w;
	float edge = length(dl - dot(dl, to_cam) * to_cam);   // 雲全体の輪郭からの近さ（1 で縁）
	float rim = smoothstep(0.55, 1.15, edge);
	float thin = rim * (1.0 - t.a * 0.5);   // 綿の薄いところほど光を通す
	col *= mix(1.0, mix(0.72, 1.0, rim), back * core_dark);
	col = mix(col, max(col, vec3(0.86, 0.84, 0.82)), back * 0.6 * mix(rim, 1.0, 1.0 - core_dark));
	col += vec3(1.0, 0.93, 0.80) * back * (rim * 0.8 + thin * 0.4);
	col *= sun_tint;
	col = mix(col, haze * 1.05, 0.12);
	// 遠くの雲は空の色に溶ける
	float dist = length(CAMERA_POSITION_WORLD - center);
	col = mix(col, haze, smoothstep(3000.0, 40000.0, dist) * 0.75);
	ALBEDO = col * bright;
	// 雲底は平ら：雲底より下の部分は消す（横から見ると底がまっすぐ）
	float flat_base = smoothstep(cbase - 12.0, cbase + 30.0, wpix.y);
	ALPHA = t.a * 0.92 * flat_base;
}
