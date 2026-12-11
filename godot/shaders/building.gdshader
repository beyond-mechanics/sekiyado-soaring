// 建物（OSM＋PLATEAU、scenery.gd）：色は今までどおり頂点色（屋根は航空写真から取った色）。
// そこへ写真素材（CC0）の「明るさのむら」と凹凸だけを足す：勾配屋根は瓦（流れの向きに合わせる）、壁はモルタル、陸屋根はモルタルを粗く。
// 窓（窓のテクスチャの暗い所）はガラスとして空を映す。
shader_type spatial;
render_mode diffuse_burley;

uniform sampler2D windows : source_color, filter_linear_mipmap, repeat_enable;
uniform float use_windows = 1.0;
uniform sampler2D roof_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roof_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D wall_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D wall_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float detail_on = 1.0;
uniform float roof_scale = 0.3;    // 1 / 瓦の模様の大きさ [1/m]（素材 1 枚 ≒ 3.3 m）
uniform float wall_scale = 0.4;

varying vec3 wpos;
varying vec3 wnrm;

vec3 ratio(sampler2D t, vec2 uv) {
	vec3 avg = textureLod(t, vec2(0.5), 12.0).rgb;
	vec3 r = texture(t, uv).rgb / (avg + 1e-3);
	return mix(vec3(dot(r, vec3(0.299, 0.587, 0.114))), r, 0.25);
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

void fragment() {
	vec3 base = COLOR.rgb;
	vec4 win = use_windows > 0.5 ? texture(windows, UV) : vec4(1.0);
	// 壁の色（窓のある住宅）は Electron 版の照明に合わせて暗くしてあるので、Godot では少し明るく（日本の郊外の明るいサイディング）
	vec3 c = base * win.rgb * (use_windows > 0.5 && abs(wnrm.y) < 0.5 ? 1.45 : 1.0);
	float dist = length(wpos - CAMERA_POSITION_WORLD);
	// 窓ガラスの映り込みは近く（〜200 m）だけ。遠くの小さな窓に低い太陽が鏡のように映ると、
	// 1〜数画素の白い点が地面のあちこちでポツポツ光って見える（夕方の Mac 版で報告）
	float glass = use_windows > 0.5 ? smoothstep(0.55, 0.35, dot(win.rgb, vec3(0.333))) * (1.0 - smoothstep(80.0, 200.0, dist)) : 0.0;
	float rough = 0.85;
	float k = detail_on * (1.0 - smoothstep(250.0, 900.0, dist));
	vec3 n = normalize(wnrm);
	vec3 pert = vec3(0.0);
	if (n.y > 0.25) {
		// 冬の航空写真の屋根の色は赤紫に寄っているので、その色みを抜く（瓦・スレート・鋼板の灰・紺・茶に）。
		// 勾配屋根も陸屋根も、遠くでも（ピンクの屋根が並んで見えないように）
		float purple = max(0.0, min(c.r, c.b) - c.g);
		c = mix(c, vec3(dot(c, vec3(0.299, 0.587, 0.114))), clamp(purple * 16.0, 0.0, 0.9));
	}
	if (k > 0.001) {
		if (n.y > 0.25 && n.y < 0.97) {
			// 勾配屋根：流れ（水下）の向き d に沿って v、棟と平行に u
			vec2 d = normalize(n.xz);
			vec2 side = vec2(-d.y, d.x);
			float run = dot(wpos.xz, d) / max(n.y, 0.3);
			vec2 uv = vec2(dot(wpos.xz, side), run) * roof_scale;
			c *= mix(vec3(1.0), ratio(roof_tex, uv), 0.8 * k);
			vec2 tn = texture(roof_n, uv).xy * 2.0 - 1.0;
			vec3 T = normalize(vec3(side.x, 0.0, side.y));
			vec3 B = normalize(cross(n, T));
			pert = (T * tn.x + B * tn.y) * 0.8 * k;
			rough = 0.6;
		} else if (n.y >= 0.97) {
			// 陸屋根：モルタルを大きめに（防水シートのむら）
			vec2 uv = wpos.xz * wall_scale * 0.35;
			c *= mix(vec3(1.0), ratio(wall_tex, uv), 0.7 * k);
		} else if (n.y > -0.5) {
			// 壁：水平の向き T に沿って u、高さで v
			vec3 T = normalize(vec3(-n.z, 0.0, n.x));
			vec2 uv = vec2(dot(wpos, T), wpos.y) * wall_scale;
			c *= mix(vec3(1.0), ratio(wall_tex, uv), 0.75 * k * (1.0 - glass));
			vec2 tn = texture(wall_n, uv).xy * 2.0 - 1.0;
			pert = (T * tn.x + vec3(0.0, 1.0, 0.0) * tn.y) * 0.6 * k * (1.0 - glass);
		}
	}
	ALBEDO = c;
	NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(pert, 0.0)).xyz);
	// 窓ガラス：つるつるにして空を映す
	ROUGHNESS = mix(rough, 0.18, glass);
	METALLIC = 0.0;
	SPECULAR = mix(0.3, 0.7, glass);
}
