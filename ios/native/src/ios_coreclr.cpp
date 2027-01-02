#include "ios_host.h"

#define SDL_MAIN_HANDLED
#include <SDL3/SDL_main.h>
#include <SDL3/SDL_log.h>
#include <SDL3/SDL_hints.h>

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <strings.h>
#include <dlfcn.h>
#include <filesystem>
#include <mutex>
#include <string>
#include <unordered_set>
#include <unistd.h>
#include <vector>

namespace fs = std::filesystem;

namespace {

using CoreClrInitializeFn = int (*)(
    const char* exePath,
    const char* appDomainFriendlyName,
    int propertyCount,
    const char** propertyKeys,
    const char** propertyValues,
    void** hostHandle,
    unsigned int* domainId);

using CoreClrExecuteAssemblyFn = int (*)(
    void* hostHandle,
    unsigned int domainId,
    int argc,
    const char** argv,
    const char* managedAssemblyPath,
    unsigned int* exitCode);

using CoreClrErrorWriterFn = void (*)(const char* message);
using CoreClrSetErrorWriterFn = int (*)(CoreClrErrorWriterFn errorWriter);

struct TmlHostRuntimeContract {
    size_t size;
    void* context;
    size_t (*get_runtime_property)(
        const char* key,
        char* value_buffer,
        size_t value_buffer_size,
        void* contract_context);
    bool (*bundle_probe)(const char* path, int64_t* offset, int64_t* size, int64_t* compressed_size);
    const void* (*pinvoke_override)(const char* library_name, const char* entry_point_name);
    bool (*external_assembly_probe)(const char* path, void** data_start, int64_t* size);
    bool (*get_native_code_data)(const void* context, void* data);
};

std::mutex g_mutex;
std::string g_last_error;
std::string g_bcl_dir;
TmlHostRuntimeContract g_host_contract{};
void* g_coreclr_lib = nullptr;
void* g_host_handle = nullptr;
int g_initialized_interp_mode = -1;
bool g_initialized_cecil = false;
unsigned int g_domain_id = 0;
CoreClrExecuteAssemblyFn g_execute_assembly = nullptr;

// Forward only our SDL Metal presentation markers into the persistent launcher
// log; retain the existing SDL log sink for all other messages.
SDL_LogOutputFunction g_previous_sdl_log = nullptr;
void* g_previous_sdl_log_userdata = nullptr;
bool g_sdl_log_installed = false;

void SDLCALL ios_sdl_log(void* userdata, int category, SDL_LogPriority priority, const char* message) {
    if (message && (std::strncmp(message, "TML_IOS_FIRST_PRESENT", 21) == 0 ||
                    std::strncmp(message, "TML_IOS_IME", 11) == 0)) {
        tml_pocket_managed_log(4, message);
    }
    if (g_previous_sdl_log) g_previous_sdl_log(userdata, category, priority, message);
}

void install_sdl_log_diagnostics() {
    if (g_sdl_log_installed) return;
    SDL_GetLogOutputFunction(&g_previous_sdl_log, &g_previous_sdl_log_userdata);
    SDL_SetLogOutputFunction(ios_sdl_log, g_previous_sdl_log_userdata);
    g_sdl_log_installed = true;
}

void coreclr_error_writer(const char* message) {
    if (message && *message) {
        tml_pocket_managed_log(6, (std::string("[CoreCLR] ") + message).c_str());
    }
}

size_t host_get_runtime_property(
    const char* key,
    char* value_buffer,
    size_t value_buffer_size,
    void* contract_context) {
    if (!key || !contract_context) {
        return static_cast<size_t>(-1);
    }
    if (std::strcmp(key, "SYSTEM_CORELIB_DIRECTORY") != 0) {
        tml_pocket_managed_log(4, (std::string("[iOS CoreCLR] Contract queried unknown key: ") + key).c_str());
        return static_cast<size_t>(-1);
    }
    const auto* dir = static_cast<const std::string*>(contract_context);
    if (value_buffer == nullptr) {
        tml_pocket_managed_log(4, (std::string("[iOS CoreCLR] Contract queried SYSTEM_CORELIB_DIRECTORY -> ") + *dir).c_str());
    }
    size_t needed = dir->size() + 1;
    if (value_buffer != nullptr && value_buffer_size >= needed) {
        std::memcpy(value_buffer, dir->c_str(), needed);
        tml_pocket_managed_log(4, (std::string("[iOS CoreCLR] Contract returned SYSTEM_CORELIB_DIRECTORY -> ") + *dir).c_str());
    }
    return needed;
}

void set_error(std::string msg) {
    std::lock_guard lock(g_mutex);
    g_last_error = std::move(msg);
    if (!g_last_error.empty()) {
        tml_pocket_managed_log(6, g_last_error.c_str());
    }
}

void collect_dlls(const fs::path& dir, std::unordered_set<std::string>& seen, std::string& tpa) {
    std::error_code ec;
    if (!fs::exists(dir, ec) || !fs::is_directory(dir, ec)) {
        return;
    }
    for (const auto& entry : fs::directory_iterator(dir, ec)) {
        if (!entry.is_regular_file(ec)) {
            continue;
        }
        auto ext = entry.path().extension().string();
        if (ext != ".dll" && ext != ".DLL") {
            continue;
        }
        auto fname = entry.path().filename().string();
        if (!seen.insert(fname).second) {
            continue;
        }
        if (!tpa.empty()) {
            tpa.push_back(':');
        }
        tpa += entry.path().string();
    }
}

int resolve_effective_interp_mode(const std::string& app_bundle_dir, int requested_mode) {
    (void)app_bundle_dir;
    if (requested_mode != 0) {
        return requested_mode;
    }
    int jit_flag = tml_ios_is_jit_enabled();
    if (jit_flag == 0) {
        tml_pocket_managed_log(
            4,
            "[iOS CoreCLR] Auto-enabling No-JIT interpreter mode (DOTNET_InterpMode=3; jit=0).");
        return 3;
    }
    return 0;
}

void preload_framework_dylibs(const std::string& frameworks_dir) {
    const char* libs[] = {
        "libSystem.Native.dylib",
        "libSystem.Globalization.Native.dylib",
        "libSystem.IO.Compression.Native.dylib",
        "libSystem.Net.Security.Native.dylib",
        "libSystem.Security.Cryptography.Native.Apple.dylib",
        "libSDL3.dylib",
        "libSDL2.dylib",
        "libFNA3D.dylib",
        "libFAudio.dylib"
    };
    for (const char* name : libs) {
        std::string full = frameworks_dir + "/" + name;
        void* handle = dlopen(full.c_str(), RTLD_NOW | RTLD_GLOBAL);
        if (!handle) {
            std::string rpath = std::string("@rpath/") + name;
            handle = dlopen(rpath.c_str(), RTLD_NOW | RTLD_GLOBAL);
        }
        if (handle && std::strcmp(name, "libFNA3D.dylib") == 0) {
            // Capture driver selection before FNA installs its managed callbacks.
            using Log = void (*)(const char*);
            using Hook = void (*)(Log, Log, Log);
            auto hook = reinterpret_cast<Hook>(dlsym(handle, "FNA3D_HookLogFunctions"));
            if (hook) {
                hook([](const char* s) { tml_pocket_managed_log(4, s); },
                     [](const char* s) { tml_pocket_managed_log(5, s); },
                     [](const char* s) { tml_pocket_managed_log(6, s); });
            }
        }
        if (!handle) {
            const char* detail = dlerror();
            std::string msg = std::string("[iOS CoreCLR] Optional preload note for ") + name + ": " + (detail ? detail : "not found");
            tml_pocket_managed_log(4, msg.c_str());
        }
    }
}

bool use_cecil_patcher(int interp_mode) {
    if (interp_mode != 0) {
        return true;
    }
    const char* native_mm = getenv("TML_IOS_NATIVE_MONOMOD");
    return !(native_mm != nullptr && native_mm[0] == '1');
}

bool check_runtime_mode(int mode) {
    const char* require_jit = getenv("TML_IOS_REQUIRE_JIT");
    if (require_jit && std::strcmp(require_jit, "1") == 0 && mode != 0) {
        set_error("RyuJIT requested but unavailable. Start with a supported debugger or choose Auto for limited interpreter mode.");
        return false;
    }
    if (g_initialized_interp_mode >= 0 &&
        (mode != g_initialized_interp_mode || use_cecil_patcher(mode) != g_initialized_cecil)) {
        set_error("CoreCLR mode changed after initialization. Restart the app before changing JIT or detour mode.");
        return false;
    }
    return true;
}

bool ensure_coreclr_initialized(const std::string& app_bundle_dir, int interp_mode) {
    if (g_host_handle != nullptr && g_execute_assembly != nullptr) {
        return true;
    }

    std::string frameworks_dir = app_bundle_dir + "/Frameworks";
    std::string bcl_dir = app_bundle_dir + "/runtime/bcl";
    const bool interpreted = interp_mode != 0;
    const std::string vm = interpreted ? "libcoreclr-interp.dylib" : "libcoreclr.dylib";
    const std::string corelib_dir = interpreted ? app_bundle_dir + "/runtime/interp" : bcl_dir;
    std::error_code corelib_ec;
    bool corelib_exists = fs::is_regular_file(corelib_dir + "/System.Private.CoreLib.dll", corelib_ec);
    if (interpreted && !corelib_exists) {
        set_error("Missing interpreter System.Private.CoreLib.dll");
        return false;
    }
    std::string launcher_dir = app_bundle_dir + "/launcher";
    std::string monomod_dir = launcher_dir + "/MonoMod.iOS";
    std::string host_dll = launcher_dir + "/MobileLauncher.Host.dll";

    if (!fs::exists(host_dll)) {
        set_error("Missing managed host assembly: " + host_dll);
        return false;
    }

    // CoreCLR runtime configuration via environment variables (must be set before coreclr_initialize).
    setenv("DOTNET_EnableDiagnostics", "0", 1);
    setenv("DOTNET_ReadyToRun", "0", 1);
    setenv("DOTNET_TieredCompilation", "0", 1);
    setenv("DOTNET_InterpMode", std::to_string(interp_mode).c_str(), 1);
#if defined(__APPLE__)
    // Even interpreted methods need native entry thunks. Their allocator depends
    // on the process capability, independently of the managed execution mode.
    const bool use_jit_thunks = tml_ios_is_jit_enabled() > 0;
    setenv("TML_IOS_USE_JIT_THUNKS", use_jit_thunks ? "1" : "0", 1);
    tml_pocket_managed_log(4, use_jit_thunks
        ? "[iOS CoreCLR] Generating thunks with the CoreCLR JIT allocator"
        : "[iOS CoreCLR] Using signed thunk templates");
#endif
    if (interp_mode != 0) {
        setenv("TML_IOS_NOJIT", "1", 1);
    } else {
        unsetenv("TML_IOS_NOJIT");
    }
    if (getenv("DOTNET_EnableWriteXorExecute") == nullptr) {
        setenv("DOTNET_EnableWriteXorExecute", "1", 1);
    }
    setenv("DOTNET_Thread_DefaultStackSize", "800000", 1); // 8 MiB for WorldGen / modded stacks

    // Apply Jetsam-aware GC memory conservation before CoreCLR boots if not overridden.
    if (getenv("DOTNET_GCConserveMemory") == nullptr) {
        uint64_t avail_bytes = tml_ios_available_memory_bytes();
        const char* conserve = (avail_bytes > 0 && avail_bytes < 2500ULL * 1024ULL * 1024ULL) ? "7" : "5";
        setenv("DOTNET_GCConserveMemory", conserve, 1);
    }

    // Inform SDL3 that our UIKit AppDelegate owns main() before FNA initializes SDL.
    SDL_SetMainReady();

    tml_pocket_managed_log(4, "[iOS CoreCLR] Loading framework dependencies");
    // Both VMs statically link their engine. Do not expose the other engine's
    // getJit symbol through RTLD_GLOBAL or fall back to a different runtime.
    preload_framework_dylibs(frameworks_dir);
    install_sdl_log_diagnostics();
    tml_pocket_managed_log(4, ("[iOS CoreCLR] Loading " + vm).c_str());
    g_coreclr_lib = dlopen((frameworks_dir + "/" + vm).c_str(), RTLD_NOW | RTLD_GLOBAL);
    if (!g_coreclr_lib) {
        const char* detail = dlerror();
        set_error("dlopen(" + vm + ") failed: " + (detail ? detail : "unknown"));
        return false;
    }

    auto init_fn = reinterpret_cast<CoreClrInitializeFn>(dlsym(g_coreclr_lib, "coreclr_initialize"));
    auto exec_fn = reinterpret_cast<CoreClrExecuteAssemblyFn>(dlsym(g_coreclr_lib, "coreclr_execute_assembly"));
    auto set_err_writer = reinterpret_cast<CoreClrSetErrorWriterFn>(dlsym(g_coreclr_lib, "coreclr_set_error_writer"));
    if (!init_fn || !exec_fn) {
        set_error(vm + " is missing coreclr_initialize or coreclr_execute_assembly");
        return false;
    }
    if (set_err_writer) {
        set_err_writer(coreclr_error_writer);
    }

    // Build TPA list: MonoMod.iOS first, then launcher, then BCL.
    // Whenever Cecil pre-patching is active (default for both No-JIT and RyuJIT on iOS),
    // keep MonoMod.RuntimeDetour.dll out of TPA so the cached Cecil-patched copy loads instead.
    bool cecil_patch = use_cecil_patcher(interp_mode);
    std::unordered_set<std::string> seen;
    if (cecil_patch) {
        seen.insert("MonoMod.RuntimeDetour.dll");
    }
    std::string tpa;
    if (interpreted) collect_dlls(corelib_dir, seen, tpa);
    collect_dlls(monomod_dir, seen, tpa);
    collect_dlls(launcher_dir, seen, tpa);
    collect_dlls(bcl_dir, seen, tpa);

    if (tpa.empty()) {
        set_error("No BCL or launcher assemblies found under " + bcl_dir);
        return false;
    }

    g_bcl_dir = corelib_dir;
    g_host_contract = {};
    g_host_contract.size = sizeof(TmlHostRuntimeContract);
    g_host_contract.context = &g_bcl_dir;
    g_host_contract.get_runtime_property = host_get_runtime_property;
    char contract_ptr[32];
    std::snprintf(contract_ptr, sizeof(contract_ptr), "0x%llx",
                  static_cast<unsigned long long>(reinterpret_cast<uintptr_t>(&g_host_contract)));

    // Keep monomod_dir out of APP_PATHS when Cecil pre-patching is active so CoreCLR cannot
    // eagerly load unpatched MonoMod.iOS/MonoMod.RuntimeDetour.dll before our patched cache.
    std::string app_paths = cecil_patch
        ? (launcher_dir + ":" + bcl_dir)
        : (launcher_dir + ":" + monomod_dir + ":" + bcl_dir);
    if (interpreted) app_paths = corelib_dir + ":" + app_paths;
    std::string native_dirs = frameworks_dir + ":" + app_bundle_dir;

    const char* prop_keys[] = {
        "HOST_RUNTIME_CONTRACT",
        "TRUSTED_PLATFORM_ASSEMBLIES",
        "APP_PATHS",
        "APP_NI_PATHS",
        "NATIVE_DLL_SEARCH_DIRECTORIES",
        "System.GC.Server",
        "System.Globalization.Invariant"
    };
    const char* prop_vals[] = {
        contract_ptr,
        tpa.c_str(),
        app_paths.c_str(),
        app_paths.c_str(),
        native_dirs.c_str(),
        "false",
        "false"
    };

    tml_pocket_managed_log(4, ("[iOS CoreCLR] Initializing CoreCLR (interp_mode=" + std::to_string(interp_mode) +
                               ", jit=" + std::to_string(tml_ios_is_jit_enabled()) +
                               ", tpa_assemblies=" + std::to_string(seen.size()) +
                               ", corelib_exists=" + std::to_string(corelib_exists ? 1 : 0) +
                               ", err_writer=" + std::to_string(set_err_writer ? 1 : 0) + ")").c_str());

    int hr = init_fn(
        host_dll.c_str(),
        "tMLPocket",
        static_cast<int>(sizeof(prop_keys) / sizeof(prop_keys[0])),
        prop_keys,
        prop_vals,
        &g_host_handle,
        &g_domain_id);

    if (hr < 0 || g_host_handle == nullptr) {
        char buf[128];
        std::snprintf(buf, sizeof(buf), "coreclr_initialize failed with HRESULT 0x%08X", static_cast<unsigned>(hr));
        set_error(buf);
        return false;
    }

    g_initialized_interp_mode = interp_mode;
    g_initialized_cecil = cecil_patch;
    g_execute_assembly = exec_fn;
    tml_pocket_managed_log(4, "[iOS CoreCLR] coreclr_initialize succeeded.");
    return true;
}

void configure_common_env(
    const std::string& app_bundle_dir,
    const std::string& docs_dir,
    const std::string& cache_dir,
    int interp_mode) {
    std::string userdata = docs_dir + "/userdata";
    std::error_code ec;
    fs::create_directories(userdata, ec);
    fs::create_directories(cache_dir, ec);

    setenv("TML_IOS", "1", 1);
    setenv("TML_ANDROID_GAME_ROOT", userdata.c_str(), 1);
    setenv("TML_ANDROID_CACHE", cache_dir.c_str(), 1);
    setenv("HOME", userdata.c_str(), 1);
    setenv("XDG_DATA_HOME", userdata.c_str(), 1);
    setenv("XDG_CONFIG_HOME", userdata.c_str(), 1);
    setenv("XDG_CACHE_HOME", cache_dir.c_str(), 1);
    setenv("TMPDIR", cache_dir.c_str(), 1);

    // SDL3 Metal + CoreAudio configuration for FNA/FNA3D/FAudio.
    // FNA3D's SDL_GPU driver registers as "SDLGPU" and aliases "Metal" -> SDLGPU + metal.
    setenv("FNA_PLATFORM_BACKEND", "SDL2", 1);
    setenv("FNA3D_FORCE_DRIVER", "Metal", 1);
    setenv("SDL_GPU_DRIVER", "metal", 1);
    setenv("FNA3D_MOJOSHADER_PROFILE", "metal", 1);
    // Enable SDL touch-to-mouse whenever MobileLauncher.Gameplay is inactive (Cecil mode or unbundled)
    // so direct menu/inventory/world taps always work alongside our native UIKit touch overlay.
    bool has_gameplay = fs::exists(app_bundle_dir + "/launcher/MobileLauncher.Gameplay.dll", ec);
    bool use_touch_mouse = use_cecil_patcher(interp_mode) || !has_gameplay;
    setenv("SDL_TOUCH_MOUSE_EVENTS", use_touch_mouse ? "1" : "0", 1);
    setenv("SDL_MOUSE_TOUCH_EVENTS", "0", 1);
    setenv("SDL_RETURN_KEY_HIDES_IME", "1", 1);
    setenv("SDL_AUDIODRIVER", "coreaudio", 1);
    if (getenv("SDL_AUDIO_DEVICE_SAMPLE_FRAMES") == nullptr) {
        setenv("SDL_AUDIO_DEVICE_SAMPLE_FRAMES", "1024", 1);
    }

    // Auto-enable A15+ lossy Metal texture compression on constrained RAM or Low-RAM preset.
    if (getenv("TML_IOS_COMPRESS_TEXTURES") == nullptr) {
        uint64_t avail_bytes = tml_ios_available_memory_bytes();
        const char* preset = getenv("TML_IOS_PERF_PRESET");
        if (!preset || !*preset) {
            preset = getenv("TML_PERF_PRESET");
        }
        bool low_preset = preset != nullptr &&
            (strcasecmp(preset, "low-end") == 0 || strcasecmp(preset, "Low-RAM") == 0);
        if ((avail_bytes > 0 && avail_bytes < 2500ULL * 1024ULL * 1024ULL) || low_preset) {
            setenv("TML_IOS_COMPRESS_TEXTURES", "1", 1);
            tml_pocket_managed_log(4, "[iOS CoreCLR] Auto-enabled TML_IOS_COMPRESS_TEXTURES=1 for constrained memory/preset.");
        }
    }
}

// Native setenv changes may be invisible to .NET after a self-test. Pass a
// complete, owned launch header each time, before the game's own arguments.
std::vector<std::string> game_arguments(const char* assembly, const char* content,
                                        const std::string& saves, const std::string& profile) {
    const char* scale = getenv("TML_RENDER_RESOLUTION_PERCENT");
    const char* fixed = getenv("TML_FIXED_2400_1080");
    return {"--ios-game-v1", assembly, content, scale ? scale : "100", fixed ? fixed : "0",
            "-savedirectory", saves, "-tmlsavedirectory", profile};
}

int execute_host(const std::string& app_bundle_dir, const std::vector<std::string>& values, int interp_mode) {
    std::vector<const char*> args;
    for (const auto& value : values) args.push_back(value.c_str());
    if (!ensure_coreclr_initialized(app_bundle_dir, interp_mode)) {
        return -1;
    }

    std::string host_dll = app_bundle_dir + "/launcher/MobileLauncher.Host.dll";
    unsigned int exit_code = 0;
    tml_pocket_managed_log(4, "[iOS CoreCLR] Entering MobileLauncher.Host");
    int hr = g_execute_assembly(
        g_host_handle,
        g_domain_id,
        static_cast<int>(args.size()),
        args.empty() ? nullptr : args.data(),
        host_dll.c_str(),
        &exit_code);

    if (hr < 0) {
        char buf[128];
        std::snprintf(buf, sizeof(buf), "coreclr_execute_assembly failed with HRESULT 0x%08X", static_cast<unsigned>(hr));
        set_error(buf);
        return -2;
    }
    return static_cast<int>(exit_code);
}

} // namespace

extern "C" {

__attribute__((visibility("default"))) int tml_ios_run_selftest(
    const char* app_bundle_dir,
    const char* docs_dir,
    const char* cache_dir,
    int interp_mode) {
    set_error("");
    if (!app_bundle_dir || !docs_dir || !cache_dir) {
        set_error("tml_ios_run_selftest received null path");
        return -1;
    }

    int effective_interp = resolve_effective_interp_mode(app_bundle_dir, interp_mode);
    if (!check_runtime_mode(effective_interp)) return -1;
    if (effective_interp != 0) {
        setenv("DOTNET_InterpMode", std::to_string(effective_interp).c_str(), 1);
        setenv("TML_IOS_NOJIT", "1", 1);
    } else {
        unsetenv("TML_IOS_NOJIT");
    }

    configure_common_env(app_bundle_dir, docs_dir, cache_dir, effective_interp);
    chdir(docs_dir);

    return execute_host(app_bundle_dir, {"--ios-selftest"}, effective_interp);
}

__attribute__((visibility("default"))) int tml_ios_launch_game(
    const char* app_bundle_dir,
    const char* docs_dir,
    const char* cache_dir,
    const char* tml_assembly_path,
    const char* terraria_content_dir,
    int interp_mode) {
    set_error("");
    if (!app_bundle_dir || !docs_dir || !cache_dir || !tml_assembly_path || !terraria_content_dir) {
        set_error("tml_ios_launch_game received null argument");
        return -1;
    }

    int effective_interp = resolve_effective_interp_mode(app_bundle_dir, interp_mode);
    if (!check_runtime_mode(effective_interp)) return -1;
    if (effective_interp != 0) {
        setenv("DOTNET_InterpMode", std::to_string(effective_interp).c_str(), 1);
        setenv("TML_IOS_NOJIT", "1", 1);
    } else {
        unsetenv("TML_IOS_NOJIT");
    }

    configure_common_env(app_bundle_dir, docs_dir, cache_dir, effective_interp);
    SDL_SetHint(SDL_HINT_ORIENTATIONS, "LandscapeLeft LandscapeRight");
    SDL_SetHint("TML_IOS_EXPLICIT_IME", "0");
    setenv("TML_TMODLOADER_ASSEMBLY", tml_assembly_path, 1);
    setenv("TML_ANDROID_CONTENT", terraria_content_dir, 1);
    std::string terraria_root = fs::path(terraria_content_dir).parent_path().string();
    setenv("TML_ANDROID_TERRARIA_ROOT", terraria_root.c_str(), 1);
    // Preserve launcher-selected mobile patches (e.g. "mobile-perf"); default to mobile-perf.
    if (getenv("TML_MOBILE_PATCHES") == nullptr) {
        setenv("TML_MOBILE_PATCHES", "mobile-perf", 1);
    }

    // Ensure SDL3 main-ready flag is set even if CoreCLR was already initialized earlier.
    SDL_SetMainReady();

    std::string work_dir = fs::path(tml_assembly_path).parent_path().string();
    chdir(work_dir.c_str());

    std::string save_dir = std::string(docs_dir) + "/userdata";
    // -savedirectory alone appends tModLoader/, hiding the launcher's Mods directory.
    std::string profile = save_dir;
    const char* legacy = getenv("TML_IOS_LEGACY_PROFILE");
    if (legacy && std::strcmp(legacy, "1") == 0) profile += "/tModLoader";
    const char* clean = getenv("TML_IOS_CLEAN_PROFILE");
    if (clean && std::strcmp(clean, "1") == 0) {
        profile = save_dir + "/clean-XXXXXX";
        if (!mkdtemp(profile.data())) {
            set_error("Could not create a clean profile. Check free storage.");
            return -1;
        }
    }
    auto args = game_arguments(tml_assembly_path, terraria_content_dir, save_dir, profile);
    return execute_host(app_bundle_dir, args, effective_interp);
}

__attribute__((visibility("default"))) int tml_ios_is_coreclr_initialized(void) {
    return (g_host_handle != nullptr && g_execute_assembly != nullptr) ? 1 : 0;
}

__attribute__((visibility("default"))) const char* tml_ios_last_error(void) {
    std::lock_guard lock(g_mutex);
    return g_last_error.c_str();
}

} // extern "C"
