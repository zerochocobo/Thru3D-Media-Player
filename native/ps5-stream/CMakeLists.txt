cmake_minimum_required(VERSION 3.22)
project(PS5RemotePlay LANGUAGES C CXX)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 17)
set(DEPS "${CMAKE_CURRENT_LIST_DIR}/../../build/ps5")
# Folders of tools/environment/prepare_ps5_stream.py.
set(CORE "${DEPS}/core-1.10.1/lib")
set(NANOPB "${DEPS}/nanopb-1.10.1")
set(MESSAGES "${DEPS}/proto-1.10.1")
if(NOT EXISTS "${MESSAGES}/takion.pb.c")
    message(FATAL_ERROR "Run tools/environment/prepare_ps5_stream.py before configuring")
endif()
set(PC_ROOT "${CMAKE_CURRENT_LIST_DIR}/../../build/pc-stream")
set(CRYPTO_ROOT "${CMAKE_CURRENT_LIST_DIR}/../../build/airplay/deps/crypto")
set(CHIAKI_LIB_ENABLE_OPUS ON)
configure_file("${CORE}/config.h.in" include/chiaki/config.h)
file(GLOB core "${CORE}/src/*.c")
# aia.c fetches certificates for the way through PSN, see no_remote.c.
list(FILTER core EXCLUDE REGEX "(ffmpegdecoder|pidecoder|opusencoder|aia|aia_openssl)\\.c$")
file(GLOB gf "${DEPS}/gf/src/*.c")
add_library(ps5_core STATIC ${core} ${gf} no_remote.c
    "${DEPS}/jerasure/src/jerasure.c" "${DEPS}/jerasure/src/galois.c"
    "${DEPS}/jerasure/src/cauchy.c" "${DEPS}/jerasure/src/reed_sol.c"
    "${NANOPB}/pb_common.c" "${NANOPB}/pb_encode.c" "${NANOPB}/pb_decode.c" "${MESSAGES}/takion.pb.c")
target_include_directories(ps5_core PUBLIC "${CORE}/include" "${CMAKE_CURRENT_BINARY_DIR}/include"
    PRIVATE "${DEPS}" "${DEPS}/gf/include" "${DEPS}/jerasure/include"
    "${NANOPB}" "${MESSAGES}" "${CRYPTO_ROOT}/include" "${PC_ROOT}/opus/include")
target_compile_options(ps5_core PRIVATE -include strings.h -Wno-deprecated-declarations)
target_link_libraries(ps5_core PUBLIC opus "${CRYPTO_ROOT}/lib/libcrypto.a")
file(READ "${CORE}/src/streamconnection.c" stream_source)
function(ps5_edit before after)
    string(FIND "${stream_source}" "${before}" found)
    if(found EQUAL -1)
        message(FATAL_ERROR "PS5 core changed, nothing to replace at: ${before}")
    endif()
    string(REPLACE "${before}" "${after}" stream_source "${stream_source}")
    set(stream_source "${stream_source}" PARENT_SCOPE)
endfunction()
# The core tells the console during the handshake that this side holds a controller. Leave that as it
# is, whoever plays. After a controller joins later, the console sends sound and vibration together at
# the pace of one of them, and throws away what piles up: the game stutters as soon as it vibrates.
# Sound frames go through ps5_audio.h, which puts the copies in a packet to use.
ps5_edit("chiaki_audio_receiver_av_packet(stream_connection->audio_receiver, packet)"
    "thru3d_sound_packet(stream_connection, packet)")
# Lost packets are counted in ps5_loss.h on the way.
ps5_edit("chiaki_video_receiver_av_packet(stream_connection->video_receiver, packet)"
    "thru3d_picture_packet(stream_connection, packet)")
ps5_edit("chiaki_audio_receiver_av_packet(stream_connection->haptics_receiver, packet)"
    "thru3d_vibration_packet(packet)")
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/headset_streamconnection.c"
    "#include <chiaki/streamconnection.h>\nvoid thru3d_picture_packet(ChiakiStreamConnection *stream_connection, ChiakiTakionAVPacket *packet);\nvoid thru3d_sound_packet(ChiakiStreamConnection *stream_connection, ChiakiTakionAVPacket *packet);\nvoid thru3d_vibration_packet(ChiakiTakionAVPacket *packet);\n${stream_source}")
set_source_files_properties("${CORE}/src/streamconnection.c" PROPERTIES HEADER_FILE_ONLY TRUE)
target_sources(ps5_core PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/headset_streamconnection.c")
target_include_directories(ps5_core PRIVATE "${CORE}/src")
# Room for a scene change: the 100 KB the core asks for overflowed while a game loaded. The window
# announced to the console stays as it is.
file(READ "${CORE}/src/takion.c" stream_source)
ps5_edit("const int rcvbuf_val = takion->a_rwnd;" "const int rcvbuf_val = 2 * 1024 * 1024;")
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/headset_takion.c" "${stream_source}")
set_source_files_properties("${CORE}/src/takion.c" PROPERTIES HEADER_FILE_ONLY TRUE)
target_sources(ps5_core PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/headset_takion.c")
# Starting the core also starts the certificate helper left out above.
file(READ "${CORE}/src/common.c" stream_source)
ps5_edit("#include \"aia.h\"" "")
ps5_edit("chiaki_aia_init()" "CHIAKI_ERR_SUCCESS")
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/headset_common.c" "${stream_source}")
set_source_files_properties("${CORE}/src/common.c" PROPERTIES HEADER_FILE_ONLY TRUE)
target_sources(ps5_core PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/headset_common.c")
target_link_libraries(quest_pc_stream PRIVATE ps5_core)
