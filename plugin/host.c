// 시험용: 게임 대신 플러그인을 불러서 초기화하고 정해진 시간 동안 살아 있는다
#include <windows.h>
#include <stdio.h>
#include <stdbool.h>
typedef struct { int major, minor, patch; const char* game_name; } V;
int wmain(int argc, wchar_t** argv) {
    int secs = argc > 1 ? _wtoi(argv[1]) : 5;
    HMODULE m = LoadLibraryW(L"reframework\\plugins\\wardrobe_runner.dll");
    if (!m) { printf("load failed %lu\n", GetLastError()); return 2; }
    void (*rv)(V*) = (void(*)(V*))GetProcAddress(m, "reframework_plugin_required_version");
    bool (*init)(const void*) = (bool(*)(const void*))GetProcAddress(m, "reframework_plugin_initialize");
    if (!rv || !init) { printf("exports missing\n"); return 3; }
    V v = {9,9,9,"x"}; rv(&v);
    printf("required %d.%d.%d game=%s\n", v.major, v.minor, v.patch, v.game_name ? v.game_name : "(null)");
    printf("init %d\n", (int)init(NULL)); fflush(stdout);
    Sleep(secs * 1000);
    return 0;
}
