// 草の葉（grass_field.gd）：地面の近くだけに生やす立体の草の株。
// 色は株の根元の航空写真（地面と同じ色）から取り、芝の写真素材で株ごとの色むらを足す。
// 舗装・土・水の上や、写真が緑でない所では株を縮めて消す（地面のシェーダーと同じ判定）。
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_disabled;

uniform sampler2D photo_d : source_color, filter_linear_mipmap, repeat_disable;   // 滑走路周辺の写真
uniform sampler2D photo_w : source_color, filter_linear_mipmap, repeat_disable;   // 8 km 四方の写真
uniform vec4 rect_d = vec4(0.0, 0.0, 1.0, 1.0);   // xmin, zmin, 1/幅, 1/奥行き
uniform vec4 rect_w = vec4(0.0, 0.0, 1.0, 1.0);
uniform vec3 photo_lo = vec3(0.0);
uniform vec3 photo_hi = vec3(1.0);
uniform vec3 photo_grade = vec3(1.08, 1.0, 1.0);
uniform sampler2D mask : filter_linear, repeat_disable;         // R＝舗装、G＝土、B＝芝
uniform vec4 mask_rect = vec4(0.0, 0.0, 1.0, 1.0);
uniform float mask_on = 0.0;
uniform sampler2D water : filter_linear, repeat_disable;
uniform float water_on = 0.0;
uniform sampler2D grass_tex : source_color, filter_linear_mipmap, repeat_enable;   // 芝の写真素材（色むら）
uniform sampler2D dry_tex : source_color, filter_linear_mipmap, repeat_enable;     // 枯れ草の写真素材
uniform float radius = 30.0;
uniform vec2 wind = vec2(0.0);
uniform float cloud_shadow_on = 0.0;
uniform sampler2D cloud_shadow : filter_linear, repeat_disable;
uniform vec3 cloud_rect = vec3(-30000.0, -30000.0, 0.0);

varying vec3 base_col;
varying float tip;

vec3 photo_at(vec2 p) {
	vec2 ud = (p - rect_d.xy) * rect_d.zw;
	vec3 c;
	if (ud.x > 0.0 && ud.y > 0.0 && ud.x < 1.0 && ud.y < 1.0) {
		c = clamp((textureLod(photo_d, ud, 0.0).rgb - photo_lo) / max(photo_hi - photo_lo, vec3(0.01)), 0.0, 1.0);
	} else {
		c = textureLod(photo_w, (p - rect_w.xy) * rect_w.zw, 0.0).rgb;
	}
	return c;
}

void vertex() {
	vec3 origin = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec2 p = origin.xz;
	vec3 c = photo_at(p);
	vec4 mk = mask_on > 0.5 ? textureLod(mask, (p - mask_rect.xy) * mask_rect.zw, 0.0) : vec4(0.0);
	float green = smoothstep(0.0, 0.05, c.g - max(c.r, c.b) * 0.92);
	// 枯れ草：黄土色で明るめの所（冬の土手・草地）。土（畑）と区別するため、OSM の芝か明るさで判定
	float lum = dot(c, vec3(0.299, 0.587, 0.114));
	float straw = smoothstep(0.02, 0.08, c.r - c.b) * smoothstep(0.16, 0.26, lum) * (1.0 - mk.g);
	float w = (1.0 - clamp(mk.r * 1.6, 0.0, 1.0)) * clamp(max(max(mk.b, green), straw * 0.8) - mk.g * 0.7, 0.0, 1.0);
	if (water_on > 0.5) {
		w *= 1.0 - smoothstep(0.15, 0.5, textureLod(water, (p - mask_rect.xy) * mask_rect.zw, 0.0).r);
	}
	float d = length(origin - CAMERA_POSITION_WORLD);
	float fade = 1.0 - smoothstep(radius * 0.55, radius, d);
	float s = smoothstep(0.15, 0.6, w) * fade;
	// 株ごとのゆらぎ
	vec2 uvg = p / 3.0;
	vec3 g = textureLod(grass_tex, uvg, 2.0).rgb;
	vec3 gavg = textureLod(grass_tex, vec2(0.5), 12.0).rgb;
	vec3 dvar = textureLod(dry_tex, p / 2.6, 2.0).rgb / (textureLod(dry_tex, vec2(0.5), 12.0).rgb + 1e-3);
	vec3 var_ = mix(g / (gavg + 1e-3), dvar, straw);
	c *= mix(vec3(1.0), vec3(dot(var_, vec3(0.333))), 0.7);
	// 地面のシェーダーと同じ写真の調子
	c = mix(vec3(dot(c, vec3(0.299, 0.587, 0.114))), c, photo_grade.x * 1.08);
	c = max(((c - 0.18) * photo_grade.y + 0.18) * photo_grade.z, 0.0);
	base_col = c;
	tip = UV.y;
	float h = VERTEX.y;
	VERTEX.y *= s;
	// 遠くは株を間引くので、そのぶん葉を太く・株を広く（見た目の密度をそろえる）
	VERTEX.xz *= mix(0.3, 1.0, s) * (1.0 + smoothstep(10.0, radius, d) * 2.0);
	// 風になびく（先ほど大きく）
	float sway = sin(TIME * 2.3 + p.x * 0.9 + p.y * 0.7) * 0.5 + 0.5;
	vec3 lw = inverse(mat3(MODEL_MATRIX)) * vec3(wind.x, 0.0, wind.y);
	VERTEX.xz += lw.xz * 0.012 * h * h * (0.5 + 0.5 * sway) * s;
	// 法線は上向き寄りに（地面と同じ当たり方で、株が黒く浮かない）
	vec3 up = inverse(mat3(MODEL_MATRIX)) * vec3(0.0, 1.0, 0.0);
	NORMAL = normalize(mix(NORMAL, normalize(up), 0.65));
}

void fragment() {
	// 根元は暗く（株の中の陰）、先は明るく
	vec3 c = base_col * mix(0.7, 1.1, tip);
	if (cloud_shadow_on > 0.5) {
		vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
		c *= 1.0 - 0.38 * texture(cloud_shadow, (wp.xz - cloud_rect.xy) * cloud_rect.z).r;
	}
	ALBEDO = c;
	ROUGHNESS = 0.9;
	if (!FRONT_FACING) { NORMAL = -NORMAL; }
	BACKLIGHT = vec3(0.35) * tip;
}
