import os,subprocess,time,json,shutil,signal,sys
R='/home/claude/runner'; G='/home/claude/wt/게임 폴더 (x86)/Monster Hunter'
D=G+'/reframework/data/wardrobe'; T=G+'/reframework/wardrobe_tool'
env=dict(os.environ); [env.pop(k,None) for k in ('TMPDIR','TEMP','TMP')]
env.update(WINEPREFIX='/home/claude/wp',WINEDEBUG='-all',LC_ALL='C.UTF-8')
def setup():
    shutil.rmtree('/home/claude/wt/게임 폴더 (x86)',ignore_errors=True)
    os.makedirs(G+'/reframework/plugins'); os.makedirs(T+'/python'); os.makedirs(G+'/reframework/data')
    shutil.copy(R+'/host.exe',G); shutil.copy(R+'/wardrobe_runner.dll',G+'/reframework/plugins/')
    shutil.copy(R+'/fakepy.exe',T+'/python/python.exe')
    for s in ('wardrobe_sync.py','wardrobe_clean.py','wardrobe_check.py'): open(T+'/'+s,'w').write('# dummy\n')
def host(secs):
    return subprocess.Popen(['/usr/lib/wine/wine64','host.exe',str(secs)],cwd=G,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
def st():
    for _ in range(40):
        try: return json.load(open(D+'/run_status.json',encoding='utf-8'))
        except Exception: time.sleep(0.05)
    return {}
def req(action,i,raw=None):
    open(D+'/run_request.json','w',encoding='utf-8').write(raw if raw is not None else json.dumps({'action':action,'id':i},indent=4))
def wait(cond,t=20):
    t0=time.time()
    while time.time()-t0<t:
        s=st()
        if cond(s): return s
        time.sleep(0.1)
    return st()
bad=0
def ck(c,m):
    global bad
    print(('ok  ' if c else 'FAIL'),m); bad+=(not c); sys.stdout.flush()
def log(): 
    try: return open(D+'/run_log.txt',encoding='utf-8').read()
    except Exception as e: return 'ERR '+str(e)
def killall():
    subprocess.run(['pkill','-f','python.exe'],env=env); subprocess.run(['pkill','-f','host.exe'],env=env); time.sleep(0.5)
setup()
h=host(40)
s=wait(lambda s: s.get('runner',0)>=1,30)
ck(s.get('state')=='idle' and s.get('runner',0)>=1,'시작: 상태 파일 생김, idle '+json.dumps(s)[:120])
boot0=s.get('boot',0); ck(abs(boot0-time.time())<60,'boot = 플러그인이 뜬 시각')
req('ping',5); s=wait(lambda s: s.get('pong')==5,5); ck(s.get('pong')==5 and not os.path.exists(D+'/run_request.json'),'ping → pong 5, 요청 파일 지워짐')
req('sync',10); s=wait(lambda s: s.get('state')=='running' and s.get('id')==10,5)
ck(s.get('state')=='running' and s.get('pid',0)>0 and s.get('ctime') not in (None,'0'),'동기화 요청 → running '+json.dumps(s)[:160])
time.sleep(1.2); l1=log(); ck('line 0' in l1 and 'line 5' not in l1,'진행 중에 기록이 줄 단위로 쌓임 (%d줄)'%l1.count('\n'))
req('sync',11); time.sleep(0.8); s=st(); ck(s.get('id')==10 and s.get('state')=='running' and not os.path.exists(D+'/run_request.json'),'진행 중 새 요청은 무시')
req('ping',6); s=wait(lambda s: s.get('pong')==6,5); ck(s.get('pong')==6 and s.get('state')=='running','진행 중에도 ping 응답')
s=wait(lambda s: s.get('state') in ('done','failed'),15); ck(s.get('state')=='done' and s.get('exit')==0 and s.get('end',0)>=s.get('start',1),'끝남 → done, exit 0')
ck(s.get('boot')==boot0,'boot 는 같은 실행 동안 바뀌지 않음')
l=log(); print('   기록:',[x for x in l.splitlines() if x.startswith('arg') or 'stdin' in x or 'stderr' in x])
args=[x.split('=',1)[1] for x in l.splitlines() if x.startswith('arg')]
ck(len(args)==7 and args[1:4]==['-X','utf8','-u'] and args[4].endswith('wardrobe_tool\\wardrobe_sync.py') and args[5].endswith('게임 폴더 (x86)\\Monster Hunter') and args[6]=='--from-game','인자: -X utf8 -u, 스크립트, 게임 폴더(한글·공백·괄호), --from-game')
ck('line 5 한글' in l and 'stderr line' in l and 'stdin_type=2' in l,'한글 출력·오류 출력이 기록에 들어감, 입력은 비어 있는 장치')
req('check',12); s=wait(lambda s: s.get('id')==12 and s.get('state') in ('done','failed'),10); ck(s.get('state')=='failed' and s.get('exit')==7 and s.get('note')=='exit_nonzero','실패 코드로 끝난 도구 → failed, exit 7')
req('format_c',13); time.sleep(0.8); s=st(); ck(s.get('id')==12 and not os.path.exists(D+'/run_request.json'),'표에 없는 요청은 무시하고 지움')
req(None,0,raw='{"action": "sync", "id": 14, "x": "\\" & calc.exe"}'); s=wait(lambda s: s.get('id')==14 and s.get('state')=='done',12); la=[x for x in log().splitlines() if x.startswith('arg')]
ck(s.get('state')=='done' and len(la)==7 and not any('calc' in x for x in la),'요청 파일의 다른 내용은 명령에 들어가지 않음')
req(None,0,raw='{"acti'); time.sleep(1.0); e1=os.path.exists(D+'/run_request.json'); time.sleep(2.3); e2=os.path.exists(D+'/run_request.json'); ck(e1 and not e2,'반쯤 쓰인 요청: 2초 기다렸다가 버림')
os.rename(T+'/python/python.exe',T+'/python/python.off'); req('sync',15); s=wait(lambda s: s.get('id')==15 and s.get('state')=='failed',5); ck(s.get('note')=='no_python','Python 이 없으면 failed/no_python')
os.rename(T+'/python/python.off',T+'/python/python.exe')
os.rename(T+'/wardrobe_sync.py',T+'/x.py'); req('sync',16); s=wait(lambda s: s.get('id')==16 and s.get('state')=='failed',5); ck(s.get('note')=='no_script','스크립트가 없으면 failed/no_script'); os.rename(T+'/x.py',T+'/wardrobe_sync.py')
# 게임을 끄고 다시 켬: 도구는 계속 돌고, 다시 켠 플러그인이 이어서 지켜봄
req('clean',20); s=wait(lambda s: s.get('id')==20 and s.get('state')=='running',5); pid=s.get('pid')
h.kill(); subprocess.run(['pkill','-f','host.exe'],env=env); time.sleep(1.5)
alive=subprocess.run(['pgrep','-f','python.exe'],capture_output=True,env=env).stdout.strip()!=b''
ck(alive,'게임(시험용)을 꺼도 도구는 계속 돎')
time.sleep(1.2); h=host(40); time.sleep(3); s=st(); ck(s.get('state')=='running' and s.get('pid')==pid and s.get('id')==20,'다시 켠 뒤: 같은 프로그램을 이어서 지켜봄 '+json.dumps(s)[:110])
s=wait(lambda s: s.get('state')=='done' and s.get('id')==20,25); ck(s.get('state')=='done' and s.get('exit')==0,'이어서 지켜본 도구가 끝남 → done')
ck(s.get('boot',0)>boot0,'다시 켜면 boot 가 새 값')
la=[x.split('=',1)[1] for x in log().splitlines() if x.startswith('arg')]; ck(la[4].endswith('wardrobe_clean.py') and la[6:]==['--apply','--from-game'],'정리 인자: --apply --from-game')
# 게임도 도구도 죽음: 다시 켜면 '끊김'
req('clean',21); s=wait(lambda s: s.get('id')==21 and s.get('state')=='running',5)
subprocess.run(['pkill','-9','-f','host.exe'],env=env); time.sleep(0.3); killall(); h=host(12); time.sleep(3); s=st(); ck(s.get('state')=='failed' and s.get('note')=='interrupted','도구까지 죽은 뒤 다시 켬 → failed/interrupted (잠금이 남지 않음) '+json.dumps(s)[:200])
req('open_mods',30); time.sleep(1.5); ck(os.path.isdir(T+'/Mods'),'Mods 폴더 열기: 폴더가 없으면 만듦')
a1=st().get('alive',0); time.sleep(6); a2=st().get('alive',0); ck(a2>a1,'살아 있음 시각이 5초마다 갱신')
killall()
print('문제',bad)
