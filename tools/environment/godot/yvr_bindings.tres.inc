; YVR Mobile SDK and ALVR controller paths for Play For Dream headsets.
[sub_resource type="OpenXRIPBinding" id="YVR_default_pose_left_grip"]
action = SubResource("OpenXRAction_oi0ij")
binding_path = "/user/hand/left/input/grip/pose"

[sub_resource type="OpenXRIPBinding" id="YVR_default_pose_right_grip"]
action = SubResource("OpenXRAction_oi0ij")
binding_path = "/user/hand/right/input/grip/pose"

[sub_resource type="OpenXRIPBinding" id="YVR_aim_pose_left_grip"]
action = SubResource("OpenXRAction_m08eo")
binding_path = "/user/hand/left/input/grip/pose"

[sub_resource type="OpenXRIPBinding" id="YVR_aim_pose_right_grip"]
action = SubResource("OpenXRAction_m08eo")
binding_path = "/user/hand/right/input/grip/pose"

[sub_resource type="OpenXRIPBinding" id="YVR_grip_click_left"]
action = SubResource("OpenXRAction_clvbf")
binding_path = "/user/hand/left/input/squeeze/click"

[sub_resource type="OpenXRIPBinding" id="YVR_grip_click_right"]
action = SubResource("OpenXRAction_clvbf")
binding_path = "/user/hand/right/input/squeeze/click"

[sub_resource type="OpenXRInteractionProfile" id="YVR_legacy"]
interaction_profile_path = "/interaction_profiles/yvr/touch_controller_yvr"
bindings = [SubResource("YVR_default_pose_left_grip"), SubResource("YVR_default_pose_right_grip"), SubResource("YVR_aim_pose_left_grip"), SubResource("YVR_aim_pose_right_grip"), SubResource("OpenXRIPBinding_1vv3a"), SubResource("OpenXRIPBinding_tjysa"), SubResource("OpenXRIPBinding_3senm"), SubResource("OpenXRIPBinding_7ca55"), SubResource("OpenXRIPBinding_ih1l2"), SubResource("OpenXRIPBinding_ipewn"), SubResource("OpenXRIPBinding_xj73r"), SubResource("OpenXRIPBinding_sugej"), SubResource("OpenXRIPBinding_fp7u7"), SubResource("OpenXRIPBinding_gvgeq"), SubResource("YVR_grip_click_left"), SubResource("YVR_grip_click_right"), SubResource("OpenXRIPBinding_m5e8q"), SubResource("OpenXRIPBinding_5t7jh"), SubResource("OpenXRIPBinding_on7oi"), SubResource("OpenXRIPBinding_ege4h"), SubResource("OpenXRIPBinding_dad45")]

[sub_resource type="OpenXRInteractionProfile" id="YVR_touch"]
interaction_profile_path = "/interaction_profiles/yvr/touch_controller"
bindings = [SubResource("YVR_default_pose_left_grip"), SubResource("YVR_default_pose_right_grip"), SubResource("OpenXRIPBinding_8vb80"), SubResource("OpenXRIPBinding_myee0"), SubResource("OpenXRIPBinding_1vv3a"), SubResource("OpenXRIPBinding_tjysa"), SubResource("OpenXRIPBinding_3senm"), SubResource("OpenXRIPBinding_7ca55"), SubResource("OpenXRIPBinding_ih1l2"), SubResource("OpenXRIPBinding_ipewn"), SubResource("OpenXRIPBinding_xj73r"), SubResource("OpenXRIPBinding_sugej"), SubResource("OpenXRIPBinding_fp7u7"), SubResource("OpenXRIPBinding_gvgeq"), SubResource("YVR_grip_click_left"), SubResource("YVR_grip_click_right"), SubResource("OpenXRIPBinding_m5e8q"), SubResource("OpenXRIPBinding_5t7jh"), SubResource("OpenXRIPBinding_on7oi"), SubResource("OpenXRIPBinding_ege4h"), SubResource("OpenXRIPBinding_dad45")]

