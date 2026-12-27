shader_type sky;
#include "res://environments/galaxy_concert/cosmos/sky.gdshaderinc"
void sky() {
	COLOR=deep_space(normalize(EYEDIR));
}
