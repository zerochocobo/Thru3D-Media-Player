#pragma once

// True once Godot created its OpenXR instance with XR_KHR_composition_layer_color_scale_bias.
bool thru3d_color_scale_bias_enabled();
// True once Godot created its OpenXR instance with XR_QIYU_passthrough (QIYU community runtime).
bool thru3d_qiyu_passthrough_enabled();
// 0: a normal launch. 1: this launch was a hand trial but the runtime did not enable
// XR_EXT_hand_interaction. 2: Godot created its instance with it.
int thru3d_hand_trial_state();
