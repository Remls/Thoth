cmake_minimum_required(VERSION 3.22)
project(text_finder CXX)

set(CMAKE_CXX_STANDARD 11)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

set(NCNN_SHARED_LIB OFF CACHE BOOL "")
foreach(option
    INSTALL_SDK BUILD_TESTS BUILD_TOOLS BUILD_EXAMPLES BUILD_BENCHMARK PYTHON
    VULKAN INT8 BF16 PIXEL_ROTATE PIXEL_AFFINE PIXEL_DRAWING C_API PLATFORM_API
    SIMPLEOCV)
  set(NCNN_${option} OFF CACHE BOOL "")
endforeach()
set(NCNN_DISABLE_RTTI ON CACHE BOOL "")
set(NCNN_DISABLE_EXCEPTION ON CACHE BOOL "")

# The layers the model has, and those ncnn makes to run them.
set(layers
    BinaryOp Cast Concat Convolution ConvolutionDepthWise Deconvolution Flatten
    Gemm HardSigmoid HardSwish InnerProduct Input Interp Packing Padding Pooling
    ReLU Reshape Scale Sigmoid Split)
file(STRINGS ${NCNN_DIR}/src/CMakeLists.txt lines REGEX "^ncnn_add_layer\\(")
foreach(line ${lines})
  string(REGEX REPLACE "^ncnn_add_layer\\(([A-Za-z0-9_]+).*" "\\1" layer ${line})
  string(TOLOWER ${layer} name)
  if(NOT layer IN_LIST layers)
    set(WITH_LAYER_${name} OFF CACHE BOOL "")
  endif()
endforeach()

add_subdirectory(${NCNN_DIR} ncnn)
if(ANDROID)
  # As part of another library, OpenMP stops when the thread that started it
  # ends, and aborts when it starts again. As libomp.so it keeps running.
  get_target_property(libraries ncnn INTERFACE_LINK_LIBRARIES)
  list(REMOVE_ITEM libraries -static-openmp)
  set_target_properties(ncnn PROPERTIES INTERFACE_LINK_LIBRARIES "${libraries}")
endif()
target_compile_options(ncnn PRIVATE -ffunction-sections -fdata-sections)

add_library(textfinder SHARED text_finder.cpp)
target_link_libraries(textfinder PRIVATE ncnn)
if(ANDROID)
  target_link_options(textfinder PRIVATE
      -Wl,--gc-sections -Wl,-z,max-page-size=16384 -s
      -Wl,--version-script=${CMAKE_CURRENT_SOURCE_DIR}/exports.map)
endif()
