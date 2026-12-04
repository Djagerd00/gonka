// Stylised low-poly sea for the Coastal zone. Cheap: no textures, no screen reads.
shader_type spatial;
render_mode specular_schlick_ggx, cull_back;

uniform vec4 shallow_color : source_color = vec4(0.25, 0.78, 0.76, 1.0);
uniform vec4 deep_color : source_color = vec4(0.05, 0.38, 0.55, 1.0);
uniform float band_scale = 0.035;
uniform float speed = 0.35;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float w1 = sin(world_pos.x * band_scale + TIME * speed) * 0.5 + 0.5;
	float w2 = sin(world_pos.z * band_scale * 1.7 - TIME * speed * 1.3) * 0.5 + 0.5;
	float bands = smoothstep(0.35, 0.65, w1 * w2);
	ALBEDO = mix(deep_color.rgb, shallow_color.rgb, 0.35 + 0.4 * bands);
	ROUGHNESS = 0.18;
	METALLIC = 0.0;
	SPECULAR = 0.6;
	// Gentle normal wobble for sun glints.
	vec3 n = normalize(vec3(cos(world_pos.x * 0.2 + TIME) * 0.05, 1.0, sin(world_pos.z * 0.23 + TIME * 0.8) * 0.05));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
