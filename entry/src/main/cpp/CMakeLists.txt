cmake_minimum_required(VERSION 3.5.0)
project(WindHarmonyIME)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})
if(DEFINED PACKAGE_FIND_FILE)
    include(${PACKAGE_FIND_FILE})
endif()

include_directories(${NATIVERENDER_ROOT_PATH}/include)

if(NOT DEFINED OHOS_ARCH)
    set(OHOS_ARCH ${CMAKE_SYSTEM_PROCESSOR})
endif()

set(RUST_STATIC_LIB ${NATIVERENDER_ROOT_PATH}/prebuilt/${OHOS_ARCH}/libwind_harmony.a)
message(STATUS "WindHarmony native ABI: ${OHOS_ARCH}")
message(STATUS "WindHarmony Rust archive: ${RUST_STATIC_LIB}")

if(NOT EXISTS ${RUST_STATIC_LIB})
    message(FATAL_ERROR "Rust archive not found: ${RUST_STATIC_LIB}. Run cargo build --target <ohos-triple> -p wind-harmony and copy libwind_harmony.a to prebuilt/${OHOS_ARCH}/")
endif()

add_library(wind_harmony STATIC IMPORTED)
set_target_properties(wind_harmony PROPERTIES IMPORTED_LOCATION ${RUST_STATIC_LIB})

add_library(wind_harmony_napi SHARED
    napi/wind_harmony_napi.cpp
)

# chrono 在 OHOS target 上经 OH_TimeService_GetTimeZone 取系统时区，需链接 TimeService NDK。
target_link_libraries(wind_harmony_napi PUBLIC
    wind_harmony
    libace_napi.z.so
    libtime_service_ndk.so
    libhilog_ndk.z.so
)
