# Patch pinned RotatingArtDev/SDL3 for iOS:
# 1. Opt-in A15+ (MTLGPUFamilyApple8) lossy Metal texture compression for sampled RGBA8 textures >= 16384 px.
# 2. Keep UIKit software keyboard textField focusable (1x1 alpha=0.02 instead of hidden=YES).

if(TML_IOS_CHECK_ONLY)
    foreach(pair IN ITEMS "src/video/uikit/SDL_uikitevents.m|tmlPumpDeadline"
                          "src/gpu/metal/SDL_gpu_metal.m|TML_IOS_FIRST_PRESENT displayed count="
                          "src/video/uikit/SDL_uikitviewcontroller.m|TML_IOS_IME implicit keyboard suppressed"
                          "src/gpu/metal/SDL_gpu_metal.m|TML_IOS_NO_DRAWABLE")
        string(REPLACE "|" ";" pair "${pair}")
        list(GET pair 0 path)
        list(GET pair 1 anchor)
        file(STRINGS "${path}" matches REGEX "${anchor}" LIMIT_COUNT 1)
        if(NOT matches)
            message(FATAL_ERROR "External SDL3 checkout lacks required launcher patches. In a local copy of the pinned SDL3 tree, run cmake -P '${CMAKE_CURRENT_LIST_FILE}', then point TML_SDL3_SOURCE_DIR at the patched copy.")
        endif()
    endforeach()
    return()
endif()

set(METAL_FILE "src/gpu/metal/SDL_gpu_metal.m")
if(NOT EXISTS "${METAL_FILE}")
    message(FATAL_ERROR "PatchSdl3Ios: ${METAL_FILE} not found")
endif()

file(READ "${METAL_FILE}" METAL_CONTENT)
string(FIND "${METAL_CONTENT}" "TML_IOS_COMPRESS_TEXTURES" METAL_PATCHED)
if(METAL_PATCHED EQUAL -1)
    set(TEXTURE_ANCHOR "    texture = [renderer->device newTextureWithDescriptor:textureDescriptor];")
    string(FIND "${METAL_CONTENT}" "${TEXTURE_ANCHOR}" TEXTURE_POS)
    if(TEXTURE_POS EQUAL -1)
        message(FATAL_ERROR "PatchSdl3Ios: Metal texture creation anchor not found in ${METAL_FILE}")
    endif()
    set(TEXTURE_PATCH [=[#if TARGET_OS_IOS && !TARGET_OS_SIMULATOR
    if (SDL_GetHintBoolean("TML_IOS_COMPRESS_TEXTURES", false) &&
        createinfo->type == SDL_GPU_TEXTURETYPE_2D &&
        createinfo->usage == SDL_GPU_TEXTUREUSAGE_SAMPLER &&
        textureDescriptor.pixelFormat == MTLPixelFormatRGBA8Unorm &&
        (Uint64)createinfo->width * createinfo->height >= 16384 &&
        [renderer->device supportsFamily:MTLGPUFamilyApple8]) {
        textureDescriptor.compressionType = MTLTextureCompressionTypeLossy;
    }
#endif
    texture = [renderer->device newTextureWithDescriptor:textureDescriptor];
#if TARGET_OS_IOS && !TARGET_OS_SIMULATOR
    if (!texture && textureDescriptor.compressionType == MTLTextureCompressionTypeLossy) {
        textureDescriptor.compressionType = MTLTextureCompressionTypeLossless;
        texture = [renderer->device newTextureWithDescriptor:textureDescriptor];
    }
#endif]=])
    string(REPLACE "${TEXTURE_ANCHOR}" "${TEXTURE_PATCH}" METAL_CONTENT "${METAL_CONTENT}")
    file(WRITE "${METAL_FILE}" "${METAL_CONTENT}")
    message(STATUS "Patched SDL_gpu_metal.m with A15+ lossy Metal texture compression")
endif()

set(UIKIT_FILE "src/video/uikit/SDL_uikitviewcontroller.m")
if(NOT EXISTS "${UIKIT_FILE}")
    message(FATAL_ERROR "PatchSdl3Ios: ${UIKIT_FILE} not found")
endif()

file(READ "${UIKIT_FILE}" UIKIT_CONTENT)
string(FIND "${UIKIT_CONTENT}" "TML_IOS_KEYBOARD_RESPONDER" UIKIT_PATCHED)
if(UIKIT_PATCHED EQUAL -1)
    set(KEYBOARD_ANCHOR "    textField.hidden = YES;")
    string(FIND "${UIKIT_CONTENT}" "${KEYBOARD_ANCHOR}" KEYBOARD_POS)
    if(KEYBOARD_POS EQUAL -1)
        message(FATAL_ERROR "PatchSdl3Ios: UIKit keyboard textField anchor not found in ${UIKIT_FILE}")
    endif()
    set(KEYBOARD_PATCH [=[    /* TML_IOS_KEYBOARD_RESPONDER */
    textField.frame = CGRectMake(0, 0, 1, 1);
    textField.alpha = 0.02;
    textField.accessibilityElementsHidden = YES;]=])
    string(REPLACE "${KEYBOARD_ANCHOR}" "${KEYBOARD_PATCH}" UIKIT_CONTENT "${UIKIT_CONTENT}")
    file(WRITE "${UIKIT_FILE}" "${UIKIT_CONTENT}")
    message(STATUS "Patched SDL_uikitviewcontroller.m keyboard responder for iOS")
endif()

# Record one requested and one actually presented drawable per swapchain.
# A successful submit alone does not establish that the compositor displayed it.
file(READ "${METAL_FILE}" PRESENT_CONTENT)
string(FIND "${PRESENT_CONTENT}" "TML_IOS_FIRST_PRESENT" PRESENT_PATCHED)
if(PRESENT_PATCHED EQUAL -1)
    set(PRESENT_FIELD_ANCHOR "    Uint32 frameCounter;")
    set(PRESENT_RESET_ANCHOR "    windowData->frameCounter = 0;")
    set(PRESENT_CALL_ANCHOR "            [metalCommandBuffer->handle presentDrawable:windowData->drawable];")
    foreach(ANCHOR IN ITEMS PRESENT_FIELD_ANCHOR PRESENT_RESET_ANCHOR PRESENT_CALL_ANCHOR)
        string(FIND "${PRESENT_CONTENT}" "${${ANCHOR}}" POS)
        if(POS EQUAL -1)
            message(FATAL_ERROR "PatchSdl3Ios: missing ${ANCHOR} in ${METAL_FILE}")
        endif()
    endforeach()
    string(REPLACE "${PRESENT_FIELD_ANCHOR}" "${PRESENT_FIELD_ANCHOR}\n#if TARGET_OS_IOS && !TARGET_OS_SIMULATOR\n    bool tmlIosPresentRequested;\n#endif" PRESENT_CONTENT "${PRESENT_CONTENT}")
    string(REPLACE "${PRESENT_RESET_ANCHOR}" "${PRESENT_RESET_ANCHOR}\n#if TARGET_OS_IOS && !TARGET_OS_SIMULATOR\n    windowData->tmlIosPresentRequested = false;\n#endif" PRESENT_CONTENT "${PRESENT_CONTENT}")
    set(PRESENT_CALL_PATCH [=[#if TARGET_OS_IOS && !TARGET_OS_SIMULATOR
            if (windowData->drawable && !windowData->tmlIosPresentRequested) {
                windowData->tmlIosPresentRequested = true;
                SDL_Log("TML_IOS_FIRST_PRESENT requested");
                [windowData->drawable addPresentedHandler:^(id<MTLDrawable> drawable) {
                    SDL_Log("TML_IOS_FIRST_PRESENT displayed");
                }];
            }
#endif
            [metalCommandBuffer->handle presentDrawable:windowData->drawable];]=])
    string(REPLACE "${PRESENT_CALL_ANCHOR}" "${PRESENT_CALL_PATCH}" PRESENT_CONTENT "${PRESENT_CONTENT}")
    file(WRITE "${METAL_FILE}" "${PRESENT_CONTENT}")
    message(STATUS "Patched Metal swapchain first-present diagnostics")
endif()

# Extend, rather than skip, an SDL checkout already patched by build 17.
file(READ "${METAL_FILE}" PRESENT_CONTENT)
string(FIND "${PRESENT_CONTENT}" "tmlIosPresentCount" COUNT_PATCHED)
if(COUNT_PATCHED EQUAL -1)
    set(COUNT_FIELD_ANCHOR "    bool tmlIosPresentRequested;")
    set(COUNT_RESET_ANCHOR "    windowData->tmlIosPresentRequested = false;")
    set(COUNT_CALL_ANCHOR "            if (windowData->drawable && !windowData->tmlIosPresentRequested) {")
    foreach(ANCHOR IN ITEMS COUNT_FIELD_ANCHOR COUNT_RESET_ANCHOR COUNT_CALL_ANCHOR)
        string(FIND "${PRESENT_CONTENT}" "${${ANCHOR}}" POS)
        if(POS EQUAL -1)
            message(FATAL_ERROR "PatchSdl3Ios: missing ${ANCHOR} in ${METAL_FILE}")
        endif()
    endforeach()
    string(REPLACE "${COUNT_FIELD_ANCHOR}" "${COUNT_FIELD_ANCHOR}\n    Uint32 tmlIosPresentCount;" PRESENT_CONTENT "${PRESENT_CONTENT}")
    string(REPLACE "${COUNT_RESET_ANCHOR}" "${COUNT_RESET_ANCHOR}\n    windowData->tmlIosPresentCount = 0;" PRESENT_CONTENT "${PRESENT_CONTENT}")
    set(COUNT_CALL [=[            if (windowData->drawable) {
                const Uint32 count = ++windowData->tmlIosPresentCount;
                if (count == 2 || count == 60 || count % 300 == 0) {
                    SDL_Log("TML_IOS_FIRST_PRESENT submitted count=%u", (unsigned)count);
                    [windowData->drawable addPresentedHandler:^(id<MTLDrawable> drawable) {
                        SDL_Log("TML_IOS_FIRST_PRESENT displayed count=%u", (unsigned)count);
                    }];
                }
            }
]=])
    string(REPLACE "${COUNT_CALL_ANCHOR}" "${COUNT_CALL}${COUNT_CALL_ANCHOR}" PRESENT_CONTENT "${PRESENT_CONTENT}")
    file(WRITE "${METAL_FILE}" "${PRESENT_CONTENT}")
    message(STATUS "Patched Metal swapchain sampled presentation counters")
endif()

# nextDrawable may legitimately return nil, e.g. across a display transition.
# Return SDL's documented "success + no texture" rather than enqueueing a nil
# Metal drawable and reporting a usable texture container to the FNA3D blit.
file(READ "${METAL_FILE}" ACQUIRE_CONTENT)
string(FIND "${ACQUIRE_CONTENT}" "TML_IOS_NO_DRAWABLE" ACQUIRE_PATCHED)
if(ACQUIRE_PATCHED EQUAL -1)
    set(ACQUIRE_ANCHOR "        windowData->drawable = [windowData->layer nextDrawable];")
    string(FIND "${ACQUIRE_CONTENT}" "${ACQUIRE_ANCHOR}" POS)
    if(POS EQUAL -1)
        message(FATAL_ERROR "PatchSdl3Ios: missing nextDrawable in ${METAL_FILE}")
    endif()
    set(ACQUIRE_CHECK [=[
        // TML_IOS_NO_DRAWABLE: *texture is already NULL on entry.
        if (!windowData->drawable) {
            windowData->texture.handle = nil;
            if (swapchainTextureWidth) {
                *swapchainTextureWidth = 0;
            }
            if (swapchainTextureHeight) {
                *swapchainTextureHeight = 0;
            }
            return true;
        }]=])
    string(REPLACE "${ACQUIRE_ANCHOR}" "${ACQUIRE_ANCHOR}\n${ACQUIRE_CHECK}" ACQUIRE_CONTENT "${ACQUIRE_CONTENT}")
    file(WRITE "${METAL_FILE}" "${ACQUIRE_CONTENT}")
    message(STATUS "Patched Metal temporary drawable loss handling")
endif()

# SDL2 compatibility can activate text events as soon as a window is created.
# That is not an explicit user request to display the software keyboard.
file(READ "${UIKIT_FILE}" IME_CONTENT)
string(FIND "${IME_CONTENT}" "TML_IOS_EXPLICIT_IME" IME_PATCHED)
if(IME_PATCHED EQUAL -1)
    set(IME_ANCHOR "- (bool)startTextInput\n{\n    textFieldFocused = YES;")
    string(FIND "${IME_CONTENT}" "${IME_ANCHOR}" IME_POS)
    if(IME_POS EQUAL -1)
        message(FATAL_ERROR "PatchSdl3Ios: UIKit startTextInput anchor not found")
    endif()
    set(IME_PATCH [=[- (bool)startTextInput
{
    /* TML_IOS_EXPLICIT_IME: SDL2/FNA can initialize text input without
       editing a field. Permit text event registration but not first responder. */
    if (!SDL_GetHintBoolean("TML_IOS_EXPLICIT_IME", true)) {
        if (!textFieldFocused) {
            SDL_Log("TML_IOS_IME implicit keyboard suppressed");
        }
        return true;
    }
    SDL_Log("TML_IOS_IME explicit UIKit responder requested");
    textFieldFocused = YES;]=])
    string(REPLACE "${IME_ANCHOR}" "${IME_PATCH}" IME_CONTENT "${IME_CONTENT}")
    # setTextFieldProperties also calls becomeFirstResponder directly when
    # SDL considers text input active; prevent that parallel implicit path.
    set(IME_PROPERTIES_ANCHOR [=[    if (SDL_TextInputActive(window)) {
        [textField becomeFirstResponder];
    }]=])
    set(IME_PROPERTIES_PATCH [=[    if (SDL_TextInputActive(window) &&
        SDL_GetHintBoolean("TML_IOS_EXPLICIT_IME", true)) {
        [textField becomeFirstResponder];
    }]=])
    set(IME_STOP_ANCHOR "- (bool)stopTextInput\n{\n    textFieldFocused = NO;")
    set(IME_STOP_PATCH [=[- (bool)stopTextInput
{
    if (SDL_GetHint("TML_IOS_EXPLICIT_IME")) {
        SDL_SetHint("TML_IOS_EXPLICIT_IME", "0");
    }
    textFieldFocused = NO;]=])
    foreach(ANCHOR IN ITEMS IME_PROPERTIES_ANCHOR IME_STOP_ANCHOR)
        string(FIND "${IME_CONTENT}" "${${ANCHOR}}" POS)
        if(POS EQUAL -1)
            message(FATAL_ERROR "PatchSdl3Ios: missing ${ANCHOR} in ${UIKIT_FILE}")
        endif()
    endforeach()
    string(REPLACE "${IME_PROPERTIES_ANCHOR}" "${IME_PROPERTIES_PATCH}" IME_CONTENT "${IME_CONTENT}")
    string(REPLACE "${IME_STOP_ANCHOR}" "${IME_STOP_PATCH}" IME_CONTENT "${IME_CONTENT}")
    file(WRITE "${UIKIT_FILE}" "${IME_CONTENT}")
    message(STATUS "Patched UIKit explicit software keyboard policy")
endif()

# Do not let a continuous stream of UIKit sources starve FNA.Update/Draw.
set(EVENT_FILE "src/video/uikit/SDL_uikitevents.m")
file(READ "${EVENT_FILE}" EVENTS)
if(NOT EVENTS MATCHES "tmlPumpDeadline")
    string(REPLACE "    SInt32 result;" "    SInt32 result;\n    const CFTimeInterval tmlPumpDeadline = CFAbsoluteTimeGetCurrent() + 0.003;"
           EVENTS "${EVENTS}")
    string(REPLACE "while (result == kCFRunLoopRunHandledSource);"
           "while (result == kCFRunLoopRunHandledSource && CFAbsoluteTimeGetCurrent() < tmlPumpDeadline);"
           EVENTS "${EVENTS}")
    string(REGEX MATCHALL "tmlPumpDeadline" MATCHES_FOUND "${EVENTS}")
    list(LENGTH MATCHES_FOUND MATCH_COUNT)
    if(NOT MATCH_COUNT EQUAL 3)
        message(FATAL_ERROR "PatchSdl3Ios: unexpected UIKit event pump")
    endif()
    file(WRITE "${EVENT_FILE}" "${EVENTS}")
endif()
