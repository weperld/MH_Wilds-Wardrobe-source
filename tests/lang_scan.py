"""번역 빠짐 찾기: 화면 흉내(ui_mock.py)를 언어 표로 돌려, 표에 없어 한국어로 남은 화면 글을 모은다.
사용: python3 tests/lang_scan.py <en|ja> [wardrobe.lua]   → 빠진 글을 줄마다(JSON 문자열) 출력"""
import os, sys, json, subprocess, tempfile, collections
HERE = os.path.dirname(os.path.abspath(__file__))
code = sys.argv[1] if len(sys.argv) > 1 else "en"
lua = sys.argv[2] if len(sys.argv) > 2 else os.path.join(HERE, "..", "src", "wardrobe.lua")
out = tempfile.mktemp(suffix=".miss")
env = dict(os.environ, LANG_SCAN=os.path.join(HERE, "..", "src", "lang", code + ".json"), LANG_MISS_OUT=out)
r = subprocess.run([sys.executable, os.path.join(HERE, "ui_mock.py"), lua], env=env, capture_output=True, text=True, timeout=900)
if r.returncode != 0:
    print(r.stdout[-2000:], r.stderr[-3000:])
    sys.exit(1)
cnt = collections.Counter()
if os.path.exists(out):
    for ln in open(out, encoding="ascii"):
        ln = ln.strip()
        if ln:
            cnt[bytes.fromhex(ln).decode("utf-8", "replace")] += 1
    os.remove(out)
print("빠짐", len(cnt))
for s in sorted(cnt):
    print(json.dumps(s, ensure_ascii=False))
