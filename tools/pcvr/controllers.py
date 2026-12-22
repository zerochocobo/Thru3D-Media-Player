"""Bind PC controllers to the production Godot actions; no vendor extensions.
Component paths from https://github.com/KhronosGroup/OpenXR-SDK-Source/blob/main/specification/registry/xr.xml
"""
import re

COMMON = {
    "default_pose": "aim/pose", "aim_pose": "aim/pose", "grip_pose": "grip/pose",
    "trigger": "trigger/value", "trigger_click": "trigger/click", "haptic": "output/haptic",
}
PROFILES = {
    "valve/index_controller": {
        "ax_button": "a/click", "by_button": "b/click", "ax_touch": "a/touch", "by_touch": "b/touch",
        "grip": "squeeze/value", "grip_click": "squeeze/value", "grip_force": "squeeze/force",
        "trigger_touch": "trigger/touch", "primary": "thumbstick", "primary_click": "thumbstick/click",
        "primary_touch": "thumbstick/touch", "secondary": "trackpad", "secondary_touch": "trackpad/touch",
    },
    "htc/vive_controller": {
        "grip": "squeeze/click", "grip_click": "squeeze/click", "menu_button": "menu/click",
        "primary": "trackpad", "primary_click": "trackpad/click", "primary_touch": "trackpad/touch",
    },
    "microsoft/motion_controller": {
        "trigger_click": "trigger/value", "grip": "squeeze/click", "grip_click": "squeeze/click",
        "menu_button": "menu/click", "primary": "thumbstick", "primary_click": "thumbstick/click",
        "secondary": "trackpad", "secondary_click": "trackpad/click", "secondary_touch": "trackpad/touch",
    },
}


def extend(blocks, keep):
    by_action = {re.search(r'resource_name = "([^"]+)"', block)[1]: key for key, block in blocks.items()
                 if block.startswith('[sub_resource type="OpenXRAction"')}
    for profile, components in PROFILES.items():
        prefix = "pcvr_" + profile.split("/")[0]
        bindings = []
        for hand in ("left", "right"):
            for action, path in (COMMON | components).items():
                # Right menu is Back on controllers without B. Index reserves
                # the system button, so use the left stick click for Menu.
                if hand == "right" and action == "menu_button" and profile in ("htc/vive_controller","microsoft/motion_controller"):
                    action = "by_button"
                if hand == "left" and profile == "valve/index_controller" and action == "primary_click":
                    action = "menu_button"
                ident = f"OpenXRIPBinding_{prefix}_{hand}_{action}"
                suffix = path if action == "haptic" else "input/" + path
                blocks[ident] = (f'[sub_resource type="OpenXRIPBinding" id="{ident}"]\n'
                                 f'action = SubResource("{by_action[action]}")\n'
                                 f'binding_path = "/user/hand/{hand}/{suffix}"\n\n')
                bindings.append(f'SubResource("{ident}")')
        key = "OpenXRInteractionProfile_" + prefix
        blocks[key] = (f'[sub_resource type="OpenXRInteractionProfile" id="{key}"]\n'
                       f'interaction_profile_path = "/interaction_profiles/{profile}"\n'
                       f'bindings = [{", ".join(bindings)}]\n\n')
        keep.append(key)
