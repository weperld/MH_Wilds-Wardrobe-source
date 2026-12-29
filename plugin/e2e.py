import os,subprocess,time,json,shutil,sys
G='/home/claude/wt/e2e 게임/MonsterHunterWilds'; D=G+'/reframework/data/wardrobe'; T=G+'/reframework/wardrobe_tool'
env=dict(os.environ); [env.pop(k,None) for k in ('TMPDIR','TEMP','TMP')]
env.update(WINEPREFIX='/home/claude/wp',WINEDEBUG='-all',LC_ALL='C.UTF-8')
subprocess.run(['pkill','-9','-f','host.exe'],env=env); subprocess.run(['pkill','-9','-f','python.exe'],env=env)
shutil.rmtree('/home/claude/wt/e2e 게임',ignore_errors=True)
shutil.copytree('/home/claude/pkg/_pkgroot',G); shutil.copy('/home/claude/runner/host.exe',G)
os.makedirs(T+'/Mods'); shutil.copy('/mnt/user-data/uploads/mods/Lost Ark Hair - 28-3616-1-0-1766181506/Lost Ark Hair - 28-3616-1-0-1766181506.zip',T+'/Mods/')
for z in ('PIRAGILL LEG-1511-1-0-1746883394','GEMMA (HAWK HEART)-1511-1-5-1755170883'): shutil.copy('/mnt/user-data/uploads/mods/%s/%s.zip'%(z,z),T+'/Mods/')
os.makedirs(D,exist_ok=True)
h=subprocess.Popen(['/usr/lib/wine/wine64','host.exe','170'],cwd=G,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
def st():
    try: return json.load(open(D+'/run_status.json',encoding='utf-8'))
    except Exception: return {}
def run(action,i,t=150):
    json.dump({'action':action,'id':i},open(D+'/run_request.json','w'))
    t0=time.time()
    while time.time()-t0<t:
        s=st()
        if s.get('id')==i and s.get('state') in ('done','failed'): return s,round(time.time()-t0,1)
        time.sleep(0.3)
    return st(),-1
t0=time.time()
while time.time()-t0<40 and st().get('runner')!=1: time.sleep(0.3)
print('시작',st().get('state'))
json.dump({'items':[]},open(D+'/worn.json','w'))
for act,i in (('sync',1),('sync',2),('clean',3),('check',4)):
    s,dt=run(act,i)
    log=open(D+'/run_log.txt',encoding='utf-8',errors='replace').read() if os.path.exists(D+'/run_log.txt') else ''
    print('==',act,'→',s.get('state'),'exit',s.get('exit'),'note',s.get('note'),'|',dt,'초 | 기록',len(log.splitlines()),'줄')
    keys=('Traceback','Error','오류','@@p','새로 추가','변환 실패','미룸','소스 ','직접 만들','피부','치울','옮김','끝 (결과','게임 원본','텍스처','읽기 실패')
    for ln in log.splitlines():
        if any(k in ln for k in keys): print('   ',ln[:170])
    if act=='sync' and i==1:
        r=json.load(open(D+'/run_result.json',encoding='utf-8')); print('   결과:',{k:r[k] for k in ('sources','outfits','skins','added','failed','deferred','unused') if k in r}, '| 알림',len(r.get('notes',[])))
subprocess.run(['pkill','-9','-f','host.exe'],env=env)
print('만들어진 것:',sorted(os.listdir(D)))
n=sum(len(f) for _,_,f in os.walk(G+'/natives')) if os.path.isdir(G+'/natives') else 0
print('natives 파일',n,'| __pycache__',[dp for dp,dn,fn in os.walk(G) if '__pycache__' in dp][:2],'| 도구 폴더',sorted(os.listdir(T)))
