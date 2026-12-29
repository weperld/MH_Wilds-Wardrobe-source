// 시험용 가짜 python.exe: 받은 인자를 찍고, 줄을 천천히 찍다가 끝난다. 스크립트 이름에 따라 동작을 바꾼다.
#include <windows.h>
#include <stdio.h>
#include <wchar.h>
int wmain(int argc, wchar_t** argv) {
    int i, slow = 0, code = 0;
    for (i = 0; i < argc; i++) {
        char u[2048]; WideCharToMultiByte(CP_UTF8, 0, argv[i], -1, u, sizeof(u), NULL, NULL);
        printf("arg%d=%s\n", i, u);
        if (wcsstr(argv[i], L"wardrobe_sync.py")) slow = 6;      // 동기화: 3초쯤
        if (wcsstr(argv[i], L"wardrobe_check.py")) code = 7;    // 점검: 실패 코드로 끝남
        if (wcsstr(argv[i], L"wardrobe_clean.py")) slow = 30;   // 정리: 15초쯤 (끊김 시험용)
    }
    fflush(stdout);
    HANDLE in = GetStdHandle(STD_INPUT_HANDLE);
    printf("stdin_type=%lu\n", GetFileType(in)); fflush(stdout);
    for (i = 0; i < slow; i++) { printf("line %d 한글\n", i); fflush(stdout); Sleep(500); }
    fprintf(stderr, "stderr line\n");
    return code;
}
