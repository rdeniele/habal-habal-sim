shader_type spatial;
// Window glass on the city buildings (scenes/world/building_kit.gd). Vertex color = the glass
// tint (sRGB); vertex alpha 1 = a room with the lights on, which glows at night.

uniform float glow = 0.0;

void fragment() {
	vec3 tint = COLOR.rgb;
	ALBEDO = mix(pow(tint, vec3(2.2)), vec3(0.95, 0.75, 0.45), COLOR.a * min(glow, 1.0) * 0.6);
	ROUGHNESS = 0.15;
	METALLIC = 0.2;
	SPECULAR = 0.7;
	EMISSION = vec3(1.0, 0.76, 0.45) * COLOR.a * glow;
}
