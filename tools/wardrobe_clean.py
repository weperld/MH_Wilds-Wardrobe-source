# -*- coding: utf-8 -*-
"""옷장 정리: 옷장이 게임 폴더에 꺼내 둔 사본 중, 지금 카탈로그가 쓰지 않는 것을 찾는다(기본) / 치운다(--apply).

치울 때는 바로 지우지 않고 게임 폴더의 _wardrobe_trash/<날짜>/ 아래로 '옮긴다' (게임은 그 폴더를 읽지 않는다).
게임에서 문제가 없으면 그 폴더를 지우면 되고, 문제가 있으면 그 폴더의 내용을 게임 폴더에 다시 덮어쓰면 원래대로 돌아간다.

모드를 Vortex·Fluffy 에서 제거하거나 업데이트하면, 동기화는 목록에서만 빼고 꺼내 둔 파일은 남긴다. 이 도구가 그것을 치운다.

보는 곳(옷장이 만든 곳만):
  1) natives/STM/Art/Model/Character/wardrobe/      외형별 사본(재질·프리팹 사본·피부별 재질·머리 설정 등)
  2) natives/STM/W??/ , natives/STM/S??/           전용 경로 구역(메쉬·텍스처·물리 / 피부)
  3) reframework/wardrobe_files/previews/           미리보기 그림
게임 원본이나 다른 도구가 설치한 파일은 보지도 지우지도 않는다.

'쓰는 파일'을 정하는 법:
  - 카탈로그(catalog.json)에 적힌 경로 전부에서 시작해서,
  - 그 파일들(재질·프리팹·설정) 안에 적힌 경로를 따라가며 더한다 (재질 → 텍스처, 프리팹 사본 → 메쉬·재질·물리 …),
  - 외형의 재질이 쓰이면 그 재질의 피부별 사본(_skin/<피부>/…)도 쓰는 것으로 본다,
  - 등록된 피부 구역(S??)은 통째로 쓰는 것으로 본다.

사용: python wardrobe_clean.py [게임 폴더] [--apply] [--yes]
"""
import json
import os
import re
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import wardrobe_convert as conv  # noqa: E402

VER_RE = re.compile(r"\.\d+$")
ZONE_RE = re.compile(r"^[WS][0-9A-Z]{2}$")
STR_RE = re.compile(rb"(?:[\x20-\x7e]\x00){6,}")
PARSE_EXT = ("mdf2", "pfb", "user")   # 안에 다른 파일의 경로가 적혀 있는 종류
LIST_NAME = "wardrobe_clean_list.txt"
TRASH_NAME = "_wardrobe_trash"   # 게임 폴더 바로 아래. 치운 파일을 옮겨 두는 곳


def key_of(rel):
    """디스크의 상대 경로 → 견주는 이름 (소문자, 버전 숫자 뺌)"""
    return VER_RE.sub("", rel.replace("\\", "/")).lower()


def scan(game_dir):
    """옷장이 만든 곳의 파일 전부: 이름 → [(전체 경로, 크기)]. 그리고 구역 이름들."""
    stm = os.path.join(game_dir, "natives", "STM")
    files = {}
    wrel = "Art/Model/Character/" + conv.OUT_REL
    roots = [(os.path.join(stm, *wrel.split("/")), wrel)]
    zones = []
    zone_dirs = conv.Registry(game_dir).zone_dirs()   # 이름이 코드보다 긴 구역 폴더(W5Zc_Laufey 등)는 기록에 있는 것만
    if os.path.isdir(stm):
        for n in sorted(os.listdir(stm)):
            if (ZONE_RE.match(n) or n == "WZZZ" or n.lower() in zone_dirs) and os.path.isdir(os.path.join(stm, n)):
                zones.append(n)
                roots.append((os.path.join(stm, n), n))
    for root, rel0 in roots:
        for dp, _dn, fn in os.walk(root):
            for f in fn:
                full = os.path.join(dp, f)
                rel = rel0 + "/" + os.path.relpath(full, root).replace("\\", "/")
                try:
                    sz = os.path.getsize(full)
                except OSError:
                    continue
                files.setdefault(key_of(rel), []).append((full, sz))
    prev = {}
    pdir = os.path.join(game_dir, *conv.FILES_REL, "previews")
    if os.path.isdir(pdir):
        for f in os.listdir(pdir):
            full = os.path.join(pdir, f)
            if os.path.isfile(full):
                prev[("/".join(conv.FILES_REL) + "/previews/" + f).lower()] = (full, os.path.getsize(full))
    return files, zones, prev


def strings_in(obj, out):
    if isinstance(obj, str):
        out.append(obj)
    elif isinstance(obj, dict):
        for v in obj.values():
            strings_in(v, out)
    elif isinstance(obj, list):
        for v in obj:
            strings_in(v, out)


def analyze(game_dir):
    data_dir = os.path.join(game_dir, *conv.DATA_REL)
    cat = json.load(open(os.path.join(data_dir, "catalog.json"), encoding="utf-8"))
    items = cat.get("items") or []
    if not items:
        raise RuntimeError("카탈로그에 항목이 없습니다. 동기화를 먼저 실행하세요. (아무것도 지우지 않음)")
    ns = {}
    try:
        ns = json.load(open(os.path.join(data_dir, "ns_map.json"), encoding="utf-8"))
    except Exception:
        pass
    skin_codes = sorted(set((ns.get("skins") or {}).values()))
    files, zones, prev = scan(game_dir)
    wroot = ("Art/Model/Character/" + conv.OUT_REL + "/").lower()
    skin_root = wroot + "_skin/"
    zone_low = {z.lower() for z in zones} | conv.Registry(game_dir).zone_dirs()

    def ours(k):
        return k.startswith(wroot) or (len(k) > 4 and k[3] == "/" and k[0] in "ws") or k.split("/", 1)[0] in zone_low

    live, queue, live_dirs, guessed = set(), [], set(), set()
    # 피부별 재질 사본의 폴더 이름: 피부 구역 코드 하나(예전 방식) 또는 '색.광택.몸노멀' 세 칸 조합(예: s02.s06.0, 0 = 바꾸지 않음).
    # 지금 있는 폴더 중 등록된 코드로만 이루어진 것은 쓰이는 것으로 본다 (게임 안에서 고를 때마다 스크립트가 만들어 두는 사본).
    codes_low = {c.lower() for c in skin_codes}
    skin_dirs = set(codes_low)
    for k in files:
        if k.startswith(skin_root):
            dn = k[len(skin_root):].split("/", 1)[0]
            parts = dn.split(".")
            # (2026-12-18: 텍스처 애드온을 켠 사본은 세 칸 뒤에 애드온 구역 코드가 더 붙는다. 예: s02.s02.0.s0c.s0e)
            if len(parts) >= 3 and all(x == "0" or x in codes_low for x in parts):
                skin_dirs.add(dn)

    def add(p, guess=False):
        k = key_of(p.lstrip("@"))
        if not ours(k) or k in live:
            return
        live.add(k)
        if guess:
            guessed.add(k)   # 있을 수도 있는 자리(피부별 사본): 없어도 이상한 것이 아니다
        if k in files:
            if k.rsplit(".", 1)[-1] in PARSE_EXT:
                queue.append(k)
        elif "." not in k.rsplit("/", 1)[-1]:
            live_dirs.add(k.rstrip("/") + "/")     # 폴더를 가리키는 값 (예: 머리 설정 폴더) → 그 아래 전부
        # 외형의 재질이 쓰이면 피부별 사본도 쓰인다
        if k.startswith(wroot) and not k.startswith(skin_root) and k.endswith(".mdf2"):
            for c in skin_dirs:
                add(skin_root + c + "/" + k[len(wroot):], True)

    all_strs = []
    strings_in(cat, all_strs)
    # 피부 목록(skins.json)이 가리키는 미리보기 그림도 쓰이는 것이다
    try:
        strings_in(json.load(open(os.path.join(data_dir, "skins.json"), encoding="utf-8")), all_strs)
    except Exception:
        pass
    live_prev = set()
    for s in all_strs:
        sl = s.replace("\\", "/")
        if sl.lower().startswith("/".join(conv.FILES_REL).lower() + "/previews/"):
            live_prev.add(sl.lower())
        elif "/" in sl:
            add(sl)
    while queue:
        k = queue.pop()
        for full, _sz in files.get(k, []):
            try:
                blob = open(full, "rb").read()
            except OSError:
                continue
            for mt in STR_RE.findall(blob):
                s = mt.decode("utf-16le")
                if "/" in s and "." in s.rsplit("/", 1)[-1]:
                    add(s)
    live_zone = tuple(c.lower() + "/" for c in skin_codes)     # 등록된 피부 구역은 통째로
    ld = tuple(sorted(live_dirs))
    dead = []
    for k, lst in files.items():
        if k in live or (live_zone and (k.startswith(live_zone) or (k.split("/", 1)[0] in zone_low and k[:3] in codes_low))) or (ld and k.startswith(ld)):
            continue
        dead.extend((full, sz, k) for full, sz in lst)
    dead_prev = [(full, sz, k) for k, (full, sz) in prev.items() if k not in live_prev]
    # 분류: 지금 있는 모드의 것인지
    cur_slugs = {it["id"].split("/")[0].lower() for it in items if "/" in it.get("id", "")}
    code_owner = {}
    for label, codes in (ns.get("sources") or {}).items():
        for c in codes:
            code_owner[c.lower()] = label
    state_labels = set()
    try:
        st = json.load(open(os.path.join(data_dir, "sync_state.json"), encoding="utf-8"))
        state_labels = {v.get("label") for v in (st.get("sources") or {}).values() if v.get("items")}
    except Exception:
        pass

    def group_of(k):
        if k.startswith(wroot):
            rest = k[len(wroot):].split("/")
            slug = rest[2] if rest[0] == "_skin" and len(rest) > 2 else rest[0]
            return ("지금 있는 모드" if slug in cur_slugs else "지금 없는 모드", "옷장 폴더/" + slug)
        code = k[:3]
        owner = code_owner.get(code)
        if owner and (not state_labels or owner in state_labels):
            return ("지금 있는 모드", "구역 %s (%s)" % (code.upper(), owner))
        return ("지금 없는 모드", "구역 %s%s" % (code.upper(), (" (" + owner + ")") if owner else ""))
    total_n = sum(len(v) for v in files.values()) + len(prev)
    total_sz = sum(sz for v in files.values() for _f, sz in v) + sum(sz for _f, sz in prev.values())
    return {"dead": dead, "dead_prev": dead_prev, "group_of": group_of, "total_n": total_n, "total_sz": total_sz,
            "live_n": len(live), "items": len(items), "ns": ns, "zones": zones, "state_labels": state_labels, "data_dir": data_dir,
            "missing": sorted(k for k in live if k not in files and k not in guessed and not k.endswith("/") and "." in k.rsplit("/", 1)[-1])}


def mb(n):
    return "%.1fMB" % (n / 1048576.0)


def report(res, list_path=None):
    dead, dead_prev, group_of = res["dead"], res["dead_prev"], res["group_of"]
    cats, groups = {}, {}
    for full, sz, k in dead:
        cat, grp = group_of(k)
        c = cats.setdefault(cat, [0, 0]); c[0] += 1; c[1] += sz
        g = groups.setdefault((cat, grp), [0, 0]); g[0] += 1; g[1] += sz
    psz = sum(sz for _f, sz, _k in dead_prev)
    n_all, sz_all = len(dead) + len(dead_prev), sum(sz for _f, sz, _k in dead) + psz
    print("옷장이 만든 파일 %d개 (%s) / 카탈로그 항목 %d개" % (res["total_n"], mb(res["total_sz"]), res["items"]))
    print("안 쓰는 파일 %d개 (%s)" % (n_all, mb(sz_all)))
    for cat in ("지금 없는 모드", "지금 있는 모드"):
        if cat in cats:
            print("  %s의 사본: %d개 (%s)" % (cat, cats[cat][0], mb(cats[cat][1])))
            top = sorted(((v[1], v[0], g) for (c2, g), v in groups.items() if c2 == cat), reverse=True)
            for sz, n, g in top[:8]:
                print("      %-46s %5d개 %9s" % (g[:46], n, mb(sz)))
            if len(top) > 8:
                print("      … 그 밖 %d곳" % (len(top) - 8))
    if dead_prev:
        print("  안 쓰는 미리보기 그림: %d개 (%s)" % (len(dead_prev), mb(psz)))
    if res["missing"]:
        print("  [참고] 카탈로그가 가리키는데 디스크에 없는 파일 %d개 (정리와 무관. 파일 검사 결과를 보세요)" % len(res["missing"]))
    if list_path:
        with open(list_path, "w", encoding="utf-8") as f:
            for full, sz, k in sorted(dead, key=lambda x: x[2]) + sorted(dead_prev, key=lambda x: x[2]):
                f.write("%10d  %s\n" % (sz, full))
        print("  전체 목록: " + list_path)
    return n_all, sz_all


def apply(res, game_dir):
    import shutil
    import time
    n = err = 0
    dirs = set()
    trash = os.path.join(game_dir, TRASH_NAME, time.strftime("%Y-%m-%d_%H%M%S"))
    res["trash"] = trash
    for full, _sz, _k in res["dead"] + res["dead_prev"]:
        try:
            dst = os.path.join(trash, os.path.relpath(full, game_dir))
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            try:
                os.replace(full, dst)
            except OSError:
                shutil.move(full, dst)
            n += 1
            dirs.add(os.path.dirname(full))
        except OSError:
            err += 1
    # 비게 된 폴더를 아래에서부터 치운다 (옷장이 만든 곳 안에서만)
    stm = os.path.join(game_dir, "natives", "STM")
    stops = {os.path.normcase(os.path.join(stm, "Art", "Model", "Character")), os.path.normcase(stm),
             os.path.normcase(os.path.join(game_dir, *conv.FILES_REL))}
    for d in sorted(dirs, key=len, reverse=True):
        while os.path.normcase(d) not in stops and os.path.isdir(d):
            try:
                os.rmdir(d)
            except OSError:
                break
            d = os.path.dirname(d)
    # 구역 기록에서 지운 것을 뺀다 (기록만 남아 있으면 구역 번호가 계속 묶여 있다)
    ns = res["ns"]
    if ns:
        gone = {k for _f, _sz, k in res["dead"]}
        tex = ns.get("tex") or {}
        for k in [k for k in tex if k in gone]:
            del tex[k]
        if res["state_labels"]:
            for label in [x for x in (ns.get("sources") or {}) if x not in res["state_labels"]]:
                codes = ns["sources"][label]
                if not any(os.path.isdir(os.path.join(stm, c)) for c in codes):
                    del ns["sources"][label]
        with open(os.path.join(res["data_dir"], "ns_map.json"), "w", encoding="utf-8") as f:
            json.dump(ns, f, ensure_ascii=False, indent=1)
    return n, err


def tree_size(root):
    n = sz = 0
    for dp, _dn, fn in os.walk(root):
        for f in fn:
            try:
                sz += os.path.getsize(os.path.join(dp, f)); n += 1
            except OSError:
                pass
    return n, sz


def rm_tree(root):
    """폴더를 통째로 지운다. (지운 파일 수, 지우지 못한 파일 수)"""
    ok = bad = 0
    for dp, dn, fn in os.walk(root, topdown=False):
        for f in fn:
            try:
                os.remove(os.path.join(dp, f)); ok += 1
            except OSError:
                bad += 1
        for d in dn:
            try:
                os.rmdir(os.path.join(dp, d))
            except OSError:
                pass
    try:
        os.rmdir(root)
    except OSError:
        pass
    return ok, bad


# 동기화가 만들어 내는 자료 파일 (사용자 설정 settings/outfits/presets/debug.json 은 여기에 없다 = 지우지 않는다)
MADE_DATA = ("catalog.json", "ns_map.json", "sync_state.json", "skins.json", "check_report.json", "worn.json")


def remove_all(game_dir):
    """옷장이 게임 폴더에 만들어 둔 것을 모두 지운다 (옷장을 제거하기 전에 쓰는 기능).
    지우는 것: 변환한 외형 사본, 옷장의 텍스처 구역(구역 표에 적힌 것만), 미리보기 그림, 치워 둔 파일, 꺼내 둔 게임 원본 프리팹, 목록·변환 기록.
    남기는 것: 사용자 설정(고른 외형·프리셋·화면 설정)."""
    stm = os.path.join(game_dir, "natives", "STM")
    data_dir = os.path.join(game_dir, *conv.DATA_REL)
    roots = [os.path.join(stm, "Art", "Model", "Character", conv.OUT_REL)]
    reg = conv.Registry(game_dir)
    zone_dirs = reg.zone_dirs()
    left = []
    if os.path.isdir(stm):
        for n in sorted(os.listdir(stm)):
            full = os.path.join(stm, n)
            if not os.path.isdir(full):
                continue
            if n.lower() in zone_dirs or os.path.exists(os.path.join(full, "_wardrobe_alias")):
                roots.append(full)
            elif ZONE_RE.match(n):
                left.append(n)
    roots.append(os.path.join(game_dir, *conv.FILES_REL))
    roots.append(os.path.join(game_dir, TRASH_NAME))
    roots.append(os.path.join(os.path.dirname(os.path.abspath(__file__)), "vanilla_pfb"))   # 변환 때 게임에서 꺼내 둔 원본 프리팹 (VanillaPfb)
    ok = bad = 0
    for i, r in enumerate(roots):
        conv.progress(i, len(roots), os.path.basename(r))
        if os.path.isdir(r):
            a, b = rm_tree(r)
            ok += a; bad += b
    for fn in MADE_DATA:
        fp = os.path.join(data_dir, fn)
        if os.path.exists(fp):
            try:
                os.remove(fp); ok += 1
            except OSError:
                bad += 1
    conv.progress(len(roots), len(roots), "")
    print("지움 %d개%s" % (ok, (", 지우지 못함 %d개 (게임이 쓰고 있는 파일입니다. 게임을 끈 뒤 다시 실행하면 지워집니다)" % bad) if bad else ""))
    if left:
        print("구역 표에 없는 폴더 %d개는 옷장 것인지 알 수 없어 그대로 두었습니다: %s" % (len(left), ", ".join(left[:10])))
        conv.note("info", "옷장 것인지 알 수 없는 폴더 %d개는 그대로 두었습니다." % len(left))
    if bad:
        conv.note("warn", "게임이 쓰고 있어 지우지 못한 파일 %d개. 게임을 끈 뒤 한 번 더 실행해 주세요." % bad)
    print("사용자 설정(고른 외형, 프리셋, 화면 설정)은 남겨 두었습니다.")
    conv.write_result(game_dir, "remove", removed_files=ok, busy=bad, unused={"n": 0, "bytes": 0})
    return 0 if not bad else 3


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    from_game = conv.FROM_GAME
    do_apply, yes = "--apply" in sys.argv, ("--yes" in sys.argv or from_game)
    game_dir = args[0] if args else None
    if not game_dir:
        import wardrobe_sync as wsync
        game_dir = wsync.DEFAULT_GAME
    if not os.path.isdir(os.path.join(game_dir, "reframework")):
        print("게임 폴더를 찾지 못했습니다: " + game_dir)
        return 2
    if ("--remove-all" in sys.argv or do_apply) and not conv.tool_lock(game_dir):
        return 4
    if "--remove-all" in sys.argv:
        return remove_all(game_dir)
    tdir = os.path.join(game_dir, TRASH_NAME)
    purged = {"n": 0, "bytes": 0}
    if os.path.isdir(tdir) and os.listdir(tdir):
        if from_game and do_apply:
            # 지난번 정리 때 치워 둔 파일은 그 뒤로 문제없이 지낸 것이므로 이번에 지운다 (치우기와 지우기 사이에 한 박자를 둠)
            pn, psz = tree_size(tdir)
            a, b = rm_tree(tdir)
            purged = {"n": a, "bytes": psz}
            print("지난번에 치워 둔 파일 %d개 (%s) 를 지웠습니다.%s" % (a, mb(psz), (" 지우지 못함 %d개" % b) if b else ""))
        else:
            print("[참고] 이전에 치워 둔 파일이 남아 있습니다: " + tdir + " (게임에서 문제가 없었다면 이 폴더를 지워도 됩니다)")
    try:
        res = analyze(game_dir)
    except RuntimeError as e:
        if not from_game:
            raise
        # 게임에서 실행됐을 때: 목록이 비어 있으면(동기화 전, 모두 지운 뒤) 치울 것을 판단할 수 없으므로 아무것도 하지 않고 끝낸다
        print(str(e))
        conv.note("info", "목록이 비어 있어 정리하지 않았습니다. 동기화를 먼저 해 주세요.")
        conv.write_result(game_dir, "clean", moved=0, busy=0, purged=purged)
        return 0
    n_all, sz_all = report(res, os.path.join(HERE, LIST_NAME))
    if not n_all:
        print("치울 것이 없습니다.")
        if from_game:
            conv.write_result(game_dir, "clean", moved=0, busy=0, purged=purged, unused={"n": 0, "bytes": 0})
        return 0
    if not do_apply:
        print("치우지 않았습니다. 치우려면 게임을 끈 뒤 '옷장 정리.bat' 를 실행하세요.")
        return 0
    if not yes:
        ans = input("위 %d개 (%s) 를 게임 폴더의 %s 폴더로 옮깁니다. 게임을 끈 상태여야 합니다. 진행하려면 y 를 입력하고 Enter: " % (n_all, mb(sz_all), TRASH_NAME))
        if ans.strip().lower() != "y":
            print("그만둡니다. 아무것도 옮기지 않았습니다.")
            return 0
    n, err = apply(res, game_dir)
    if from_game:
        if err:
            conv.note("warn", "게임이 쓰고 있어 치우지 못한 파일 %d개. 다음 정리 때 다시 시도합니다." % err)
        conv.write_result(game_dir, "clean", moved=n, busy=err, purged=purged, moved_bytes=sz_all, unused={"n": err, "bytes": 0})
    print("옮김 %d개%s" % (n, (", 옮기지 못함 %d개 (게임이 켜져 있거나 파일이 쓰이는 중일 수 있습니다)" % err) if err else ""))
    print("옮겨 둔 곳: " + res["trash"])
    print("  게임에서 외형이 정상이면 이 폴더를 지우세요. 문제가 있으면 이 폴더 안의 내용을 게임 폴더에 다시 덮어쓰면 원래대로 돌아갑니다.")
    return 0


if __name__ == "__main__":
    conv.run_logged("옷장 정리", False, main)
