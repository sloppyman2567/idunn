# Bragi's host half and Indium in one static library. Tools/Build.rs runs this
# with INDIUM set to the submodule.
cmake_minimum_required(VERSION 3.20)
project(bragi CXX)

set(CMAKE_POSITION_INDEPENDENT_CODE ON)
add_subdirectory("${INDIUM}" indium EXCLUDE_FROM_ALL)

add_library(bragi STATIC Astc.cpp Host.cpp Picture.cpp Compiler/Compiler.cpp Compiler/Parser.cpp Compiler/Tokens.cpp $<TARGET_OBJECTS:indium> $<TARGET_OBJECTS:iridium>)
target_compile_features(bragi PRIVATE cxx_std_17)
target_compile_options(bragi PRIVATE -Wall -Wextra)
target_include_directories(bragi SYSTEM PRIVATE $<TARGET_PROPERTY:indium,INCLUDE_DIRECTORIES>)
