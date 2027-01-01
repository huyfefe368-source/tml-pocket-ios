set(FNA3D_DIR "${LIBS_DIR}/FNA3D")

add_library(mojoshader STATIC
    "${FNA3D_DIR}/MojoShader/mojoshader.c"
    "${FNA3D_DIR}/MojoShader/mojoshader_effects.c"
    "${FNA3D_DIR}/MojoShader/mojoshader_common.c"
    "${FNA3D_DIR}/MojoShader/mojoshader_sdlgpu.c"
    "${FNA3D_DIR}/MojoShader/profiles/mojoshader_profile_common.c"
    "${FNA3D_DIR}/MojoShader/profiles/mojoshader_profile_spirv.c"
    "${FNA3D_DIR}/MojoShader/profiles/mojoshader_profile_metal.c"
)

target_include_directories(mojoshader PUBLIC
    "${FNA3D_DIR}/MojoShader"
    "${SDL3_INCLUDE_DIRS}"
)

target_compile_definitions(mojoshader PUBLIC
    USE_SDL3=1
    MOJOSHADER_NO_VERSION_INCLUDE=1
    MOJOSHADER_USE_SDL_STDLIB=1
    MOJOSHADER_EFFECT_SUPPORT=1
    MOJOSHADER_DEPTH_CLIPPING=1
    MOJOSHADER_FLIP_RENDERTARGET=1
    MOJOSHADER_XNA4_VERTEX_TEXTURES=1
    SUPPORT_PROFILE_ARB1=0
    SUPPORT_PROFILE_ARB1_NV=0
    SUPPORT_PROFILE_BYTECODE=0
    SUPPORT_PROFILE_D3D=0
    SUPPORT_PROFILE_HLSL=0
    SUPPORT_PROFILE_GLSL=0
    SUPPORT_PROFILE_GLSL120=0
    SUPPORT_PROFILE_GLSLES=0
    SUPPORT_PROFILE_GLSLES3=0
    SUPPORT_PROFILE_GLSPIRV=0
    SUPPORT_PROFILE_METAL=1
)
