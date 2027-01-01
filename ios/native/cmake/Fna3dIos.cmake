# Build FNA3D for iOS targeting pure SDL3 Metal GPU (no OpenGL, no macOS 10.9 target override).
include("${CMAKE_CURRENT_LIST_DIR}/MojoShader.cmake")

add_library(FNA3D SHARED
    "${FNA3D_DIR}/src/FNA3D.c"
    "${FNA3D_DIR}/src/FNA3D_Driver_SDL.c"
    "${FNA3D_DIR}/src/FNA3D_Image.c"
    "${FNA3D_DIR}/src/FNA3D_PipelineCache.c"
    "${FNA3D_DIR}/src/FNA3D_Tracing.c"
)

target_include_directories(FNA3D PUBLIC
    "${FNA3D_DIR}/include"
    "${FNA3D_DIR}/src"
    "${FNA3D_DIR}/MojoShader"
    "${SDL3_INCLUDE_DIRS}"
)

target_compile_definitions(FNA3D PRIVATE
    FNA3D_DRIVER_SDL=1
    USE_SDL3=1
    SDL_setenv=SDL_setenv_unsafe
)

target_compile_options(FNA3D PRIVATE -std=gnu99 -Wall -Wno-strict-aliasing)

target_link_libraries(FNA3D PRIVATE
    mojoshader
    SDL3-shared
    objc
    "-framework Foundation"
    "-framework Metal"
    "-framework QuartzCore"
)

set_target_properties(FNA3D PROPERTIES
    OUTPUT_NAME "FNA3D"
    INSTALL_NAME_DIR "@rpath"
    MACOSX_RPATH ON
)
