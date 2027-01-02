// Linux integration harness. Exercise the production host contract with the
// installed desktop CoreCLR, without starting UIKit or invoking Terraria.
#include "../../native/src/ios_coreclr.cpp"

extern "C" int tml_ios_is_jit_enabled() { return 0; }
extern "C" uint64_t tml_ios_available_memory_bytes() { return 0; }
extern "C" void tml_pocket_managed_log(int, const char* line) { fprintf(stderr, "%s\n", line); }

int main(int argc, char** argv) {
    if (argc != 5) return 2;
    const std::string bundle = argv[1];
    char fields[384];
    if (!tml_read_mod_header(argv[4], fields, sizeof fields) ||
        strcmp(fields, "PocketProbe\n0.1\n2026.9.3.1") || tml_read_mod_header(argv[4], fields, 3)) return 8;
    const auto truncated = bundle + "/truncated.tmod";
    fs::copy_file(argv[4], truncated);
    fs::resize_file(truncated, fs::file_size(truncated) - 1);
    if (tml_read_mod_header(truncated.c_str(), fields, sizeof fields)) return 9;
    puts("PASS tmod metadata, short buffer and truncated package rejection");
    setenv("TML_IOS_REQUIRE_JIT", "1", 1);
    if (check_runtime_mode(resolve_effective_interp_mode(bundle, 0))) return 3;
    unsetenv("TML_IOS_REQUIRE_JIT");
    // There must be no fallback to the hybrid VM or its CoreLib.
    if (ensure_coreclr_initialized(bundle, 3) ||
        !strstr(tml_ios_last_error(), "Missing interpreter System.Private.CoreLib.dll")) return 12;
    fs::create_directories(bundle + "/runtime/interp");
    fs::create_symlink(bundle + "/runtime/bcl/System.Private.CoreLib.dll",
                       bundle + "/runtime/interp/System.Private.CoreLib.dll");
    if (ensure_coreclr_initialized(bundle, 3) ||
        !strstr(tml_ios_last_error(), "dlopen(libcoreclr-interp.dylib) failed") ||
        !getenv("TML_IOS_NOJIT") || strcmp(getenv("DOTNET_InterpMode"), "3")) return 10;
    if (ensure_coreclr_initialized(bundle, 0) ||
        !strstr(tml_ios_last_error(), "dlopen(libcoreclr.dylib) failed")) return 4;
    if (getenv("TML_IOS_NOJIT") || strcmp(getenv("DOTNET_InterpMode"), "0")) return 11;
    puts("PASS missing interpreter diagnostic and reset to RyuJIT");
    fs::create_symlink(argv[2], bundle + "/Frameworks/libcoreclr.dylib");
    if (!ensure_coreclr_initialized(bundle, 0)) return 5;
    if (check_runtime_mode(3) || !check_runtime_mode(0)) return 6;
    const std::string probe = bundle + "/launcher/Runtime.dll";
    const char* warm[] = {"--warm"};
    unsigned int warmCode = 1;
    if (g_execute_assembly(g_host_handle, g_domain_id, 1, warm, probe.c_str(), &warmCode) != 0 || warmCode != 0)
        return 13;
    setenv("TML_RENDER_RESOLUTION_PERCENT", "65", 1);
    auto values = game_arguments(argv[3], "/Game Files/Thế giới/Content", "/Save Dir", "/Save Dir/Mods");
    values.push_back(argv[4]);
    std::vector<const char*> args;
    for (const auto& value : values) args.push_back(value.c_str());
    unsigned int code = 1;
    int hr = g_execute_assembly(g_host_handle, g_domain_id, static_cast<int>(args.size()), args.data(), probe.c_str(), &code);
    fprintf(stderr, "coreclr_execute_assembly hr=%d code=%u\n", hr, code);
    return hr == 0 && code == 0 ? 0 : 7;
}
