add_library(quest_sxr_layer SHARED player_sxr.cpp)
target_compile_features(quest_sxr_layer PRIVATE cxx_std_17)
target_link_libraries(quest_sxr_layer PRIVATE log EGL GLESv3 vulkan dl)
