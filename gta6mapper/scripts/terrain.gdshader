shader_type spatial;
render_mode cull_disabled;
uniform sampler2D layer0 : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D layer1 : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D layer2 : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D layer3 : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
varying vec2 world_xy;
void vertex() {
	vec3 p = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_xy = vec2(p.x, -p.z);
	if (dot(COLOR, vec4(1.0)) < 0.01) {
		float phase = dot(world_xy, vec2(1.1, 0.73)) + TIME * 2.4;
		VERTEX.xz += vec2(0.026, 0.013) * UV.y * UV.y * (sin(phase) + 0.35*sin(2.7*phase));
	}
}
void fragment() {
	vec4 weights = COLOR / max(dot(COLOR, vec4(1.0)), 0.001);
	ALBEDO = texture(layer0, UV).rgb * weights.r + texture(layer1, UV).rgb * weights.g
		+ texture(layer2, UV).rgb * weights.b + texture(layer3, UV).rgb * weights.a;
	float stratum = dot(world_xy, vec2(15.0,32.0)) + 1.6*sin(dot(world_xy, vec2(4.0,3.0)));
	float vein = smoothstep(0.82,1.0,sin(stratum + 0.8*sin(3.0*stratum)));
	ALBEDO *= mix(vec3(1.0), vec3(1.48, 1.15, 0.85), weights.b);
	ALBEDO *= 1.0 - weights.b * (0.04 + vein * 0.12);
	ALBEDO *= 1.0 - weights.r * (0.08 + 0.12*sin(2.2*world_xy.x-1.6*world_xy.y)*cos(3.1*world_xy.y+0.7*world_xy.x));
	if (dot(COLOR, vec4(1.0)) < 0.01) {
		ALBEDO = mix(vec3(0.034,0.055,0.018), vec3(0.42,0.58,0.095), UV.y) * UV.x;
	}
	ROUGHNESS = 0.93;
}
