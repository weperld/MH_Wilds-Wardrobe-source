# -*- coding: utf-8 -*-
"""
옷장 파일 검사기 (게임을 켜지 않고 변환 결과만 검사)
 - 카탈로그의 모든 항목: 메쉬/재질/물리/설정 파일이 제자리에 있는지
 - 재질이 참조하는 텍스처: 전용 구역 텍스처가 실제로 있는지,
   아직 Fluffy 가 설치한 낱개 파일이나 설치된 모드 pak 에 기대는 참조가 남았는지
 - 재질 파일 형식(재질 이름 목록)을 읽을 수 있는지, 옛 경로(/mmx/)가 남았는지

사용: python wardrobe_check.py [게임 폴더]
결과: 화면 요약 + <게임 폴더>/reframework/data/wardrobe/check_report.json
"""
import glob
import json
import re
import os
import struct
import sys
from collections import Counter, defaultdict

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import wardrobe_convert as conv

DEFAULT_GAME = r"C:\Program Files (x86)\Steam\steamapps\common\MonsterHunterWilds"
_HERE = os.path.dirname(os.path.abspath(__file__))
if os.path.basename(_HERE).lower() == "wardrobe_tool" and os.path.basename(os.path.dirname(_HERE)).lower() == "reframework":
    DEFAULT_GAME = os.path.dirname(os.path.dirname(_HERE))   # 꾸러미로 설치된 상태: 게임 폴더를 자기 위치에서 알아냄


def mdf2_material_names(d):
    if d[:4] != b"MDF\x00":
        return None
    cnt = struct.unpack_from("<H", d, 6)[0]
    names = []
    for i in range(cnt):
        off = struct.unpack_from("<Q", d, 0x10 + i * 100)[0]
        if not (0 < off < len(d) - 2):
            return None
        e = off
        while e + 1 < len(d) and d[e:e + 2] != b"\x00\x00":
            e += 2
        names.append(d[off:e].decode("utf-16le", "replace"))
    return names


def all_pak_has(game):
    """게임 폴더의 모든 pak(게임 원본·업데이트·DLC·설치된 모드)에 그 파일이 들어 있는지 묻는 함수를 돌려준다. 목차를 못 읽으면 None"""
    paks = sorted(set(glob.glob(os.path.join(glob.escape(game), "*.pak")) + glob.glob(os.path.join(glob.escape(game), "dlc", "*.pak"))
                      + glob.glob(os.path.join(glob.escape(game), "pak_mods", "*.pak"))))
    tocs = []
    for pk in paks:
        if os.path.getsize(pk) < 64:
            continue   # 모드 매니저가 자리만 잡아 둔 빈 pak
        try:
            tocs.append(conv._game_pak_toc(pk)[0])
        except Exception as e:
            print(f"  [참고] pak 목차를 읽지 못해 '게임에 있는지' 확인을 건너뜀: {os.path.basename(pk)} ({e})")
            return None

    def has(rel):
        h = (conv._mm3(rel.lower().encode("utf-16le")), conv._mm3(rel.upper().encode("utf-16le")))
        return any(h in t for t in tocs)
    return has


def fluffy_owner_map(game):
    """낱개 파일 → 그 파일을 설치한 모드 이름 (Fluffy Mod Manager 의 설치 기록). 기록이 없으면 빈 표"""
    out = {}
    for ini in glob.glob(os.path.join(glob.escape(game), "Games", "*", "installed.ini")):
        name = None
        try:
            for line in open(ini, encoding="utf-8", errors="replace"):
                line = line.strip()
                if line.startswith("[") and line.endswith("]"):
                    name = line[1:-1]
                elif line.startswith("ModName="):
                    name = line[8:] or name
                elif line.startswith("file=") and name:
                    out[line[5:].replace("\\", "/").lower()] = name
        except OSError:
            pass
    return out


def scan_installed_materials(game, natives, pak_has, skip=()):
    """설치된 모든 낱개 재질 파일(mdf2)이 가리키는 텍스처가 실제로 있는지 확인한다 (옷장 것이 아닌 다른 모드 포함).
    없는 텍스처를 가리키는 재질이 화면에 나오면 게임의 불러오기가 끝나지 않을 수 있다 (무한 로딩).
    흔한 원인: 그 텍스처를 가진 모드(텍스처 팩·필수 파일)를 모드 매니저에서 꺼 둠.
    돌려주는 값: (검사한 재질 수, [(재질 파일, 설치한 모드 이름, [없는 텍스처...])])"""
    owners = fluffy_owner_map(game)
    skip = {x.lower() for x in skip}
    bad, n, known = [], 0, {}
    for root, _, fs in os.walk(natives):
        for fn in fs:
            if not fn.lower().endswith(".mdf2." + conv.FILE_VER["mdf2"]):
                continue
            full = os.path.join(root, fn)
            rel = os.path.relpath(full, natives).replace("\\", "/")
            if rel.rsplit(".", 1)[0].lower() in skip:
                continue
            n += 1
            try:
                d = open(full, "rb").read()
            except OSError:
                continue
            miss = []
            for t in sorted({x.lstrip("@") for x in conv.texture_refs(d)}):
                k = t.lower()
                if k not in known:   # 같은 텍스처를 여러 재질이 가리키므로 한 번만 확인한다 (pak 목차 먼저: 디스크를 안 건드림)
                    known[k] = pak_has("natives/STM/" + t + conv.TEX_VER) or os.path.exists(os.path.join(natives, *(t + conv.TEX_VER).split("/")))
                if not known[k]:
                    miss.append(t)
            if miss:
                bad.append((rel, owners.get(("natives/STM/" + rel).lower(), ""), miss))
    return n, bad


def main():
    pos = [a for a in sys.argv[1:] if not a.startswith("--")]
    game = pos[0] if pos else DEFAULT_GAME
    natives = os.path.join(game, "natives", "STM")
    data_dir = os.path.join(game, *conv.DATA_REL)
    reg = conv.Registry(game)
    cat_path = os.path.join(data_dir, "catalog.json")
    items = json.load(open(cat_path, encoding="utf-8"))["items"] if os.path.exists(cat_path) else None
    if items is None:
        # 카탈로그가 없으면 전용 폴더의 재질 파일만 훑어 본다
        items = []
        root = os.path.join(natives, "Art", "Model", "Character", conv.OUT_REL)
        for f in glob.glob(os.path.join(root, "**", "*.mdf2.45"), recursive=True):
            rel = os.path.relpath(f, natives).replace("\\", "/")[:-3]
            items.append({"id": rel, "source": rel.split("/")[4], "files": {"mdf2": rel}})
    toc = conv.installed_pak_toc(game)
    pak_has = all_pak_has(game)
    exists_cache = {}

    def ex(rel_with_ver):
        k = rel_with_ver.lower()
        if k not in exists_cache:
            exists_cache[k] = os.path.exists(os.path.join(natives, *rel_with_ver.split("/")))
        return exists_cache[k]

    def bad_tex(t):   # 낱개 파일로 두면 게임이 읽지 못하는 텍스처면 그 까닭 (게임이 부위의 준비를 끝없이 기다린다)
        k = "bad:" + t.lower()
        if k not in exists_cache:
            fp = os.path.join(natives, *(t + conv.TEX_VER).split("/"))
            with open(fp, "rb") as f:
                h = f.read(4096)
            exists_cache[k] = "스트리밍용 껍데기 텍스처" if conv.tex_streams(h) else "끝이 잘린 텍스처" if conv.tex_short(h, os.path.getsize(fp)) else ""
        return exists_cache[k]

    def ex_any(rel):   # 버전 숫자를 모르는 파일
        k = "any:" + rel.lower()
        if k not in exists_cache:
            exists_cache[k] = bool(glob.glob(os.path.join(natives, *rel.split("/")) + ".*"))
        return exists_cache[k]

    errors, per_src = [], defaultdict(Counter)
    dep_loose, dep_pak = defaultdict(set), defaultdict(set)
    dep_avp = defaultdict(set)   # 사본 없이 게임 경로의 설정 파일(설치된 모드 것)에 기대는 방어구 자리
    slot_re = re.compile(r"/(?:ch0[23]|mh0[23])_(\d{3})_(\d{3})\d\.")
    seen_mdf2 = {}
    for it in items:
        s = it.get("source", "?")
        per_src[s]["항목"] += 1
        for kind, rel in (it.get("files") or {}).items():
            if "/mmx/" in rel.lower():
                errors.append((s, it["id"], f"옛 경로가 남음: {rel}"))
            if not ex_any(rel):
                errors.append((s, it["id"], f"{kind} 파일 없음: {rel}"))
        if it.get("pfb") and not ex_any(it["pfb"]):
            errors.append((s, it["id"], f"프리팹 사본 없음: {it['pfb']}"))
        if it.get("pfb"):
            per_src[s]["프리팹"] += 1
        # 외형의 메쉬를 직접 가리키는 프리팹 사본: 사본이 있는지, 사본 안의 전용 경로(구역 코드로 시작)가 가리키는 파일이 있는지
        dr = it.get("direct")
        if dr:
            per_src[s]["직접"] += 1
            mesh = (it.get("files") or {}).get("mesh", "")
            for st in dr.get("sets", []):
                for key, rel in st.get("vars", {}).items():
                    per_src[s]["사본"] += 1
                    fp = os.path.join(natives, *(rel + "." + conv.PFB_VER).split("/"))
                    if not os.path.exists(fp):
                        errors.append((s, it["id"], f"직접 가리키는 프리팹 사본 없음: {rel}"))
                        continue
                    data = open(fp, "rb").read()
                    refs = [pth for _, pth in conv._pfb_paths(data)]
                    if not st.get("when") and set(key) <= set("-.") and mesh and mesh.lower() not in {r.lower() for r in refs}:
                        errors.append((s, it["id"], f"사본이 외형의 메쉬를 가리키지 않음: {rel}"))
                    for r in refs:
                        if reg.is_private(r) and not ex_any(r):
                            errors.append((s, it["id"], f"사본이 가리키는 파일 없음: {r} ({rel})"))
        elif it.get("kind") == "main" and it.get("part") in (1, 2, 3, 4, 5) and (it.get("files") or {}).get("mesh"):
            per_src[s]["예전 방식"] += 1
        if it.get("avp") and not ex(it["avp"] + ".3"):
            errors.append((s, it["id"], f"설정 사본 없음: {it['avp']}"))
        if not it.get("avp"):
            for v in (it.get("files") or {}).values():
                m = slot_re.search(v)
                if m:
                    a, g = m.group(1), m.group(2)
                    if any(ex(f"GameDesign/Equip/_Prefab/Armor/{sex}/{a}/{g}/{a}_{g}_avp.user.3") for sex in ("Male", "Female")):
                        dep_avp[s].add(f"{a}_{g}")
                    break
        rel = (it.get("files") or {}).get("mdf2")
        if not rel or rel in seen_mdf2:
            continue
        seen_mdf2[rel] = True
        p = os.path.join(natives, *(rel + ".45").split("/"))
        if not os.path.exists(p):
            continue
        d = open(p, "rb").read()
        if mdf2_material_names(d) is None:
            errors.append((s, it["id"], "재질 파일을 읽을 수 없음(형식)"))
        for t in {x.lstrip("@") for x in conv.texture_refs(d)}:
            if reg.is_private(t):
                per_src[s]["전용 텍스처 참조"] += 1
                if not ex(t + conv.TEX_VER):
                    errors.append((s, it["id"], f"전용 텍스처 없음: {t}"))
                elif bad_tex(t):
                    errors.append((s, it["id"], f"{bad_tex(t)}: {t}"))
            elif "/mmx/" in t.lower():
                errors.append((s, it["id"], f"옛 경로 텍스처 참조: {t}"))
            elif ex(t + conv.TEX_VER):
                dep_loose[s].add(t)
            elif conv._hash_key("natives/STM/" + t + conv.TEX_VER) in toc:
                dep_pak[s].add(t)
            elif pak_has is None:
                per_src[s]["게임 원본(추정) 참조"] += 1
            elif pak_has("natives/STM/" + t + conv.TEX_VER):
                per_src[s]["게임 원본 참조"] += 1
            else:
                # 낱개 파일도, 설치된 모드 pak 도, 게임 원본도 아님 = 어디에도 없는 텍스처
                errors.append((s, it["id"], f"텍스처가 어디에도 없음: {t}"))
    n_err = len(errors)
    print(f"항목 {len(items)}개 / 재질 파일 {len(seen_mdf2)}개 검사")
    print(f"오류 {n_err}건")
    for s, iid, msg in errors[:40]:
        print(f"  [오류] {s} | {iid} | {msg}")
    if n_err > 40:
        print(f"  ... 외 {n_err - 40}건 (check_report.json 참고)")
    tl = sum(len(v) for v in dep_loose.values())
    tp = sum(len(v) for v in dep_pak.values())
    print(f"아직 Fluffy 설치에 기대는 텍스처 참조: 낱개 파일 {tl}개(모드 {len(dep_loose)}개), 설치된 모드 pak {tp}개(모드 {len(dep_pak)}개)")
    for s in sorted(set(dep_loose) | set(dep_pak)):
        ex1 = sorted(dep_loose.get(s, set()) | dep_pak.get(s, set()))[:2]
        print(f"  {s}: 낱개 {len(dep_loose.get(s, ()))}, pak {len(dep_pak.get(s, ()))}  예) {ex1[0] if ex1 else ''}")
    ta = sum(len(v) for v in dep_avp.values())
    # 참고용(문제 아님): 방어구 설정을 들고 오지 않는 외형은 게임 경로의 설정을 읽는데, 그 자리에 다른 설치 모드의 설정 파일이 놓여 있는 경우.
    # Fluffy 로 설치해도 같은 파일이 쓰이므로 결과는 설치 상태와 같다. 그 모드를 끄면 기준이 게임 원본 설정으로 바뀐다.
    print(f"[참고] 설치된 다른 모드의 방어구 설정을 따르는 자리: {ta}개(모드 {len(dep_avp)}개) - 설치 상태와 같은 결과이며, 그 모드를 끄면 게임 원본 설정을 따릅니다")
    for s in sorted(dep_avp):
        print(f"  {s}: {', '.join(sorted(dep_avp[s]))}")
    # 설치된 다른 모드까지: 낱개 재질 파일이 가리키는 텍스처가 전부 있는지 (옷장 재질은 위에서 이미 확인했으므로 건너뜀)
    inst_bad, inst_n = [], 0
    if pak_has is not None:
        inst_n, inst_bad = scan_installed_materials(game, natives, pak_has, skip=seen_mdf2)
        print(f"설치된 다른 재질 파일 {inst_n}개 검사: 없는 텍스처를 가리키는 재질 {len(inst_bad)}개")
        if inst_bad:
            print("  [주의] 아래 재질은 없는 텍스처를 가리킵니다. 이 재질이 화면에 나오면 게임의 불러오기가 끝나지 않을 수 있습니다 (무한 로딩).")
            print("         보통 그 텍스처를 가진 모드(텍스처 팩·필수 파일)가 모드 매니저에서 꺼져 있을 때 생깁니다. 그 모드를 다시 켜 주세요.")
            for rel, owner, miss in inst_bad[:20]:
                print(f"    {rel}" + (f"  (설치한 모드: {owner})" if owner else ""))
                for t in miss[:4]:
                    print(f"        없는 텍스처: {t}")
                if len(miss) > 4:
                    print(f"        ... 외 {len(miss) - 4}개")
            if len(inst_bad) > 20:
                print(f"    ... 외 {len(inst_bad) - 20}개 (check_report.json 참고)")
    os.makedirs(data_dir, exist_ok=True)
    with open(os.path.join(data_dir, "check_report.json"), "w", encoding="utf-8") as f:
        json.dump({"errors": [list(e) for e in errors],
                   "installed_missing_textures": [{"mdf2": r, "mod": o, "missing": m} for r, o, m in inst_bad],
                   "dep_loose": {k: sorted(v) for k, v in dep_loose.items()},
                   "dep_pak": {k: sorted(v) for k, v in dep_pak.items()},
                   "dep_avp": {k: sorted(v) for k, v in dep_avp.items()},
                   "per_source": {k: dict(v) for k, v in per_src.items()}}, f, ensure_ascii=False, indent=1)
    return 1 if n_err else 0


if __name__ == "__main__":
    conv.run_logged("파일 검사", False, main)
