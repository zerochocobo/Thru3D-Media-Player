add_library(quest_video_layer SHARED video_layer.cpp layer_extensions.cpp layer_copy.cpp frame_interp.cpp browser_layer.cpp browser_copy.cpp anime4k.cpp chroma_layer.cpp web_vr.cpp)
target_sources(quest_video_layer PRIVATE pico_camera.cpp scan_refine.cpp scan_refine_jni.cpp)
set(gaussian_sources ../gaussian/gd_binding.cpp ../gaussian/decode.cpp
    ../gaussian/hierarchy.cpp ../gaussian/visibility.cpp)
target_sources(quest_video_layer PRIVATE ${gaussian_sources})
set_source_files_properties(${gaussian_sources} PROPERTIES COMPILE_OPTIONS "-O3")
# Load the trainer on first scan. A missing vendor compute driver must not
# prevent startup, video playback or the rest of the toolbox.
if(VRPP_SCAN_ROOT)
    add_library(quest_photo_scan SHARED "${CMAKE_CURRENT_LIST_DIR}/../../research/object_scan/android/capture_jni.cpp")
    target_compile_features(quest_photo_scan PRIVATE cxx_std_17)
    target_compile_definitions(quest_photo_scan PRIVATE VRPP_PHOTO_SCAN=1)
    target_compile_options(quest_photo_scan PRIVATE -O3 -Wall -Wextra -Werror)
    target_include_directories(quest_photo_scan SYSTEM PRIVATE
        "${VRPP_SCAN_ROOT}" "${VRPP_SCAN_ROOT}/prefab/modules/opencv_java4/include")
    target_link_directories(quest_photo_scan PRIVATE "${VRPP_SCAN_ROOT}/jni/${ANDROID_ABI}")
    target_link_libraries(quest_photo_scan PRIVATE opencv_java4 android log dl)
    target_link_options(quest_photo_scan PRIVATE "-Wl,-z,max-page-size=16384")
endif()
# Keep camera conversion and on-device Gaussian fitting fast in diagnostic builds too.
set_source_files_properties(pico_camera.cpp scan_refine.cpp scan_refine_jni.cpp
    PROPERTIES COMPILE_OPTIONS "$<$<CONFIG:Debug>:-O2>")
include("${CMAKE_CURRENT_LIST_DIR}/pip_shader.cmake")
target_include_directories(quest_video_layer PRIVATE "${CMAKE_CURRENT_BINARY_DIR}")
target_compile_features(quest_video_layer PRIVATE cxx_std_17)
target_compile_options(quest_video_layer PRIVATE -Wall -Wextra -Werror)
# Khronos headers only: Godot's own loader provides every function through xrGetInstanceProcAddr.
target_include_directories(quest_video_layer PRIVATE "${CMAKE_CURRENT_LIST_DIR}/../../third_party/openxr/include"
    "${CMAKE_CURRENT_LIST_DIR}/gdextension")
# Gecko's own header for its external VR interface (web_vr.cpp).
target_include_directories(quest_video_layer SYSTEM PRIVATE "${CMAKE_CURRENT_LIST_DIR}/../../third_party/geckoview")
target_link_libraries(quest_video_layer PRIVATE GLESv3 EGL android log nativewindow dl)
target_link_options(quest_video_layer PRIVATE "-Wl,-z,max-page-size=16384")
