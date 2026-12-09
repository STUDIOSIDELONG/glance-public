// [FOG-WEAR 2026-12-09] A FogVolume material that thins along worn routes.
// Same density, colour and height falloff as Godot's own FogMaterial (so it can stand in for one without changing
// the look), times the route wear around the camera. features/fog_wear/fog_wear_canyon.gd swaps it onto the
// canyon's under-fog volume while `test fogwear` is on and copies the original's density into it every frame.
shader_type fog;

#include "res://addons/glance_commons/features/fog_wear/fog_wear.gdshaderinc"

uniform float density = 0.0;
uniform vec4 albedo : source_color = vec4(1.0);
uniform float height_falloff = 0.0;
uniform float edge_fade = 0.1;
// How much of the fog a fully worn route clears (1 = a clean tunnel; under 1 keeps a veil so it still reads as fog).
uniform float wear_volume_thin = 0.85;

void fog() {
	DENSITY = density * clamp(exp2(-height_falloff * (WORLD_POSITION.y - OBJECT_POSITION.y)), 0.0, 1.0);
	DENSITY *= pow(clamp(-2.0 * SDF / min(min(SIZE.x, SIZE.y), SIZE.z), 0.0, 1.0), edge_fade);
	DENSITY *= 1.0 - fog_wear_clarity(fog_wear_at(WORLD_POSITION)) * wear_volume_thin;
	ALBEDO = albedo.rgb;
}
