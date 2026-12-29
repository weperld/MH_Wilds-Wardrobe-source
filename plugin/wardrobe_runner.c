/*
 * wardrobe_runner — 옷장(Wardrobe) 실행 플러그인 (REFramework plugin)
 *
 * 하는 일은 하나: 옷장 스크립트가 요청 파일을 쓰면, 정해진 옷장 도구(동기화·정리·점검·모두 지우기) 중
 * 하나를 실행하고, 진행 상태를 파일로 알린다. 게임 메모리나 REFramework 의 기능은 전혀 쓰지 않는다.
 *
 *   요청  reframework/data/wardrobe/run_request.json   {"action": "sync", "id": 12}
 *   상태  reframework/data/wardrobe/run_status.json    {"state": "running", "action": "sync", "id": 12, ...}
 *   기록  reframework/data/wardrobe/run_log.txt        실행한 도구가 화면에 찍는 글 (UTF-8)
 *
 * 실행할 수 있는 것은 아래 표(ACTIONS)에 적힌 것뿐이다. 요청 파일에서 읽는 것은 action 이름과 id 숫자뿐이고,
 * 요청 파일의 다른 내용은 실행 명령에 들어가지 않는다 (아무 명령이나 실행하는 통로가 되지 않게).
 *
 *   도구     <게임>/reframework/wardrobe_tool/<스크립트>.py
 *   Python   <게임>/reframework/wardrobe_tool/python/python.exe   (꾸러미에 함께 들어 있는 것만 씀)
 */
#define WIN32_LEAN_AND_MEAN
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#define COBJMACROS
#include <windows.h>
#include <initguid.h>
#include <shellapi.h>
#include <shlobj.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <wchar.h>

#define RUNNER_VERSION 3
#define POLL_MS 250

/* ---- REFramework 플러그인 규격 (include/reframework/API.h 에서 필요한 부분만) ---- */
typedef struct {
    int major;
    int minor;
    int patch;
    const char* game_name;
} REFrameworkPluginVersion;

/* ---- 실행할 수 있는 것 (이 표가 전부) ---- */
typedef struct {
    const char* name;       /* 요청 파일의 action */
    const wchar_t* script;  /* wardrobe_tool 안의 스크립트. NULL = 프로그램을 실행하지 않는 동작 */
    const wchar_t* args;    /* 스크립트 뒤에 붙는 고정 인자 (게임 폴더는 항상 첫 인자로 따로 붙음) */
} Action;

static const Action ACTIONS[] = {
    { "sync",      L"wardrobe_sync.py",  L"--from-game" },
    { "clean",     L"wardrobe_clean.py", L"--apply --from-game" },
    { "check",     L"wardrobe_check.py", L"--from-game" },
    { "remove",    L"wardrobe_clean.py", L"--remove-all --from-game" },
    { "report",    L"wardrobe_report.py", L"--from-game" },   /* 문제 보고용 묶음(zip) 만들기 */
    { "open_mods", NULL, NULL },   /* 탐색기로 wardrobe_tool/Mods 폴더 열기 */
    { "open_report", NULL, NULL }, /* 탐색기로 data/wardrobe/report 폴더 열기 */
    { "shortcut",  NULL, NULL },   /* 바탕 화면에 게임 밖 관리 화면(Wardrobe Manager)의 바로 가기 만들기 */
    { "ping",      NULL, NULL },   /* 플러그인이 있는지 확인용: 상태 파일의 pong 에 id 를 적는다 */
};
#define N_ACTIONS (sizeof(ACTIONS) / sizeof(ACTIONS[0]))

/* ---- 상태 ---- */
static wchar_t g_game[1024], g_data[1100], g_tool[1100];
static wchar_t g_req[1200], g_status[1200], g_status_tmp[1200], g_log[1200], g_python[1200];
static HANDLE g_thread = NULL;
static volatile LONG g_started = 0;

static struct {
    char state[16];     /* idle / running / done / failed */
    char action[16];
    char note[48];      /* 실패·특이 사항 (영문 코드. 화면 글은 스크립트가 붙임) */
    long long id;       /* 마지막으로 처리한 요청의 id */
    long long pong;     /* 마지막 ping 의 id */
    long long start, end;   /* 유닉스 시각(초) */
    unsigned long pid;
    unsigned long long ctime;   /* 실행한 프로그램의 시작 시각(FILETIME). 게임을 다시 켠 뒤 같은 프로그램인지 확인용 */
    long long boot;     /* 이 플러그인이 뜬 시각 = 게임을 켠 시각 (스크립트가 '게임을 켠 직후'인지 아는 데 씀) */
    long exit_code;
    long long sc_id;    /* 마지막 바로 가기 만들기 요청의 id 와 결과(1 = 만듦) */
    int sc_ok;
    char game[24];      /* 게임 실행 파일의 판 (만든 시각-크기). 동기화가 카탈로그에 적은 값과 다르면 스크립트가 '게임이 업데이트됨'으로 본다 */
} S;

static HANDLE g_proc = NULL;

static long long now_unix(void) {
    FILETIME ft; ULARGE_INTEGER u;
    GetSystemTimeAsFileTime(&ft);
    u.LowPart = ft.dwLowDateTime; u.HighPart = ft.dwHighDateTime;
    return (long long)(u.QuadPart / 10000000ULL) - 11644473600LL;
}

static BOOL file_exists(const wchar_t* p) {
    DWORD a = GetFileAttributesW(p);
    return a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY);
}

/* 파일이 마지막으로 쓰인 뒤 지난 시간(밀리초). 알 수 없으면 아주 큰 값 */
static unsigned long long file_age_ms(const wchar_t* p) {
    WIN32_FILE_ATTRIBUTE_DATA d; FILETIME now; ULARGE_INTEGER a, b;
    if (!GetFileAttributesExW(p, GetFileExInfoStandard, &d)) return ~0ULL;
    GetSystemTimeAsFileTime(&now);
    a.LowPart = d.ftLastWriteTime.dwLowDateTime; a.HighPart = d.ftLastWriteTime.dwHighDateTime;
    b.LowPart = now.dwLowDateTime; b.HighPart = now.dwHighDateTime;
    return b.QuadPart > a.QuadPart ? (b.QuadPart - a.QuadPart) / 10000ULL : 0;
}

/* 작은 파일을 통째로 읽는다 (최대 cap-1 바이트). 읽은 길이, 실패하면 -1 */
static int read_small(const wchar_t* path, char* buf, int cap) {
    HANDLE h = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, 0, NULL);
    DWORD n = 0;
    if (h == INVALID_HANDLE_VALUE) return -1;
    if (!ReadFile(h, buf, (DWORD)(cap - 1), &n, NULL)) { CloseHandle(h); return -1; }
    CloseHandle(h);
    buf[n] = 0;
    return (int)n;
}

/* 게임 실행 파일의 머리글에서 만든 시각과 크기를 읽는다 (wardrobe_convert.py 의 game_build 와 같은 값). 읽지 못하면 빈 글자 */
static void read_game_build(void) {
    static unsigned char h[4096];
    wchar_t exe[1024];
    DWORD o, n = GetModuleFileNameW(NULL, exe, 1000), got = 0;
    HANDLE f;
    S.game[0] = 0;
    if (n == 0 || n >= 1000) return;
    f = CreateFileW(exe, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, 0, NULL);
    if (f == INVALID_HANDLE_VALUE) return;
    if (!ReadFile(f, h, sizeof(h), &got, NULL) || got != sizeof(h)) got = 0;
    CloseHandle(f);
    if (!got || h[0] != 'M' || h[1] != 'Z') return;
    memcpy(&o, h + 60, 4);
    if (o > sizeof(h) - 84 || memcmp(h + o, "PE\0\0", 4) != 0) return;
    {
        DWORD stamp, size;
        memcpy(&stamp, h + o + 8, 4);
        memcpy(&size, h + o + 80, 4);
        snprintf(S.game, sizeof(S.game), "%08lx-%08lx", (unsigned long)stamp, (unsigned long)size);
    }
}

/* 상태 파일 쓰기: 임시 이름으로 다 쓴 뒤 제자리로 바꿔서, 읽는 쪽이 반쯤 쓰인 파일을 보지 않게 한다 */
static void write_status(void) {
    char buf[640];
    int n = snprintf(buf, sizeof(buf),
        "{\"runner\": %d, \"state\": \"%s\", \"action\": \"%s\", \"id\": %lld, \"pong\": %lld, \"note\": \"%s\", "
        "\"start\": %lld, \"end\": %lld, \"exit\": %ld, \"pid\": %lu, \"ctime\": \"%llu\", \"boot\": %lld, \"alive\": %lld, \"game\": \"%s\", \"sc_id\": %lld, \"sc_ok\": %d}\n",
        RUNNER_VERSION, S.state, S.action, S.id, S.pong, S.note, S.start, S.end, S.exit_code, S.pid, S.ctime, S.boot, now_unix(), S.game, S.sc_id, S.sc_ok);
    HANDLE h;
    DWORD w = 0;
    int i;
    if (n <= 0 || n >= (int)sizeof(buf)) return;
    h = CreateFileW(g_status_tmp, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) return;
    WriteFile(h, buf, (DWORD)n, &w, NULL);
    CloseHandle(h);
    for (i = 0; i < 20; i++) {   /* 읽는 쪽이 잠깐 잡고 있으면 조금 뒤 다시 */
        if (MoveFileExW(g_status_tmp, g_status, MOVEFILE_REPLACE_EXISTING)) return;
        Sleep(15);
    }
}

/* JSON 에서 "key" 의 문자열 값을 꺼낸다 (요청·상태 파일처럼 단순한 한 겹짜리 전용) */
static BOOL json_str(const char* js, const char* key, char* out, int cap) {
    char pat[40];
    const char* p;
    int i = 0;
    snprintf(pat, sizeof(pat), "\"%s\"", key);
    p = strstr(js, pat);
    if (!p) return FALSE;
    p += strlen(pat);
    while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n') p++;
    if (*p != ':') return FALSE;
    p++;
    while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n') p++;
    if (*p != '"') return FALSE;
    p++;
    while (*p && *p != '"' && i < cap - 1) out[i++] = *p++;
    out[i] = 0;
    return *p == '"';
}

/* JSON 에서 "key" 의 숫자 값 (정수 부분만). 따옴표로 싸인 숫자도 읽는다 */
static BOOL json_u64(const char* js, const char* key, unsigned long long* out) {
    char pat[40];
    const char* p;
    unsigned long long v = 0;
    int digits = 0;
    snprintf(pat, sizeof(pat), "\"%s\"", key);
    p = strstr(js, pat);
    if (!p) return FALSE;
    p += strlen(pat);
    while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n') p++;
    if (*p != ':') return FALSE;
    p++;
    while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n' || *p == '"') p++;
    while (*p >= '0' && *p <= '9' && digits < 20) { v = v * 10 + (unsigned long long)(*p - '0'); p++; digits++; }
    if (!digits) return FALSE;
    *out = v;
    return TRUE;
}

static unsigned long long proc_ctime(HANDLE h) {
    FILETIME c, e, k, u; ULARGE_INTEGER v;
    if (!GetProcessTimes(h, &c, &e, &k, &u)) return 0;
    v.LowPart = c.dwLowDateTime; v.HighPart = c.dwHighDateTime;
    return v.QuadPart;
}

static void set_note(const char* s) { snprintf(S.note, sizeof(S.note), "%s", s); }

/* 정해진 도구 하나를 실행한다. 출력은 run_log.txt 로, 창은 띄우지 않는다. */
static BOOL spawn(const Action* a) {
    wchar_t script[1300], cmd[4200];
    SECURITY_ATTRIBUTES sa;
    HANDLE hlog = INVALID_HANDLE_VALUE, hnul = INVALID_HANDLE_VALUE;
    HANDLE inherit[2];
    STARTUPINFOEXW si;
    PROCESS_INFORMATION pi;
    SIZE_T asz = 0;
    LPPROC_THREAD_ATTRIBUTE_LIST al = NULL;
    BOOL ok = FALSE;
    char note[48];

    _snwprintf(script, 1300, L"%ls\\%ls", g_tool, a->script); script[1299] = 0;
    if (!file_exists(g_python)) { set_note("no_python"); return FALSE; }
    if (!file_exists(script)) { set_note("no_script"); return FALSE; }

    /* -X utf8: 글자를 UTF-8 로, -u: 한 줄 찍을 때마다 바로 기록 파일에 쓰기 */
    _snwprintf(cmd, 4200, L"\"%ls\" -X utf8 -u \"%ls\" \"%ls\" %ls", g_python, script, g_game, a->args ? a->args : L"");
    cmd[4199] = 0;

    sa.nLength = sizeof(sa); sa.lpSecurityDescriptor = NULL; sa.bInheritHandle = TRUE;
    hlog = CreateFileW(g_log, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, &sa, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    hnul = CreateFileW(L"NUL", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, &sa, OPEN_EXISTING, 0, NULL);
    if (hlog == INVALID_HANDLE_VALUE || hnul == INVALID_HANDLE_VALUE) { set_note("no_log"); goto done; }

    /* 게임이 열어 둔 다른 파일까지 물려받지 않도록, 물려줄 핸들을 이 둘로 한정한다 */
    InitializeProcThreadAttributeList(NULL, 1, 0, &asz);
    al = (LPPROC_THREAD_ATTRIBUTE_LIST)HeapAlloc(GetProcessHeap(), 0, asz);
    if (!al || !InitializeProcThreadAttributeList(al, 1, 0, &asz)) { set_note("attr_failed"); goto done; }
    inherit[0] = hlog; inherit[1] = hnul;
    if (!UpdateProcThreadAttribute(al, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, inherit, sizeof(inherit), NULL, NULL)) { set_note("attr_failed"); goto done2; }

    ZeroMemory(&si, sizeof(si));
    si.StartupInfo.cb = sizeof(si);
    si.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
    si.StartupInfo.hStdInput = hnul;
    si.StartupInfo.hStdOutput = hlog;
    si.StartupInfo.hStdError = hlog;
    si.lpAttributeList = al;
    ZeroMemory(&pi, sizeof(pi));

    /* 게임보다 낮은 우선순위로 (게임이 버벅이지 않게) */
    if (!CreateProcessW(g_python, cmd, NULL, NULL, TRUE,
            CREATE_NO_WINDOW | EXTENDED_STARTUPINFO_PRESENT | BELOW_NORMAL_PRIORITY_CLASS | CREATE_UNICODE_ENVIRONMENT,
            NULL, g_tool, &si.StartupInfo, &pi)) {
        snprintf(note, sizeof(note), "spawn_failed_%lu", (unsigned long)GetLastError());
        set_note(note);
        goto done2;
    }
    CloseHandle(pi.hThread);
    g_proc = pi.hProcess;
    S.pid = pi.dwProcessId;
    S.ctime = proc_ctime(pi.hProcess);
    ok = TRUE;
done2:
    DeleteProcThreadAttributeList(al);
done:
    if (al) HeapFree(GetProcessHeap(), 0, al);
    if (hlog != INVALID_HANDLE_VALUE) CloseHandle(hlog);
    if (hnul != INVALID_HANDLE_VALUE) CloseHandle(hnul);
    return ok;
}

static void finish(DWORD code) {
    S.exit_code = (long)code;
    S.end = now_unix();
    snprintf(S.state, sizeof(S.state), "%s", code == 0 ? "done" : "failed");
    if (code != 0 && !S.note[0]) set_note("exit_nonzero");
    if (g_proc) { CloseHandle(g_proc); g_proc = NULL; }
    write_status();
}

/* 바탕 화면에 'Wardrobe Manager' 바로 가기를 만든다 (같은 이름이 있으면 덮어씀). 가리키는 것은 꾸러미에 든 Python 과 관리 화면 도구뿐이다 */
static int make_shortcut(void) {
    static wchar_t exe[1300], arg[1400], ico[1300], lnk[MAX_PATH + 40], desk[MAX_PATH];
    IShellLinkW* sl = NULL;
    IPersistFile* pf = NULL;
    int ok = 0;
    HRESULT ci;
    _snwprintf(exe, 1300, L"%ls\\python\\pythonw.exe", g_tool); exe[1299] = 0;
    _snwprintf(arg, 1400, L"-X utf8 \"%ls\\wardrobe_manager.py\"", g_tool); arg[1399] = 0;
    _snwprintf(ico, 1300, L"%ls\\wardrobe.ico", g_tool); ico[1299] = 0;
    if (!file_exists(exe) || FAILED(SHGetFolderPathW(NULL, CSIDL_DESKTOPDIRECTORY, NULL, 0, desk))) return 0;
    _snwprintf(lnk, MAX_PATH + 40, L"%ls\\Wardrobe Manager.lnk", desk); lnk[MAX_PATH + 39] = 0;
    ci = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    if (SUCCEEDED(CoCreateInstance(&CLSID_ShellLink, NULL, CLSCTX_INPROC_SERVER, &IID_IShellLinkW, (void**)&sl)) && sl) {
        IShellLinkW_SetPath(sl, exe);
        IShellLinkW_SetArguments(sl, arg);
        IShellLinkW_SetWorkingDirectory(sl, g_tool);
        IShellLinkW_SetDescription(sl, L"Wardrobe Manager");
        if (file_exists(ico)) IShellLinkW_SetIconLocation(sl, ico, 0);
        if (SUCCEEDED(IShellLinkW_QueryInterface(sl, &IID_IPersistFile, (void**)&pf)) && pf) {
            ok = SUCCEEDED(IPersistFile_Save(pf, lnk, TRUE)) && file_exists(lnk);
            IPersistFile_Release(pf);
        }
        IShellLinkW_Release(sl);
    }
    if (SUCCEEDED(ci)) CoUninitialize();
    return ok;
}

static void handle_request(void) {
    char js[512], act[24];
    unsigned long long id = 0;
    const Action* a = NULL;
    size_t i;
    int n = read_small(g_req, js, sizeof(js));
    if (n < 0) return;
    if (n == 0 || !json_str(js, "action", act, sizeof(act))) {
        /* 아직 쓰는 중일 수 있다: 생긴 지 2초가 안 됐으면 다음 차례에 다시 읽고, 오래됐으면 버린다 */
        if (file_age_ms(g_req) > 2000) DeleteFileW(g_req);
        return;
    }
    DeleteFileW(g_req);    /* 한 번 읽은 요청은 지운다 (같은 요청을 두 번 실행하지 않게) */
    json_u64(js, "id", &id);
    for (i = 0; i < N_ACTIONS; i++) if (strcmp(ACTIONS[i].name, act) == 0) { a = &ACTIONS[i]; break; }
    if (!a) return;        /* 표에 없는 요청은 무시 */

    if (strcmp(a->name, "ping") == 0) {
        S.pong = (long long)id;
        write_status();
        return;
    }
    if (strcmp(a->name, "open_mods") == 0) {
        wchar_t mods[1300];
        _snwprintf(mods, 1300, L"%ls\\Mods", g_tool); mods[1299] = 0;
        CreateDirectoryW(mods, NULL);
        ShellExecuteW(NULL, L"open", mods, NULL, NULL, SW_SHOWNORMAL);
        return;
    }
    if (strcmp(a->name, "shortcut") == 0) {
        S.sc_ok = make_shortcut();
        S.sc_id = (long long)id;
        write_status();
        return;
    }
    if (strcmp(a->name, "open_report") == 0) {
        wchar_t rep[1300];
        _snwprintf(rep, 1300, L"%ls\\report", g_data); rep[1299] = 0;
        CreateDirectoryW(rep, NULL);
        ShellExecuteW(NULL, L"open", rep, NULL, NULL, SW_SHOWNORMAL);
        return;
    }
    if (g_proc) return;    /* 이미 하나가 돌고 있으면 새 요청은 받지 않는다 */

    snprintf(S.action, sizeof(S.action), "%s", a->name);
    S.id = (long long)id;
    S.note[0] = 0;
    S.start = now_unix(); S.end = 0; S.exit_code = 0; S.pid = 0; S.ctime = 0;
    if (spawn(a)) {
        snprintf(S.state, sizeof(S.state), "running");
        write_status();
    } else {
        S.end = now_unix();
        S.exit_code = -1;
        snprintf(S.state, sizeof(S.state), "failed");
        write_status();
    }
}

/* 게임을 다시 켰을 때: 지난번 상태가 '진행 중'으로 남아 있으면, 그 프로그램이 아직 돌고 있는지 본다.
   돌고 있으면 이어서 지켜보고, 아니면 '끊김'으로 정리한다 (잠금이 풀리지 않고 남는 일이 없게). */
static void recover(void) {
    char js[700], st[16];
    unsigned long long pid = 0, ct = 0, v = 0;
    snprintf(S.state, sizeof(S.state), "idle");
    if (read_small(g_status, js, sizeof(js)) > 0) {
        if (json_u64(js, "id", &v)) S.id = (long long)v;
        if (json_u64(js, "start", &v)) S.start = (long long)v;
        if (json_u64(js, "end", &v)) S.end = (long long)v;
        json_str(js, "action", S.action, sizeof(S.action));
        if (json_str(js, "state", st, sizeof(st))) {
            if (strcmp(st, "running") == 0) {
                HANDLE h = NULL;
                if (json_u64(js, "pid", &pid) && json_u64(js, "ctime", &ct) && pid && ct)
                    h = OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION, FALSE, (DWORD)pid);
                if (h && proc_ctime(h) == ct && WaitForSingleObject(h, 0) == WAIT_TIMEOUT) {
                    g_proc = h; S.pid = (unsigned long)pid; S.ctime = ct;
                    snprintf(S.state, sizeof(S.state), "running");
                } else {
                    if (h) CloseHandle(h);
                    snprintf(S.state, sizeof(S.state), "failed");
                    set_note("interrupted");
                    S.exit_code = -1;
                    if (!S.end) S.end = now_unix();
                }
            } else if (strcmp(st, "done") == 0 || strcmp(st, "failed") == 0) {
                snprintf(S.state, sizeof(S.state), "%s", st);
                json_str(js, "note", S.note, sizeof(S.note));
                if (json_u64(js, "exit", &v)) S.exit_code = (long)v;
            }
        }
    }
    write_status();
}

static DWORD WINAPI worker(LPVOID arg) {
    int beat = 0;
    (void)arg;
    CreateDirectoryW(g_data, NULL);
    S.boot = now_unix();
    read_game_build();
    recover();
    for (;;) {
        if (g_proc) {
            if (WaitForSingleObject(g_proc, POLL_MS) == WAIT_OBJECT_0) {
                DWORD code = 1;
                GetExitCodeProcess(g_proc, &code);
                finish(code);
            }
        } else {
            Sleep(POLL_MS);
        }
        if (file_exists(g_req)) handle_request();
        if (++beat >= 20) { beat = 0; write_status(); }   /* 5초마다 '살아 있음' 시각을 새로 적는다 */
    }
    return 0;
}

static BOOL setup_paths(void) {
    wchar_t* p;
    DWORD n = GetModuleFileNameW(NULL, g_game, 1000);
    if (n == 0 || n >= 1000) return FALSE;
    p = wcsrchr(g_game, L'\\');
    if (!p) return FALSE;
    *p = 0;
    _snwprintf(g_data, 1100, L"%ls\\reframework\\data\\wardrobe", g_game);
    _snwprintf(g_tool, 1100, L"%ls\\reframework\\wardrobe_tool", g_game);
    _snwprintf(g_req, 1200, L"%ls\\run_request.json", g_data);
    _snwprintf(g_status, 1200, L"%ls\\run_status.json", g_data);
    _snwprintf(g_status_tmp, 1200, L"%ls\\run_status.json.tmp", g_data);
    _snwprintf(g_log, 1200, L"%ls\\run_log.txt", g_data);
    _snwprintf(g_python, 1200, L"%ls\\python\\python.exe", g_tool);
    return TRUE;
}

static BOOL start(void) {
    if (InterlockedCompareExchange(&g_started, 1, 0) != 0) return TRUE;
    if (!setup_paths()) return FALSE;
    g_thread = CreateThread(NULL, 0, worker, NULL, 0, NULL);
    return g_thread != NULL;
}

/* ---- REFramework 가 부르는 두 함수 ---- */
__declspec(dllexport) void reframework_plugin_required_version(REFrameworkPluginVersion* version) {
    /* REFramework 의 기능을 쓰지 않으므로 가장 낮은 판을 요구한다 (어느 REFramework 판에서나 읽히게). 게임 이름도 가리지 않는다. */
    version->major = 1;
    version->minor = 0;
    version->patch = 0;
    version->game_name = NULL;
}

__declspec(dllexport) bool reframework_plugin_initialize(const void* param) {
    (void)param;
    return start() ? true : false;
}

BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, LPVOID reserved) {
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) DisableThreadLibraryCalls(inst);
    return TRUE;
}
