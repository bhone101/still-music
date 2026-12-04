#define WIN32_LEAN_AND_MEAN
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#include <windows.h>
#include <shellapi.h>
#include <stdlib.h>
#include <wchar.h>

typedef int (__cdecl *PythonMain)(int, wchar_t **);

static int failed(const wchar_t *message) {
    MessageBoxW(NULL, message, L"Still Music", MB_OK | MB_ICONERROR);
    return 1;
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE previous, PWSTR command, int show) {
    (void)instance;
    (void)previous;
    (void)command;
    (void)show;

    static wchar_t directory[32768];
    static wchar_t python[32768];
    static wchar_t script[32768];
    const DWORD length = GetModuleFileNameW(NULL, directory, 32768);
    if (!length || length > 32730) return failed(L"The application path is too long.");
    wchar_t *separator = wcsrchr(directory, L'\\');
    if (!separator) return failed(L"The application directory could not be found.");
    separator[1] = 0;
    wcscpy(python, directory);
    wcscat(python, L"python313.dll");
    wcscpy(script, directory);
    wcscat(script, L"app\\main.py");

    SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
    HMODULE runtime = LoadLibraryExW(python, NULL, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!runtime) return failed(L"The Python runtime is missing. Extract the whole Still Music folder before opening it.");
    PythonMain run = (PythonMain)GetProcAddress(runtime, "Py_Main");
    if (!run) return failed(L"The Python runtime is incompatible.");

    int argc;
    LPWSTR *incoming = CommandLineToArgvW(GetCommandLineW(), &argc);
    if (!incoming || !argc) return failed(L"The application command line could not be read.");
    wchar_t **argv = calloc((size_t)argc + 2, sizeof(*argv));
    if (!argv) {
        LocalFree(incoming);
        return failed(L"The application could not allocate memory.");
    }
    argv[0] = incoming[0];
    argv[1] = script;
    for (int i = 1; i < argc; ++i) argv[i + 1] = incoming[i];
    const int smoke = argc > 1 && wcscmp(incoming[1], L"--smoke-test") == 0;
    const int result = run(argc + 1, argv);
    free(argv);
    LocalFree(incoming);
    if (result && !smoke) {
        return failed(L"Still Music could not start. Check that all files were extracted.");
    }
    return result;
}
