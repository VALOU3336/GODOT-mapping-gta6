shader_type spatial;
render_mode cull_disabled;

uniform sampler2D base_map : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D layers : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D lookup_map : filter_linear_mipmap;
uniform vec4 tint : source_color = vec4(1.0);
uniform bool terrain = false;
uniform bool use_lookup = false;
uniform bool overlay_uv2 = false;
uniform bool overlay_only = false;
uniform float alpha_cutoff = 0.3;

void fragment() {
	if (terrain) {
		vec3 mix_values = clamp(COLOR.rgb, vec3(0.0), vec3(1.0));
		vec4 weights = vec4(mix_values, max(1.0 - dot(mix_values, vec3(1.0)), 0.0));
		if (use_lookup) {
			vec4 pixel = texture(lookup_map, UV);
			float total = dot(pixel.rgb, vec3(1.0));
			if (pixel.a > 0.5 && total > 0.02) {
				weights *= vec4(pixel.rgb, max(1.0 - total, 0.0)) + 0.05;
			}
		}
		weights /= max(dot(weights, vec4(1.0)), 0.001);
		vec2 dx = dFdx(UV) * 0.5;
		vec2 dy = dFdy(UV) * 0.5;
		vec2 margin = min(max(vec2(2.0) / vec2(textureSize(layers, 0)), max(abs(dx), abs(dy))), vec2(0.2));
		vec2 uv = clamp(fract(UV) * 0.5, margin, 0.5 - margin);
		vec3 a = textureGrad(layers, uv, dx, dy).rgb;
		vec3 b = textureGrad(layers, uv + vec2(0.5, 0.0), dx, dy).rgb;
		vec3 c = textureGrad(layers, uv + vec2(0.0, 0.5), dx, dy).rgb;
		vec3 d = textureGrad(layers, uv + vec2(0.5), dx, dy).rgb;
		ALBEDO = (a * weights.x + b * weights.y + c * weights.z + d * weights.w) * tint.rgb;
	} else {
		vec4 overlay = texture(layers, overlay_uv2 ? UV2 : UV);
		vec4 base = overlay_only ? vec4(0.0) : texture(base_map, UV) * tint;
		if (max(base.a, overlay.a) < alpha_cutoff) discard;
		ALBEDO = overlay_only ? overlay.rgb : mix(base.rgb, overlay.rgb, overlay.a);
	}
	ROUGHNESS = 0.85;
}
