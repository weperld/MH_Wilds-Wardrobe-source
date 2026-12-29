#!/usr/bin/env python3
"""옷장(Wardrobe) 빌드 스크립트.

  python3 build.py check     검사만: 도구 문법, Lua 제약, 화면 흉내 시험(tests/ui_mock.py)
  python3 build.py langscan  언어 표 빠짐 찾기: 화면 흉내를 src/lang 의 언어 표마다 돌려 표에 없는 화면 글을 보여 줌 (tests/lang_scan.py)
  python3 build.py dll       실행 플러그인 빌드 → build/wardrobe_runner.dll  (pip install ziglang 필요)
  python3 build.py devpkg    검사 → DLL → 개발용 꾸러미(관리자용 코드 포함, 버전 <버전>-dev) → Fluffy Mods 폴더
                             이 PC 는 이것을 모드 매니저로 설치해 쓴다 (DLL 이 바뀌었을 때도 이것으로)
  python3 build.py dev       빠른 반영: 검사 후 게임 폴더에 src/wardrobe.lua, tools/* 만 덮어씀 (스크립트만 바꿨을 때)
  python3 build.py release   배포용: 검사 → DLL → 관리자용 코드(--[[DEV]] … --[[/DEV]]) 잘라내기 → 잘라낸 것도 검사
                             → dist/Wardrobe Main <버전>.zip + dist/Wardrobe Runtime <실행용 판>.zip  (이 PC 의 모드 매니저에는 넣지 않음)
                             + build/public-source/  공개 저장소(MH_Wilds-Wardrobe-source)에 올릴 소스. 배포할 때마다 이것으로 바꾼다

꾸러미는 둘로 나뉜다 (2026-12-29). 넥서스는 실행 파일이 든 zip 을 사람이 볼 때까지 격리하므로(몇 주), 자주 바뀌는 것과 실행 파일을 나눈다:
  Wardrobe Main     스크립트·언어 표·도구(.py). 실행 파일을 절대 넣지 않는다 (make_pkgs 가 검사). 버전 = VERSION
  Wardrobe Runtime  Python, wardrobe_runner.dll, Wardrobe Manager.bat. 이 중 무엇이든 바뀔 때만 RUNTIME_VERSION 을 올리고 새로 올린다
  둘 다 modinfo.ini 의 NameAsBundle=Wardrobe 로 Fluffy 목록에서 한 묶음이 된다.

경로는 build.local.json (저장소에 올리지 않음) 에 적는다:
  { "game_dir": ".../MonsterHunterWilds", "fluffy_mods_dir": ".../Games/MonsterHunterWilds/Mods" }
Python 임베드 zip 은 vendor/python-*-embed-amd64.zip (저장소에 올리지 않음).
"""
import hashlib, json, os, py_compile, re, shutil, subprocess, sys, zipfile

ROOT = os.path.dirname(os.path.abspath(__file__))
VERSION = open(os.path.join(ROOT, "VERSION"), encoding="utf-8").read().strip()
RUNTIME_VERSION = open(os.path.join(ROOT, "RUNTIME_VERSION"), encoding="utf-8").read().strip()   # 실행용 꾸러미의 판
SRC_LUA = os.path.join(ROOT, "src", "wardrobe.lua")
TOOLS = ["wardrobe_sync.py", "wardrobe_convert.py", "wardrobe_clean.py", "wardrobe_check.py", "wardrobe_report.py", "vanilla_parts.json",
         "wardrobe_manager.py", "wardrobe_manager.html", "wardrobe.ico", "Wardrobe Manager.bat"]   # 게임 밖 관리 화면
RUNTIME_TOOLS = ["Wardrobe Manager.bat"]          # TOOLS 가운데 실행용 꾸러미에 넣는 것
EXEC_EXT = (".exe", ".dll", ".pyd", ".bat", ".cmd", ".ps1", ".vbs", ".js", ".msi", ".scr", ".com", ".zip", ".7z", ".rar")   # Wardrobe Main 에 있으면 안 되는 것
BUILD = os.path.join(ROOT, "build")
DIST = os.path.join(ROOT, "dist")
LOCAL_LIMIT = 200          # Lua 한 덩어리의 지역 변수 한도 (main chunk). 넘으면 스크립트가 아예 안 뜬다
DEV_OPEN, DEV_CLOSE = "--[[DEV]]", "--[[/DEV]]"
LANGS = sorted(f for f in os.listdir(os.path.join(ROOT, "src", "lang")) if f.endswith(".json") and f != "index.json")   # 언어 표 → reframework/data/wardrobe/lang/
# 언어 표 파일 하나 = 설정의 언어 드롭다운 항목 하나 (wardrobe.lua 의 CH.lang_list 가 게임에서 폴더를 훑는다).
# index.json 은 그 훑기(fs.glob)가 안 될 때 쓰는 목록이라 빌드가 LANGS 로 만들어 같이 넣는다.


def say(*a):
    print(*a, flush=True)


def fail(msg):
    say("실패:", msg)
    sys.exit(1)


def local_cfg():
    p = os.path.join(ROOT, "build.local.json")
    if not os.path.exists(p):
        return {}
    return json.load(open(p, encoding="utf-8"))


# ---------- 관리자용 코드 잘라내기 ----------
def strip_dev(text):
    """--[[DEV]] 줄부터 --[[/DEV]] 줄까지(둘 다 포함) 지운다. 짝이 안 맞으면 실패."""
    out, depth, n = [], 0, 0
    for i, ln in enumerate(text.split("\n"), 1):
        s = ln.strip()
        if s.startswith(DEV_OPEN):
            if depth:
                fail("%d줄: %s 안에 %s 가 또 있음" % (i, DEV_OPEN, DEV_OPEN))
            depth, n = 1, n + 1
            continue
        if s.startswith(DEV_CLOSE):
            if not depth:
                fail("%d줄: 짝 없는 %s" % (i, DEV_CLOSE))
            depth = 0
            continue
        if not depth:
            out.append(ln)
    if depth:
        fail("끝까지 닫히지 않은 %s" % DEV_OPEN)
    return "\n".join(out), n


# ---------- 검사 ----------
def check_lua(path, label):
    text = open(path, encoding="utf-8").read()
    strip_dev(text)                                    # 표시 짝 검사
    # 실제로 컴파일해 본다 (맨 바깥 지역 변수 200개 한도 등). 남은 자리는 지역 변수를 하나씩 더 붙여 가며 센다
    import lupa
    L = lupa.LuaRuntime()
    comp = L.eval('function(src) local fn, err = load(src, "wardrobe.lua"); return err end')
    err = comp(text)
    if err:
        fail("%s: 컴파일 오류 %s" % (label, err))
    room = 0
    while room < 10 and not comp("".join("local __x%d = 1\n" % i for i in range(room + 1)) + text):
        room += 1
    say("  %s: 컴파일 통과, 맨 바깥 지역 변수 남은 자리 %s개" % (label, room if room < 10 else "10+"))
    r = subprocess.run([sys.executable, os.path.join(ROOT, "tests", "ui_mock.py"), path], capture_output=True, text=True, timeout=600)
    out = r.stdout + r.stderr
    if r.returncode != 0:
        say(out[-3000:])
        fail("%s: 화면 흉내 시험이 중간에 멈춤" % label)
    probs = [int(x) for x in re.findall(r"문제 (\d+)", out)]
    addon = re.search(r"애드온 동작 (\d+) / (\d+)", out)
    cw = re.search(r"커서 경고 (\d+)", out)
    if not cw or cw.group(1) != "0":
        say("\n".join(ln for ln in out.split("\n") if "커서 경고" in ln))
        fail("%s: 커서만 옮기고 항목 없이 끝나는 칸이 있음 (게임에서 ImGui 경고가 뜸)" % label)
    if not probs or any(probs) or not addon or addon.group(1) != addon.group(2):
        say("\n".join(ln for ln in out.split("\n") if "요청:" not in ln)[:4000])
        fail("%s: 화면 흉내 시험에서 문제 발견" % label)
    say("  %s: 화면 흉내 시험 통과 (문제 %s, 애드온 %s/%s, 커서 경고 0)" % (label, "·".join(map(str, probs)), addon.group(1), addon.group(2)))


def check():
    say("[검사]")
    for f in TOOLS:
        if f.endswith(".py"):
            py_compile.compile(os.path.join(ROOT, "tools", f), doraise=True, cfile=os.path.join(BUILD, "pyc", f + "c"))
        elif f.endswith(".json"):
            json.load(open(os.path.join(ROOT, "tools", f), encoding="utf-8"))
    say("  도구 %d개 문법 통과" % len(TOOLS))
    check_langs()
    check_manager()
    check_lua(SRC_LUA, "src/wardrobe.lua")


def check_langs():
    """언어 표마다: name(드롭다운 이름) 글자, game(게임 표시 언어 번호) 정수 목록, strings 표. 한 게임 언어를 두 표가 가지면 실패."""
    owner = {11: "ko (코드 원문)"}
    for f in LANGS:
        d = json.load(open(os.path.join(ROOT, "src", "lang", f), encoding="utf-8"))
        if not (isinstance(d.get("name"), str) and d["name"].strip()):
            fail("언어 표 %s: \"name\" (드롭다운에 보일 이름) 이 없음" % f)
        if not (isinstance(d.get("game"), list) and all(isinstance(n, int) for n in d["game"])):
            fail("언어 표 %s: \"game\" (게임 표시 언어 번호 목록) 이 정수 목록이 아님" % f)
        if not isinstance(d.get("strings"), dict):
            fail("언어 표 %s: \"strings\" 가 없음" % f)
        for n in d["game"]:
            if n in owner:
                fail("언어 표 %s: 게임 언어 %d 을 %s 도 가지고 있음" % (f, n, owner[n]))
            owner[n] = f
    say("  언어 표 %d개 통과 (%s)" % (len(LANGS), ", ".join("%s=%s" % (f[:-5], json.load(open(os.path.join(ROOT, "src", "lang", f), encoding="utf-8"))["name"]) for f in LANGS)))


def check_manager():
    """게임 밖 관리 화면의 글이 언어 표에 다 있는지, 실행 파일(.bat)의 줄 끝이 Windows 식인지"""
    text = open(os.path.join(ROOT, "tools", "wardrobe_manager.html"), encoding="utf-8").read()
    keys = sorted(set(a or b for a, b in re.findall(r"""(?<![A-Za-z])T\((?:'([^']*)'|"([^"]*)")""", text)))
    for f in LANGS:
        s = json.load(open(os.path.join(ROOT, "src", "lang", f), encoding="utf-8"))["strings"]
        miss = [k for k in keys if k not in s]
        if miss:
            fail("언어 표 %s 에 관리 화면의 글 %d개가 없음: %s" % (f, len(miss), miss[:5]))
    bat = open(os.path.join(ROOT, "tools", "Wardrobe Manager.bat"), "rb").read()
    if bat.count(b"\n") != bat.count(b"\r\n") or any(c > 126 for c in bat):
        fail("Wardrobe Manager.bat 는 영문과 Windows 줄 끝(CRLF)만 써야 함")
    say("  게임 밖 관리 화면: 글 %d개가 언어 표에 모두 있음" % len(keys))


def write_lang_index(ldir):
    json.dump({"langs": [f[:-5] for f in LANGS]}, open(os.path.join(ldir, "index.json"), "w", encoding="utf-8"), ensure_ascii=False)


def langscan():
    for code in [f[:-5] for f in LANGS]:
        r = subprocess.run([sys.executable, os.path.join(ROOT, "tests", "lang_scan.py"), code], capture_output=True, text=True, timeout=900)
        say("[%s] %s" % (code, r.stdout.strip()[:6000]))


# ---------- 실행 플러그인 ----------
def build_dll():
    say("[DLL]")
    os.makedirs(BUILD, exist_ok=True)
    out = os.path.join(BUILD, "wardrobe_runner.dll")
    cmd = [sys.executable, "-m", "ziglang", "cc", "-target", "x86_64-windows-gnu", "-O2", "-Wall", "-Wextra", "-shared",
           "-o", out, os.path.join(ROOT, "plugin", "wardrobe_runner.c"), "-lshell32", "-lole32", "-luuid"]
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=600)
    if r.returncode != 0:
        say(r.stdout + r.stderr)
        fail("DLL 빌드 실패 (pip install ziglang 했는지 확인)")
    for junk in ("wardrobe_runner.lib", "wardrobe_runner.pdb"):
        try:
            os.remove(os.path.join(BUILD, junk))
        except OSError:
            pass
    say("  %s (%d bytes)" % (os.path.relpath(out, ROOT), os.path.getsize(out)))
    return out


# ---------- 설치 / 꾸러미 ----------
def dev():
    check()
    g = local_cfg().get("game_dir")
    if not g or not os.path.isdir(g):
        fail("build.local.json 의 game_dir 가 없거나 폴더가 아님")
    say("[게임 폴더에 설치]")
    shutil.copy(SRC_LUA, os.path.join(g, "reframework", "autorun", "wardrobe.lua"))
    tdir = os.path.join(g, "reframework", "wardrobe_tool")
    for f in TOOLS:
        shutil.copy(os.path.join(ROOT, "tools", f), os.path.join(tdir, f))
    open(os.path.join(tdir, "VERSION"), "w", encoding="utf-8").write(VERSION + "-dev\n")
    ldir = os.path.join(g, "reframework", "data", "wardrobe", "lang")
    os.makedirs(ldir, exist_ok=True)
    for f in LANGS:
        shutil.copy(os.path.join(ROOT, "src", "lang", f), os.path.join(ldir, f))
    write_lang_index(ldir)
    say("  wardrobe.lua + 도구 %d개 + 언어 표 %d개 → %s" % (len(TOOLS), len(LANGS), g))


def make_pkgs(lua_path, version, work, out_dir, dll):
    """꾸러미 둘(Fluffy 모드 매니저용 zip) 만들기: 본체(Wardrobe Main), 실행용(Wardrobe Runtime). 만든 zip 의 경로들을 돌려준다"""
    emb = [f for f in os.listdir(os.path.join(ROOT, "vendor")) if f.startswith("python-") and f.endswith("-embed-amd64.zip")]
    if len(emb) != 1:
        fail("vendor/ 에 python-*-embed-amd64.zip 이 하나 있어야 함: %s" % emb)
    # ----- 본체
    root = os.path.join(work, "main")
    shutil.rmtree(root, ignore_errors=True)
    tool = os.path.join(root, "reframework", "wardrobe_tool")
    ldir = os.path.join(root, "reframework", "data", "wardrobe", "lang")
    for d in (os.path.join(root, "reframework", "autorun"), ldir, tool):
        os.makedirs(d)
    shutil.copy(lua_path, os.path.join(root, "reframework", "autorun", "wardrobe.lua"))
    for f in LANGS:
        shutil.copy(os.path.join(ROOT, "src", "lang", f), os.path.join(ldir, f))
    write_lang_index(ldir)
    for f in TOOLS:
        if f not in RUNTIME_TOOLS:
            shutil.copy(os.path.join(ROOT, "tools", f), os.path.join(tool, f))
    open(os.path.join(tool, "VERSION"), "w", encoding="utf-8").write(version + "\n")
    write_modinfo(root, "Wardrobe Main", version, "Choose outfit mods in game and wear them over any equipped armor. Open the Wardrobe window from the REFramework menu (Script Generated UI). "
                  "Requires Wardrobe Runtime, and REFramework with Loose File Loader enabled.")
    bad = [f for dp, _, fn in os.walk(root) for f in fn if f.lower().endswith(EXEC_EXT)]
    if bad:
        fail("Wardrobe Main 에 실행 파일이나 압축 파일이 들어 있음: %s" % bad)
    main_zip = zip_dir(root, os.path.join(out_dir, "Wardrobe Main %s.zip" % VERSION))
    # ----- 실행용
    root = os.path.join(work, "runtime")
    shutil.rmtree(root, ignore_errors=True)
    tool = os.path.join(root, "reframework", "wardrobe_tool")
    py = os.path.join(tool, "python")
    for d in (os.path.join(root, "reframework", "plugins"), py):
        os.makedirs(d)
    shutil.copy(dll, os.path.join(root, "reframework", "plugins", "wardrobe_runner.dll"))
    for f in RUNTIME_TOOLS:
        shutil.copy(os.path.join(ROOT, "tools", f), os.path.join(tool, f))
    open(os.path.join(tool, "RUNTIME_VERSION"), "w", encoding="utf-8").write(RUNTIME_VERSION + "\n")
    with zipfile.ZipFile(os.path.join(ROOT, "vendor", emb[0])) as z:
        z.extractall(py)
    # 표준 라이브러리 묶음(python3xx.zip)은 풀어서 python/lib 폴더로 넣는다:
    # 넥서스는 압축 파일 안에 압축 파일이 든 것을 검사할 수 없다며 격리한다.
    inner = [f for f in os.listdir(py) if f.lower().endswith(".zip")]
    pth = [f for f in os.listdir(py) if f.lower().endswith("._pth")]
    if len(inner) != 1 or len(pth) != 1:
        fail("Python 임베드 구성이 예상과 다름: %s %s" % (inner, pth))
    with zipfile.ZipFile(os.path.join(py, inner[0])) as z:
        z.extractall(os.path.join(py, "lib"))
    os.remove(os.path.join(py, inner[0]))
    t = open(os.path.join(py, pth[0]), encoding="utf-8").read()
    if inner[0] not in t:
        fail("%s 에 %s 가 없음" % (pth[0], inner[0]))
    open(os.path.join(py, pth[0]), "w", encoding="utf-8", newline="").write(t.replace(inner[0], "lib"))
    write_modinfo(root, "Wardrobe Runtime", RUNTIME_VERSION, "Programs that Wardrobe Main uses to sync outfit mods (Python and a small REFramework plugin). Install it together with Wardrobe Main.")
    return main_zip, zip_dir(root, os.path.join(out_dir, "Wardrobe Runtime %s.zip" % RUNTIME_VERSION))


def write_modinfo(root, name, version, desc):
    open(os.path.join(root, "modinfo.ini"), "w", encoding="utf-8", newline="\r\n").write(
        "name=%s\nNameAsBundle=Wardrobe\nversion=%s\ndescription=%s\nauthor=weperld\n" % (name, version, desc))


def zip_dir(root, out):
    os.makedirs(os.path.dirname(out), exist_ok=True)
    n = 0
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for dp, dn, fn in os.walk(root):
            dn.sort()
            for f in sorted(fn):
                full = os.path.join(dp, f)
                z.write(full, os.path.relpath(full, root).replace(os.sep, "/"))
                n += 1
    sha = hashlib.sha256(open(out, "rb").read()).hexdigest()
    say("  %s · 파일 %d개 · %.1f MB · sha256 %s" % (os.path.relpath(out, ROOT), n, os.path.getsize(out) / 1e6, sha[:16]))
    return out


# 공개 저장소에 넣는 파일. 여기 적힌 것만 나간다 (작업 메모 docs/dev_notes.md 등이 섞이지 않도록 목록으로 정함)
PUBLIC_FILES = [".gitignore", "VERSION", "RUNTIME_VERSION", "build.py", "tests/ui_mock.py", "tests/lang_scan.py",
                "plugin/wardrobe_runner.c", "plugin/e2e.py", "plugin/fakepy.c", "plugin/host.c", "plugin/wtest.py"]


def public_source(rel_lua):
    """공개 저장소용 소스 폴더: 배포 꾸러미에 들어간 것과 같은 소스 + 빌드 방법(docs/public/README.md)"""
    readme = os.path.join(ROOT, "docs", "public", "README.md")
    if not os.path.exists(readme):
        return   # 공개 저장소에서 빌드하는 경우: 만들 필요 없음
    say("[공개용 소스]")
    out = os.path.join(BUILD, "public-source")
    shutil.rmtree(out, ignore_errors=True)
    files = {f: os.path.join(ROOT, *f.split("/")) for f in PUBLIC_FILES}
    files.update({"tools/" + f: os.path.join(ROOT, "tools", f) for f in TOOLS})
    files.update({"src/lang/" + f: os.path.join(ROOT, "src", "lang", f) for f in LANGS})
    files["src/wardrobe.lua"] = rel_lua   # 관리자용 코드를 잘라낸 것
    for rel, src in files.items():
        dst = os.path.join(out, *rel.split("/"))
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copyfile(src, dst)
    emb = [f for f in os.listdir(os.path.join(ROOT, "vendor")) if f.startswith("python-") and f.endswith("-embed-amd64.zip")][0]
    text = open(readme, encoding="utf-8").read()
    for k, v in (("{VERSION}", VERSION), ("{RUNTIME_VERSION}", RUNTIME_VERSION), ("{PY_ZIP}", emb), ("{PY_VERSION}", emb.split("-")[1]),
                 ("{PY_SHA256}", hashlib.sha256(open(os.path.join(ROOT, "vendor", emb), "rb").read()).hexdigest())):
        text = text.replace(k, v)
    if re.search(r"\{[A-Z_0-9]+\}", text):
        fail("docs/public/README.md 에 채우지 못한 자리가 있음")
    open(os.path.join(out, "README.md"), "w", encoding="utf-8", newline="\n").write(text)
    have = {os.path.relpath(os.path.join(dp, f), out).replace(os.sep, "/") for dp, _, fn in os.walk(out) for f in fn}
    extra = sorted(have - set(files) - {"README.md"})
    if extra:
        fail("build/public-source 에 예전 파일이 남아 있음 (폴더를 지우고 다시): %s" % extra)
    say("  build/public-source · 파일 %d개 (버전 %s)" % (len(have), VERSION))


def release():
    """배포용: 관리자용 코드를 잘라낸 꾸러미 → dist/ (이 PC 의 모드 매니저에는 넣지 않음)"""
    check()
    dll = build_dll()
    say("[관리자용 코드 잘라내기]")
    rel_dir = os.path.join(BUILD, "release")
    shutil.rmtree(rel_dir, ignore_errors=True)
    os.makedirs(rel_dir)
    text, n = strip_dev(open(SRC_LUA, encoding="utf-8").read())
    rel_lua = os.path.join(rel_dir, "wardrobe.lua")
    open(rel_lua, "w", encoding="utf-8", newline="\n").write(text)
    say("  잘라낸 구간 %d개" % n)
    check_lua(rel_lua, "배포용 wardrobe.lua")
    say("[배포 꾸러미]")
    make_pkgs(rel_lua, VERSION, rel_dir, DIST, dll)
    public_source(rel_lua)


def devpkg():
    """개발용 꾸러미: 관리자용 코드를 그대로 둔 꾸러미 → 이 PC 의 Fluffy Mods 폴더 (모드 매니저로 설치)"""
    check()
    dll = build_dll()
    say("[개발용 꾸러미]")
    work = os.path.join(BUILD, "devpkg")
    outs = make_pkgs(SRC_LUA, VERSION + "-dev", work, os.path.join(work, "zip"), dll)
    fm = local_cfg().get("fluffy_mods_dir")
    if fm and os.path.isdir(fm):
        for out in outs:
            shutil.copy(out, os.path.join(fm, os.path.basename(out)))
        say("  Fluffy Mods 폴더에 복사 (모드 매니저에서 다시 설치하면 적용)")
    else:
        say("  build.local.json 에 fluffy_mods_dir 가 없어 복사하지 않음")

if __name__ == "__main__":
    os.makedirs(BUILD, exist_ok=True)
    cmd = sys.argv[1] if len(sys.argv) > 1 else "check"
    {"check": check, "langscan": langscan, "dll": build_dll, "dev": dev, "devpkg": devpkg, "release": release}.get(cmd, lambda: fail("모르는 명령: " + cmd))()
    say("끝.")
