# The following five lines of boilerplate have to be in your project's
# CMakeLists in this exact order for cmake to work correctly
cmake_minimum_required(VERSION 3.16)

# This firmware only needs the application and its ESP-IDF dependencies.
# Keep the legacy camera sources under components/ out of the LD2451 build.
set(COMPONENTS main)
set(ENV{IDF_COMPONENT_MANAGER} 0)
include($ENV{IDF_PATH}/tools/cmake/project.cmake)
project(streetradar)
