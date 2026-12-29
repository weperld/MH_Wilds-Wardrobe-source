# -*- coding: utf-8 -*-
"""
옷장(Wardrobe) 동기화
 - Vortex 로 설치한 모드(배치 기록 vortex.deployment.json)와
   Fluffy Mods 폴더에 직접 넣은 zip, 소스 목록 파일(wardrobe_sources.txt)에 적은 경로를 모아 변환한다.
 - 바뀐 소스만 다시 변환한다 (Vortex: 모드 번호/버전, 직접 설치: 크기/수정 시각).
 - 설치된 모드는 건드리지 않는다. 변환 결과는 전용 위치에만 둔다:
     natives/STM/Art/Model/Character/wardrobe/ (메쉬·재질·물리·설정 사본), natives/STM/W??·S??/ (텍스처),
     reframework/data/wardrobe/ (카탈로그·설정), reframework/wardrobe_files/ (미리보기)
 - 처음 실행할 때는 예전 구조(mmx)에서 옮겨 온다: 폴더 이름 바꾸기, 설정 복사, 스크립트 교체. 되돌리려면 --rollback

사용: python wardrobe_sync.py [게임 폴더] [--fluffy-mods 경로] [--staging 경로] [--all] [--no-install] [--rollback]
  게임 폴더 기본값: C:\\Program Files (x86)\\Steam\\steamapps\\common\\MonsterHunterWilds
  --all : 바뀌지 않은 소스도 모두 다시 변환
"""
import json
import os
import re
import sys
import time
from collections import Counter

sys.dont_write_bytecode = True   # 도구 폴더에 __pycache__ 를 남기지 않는다
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import shutil

import wardrobe_convert as conv

DEFAULT_GAME = r"C:\Program Files (x86)\Steam\steamapps\common\MonsterHunterWilds"
HERE = os.path.dirname(os.path.abspath(__file__))
# 꾸러미로 설치된 상태: 도구가 <게임>/reframework/wardrobe_tool 안에 있다.
# 이때는 게임 폴더를 자기 위치에서 알아내고, 스크립트(wardrobe.lua)는 모드 매니저가 설치하므로 복사하지 않는다.
PACKAGED = (os.path.basename(HERE).lower() == "wardrobe_tool"
            and os.path.basename(os.path.dirname(HERE)).lower() == "reframework")
if PACKAGED:
    DEFAULT_GAME = os.path.dirname(os.path.dirname(HERE))
FROM_GAME, GAME_ON = conv.FROM_GAME, conv.GAME_ON
SOURCES_TXT = os.path.join(HERE, "wardrobe_sources.txt")
# 외형 모드를 직접 넣어 두는 폴더 (도구 폴더 안). 모드 매니저에 설치하지 않고도 여기에 zip(또는 푼 폴더)을 넣으면 동기화가 읽는다.
# 옷장은 복사해 둔 사본으로 동작하므로, 모드 매니저에서 모드를 지우면 다음 동기화 때 목록에서 빠진다. 여기 넣어 둔 것은 그와 상관없이 남는다.
MODS_DIR = os.path.join(HERE, "Mods")
OLD_DATA_REL = ("reframework", "data", "mmx_outfit")
SCRIPT_NAME, OLD_SCRIPT_NAME = "wardrobe.lua", "mmx_outfit.lua"


def migrate(game_dir, install=True):
    """예전 구조(mmx)에서 새 구조(wardrobe)로 한 번 옮긴다. 이미 옮겼으면 아무 일도 하지 않는다."""
    chars = os.path.join(game_dir, "natives", "STM", "Art", "Model", "Character")
    old_tree, new_tree = os.path.join(chars, "mmx"), os.path.join(chars, conv.OUT_REL)
    if os.path.isdir(old_tree) and not os.path.isdir(new_tree):
        try:
            os.rename(old_tree, new_tree)   # 같은 드라이브 안의 이름 바꾸기라 즉시 끝남 (복사하지 않음)
            print("  [이전] 변환 파일 폴더 이름을 바꿨습니다: mmx → wardrobe")
        except OSError as e:
            print(f"  [이전 실패] 폴더 이름을 바꾸지 못했습니다 (게임이 켜져 있으면 끄고 다시 실행): {e}")
            sys.exit(3)
    old_data, new_data = os.path.join(game_dir, *OLD_DATA_REL), os.path.join(game_dir, *conv.DATA_REL)
    os.makedirs(new_data, exist_ok=True)
    for fn in ("settings.json", "item_overrides.json", "sc_ref.json", "visual_rules.json"):
        a, b = os.path.join(old_data, fn), os.path.join(new_data, fn)
        if os.path.exists(a) and not os.path.exists(b):
            shutil.copyfile(a, b)
            print(f"  [이전] 설정 복사: {fn}")
    old_prev = os.path.join(game_dir, "reframework", "mmx_outfit_files")
    new_files = os.path.join(game_dir, *conv.FILES_REL)
    if os.path.isdir(old_prev) and not os.path.isdir(new_files):
        try:
            os.rename(old_prev, new_files)
        except OSError:
            pass
    if install:
        install_script(game_dir)


def clean_alias(game_dir):
    """게임 안 스크립트가 만든 예비 경로 사본을 지운다 (natives/STM/R?? 중 표시 파일이 있는 것, wardrobe/_retry).
    예비 사본은 재질이 끝내 준비되지 않을 때 그 세션에서만 쓰는 것이라 남겨 둘 필요가 없다."""
    natives = os.path.join(game_dir, "natives", "STM")
    n = 0
    if os.path.isdir(natives):
        for d in os.listdir(natives):
            p = os.path.join(natives, d)
            if re.fullmatch(r"R[0-9A-Z]{2}", d) and os.path.exists(os.path.join(p, "_wardrobe_alias")):
                shutil.rmtree(p, ignore_errors=True)
                n += 1
    for sub in ("_retry", "_probe"):
        p = os.path.join(natives, "Art", "Model", "Character", conv.OUT_REL, sub)
        if os.path.isdir(p):
            shutil.rmtree(p, ignore_errors=True)
    if n:
        print(f"  [정리] 예비 경로 사본 {n}개 구역을 지웠습니다")


def install_script(game_dir):
    """자동 실행 폴더의 스크립트를 새 것으로 교체 (옛 스크립트는 도구 폴더의 backup 으로 옮김: 둘이 함께 돌면 충돌)"""
    autorun = os.path.join(game_dir, "reframework", "autorun")
    src = os.path.join(HERE, SCRIPT_NAME)
    if not os.path.exists(src):
        print(f"  [스크립트] {SCRIPT_NAME} 가 도구 폴더에 없어 설치하지 않음")
        return
    os.makedirs(autorun, exist_ok=True)
    old = os.path.join(autorun, OLD_SCRIPT_NAME)
    if os.path.exists(old):
        bdir = os.path.join(HERE, "backup_old_script")
        os.makedirs(bdir, exist_ok=True)
        shutil.move(old, os.path.join(bdir, OLD_SCRIPT_NAME))
        print("  [스크립트] 옛 스크립트(mmx_outfit.lua)를 자동 실행 폴더에서 뺐습니다 (도구 폴더 backup_old_script 에 보관)")
    dst = os.path.join(autorun, SCRIPT_NAME)
    if not (os.path.exists(dst) and open(dst, "rb").read() == open(src, "rb").read()):
        shutil.copyfile(src, dst)
        print(f"  [스크립트] {SCRIPT_NAME} 설치/갱신")


def rollback(game_dir):
    """새 구조에서 예전 구조로 되돌린다 (스크립트와 폴더 이름만. 전용 텍스처·새 설정은 남겨 둠)"""
    autorun = os.path.join(game_dir, "reframework", "autorun")
    new = os.path.join(autorun, SCRIPT_NAME)
    if os.path.exists(new):
        os.remove(new)
    old_b = os.path.join(HERE, "backup_old_script", OLD_SCRIPT_NAME)
    if os.path.exists(old_b):
        shutil.copyfile(old_b, os.path.join(autorun, OLD_SCRIPT_NAME))
    chars = os.path.join(game_dir, "natives", "STM", "Art", "Model", "Character")
    old_tree, new_tree = os.path.join(chars, "mmx"), os.path.join(chars, conv.OUT_REL)
    if os.path.isdir(new_tree) and not os.path.isdir(old_tree):
        os.rename(new_tree, old_tree)
    old_prev, new_files = os.path.join(game_dir, "reframework", "mmx_outfit_files"), os.path.join(game_dir, *conv.FILES_REL)
    if os.path.isdir(new_files) and not os.path.isdir(old_prev):
        os.rename(new_files, old_prev)
    print("되돌렸습니다. 예전 재질 파일은 backup 의 mmx_sync.py 로 다시 변환해야 할 수 있습니다 (재질 경로가 바뀌었으므로).")


def parse_name(stem):
    """Vortex/넥서스 파일 이름 → (이름, 모드 번호, 버전)"""
    m = re.match(r"^(.*?)-(\d+)-([0-9A-Za-z]+(?:-[0-9A-Za-z]+)*?)-(\d{9,10})(?:\.\d+)?$", stem)
    if m:
        return m.group(1).strip(), m.group(2), m.group(3).replace("-", ".")
    m = re.match(r"^(.*?) (\d+) ([0-9][\w.]*) \d{4}-\d{2}-\d{2}T[\d-]+Z \w+$", stem)
    if m:
        return m.group(1).strip(), m.group(2), m.group(3)
    return stem.strip(), None, None


def fingerprint(path):
    if os.path.isdir(path):
        n, sz, mt = 0, 0, 0
        for r, _, fs in os.walk(path):
            for f in fs:
                st = os.stat(os.path.join(r, f))
                n, sz, mt = n + 1, sz + st.st_size, max(mt, int(st.st_mtime))
        return f"dir:{n}:{sz}:{mt}"
    st = os.stat(path)
    return f"file:{st.st_size}:{int(st.st_mtime)}"


def is_own_package(path):
    """옷장 꾸러미 자신인지 (본체·실행용. 모드 매니저의 Mods 폴더에 함께 놓여 있으므로 외형 모드로 읽지 않게)"""
    if "wardrobe" not in os.path.basename(path).lower() or not path.lower().endswith(".zip"):
        return False
    try:
        import zipfile
        with zipfile.ZipFile(path) as z:
            return any(n.replace("\\", "/").lower().endswith(("reframework/wardrobe_tool/wardrobe_sync.py", "reframework/wardrobe_tool/runtime_version")) for n in z.namelist())
    except Exception:
        return False


def collect(game_dir, fluffy_mods=None, staging=None):
    fluffy_mods = fluffy_mods or os.path.join(game_dir, "Games", "MonsterHunterWilds", "Mods")
    found = {}   # label -> source 정보 (Vortex 우선)
    vortex_files = set()
    dep = os.path.join(fluffy_mods, "vortex.deployment.json")
    if os.path.exists(dep):
        d = json.load(open(dep, encoding="utf-8"))
        stg = staging or d.get("stagingPath")
        for f in d.get("files", []):
            rel = f["relPath"]
            vortex_files.add(rel.lower())
            if not rel.lower().endswith(".zip"):
                continue
            path = os.path.join(stg, f["source"], rel)
            if is_own_package(path):
                continue
            stem = os.path.splitext(os.path.basename(rel))[0]
            name, modid, ver = parse_name(stem)
            found[name] = {"label": name, "path": path, "origin": "vortex", "modid": modid,
                           "version": ver, "old_label": stem}
    if os.path.isdir(fluffy_mods):
        for fn in sorted(os.listdir(fluffy_mods)):
            if not fn.lower().endswith(".zip") or fn.lower() in vortex_files:
                continue
            if is_own_package(os.path.join(fluffy_mods, fn)):
                continue
            stem = os.path.splitext(fn)[0]
            name, modid, ver = parse_name(stem)
            found.setdefault(name, {"label": name, "path": os.path.join(fluffy_mods, fn), "origin": "local",
                                    "modid": modid, "version": ver, "old_label": stem})
    # 도구 폴더의 Mods: zip 파일 또는 모드를 풀어 둔 폴더 (모드 매니저에 같은 이름의 모드가 있으면 그쪽이 먼저)
    try:
        os.makedirs(MODS_DIR, exist_ok=True)
    except OSError:
        pass
    if os.path.isdir(MODS_DIR):
        skipped = []
        for fn in sorted(os.listdir(MODS_DIR)):
            full = os.path.join(MODS_DIR, fn)
            if os.path.isdir(full):
                stem = fn
            elif fn.lower().endswith(".zip"):
                stem = os.path.splitext(fn)[0]
            else:
                if fn.lower().endswith((".rar", ".7z")):
                    skipped.append(fn)
                continue
            name, modid, ver = parse_name(stem)
            found.setdefault(name, {"label": name, "path": full, "origin": "folder",
                                    "modid": modid, "version": ver, "old_label": stem})
        if skipped:
            print(f"  [Mods 폴더] zip 이 아니라서 읽지 못한 파일 {len(skipped)}개 (압축을 풀어 폴더째 넣거나 zip 으로 다시 묶어 주세요): " + ", ".join(skipped[:5]))
    if os.path.exists(SOURCES_TXT):
        for line in open(SOURCES_TXT, encoding="utf-8-sig"):
            p = line.strip().strip('"')
            if not p or p.startswith("#"):
                continue
            if not os.path.exists(p):
                print(f"  [소스 목록] 없음: {p}")
                continue
            stem = os.path.splitext(os.path.basename(p.rstrip("/\\")))[0]
            name, modid, ver = parse_name(stem)
            found.setdefault(name, {"label": name, "path": p, "origin": "local",
                                    "modid": modid, "version": ver, "old_label": stem})
    return found


def fail_why(e):
    """변환하지 못한 까닭 (화면이 글로 바꿔 보여 주는 짧은 이름)"""
    import zipfile
    import zlib
    if isinstance(e, (zipfile.BadZipFile, zlib.error, EOFError)):
        return "zip"
    if isinstance(e, NotImplementedError) or (isinstance(e, RuntimeError) and "encrypted" in str(e)):
        return "zip_kind"   # 지원하지 않는 압축 방식, 암호가 걸린 zip
    if isinstance(e, OSError):
        import errno
        return "disk" if e.errno == errno.ENOSPC else "read"
    return "error"


def main_items(rec):
    return {i["id"]: i for i in (rec or {}).get("items", []) if i.get("kind") == "main" and i.get("part") in (1, 2, 3, 4, 5)}


def sync_change(label, tag, before, after):
    """모드 하나가 이번 동기화로 어떻게 바뀌었는지: 외형 수, 버전, 없어진 외형"""
    a, b = main_items(before), main_items(after)
    return {"label": label, "tag": tag, "n": len(b), "before": len(a) if before else None,
            "version": (after or before or {}).get("version"), "prev_version": (before or {}).get("version") if after and before else None,
            "origin": (after or before or {}).get("origin"),
            "lost": [{"id": k, "name": v.get("name"), "part": v.get("part")} for k, v in a.items() if k not in b]}


def find_problems(sources, recs, real_missing, why_failed):
    """손봐야 할 모드의 목록 (게임 밖 관리 화면의 '문제 있는 모드')"""
    out = []
    for label in sorted(set(real_missing) | set(why_failed) | {k for k, v in recs.items() if v.get("tex_lack") or v.get("skin_miss")}, key=str.lower):
        rec = recs.get(label) or {}
        base = {"label": label, "version": rec.get("version") or (sources.get(label) or {}).get("version"), "n": len(main_items(rec))}
        if label in why_failed:
            out.append(dict(base, k="fail", why=why_failed[label]["why"], err=why_failed[label]["err"], fp=why_failed[label]["fp"], kept=bool(rec.get("items"))))
        if label in real_missing and label in sources:
            exts = sorted({e for _, e in real_missing[label]})
            out.append(dict(base, k="unread", parts=sorted({p for p, _ in real_missing[label] if p}), exts=exts, age=file_age(sources[label]["path"], exts)))
        if rec.get("items") and rec.get("tex_lack"):
            out.append(dict(base, k="tex", count=len(rec["tex_lack"])))
        elif rec.get("items") and rec.get("skin_miss"):
            out.append(dict(base, k="skin"))
    return out


def file_age(path, exts):
    """모드가 들고 온 그 종류의 파일이 지금 게임과 다른 버전용인지: "old" 예전 게임용 / "new" 더 새 게임용 / None 그 파일이 아예 없음"""
    try:
        names = conv.Source(path).names
    except Exception:
        return None
    got = set()
    for n in names:
        m = re.search(r"\.([a-z0-9]+)\.(\d+)$", n.lower())
        if m and m.group(1) in exts and m.group(2) != conv.RES_VER.get(m.group(1)):
            got.add("old" if int(m.group(2)) < int(conv.RES_VER.get(m.group(1), 0)) else "new")
    return "old" if "old" in got else ("new" if got else None)


def mod_kind(path):
    """모드가 옷장과 관련 있는지: "outfit" 헌터 외형 파일이 있음 / "texture" 텍스처(또는 그런 파일이 든 pak)만 있음 / None 관계없음"""
    try:
        src = conv.Source(path)
        names = [n.replace("\\", "/") for n in src.names]
        if src.is_zip:
            src.z.close()   # 관리 화면은 계속 떠 있으므로 모드 파일을 붙잡고 있지 않게
    except Exception:
        return "unknown"
    tex = False
    for n in names:
        low = n.lower()
        if conv.PART_RE.search(low) and ".mesh." in low or conv.PART_RE.search(low) and ".mdf2." in low:
            return "outfit"
        if low.endswith(conv.TEX_VER) or low.endswith(".pak"):
            tex = True
    return "texture" if tex else None


_PAK_OUTFIT = None


def pak_has_outfit(data):
    """pak 안에 헌터 방어구 모델이 있는지. pak 에는 파일 이름이 없고 해시만 있으므로, 아는 방어구 경로의 해시와 견준다"""
    global _PAK_OUTFIT
    if _PAK_OUTFIT is None:
        keys = set()
        for slot in conv._load_vanilla_parts():
            ag, p = slot.split("/")
            a, g = ag.split("_")
            for b in ("ch03", "ch02"):
                keys.add(conv._hash_key("natives/STM/Art/Model/Character/%s/%s/%s/%s/%s_%s_%s%s.mesh.%s" % (b, a, g, p, b, a, g, p, conv.FILE_VER["mesh"])))
        _PAK_OUTFIT = keys
    return not _PAK_OUTFIT.isdisjoint(conv._pak_toc(data))


def none_reason(path, origin):
    """외형이 하나도 나오지 않은 모드의 까닭 (관리 화면의 '문제 있는 모드'). 외형 모드가 아니면 None.
    모드 매니저에는 외형과 상관없는 모드도 섞여 있으므로 외형이 든 것이 확실할 때만 알리고,
    옷장 Mods 폴더에 직접 넣은 것(origin "folder")은 외형으로 쓰려고 넣은 것이므로 언제나 알린다."""
    mine = origin == "folder"
    try:
        src = conv.Source(path)
    except Exception:
        return None   # 열 수 없는 파일은 '변환 실패'로 따로 나온다
    try:
        ver, mesh = [], False
        for n in src.names:
            low = n.replace("\\", "/").lower()
            m = re.search(r"\.(mesh|mdf2)\.(\d+)$", low)
            if m and conv.PART_RE.search(low):
                mesh = mesh or m.group(1) == "mesh"
                ver.append((int(m.group(2)) > int(conv.FILE_VER[m.group(1)])) - (int(m.group(2)) < int(conv.FILE_VER[m.group(1)])))
        if ver:
            if 0 not in ver:
                return "old" if -1 in ver else "new"
            return "none" if mesh else ("nomesh" if mine else None)
        for n in src.names:
            if n.lower().endswith(".pak"):
                if src.is_zip:
                    with src.z.open(n) as f:
                        hit = pak_has_outfit(f)
                else:
                    hit = pak_has_outfit(os.path.join(path, n))
                if hit:
                    return "pak"
        inner = [n for n in src.names if n.lower().endswith((".zip", ".rar", ".7z"))]
        if inner and mine:
            return "nested"
        for n in inner:
            if n.lower().endswith(".zip"):
                import zipfile
                try:
                    with (src.z.open(n) if src.is_zip else open(os.path.join(path, n), "rb")) as f, zipfile.ZipFile(f) as z:
                        if any(conv.PART_RE.search(x.replace("\\", "/")) for x in z.namelist()):
                            return "nested"
                except Exception:
                    pass
        return "none" if mine else None
    except Exception:
        return None
    finally:
        if src.is_zip:
            src.z.close()


def peek(game_dir, fluffy_mods=None, staging=None):
    """동기화하면 무엇이 바뀌는지 미리 본다. 아무것도 쓰지 않는다 (파일 크기·날짜만 견주므로 빠름)."""
    data_dir = os.path.join(game_dir, *conv.DATA_REL)

    def load(name):
        try:
            with open(os.path.join(data_dir, name), encoding="utf-8") as f:
                return json.load(f)
        except (OSError, ValueError):
            return {}
    state = load("sync_state.json")
    recs = state.get("sources", {})
    has_cat = os.path.exists(os.path.join(data_dir, "catalog.json"))
    sources = collect(game_dir, fluffy_mods, staging)
    first = not has_cat or not state   # 아직 동기화하지 않았거나 모두 지운 뒤: 지난 실패 기록은 보지 않는다
    failed = {} if first else {p["label"]: p for p in load("run_result.json").get("problems", []) if p.get("k") == "fail"}
    users = {}   # 텍스처를 빌려 주는 모드 → 쓰는 외형 모드 수
    for k, v in recs.items():
        for d in v.get("tex_from", {}) if v.get("items") else ():
            users[d] = users.get(d, 0) + 1
    changes, mods, unread = [], [], []
    for label in sorted(set(sources) | set(recs), key=str.lower):
        s, rec = sources.get(label), recs.get(label)
        n = len(main_items(rec))
        base = {"label": label, "version": (s or rec).get("version"), "origin": (s or rec).get("origin"), "n": n}
        if rec and (rec.get("items") or label in users):
            mods.append(dict(base, kind="outfit" if rec.get("items") else "texture"))
        if not s:
            if rec.get("items"):
                changes.append(dict(base, tag="gone", ids=sorted(main_items(rec))))
            continue
        try:
            fp = fingerprint(s["path"])
        except OSError:
            fp = None
        if rec and rec.get("fp") == fp and rec.get("none"):
            unread.append(dict(base, why=rec["none"]))
        if fp is None or (rec and rec.get("fp") == fp):
            continue
        if label in failed and failed[label].get("fp") == fp:
            continue   # 지난번에 변환하지 못한 그 파일 그대로 → 문제 있는 모드에 나온다
        kind = mod_kind(s["path"])
        if not kind and not (rec or {}).get("items"):
            why = none_reason(s["path"], s["origin"])   # 동기화해도 나오지 않을 모드: 미리 알린다
            if why:
                unread.append(dict(base, why=why))
        if not rec:
            if kind:
                changes.append(dict(base, tag="add", kind=kind, n=None))
        elif rec.get("items") or label in users or kind in ("outfit", "texture"):
            changes.append(dict(base, tag="upd", kind=kind or "outfit", prev_version=rec.get("version"), users=users.get(label, 0), n=n if rec.get("items") else None))
    reason = None
    build = conv.game_build(game_dir)
    all_again = state.get("converter") != conv.CONVERTER_VERSION or state.get("pak_sig") not in (None, conv.VanillaPfb(game_dir).sig)
    if first:
        reason = "first"
    else:
        cat_game = state.get("game")
        if cat_game and build and cat_game != build:
            reason = "game"
        elif state.get("converter") != conv.CONVERTER_VERSION:
            reason = "wardrobe"
        elif all_again:
            reason = "paks"
    skipped = []
    if os.path.isdir(MODS_DIR):
        skipped = [fn for fn in sorted(os.listdir(MODS_DIR)) if fn.lower().endswith((".rar", ".7z"))]
    return {"changes": changes, "mods": mods, "reason": reason, "all": all_again and not first, "newer_ver": state.get("newer_ver") or None, "skipped": skipped, "unread": unread,
            "found": len(sources), "last_all": state.get("all_seconds")}


def unused_groups(res, max_groups=12, max_names=4):
    """쓰지 않는 파일을 자리별로 묶어 옷장 창 풍선에 보여 줄 목록 (2026-12-19).
    [{"state": 지금 있는/없는 모드, "place": 자리 이름, "n": 개수, "bytes": 크기, "names": 파일 이름 몇 개}] (큰 것부터)"""
    gof = res.get("group_of")
    groups = {}
    def put(state, place, sz, k):
        g = groups.setdefault((state, place), {"state": state, "place": place, "n": 0, "bytes": 0, "names": []})
        g["n"] += 1
        g["bytes"] += sz
        g["names"].append(k.rsplit("/", 1)[-1])
    for _full, sz, k in res.get("dead") or []:
        try:
            state, place = gof(k) if gof else ("", "옷장 폴더")
        except Exception:
            state, place = "", "옷장 폴더"
        # 왜 남았는지: gone = 지우거나 끈 모드(목록에 없는 모드)의 자리, live = 설치된 모드의 자리에 남은 것 (옷장 창이 머리글로 바꿔 보여 줌)
        put({"지금 없는 모드": "gone", "지금 있는 모드": "live"}.get(state, ""), place, sz, k)
    for _full, sz, k in res.get("dead_prev") or []:
        put("", "미리보기 그림", sz, k)
    out = sorted(groups.values(), key=lambda g: (-g["bytes"], g["place"]))
    for g in out:
        g["names"] = sorted(set(g["names"]))[:max_names]
    return out[:max_groups]


def main():
    args = sys.argv[1:]
    opt = {}
    pos = []
    i = 0
    while i < len(args):
        if args[i] in ("--fluffy-mods", "--staging"):
            opt[args[i]] = args[i + 1]; i += 2
        elif args[i] == "--budget":
            opt["--budget"] = float(args[i + 1]); i += 2
        elif args[i] in ("--all", "--no-install", "--rollback", "--yes", "--from-game", "--from-manager"):
            opt[args[i]] = True; i += 1
        else:
            pos.append(args[i]); i += 1
    game_dir = pos[0] if pos else DEFAULT_GAME
    if opt.get("--rollback"):
        print("예전 구조(mmx)로 되돌립니다. 게임을 끈 상태에서 실행하세요.")
        if not opt.get("--yes"):
            input("계속하려면 Enter, 그만두려면 이 창을 닫으세요: ")
        rollback(game_dir)
        return
    if not os.path.isdir(os.path.join(game_dir, "reframework")):
        print(f"게임 폴더를 찾지 못했습니다: {game_dir}")
        return 2
    if not conv.tool_lock(game_dir):
        return 4
    migrate(game_dir, install=not (opt.get("--no-install") or PACKAGED))
    if not GAME_ON:
        clean_alias(game_dir)   # 게임이 켜져 있을 때는 건드리지 않는다 (게임이 쓰고 있을 수 있는 예비 사본)
    reg = conv.Registry(game_dir)
    data_dir = os.path.join(game_dir, *conv.DATA_REL)
    state_path = os.path.join(data_dir, "sync_state.json")
    state = {}
    if os.path.exists(state_path):
        state = json.load(open(state_path, encoding="utf-8"))
    prev = state.get("sources", {}) if state.get("converter") == conv.CONVERTER_VERSION else {}
    # 변환 규칙이나 게임 파일이 바뀌어 전부 다시 변환할 때도, 전에 있던 모드인지는 이 기록으로 가린다 (결과 표시용:
    # 이것이 없으면 옷장을 업데이트한 뒤의 동기화에서 이미 있던 모드가 모두 '추가'로 나온다)
    was = state.get("sources", {})
    # 게임 원본 프리팹: 게임이 업데이트되어 pak 이 바뀌었으면 원본 프리팹도 바뀌었을 수 있으므로 모든 소스를 다시 변환한다
    vp = conv.vanilla_store(game_dir)
    pak_sig = vp.sig
    if prev and state.get("pak_sig") not in (None, pak_sig):
        print("  [게임 파일이 바뀜] 게임 원본 프리팹을 다시 꺼내고 모든 소스를 다시 변환합니다")
        prev = {}
    # 게임이 업데이트로 읽는 파일 버전을 올렸는지 (pak 이 바뀐 뒤 한 번만 확인). 올랐으면 옷장도 외형 모드도 새로 나와야 한다:
    # 그때까지 옷장은 외형을 씌우지 않는다 (카탈로그의 newer_ver)
    newer_ver = state.get("newer_ver") or {}
    if state.get("pak_sig") != pak_sig or newer_ver or "newer_ver" not in state:
        newer_ver = vp.newer_versions()
    if newer_ver:
        txt = ", ".join(f"{k}.{conv.RES_VER[k]} → {v}" for k, v in sorted(newer_ver.items()))
        print(f"  [주의] 게임이 읽는 파일 버전이 올랐습니다: {txt}")
        conv.note("warn", f"게임 업데이트로 파일 형식이 바뀌었습니다 ({txt}). 새 형식을 지원하는 옷장과 외형 모드가 나올 때까지 외형을 씌우지 않습니다.")
    # 게임에서 실행될 때: 이번에 게임을 켠 뒤 불러온 적이 있는 외형·애드온의 모드는 이번에 건드리지 않고 다음으로 미룬다.
    # (2026-12-20 게임 시험: 게임은 한 번 불러온 경로를 게임을 끌 때까지 메모리의 것으로 쓴다. 같은 경로에 새 내용을 쓰면 이번 실행에는
    #  반영되지 않고, 아직 안 불러온 파일만 새 내용이라 섞일 수 있다. 옷장이 worn.json 에 고른 것 + 불러온 것의 id 와 텍스처 애드온 구역을 적어 준다)
    worn_labels, deferred = set(), []
    if GAME_ON:
        try:
            worn = json.load(open(os.path.join(data_dir, "worn.json"), encoding="utf-8"))
            worn_ids = {str(x) for x in (worn.get("items") or [])}
            conv.KEEP_ZONES.update(str(x) for x in (worn.get("codes") or []))
        except Exception:
            worn_ids = set()
        for label, rec in prev.items():
            for it in rec.get("items", []):
                iid = it.get("id", "")
                if iid in worn_ids or re.sub(r"/\d$", "", iid) in worn_ids:
                    worn_labels.add(label)
                    break
    added, updated, reconv, failed = [], [], [], []
    changes, why_failed = [], {}   # 게임 밖 관리 화면의 표에 쓰는 자세한 내용 (sync_changes), 변환하지 못한 까닭
    aliases = dict(state.get("aliases", {}))
    if not state:
        # 처음 옮겨 올 때: 예전 동기화가 만들어 둔 '옛 항목 이름 → 새 항목 이름' 연결을 이어받음
        old_state = os.path.join(game_dir, *OLD_DATA_REL, "sync_state.json")
        if os.path.exists(old_state):
            try:
                aliases = dict(json.load(open(old_state, encoding="utf-8")).get("aliases", {}))
            except Exception:
                pass
    # 첫 동기화: 예전 카탈로그 항목의 id 도 별칭 대상
    sources = collect(game_dir, opt.get("--fluffy-mods"), opt.get("--staging"))
    # 이름 조각(id 앞부분) 충돌 확인
    pre = Counter(conv.slug(s["label"], 24) for s in sources.values())
    dup = [k for k, v in pre.items() if v > 1]
    if dup:
        print("  [경고] 이름 앞부분이 겹치는 소스:", dup)
    t0 = time.time()
    # 다른 소스에서 텍스처를 찾기 위한 색인 (필요할 때 처음 만들어짐)
    ext = conv.Externals([(k, v["path"], v.get("modid")) for k, v in sorted(sources.items(), key=lambda kv: kv[0].lower())], game_dir)
    fps = {}
    def fp_of(label):
        if label not in fps:
            try:
                fps[label] = fingerprint(sources[label]["path"]) if label in sources else None
            except OSError:
                fps[label] = None
        return fps[label]
    snap_now = conv.snapshot_key(game_dir)[0]
    new_sources, items_all = {}, []
    n_conv = n_reuse = n_copied = n_new_tex = 0
    # UTC 기준으로 기록 (어느 PC/환경에서 실행해도 같게)
    from datetime import datetime, timezone
    now = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    budget = opt.get("--budget")
    incomplete = False
    def save_state():
        keep = dict(prev)
        keep.update(new_sources)
        conv.dump_json(state_path, {"converter": conv.CONVERTER_VERSION, "sources": keep, "aliases": aliases, "pak_sig": pak_sig, "newer_ver": newer_ver}, indent=1)
    order = sorted(sources, key=str.lower)
    # 지난번에 필요한 텍스처를 찾지 못한 소스: 그사이 그 텍스처를 가진 모드가 들어왔으면 다시 변환한다
    # (예: 외형 모드를 먼저 넣어 동기화하고, '꼭 함께 설치'하라는 텍스처 모드를 나중에 넣은 경우)
    any_src_changed = any((prev.get(k) or {}).get("fp") != fp_of(k) for k in order)
    def lacked(label, old):
        if any(ext.has(t, label) for t in old.get("tex_want") or []):
            return True
        return bool(old.get("skin_miss")) and any_src_changed
    for idx, label in enumerate(order):
        s = sources[label]
        if budget and time.time() - t0 > budget and not (prev.get(label) and not opt.get("--all")):
            incomplete = True
            continue
        try:
            fp = fingerprint(s["path"])
            fps[label] = fp
        except OSError as e:
            print(f"  [읽기 실패] {label}: {e}")
            why_failed[label] = {"fp": None, "why": "read", "err": f"{type(e).__name__}: {e}"[:300]}
            keep = prev.get(label) or was.get(label)
            if keep:
                new_sources[label] = keep; items_all += keep.get("items", [])
            continue
        old = prev.get(label)
        # 텍스처를 빌려 온 다른 소스가 바뀌었으면 이 소스도 다시 변환
        # (그 소스가 지금 없으면 그대로 둔다: 전에 옮겨 둔 텍스처를 계속 쓴다. 다시 들어왔을 때 내용이 다르면 그때 다시 변환한다)
        deps_same = all(d not in sources or fp_of(d) == dfp for d, dfp in (old or {}).get("tex_from", {}).items())
        if old and deps_same and lacked(label, old):
            deps_same = False
        # 고정해 둔 몸 피부와 지금 설치된 몸 피부가 다르면(피부 모드를 바꿈) 다시 변환. 설치된 피부가 없으면 고정해 둔 것을 유지
        if snap_now and (old or {}).get("skin_snap") not in (None, snap_now):
            deps_same = False
        if old and old.get("fp") == fp and deps_same and not opt.get("--all"):
            rec = old
            n_reuse += 1
        elif old and label in worn_labels:
            # 이번 실행에서 불러온 외형의 모드: 예전 변환 결과를 그대로 두고 다음 동기화로 미룬다
            rec = old
            n_reuse += 1
            deferred.append(label)
            print(f"  [미룸] {label}: 이번에 게임을 켠 뒤 불러온 외형이라 이번에는 바꾸지 않음 (다음에 게임을 켜면 옷장이 마저 동기화)")
        else:
            conv.progress(idx, len(order) + 4, label)   # (2026-12-18) 진행 막대 = 모드 수 + 뒤의 네 단계 (100% 는 정말 끝났을 때만)
            try:
                items, copied, al = conv.convert_source(game_dir, s["path"], pkg_label=label, old_label=s["old_label"], modid=s.get("modid"), reg=reg, externals=ext)
            except Exception as e:
                if isinstance(e, conv.FileBusy):
                    print(f"  [미룸] {label}: 게임이 쓰고 있는 파일이 있어 이번에는 바꾸지 못함 ({os.path.basename(str(e.filename))})")
                    deferred.append(label)
                    if not old:
                        incomplete = True   # 게임이 쓰는 파일 때문에 처음 변환을 못 한 것은 다음 실행에서 이어서 한다
                else:
                    print(f"  [변환 실패] {label}: {e}")
                    failed.append(label)
                    why_failed[label] = {"fp": fp, "why": fail_why(e), "err": f"{type(e).__name__}: {e}"[:300]}
                    conv.done_line(label, "fail", 0)
                # 전에 변환해 둔 것이 있으면 그것을 계속 쓰고, 처음 보는 모드면 그 모드만 빼고 진행한다
                # (2026-12-28: 예전에는 처음 보는 모드 하나가 실패하면 목록을 아예 바꾸지 않아, 망가진 zip 하나가 전체 동기화를 막았다)
                keep = old or was.get(label)
                if keep:
                    new_sources[label] = keep; items_all += keep.get("items", [])
                continue
            n_conv += 1
            n_copied += copied
            new_tex = [e for e in conv.EXTRACTED if e["source"] == label]
            if new_tex:
                print(f"  [텍스처] {label}: {len(new_tex)}개를 전용 구역에 둠 ({sum(e['bytes'] for e in new_tex) // (1024 * 1024)} MB)")
                n_new_tex += len(new_tex)
                multi = sum(1 for e in new_tex if e.get("providers", 1) > 1)
                if multi:
                    print(f"      (같은 텍스처를 여러 곳이 제공: {multi}개 - 하나를 골라 사용)")
                by = Counter(e["provider"] for e in new_tex if e.get("provider"))
                for prov, cnt in sorted(by.items()):
                    print(f"      (이 모드 밖에서 가져옴: {prov} {cnt}개)")
                del conv.EXTRACTED[:]
            aliases.update(al)
            known = old or was.get(label)
            changed = known is not None and (known.get("version") != s["version"] or known.get("fp") != fp)
            deps = conv.DEPENDS.pop(label, set())
            want, lack = sorted(conv.WANT.pop(label, set())), sorted(conv.LACK.pop(label, set()))
            rule = conv.skin_rule_for(label, s.get("modid"))
            rec = dict(s, fp=fp, items=items, synced=now, skin_snap=None if ((rule and rule.get("key")) or label in conv.SAME_MOD_SKIN) else (snap_now or (old or {}).get("skin_snap")), skin_by=("rule" if (rule and rule.get("key")) else ("mod" if label in conv.SAME_MOD_SKIN else None)), tex_from={d: fp_of(d) for d in sorted(deps) if d in sources},
                       tex_installed=sorted(d for d in deps if d not in sources), tex_want=want, tex_lack=lack, skin_miss=label in conv.SKIN_MISS,
                       updated=now if changed else (known or {}).get("updated"),
                       prev_version=(known or {}).get("version") if changed else (known or {}).get("prev_version"))
            if not main_items(rec):
                why = none_reason(s["path"], s["origin"])
                rec["none"] = why if not items or why != "none" else None   # 다른 모드에 붙는 애드온만 든 모드는 알리지 않는다
            if items:
                tag = "업데이트" if changed else ("새로 추가" if not known else "다시 변환")
                print(f"  [{tag}] {label} ({s['origin']} {s['version'] or ''}) 항목 {len(items)}")
                (updated if changed else (added if not known else reconv)).append({"label": label, "n": len(items)})
            if items or (known or {}).get("items"):
                ch = sync_change(label, "upd" if changed else ("add" if not known else "re"), known, rec)
                changes.append(ch)
                conv.done_line(label, ch["tag"], ch["n"])
        for it in rec.get("items", []):
            it["origin"] = rec["origin"]
            it["version"] = rec.get("version")
            it["modid"] = rec.get("modid")
            if rec.get("skin_by"):
                it["skin_by"] = rec["skin_by"]   # 원래 피부의 까닭 (옷장 창: 같은 모드의 피부 / 모드가 정한 피부)
            it["source"] = label
            it["updated"] = rec.get("updated")
        new_sources[label] = rec
        items_all += rec.get("items", [])
        if rec is not old:
            os.makedirs(data_dir, exist_ok=True)
            save_state()   # 중간에 끊겨도 다음 실행에서 이어서 진행
            reg.save()
    if incomplete:
        save_state()
        if failed:
            print(f"\n처음 변환하는 모드가 실패해 목록을 바꾸지 않았습니다: {', '.join(failed)}")
        else:
            print(f"\n시간 제한으로 중간 저장 (변환 {n_conv}개). 다시 실행하면 이어서 진행합니다.")
        if FROM_GAME:
            for lb in failed:
                conv.note("warn", f"{lb}: 변환하지 못했습니다. 이 모드를 빼거나 고친 뒤 다시 동기화해 주세요. 목록은 바꾸지 않았습니다.")
            conv.write_result(game_dir, "sync", failed=failed, incomplete=True, added=added, updated=updated,
                              reconverted=reconv, removed=[], deferred=sorted(set(deferred)))
        sys.exit(2)
    for k in [k for k in prev if k not in new_sources and k in worn_labels]:
        new_sources[k] = prev[k]
        items_all += prev[k].get("items", [])
        deferred.append(k)
        print(f"  [미룸] {k}: 모드가 사라졌지만 이번에 게임을 켠 뒤 불러온 외형이라 이번에는 목록에 남겨 둠")
    removed = [k for k, v in was.items() if k not in new_sources and v.get("items")]
    for k in removed:
        print(f"  [제거됨] {k} - 목록에서 뺌 (복사해 둔 파일은 남겨 둠)")
        changes.append(sync_change(k, "gone", was[k], None))
    # 별칭이 다른 별칭을 가리키면 끝까지 따라감
    for k in list(aliases):
        seen, v = {k}, aliases[k]
        while v in aliases and v not in seen:
            seen.add(v); v = aliases[v]
        aliases[k] = v
    # 게임 원본 재질을 쓰는 외형(자기 재질 파일 없음)인데, 그 원본 재질 경로에 낱개 파일이 설치되어 있으면 표시해 둔다.
    # (다른 모드가 그 자리에 깔아 둔 재질이 대신 읽혀 모습·색이 달라짐. 설치 상태에 따라 달라지므로 동기화할 때마다 다시 판정)
    natives = os.path.join(game_dir, "natives", "STM")
    n_shadow = 0
    for it in items_all:
        fb = it.get("material_fallback")
        if fb and "mdf2" not in it.get("files", {}):
            sh = os.path.exists(os.path.join(natives, *(fb + ".45").split("/")))
            it["fallback_shadowed"] = sh
            n_shadow += 1 if sh else 0
    if n_shadow:
        print(f"  [참고] 원본 재질 자리에 다른 모드 파일이 설치된 외형 {n_shadow}개 (툴팁에 표시)")
    # 게임 원본 '기본 몸'(6번 부위) 파일이 있는 방어구를 미리 적어 둔다.
    # (옷장은 몸통 외형에 기본 몸이 없으면 그 짝 방어구의 게임 원본 기본 몸을 쓴다. 예전에는 실행 중에 불러 보고 없으면 포기했는데,
    #  없는 파일을 게임에 요청하는 것은 로딩이 끝나지 않는 원인이 될 수 있어, 있는지를 여기서 판단해 둔다. 알 수 없는 것은 적지 않는다 = 쓰지 않음)
    vanilla6 = {}
    for it in items_all:
        if it.get("part") != 2:
            continue
        m6 = re.search(r"/[cm]h0[23]_(\d{3})_(\d{3})\d\.mesh$", (it.get("files") or {}).get("mesh", ""))
        if not m6:
            continue
        for pre in ("ch02", "ch03"):
            key6 = "%s_%s_%s" % (pre, m6.group(1), m6.group(2))
            if key6 in vanilla6:
                continue
            base6 = "Art/Model/Character/%s/%s/%s/6/%s_%s_%s6" % (pre, m6.group(1), m6.group(2), pre, m6.group(1), m6.group(2))
            ok6 = True
            for ext6 in ("mesh", "mdf2"):   # (이름 주의: 'ext' 는 위에서 만든 텍스처 색인이다. 덮어쓰면 뒤의 피부 목록 만들기가 실패한다)
                rel6 = "natives/STM/" + base6 + "." + ext6 + "." + conv.FILE_VER[ext6]
                loose = os.path.exists(os.path.join(game_dir, *rel6.split("/")))
                inpak = None if loose else vp.has_file(rel6)
                if not loose and inpak is None:
                    ok6 = None
                    break
                if not (loose or inpak):
                    ok6 = False
                    break
            if ok6 is not None:
                vanilla6[key6] = ok6
    # 카탈로그가 가리키는 파일(모델·재질·물리·설정·프리팹)이 게임이 읽을 수 있는 상태로 실제로 있는지 전부 확인한다.
    # 없는 것은 missing_files 에 적고, 옷장은 그 경로를 게임에 요청하지 않는다 (없는 파일 요청 = 로딩이 끝나지 않는 원인이 될 수 있음).
    # 예: 옛 버전 형식으로 배포된 물리 파일(.chain2.13) 은 폴더에 있어도 지금 게임(.14)이 읽지 못한다.
    missing_files, seen_paths = [], set()

    def _audit(o):
        if isinstance(o, dict):
            for v in o.values():
                _audit(v)
        elif isinstance(o, list):
            for v in o:
                _audit(v)
        elif isinstance(o, str) and "/" in o and o not in seen_paths:
            seen_paths.add(o)
            ver = conv.RES_VER.get(o.rsplit(".", 1)[-1])
            if not ver:
                return
            rel = "natives/STM/" + o + "." + ver
            if os.path.exists(os.path.join(game_dir, *rel.split("/"))):
                return
            if vp.has_file(rel) is False:
                missing_files.append(o)
    for it in items_all:
        for k in ("files", "vanilla_files", "material_fallback", "avp", "pfb", "hair_adjust", "direct"):
            if k in it:
                _audit(it[k])
    real_missing = {}   # 소스 이름 → {(부위, 종류)}: 게임이 읽을 수 없는 파일 (문제 있는 모드 표시용)
    if missing_files:
        mset = set(missing_files)

        def _hits(o):
            if isinstance(o, str):
                return [o] if o in mset else []
            return [x for v in (o.values() if isinstance(o, dict) else o if isinstance(o, list) else ()) for x in _hits(v)]
        for it in items_all:
            hit = [x for k in ("files", "vanilla_files", "material_fallback", "avp", "pfb", "hair_adjust", "direct") if k in it for x in _hits(it[k])]
            if hit:
                real_missing.setdefault(it.get("source"), set()).update((it.get("part"), p.rsplit(".", 1)[-1]) for p in hit)
        conv.note("warn", f"게임이 읽을 수 없는 파일 {len(missing_files)}개. 이 파일을 쓰는 조합은 고를 수 없게 막아 두었습니다.")
        print(f"  [주의] 게임이 읽을 수 없는 파일을 가리키는 항목 {len(missing_files)}개 - 옷장은 이 파일들을 요청하지 않습니다:")
        for mp in missing_files[:20]:
            print("      " + mp)
    # 옷장이 게임에 건네는 프리팹 사본(direct 의 조합별 프리팹)이 가리키는 물리·모델 파일이 실제로 있는지도 확인한다.
    # 없는 물리 파일(chain2)을 가리키는 프리팹으로 부위를 만들게 하면 게임의 '다시 만들기'가 끝나지 않아, 캐릭터가 사라진 채로 남는다
    # (2026-12-17 확인: '물리 애드온 중 하나를 꼭 설치'하게 되어 있는 모드에서 물리 애드온을 고르지 않은 조합의 프리팹. 예: CHUN LI (AJARAKAN) 몸통·다리).
    # 그런 프리팹은 missing_files 에 적는다 → 옷장은 그 프리팹을 쓰지 않고, 그 부위를 게임 원본 프리팹으로 만든 뒤 예전 방식으로 끼운다.
    # 관절 제약(jcns)과 재질(mdf2)이 없는 것은 게임이 그냥 넘어가는 것을 확인했으므로(풀드레스, Mangie) 세지 않는다.
    ref_pat = re.compile(rb"(?:[\x20-\x7e]\x00){6,}")
    ref_known, bad_pfb, bad_src = {}, [], set()
    for it in items_all:
        for st in ((it.get("direct") or {}).get("sets") or []):
            for pth in sorted(set((st.get("vars") or {}).values())):
                if pth in seen_paths and pth in missing_files:
                    continue
                try:
                    data = open(os.path.join(natives, *(pth + "." + conv.RES_VER["pfb"]).split("/")), "rb").read()
                except OSError:
                    continue
                for m in ref_pat.findall(data):
                    t = m.decode("utf-16le")
                    rext = t.rsplit(".", 1)[-1].lower()
                    # '@' 로 시작하는 것은 파일 경로가 아니라 다른 뜻의 이름이라(옷장이 따로 둔 메쉬 자리 등) 여기서 판단하지 않는다
                    if "/" not in t or t.startswith("@") or rext not in ("chain2", "clsp", "mesh"):
                        continue
                    k = t.lower()
                    if k not in ref_known:
                        rel = "natives/STM/" + t + "." + conv.RES_VER[rext]
                        ref_known[k] = os.path.exists(os.path.join(game_dir, *rel.split("/"))) or (vp.has_file(rel) is not False)
                    if not ref_known[k]:
                        bad_pfb.append(pth)
                        bad_src.add(it.get("source") or it["id"].split("/")[0])
                        break
    if bad_pfb:
        missing_files.extend(x for x in bad_pfb if x not in missing_files)
        conv.note("info", f"물리 애드온을 하나 켜야 쓸 수 있는 조합 {len(bad_pfb)}개 (모드 {len(bad_src)}개). 고르면 필요한 애드온이 자동으로 켜집니다.")
        print(f"  [참고] 물리 애드온을 골라야 제대로 만들어지는 외형 조합 {len(bad_pfb)}개 (모드 {len(bad_src)}개: {', '.join(sorted(bad_src)[:8])})")
        print("         애드온 없이 고르면 옷장이 예전 방식(물리 없음)으로 보여 줍니다. 물리 애드온을 켜면 설치했을 때와 같게 만들어집니다.")
    # 이름이 바뀐 외형(별칭이 있는 것)은 없어진 것으로 세지 않는다
    now_ids = {i["id"] for i in items_all}
    for ch in changes:
        ch["lost"] = [x for x in ch["lost"] if aliases.get(x["id"], x["id"]) not in now_ids]
    problems = find_problems(sources, new_sources, real_missing, why_failed)
    none = sorted((k for k, v in new_sources.items() if k in sources and v.get("none")), key=str.lower)
    if none:
        conv.note("warn", f"외형을 읽지 못한 모드 {len(none)}개. 어떤 모드이고 왜인지는 옷장 관리 앱(Wardrobe Manager)의 '문제 있는 모드'에서 볼 수 있습니다.")
        for k in none:
            print(f"  [읽지 못함] {k}: {new_sources[k]['none']}")
    catalog = {"version": 1, "parts": conv.PART_NAMES, "items": items_all, "aliases": aliases, "synced": now, "vanilla6": vanilla6, "missing_files": missing_files,
               "game": conv.game_build(game_dir), "newer_ver": newer_ver or None}
    os.makedirs(data_dir, exist_ok=True)
    conv.progress(len(order), len(order) + 4, "목록 저장")
    # 재질별 채색 기본값 (2026-12-19): 옷장 창이 '제작자가 재질에 넣어 둔 색'을 게임 안에서 읽지 않고 이 값으로 쓴다
    n_scdef = 0
    for it in items_all:
        m = (it.get("files") or {}).get("mdf2")
        if not m:
            continue
        try:
            with open(os.path.join(game_dir, "natives", "STM", *m.split("/")) + ".45", "rb") as f:
                sd = conv.mdf2_sc_defaults(f.read())
        except OSError:
            sd = {}
        if sd:
            it["sc_def"] = sd
            n_scdef += 1
        else:
            it.pop("sc_def", None)
    print(f"  재질별 채색 기본값: 외형·애드온 {n_scdef}개")
    conv.dump_json(os.path.join(data_dir, "catalog.json"), catalog, indent=1)
    conv.dump_json(state_path, {"converter": conv.CONVERTER_VERSION, "sources": new_sources, "aliases": aliases, "pak_sig": pak_sig, "newer_ver": newer_ver,
                                "game": conv.game_build(game_dir), "all_seconds": int(time.time() - t0) if n_conv and not n_reuse else state.get("all_seconds")}, indent=1)
    with_items = [k for k, v in new_sources.items() if v.get("items")]
    c = Counter((i["part"], i["kind"]) for i in items_all)
    print(f"\n소스 {len(new_sources)}개 중 외형 모드 {len(with_items)}개 / 변환 {n_conv}, 그대로 {n_reuse}, "
          f"새로 복사한 파일 {n_copied}개, {time.time() - t0:.0f}초")
    for (p, k), v in sorted(c.items()):
        print(f"  부위 {p}({conv.PART_NAMES.get(p)}) {k}: {v}")
    # 외형의 메쉬를 직접 가리키는 프리팹 사본 (게임이 처음부터 그 외형의 파일로 부위를 만들게 하는 데 씀)
    mains = [i for i in items_all if i["kind"] == "main" and i["part"] in (1, 2, 3, 4, 5) and i.get("files", {}).get("mesh")]
    n_dir = sum(1 for i in mains if i.get("direct"))
    n_var = sum(len(st["vars"]) for i in mains if i.get("direct") for st in i["direct"]["sets"])
    print(f"\n직접 만들 수 있는 외형 {n_dir}/{len(mains)}개 (프리팹 사본 {n_var}개)")
    if vp.fetched:
        print(f"  게임 원본 프리팹 {vp.fetched}개를 게임 파일에서 새로 꺼냄")
    if vp.error:
        print(f"  [주의] 게임 파일에서 원본 프리팹을 꺼내지 못함: {vp.error}")
        conv.note("warn", "게임 파일을 읽지 못해 일부 외형은 물리가 빠질 수 있습니다. 게임 파일이 온전한지 Steam 에서 확인한 뒤 다시 동기화해 주세요.")
        print("         모드가 프리팹을 갖고 있지 않은 외형은 예전 방식(만든 뒤 메쉬 교체)으로 동작합니다.")
    rest = [i for i in mains if not i.get("direct")]
    if rest:
        print(f"  예전 방식으로 남는 외형 {len(rest)}개:")
        for i in rest[:20]:
            print(f"    {i['id']}")
        if len(rest) > 20:
            print(f"    … 외 {len(rest) - 20}개")
    capped = sorted({x for st in conv.DIRECT_STATS.values() for x in st.get("capped", [])})
    if capped:
        print(f"  조합이 많아 일부 물리 옵션을 런타임 교체로 남긴 외형 {len(capped)}개: " + ", ".join(capped[:6]) + (" …" if len(capped) > 6 else ""))
    # 게임 안에서 외형별로 고를 수 있는 몸 피부 목록
    try:
        # 다른 모드의 텍스처를 바꾸는 애드온 (게임 안 피부 탭의 '애드온' 칸)
        conv.progress(len(order) + 1, len(order) + 4, "피부·애드온 목록")
        tex_addons = []
        try:
            tex_addons = conv.build_texture_addons(reg, game_dir, os.path.join(game_dir, "natives", "STM"), ext)
            for nm in conv.KEPT:
                print(f"  [미룸] 텍스처 애드온 {nm}: 이번에 게임을 켠 뒤 불러온 텍스처라 이번에는 바꾸지 않음 (다음에 게임을 켜면 옷장이 마저 동기화)")
                deferred.append(nm)
            if tex_addons:
                print(f"\n옷장에서 켜고 끌 수 있는 텍스처 애드온 {len(tex_addons)}가지:")
                for ad in tex_addons:
                    print(f"  {ad['code']}  {ad['group']} › {ad['name']}  (파일 {len(ad['files'])}개, 외형 모드 {ad['mods']}개에 쓰임)" + ("  [하나만: 묶음 %d]" % ad["set"] if ad.get("set") else ""))
        except Exception as e:
            print(f"  [애드온 목록] 만들지 못함: {e}")
        skins = conv.build_skin_library(reg, game_dir, os.path.join(game_dir, "natives", "STM"), ext, addons=tex_addons)
        print(f"\n고를 수 있는 몸 피부 {len(skins)}가지:")
        for sk in skins:
            print(f"  {sk['code']}  {sk['label']}  ({', '.join(x.replace('f_body_', '').replace('.tex', '') for x in sk['files'])})" + ("  ← 지금 설치된 피부" if sk.get("current") else ""))
    except Exception as e:
        print(f"  [피부 목록] 만들지 못함: {e}")
    reg.save()
    n_skins = None
    try:
        n_skins = len(skins)
    except Exception:
        pass
    result = {
        "sources": {"total": len(new_sources), "mods": len(with_items),
                    "by_origin": dict(Counter(v.get("origin") for v in sources.values()))},
        "outfits": len(mains), "skins": n_skins,
        "added": added, "updated": updated, "reconverted": reconv,
        "removed": removed, "deferred": sorted(set(deferred)), "failed": failed,
        "seconds": int(time.time() - t0),
        "changes": changes, "problems": problems, "n_conv": n_conv,
    }
    if FROM_GAME:
        # 쓰지 않게 된 파일이 얼마나 되는지 (옷장 창의 '정리' 옆에 보여 줌)
        conv.progress(len(order) + 2, len(order) + 4, "쓰지 않는 파일 세기")
        try:
            import wardrobe_clean as wclean
            res = wclean.analyze(game_dir)
            dead = res["dead"] + res["dead_prev"]
            result["unused"] = {"n": len(dead), "bytes": sum(x[1] for x in dead), "groups": unused_groups(res)}
        except Exception as e:
            print(f"  [참고] 쓰지 않는 파일을 세지 못함: {e}")
        conv.write_result(game_dir, "sync", **result)
        print("\n--- 파일 검사 ---")
        conv.progress(len(order) + 3, len(order) + 4, "파일 검사")
        try:
            import wardrobe_check as wcheck
            sys.argv = [sys.argv[0], game_dir]
            rc = wcheck.main()
            if rc:
                conv.note("warn", "파일 검사에서 문제가 발견되었습니다. 기록을 확인해 주세요.")
                conv.write_result(game_dir, "sync", **result)
        except Exception as e:
            print(f"  [파일 검사] 하지 못함: {e}")
        conv.progress(len(order) + 4, len(order) + 4, "")
        return 0
    if n_new_tex:
        print(f"\n새 텍스처 {n_new_tex}개가 추가됐습니다.")
    print("\n게임에서 Reset Scripts 를 누르면 반영됩니다. (게임을 새로 켜면 자동 반영)")


if __name__ == "__main__":
    conv.run_logged("옷장 되돌리기" if "--rollback" in sys.argv else "옷장 동기화", True, main)
