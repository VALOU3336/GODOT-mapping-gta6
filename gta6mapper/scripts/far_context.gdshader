shader_type spatial;
render_mode cull_disabled;
uniform sampler2D albedo_map : source_color, filter_linear_mipmap_anisotropic;
uniform vec4 base_color : source_color = vec4(1.0);
uniform bool has_texture = false;
uniform vec4 hd_cells[64];
uniform vec4 hd_coverage;
uniform int hd_count = 0;
uniform vec3 live_centre;
uniform float live_radius = 0.0;
varying vec3 world_position;
void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	if (live_radius > 0.0 && distance(world_position.xz, live_centre.xz) < live_radius) discard;
	if (world_position.x >= hd_coverage.x && world_position.z >= hd_coverage.y &&
			world_position.x <= hd_coverage.z && world_position.z <= hd_coverage.w) {
		for (int i = 0; i < hd_count; i++) {
			vec4 b = hd_cells[i];
			if (world_position.x >= b.x && world_position.z >= b.y && world_position.x <= b.z && world_position.z <= b.w) {
				discard;
			}
		}
	}
	vec4 color = base_color;
	if (has_texture) color *= texture(albedo_map, UV);
	if (color.a < 0.3) discard;
	ALBEDO = color.rgb;
	ROUGHNESS = 0.9;
}

