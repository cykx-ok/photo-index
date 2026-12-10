cmake_minimum_required(VERSION 3.20)
project(PhotoCore LANGUAGES CXX OBJCXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_OSX_DEPLOYMENT_TARGET "13.0" CACHE STRING "")

if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

set(ORT_DIR ${CMAKE_CURRENT_SOURCE_DIR}/third_party/onnxruntime-osx-arm64-1.20.1)

add_compile_options(-O3 -fno-math-errno -fvisibility=hidden -Wall -Wno-unused-parameter
                    -Wno-deprecated-declarations)
add_compile_options($<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>)

add_library(photocore SHARED
  src/image.mm
  src/dhash.cpp
  src/face.cpp
  src/cluster.cpp
  src/store.cpp
  src/ocr.mm
  src/api.cpp
)

target_include_directories(photocore
  PUBLIC  ${CMAKE_CURRENT_SOURCE_DIR}/include
  PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src ${ORT_DIR}/include
)
target_link_directories(photocore PRIVATE ${ORT_DIR}/lib)
target_link_libraries(photocore PRIVATE
  onnxruntime sqlite3
  "-framework ImageIO" "-framework CoreGraphics" "-framework CoreFoundation"
  "-framework Accelerate" "-framework Vision" "-framework Foundation" "-framework AVFoundation" "-framework CoreMedia"
)
# 打包进 .app 后从可执行文件同目录找 dylib
set_target_properties(photocore PROPERTIES
  BUILD_RPATH "@loader_path"
  INSTALL_RPATH "@loader_path"
  MACOSX_RPATH ON
)

add_executable(photocore_cli src/main.cpp)
set_target_properties(photocore_cli PROPERTIES OUTPUT_NAME photocore BUILD_RPATH "@loader_path")
target_link_libraries(photocore_cli PRIVATE photocore)
target_include_directories(photocore_cli PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src)

# 把 ONNX Runtime 拷到产物旁边，命令行和 .app 都能直接跑
add_custom_command(TARGET photocore POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E copy_if_different
          ${ORT_DIR}/lib/libonnxruntime.1.20.1.dylib
          $<TARGET_FILE_DIR:photocore>/libonnxruntime.1.20.1.dylib
)
