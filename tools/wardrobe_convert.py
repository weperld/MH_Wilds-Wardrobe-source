# -*- coding: utf-8 -*-
"""
옷장(Wardrobe) 변환기
 - Fluffy 형식 모드(zip 또는 폴더)를 읽어 부위(1~6)별 외형 항목과 애드온으로 분류
 - 메쉬/재질/물리 파일을 전용 경로(natives/STM/Art/Model/Character/wardrobe/...)로 "복사"하고,
   재질이 쓰는 모드 텍스처도 전용 폴더(natives/STM/W??/...)에 두어 재질이 그 경로를 보게 한다
   → Fluffy 에 무엇이 설치되어 있는지와 무관하게 외형이 동작
   (기존 설치·원본은 건드리지 않음)
 - 런타임 스크립트가 읽을 catalog.json 생성 (Fluffy 메뉴 계층, 미리보기 이미지 포함)

사용: 보통은 wardrobe_sync.py 가 부른다. 직접: python wardrobe_convert.py <게임 폴더> <소스1> [소스2 ...]
  소스 = Fluffy 모드 zip 파일 또는 그것을 푼 폴더 (modinfo.ini 는 없어도 된다)
"""
import json
import os
import struct
import re
import shutil
import sys
import time
import zipfile
from pathlib import PurePosixPath

PART_NAMES = {1: "팔", 2: "몸통", 3: "머리", 4: "다리", 5: "허리", 6: "기본 몸"}
FILE_VER = {"mesh": "241111606", "mdf2": "45"}   # 현재 게임이 읽는 파일 버전
RES_EXT = {"mesh": "mesh", "mdf2": "mdf2", "chain2": "chain2", "clsp": "clsp", "jcns": "jcns"}
# 헌터 방어구 부위의 파일 경로. ch03/mh03 = 여성 몸, ch02/mh02 = 남성 몸 (mh0x 는 일부 모드가 자기 파일을 두는 폴더)
PART_RE = re.compile(r"(?:^|/)art/model/character/(ch0[23]|mh0[23])/(\d{3})/(\d{3})/(\d)/([^/]+)$", re.I)
# 남성 몸용 외형도 변환할지. 끄는 법: 이 파일 옆에 wardrobe_male.off 라는 빈 파일을 두거나, 환경 변수 WARDROBE_MALE=0
# (2026-12-29 사용자 결정: 남성 캐릭터로 게임에서 확인하지는 않았지만 켜서 배포하고, 문제는 제보를 받는다)
INCLUDE_MALE = os.environ.get("WARDROBE_MALE") != "0" and not os.path.exists(os.path.join(os.path.dirname(os.path.abspath(__file__)), "wardrobe_male.off"))


def is_male_dir(kind_dir):
    """부위 폴더 머리글자(ch02/mh02 = 남성 몸)"""
    return kind_dir[-1:] == "2"
SKIP_NAME_RE = re.compile(r"^-?\d*\s*-{3,}|^-+cover-+$|^-+warning-+$", re.I)

# ---------------------------------------------------------------- 피부 텍스처 분리
# 여러 바디 모드가 같은 공용 피부 경로(ch03/CommonTextures/skin/...)를 덮어쓰므로,
# 우리 복사본의 재질(mdf2)만 '글자 수가 같은' 전용 경로로 바꾸고 그 제작자의 피부 텍스처를 둔다.
#  - pkg: 소스 이름(zip/폴더 이름)에 대한 정규식
#  - key: 전용 경로 이름. "mmx/skin/<key>/" 가 "ch03/CommonTextures/skin/" 와 같은 길이(25자)가 되도록 자동으로 맞춤
#  - pak: 피부 텍스처를 꺼낼 모드 pak (게임 폴더 기준, 암호화되지 않은 모드 pak만)
SKIN_RULES = [
    # 확인된 개별 예외는 위에 (첫 번째로 맞는 규칙 사용). pak 이 없으면 mmx_skins.py 로 만들어 둔 피부를 그대로 씀
    # 기준은 넥서스 모드 번호(modids)만. (2026-12-20 사용자 결정) 이름은 일관되지 않을 수 있어 기준으로 쓰지 않는다 — 예전의 이름 예비 기준(pkg)은 뺐다.
    # 번호가 없는 직접 설치 모드는 같은 모드(같은 폴더)에 든 바탕 피부, 없으면 설치돼 있던 피부로 정해진다.
    # 3516 Echidna: 피부 분리 안 함 = Fluffy 로 직접 설치했을 때와 같은 공용 피부 (2026-12 확인)
    {"modids": {"3516"}, "key": None},
    # Ver.R 바디 기준 외형: 105 Ver.R Body, 2493 Sakuratide, 3937 Artian, 4479 Hope, 4278 Xu Wu, 3266 Hawkheart, 3587 Dark Elf Blader, 1034 Sukebei Blango
    {"modids": {"105", "2493", "3937", "4479", "4278", "3266", "3587", "1034"},
     "key": "verr_body_basic", "pak": "pak_mods/*VerRBodyTextures-0-basic.pak"},   # Fluffy 가 붙이는 번호(x00NN)는 설치할 때마다 바뀜
]
SKIN_OLD_PREFIX = "Art/Model/Character/ch03/CommonTextures/skin/"
SKIN_FILES = ["f_body_base_ALBD.tex", "f_body_base_NRRO.tex"]
SKIN_EXTRA = ["f_body_blend_NRM.tex"]   # 기본 피부 두 장과 함께 쓰이는 몸 노멀. 구할 수 있으면 같이 옮긴다
TEX_VER = ".241106027"
OUT_REL = "wardrobe"                                   # natives/STM/Art/Model/Character/<OUT_REL>/...
DATA_REL = ("reframework", "data", "wardrobe")        # 카탈로그·설정 (파일 수를 적게 유지: fs.glob 이 data 전체를 훑음)
FILES_REL = ("reframework", "wardrobe_files")         # 미리보기 이미지 등 덩치 큰 부속 파일


class Registry:
    """전용 경로 구역 관리.
    텍스처의 전용 경로 = 원래 경로의 맨 앞 3글자를 구역 코드로 바꾼 것 (글자 수가 같아야 재질 파일 안의 경로를 그대로 바꿔 쓸 수 있음)
      예) Art/Model/Character/ch04/.../x.tex → W03/Model/Character/ch04/.../x.tex
    구역 코드: 모드(소스)마다 W00~WZZ, 피부 종류마다 S00~SZZ. 같은 모드 안에서 같은 경로에 내용이 다른 파일이 있으면 코드를 하나 더 쓴다."""
    B36 = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"

    def __init__(self, game_dir):
        self.path = os.path.join(game_dir, *DATA_REL, "ns_map.json")
        d = {}
        if os.path.exists(self.path):
            d = json.load(open(self.path, encoding="utf-8"))
        self.sources = d.get("sources", {})   # 소스 이름 → [코드]
        self.skins = d.get("skins", {})       # 피부 key → 코드
        self.tex = d.get("tex", {})           # 전용 경로(소문자) → 내용 md5
        self.snap_last = d.get("snap_last")   # 마지막으로 고정해 둔 '설치된 몸 피부'의 key
        self.avp_pick = d.get("avp_pick", {}) # 후보가 여럿인 방어구 설정 중 고른 것 (설치돼 있던 것과 같은 내용)
        self.live = set()                     # 이번 실행에서 쓰인 전용 경로 (메쉬·재질·물리 파일; 쓰이지 않게 된 것을 치우는 데 씀)

    def _new(self, prefix):
        used = {c for cs in self.sources.values() for c in cs} | set(self.skins.values())
        for i in range(36 * 36):
            c = prefix + self.B36[i // 36] + self.B36[i % 36]
            if c not in used:
                return c
        raise RuntimeError("구역 코드가 모자랍니다")

    def codes_for(self, label):
        return list(self.sources.get(label, []))

    def new_code(self, label):
        c = self._new("W")
        self.sources.setdefault(label, []).append(c)
        return c

    def skin_code(self, key):
        if key not in self.skins:
            self.skins[key] = self._new("S")
        return self.skins[key]

    def is_private(self, t):
        t = t.lstrip("@")
        if not (len(t) > 3 and (t[:3] in self.skins.values() or any(t[:3] in cs for cs in self.sources.values()))):
            return False
        # 원래 경로의 맨 앞 폴더가 3글자(Art)가 아니면 구역 코드 뒤에 글자가 남는다 (Sorc_Laufey/… → W5Zc_Laufey/…): 기록에 있는 경로만
        return t[3] == "/" or t.lower() in self.tex

    def zone_dirs(self):
        """natives/STM 바로 아래에 옷장이 만든 구역 폴더 이름들(소문자): 구역 코드, 그리고 코드 뒤에 글자가 남은 폴더(기록에 적힌 것만)"""
        codes = {c.lower() for c in self.skins.values()} | {c.lower() for cs in self.sources.values() for c in cs}
        out = set(codes)
        paths = list(self.tex)
        try:
            sk = json.load(open(os.path.join(os.path.dirname(self.path), "skins.json"), encoding="utf-8"))
            paths += [a["code"] + r for a in sk.get("addons") or [] for r in a.get("files") or []]
        except (OSError, ValueError, KeyError, TypeError):
            pass
        for k in paths:
            top = k.split("/", 1)[0].lower()
            if top[:3] in codes:
                out.add(top)
        return out

    def save(self):
        os.makedirs(os.path.dirname(self.path), exist_ok=True)
        dump_json(self.path, {"sources": self.sources, "skins": self.skins, "tex": self.tex, "snap_last": self.snap_last, "avp_pick": self.avp_pick}, indent=1)



def skin_prefix(key):
    body = "mmx/skin/"
    room = len("ch03/CommonTextures/skin/") - len(body) - 1
    k = re.sub(r"[^a-z0-9_]", "_", key.lower())[:room].ljust(room, "_")
    return "Art/Model/Character/" + body + k + "/"


def _mm3(data, seed=0xFFFFFFFF):
    import struct
    c1, c2, h, n = 0xcc9e2d51, 0x1b873593, seed, len(data) // 4
    rotl = lambda x, r: ((x << r) | (x >> (32 - r))) & 0xffffffff
    for i in range(n):
        k = struct.unpack_from("<I", data, i * 4)[0]
        k = rotl((k * c1) & 0xffffffff, 15) * c2 & 0xffffffff
        h = (rotl(h ^ k, 13) * 5 + 0xe6546b64) & 0xffffffff
    t, k = data[n * 4:], 0
    if len(t) >= 3: k ^= t[2] << 16
    if len(t) >= 2: k ^= t[1] << 8
    if len(t) >= 1:
        k ^= t[0]; k = rotl((k * c1) & 0xffffffff, 15) * c2 & 0xffffffff; h ^= k
    h ^= len(data); h ^= h >> 16; h = h * 0x85ebca6b & 0xffffffff; h ^= h >> 13; h = h * 0xc2b2ae35 & 0xffffffff
    return h ^ (h >> 16)


def _mm3_state(data):
    """_mm3 의 앞부분만 계산해 둔 상태 (len(data) 는 4의 배수). 같은 머리에 꼬리만 다른 이름을 많이 견줄 때 _mm3_tail 과 함께 쓴다"""
    import struct
    h = 0xFFFFFFFF
    for (k,) in struct.iter_unpack("<I", data):
        k = k * 0xcc9e2d51 & 0xffffffff
        k = ((k << 15) | (k >> 17)) * 0x1b873593 & 0xffffffff
        h ^= k
        h = (((h << 13) | (h >> 19)) & 0xffffffff) * 5 + 0xe6546b64 & 0xffffffff
    return h


def _mm3_tail(h, tail, done):
    """_mm3_state 의 상태 h 에 남은 꼬리를 이어 끝까지 계산. done = 앞부분의 길이"""
    n = len(tail) // 4 * 4
    for i in range(0, n, 4):
        k = int.from_bytes(tail[i:i + 4], "little") * 0xcc9e2d51 & 0xffffffff
        k = ((k << 15) | (k >> 17)) * 0x1b873593 & 0xffffffff
        h ^= k
        h = (((h << 13) | (h >> 19)) & 0xffffffff) * 5 + 0xe6546b64 & 0xffffffff
    if len(tail) > n:
        k = int.from_bytes(tail[n:], "little") * 0xcc9e2d51 & 0xffffffff
        h ^= ((k << 15) | (k >> 17)) * 0x1b873593 & 0xffffffff
    h ^= done + len(tail)
    h ^= h >> 16; h = h * 0x85ebca6b & 0xffffffff; h ^= h >> 13; h = h * 0xc2b2ae35 & 0xffffffff
    return h ^ (h >> 16)


# ---- 게임이 켜진 상태에서 실행될 때(옷장 창의 '동기화' 버튼)를 위한 도우미 ----
GAME_ON = "--from-game" in sys.argv         # 옷장 실행 플러그인이 붙이는 표시: 게임이 켜져 있다 (불러온 외형은 건드리지 않고 미룸)
FROM_MANAGER = "--from-manager" in sys.argv  # 게임 밖 관리 화면(wardrobe_manager.py)이 붙이는 표시: 게임이 꺼져 있다
FROM_GAME = GAME_ON or FROM_MANAGER          # 화면이 읽을 진행 상태와 결과 요약을 남긴다
NOTES = []      # 옷장 창에 보여 줄 알림: {"k": "warn" | "info", "t": 글}


# (2026-12-20) 게임 안 동기화: 이번 실행에서 게임이 이미 불러온 텍스처 애드온 구역(코드). 게임은 한 번 불러온 경로를 게임을 끌 때까지
# 메모리의 것으로 쓰므로, 이 구역의 파일은 이번에는 다시 쓰지 않고 미룬다(KEPT 에 이름을 적음). 옷장이 worn.json 의 codes 로 알려 준다.
KEEP_ZONES = set()
KEPT = []


def same_file(dst, blob):
    """디스크의 파일이 blob 과 같은 내용인지 (크기가 다르면 바로 False)"""
    try:
        if os.path.getsize(dst) != len(blob):
            return False
        with open(dst, "rb") as f:
            return f.read() == blob
    except OSError:
        return False


class FileBusy(OSError):
    """다른 프로그램(게임)이 쓰고 있어 바꾸지 못한 파일"""


def put_file(dst, data):
    """파일 쓰기. 임시 이름으로 다 쓴 뒤 제자리로 바꾼다.
    (게임이 켜져 있을 때 반쯤 쓰인 파일이 게임에 보이지 않게. 게임이 그 파일을 쓰고 있으면 바꾸지 않고 FileBusy 를 낸다)"""
    tmp = dst + ".wtmp"
    with open(tmp, "wb") as fo:
        fo.write(data)
    try:
        os.replace(tmp, dst)
    except PermissionError as e:
        try:
            os.remove(tmp)
        except OSError:
            pass
        raise FileBusy(e.errno, "게임이 쓰고 있는 파일이라 바꾸지 못함", dst)


def dump_json(path, obj, **kw):
    """JSON 파일 쓰기 (임시 이름 → 바꿔치기). 읽는 쪽이 잠깐 잡고 있으면 조금 뒤 다시 해 본다."""
    tmp = path + ".wtmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(obj, f, ensure_ascii=False, **kw)
    for i in range(20):
        try:
            os.replace(tmp, path)
            return
        except PermissionError:
            time.sleep(0.05)
    os.replace(tmp, path)


def progress(i, n, label=""):
    """진행 상태 한 줄 (옷장 창이 읽어서 진행 막대로 보여 줌). 게임에서 실행될 때만 찍는다."""
    if FROM_GAME:
        print("@@p %d %d %s" % (i, n, label), flush=True)


def done_line(label, tag, n):
    """모드 하나의 변환이 끝났다는 한 줄 (게임 밖 관리 화면의 표가 읽음)"""
    if FROM_MANAGER:
        print("@@d " + json.dumps([label, tag, n], ensure_ascii=False), flush=True)


_LOCK = []


def tool_lock(game_dir):
    """옷장 파일을 바꾸는 도구(동기화·정리·모두 지우기)가 둘 이상 함께 돌지 않게 한다. 잡지 못하면 False.
    (게임 안의 옷장 창과 게임 밖 관리 화면에서 따로 실행할 수 있으므로. 프로그램이 죽으면 운영체제가 저절로 푼다)
    게임 밖에서 실행된 것이면, 도는 동안 ext_run.json 에 시각을 적어 둔다: 그사이 게임이 켜지면 옷장이 끝날 때까지 외형을 씌우지 않고 기다린다."""
    d = os.path.join(game_dir, *DATA_REL)
    os.makedirs(d, exist_ok=True)
    try:
        f = open(os.path.join(d, "tool.lock"), "a+b")
        try:
            import msvcrt
            f.seek(0)
            msvcrt.locking(f.fileno(), msvcrt.LK_NBLCK, 1)
        except ImportError:
            import fcntl
            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        print("옷장의 다른 작업이 진행 중이라 시작하지 않았습니다. 끝난 뒤 다시 실행해 주세요.")
        return False
    _LOCK.append(f)
    if not GAME_ON:
        import atexit
        import threading
        path = os.path.join(d, "ext_run.json")
        stop = threading.Event()

        def beat():
            while True:
                try:
                    dump_json(path, {"alive": int(time.time()), "pid": os.getpid()})
                except OSError:
                    pass
                if stop.wait(2):
                    return

        def end():
            stop.set()
            th.join(3)
            try:
                os.remove(path)
            except OSError:
                pass
        th = threading.Thread(target=beat, daemon=True)
        th.start()
        atexit.register(end)
    return True


def note(kind, text):
    NOTES.append({"k": kind, "t": text})


def write_result(game_dir, action, **fields):
    """실행 결과 요약을 옷장 창이 읽을 수 있게 남긴다 (reframework/data/wardrobe/run_result.json)"""
    d = os.path.join(game_dir, *DATA_REL)
    os.makedirs(d, exist_ok=True)
    rec = {"action": action, "unix": int(time.time()), "notes": NOTES}
    rec.update(fields)
    path = os.path.join(d, "run_result.json")
    old = {}
    if action != "sync" and os.path.exists(path):
        try:
            old = json.load(open(path, encoding="utf-8"))
        except Exception:
            old = {}
    if action == "report":
        # 보고용 묶음은 동기화·정리 결과를 건드리지 않고 따로 적는다 (문제 해결 탭의 '마지막으로 만든 묶음')
        keep = dict(old)
        keep["report"] = rec
        rec = keep
    elif action != "sync":
        # 동기화 결과는 남겨 두고, 그 위에 이번 동작의 결과만 얹는다
        keep = dict(old)
        keep["last"] = rec
        if "unused" in fields:
            keep["unused"] = fields["unused"]
        rec = keep
    dump_json(path, rec, indent=1)


def zstd_dec(data, size):
    """zstd 로 압축된 덩어리 하나를 푼다.
    Python 3.14 부터는 기본으로 들어 있는 기능(compression.zstd)을 쓰고, 그 전 버전에서는 zstandard 꾸러미를 쓴다."""
    try:
        from compression import zstd as _z
    except ImportError:
        _z = None
    if _z is not None:
        return _z.ZstdDecompressor().decompress(data)
    try:
        import zstandard
    except ImportError:
        raise RuntimeError("이 pak 은 zstd 압축입니다. 'pip install zstandard' 후 다시 실행하세요")
    return zstandard.ZstdDecompressor().decompress(data, max_output_size=size)


def pak_extract(pak_path, rel_paths):
    """암호화되지 않은 모드 pak(KPKA v4)에서 파일을 꺼낸다. {경로: bytes}"""
    import struct, zlib
    want = {(_mm3(p.lower().encode("utf-16le")), _mm3(p.upper().encode("utf-16le"))): p for p in rel_paths}
    out = {}
    import io as _io
    with (_io.BytesIO(pak_path) if isinstance(pak_path, (bytes, bytearray)) else open(pak_path, "rb")) as f:
        h = f.read(16)
        if h[:4] != b"KPKA":
            raise ValueError("pak 아님")
        maj, mn, feat, n, _ = struct.unpack_from("<BBHII", h, 4)
        if feat & 0x8:
            raise ValueError("암호화된 pak 목차는 읽지 않습니다")
        es = 48
        toc = f.read(es * n)
        for i in range(n):
            lo, up, off, cs, us, attr, ck = struct.unpack_from("<IIQQQQQ", toc, i * es)
            key = (lo, up)
            if key in want:
                f.seek(off)
                data, comp = f.read(cs), attr & 0xF
                if comp == 1:
                    data = zlib.decompress(data, -15)
                elif comp == 2:
                    data = zstd_dec(data, us)
                out[want[key]] = data
    return out


# ---------------------------------------------------------------- 텍스처 가져오기
# 목표: Fluffy 설치 상태와 무관하게 외형을 쓸 수 있어야 한다.
# 외형 재질(mdf2)이 참조하는 텍스처가 게임 폴더에 없으면, 그 모드(소스) 안에서 찾아 가져온다.
#  - 소스 안의 낱개 파일(어느 옵션 폴더든) 또는 소스 안의 pak(암호화되지 않은 모드 pak)에서 찾음
#  - 게임 원본 텍스처(게임 pak 안)는 소스에 없으므로 자연히 건드리지 않음
_INSTALLED_TOC = {}
_INSTALLED_PAKS = {}   # game_dir -> [(pak 경로, 목차)]
EXTRACTED = []   # 이번 변환에서 가져온 텍스처 (소스 이름, 경로, 출처)
DEPENDS = {}     # 소스 이름 -> {텍스처를 제공한 다른 소스/설치 파일 이름}
WANT = {}        # 소스 이름 -> {이번 변환 때 어느 모드에도 게임에도 없던 텍스처}. 그 텍스처를 가진 모드가 나중에 들어오면 동기화가 다시 변환한다
LACK = {}        # 소스 이름 -> WANT 가운데 전에 옮겨 둔 것도 없어서 실제로 빠진 채인 텍스처
SKIN_MISS = set()   # 피부 규칙이 있는데 그 피부를 가진 모드를 찾지 못한 소스. 다른 모드가 새로 들어오거나 바뀌면 다시 변환한다


def _pak_toc(data_or_path):
    import struct, io as _io
    toc = set()
    if hasattr(data_or_path, "read"):
        opened = data_or_path
    else:
        opened = _io.BytesIO(data_or_path) if isinstance(data_or_path, (bytes, bytearray)) else open(data_or_path, "rb")
    with opened as f:
        h = f.read(16)
        if h[:4] != b"KPKA":
            return toc
        maj, mn, feat, n, _ = struct.unpack_from("<BBHII", h, 4)
        if feat & 0x8:
            return toc
        t = f.read(48 * n)
        for i in range(n):
            toc.add(struct.unpack_from("<II", t, i * 48))
    return toc


def _hash_key(p):
    return (_mm3(p.lower().encode("utf-16le")), _mm3(p.upper().encode("utf-16le")))


def installed_pak_toc(game_dir):
    """게임 폴더에 이미 설치된 모드 pak 들의 목차(해시)"""
    if game_dir not in _INSTALLED_TOC:
        import glob as _glob
        toc = set()
        per = _INSTALLED_PAKS.setdefault(game_dir, [])
        for pk in sorted(_glob.glob(os.path.join(game_dir, "pak_mods", "*.pak")) + _glob.glob(os.path.join(game_dir, "*.patch_*.pak"))):
            try:
                t = _pak_toc(pk)
            except OSError:
                continue
            if t:
                per.append((pk, t))
                toc |= t
        _INSTALLED_TOC[game_dir] = toc
    return _INSTALLED_TOC[game_dir]


def installed_blob(game_dir, t):
    """텍스처 t 가 지금 게임 폴더에 모드로 설치돼 있으면 (출처 이름, 내용). 낱개 파일이 pak 보다 우선(게임이 읽는 순서)"""
    rel = t + TEX_VER
    loose = os.path.join(game_dir, "natives", "STM", *rel.split("/"))
    if os.path.exists(loose):
        with open(loose, "rb") as f:
            return "설치된 낱개 파일", f.read()
    installed_pak_toc(game_dir)
    key = _hash_key("natives/STM/" + rel)
    for pk, toc in reversed(_INSTALLED_PAKS.get(game_dir, [])):   # 번호가 큰 pak 이 나중에 덮어씀
        if key in toc:
            try:
                ex = pak_extract(pk, ["natives/STM/" + rel])
            except Exception as e:
                print(f"  [텍스처] 설치된 pak 읽기 실패 {os.path.basename(pk)}: {e}")
                continue
            if ex:
                return "설치된 pak " + os.path.basename(pk), next(iter(ex.values()))
    return None


class Externals:
    """다른 소스(텍스처만 따로 배포하는 모드 등)에서 텍스처를 찾기 위한 색인. 처음 필요할 때 한 번 만든다.
    sources: [(이름, 경로, 넥서스 모드 번호 또는 None)]"""

    def __init__(self, sources, game_dir=None):
        self.sources = list(sources)
        self.game_dir = game_dir
        self.loose = None    # 경로(소문자) -> [(이름, 소스 경로, 파일 이름, 모드 번호)]
        self.paks = []       # (이름, 소스 경로, pak 이름, 목차, 모드 번호)
        self._src = {}
        self._pak_bytes = []  # 최근에 읽은 pak 내용 (같은 pak 에서 여러 장을 꺼내므로)
        self.used = {}       # 참조한 소스 이름 -> {제공한 소스 이름}

    def _open(self, path):
        if path not in self._src:
            self._src[path] = Source(path)
        return self._src[path]

    def _build(self):
        self.loose = {}
        for label, path, modid in self.sources:
            try:
                s = self._open(path)
            except Exception as e:
                print(f"  [텍스처 색인] 읽기 실패 {label}: {e}")
                continue
            for n in s.names:
                low = "/" + n.lower()
                k = low.find("/natives/stm/")
                if k >= 0 and low.endswith(TEX_VER):
                    self.loose.setdefault(low[k + len("/natives/stm/"):], []).append((label, path, n, modid))
                elif low.endswith(".pak"):
                    try:
                        toc = _pak_toc(s.z.open(n) if s.is_zip else os.path.join(s.path, n))
                    except Exception as e:
                        print(f"  [텍스처 색인] pak 읽기 실패 {label}/{n}: {e}")
                        continue
                    if toc:
                        self.paks.append((label, path, n, toc, modid))

    def _read_pak(self, path, n):
        for k, b in self._pak_bytes:
            if k == (path, n):
                return b
        b = self._open(path).read(n)
        self._pak_bytes.append(((path, n), b))
        del self._pak_bytes[:-2]
        return b

    def _needs(self, own_path):
        """own_path(외형 모드)의 재질들이 가리키는 텍스처 중 그 모드 자신에게 없는 것과, 그 이름의 파일을 가진 다른 소스의 후보들.
        {텍스처 경로: [(소스 이름, 소스 경로, 파일 이름, 모드 번호)]}  (몸 피부 폴더의 그림은 피부 규칙이 따로 다루므로 뺀다)"""
        if not hasattr(self, "_need"):
            self._need = {}
        if own_path in self._need:
            return self._need[own_path]
        if self.loose is None:
            self._build()
        out = {}
        try:
            src = self._open(own_path)
            refs, own_tocs, own_loose = set(), [], set()
            for n in src.names:
                low = "/" + n.lower()
                k = low.find("/natives/stm/")
                if k >= 0 and ".mdf2." in low:
                    try:
                        refs |= texture_refs(src.read(n))
                    except Exception:
                        pass
                elif k >= 0 and low.endswith(TEX_VER):
                    own_loose.add(low[k + len("/natives/stm/"):])
            for label, path, n, toc, mid in self.paks:
                if path == own_path:
                    own_tocs.append(toc)
            for t in {r.lstrip("@") for r in refs}:
                if t.lower().startswith(SKIN_OLD_PREFIX.lower()) or len(t) < 5:
                    continue
                rel = (t + TEX_VER).lower()
                key = _hash_key("natives/STM/" + t + TEX_VER)
                if rel in own_loose or any(key in toc for toc in own_tocs):
                    continue
                cands = [(label, path, n, mid) for label, path, n, mid in self.loose.get(rel, []) if path != own_path]
                cands += [(label, path, n, mid) for label, path, n, toc, mid in self.paks if path != own_path and key in toc]
                if cands:
                    out[t] = cands
        except Exception as e:
            print(f"  [텍스처 색인] 바깥 텍스처 찾기 실패: {e}")
        self._need[own_path] = out
        return out

    def _cover(self, own_path):
        """own_path(외형 모드)가 바깥에서 가져오는 텍스처를, 다른 소스의 낱개 파일·pak 하나하나가 몇 개나 갖고 있는지.
        {(소스 이름, 파일 이름): 개수}. 여러 후보 중 '기본 텍스처 한 벌'을 가려내는 데 쓴다."""
        if not hasattr(self, "_cov"):
            self._cov = {}
        if own_path not in self._cov:
            cov = {}
            for t, cands in self._needs(own_path).items():
                for label, path, n, mid in cands:
                    cov[(label, n)] = cov.get((label, n), 0) + 1
            self._cov[own_path] = cov
        return self._cov[own_path]

    def read_cand(self, path, n, t):
        """후보 파일 하나에서 텍스처 t 의 내용을 꺼낸다 (pak 이면 그 안에서, 낱개 파일이면 그대로)"""
        if n.lower().endswith(".pak"):
            return next(iter(pak_extract(self._read_pak(path, n), ["natives/STM/" + t + TEX_VER]).values()))
        return self._open(path).read(n)

    def has(self, t, own_label=None):
        """텍스처 t 를 가진 다른 소스가 있는지"""
        if self.loose is None:
            self._build()
        if any(c[0] != own_label for c in self.loose.get((t + TEX_VER).lower(), [])):
            return True
        key = _hash_key("natives/STM/" + t + TEX_VER)
        return any(label != own_label and key in toc for label, path, n, toc, mid in self.paks)

    GAME = "게임 원본"

    def _game(self):
        """게임 원본 pak(re_chunk_000.pak*)의 목차. 읽지 못하면 None"""
        if not hasattr(self, "_vp"):
            self._vp = None
            try:
                if self.game_dir:
                    vp = VanillaPfb(self.game_dir)
                    vp._load()
                    if not vp.error and vp.tocs:
                        self._vp = vp
            except Exception as e:
                print(f"  [텍스처 색인] 게임 원본 목차를 읽지 못함: {e}")
        return self._vp

    def game_has(self, t):
        """텍스처 t 가 게임 원본에 있는지"""
        vp = self._game()
        if not vp:
            return False
        h = _hash_key("natives/STM/" + t + TEX_VER)
        return any(h in toc for pk, toc, ch in vp.tocs)

    def game_blob(self, t):
        """게임 원본의 텍스처 t 내용 (없으면 None)"""
        vp = self._game()
        if not vp:
            return None
        h = _hash_key("natives/STM/" + t + TEX_VER)
        hit = None
        for pk, toc, ch in vp.tocs:
            if h in toc:
                hit = (pk, toc[h], ch)
        if not hit:
            return None
        try:
            return _game_pak_read(*hit)
        except Exception:
            return None

    def find(self, t, own_path, modid=None):
        """텍스처 t 를 own_path 가 아닌 다른 소스에서 찾는다. (제공 소스 이름, 설명, 내용, 후보 수) 또는 None.
        기본을 정하는 순서 (2026-12-18 사용자 승인):
          1) 같은 넥서스 모드 안의 것 (제작자가 함께 올린 텍스처 팩 = 그 외형에 필요한 것)
          2) 1이 없고 게임 원본에 있는 텍스처면 게임 원본 → (게임 원본, 설명, None, 후보 수). 옮기지 않고 재질은 원래 경로 그대로.
             그 자리를 덮는 다른 모드들은 애드온(build_texture_addons)으로 나온다.
          3) 그 밖에는 그 외형의 바깥 텍스처를 가장 많이 가진 것 → 설치된 것과 같은 내용 → 이름순"""
        if self.loose is None:
            self._build()
        rel = t + TEX_VER
        cands = []
        for label, path, n, mid in self.loose.get(rel.lower(), []):
            if path != own_path:
                cands.append((label, mid, n, (lambda path=path, n=n: self._open(path).read(n))))
        key = _hash_key("natives/STM/" + rel)
        for label, path, n, toc, mid in self.paks:
            if path != own_path and key in toc:
                cands.append((label, mid, n, (lambda path=path, n=n: next(iter(pak_extract(self._read_pak(path, n), ["natives/STM/" + rel]).values())))))
        if not cands:
            return None
        if not (modid and any(c[1] == modid for c in cands)) and self.game_has(t):
            return self.GAME, self.GAME, None, len(cands)
        pick = None
        if len(cands) > 1:
            # 1) 같은 넥서스 모드 번호(같은 제작물의 텍스처 팩)
            # 2) 이 외형 모드가 바깥에서 가져오는 텍스처를 가장 많이 갖고 있는 것 (= 기본 텍스처 한 벌. 일부만 바꾸는 옵션 pak 이 아니라)
            # 3) 지금 게임에 설치된 것과 내용이 같은 것  4) 이름순 첫 번째
            # (2026-12-18: 2)가 없을 때는 모드 매니저에서 기본 텍스처 모드를 끄면 3)이 사라져 4)로 넘어가, 이름순으로 앞선
            #  옵션 pak(Custom Addons 의 pubic hair·womb tattoo)이 골라졌다. 옷장의 결과가 모드 매니저의 설치 상태에 따라 달라지면 안 된다.)
            same = [c for c in cands if modid and c[1] == modid]
            if len(same) == 1:
                pick = same[0]
            else:
                cov = self._cover(own_path)
                pool = same or cands
                best = max(cov.get((c[0], c[2]), 0) for c in pool)
                top = [c for c in pool if cov.get((c[0], c[2]), 0) == best]
                if len(top) == 1:
                    pick = top[0]
            if pick is None:
                inst = installed_blob(self.game_dir, t) if self.game_dir else None
                if inst:
                    for c in (same or cands):
                        try:
                            if c[3]() == inst[1]:
                                pick = c
                                break
                        except Exception:
                            pass
                if pick is None:
                    pick = sorted(same or cands, key=lambda c: c[0].lower())[0]
        else:
            pick = cands[0]
        return pick[0], pick[0] + " / " + pick[2], pick[3](), len(cands)


def mdf2_sc_defaults(d):
    """mdf2(.45) 안의 특수색(UseSC) 재질별 채색 기본값 ColorLayer_R/G. {재질 이름: {"R": [r,g,b,a], "G": [...]}}
    (옷장 창이 '제작자가 재질에 넣어 둔 색'으로 쓴다. 게임 안에서 읽으면 게임이 먼저 칠한 색이 섞일 수 있어 파일에서 읽는다)
    재질 머리 100바이트(0x10부터): 이름 위치 +0, 값 개수 +16, 값 머리 위치 +52, 값 자료 위치 +76 / 값 머리 24바이트: 이름 위치 +0, 자료 안 위치 +16, 칸 수 +20"""
    if len(d) < 16 or d[:4] != b"MDF\x00":
        return {}

    def ws(off):
        e = off
        while e + 1 < len(d) and d[e:e + 2] != b"\x00\x00":
            e += 2
        return d[off:e].decode("utf-16le", "replace")
    out = {}
    try:
        n = struct.unpack_from("<H", d, 6)[0]
        for i in range(n):
            h = 0x10 + i * 100
            name = ws(struct.unpack_from("<Q", d, h)[0])
            if "UseSC" not in name:
                continue
            pc = struct.unpack_from("<I", d, h + 16)[0]
            ph = struct.unpack_from("<Q", d, h + 52)[0]
            pd = struct.unpack_from("<Q", d, h + 76)[0]
            row = {}
            for k in range(pc):
                q = ph + k * 24
                pn = ws(struct.unpack_from("<Q", d, q)[0])
                rel, comp = struct.unpack_from("<II", d, q + 16)
                if pn in ("ColorLayer_R", "ColorLayer_G") and comp == 4:
                    row[pn[-1]] = [round(x, 5) for x in struct.unpack_from("<4f", d, pd + rel)]
            if row:
                out[name] = row
    except (struct.error, IndexError):
        return out
    return out


def texture_refs(mdf2_bytes):
    out = set()
    for m in re.findall(rb"(?:[\x20-\x7e]\x00){6,}", mdf2_bytes):
        t = m.decode("utf-16le")
        if t.lower().endswith(".tex"):
            out.add(t)
    return out


def _own_index(src, cache):
    """소스 안의 텍스처를 가진 파일 색인: cache["loose"] = {경로(소문자): [낱개 파일]}, cache["paks"] = [(pak 이름, 내용, 목차)]"""
    if "loose" not in cache:
        cache["loose"] = {}
        for n in src.names:
            low = "/" + n.lower()
            k = low.find("/natives/stm/")
            if k >= 0 and low.endswith(TEX_VER):
                cache["loose"].setdefault(low[k + len("/natives/stm/"):], []).append(n)
    if "paks" not in cache:
        cache["paks"] = []
        for n in src.names:
            if n.lower().endswith(".pak"):
                try:
                    b = src.read(n)
                    cache["paks"].append((n, b, _pak_toc(b)))
                except Exception as e:
                    print(f"  [텍스처] pak 읽기 실패 {n}: {e}")


def _own_providers(src, t, cache):
    """텍스처 t 를 가진 소스 안의 파일들 [(파일 이름, pak 내용 또는 None)] (낱개 파일 먼저)"""
    _own_index(src, cache)
    rel = t + TEX_VER
    h = _hash_key("natives/STM/" + rel)
    return [(n, None) for n in cache["loose"].get(rel.lower(), [])] + [(n, b) for n, b, toc in cache["paks"] if h in toc]


def _own_read(src, t, prov):
    """_own_providers 의 한 곳에서 텍스처 t 의 내용"""
    n, b = prov
    return src.read(n) if b is None else next(iter(pak_extract(b, ["natives/STM/" + t + TEX_VER]).values()))


def _own_cover(src, cache):
    """{하위 모드 폴더: 이 소스의 재질들이 가리키는 텍스처 중 그 폴더가 가진 개수}. 여러 벌 중 '기본 한 벌'을 가려내는 데 쓴다 (Externals._cover 와 같은 규칙)"""
    if "own_cover" not in cache:
        refs = set()
        for n in src.names:
            low = "/" + n.lower()
            if ".mdf2." in low and "/natives/stm/" in low:
                try:
                    refs |= {r.lstrip("@").lower() for r in texture_refs(src.read(n))}
                except Exception:
                    pass
        cov = {}
        for t in refs:
            for f in {submod_folder(n) for n, _ in _own_providers(src, t, cache)}:
                cov[f] = cov.get(f, 0) + 1
        cache["own_cover"] = cov
    return cache["own_cover"]


def _find_in_source(src, mod_root, t, cache):
    """텍스처 t 를 소스 안에서 찾는다. (제공자 이름, 읽는 함수, 후보 수) 또는 None
    순서: 1) 그 하위 모드 자신의 것  2) 이 소스의 재질들에 필요한 텍스처를 가장 많이 가진 하위 모드의 것 (= 기본 텍스처 한 벌)  3) 같으면 이름순
    (2026-12-27: 예전에는 낱개 파일을 무조건 먼저 골라, 기본은 pak 에 있고 '몬스터 무늬' 옵션은 낱개 파일인 모드에서 옵션이 기본 자리를 차지했다)"""
    provs = _own_providers(src, t, cache)
    if not provs:
        return None
    own = [x for x in provs if (x[0].startswith(mod_root) if mod_root else submod_folder(x[0]) == "")]
    if own:
        pick = own[0]
    elif len(provs) == 1:
        pick = provs[0]
    else:
        cov = _own_cover(src, cache)
        pick = max(provs, key=lambda x: cov.get(submod_folder(x[0]), 0))   # 같으면 먼저 나온 것
    return pick[0], (lambda: _own_read(src, t, pick)), len(provs)


def _pak_file(src, path, cache):
    """프리팹이 가리키는 파일(텍스처 아님)을 이 소스의 pak 안에서 찾는다. (종류, 버전, 내용) 또는 None
    (2026-12-26: 물리 충돌 모양·빈 조각 메쉬를 pak 에 넣어 두는 모드가 있음. 여러 pak 에 다른 내용이 있으면 무엇이 켜질지 알 수 없어 쓰지 않는다)"""
    ext = path.rsplit(".", 1)[-1].lower()
    ver = RES_VER.get(ext)
    if not ver or ext == "pfb":
        return None
    known = cache.setdefault("pak_files", {})
    k = path.lower()
    if k not in known:
        _own_index(src, cache)   # pak 목차 읽기 (한 번만)
        rel = "natives/STM/" + path + "." + ver
        got = []
        for n, b, toc in cache.get("paks", []):
            if _hash_key(rel) in toc:
                for blob in pak_extract(b, [rel]).values():
                    if blob not in got:
                        got.append(blob)
        known[k] = got[0] if len(got) == 1 else None
    return (ext, ver, known[k]) if known[k] is not None else None


STREAM = "streaming/"


def tex_streams(blob):
    """텍스처 머리말의 플래그 1비트 = 이 파일은 작은 크기만 든 껍데기이고, 온전한 그림은 streaming 폴더의 짝 파일에 있음"""
    import struct
    return len(blob) >= 32 and blob[:4] == b"TEX\0" and bool(struct.unpack_from("<I", blob, 28)[0] & 1)


def stream_name(n):
    """낱개 텍스처 파일 이름 → 같은 모드 안의 짝 파일 이름"""
    k = ("/" + n.lower()).find("/natives/stm/") + len("/natives/stm/") - 1
    return n[:k] + STREAM + n[k:]


def tex_short(head, size):
    """텍스처 머리말이 말하는 크기보다 파일이 몇 바이트 모자라는지 (모자라지 않거나 알 수 없으면 0). head = 파일 앞부분, size = 파일 크기"""
    import struct
    if len(head) < 56 or head[:4] != b"TEX\0" or struct.unpack_from("<I", head, 4)[0] != int(TEX_VER[1:]):
        return 0
    n = head[14] * (head[15] // 16)          # 그림 수 × 크기 단계 수
    t = 40 + 16 * n                          # 단계마다 (압축 크기, 데이터 안의 위치) 표
    if not n or len(head) < t + 8 * n:
        return 0
    end = t + 8 * n + max(sum(struct.unpack_from("<II", head, t + 8 * k)) for k in range(n))
    return max(0, end - size)


def whole_tex(blob, getters, label=""):
    """낱개 파일로 두어도 게임이 읽을 수 있는 텍스처로 만들어 돌려준다. getters = streaming 짝의 내용 또는 None 을 돌려주는 함수들(찾는 순서)
      1) 스트리밍용 껍데기면 온전한 그림(짝 파일)으로 바꾼다. 짝 파일은 작은 크기까지 모두 든 보통 텍스처(표시 꺼짐)다.
      2) 끝이 잘린 텍스처면 모자란 만큼 0 으로 채운다 (2026-12-26 Hirabami Girl 의 emi: 머리말은 576, 파일은 568바이트).
         pak 안에서는 바로 뒤에 다른 파일이 이어져 있어 넘어 읽어도 탈이 없지만, 낱개 파일은 끝을 넘지 못해
         게임이 그 부위의 준비를 끝내지 못한다 (캐릭터가 사라짐)."""
    if tex_streams(blob):
        for g in getters:
            try:
                pair = g()
            except Exception:
                pair = None
            if pair and pair[:4] == b"TEX\0" and not tex_streams(pair):
                blob = pair
                break
        else:
            print(f"  [텍스처] 스트리밍 텍스처의 온전한 그림을 찾지 못함: {label}")
    miss = tex_short(blob, len(blob))
    if miss:
        print(f"  [텍스처] 끝이 {miss}바이트 잘린 텍스처를 채움: {label}")
        blob = blob + b"\0" * miss
    return blob


def privatize_textures(reg, natives, src, mod_root, mdf2_bytes, pkg_label, cache, ext=None, game_dir=None, modid=None):
    """재질이 참조하는 텍스처를 전용 구역에 두고, 재질 안의 경로를 그 전용 경로로 바꾼다. (바뀐 재질, 새로 쓴 파일 수) 반환
    찾는 순서: 1) 이 모드(소스) 자신  2) 다른 소스(텍스처만 따로 배포하는 모드)  3) 지금 게임 폴더에 설치된 모드 파일
    어디에도 없는 텍스처(게임 원본)는 그대로 둔다.
    공용 피부 폴더의 텍스처는 이 모드 자신이 들고 있는 것만 옮긴다 (기본 피부 두 장은 피부 규칙이 따로 처리)."""
    import hashlib
    n_new = 0
    skin_names = {n.lower() for n in SKIN_FILES + SKIN_EXTRA}
    for ref in sorted(texture_refs(mdf2_bytes)):
        t = ref.lstrip("@")   # 재질에 '@' 를 붙여 적은 경로도 같은 파일을 가리킨다 (찾을 때는 떼고, 바꿀 때는 그대로 붙여 둔다)
        at = ref[:len(ref) - len(t)]
        if reg.is_private(t):
            continue   # 이미 전용 경로
        in_skin = t.lower().startswith(SKIN_OLD_PREFIX.lower())
        if in_skin and t.lower()[len(SKIN_OLD_PREFIX):] in skin_names:
            continue
        if len(t) < 5 or "/" not in t or t.index("/") < 3:
            continue   # 맨 앞 폴더 이름이 3글자 미만이면 같은 길이로 바꿀 수 없음
        ck = (t.lower(), mod_root)
        found = cache.setdefault("found", {}).get(ck)
        if found is None:
            found = False
            own = _find_in_source(src, mod_root, t, cache)
            if own:
                found = (own[0], own[1], own[2], None)
            elif not in_skin:
                got = ext.find(t, src.path, modid) if ext else None
                if got and got[2] is None:
                    found = False   # 기본이 게임 원본: 재질은 원래 경로 그대로 (덮는 모드들은 애드온으로)
                    cache.setdefault("found", {})[ck] = found
                    continue
                if got:
                    prov, desc, blob, n_prov = got
                    found = ("다른 소스: " + desc, (lambda blob=blob: blob), n_prov, prov)
                elif game_dir:
                    inst = installed_blob(game_dir, t)
                    if inst:
                        found = (inst[0], (lambda blob=inst[1]: blob), 1, inst[0])
            if not found and not in_skin and ext and ext._game() is not None and not ext.game_has(t):
                # 이 텍스처를 가진 모드가 지금은 없다 (모드 매니저에서 껐거나 지움). 전에 전용 구역에 옮겨 둔 것이 있으면 그것을 계속 쓴다:
                # 옷장의 외형은 다른 모드가 켜져 있는지와 상관없이 그대로 보여야 한다. 그 모드가 다시 들어오면 새로 변환한다 (WANT)
                WANT.setdefault(pkg_label, set()).add(t)
                for code in reg.codes_for(pkg_label):
                    priv = code + t[3:]
                    if reg.tex.get(priv.lower()) and os.path.exists(os.path.join(natives, *(priv + TEX_VER).split("/"))):
                        found = ("전에 옮겨 둔 것", None, 1, None)
                        cache.setdefault("priv", {})[(t.lower(), found[0])] = priv
                        break
                if not found:
                    LACK.setdefault(pkg_label, set()).add(t)
            cache["found"][ck] = found
        if not found:
            continue
        pick, reader, n_prov, provider = found
        priv = cache.setdefault("priv", {}).get((t.lower(), pick))
        if priv is None:
            def own_pair(t=t):
                got = _find_in_source(src, mod_root, STREAM + t, cache)
                return got[1]() if got else None

            def ext_pair(t=t):
                got = ext.find(STREAM + t, src.path, modid) if ext else None
                return got[2] if got else None
            pairs = [ext_pair, own_pair] if provider else [own_pair, ext_pair]
            blob = whole_tex(reader(), pairs + [lambda t=t: ext.game_blob(STREAM + t) if ext else None], f"{pkg_label} / {t}")
            md5 = hashlib.md5(blob).hexdigest()
            codes = reg.codes_for(pkg_label)
            i = 0
            while True:
                code = codes[i] if i < len(codes) else reg.new_code(pkg_label)
                priv = code + t[3:]
                dst = os.path.join(natives, *(priv + TEX_VER).split("/"))
                have = reg.tex.get(priv.lower())
                if have is None or not os.path.exists(dst):
                    os.makedirs(os.path.dirname(dst), exist_ok=True)
                    put_file(dst, blob)
                    reg.tex[priv.lower()] = md5
                    n_new += 1
                    EXTRACTED.append({"source": pkg_label, "tex": t, "private": priv, "from": pick, "bytes": len(blob),
                                      "providers": n_prov, "provider": provider})
                    break
                if have == md5:
                    break
                i += 1   # 같은 경로에 내용이 다른 파일이 이미 있음 → 다음 구역
            cache["priv"][(t.lower(), pick)] = priv
        if provider:
            DEPENDS.setdefault(pkg_label, set()).add(provider)
        o = (ref + "\0").encode("utf-16le")
        r = (at + priv + "\0").encode("utf-16le")
        assert len(o) == len(r)
        mdf2_bytes = mdf2_bytes.replace(o, r)
    return mdf2_bytes, n_new


DIRECT_STATS = {}   # 소스 이름 → 직접 가리키는 프리팹 사본을 만든 결과 (동기화가 요약해서 보여 줌)
PFB_RE = re.compile(r"(?:^|/)gamedesign/equip/_prefab/armor/(female|male)/\d{3}/\d{3}/[^/]+/(?:ch0[23]|mh0[23])_(\d{3})_(\d{3})(\d)\.pfb\.(\d+)$", re.I)
PFB_KEEP_EXT = ("mesh", "mdf2")   # 프리팹 안에서 경로를 바꾸지 않는 종류: 메쉬·재질은 런타임이 부위를 만든 뒤 갈아 끼운다


def private_file(reg, natives, pkg_label, orig_path, blob, ver):
    """텍스처와 같은 방식(경로 맨 앞 3글자를 구역 코드로 바꿈 → 글자 수가 같음)으로 파일을 전용 경로에 둔다.
    (전용 경로(버전 숫자 없이), 새로 쓴 파일 수) 반환. 같은 길이로 바꿀 수 없는 경로면 (None, 0)."""
    import hashlib
    if len(orig_path) < 5 or "/" not in orig_path or orig_path.index("/") < 3:
        return None, 0
    md5 = hashlib.md5(blob).hexdigest()
    codes = reg.codes_for(pkg_label)
    i = 0
    while True:
        code = codes[i] if i < len(codes) else reg.new_code(pkg_label)
        priv = code + orig_path[3:]
        dst = os.path.join(natives, *(priv + "." + ver).split("/"))
        have = reg.tex.get(priv.lower())
        if have is None or not os.path.exists(dst):
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            put_file(dst, blob)
            reg.tex[priv.lower()] = md5
            reg.live.add(priv.lower())
            return priv, 1
        if have == md5:
            reg.live.add(priv.lower())
            return priv, 0
        i += 1   # 같은 경로에 내용이 다른 파일이 이미 있음 → 다음 구역


def shared_pfbs(mods):
    """부위 파일(메쉬 등)은 없이 프리팹만 들고 있는 모드(예: 'BASE FILE')의 프리팹: {(방어구 번호, 하위 번호, 부위 숫자): [(모드, 파일)]}
    설치하면 이런 프리팹은 그 자리의 어느 외형에나 적용되므로, 같은 소스의 그 자리 외형들이 함께 쓴다."""
    out = {}
    for m in mods:
        if m["kv"].get("dummymod", "").lower() == "true":
            continue
        art_parts, pfbs = set(), {}
        for f in m["files"]:
            rel = f[len(m["root"]):].replace("\\", "/")
            pm = PFB_RE.search(rel)
            if pm:
                sxf = 1 if is_male_dir(rel.rsplit("/", 1)[-1][:4]) else 0   # 프리팹 파일 이름의 머리글자가 몸을 정한다
                key = (sxf, pm.group(2), pm.group(3), pm.group(4))
                if key not in pfbs or pm.group(1).lower() == ("male" if sxf else "female"):
                    pfbs[key] = f
                continue
            mm = PART_RE.search(rel)
            if mm and re.match(r"^[^.]+\.([a-z0-9]+)\.(\d+)$", mm.group(5), re.I):
                art_parts.add((1 if is_male_dir(mm.group(1)) else 0, mm.group(2), mm.group(3), mm.group(4)))
        for key, f in pfbs.items():
            if key not in art_parts:
                out.setdefault(key, []).append((m, f))
    return out


def privatize_pfb(reg, natives, src, file_mods, pfb_name, pkg_label):
    """모드가 들고 온 프리팹(부위에 어떤 구성 요소가 붙는지 정하는 파일)의 사본을 만든다.
    프리팹 안에는 물리·충돌 모양 같은 파일의 경로가 원래 게임 경로로 적혀 있다. 모드를 Fluffy 로 설치하지 않으면 그 자리에는
    모드 파일이 없으므로, 같은 모드가 들고 온 파일은 전용 경로(글자 수가 같은 경로)에 사본을 두고 프리팹 안의 경로를 그쪽으로 바꾼다.
    메쉬·재질 경로는 그대로 둔다 (런타임이 부위를 만든 뒤 갈아 끼움). (바뀐 프리팹, 새로 쓴 파일 수, [바꾼 경로]) 반환"""
    data = src.read(pfb_name)
    shipped = {}
    for m in file_mods:   # 앞에 있는 모드(그 외형 자신)의 파일이 먼저
        for f in m["files"]:
            rel = f[len(m["root"]):].replace("\\", "/")
            k = rel.lower().find("natives/stm/")
            if k < 0:
                continue
            path, _, ver = rel[k + len("natives/stm/"):].rpartition(".")
            if path and ver.isdigit():
                shipped.setdefault(path.lower(), (f, ver))
    n_new, changed = 0, []
    for mt in sorted(set(re.findall(rb"(?:[\x20-\x7e]\x00){6,}", data))):
        t = mt.decode("utf-16le")
        hit = shipped.get(t.lower())
        if not hit or t.rsplit(".", 1)[-1].lower() in PFB_KEEP_EXT:
            continue
        priv, n = private_file(reg, natives, pkg_label, t, src.read(hit[0]), hit[1])
        if not priv:
            continue
        n_new += n
        o = (t + "\0").encode("utf-16le")
        r = (priv + "\0").encode("utf-16le")
        assert len(o) == len(r)
        data = data.replace(o, r)
        changed.append((t, priv))
    return data, n_new, changed



# ---------------------------------------------------------------- 게임 원본 프리팹 꺼내기 (게임 pak 직접 읽기)
# 프리팹(부위에 어떤 메쉬·물리 구성 요소가 붙는지 정하는 작은 파일)의 게임 원본은 게임 pak 안에 있다.
# 모드가 프리팹을 갖고 있지 않은 외형은 이 원본으로 '외형의 메쉬를 직접 가리키는 사본'을 만든다.
# pak 목차를 푸는 방식은 공개 도구의 것을 파이썬으로 옮긴 것이다:
#   ree-pak-rs (c) 2024 Eigeen, MIT License — https://github.com/eigeen/ree-pak-rs
#   (그 도구는 구조 분석과 알고리즘을 Ekey/REE.PAK.Tool 에서 가져왔다고 밝히고 있다)
#   MIT License: Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
#   documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights
#   to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to
#   whom the Software is furnished to do so, subject to the following conditions: The above copyright notice and this permission
#   notice shall be included in all copies or substantial portions of the Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT
#   WARRANTY OF ANY KIND, EXPRESS OR IMPLIED.
# 게임 폴더는 읽기만 한다. 꺼낸 프리팹은 도구 폴더의 vanilla_pfb 에 두고, pak 목록이 바뀌었을 때만 다시 꺼낸다.
_PAK_MOD = int.from_bytes(bytes.fromhex(
    "7D0BF8C17C23FD3BD47516D23321D81071F97CD13493BA7726FCAB2CEEDAD91C89E7297BDD8AAE5039B6016D21895DA5A13EA2C08C93133665"
    "EBE8DF06176796062BAC23ED8CB78B90ADEA71C440449D1C7BBAC4B62DD6D24B62D626FC742007ECE3599AE6AFB9A8358BE0E8D3CD4565B091"
    "C4951BF3231EC671CF3E352D6BE300"), "little")
PART_DIR = {1: "Arm", 2: "Body", 3: "Helm", 4: "Leg", 5: "Waist"}
# 메쉬 폴더 → (프리팹 폴더, 프리팹 파일 머리글자). mh03 은 일부 모드가 자기 파일을 두는 폴더(프리팹은 여성 방어구 자리의 것을 바꾼다)
SEX_OF = {"ch03": ("Female", "ch03"), "mh03": ("Female", "ch03"), "ch02": ("Male", "ch02"), "mh02": ("Male", "ch02")}
PFB_VER = "18"
# 게임이 읽는 파일 버전 (경로 끝의 숫자). 이 버전이 아닌 파일은 있어도 게임이 읽지 못한다.
RES_VER = {"mesh": FILE_VER["mesh"], "mdf2": FILE_VER["mdf2"], "chain2": "14", "clsp": "3", "jcns": "29", "pfb": PFB_VER, "user": "3"}


def game_build(game_dir):
    """게임 실행 파일의 판 표시 (실행 파일 머리글의 만든 시각과 크기). 실행 플러그인(wardrobe_runner.dll)이 상태 파일의 game 에 적는 것과 같은 값.
    옷장은 동기화가 카탈로그에 적어 둔 이 값과 지금 게임의 값이 다르면 '게임이 업데이트됨'으로 보고, 다시 동기화할 때까지 외형을 씌우지 않는다."""
    import struct
    try:
        with open(os.path.join(game_dir, "MonsterHunterWilds.exe"), "rb") as f:
            h = f.read(4096)
        o = struct.unpack_from("<I", h, 60)[0]
        if h[:2] != b"MZ" or h[o:o + 4] != b"PE\0\0":
            return None
        return "%08x-%08x" % (struct.unpack_from("<I", h, o + 8)[0], struct.unpack_from("<I", h, o + 80)[0])
    except (OSError, struct.error):
        return None


def fluffy_paks(game_dir):
    """Fluffy 모드 매니저가 게임 폴더에 넣은 pak 의 이름들 (설치 기록 installed.ini). 게임 자신의 pak 과 이름 형식이 같아서 기록으로만 가릴 수 있다"""
    out = set()
    try:
        with open(os.path.join(game_dir, "Games", "MonsterHunterWilds", "installed.ini"), encoding="utf-8", errors="replace") as f:
            for ln in f:
                m = re.match(r"\s*file\s*=\s*(re_chunk_000\.pak\S*)\s*$", ln, re.I)
                if m:
                    out.add(m.group(1).lower())
    except OSError:
        pass
    return out


def _game_pak_toc(path):
    """게임 pak 의 목차. ({(해시 아래, 위): (위치, 압축 크기, 원래 크기, 속성)}, 조각 표 또는 None)"""
    import struct
    with open(path, "rb") as f:
        h = f.read(16)
        if h[:4] != b"KPKA":
            raise ValueError("pak 아님")
        maj, mn, feat, n, _ = struct.unpack_from("<BBHII", h, 4)
        if feat & ~0x7C:
            raise ValueError("모르는 pak 형식 (기능 표시 0x%x)" % feat)
        raw = f.read(48 * n)
        if feat & 0x10:
            f.read(4)
        if feat & 0x04:
            f.read(9)
        if feat & 0x40:
            cnt = struct.unpack("<Q", f.read(8))[0]
            f.read(16 * cnt)
        if feat & 0x08:
            key = pow(int.from_bytes(f.read(128), "little"), 0x10001, _PAK_MOD)
            key = key.to_bytes(max(32, (key.bit_length() + 7) // 8), "little")
            per = 7424   # (i + key[i%32]*key[i%29]) & 0xFF 가 되풀이되는 길이
            ks = bytes((i + key[i % 32] * key[i % 29]) & 0xFF for i in range(per))
            stream = (ks * (len(raw) // per + 1))[:len(raw)]
            raw = (int.from_bytes(raw, "little") ^ int.from_bytes(stream, "little")).to_bytes(len(raw), "little")
        chunks = None
        if feat & 0x20:
            bs, cnt = struct.unpack("<II", f.read(8))
            tb = f.read(8 * cnt)
            chunks = (bs, [struct.unpack_from("<II", tb, i * 8) for i in range(cnt)])
    toc = {}
    for i in range(n):
        lo, up, off, cs, us, attr, ck = struct.unpack_from("<IIQQQqQ", raw, i * 48)
        toc[(lo, up)] = (off, cs, us, attr)
    return toc, chunks


def _game_pak_read(path, entry, chunks):
    off, cs, us, attr = entry
    comp, enc = attr & 0xF, (attr >> 16) & 0xFF
    if enc:
        raise ValueError("파일 자체가 암호화돼 있음 (종류 %d)" % enc)
    import zlib
    with open(path, "rb") as f:
        if attr & (1 << 24):   # 위치 칸이 '조각 번호': 그 조각부터 차례로 풀어 이어 붙인다
            if not chunks:
                raise ValueError("조각 표 없음")
            bs, tb = chunks
            total, out, ci = (us or cs), bytearray(), off
            while len(out) < total:
                lo, meta = tb[ci]
                ci += 1
                clen = meta >> 10
                f.seek(((meta & 0x3FF) << 32) | lo)
                d = f.read(clen)
                out += d if clen == bs else zstd_dec(d, bs)
            return bytes(out[:total])
        f.seek(off)
        data = f.read(cs)
    if comp == 1:
        data = zlib.decompress(data, -15)
    elif comp == 2:
        data = zstd_dec(data, us)
    return data


class VanillaPfb:
    """게임 원본 프리팹 보관소. get(프리팹 폴더, 방어구 번호, 하위 번호, 부위) → 내용 또는 None"""

    def __init__(self, game_dir, cache_dir=None, pak_dir=None):
        self.pak_dir = pak_dir or os.environ.get("WARDROBE_PAK_DIR") or game_dir
        self.dir = cache_dir or os.path.join(os.path.dirname(os.path.abspath(__file__)), "vanilla_pfb")
        self.error = None
        self.tocs = None
        self.fetched = 0
        self.index_path = os.path.join(self.dir, "index.json")
        self.paks = self._pak_list()
        sig = "|".join("%s:%d:%d" % (os.path.basename(p), os.path.getsize(p), int(os.path.getmtime(p))) for p in self.paks)
        self.sig = sig
        self.index = {"sig": sig, "missing": []}
        try:
            old = json.load(open(self.index_path, encoding="utf-8"))
            if old.get("sig") == sig:
                self.index = old
            else:
                self.stale = True
        except Exception:
            pass
        self.fresh = self.index.get("sig") == sig and os.path.isdir(self.dir) and not getattr(self, "stale", False)

    def _pak_list(self):
        import glob as _glob

        def order(p):   # 뒤에 오는 것이 앞의 것을 덮는다: 기본 → patch 번호 순 (sub 는 같은 번호의 뒤)
            b = os.path.basename(p)
            m = re.search(r"patch_(\d+)\.pak$", b)
            return (int(m.group(1)) if m else 0, 1 if ".sub_000" in b else 0)
        # 모드 매니저가 넣은 pak 은 뺀다: 넣고 뺄 때마다 게임이 업데이트된 것으로 보게 되고, 그 안의 파일을 게임 원본으로 잘못 읽을 수 있다.
        # (16바이트짜리는 모드 매니저가 번호를 채우려고 넣는 빈 pak)
        mods = fluffy_paks(self.pak_dir)
        return sorted((p for p in _glob.glob(os.path.join(_glob.escape(self.pak_dir), "re_chunk_000.pak*"))
                       if os.path.basename(p).lower() not in mods and os.path.getsize(p) > 16), key=order)

    def _load(self):
        if self.tocs is not None or self.error:
            return
        try:
            if not self.paks:
                raise ValueError("게임 pak 을 찾지 못함: " + self.pak_dir)
            self.tocs = []
            for p in self.paks:
                toc, chunks = _game_pak_toc(p)
                self.tocs.append((p, toc, chunks))
        except Exception as e:
            self.tocs = None
            self.error = str(e)

    def has_file(self, rel):
        """게임 pak 에 그 파일이 들어 있는지. rel = 'natives/STM/…' 전체 경로(버전 꼬리 포함). 알 수 없으면 None"""
        self._load()
        if self.error or self.tocs is None:
            return None
        h = (_mm3(rel.lower().encode("utf-16le")), _mm3(rel.upper().encode("utf-16le")))
        return any(h in toc for pk, toc, chunks in self.tocs)

    def newer_versions(self):
        """게임이 업데이트로 읽는 파일 버전을 올렸는지: 누구나 갖고 있는 게임 원본 파일 몇 개를 더 높은 버전 이름으로 찾아본다.
        {종류: 새 버전}. 버전이 오르면 옷장이 만든 사본도, 그 전에 나온 외형 모드도 게임이 읽지 못한다. 알 수 없으면 {}"""
        self._load()
        if self.error or self.tocs is None:
            return {}
        import datetime
        out = {}
        slot = "Art/Model/Character/ch03/001/001/2/ch03_001_0012."
        probe = {"mesh": [slot + "mesh"], "mdf2": [slot + "mdf2"], "chain2": [slot + "chain2"], "clsp": [slot + "clsp"],
                 "pfb": ["GameDesign/Equip/_Prefab/Armor/Female/001/001/Body/ch03_001_0012.pfb"]}

        def hit(rel):
            h = (_mm3(rel.lower().encode("utf-16le")), _mm3(rel.upper().encode("utf-16le")))
            return any(h in toc for pk, toc, chunks in self.tocs)
        for ext, paths in probe.items():
            cur = int(RES_VER[ext])
            for rel in paths:
                rel = "natives/STM/" + rel + "."
                if not hit(rel + str(cur)):
                    continue   # 비교할 원본이 없음
                if cur < 100000:
                    cand = range(cur + 1, cur + 40)
                else:
                    # 모델 버전은 만든 날짜 꼴(연월일 + 번호)이다. 지금 쓰는 버전의 날짜부터 오늘까지, 앞쪽 해시만 먼저 견줘 빨리 훑는다
                    cand = self._dated(rel, cur, datetime.date.today())
                for v in cand:
                    if hit(rel + str(v)):
                        out[ext] = str(v)   # 더 높은 것이 또 있으면 그것
        return out

    def _dated(self, rel, cur, today):
        import datetime
        lows = set()
        for pk, toc, chunks in self.tocs:
            lows.update(k[0] for k in toc)
        d = datetime.date(2000 + cur // 10000000, cur // 100000 % 100, cur // 1000 % 100)
        head = rel.lower().encode("utf-16le")
        n = len(head) // 4 * 4
        st, rest = _mm3_state(head[:n]), head[n:]
        while d <= today:
            base = (d.year - 2000) * 10000000 + d.month * 100000 + d.day * 1000
            for k in range(1000):
                v = base + k
                if v > cur and _mm3_tail(st, rest + str(v).encode("utf-16le"), n) in lows:
                    yield v
            d += datetime.timedelta(days=1)

    def get(self, sex, a, g, p):
        pre = "ch03" if sex == "Female" else "ch02"
        name = "%s_%s_%s%s" % (pre, a, g, p)
        cf = os.path.join(self.dir, sex, name + ".pfb")
        key = sex + "/" + name
        if self.fresh:
            if os.path.exists(cf):
                return open(cf, "rb").read()
            if key in self.index["missing"]:
                return None
        self._load()
        if self.error:
            return None
        rel = "natives/STM/GameDesign/Equip/_Prefab/Armor/%s/%s/%s/%s/%s.pfb.%s" % (sex, a, g, PART_DIR[int(p)], name, PFB_VER)
        h = (_mm3(rel.lower().encode("utf-16le")), _mm3(rel.upper().encode("utf-16le")))
        hit = None
        for pk, toc, chunks in self.tocs:
            if h in toc:
                hit = (pk, toc[h], chunks)
        data = None
        if hit:
            try:
                data = _game_pak_read(*hit)
            except Exception as e:
                self.error = "%s (%s)" % (e, name)
                return None
            if data[:4] != b"PFB\x00":
                data = None
        if data is None:
            if key not in self.index["missing"]:
                self.index["missing"].append(key)
            return None
        os.makedirs(os.path.dirname(cf), exist_ok=True)
        put_file(cf, data)
        self.fetched += 1
        return data

    def save(self):
        if self.error and not self.fetched:
            return
        os.makedirs(self.dir, exist_ok=True)
        with open(self.index_path, "w", encoding="utf-8") as f:
            json.dump(self.index, f, ensure_ascii=False)
        self.fresh, self.stale = True, False


_VP = {}


def vanilla_store(game_dir):
    if game_dir not in _VP:
        _VP[game_dir] = VanillaPfb(game_dir)
    return _VP[game_dir]


# ---------------------------------------------------------------- 외형의 메쉬를 직접 가리키는 프리팹 사본 (2026-12-16)
# 원칙: 게임이 부위를 만든 뒤에는 뼈대와 물리를 건드리지 않는다.
#   예전: 게임이 짝 방어구의 원본 메쉬로 부위를 만든 뒤, 런타임이 메쉬·물리 파일을 갈아 끼웠다 → 부위끼리 뼈를 맞물리는 연결이 끊겨
#         일부 물리가 굳었다 (풀드레스 몸통으로 확인. 프리팹이 모드 메쉬를 직접 가리키게 하자 설치 상태와 같아짐).
#   지금: 외형마다(그리고 물리 옵션 조합마다) 그 외형의 메쉬·물리 파일을 직접 가리키는 프리팹 사본을 만들어 두고,
#         런타임은 게임이 그 사본으로 부위를 만들게 한다. 설치했을 때와 같은 순서로 만들어진다.
# 바탕 프리팹: 켜진 애드온의 프리팹 > 외형 자신의(또는 같은 소스의 '프리팹만 든 옵션'의) 프리팹 > 게임 원본 프리팹
# 프리팹이 가리키는 경로 중
#   - 외형 자신이(그리고 바탕 프리팹을 가진 모드가) 들고 온 파일 → 전용 경로로 고정
#   - 같은 소스의 다른 선택 항목(이 부위의 애드온, 다른 부위의 외형·애드온)이 들고 온 물리 파일 → 고르는 조합마다 사본을 따로 만든다
#   - 모드에 없는 파일 → 그대로 (게임 원본을 씀)
DIRECT_PHYS = ("chain2", "clsp", "jcns", "gpuc")
GC_EXT = ("mesh", "mdf2", "chain2", "clsp", "jcns", "gpuc")   # private_file 로만 전용 경로에 두는 종류
DIRECT_CAP_EXTRA = 128   # 덧붙이는 조각(addon_extra)이 있는 외형의 한도: 조각은 여러 개를 함께 켤 수 있어 조합이 많다
DIRECT_CAP = 24   # 외형 하나에 만드는 조합 수의 한도 (넘으면 다른 부위에 걸린 것부터 뺀다)


def _pfb_paths(data):
    """프리팹 안의 경로 글자열들. [(적힌 그대로, '@' 를 뗀 경로)]"""
    out, seen = [], set()
    for mt in re.findall(rb"(?:[\x20-\x7e]\x00){6,}", data):
        s = mt.decode("utf-16le")
        if "/" not in s or s in seen:
            continue
        seen.add(s)
        out.append((s, s[1:] if s.startswith("@") else s))
    return out


SLOT_MESH_RE = re.compile(r"(?:^|/)(?:ch|mh)0[23]_\d{3}_\d{4}\.mesh$", re.I)   # 게임이 부위마다 읽는 메쉬 이름


def groups_of(it):
    return it.get("addon_groups") or [it.get("addon_group")]


def mark_extras(items, meta, blob):
    """덧붙이는 조각 가려내기 (2026-12-26, 파일 구조로만 판단): 그 부위에서 게임이 읽는 이름이 아닌 메쉬이고, 같은 소스의 같은 부위 외형이
    자기 프리팹에서 그 경로를 가리키면, 그것은 따로 입는 외형이 아니라 그 외형에 덧붙는 조각이다 (예: 머리 프리팹이 …_cheeks.mesh 도 불러옴).
    → kind = "addon_extra", files 는 비우고(외형의 메쉬를 바꾸지 않음) 메쉬는 extra_mesh 에. 켜면 그 경로를 바꾼 프리팹 조합을 쓴다."""
    refs = {}
    for it in items:
        mt = meta.get(it["id"])
        if it["kind"] == "main" and mt and mt.get("pf") and "mesh" in mt["orig"] and SLOT_MESH_RE.search(mt["orig"]["mesh"][0]):
            refs[it["id"]] = {pth.lower() for _, pth in _pfb_paths(blob(mt["pf"]))}
    by_id = {it["id"]: it for it in items}
    n = 0
    for it in items:
        mt = meta.get(it["id"])
        if it["kind"] != "main" or not mt or "mesh" not in mt["orig"] or SLOT_MESH_RE.search(mt["orig"]["mesh"][0]):
            continue
        om = mt["orig"]["mesh"][0].lower()
        hosts = [by_id[i] for i, r in refs.items() if om in r and by_id[i]["part"] == it["part"] and by_id[i].get("sex") == it.get("sex")]
        if not hosts:
            continue
        gs = sorted({h["addon_group"] for h in hosts})
        it["kind"] = "addon_extra"
        it["addon_group"] = gs[0]
        if len(gs) > 1:
            it["addon_groups"] = gs
        it["extra_mesh"] = it["files"]["mesh"]
        mt["files"] = it["files"]
        it["files"] = {}
        for k in ("has_hair", "hair_adjust", "hair_params", "tiny_mesh", "material_fallback", "vanilla_files", "vanilla_unknown", "pfb", "pfb_shared"):
            it.pop(k, None)
        n += 1
    return n


def mark_sets(items, meta, mods):
    """세트 묶기 (2026-12-26, 구조로만 판단): 한 모드의 메뉴 묶음들이 저마다 한 부위뿐이고, 모두 같은 방어구를 바꾸며, 부위가 둘 이상이면
    그 위쪽 묶음이 한 세트다. → set_menu = 위쪽 묶음의 경로, set_rank = 모드 메뉴(MenuPriority)에서 그 부위의 몇 번째인지 (0 = 첫 번째)."""
    prio = {}
    for m in mods:
        try:
            prio[m["name"]] = -int(float(m["kv"].get("menupriority") or 0))
        except ValueError:
            prio[m["name"]] = 0
    mains = [it for it in items if it["kind"] == "main" and it["part"] in PART_DIR and meta.get(it["id"])]
    for sex in {it.get("sex") for it in mains}:
        pool = [it for it in mains if it.get("sex") == sex]
        done = set()
        for path in sorted({tuple(it["menu"][:k]) for it in pool for k in range(1, len(it["menu"]))}, key=len):
            below = [it for it in pool if tuple(it["menu"][:len(path)]) == path and it["id"] not in done]
            parts = {}
            for it in below:
                parts.setdefault(tuple(it["menu"]), set()).add(it["part"])
            if path in parts or len(parts) < 2 or any(len(p) != 1 for p in parts.values()) or len(set().union(*parts.values())) < 2:
                continue
            if len({meta[it["id"]]["slot"][:2] for it in below}) != 1:
                continue
            for p in set().union(*parts.values()):
                row = sorted((it for it in below if it["part"] == p), key=lambda it: ([(prio.get(x, 0), x) for x in it["menu"][len(path):] + [it["name"]]]))
                for i, it in enumerate(row):
                    it["set_menu"], it["set_rank"] = list(path), i
                    done.add(it["id"])


def build_direct(reg, natives, src, pkg_label, out_rel, items, meta, vp, stats, cache=None, proc_mdf2=None):
    """이 소스의 본체 외형마다 item['direct'] 를 만든다. 새로 쓴 파일 수 반환"""
    import hashlib
    import itertools
    written = 0
    blobs = {}

    def blob(f):
        if f not in blobs:
            blobs[f] = src.read(f)
        return blobs[f]

    def tag_of(f):
        return hashlib.md5(blob(f)).hexdigest()[:6]

    # 고를 수 있는 물리 파일(그리고 메쉬를 바꾸는 애드온의 메쉬): 원래 경로 → [(항목, 종류, 파일, 버전)]
    prov = {}
    for it in items:
        mt = meta.get(it["id"])
        if not mt:
            continue
        for ext, (orig, f, ver) in mt["orig"].items():
            if ext in DIRECT_PHYS or (ext == "mesh" and it["kind"] == "addon_mesh") or it["kind"] == "addon_extra":
                prov.setdefault(orig.lower(), []).append((it, ext, f, ver))

    def shipped(mods):
        fx = {}
        for mm in reversed(mods):   # 앞에 있는 모드가 먼저 → 뒤에서부터 덮어쓴다
            for f in mm["files"]:
                rel = f[len(mm["root"]):].replace("\\", "/")
                k = rel.lower().find("natives/stm/")
                if k < 0:
                    continue
                path, _, ver = rel[k + len("natives/stm/"):].rpartition(".")
                if path and ver.isdigit():
                    fx[path.lower()] = ("raw", path, f, ver)
        return fx

    for it in items:
        if it["kind"] != "main" or it["part"] not in PART_DIR or "mesh" not in it["files"]:
            continue
        mt = meta.get(it["id"])
        if not mt or mt["kind_dir"] not in SEX_OF or "mesh" not in mt["orig"]:
            stats["skip"] += 1
            continue
        sex, pre = SEX_OF[mt["kind_dir"]]
        a, g, p = mt["slot"]
        pfb_name = "%s_%s_%s%s.pfb.%s" % (pre, a, g, p, PFB_VER)
        own_mesh = mt["orig"]["mesh"][0].lower()
        # 바탕 프리팹들: (그 바탕을 쓰게 하는 애드온 또는 None, 내용, 파일을 고정으로 대는 모드들, 종류)
        bases = []
        if mt.get("pf"):
            bases.append((None, blob(mt["pf"]), mt["pf_mods"], "mod"))
        else:
            vb = vp.get(sex, a, g, p) if vp else None
            if vb:
                bases.append((None, vb, [mt["m"]], "game"))
        if not bases:
            stats["no_base"].append(it["id"])
            continue
        for ad in items:
            if ad["kind"].startswith("addon") and ad["part"] == it["part"] and it.get("addon_group") in groups_of(ad) and ad.get("sex") == it.get("sex"):
                amt = meta.get(ad["id"])
                if amt and amt.get("pf_own"):
                    bases.append((ad, blob(amt["pf_own"]), [amt["m"], mt["m"]], "addon"))
        item_dir = it["id"]   # <소스>/<외형>/<부위>
        droot_rel = f"Art/Model/Character/{out_rel}/{item_dir}/_d"
        keep = set()
        sets = []
        ok_item = True
        for alt, base, fmods, bkind in bases:
            paths = _pfb_paths(base)
            if not any(pth.lower() == own_mesh for _, pth in paths) and not (alt and alt["kind"] == "addon_mesh"):
                if alt is None:
                    ok_item = False
                    stats["no_mesh_ref"].append(it["id"])
                    break
                continue
            # 고정으로 바꿀 경로
            fixed = shipped(fmods)
            for ext, (orig, f, ver) in mt["orig"].items():
                if ext == "mesh":
                    fixed[orig.lower()] = ("priv", it["files"]["mesh"])
                elif ext == "mdf2":
                    fixed[orig.lower()] = ("mdf2", orig, it["files"]["mdf2"], ver)
            if alt:
                amt = meta[alt["id"]]
                for ext, (orig, f, ver) in amt["orig"].items():
                    if ext == "mesh":
                        fixed[orig.lower()] = ("priv", alt["files"]["mesh"])   # 메쉬를 바꾸는 애드온: 그 메쉬로
            # 고를 수 있는 경로
            deps = []
            for _, pth in paths:
                lp = pth.lower()
                if any(d["path"] == lp for d in deps):
                    continue
                cands = []
                for pit, ext, f, ver in prov.get(lp, []):
                    if pit is it or (alt is not None and pit is alt):
                        continue
                    if pit.get("sex") != it.get("sex"):
                        continue   # 다른 몸(여성/남성)용은 이 외형과 함께 켜질 수 없다
                    same_part = pit["part"] == it["part"]
                    if same_part and not (pit["kind"].startswith("addon") and it.get("addon_group") in groups_of(pit)):
                        continue   # 같은 부위의 다른 외형이나 다른 묶음의 애드온은 이 외형과 함께 켜질 수 없다
                    cands.append((pit, tag_of(f), f, ver, pth, same_part))
                if cands:
                    deps.append({"path": lp, "cands": cands, "cross": any(not c[5] for c in cands)})

            def n_combos(ds):
                n = 1
                for d in ds:
                    n *= len({c[1] for c in d["cands"]}) + 1
                return n
            cap = DIRECT_CAP_EXTRA if any(c[0]["kind"] == "addon_extra" for d in deps for c in d["cands"]) else DIRECT_CAP
            if n_combos(deps) > cap:
                stats["capped"].append(it["id"])
                deps = [d for d in deps if not d["cross"]]
                if n_combos(deps) > cap:
                    deps = []

            def resolve(ent):
                nonlocal written
                if ent[0] == "priv":
                    return ent[1]
                if ent[0] == "raw":
                    priv, n = private_file(reg, natives, pkg_label, ent[1], blob(ent[2]), ent[3])
                    written += n
                    return priv
                if ent[0] == "mdf2":   # 변환기가 가공해 둔 재질(피부·텍스처 경로가 이미 전용 경로)
                    with open(os.path.join(natives, *(ent[2] + "." + ent[3]).split("/")), "rb") as fi:
                        priv, n = private_file(reg, natives, pkg_label, ent[1], fi.read(), ent[3])
                    written += n
                    return priv
                return None
            fixed_map = {}
            for _, pth in paths:
                ent = fixed.get(pth.lower())
                if not ent and cache is not None and bkind != "game" and pth.lower() not in fixed_map:
                    pk = _pak_file(src, pth, cache)   # 낱개 파일에 없으면 이 모드의 pak 안에서
                    if pk:
                        data_pk = proc_mdf2(pk[2]) if pk[0] == "mdf2" and proc_mdf2 else pk[2]
                        priv, n = private_file(reg, natives, pkg_label, pth, data_pk, pk[1])
                        written += n
                        if priv:
                            fixed_map[pth.lower()] = priv
                        continue
                if ent and pth.lower() not in fixed_map:
                    pv = resolve(ent)
                    if pv:
                        fixed_map[pth.lower()] = pv
            set_tag = "m" if alt is None else "a" + hashlib.md5(alt["id"].encode("utf-8")).hexdigest()[:6]
            choices = [[None] + sorted({c[1] for c in d["cands"]}) for d in deps]
            vars_ = {}
            for combo in itertools.product(*choices):
                rep = dict(fixed_map)
                for d, tg in zip(deps, combo):
                    if tg is None:
                        continue
                    c = next(c for c in d["cands"] if c[1] == tg)
                    cf = meta[c[0]["id"]].get("files") or {}
                    if d["path"].endswith(".mdf2") and cf.get("mdf2"):   # 조각의 재질: 변환기가 가공해 둔 사본
                        priv = resolve(("mdf2", c[4], cf["mdf2"], c[3]))
                    else:
                        priv, n = private_file(reg, natives, pkg_label, c[4], blob(c[2]), c[3])
                        written += n
                    if priv:
                        rep[d["path"]] = priv
                data = base
                for s, pth in paths:
                    priv = rep.get(pth.lower())
                    if not priv:
                        continue
                    new = ("@" if s.startswith("@") else "") + priv
                    if len(new) != len(s):
                        continue
                    data = data.replace((s + "\0").encode("utf-16le"), (new + "\0").encode("utf-16le"))
                key = ".".join(tg or "-" for tg in combo) or "-"
                rel = f"{droot_rel}/{set_tag}_{key}/{pfb_name}"
                dst = os.path.join(natives, *rel.split("/"))
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                if not (os.path.exists(dst) and open(dst, "rb").read() == data):
                    put_file(dst, data)
                    written += 1
                keep.add(os.path.normcase(os.path.abspath(dst)))
                vars_[key] = rel.rsplit(".", 1)[0]
                stats["vars"] += 1
            one = {"base": bkind, "deps": [[[c[0]["id"], c[1]] for c in d["cands"]] for d in deps], "vars": vars_}
            if alt:
                one["when"] = alt["id"]   # 이 애드온이 켜져 있을 때 쓰는 바탕
            sets.append(one)
        # 이번에 쓰지 않은 예전 사본은 지운다
        droot = os.path.join(natives, *droot_rel.split("/"))
        if os.path.isdir(droot):
            for r, ds, fs in os.walk(droot, topdown=False):
                for fn in fs:
                    fp = os.path.join(r, fn)
                    if os.path.normcase(os.path.abspath(fp)) not in keep:
                        try:
                            os.remove(fp)
                        except OSError:
                            pass
                try:
                    os.rmdir(r)
                except OSError:
                    pass
        if ok_item and sets:
            it["direct"] = {"sex": sex, "sets": sets}
            stats["items"] += 1
            stats["by_base"][sets[0]["base"]] = stats["by_base"].get(sets[0]["base"], 0) + 1
    return written


def part_item_roots(mods):
    """'보이는 것을 바꾸는 선택지'인 하위 모드의 폴더들: 부위 1~5 의 메쉬나 재질 파일을 가진 것. 판단은 파일 경로로만 한다.
    물리·충돌 파일만 가진 하위 모드(필수 기본 파일이 이런 경우가 많다)는 선택지로 보지 않는다."""
    out = set()
    for m in mods:
        if m["kv"].get("dummymod", "").lower() == "true":
            continue
        for f in m["files"]:
            mm = PART_RE.search(f[len(m["root"]):].replace("\\", "/"))
            if not mm or (is_male_dir(mm.group(1)) and not INCLUDE_MALE):
                continue
            p, base = mm.group(4), mm.group(5)
            vm = re.match(r"^[^.]+\.([a-z0-9]+)\.(\d+)$", base, re.I)
            if not vm:
                continue
            ext = vm.group(1).lower()
            if ext not in RES_EXT or (ext in FILE_VER and vm.group(2) != FILE_VER[ext]):
                continue
            if 1 <= int(p) <= 5 and ext in ("mesh", "mdf2"):
                out.add(m["root"])
                break
    return out


def find_avp(src, mod_root, a, g, game_dir=None, reg=None, pkg_label=None, roots=None, item_roots=None):
    """이 하위 모드에 적용할 그 방어구 자리(a/g)의 외형 설정 파일(avp). (파일 이름, 직접 들고 온 것인지) 를 돌려준다.
    Male 폴더 먼저, 없으면 Female 폴더 (게임에서 읽는 순서와 같게).
    avp 는 방어구 자리 하나에 파일이 하나라서, Fluffy 로 설치하면 '그 파일을 들고 온 하위 모드를 설치했을 때만' 적용된다.
    그와 같은 결과가 되도록 고른다:
      1) 같은 하위 모드 폴더의 것 → 직접 들고 온 것 (own=True). 이 항목을 쓰면 같은 세트의 다른 부위에도 적용된다(스크립트가 처리)
      2) '고를 수 있는 항목이 아닌' 하위 모드(필수 기본 파일 등)가 들고 온 것 → 항상 적용되는 공용 설정 (own=False)
         후보 내용이 여러 가지면 지금 게임에 설치돼 있는 것과 같은 것, 없으면 전에 기억해 둔 것
      3) 다른 '고를 수 있는' 하위 모드(다른 투구 변형, 선택 애드온 등)가 들고 온 것은 여기서 주지 않는다.
         그 항목을 함께 쓸 때만 해당하므로 스크립트가 실행 중에 판단한다. (예: Echidna 의 머리카락 숨김 설정은 'Original Hair' 애드온의 것)"""
    import hashlib
    roots = sorted(roots or [], key=len, reverse=True)
    item_roots = item_roots or set()
    for sex in ("Male", "Female"):
        tail = f"/natives/stm/gamedesign/equip/_prefab/armor/{sex.lower()}/{a}/{g}/{a}_{g}_avp.user.3"
        cands = [n for n in src.names if ("/" + n.lower()).endswith(tail)]
        if not cands:
            continue
        own = next((n for n in cands if n.startswith(mod_root)), None)
        if own:
            return own, True
        if roots:
            cands = [n for n in cands if next((r for r in roots if n.startswith(r)), None) not in item_roots]
            if not cands:
                continue
        blobs = {n: src.read(n) for n in cands}
        if len(set(blobs.values())) == 1:
            return cands[0], False
        key = f"{pkg_label}|{mod_root}|{sex}|{a}_{g}"
        inst = os.path.join(game_dir, "natives", "STM", "GameDesign", "Equip", "_Prefab", "Armor", sex, a, g, f"{a}_{g}_avp.user.3") if game_dir else None
        if inst and os.path.exists(inst):
            cur = open(inst, "rb").read()
            hit = next((n for n in cands if blobs[n] == cur), None)
            if hit:
                if reg is not None:
                    reg.avp_pick[key] = hashlib.md5(cur).hexdigest()
                return hit, False
        elif reg is not None and key in reg.avp_pick:
            hit = next((n for n in cands if hashlib.md5(blobs[n]).hexdigest() == reg.avp_pick[key]), None)
            if hit:
                return hit, False
    return None, False


def find_hair_list(src, mod_root, mesh_name):
    """투구 메쉬와 짝인 머리카락 보정 목록 파일(<메쉬 폴더>/Hair/<메쉬 이름>_HairAdjustList.user.3)을 소스에서 찾는다.
    같은 하위 모드 폴더의 것을 우선하고, 다른 하위 모드의 것은 내용이 한 가지뿐일 때만 쓴다."""
    low = mesh_name.lower()
    k = low.find("/natives/")
    if k < 0 and not low.startswith("natives/"):
        return None
    rel = low[low.find("natives/"):]                     # natives/stm/art/.../3/mh03_047_0003.mesh.241111606
    d, base = rel.rsplit("/", 1)
    base = base.split(".mesh", 1)[0]
    tail = "/" + d + "/hair/" + base + "_hairadjustlist.user.3"
    cands = [n for n in src.names if ("/" + n.lower()).endswith(tail)]
    if not cands:
        return None
    own = next((n for n in cands if n.startswith(mod_root)), None)
    if own:
        return own
    if len({src.read(n) for n in cands}) == 1:
        return cands[0]
    return None


def privatize_hair_list(reg, natives, src, mod_root, list_name, pkg_label, out_rel, cache):
    """보정 목록을 전용 위치에 두고, 목록이 가리키는 보정값 파일(…HairAdjustParam.user) 중 이 모드가 들고 온 것도
    전용 구역으로 옮겨 목록 안의 경로를 바꾼다 (구역 코드 3글자만 바뀌므로 길이가 같다). (목록의 리소스 경로, 새로 쓴 파일 수) 반환"""
    import hashlib
    blob = src.read(list_name)
    n_new = 0
    if "user_loose" not in cache:
        cache["user_loose"] = {}
        for n in src.names:
            lowp = "/" + n.lower()
            k = lowp.find("/natives/stm/")
            if k >= 0 and lowp.endswith(".user.3"):
                cache["user_loose"].setdefault(lowp[k + len("/natives/stm/"):], []).append(n)
    refs = set()
    for m in re.findall(rb"(?:[\x20-\x7e]\x00){8,}", blob):
        t = m.decode("utf-16le")
        if t.lower().endswith(".user") and "/" in t and t.index("/") >= 3:
            refs.add(t)
    for t in sorted(refs):
        cands = cache["user_loose"].get((t + ".3").lower(), [])
        if not cands:
            continue          # 게임 원본의 보정값을 가리킴 → 그대로
        pick = next((n for n in cands if n.startswith(mod_root)), cands[0])
        priv = cache.setdefault("user_priv", {}).get((t.lower(), pick))
        if priv is None:
            pb = src.read(pick)
            md5 = hashlib.md5(pb).hexdigest()
            codes = reg.codes_for(pkg_label)
            i = 0
            while True:
                code = codes[i] if i < len(codes) else reg.new_code(pkg_label)
                priv = code + t[3:]
                dst = os.path.join(natives, *(priv + ".3").split("/"))
                have = reg.tex.get(priv.lower())
                if have is None or not os.path.exists(dst):
                    os.makedirs(os.path.dirname(dst), exist_ok=True)
                    put_file(dst, pb)
                    reg.tex[priv.lower()] = md5
                    n_new += 1
                    break
                if have == md5:
                    break
                i += 1
            cache["user_priv"][(t.lower(), pick)] = priv
        o = (t + "\0").encode("utf-16le")
        r = (priv + "\0").encode("utf-16le")
        assert len(o) == len(r)
        blob = blob.replace(o, r)
    base = os.path.basename(list_name)[:-2]     # …_HairAdjustList.user
    rel = f"Art/Model/Character/{out_rel}/{slug(pkg_label, 24)}/_hair/{hashlib.md5(blob).hexdigest()[:8]}/{base}"
    dst = os.path.join(natives, *(rel + ".3").split("/"))
    if not (os.path.exists(dst) and open(dst, "rb").read() == blob):
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        put_file(dst, blob)
        n_new += 1
    return rel, n_new


def copy_hair_params(natives, src, mod_root, a, g, dst_dir_rel):
    """투구 하위 모드가 '게임 원본 보정값 파일 자리'에 직접 넣어 둔 보정값(…/<a>/<g>/3/Hair/…__ch01_xxx_NNNN__m_HairAdjustParam.user.3)을
    그 외형의 전용 폴더에 머리 모양 번호별 이름(p_NNNN.user.3)으로 복사한다. (복사한 머리 모양 수, 새로 쓴 파일 수) 반환
    (Ver.R 계열: 목록은 게임 것을 쓰고 보정값 파일만 바꿔 넣는 방식)"""
    pat = re.compile(rf"/natives/stm/art/model/character/(?:ch02|ch03|mh03)/{a}/{g}/3/hair/[^/]*__ch01_(\d+)_(\d+)__m_hairadjustparam\.user\.3$")
    found = {}
    for n in src.names:
        if not n.startswith(mod_root):
            continue
        mm = pat.search("/" + n.lower())
        if mm:
            key = mm.group(2)
            if key not in found or mm.group(1) == "000":
                found[key] = n
    n_new = 0
    for key, n in found.items():
        dst = os.path.join(natives, *(f"{dst_dir_rel}/p_{key}.user.3").split("/"))
        blob = src.read(n)
        if not (os.path.exists(dst) and os.path.getsize(dst) == len(blob) and open(dst, "rb").read() == blob):
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            put_file(dst, blob)
            n_new += 1
    return len(found), n_new


def skin_rule_for(pkg_label, modid=None):
    for r in SKIN_RULES:
        if modid:
            if str(modid) in r.get("modids", ()):
                return r
        elif r.get("pkg") and re.search(r["pkg"], pkg_label):
            return r
    return None


def skin_private(code, name):
    return code + SKIN_OLD_PREFIX[3:] + name


def prepare_skin(reg, game_dir, natives, rule, ext=None):
    """규칙의 피부 텍스처를 그 피부의 전용 구역에 둔다. 성공하면 구역 코드 반환"""
    code = reg.skin_code(rule["key"])
    dsts = {n: os.path.join(natives, *(skin_private(code, n) + TEX_VER).split("/")) for n in SKIN_FILES}
    if all(os.path.exists(d) for d in dsts.values()):
        return code
    got = {}
    # 1) 예전 피부 라이브러리(…/mmx/skin/<key>/ 또는 …/wardrobe/skin/<key>/)에 꺼내 둔 것이 있으면 그걸 옮겨 씀
    for old_root in (OUT_REL, "mmx"):
        pref = skin_prefix(rule["key"]).replace("/mmx/", "/" + old_root + "/")
        ps = {n: os.path.join(natives, *(pref + n + TEX_VER).split("/")) for n in SKIN_FILES}
        if all(os.path.exists(p) for p in ps.values()):
            got = {n: open(p, "rb").read() for n, p in ps.items()}
            break
    # 2) 설치된 모드 pak 에서 꺼냄 (Fluffy 가 붙이는 번호 x00NN 은 설치할 때마다 바뀌므로 패턴으로 찾음)
    if not got and rule.get("pak"):
        import glob as _glob
        cands = sorted(_glob.glob(os.path.join(game_dir, *rule["pak"].split("/"))))
        if cands:
            paths = {"natives/STM/" + SKIN_OLD_PREFIX + n + TEX_VER: n for n in SKIN_FILES}
            ex = pak_extract(cands[-1], list(paths))
            if len(ex) == len(paths):
                got = {paths[p]: d for p, d in ex.items()}
    # 3) 소스 목록의 모드(zip) 안에 든 같은 이름의 pak 에서 꺼냄 (Fluffy 에 설치돼 있지 않아도 됨)
    if not got and rule.get("pak") and ext is not None:
        import fnmatch
        pat = os.path.basename(rule["pak"]).lower()
        if ext.loose is None:
            ext._build()
        paths = {"natives/STM/" + SKIN_OLD_PREFIX + n + TEX_VER: n for n in SKIN_FILES}
        for label, path, n, toc, mid in ext.paks:
            base = os.path.basename(n).lower()
            if (fnmatch.fnmatch(base, pat) or fnmatch.fnmatch(base, pat.lstrip("*"))) and all(_hash_key(p) in toc for p in paths):
                try:
                    ex = pak_extract(ext._read_pak(path, n), list(paths))
                except Exception as e:
                    print(f"  [피부] pak 읽기 실패 {label}/{n}: {e}")
                    continue
                if len(ex) == len(paths):
                    got = {paths[p]: d for p, d in ex.items()}
                    print(f"  [피부] {rule['key']}: {label} 에서 꺼냄")
                    break
    if len(got) != len(SKIN_FILES):
        print(f"  [피부] {rule['key']}: 피부 텍스처를 찾지 못해 분리하지 않음")
        return None
    for n, data in got.items():
        os.makedirs(os.path.dirname(dsts[n]), exist_ok=True)
        put_file(dsts[n], data)
    return code


def _skin_dst(natives, code, n):
    return os.path.join(natives, *(skin_private(code, n) + TEX_VER).split("/"))


def skin_names_in(natives, code):
    """그 피부 구역에 실제로 들어 있는 피부 파일 이름"""
    return [n for n in SKIN_FILES + SKIN_EXTRA if os.path.exists(_skin_dst(natives, code, n))]


def prepare_skin_extra(reg, game_dir, natives, rule, code, ext=None):
    """규칙 피부의 부속 텍스처(SKIN_EXTRA)도 같은 곳에서 구해 그 구역에 둔다: 규칙의 pak(설치된 것 → 소스 zip 안의 것) → 지금 설치된 것"""
    import glob as _glob, fnmatch
    for n in SKIN_EXTRA:
        dst = _skin_dst(natives, code, n)
        if os.path.exists(dst):
            continue
        rel = "natives/STM/" + SKIN_OLD_PREFIX + n + TEX_VER
        blob = None
        if rule.get("pak"):
            for pk in reversed(sorted(_glob.glob(os.path.join(game_dir, *rule["pak"].split("/"))))):
                try:
                    ex = pak_extract(pk, [rel])
                except Exception:
                    ex = {}
                if ex:
                    blob = next(iter(ex.values()))
                    break
            if blob is None and ext is not None:
                pat = os.path.basename(rule["pak"]).lower()
                if ext.loose is None:
                    ext._build()
                for label, path, pn, toc, mid in ext.paks:
                    base = os.path.basename(pn).lower()
                    if (fnmatch.fnmatch(base, pat) or fnmatch.fnmatch(base, pat.lstrip("*"))) and _hash_key(rel) in toc:
                        try:
                            ex = pak_extract(ext._read_pak(path, pn), [rel])
                        except Exception:
                            ex = {}
                        if ex:
                            blob = next(iter(ex.values()))
                            break
        if blob is None:
            inst = installed_blob(game_dir, SKIN_OLD_PREFIX + n)
            blob = inst[1] if inst else None
        if blob is not None:
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            put_file(dst, blob)


_SNAP = {}


def snapshot_key(game_dir):
    """지금 게임 폴더에 모드로 설치돼 있는 몸 피부의 (key, {이름: 내용}). 설치된 것이 없으면 (None, {})"""
    if game_dir not in _SNAP:
        import hashlib
        blobs = {}
        for n in SKIN_FILES + SKIN_EXTRA:
            inst = installed_blob(game_dir, SKIN_OLD_PREFIX + n)
            if inst:
                blobs[n] = inst[1]
        key = None
        if blobs:
            h = hashlib.md5()
            for n in sorted(blobs):
                h.update(n.encode()); h.update(hashlib.md5(blobs[n]).digest())
            key = "snap_" + h.hexdigest()[:10]
        _SNAP[game_dir] = (key, blobs)
    return _SNAP[game_dir]


SAME_MOD_SKIN = {}   # 소스 이름 → 같은 모드의 바탕 피부를 원래 피부로 쓴 구역 코드 (동기화가 '설치된 피부에 기대지 않음'으로 기록)
_ZONE_MD5 = {}   # 피부 구역 코드 → {파일 이름: md5} (같은 모드 피부를 찾을 때 이미 있는 구역과 견주는 데 씀)


def same_mod_skin(reg, natives, ext, label, modid=None):
    """(2026-12-20 사용자 결정) 피부 규칙이 없는 외형의 '원래 피부': 같은 모드(같은 소스 zip, 또는 같은 넥서스 번호)에 든 바탕 피부.
    모드 매니저로 그 모드를 통째로 설치하면 그 바탕 피부가 공용 경로에 깔리므로, 그것이 '설치한 것과 같은' 피부다 (예: Mangie's Mods 의 Essential Files).
    바탕 = 색 그림(ALBD)과 광택 그림(NRRO)을 다 가진 제공 단위(하위 모드 폴더 또는 pak). 하나뿐일 때만 쓴다 (여럿이면 어느 것인지 알 수 없어 None).
    피부 라이브러리와 같은 내용 기준 key(lib_…)를 써서 같은 구역 코드가 된다. 돌려주는 값: (구역 코드, 설명) 또는 (None, 이유)"""
    import hashlib
    if ext is None:
        return None, "색인 없음"
    if ext.loose is None:
        ext._build()
    names = SKIN_FILES + SKIN_EXTRA
    units = {}
    for n in names:
        rel = SKIN_OLD_PREFIX + n + TEX_VER
        for lb, path, fn, mid in ext.loose.get(rel.lower(), []):
            if lb != label and not (modid and mid and str(mid) == str(modid)):
                continue
            k = ("/" + fn.lower()).find("/natives/")
            root = fn[:max(k - 1, 0)].rstrip("/") if k > 0 else ""
            units.setdefault((lb, "\x00" + root), {})[n] = (lambda path=path, fn=fn: ext._open(path).read(fn))
        key = _hash_key("natives/STM/" + rel)
        for lb, path, pn, toc, mid in ext.paks:
            if lb != label and not (modid and mid and str(mid) == str(modid)):
                continue
            if key in toc:
                units.setdefault((lb, "\x00" + pn.replace("\\", "/")), {})[n] = (
                    lambda path=path, pn=pn, rel=rel: next(iter(pak_extract(ext._read_pak(path, pn), ["natives/STM/" + rel]).values())))
    bases = {u: f for u, f in units.items() if all(n in f for n in SKIN_FILES)}
    if not bases:
        return None, "같은 모드에 바탕 피부 없음"
    if len(bases) > 1:
        return None, "같은 모드에 바탕 피부가 여럿 (" + ", ".join(sorted(u[1][1:].split("/")[-1] or u[0] for u in bases)) + ")"
    (lb, unit), files = next(iter(bases.items()))
    blobs = {n: rd() for n, rd in files.items()}
    md5s = {n: hashlib.md5(b).hexdigest() for n, b in blobs.items()}
    sig = tuple(sorted(md5s.items()))
    # 같은 내용을 이미 가진 피부 구역이 있으면 그 구역을 쓴다 (피부 라이브러리와 같은 방식: 예전에 고정해 둔 설치 피부 구역 등)
    code = None
    for zc in sorted(set(reg.skins.values())):
        zm = _ZONE_MD5.get(zc)
        if zm is None:
            zm = {}
            for n in names:
                pz = _skin_dst(natives, zc, n)
                if os.path.exists(pz):
                    with open(pz, "rb") as f:
                        zm[n] = hashlib.md5(f.read()).hexdigest()
            _ZONE_MD5[zc] = zm
        if zm and all(zm.get(n) == m for n, m in md5s.items()):
            code = zc
            break
    if code is None:
        code = reg.skin_code("lib_" + hashlib.md5(repr(sig).encode()).hexdigest()[:10])
        _ZONE_MD5[code] = dict(md5s)
    for n, b in blobs.items():
        dst = _skin_dst(natives, code, n)
        if not (os.path.exists(dst) and os.path.getsize(dst) == len(b)):
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            put_file(dst, b)
    return code, f"{lb} › {unit[1:].split('/')[-2] if unit[1:].lower().endswith('.pak') and '/' in unit[1:] else unit[1:].split('/')[-1]}"


def snapshot_skin(reg, game_dir, natives):
    """피부 규칙이 없는 외형용: 지금 게임에서 보이는 몸 피부(설치된 피부 모드)를 그대로 전용 구역에 고정해 둔다.
    → 나중에 그 피부 모드를 꺼도 외형은 변환했을 때의 피부로 보인다.
    설치된 피부가 없으면 마지막으로 고정해 둔 것을 쓰고, 그것도 없으면 None (공용 경로 그대로 = 게임 원본 피부)"""
    key, blobs = snapshot_key(game_dir)
    if key is None:
        last = reg.snap_last
        if last and last in reg.skins and skin_names_in(natives, reg.skins[last]):
            return reg.skins[last]
        return None
    code = reg.skin_code(key)
    wrote = 0
    for n, blob in blobs.items():
        dst = _skin_dst(natives, code, n)
        if not os.path.exists(dst):
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            put_file(dst, blob)
            wrote += 1
    if wrote:
        print(f"  [피부] 지금 설치된 몸 피부 {len(blobs)}장을 전용 구역 {code} 에 고정")
    reg.snap_last = key
    return code


def submod_folder(n):
    """소스 안의 파일 이름 → 그 파일이 든 하위 모드의 폴더 (pak 은 놓인 폴더, 낱개 파일은 natives 앞까지)"""
    nn = n.replace("\\", "/")
    if nn.lower().endswith(".pak"):
        return nn.rsplit("/", 1)[0] if "/" in nn else ""
    k = ("/" + nn.lower()).find("/natives/")
    return nn[:max(k - 1, 0)].rstrip("/") if k > 0 else ""


def build_texture_options(reg, game_dir, natives, src, pkg_label, items, meta, mods, parent, cache):
    """같은 모드 안의 텍스처 옵션(예: Hirabami Girl 의 '귀 지느러미에 몬스터 무늬')을 외형 탭의 애드온(kind = addon_texture)으로 만든다.
    가려내는 법(이름을 보지 않는다): 부위 파일(메쉬·재질)은 없이 텍스처만 가진 하위 모드이고, 그 텍스처를 이 소스의 외형 재질이 가리키며,
      외형이 쓰는 기본(_find_in_source 가 고른 것)과 내용이 다른 것.
    기본과 같은 만큼의 텍스처를 가진 옵션이 있으면(예: 검은색 / 흰색) 뚜렷한 기본이 없는 것이므로 기본으로 쓰는 것도 함께 목록에 올린다.
    재질 애드온이 쓰는 텍스처면(예: CYPURRPUNK 의 TEXTURE MDF) 그 애드온이 붙는 외형에 올리고, tex_need 에 그 애드온을 적는다 (켜면 함께 켜진다).
    파일은 전용 구역(S??)에 두고, 켜면 옷장이 그 외형 재질의 사본이 이 구역을 가리키게 한다 (피부 탭의 텍스처 애드온과 같은 방식).
    항목: tex = {code, files: [경로의 앞 3글자 뒤]}, tex_for = [이 옵션이 적용되는 외형 id]. (새로 쓴 파일 수) 반환"""
    import hashlib
    skin_low = SKIN_OLD_PREFIX.lower()
    users = {}      # 텍스처(소문자) -> [(외형, 재질에 적힌 경로, 기본 내용의 md5, 그 재질을 가진 애드온 또는 None)]
    base = {}       # (텍스처, 하위 모드) -> 기본 내용 md5
    show = set()    # 기본이지만 목록에도 올릴 하위 모드 폴더
    for it in items:
        mt = meta.get(it["id"])
        if it["part"] not in PART_DIR or not mt or "mdf2" not in mt["orig"] or it["kind"] == "addon_extra":
            continue
        hosts = [(it, None)] if it["kind"] == "main" else [(h, it) for h in items if h["kind"] == "main" and h["part"] == it["part"]
                                                          and h.get("sex") == it.get("sex") and h["addon_group"] in groups_of(it)
                                                          and (meta.get(h["id"]) or {}).get("slot") == mt["slot"]]   # 같은 방어구 자리의 외형에만 붙는다
        if not hosts:
            continue   # 붙을 외형이 없는 애드온
        for ref in texture_refs(src.read(mt["orig"]["mdf2"][1])):
            t = ref.lstrip("@")
            if t.lower().startswith(skin_low) or len(t) < 5 or "/" not in t or t.index("/") < 3:
                continue
            k = (t.lower(), mt["m"]["root"])
            if k not in base:
                base[k] = None
                if len(_own_providers(src, t, cache)) > 1:
                    got = _find_in_source(src, mt["m"]["root"], t, cache)
                    # 외형 자신이 들고 있는 텍스처는 옵션으로 바꾸지 않는다: 설치 순서에 따라 결과가 달라지는 경우라 옷장은 외형의 것을 쓴다
                    if not got[0].startswith(mt["m"]["root"] or "\0"):
                        base[k] = hashlib.md5(got[1]()).hexdigest()
                        cov, bf = _own_cover(src, cache), submod_folder(got[0])
                        if any(submod_folder(n) != bf and cov.get(submod_folder(n)) == cov.get(bf) for n, _ in _own_providers(src, t, cache)):
                            show.add(bf)
            if base[k]:
                users.setdefault(t.lower(), []).extend((h, t, base[k], ad) for h, ad in hosts)
    if not users:
        return 0
    has_part = set()
    for n in src.names:
        mm = PART_RE.search(n.replace("\\", "/"))
        if mm and re.search(r"\.(mesh|mdf2)\.\d+$", mm.group(5), re.I):
            has_part.add(submod_folder(n))
    units = {}      # 하위 모드 폴더 -> {텍스처(소문자): 내용}
    for tl, us in users.items():
        for prov in _own_providers(src, us[0][1], cache):
            f = submod_folder(prov[0])
            if f in has_part or tl in units.get(f, {}):
                continue
            blob = _own_read(src, us[0][1], prov)
            if f in show or any(hashlib.md5(blob).hexdigest() != u[2] for u in us):
                t = us[0][1]
                units.setdefault(f, {})[tl] = whole_tex(blob, [
                    lambda: _own_read(src, STREAM + t, (prov[0] if prov[1] else stream_name(prov[0]), prov[1]))], f"{pkg_label} / {t}")
    by_root = {m["root"].rstrip("/"): m for m in mods}
    n_new = 0
    used = {it["id"].split("/")[1] for it in items}
    for f in sorted(units, key=str.lower):
        files = units[f]
        m = by_root.get(f) or {"name": f.split("/")[-1] or pkg_label, "kv": {}, "root": (f + "/") if f else ""}
        code = reg.skin_code("to_" + hashlib.md5((pkg_label + "\0" + f).encode("utf-8")).hexdigest()[:10])
        kept = False
        for tl, blob in files.items():
            priv = code + users[tl][0][1][3:]
            dst = os.path.join(natives, *(priv + TEX_VER).split("/"))
            if not same_file(dst, blob):
                if os.path.exists(dst) and code in KEEP_ZONES:
                    kept = True
                    continue
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                put_file(dst, blob)
                n_new += 1
            reg.tex[priv.lower()] = hashlib.md5(blob).hexdigest()
        if kept:
            KEPT.append(f"{pkg_label} › {m['name']}")
        oslug = slug(PurePosixPath(m["root"]).name or m["name"])
        if oslug in used:
            oslug = oslug[:33] + "_" + hashlib.md5(m["root"].encode("utf-8")).hexdigest()[:6]
        used.add(oslug)
        preview = None
        shot = m["kv"].get("screenshot")
        match = next((n for n in src.names if n.lower() == (m["root"] + shot).lower()), None) if shot else None
        if match:
            pname = f"{slug(pkg_label, 24)}__{oslug}{os.path.splitext(match)[1].lower()}"
            put_file(os.path.join(game_dir, *FILES_REL, "previews", pname), src.read(match))
            preview = "/".join(FILES_REL) + f"/previews/{pname}"
        slots = {}  # (몸, 부위) -> (쓰는 외형들, 그 외형들이 가리키는 텍스처)
        for tl in files:
            for it, t, _, ad in users[tl]:
                a, b, c = slots.setdefault((it.get("sex") or "", it["part"]), ({}, set(), set()))
                a[it["id"]] = it
                b.add(t[3:])
                c.add(ad["id"].rsplit("/", 1)[0] if ad else "")
        for (sex, part), (its, rests, need) in sorted(slots.items()):
            gs = sorted({it["addon_group"] for it in its.values()})
            o = {"id": f"{slug(pkg_label, 24)}/{oslug}/{part}{sex}", "name": m["name"], "menu": menu_path(m["name"], parent) or [pkg_label],
                 "part": part, "kind": "addon_texture", "files": {}, "source": next(iter(its.values()))["source"], "preview": preview,
                 "addon_group": gs[0], "tex": {"code": code, "files": sorted(rests)}, "tex_for": sorted(its)}
            if len(gs) > 1:
                o["addon_groups"] = gs
            if "" not in need:
                o["tex_need"] = sorted(need)
            if f in show and all(hashlib.md5(b).hexdigest() == u[2] for tl, b in files.items() for u in users[tl]):
                o["tex_base"] = True   # 아무것도 고르지 않았을 때 보이는 것 (옷장 창은 이것을 켜진 것으로 보여 준다)
            if sex:
                o["sex"] = sex
            items.append(o)
    return n_new


def build_texture_addons(reg, game_dir, natives, ext):
    """다른 모드의 텍스처를 바꾸는 애드온(예: Custom Addons 의 '-2- pubic hair -on-')을 찾아 전용 구역(S??)에 두고 목록을 만든다.
    찾는 법(이름을 보지 않는다): 외형 모드의 재질이 바깥에서 가져오는 텍스처 중 같은 이름의 파일을 둘 이상의 소스가 가진 것에 대해,
      기본 = Externals.find 가 고르는 것(그 외형의 바깥 텍스처를 가장 많이 가진 파일),
      애드온 = 그 밖의 후보 중 내용이 기본과 다른 파일. 한 하위 모드(폴더)의 그런 파일들을 묶어 애드온 하나로 한다.
    옷장은 변환할 때 항상 기본을 쓰고, 게임 안에서 애드온을 켜면 그 외형 재질의 사본이 애드온 구역의 파일을 가리키게 한다.
    → 모드 매니저에 무엇이 켜져 있는지와 상관없이 옷장에서 켜고 끌 수 있다.
    돌려주는 값: [{"id", "code", "group", "name", "files": [경로의 앞 3글자 뒤], "set"(하나만 고를 수 있는 묶음 번호), "mods", "preview"}]"""
    import hashlib
    from collections import Counter
    if ext.loose is None:
        ext._build()
    base_md5 = {}    # 텍스처 경로(소문자) -> 기본의 내용 md5
    tname = {}       # 텍스처 경로(소문자) -> 재질에 적힌 그대로의 경로
    users = {}       # 텍스처 경로(소문자) -> 그 텍스처를 쓰는 외형 모드 이름들
    cand_of = {}     # 텍스처 경로(소문자) -> {(소스 이름, 소스 경로, 파일 이름)}
    base_from = {}   # 텍스처 경로(소문자) -> 기본을 가진 소스 이름
    for label, path, modid in ext.sources:
        try:
            needs = ext._needs(path)
        except Exception:
            continue
        for t, cands in needs.items():
            if "/" not in t or t.index("/") < 3:
                continue
            tl = t.lower()
            # 기본이 무엇인지 먼저 (Externals.find 의 순서). 기본이 게임 원본이면 덮는 모드가 하나뿐이어도 그 모드는 애드온이다.
            got = None
            try:
                got = ext.find(t, path, modid)
            except Exception as e:
                print(f"  [애드온 목록] 기본 텍스처 읽기 실패 {t}: {e}")
            game_base = bool(got) and got[2] is None
            if len(cands) < 2 and not game_base:
                continue
            users.setdefault(tl, set()).add(label)
            tname.setdefault(tl, t)
            for c in cands:
                cand_of.setdefault(tl, set()).add((c[0], c[1], c[2]))
            if tl not in base_md5 and got:
                if game_base:
                    gb = ext.game_blob(t)
                    if gb is None:
                        continue
                    base_md5[tl] = hashlib.md5(gb).hexdigest()
                    base_from[tl] = ext.GAME
                else:
                    base_md5[tl] = hashlib.md5(got[2]).hexdigest()
                    base_from[tl] = got[0]
    units = {}       # (소스 이름, 소스 경로, 하위 모드 폴더) -> {텍스처 경로(소문자): 내용}
    for tl, cands in cand_of.items():
        if tl not in base_md5:
            continue
        for label, path, n in sorted(cands):
            try:
                blob = ext.read_cand(path, n, tname[tl])
            except Exception as e:
                print(f"  [애드온 목록] 읽기 실패 {label} / {n}: {e}")
                continue
            if hashlib.md5(blob).hexdigest() != base_md5[tl]:
                units.setdefault((label, path, submod_folder(n)), {})[tl] = whole_tex(blob, [
                    lambda: ext.read_cand(path, n if n.lower().endswith(".pak") else stream_name(n), STREAM + tname[tl]),
                    lambda: ext.game_blob(STREAM + tname[tl])], f"{label} / {tname[tl]}")
    out = []
    for (label, path, folder), files in sorted(units.items(), key=lambda kv: (kv[0][0].lower(), kv[0][2].lower())):
        key = "ta_" + hashlib.md5((label + "\0" + folder).encode("utf-8")).hexdigest()[:10]
        code = reg.skin_code(key)
        rests = []
        kept = False
        for tl in sorted(files):
            rest = tname[tl][3:]
            dst = os.path.join(natives, *((code + rest + TEX_VER).split("/")))
            blob = files[tl]
            # (2026-12-20) 크기만 보던 것을 내용까지 견줌 (크기가 같은 업데이트도 반영). 이번 실행에서 게임이 불러온 구역이면 미룸
            if not os.path.exists(dst):
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                put_file(dst, blob)
            elif not same_file(dst, blob):
                if code in KEEP_ZONES:
                    kept = True
                else:
                    put_file(dst, blob)
            rests.append(rest)
        rec = {"id": key, "code": code, "group": label, "name": folder.split("/")[-1] if folder else label, "files": rests,
               "mods": len(set().union(*(users.get(tl, set()) for tl in files))),
               "base": Counter(base_from.get(tl, "") for tl in files).most_common(1)[0][0]}
        if kept:
            KEPT.append(f"{label} › {rec['name']}")
        # 하위 모드의 이름과 미리보기 그림 (modinfo.ini)
        try:
            src = ext._open(path)
            pre = (folder + "/") if folder else ""
            ini = next((x for x in src.names if x.lower() == (pre + "modinfo.ini").lower()), None)
            if ini:
                kv = parse_ini(src.read(ini).decode("utf-8", "replace"))
                if kv.get("name"):
                    rec["name"] = kv["name"]
                shot = kv.get("screenshot")
                match = next((x for x in src.names if x.lower() == (pre + shot).lower()), None) if shot else None
                if match:
                    e = os.path.splitext(match)[1].lower()
                    prev_dir = os.path.join(game_dir, *FILES_REL, "previews")
                    os.makedirs(prev_dir, exist_ok=True)
                    pname = f"skin_{code}{e}"
                    pb = src.read(match)
                    pdst = os.path.join(prev_dir, pname)
                    if not (os.path.exists(pdst) and os.path.getsize(pdst) == len(pb)):
                        put_file(pdst, pb)
                    rec["preview"] = "/".join(FILES_REL) + f"/previews/{pname}"
        except Exception as e:
            print(f"  [애드온 목록] 모드 정보 읽기 실패 {label} / {folder}: {e}")
        out.append(rec)
    # 같은 파일을 바꾸는 애드온끼리는 하나만 켤 수 있다 (묶음 번호를 붙임)
    parent = list(range(len(out)))

    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i
    owner = {}
    for i, rec in enumerate(out):
        for r in rec["files"]:
            rl = r.lower()
            if rl in owner:
                parent[find(i)] = find(owner[rl])
            else:
                owner[rl] = i
    sizes = Counter(find(i) for i in range(len(out)))
    ids = {}
    for i, rec in enumerate(out):
        r = find(i)
        if sizes[r] > 1:
            rec["set"] = ids.setdefault(r, len(ids) + 1)
    return out


def build_skin_library(reg, game_dir, natives, ext, addons=None):
    """소스(모드 zip)들이 들고 있는 몸 피부를 전부 찾아 피부 구역(S??)에 두고, 게임 안에서 고를 수 있게 목록을 만든다.
    피부 하나 = 한 하위 모드 폴더 또는 한 pak 이 제공하는 몸 피부 파일 묶음(기본색/노멀/혼합 노멀 중 가진 것만).
    내용이 이미 있는 구역(Ver.R 규칙 피부, 고정해 둔 설치 피부)과 같으면 그 구역을 그대로 가리킨다.
    목록: reframework/data/wardrobe/skins.json"""
    import hashlib
    if ext.loose is None:
        ext._build()
    names = SKIN_FILES + SKIN_EXTRA
    cands = {}   # (소스 이름, 제공 단위) -> {파일 이름: 읽는 함수}
    where = {}   # (소스 이름, 제공 단위) -> (소스 경로, 그 하위 모드의 폴더)  : 모드 정보(modinfo.ini)와 미리보기 그림을 찾는 자리
    mids = {}    # (소스 이름, 제공 단위) -> 넥서스 모드 번호 (없으면 None). 창에서 '같은 모드의 옵션'을 가르는 데 쓴다 (2026-12-20)
    for n in names:
        rel = SKIN_OLD_PREFIX + n + TEX_VER
        for label, path, fn, mid in ext.loose.get(rel.lower(), []):
            k = ("/" + fn.lower()).find("/natives/")
            root = fn[:max(k - 1, 0)].rstrip("/") if k > 0 else ""
            # 제공 단위는 '그 하위 모드의 폴더 전체 경로'로 구분한다 (마지막 폴더 이름만 쓰면 이름이 같은 다른 폴더와 섞인다)
            unit = "\x00" + root if root else "(낱개 파일)"
            cands.setdefault((label, unit), {})[n] = (lambda path=path, fn=fn: ext._open(path).read(fn))
            where.setdefault((label, unit), (path, root))
            mids.setdefault((label, unit), mid)
        key = _hash_key("natives/STM/" + rel)
        for label, path, pn, toc, mid in ext.paks:
            if key in toc:
                # pak 은 소스 안에서의 전체 경로로 구분한다. 파일 이름만 쓰면, 하위 모드마다 같은 이름의 pak 을 둔 모드
                # (예: Character Map Improvement 의 기본 / + Skinny 가 둘 다 re_chunk_000.pak.patch_999.pak)가 하나로 합쳐져 한 가지만 목록에 나온다.
                pnn = pn.replace("\\", "/")
                unit = "\x00" + pnn
                cands.setdefault((label, unit), {})[n] = (
                    lambda path=path, pn=pn, rel=rel: next(iter(pak_extract(ext._read_pak(path, pn), ["natives/STM/" + rel]).values())))
                where.setdefault((label, unit), (path, pnn.rsplit("/", 1)[0] if "/" in pnn else ""))
                mids.setdefault((label, unit), mid)

    def unit_name(unit):
        """목록에 보일 제공 단위 이름: 하위 모드의 폴더 이름 (pak 이 소스 맨 위에 있으면 pak 파일 이름)"""
        if not unit.startswith("\x00"):
            return unit
        u = unit[1:]
        if u.lower().endswith(".pak"):
            return u.rsplit("/", 2)[-2] if "/" in u else u
        return u.split("/")[-1]

    def skin_meta(label, unit, code):
        """그 피부를 들고 온 하위 모드의 이름과 미리보기 그림 (modinfo.ini 의 name / screenshot). 그림은 미리보기 폴더에 꺼내 둔다."""
        out = {}
        try:
            path, folder = where.get((label, unit), (None, None))
            if path is None:
                return out
            src = ext._open(path)
            pre = (folder + "/") if folder else ""
            ini = next((x for x in src.names if x.lower() == (pre + "modinfo.ini").lower()), None)
            if not ini:
                return out
            kv = parse_ini(src.read(ini).decode("utf-8", "replace"))
            if kv.get("name"):
                out["name"] = kv["name"]
            shot = kv.get("screenshot")
            if shot:
                match = next((x for x in src.names if x.lower() == (pre + shot).lower()), None)
                if match:
                    e = os.path.splitext(match)[1].lower()
                    prev_dir = os.path.join(game_dir, *FILES_REL, "previews")
                    os.makedirs(prev_dir, exist_ok=True)
                    pname = f"skin_{code}{e}"
                    blob = src.read(match)
                    dst = os.path.join(prev_dir, pname)
                    if not (os.path.exists(dst) and os.path.getsize(dst) == len(blob)):
                        put_file(dst, blob)
                    out["preview"] = "/".join(FILES_REL) + f"/previews/{pname}"
        except Exception as e:
            print(f"  [피부 목록] 모드 정보 읽기 실패 {label} / {unit_name(unit)}: {e}")
        return out

    def skin_kind(fl):
        """피부의 종류: 색 그림과 광택 그림을 다 들고 있으면 바탕(base), 한 장만 들고 있으면 그 위에 덧씌우는 옵션(color / gloss)"""
        a, r = SKIN_FILES[0] in fl, SKIN_FILES[1] in fl
        return "base" if (a and r) else ("color" if a else ("gloss" if r else "other"))
    # 이미 있는 피부 구역의 내용
    zones = {}
    for key, code in reg.skins.items():
        zones[code] = {}
        for n in names:
            p = _skin_dst(natives, code, n)
            if os.path.exists(p):
                with open(p, "rb") as f:
                    zones[code][n] = hashlib.md5(f.read()).hexdigest()
    snap_code = reg.skins.get(reg.snap_last) if reg.snap_last else None
    # '적용 중'(current)은 지금 게임 폴더에 실제로 설치된 몸 피부로 정한다 (2026-12-20).
    # (예전에는 마지막으로 고정해 둔 것(snap_last)으로 정해서, 피부 모드를 설치 해제한 뒤에도 '설치됨 · 적용 중'으로 남았음.
    #  snap_last 는 피부 규칙이 없는 외형이 쓸 피부를 기억해 두는 용도로만 남김)
    now_key = snapshot_key(game_dir)[0]
    now_code = reg.skins.get(now_key) if now_key else None
    out, seen = [], {}
    for (label, unit), files in sorted(cands.items(), key=lambda kv: (kv[0][0].lower(), kv[0][1].lower())):
        try:
            blobs = {n: rd() for n, rd in files.items()}
        except Exception as e:
            print(f"  [피부 목록] 읽기 실패 {label} / {unit_name(unit)}: {e}")
            continue
        md5s = {n: hashlib.md5(b).hexdigest() for n, b in blobs.items()}
        sig = tuple(sorted(md5s.items()))
        if sig in seen:
            seen[sig]["also"].append(f"{label} › {unit_name(unit)}")
            continue
        # 같은 내용을 이미 가진 구역이 있으면 그걸 씀 (고정해 둔 설치 피부를 먼저 봄)
        code = None
        for zc in ([snap_code] if snap_code else []) + [z for z in zones if z != snap_code]:
            if zc in zones and all(zones[zc].get(n) == m for n, m in md5s.items()):
                code = zc
                break
        if code is None:
            code = reg.skin_code("lib_" + hashlib.md5(repr(sig).encode()).hexdigest()[:10])
            zones[code] = {}
            for n, b in blobs.items():
                dst = _skin_dst(natives, code, n)
                if not (os.path.exists(dst) and os.path.getsize(dst) == len(b)):
                    os.makedirs(os.path.dirname(dst), exist_ok=True)
                    put_file(dst, b)
                zones[code][n] = md5s[n]
        rec = {"code": code, "label": f"{label} › {unit_name(unit)}", "files": [n for n in names if n in blobs], "also": [],
               "current": bool(now_code and code == now_code),
               # snap: 변환할 때 설치돼 있던 피부를 굳혀 둔 구역 (기본 피부가 대신할 수 있는 외형인지 가르는 데 씀. 예전에는 current 가 이 뜻도 겸했음)
               "snap": bool(snap_code and code == snap_code)}
        if mids.get((label, unit)):
            rec["modid"] = str(mids[(label, unit)])
        # 창에서 쓰는 것: 종류(바탕/색 옵션/광택 옵션), 묶음 이름(모드 이름), 보기 좋은 이름, 미리보기 그림
        rec["kind"] = skin_kind(rec["files"])
        rec["group"] = label
        rec.update(skin_meta(label, unit, code))
        seen[sig] = rec
        out.append(rec)
    if snap_code and snap_code in zones and not any(r["code"] == snap_code for r in out):
        out.append({"code": snap_code, "label": "지금 설치된 피부 (고정해 둔 것)", "files": [n for n in names if n in zones[snap_code]],
                    "also": [], "current": snap_code == now_code, "snap": True, "kind": skin_kind([n for n in names if n in zones[snap_code]]), "group": ""})
    # 모드 매니저에 설치되어 있는 피부 표시 (installed).
    # 설치된 낱개 파일과 설치된 모드 pak 이 들고 있는 피부 그림의 내용을, 목록의 피부가 가진 그림과 견준다 (그 피부의 그림이 전부 같으면 설치된 것).
    # 같은 자리를 여러 모드가 바꾸면 게임은 그중 하나만 쓴다: 그것이 current(적용 중)이고, 나머지도 설치됨으로는 표시한다.
    inst_sets = []
    try:
        loose_set = {}
        for n in names:
            lp = os.path.join(game_dir, "natives", "STM", *(SKIN_OLD_PREFIX + n + TEX_VER).split("/"))
            if os.path.exists(lp):
                with open(lp, "rb") as f:
                    loose_set[n] = hashlib.md5(f.read()).hexdigest()
        if loose_set:
            inst_sets.append(loose_set)
        installed_pak_toc(game_dir)
        for pk, toc in _INSTALLED_PAKS.get(game_dir, []):
            got = {}
            for n in names:
                rel = "natives/STM/" + SKIN_OLD_PREFIX + n + TEX_VER
                if _hash_key(rel) in toc:
                    ex = pak_extract(pk, [rel])
                    if ex:
                        got[n] = hashlib.md5(next(iter(ex.values()))).hexdigest()
            if got:
                inst_sets.append(got)
    except Exception as e:
        print(f"  [피부 목록] 설치된 피부 확인 실패: {e}")
    for rec in out:
        zm = zones.get(rec["code"], {})
        fl = rec.get("files") or []
        rec["installed"] = bool(rec.get("current")) or (bool(fl) and any(all(n in zm and st.get(n) == zm[n] for n in fl) for st in inst_sets))
    faces = []
    try:
        faces = build_face_skins(reg, game_dir, natives, ext, unit_name, skin_meta)
    except Exception as e:
        print(f"  [얼굴 피부] 목록을 만들지 못함: {e}")
    data_dir = os.path.join(game_dir, *DATA_REL)
    os.makedirs(data_dir, exist_ok=True)
    dump_json(os.path.join(data_dir, "skins.json"), {"skins": out, "dir": SKIN_OLD_PREFIX[4:], "addons": addons or [], "faces": faces}, indent=1)
    return out


# ---------------------------------------------------------------- 얼굴 피부 (2026-12-20 사용자 결정: 피부 탭에 얼굴 칸 따로)
# 얼굴의 기본 피부 = 얼굴 재질(ch00_001_0000.mdf2)의 색 그림 칸(BaseDielectricMap)·광택 칸이 가리키는 f_face_blend_00_ALBD / _NRRO.
# 그 그림을 가진 제공 단위(하위 모드 폴더 또는 pak)마다 얼굴 피부 하나. 그림은 피부 구역(S??)에 두고, 그 구역을 가리키는 얼굴 재질 사본을 만든다.
# 창에서는 고른 얼굴 피부의 재질 사본을 얼굴에 끼운 뒤 다시 불러오기를 요청한다 (게임이 꾸밈을 그 재질 위에 다시 덧입힘. 2026-12-20 확인).
# 지금은 여성 얼굴만 (남성 얼굴 재질 경로는 아직 확인하지 않음).
# 성별마다: 그림 폴더, 얼굴 재질. 그림 이름 = <f|m>_face_blend_<00~06>_<ALBD|NRRO>.tex
# 00 = 얼굴 바탕 (얼굴 재질이 직접 가리킴), 01~06 = 얼굴 텍스처 모양 (꾸밈의 얼굴 텍스처 모양 목록이 가리킴. 창이 목록 항목의 그림 자리를 바꿔 끼움, 2026-12-21)
# 남성(m)은 게임 데이터로 경로만 확인하고 게임 안에서는 시험하지 않음 (2026-12-21 사용자: 배포 때 '남성 캐릭터는 따로 시험하지 않음'으로 안내)
FACE_SEX = {
    "f": ("Art/Model/Character/ch00/CommonTextures/FaceSkin/f/", "Art/Model/Character/ch00/001/0000/ch00_001_0000.mdf2"),
    "m": ("Art/Model/Character/ch00/CommonTextures/FaceSkin/m/", "Art/Model/Character/ch00/000/0000/ch00_000_0000.mdf2"),
}
MDF2_VER = ".45"


def face_files(sex):
    return ["%s_face_blend_%02d_%s.tex" % (sex, i, k) for i in range(0, 7) for k in ("ALBD", "NRRO")]


def _face_dst(natives, code, sex, n):
    return os.path.join(natives, *(code + FACE_SEX[sex][0][3:] + n + TEX_VER).split("/"))


def _face_mdf2_original(game_dir, natives, sex):
    """게임이 쓰는 얼굴 재질 원본: 낱개로 설치된 것이 있으면 그것, 없으면 게임 pak"""
    mdf2 = FACE_SEX[sex][1]
    loose = os.path.join(natives, *(mdf2 + MDF2_VER).split("/"))
    if os.path.exists(loose):
        return open(loose, "rb").read()
    vp = vanilla_store(game_dir)
    vp._load()
    if vp.error or not vp.tocs:
        return None
    rel = "natives/STM/" + mdf2 + MDF2_VER
    h = (_mm3(rel.lower().encode("utf-16le")), _mm3(rel.upper().encode("utf-16le")))
    hit = None
    for pk, toc, chunks in vp.tocs:
        if h in toc:
            hit = (pk, toc[h], chunks)
    return _game_pak_read(*hit) if hit else None


def build_face_skins(reg, game_dir, natives, ext, unit_name, skin_meta):
    out = []
    for sex in ("f", "m"):
        out += _build_face_skins_sex(reg, game_dir, natives, ext, unit_name, skin_meta, sex)
    return out


def _build_face_skins_sex(reg, game_dir, natives, ext, unit_name, skin_meta, sex):
    import hashlib
    prefix, mdf2 = FACE_SEX[sex]
    files_all = face_files(sex)
    cands, mids = {}, {}
    for n in files_all:
        rel = prefix + n + TEX_VER
        for label, path, fn, mid in ext.loose.get(rel.lower(), []):
            k = ("/" + fn.lower()).find("/natives/")
            root = fn[:max(k - 1, 0)].rstrip("/") if k > 0 else ""
            unit = "\x00" + root if root else "(낱개 파일)"
            cands.setdefault((label, unit), {})[n] = (lambda path=path, fn=fn: ext._open(path).read(fn))
            mids.setdefault((label, unit), mid)
        key = _hash_key("natives/STM/" + rel)
        for label, path, pn, toc, mid in ext.paks:
            if key in toc:
                unit = "\x00" + pn.replace("\\", "/")
                cands.setdefault((label, unit), {})[n] = (
                    lambda path=path, pn=pn, rel=rel: next(iter(pak_extract(ext._read_pak(path, pn), ["natives/STM/" + rel]).values())))
                mids.setdefault((label, unit), mid)
    # 얼굴 바탕 색 그림(blend_00_ALBD)을 가진 것만 얼굴 피부로 본다. 그 단위가 가진 얼굴 텍스처 모양 그림(01~06)도 함께 둔다
    cands = {u: f for u, f in cands.items() if files_all[0] in f}
    if not cands:
        return []
    orig = _face_mdf2_original(game_dir, natives, sex)
    if not orig:
        print(f"  [얼굴 피부] 얼굴 재질 원본({sex})을 찾지 못해 만들지 않음")
        return []
    out, seen = [], {}
    for (label, unit), files in sorted(cands.items(), key=lambda kv: (kv[0][0].lower(), unit_name(kv[0][1]).lower())):
        blobs = {n: rd() for n, rd in files.items()}
        sig = tuple(sorted((n, hashlib.md5(b).hexdigest()) for n, b in blobs.items()))
        if sig in seen:
            continue
        code = reg.skin_code("face_" + hashlib.md5(repr(sig).encode()).hexdigest()[:10])
        for n, b in blobs.items():
            dst = _face_dst(natives, code, sex, n)
            if not (os.path.exists(dst) and os.path.getsize(dst) == len(b)):
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                put_file(dst, b)
        m = orig
        for n in blobs:
            o, r = (prefix + n).encode("utf-16le"), (code + prefix[3:] + n).encode("utf-16le")
            m = m.replace(o, r)
        mrel = code + mdf2[3:]
        mdst = os.path.join(natives, *(mrel + MDF2_VER).split("/"))
        if not (os.path.exists(mdst) and open(mdst, "rb").read() == m):
            os.makedirs(os.path.dirname(mdst), exist_ok=True)
            put_file(mdst, m)
        rec = {"code": code, "group": label, "label": f"{label} › {unit_name(unit)}", "files": sorted(blobs), "mdf2": mrel, "orig": mdf2, "sex": sex}
        if mids.get((label, unit)):
            rec["modid"] = str(mids[(label, unit)])
        rec.update(skin_meta(label, unit, code))
        seen[sig] = rec
        out.append(rec)
    return out


def redirect_skin(mdf2_bytes, code, names=None):
    for n in (names or SKIN_FILES):
        o = (SKIN_OLD_PREFIX + n).encode("utf-16le")
        r = skin_private(code, n).encode("utf-16le")
        assert len(o) == len(r)
        mdf2_bytes = mdf2_bytes.replace(o, r)
    return mdf2_bytes


def slug(s, n=40):
    s = re.sub(r"[^0-9A-Za-z]+", "_", s).strip("_").lower()
    return (s or "x")[:n]


def parse_ini(text):
    kv = {}
    for line in text.splitlines():
        if "=" in line:
            k, v = line.split("=", 1)
            kv[k.strip().lower()] = v.strip()
    return kv


class Source:
    """zip 또는 폴더를 동일하게 다루기 위한 래퍼"""

    def __init__(self, path):
        self.path = path
        self.is_zip = path.lower().endswith(".zip")
        if self.is_zip:
            self.z = zipfile.ZipFile(path)
            self.names = [n for n in self.z.namelist() if not n.endswith("/")]
        else:
            self.names = [os.path.relpath(os.path.join(r, f), path).replace("\\", "/")
                          for r, _, fs in os.walk(path) for f in fs]

    def size(self, name):
        if self.is_zip:
            return self.z.getinfo(name).file_size
        return os.path.getsize(os.path.join(self.path, name))

    def read(self, name):
        if self.is_zip:
            return self.z.read(name)
        with open(os.path.join(self.path, name), "rb") as f:
            return f.read()


def collect_fluffy_mods(src, label=""):
    """소스 안의 하위 모드들. label: 이름이 적혀 있지 않은 모드에 쓸 이름 (Fluffy 가 파일 이름을 보여 주는 것과 같게)"""
    mods = []
    for ini in sorted(n for n in src.names if n.lower().endswith("modinfo.ini")):
        root = ini[: -len("modinfo.ini")]
        kv = parse_ini(src.read(ini).decode("utf-8-sig", "replace"))
        files = [n for n in src.names if n.startswith(root) and "/natives/" in "/" + n[len(root):].lower()]
        mods.append({"root": root, "kv": kv, "name": kv.get("name") or PurePosixPath(root).name or label, "files": files})
    if not mods:
        # modinfo.ini 가 하나도 없는 모드 (2026-12-29): Fluffy 에서 modinfo.ini 는 없어도 되는 파일이라 이런 모드도 설치된다.
        # natives 폴더가 놓인 자리마다 하위 모드 하나로 본다
        by = {}
        for n in src.names:
            k = ("/" + n.lower()).find("/natives/")
            if k >= 0:
                by.setdefault(n[:k], []).append(n)
        low = {n.lower(): n for n in src.names}
        for root in sorted(by):
            shot = next((x for x in ("screenshot.jpg", "screenshot.png") if (root + x).lower() in low), None)   # Fluffy 가 찾는 미리보기 그림 이름
            mods.append({"root": root, "kv": {"screenshot": shot} if shot else {}, "name": PurePosixPath(root).name or label, "files": by[root]})
    return mods


def build_parents(mods):
    """Fluffy 메뉴 계층: AddonFor > NameAsBundle"""
    parent = {}
    for m in mods:
        kv = m["kv"]
        if kv.get("addonfor"):
            parent[m["name"]] = kv["addonfor"]
        elif kv.get("nameasbundle") and kv["nameasbundle"] != m["name"]:
            parent[m["name"]] = kv["nameasbundle"]
    return parent


def menu_path(name, parent):
    path, seen = [], set()
    cur = parent.get(name)
    while cur and cur not in seen:
        seen.add(cur)
        path.insert(0, cur)
        cur = parent.get(cur)
    return path


def classify(m, parts):
    """한 Fluffy 모드가 특정 부위에서 갖는 역할"""
    kinds = set(parts)
    nm = m["name"].lower()
    if "mesh" in kinds:
        # TODO: 이름 기준 판정 (AddonFor 는 메뉴 계층용으로도 쓰여 구분에 쓸 수 없음) → 내용 기준으로 바꿀 예정
        if re.search(r"addon|option", nm) or m.get("mangie_option"):
            return "addon_mesh"
        return "main"
    if "mdf2" in kinds:
        return "addon_material"
    if kinds & {"chain2", "jcns", "clsp"}:
        return "addon_physics"
    return None


CONVERTER_VERSION = 41 if INCLUDE_MALE else "41f"   # 변환 규칙이 바뀌면 올림 (동기화가 모든 소스를 다시 변환). 남성 변환을 켜고 끌 때도 전부 다시 변환

# 게임 원본에 들어 있는 헌터 방어구 부위별 파일 종류 (공개 파일 목록에서 뽑아 둔 것: vanilla_parts.json).
# { "AAA_GGG/P": ["mesh", "mdf2", "chain2", ...] }. 여기에 없는 자리는 '모름'(이후 업데이트로 추가된 방어구일 수 있음).
def _load_vanilla_parts():
    try:
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "vanilla_parts.json"), encoding="utf-8") as f:
            return json.load(f).get("parts") or {}
    except Exception:
        return {}


VANILLA_PARTS = _load_vanilla_parts()


def convert_source(game_dir, sp, pkg_label=None, out_rel=OUT_REL, old_label=None, modid=None, reg=None, externals=None):
    """소스 하나(zip/폴더)를 변환. (항목 목록, 새로 복사한 파일 수, {옛 id: 새 id}) 반환
    pkg_label: 항목 id/경로에 쓸 이름 (버전이 빠진 안정적인 이름). 없으면 파일 이름
    old_label: 예전 방식(파일 이름 그대로)의 이름 - id 가 바뀌면 설정 이전용 별칭을 만든다"""
    natives = os.path.join(game_dir, "natives", "STM")
    data_dir = os.path.join(game_dir, *DATA_REL)
    reg = reg or Registry(game_dir)
    # 미리보기 이미지는 reframework/data 밖에 둔다: REFramework 의 fs.glob 은 호출할 때마다 data 폴더 전체를 훑으므로,
    # data 안에 파일이 많으면 fs.glob 을 많이 쓰는 다른 스크립트(예: FBS)의 로딩이 느려진다.
    prev_dir = os.path.join(game_dir, *FILES_REL, "previews")
    os.makedirs(prev_dir, exist_ok=True)
    catalog = {"items": []}
    aliases = {}
    copied = 0
    for sp in [sp]:
        src = Source(sp)
        used_slugs = {}
        tex_cache = {}
        mods = collect_fluffy_mods(src, pkg_label or os.path.splitext(os.path.basename(sp.rstrip("/\\")))[0])
        parent = build_parents(mods)
        names = {m["name"] for m in mods}
        # Mangie: 같은 세트 안에서 'Main File' 이 아닌 메쉬 모드는 애드온
        for m in mods:
            folder = PurePosixPath(m["root"]).name
            if folder.startswith("[MM] ") and " - " in folder and "Essential" not in folder:
                m["mangie_option"] = True
        pkg_label = pkg_label or os.path.splitext(os.path.basename(sp.rstrip("/\\")))[0]
        rule = skin_rule_for(pkg_label, modid)
        skin_code = prepare_skin(reg, game_dir, natives, rule, externals) if (rule and rule.get("key")) else None
        if rule and rule.get("key") and not skin_code:
            SKIN_MISS.add(pkg_label)
        if skin_code:
            prepare_skin_extra(reg, game_dir, natives, rule, skin_code, externals)
        elif not (rule and "key" in rule and rule["key"] is None):
            # 규칙이 없는 외형 (2026-12-20): 같은 모드에 든 바탕 피부 → 없으면 지금 보이는 피부를 고정 (예전 방식)
            sm_code, why = None, ""
            try:
                sm_code, why = same_mod_skin(reg, natives, externals, pkg_label, modid)
            except Exception as e:
                why = f"오류 {e}"
            if sm_code:
                skin_code = sm_code
                SAME_MOD_SKIN[pkg_label] = sm_code
                print(f"  [피부] {pkg_label}: 같은 모드의 바탕 피부를 원래 피부로 ({why}, 구역 {sm_code})")
            else:
                skin_code = snapshot_skin(reg, game_dir, natives)   # 지금 보이는 피부를 고정
                if why and "없음" not in why:
                    print(f"  [피부] {pkg_label}: {why} → 지금 설치된 피부로")
        else:
            skin_code = snapshot_skin(reg, game_dir, natives)   # 규칙이 '분리 안 함'(key None)인 외형: 예전 그대로
        skin_names = skin_names_in(natives, skin_code) if skin_code else None
        avp_done = {}
        hair_done = {}
        all_roots = [m["root"] for m in mods]
        item_roots = part_item_roots(mods)
        pfb_shared = shared_pfbs(mods)
        vpx = vanilla_store(game_dir)
        pfb_refs = {}   # (몸, 방어구, 하위, 부위) → 그 자리의 프리팹(모드 것, 없으면 게임 원본)에 적힌 경로들
        meta = {}   # 항목 id → 직접 가리키는 프리팹 사본을 만드는 데 쓰는 정보
        for m in mods:
            # 헌터 외형 여부는 파일 경로로만 판단한다 (아래 PART_RE: ch03/mh03 방어구 경로).
            # NPC 용(ch04 경로)이나 표지·안내용 더미 모드는 해당 파일이 없어 자연히 빠진다.
            if m["kv"].get("dummymod", "").lower() == "true":
                continue
            byp = {}
            cross = []   # 물리 파일 전부: (폴더의 몸, 부위, 종류, 파일, 이름, 폴더 머리글자, 방어구, 하위, 원래 경로, 자리 이름과 같은지)
            pfb_by_slot = {}   # (방어구 번호, 하위 번호, 부위 숫자) → 모드가 들고 온 프리팹 파일
            for f in m["files"]:
                rel = f[len(m["root"]):]
                pm = PFB_RE.search(rel.replace("\\", "/"))
                if pm:
                    sxf = 1 if is_male_dir(rel.replace("\\", "/").rsplit("/", 1)[-1][:4]) else 0
                    key = (sxf, pm.group(2), pm.group(3), pm.group(4))
                    if key not in pfb_by_slot or pm.group(1).lower() == ("male" if sxf else "female"):
                        pfb_by_slot[key] = f
                    continue
                mm = PART_RE.search(rel.replace("\\", "/"))
                if not mm:
                    continue
                kind_dir, aid, gid, p, base = mm.groups()
                vm = re.match(r"^[^.]+\.([a-z0-9]+)\.(\d+)$", base, re.I)  # 예: x.mdf2.45 (백업 .bak 등은 제외)
                if not vm:
                    continue
                ext = vm.group(1).lower()
                if ext not in RES_EXT:
                    continue
                # 게임이 읽는 버전 번호가 아닌 파일은 무시 (예: 재질 파일을 실수로 x.mesh.45 로 넣은 경우)
                if ext in FILE_VER and vm.group(2) != FILE_VER[ext]:
                    continue
                # 같은 부위 폴더에 같은 종류의 파일이 둘 이상이면, 게임이 그 자리에서 읽는 이름(머리글자_번호_하위번호+부위)의 것을 쓴다.
                # (예: 다리 폴더에 허리 이름의 메쉬가 같이 들어 있는 모드 — 설치하면 게임은 다리 이름의 메쉬만 읽는다)
                exact = base.lower().startswith(f"{kind_dir.lower()}_{aid}_{gid}{p}.")
                # 여성 몸 파일과 남성 몸 파일은 서로 다른 외형이다 (한 모드가 둘 다 들고 있어도 따로 센다)
                sx = 1 if is_male_dir(kind_dir) else 0
                # 물리 파일은 폴더가 몸을 정하지 않는다: 반대편 몸의 프리팹이 이 파일을 가리키면 그 몸의 외형에도 쓰인다 (아래에서 판단)
                if ext in DIRECT_PHYS:
                    rl = rel.replace("\\", "/")
                    k0x = rl.lower().find("natives/stm/")
                    if k0x >= 0:
                        cross.append((sx, int(p), ext, f, base, kind_dir.lower(), aid, gid, rl[k0x + len("natives/stm/"):].rpartition(".")[0], exact))
                if sx and not INCLUDE_MALE:
                    continue
                slot_files = byp.setdefault((sx, int(p)), {})
                if ext not in slot_files or exact:
                    slot_files[ext] = (f, base, kind_dir.lower(), aid, gid)
            # 반대편 몸의 프리팹이 가리키는 물리 파일은 그 몸의 외형에도 넣는다.
            #  게임은 남성형 의상의 물리를 남성 몸 폴더(ch02)에, 여성형 의상의 물리를 여성 몸 폴더(ch03)에 한 벌만 두고,
            #  반대편 몸이 그 의상을 입을 때도 거기서 읽는 경우가 있다 (예: 여성 몸의 018_000 몸통 프리팹 → ch02_018_0002.chain2).
            #  그래서 '남성형 여성용' 모드는 물리 옵션을 ch02 경로로 들고 온다. 폴더가 아니라 프리팹에 적힌 경로로 판단한다.
            #  그 몸의 폴더에 같은 종류의 파일이 이미 있으면 그것이 우선이다 (예전 결과를 바꾸지 않음).
            for osx, p_i, ext, f, base, kd, aid, gid, opath, exact in cross:
                tsx = 1 - osx
                if tsx and not INCLUDE_MALE:
                    continue
                tgt = byp.get((tsx, p_i)) or {}
                if ext in tgt and (tgt[ext][2][-1:] == ("2" if tsx else "3") or not exact):
                    continue
                rk = (tsx, aid, gid, p_i)
                if rk not in pfb_refs:
                    pdata = None
                    pfile = pfb_by_slot.get((tsx, aid, gid, str(p_i)))
                    if not pfile:
                        cands = pfb_shared.get((tsx, aid, gid, str(p_i))) or []
                        if cands and len({src.read(cf) for _, cf in cands}) == 1:
                            pfile = cands[0][1]
                    if pfile:
                        pdata = src.read(pfile)
                    elif p_i in PART_DIR:
                        pdata = vpx.get("Male" if tsx else "Female", aid, gid, str(p_i))
                    pfb_refs[rk] = {pp.lower() for _, pp in _pfb_paths(pdata)} if pdata else set()
                if opath.lower() in pfb_refs[rk]:
                    byp.setdefault((tsx, p_i), {})[ext] = (f, base, kd, aid, gid)
            if not byp:
                continue
            mpath = menu_path(m["name"], parent) or [pkg_label]
            item_slug = slug(PurePosixPath(m["root"]).name or m["name"])
            # 40자로 자르면서 같은 소스 안에서 이름이 겹치면 뒤에 짧은 해시를 붙여 구분 (먼저 나온 쪽은 그대로)
            if used_slugs.get(item_slug, m["root"]) != m["root"]:
                import hashlib
                item_slug = item_slug[:33] + "_" + hashlib.md5(m["root"].encode("utf-8")).hexdigest()[:6]
            used_slugs[item_slug] = m["root"]
            # 미리보기
            preview = None
            shot = m["kv"].get("screenshot")
            if shot:
                cand = m["root"] + shot
                match = next((n for n in src.names if n.lower() == cand.lower()), None)
                if match:
                    ext = os.path.splitext(match)[1].lower()
                    pname = f"{slug(pkg_label, 24)}__{item_slug}{ext}"
                    put_file(os.path.join(prev_dir, pname), src.read(match))
                    preview = "/".join(FILES_REL) + f"/previews/{pname}"
            for (sx, p), files in sorted(byp.items()):
                pd = f"{p}m" if sx else str(p)   # 항목 폴더·id 의 부위 자리. 남성 몸 외형은 뒤에 m 을 붙여 여성 것과 겹치지 않게 한다
                kind = classify(m, files)
                if not kind:
                    continue
                res = {}
                src_slot = None
                has_hair = False  # 투구 재질이 머리카락 텍스처(ch01)를 쓰면 머리카락이 포함된 투구
                origs = {}   # 종류 → (원래 경로(버전 숫자 없이), 소스 안의 파일, 버전)
                # 반대편 폴더에서 가져온 물리 파일을 먼저 다룬다: 이 외형의 자리(src_slot)는 자기 몸 폴더의 파일이 정해야 한다
                for ext, (f, base, kind_dir, aid, gid) in sorted(files.items(), key=lambda kv: is_male_dir(kv[1][2]) == bool(sx)):
                    dst_rel = f"Art/Model/Character/{out_rel}/{slug(pkg_label, 24)}/{item_slug}/{pd}/{base}"
                    dst = os.path.join(natives, *dst_rel.split("/"))
                    os.makedirs(os.path.dirname(dst), exist_ok=True)
                    data = src.read(f)
                    relf = f[len(m["root"]):].replace("\\", "/")
                    k0 = relf.lower().find("natives/stm/")
                    if k0 >= 0:
                        opath, _, over = relf[k0 + len("natives/stm/"):].rpartition(".")
                        origs[ext] = (opath, f, over)
                    if ext == "mesh" and ext in origs:
                        # 메쉬는 전용 경로(글자 수가 같은 경로)에 한 벌만 둔다: 프리팹 사본이 이 경로를 직접 가리킨다
                        priv, n_m = private_file(reg, natives, pkg_label, origs[ext][0], data, origs[ext][2])
                        if priv:
                            copied += n_m
                            if os.path.exists(dst):
                                try:
                                    os.remove(dst)   # 예전 자리의 사본
                                except OSError:
                                    pass
                            res[ext] = priv
                            src_slot = (kind_dir, aid, gid)
                            continue
                    if ext == "mdf2" and skin_code:
                        data = redirect_skin(data, skin_code, skin_names)
                    if ext == "mdf2":
                        data, n_tex = privatize_textures(reg, natives, src, m["root"], data, pkg_label, tex_cache, ext=externals, game_dir=game_dir, modid=modid)
                        copied += n_tex
                    if not (os.path.exists(dst) and open(dst, "rb").read() == data):
                        put_file(dst, data)
                        copied += 1
                    res[ext] = dst_rel.rsplit(".", 1)[0]  # 리소스 경로에서는 버전 숫자를 뺌
                    if ext == "mdf2" and p == 3 and "Art/Model/Character/ch01/".encode("utf-16le") in data:
                        has_hair = True
                    src_slot = (kind_dir, aid, gid)
                item = {
                    "id": f"{slug(pkg_label, 24)}/{item_slug}/{pd}",
                    "name": m["name"],
                    "menu": mpath,
                    "part": p,
                    "kind": kind,
                    "files": res,
                    "source": os.path.basename(sp.rstrip("/\\")),
                    "preview": preview,
                }
                if sx:
                    item["sex"] = "m"   # 남성 몸용 (없으면 여성 몸용)
                if p == 3:
                    item["has_hair"] = has_hair
                # 모드가 그 부위의 프리팹을 들고 있으면 사본을 두고 경로를 적어 둔다.
                # (프리팹이 부위의 구성 요소를 정한다. 예: 게임 원본 팔에는 물리 구성 요소가 없는데 모드 프리팹이 붙여 주는 경우.
                #  런타임은 게임이 이 부위를 만들 때 이 사본으로 만들게 한다 → 설치했을 때와 같은 구성 요소가 붙는다)
                if src_slot:
                    pkey = (sx, src_slot[1], src_slot[2], str(p))
                    pf, pf_mods = pfb_by_slot.get(pkey), [m]
                    if not pf and kind == "main":
                        # 이 외형 자신에게는 없지만, 같은 소스에 프리팹만 따로 들고 있는 모드가 있으면 그것 (내용이 한 가지일 때만)
                        cands = pfb_shared.get(pkey) or []
                        if cands and len({src.read(cf) for _, cf in cands}) == 1:
                            pf, pf_mods = cands[0][1], [m, cands[0][0]]
                            item["pfb_shared"] = True
                    meta[item["id"]] = {"m": m, "orig": origs, "kind_dir": src_slot[0], "slot": (src_slot[1], src_slot[2], str(p)),
                                        "pf": pf if kind == "main" else None, "pf_mods": pf_mods, "pf_own": pf if kind != "main" else None}
                    if pf:
                        pdata, pn, pchanged = privatize_pfb(reg, natives, src, pf_mods, pf, pkg_label)
                        pbase = PurePosixPath(pf).name
                        prel = f"Art/Model/Character/{out_rel}/{slug(pkg_label, 24)}/{item_slug}/{pd}/{pbase}"
                        pdst = os.path.join(natives, *prel.split("/"))
                        os.makedirs(os.path.dirname(pdst), exist_ok=True)
                        if not (os.path.exists(pdst) and open(pdst, "rb").read() == pdata):
                            put_file(pdst, pdata)
                            copied += 1
                        copied += pn
                        item["pfb"] = prel.rsplit(".", 1)[0]
                # 모드가 그 방어구 자리의 외형 설정 파일(avp)을 들고 있으면 전용 사본을 두고 경로를 적어 둔다
                # (파츠 표시 규칙·기본색·머리카락 규칙을 이 사본에서 읽음 → Fluffy 설치 여부와 무관)
                if src_slot:
                    a0, g0 = src_slot[1], src_slot[2]
                    an, an_own = find_avp(src, m["root"], a0, g0, game_dir, reg, pkg_label, all_roots, item_roots)
                    if an:
                        if an not in avp_done:
                            import hashlib
                            blob = src.read(an)
                            rel_avp = f"Art/Model/Character/{out_rel}/{slug(pkg_label, 24)}/_avp/{hashlib.md5(blob).hexdigest()[:8]}/{a0}_{g0}_avp.user"
                            dst_avp = os.path.join(natives, *(rel_avp + ".3").split("/"))
                            if not os.path.exists(dst_avp):
                                os.makedirs(os.path.dirname(dst_avp), exist_ok=True)
                                put_file(dst_avp, blob)
                                copied += 1
                            avp_done[an] = rel_avp
                        item["avp"] = avp_done[an]
                        if an_own:
                            item["avp_own"] = True   # 이 항목이 직접 들고 온 설정: 쓰는 동안 같은 세트의 다른 부위에도 적용
                # 투구: 모드가 들고 온 머리카락 보정 목록도 전용 사본으로 둔다 (머리 모양 누름을 씌운 투구 기준으로 맞추는 데 씀)
                if p == 3 and "mesh" in files:
                    hl = find_hair_list(src, m["root"], files["mesh"][0])
                    if hl:
                        if hl not in hair_done:
                            hrel, hn = privatize_hair_list(reg, natives, src, m["root"], hl, pkg_label, out_rel, tex_cache)
                            hair_done[hl] = hrel
                            copied += hn
                        item["hair_adjust"] = hair_done[hl]
                    if src_slot:
                        hp_dir = f"Art/Model/Character/{out_rel}/{slug(pkg_label, 24)}/{item_slug}/{pd}/Hair"
                        n_hp, hn2 = copy_hair_params(natives, src, m["root"], src_slot[1], src_slot[2], hp_dir)
                        if n_hp:
                            item["hair_params"] = hp_dir
                            copied += hn2
                if "mesh" in files and src.size(files["mesh"][0]) < 16384:
                    item["tiny_mesh"] = True   # 몸 숨김용 등 내용이 거의 없는 메쉬 (런타임 준비 판정 예외)
                # 재질이 없는 메쉬 모드: 원래 슬롯의 바닐라 재질을 사용
                if kind in ("main", "addon_mesh") and "mdf2" not in res and src_slot and src_slot[0] in ("ch03", "ch02"):
                    a, g = src_slot[1], src_slot[2]
                    cpre = src_slot[0]   # 게임 원본 파일의 머리글자 (여성 몸 ch03 / 남성 몸 ch02)
                    item["material_fallback"] = f"Art/Model/Character/{cpre}/{a}/{g}/{p}/{cpre}_{a}_{g}{p}.mdf2"
                    # 메쉬 안의 재질 이름이 다른 슬롯 것이면(예: 다른 방어구의 기본 몸을 복사해 온 메쉬) 그 슬롯의 게임 재질을 쓴다
                    #  - 재질 이름이 맞지 않으면 메쉬가 '준비 완료'되지 않는다
                    mf = files.get("mesh")
                    if mf:
                        mm2 = re.search(cpre.encode() + rb"_(\d{3})_(\d{3})(\d)_[A-Za-z0-9_]+", src.read(mf[0]))
                        if mm2:
                            a2, g2, p2 = (x.decode() for x in mm2.groups())
                            if (a2, g2) != (a, g):
                                item["material_fallback"] = f"Art/Model/Character/{cpre}/{a2}/{g2}/{p2}/{cpre}_{a2}_{g2}{p2}.mdf2"
                # 물리·충돌 모양: 모드에 그 파일이 없으면 원래 슬롯의 게임 원본 것을 쓴다.
                #  설치하면 모드가 덮지 않은 파일은 게임 원본이 그대로 쓰이므로, 그와 같게 하기 위함. (재질의 material_fallback 과 같은 원칙)
                #  게임 원본에 그 파일이 있는지는 vanilla_parts.json 으로 확인한다. 목록에 없는 자리는 알 수 없으므로 표시만 해 둔다.
                if kind == "main" and "mesh" in res and src_slot and src_slot[0] in ("ch03", "ch02") and p in (1, 2, 3, 4, 5):
                    a, g = src_slot[1], src_slot[2]
                    cpre = src_slot[0]
                    # 지금 설치된 게임의 pak 에서 직접 확인한다 (게임이 업데이트로 방어구를 더하거나 바꿔도 맞게).
                    # pak 을 읽지 못할 때만 예전에 뽑아 둔 목록(vanilla_parts.json, 여성 몸 기준)을 쓴다.
                    vbase = f"natives/STM/Art/Model/Character/{cpre}/{a}/{g}/{p}/{cpre}_{a}_{g}{p}."
                    vhas = {e: vanilla_store(game_dir).has_file(vbase + e + "." + RES_VER[e]) for e in ("mesh", "chain2", "clsp")}
                    if None in vhas.values():
                        vparts = VANILLA_PARTS.get(f"{a}_{g}/{p}") if cpre == "ch03" else None
                    else:
                        vparts = [e for e in vhas if vhas[e]] if any(vhas.values()) else None
                    if vparts is None:
                        item["vanilla_unknown"] = True
                    else:
                        vf = {ext: f"Art/Model/Character/{cpre}/{a}/{g}/{p}/{cpre}_{a}_{g}{p}.{ext}"
                              for ext in ("chain2", "clsp") if ext not in res and ext in vparts}
                        if vf:
                            item["vanilla_files"] = vf
                # 애드온이 붙는 묶음(같은 부모 그룹)
                # 남성 몸용은 묶음 이름을 따로 둔다: 같은 메뉴 아래의 여성 몸용 외형·애드온과 서로 엮이지 않게
                item["addon_group"] = " › ".join(mpath) + (" [M]" if sx else "")
                catalog["items"].append(item)
                if old_label:
                    old_id = f"{slug(old_label, 24)}/{item_slug}/{pd}"
                    if old_id != item["id"]:
                        aliases[old_id] = item["id"]
        # 이 소스의 외형마다 '외형의 메쉬를 직접 가리키는 프리팹 사본'을 만든다
        vp = vanilla_store(game_dir)
        dstat = DIRECT_STATS.setdefault(pkg_label, {"items": 0, "vars": 0, "skip": 0, "no_base": [], "no_mesh_ref": [], "capped": [], "by_base": {}})
        for k_ in ("items", "vars", "skip"):
            dstat[k_] = 0
        dstat["no_base"], dstat["no_mesh_ref"], dstat["capped"], dstat["by_base"] = [], [], [], {}
        # 붙을 외형이 없는 메쉬 애드온은 그 자체가 고를 외형이다 (이름에 'option' 이 들어갔다는 까닭만으로 애드온이 된 것)
        for it in catalog["items"]:
            if it["kind"] == "addon_mesh" and not any(h["kind"] == "main" and h["part"] == it["part"] and h.get("sex") == it.get("sex")
                                                      and h["addon_group"] in groups_of(it) for h in catalog["items"]):
                it["kind"] = "alone"
        for it in catalog["items"]:
            if it["kind"] == "alone":
                it["kind"] = "main"
        mark_extras(catalog["items"], meta, src.read)
        mark_sets(catalog["items"], meta, mods)

        def proc_mdf2(data):
            if skin_code:
                data = redirect_skin(data, skin_code, skin_names)
            return privatize_textures(reg, natives, src, "", data, pkg_label, tex_cache, ext=externals, game_dir=game_dir, modid=modid)[0]
        copied += build_direct(reg, natives, src, pkg_label, out_rel, catalog["items"], meta, vp, dstat, cache=tex_cache, proc_mdf2=proc_mdf2)
        vp.save()
        copied += build_texture_options(reg, game_dir, natives, src, pkg_label, catalog["items"], meta, mods, parent, tex_cache)
        # 이 소스의 구역에 있는 메쉬·재질·물리 파일 중 이번 변환에서 쓰이지 않은 것(내용이 바뀌어 자리를 옮긴 예전 사본)을 치운다.
        # 치우지 않으면 재질이 바뀔 때마다(예: 몸 피부를 바꿈) 구역이 계속 늘어난다.
        import glob as _glob
        for code in reg.codes_for(pkg_label):
            pre = code.lower() + "/"
            for key in [k for k in reg.tex if k.startswith(pre) and k.rsplit(".", 1)[-1] in GC_EXT and k not in reg.live]:
                for fp in _glob.glob(_glob.escape(os.path.join(natives, *key.split("/"))) + ".*"):
                    try:
                        os.remove(fp)
                    except OSError:
                        pass
                del reg.tex[key]
                dstat["gc"] = dstat.get("gc", 0) + 1
        if vp.error:
            dstat["pak_error"] = vp.error
    return catalog["items"], copied, aliases


def convert(game_dir, sources, out_rel=OUT_REL):
    data_dir = os.path.join(game_dir, *DATA_REL)
    reg = Registry(game_dir)
    catalog = {"version": 1, "parts": PART_NAMES, "items": []}
    copied = 0
    for sp in sources:
        items, n, _ = convert_source(game_dir, sp, out_rel=out_rel, reg=reg)
        reg.save()
        catalog["items"] += items
        copied += n
    os.makedirs(data_dir, exist_ok=True)
    with open(os.path.join(data_dir, "catalog.json"), "w", encoding="utf-8") as f:
        json.dump(catalog, f, ensure_ascii=False, indent=1)
    return catalog, copied


if __name__ == "__main__":
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(1)
    cat, n = convert(sys.argv[1], sys.argv[2:])
    from collections import Counter
    c = Counter((i["part"], i["kind"]) for i in cat["items"])
    print(f"항목 {len(cat['items'])}개, 새로 복사한 파일 {n}개")
    for (p, k), v in sorted(c.items()):
        print(f"  부위 {p}({PART_NAMES.get(p)}) {k}: {v}")


class _Tee:
    """화면에 찍는 내용을 기록 파일에도 남긴다 (창이 닫혀도 결과를 볼 수 있게)"""
    def __init__(self, path, mode):
        self.f = open(path, mode, encoding="utf-8")
        self.o = sys.stdout

    def write(self, s):
        try:
            self.o.write(s)
        except Exception:
            pass
        self.f.write(s)
        self.f.flush()

    def flush(self):
        try:
            self.o.flush()
        except Exception:
            pass


def start_log(title, fresh):
    import time as _t
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "wardrobe_last_run.log")
    tee = _Tee(path, "w" if fresh else "a")
    sys.stdout = tee
    sys.stderr = tee
    print(f"=== {title} === ({_t.strftime('%Y-%m-%d %H:%M:%S')})")


def run_logged(title, fresh, fn):
    """main 을 기록과 함께 실행. 오류가 나면 내용을 남기고 0 이 아닌 값으로 끝낸다."""
    start_log(title, fresh)
    try:
        rc = fn()
    except SystemExit as e:
        rc = e.code
    except BaseException:
        import traceback
        traceback.print_exc()
        rc = 1
    print(f"--- {title} 끝 (결과 {rc or 0}) ---")
    sys.exit(rc or 0)
