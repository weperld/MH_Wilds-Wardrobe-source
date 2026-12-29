# -*- coding: utf-8 -*-
"""
옷장 관리 (게임 밖에서 쓰는 관리 화면)

 - 'Wardrobe Manager.bat' 또는 바탕 화면 바로 가기가 꾸러미에 든 Python 으로 실행한다.
 - 이 PC 안에서만 열리는 작은 웹 서버(127.0.0.1)를 띄우고 화면(wardrobe_manager.html)을 연다. 인터넷에 연결하지 않는다.
 - 화면은 주소창과 탭이 없는 앱 창으로 연다 (Chromium 계열의 --app). 그런 브라우저가 없거나 뜨지 않으면 기본 브라우저의 탭으로 연다.
 - 할 수 있는 것은 아래 ACTIONS 표가 전부다 (옷장 실행 플러그인의 표와 같은 도구). 실제 일은 그 도구들이 따로 실행되어 한다.
 - 게임이 켜져 있으면 실행하지 않는다 (게임 안의 옷장 창에서 하면 불러온 외형을 피해서 처리한다).
 - 화면을 모두 닫으면 잠시 뒤 스스로 끝난다. 작업이 돌고 있으면 끝날 때까지 기다렸다가 끝난다.

보안: 주소에 실행할 때마다 바뀌는 긴 임의의 글자가 들어가고(모르면 404), Host 가 127.0.0.1 이 아니면 거절하며,
      무언가를 실행하는 요청은 이 화면의 스크립트만 붙일 수 있는 머리글(X-Wardrobe)이 있어야 받는다.

사용: python wardrobe_manager.py [게임 폴더] [--no-browser]
"""
import contextlib
import io
import json
import os
import re
import secrets
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
WIN = os.name == "nt"
LOG_PATH = os.path.join(HERE, "wardrobe_manager.log")
if sys.stdout is None or sys.stderr is None:   # pythonw 로 실행되면 글을 찍을 곳이 없다
    sys.stdout = sys.stderr = open(LOG_PATH, "w", encoding="utf-8", buffering=1)

import wardrobe_convert as conv
import wardrobe_sync as wsync

ACTIONS = {
    "sync":   ("wardrobe_sync.py", ["--from-manager"]),
    "clean":  ("wardrobe_clean.py", ["--apply", "--from-manager"]),
    "check":  ("wardrobe_check.py", ["--from-manager"]),
    "remove": ("wardrobe_clean.py", ["--remove-all", "--from-manager"]),
    "report": ("wardrobe_report.py", ["--from-manager"]),
}
NEEDS_GAME_OFF = ("sync", "clean", "check", "remove", "report")
GAME_EXE = "MonsterHunterWilds.exe"
IDLE_EXIT = 12        # 화면이 하나도 없는 채로 이만큼(초) 지나면 끝낸다 (새로고침하는 동안은 버틴다)
FIRST_WAIT = 90       # 처음에 브라우저가 화면을 열 때까지 기다리는 시간
APP_WAIT = 20         # 앱 창이 이만큼(초) 안에 화면을 열지 못하면 기본 브라우저의 탭으로 연다
APP_BROWSERS = ("msedge.exe", "chrome.exe", "brave.exe", "vivaldi.exe")   # --app 을 쓸 수 있는 브라우저 (기본 브라우저가 아니면 이 순서로 찾음)


def game_running():
    """게임이 켜져 있는지 (실행 중인 프로그램 이름으로)"""
    if not WIN:
        return os.path.exists(os.environ.get("WARDROBE_FAKE_GAME", "\0"))
    import ctypes
    from ctypes import wintypes

    class PE(ctypes.Structure):
        _fields_ = [("dwSize", wintypes.DWORD), ("cntUsage", wintypes.DWORD), ("th32ProcessID", wintypes.DWORD),
                    ("th32DefaultHeapID", ctypes.c_size_t), ("th32ModuleID", wintypes.DWORD), ("cntThreads", wintypes.DWORD),
                    ("th32ParentProcessID", wintypes.DWORD), ("pcPriClassBase", wintypes.LONG), ("dwFlags", wintypes.DWORD),
                    ("szExeFile", wintypes.WCHAR * 260)]
    k = ctypes.WinDLL("kernel32", use_last_error=True)
    k.CreateToolhelp32Snapshot.restype = wintypes.HANDLE
    k.CreateToolhelp32Snapshot.argtypes = [wintypes.DWORD, wintypes.DWORD]
    k.Process32FirstW.argtypes = k.Process32NextW.argtypes = [wintypes.HANDLE, ctypes.POINTER(PE)]
    k.CloseHandle.argtypes = [wintypes.HANDLE]
    h = k.CreateToolhelp32Snapshot(2, 0)
    if not h or h == wintypes.HANDLE(-1).value:
        return False
    try:
        e = PE()
        e.dwSize = ctypes.sizeof(PE)
        ok = k.Process32FirstW(h, ctypes.byref(e))
        while ok:
            if e.szExeFile.lower() == GAME_EXE.lower():
                return True
            ok = k.Process32NextW(h, ctypes.byref(e))
        return False
    finally:
        k.CloseHandle(h)


def read_json(path, default=None):
    for _ in range(4):   # 도구가 바꿔 쓰는 순간에 걸리면 잠깐 뒤 다시
        try:
            with open(path, encoding="utf-8") as f:
                return json.load(f)
        except FileNotFoundError:
            break
        except (OSError, ValueError):
            time.sleep(0.05)
    return {} if default is None else default


def open_folder(path):
    os.makedirs(path, exist_ok=True)
    if WIN:
        os.startfile(path)


class App:
    def __init__(self, game_dir):
        self.game = game_dir
        self.data = os.path.join(game_dir, *conv.DATA_REL)
        self.lock = threading.RLock()
        self.version = 1        # 화면에 보일 것이 바뀔 때마다 올린다
        self.views = 0
        self.last_view = time.time()
        self.opened = False
        self.game_on = game_running()
        self.job = None         # {"action", "t0", "prog": [i, n, 이름], "done": {이름: [표시, 수]}, "rows": 시작할 때의 바뀐 모드}
        self.done = None        # 이 화면에서 마지막으로 끝난 작업 {"action", "code", "seconds", "tail"}
        self.peek = None
        self.peek_err = None
        self.token = secrets.token_urlsafe(24)
        self.refresh()

    # ---------- 상태 ----------
    def bump(self):
        with self.lock:
            self.version += 1

    def used_in(self, ids):
        """그 외형들을 지금 고른 부위 수와, 쓰는 프리셋의 이름들"""
        ids = set(ids)
        now, pres = 0, []
        out = read_json(os.path.join(self.data, "outfits.json"))
        sels = [c.get("sel") for c in out.get("chars", {}).values() if isinstance(c, dict)] if isinstance(out.get("chars"), dict) else []
        for sel in sels or [out.get("sel")]:
            now += sum(1 for v in sel.values() if v in ids) if isinstance(sel, dict) else 0
        ps = read_json(os.path.join(self.data, "presets.json")).get("presets", {})
        for name, p in (ps.items() if isinstance(ps, dict) else ()):
            sel = p.get("sel") if isinstance(p, dict) else None
            if isinstance(sel, dict) and any(v in ids for v in sel.values()):
                pres.append(str(name))
        return now, pres

    def refresh(self):
        """바뀐 모드를 다시 확인한다"""
        try:
            with contextlib.redirect_stdout(io.StringIO()):
                p = wsync.peek(self.game)
            for c in p["changes"]:
                if c["tag"] == "gone":
                    c["used_now"], c["used_presets"] = self.used_in(c.pop("ids", []))
            err = None
        except Exception as e:
            import traceback
            traceback.print_exc()
            p, err = None, "%s: %s" % (type(e).__name__, e)
        with self.lock:
            self.peek, self.peek_err = p, err
            self.version += 1

    def result(self):
        r = read_json(os.path.join(self.data, "run_result.json"))
        r = r if isinstance(r, dict) else {}
        for c in r.get("changes", []) if isinstance(r.get("changes"), list) else []:
            if c.get("lost"):
                c["used_now"], c["used_presets"] = self.used_in([x["id"] for x in c["lost"]])
                c["lost_n"] = len(c["lost"])
                c["lost"] = [{"name": x.get("name"), "part": x.get("part")} for x in c["lost"][:6]]
        return r

    def lang(self):
        v = read_json(os.path.join(HERE, "manager_settings.json")).get("lang")
        if v:
            return v
        s = read_json(os.path.join(self.data, "settings.json")).get("lang")
        return s if s and s != "auto" else None     # None = 브라우저의 언어

    def langs(self):
        d, out = os.path.join(self.data, "lang"), [["ko", "한국어"]]
        try:
            for f in sorted(os.listdir(d)):
                if re.fullmatch(r"[A-Za-z-]{2,10}\.json", f) and f != "index.json":
                    out.append([f[:-5], str(read_json(os.path.join(d, f)).get("name") or f[:-5])])
        except OSError:
            pass
        return out

    def state(self):
        with self.lock:
            job = dict(self.job) if self.job else None
            base = {"v": self.version, "game_dir": self.game, "game_on": self.game_on, "done": self.done,
                    "peek": self.peek, "peek_err": self.peek_err, "now": int(time.time())}
        if job:
            job.pop("proc", None)
            job["seconds"] = int(time.time() - job["t0"])
        base["job"] = job
        r = self.result()
        base["result"] = {k: r.get(k) for k in ("action", "unix", "outfits", "skins", "sources", "changes", "problems", "seconds", "unused", "last", "report", "failed", "notes") if k in r}
        base["lang"], base["langs"] = self.lang(), self.langs()
        return base

    # ---------- 실행 ----------
    def run(self, action):
        """작업 시작. 시작했으면 None, 아니면 까닭"""
        if action not in ACTIONS:
            return "unknown"
        self.game_on = game_running()
        if self.game_on and action in NEEDS_GAME_OFF:
            self.bump()
            return "game_on"
        with self.lock:
            if self.job:
                return "busy"
            rows = list((self.peek or {}).get("changes", []))
            self.job = {"action": action, "t0": time.time(), "prog": None, "done": {}, "rows": rows, "tail": []}
            self.done = None
            self.version += 1
        threading.Thread(target=self._work, args=(action,), daemon=False).start()
        return None

    def _work(self, action):
        script, args = ACTIONS[action]
        exe = sys.executable
        if WIN and os.path.basename(exe).lower() == "pythonw.exe":
            exe = os.path.join(os.path.dirname(exe), "python.exe")
        cmd = [exe, "-X", "utf8", "-u", os.path.join(HERE, script), self.game] + args
        code, tail, t0 = -1, [], time.time()
        try:
            p = subprocess.Popen(cmd, cwd=HERE, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                 creationflags=0x08000000 if WIN else 0)   # CREATE_NO_WINDOW
            for raw in p.stdout:
                ln = raw.decode("utf-8", "replace").rstrip("\r\n")
                with self.lock:
                    if ln.startswith("@@p "):
                        m = re.match(r"@@p (\d+) (\d+) ?(.*)$", ln)
                        if m:
                            self.job["prog"] = [int(m.group(1)), int(m.group(2)), m.group(3)]
                            self.version += 1
                    elif ln.startswith("@@d "):
                        try:
                            label, tag, n = json.loads(ln[4:])
                            self.job["done"][label] = [tag, n]
                            self.version += 1
                        except ValueError:
                            pass
                    elif ln.strip() and not ln.startswith(("---", "===")):
                        tail.append(ln.strip()[:300])
                        del tail[:-12]
            code = p.wait()
        except Exception as e:
            tail.append("%s: %s" % (type(e).__name__, e))
        self.refresh()
        extra = {}
        if action == "check":
            rep = read_json(os.path.join(self.data, "check_report.json"))
            extra["errors"] = len(rep.get("errors", [])) if isinstance(rep.get("errors"), list) else None
            if extra["errors"] is not None and code in (0, 1):
                code = 0     # 검사는 끝까지 했다 (문제가 있으면 1 로 끝난다)
        with self.lock:
            self.job = None
            self.done = dict({"action": action, "code": code, "seconds": int(time.time() - t0), "tail": tail if code else [], "unix": int(time.time())}, **extra)
            self.version += 1

    # ---------- 돌보기 ----------
    def watch(self, server):
        t_game = 0
        while True:
            time.sleep(0.5)
            now = time.time()
            if now - t_game > 2:
                t_game = now
                on = game_running()
                if on != self.game_on:
                    self.game_on = on
                    if not on and not self.job:
                        self.refresh()   # 게임 안에서 동기화했을 수 있다
                    self.bump()
            with self.lock:
                quiet = self.views <= 0 and not self.job
                limit = IDLE_EXIT if self.opened else FIRST_WAIT
                if quiet and now - self.last_view > limit:
                    break
        server.shutdown()


class Handler(BaseHTTPRequestHandler):
    app = None
    port = 0
    protocol_version = "HTTP/1.1"
    server_version = "Wardrobe"
    sys_version = ""

    def log_message(self, *a):
        pass

    def send(self, code, body=b"", ctype="text/plain; charset=utf-8"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Content-Security-Policy", "default-src 'none'; img-src 'self' data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def send_json(self, obj, code=200):
        self.send(code, json.dumps(obj, ensure_ascii=False).encode("utf-8"), "application/json; charset=utf-8")

    def path_ok(self):
        """토큰을 떼어 낸 나머지 주소. 받을 수 없는 요청이면 None"""
        if self.headers.get("Host") != "127.0.0.1:%d" % self.port:
            return None
        parts = self.path.split("?", 1)[0].split("/", 2)
        if len(parts) < 3 or not secrets.compare_digest(parts[1].encode("latin-1", "replace"), self.app.token.encode()):
            return None
        return parts[2]

    def do_GET(self):
        p = self.path_ok()
        if p is None:
            return self.send(404)
        if p == "":
            with open(os.path.join(HERE, "wardrobe_manager.html"), "rb") as f:
                return self.send(200, f.read(), "text/html; charset=utf-8")
        if p == "icon":
            try:
                with open(os.path.join(HERE, "wardrobe.ico"), "rb") as f:
                    return self.send(200, f.read(), "image/x-icon")
            except OSError:
                return self.send(404)
        if p == "state":
            return self.send_json(self.app.state())
        m = re.fullmatch(r"lang/([A-Za-z-]{2,10})", p)
        if m:
            f = os.path.join(self.app.data, "lang", m.group(1) + ".json")
            return self.send_json(read_json(f).get("strings", {}))
        if p == "ping":
            return self.send_json({"wardrobe": 1})
        if p == "live":
            return self.live()
        self.send(404)

    def live(self):
        """화면이 열려 있는 동안 이어져 있는 연결. 바뀐 것이 있으면 알려 준다"""
        a = self.app
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True
        with a.lock:
            a.views += 1
            a.opened = True
        try:
            sent, t = None, 0
            while True:
                v = a.version
                if v != sent:
                    self.wfile.write(b"data: %d\n\n" % v)
                    sent, t = v, time.time()
                elif time.time() - t > 2:
                    self.wfile.write(b": .\n\n")
                    t = time.time()
                self.wfile.flush()
                time.sleep(0.25)
        except OSError:
            pass
        finally:
            with a.lock:
                a.views -= 1
                a.last_view = time.time()

    def do_POST(self):
        p = self.path_ok()
        n = int(self.headers.get("Content-Length") or 0)
        if p is None or self.headers.get("X-Wardrobe") != "1" or n > 1000:
            self.close_connection = True
            return self.send(404)
        try:
            body = json.loads(self.rfile.read(n) or b"{}")
        except ValueError:
            return self.send(400)
        a = self.app
        if p == "run":
            why = a.run(str(body.get("action")))
            return self.send_json({"ok": why is None, "why": why})
        if p == "refresh":
            if not a.job:
                a.game_on = game_running()
                a.refresh()
            return self.send_json({"ok": True})
        if p == "open_mods":
            open_folder(wsync.MODS_DIR)
            return self.send_json({"ok": True})
        if p == "open_report":
            open_folder(os.path.join(a.data, "report"))
            return self.send_json({"ok": True})
        if p == "lang":
            code = str(body.get("lang"))
            if code in [x[0] for x in a.langs()]:
                conv.dump_json(os.path.join(HERE, "manager_settings.json"), {"lang": code})
                a.bump()
            return self.send_json({"ok": True})
        if p == "clear":
            with a.lock:
                a.done = None
            a.bump()
            return self.send_json({"ok": True})
        self.send(404)


class Server(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = False   # Windows 에서 다른 프로그램과 같은 자리를 나눠 쓰지 않게


def reg_value(root, key, name=None):
    import winreg
    try:
        with winreg.OpenKey(getattr(winreg, root), key) as k:
            v = winreg.QueryValueEx(k, name)[0]
            return v if isinstance(v, str) else None
    except OSError:
        return None


def app_browsers():
    """주소창 없는 앱 창을 띄울 수 있는 브라우저들의 실행 파일: 기본 브라우저가 먼저, 그다음 설치된 것"""
    out = []

    def add(path):
        path = os.path.expandvars((path or "").strip().strip('"'))
        if os.path.basename(path).lower() in APP_BROWSERS and os.path.isfile(path) \
                and os.path.normcase(path) not in [os.path.normcase(x) for x in out]:
            out.append(path)

    prog = reg_value("HKEY_CURRENT_USER", r"Software\Microsoft\Windows\Shell\Associations\UrlAssociations\https\UserChoice", "ProgId")
    if prog:
        cmd = reg_value("HKEY_CURRENT_USER", "Software\\Classes\\" + prog + r"\shell\open\command") \
            or reg_value("HKEY_CLASSES_ROOT", prog + r"\shell\open\command") or ""
        m = re.match(r'\s*(?:"([^"]+)"|(.+?\.exe))', cmd, re.I)
        if m:
            add(m.group(1) or m.group(2))
    for exe in APP_BROWSERS:
        for root in ("HKEY_CURRENT_USER", "HKEY_LOCAL_MACHINE"):
            add(reg_value(root, r"Software\Microsoft\Windows\CurrentVersion\App Paths" + "\\" + exe))
    return out


def open_tab(url):
    import webbrowser
    webbrowser.open(url)


def open_browser(url, app=None):
    if "--no-browser" in sys.argv:
        print(url, flush=True)
        return
    try:
        found = app_browsers() if WIN else []
    except Exception as e:
        print("app window:", e, flush=True)
        found = []
    for exe in found:
        try:
            # 작업 폴더를 브라우저 쪽으로: 브라우저가 옷장 폴더를 붙잡고 있으면 모드 매니저가 지우지 못한다
            subprocess.Popen([exe, "--app=" + url + "#app", "--no-first-run"], cwd=os.path.dirname(exe),
                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except OSError as e:
            print("app window:", exe, e, flush=True)
            continue
        if app:
            def fallback():
                time.sleep(APP_WAIT)
                if not app.opened:
                    print("app window did not open:", exe, flush=True)
                    open_tab(url)
            threading.Thread(target=fallback, daemon=True).start()
        return
    open_tab(url)


def already_open(info_path):
    """이미 떠 있는 관리 화면이 있으면 그 주소"""
    import urllib.request
    info = read_json(info_path)
    url = info.get("url") if isinstance(info, dict) else None
    if not isinstance(url, str) or not re.fullmatch(r"http://127\.0\.0\.1:\d+/[\w-]+/", url):
        return None
    try:
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        with opener.open(url + "ping", timeout=2) as r:
            return url if json.load(r).get("wardrobe") == 1 else None
    except Exception:
        return None


def fatal(msg):
    print(msg, flush=True)
    if WIN and "--no-browser" not in sys.argv:
        import ctypes
        ctypes.windll.user32.MessageBoxW(None, msg, "Wardrobe Manager", 0x10)


def main():
    pos = [a for a in sys.argv[1:] if not a.startswith("--")]
    game = os.path.abspath(pos[0] if pos else wsync.DEFAULT_GAME)
    if not os.path.isdir(os.path.join(game, "reframework")):
        fatal("Game folder not found / 게임 폴더를 찾지 못했습니다:\n" + game)
        return 2
    info_path = os.path.join(HERE, "manager_url.json")
    url = already_open(info_path)
    if url:
        open_browser(url)
        return 0
    app = App(game)
    Handler.app = app
    server = Server(("127.0.0.1", 0), Handler)
    Handler.port = server.server_address[1]
    url = "http://127.0.0.1:%d/%s/" % (Handler.port, app.token)
    conv.dump_json(info_path, {"url": url, "pid": os.getpid()})
    threading.Thread(target=app.watch, args=(server,), daemon=True).start()
    open_browser(url, app)
    try:
        server.serve_forever(poll_interval=0.3)
    finally:
        server.server_close()
        try:
            if read_json(info_path).get("url") == url:
                os.remove(info_path)
        except OSError:
            pass
    return 0


if __name__ == "__main__":
    try:
        rc = main()
    except Exception as e:
        import traceback
        traceback.print_exc()
        fatal("Wardrobe Manager could not start.\n%s: %s\n\n%s" % (type(e).__name__, e, LOG_PATH))
        rc = 1
    sys.exit(rc)
