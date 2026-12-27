# Built by tools/pcvr/photo_codec.py. IMAGE is a private, adapted copy of native/image.
cmake_minimum_required(VERSION 3.22)
project(Thru3DPhoto LANGUAGES C CXX)
set(CMAKE_MSVC_RUNTIME_LIBRARY MultiThreaded)
include(FetchContent)
include(ExternalProject)
FetchContent_Declare(pcvr_zlib URL "${THIRD_PARTY}/image/zlib-1.3.2.tar.gz"
    URL_HASH SHA256=b99a0b86c0ba9360ec7e78c4f1e43b1cbdf1e6936c8fa0f6835c0cd694a495a1
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE SOURCE_SUBDIR _source_only)
FetchContent_MakeAvailable(pcvr_zlib)
file(GLOB ZLIB_FILES "${pcvr_zlib_SOURCE_DIR}/*.c")
add_library(pcvr_z STATIC ${ZLIB_FILES})
target_include_directories(pcvr_z PUBLIC "${pcvr_zlib_SOURCE_DIR}")
add_library(ZLIB::ZLIB ALIAS pcvr_z)
FetchContent_Declare(pcvr_jpeg URL "${THIRD_PARTY}/tiff/libjpeg-turbo-3.1.2.tar.gz"
    URL_HASH SHA256=560f6338b547544c4f9721b18d8b87685d433ec78b3c644c70d77adad22c55e6
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE SOURCE_SUBDIR _source_only)
FetchContent_MakeAvailable(pcvr_jpeg)
set(JPEG_FILE "${pcvr_jpeg_BINARY_DIR}/jpeg-static.lib")
ExternalProject_Add(pcvr_jpeg_build SOURCE_DIR "${pcvr_jpeg_SOURCE_DIR}" BINARY_DIR "${pcvr_jpeg_BINARY_DIR}"
    CMAKE_ARGS "-DCMAKE_MAKE_PROGRAM=${CMAKE_MAKE_PROGRAM}" -DCMAKE_BUILD_TYPE=Release
        -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded -DWITH_CRT_DLL=OFF -DENABLE_SHARED=OFF -DENABLE_STATIC=ON
        -DWITH_TURBOJPEG=OFF -DWITH_TOOLS=OFF -DWITH_TESTS=OFF -DWITH_SIMD=OFF
    BUILD_COMMAND "${CMAKE_COMMAND}" --build <BINARY_DIR> --target jpeg-static --parallel 4
    INSTALL_COMMAND "" BUILD_BYPRODUCTS "${JPEG_FILE}")
add_library(JPEG::JPEG STATIC IMPORTED GLOBAL)
set_target_properties(JPEG::JPEG PROPERTIES IMPORTED_LOCATION "${JPEG_FILE}"
    INTERFACE_INCLUDE_DIRECTORIES "${pcvr_jpeg_SOURCE_DIR}/src;${pcvr_jpeg_BINARY_DIR}")
add_dependencies(JPEG::JPEG pcvr_jpeg_build)
add_subdirectory("${IMAGE}" image)
add_dependencies(image_raw pcvr_jpeg_build)
add_dependencies(image_core pcvr_jpeg_build)
target_compile_definitions(image_core PRIVATE THRU_IMAGE_FFMPEG=1 NOMINMAX)
target_compile_options(image_core PRIVATE /utf-8 /EHsc)
target_include_directories(image_core PRIVATE "${CMAKE_CURRENT_LIST_DIR}" "${FFMPEG}")
add_executable(Thru3D-Photo main.cpp)
target_compile_features(Thru3D-Photo PRIVATE cxx_std_17)
target_compile_definitions(Thru3D-Photo PRIVATE NOMINMAX _USE_MATH_DEFINES)
target_compile_options(Thru3D-Photo PRIVATE /utf-8 /EHsc)
FetchContent_GetProperties(image_webp SOURCE_DIR WEBP_SOURCE)
target_include_directories(Thru3D-Photo PRIVATE "${WEBP_SOURCE}/src" "${FFMPEG}" "${THIRD_PARTY}/../native/image")
target_link_libraries(Thru3D-Photo PRIVATE image_core webp windowscodecs ole32 delayimp)
# Only GIF, APNG and HEIC need these; the player already ships them.
foreach(name avformat-60 avcodec-60 avutil-58 swscale-7)
    target_link_libraries(Thru3D-Photo PRIVATE "${FFMPEG_LIBS}/${name}.lib")
    target_link_options(Thru3D-Photo PRIVATE "/DELAYLOAD:${name}.dll")
endforeach()
target_link_options(Thru3D-Photo PRIVATE /DYNAMICBASE /NXCOMPAT /SUBSYSTEM:CONSOLE)
