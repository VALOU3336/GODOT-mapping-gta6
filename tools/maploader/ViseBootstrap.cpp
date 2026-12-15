#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <filesystem>
#include <string>

namespace {
DWORD WINAPI start_vise(void* context) {
    wchar_t current[32768]{};
    const DWORD length = GetModuleFileNameW(static_cast<HMODULE>(context), current, 32768);
    if (!length || length >= 32768) return 1;
    const auto root = std::filesystem::path(current).parent_path().parent_path();
    const auto dll = root / L"vise_core.dll";
    const auto core = LoadLibraryExW(dll.c_str(), nullptr,
                                    LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
    if (!core) return 2;
    using Bootstrap = int (*)(const wchar_t*);
    const auto bootstrap = reinterpret_cast<Bootstrap>(GetProcAddress(core, "vise_core_bootstrap"));
    if (!bootstrap || !bootstrap(root.c_str())) {
        FreeLibrary(core);
        return 3;
    }
    return 0;
}
}

BOOL WINAPI DllMain(HINSTANCE dll, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(dll);
        return QueueUserWorkItem(start_vise, dll, WT_EXECUTEDEFAULT);
    }
    return TRUE;
}