cmake_minimum_required(VERSION 3.22.1)
project("anivexa_node_bridge" LANGUAGES CXX)

if(NOT DEFINED ANIVEXA_JNI_LIBS_DIR)
    message(FATAL_ERROR "ANIVEXA_JNI_LIBS_DIR is not set")
endif()

set(ANIVEXA_LIBNODE "${ANIVEXA_JNI_LIBS_DIR}/arm64-v8a/libnode.so")
if(NOT EXISTS "${ANIVEXA_LIBNODE}")
    message(FATAL_ERROR "Bundled Node runtime was not staged: ${ANIVEXA_LIBNODE}")
endif()

add_library(node_bridge SHARED node_bridge.cpp)
target_compile_features(node_bridge PRIVATE cxx_std_17)
target_compile_options(node_bridge PRIVATE -Wall -Wextra)

# The Gradle prepare task stages libnode.so into the app's generated jniLibs
# folder, which also packages it into the APK. Link the JNI bridge against it.
add_library(libnode SHARED IMPORTED)
set_target_properties(libnode PROPERTIES
    IMPORTED_LOCATION "${ANIVEXA_LIBNODE}")

find_library(log-lib log)
target_link_libraries(node_bridge PRIVATE libnode ${log-lib})
