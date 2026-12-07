# A consumer of the installed package. It deliberately knows nothing about the
# library's source tree: only find_package() and the imported target.
cmake_minimum_required(VERSION 3.28)
project(mylib-consumer LANGUAGES CXX)

# This consumer imports no modules either, and it configures on its own, so the
# library's own setting does not reach it. docs/standard-library.md has why it
# is said out loud.
if(NOT DEFINED CMAKE_CXX_SCAN_FOR_MODULES)
    set(CMAKE_CXX_SCAN_FOR_MODULES OFF)
endif()

find_package(mylib REQUIRED)

add_executable(consumer main.cpp)
target_link_libraries(consumer PRIVATE mylib::mylib)
