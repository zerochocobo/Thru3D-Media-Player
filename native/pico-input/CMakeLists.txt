cmake_minimum_required(VERSION 3.22)
project(QuestPicoInput LANGUAGES CXX)
# PICO only: reads the PICO tracking service client already loaded by the runtime.
add_library(quest_pico_input SHARED pico_input_jni.cpp)
target_compile_features(quest_pico_input PRIVATE cxx_std_17)
target_compile_options(quest_pico_input PRIVATE -Wall -Wextra -Werror)
target_link_libraries(quest_pico_input PRIVATE log dl)
target_link_options(quest_pico_input PRIVATE "-Wl,-z,max-page-size=16384")
