// ESO/S. Brunier, CC BY 4.0. See third_party/eso/NOTICE.txt.
// The display is rotated and graded without editing the bundled source asset.
#include "res://shaders/private_beach/sky_texture.gdshaderinc"
uniform sampler2D galaxy : source_color, repeat_enable, filter_linear_mipmap;
uniform mat3 celestial;
vec3 deep_space(vec3 direction) {
	vec3 pos=celestial*direction;
	vec3 stars=sample_beach_panorama(galaxy,pos);
	float haze = 1.0-smoothstep(.015,.57,direction.y);
	vec3 air = vec3(.009,.021,.053) + vec3(.105,.105,.213) * haze*haze;
	// A lower exposure separates the discrete bright stars from the dust.
	// Ease out polar elongation where the panorama reaches its singularity.
	float strength=1.-.87*smoothstep(.96,.998,abs(pos.y));
	air+=vec3(.015,.025,.049)*(1.-strength);
	float warm=smoothstep(.13,.45,stars.r)*smoothstep(.74,.99,pos.z);
	float core=smoothstep(.88,.998,pos.z)*smoothstep(.24,.64,stars.r);
	// Fold a 12% peak reduction into the core gain; leave the outer sky alone.
	vec3 exposure=vec3(.42,.54,.79)+warm*vec3(.54,.28,.0)+core*vec3(.14,.13,.143);
	// Preserve contrast for the moving beams just above the stage.
	float canopy=smoothstep(.62,.82,-direction.z)*(1.-smoothstep(.70,.84,direction.y));
	return air+strength*stars*exposure*(1.-.22*canopy*warm);
}
