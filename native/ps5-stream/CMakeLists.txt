cmake_minimum_required(VERSION 3.22)
project(PS5RemotePlay LANGUAGES C CXX)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 17)
set(DEPS "${CMAKE_CURRENT_LIST_DIR}/../../build/ps5")
set(PC_ROOT "${CMAKE_CURRENT_LIST_DIR}/../../build/pc-stream")
set(CRYPTO_ROOT "${CMAKE_CURRENT_LIST_DIR}/../../build/airplay/deps/crypto")
set(CHIAKI_LIB_ENABLE_OPUS ON)
configure_file("${DEPS}/core/lib/config.h.in" include/chiaki/config.h)
file(GLOB core "${DEPS}/core/lib/src/*.c")
list(FILTER core EXCLUDE REGEX "(ffmpegdecoder|pidecoder|opusencoder)\\.c$")
file(GLOB gf "${DEPS}/gf/src/*.c")
add_library(ps5_core STATIC ${core} ${gf}
    "${DEPS}/jerasure/src/jerasure.c" "${DEPS}/jerasure/src/galois.c"
    "${DEPS}/jerasure/src/cauchy.c" "${DEPS}/jerasure/src/reed_sol.c"
    "${DEPS}/nanopb/pb_common.c" "${DEPS}/nanopb/pb_encode.c"
    "${DEPS}/nanopb/pb_decode.c" "${DEPS}/takion.pb.c")
target_include_directories(ps5_core PUBLIC "${DEPS}/core/lib/include" "${CMAKE_CURRENT_BINARY_DIR}/include"
    PRIVATE "${DEPS}" "${DEPS}/gf/include" "${DEPS}/jerasure/include"
    "${DEPS}/nanopb" "${CRYPTO_ROOT}/include" "${PC_ROOT}/opus/include")
target_compile_options(ps5_core PRIVATE -include strings.h -Wno-deprecated-declarations)
target_link_libraries(ps5_core PUBLIC opus "${CRYPTO_ROOT}/lib/libcrypto.a")
# Bionic lacks pthread_clockjoin_np. The LAN session uses the ordinary join.
file(READ "${DEPS}/core/lib/src/thread.c" thread_source)
string(REPLACE "pthread_clockjoin_np(thread->thread, retval, CLOCK_MONOTONIC, &timeout)"
    "pthread_join(thread->thread, retval)" thread_source "${thread_source}")
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/android_thread.c" "${thread_source}")
set_source_files_properties("${DEPS}/core/lib/src/thread.c" PROPERTIES HEADER_FILE_ONLY TRUE)
target_sources(ps5_core PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/android_thread.c")
# The core always tells the console that this side holds a controller. The headset holds
# one only while it forwards input, so remote_play.inc decides what is announced.
file(READ "${DEPS}/core/lib/src/streamconnection.c" stream_source)
function(ps5_edit before after)
    string(FIND "${stream_source}" "${before}" found)
    if(found EQUAL -1)
        message(FATAL_ERROR "PS5 core changed, nothing to replace at: ${before}")
    endif()
    string(REPLACE "${before}" "${after}" stream_source "${stream_source}")
    set(stream_source "${stream_source}" PARENT_SCOPE)
endfunction()
ps5_edit("static ChiakiErrorCode stream_connection_send_controller_connection(ChiakiStreamConnection *stream_connection)"
    "ChiakiErrorCode thru3d_send_controller_connection(ChiakiStreamConnection *stream_connection, bool connected)")
ps5_edit("err = stream_connection_send_controller_connection(stream_connection)"
    "err = thru3d_announce_controller(stream_connection)")
ps5_edit("controller_connection_payload.connected = true" "controller_connection_payload.connected = connected")
# Sound frames go through ps5_audio.h, which puts the copies in a packet to use.
ps5_edit("chiaki_audio_receiver_av_packet(stream_connection->audio_receiver, packet)"
    "thru3d_sound_packet(stream_connection, packet)")
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/headset_streamconnection.c"
    "#include <chiaki/streamconnection.h>\nChiakiErrorCode thru3d_announce_controller(ChiakiStreamConnection *stream_connection);\nvoid thru3d_sound_packet(ChiakiStreamConnection *stream_connection, ChiakiTakionAVPacket *packet);\n${stream_source}")
set_source_files_properties("${DEPS}/core/lib/src/streamconnection.c" PROPERTIES HEADER_FILE_ONLY TRUE)
target_sources(ps5_core PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/headset_streamconnection.c")
target_include_directories(ps5_core PRIVATE "${DEPS}/core/lib/src")
# Room for a scene change: the 100 KB the core asks for overflowed while a game loaded. The window
# announced to the console stays as it is.
file(READ "${DEPS}/core/lib/src/takion.c" stream_source)
ps5_edit("const int rcvbuf_val = takion->a_rwnd;" "const int rcvbuf_val = 2 * 1024 * 1024;")
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/headset_takion.c" "${stream_source}")
set_source_files_properties("${DEPS}/core/lib/src/takion.c" PROPERTIES HEADER_FILE_ONLY TRUE)
target_sources(ps5_core PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/headset_takion.c")
target_link_libraries(quest_pc_stream PRIVATE ps5_core)
