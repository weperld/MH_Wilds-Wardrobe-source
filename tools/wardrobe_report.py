"""옷장 문제 보고용 묶음 만들기.

사용: python wardrobe_report.py <게임 폴더> [--from-game]

reframework/data/wardrobe 의 기록·설정·목록과 REFramework 기록을 zip 하나로 모아
reframework/data/wardrobe/report/wardrobe_report_<날짜_시각>.zip 에 만든다.
글 파일 안의 Windows 사용자 이름(C:\\Users\\<이름>)은 <user> 로,
게임 캐릭터 이름과 헌터 ID 는 <name1>·<hunter1> 로 가린다. 묶음은 최근 5개만 남긴다.
모드마다 안에 든 파일의 이름과 크기 목록(mod_files.txt)과, 옷장이 변환할 때 보는 구조 정보(mod_struct.txt:
재질·뼈 이름, 가리키는 파일 경로, 텍스처 크기·형식, 메뉴 정보)도 넣는다. 모델과 그림 자체는 넣지 않는다.
"""
import contextlib
import glob
import io
import json
import os
import platform
import re
import struct
import sys
import time
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import wardrobe_check as check  # noqa: E402
import wardrobe_convert as conv  # noqa: E402
import wardrobe_sync as sync  # noqa: E402

KEEP = 5
MAX_FILES = 4000   # 모드 하나에서 적는 파일 이름의 최대 개수
MAX_STRUCT = 1_500_000   # 모드 하나에서 적는 구조 정보의 최대 글자 수
INI_KEYS = ("name", "nameasbundle", "addonfor", "category", "version")
# 개발용 파일 (배포본에서는 생기지 않음): 넣지 않는다
SKIP = {"tool.lock", "ext_run.json", "autotest.json", "autotest_colors.json", "remote_cmd.json", "remote_result.json", "dev_flags.json", "sc_ref.json",
        "run_request.json"}
TEXT_EXT = (".json", ".txt", ".log", ".ini")
USER_RE = re.compile(r"([A-Za-z]:(?:\\\\|\\|/)+Users(?:\\\\|\\|/)+)([^\\/\"'\r\n]+)", re.I)


CHAR_LINE_RE = re.compile(r"(캐릭터 구성 묶음: 슬롯 \S+ )[^\r\n]+")   # 동작 기록(trace.log)의 캐릭터 이름 줄


def hunters(data_dir):
    """설정·상태 파일에 적힌 헌터 ID 와 캐릭터 이름 → 가릴 글. 서로 다른 캐릭터는 번호로 구별된다."""
    ids, names = [], []

    def add(lst, v):
        if isinstance(v, str) and v and v not in lst:
            lst.append(v)

    for n in ("outfits.json", "settings.json", "settings_before_split.json", "status.json"):
        try:
            with open(os.path.join(data_dir, n), encoding="utf-8") as f:
                d = json.load(f)
        except (OSError, ValueError):
            continue
        if not isinstance(d, dict):
            continue
        chars = d.get("chars")
        for k, v in (chars.items() if isinstance(chars, dict) else ()):
            add(ids, k)
            if isinstance(v, dict):
                add(names, v.get("name"))
        c = d.get("char")
        if isinstance(c, dict):
            add(ids, c.get("id"))
            add(ids, c.get("bound"))
            add(names, c.get("name"))
    ids = [i for i in ids if not re.fullmatch(r"slot-?\d+", i)]   # ID 가 없을 때 쓰는 슬롯 번호는 그대로 둔다
    return ids, names


def mask_hunters(s, ids, names):
    for i, v in enumerate(ids, 1):
        s = s.replace(v, "<hunter%d>" % i)
    # 이름은 짧거나 흔한 낱말일 수 있어(모드 이름과 겹침) "name" 값 자리와 기록의 그 줄에서만 바꾼다
    for i, v in enumerate(names, 1):
        for q in {json.dumps(v, ensure_ascii=False), json.dumps(v)}:
            s = re.sub(r'("name"\s*:\s*)' + re.escape(q), lambda m, i=i: '%s"<name%d>"' % (m.group(1), i), s)
    return CHAR_LINE_RE.sub(lambda m: m.group(1) + "<name>", s)


def mask(data, names, hunter=((), ())):
    """글 안의 사용자 폴더 이름과 사용자 이름을 가린다."""
    try:
        s = data.decode("utf-8")
    except UnicodeDecodeError:
        s = data.decode("utf-8", "replace")
    s = USER_RE.sub(lambda m: m.group(1) + "<user>", s)
    for n in names:
        if n and len(n) >= 3:
            s = re.sub(re.escape(n), "<user>", s, flags=re.I)
    return mask_hunters(s, *hunter).encode("utf-8")


def tail(path, limit):
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        if size > limit:
            f.seek(size - limit)
        return f.read()


def head(src, name, size):
    """파일의 앞부분만 읽는다 (모델·그림 데이터까지 풀지 않게)"""
    if src.is_zip:
        with src.z.open(name) as f:
            return f.read(size)
    with open(os.path.join(src.path, name), "rb") as f:
        return f.read(size)


def names_in_mesh(src, name):
    """메쉬 안의 재질·뼈 이름. 이름들은 모델 데이터(정점)보다 앞에 있어, 그 앞까지만 읽는다."""
    h = head(src, name, 64)
    if h[:4] != b"MESH" or len(h) < 0x30:
        return ["메쉬 머리말이 아님"]
    end = struct.unpack_from("<Q", h, 0x28)[0]
    data = head(src, name, min(max(end, 4096), 4_000_000))[:end or None]
    runs = re.findall(rb"(?:[\x21-\x7e][\x20-\x7e]{1,}\x00+){2,}", data)
    best = max(runs, key=len) if runs else b""
    found = [x.decode() for x in best.split(b"\0") if x] or [
        m.decode() for m in re.findall(rb"[A-Za-z][\w.\-]{5,}(?=\x00)", data)]
    return found


def tex_line(d, size):
    """텍스처 머리말 한 줄. d = 파일 앞부분, size = 파일 전체 크기"""
    if d[:4] != b"TEX\0" or len(d) < 40:
        return "텍스처 머리말이 아님"
    ver, w, h = struct.unpack_from("<IHH", d, 4)
    fmt = struct.unpack_from("<I", d, 16)[0]
    out = "판 %d, %dx%d, 그림 %d장, 크기 단계 %d, 형식 %d" % (ver, w, h, d[14], d[15] >> 4, fmt)
    if conv.tex_streams(d):
        out += ", 스트리밍용 껍데기"
    miss = conv.tex_short(d, size)
    return out + (", 끝이 %d바이트 잘림" % miss if miss else "")


def textures_in_pak(src, name, refs):
    """pak 은 파일 이름 대신 이름의 해시만 담는다. 이 모드의 재질이 가리키는 텍스처 가운데 pak 에 든 것을 찾아 적는다."""
    want = []
    for t in refs:
        for pre in ("natives/STM/", "natives/STM/streaming/"):
            want.append(pre + t.replace("\\", "/").lstrip("@") + conv.TEX_VER)
    data = src.read(name)
    toc = conv._pak_toc(data)
    want = [p for p in want if conv._hash_key(p) in toc]
    if not want:
        return ["  이 모드의 재질이 가리키는 텍스처는 들어 있지 않음"]
    got = conv.pak_extract(data, want)
    return ["  안에 든 텍스처 %d개" % len(want)] + ["  %s: %s" % (p, tex_line(got[p][:8192], len(got[p])) if p in got else "꺼내지 못함") for p in sorted(want)]


def describe(src, name, low):
    """파일 하나의 구조 정보 줄들. 적을 것이 없으면 None"""
    if re.search(r"\.mesh\.\d+$", low):
        return ["이름: " + ", ".join(names_in_mesh(src, name))]
    if re.search(r"\.mdf2\.\d+$", low):
        d = src.read(name)
        out = ["재질: " + ", ".join(check.mdf2_material_names(d) or ["읽지 못함"])]
        return out + ["  → " + b for _, b in conv._pfb_paths(d)]
    if re.search(r"\.tex\.\d+$", low):
        return [tex_line(head(src, name, 8192), src.size(name))]
    if re.search(r"\.pak(\.patch_\d+\.pak)?$", low):
        h = head(src, name, 16)
        if h[:4] != b"KPKA":
            return ["pak 이 아님"]
        maj, mn, feat, n, _ = struct.unpack_from("<BBHII", h, 4)
        return ["pak 판 %d.%d, 파일 %d개%s" % (maj, mn, n, ", 목차가 암호화됨" if feat & 8 else "")]
    if low.endswith("modinfo.ini"):
        kv = conv.parse_ini(src.read(name).decode("utf-8-sig", "replace"))
        return [" | ".join("%s=%s" % (k, kv[k]) for k in INI_KEYS if kv.get(k))]
    if re.search(r"\.(pfb|user|chain2|clsp|jcns|sfur|gpuc)\.\d+$", low):
        got = [b for _, b in conv._pfb_paths(src.read(name))]
        return ["  → " + b for b in got] or None
    return None


def struct_of(src, names):
    """모드 하나의 구조 정보. 외형과 관계없는 모드(natives·pak 이 없음)는 빈 목록"""
    lows = [n.lower() for n in names]
    if not any("/natives/" in "/" + n or n.endswith(".pak") for n in lows):
        return []
    out, seen, total, refs, paks = [], {}, 0, set(), []
    for n, low in zip(names, lows):
        crc = src.z.getinfo(n).CRC if src.is_zip else None
        try:
            if crc is not None and crc in seen and not low.endswith(".ini"):
                got = ["= " + seen[crc]] if seen[crc] else None
            else:
                got = describe(src, n, low)
                if crc is not None:
                    seen.setdefault(crc, n if got else None)
        except Exception as e:
            got = ["읽지 못함: %s: %s" % (type(e).__name__, e)]
        if not got:
            continue
        refs.update(g[4:] for g in got if g.startswith("  → ") and g.lower().endswith(".tex"))
        if got[0].startswith("pak 판") and "암호화" not in got[0]:
            paks.append((n, got[0]))
        out.append(n)
        out += ["    " + g for g in got]
        total += len(n) + sum(len(g) + 5 for g in got)
        if total > MAX_STRUCT:
            out.append("… 너무 길어 여기까지만 적음")
            break
    for n, first in paks if refs else ():
        try:
            got = textures_in_pak(src, n, sorted(refs))
        except Exception as e:
            got = ["읽지 못함: %s: %s" % (type(e).__name__, e)]
        out += [n + " (pak 안)"] + ["    " + g for g in got]
    return out


def mod_files(game_dir, data_dir, staging=None):
    """동기화가 읽는 모드마다 (안에 든 파일의 크기·이름, 구조 정보) 두 글을 만든다.

    옷장이 처음 보는 구조의 모드(목록에 안 나오거나 이상하게 보이는 것)를 모드 파일 없이도 살펴보기 위한 것.
    """
    made = {}   # 모드 이름 -> 목록에 나온 외형·애드온 개수
    try:
        with open(os.path.join(data_dir, "catalog.json"), encoding="utf-8") as f:
            for it in json.load(f).get("items", []):
                k = it.get("source") or ""
                made[k] = made.get(k, 0) + 1
    except (OSError, ValueError, AttributeError):
        pass
    out = ["모드 안의 파일 이름과 크기(바이트). 파일 내용은 들어 있지 않습니다.", ""]
    detail = ["옷장이 변환할 때 보는 구조 정보: 재질·뼈 이름, 가리키는 파일 경로, 텍스처 크기·형식, 메뉴 정보.",
              "모델과 그림 자체는 들어 있지 않습니다. '= 이름' 은 그 파일과 내용이 같다는 뜻입니다.", ""]
    with contextlib.redirect_stdout(io.StringIO()):
        found = sync.collect(game_dir, staging=staging)
    for k, label in enumerate(sorted(found, key=str.lower)):
        s = found[label]
        conv.progress(k, len(found) + 1, label)
        kind = "zip" if s["path"].lower().endswith(".zip") else "폴더"
        title = "== %s | %s | 넥서스 %s | 버전 %s | %s | 목록에 나온 항목 %d개" % (
            label, s.get("origin"), s.get("modid") or "-", s.get("version") or "-", kind, made.get(label, 0))
        out.append(title)
        src = None
        try:
            src = conv.Source(s["path"])
            names = sorted(src.names)
            for n in names[:MAX_FILES]:
                out.append("%10d  %s" % (src.size(n), n))
            if len(names) > MAX_FILES:
                out.append("  … 그 밖에 %d개" % (len(names) - MAX_FILES))
            got = struct_of(src, names)
            if got:
                detail += [title] + got + [""]
        except Exception as e:   # 깨진 zip 도 그 사실이 단서가 된다
            out.append("  읽지 못함: %s: %s" % (type(e).__name__, e))
        finally:
            if src is not None and src.is_zip:
                src.z.close()
        out.append("")
    # zip 이 아니라서 동기화가 읽지 않는 파일
    for d in (os.path.join(game_dir, "Games", "MonsterHunterWilds", "Mods"), sync.MODS_DIR):
        if os.path.isdir(d):
            for n in sorted(os.listdir(d)):
                if n.lower().endswith((".rar", ".7z")):
                    out.append("== 읽지 않음 (zip 아님): " + n)
    return "\n".join(out), "\n".join(detail)


def main():
    pos = [a for a in sys.argv[1:] if not a.startswith("--")]
    game = pos[0] if pos else os.getcwd()
    data_dir = os.path.join(game, *conv.DATA_REL)
    out_dir = os.path.join(data_dir, "report")
    os.makedirs(out_dir, exist_ok=True)
    names = {os.environ.get("USERNAME", ""), os.path.basename(os.path.expanduser("~"))}
    hunter = hunters(data_dir)
    stamp = time.strftime("%Y-%m-%d_%H%M%S")
    out = os.path.join(out_dir, "wardrobe_report_%s.zip" % stamp)

    files = []   # (zip 안 이름, 실제 경로, 끝부분만 읽을 크기 또는 None)
    for p in sorted(glob.glob(os.path.join(data_dir, "*"))):
        n = os.path.basename(p)
        if os.path.isfile(p) and n not in SKIP and n.lower().endswith(TEXT_EXT):
            files.append(("data/" + n, p, 4_000_000 if n == "trace.log" else None))
    for n in ("re2_framework_log.txt", "re2_framework_log.prev.txt", "reframework_faulty_files.txt"):
        p = os.path.join(game, n)
        if os.path.isfile(p):
            files.append(("reframework/" + n, p, 3_000_000))
    tool = os.path.dirname(os.path.abspath(__file__))
    ver = "?"
    try:
        ver = open(os.path.join(tool, "VERSION"), encoding="utf-8").read().strip()
    except OSError:
        pass
    rt = "?"
    try:
        rt = open(os.path.join(tool, "RUNTIME_VERSION"), encoding="utf-8").read().strip()
    except OSError:
        pass

    info = {
        "wardrobe_version": ver,
        "runtime_version": rt,
        "made": time.strftime("%Y-%m-%d %H:%M:%S"),
        "python": sys.version.split()[0],
        "os": platform.platform(),
        "game_exe": None,
        "plugins": sorted(os.listdir(os.path.join(game, "reframework", "plugins"))) if os.path.isdir(os.path.join(game, "reframework", "plugins")) else [],
        "autorun": sorted(os.listdir(os.path.join(game, "reframework", "autorun"))) if os.path.isdir(os.path.join(game, "reframework", "autorun")) else [],
        "files": [],
    }
    exe = os.path.join(game, "MonsterHunterWilds.exe")
    if os.path.isfile(exe):
        st = os.stat(exe)
        info["game_exe"] = {"bytes": st.st_size, "modified": time.strftime("%Y-%m-%d %H:%M", time.localtime(st.st_mtime))}
    for p in glob.glob(os.path.join(game, "reframework", "plugins", "*.dll")):
        st = os.stat(p)
        info.setdefault("plugin_files", {})[os.path.basename(p)] = {"bytes": st.st_size, "modified": time.strftime("%Y-%m-%d %H:%M", time.localtime(st.st_mtime))}

    print("--- 보고용 묶음 만들기 ---")
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for i, (arc, p, lim) in enumerate(files):
            conv.progress(i, len(files) + 1, os.path.basename(p))
            try:
                data = tail(p, lim) if lim else open(p, "rb").read()
            except OSError as e:
                print("  읽지 못함:", arc, e)
                continue
            z.writestr(arc, mask(data, names, hunter))
            info["files"].append({"name": arc, "bytes": len(data), "cut": bool(lim and os.path.getsize(p) > lim)})
        try:
            for arc, text in zip(("mod_files.txt", "mod_struct.txt"), mod_files(game, data_dir)):
                data = text.encode("utf-8", "replace")
                z.writestr(arc, mask(data, names, hunter))
                info["files"].append({"name": arc, "bytes": len(data), "cut": False})
        except Exception as e:   # 이 목록을 못 만들어도 나머지 묶음은 만든다
            print("  모드 구조 목록을 만들지 못함:", type(e).__name__, e)
        z.writestr("report_info.json", mask(json.dumps(info, ensure_ascii=False, indent=1).encode("utf-8"), names))
    size = os.path.getsize(out)
    print("  %s · 파일 %d개 · %.0f KB" % (os.path.basename(out), len(info["files"]) + 1, size / 1024))
    # 오래된 묶음 정리 (최근 KEEP 개만)
    old = sorted(glob.glob(os.path.join(out_dir, "wardrobe_report_*.zip")))
    for p in old[:-KEEP]:
        try:
            os.remove(p)
        except OSError:
            pass
    conv.write_result(game, "report", file=os.path.basename(out), bytes=size)
    conv.progress(len(files) + 1, len(files) + 1, "")
    return 0


if __name__ == "__main__":
    sys.exit(main())
