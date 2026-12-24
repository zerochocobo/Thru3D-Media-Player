cmake_minimum_required(VERSION 3.22)
project(gaussian_host LANGUAGES CXX)
include(CTest)

set(SOURCES "${CMAKE_CURRENT_SOURCE_DIR}/../../native/gaussian")
add_library(cloud_core STATIC "${SOURCES}/decode.cpp" "${SOURCES}/hierarchy.cpp" "${SOURCES}/visibility.cpp")
target_compile_features(cloud_core PUBLIC cxx_std_17)
target_include_directories(cloud_core PUBLIC "${SOURCES}")
add_executable(cloud_test cloud_test.cpp)
target_link_libraries(cloud_test PRIVATE cloud_core)
add_test(NAME gaussian_cloud COMMAND cloud_test)

# Android registers the class in the existing OpenXR library. The desktop
# regression loads the same binding without the XR runtime or a PCVR build.
if(WIN32 AND CMAKE_SIZEOF_VOID_P EQUAL 8)
    add_library(gaussian SHARED "${SOURCES}/gd_binding.cpp")
    target_include_directories(gaussian PRIVATE "${SOURCES}/../xr-layer/gdextension")
    target_link_libraries(gaussian PRIVATE cloud_core)
    file(GENERATE OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/$<CONFIG>/gaussian.gdextension"
         CONTENT "[configuration]\nentry_symbol=\"thru3d_gaussian_init\"\ncompatibility_minimum=\"4.7\"\n[libraries]\nwindows.x86_64=\"$<TARGET_FILE:gaussian>\"\n")
endif()
