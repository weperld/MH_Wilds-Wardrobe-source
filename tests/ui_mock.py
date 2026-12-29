import io,os,lupa,sys
# 시험할 wardrobe.lua: 첫 인자 또는 저장소의 src/wardrobe.lua
LUA_PATH=sys.argv[1] if len(sys.argv)>1 else os.path.join(os.path.dirname(os.path.abspath(__file__)),'..','src','wardrobe.lua')
s=io.open(LUA_PATH,encoding='utf-8').read()
a=s.index('CH.ui = { tab = "look", part = 3 }'); b=s.index('re.on_draw_ui(function()',a)
code=s[a:b]
ka=s.index('-- ===== 피부 = 바탕 하나 + 색 옵션 + 광택 옵션'); kb=s.index('-- 실패 상태로 멈춘 리소스를 버리고 새로 만든다')
skin_core=s[ka:kb]+'\n'+s[s.index('-- 항목이 바꾸는 방어구 자리'):s.index('local function own_avp_of(p)')]
# 언어 (CH.Lw 등) + 이 파일만의 imgui 대리(흉내에서는 전역 imgui 를 대리로 바꾸고, 원래 것은 IMGUI_RAW)
_la=s.index('---------------------------------------------------------------- 언어 (2026-12-19)'); _lb=s.index('local imgui = (function()')
_lc=s.index('end)()\n',_lb)+len('end)()\n')
LANG_CHUNK=s[_la:_lb]+'\nIMGUI_RAW = imgui\nimgui = '+s[_lb+len('local imgui = '):_lc].replace('_G.imgui','IMGUI_RAW')
if os.environ.get('LANG_SCAN'):
    # 번역 빠짐 찾기 (tests/lang_scan.py): 언어 표로 바꾸고, 표에 없어 한국어로 남은 화면 글을 LANG_MISS_OUT 파일에 적는다
    import json as _json
    def _luastr(x):
        return '"' + ''.join(c if (c not in '"\\' and ord(c) >= 32) else '\\%d' % ord(c) if ord(c) < 128 else c for c in x) + '"'
    _tab=_json.load(open(os.environ['LANG_SCAN'],encoding='utf-8'))['strings']
    LANG_CHUNK+='\nCH_LANG_STRINGS = {' + ','.join('[%s]=%s' % (_luastr(k), _luastr(v)) for k, v in _tab.items()) + '}\n'
    LANG_CHUNK+='do local jl = json.load_file; json.load_file = function() return { strings = CH_LANG_STRINGS } end; CH.lang_set("en"); json.load_file = jl end\n'
    LANG_CHUNK+='do local IOR, OUT = io, %s; CH.lang.miss = setmetatable({}, { __newindex = function(t, k, v) local f = IOR.open(OUT, "a"); if f then f:write((k:gsub(".", function(c) return string.format("%%02x", c:byte()) end)) .. "\\n"); f:close() end end }) end\n' % _luastr(os.environ['LANG_MISS_OUT'])
skin_core=LANG_CHUNK+'\n'+skin_core
pl=''
harness=r'''
DLM = {
  add_rect = function(self, a, b, c, r, f, t) assert(a.x and b.x and type(c) == "number") end,
  add_rect_filled = function(self, a, b, c, r, f) assert(a.x and b.x and type(c) == "number") end,
  add_text = function(self, p, c, t) assert(p.x and type(c) == "number" and type(t) == "string") end,
  add_line = function(self, a, b, c, t) assert(a.x and b.x and type(c) == "number") end,
  add_triangle_filled = function(self, a, b, d, c) assert(a.x and type(c) == "number") end,
  push_clip_rect_fullscreen = function(self) end, pop_clip_rect = function(self) end,
}
LOG = {}
CH = { T = function(m) LOG[#LOG+1] = m end, pv = { on = true }, pv_rect = function() end, pv_hover = function() end, dev = {}, rt = { id = "c1" },
       hair_force = function() return false, true end, direct_pick = function(it) return it.id == 'e/3' and 'bad.pfb' or nil end, missing = { ['bad.pfb'] = true }, deep = function(t) return t end, take = function() end, pair = {} }
HA = { avp_on = true }
Vector2f = { new = function(x, y) return { x = x, y = y } end }
Vector3f = { new = function(x, y, z) return { x = x, y = y, z = z } end }
FILES = FILES or {}; DUMPED = {}
json = { dump_file = function(p, v) DUMPED[p] = v end, load_file = function(p) return FILES[p] end }
D = { child = 0, tree = 0, id = 0, color = 0, cols = 1, font = 0, dis = 0, sv = 0, fs = 0, shrunk = 0 }
local function miss(name) return function() error("imgui." .. name .. " 없음") end end
imgui = setmetatable({
  button = function(l, sz) assert(type(l) == "string"); local c = CLICK ~= nil and l:find(CLICK, 1, true) ~= nil; if c then CLICKED = l end; return c end,
  checkbox = function(l, v) assert(type(l) == 'string'); if CLICK ~= nil and l:find(CLICK, 1, true) then return true, not v end return false, v end,
  combo = function(l, i, t) assert(type(t) == "table" and t[i] ~= nil, "combo 값 없음 " .. tostring(l)); COMBOV = COMBOV or {}; COMBOV[l] = t; local to = COMBO and COMBO[l]; if to then assert(t[to] ~= nil, "combo 고른 값 없음"); return true, to end; return false, i end,
  text = function(t) assert(type(t) == "string") end,
  text_colored = function(t, c) assert(type(t) == "string" and type(c) == "number", "text_colored 인자") end,
  same_line = function() end, separator = function() end, spacing = function() end,
  is_item_hovered = function() return HOVER == true end, set_tooltip = function(t) assert(type(t) == "string") end,
  open_popup = function() end, begin_popup = function() return POPUP == true end, end_popup = function() end,
  begin_menu = function(l) assert(type(l) == 'string'); return POPUP == true end, end_menu = function() end, menu_item = function(l) local c = type(l) == 'string' and CLICK ~= nil and l:find(CLICK, 1, true) ~= nil; if c then CLICKED = l end; return c end,
  input_text = function(l, v) if INPUT then return true, INPUT end return false, v end, slider_float = function(l, v) return false, v end, slider_int = function(l, v) assert(math.type(v) == "integer", "slider_int 값") return false, v end,
  color_picker3 = function(l, v) return false, v end, color_edit3 = function(l, v) return false, v end,
  tree_node = function() D.tree = D.tree + 1; return true end, tree_pop = function() D.tree = D.tree - 1 end,
  push_style_color = function(i, c) if LACK.color then error("없음") end D.color = D.color + 1 end,
  pop_style_color = function(n) D.color = D.color - n end,
  push_id = function() D.id = D.id + 1 end, pop_id = function() D.id = D.id - 1 end,
  begin_child_window = function(a, b, c, d) if LACK.child then error("없음") end assert(type(a) == "string"); D.child = D.child + 1; return true end,
  end_child_window = function() D.child = D.child - 1 end,
  get_window_size = function() return { x = NARROW and 420 or 940, y = 600 } end,
  get_window_draw_list = function() if LACK.drawline then error("없음") end return DLM end,
  get_cursor_pos = function() if LACK.cursor then error("없음") end return { x = 8, y = 120 } end,
  set_cursor_pos = function(v) if LACK.cursor then error("없음") end assert(v and v.x) end,
  calc_text_size = function(t) if LACK.calc then error("없음") end return { x = #t * 7, y = 16 } end,
  columns = function(n) if LACK.cols then error("없음") end D.cols = n end, next_column = function() end,
  set_next_item_width = function() if LACK.width then error("없음") end end,
  get_mouse = function() return { x = 0, y = 0 } end,
  push_font_size = function(n) if LACK.fontsize then error('없음') end assert(type(n) == 'number' and n >= 8); D.fs = D.fs + 1; D.shrunk = D.shrunk + 1 end, pop_font_size = function() D.fs = D.fs - 1 end,
  get_window_pos = function() return { x = 100, y = 100 } end,
  draw_list_path_clear = function() if LACK.drawline then error('없음') end D.path = 0 end, draw_list_path_line_to = function(v) assert(v and v.x and v.y); D.path = (D.path or 0) + 1 end, draw_list_path_stroke = function(c, closed, th) assert(type(c) == 'number' and D.path == 2, '선 점 수') end,
  push_style_var = function(i, v) if LACK.stylevar then error('없음') end assert(type(i) == 'number' and v and v.x); D.sv = D.sv + 1 end, pop_style_var = function(n) D.sv = D.sv - n end,
  begin_disabled = function(v) if LACK.disable then error('없음') end D.dis = D.dis + 1 end, end_disabled = function() D.dis = D.dis - 1 end,
}, { __index = function(t, k) return nil end })
PART_ORDER = { 3, 2, 1, 5, 4 }
PART_NAMES = { [1] = "팔", [2] = "몸통", [3] = "머리", [4] = "다리", [5] = "허리", [6] = "기본 몸" }
KIND_LABEL = { addon_mesh = "메쉬 교체", addon_material = "재질", addon_physics = "물리" }
local it3 = { id = "e/3", name = "Echidna - 1 - Armor", kind = "main", part = 3, menu = { "Lost Ark", "Echidna Set" }, source = "Echidna", origin = "vortex", version = "1.01", modid = "3516", files = { mesh = "W0C/Model/Character/ch03/002/100/3/ch03_002_1003.mesh", mdf2 = "y" }, addon_group = "g", hide_materials = { "a" } }
local it2 = { id = "h/2", name = "Body-01 아주 긴 이름의 외형 입니다 정말로 깁니다", menu = { "Hawkheart" }, source = "H", files = { mesh = "y" } }
items_by_id = { ["e/3"] = it3, ["h/2"] = it2 }
settings = { enabled = true, sel = { ["3"] = "e/3", ["2"] = "h/2", ["1"] = FIX and "gone_mod/gone_item/1" or nil, ["5"] = FIX and "gone2/x/5" or nil }, sel_names = { ["gone2/x/5"] = "적어 둔 이름  ·  모드" }, addons = { o1 = true }, item_skin = ISKIN, skin_tone = { on = false }, presets = PRESETS, chars = { c1 = { name = "캐릭", slot = 0 }, c2 = { name = "둘", slot = 1 } }, hair = {}, ui_font = FONT }
addons_by_key = { ["g#3"] = { { opt = "o1", name = "Hair", kind = "addon_mesh" }, { opt = "o2", name = "Hair2", kind = "addon_mesh" }, { opt = "o3", name = "Solo", kind = "addon_material" },
  { opt = "o4", id = "o4/3", name = "Other slot physics", kind = "addon_physics", part = 3, addon_group = "g", files = { chain2 = "Art/Model/Character/ch03/002/101/3/ch03_002_1013.chain2" } } } }
opt_info = { o1 = { parts = { 3 }, group = { "G" } }, o2 = { parts = { 3, 5 }, group = { "G" } }, o3 = { parts = { 3 } }, o4 = { parts = { 3 } } }
local S1 = { label = "Mangie's Mods › Akuma", short = "Akuma", source = "M", parts = { [3] = it3, [2] = it2 } }
local S2 = { label = "Ver.R Hope F-F Armor", source = "V", parts = { [2] = it2 } }
local S3 = { label = "Lost Ark In Wilds › Echidna Set", short = "Echidna Set", source = "E", parts = { [3] = it3 } }
tree_by_part = { [3] = { order = { "Lost Ark In Wilds", "Scarves" }, children = {
  ["Lost Ark In Wilds"] = { order = { "Echidna Set" }, children = { ["Echidna Set"] = { order = {}, children = {}, items = { it3 } } }, items = {} },
  ["Scarves"] = { order = {}, children = {}, items = { it3 } } }, items = {} } }
search = {}
last_status = { player = true, female = true, matnames = { [3] = { "a", "b" } }, char = { id = "c1" }, parts = { [3] = { applied = "e/3", name = "x", mesh = "Resource[Art/Model/Character/a.mesh]" }, [2] = { waiting = true, name = "y" }, [1] = { gave_up = true, name = "z" } }, face = { { name = "f1", mesh = "m", enabled = true } }, meshobjs = { { name = "m1", mesh = "m", enabled = true } }, names = { "n1" }, err = ERR }
skin_lib = { { code = "S02", label = "CMI › a.pak", current = true, installed = true, files = { "f_body_base_ALBD.tex", "f_body_base_NRRO.tex" }, name = "[Main File] Default 100% albedo map", group = "Character Map Improvement", preview = "x/skin_S02.jpg", kind = "base" },
  { code = "S03", label = "Mangie › Main", installed = true, files = { "f_body_base_ALBD.tex", "f_body_base_NRRO.tex", "f_body_blend_NRM.tex" } },
  { code = "S09", label = "Mangie's Mods › Tanline", files = { "f_body_base_ALBD.tex" } }, { code = "S0A", label = "Custom Addons › nipple darker", files = { "f_body_base_ALBD.tex" }, group = "Custom Addons", name = "-1- nipple darker" },
  { code = "S06", label = "Mangie's Mods › Gloss Oily", files = { "f_body_base_NRRO.tex" }, kind = "gloss" } }
skin_by_code = {}
for _, sk in ipairs(skin_lib) do skin_by_code[sk.code] = sk end
CH.addon_lib = NOADDON and {} or {
  { id = "A1", code = "S0D", group = "Custom Addons", name = "-2- pubic hair -on-", files = { "/Model/Character/ch03/VerRBodyPubicHair/VerR_Pubic_Hair_ATOS.tex" }, mods = 12, base = "Ver.R Basic Textures (must install)", preview = "x/skin_S0D.jpg" },
  { id = "A2", code = "S0E", group = "Custom Addons", name = "-2- pubic hair white", files = { "/Model/Character/ch03/VerRBodyPubicHair/VerR_Pubic_Hair_ALBA.tex" }, mods = 12, base = "Ver.R Basic Textures (must install)" },
  { id = "E1", code = "S0I", group = "Custom Addons", name = "-4- elf ear color0", files = { "/Model/Character/ch03/VerRElfEar/VerR_SkinMap01_skin_ALB.tex" }, set = 1, mods = 7 },
  { id = "E2", code = "S0J", group = "Custom Addons", name = "-4- elf ear color1", files = { "/Model/Character/ch03/VerRElfEar/VerR_SkinMap01_skin_ALB.tex" }, set = 1, mods = 7 },
  { id = "K1", code = "S0X", group = "다른 모드", name = "가나다 옵션 1", files = { "/x/a.tex" }, set = 2 }, { id = "K2", code = "S0Y", group = "다른 모드", name = "가나라 옵션 2", files = { "/x/a.tex" }, set = 2 } }
CH.addon_by_id = {}
for _, a in ipairs(CH.addon_lib) do CH.addon_by_id[a.id] = a end
catalog_msg = "외형 1115개 로드"
visual_rules = { 1, 2 }
originals = {}
autotest = AUTOT
res_fail = {}
face_hide = {}
set_tree = { children = { ["Mangie's Mods"] = { children = {}, order = {}, sets = { S1 } }, ["Lost Ark In Wilds"] = { children = {}, order = {}, sets = { S3 } } }, order = { "Mangie's Mods", "Lost Ark In Wilds" }, sets = { S2 } }
outfit_sets = { S1, S2, S3 }
function apply_set(st) APPLIED = st.label end
function save_settings() end
function load_skins() end
function load_catalog() end
function restore_all() end
function release_all_resources() end
function item_tooltip(it) end
function draw_tree() end
function draw_flat() end
function select_item() end
function set_addon() end
function mat_hidden(it, nm) return false end
function item_uses_skin(it) return it.id == "h/2" and "S02" or nil end
function auto_skin_label(z) return "자동" end
function tone_mul() return nil end
function preload() end
function at_start() end
function at_finish() end
'''
bad=[]; n=0
ISKINS=['{ ["*"] = "S02", ["!"] = true }', '{}', '{ ["*"] = { b = "S03", a = { A1 = true, E2 = true, GONE = true } }, ["h/2"] = { a = { A2 = true } } }', '{ ["*"] = { a = { K1 = true } }, ["h/2"] = { b = "S02", a = { A1 = true, A2 = true, E1 = true } }, ["!"] = true }', '{ ["*"] = { b = "S03", c = "S09", g = "S06" }, ["h/2"] = { b = "S02", c = "S0A" } }', '{ ["h/2"] = "S06", ["*"] = { g = "S06" } }', '{ ["*"] = { b = "SZZ" }, ["h/2"] = { b = "S03" }, ["!"] = true }']
CLICKS={'manage':[None,'mgsync','mgclean','mgwipe','mgmods'],'preset':[None,'prload','prover','prdel','presave','##prl2','##prl1'],'help':[None,'hpl2','hpl3','hpl4','hpl5','hpl6','hpl7','hpl8','hpl9'],'debug':[None,'dbgdetail','dbreport','dbrepdir'],'dev':[None,'devface','devhunter'],'skin':[None,'##taA1','##taA2','##tas1','##tas2','##tasmE1','##tasmE2','##tasmK2','##tas01','##tas02','##skp2','##sktone','##skdef','##sk0b','##skb1','##skb2','##skc1','##sk0c','##skg1','##sk0g','##tone','skinfix'],'look':[None,'dskin'],'set':[None,'uifont']}
lacks=[{}, {'color':1}, {'child':1}, {'cursor':1}, {'calc':1}, {'cols':1,'width':1}, {'disable':1}, {'stylevar':1}, {'fontsize':1}, {'drawline':1}, {'drawline':1,'cursor':1}, {'color':1,'child':1,'cursor':1,'calc':1,'cols':1,'width':1,'disable':1,'stylevar':1}]
for lack in lacks:
  for fix in ('true','nil'):
    for font in ('nil','18'):
      L=lupa.LuaRuntime(unpack_returned_tuples=True)
      L.execute('LACK = {%s}; FIX=%s; FONT=%s; NARROW=%s'%(','.join(k+'=true' for k in lack),fix,font,'true' if font=='18' else 'false'))
      L.execute('PRESETS = %s; ERR = %s; AUTOT = %s' % (('{ p1 = { sel = { ["3"] = "e/3", ["2"] = "h/2", ["1"] = "gone/1" }, addons = { o1 = true }, skin_tone = { on = true } }, ["빈 것"] = { sel = {}, addons = {} } }','nil','nil') if fix=='true' else ('{}','"깨짐"','{ done = 1, t0 = 0, passes = { 1, 2 }, ok = 1, problems = {}, current = { set = "s", k = 1 } }')))
      L.execute('ISKIN = ' + (ISKINS[len(sorted(lack)) % len(ISKINS)] if fix=='true' else ISKINS[(len(sorted(lack))+1) % len(ISKINS)]))
      L.execute('FILES = {}; NOADDON = %s' % ('true' if (len(lack)==1 and fix=='nil') else 'false'))
      L.execute(harness)
      L.execute(skin_core); L.execute(pl)
      L.execute(code+'\nDRAW = draw_window')
      for tab in ('look','skin','preset','manage','set','help','debug','dev'):
        for part in (3,2,1):
          for hover in ('false','true'):
            for click in (CLICKS.get(tab,[None]) if part==3 else [None]):
              n+=1
              L.execute('CH.ui.tab=%r; CH.ui.part=%d; HOVER=%s; POPUP=%s; CLICK=%s; INPUT=%s'%(tab,part,hover,hover,'nil' if click is None else repr(click),('"ak"' if (tab=='look' and part==2 and hover=='true') else 'nil')))
              for rpt in (1,2):
                r=L.eval('(function() local k = CH.ui_font_push(); local ok, e = pcall(DRAW); CH.ui_font_pop(k); return ok and "" or tostring(e) end)()')
                d=L.eval('D.child .. "/" .. D.tree .. "/" .. D.id .. "/" .. D.color .. "/" .. D.cols .. "/" .. D.dis .. "/" .. D.sv .. "/" .. D.fs')
                if r or d!='0/0/0/0/1/0/0/0': bad.append((sorted(lack),fix,font,tab,part,hover,click,r[:200],d))
              L.execute('CLICK=nil')
      for l in L.globals().LOG.values():
        if '오류' in l: bad.append(('기록',sorted(lack),l[:200]))

# ---- 관리 탭·잠금: 플러그인 상태와 결과를 바꿔 가며 그려 본다 ----
RES_SYNC='{ action = "sync", unix = os.time() - 60, sources = { total = 77, mods = 52, by_origin = { vortex = 74, ["local"] = 2, folder = 1 } }, outfits = 1120, skins = 12, added = { { label = "Ver.R Black Kimono", n = 5 } }, updated = { { label = "Echidna", n = 9 } }, reconverted = { { label = "R1", n = 1 }, { label = "R2", n = 1 }, { label = "R3", n = 1 }, { label = "R4 아주 길게 길게 길게 길게 길게 길게 길게 길게 길게 길게 길게 길게", n = 1 } }, removed = { "Gone Mod" }, deferred = { "Worn Mod" }, failed = { "Broken" }, notes = { { k = "warn", t = "주의 글" }, { k = "info", t = "참고 글 아주 길게 길게 길게 길게 길게 길게 길게 길게 길게 길게 길게 길게 길게" } }, report = { action = "report", unix = os.time() - 30, file = "wardrobe_report_2026-12-19_051048.zip", bytes = 884229 }, unused = { n = 34, bytes = 1288490188, groups = { { state = "지금 없는 모드", place = "옷장 폴더/kimono-1", n = 30, bytes = 1200000000, names = { "a.mesh", "b.mdf2" } }, { state = "", place = "미리보기 그림", n = 1, bytes = 7, names = { "k.jpg" } }, { n = 1 } } } }'
RES_CLEAN='{ action = "sync", unix = os.time() - 600, added = {}, updated = {}, removed = {}, deferred = {}, notes = {}, unused = { n = 0, bytes = 0 }, last = { action = "clean", unix = os.time() - 5, moved = 3, busy = 1, purged = { n = 2, bytes = 5000000 }, notes = { { k = "warn", t = "치우지 못한 파일 1개" } } } }'
RES_REMOVE='{ last = { action = "remove", unix = os.time() - 5, removed_files = 65, busy = 0, notes = {} }, unused = { n = 0, bytes = 0 } }'
def stt(state, action='sync', note='', alive='os.time()', id=10, boot='os.time() - 30'):
    return '{ runner = 1, state = "%s", action = "%s", id = %d, pong = 0, note = "%s", start = os.time() - 20, ["end"] = os.time() - 1, exit = 0, pid = 5, ctime = "1", alive = %s, boot = %s }' % (state, action, id, note, alive, boot)
SCEN=[('없음','nil','nil'),('평소·결과 없음',stt('idle','',id=0),'nil'),('평소·동기화 결과',stt('done'),RES_SYNC),('진행 중',stt('running'),RES_SYNC),('정리 중',stt('running','clean'),RES_SYNC),
      ('정리 결과',stt('done','clean'),RES_CLEAN),('모두 지움',stt('done','remove'),RES_REMOVE),('실패',stt('failed','sync','no_python'),'nil'),('끊김',stt('failed','clean','interrupted'),RES_SYNC),
      ('오래된 상태 파일',stt('running',alive='os.time() - 500'),RES_SYNC),
      ('게임 업데이트됨','(function() local t = '+stt('idle','',id=0)+' t.game = "new" return t end)()',RES_SYNC),('파일 형식 바뀜',stt('idle','',id=0),RES_SYNC),
      ('게임 밖 작업 중',stt('idle','',id=0),RES_SYNC),('바로 가기 만듦',stt('idle','',id=0),RES_SYNC),('바로 가기 실패',stt('idle','',id=0),RES_SYNC)]
n2=0; reqs={}
for lack in ({}, {'cursor':1}, {'drawline':1}, {'disable':1,'color':1}, {'child':1,'calc':1}):
  for name,st,res in SCEN:
    L=lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('LACK = {%s}; FIX=nil; FONT=nil; NARROW=false; PRESETS = { p1 = { sel = { ["3"] = "e/3" }, addons = {} } }; ERR = nil; AUTOT = nil; ISKIN = {}' % ','.join(k+'=true' for k in lack))
    L.execute('FILES = { ["wardrobe/run_status.json"] = %s, ["wardrobe/run_result.json"] = %s }' % (st,res))
    L.execute(harness); L.execute(skin_core); L.execute(code+'\nDRAW = draw_window')
    L.execute('io = { open = function(p) if FILES[p] ~= nil then return { close = function() end } end if p ~= "wardrobe/run_log.txt" then return nil end local d = "첫 줄\\n@@p 3 10 어떤 모드 이름\\n  [텍스처] 한 줄\\n--- 끝 ---\\n" return { seek = function(self, w) return #d end, read = function() return d end, close = function() end } end }')
    if name=='게임 업데이트됨': L.execute('CH.cat_game = "old"')
    if name=='파일 형식 바뀜': L.execute('CH.cat_newer = true')
    if name=='게임 밖 작업 중': L.execute('FILES["wardrobe/ext_run.json"] = { alive = os.time(), pid = 1 }')
    if name.startswith('바로 가기'): L.execute('CH.run.sc = { id = 5, t = os.clock() }; FILES["wardrobe/run_status.json"].sc_id = 5; FILES["wardrobe/run_status.json"].sc_ok = %d' % (1 if '만듦' in name else 0))
    for tab in ('manage','look','skin','preset','set','debug'):
      for click in ([None,'mgsync','mgclean','mgwipe','mgmods','lockgo','mgrc','gatego','mgsc'] if tab in ('manage','look') else ([None,'dbreport','dbrepdir'] if tab=='debug' else [None])):
        for hover in ('false','true'):
          n2+=1
          L.execute('CH.ui.tab=%r; CH.ui.part=3; HOVER=%s; POPUP=false; CLICK=%s; DUMPED = {}'%(tab,hover,'nil' if click is None else repr(click)))
          for rpt in (1,2,3):
            r=L.eval('(function() local ok0, e0 = pcall(CH.run_tick); local k = CH.ui_font_push(); local ok, e = pcall(DRAW); CH.ui_font_pop(k); return (ok0 and "" or ("tick: " .. tostring(e0))) .. (ok and "" or tostring(e)) end)()')
            d=L.eval('D.child .. "/" .. D.tree .. "/" .. D.id .. "/" .. D.color .. "/" .. D.cols .. "/" .. D.dis .. "/" .. D.sv .. "/" .. D.fs')
            if r or d!='0/0/0/0/1/0/0/0': bad.append((name,sorted(lack),tab,click,hover,r[:240],d))
          rq=L.eval('DUMPED["wardrobe/run_request.json"] and DUMPED["wardrobe/run_request.json"].action or ""')
          if rq: reqs.setdefault((name,click),set()).add(rq)
          L.execute('CLICK=nil; CH.run.sent=nil; CH.ui.mg_wipe=nil')
    for l in L.globals().LOG.values():
      if '오류' in l: bad.append(('기록',name,l[:200]))
print('관리 흉내 실행',n2)
for k in sorted(reqs, key=str): print('   요청:',k,sorted(reqs[k]))
print('흉내 실행',n,'| 문제',len(bad))
for x in bad[:10]: print('  ',x)

# ---- 게임이 업데이트된 뒤: 다시 동기화할 때까지 외형을 씌우지 않음 (CH.run.hold) ----
def gate_case(cat, game, newer='false', alive='os.time()', deferred='{}'):
    L=lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('LACK = {}; FIX=nil; FONT=nil; NARROW=false; PRESETS = {}; ERR = nil; AUTOT = nil; ISKIN = {}')
    L.execute('FILES = { ["wardrobe/run_status.json"] = (function() local t = %s t.game = %s return t end)(), ["wardrobe/run_result.json"] = { action = "sync", unix = 1, deferred = %s } }' % (stt('done',alive=alive),game,deferred))
    L.execute(harness); L.execute(skin_core)
    L.execute('io = { open = function(p) if FILES[p] ~= nil then return { close = function() end } end return nil end }')
    L.execute(code+'\nDRAW = draw_window')
    L.execute('CH.cat_game = %s; CH.cat_newer = %s; CLOCK0 = os.clock; TT = 100; os.clock = function() return TT end; CH.run.hold_t = 100; load_catalog = function() end; load_skins = function() end' % (cat,newer))
    first=L.eval('CH.run.hold')
    for i in range(4): L.execute('TT = TT + 0.3; CH.run_tick()')
    return L, first, L.eval('CH.run.hold')
gl=[]
def G(n,c): gl.append((n,bool(c)))
L,f,h=gate_case('"a-1"','"a-1"'); G('같은 게임: 바로 풀림', f=='boot' and h is None)
L,f,h=gate_case('"a-1"','"b-1"'); G('업데이트됨: 막음', h=='game')
L.execute('CH.run_request("sync"); local id = CH.run.sent.id; FILES["wardrobe/run_status.json"] = { runner = 1, state = "running", action = "sync", id = id, note = "", alive = os.time(), boot = 1, game = "b-1", exit = 0 }; TT = TT + 0.3; CH.run_tick()')
G('동기화 중에도 막음', L.eval('CH.run.hold')=='game')
L.execute('CH.cat_game = "b-1"; FILES["wardrobe/run_status.json"].state = "done"; TT = TT + 0.3; CH.run_tick(); TT = TT + 0.3; CH.run_tick()')
G('동기화가 끝나면 풀림', L.eval('CH.run.hold') is None)
L,f,h=gate_case('"a-1"','"b-1"',deferred='{ "x" }'); G('미뤄 둔 모드도 있으면 자동 동기화를 요청하고 막음', h is not None and L.eval('DUMPED["wardrobe/run_request.json"].action')=='sync')
L,f,h=gate_case('nil','"b-1"'); G('예전 카탈로그(게임 판 없음): 막지 않음', h is None)
L,f,h=gate_case('"a-1"','nil'); G('예전 플러그인(게임 판 없음): 막지 않음', h is None)
L,f,h=gate_case('"a-1"','"a-1"',newer='true'); G('파일 형식 바뀜: 막음', h=='ver')
L,f,h=gate_case('"a-1"','"b-1"',alive='os.time() - 500'); L.execute('TT = TT + 6; CH.run_tick()'); G('플러그인 없음: 5초 뒤 풀림', h=='boot' and L.eval('CH.run.hold') is None)
# 게임 밖 관리 화면이 작업하는 도중에 게임을 켠 경우
L,f,h=gate_case('"a-1"','"a-1"'); L.execute('LOADED = 0; load_catalog = function() LOADED = LOADED + 1; CH.cat_game = "a-1" end')
G('게임 밖 작업 없음: 다시 읽지 않음', h is None)
L.execute('FILES["wardrobe/ext_run.json"] = { alive = os.time(), pid = 1 }; TT = TT + 1.1; CH.run_tick()'); G('게임 밖 작업 시작: 막음', L.eval('CH.run.hold')=='ext')
G('그동안 동기화 요청 안 받음', not L.eval('CH.run_request("sync")')); G('폴더 열기는 받음', L.eval('CH.run_request("open_mods")'))
L.execute('FILES["wardrobe/ext_run.json"] = nil; TT = TT + 1.1; CH.run_tick()'); G('끝나면 목록을 다시 읽고 풀림', L.eval('CH.run.hold') is None and L.eval('LOADED')==1)
L.execute('FILES["wardrobe/ext_run.json"] = { alive = os.time() - 60, pid = 1 }; TT = TT + 1.1; CH.run_tick()'); G('오래된 표시는 무시', L.eval('CH.run.hold') is None)
def ext_boot():
    L=lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('LACK = {}; FIX=nil; FONT=nil; NARROW=false; PRESETS = {}; ERR = nil; AUTOT = nil; ISKIN = {}')
    L.execute('FILES = { ["wardrobe/run_status.json"] = (function() local t = %s t.game = "b-1" return t end)(), ["wardrobe/run_result.json"] = { action = "sync", unix = 1, deferred = { "x" } }, ["wardrobe/ext_run.json"] = { alive = os.time(), pid = 1 } }' % stt('done'))
    L.execute(harness); L.execute(skin_core)
    L.execute('io = { open = function(p) if FILES[p] ~= nil then return { close = function() end } end return nil end }')
    L.execute(code+'\nDRAW = draw_window')
    L.execute('CH.cat_game = "a-1"; TT = 100; os.clock = function() return TT end; CH.run.hold_t = 100; LOADED = 0; load_catalog = function() LOADED = LOADED + 1; CH.cat_game = "b-1" end; load_skins = function() end')
    for i in range(8): L.execute('TT = TT + 1.1; CH.run_tick()')
    return L
L=ext_boot(); G('작업 중에 게임을 켬: 막고, 자동 동기화도 하지 않음', L.eval('CH.run.hold')=='ext' and L.eval('DUMPED["wardrobe/run_request.json"] == nil'))
L.execute('FILES["wardrobe/ext_run.json"] = nil; FILES["wardrobe/run_result.json"] = { action = "sync", unix = 2, deferred = {} }; TT = TT + 1.1; CH.run_tick(); TT = TT + 1.1; CH.run_tick()')
G('작업이 끝남: 새 목록을 읽고 풀림', L.eval('CH.run.hold') is None and L.eval('LOADED')==1 and L.eval('DUMPED["wardrobe/run_request.json"] == nil'))
print('게임 업데이트 보호:', '모두 통과' if all(c for _,c in gl) else ['실패: '+n for n,c in gl if not c])
bad += [('게임 업데이트 보호',n) for n,c in gl if not c]

# ---- 텍스처 애드온: 켜고 끄기와 적용 순서 ----
L=lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('LACK = {}; FIX=nil; FONT=nil; NARROW=false; PRESETS = {}; ERR = nil; AUTOT = nil; ISKIN = {}; FILES = {}; NOADDON = false')
L.execute(harness); L.execute(skin_core); L.execute(code+'\nDRAW = draw_window')
def draw(click, popup='false', sel='"def"'):
    L.execute('CH.ui.tab="skin"; CH.ui.skin_sel=%s; HOVER=false; POPUP=%s; CLICK=%r' % (sel, popup, click))
    r=L.eval('(function() local k = CH.ui_font_push(); local ok, e = pcall(DRAW); CH.ui_font_pop(k); return ok and "" or tostring(e) end)()')
    L.execute('CLICK=nil'); return r
def st(expr): return L.eval(expr)
chk=[]
def T(name, cond): chk.append((name, bool(cond)))
T('그리기', draw('##taA1')=='' )
T('체크 → 기본에 켜짐', st('settings.item_skin["*"] ~= nil and settings.item_skin["*"].a.A1 == true'))
T('요약에 애드온 1개', '애드온 1개' in st('CH.skin_summary(CH.skin_pick("*"), "정하지 않음")'))
draw('##taA2'); T('둘 다 켜짐(여러 개)', st('settings.item_skin["*"].a.A1 == true and settings.item_skin["*"].a.A2 == true'))
draw('##tasmE1','true'); T('하나만 묶음: E1', st('settings.item_skin["*"].a.E1 == true'))
draw('##tasmE2','true'); T('하나만 묶음: E2 로 바뀜', st('settings.item_skin["*"].a.E2 == true and settings.item_skin["*"].a.E1 == nil'))
# (2026-12-20 시안 SkinW1·W2) 옵션은 모두 고를 수 있고 그대로 쓴다. 바탕과 다른 모드(같은 zip 도 같은 넥서스 번호도 아님)면 경고만
L.execute(r"""
local add = {
  { code = "S10", label = "Ver.R Basic Textures (must install) › Ver.R", group = "Ver.R Basic Textures (must install)", name = "Ver.R ---Basic Textures---", modid = "105", files = { "f_body_base_ALBD.tex", "f_body_base_NRRO.tex" } },
  { code = "S11", label = "Custom Addons › nipple pink", group = "Custom Addons", name = "-1- nipple pink", modid = "105", files = { "f_body_base_ALBD.tex" } },
  { code = "S12", label = "Mangie's Mods › Essential", group = "Mangie's Mods", name = "01. Essential Files", files = { "f_body_base_ALBD.tex", "f_body_base_NRRO.tex" } },
  { code = "S13", label = "Mangie's Mods › Tanline", group = "Mangie's Mods", name = "04-1. Tanline", files = { "f_body_base_ALBD.tex" } },
  { code = "S14", label = "Mangie's Mods › Oily", group = "Mangie's Mods", name = "03. Body Gloss Option - Oily", files = { "f_body_base_NRRO.tex" } } }
for _, sk in ipairs(add) do skin_lib[#skin_lib + 1] = sk; skin_by_code[sk.code] = sk end
SAVED_DEF, SAVED_TC = settings.item_skin["*"], imgui.text_colored
function BASEIDX(code)
  local l = {}
  for _, sk in ipairs(skin_lib) do if CH.skin_kind(sk) == "base" then l[#l + 1] = sk end end
  table.sort(l, function(a, b) local ga, gb = CH.skin_group(a):lower(), CH.skin_group(b):lower(); if ga ~= gb then return ga < gb end return CH.skin_name(a):lower() < CH.skin_name(b):lower() end)
  for i, sk in ipairs(l) do if sk.code == code then return i end end
end
""")
T('같은 모드: 넥서스 번호', st('CH.skin_same_mod(skin_by_code.S10, skin_by_code.S11)'))
T('같은 모드: 같은 zip', st('CH.skin_same_mod(skin_by_code.S12, skin_by_code.S13)'))
T('다른 모드', st('not CH.skin_same_mod(skin_by_code.S10, skin_by_code.S13)'))
T('섞은 조합: 그대로 쓰고 다른 모드만 경고', st('(function() local b, c, g, w = CH.skin_eff({ b = "S10", c = "S11", g = "S14" }); return b.code == "S10" and c.code == "S11" and g.code == "S14" and w.c == nil and w.g.code == "S14" end)()'))
L.execute('settings.item_skin["*"] = { b = "S10", c = "S13", g = "S14" }; SEEN = {}; local tc = imgui.text_colored; imgui.text_colored = function(t, c) SEEN[#SEEN+1] = t; return tc(t, c) end')
T('섞은 조합 그리기', draw(None)=='')
T('경고 상자', st('(function() for _, t in ipairs(SEEN) do if t:find("어긋나 보일 수 있습니다", 1, true) and t:find("Tanline", 1, true) then return true end end return false end)()'))
T('머리글: 바탕과 다른 모드', st('(function() for _, t in ipairs(SEEN) do if t:find("바탕과 다른 모드", 1, true) then return true end end return false end)()'))
T('요약: 다른 모드 옵션도 보임', 'Tanline' in st('CH.skin_summary(CH.skin_pick("*"), "x")'))
T('적용: 다른 모드 옵션도 씀', st('(function() local b, c = CH.skin_eff(CH.skin_pick("*")); return c ~= nil and c.code == "S13" end)()'))
L.execute('settings.item_skin["*"] = { b = "S12", c = "S13", g = "S14" }')
draw('##skb%d' % st('BASEIDX("S10")')); T('바탕 바꿔도 옵션 그대로', st('settings.item_skin["*"].b == "S10" and settings.item_skin["*"].c == "S13" and settings.item_skin["*"].g == "S14"'))
L.execute('settings.item_skin["*"] = { b = "S10", c = "S13", g = "S14" }')
draw('##skb%d' % st('BASEIDX("S12")')); T('그 옵션의 모드로 바꾸면 다시 쓰임', st('settings.item_skin["*"].b == "S12" and settings.item_skin["*"].c == "S13" and settings.item_skin["*"].g == "S14"'))
L.execute('settings.item_skin["*"] = SAVED_DEF; imgui.text_colored = SAVED_TC; for i = #skin_lib, 1, -1 do local c = skin_lib[i].code; if c == "S10" or c == "S11" or c == "S12" or c == "S13" or c == "S14" then skin_by_code[c] = nil; table.remove(skin_lib, i) end end')
m=st('(function() local m, k = CH.addon_for("h/2"); local n = 0; for _ in pairs(m or {}) do n = n + 1 end; return tostring(k) .. "|" .. n end)()')
T('외형에 따로 고른 것이 없으면 기본의 애드온: '+m, m=='S0D.S0E.S0J|3')
draw('##tas01','true'); T('끔', st('settings.item_skin["*"].a.E2 == nil'))
draw('##taA1'); draw('##taA2'); T('다 끄면 기록이 지워짐', st('settings.item_skin["*"] == nil'))
T('켠 것이 없으면 nil', st('CH.addon_for("h/2") == nil'))
L.execute('settings.item_skin["*"] = { b = "S03", a = { A1 = true } }; settings.item_skin["h/2"] = { b = "S02" }')
T('외형에 따로 고른 조합이 있으면 그 조합(애드온 없음)', st('CH.addon_for("h/2") == nil'))
L.execute('settings.item_skin["!"] = true'); T('고정이면 기본의 애드온', st('select(2, CH.addon_for("h/2")) == "S0D"'))
L.execute('settings.item_skin["!"] = nil; settings.item_skin["h/2"] = nil')
draw('##taA2', sel='2'); T('따로 고르지 않은 부위에서 애드온을 누르면 그 외형만 따로 고름 (2026-12-20: 칸을 막지 않음): ' + str(st('(function() local v = settings.item_skin["h/2"]; return v and v.a and tostring(v.b) .. "|" .. tostring(v.a.A1) .. "|" .. tostring(v.a.A2) or "nil" end)()')),
    st('settings.item_skin["h/2"] ~= nil and settings.item_skin["h/2"].a ~= nil and settings.item_skin["h/2"].a.A2 == true'))
L.execute('settings.item_skin["h/2"] = nil')
L.execute('settings.item_skin["*"].a.GONE = true'); T('목록에 없는 애드온은 세지 않음', st('CH.addon_count(settings.item_skin["*"]) == 1 and select(2, CH.addon_for("zz")) == "S0D"'))
# 얼굴 피부 (2026-12-20, 시안 FaceA·FaceB)
L.execute('SAVED_FL, SAVED_FB, SAVED_FS = CH.face_lib, CH.face_by_code, settings.face_skin; CH.face_lib = { { code = "S98", mdf2 = "S98/Model/Character/ch00/001/0000/ch00_001_0000.mdf2", orig = "Art/Model/Character/ch00/001/0000/ch00_001_0000.mdf2", group = "Character Map Improvement", name = "[Main File] Default 100% albedo map", sex = "f" } }; CH.face_by_code = { S98 = CH.face_lib[1] }; settings.face_skin = nil')
T('얼굴: 그리기', draw(None, sel='"face"') == '')
draw('##fc1', sel='"face"'); T('얼굴: 모드 피부 고름', st('settings.face_skin == "S98"'))
draw('##fc0', sel='"face"'); T('얼굴: 원래 피부로', st('settings.face_skin == nil'))
L.execute('CH.face_lib, CH.face_by_code, settings.face_skin = SAVED_FL, SAVED_FB, SAVED_FS')
print('애드온 동작', sum(1 for _,ok in chk if ok), '/', len(chk)); [print('   실패:', n) for n,ok in chk if not ok]

# ---- 고르기 메뉴(시안 A): 펼친 상태로 그려 보고 누르면 적용되는지 ----
for lack in ({}, {'cursor':1}, {'drawline':1}, {'calc':1}, {'stylevar':1}):
  for inp in ('nil','"ak"','"zz"'):
    for click in (None,'pksetMMangie','pksetVVer','##pkie/3','##q3b','##pkg*solo'):
      L=lupa.LuaRuntime(unpack_returned_tuples=True)
      L.execute('LACK = {%s}; FIX=nil; FONT=nil; NARROW=false; PRESETS = {}; ERR = nil; AUTOT = nil; ISKIN = {}; FILES = {}; NOADDON = false' % ','.join(k+'=true' for k in lack))
      L.execute(harness); L.execute(skin_core); L.execute(pl); L.execute(code+'\nDRAW = draw_window')
      L.execute('CH.ui.tab="look"; CH.ui.part=3; HOVER=true; POPUP=true; INPUT=%s; CLICK=%s; CLICKED=nil; SELECTED=nil' % (inp, 'nil' if click is None else repr(click)))
      L.execute('function select_item(p, it) SELECTED = it.id end')
      r=L.eval('(function() local k = CH.ui_font_push(); local ok, e = pcall(DRAW); CH.ui_font_pop(k); return ok and "" or tostring(e) end)()')
      d=L.eval('D.child .. "/" .. D.tree .. "/" .. D.id .. "/" .. D.color .. "/" .. D.cols .. "/" .. D.dis .. "/" .. D.sv .. "/" .. D.fs')
      ap=L.eval('tostring(CLICKED)')
      if r or d!='0/0/0/0/1/0/0/0': bad.append(('고르기',sorted(lack),inp,click,r[:200],d))
      if click and inp!='"zz"' and not (click in ('pksetVVer','##pkie/3','##pkg*solo') and inp=='"ak"') and ap=='nil': bad.append(('누른 줄이 그려지지 않음',sorted(lack),inp,click))
      if click=='##pkie/3' and inp=='nil' and L.eval('tostring(SELECTED)')!='e/3': bad.append(('외형 고르기 안 됨',sorted(lack)))
      for l in L.globals().LOG.values():
        if '오류' in l: bad.append(('기록',sorted(lack),l[:200]))
print('고르기 메뉴 흉내', '문제', len(bad))
for x in bad[:8]: print('  ',x)

# ---- 자리가 다른 애드온: 흐리게 막히고 눌러도 켜지지 않는지 ----
L=lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('LACK = {}; FIX=nil; FONT=nil; NARROW=false; PRESETS = {}; ERR = nil; AUTOT = nil; ISKIN = {}; FILES = {}; NOADDON = false')
L.execute(harness); L.execute(skin_core); L.execute(code+'\nDRAW = draw_window')
L.execute('CH.ui.tab="look"; CH.ui.part=3; HOVER=false; POPUP=false; CLICK="##o4"; settings.addons.o4 = nil; D.dis = 0')
r=L.eval('(function() local k = CH.ui_font_push(); local ok, e = pcall(DRAW); CH.ui_font_pop(k); return ok and "" or tostring(e) end)()')
print('자리 다른 애드온: 오류', repr(r), '| 눌러도 켜지지 않음', L.eval('settings.addons.o4 == nil'), '| fits', L.eval('CH.addon_fits(addons_by_key["g#3"][4], items_by_id["e/3"])'), '| 같은 자리면 fits', L.eval('CH.addon_fits({ files = { chain2 = "a/ch03_002_1003.chain2" } }, items_by_id["e/3"])'))
# ---- 이 외형의 피부 고정 자리 ----
L=lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('LACK = {}; FIX=nil; FONT=nil; NARROW=false; PRESETS = {}; ERR = nil; AUTOT = nil; ISKIN = { ["*"] = "S02", ["!"] = true }; FILES = {}; NOADDON = false')
L.execute(harness); L.execute(skin_core); L.execute(code+'\nDRAW = draw_window')
L.execute('YY = 0; CH.ui_spos = function() YY = YY + 37; return 10, YY end')
L.execute('CH.ui.tab="look"; CH.ui.part=2; HOVER=false; POPUP=false; CLICK=nil; SEEN = {}; local tc = imgui.text_colored; imgui.text_colored = function(t, c) SEEN[#SEEN+1] = t; return tc(t, c) end')
r=[L.eval('(function() local k = CH.ui_font_push(); local ok, e = pcall(DRAW); CH.ui_font_pop(k); return ok and "" or tostring(e) end)()') for _ in range(2)]
print('피부 고정 자리: 오류', r, '| 높이', L.eval('CH.ui.pd_foot_h'), '| 제목 그림', L.eval('(function() for _, t in ipairs(SEEN) do if t == "이 외형의 피부" then return true end end return false end)()'))
L.execute('CH.ui.part=3')
L.eval('(function() local k = CH.ui_font_push(); pcall(DRAW); CH.ui_font_pop(k) end)()')
print('피부 없는 부위 높이', L.eval('CH.ui.pd_foot_h'))
# ---- 꾸민 글자 ----
L.execute('SEEN = {}; RECTS = 0; CH.ui.no_warnbox = nil; CH.ui_spos = function() return 10, 100 end; imgui.get_window_draw_list = function() return { add_rect_filled = function(self, a, b, c, r, f) assert(b.x > a.x and b.y > a.y); RECTS = RECTS + 1 end } end; imgui.calc_text_size = function(t) return { x = utf8.len(t) * 7, y = 15 } end')
L.eval('CH.ui_rich("\\1[Main File] Default 100% albedo map + Skinny\\2 · \\1" .. "03. Body Gloss Option - Oily\\2 로 \\3고정\\4 중", 260, 0xFFFFFFFF)')
print('꾸민 글자 조각', list(L.eval('SEEN').values()), '| 칩 바탕', L.eval('RECTS'), '| 꺼짐', L.eval('CH.ui.no_warnbox'))

# ---- 칸별 줄 ----
L.execute('SEEN = {}')
L.eval('CH.ui_kv_rows(CH.skin_rows({ b = "S02", g = "S06", a = { A1 = true } }), 300, 1, 2)')
print('칸별 줄', list(L.eval('SEEN').values()))
# ---- 쓰지 않는 파일 풍선 ----
L.execute('SEEN = {}; TIPN = 0; imgui.begin_tooltip = function() TIPN = TIPN + 1 end; imgui.end_tooltip = function() TIPN = TIPN - 1 end')
L.eval('CH.unused_tip({ n = 35, bytes = 1288490188, groups = { { state = "gone", place = "옷장 폴더/zz", n = 30, bytes = 1200000000, names = { "a.mesh", "b.mdf2" } }, { state = "지금 있는 모드", place = "구역 S0D (CMI)", n = 2, bytes = 3000, names = { "x.tex", "y.tex" } }, { state = "", place = "미리보기 그림", n = 1, bytes = 7, names = { "k.jpg" } } } })')
print('풍선 줄', list(L.eval('SEEN').values()), '| 열고 닫음 맞음', L.eval('TIPN') == 0)
L.execute('imgui.begin_tooltip = nil')
L.eval('CH.unused_tip({ n = 3, bytes = 7, groups = { { state = "gone", place = "p", n = 3, bytes = 7, names = { "a" } } } })')
print('풍선 대체 글자 됨')
# ---- 커서만 옮기고 항목 없이 칸을 닫는 경우 (ImGui: 'SetCursorPos ... to extend window/parent boundaries' 경고) ----
L=lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('LACK = {}; FIX=nil; FONT=nil; NARROW=false; PRESETS = {}; ERR = nil; AUTOT = nil; ISKIN = {}; FILES = {}; NOADDON = false')
L.execute(harness); L.execute(skin_core); L.execute(code+'\nDRAW = draw_window')
L.execute(r'''
SETPOS = {}            -- 칸마다: 커서를 옮긴 뒤 아직 항목이 없으면 true
CURSOR_WARN = {}
local NOT_ITEM = { set_cursor_pos = true, get_cursor_pos = true, get_cursor_screen_pos = true, same_line = true, push_id = true, pop_id = true,
  push_style_color = true, pop_style_color = true, push_style_var = true, pop_style_var = true, begin_disabled = true, end_disabled = true,
  is_item_hovered = true, calc_text_size = true, get_window_size = true, get_window_pos = true, get_window_draw_list = true, set_tooltip = true,
  open_popup = true, set_next_window_size = true, set_next_window_pos = true, get_scroll_max_y = true, get_scroll_y = true,
  push_font = true, pop_font = true, end_child_window = true, end_popup = true, end_tooltip = true, end_menu = true, tree_pop = true,
  begin_child_window = true, begin_popup = true, begin_tooltip = true }
local depth = { "창" }
for k, _ in pairs(IMGUI_RAW or imgui) do
  local f = imgui[k]
  if type(f) == "function" and not NOT_ITEM[k] then
    imgui[k] = function(...) SETPOS[#depth] = nil; return f(...) end
  end
end
local scp, bcw, ecw = imgui.set_cursor_pos, imgui.begin_child_window, imgui.end_child_window
imgui.set_cursor_pos = function(...) SETPOS[#depth] = true; return scp(...) end
imgui.begin_child_window = function(name, ...) local r = bcw(name, ...); depth[#depth + 1] = name; SETPOS[#depth] = nil; return r end
imgui.end_child_window = function(...)
  if SETPOS[#depth] then CURSOR_WARN[#CURSOR_WARN + 1] = tostring(depth[#depth]) .. " (" .. tostring(CH.ui.tab) .. ")" end
  SETPOS[#depth] = nil; depth[#depth] = nil
  SETPOS[#depth] = nil   -- 칸 자체가 바깥 칸의 항목이 된다
  return ecw(...)
end
''')
for tab in ('look','skin','preset','manage','set','help','debug','dev'):
    for part in (1,2,3,4,5):
        L.execute('CH.ui.tab=%r; CH.ui.part=%d; HOVER=false; POPUP=false; CLICK=nil' % (tab, part))
        L.eval('(function() local k = CH.ui_font_push(); pcall(DRAW); CH.ui_font_pop(k) end)()')
warn=sorted(set(L.eval('CURSOR_WARN').values()))
print('커서 경고', len(warn), warn[:10])
# ---- 외형 고르기 칸(시안 PickBtnA)이 실제로 그려지는지 ----
L.execute('CH.ui.tab="look"; CH.ui.part=3; CH.ui.no_pick_field=nil; CLICK="##btn3"; CLICKED=nil')
L.eval('(function() local k = CH.ui_font_push(); pcall(DRAW); CH.ui_font_pop(k) end)()')
print('고르기 칸: 예전 버튼으로 바뀜', L.eval('CH.ui.no_pick_field == true'), '| 눌림', L.eval('CLICKED'))
# ---- REFramework 메뉴의 진입점 ----
ma=s.index('re.on_draw_ui(function()'); mb=s.index('\nend)\n',ma)+6
L.execute('re = { on_draw_ui = function(f) MENU = f end }; CH.cat_n = 1115; CH.cat_synced = "2026-12-19 05:41 UTC"; io = { open = function(p) if FILES[p] ~= nil then return { close = function() end } end return nil end }')
L.execute('local tc = imgui.text_colored; imgui.text_colored = function(t, c) SEEN[#SEEN+1] = t; return tc(t, c) end; local cb = imgui.checkbox; imgui.checkbox = function(l, v) SEEN[#SEEN+1] = l; return cb(l, v) end')
L.execute(s[ma:mb])
for res in ('nil', '{ action = "sync", unix = os.time() - 60 }', '{ action = "sync" }'):
    L.execute('FILES["wardrobe/run_result.json"] = %s; CH.run.res_t = -100; SEEN = {}' % res)
    r=L.eval('(function() local ok, e = pcall(MENU); return ok and "" or tostring(e) end)()')
    print('메뉴: 오류', repr(r), '| 줄', [x for x in L.eval('SEEN').values() if '외형' in x])
# ---- 언어 드롭다운 (설정 탭 '화면') ----
L=lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('LACK = {}; FIX=nil; FONT=nil; NARROW=false; PRESETS = {}; ERR = nil; AUTOT = nil; ISKIN = {}; FILES = {}; NOADDON = false')
L.execute(harness); L.execute(skin_core); L.execute(code+'\nDRAW = draw_window')
L.execute(r'''FILES["wardrobe/lang/en.json"] = { name = "English", game = { 1 }, strings = {} }
FILES["wardrobe/lang/ja.json"] = { name = "日本語", game = { 0 }, strings = {} }
FILES["wardrobe/lang/zz.json"] = { name = "Test", game = { 2, 1 }, strings = {} }
fs = { glob = function(f) GLOBF = f; return { "wardrobe\\lang\\zz.json", "wardrobe\\lang\\en.json", "wardrobe/lang/ja.json", "wardrobe\\lang\\index.json" } end }
CH.lang.list = nil''')
out=[]
for to in ('5','3','1'):
    L.execute('CH.ui.tab="set"; CH.ui.part=3; HOVER=false; POPUP=false; CLICK=nil; COMBO = { ["##lang"] = %s }; COMBOV = {}' % to)
    r=L.eval('(function() local k = CH.ui_font_push(); local ok, e = pcall(DRAW); CH.ui_font_pop(k); return ok and "" or tostring(e) end)()')
    out.append((r, L.eval('tostring(settings.lang)')))
L.execute('COMBO = nil')
print('언어 드롭다운: (오류, 고른 뒤 settings.lang)', out, '| 목록', list((L.eval('COMBOV["##lang"]') or {}).values()), '| 게임 언어 0·1·2·11·5 →', [L.eval('(function() local c = CH.lang.of_game[%d]; return tostring(c) end)()' % n) for n in (0,1,2,11,5)])
L.execute('CH.lang.list = nil; fs = { glob = function() error("없음") end }; FILES["wardrobe/lang/index.json"] = { langs = { "ja", "zz" } }')
print('언어 목록 (glob 실패 → index.json):', [L.eval('CH.lang_list()[%d].name' % i) for i in (1,2,3)])

# ---- HDR 색 낮추기 (2026-12-20): 펼침 칸(자동/항상/끄기), 색 바꾸기 ----
hout=[]
for to in ('2','3','1'):
    L.execute('CH.ui.tab="set"; CH.ui.part=3; HOVER=false; POPUP=false; CLICK=nil; COMBO = { ["##hdrdim"] = %s }; COMBOV = {}' % to)
    r=L.eval('(function() local k = CH.ui_font_push(); local ok, e = pcall(DRAW); CH.ui_font_pop(k); return ok and "" or tostring(e) end)()')
    hout.append((r, L.eval('tostring(settings.hdr_dim)')))
L.execute('COMBO = nil')
assert [h[1] for h in hout]==['on','off','auto'] and all(h[0]=='' for h in hout), hout
L.execute('settings.hdr_dim = "on"; settings.hdr_sat = 25; settings.hdr_val = 20; CH.hdr_tick()')
c1=L.eval('CH.hdr_cc(0xFF6E5036)'); c0=L.eval('CH.hdr_cc(0x806E5036)'); cw=L.eval('CH.hdr_cc(0xFFFFFFFF)')
L.execute('settings.hdr_sat = 100; settings.hdr_val = 0; CH.hdr_tick()')
cg=L.eval('CH.hdr_cc(0xFF6E5036)')
L.execute('settings.hdr_dim = "off"; CH.hdr_tick()')
c2=L.eval('CH.hdr_cc(0xFF6E5036)')
L.execute('settings.hdr_dim = "on"; settings.hdr_sat = 0; settings.hdr_val = 0; CH.hdr_tick()')
c3=L.eval('CH.hdr_cc(0xFF6E5036)')
L.execute('settings.hdr_sat = nil; settings.hdr_val = nil; settings.hdr_amt = 40')
old=L.eval('(function() local a, b = CH.hdr_vals(); return a .. "/" .. b end)()')
assert c1!=0xFF6E5036 and (c1>>24)==0xFF and (c0>>24)==0x80 and cw==0xFFCCCCCC and (cg&0xFF)==((cg>>8)&0xFF)==((cg>>16)&0xFF) and c2==0xFF6E5036 and c3==0xFF6E5036 and old=='24/18', (hex(c1),hex(c0),hex(cw),hex(cg),hex(c2),hex(c3),old)
L.execute('settings.hdr_dim = nil; settings.hdr_amt = nil; CH.hdr_tick()')
print('HDR 색 낮추기: 펼침 칸', [h[1] for h in hout], '| 채도25·밝기20 0xFF6E5036 →', hex(c1), '| 흰색 →', hex(cw), '| 채도100 = 회색 OK | 끄기·0 그대로 OK | 예전 40% → 채도/밝기', old)

# ---- 동기화가 미룰 목록 (2026-12-20): 고른 것 + 이번 실행에서 불러온 것 + 텍스처 애드온 구역 ----
L=lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('LACK = {}; FIX=nil; FONT=nil; NARROW=false; PRESETS = {}; ERR = nil; AUTOT = nil; ISKIN = {}; FILES = {}; NOADDON = false')
L.execute(harness); L.execute(skin_core); L.execute(code+'\nDRAW = draw_window')
L.execute(r'''
DUMPED = {}
settings.sel = { ["3"] = "e/3" }; settings.addons = { ["zz/opt"] = true }; settings.chars = { c2 = { sel = { ["1"] = "other/1" } } }
local pid, ppath
for id, it in pairs(items_by_id) do
  if id ~= "e/3" and type(it.files) == "table" then for _, v in pairs(it.files) do ppath = v; break end end
  if ppath then pid = id; break end
end
PID = pid
CH.used_ids = { ["x/1"] = true }; CH.used_paths = { [ppath] = true }; CH.used_codes = { S0D = true }
CH.run_worn(false)
W1 = DUMPED["wardrobe/worn.json"]
CH.run_worn(true)
W2 = DUMPED["wardrobe/worn.json"]
function has(t, v) for _, x in ipairs(t) do if x == v then return true end end return false end
''')
print('미룰 목록:', '고른 것', L.eval('has(W1.items, "e/3")'), '불러온 id', L.eval('has(W1.items, "x/1")'), '경로로 찾은 외형', L.eval('has(W1.items, PID)'), L.eval('PID'),
      '구역', L.eval('has(W1.codes, "S0D")'), '| 켜 둔 애드온·다른 캐릭터는 안 넣음', L.eval('not has(W1.items, "zz/opt") and not has(W1.items, "other/1")'), '| 게임 켠 직후', L.eval('#W2.items'), L.eval('#W2.codes'))
# ---- 불러온 것 기록: 같은 게임 실행이면 이어 읽기, 새로 생기면 파일로 ----
L.execute(r'''
DUMPED = {}
CH.used_ids, CH.used_paths, CH.used_codes, CH.used_dirty = { ["a/1"] = true }, {}, {}, false
CH.run.used_loaded, CH.run.used_t = nil, nil
CH.run.st = { runner = 1, alive = CH.run_now(), boot = 77, state = "done", id = 1 }
local rj = CH.run_json
CH.run_json = function(p) if p == "wardrobe/used.json" then return { boot = 77, used_ids = { "b/2" }, used_codes = { "S0E" } } end return rj(p) end
CH.used_tick(CH.run.st)
U1 = DUMPED["wardrobe/used.json"]
CH.run.used_loaded = nil; CH.used_ids = {}; CH.used_codes = {}
CH.run_json = function(p) if p == "wardrobe/used.json" then return { boot = 76, used_ids = { "old/1" } } end return rj(p) end
CH.run.used_t = -100
CH.used_tick(CH.run.st)
U2 = DUMPED["wardrobe/used.json"]
CH.run_json = rj
''')
print('기록 이어 읽기:', '같은 실행', L.eval('has(U1.used_ids, "a/1") and has(U1.used_ids, "b/2") and has(U1.used_codes, "S0E")'), L.eval('U1.boot'),
      '| 다른 실행은 버림', L.eval('not has(U2.used_ids, "old/1")'))
# ---- 외형 탭 '색' 줄 (2026-12-20 시안 ColorB): 같은 모양을 쓰는 방어구가 여럿일 때 ----
_ca=s.index('function CH.ct_choice(it)'); _cb=s.index('-- 오버라이드로 건드린 적 없는 착용 방어구 부위의 기준값을 기록')
CT_CHUNK=s[_ca:_cb]
L=lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('LACK = {}; FIX=nil; FONT=nil; NARROW=false; PRESETS = {}; ERR = nil; AUTOT = nil; ISKIN = {}; FILES = {}; NOADDON = false')
L.execute(harness); L.execute(skin_core); L.execute(code+'\nDRAW = draw_window')
L.execute(r'''
PART_SC_INDEX = { [3] = 0, [2] = 1, [1] = 2, [5] = 3, [4] = 4, [6] = 5 }
sc_load_tables = function() end
eff_avp = function() return nil end
avp_default_sc = function(a, g, idx, priv, ct)
  if ct == 1 then return 0xFF727AFF, 0xFFFFFFFF, 1, true, false end
  if ct == 2 then return 0xFFFFFFFF, 0xFF8A5414, 2, false, true end
  return 0xFFFFFFFF, 0xFFFFFFFF, 0, false, false
end
CH.pfb_arr_idx = { _Helm = 0, _Body = 1, _Arm = 2, _Waist = 3, _Leg = 4 }
CH.pair_partkey = { [1] = "_Arm", [2] = "_Body", [3] = "_Helm", [4] = "_Leg", [5] = "_Waist" }
''')
L.execute(CT_CHUNK)
L.execute(r'''
CH.series_name = function(sv, pidx) local n = ({ [17] = "차타", [57] = "차타α", [58] = "차타β" })[sv]; return pidx and (n .. "/헬름") or n end
local it = items_by_id["e/3"]
it.files.mesh = "Art/Model/Character/wardrobe/x/3/ch03_008_0013.mesh"
CH.model_series = { ["008_001"] = { { s = 17, ct = 0 }, { s = 57, ct = 1 }, { s = 58, ct = 2 } } }
settings.sel = { ["3"] = "e/3" }; settings.sc_ct = nil
SEEN = {}; local tc = imgui.text_colored; imgui.text_colored = function(t, c) SEEN[#SEEN+1] = t; return tc(t, c) end
TEXTS = {}
imgui.get_window_draw_list = function() return { add_rect = function() end, add_rect_filled = function() end, add_line = function() end, add_text = function(self, p, c, t) TEXTS[#TEXTS + 1] = t end } end
function draw_look(click) CH.ui.tab = "look"; CH.ui.part = 3; CLICK = click; local k = CH.ui_font_push(); local ok, e = pcall(DRAW); CH.ui_font_pop(k); return ok and "" or tostring(e) end
''')
r1=L.eval('draw_look(nil)')
names=list(L.eval('TEXTS').values()); note=[t for t in L.eval('SEEN').values() if '같이 씁니다' in t]
L.execute('TEXTS = {}')
r2=L.eval('draw_look("##ct3_3")')
print('색 줄:', '오류', repr(r1), repr(r2), '| 버튼 글자', [n for n in names if n.startswith('차타')], '| 설명', note[:1], '| 누른 뒤 sc_ct', L.eval('settings.sc_ct and settings.sc_ct["e/3"]'))
L.execute('CH.model_series = { ["008_001"] = { { s = 57, ct = 1 } } }; TEXTS = {}')
L.eval('draw_look(nil)')
print('색 줄 (방어구 하나):', '버튼 없음', not any(str(n).startswith('차타') for n in L.eval('TEXTS').values()))
