-- 옷장 (Wardrobe)
-- 장착/덧입기 방어구와 별개로 부위별 외형 모드를 실행 중에 씌운다.
-- 데이터: reframework/data/wardrobe/catalog.json (wardrobe_sync.py 가 생성)
-- 설정  : reframework/data/wardrobe/ 의 settings.json · outfits.json · presets.json · debug.json (종류별로 나눠 저장)
local T_SCRIPT0 = os.clock()
local perf = { tick_max = 0, ticks = 0 }   -- 시간 측정 (ms)

local CATALOG_PATH = "wardrobe/catalog.json"
local SETTINGS_PATH = "wardrobe/settings.json"
local PART_ORDER = { 3, 2, 1, 5, 4 }
local PART_NAMES = { [1] = "팔", [2] = "몸통", [3] = "머리", [4] = "다리", [5] = "허리", [6] = "기본 몸" }
local KIND_LABEL = { addon_mesh = "메쉬 교체", addon_material = "재질", addon_physics = "물리", addon_extra = "덧붙는 조각", addon_texture = "텍스처" }
local TICK = 0.25

---------------------------------------------------------------- 설정
local settings = {
    enabled = true,
    window_open = false,
    sel = {},          -- ["2"] = item id
    addons = {},       -- [addon id] = true
    presets = {},      -- [name] = { sel = {}, addons = {} }
    pause_on_menu = true,
    disable_orig_physics = true,
    follow_part6 = true,
    force_visible = true,  -- 씌운 부위의 Mesh 가 꺼져 있으면 켠다
    hair = {},             -- 투구 외형별 헌터 머리카락: [item id] = true(숨김) / false(보임), 없으면 자동(has_hair)
    disable_orig_jcns = true, -- 씌운 외형에 관절 제약 파일이 없으면 원래 방어구의 관절 제약을 끔
    fix_scolor = true,     -- 씌운 부위의 방어구 특수색을 외형 기본색으로 다시 칠함
    use_meshsetting2 = false, -- (실험) 메쉬 교체를 게임 MeshSetting 경로로 - 색이 틀어지는 부작용이 있어 기본 끔
    mat_vis = {},          -- 외형별 재질 숨김: [item id] = { [재질 이름] = true(숨김) / false(보임) }, 없으면 카탈로그 기본(hide_materials)
    auto_parts_rules = true, -- 씌운 외형의 원래 짝 방어구 외형 설정(파츠 표시 규칙)을 자동 적용
    part6_fallback = true, -- 몸통 외형에 기본 몸(6번)이 없으면 원래 짝인 게임 원본 기본 몸 사용
    skin_tone = { on = false, s = 1.0, v = 1.0, r = 1.0, g = 1.0, b = 1.0 }, -- s 강도, v 밝기, r/g/b 색(0~1, 흰색 = 변화 없음) -- 씌운 외형의 몸 피부색 배율 (얼굴 톤에 맞추기)
}
local settings_frozen = false   -- 자동 점검 중에는 설정 파일을 건드리지 않음
-- 캐릭터별 외형: 아래 항목들은 캐릭터마다 따로 둔다 (settings.chars[캐릭터 id]).
-- 코드 전체는 지금처럼 settings.sel 등 '작업용 표'만 보고, 캐릭터가 바뀌면 그 캐릭터의 표로 바꿔 끼운다.
local CH = { keys = { "sel", "addons", "item_skin", "hair", "skin_tone", "sc_custom", "face_skin" }, rt = { id = nil, t = 0 }, sex = "f" }
---------------------------------------------------------------- 이번 실행에서 불러온 것 (2026-12-20)
-- 게임은 한 번 불러온 경로를 게임을 끌 때까지 메모리의 것으로 쓴다. 동기화가 그 모드들을 이번에 바꾸지 않고 미루도록 적어 둔다 (CH.run_worn).
-- kind = "used_ids"(외형·애드온 id) | "used_paths"(옷장이 불러오게 한 경로) | "used_codes"(텍스처 애드온 구역). 새로 생기면 파일에도 남긴다(CH.used_tick):
-- Reset Scripts 로 스크립트만 다시 떠도 게임 메모리는 그대로이므로, 같은 게임 실행(플러그인의 boot 번호)이면 이어서 읽는다.
function CH.used_mark(kind, key)
    if type(key) ~= "string" or key == "" then return end
    local t = CH[kind]
    if not t then t = {}; CH[kind] = t end
    if not t[key] then t[key] = true; CH.used_dirty = true end
end

---------------------------------------------------------------- 언어 (2026-12-19)
-- 화면 글자는 코드에 한국어로 적고, 화면에 나가는 곳(imgui 글자·버튼·풍선·글자 너비 재기, 옷장의 줄바꿈·자르기)에서 고른 언어로 바꾼다.
-- 번역 표: reframework/data/wardrobe/lang/<en|ja>.json = { "strings": { "한국어 원문": "번역", "{} 개의 외형": "{1} outfits" } }
--   {} 가 든 원문은 틀(서식): 원문의 {} 자리에 무엇이 와도 맞고, 번역의 {1} {2} … 에 그 순서대로 들어간다 (들어간 값도 다시 번역).
-- 동기화 도구(Python)가 남긴 글(결과·주의·진행 줄)도 화면에 나갈 때 같은 표로 바뀐다. 기록 파일(trace.log 등)은 한국어 그대로.
-- 게임이 모든 스크립트에 같이 쓰는 imgui 를 바꾸지 않으려고, 이 파일 안에서만 쓰는 imgui(아래 local)를 둔다.
CH.lang = { code = "ko", tab = nil, tpl = {}, cache = {}, ncache = 0, miss = nil }
function CH.lang_tpl(body)
    for _, t in ipairs(CH.lang.tpl) do
        local caps = { body:match(t.pat) }
        if caps[1] ~= nil then
            for i = 1, #caps do caps[i] = CH.Lw(caps[i]) end
            return (t.out:gsub("{(%d+)}", function(i) return caps[tonumber(i)] or "" end))
        end
    end
    return nil
end
function CH.Lw(s)
    local LG = CH.lang
    if LG.code == "ko" or LG.tab == nil or type(s) ~= "string" or s == "" then return s end
    if not s:find("[\234-\237][\128-\191][\128-\191]") then return s end   -- 한글이 없으면 그대로 (이미 바뀐 글)
    local c = LG.cache[s]
    if c then return c end
    local body, id = s, ""
    local p = s:find("##", 1, true)
    if p then body, id = s:sub(1, p - 1), s:sub(p) end
    local r = LG.tab[body] or CH.lang_tpl(body)
    if not r then   -- 앞뒤 공백은 그대로 두고 가운데만 (탭 이름 '  외형  ' 등)
        local pre, core, post = body:match("^(%s*)(.-)(%s*)$")
        if core ~= body then
            local t = LG.tab[core] or CH.lang_tpl(core)
            if t then r = pre .. t .. post end
        end
    end
    if not r and body:find("\n", 1, true) then
        local parts = {}
        for line in (body .. "\n"):gmatch("(.-)\n") do parts[#parts + 1] = LG.tab[line] or CH.lang_tpl(line) or line end
        r = table.concat(parts, "\n")
    end
    if not r and body:find("·", 1, true) then   -- '팔·몸통·다리' 처럼 이어 적은 말: 조각이 모두 표에 있으면 조각마다 바꾼다
        local out, from, all = {}, 1, true
        while all do
            local a, b = body:find("·", from, true)
            local t = LG.tab[body:sub(from, a and a - 1 or nil)]
            if t then out[#out + 1] = t else all = false end
            if not a then break end
            from = b + 1
        end
        if all then r = table.concat(out, "·") end
    end
    if r == nil and LG.miss then LG.miss[body] = true end
    r = (r or body) .. id
    if LG.ncache > 4000 then LG.cache, LG.ncache = {}, 0 end
    LG.cache[s] = r
    LG.ncache = LG.ncache + 1
    return r
end
-- 언어 바꾸기: code = "ko" 또는 언어 표 파일 이름(en, ja …). 표를 못 읽으면 한국어 그대로
function CH.lang_set(code)
    local LG = CH.lang
    LG.cache, LG.ncache, LG.tpl, LG.tab = {}, 0, {}, nil
    LG.code = code or "ko"
    if LG.code == "ko" then return true end
    local ok, t = pcall(json.load_file, "wardrobe/lang/" .. LG.code .. ".json")
    if not ok or type(t) ~= "table" or type(t.strings) ~= "table" then
        CH.T("언어: " .. LG.code .. " 표를 읽지 못함 → 한국어")
        LG.code = "ko"
        return false
    end
    LG.tab = {}
    for k, v in pairs(t.strings) do
        if type(k) == "string" and type(v) == "string" and v ~= "" then
            if k:find("{}", 1, true) then
                local lit = k:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
                -- '{}개' 의 {} 는 수만 (2026-12-25: 아무 글이나 받으면 '개발' 이 '{}개{}' 에 맞아 '발' 로 보였음)
                lit = lit:gsub("{}개", "([%%d,]+)개")
                local pat = "^" .. lit:gsub("{}", "(.-)") .. "$"
                LG.tpl[#LG.tpl + 1] = { pat = pat, out = v, len = #k:gsub("{}", "") }
            else
                LG.tab[k] = v
            end
        end
    end
    table.sort(LG.tpl, function(a, b) return a.len > b.len end)
    return true
end
-- 언어 목록 (2026-12-19): reframework/data/wardrobe/lang/*.json 을 훑어 만든다. 표 파일만 넣으면 설정의 언어 드롭다운과 자동 감지에 들어간다.
-- 표 파일: "name" = 드롭다운에 보일 이름(그 언어 글자로), "game" = 이 표로 보여 줄 게임 표시 언어 번호(via.Language) 목록, "strings" = 번역.
-- 훑기는 fs.glob, 안 되면 build.py 가 적어 두는 index.json. 한국어는 코드의 원문이라 파일이 없다.
CH.LANG_KO = { code = "ko", name = "한국어", game = { 11 } }
function CH.lang_list()
    local LG = CH.lang
    if LG.list then return LG.list end
    local codes, how = {}, "없음"
    local ok, r = pcall(function() return fs.glob([[.*wardrobe[\\/]lang[\\/][^\\/]+\.json]]) end)
    if ok and type(r) == "table" then
        for _, f in pairs(r) do
            local c = tostring(f):match("([^\\/]+)%.json$")
            if c then codes[#codes + 1] = c end
        end
        if #codes > 0 then how = "fs.glob" end
    end
    if #codes == 0 then
        local ok2, ix = pcall(json.load_file, "wardrobe/lang/index.json")
        if ok2 and type(ix) == "table" and type(ix.langs) == "table" then
            for _, c in ipairs(ix.langs) do if type(c) == "string" then codes[#codes + 1] = c end end
            how = "index.json"
        end
    end
    table.sort(codes)
    local list, seen = { CH.LANG_KO }, { ko = true, index = true }
    LG.of_game = { [11] = "ko" }
    for _, c in ipairs(codes) do
        if not seen[c] then
            seen[c] = true
            local okf, t = pcall(json.load_file, "wardrobe/lang/" .. c .. ".json")
            if okf and type(t) == "table" and type(t.strings) == "table" then
                local e = { code = c, name = (type(t.name) == "string" and t.name ~= "") and t.name or c, game = type(t.game) == "table" and t.game or {} }
                list[#list + 1] = e
                for _, n in pairs(e.game) do
                    n = tonumber(n)
                    if n and LG.of_game[n] == nil then LG.of_game[n] = c end
                end
            else
                CH.T("언어: 표 파일을 읽지 못해 목록에서 뺌: " .. c .. ".json")
            end
        end
    end
    LG.list = list
    local names = {}
    for _, e in ipairs(list) do names[#names + 1] = e.code end
    CH.T("언어: 목록 (" .. how .. ") " .. table.concat(names, ", "))
    return list
end
function CH.lang_name(code)
    for _, e in ipairs(CH.lang_list()) do if e.code == code then return e.name end end
    return code
end
-- ===== HDR 색 낮추기 (2026-12-20, 시안 HdrB) =====
-- 윈도우 HDR 이 켜져 게임이 HDR 로 출력하면, REFramework 가 그리는 창의 색이 지나치게 밝고 진하게 보인다.
-- 설정 hdr_dim: "auto"(게임이 HDR 로 출력 중일 때만) / "on"(항상) / "off".
-- hdr_sat: 채도 낮추기 0~100 (100 = 흑백), hdr_val: 밝기 낮추기 0~80 (2026-12-20 시안 HdrB2: 하나였던 '낮추는 정도'를 둘로 나눔)
-- 게임 HDR 읽기 (2026-12-20 hdr_probe 로 확인, 읽기만 함): app.OptionUtil.isHdrEnabled(), 못 읽으면 via.render.Renderer.get_HDRMode()
CH.hdr = { on = false, sat = 1, k = 1, cache = {}, game = nil, read_at = -100, said = nil }
-- 나누기 전의 hdr_amt(낮추는 정도)를 이미 정해 둔 경우: 그때와 같은 결과가 되게 옮김 (채도 60%·밝기 45% 비율)
function CH.hdr_vals()
    local sv, vv = tonumber(settings.hdr_sat), tonumber(settings.hdr_val)
    local old = tonumber(settings.hdr_amt)
    if sv == nil then sv = old and math.floor(old * 0.6 + 0.5) or 25 end
    if vv == nil then vv = old and math.floor(old * 0.45 + 0.5) or 20 end
    return math.max(0, math.min(100, sv)), math.max(0, math.min(80, vv))
end
-- (2026-12-20 인트로 멈춤) 게임이 화면 출력을 HDR 로 바꾸는 중(인트로 무렵)에 isHdrEnabled 를 부르면 게임이 멈췄다
-- (두 번 모두 boot_mark 의 마지막 줄이 'HDR 읽기 시작', 바로 뒤에 REFramework 의 D3D12 다시 잡기).
-- 그래서 2초마다 묻지 않고, 내 캐릭터가 필드에 있을 때 옷장 창을 열 때만 묻는다. 그 밖에는 마지막으로 읽은 값(settings.hdr_last_game)을 쓴다.
function CH.hdr_game()
    local fr = CH.lang and CH.lang.fr or 0
    if fr - (CH.hdr.last_fr or -100) > 2 then CH.hdr.want = true end
    CH.hdr.last_fr = fr
    if CH.hdr.game == nil and type(settings.hdr_last_game) == "boolean" then CH.hdr.game = settings.hdr_last_game end
    if not CH.hdr.want or CH.pstate ~= "캐릭터 준비 완료" then return CH.hdr.game end
    CH.hdr.want = false
    local v, how = nil, nil
    pcall(function()
        local td = sdk.find_type_definition("app.OptionUtil")
        local m = td and td:get_method("isHdrEnabled")
        if m then v = m:call(nil); how = "app.OptionUtil.isHdrEnabled" end
    end)
    if type(v) ~= "boolean" then
        v = nil
        pcall(function()
            local td = sdk.find_type_definition("via.render.Renderer")
            local m = td and td:get_method("get_HDRMode")
            if m then v = m:call(nil); how = "via.render.Renderer.HDRMode" end
        end)
        if type(v) ~= "boolean" then v = nil end
    end
    local key = tostring(v) .. ":" .. tostring(how)
    if CH.hdr.said ~= key then
        CH.hdr.said = key
        if CH.T then CH.T("HDR: 게임 HDR 출력 = " .. tostring(v) .. " (" .. tostring(how) .. ")") end
    end
    if type(v) == "boolean" then
        CH.hdr.game = v
        if settings.hdr_last_game ~= v then settings.hdr_last_game = v; CH.sc_save = os.clock() end
    end
    return CH.hdr.game
end
-- 프레임마다 한 번: 지금 낮출지, 얼마나
function CH.hdr_tick()
    local mode = settings.hdr_dim or "auto"
    local on = false
    if mode == "on" then on = true elseif mode == "auto" then on = CH.hdr_game() == true end
    local sv, vv = CH.hdr_vals()
    local sat, k = 1 - sv / 100, 1 - vv / 100
    if sat ~= CH.hdr.sat or k ~= CH.hdr.k then CH.hdr.cache = {} end
    CH.hdr.sat, CH.hdr.k = sat, k
    CH.hdr.on = on and (sv > 0 or vv > 0)
end
-- 색 하나 (0xAABBGGRR): 같은 밝기의 회색 쪽으로 채도를 줄인 뒤 밝기 배율을 곱함. 투명도는 그대로
function CH.hdr_cc(c)
    if not CH.hdr.on or math.type(c) ~= "integer" then return c end
    local hit = CH.hdr.cache[c]
    if hit then return hit end
    local r, g, b = c & 0xFF, (c >> 8) & 0xFF, (c >> 16) & 0xFF
    local lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
    local sat, k = CH.hdr.sat, CH.hdr.k
    local function f(x) return math.max(0, math.min(255, math.floor((lum + (x - lum) * sat) * k + 0.5))) end
    local o = (c & 0xFF000000) | (f(b) << 16) | (f(g) << 8) | f(r)
    CH.hdr.cache[c] = o
    return o
end
-- 그리기 목록: 색으로 보이는 인자(알파가 있는 정수)만 바꿔서 넘김
function CH.hdr_dl(d)
    if not CH.hdr.on or d == nil then return d end
    return setmetatable({}, { __index = function(_, k)
        return function(_, ...)
            local n = select("#", ...)
            local a = { ... }
            for i = 1, n do
                local v = a[i]
                if math.type(v) == "integer" and v > 0xFFFFFF then a[i] = CH.hdr_cc(v) end
            end
            return d[k](d, table.unpack(a, 1, n))
        end
    end })
end
-- (아래 imgui 대리보다 앞에 두므로 원래 imgui 에 직접 넣는다)
-- 옷장 창의 기본 색 (REFramework 기본 모양 기준): 글자·입력 칸·체크·막대·버튼·머리줄·제목줄. 창 바탕(투명도 설정)은 건드리지 않음
CH.hdr_base = {
    { 0, 0xFFFFFFFF }, { 1, 0xFF808080 }, { 7, 0xFF403536 }, { 8, 0xFF4F4E4C }, { 9, 0xFF8C8C8C },
    { 10, 0xFF404040 }, { 11, 0xFF8C8C8C }, { 12, 0xFF404040 },
    { 18, 0xFF8C8C8C }, { 19, 0xFFE0853D }, { 20, 0xFFFA9642 },
    { 21, 0xFF363433 }, { 22, 0xFF4F4E4C }, { 23, 0xFF8C8C8C }, { 24, 0xFF363433 }, { 25, 0xFF4F4E4C }, { 26, 0xFF8C8C8C },
}
function CH.hdr_push()
    if not CH.hdr.on then return 0 end
    local n = 0
    for _, e in ipairs(CH.hdr_base) do if pcall(_G.imgui.push_style_color, e[1], CH.hdr_cc(e[2])) then n = n + 1 end end
    return n
end
local imgui = (function()
    local P = setmetatable({}, { __index = function(_, k) return _G.imgui[k] end })
    for _, k in ipairs({ "text", "text_colored", "button", "small_button", "checkbox", "set_tooltip", "tree_node", "selectable", "menu_item",
        "begin_menu", "collapsing_header", "calc_text_size", "radio_button", "text_wrapped", "bullet_text", "combo", "slider_int", "slider_float", "input_text" }) do
        P[k] = function(a, ...) return _G.imgui[k](CH.Lw(a), ...) end
    end
    P.begin_window = function(a, ...)
        if type(a) == "string" and not a:find("#", 1, true) then return _G.imgui.begin_window(CH.Lw(a) .. "###" .. a, ...) end
        return _G.imgui.begin_window(a, ...)
    end
    -- HDR 색 낮추기 (2026-12-20): 옷장 창이 쓰는 색은 모두 여기를 거쳐 CH.hdr_cc 로 바뀐다 (낮추지 않을 때는 그대로)
    P.text_colored = function(a, c, ...) return _G.imgui.text_colored(CH.Lw(a), CH.hdr_cc(c), ...) end
    P.push_style_color = function(i, c, ...) return _G.imgui.push_style_color(i, CH.hdr_cc(c), ...) end
    P.get_window_draw_list = function() return CH.hdr_dl(_G.imgui.get_window_draw_list()) end
    P.get_foreground_draw_list = function() return CH.hdr_dl(_G.imgui.get_foreground_draw_list()) end
    return P
end)()
-- 지금 다루는 캐릭터의 몸: "f" 여성(ch03, Female 폴더) / "m" 남성(ch02, Male 폴더). 카탈로그는 그 몸에 맞는 외형만 읽는다.
-- (2026-12-16: 남성 몸 쪽은 게임에서 남성 캐릭터로 확인하기 전의 코드다. 여성 몸일 때의 동작은 이전과 같다.)
function CH.pre() return CH.sex == "m" and "ch02" or "ch03" end
-- 없는 파일 막기 (2026-12-17): 동기화가 '게임이 읽을 수 없는 파일'로 판단해 카탈로그에 적어 둔 경로(missing_files)는 게임에 요청하지 않는다.
-- (없는 파일을 요청하면 게임의 불러오기가 끝나지 않을 수 있다. 리소스·설정·프리팹을 여는 모든 지점이 이 함수를 거친다.)
function CH.miss(path)
    if type(path) ~= "string" or not (CH.missing and CH.missing[path]) then return false end
    CH.miss_said = CH.miss_said or {}
    if not CH.miss_said[path] then
        CH.miss_said[path] = true
        if CH.T then CH.T("없는 파일로 적혀 있어 요청하지 않음: " .. path) end
    end
    return true
end
function CH.sexdir() return CH.sex == "m" and "Male" or "Female" end   -- rt = 지금 묶여 있는 캐릭터 (실행 중에만)
-- 추적 기록 (개발용, 무한 로딩 조사): 옷장이 게임에 손대는 모든 지점과 상태 변화를 시간순으로 파일에 남긴다.
-- 한 줄마다 파일을 닫으므로 게임이 멈추거나 꺼져도 마지막 줄까지 남는다. reframework/data/wardrobe/trace.log
CH.tr_n = 0
function CH.T(msg)
    if CH.trace_off then return end   -- 디버깅 탭의 '추적 기록 남기기'를 끈 경우
    local f = io.open("wardrobe/trace.log", "a")
    if not f then return end
    CH.tr_n = CH.tr_n + 1
    f:write(string.format("%10.3f %s\n", os.clock(), tostring(msg)))
    f:close()
end
do
    -- 파일이 커지면 새로 시작 (지난 실행 몇 번은 남도록 2MB 까지)
    local f = io.open("wardrobe/trace.log", "r")
    local big = false
    if f then big = (f:seek("end") or 0) > 2000000; f:close() end
    if big then local w = io.open("wardrobe/trace.log", "w"); if w then w:close() end end
    CH.T("==================== 스크립트 읽기 시작 (" .. os.date("!%Y-%m-%d %H:%M:%S") .. " UTC)")
end
-- 설정 파일 나누기 (2026-12-18): 설정을 종류별로 파일 네 개에 나눠 저장한다. 코드의 나머지는 지금처럼 settings 표 하나만 본다.
--   settings.json = 설정 탭의 값(화면·일반·색 …)과 아래 목록에 없는 나머지
--   outfits.json  = 외형 탭의 상태: 캐릭터별 고른 외형·애드온·피부·색·머리카락·재질 숨김, 복사해 둔 구성
--   presets.json  = 프리셋
--   debug.json    = 디버깅 탭의 값과 창에 없는 개발용 스위치
CH.sfile = { order = { "settings", "outfits", "presets", "debug" }, last = {}, of = {},
    path = { settings = SETTINGS_PATH, outfits = "wardrobe/outfits.json", presets = "wardrobe/presets.json", debug = "wardrobe/debug.json" } }
for _, k in ipairs({ "sel", "sel_names", "addons", "hair", "mat_vis", "item_skin", "skin_tone", "sc_custom", "sc_def", "chars", "clip", "addon_main_mat", "skin", "face_skin" }) do CH.sfile.of[k] = "outfits" end
CH.sfile.of.presets = "presets"
for _, k in ipairs({ "trace", "trace_probe", "remote", "pair_prefab", "pair_modpfb", "pair_noseries", "pair_netfix", "pair_hook", "title_pfb",
    "use_meshsetting", "use_meshsetting2", "stage_mode", "stage_fresh", "stage_delay", "warm_mode", "warm_outfit", "startup_delay", "start_mode",
    "scan_watch", "sc_diag", "same_slot_rechain", "same_slot_keep", "direct", "vanilla_physics", "tone_fit_ui" }) do CH.sfile.of[k] = "debug" end
-- 나뉜 파일을 모두 읽어 표 하나로 돌려준다. 나누기 전의 통짜 settings.json 도 그대로 읽힌다.
-- 두 번째 값: 나누기 전 형식이었는지 (settings.json 에 다른 파일 몫의 값이 있고 그 파일은 아직 없음)
function CH.settings_read()
    local got, all, old = {}, {}, false
    for _, name in ipairs(CH.sfile.order) do
        local t = json.load_file(CH.sfile.path[name])
        if type(t) == "table" then got[name] = t end
    end
    for _, name in ipairs(CH.sfile.order) do
        for k, v in pairs(got[name] or {}) do
            local own = CH.sfile.of[k] or "settings"
            if own == name then
                all[k] = v
            elseif name == "settings" and not got[own] then
                all[k] = v; old = true      -- 나누기 전 형식: 그 파일이 생기기 전까지만 여기 값을 쓴다
            end
        end
    end
    return all, old, got.settings
end
local function save_settings()
    if settings_frozen then return end
    local p = CH.rt.id and type(settings.chars) == "table" and settings.chars[CH.rt.id]
    if p then for _, k in ipairs(CH.keys) do p[k] = settings[k] end end   -- 지금 캐릭터 칸이 작업용 표를 가리키게
    local parts = {}
    for _, name in ipairs(CH.sfile.order) do parts[name] = {} end
    for k, v in pairs(settings) do parts[CH.sfile.of[k] or "settings"][k] = v end
    for _, name in ipairs(CH.sfile.order) do
        -- 내용이 지난번에 쓴 것과 같으면 그 파일은 다시 쓰지 않는다 (비교를 못 하면 그냥 쓴다)
        local oks, str = pcall(function() return json.dump_string(parts[name]) end)
        if not (oks and type(str) == "string") then str = nil end
        if str == nil or CH.sfile.last[name] ~= str then
            json.dump_file(CH.sfile.path[name], parts[name])
            CH.sfile.last[name] = str
        end
    end
end
do
    local s, old, raw = CH.settings_read()
    for k, v in pairs(s) do settings[k] = v end
    if old then
        -- 나누기 전 형식을 처음 만났을 때: 원래 파일을 그대로 한 벌 남겨 두고 바로 나눠 쓴다
        if json.load_file("wardrobe/settings_before_split.json") == nil then pcall(json.dump_file, "wardrobe/settings_before_split.json", raw) end
        save_settings()
        CH.T("설정 파일을 종류별로 나눠 저장함 (settings / outfits / presets / debug). 원래 파일은 settings_before_split.json")
    end
end
-- 게임 표시 언어 번호 → 옷장 언어. 표가 없는 언어는 영어 표가 있으면 영어, 없으면 한국어. 못 읽으면 nil
function CH.game_lang()
    local ok, v = pcall(function()
        local gs = sdk.get_native_singleton("via.gui.GUISystem")
        local td = sdk.find_type_definition("via.gui.GUISystem")
        return sdk.call_native_func(gs, td, "get_MessageLanguage")
    end)
    local n = ok and tonumber(v) or nil
    CH.lang.game_n = n
    local key = tostring(ok) .. ":" .. tostring(v)
    if CH.lang.seen_game ~= key then
        CH.lang.seen_game = key
        CH.T("언어: 게임 표시 언어 읽기 via.gui.GUISystem.MessageLanguage = " .. (ok and tostring(v) or ("오류 " .. tostring(v))))
    end
    if n == nil then return nil, nil end
    CH.lang_list()
    local c = CH.lang.of_game[n]
    if not c then c = "ko"; for _, e in ipairs(CH.lang.list) do if e.code == "en" then c = "en" end end end
    return c, n
end
-- 설정(settings.lang = "auto" | "ko" | 언어 표 이름)에 따라 언어를 정한다. 자동인데 게임 언어를 아직 못 읽으면 잠시 뒤 다시(heartbeat)
function CH.lang_apply()
    local want = settings.lang or "auto"
    local LG = CH.lang
    LG.pending = nil
    if want == "auto" then
        local g = CH.game_lang()
        LG.auto_got = g
        if not g then
            LG.tries = (LG.tries or 0) + 1
            if LG.tries < 15 then LG.pending = true; return end
            g = "en"
        end
        want = g
    end
    if want ~= LG.code or LG.tab == nil and want ~= "ko" then
        CH.lang_set(want)
        if CH.ui then CH.ui.wrap = nil end
        CH.T("언어: " .. tostring(settings.lang or "auto") .. " → " .. LG.code)
    end
end
pcall(CH.lang_apply)
-- 언어 '자동' 다시 읽기 (2026-12-20 사용자 결정): 화면 글자가 보이는 두 곳이 열릴 때마다 한 번.
--   where = "menu"(REFramework 메뉴의 옷장 칸) / "win"(옷장 창). 직전 프레임들에 그려지지 않다가 이번에 그려지면 '열림'.
--   예외: 읽은 값이 게임의 기본값(0 = 일본어)이고 헌터가 아직 게임에 들어오기 전이면, 열려 있는 동안 2초마다 다시 (CH.heartbeat).
--   (게임을 켤 때는 게임이 옵션을 읽기 전이라 기본값이 읽힘. 창을 열어 둔 채 시작하면 '열림'이 다시 오지 않기 때문)
CH.lang.fr = 0
CH.lang.seen_at = {}
function CH.lang_seen(where)
    local LG = CH.lang
    local last = LG.seen_at[where]
    LG.seen_at[where] = LG.fr
    if (settings.lang or "auto") ~= "auto" then return end
    if last == nil or LG.fr - last > 2 then
        CH.T("언어: " .. (where == "menu" and "REFramework 메뉴" or "옷장 창") .. " 열림 → 게임 표시 언어 다시 읽기")
        pcall(CH.lang_apply)
    end
end
function CH.lang_open_now()
    for _, f in pairs(CH.lang.seen_at) do if CH.lang.fr - f <= 2 then return true end end
    return false
end

---------------------------------------------------------------- 카탈로그
local items_by_id, tree_by_part, addons_by_key, part6_by_name = {}, {}, {}, {}
-- 애드온 옵션: 원본 모드 폴더 하나 = 옵션 하나 (여러 부위에 걸칠 수 있음)
local opt_info = {}
local pending_preload = {}  -- 켜진 애드온 옵션 중 미리 로딩할 것    -- [opt] = { name, parts = {p,...}, group = {opt,...} | nil }
local catalog_msg = ""
local function opt_of(it) return (it.id:gsub("/%d$", "")) end

-- 같은 부위의 같은 파일 종류를 바꾸는 옵션끼리 한 그룹(최대 1개 켜짐)
local function build_addon_groups()
    local by_pkg = {}
    for opt, info in pairs(opt_info) do
        by_pkg[info.pkg] = by_pkg[info.pkg] or {}
        table.insert(by_pkg[info.pkg], opt)
    end
    for _, opts in pairs(by_pkg) do
        table.sort(opts)
        local parent = {}
        local function find(x) while parent[x] ~= x do parent[x] = parent[parent[x]]; x = parent[x] end return x end
        for _, o in ipairs(opts) do parent[o] = o end
        local owner = {}
        for _, o in ipairs(opts) do
            local info = opt_info[o]
            local keys = {}
            for t in pairs(info.targets) do keys[#keys + 1] = t end
            if info.manual then keys[#keys + 1] = "manual:" .. info.manual end
            for _, t in ipairs(keys) do
                if owner[t] then parent[find(o)] = find(owner[t]) else owner[t] = o end
            end
        end
        local comps = {}
        for _, o in ipairs(opts) do
            local r = find(o)
            comps[r] = comps[r] or {}
            table.insert(comps[r], o)
        end
        for _, list in pairs(comps) do
            for _, o in ipairs(list) do opt_info[o].group = (#list > 1) and list or nil end
        end
    end
end

-- 예전 설정(부위별 애드온 id)을 옵션 키로 옮김
local function migrate_addons(t)
    if type(t) ~= "table" then return {} end
    local r = {}
    for k, v in pairs(t) do
        if v then
            local it = items_by_id[k]
            r[(it and it.kind ~= "main") and opt_of(it) or k] = true
        end
    end
    return r
end

local set_tree = { children = {}, order = {}, sets = {} }
local outfit_sets = {}   -- 세트 적용용: { label, source, parts = { [부위] = 첫 메인 외형 } }
local function load_catalog()
    items_by_id, tree_by_part, addons_by_key, part6_by_name, opt_info = {}, {}, {}, {}, {}
    outfit_sets = {}
    set_tree = { children = {}, order = {}, sets = {} }
    local set_by_key = {}
    local c = json.load_file(CATALOG_PATH)
    if type(c) ~= "table" or type(c.items) ~= "table" then
        catalog_msg = "catalog.json 을 읽지 못했습니다"
        return
    end
    -- 게임 원본 '기본 몸'(6번 부위) 파일이 있는 방어구 (동기화가 게임 pak 을 보고 적어 둔 것). 없으면 nil = 모름
    CH.vanilla6 = type(c.vanilla6) == "table" and c.vanilla6 or nil
    CH.missing = {}
    CH.cat_game = type(c.game) == "string" and c.game or nil           -- 마지막 동기화 때의 게임 판 (CH.run_gate)
    CH.cat_newer = type(c.newer_ver) == "table" and next(c.newer_ver) ~= nil   -- 게임이 읽는 파일 버전이 올라 사본을 쓸 수 없음
    if type(c.missing_files) == "table" then for _, mp in ipairs(c.missing_files) do CH.missing[mp] = true end end
    -- 지금 캐릭터의 몸에 맞는 외형만 쓴다 (sex = "m" 은 남성 몸용, 없으면 여성 몸용). 몸이 바뀌면 다시 읽는다.
    do
        local keep = {}
        for _, it in ipairs(c.items) do
            if (it.sex == "m") == (CH.sex == "m") then keep[#keep + 1] = it end
        end
        c.items = keep
        CH.cat_sex = CH.sex
    end
    local n = 0
    for _, it in ipairs(c.items) do
        items_by_id[it.id] = it
        if it.kind == "main" and it.part >= 1 and it.part <= 5 then
            -- 세트 = 같은 메뉴 경로에 있는 메인 외형 묶음. 부위별 외형 메뉴와 같은 기준이라, 같은 이름의 메뉴에 항목을 더하는
            -- 다른 모드(패치·추가 옵션 등)도 한 세트로 합친다. 부위별 첫 항목은 항목이 가장 많은 모드(본체)의 것 → 아래에서 정렬
            -- set_menu (2026-12-26): 부위마다 메뉴 묶음을 나눠 둔 모드는 그 위쪽 묶음이 한 세트 (변환기 mark_sets 가 구조로 판단)
            local smenu = it.set_menu or it.menu or {}
            local mlabel = table.concat(smenu, " › ")
            local skey = mlabel
            local set = set_by_key[skey]
            if not set then
                set = { label = mlabel, source = it.source or "", parts = {}, n = 0, by_source = {}, sources = {} }
                set_by_key[skey] = set
                outfit_sets[#outfit_sets + 1] = set
                -- 메뉴 경로대로 세트 트리 (마지막 조각이 세트 이름)
                local segs = smenu
                local nd = set_tree
                for si = 1, #segs - 1 do
                    local sg = segs[si]
                    if not nd.children[sg] then nd.children[sg] = { children = {}, order = {}, sets = {} }; nd.order[#nd.order + 1] = sg end
                    nd = nd.children[sg]
                end
                set.short = segs[#segs] or mlabel
                nd.sets[#nd.sets + 1] = set
            end
            if not set.parts[it.part] then set.parts[it.part] = it; set.n = set.n + 1
            elseif it.set_rank and it.set_rank < (set.parts[it.part].set_rank or 1e9) then set.parts[it.part] = it end   -- 모드 메뉴의 첫 번째 것
            local sname = it.source or ""
            if not set.by_source[sname] then set.by_source[sname] = 0; set.sources[#set.sources + 1] = sname end
            set.by_source[sname] = set.by_source[sname] + 1
            set.all = set.all or {}
            set.all[it.part] = set.all[it.part] or {}
            table.insert(set.all[it.part], it)
            local node = tree_by_part[it.part] or { children = {}, order = {}, items = {} }
            tree_by_part[it.part] = node
            for _, seg in ipairs(it.menu or {}) do
                if not node.children[seg] then
                    node.children[seg] = { children = {}, order = {}, items = {} }
                    table.insert(node.order, seg)
                end
                node = node.children[seg]
            end
            table.insert(node.items, it)
            n = n + 1
        elseif it.kind ~= "main" then
            for _, ag in ipairs(it.addon_groups or { it.addon_group or "" }) do
                local key = ag .. "#" .. it.part
                addons_by_key[key] = addons_by_key[key] or {}
                table.insert(addons_by_key[key], it)
            end
            local opt = opt_of(it)
            it.opt = opt
            -- 텍스처 옵션 (2026-12-27): 같은 텍스처를 바꾸는 옵션끼리 하나만. 부위·메뉴가 달라도 같은 모드 안에서 견준다
            if type(it.tex) == "table" and type(it.tex_for) == "table" then
                it._tex_for = {}
                for _, mid in ipairs(it.tex_for) do it._tex_for[mid] = true end
            end
            local info = opt_info[opt] or { name = it.name, pkg = it._tex_for and ("tex:" .. tostring(it.source)) or it.addon_group or "", parts = {}, targets = {}, need = it.tex_need }
            opt_info[opt] = info
            table.insert(info.parts, it.part)
            for k in pairs(it.files or {}) do info.targets[it.part .. ":" .. k] = true end
            for _, r in ipairs(it._tex_for and it.tex.files or {}) do info.targets["tex:" .. r:lower()] = true end
            if it.exclusive_group then info.manual = it.exclusive_group end
        elseif it.part == 6 then
            part6_by_name[(it.addon_group or "") .. "#" .. it.name] = it
        end
    end
    -- 외형별 보정 데이터 (카탈로그를 다시 만들어도 유지): item_overrides.json = { [item id] = { hide_materials = {...} } }
    -- 동기화로 항목 id 가 바뀐 경우(버전이 빠진 이름 등) 저장된 설정을 새 id 로 옮긴다
    local al, optal = c.aliases or {}, {}
    for k, v in pairs(al) do optal[(k:gsub("/%d$", ""))] = (v:gsub("/%d$", "")) end
    local function A(id) if type(id) ~= "string" then return id end return al[id] or optal[id] or id end
    local moved = 0
    local function mv_vals(t) if type(t) ~= "table" then return end
        for k, v in pairs(t) do local nv = A(v); if nv ~= v then t[k] = nv; moved = moved + 1 end end end
    local function mv_keys(t) if type(t) ~= "table" then return t end
        local r = {}
        for k, v in pairs(t) do local nk = A(k); if nk ~= k then moved = moved + 1 end; r[nk] = v end
        return r end
    if next(al) then
        mv_vals(settings.sel)
        settings.addons = mv_keys(settings.addons)
        settings.hair = mv_keys(settings.hair)
        settings.mat_vis = mv_keys(settings.mat_vis)
        for _, pr in pairs(settings.presets or {}) do mv_vals(pr.sel); pr.addons = mv_keys(pr.addons) end
        for _, cp in pairs(type(settings.chars) == "table" and settings.chars or {}) do
            if type(cp) == "table" then mv_vals(cp.sel); cp.addons = mv_keys(cp.addons); cp.hair = mv_keys(cp.hair); cp.item_skin = mv_keys(cp.item_skin) end
        end
        if type(settings.clip) == "table" then mv_vals(settings.clip.sel); settings.clip.addons = mv_keys(settings.clip.addons); settings.clip.hair = mv_keys(settings.clip.hair); settings.clip.item_skin = mv_keys(settings.clip.item_skin) end
        if moved > 0 then save_settings() end
    end
    local ov = json.load_file("wardrobe/item_overrides.json")
    if type(ov) == "table" then
        for id, o in pairs(ov) do
            local it = items_by_id[A(id)]
            if it and type(o) == "table" then for k, v in pairs(o) do it[k] = v end end
        end
    end
    -- 여러 모드가 합쳐진 세트: 항목이 가장 많은 모드를 본체로 보고, 부위별 목록에서 본체 항목을 앞에 둔다
    for _, set in ipairs(outfit_sets) do
        if #set.sources > 1 then
            local main_src, best = set.sources[1], -1
            for _, sn in ipairs(set.sources) do
                if set.by_source[sn] > best then main_src, best = sn, set.by_source[sn] end
            end
            for p2, list in pairs(set.all or {}) do
                local a, b = {}, {}
                for _, it2 in ipairs(list) do if (it2.source or "") == main_src then a[#a + 1] = it2 else b[#b + 1] = it2 end end
                for _, it2 in ipairs(b) do a[#a + 1] = it2 end
                set.all[p2] = a
                set.parts[p2] = a[1]
            end
            set.source = main_src .. string.format(" 외 %d", #set.sources - 1)
        end
    end
    -- 목록은 모두 같은 규칙의 이름순: 대소문자 구분 없이, 숫자는 수로 비교한다 (2 < 10).
    -- 세트 목록과 부위별 목록이 같은 순서로 보이게 둘 다 이 규칙을 쓴다. (2026-12-16: 부위별 목록만 카탈로그 순서 그대로여서 세트 목록과 순서가 달랐다)
    local function nkey(v) return (tostring(v or ""):lower():gsub("%d+", function(d) return ("0"):rep(math.max(0, 12 - #d)) .. d end)) end
    local function nlt(x, y)
        local a, b = nkey(x), nkey(y)
        if a ~= b then return a < b end
        return tostring(x or "") < tostring(y or "")
    end
    local function sort_sets(nd)
        table.sort(nd.order, nlt)
        table.sort(nd.sets, function(x, y) return nlt(x.short or "", y.short or "") end)
        for _, ch in pairs(nd.children) do sort_sets(ch) end
    end
    sort_sets(set_tree)
    table.sort(outfit_sets, function(x, y) return nlt(x.label, y.label) end)
    local function sort_part(nd)
        table.sort(nd.order, nlt)
        table.sort(nd.items, function(x, y)
            local a, b = x.name or "", y.name or ""
            if a ~= b then return nlt(a, b) end
            return tostring(x.id or "") < tostring(y.id or "")
        end)
        for _, ch in pairs(nd.children) do sort_part(ch) end
    end
    for _, nd in pairs(tree_by_part) do sort_part(nd) end
    -- 예전에 외형으로 골라 둔 것이 이제 애드온이면(덧붙는 조각, 2026-12-26) 그 부위의 선택을 비운다
    local function drop_addon_sel(t)
        for p, id in pairs(type(t) == "table" and t or {}) do
            local si = items_by_id[id]
            if si and si.kind ~= "main" then t[p] = nil end
        end
    end
    drop_addon_sel(settings.sel)
    for _, pr in pairs(settings.presets or {}) do drop_addon_sel(pr.sel) end
    for _, cp in pairs(type(settings.chars) == "table" and settings.chars or {}) do if type(cp) == "table" then drop_addon_sel(cp.sel) end end
    build_addon_groups()
    settings.addons = migrate_addons(settings.addons)
    for _, pr in pairs(settings.presets or {}) do pr.addons = migrate_addons(pr.addons) end
    for _, cp in pairs(type(settings.chars) == "table" and settings.chars or {}) do
        if type(cp) == "table" and cp.addons then cp.addons = migrate_addons(cp.addons) end
    end
    local ng = 0
    for _, info in pairs(opt_info) do if info.group and info.group[1] then ng = ng + 1 end end
    CH.cat_n, CH.cat_synced = n, c.synced
    catalog_msg = string.format("외형 %d개 로드 (애드온 옵션 중 그룹 소속 %d개)%s", n, ng,
        c.synced and ("  · 동기화 " .. c.synced) or "")
end
do local t0 = os.clock(); load_catalog(); perf.catalog = (os.clock() - t0) * 1000 end
-- 다루는 몸이 바뀌었을 때(여성 캐릭터 ↔ 남성 캐릭터): 바꿔 둔 프리팹 경로를 되돌리고, 그 몸의 외형 목록으로 다시 읽는다
function CH.sex_switch(to)
    if to ~= "f" and to ~= "m" or to == CH.sex then return end
    local P = CH.pair
    if P then
        pcall(function() if CH.pair_slots_restore then CH.pair_slots_restore() end end)   -- 지금 몸의 방어구 목록에 바꿔 둔 경로를 먼저 되돌린다
        P.inst, P.pending, P.force, P.bounce, P.hasslot = {}, nil, {}, {}, {}
        P.slots, P.badslot, P.badpfb, P.pfx = {}, {}, {}, {}   -- 방어구 목록이 몸마다 따로라서, 자리 기록은 몸이 바뀌면 처음부터
        P.nat, P.nat_obj, P.nopair, P.tries, P.forced_n, P.gaveup, P.req, P.use_live = nil, nil, nil, {}, {}, nil, nil, nil
    end
    CH.sex = to
    load_catalog()
    if CH.T then CH.T("몸이 바뀜 → " .. (to == "m" and "남성" or "여성") .. " 몸용 외형 목록으로 다시 읽음") end
end

-- 옵션 켜기/끄기: 켤 때 같은 그룹의 다른 옵션은 끔
local function set_addon(opt, on)
    CH.act_cache = nil   -- 켠 애드온 목록을 바로 다시 세게 (잠깐 옛 조합으로 보고 한 번 더 끼우던 것, 2026-12-26)
    if on then
        -- 켜는 순간 애드온 파일을 미리 로딩 (get_holder 는 아래에서 정의되므로 지연 호출)
        pending_preload[#pending_preload + 1] = opt
        local info = opt_info[opt]
        for _, o in ipairs(info and info.group or {}) do settings.addons[o] = nil end
        settings.addons[opt] = true
        -- 재질 애드온의 텍스처를 바꾸는 옵션: 그 재질 애드온이 하나도 켜져 있지 않으면 함께 켠다 (켜지 않으면 보이는 것이 없다)
        local need = info and info.need
        if type(need) == "table" and #need > 0 then
            local any = false
            for _, o in ipairs(need) do if settings.addons[o] then any = true end end
            if not any and opt_info[need[1]] then CH.set_addon(need[1], true) end
        end
    else
        settings.addons[opt] = nil
        -- 재질 애드온의 텍스처 옵션을 끄면 그 재질 애드온도 끈다: 켤 때 함께 켰으므로, 끄면 원래 모습으로 돌아가야 한다 (2026-12-27 사용자)
        local info = opt_info[opt]
        for _, x in ipairs(info and info.need or {}) do if settings.addons[x] then CH.set_addon(x, false) end end
        -- 이 애드온이 있어야 보이는 텍스처 옵션도 함께 끈다
        for o, inf in pairs(opt_info) do
            if settings.addons[o] and type(inf.need) == "table" and #inf.need > 0 then
                local any = false
                for _, x in ipairs(inf.need) do if settings.addons[x] then any = true end end
                if not any then settings.addons[o] = nil end
            end
        end
    end
end

CH.set_addon = set_addon

---------------------------------------------------------------- 리소스
local RES_TYPES = {
    mesh = "via.render.MeshResource",
    mdf2 = "via.render.MeshMaterialResource",
    tex = "via.render.TextureResource",
    chain2 = "via.motion.Chain2Resource",
    clsp = "via.character.CollisionShapePresetResource",
    jcns = "via.motion.JointConstraintsResource",
}
local res_cache, res_fail = {}, {}
local FRESH = 3.0                         -- 새로 만든 리소스로 보는 시간(초)
local function is_fresh(path)
    local c = path and res_cache[path]
    return c ~= nil and (os.clock() - c.t) < FRESH
end
-- 예비 경로: 재질이 끝내 준비되지 않는 경우(그 세션에서 텍스처 경로가 걸린 경우)에 같은 내용을 새 경로에 복사해 다시 시도한다
local mdf2_alias = {}      -- [원래 재질 경로] = 예비 재질 경로 (이 세션 동안만)
local alias_failed = {}    -- [원래 재질 경로] = 실패 사유
local alias_log = {}       -- 진단용 기록
local alias_n = 0
local function get_holder(path, kind)
    if not path then return nil end
    local c = res_cache[path]
    if c then return c.holder end
    if res_fail[path] then return nil end
    if CH.miss(path) then res_fail[path] = "없는 파일 (동기화가 판단)"; return nil end
    local rtype = RES_TYPES[kind] or "via.Resource"
    local real = (kind == "mdf2" and mdf2_alias[path]) or path
    CH.T("리소스 만들기 시작 [" .. tostring(kind) .. "] " .. tostring(real))
    local ok, r = pcall(sdk.create_resource, rtype, real)
    if not ok or r == nil then ok, r = pcall(sdk.create_resource, "via.Resource", real) end
    CH.T("리소스 만들기 끝 " .. ((ok and r ~= nil) and "성공" or "실패"))
    CH.rm_until = os.clock() + 6   -- 이 뒤 6초 동안 게임의 리소스 관리자가 '불러오는 중'인지 매 프레임 본다
    CH.rm_idle = 0                 -- 불러오는 중이 아닌 프레임이 연달아 몇 번이었는지 (새로 만들면 처음부터)
    if not ok or r == nil then
        res_fail[path] = "create_resource 실패"
        return nil
    end
    r = r:add_ref()
    local h
    for _, f in ipairs({
        function() return r:create_holder(rtype .. "Holder") end,
        function() return r:create_holder_global(rtype .. "Holder") end,
        function() return r:create_holder("via.ResourceHolder") end,
    }) do
        local okh, hh = pcall(f)
        if okh and hh ~= nil then h = hh break end
    end
    if not h then
        res_fail[path] = "holder 생성 실패"
        pcall(function() r:release() end)
        return nil
    end
    pcall(function() h:add_ref() end)
    res_cache[path] = { res = r, holder = h, t = os.clock() }
    if CH.used_mark then CH.used_mark("used_paths", path) end   -- (2026-12-20) 이번 실행에서 게임에 불러오게 한 경로: 동기화가 미룰 모드를 고르는 데 씀 (CH.run_worn)
    return h
end
local function read_file(p)
    local f = io.open(p, "rb")
    if not f then return nil end
    local d = f:read("a"); f:close()
    return d
end
local function write_file(p, d)
    local f = io.open(p, "wb")
    if not f then return false end
    f:write(d); f:close()
    return true
end
local function u16(str) return (str:gsub(".", "%0\0")) end
local ALIAS_B36 = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"
-- 재질 파일과 그 재질이 쓰는 전용 텍스처(W??/S?? 구역)를 새 구역(R??)에 복사하고, 복사본 재질이 그 사본들을 가리키게 한다.
-- 성공하면 예비 재질 경로. (구역 코드는 세션마다 R00 부터 다시 쓰므로 파일이 계속 쌓이지 않는다. 동기화가 지운다.)
local function make_alias(path)
    if not path then return nil, "경로 없음" end
    if mdf2_alias[path] then return mdf2_alias[path] end
    if not path:find("^Art/Model/Character/wardrobe/") then return nil, "옷장 재질이 아님" end
    local data = read_file("$natives/STM/" .. path .. ".45")
    if not data then return nil, "재질 파일을 읽지 못함" end
    local n = alias_n
    alias_n = alias_n + 1
    local i1, i2 = (n // 36) % 36 + 1, n % 36 + 1
    local code = "R" .. ALIAS_B36:sub(i1, i1) .. ALIAS_B36:sub(i2, i2)
    -- 재질 안의 전용 텍스처 경로 찾기 (UTF-16 문자열, 문자열의 맨 앞이 구역 코드인 것)
    local refs, seen, init = {}, {}, 1
    while true do
        local st = data:find("[WS]\0[0-9A-Z]\0[0-9A-Z]\0/\0", init)
        if not st then break end
        init = st + 2
        if st == 1 or (data:byte(st - 2) == 0 and data:byte(st - 1) == 0) then
            local chars, i = {}, st
            while i + 1 <= #data do
                local b1, b2 = data:byte(i), data:byte(i + 1)
                if b2 ~= 0 or b1 < 32 or b1 > 126 then break end
                chars[#chars + 1] = string.char(b1)
                i = i + 2
            end
            local t = table.concat(chars)
            if t:sub(-4):lower() == ".tex" and not seen[t] then seen[t] = true; refs[#refs + 1] = t end
        end
    end
    local copied, bytes = 0, 0
    for _, t in ipairs(refs) do
        local src = read_file("$natives/STM/" .. t .. ".241106027")
        if src then
            local at = code .. t:sub(4)
            if not write_file("$natives/STM/" .. at .. ".241106027", src) then return nil, "예비 텍스처를 쓰지 못함: " .. at end
            copied, bytes = copied + 1, bytes + #src
            local a, b = u16(t) .. "\0\0", u16(at) .. "\0\0"
            local pos = 1
            while true do
                local s2, e2 = data:find(a, pos, true)
                if not s2 then break end
                data = data:sub(1, s2 - 1) .. b .. data:sub(e2 + 1)
                pos = e2 + 1
            end
        end
    end
    write_file("$natives/STM/" .. code .. "/_wardrobe_alias", "wardrobe")   -- 동기화가 지워도 되는 폴더라는 표시
    local ap = "Art/Model/Character/wardrobe/_retry/" .. code .. "/" .. (path:match("([^/]+)$") or "x.mdf2")
    if not write_file("$natives/STM/" .. ap .. ".45", data) then return nil, "예비 재질을 쓰지 못함" end
    mdf2_alias[path] = ap
    alias_log[#alias_log + 1] = string.format("%s → %s (텍스처 %d장, %.0fMB)", path, ap, copied, bytes / 1048576)
    return ap
end
---------------------------------------------------------------- 외형별 몸 피부 고르기
-- 동기화가 모드들에서 찾아 둔 몸 피부 목록(wardrobe/skins.json) 중 하나를 외형마다 고를 수 있다.
-- 고르면 그 외형 재질의 사본을 만들어, 몸 피부 텍스처 경로만 고른 피부의 구역으로 바꾼다 (구역 코드 3글자만 바뀌므로 길이가 같다).
local skin_lib, skin_by_code, skin_lib_stamp = {}, {}, nil
local SKIN_DIR = "Model/Character/ch03/CommonTextures/skin/"
local function load_skins(stamp)
    if skin_lib_stamp == stamp then return end
    skin_lib_stamp = stamp
    skin_lib, skin_by_code = {}, {}
    CH.addon_lib, CH.addon_by_id, CH.addon_uses_cache = {}, {}, {}
    local d = json.load_file("wardrobe/skins.json")
    -- 다른 모드의 텍스처를 바꾸는 애드온 (동기화가 찾아 둔 것. 피부 탭의 '애드온' 칸)
    if type(d) == "table" and type(d.addons) == "table" then
        for _, a in ipairs(d.addons) do
            if type(a.id) == "string" and type(a.code) == "string" and #a.code == 3 and type(a.files) == "table" and #a.files > 0 then
                CH.addon_lib[#CH.addon_lib + 1] = a
                CH.addon_by_id[a.id] = a
            end
        end
    end
    -- 얼굴 피부 (2026-12-20): 동기화가 찾아 둔, 얼굴 피부 그림(f_face_blend_00)을 가진 모드마다 하나. 고르면 그 얼굴 재질 사본을 끼운다
    CH.face_lib, CH.face_by_code = {}, {}
    if type(d) == "table" and type(d.faces) == "table" then
        for _, f in ipairs(d.faces) do
            if type(f.code) == "string" and #f.code == 3 and type(f.mdf2) == "string" then
                CH.face_lib[#CH.face_lib + 1] = f
                CH.face_by_code[f.code] = f
            end
        end
    end
    if type(d) == "table" and type(d.skins) == "table" then
        if type(d.dir) == "string" then SKIN_DIR = d.dir end
        for _, sk in ipairs(d.skins) do
            if type(sk.code) == "string" and #sk.code == 3 and type(sk.files) == "table" then
                skin_lib[#skin_lib + 1] = sk
                skin_by_code[sk.code] = sk
            end
        end
    end
end
local skin_variant_cache = {}   -- [재질 경로|조합 이름] = 사본 경로 / false(이 재질은 몸 피부를 안 씀, 또는 만들지 못함)
-- m = { [피부 그림 파일 이름] = 구역 코드 } (CH.skin_for 가 만든 것), key = 조합 이름. 그 그림들의 구역만 바꾼 재질 사본을 만들어 그 경로를 돌려준다.
local function skin_variant(path, m, key, am)
    if not path or type(m) ~= "table" or not key then return nil end
    load_skins(catalog_msg)
    local ck = path .. "|" .. key
    if skin_variant_cache[ck] ~= nil then return skin_variant_cache[ck] or nil end
    skin_variant_cache[ck] = false
    if not path:find("^Art/Model/Character/wardrobe/") then return nil end
    local data = read_file("$natives/STM/" .. path .. ".45")
    if not data then return nil end
    local n = 0
    for fname, code in pairs(m) do
        local tail = u16("/" .. SKIN_DIR .. fname) .. "\0\0"
        local pos = 1
        while true do
            local s2, e2 = data:find(tail, pos, true)
            if not s2 then break end
            -- 바로 앞 3글자(6바이트)가 구역 코드이고, 그 앞이 문자열의 시작일 때만 바꾼다
            if s2 > 6 and (s2 == 7 or (data:byte(s2 - 8) == 0 and data:byte(s2 - 7) == 0)) then
                data = data:sub(1, s2 - 7) .. u16(code) .. data:sub(s2)
                n = n + 1
            end
            pos = e2 + 1
        end
    end
    -- 텍스처 애드온: am = { [경로의 앞 3글자 뒤(구역 코드 다음 부분)] = 애드온 구역 코드 }. 그 텍스처를 가리키는 자리의 구역만 바꾼다.
    -- (경로의 대소문자는 외형마다 다르게 적혀 있을 수 있어, 소문자로 견준다)
    if am then
        local na = 0
        local low = data:lower()   -- (구역 글자만 바뀌고 길이는 그대로라, 한 번만 만들어 두고 자리 찾는 데 쓴다)
        for rest, code in pairs(am) do
            local tail = u16(rest:lower()) .. "\0\0"
            local pos = 1
            while true do
                local s2, e2 = low:find(tail, pos, true)
                if not s2 then break end
                if s2 > 6 and (s2 == 7 or (data:byte(s2 - 8) == 0 and data:byte(s2 - 7) == 0)) then
                    data = data:sub(1, s2 - 7) .. u16(code) .. data:sub(s2)
                    na = na + 1
                end
                pos = e2 + 1
            end
        end
        -- 이 재질은 켠 애드온의 텍스처를 하나도 쓰지 않는다 → 애드온 조합 이름으로는 사본을 만들지 않는다 (부르는 쪽이 피부만 바꾼 사본을 쓴다)
        if na == 0 then return nil end
        n = n + na
    end
    if n == 0 then return nil end
    local vp = "Art/Model/Character/wardrobe/_skin/" .. key .. "/" .. path:sub(#"Art/Model/Character/wardrobe/" + 1)
    if not write_file("$natives/STM/" .. vp .. ".45", data) then return nil end
    skin_variant_cache[ck] = vp
    -- (2026-12-20) 이 재질을 쓰면 게임이 그 애드온 구역의 텍스처를 불러온다: 동기화가 그 구역을 이번 실행에는 다시 쓰지 않게 적어 둠
    for _, c in pairs(am or {}) do CH.used_mark("used_codes", c) end
    -- 이 사본이 가리켜야 하는 피부 그림 (게임이 피부를 다시 꽂았는지 알아채는 데 씀)
    CH.skin_expect = CH.skin_expect or {}
    CH.skin_expect[vp] = m
    return vp
end
-- 그 외형의 재질이 몸 피부 텍스처를 쓰는지 (피부 고르기 칸을 보여 줄지 판단).
-- 쓰면, 변환할 때 자동으로 정해진 피부의 구역 코드를 돌려준다 ("Art" = 따로 정하지 않고 게임에 설치된 피부를 그대로 씀)
local item_skin_use = {}
local function item_uses_skin(it)
    if not it or not it.files or not it.files.mdf2 then return false end
    local v = item_skin_use[it.id]
    if v == nil then
        v = false
        local data = read_file("$natives/STM/" .. it.files.mdf2 .. ".45")
        local s2 = data and data:find(u16("/" .. SKIN_DIR .. "f_body_base_ALBD.tex"), 1, true)
        if s2 and s2 > 6 then
            v = string.char(data:byte(s2 - 6), data:byte(s2 - 4), data:byte(s2 - 2))
        end
        item_skin_use[it.id] = v
    end
    return v
end
-- 사용자가 정한 '기본 피부' (settings.item_skin["*"], 캐릭터별). 외형별로 따로 고르지 않았을 때 쓴다.
-- 단, 모드가 자기 피부를 지정한 외형(변환 때 규칙으로 정해진 피부: Ver.R 계열 등)은 그 피부를 그대로 쓴다.
-- 기본 피부가 대신하는 것은 '설치돼 있던 피부를 그대로 굳혀 둔' 경우뿐이다 (그게 의도와 다른 피부일 수 있어서 만든 설정).
local function default_skin_for(zone)
    local dv = CH.skin_pick and CH.skin_pick("*") or nil
    local def = dv and dv.b or nil
    if not def or not zone or zone == def or not skin_by_code[def] then return nil end
    if zone == "Art" then return def end
    local sk = skin_by_code[zone]
    if CH.skin_is_snap(sk) then return def end
    return nil
end
local function auto_skin_label(zone)
    local def = default_skin_for(zone)
    if def then return "자동: 기본 피부 (" .. tostring(skin_by_code[def].label) .. ")" end
    if zone == "Art" then return "자동: 게임에 설치된 피부 그대로" end
    local sk = skin_by_code[zone]
    return "자동: " .. (sk and sk.label or tostring(zone))
end
-- ===== 피부 = 바탕 하나 + 색 옵션 + 광택 옵션 (2026-12-18) =====
-- 몸 피부는 그림 두 장(색 그림 ALBD, 광택·굴곡 그림 NRRO)으로 이루어진다. 피부 모드 중 두 장을 다 가진 것은 '바탕',
-- 한 장만 가진 것은 바탕 위에 덧씌우는 '옵션'이다 (모드 매니저에서 애드온으로 같이 켜는 것들). 구분은 이름이 아니라 들고 있는 그림으로 한다.
-- 저장 꼴: settings.item_skin[key] = { b = 바탕 코드, c = 색 옵션 코드, g = 광택 옵션 코드 }  (key = 외형 id, "*" = 기본 피부, "!" = 고정 여부)
-- 예전 꼴(코드 글자 하나)은 읽을 때 종류에 맞는 칸으로 옮긴다.
CH.SKIN_A, CH.SKIN_N, CH.SKIN_B = "f_body_base_ALBD.tex", "f_body_base_NRRO.tex", "f_body_blend_NRM.tex"
function CH.skin_kind(sk)
    if type(sk) ~= "table" then return nil end
    if sk.kind == "base" or sk.kind == "color" or sk.kind == "gloss" then return sk.kind end
    local a, n = false, false
    for _, f in ipairs(sk.files or {}) do if f == CH.SKIN_A then a = true elseif f == CH.SKIN_N then n = true end end
    if a and n then return "base" elseif a then return "color" elseif n then return "gloss" end
    return nil
end
-- 보기 좋은 이름 (동기화가 적어 둔 모드 이름. 없으면 예전 이름표의 뒷부분), 묶음 이름(그 피부가 들어 있던 모드)
function CH.skin_name(sk)
    if type(sk) ~= "table" then return "?" end
    if type(sk.name) == "string" and sk.name ~= "" then return sk.name end
    local lb = tostring(sk.label or sk.code)
    return lb:match(" › (.+)$") or lb
end
function CH.skin_group(sk)
    if type(sk) ~= "table" then return "" end
    if type(sk.group) == "string" then return sk.group end
    return tostring(sk.label or ""):match("^(.-) › ") or ""
end
-- 변환할 때 설치돼 있던 피부를 굳혀 둔 구역인지 (동기화가 적는 snap. 예전 목록에는 없어서 current 로 대신)
function CH.skin_is_snap(sk)
    if type(sk) ~= "table" then return false end
    if sk.snap ~= nil then return sk.snap == true end
    return sk.current == true
end
-- 같은 모드에서 나온 피부인지 (2026-12-20 사용자 결정: 옵션은 그 바탕의 다른 판이라 같은 모드의 것만 함께 씀).
-- 같은 모드 = 같은 소스(zip)이거나 같은 넥서스 번호. 이름으로 가르지 않는다.
function CH.skin_same_mod(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    local ga, gb = CH.skin_group(a), CH.skin_group(b)
    if ga ~= "" and ga == gb then return true end
    return a.modid ~= nil and tostring(a.modid) == tostring(b.modid)
end
-- 그 외형의 '원래 피부'가 무엇이고 왜 그것인지 (2026-12-20 사용자, 시안 OrigA/OrigC).
-- 돌려주는 값: 보기 좋은 이름, 까닭("rule" 모드가 정한 피부 / "mod" 같은 모드의 피부 / "snap" 변환할 때 설치돼 있던 피부 / "art" 게임에 설치된 피부), 피부.
-- 까닭은 동기화가 외형마다 적어 둔 skin_by 를 먼저 보고, 없으면(예전 목록) 구역과 출처로 가린다.
CH.SKIN_WHY = { rule = "모드가 정한 피부", mod = "같은 모드의 피부", snap = "변환할 때 설치돼 있던 피부", art = "게임에 설치된 피부" }
function CH.skin_orig(it, zone)
    if not zone or zone == "Art" then return "게임에 설치된 피부", "art", nil end
    local sk = skin_by_code[zone]
    if not sk then return tostring(zone), "art", nil end
    local by = type(it) == "table" and it.skin_by or nil
    if by ~= "mod" and by ~= "rule" then
        local src = type(it) == "table" and it.source or ""
        if CH.skin_is_snap(sk) then by = "snap"
        elseif src ~= "" and CH.skin_group(sk) == src then by = "mod"
        elseif type(it) == "table" and it.modid ~= nil and sk.modid ~= nil and tostring(it.modid) == tostring(sk.modid) then by = "mod"
        else by = "rule" end
    end
    return CH.skin_name(sk), by, sk
end
-- 외형 탭 「이 외형의 피부」에서 바탕 이름 아래에 적는 까닭 한 줄 (시안 OrigA)
function CH.skin_orig_line(it, by, sk)
    if by == "mod" then return "같은 모드(" .. tostring(type(it) == "table" and it.source or "") .. ")에 든 바탕 피부 — 모드 매니저로 이 모드를 설치했을 때와 같음" end
    if by == "rule" then return "모드가 정한 피부 — 이 모드와 함께 쓰는 피부 모드(" .. CH.skin_group(sk) .. ")" end
    if by == "snap" then return "변환할 때 설치돼 있던 피부 — 이 모드에 바탕 피부가 없어 그때 게임에 설치돼 있던 피부를 굳혀 둠" end
    return "게임에 설치된 피부 — 옷장이 바꾸지 않고 지금 설치된 피부를 그대로 씀"
end
-- 여러 줄 풍선 (줄마다 색). L = { {글, 색}, ... }. begin_tooltip 이 없으면 글만 이어 쓴 풍선.
function CH.tip_lines(L, w)
    if CH.ui.no_begin_tip == true or imgui.begin_tooltip == nil then
        local t = {}
        for _, r in ipairs(L) do t[#t + 1] = r[1] end
        CH.tip(table.concat(t, "\n"))
        return
    end
    local pushed = false
    if CH.ui.no_stylevar ~= true and imgui.push_style_var then pushed = pcall(imgui.push_style_var, 2, Vector2f.new(12, 9)) end
    local okb = pcall(imgui.begin_tooltip)
    if pushed then pcall(imgui.pop_style_var, 1) end
    if not okb then CH.ui.no_begin_tip = true; return end
    local ok, e = pcall(function()
        for _, r in ipairs(L) do imgui.text_colored(CH.ui_wrap(r[1], w or 380), r[2] or 0xFFE8E8EA) end
    end)
    pcall(imgui.end_tooltip)
    if not ok then error(e, 0) end
end
-- 실제로 쓰는 조합 (2026-12-20 사용자 결정 SkinW: 옵션은 모두 고를 수 있고 그대로 쓴다. 바탕과 다른 모드의 옵션은 경고만).
-- 돌려주는 값: 바탕, 색, 광택 (피부 표), 경고할 것 { c = 표, g = 표 } (바탕이 있을 때 그 바탕과 다른 모드인 옵션)
function CH.skin_eff(v)
    if type(v) ~= "table" then return nil, nil, nil, {} end
    local function ok(code, kind)
        local sk = code and skin_by_code[code]
        return (sk and CH.skin_kind(sk) == kind) and sk or nil
    end
    local b, c, g = ok(v.b, "base"), ok(v.c, "color"), ok(v.g, "gloss")
    local warn = {}
    if b and c and not CH.skin_same_mod(b, c) then warn.c = c end
    if b and g and not CH.skin_same_mod(b, g) then warn.g = g end
    return b, c, g, warn
end
function CH.skin_empty(v) return not (type(v) == "table" and (v.b or v.c or v.g or (type(v.a) == "table" and next(v.a) ~= nil))) end
-- ===== 텍스처 애드온 (2026-12-18) =====
-- 다른 모드의 텍스처를 바꾸는 애드온(예: Custom Addons 의 '-2- pubic hair -on-')을 옷장에서 켜고 끈다. 모드 매니저에 무엇이 켜져 있는지는 보지 않는다.
-- 끈 상태 = 변환할 때 고른 기본 텍스처. 켠 상태 = 그 외형 재질의 사본이 애드온 구역의 텍스처를 가리킴.
-- 저장: 피부와 같은 자리에 둔다. settings.item_skin[key].a = { [애드온 id] = true }  (key = 외형 id, "*" = 기본)
-- 켜고 끄기 (같은 파일을 바꾸는 애드온끼리는 하나만: 동기화가 붙여 둔 묶음 번호 set 이 같은 것)
function CH.addon_set(key, id, on)
    CH.skin_inherit(key)
    local v = CH.skin_pick(key, true)
    if type(v.a) ~= "table" then v.a = {} end
    local ad = CH.addon_by_id and CH.addon_by_id[id]
    if on and ad and ad.set then
        for oid in pairs(v.a) do
            local o = CH.addon_by_id[oid]
            if o and o.set == ad.set then v.a[oid] = nil end
        end
    end
    v.a[id] = on and true or nil
    if next(v.a) == nil then v.a = nil end
    if CH.skin_empty(v) then settings.item_skin[key] = nil end
end
-- 그 외형에 실제로 쓸 애드온. 고정이면 기본의 것, 아니면 이 외형에 따로 고른 것, 그것도 없으면 기본의 것 (피부 조합과 같은 순서).
-- 돌려주는 값: { [경로의 앞 3글자 뒤] = 구역 코드 }, 조합 이름(구역 코드를 이어 붙인 것). 켠 것이 없으면 nil
function CH.addon_for(owner_id)
    if type(settings.item_skin) ~= "table" then return nil end
    load_skins(catalog_msg)
    if not CH.addon_lib or #CH.addon_lib == 0 then return nil end
    local def, own = CH.skin_pick("*"), CH.skin_pick(owner_id)
    local use = nil
    if settings.item_skin["!"] == true and not CH.skin_empty(def) then use = def
    elseif not CH.skin_empty(own) then use = own
    else use = def end
    if type(use) ~= "table" or type(use.a) ~= "table" then return nil end
    local codes, m = {}, {}
    for id, on in pairs(use.a) do
        local ad = on and CH.addon_by_id[id]
        if ad then codes[#codes + 1] = ad.code end
    end
    if #codes == 0 then return nil end
    table.sort(codes)
    for id, on in pairs(use.a) do
        local ad = on and CH.addon_by_id[id]
        if ad then for _, rest in ipairs(ad.files) do m[rest] = ad.code end end
    end
    return m, table.concat(codes, ".")
end
-- 목록에서 켜진 것으로 보여 줄지. 텍스처 옵션은 묶음에서 아무것도 고르지 않았으면 기본(tex_base)이 켜진 것이다
-- (재질 애드온의 텍스처면 그 애드온이 켜져 있을 때만)
function CH.addon_on(ad)
    if settings.addons[ad.opt] then return true end
    if not ad.tex_base then return false end
    local info = opt_info[ad.opt]
    for _, o in ipairs(info and info.group or {}) do if settings.addons[o] then return false end end
    if type(ad.tex_need) ~= "table" or #ad.tex_need == 0 then return true end
    for _, o in ipairs(ad.tex_need) do if settings.addons[o] then return true end end
    return false
end
-- 외형 탭에서 켠 텍스처 옵션 (kind = addon_texture). 돌려주는 값은 CH.addon_for 와 같다. 켠 것이 없으면 nil
function CH.tex_opts(main, part)
    local codes, m = {}, {}
    for _, ad in ipairs(addons_by_key[(main.addon_group or "") .. "#" .. part] or {}) do
        if ad._tex_for and ad._tex_for[main.id] and settings.addons[ad.opt] then
            codes[#codes + 1] = ad.tex.code
            for _, rest in ipairs(ad.tex.files) do m[rest] = ad.tex.code end
        end
    end
    if #codes == 0 then return nil end
    return m, codes
end
-- 켠 애드온의 개수 (목록에 있는 것만)
function CH.addon_count(v)
    local n = 0
    if type(v) == "table" and type(v.a) == "table" and CH.addon_by_id then
        for id, on in pairs(v.a) do if on and CH.addon_by_id[id] then n = n + 1 end end
    end
    return n
end
function CH.skin_pick(key, make)
    if type(settings.item_skin) ~= "table" then
        if not make then return nil end
        settings.item_skin = {}
    end
    local t = settings.item_skin
    local v = t[key]
    if type(v) == "string" then
        load_skins(catalog_msg)
        local kind = CH.skin_kind(skin_by_code[v])
        local nv = {}
        if kind == "color" then nv.c = v elseif kind == "gloss" then nv.g = v else nv.b = v end
        t[key] = nv
        v = nv
    end
    if type(v) ~= "table" then
        if not make then return nil end
        v = {}
        t[key] = v
    end
    return v
end
-- 한 칸을 바꾼다 (slot = "b" / "c" / "g", code = nil 이면 비움). 다 비면 항목 자체를 지운다.
-- 따로 고르지 않은 외형에서 처음 고를 때, 지금 쓰이는 기본 피부(바탕·옵션·애드온)를 그 외형 자리로 옮겨 온다 (피부 탭이 정해 둔 CH.skin_inherit_from)
function CH.skin_inherit(key)
    local inh = CH.skin_inherit_from
    if not inh or inh.key ~= key or type(inh.v) ~= "table" then return end
    if not CH.skin_empty(CH.skin_pick(key)) then return end
    local v = CH.skin_pick(key, true)
    v.b, v.c, v.g = inh.v.b, inh.v.c, inh.v.g
    if type(inh.v.a) == "table" then v.a = {}; for k2, x in pairs(inh.v.a) do v.a[k2] = x end end
end
function CH.skin_set(key, slot, code)
    local v = CH.skin_pick(key, true)
    v[slot] = code
    if CH.skin_empty(v) then settings.item_skin[key] = nil end
end
-- 그 외형에 실제로 쓸 조합. zone = 그 외형의 재질이 원래 가리키는 피부 구역 (item_uses_skin 의 값).
-- 돌려주는 값: { [그림 파일 이름] = 구역 코드 } (바꿀 그림만), 조합 이름(재질 사본의 폴더 이름), 어디서 온 것인지("fixed"/"own"/"def"). 바꿀 것이 없으면 nil
function CH.skin_for(owner_id, zone)
    if type(settings.item_skin) ~= "table" or not zone then return nil end
    load_skins(catalog_msg)
    local def, own = CH.skin_pick("*"), CH.skin_pick(owner_id)
    local use, from = nil, nil
    if settings.item_skin["!"] == true and not CH.skin_empty(def) then use, from = def, "fixed"
    elseif not CH.skin_empty(own) then use, from = own, "own"
    elseif not CH.skin_empty(def) then use, from = def, "def" end
    if not use then return nil end
    if from == "def" then
        -- 기본 피부는 '설치돼 있던 피부를 그대로 굳혀 둔' 외형에만 쓴다. 모드가 자기 피부를 지정한 외형(Ver.R 계열 등)은 그 피부 그대로 둔다.
        local zs = skin_by_code[zone]
        if not (zone == "Art" or CH.skin_is_snap(zs)) then return nil end
        -- 동기화가 '같은 모드의 피부'·'모드가 정한 피부'로 적어 둔 외형도 그 피부 그대로 둔다 (그 구역이 우연히 설치 피부와 같아도)
        local itx = items_by_id[owner_id]
        if itx and (itx.skin_by == "mod" or itx.skin_by == "rule") then return nil end
    end
    local b, c, g = CH.skin_eff(use)
    local m = {}
    local a_code = (c and c.code) or (b and b.code)
    local n_code = (g and g.code) or (b and b.code)
    if a_code and a_code ~= zone then m[CH.SKIN_A] = a_code end
    if n_code and n_code ~= zone then m[CH.SKIN_N] = n_code end
    if b and b.code ~= zone then
        for _, f in ipairs(b.files or {}) do if f == CH.SKIN_B then m[CH.SKIN_B] = b.code end end
    end
    if next(m) == nil then return nil end
    return m, (m[CH.SKIN_A] or "0") .. "." .. (m[CH.SKIN_N] or "0") .. "." .. (m[CH.SKIN_B] or "0"), from
end
-- 고른 조합을 글로 (목록 줄·외형 탭에 보여 줄 것). 비어 있으면 empty_text
-- 피부 조합을 칸별 줄로: { {"바탕", 이름}, {"색", 이름}, {"광택", 이름}, {"애드온", "N개"} } (고른 칸만)
function CH.skin_rows(v)
    local rows = {}
    if CH.skin_empty(v) then return rows end
    local eb, ec, eg = CH.skin_eff(v)
    local eff = { b = eb, c = ec, g = eg }
    for _, sl in ipairs({ { "b", "바탕" }, { "c", "색" }, { "g", "광택" } }) do
        local sk = eff[sl[1]]
        if sk then rows[#rows + 1] = { sl[2], CH.skin_name(sk) } end
    end
    local na = CH.addon_count(v)
    if na > 0 then rows[#rows + 1] = { "애드온", na .. "개" } end
    return rows
end
-- rich = true: 모드 이름을 \1 … \2 로 감싼다 (CH.ui_rich 가 코드 칩처럼 그림)
function CH.skin_summary(v, empty_text, rich)
    if CH.skin_empty(v) then return empty_text end
    local names = {}
    local eb, ec, eg = CH.skin_eff(v)
    local eff = { b = eb, c = ec, g = eg }
    for _, slot in ipairs({ "b", "c", "g" }) do
        local sk = eff[slot]
        if sk then names[#names + 1] = rich and ("\1" .. CH.skin_name(sk) .. "\2") or CH.skin_name(sk) end
    end
    local na = CH.addon_count(v)
    if na > 0 then names[#names + 1] = "애드온 " .. na .. "개" end
    if #names == 0 then return empty_text end
    return table.concat(names, " · ")
end
-- 실패 상태로 멈춘 리소스를 버리고 새로 만든다
local function recreate_holder(path, kind)
    local c = path and res_cache[path]
    if c then
        pcall(function() c.holder:release() end)
        pcall(function() c.res:release() end)
        res_cache[path] = nil
    end
    if path then res_fail[path] = nil end
    return get_holder(path, kind)
end

local function release_all_resources()
    for _, c in pairs(res_cache) do
        pcall(function() c.holder:release() end)
        pcall(function() c.res:release() end)
    end
    res_cache, res_fail = {}, {}
end

---------------------------------------------------------------- 게임 오브젝트
local getComponent = sdk.find_type_definition("via.GameObject"):get_method("getComponent(System.Type)")
local function comp(go, t)
    local ok, c = pcall(function() return getComponent:call(go, sdk.typeof(t)) end)
    if ok then return c end
    -- 조사용: 실패한 호출을 센다. (없어진 오브젝트를 계속 붙잡고 있으면 여기서 매번 예외가 나고, REFramework 기록에 오류가 쌓인다)
    CH.comp_fail = (CH.comp_fail or 0) + 1
    CH.comp_fail_by = CH.comp_fail_by or {}
    CH.comp_fail_by[t] = (CH.comp_fail_by[t] or 0) + 1
    if CH.comp_fail <= 6 or CH.comp_fail % 500 == 0 then
        CH.T("구성 요소 찾기 실패 " .. CH.comp_fail .. "번째 [" .. tostring(t) .. "] " .. tostring(c):sub(1, 80) .. " | " .. debug.traceback("", 2):gsub("%s+", " "):sub(1, 400))
    end
    return nil, true   -- 두 번째 값: 예외가 났다 = 그 오브젝트는 이미 없어졌다
end
local function str(o)
    if o == nil then return "" end
    local ok, s = pcall(function() return o:call("ToString()") end)
    if ok and s then return tostring(s) end
    return tostring(o)
end
local function norm(p) return (p or ""):gsub("\\", "/"):lower() end

local function get_player()
    local pm = sdk.get_managed_singleton("app.PlayerManager")
    if not pm then CH.pstate = "플레이어 관리자 없음" return nil end
    local ok, mp = pcall(function() return pm:getMasterPlayer() end)
    if not ok or not mp then CH.pstate = "내 플레이어 없음" return nil end
    local ch = mp:get_field("<Character>k__BackingField")
    if not ch then CH.pstate = "내 플레이어 있음, 캐릭터 없음" return nil end
    local ok2, setup = pcall(function() return ch:get_IsSetUp() end)
    if not ok2 or not setup then CH.pstate = "캐릭터 있음, 준비 안 됨" return nil end
    local go = mp:get_Object()
    if not go then CH.pstate = "캐릭터 준비됨, 오브젝트 없음" return nil end
    CH.pstate = "캐릭터 준비 완료"
    local tr = go:get_Transform()
    local okf, female = pcall(function() return ch:get_IsFemale() end)
    return go, tr, okf and female, okf and type(female) == "boolean"
end

-- 헌터 Transform 아래의 방어구 부위 GameObject: ch03_AAA_GGGP
local face_hide = {}  -- 조사용: [얼굴 하위 오브젝트 이름] = true(숨김) / false(다시 켜기)
local function scan_parts(root)
    local found, names = {}, {}
    local ok, c = pcall(function() return root:call("get_Child") end)
    local guard = 0
    while ok and c ~= nil and guard < 512 do
        guard = guard + 1
        local go = c:call("get_GameObject")
        local nm = go and tostring(go:call("get_Name")) or ""
        names[#names + 1] = nm
        if nm == "Player_Face" or nm == "Player_Face_F" then
            -- 타이틀용 모델에는 얼굴 오브젝트가 여럿 있다: 머리카락 등 하위 오브젝트를 가진 쪽이 실제로 쓰이는 얼굴
            local okc, fch = pcall(function() return c:call("get_Child") end)
            if not found.face or (okc and fch ~= nil) then found.face = c end
        end
        if go then
            local msh = comp(go, "via.render.Mesh")
            if msh then
                if face_hide[nm] then pcall(function() msh:set_Enabled(false) end)
                elseif face_hide[nm] == false then pcall(function() msh:set_Enabled(true) end); face_hide[nm] = nil end
                local oke, en = pcall(function() return msh:get_Enabled() end)
                found.meshobjs = found.meshobjs or {}
                found.meshobjs[#found.meshobjs + 1] = { name = nm, mesh = str(msh:getMesh()), enabled = oke and en }
            end
        end
        local chx, a, g, p = nm:match("^([cm]h0[23])_(%d%d%d)_(%d%d%d)(%d)$")
        if p then found[tonumber(p)] = { go = go, name = nm, slot = a .. "_" .. g } end
        ok, c = pcall(function() return c:call("get_Next") end)
    end
    return found, names
end

---------------------------------------------------------------- 원래 상태 보관 / 적용
local originals = {}   -- [GameObject address] = {...}
local last_status = { player = false, female = nil, parts = {}, paused = false, names = {}, tl = {} }
-- 개발용 시간 기록: 외형을 바꿀 때 각 단계가 언제 일어났는지 (status.json 의 timeline)
local function tl(go, msg)
    local nm = "?"
    pcall(function() nm = tostring(go:call("get_Name")):sub(-4) end)
    local t = last_status.tl
    t[#t + 1] = string.format("%.2f %s %s", os.clock(), nm, msg)
    if #t > 60 then table.remove(t, 1) end
    CH.T("부위 " .. nm .. ": " .. tostring(msg))
end
local last_parts = nil   -- 마지막으로 찾은 헌터 부위 오브젝트 (원격 점검용)
local paused_by_menu = false
local hair_hidden = {}  -- 우리가 숨긴 머리카락 오브젝트 [이름] = Mesh 컴포넌트
-- 투구 설정(avp)의 머리카락 조각 숨김 목록(_DispOffHear). 게임은 '실제 장착 투구'의 목록대로 헌터 머리카락 조각을 끈다.
-- 투구 외형을 씌웠으면 '원래 짝 투구'의 목록을 대신 적용한다 (파츠 표시 규칙·특수색과 같은 원칙).
-- 방어구 외형 설정(avp) 열기. priv = 그 외형 모드가 들고 온 설정의 전용 사본 경로(카탈로그 item.avp). 있으면 그것을 먼저 쓴다.
-- 없으면 게임 경로(Male 폴더 먼저: 기준값 대조에서 이 순서가 게임 값과 일치)
local avp_obj_cache = {}
local avp_priv_fail = {}   -- [전용 사본 경로] = 읽지 못한 사유 (게임 경로 것으로 대신 읽음, 진단용)
local avp_priv_info = {}   -- [전용 사본 경로] = 읽은 결과 (진단용)
local avp_priv_wait = {}   -- [전용 사본 경로] = { vp, t } : 처음 여는 파일은 내용이 조금 뒤에 채워질 수 있어 잠깐 기다린다
local avp_resolved = false -- 전용 사본이 뒤늦게 읽힘 → 특수색을 다시 칠해야 함
local AVP_GRIDS = { "_ArmorVisualSettingGridHead", "_ArmorVisualSettingGridBody", "_ArmorVisualSettingGridArm", "_ArmorVisualSettingGridWaist", "_ArmorVisualSettingGridLeg" }
CH.avp_peek = function(vp)
    local out = {}
    for _, fn in ipairs({ "_HeadObjScale", "_BackHeadObjScale", "_EarObjScale", "_TorsoArmorSettingHelm", "_ArmorWpOnSettingHelm", "_DispOffHear", "_ArmorColorTypeSettings",
        "_DispOffHearOtherParts0", "_DispOffEyebrows", "_DispOffEyelash", "_DispOffFacial", "_DispOffFacialOtherEyeEyebrows", "_DispOffBeard", "_DispOffMoustache" }) do
        local okf, v = pcall(function() return vp:get_field(fn) end)
        out[#out + 1] = fn .. "=" .. ((not okf) and "?" or (v == nil and "nil" or (type(v) == "userdata" and "있음" or tostring(v))))
    end
    return table.concat(out, " ")
end
local function avp_try(path)
    CH.T("방어구 설정 열기 시작 " .. tostring(path))
    local ok, vp = pcall(function() if CH.miss(path) then error("없는 파일 (동기화가 판단)") end return sdk.create_userdata("app.user_data.PlayerArmorVisualParam", path) end)
    CH.T("방어구 설정 열기 끝 " .. ((ok and vp) and "성공" or "실패"))
    if not ok then return nil, "만들기 오류: " .. tostring(vp) end
    if not vp then return nil, "만들기 결과 없음" end
    if not pcall(function() return vp:get_field("_IsChangeDefaultColor") end) then return nil, "항목을 읽을 수 없음" end
    return vp
end
-- 내용이 전부 기본값인 설정인지 (없는 경로를 열면 빈 객체가 나올 수 있어 구분용)
local function avp_is_empty(vp)
    local empty = true
    pcall(function()
        if vp:get_field("_IsChangeDefaultColor") == true then empty = false end
        local arr = vp:get_field("_ArmorColorTypeSettings")
        if arr and (arr:call("get_Length") or 0) > 0 then empty = false end
        for _, fn in ipairs(AVP_GRIDS) do
            local gs = str(vp:get_field(fn))
            if gs ~= "" and gs ~= "00000000-0000-0000-0000-000000000000" then empty = false end
        end
    end)
    return empty
end
local function avp_open(a, g, priv)
    local key = priv or (a .. "_" .. g)
    if avp_obj_cache[key] ~= nil then
        -- 빈 설정으로 확정한 것이 뒤늦게 채워지는지 10초 동안 지켜본다 (느린 환경에서 0.5초가 모자란지 알아보는 기록)
        local bw = CH.avp_blank and CH.avp_blank[key]
        if bw then
            if os.clock() > bw then CH.avp_blank[key] = nil
            elseif avp_obj_cache[key] and not avp_is_empty(avp_obj_cache[key]) then
                CH.avp_blank[key] = nil; avp_resolved = true
                CH.T("방어구 설정 전용 사본: 빈 설정으로 확정했던 것이 뒤늦게 채워짐 " .. tostring(key):sub(-40))
            end
        end
        return avp_obj_cache[key] or nil
    end
    local gkey = a .. "_" .. g
    local game_vp = avp_obj_cache[gkey]
    if game_vp == nil then
        game_vp = false
        for _, sex in ipairs({ "Male", "Female" }) do
            local v = avp_try(string.format("GameDesign/Equip/_Prefab/Armor/%s/%s/%s/%s_%s_avp.user", sex, a, g, a, g))
            if v then game_vp = v; CH.T("방어구 설정 게임 경로 " .. gkey .. " (" .. sex .. "): " .. CH.avp_peek(v)) break end
        end
        avp_obj_cache[gkey] = game_vp
    end
    if not priv then return game_vp or nil end
    local w = avp_priv_wait[priv]
    if not w then
        local pv, why = avp_try(priv)
        if not pv then
            avp_priv_fail[priv] = why or "열지 못함"
            avp_obj_cache[key] = game_vp
            return game_vp or nil
        end
        -- 전용 사본 파일이 실제로 있는지 확인한다. 있으면 '내용이 기본값뿐'이어도 그 파일이 정답이다.
        -- (게임 원본 방어구의 머리카락 숨김·기본색 같은 설정을 지우려고 일부러 빈 설정을 넣는 모드가 있다. 설치하면 빈 설정이 원본을 대체한다)
        local okd, data = pcall(read_file, "$natives/STM/" .. priv .. ".3")
        w = { vp = pv, t = os.clock(), exists = (okd and type(data) == "string" and #data > 0) }
        avp_priv_wait[priv] = w
        CH.T("방어구 설정 전용 사본: 파일 " .. (w.exists and "있음" or "없음") .. " | 연 직후 " .. CH.avp_peek(pv))
    end
    local waited = os.clock() - w.t
    -- '다 읽었는지'는 상태로 판단한다: 연 직후에는 하위 설정(_TorsoArmorSettingHelm)이 비어 있고, 다 읽으면 채워진다.
    -- (예전에는 이것이 맞는지 알아보려고 없는 경로를 한 번 열어 봤다. 2026-12-17 까지의 기록에서 결과는 매번 같았고(비어 있음),
    --  없는 파일을 게임에 요청하는 것 자체가 로딩 문제의 원인이 될 수 있어 그 탐색을 없앴다. 하위 설정이 원래 없는 파일은 아래의 0.5초 기준으로 넘어간다.)
    local loaded = false
    pcall(function() loaded = w.vp:get_field("_TorsoArmorSettingHelm") ~= nil end)
    if avp_is_empty(w.vp) and w.exists and (loaded or waited > 0.5) then
        -- 파일이 있고 다 읽었는데(또는 0.5초가 지나도) 기본값뿐 = 원래 빈 설정. 게임 원본으로 돌아가지 않고 이것을 쓴다
        avp_obj_cache[key] = w.vp
        avp_priv_info[priv] = string.format("내용이 기본값뿐인 설정 (파일 있음, 그대로 사용, %.2f초 뒤, %s)", waited, loaded and "다 읽은 것을 확인" or "정해진 시간")
        avp_priv_wait[priv] = nil
        if waited > 0.05 then avp_resolved = true end
        CH.T("방어구 설정 전용 사본: 빈 설정으로 확정 " .. tostring(priv):sub(-40) .. " | " .. CH.avp_peek(w.vp))
        CH.avp_blank = CH.avp_blank or {}
        CH.avp_blank[key] = os.clock() + 10
        return w.vp
    end
    if not avp_is_empty(w.vp) then
        avp_obj_cache[key] = w.vp
        avp_priv_info[priv] = string.format("읽음 (%.1f초 뒤)", waited)
        avp_priv_wait[priv] = nil
        if waited > 0.05 then avp_resolved = true end
        return w.vp
    end
    -- 내용이 실제로 '기본값뿐'인 설정은 덜 읽힌 것과 구분되지 않는다. 게임 쪽에도 내용이 없으면 어느 쪽이든 전용 사본을 쓰므로 오래 기다리지 않는다
    local game_has = game_vp and not avp_is_empty(game_vp)
    if waited > 5 or (not game_has and waited > 1.5) then
        avp_priv_wait[priv] = nil
        if game_vp and not avp_is_empty(game_vp) then
            avp_priv_fail[priv] = "5초가 지나도 내용이 비어 있음"
            avp_obj_cache[key] = game_vp
            return game_vp
        end
        avp_priv_info[priv] = "내용이 비어 있음 (게임 쪽도 같아 그대로 사용)"
        avp_obj_cache[key] = w.vp
        return w.vp
    end
    return game_vp or nil, true   -- 아직 읽는 중: 임시로 게임 경로 것. 호출한 쪽은 이 결과를 기억해 두지 않는다
end
local avp_hair_cache = {}
local function avp_hair(a, g, priv)
    local key = priv or (a .. "_" .. g)
    if avp_hair_cache[key] ~= nil then return avp_hair_cache[key] end
    local rec = false
    local pend
    do
        local vp
        vp, pend = avp_open(a, g, priv)
        if vp then
            local okr = pcall(function()
                local off = {}
                local arr = vp:get_field("_DispOffHear")
                local n = arr and arr:call("get_Length") or 0
                for i = 0, n - 1 do
                    local e = arr:call("GetValue(System.Int32)", i)
                    local v = e
                    if type(e) == "userdata" then v = e:get_field("m_value") or e:get_field("mValue") end
                    off[#off + 1] = tonumber(v)
                end
                rec = { off = off, other0 = vp:get_field("_DispOffHearOtherParts0") == true }
            end)
            if not okr then rec = false end
        end
    end
    if not pend then avp_hair_cache[key] = rec end
    return rec
end
-- 부위에 실제로 적용할 방어구 설정(전용 사본 경로). Fluffy 로 설치했을 때와 같은 결과가 되도록 고른다.
-- 방어구 설정은 방어구 자리 하나에 파일이 하나라서, 설치하면 '그 파일을 들고 온 하위 모드를 설치했을 때만', 그 세트의 모든 부위에 적용된다.
--   1) 그 부위에서 지금 쓰는 항목이 직접 들고 온 것 (켜진 애드온이 본체보다 먼저: 애드온은 본체 위에 덮어 설치하는 것이므로)
--   2) 같은 모드·같은 방어구 자리의 다른 부위에서 지금 쓰는 항목이 직접 들고 온 것 (예: 투구 변형이 들고 온 설정은 몸통에도 적용)
--   3) 그 모드의 공용 설정 (필수 기본 파일이 들고 온 것)
--   없으면 nil → 게임 원본 설정
-- 항목이 바꾸는 방어구 자리 (파일 이름의 ch03_002_101 → "002_101"). 알 수 없으면 nil
function CH.item_slot(it)
    if not it then return nil end
    if it._slot == nil then
        it._slot = false
        for _, v in pairs(it.files or {}) do
            local a = tostring(v):match("[cm]h0[23]_(%d%d%d_%d%d%d)%d%.")
            if a then it._slot = a; break end
        end
    end
    return it._slot or nil
end
-- 애드온이 이 외형에 적용되는지 (2026-12-19): 모드 매니저로 설치하면 애드온 파일은 자기 방어구 자리의 파일만 바꾸므로,
-- 외형과 자리가 다르면 그 외형을 입었을 때는 아무 변화가 없다 (예: UNDERWEAR 의 '0.Z BASE BODY PHYSICS' 는 002_101 자리,
-- '1.LINGERIE BRA 1 (Inner3)' 은 002_100 자리). 그런 애드온은 켜져 있어도 그 외형에는 쓰지 않는다. 자리를 알 수 없으면 적용.
-- 그 애드온이 맞는 외형들의 이름 (같은 모드·같은 부위·같은 방어구 자리). 화면 안내용, 한 번만 세어 둔다
function CH.addon_for_names(ad)
    if ad._for == nil then
        local sl, names = CH.item_slot(ad), {}
        for mid in pairs(ad._tex_for or {}) do if items_by_id[mid] then names[#names + 1] = items_by_id[mid].name end end
        for _, it in pairs(ad._tex_for and {} or items_by_id) do
            if it.kind == "main" and it.part == ad.part and (it.addon_group == ad.addon_group or ad.addon_groups) and CH.item_slot(it) == sl then names[#names + 1] = it.name end
        end
        table.sort(names)
        ad._for = names
    end
    return ad._for
end
function CH.addon_fits(ad, main)
    if ad._tex_for then return ad._tex_for[main.id] == true end   -- 텍스처 옵션: 그 텍스처를 쓰는 외형에만 (동기화가 적어 둠)
    local a, m = CH.item_slot(ad), CH.item_slot(main)
    return not (a and m) or a == m
end
local function own_avp_of(p)
    local it = items_by_id[settings.sel[tostring(p)] or ""]
    if not it then return nil, nil end
    for _, ad in ipairs(addons_by_key[(it.addon_group or "") .. "#" .. p] or {}) do
        if ad.avp and ad.avp_own and settings.addons[ad.opt] and CH.addon_fits(ad, it) then return ad.avp, it end
    end
    if it.avp and it.avp_own then return it.avp, it end
    return nil, it
end
local function eff_avp(p)
    local own, it = own_avp_of(p)
    if own or not it then return own end
    local slot = ((it.files and it.files.mesh) or ""):match("/[cm]h0[23]_(%d%d%d_%d%d%d)%d%.mesh$")
    for _, q in ipairs({ 3, 2, 1, 5, 4 }) do
        if q ~= p then
            local o2, it2 = own_avp_of(q)
            if o2 and it2.source == it.source and ((it2.files and it2.files.mesh) or ""):match("/[cm]h0[23]_(%d%d%d_%d%d%d)%d%.mesh$") == slot then return o2 end
        end
    end
    return it.avp
end
local hair_parts_forced = {}   -- [머리카락 오브젝트 이름] = { mesh, eq = {장착 투구가 끄는 조각}, pr = {짝 투구가 끄는 조각} }
local function hair_hide_wanted()
    local it = items_by_id[settings.sel["3"] or ""]
    if not it then return false, nil end
    local o = settings.hair and settings.hair[it.id]
    if o ~= nil then return o, false end
    if it.has_hair == true then return true, true end
    -- 켜져 있는 머리 부위 애드온(머리 메쉬/재질 교체)이 머리카락을 포함하면 숨김
    for _, ad in ipairs(addons_by_key[(it.addon_group or "") .. "#3"] or {}) do
        if ad.has_hair and settings.addons[ad.opt] and CH.addon_fits(ad, it) then return true, true end
    end
    return false, true
end
local failed6 = {}   -- 불러오지 못한 게임 원본 기본 몸 (다시 시도하지 않음)

local function key_of(go)
    local ok, a = pcall(function() return go:get_address() end)
    return ok and a or tostring(go)
end

local function u32(v) return v & 0xFFFFFFFF end
local function rotl32(v, r) return u32((v << r) | (v >> (32 - r))) end
local function murmur32(text)
    local len, h, i = #text, 0, 1
    while i + 3 <= len do
        local k = string.byte(text, i) | (string.byte(text, i + 1) << 8) | (string.byte(text, i + 2) << 16) | (string.byte(text, i + 3) << 24)
        k = u32(rotl32(u32(k * 0xCC9E2D51), 15) * 0x1B873593)
        h = u32(rotl32(h ~ k, 13) * 5 + 0xE6546B64)
        i = i + 4
    end
    local t, rem = 0, len - i + 1
    if rem >= 3 then t = t | (string.byte(text, i + 2) << 16) end
    if rem >= 2 then t = t | (string.byte(text, i + 1) << 8) end
    if rem >= 1 then
        t = t | string.byte(text, i)
        h = h ~ u32(rotl32(u32(t * 0xCC9E2D51), 15) * 0x1B873593)
    end
    h = h ~ len
    h = h ~ (h >> 16); h = u32(h * 0x85EBCA6B); h = h ~ (h >> 13); h = u32(h * 0xC2B2AE35)
    return h ~ (h >> 16)
end

-- 메쉬/재질 교체: 게임의 MeshSetting 이 있으면 그 정식 경로(setMeshAndMaterialResource)를 써서
-- 메쉬 설정(인스턴스 파라미터, 재질 수, 파츠 정보)도 새 메쉬 기준으로 다시 준비되게 한다.
-- 없거나 실패하면 Mesh 컴포넌트에 직접 setMesh/set_Material.
local MS_METHOD = "setMeshAndMaterialResource(via.render.MeshResourceHolder, via.render.MeshMaterialResourceHolder)"
-- 메쉬를 바꾸면 Mesh 컴포넌트의 인스턴스 파라미터 번호(UserParamPerInstance)가 0으로 초기화되어
-- 방어구 특수색 등 인스턴스별 값이 끊긴다(_UseSC 영역이 하얗게 보임). MeshSetting 의 번호로 다시 연결한다.
local function link_instance_param(go, mesh)
    local ms = comp(go, "app.MeshSetting")
    if not ms or not mesh then return false end
    local okg, idx = pcall(function() return ms:call("get_GlobalMaterialParamIndex") end)
    if not okg or not idx or idx == 0 then return false end
    local okc, cur = pcall(function() return mesh:call("get_UserParamPerInstance") end)
    if okc and cur == idx then return false end
    local oks = pcall(function() mesh:call("set_UserParamPerInstance", idx) end)
    return oks
end
local function set_mesh_mat(go, mesh, hm, ht)
    -- 게임이 처음부터 이 외형의 메쉬로 만든 부위(프리팹 사본이 외형의 메쉬를 직접 가리킴)는 메쉬를 절대 다시 끼우지 않는다. 재질만 끼운다.
    -- (만든 뒤에 메쉬를 갈아 끼우면 부위끼리 뼈를 맞물리는 연결이 끊겨 일부 물리가 굳는다 — 2026-12-15 풀드레스로 확인)
    local asked = hm
    do
        local od = originals[key_of(go)]
        if od and od.direct and hm ~= nil then hm = nil; od.direct_skips = (od.direct_skips or 0) + 1 end
    end
    CH.T(asked ~= nil and hm == nil and "재질만 끼우기 (직접 만든 부위)" or "메쉬·재질 끼우기")
    if settings.use_meshsetting2 then
        local ms = comp(go, "app.MeshSetting")
        if ms and hm then
            local mat = ht
            if not mat then pcall(function() mat = mesh:get_Material() end) end
            local ok, r = pcall(function() return ms:call(MS_METHOD, hm, mat) end)
            if ok and r ~= false then
                pcall(function() ms:call("updateRequestMaterial") end)
                return true
            end
        end
    end
    if hm then pcall(function() mesh:setMesh(hm) end) end
    if ht then pcall(function() mesh:set_Material(ht) end) end
    link_instance_param(go, mesh)
    -- 숨길 재질이 정해져 있으면 끼운 직후 바로 숨김
    local o = originals[key_of(go)]
    if o and o.hide_idx and (hm == o.cur_mesh or (o.direct and asked ~= nil)) then
        for _, mi in ipairs(o.hide_idx) do pcall(function() mesh:call("setMaterialsEnable", mi, false) end) end
    end
    return false
end

local function capture(go)
    local k = key_of(go)
    if originals[k] then return originals[k] end
    local o = { go = go }
    local mesh = comp(go, "via.render.Mesh")
    if mesh then
        o.mesh = mesh:getMesh(); pcall(function() o.mesh:add_ref() end)
        o.mat = mesh:get_Material(); pcall(function() o.mat:add_ref() end)
        o.mesh_path = norm(str(o.mesh))
        -- 바꿔 끼우기 전의 원래 재질에는 게임이 칠해 둔 채색이 들어 있다. 그것을 읽어 둔다 (타이틀·캐릭터 선택 화면용 조사)
        if CH.read_game_ab then pcall(function() o.game_ab = CH.read_game_ab(go, mesh); if o.game_ab then o.game_ab.char = CH.rt.id end end) end
    end
    local ch = comp(go, "via.motion.Chain2")
    if ch then
        local okc, a = pcall(function() return ch:get_ChainAsset() end)
        if okc then o.chain = a; pcall(function() a:add_ref() end) end
        local oke, e = pcall(function() return ch:get_Enabled() end)
        o.chain_enabled = oke and e
    end
    local cl = comp(go, "via.character.CollisionShapePreset")
    if cl then
        local okp, info = pcall(function() return cl:getCollisionShapePresetInfos(0) end)
        if okp and info then o.clsp = info:get_Resource(); pcall(function() o.clsp:add_ref() end) end
    end
    local gc = comp(go, "via.dynamics.GpuCloth")
    if gc then
        local okg, e = pcall(function() return gc:get_Enabled() end)
        o.gpuc_enabled = okg and e
    end
    local jc = comp(go, "via.motion.JointConstraints")
    if jc then
        local okj, e = pcall(function() return jc:get_Enabled() end)
        o.jcns_enabled = okj and e
    end
    o.applied = nil
    originals[k] = o
    return o
end

local function reset_motion(player_go)
    local cer = comp(player_go, "app.CharacterEditRegion")
    if cer then
        pcall(function() cer:resetLayer() end)
        pcall(function() cer:releaseEditLayer() end)
    end
end

local function restore(go)
    local o = originals[key_of(go)]
    if not o or not o.applied then return false end
    local mesh = comp(go, "via.render.Mesh")
    if mesh and o.mesh then
        set_mesh_mat(go, mesh, o.mesh, o.mat)
    end
    local ch = comp(go, "via.motion.Chain2")
    if ch then
        if o.chain then pcall(function() ch:set_ChainAsset(o.chain) end) end
        pcall(function() ch:set_Enabled(o.chain_enabled ~= false) end)
    end
    local cl = comp(go, "via.character.CollisionShapePreset")
    if cl and o.clsp then
        pcall(function() cl:getCollisionShapePresetInfos(0):set_Resource(o.clsp); cl:reset() end)
    end
    local gc = comp(go, "via.dynamics.GpuCloth")
    if gc and o.gpuc_enabled ~= nil then pcall(function() gc:set_Enabled(o.gpuc_enabled) end) end
    local jc = comp(go, "via.motion.JointConstraints")
    if jc and o.jcns_enabled ~= nil then pcall(function() jc:set_Enabled(o.jcns_enabled) end) end
    o.applied = nil
    o.hide_idx = nil
    o.parts_rule = nil
    o.wait = nil
    return true
end


local function mesh_ready(mesh)
    local ok1, a = pcall(function() return mesh:call("get_MeshReady") end)
    local ok2, b = pcall(function() return mesh:call("get_MaterialReady") end)
    local mesh_ok, mat_ok = (not ok1 or a ~= false), (not ok2 or b ~= false)
    return mesh_ok and mat_ok, (ok1 and tostring(a) or "?") .. "/" .. (ok2 and tostring(b) or "?"), mesh_ok, mat_ok
end

-- 적용된 부위를 계속 지켜보다가, 메쉬/재질이 준비되지 않은 상태면 다시 끼운다
-- (로딩 중에 끼우면 컴포넌트가 '준비 안 됨'에 멈춰 있고, 다시 끼워야 풀린다. 포토 모드 진입 등도 같은 증상)
local RETRY_MIN, RETRY_MAX = 0.5, 1.5
local RETRY_LIMIT = 3       -- 이 횟수까지 실패하면 '완전 초기화' 단계로 (약 3초)
local HARD_RESET_LIMIT = 3  -- 완전 초기화(원래대로 → 리소스 버림 → 다시 적용) 최대 횟수
local HARD_RESET_WAIT = 1.5 -- 원래대로 되돌린 뒤 다시 적용하기까지 기다리는 시간(초)
local function reapply_pending(go)
    local o = originals[key_of(go)]
    if not o or not o.applied or not o.cur_mesh then return false end
    local mesh = comp(go, "via.render.Mesh")
    if not mesh then return false end
    -- 씌운 부위가 꺼진 채로 남아 있으면 켠다 (원래 메쉬→새 메쉬 교체 과정에서 꺼진 상태가 남는 경우)
    local gname = ""
    pcall(function() gname = tostring(go:call("get_Name")) end)
    if face_hide[gname] then
        pcall(function() mesh:set_Enabled(false) end)   -- 조사용 숨김 중이면 강제 표시하지 않음
    elseif settings.force_visible then
        local oke, en = pcall(function() return mesh:get_Enabled() end)
        if oke and en == false then
            pcall(function() mesh:set_Enabled(true) end)
            o.forced_on = (o.forced_on or 0) + 1
        end
    end
    -- 인스턴스 파라미터 번호가 끊겨 있으면 다시 연결 (게임이 재질을 다시 세팅한 경우 등)
    if link_instance_param(go, mesh) then o.relinked = (o.relinked or 0) + 1 end
    local ready, flags, mesh_ok, mat_ok = mesh_ready(mesh)
    local now = os.clock()
    -- 몸 숨김용 아주 작은 메쉬(기본 몸 등)는 게임이 '준비 완료'를 주지 않는 경우가 있다.
    -- 이런 메쉬는 원래 거의 아무것도 그리지 않으므로, 재질만 준비되면 그대로 두고 다시 시도하지 않는다 (재시도 = 몸 움찔)
    if not mesh_ok and mat_ok and o.tiny then
        if not o.tiny_ok then
            o.wait = o.wait or { t0 = now }
            if now - o.wait.t0 < 0.5 then o.ready_flags = flags; return false end   -- 잠깐 기다리기만 (다시 끼우지 않음)
            o.tiny_ok = true   -- 한 번 판정하면 이 외형을 씌우는 동안 유지
        end
        ready, flags = true, "작은 메쉬(그대로 둠)"
    end
    o.ready_flags = flags
    if ready then
        if o.wait then tl(go, string.format("준비 완료 (끼운 뒤 %.2f초)", now - o.wait.t0)) end
        o.wait, o.retry_gap, o.tries, o.gave_up = nil, nil, 0, nil
        o.hard_resets = nil   -- 성공하면 완전 초기화 횟수는 다시 셈
        return false
    end
    if o.gave_up then return false end
    o.wait = o.wait or { t0 = now }
    -- 게임 원본 기본 몸: 그 방어구에 전용 파일이 없으면 끝내 준비되지 않는다.
    -- 불러오기가 모두 끝났는데도(리소스 관리자가 한가함) 메쉬가 준비되지 않았으면 없는 파일로 보고, 다시 끼워 보지 않고 바로 포기한다.
    -- (신호를 읽지 못하면 예전처럼 몇 번 다시 끼워 본 뒤 포기)
    if not mesh_ok and type(o.applied) == "string" and o.applied:find("^게임 원본 기본 몸")
        and now - o.wait.t0 >= 0.5 and CH.rm_idle ~= nil and CH.rm_idle >= 5 then
        o.gave_up = true
        tl(go, string.format("없는 파일로 판단 (끼운 뒤 %.2f초, 불러오기가 끝났는데 준비 안 됨) → 원래 기본 몸 유지", now - o.wait.t0))
        o.wait = nil
        failed6[o.applied] = true
        last_status.note = o.applied .. " 은(는) 게임에 없어 원래 기본 몸을 유지합니다"
        return false
    end
    o.retry_gap = o.retry_gap or RETRY_MIN
    if now - (o.last_retry or 0) < o.retry_gap then return false end
    o.last_retry = now
    o.retry_gap = math.min(o.retry_gap * 2, RETRY_MAX)
    o.tries = (o.tries or 0) + 1
    if o.tries > RETRY_LIMIT then
        o.gave_up = true; o.wait = nil
        -- Reset Scripts 와 같은 방식: 원래 외형으로 완전히 되돌리고, 리소스를 버린 뒤, 잠시 후 새로 적용
        local is_fb6 = type(o.applied) == "string" and o.applied:find("^게임 원본 기본 몸") ~= nil
        -- 완전 초기화를 한 번 하고도 '메쉬는 됐는데 재질만' 계속 준비되지 않으면, 이 세션에서 그 텍스처 경로가 걸린 것으로 보고
        -- 예비 경로의 사본으로 바꿔서 다시 시도한다 (재질마다 한 번만)
        if not is_fb6 and mesh_ok and not mat_ok and (o.hard_resets or 0) >= 1 and o.cur_mat_path
            and not mdf2_alias[o.cur_mat_path] and not alias_failed[o.cur_mat_path] then
            local mp = o.cur_mat_path
            local oka, ap, why = pcall(make_alias, mp)
            if oka and ap then
                o.hard_total = (o.hard_total or 0) + 1
                o.aliased = true
                restore(go)
                local c = res_cache[mp]
                if c then
                    pcall(function() c.holder:release() end)
                    pcall(function() c.res:release() end)
                    res_cache[mp] = nil
                end
                o.hold_until = os.clock() + HARD_RESET_WAIT
                o.gave_up = nil
                return true
            end
            alias_failed[mp] = (oka and why) or tostring(ap)
        end
        -- 게임 원본 기본 몸은 그 방어구에 전용 파일이 없는 경우가 흔함 → 완전 초기화 없이 바로 포기하고 원래 기본 몸 유지
        if not is_fb6 and (o.hard_resets or 0) < HARD_RESET_LIMIT then
            o.hard_resets = (o.hard_resets or 0) + 1
            o.hard_total = (o.hard_total or 0) + 1
            local paths = { o.cur_mesh_path, o.cur_mat_path }
            restore(go)
            for _, pth in ipairs(paths) do
                local c = pth and res_cache[pth]
                if c then
                    pcall(function() c.holder:release() end)
                    pcall(function() c.res:release() end)
                    res_cache[pth] = nil
                end
            end
            o.hold_until = os.clock() + HARD_RESET_WAIT
            o.gave_up = nil
            return true
        end
        -- 게임 원본 기본 몸을 못 불러왔으면 포기하고 원래 기본 몸으로 되돌린다 (몸이 사라진 채로 남지 않게)
        if type(o.applied) == "string" and o.applied:find("^게임 원본 기본 몸") then
            failed6[o.applied] = true
            last_status.note = o.applied .. " 을(를) 불러오지 못해 원래 기본 몸을 유지합니다"
        end
        return false
    end
    o.reapplied = (o.reapplied or 0) + 1
    tl(go, "다시 끼움 (" .. tostring(flags) .. ")")
    o.repaint = true   -- 메쉬/재질을 다시 끼우면 재질 값이 기본값으로 돌아가므로 특수색을 다시 칠해야 함
    local renew = o.tries >= 2   -- 두 번째부터는 리소스를 새로 만들어서 끼움
    if not mesh_ok then
        -- 메쉬가 안 됐을 때만 메쉬를 바꿔 끼움 (자세가 한 번 튈 수 있음)
        if renew then o.cur_mesh = recreate_holder(o.cur_mesh_path, "mesh") or o.cur_mesh end
        if o.mesh then set_mesh_mat(go, mesh, o.mesh, o.mat) end
        set_mesh_mat(go, mesh, o.cur_mesh, o.cur_mat)
        return true
    end
    -- 재질만 안 됐을 때: 재질만 다시 끼우면 풀리지 않으므로, 외형을 바꿀 때처럼 메쉬와 재질을 함께 다시 끼운다
    -- (같은 메쉬를 다시 끼우는 것이라 원래 메쉬로 바꿨다 오는 것보다 자세 튐이 적음)
    if renew and o.cur_mat_path then o.cur_mat = recreate_holder(o.cur_mat_path, "mdf2") or o.cur_mat end
    set_mesh_mat(go, mesh, o.cur_mesh, o.cur_mat)
    return false
end

-- 부위에 적용할 최종 리소스 계산 (메인 + 켜진 애드온)
-- 외형의 메쉬를 직접 가리키는 프리팹 사본 (2026-12-16): 변환기가 외형마다(물리 옵션 조합마다) 만들어 둔다.
-- 게임이 그 사본으로 부위를 만들면 설치했을 때와 같은 순서로 만들어지므로, 만든 뒤에는 메쉬·물리를 건드리지 않는다.
-- 지금 고른 외형·켠 애드온들의 번호 (부위 1~5)
-- 덧붙는 조각이 있는 외형 (2026-12-26): 그 프리팹이 가리키는 옷장 파일(조각 메쉬·조각 재질·pak 에서 꺼낸 충돌 모양 등)도 다른 외형의 메쉬·재질·물리처럼
-- 미리 불러 쥐고 있는다. (초커를 끄며 머리를 다시 만들 때 게임이 프리팹 준비를 끝없이 기다려 캐릭터가 사라진 일이 있음)
CH.hold_pieces = function(main, part, pth)
    if settings.hold_pieces == false or CH.miss(pth) then return end
    if main._pieces == nil then
        main._pieces = false
        for _, ad in ipairs(addons_by_key[(main.addon_group or "") .. "#" .. part] or {}) do if ad.kind == "addon_extra" then main._pieces = true end end
    end
    if not main._pieces then return end
    CH.piece_refs = CH.piece_refs or {}
    local list = CH.piece_refs[pth]
    if not list then
        list = {}
        CH.piece_refs[pth] = list
        local f = io.open("$natives/STM/" .. pth .. ".18", "rb")
        local data = f and f:read("a") or ""
        if f then f:close() end
        -- 글자마다 2바이트로 적힌 경로들: 끝 표시(0 세 개)로 나눠 구역 코드로 시작하는 것만
        local seen, pos = {}, 1
        while true do
            local z = data:find("\0\0\0", pos, true)
            if not z then break end
            local t = data:sub(math.max(pos, z - 400), z - 1):gsub("\0", ""):match("([WS]%w%w/[%w_%./%-]+)$")
            local ext = t and t:match("%.(%w+)$")
            if ext and RES_TYPES[ext] and ext ~= "tex" and not seen[t] then seen[t] = true; list[#list + 1] = { t, ext } end
            pos = z + 1
        end
        CH.T("덧붙는 조각: 프리팹이 가리키는 파일 " .. #list .. "개를 불러 둠 " .. pth:sub(-40))
    end
    for _, r in ipairs(list) do get_holder(r[1], r[2]) end
end
CH.active_ids = function()
    local A = CH.act_cache
    local now = os.clock()
    if A and now - A.t < 0.1 then return A.ids end
    local ids = {}
    for q = 1, 5 do
        local m = items_by_id[settings.sel[tostring(q)] or ""]
        if m then
            ids[m.id] = true
            for _, ad in ipairs(addons_by_key[(m.addon_group or "") .. "#" .. q] or {}) do
                if settings.addons[ad.opt] and CH.addon_fits(ad, m) then ids[ad.id] = true end
            end
        end
    end
    CH.act_cache = { t = now, ids = ids }
    return ids
end
-- 이 외형에 지금 맞는 사본의 경로 (없으면 nil), 조합 이름
CH.direct_pick = function(main)
    local dr = main.direct
    if type(dr) ~= "table" or type(dr.sets) ~= "table" then return nil end
    local act = CH.active_ids()
    local set = nil
    for _, st in ipairs(dr.sets) do
        if type(st.when) ~= "string" then set = set or st end
    end
    for _, st in ipairs(dr.sets) do
        if type(st.when) == "string" and act[st.when] then set = st end   -- 켜진 애드온의 바탕 프리팹 (뒤의 것이 먼저)
    end
    if not set or type(set.vars) ~= "table" then return nil end
    local keys = {}
    for i, dep in ipairs(set.deps or {}) do
        local tag = "-"
        for _, pv in ipairs(dep) do if act[pv[1]] then tag = pv[2] end end
        keys[i] = tag
    end
    local key = #keys > 0 and table.concat(keys, ".") or "-"
    return set.vars[key], key, set
end
local function desired_for(part)
    local id = settings.sel[tostring(part)]
    local main = id and items_by_id[id]
    if part == 6 then
        if not settings.follow_part6 then return nil end
        local body = items_by_id[settings.sel["2"] or ""]
        if not body then return nil end
        main = part6_by_name[(body.addon_group or "") .. "#" .. body.name]
        -- 안전장치: 몸통 모드에 기본 몸이 없으면, 그 몸통이 원래 짝으로 삼는 게임 원본 기본 몸을 쓴다
        if not main and settings.part6_fallback then
            local a, g = (body.files.mesh or ""):match("/[cm]h0[23]_(%d%d%d)_(%d%d%d)%d%.mesh$")
            if a then
                local fid = "게임 원본 기본 몸 " .. a .. "_" .. g
                -- 2026-12-17: 예전에는 일단 불러 보고 없으면 포기했다. 없는 파일을 게임에 요청하는 것은 로딩이 끝나지 않는 원인이 될 수 있어,
                -- 동기화가 '있다'고 적어 둔 방어구만 쓴다. 없다고 적혀 있거나 정보가 없으면 요청하지 않는다 (원래 기본 몸 유지).
                local v6 = CH.vanilla6 and CH.vanilla6[CH.pre() .. "_" .. a .. "_" .. g]
                if v6 == nil and CH.v6_noted ~= fid then
                    CH.v6_noted = fid
                    CH.T("기본 몸: " .. fid .. " 이(가) 게임에 있는지 정보가 없어 쓰지 않음 (동기화를 다시 하면 채워짐)")
                end
                if v6 == true and not failed6[fid] then
                    local base = string.format("Art/Model/Character/%s/%s/%s/6/%s_%s_%s6", CH.pre(), a, g, CH.pre(), a, g)
                    main = { id = fid, files = { mesh = base .. ".mesh", mdf2 = base .. ".mdf2" }, fallback6 = true }
                end
            end
        end
    end
    if not main then return nil end
    local vf = (settings.vanilla_physics ~= false) and type(main.vanilla_files) == "table" and main.vanilla_files or nil
    local d = {
        mesh = main.files.mesh, mdf2 = main.files.mdf2 or main.material_fallback,
        -- 물리·충돌 모양: 모드에 없으면 짝 방어구의 게임 원본 것 (변환기가 적어 둔 vanilla_files). 설치하면 원본 파일이 그대로 쓰이는 것과 같게.
        chain2 = main.files.chain2 or (vf and vf.chain2), clsp = main.files.clsp or (vf and vf.clsp), jcns = main.files.jcns,
        vanilla_chain = (vf and not main.files.chain2 and vf.chain2) and true or nil,
        vanilla_clsp = (vf and not main.files.clsp and vf.clsp) and true or nil,
        pfb = main.pfb,   -- 모드가 들고 온 프리팹의 사본 (있으면 게임이 이 부위를 이것으로 만들게 한다)
        id = main.id,
        sig = main.id, addons = {}, keep_physics = main.fallback6, tiny = main.tiny_mesh,
    }
    for _, ad in ipairs(addons_by_key[(main.addon_group or "") .. "#" .. part] or {}) do
        if settings.addons[ad.opt] and CH.addon_fits(ad, main) then
            CH.used_mark("used_ids", ad.id)
                        local keep_main_mat = false
            for k, v in pairs(ad.files or {}) do
                if not (keep_main_mat and k == "mdf2") then d[k] = v end
            end
            -- 애드온이 물리·충돌 파일을 가져왔으면 그것은 더 이상 '짝 방어구의 게임 원본 것'이 아니다
            if ad.files and ad.files.chain2 then d.vanilla_chain = nil end
            if ad.files and ad.files.clsp then d.vanilla_clsp = nil end
            if ad.pfb then d.pfb = ad.pfb end
            d.sig = d.sig .. "+" .. ad.opt .. (keep_main_mat and "(본체재질)" or "")
            table.insert(d.addons, ad.name)
        end
    end
    if part ~= 6 and main.direct and settings.direct ~= false then
        local okp, pth, key = pcall(CH.direct_pick, main)
        if okp and pth then
            d.pfb = pth; d.direct = key
            pcall(CH.hold_pieces, main, part, pth)
        end
    end
    -- 외형별로 고른 몸 피부 (기본 몸은 몸통 외형의 선택을 따른다).
    -- 조합(바탕·색 옵션·광택 옵션)은 CH.skin_for 가 정한다: 고정이면 기본 피부, 아니면 이 외형에 고른 것, 그것도 없으면 기본 피부.
    local skin_owner = (part == 6) and (settings.sel["2"] or "") or main.id
    local tm, tcodes = nil, nil
    if part ~= 6 then tm, tcodes = CH.tex_opts(main, part) end
    if d.mdf2 and (tm or type(settings.item_skin) == "table") then
        local zone = item_uses_skin(main)
        local m, key = nil, nil
        if zone then
            local oks, m1, k1 = pcall(CH.skin_for, skin_owner, zone)
            if oks and m1 then m, key = m1, k1 end
        end
        -- 텍스처 애드온 (몸 피부를 쓰지 않는 재질에도 적용될 수 있다. 그 텍스처를 쓰지 않는 재질이면 사본을 만들지 않는다)
        local oka, am, akey = pcall(CH.addon_for, skin_owner)
        if not (oka and am) then am, akey = nil, nil end
        if tm then   -- 외형 탭의 텍스처 옵션을 더한다 (같은 텍스처면 이쪽이 우선)
            local mm = {}
            for r, c in pairs(am or {}) do mm[r] = c end
            for r, c in pairs(tm) do mm[r] = c end
            local set = {}
            for c in (akey or ""):gmatch("[^.]+") do set[c] = true end
            for _, c in ipairs(tcodes) do set[c] = true end
            local list = {}
            for c in pairs(set) do list[#list + 1] = c end
            table.sort(list)
            am, akey = mm, table.concat(list, ".")
        end
        if m or am then
            local vkey = (key or "0.0.0") .. (akey and ("." .. akey) or "")
            local vp = skin_variant(d.mdf2, m or {}, vkey, am)
            if (not vp) and m and am then
                -- 켠 애드온의 텍스처를 쓰지 않는 재질: 피부만 바꾼 사본을 쓴다 (애드온 조합마다 같은 사본을 또 만들지 않게)
                vkey = key
                vp = skin_variant(d.mdf2, m, vkey)
            end
            if vp then d.mdf2 = vp; d.skin = vkey end
        end
    end
    CH.used_mark("used_ids", d.id)   -- (2026-12-20) 이번 실행에서 씌우려 한 외형 (CH.run_worn)
    return d
end

---------------------------------------------------------------- 방어구 특수색 (_UseSC 재질)
-- 게임은 장비를 바꿀 때 부위 메쉬마다 그 방어구의 특수색 2개를 칠한다(applySColorCore).
-- 다른 방어구 위에 외형을 씌우면 원래 방어구의 색이 그대로 남으므로(예: Gala 흰색),
-- 씌운 외형 재질의 기본 색(ColorLayer_R/G = 제작자가 정한 원래 짝 방어구 색)으로 다시 칠한다.
local PART_SC_INDEX = { [3] = 0, [2] = 1, [1] = 2, [5] = 3, [4] = 4, [6] = 5 }
local SC_METHOD = "applySColorCore(via.render.Mesh, via.Color, via.Color, System.Int32)"
local armor_ctrl = nil
local game_sc = {}      -- [GameObject 주소] = { c1, c2 } 게임이 마지막으로 칠한 색 (복원용)
local sc_dirty = {}     -- [GameObject 주소] = true  다시 칠해야 함
local sc_info = {}      -- [GameObject 주소] = { src, c1, c2, n, bad }  마지막으로 칠한 특수색 정보 (진단/자동 점검용)
-- 기준값: 오버라이드 없이 실제로 입은 방어구에 게임이 칠해 둔 특수색 (슬롯/부위별, 재질 이름별). 씌웠을 때 값과 비교하는 데 씀
local SC_REF_PATH = "wardrobe/sc_ref.json"
local sc_refs = json.load_file(SC_REF_PATH)
if type(sc_refs) ~= "table" then sc_refs = {} end
local ref_seen, ref_done = {}, {}
local sc_restore = {}   -- [GameObject 주소] = true  원래 색으로 되돌려야 함 (재질 준비 대기)
local applying_sc = false
local function find_armor_ctrl()
    if armor_ctrl then return armor_ctrl end
    pcall(function()
        local pm = sdk.get_managed_singleton("app.PlayerManager")
        local chr = pm:getMasterPlayer():get_field("<Character>k__BackingField")
        armor_ctrl = chr:call("get_ArmorCtrl")
    end)
    return armor_ctrl
end
local function pack_color(v)
    local function c(x) x = math.floor((x or 0) * 255 + 0.5); return math.max(0, math.min(255, x)) end
    return (255 << 24) | (c(v.z) << 16) | (c(v.y) << 8) | c(v.x)
end
local function material_scolors(mesh)
    local okn, n = pcall(function() return mesh:call("get_MaterialNum") end)
    for mi = 0, (okn and n or 0) - 1 do
        local nm = tostring(mesh:call("getMaterialName", mi))
        if nm:find("UseSC") then
            local r, g
            local vn = mesh:call("getMaterialVariableNum", mi) or 0
            for vi = 0, vn - 1 do
                local vname = tostring(mesh:call("getMaterialVariableName", mi, vi))
                if vname == "ColorLayer_R" then r = mesh:call("getMaterialFloat4", mi, vi) end
                if vname == "ColorLayer_G" then g = mesh:call("getMaterialFloat4", mi, vi) end
            end
            if r and g then return pack_color(r), pack_color(g) end
        end
    end
end
local function make_color(v)
    local vt = ValueType.new(sdk.find_type_definition("via.Color"))
    local ok = pcall(function() vt:set_field("rgba", v) end)
    if not ok then pcall(function() vt:write_dword(0, v) end) end
    return vt
end
local sc_debug = {}
-- 특수색을 재질에 직접 써 넣는다: 이름에 UseSC 가 든 재질의 ColorLayer_R(A색) / ColorLayer_G(B색)
-- (게임 함수 호출만으로는 값이 바뀌지 않는 경우가 있어, 게임이 칠했을 때와 같은 값을 직접 넣음)
-- own2 = { [재질 번호] = {r,g,b} } : 2번 색(ColorLayer_G)을 한 가지 색으로 덮지 않고 재질마다 자기 기본값으로 둘 때. own1 = 같은 것을 1번 색(ColorLayer_R)에.
--   (방어구 설정이 2번 색을 정하지 않은 외형: 제작자가 재질에 넣어 둔 색을 살린다. 예: Echidna 머리 애드온의 어두운 갈색 머리)
local function paint_sc(mesh, c1, c2, own2, own1)
    local function v4(c, w) return Vector4f.new((c & 0xFF) / 255, ((c >> 8) & 0xFF) / 255, ((c >> 16) & 0xFF) / 255, w) end
    local n, done = mesh:call("get_MaterialNum") or 0, 0
    for mi = 0, n - 1 do
        if tostring(mesh:call("getMaterialName", mi)):find("UseSC") then
            for vi = 0, (mesh:call("getMaterialVariableNum", mi) or 0) - 1 do
                local vn = tostring(mesh:call("getMaterialVariableName", mi, vi))
                local c = (vn == "ColorLayer_R" and c1) or (vn == "ColorLayer_G" and c2) or nil
                if c then
                    local cur = mesh:call("getMaterialFloat4", mi, vi)
                    local own = (vn == "ColorLayer_G" and own2) or (vn == "ColorLayer_R" and own1) or nil
                    if own then
                        local d = own[mi]
                        if d then mesh:call("setMaterialFloat4", mi, vi, Vector4f.new(d[1], d[2], d[3], cur and cur.w or 1.0)); done = done + 1 end
                    else
                        mesh:call("setMaterialFloat4", mi, vi, v4(c, cur and cur.w or 1.0))
                        done = done + 1
                    end
                end
            end
        end
    end
    return done
end
-- 칠한 값이 실제로 재질에 들어갔는지 다시 읽어 확인. (UseSC 재질 수, 값이 다른 칸 수)
local function verify_sc(mesh, c1, c2, own2, own1)
    local function near(f, c)
        return math.abs(f.x - (c & 0xFF) / 255) < 0.01 and math.abs(f.y - ((c >> 8) & 0xFF) / 255) < 0.01 and math.abs(f.z - ((c >> 16) & 0xFF) / 255) < 0.01
    end
    local mats, bad, fails = 0, 0, {}
    for mi = 0, (mesh:call("get_MaterialNum") or 0) - 1 do
        local mname = tostring(mesh:call("getMaterialName", mi))
        if mname:find("UseSC") then
            mats = mats + 1
            for vi = 0, (mesh:call("getMaterialVariableNum", mi) or 0) - 1 do
                local vn = tostring(mesh:call("getMaterialVariableName", mi, vi))
                local c = (vn == "ColorLayer_R" and c1) or (vn == "ColorLayer_G" and c2) or nil
                if c then
                    local f = mesh:call("getMaterialFloat4", mi, vi)
                    local okv
                    local own = (vn == "ColorLayer_G" and own2) or (vn == "ColorLayer_R" and own1) or nil
                    if own then
                        local d = own[mi]
                        okv = (d == nil) or (f ~= nil and math.abs(f.x - d[1]) < 0.01 and math.abs(f.y - d[2]) < 0.01 and math.abs(f.z - d[3]) < 0.01)
                    else
                        okv = f ~= nil and near(f, c)
                    end
                    if not okv then
                        bad = bad + 1
                        if #fails < 6 then fails[#fails + 1] = string.format("%d %s %s=%s", mi, mname, vn, f and string.format("%.3f,%.3f,%.3f", f.x, f.y, f.z) or "nil") end
                    end
                end
            end
        end
    end
    return mats, bad, fails
end
-- UseSC 재질의 이름별 ColorLayer_R/G 값
local function read_sc_mats(mesh)
    local mats, n = {}, 0
    for mi = 0, (mesh:call("get_MaterialNum") or 0) - 1 do
        local nm = tostring(mesh:call("getMaterialName", mi))
        if nm:find("UseSC") then
            local row = {}
            for vi = 0, (mesh:call("getMaterialVariableNum", mi) or 0) - 1 do
                local vn = tostring(mesh:call("getMaterialVariableName", mi, vi))
                if vn == "ColorLayer_R" or vn == "ColorLayer_G" then
                    local f = mesh:call("getMaterialFloat4", mi, vi)
                    if f then row[vn == "ColorLayer_R" and "R" or "G"] = { f.x, f.y, f.z } end
                end
            end
            mats[nm] = row; n = n + 1
        end
    end
    return mats, n
end
-- 원래(바닐라) 재질에서 게임이 칠해 둔 채색 1·2 를 읽는다. 게임은 부위의 모든 특수색 재질에 같은 두 색을 칠하므로 아무 재질이나 하나 보면 된다.
function CH.read_game_ab(go, mesh)
    local mats = read_sc_mats(mesh)
    local function pack(v) local function c(x) return math.max(0, math.min(255, math.floor(x * 255 + 0.5))) end
        return (255 << 24) | (c(v[3]) << 16) | (c(v[2]) << 8) | c(v[1]) end
    local names = {}
    for nm in pairs(mats) do names[#names + 1] = nm end
    table.sort(names)
    local out, all = nil, {}
    for _, nm in ipairs(names) do
        local row = mats[nm]
        if row.R and row.G then
            local a, b = pack(row.R), pack(row.G)
            all[#all + 1] = string.format("%s %08X/%08X", nm:sub(-18), a, b)
            out = out or { a = a, b = b }
        end
    end
    local gname = "?"
    pcall(function() gname = tostring(go:call("get_Name")) end)
    CH.T("원래 재질의 색 " .. gname .. ": " .. (#all > 0 and table.concat(all, " | ") or "특수색 재질 없음"))
    return out
end
local sc_pre = {}   -- [GameObject 주소] = 칠하기 전 재질 기본값 요약 (첫/마지막 UseSC 재질)
CH.sc_own2 = {}     -- [GameObject 주소] = { [재질 번호] = {r,g,b} } 칠하기 전 재질별 2번 색 기본값 (지역 변수 개수 제한 때문에 CH 에 둠)
CH.sc_own1 = {}     -- 같은 것의 1번 색 (2026-12-18 사용자: 채색 1 도 2 와 같은 규칙)
-- 재질별 채색 기본값을 모드 파일에서 (2026-12-19): 끼운 뒤 읽는 값은 게임이 먼저 칠하면 게임 색이 섞여 읽힌다
-- (같은 재질이 캐릭터 선택 화면에서는 FF727AFF, 필드에서는 착용 방어구 색 FF222252, 깨끗할 때는 mdf2 값 FF595653 으로 읽혔음).
-- 동기화가 외형·애드온의 mdf2 에서 꺼내 catalog 의 sc_def = { [재질 이름] = { R = {r,g,b,a}, G = {...} } } 로 적어 둔다.
-- 지금 부위에 쓰이는 외형 + 켜져 있고 맞는 애드온의 값을 재질 이름으로 찾아, 읽어 둔 재질별 기본값(CH.sc_own1/2)을 덮는다.
function CH.sc_defs_apply(go, mesh, part)
    local it = items_by_id[settings.sel[tostring(part)] or ""]
    if not it then return 0 end
    local defs = {}
    local function add(x) if type(x) == "table" and type(x.sc_def) == "table" then for nm, v in pairs(x.sc_def) do defs[nm] = v end end end
    add(it)
    for _, ad in ipairs(addons_by_key[(it.addon_group or "") .. "#" .. part] or {}) do
        if settings.addons[ad.opt] and CH.addon_fits(ad, it) then add(ad) end
    end
    if next(defs) == nil then return 0 end
    local kk = key_of(go)
    CH.sc_own1[kk] = CH.sc_own1[kk] or {}
    CH.sc_own2[kk] = CH.sc_own2[kk] or {}
    local n = 0
    for mi = 0, (mesh:call("get_MaterialNum") or 0) - 1 do
        local d = defs[tostring(mesh:call("getMaterialName", mi))]
        if type(d) == "table" then
            if type(d.R) == "table" then CH.sc_own1[kk][mi] = { d.R[1], d.R[2], d.R[3] } end
            if type(d.G) == "table" then CH.sc_own2[kk][mi] = { d.G[1], d.G[2], d.G[3] } end
            n = n + 1
        end
    end
    return n
end
local function note_pre(go, mesh)
    pcall(function()
        local first, last, names = nil, nil, {}
        local own, own1 = {}, {}
        for mi = 0, (mesh:call("get_MaterialNum") or 0) - 1 do
            local nm = tostring(mesh:call("getMaterialName", mi))
            if nm:find("UseSC") then
                local row = { name = nm }
                for vi = 0, (mesh:call("getMaterialVariableNum", mi) or 0) - 1 do
                    local vn = tostring(mesh:call("getMaterialVariableName", mi, vi))
                    if vn == "ColorLayer_R" or vn == "ColorLayer_G" then
                        local f = mesh:call("getMaterialFloat4", mi, vi)
                        if f then
                            row[vn == "ColorLayer_R" and "R" or "G"] = string.format("%.3f,%.3f,%.3f", f.x, f.y, f.z)
                            row[vn == "ColorLayer_R" and "Rn" or "Gn"] = { f.x, f.y, f.z }
                        end
                    end
                end
                if row.Rn or row.Gn then first = first or row; last = row end
                if row.Gn then own[mi] = row.Gn end
                if row.Rn then own1[mi] = row.Rn end
                if #names < 12 then names[#names + 1] = nm .. " R=" .. tostring(row.R) .. " G=" .. tostring(row.G) end
            end
        end
        sc_pre[key_of(go)] = { first = first, last = last, all = names }
        CH.sc_own2[key_of(go)] = own
        CH.sc_own1[key_of(go)] = own1
    end)
end
-- 칠한 값은 다음 프레임부터 읽힌다(같은 호출 안에서 다시 읽으면 이전 값이 나옴) → 확인은 잠시 뒤 finish_sc 에서 한다
local function note_sc(go, mesh, src, c1, c2, refkey, keep2, keep1)
    local info = { src = src, c1 = keep1 and "재질별 기본값" or string.format("%08X", c1), c2 = keep2 and "재질별 기본값" or string.format("%08X", c2), pre = sc_pre[key_of(go)],
        pending = true, t = os.clock(), n1 = c1, n2 = c2, refkey = refkey, keep2 = keep2 and key_of(go) or nil, keep1 = keep1 and key_of(go) or nil }
    local prev = sc_info[key_of(go)]
    if prev and prev.diag then info.diag = prev.diag end   -- 조사 기록은 다시 칠해도 유지
    sc_info[key_of(go)] = info
end
local function finish_sc(mesh, info)
    info.pending = nil
    local c1, c2, refkey, src = info.n1, info.n2, info.refkey, info.src
    info.n1, info.n2, info.refkey, info.t = nil, nil, nil, nil
    -- 이 외형의 원래 짝 방어구를 실제로 입었을 때의 기준값이 있으면, 지금 재질 값과 재질 이름별로 비교
    local ref = refkey and sc_refs[refkey]
    if ref and type(ref.mats) == "table" then
        pcall(function()
            local cur = read_sc_mats(mesh)
            local matched, diff = 0, 0
            for nm, row in pairs(cur) do
                local rr = ref.mats[nm]
                if rr then
                    matched = matched + 1
                    for _, ch in ipairs({ "R", "G" }) do
                        local x, y = row[ch], rr[ch]
                        if x and y and (math.abs(x[1] - y[1]) > 0.02 or math.abs(x[2] - y[2]) > 0.02 or math.abs(x[3] - y[3]) > 0.02) then diff = diff + 1 end
                    end
                end
            end
            info.ref_matched, info.ref_diff = matched, diff
        end)
    end
    local ok, mats, bad, fails = pcall(verify_sc, mesh, c1, c2, info.keep2 and CH.sc_own2[info.keep2] or nil, info.keep1 and CH.sc_own1[info.keep1] or nil)
    if ok then info.n, info.bad = mats, bad; if bad > 0 then info.fails = fails end else info.bad = -1; info.fails = { tostring(mats) } end
    -- 칠한 값이 남지 않은 경우: 원인 조사용 시험을 예약 (다음 몇 주기 동안 한 칸에 시험 값을 넣고 다시 읽어 봄)
    if ok and bad > 0 and not info.diag and settings.sc_diag == true then info.diag = { step = 0, log = {} } end
end
local function call_scolor(mesh, c1, c2, idx, direct, own2, own1)
    -- 직접 칠하기(재질 값만 바꿈)는 게임 함수를 부르지 않으므로 장비 화면이 열려 있어도 한다.
    -- (예전에는 아래의 '장비 화면에서는 안 함'이 직접 칠하기까지 막아서, 장비 화면에서 외형을 바꾸면 색이 칠해지지 않은 채로 남았다)
    if direct then
        local okp, np = pcall(paint_sc, mesh, c1, c2, own2, own1)
        sc_debug[#sc_debug + 1] = string.format("%.1f OURS direct idx=%s c1=%s c2=%s ok=%s n=%s", os.clock(), tostring(idx), own1 and "재질별" or string.format("%08X", c1), own2 and "재질별" or string.format("%08X", c2), tostring(okp), tostring(np))
        while #sc_debug > 30 do table.remove(sc_debug, 1) end
        CH.T("우리 칠하기: " .. sc_debug[#sc_debug])
        return okp
    end
    if paused_by_menu then return false end   -- 게임의 색 칠하기 함수는 장비 화면에서 부르지 않음 (다른 모드 훅과의 충돌 방지)
    local ctrl = find_armor_ctrl()
    if not ctrl or not idx then
        sc_debug[#sc_debug + 1] = string.format("ctrl=%s idx=%s", tostring(ctrl), tostring(idx))
        return false
    end
    applying_sc = true
    local ok, err = pcall(function() ctrl:call(SC_METHOD, mesh, make_color(c1), make_color(c2), idx) end)
    applying_sc = false
    sc_debug[#sc_debug + 1] = string.format("%.1f OURS call idx=%d c1=%08X c2=%08X ok=%s err=%s ctrl=%s", os.clock(), idx, c1, c2, tostring(ok), tostring(err), str(ctrl))
    while #sc_debug > 30 do table.remove(sc_debug, 1) end
    return ok
end
-- 씌운 부위: 외형 재질의 기본색으로 칠함
-- 게임이 지금 이 부위에 쓰는 특수색 (장비 색상 설정 반영): 제어 객체의 _CurrentPartsSColorA/B
local function game_current_sc(idx)
    local ctrl = find_armor_ctrl()
    if not ctrl or not idx then return nil end
    local ok, a, b = pcall(function()
        local function rd(arr)
            local c = arr:call("GetValue(System.Int32)", idx)
            return c:get_field("rgba") & 0xFFFFFFFF
        end
        return rd(ctrl:get_field("_CurrentPartsSColorA")), rd(ctrl:get_field("_CurrentPartsSColorB"))
    end)
    if ok and a and b then return a, b end
end
-- 게임이 지금 입은 방어구에 대해 계산해 둔 '기본색' (사용자가 색을 따로 지정하지 않았을 때의 색)
local function game_default_sc(idx)
    local ctrl = find_armor_ctrl()
    if not ctrl or not idx then return nil end
    local ok, a, b = pcall(function()
        local function rd(arr)
            local c = arr:call("GetValue(System.Int32)", idx)
            return c:get_field("rgba") & 0xFFFFFFFF
        end
        return rd(ctrl:get_field("_PartsDefMaterialColorA")), rd(ctrl:get_field("_PartsDefMaterialColorB"))
    end)
    if ok and a and b then return a, b end
end
-- 원래 짝 방어구의 게임 기본 특수색 (다른 방어구 위에 씌울 때 직접 설치와 같은 색을 내기 위함)
--  방어구 외형 설정(avp)의 _ArmorColorTypeSettings: 색 종류(ARMOR_COLOR_TYPE)별로 A/B 기본색을 바꾸는 규칙.
--  같은 모델을 여러 시리즈(색 종류 0/1/2..)가 함께 쓰므로, 그 모델을 쓰는 시리즈의 색 종류 중 1 → 2 → 0 순으로 고른다.
local sc_series, sc_fixed, sc_avp = nil, nil, {}
local function sc_load_tables()
    if sc_series and CH.sc_tab_done then return end
    if not sc_series then sc_series, sc_fixed = {}, { [0] = -1639967104, [1] = -993752576, [2] = -887739968 } end
    -- (2026-12-20) 게임이 방어구 정의표를 아직 다 불러오지 않은 때(인트로·타이틀 직후)에 읽으면 시리즈마다 엔진 예외가 난다
    -- (그 판의 REFramework 기록에 484번). 내 캐릭터나 타이틀/선택 모델이 준비된 뒤에 한 번만 읽는다. 그 전에는 빈 표로 둔다.
    if not (CH.pstate == "캐릭터 준비 완료" or CH.stage_found == true) then
        if not CH.sc_tab_wait then CH.sc_tab_wait = true; CH.T("방어구 정의표: 게임이 아직 준비 중이라 읽기를 미룸") end
        return
    end
    CH.sc_tab_done = true
    CH.T("방어구 정의표: 읽기 시작 (" .. tostring(CH.pstate) .. ", 타이틀/선택 모델 " .. tostring(CH.stage_found == true) .. ")")
    pcall(function()
        local names = {}
        for _, f in ipairs(sdk.find_type_definition("app.ArmorDef.ARMOR_COLOR_TYPE"):get_fields() or {}) do
            if f:is_static() then local ok, v = pcall(function() return f:get_data(nil) end); if ok and type(v) == "number" then names[f:get_name()] = v end end
        end
        -- (2026-12-20) 색 구분 번호의 게임 내부 이름 (기본값 순서 '작은 번호부터 = 하위 → α → β'가 맞는지 확인용 기록)
        local t = {}
        for nm, v in pairs(names) do t[#t + 1] = v .. "=" .. nm end
        table.sort(t)
        CH.T("방어구 색 구분: " .. table.concat(t, ", "))
        for _, f in ipairs(sdk.find_type_definition("app.ArmorDef.ARMOR_COLOR_TYPE_Fixed"):get_fields() or {}) do
            if f:is_static() then
                local ok, v = pcall(function() return f:get_data(nil) end)
                if ok and type(v) == "number" and names[f:get_name()] then sc_fixed[names[f:get_name()]] = v end
            end
        end
    end)
    pcall(function()
        local td = sdk.find_type_definition("app.ArmorDef")
        local mid, mf, mm, mc = td:get_method("ModId(app.ArmorDef.SERIES)"), td:get_method("ModSubFemaleId(app.ArmorDef.SERIES)"),
            td:get_method("ModSubMaleId(app.ArmorDef.SERIES)"), td:get_method("Color(app.ArmorDef.SERIES)")
        for _, f in ipairs(sdk.find_type_definition("app.ArmorDef.SERIES"):get_fields() or {}) do
            if f:is_static() then
                local ok, v = pcall(function() return f:get_data(nil) end)
                if ok and type(v) == "number" then
                    pcall(function()
                        local id, col = mid:call(nil, v), mc:call(nil, v)
                        CH.model_series = CH.model_series or {}
                        for _, sub in ipairs({ mf:call(nil, v), mm:call(nil, v) }) do
                            local key = string.format("%03d_%03d", id, sub)
                            sc_series[key] = sc_series[key] or {}
                            sc_series[key][col] = true
                            -- (2026-12-20) 이 모양을 쓰는 방어구 시리즈들 (같은 모양의 방어구 색 고르기)
                            local L = CH.model_series[key] or {}
                            CH.model_series[key] = L
                            local dup = false
                            for _, e in ipairs(L) do if e.s == v then dup = true end end
                            if not dup then L[#L + 1] = { s = v, ct = col } end
                        end
                    end)
                end
            end
        end
    end)
    local nk = 0
    for _ in pairs(sc_series) do nk = nk + 1 end
    CH.T("방어구 정의표: 읽기 끝 (모양 " .. nk .. "가지)")
end
local function avp_default_sc(a, g, idx, priv, want_ct)
    sc_load_tables()
    local key = a .. "_" .. g
    local ckey = priv or key
    local rec = sc_avp[ckey]
    if rec == nil then
        rec = false
        local vp, pend = avp_open(a, g, priv)
        if vp then
            pcall(function()
                rec = { change = vp:get_field("_IsChangeDefaultColor") == true, list = {} }
                local arr = vp:get_field("_ArmorColorTypeSettings")
                for i = 0, (arr and arr:call("get_Length") or 0) - 1 do
                    local st = arr:call("GetValue(System.Int32)", i)
                    rec.list[#rec.list + 1] = {
                        ct = st:get_field("_ColorType"), all = st:get_field("_IsChangeAllParts") == true, parts = st:get_field("_ArmorPartsType"),
                        ca = st:get_field("_IsChangeSColorA") == true, cb = st:get_field("_IsChangeSColorB") == true,
                        a = st:get_field("_SColorA"):get_field("rgba") & 0xFFFFFFFF, b = st:get_field("_SColorB"):get_field("rgba") & 0xFFFFFFFF,
                    }
                end
            end)
        end
        if not pend then sc_avp[ckey] = rec end
    end
    if not rec or not rec.change or #rec.list == 0 then return nil end
    local types = sc_series[key] or {}
    -- (2026-12-20 사용자 결정) 같은 모양을 쓰는 방어구가 여럿이면 기본은 하위 → α → β 순(색 구분 번호가 작은 것부터).
    -- 외형 탭의 '색'에서 고른 것(want_ct)이 그 모양에 있으면 그것. (예전 규칙: α → β → 하위)
    local ct = nil
    for k in pairs(types) do if ct == nil or k < ct then ct = k end end
    ct = ct or 1
    if want_ct ~= nil and types[want_ct] then ct = want_ct end
    local want = sc_fixed[ct]
    local A, B, hit, hasA, hasB = 0xFFFFFFFF, 0xFFFFFFFF, false, false, false
    for _, st in ipairs(rec.list) do
        if st.ct == want and (st.all or st.parts == idx) then
            hit = true
            if st.ca then A = st.a; hasA = true end
            if st.cb then B = st.b; hasB = true end
        end
    end
    if hit then return A, B, ct, hasA, hasB end
end
-- (2026-12-20) 같은 모양을 쓰는 방어구 중 어느 쪽의 오리지널 색상으로 칠할지: 외형(항목)마다 고른 색 구분 번호 (settings.sc_ct). 없으면 nil = 기본
function CH.ct_choice(it)
    local t = settings.sc_ct
    return (type(t) == "table" and it and tonumber(t[it.id])) or nil
end
-- 외형 탭 '색' 줄 (2026-12-20 시안 ColorB): 같은 모양을 쓰는 방어구가 둘 이상일 때만. 「색」 + 세트 이름 버튼(채색 1·2 견본) + 흐린 설명
function CH.ct_row(part, cur)
    local a, g = ((cur.files and cur.files.mesh) or ""):match("/[cm]h0[23]_(%d%d%d)_(%d%d%d)%d%.mesh$")
    if not a then return end
    local opts = CH.ct_opts(a, g)
    if #opts < 2 then return end
    local DIMC = 0xFFB0A7A3
    local pidx = CH.pfb_arr_idx[CH.pair_partkey[part] or ""]
    local sel = CH.ct_choice(cur)
    local have = false
    for _, o in ipairs(opts) do if o.ct == sel then have = true end end
    if not have then sel = opts[1].ct end
    -- 시안 ColorB 값 (글자 15 기준): 버튼 안쪽 여백 12, 이름·견본·버튼 사이 6, 견본 14, 버튼 높이 = 외형 칸과 같게.
    -- 버튼은 같은 줄 이어 붙이기(same_line) 대신 자리를 직접 정한다 (2026-12-20: 이어 붙인 버튼의 높이가 첫 버튼과 달랐음)
    local th = imgui.calc_text_size("가").y
    local sc = (tonumber(settings.ui_font) or 15) / 15
    local h = math.floor(th + 14)
    local pad, gap, sw = math.floor(12 * sc + 0.5), math.floor(6 * sc + 0.5), math.floor(14 * sc + 0.5)
    -- 위·아래 줄(외형 / 출처)과 띄우는 간격 (2026-12-20 요청)
    local vg = math.floor(6 * sc + 0.5)
    local q = imgui.get_cursor_pos()
    q = Vector2f.new(q.x, q.y + vg)
    imgui.set_cursor_pos(Vector2f.new(q.x, q.y + (h - th) / 2))
    imgui.text_colored("색", DIMC)
    local lw = imgui.calc_text_size("외형").x
    local fx = tonumber(CH.ui.pick_fx) or (q.x + lw + 12)
    local bx = fx
    local names = {}
    for i, o in ipairs(opts) do
        local nm = CH.series_name(o.s, nil) or ("#" .. tostring(o.s))
        names[#names + 1] = nm
        local ra, rb, hasA, hasB
        pcall(function() local x1, x2, _, h1, h2 = avp_default_sc(a, g, PART_SC_INDEX[part], eff_avp(part), o.ct); ra, rb, hasA, hasB = x1, x2, h1, h2 end)
        local tw = imgui.calc_text_size(nm).x
        local w = math.floor(pad + tw + gap + sw + gap + sw + pad)
        imgui.set_cursor_pos(Vector2f.new(bx, q.y))
        local x, y = CH.ui_spos()
        local on = o.ct == sel
        if CH.ui_button("##ct" .. part .. "_" .. i, w, on and 0xFF6E5036 or nil, h, on and 0xFF86633F or nil) and not on then
            settings.sc_ct = type(settings.sc_ct) == "table" and settings.sc_ct or {}
            settings.sc_ct[cur.id] = o.ct
            save_settings()
            for _, oo in pairs(originals) do oo.repaint = true end
            CH.T("색: " .. tostring(cur.id) .. " → " .. nm)
        end
        local hov = imgui.is_item_hovered()
        pcall(function()
            local dl = imgui.get_window_draw_list()
            if on then dl:add_rect(Vector2f.new(x, y), Vector2f.new(x + w, y + h), 0xFFFA9642, 3, 0, 1) end
            dl:add_text(Vector2f.new(x + pad, y + (h - th) / 2), 0xFFFFFFFF, nm)
            local sy = y + (h - sw) / 2
            for k, c in ipairs({ hasA and ra or false, hasB and rb or false }) do
                local x0 = x + pad + tw + gap + (k - 1) * (sw + gap)
                if c then
                    dl:add_rect_filled(Vector2f.new(x0, sy), Vector2f.new(x0 + sw, sy + sw), (c & 0xFFFFFF) | 0xFF000000, 3, 0)
                else
                    dl:add_rect_filled(Vector2f.new(x0, sy), Vector2f.new(x0 + sw, sy + sw), 0xFF312C2A, 3, 0)
                    for d = 3, sw * 2 - 3, 6 do   -- 빗금 = 이 칸은 바꾸지 않음 (시안: 3px 간격 줄무늬)
                        local p0 = Vector2f.new(x0 + math.max(0, d - sw), sy + math.min(d, sw))
                        local p1 = Vector2f.new(x0 + math.min(d, sw), sy + math.max(0, d - sw))
                        dl:add_line(p0, p1, 0xFF443D3A, 3)
                    end
                end
                dl:add_rect(Vector2f.new(x0, sy), Vector2f.new(x0 + sw, sy + sw), 0xFF978E8A, 3, 0, 1)
            end
        end)
        if hov then
            local pn = pidx and CH.series_name(o.s, pidx) or nil
            CH.tip((pn or nm) .. "\n채색 1: " .. (hasA and "바꿈" or "바꾸지 않음") .. " · 채색 2: " .. (hasB and "바꿈" or "바꾸지 않음"))
        end
        bx = bx + w + gap
    end
    -- 설명: 외형 칸과 같은 왼쪽 선, 버튼 바로 아래
    imgui.set_cursor_pos(Vector2f.new(fx, q.y + h + 2))
    local ww = 600
    pcall(function() ww = math.max(200, imgui.get_window_size().x - fx - 14) end)
    imgui.text_colored(CH.ui_wrap(string.format("이 모양은 %s 가 같이 씁니다. 방어구마다 오리지널 색상이 달라, 고른 방어구의 색으로 칠합니다.", table.concat(names, " · ")), ww), DIMC)
    local e = imgui.get_cursor_pos()
    imgui.set_cursor_pos(Vector2f.new(e.x, e.y + vg))
end
-- 그 모양을 쓰는 방어구의 선택지: 색 구분 번호마다 하나 (작은 번호부터). { { ct, s(시리즈) } … }
function CH.ct_opts(a, g)
    sc_load_tables()
    local by, out = {}, {}
    for _, e in ipairs((CH.model_series or {})[a .. "_" .. g] or {}) do
        if by[e.ct] == nil or e.s < by[e.ct] then by[e.ct] = e.s end
    end
    for ct, sv in pairs(by) do out[#out + 1] = { ct = ct, s = sv } end
    table.sort(out, function(x, y) return x.ct < y.ct end)
    return out
end
-- 방어구 이름 (게임 언어 그대로): 세트 이름(부위 없이) 또는 그 부위의 장비 이름. 한 번 읽은 것은 기억
function CH.series_name(sv, pidx)
    CH.sname = CH.sname or {}
    local k = tostring(sv) .. "/" .. tostring(pidx)
    if CH.sname[k] ~= nil then return CH.sname[k] or nil end
    local nm = nil
    pcall(function()
        local td = sdk.find_type_definition("app.ArmorDef")
        local msg = sdk.find_type_definition("via.gui.message"):get_method("get(System.Guid)")
        local guid
        if pidx then guid = td:get_method("Name(app.ArmorDef.ARMOR_PARTS, app.ArmorDef.SERIES)"):call(nil, pidx, sv)
        else guid = td:get_method("Name(app.ArmorDef.SERIES)"):call(nil, sv) end
        nm = msg:call(nil, guid)
    end)
    nm = (type(nm) == "string" and nm ~= "") and nm or nil
    CH.sname[k] = nm or false
    return nm
end
-- 오버라이드로 건드린 적 없는 착용 방어구 부위의 기준값을 기록 (게임이 칠한 그대로의 값)
local function capture_ref(go, part, slot)
    local k = key_of(go)
    if ref_done[k] or originals[k] then return end
    local now = os.clock()
    ref_seen[k] = ref_seen[k] or now
    if now - ref_seen[k] < 3 then return end
    local mesh = comp(go, "via.render.Mesh")
    if not mesh then return end
    local _, _, _, mo = mesh_ready(mesh)
    if not mo then return end
    ref_done[k] = true
    local mats, n = read_sc_mats(mesh)
    if n == 0 then return end
    local idx = PART_SC_INDEX[part]
    local rec = { mesh = str(mesh:getMesh()), mats = mats }
    pcall(function()
        local a, b = game_current_sc(idx)
        if a then rec.curA, rec.curB = string.format("%08X", a), string.format("%08X", b) end
    end)
    pcall(function()
        local ctrl = find_armor_ctrl()
        local function rd(fn) return string.format("%08X", ctrl:get_field(fn):call("GetValue(System.Int32)", idx):get_field("rgba") & 0xFFFFFFFF) end
        rec.defA, rec.defB = rd("_PartsDefMaterialColorA"), rd("_PartsDefMaterialColorB")
    end)
    pcall(function()
        local sa, sg = slot:match("^(%d%d%d)_(%d%d%d)$")
        local a, b, ct = avp_default_sc(sa, sg, idx)
        if a then rec.ruleA, rec.ruleB, rec.rule_type = string.format("%08X", a), string.format("%08X", b), ct else rec.rule = "없음" end
    end)
    sc_refs[slot .. "/" .. tostring(part)] = rec
    pcall(json.dump_file, SC_REF_PATH, sc_refs)
end
-- 조사용: 칠한 값이 남지 않는 메쉬에서 무슨 일이 일어나는지 단계별로 기록
local function sc_diag_step(mesh, dg, o)
    dg.step = dg.step + 1
    local L = dg.log
    local function f4(mi, vi) local f = mesh:call("getMaterialFloat4", mi, vi); return f and string.format("%.3f,%.3f,%.3f,%.3f", f.x, f.y, f.z, f.w) or "nil" end
    if dg.step == 1 then
        -- 대상: 첫 UseSC 재질의 ColorLayer_R
        for mi = 0, (mesh:call("get_MaterialNum") or 0) - 1 do
            local nm = tostring(mesh:call("getMaterialName", mi))
            if nm:find("UseSC") and not dg.mi then
                for vi = 0, (mesh:call("getMaterialVariableNum", mi) or 0) - 1 do
                    if tostring(mesh:call("getMaterialVariableName", mi, vi)) == "ColorLayer_R" then dg.mi, dg.vi, dg.name = mi, vi, nm break end
                end
            end
        end
        if not dg.mi then dg.step = 99 return end
        L[#L + 1] = "mat=" .. str(mesh:get_Material()) .. " mesh=" .. str(mesh:getMesh())
        L[#L + 1] = string.format("target mi=%d vi=%d %s type=%s matnum=%s", dg.mi, dg.vi, dg.name,
            tostring(mesh:call("getMaterialVariableType", dg.mi, dg.vi)), tostring(mesh:call("get_MaterialNum")))
        local oki, upi = pcall(function() return mesh:call("get_UserParamPerInstance") end)
        L[#L + 1] = "UserParamPerInstance=" .. tostring(oki and upi) .. " reapplied=" .. tostring(o and o.reapplied) .. " ready=" .. tostring(o and o.ready_flags)
        L[#L + 1] = "before=" .. f4(dg.mi, dg.vi)
        local oks, es = pcall(function() mesh:call("setMaterialFloat4", dg.mi, dg.vi, Vector4f.new(0.9, 0.1, 0.9, 1.0)) end)
        L[#L + 1] = "set(0.9,0.1,0.9) ok=" .. tostring(oks) .. " " .. tostring(es or "") .. " immediately=" .. f4(dg.mi, dg.vi)
        dg.matstr = str(mesh:get_Material())
    elseif dg.step <= 4 then
        L[#L + 1] = string.format("tick%d read=%s sameMat=%s reapplied=%s", dg.step, f4(dg.mi, dg.vi), tostring(str(mesh:get_Material()) == dg.matstr), tostring(o and o.reapplied))
        if dg.step == 3 then
            -- 다른 방법: 재질 이름으로 변수 번호를 다시 찾아 넣어 보기 / set 이후 재질 다시 지정 없이 유지되는지
            local oks = pcall(function() mesh:call("setMaterialFloat4", dg.mi, dg.vi, Vector4f.new(0.1, 0.9, 0.1, 1.0)) end)
            L[#L + 1] = "set2(0.1,0.9,0.1) ok=" .. tostring(oks)
        end
    elseif dg.step == 5 then
        L[#L + 1] = "final read=" .. f4(dg.mi, dg.vi)
        if o then o.repaint = true end   -- 시험 값이 남지 않도록 원래 색으로 다시 칠함
        -- 같은 재질의 다른 변수(ColorParam)도 같은 증상인지
        pcall(function()
            for vi = 0, (mesh:call("getMaterialVariableNum", dg.mi) or 0) - 1 do
                if tostring(mesh:call("getMaterialVariableName", dg.mi, vi)) == "ColorParam" then
                    local b4 = f4(dg.mi, vi)
                    dg.cp = vi
                    L[#L + 1] = "ColorParam before=" .. b4
                end
            end
        end)
    end
end
local function apply_scolor(go, part)
    local mesh = comp(go, "via.render.Mesh")
    if not mesh then return false end
    -- 지금 입은 방어구에 사용자가 게임에서 색을 따로 지정해 뒀으면(현재색 ≠ 게임 기본색) 어떤 외형을 씌웠든 그 색을 쓴다.
    --  (2026-12-15 사용자 결정: 외형의 짝 방어구를 입었을 때만 따르던 조건을 없앰 — 옷장은 방어구와 상관없이 덮어씌우는 도구이므로)
    --  기본색을 쓰는 중이면 아래의 일반 방식(외형 자신의 재질 기본값 + 외형 자신의 설정)으로 칠한다.
    --  → 그 외형 모드가 Fluffy 에 설치돼 있지 않아도, 설치했을 때와 같은 색이 나온다.
    local it = items_by_id[settings.sel[tostring(part)] or ""]
    local gname = ""
    pcall(function() gname = tostring(go:call("get_Name")) end)
    local ea, eg = gname:match("^[cm]h0[23]_(%d%d%d)_(%d%d%d)%d$")
    local pa, pg = ((it and it.files and it.files.mesh) or ""):match("/[cm]h0[23]_(%d%d%d)_(%d%d%d)%d%.mesh$")
    local refkey = pa and (pa .. "_" .. pg .. "/" .. tostring(part)) or nil
    local ko = originals[key_of(go)]
    -- 새로 씌운 직후의 재질 기본값을 읽어 둔다 (채색 1·2 중 방어구 설정이 정하지 않은 칸은 이 값을 그대로 살린다).
    -- 2026-12-17: 끼운 뒤 옷장이 읽기 전에 게임이 먼저 칠하면, 읽힌 값은 재질의 기본값이 아니라 게임이 칠한 색이다
    -- (에키드나 머리 애드온: 머리 재질의 2번 기본색이 어두운 갈색인데 게임이 칠한 흰색이 기본값으로 읽혀 머리가 하얗게 됨).
    -- 그래서 끼운 뒤 게임이 칠한 적이 있으면: 같은 외형에서 깨끗할 때 읽어 둔 값을 쓰고, 없으면 재질을 새로 끼워 다시 읽는다.
    if ko and ko.pre_sig ~= ko.applied then
        local kk0 = key_of(go)
        local sigkey = tostring(ko.applied) .. "|" .. tostring(ko.cur_mat_path)
        CH.pre_clean = CH.pre_clean or {}
        local gp = CH.gp_t and CH.gp_t[kk0]
        local polluted = gp ~= nil and ko.fit_t ~= nil and gp >= ko.fit_t
        local cached = CH.pre_clean[sigkey]
        if not polluted then
            ko.pre_sig = ko.applied; ko.pre_try = nil
            note_pre(go, mesh)
            CH.pre_clean[sigkey] = { pre = sc_pre[kk0], own = CH.sc_own2[kk0], own1 = CH.sc_own1[kk0] }
        elseif cached then
            ko.pre_sig = ko.applied; ko.pre_try = nil
            sc_pre[kk0], CH.sc_own2[kk0], CH.sc_own1[kk0] = cached.pre, cached.own, cached.own1
            CH.T("재질 기본색 " .. tostring(gname) .. ": 게임이 먼저 칠한 뒤라, 깨끗할 때 읽어 둔 값을 씀")
        elseif (ko.pre_try or 0) < 3 and ko.cur_mat then
            ko.pre_try = (ko.pre_try or 0) + 1
            if ko.mat then pcall(function() mesh:set_Material(ko.mat) end) end
            pcall(function() mesh:set_Material(ko.cur_mat) end)
            link_instance_param(go, mesh)
            if ko.hide_idx then
                for _, mi in ipairs(ko.hide_idx) do pcall(function() mesh:call("setMaterialsEnable", mi, false) end) end
            end
            local nowp = os.clock()
            ko.wait, ko.retry_gap, ko.last_retry, ko.tries = { t0 = nowp }, nil, nowp, 0
            ko.fit_t = nowp
            ko.repaint = true
            ko.snap = nil
            CH.T(string.format("재질 기본색 %s: 게임이 먼저 칠해 기본값을 읽을 수 없음 → 재질을 새로 끼우고 다시 읽음 (%d번째)", tostring(gname), ko.pre_try))
            return false
        else
            ko.pre_sig = ko.applied; ko.pre_try = nil
            note_pre(go, mesh)
            CH.T("재질 기본색 " .. tostring(gname) .. ": 깨끗한 값을 얻지 못함 — 지금 읽힌 값을 기본값으로 씀")
        end
    end
    -- 타이틀 화면에서 게임이 외형의 프리팹으로 직접 만든 부위: 부위 이름이 짝 방어구의 것이고 재질도 외형의 것이라,
    -- '원래 재질에서 읽은 색'은 입고 있는 방어구의 색이 아니다. 입고 있는 방어구는 만드는 장치에서 읽고, 지정한 색은 필드에서 적어 둔 값만 쓴다.
    local tdirect = last_status.stage == "title" and ko and ko.direct and true or false
    if tdirect then
        local na, ng = CH.tpf_nat(go, part)
        if na then ea, eg = na, ng end
    end
    -- 사용자가 게임에서 직접 지정한 색 (지금 입은 방어구의 것. 외형의 짝이 무엇이든 따른다). 색 칸별로 따로 본다:
    -- 게임 기본색과 다른 칸만 '지정한 색'으로 쓰고, 나머지 칸은 아래의 일반 방식(외형 자신의 기본색)대로 둔다.
    -- '게임이 지금 원하는 색'은 게임이 이 부위에 마지막으로 칠한 색으로 본다 (채색 화면에서 미리보기 중이면 미리보기 색, 취소하면 저장된 색).
    -- 제어 객체의 '지금 색' 값은 미리보기를 취소해도 미리보기 색으로 남아 있어서(2026-12-14 기록으로 확인) 그것을 믿으면
    -- 취소한 미리보기 색이 굳는다. 게임이 칠하는 것을 아직 한 번도 못 봤을 때(스크립트를 막 읽은 직후)만 그 값을 쓴다.
    local custA, custB = nil, nil
    if ea then
        local ckey = ea .. "_" .. eg .. "/" .. tostring(part)   -- 입은 방어구 자리 기준
        if last_status.stage then
            -- 타이틀·캐릭터 선택 화면: 이 모델에는 게임의 방어구 제어 객체가 없어서 지정한 색을 읽을 수 없다.
            -- 필드에서 마지막으로 확인해 적어 둔 것(캐릭터별)을 쓴다.
            -- 1순위: 바꿔 끼우기 직전에 원래 재질에서 읽어 둔 색 (게임이 방금 칠한 그대로). 게임 기본색과 다른 칸이 '직접 지정한 색'이다.
            --   기본색은 이 화면에서 읽을 곳이 없어 필드에서 적어 둔 것(settings.sc_def)을 쓴다.
            --   읽어 둔 색은 그때 보이던 캐릭터의 것이므로, 지금 묶인 캐릭터가 같을 때만 쓴다 (선택 화면에서 다른 슬롯으로 옮긴 경우 제외).
            -- 2순위: 필드에서 캐릭터별로 적어 둔 것 (기본색을 아직 적어 두지 못했거나 다른 슬롯으로 옮긴 경우).
            local ko2 = originals[key_of(go)]
            local gab = ko2 and ko2.game_ab
            local def = type(settings.sc_def) == "table" and settings.sc_def[ckey] or nil
            local rec = type(settings.sc_custom) == "table" and settings.sc_custom[ckey] or nil
            local how
            -- 선택 화면에서는 색을 비교하지 않는다: 마네킹에 게임이 칠하는 기본색이 필드에서 적어 둔 기본색과 달라
            -- (2026-12-17: 008_001 의 2번 색) 게임 기본색을 '지정한 색'으로 오인했다. 필드에서 적어 둔 값만 쓴다.
            if gab and not tdirect and last_status.stage ~= "select" and type(def) == "table" and tonumber(def.a) and tonumber(def.b) and gab.char == CH.rt.id then
                custA = gab.a ~= tonumber(def.a) and gab.a or nil
                custB = gab.b ~= tonumber(def.b) and gab.b or nil
                how = "원래 재질에서 읽음"
                -- 적어 둔 것도 맞춰 둔다
                if type(settings.sc_custom) ~= "table" then settings.sc_custom = {} end
                local na, nb = custA or false, custB or false
                if type(rec) ~= "table" or rec.a ~= na or rec.b ~= nb then settings.sc_custom[ckey] = { a = na, b = nb }; CH.sc_save = os.clock() end
            else
                if type(rec) == "table" then custA, custB = tonumber(rec.a) or nil, tonumber(rec.b) or nil end
                how = "적어 둔 값"
            end
            if ko2 and ko2.cmp_logged ~= ckey then
                ko2.cmp_logged = ckey
                CH.T(string.format("타이틀·선택 화면 채색 %s: %s → 1번 %s 2번 %s", ckey, how, custA and string.format("%08X", custA) or "지정 안 함", custB and string.format("%08X", custB) or "지정 안 함"))
            end
        else
            local g = game_sc[key_of(go)]
            local ga, gb
            if g then ga, gb = g[1], g[2] else ga, gb = game_current_sc(PART_SC_INDEX[part]) end
            local da, db = game_default_sc(PART_SC_INDEX[part])
            if ga and gb and da and db then
                -- 조사용 기록: 필드에서 색 비교에 쓰는 값 (자리·값이 바뀔 때만 한 줄)
                CH.fld_sc = CH.fld_sc or {}
                local fsig = string.format("%08X/%08X %08X/%08X %s %s", ga, gb, da, db, gname, tostring(g ~= nil))
                if CH.fld_sc[ckey] ~= fsig then
                    CH.fld_sc[ckey] = fsig
                    CH.T(string.format("필드 채색 기준 %s (오브젝트 %s, %s): 게임이 칠한 색 %08X/%08X (%s) | 게임 기본색 %08X/%08X", ckey, gname, (ko and ko.direct) and "직접 만든 부위" or "원래 부위", ga, gb, g and "칠하는 것을 봄" or "제어 객체 값", da, db))
                end
                if ga ~= da then custA = ga end
                if gb ~= db then custB = gb end
                -- 옷장이 속옷 모델을 짝 방어구로 써서 만든 부위: 게임은 채색이 꺼져 있어도 이 부위에 기본색과 다른 색을 칠한다.
                -- 그 색을 '사용자가 지정한 색'으로 보면 외형이 엉뚱한 색으로 물든다 (2026-12-16: 채색을 전혀 쓰지 않는데 속옷 외형이 적갈색으로 물듦).
                -- 그래서 이 부위는 색을 비교하지 않고, 사용자가 그 부위의 채색을 켜 두었는지(게임의 표시)로 판단한다. 꺼져 있으면 외형 자신의 기본색.
                if CH.uin and CH.uin[part] and CH.pair_nat_use then
                    local oku, ua, ub = pcall(CH.pair_nat_use, part)
                    if oku then
                        if ua == false then custA = nil end
                        if ub == false then custB = nil end
                    end
                end
                -- 게임 기본색은 방어구 자리마다 정해진 값이다. 타이틀·캐릭터 선택 화면에서는 읽을 곳이 없어 여기서 적어 둔다
                if type(settings.sc_def) ~= "table" then settings.sc_def = {} end
                local dr = settings.sc_def[ckey]
                if type(dr) ~= "table" or dr.a ~= da or dr.b ~= db then settings.sc_def[ckey] = { a = da, b = db }; CH.sc_save = os.clock() end
                -- 타이틀·캐릭터 선택 화면에서 쓸 수 있게 캐릭터별로 적어 둔다 ('지정 안 함'도 적는다). 저장은 조금 뒤에 한 번만 (미리보기 중에는 값이 계속 바뀜)
                if type(settings.sc_custom) ~= "table" then settings.sc_custom = {} end
                local rec, na, nb = settings.sc_custom[ckey], custA or false, custB or false
                if type(rec) ~= "table" or rec.a ~= na or rec.b ~= nb then
                    settings.sc_custom[ckey] = { a = na, b = nb }
                    CH.sc_save = os.clock()
                end
            end
        end
    end
    -- 지정한 색이 없는 칸: 게임이 직접 설치 때 하는 것과 같은 방식으로 칠한다.
    --  1) 기준색 = 그 부위의 '마지막 특수색 재질'의 기본값 (0~255 로 내림 변환)   ← 앵파·HOPE·Echidna 기준값으로 확인
    --  2) 원래 짝 방어구 설정에 색 종류별 기본색 규칙이 있으면 그 색으로 덮어씀
    --  3) 그 색을 부위의 모든 특수색 재질에 똑같이 칠함
    local pre = sc_pre[key_of(go)]
    local last = pre and pre.last
    if not last then
        sc_info[key_of(go)] = { src = "특수색 재질 없음" }
        return false
    end
    local function f2c(v) if not v then return 0xFFFFFFFF end
        local function c(x) return math.max(0, math.min(255, math.floor(x * 255))) end
        return (255 << 24) | (c(v[3]) << 16) | (c(v[2]) << 8) | c(v[1]) end
    local a, b, src = f2c(last.Rn), f2c(last.Gn), "재질 기본"
    local specA, specB = false, false   -- 방어구 설정(또는 게임에서 바꾼 채색)이 1번·2번 색을 정했는지
    if pa then
        local okd, ra, rb, _, hasA, hasB = pcall(avp_default_sc, pa, pg, PART_SC_INDEX[part], it and eff_avp(part), it and CH.ct_choice(it))
        if okd and ra then
            if hasA then a = ra; specA = true end
            if hasB then b = rb; specB = true end
            src = "원래 짝 기본색"
        elseif not okd then
            sc_debug[#sc_debug + 1] = "avp 색 오류: " .. tostring(ra)
        end
    end
    if custA then a = custA; specA = true end
    if custB then b = custB; specB = true end
    if custA or custB then src = "착용 방어구 색" .. ((custA and custB) and "" or (custA and " (1번 색만)" or " (2번 색만)")) end
    local o = originals[key_of(go)]
    -- 채색 규칙 (2026-12-14 2번 색, 2026-12-18 1번 색도 같이 — 사용자: 두 칸을 따로 두지 말고 늘 같이): 방어구 설정이 그 칸의 색을 정하지 않은 외형은, 2번 색을 한 가지로 덮지 않고 재질마다 제작자가 넣어 둔 기본값을 그대로 둔다.
    -- (Fluffy 설치 상태에서는 게임이 그 방어구의 기본 2번 색으로 모두 덮는다. 그 점은 설치 상태와 달라지는 것을 알고 고른 규칙.
    --  settings.sc_keep_default = false 로 두면 예전 규칙: 마지막 특수색 재질의 기본값으로 모두 덮음)
    local keep = settings.sc_keep_default ~= false
    if keep then
        local okd, nd = pcall(CH.sc_defs_apply, go, mesh, part)
        if not okd then CH.T("채색 기본값(모드 파일) 오류: " .. tostring(nd)) elseif nd == 0 then CH.T("채색 기본값: 모드 파일 값 없음 → 끼운 뒤 읽은 값 사용 (" .. tostring(part) .. ")") end
    end
    local own2 = (keep and not specB) and CH.sc_own2[key_of(go)] or nil
    local own1 = (keep and not specA) and CH.sc_own1[key_of(go)] or nil
    if o then o.sc = { a, b, own2, own1 } end   -- 타이틀·선택 화면의 '덮였는지' 확인도 같은 재질별 기본값으로 (2026-12-19: 예전엔 a,b 로만 비교해 늘 덮였다고 봄)
    local r = call_scolor(mesh, a, b, PART_SC_INDEX[part], true, own2, own1)
    note_sc(go, mesh, src, a, b, refkey, own2 ~= nil, own1 ~= nil)
    return r
end
-- 원래대로 되돌린 부위: 게임이 마지막으로 칠했던 색으로 다시 칠함
local function restore_scolor(go, part)
    local mesh = comp(go, "via.render.Mesh")
    if not mesh then return end
    local idx = PART_SC_INDEX[part]
    -- 우선 게임이 현재 쓰는 색, 없으면 게임이 마지막으로 칠했던 색으로 되돌린다
    local a, b = game_current_sc(idx)
    if not a then local g = game_sc[key_of(go)]; if g then a, b = g[1], g[2] end end
    if a then call_scolor(mesh, a, b, idx, true) end
end

local SKIN_WARM = 1.0   -- 피부를 바꿀 때 새 재질을 미리 불러 두는 시간(초)
local OUTFIT_WARM = 2.0 -- 이 게임 실행에서 처음 쓰는 외형을 미리 불러 두는 시간(초). 그동안은 이전 모습을 유지
-- 다른 부위의 물리 파일을 가리키는 프리팹 (2026-12-15, 풀드레스로 확인):
-- 모드의 팔 프리팹이 몸통의 물리 파일(ch03_094_0002.chain2)을 가리킨다. 설치하면 그 경로의 파일은 모드의 '몸통 물리' 옵션이 바꾼 것이므로
-- 팔도 그 파일로 움직인다. 옷장에서는 옵션 파일이 사본 경로에 있으므로, 부위의 물리 구성 요소가 가리키는 파일과 이름이 같은 파일을
-- 같은 모드 묶음의 다른 부위가 고르고 있으면 그 사본을 끼운다. (고른 것이 바뀌면 따라 바뀌고, 빠지면 프리팹이 가리키던 원래 파일로 되돌린다)
CH.xphys = { t = -1, map = {} }
CH.xphys_map = function()
    local X = CH.xphys
    local now = os.clock()
    if now - X.t < 0.25 then return X.map end
    X.t = now
    local m = {}
    for p = 1, 5 do
        local okd, d = pcall(desired_for, p)
        local path = okd and d and d.chain2 or nil
        if path then
            local pkg = path:match("^Art/Model/Character/wardrobe/([^/]+)/")
            local base = path:match("([^/]+)$")
            if pkg and base then m[pkg .. "|" .. base:lower()] = { path = path, part = p } end
        end
    end
    X.map = m
    return m
end
CH.xphys_sync = function(go, o, ch)
    if not o.xkey then return false end
    local e = CH.xphys_map()[o.xkey]
    local want = e and e.path or nil
    if want == o.xcur then return false end
    local path = want or o.xorig
    if not path then o.xcur = want; return false end
    ch = ch or comp(go, "via.motion.Chain2")
    if not ch then return false end
    local h = get_holder(path, "chain2")
    if not h then return false end
    pcall(function() ch:set_ChainAsset(h) end)
    pcall(function() ch:set_Enabled(true) end)
    o.xcur = want
    if want then
        tl(go, "물리: 프리팹이 가리키는 물리 파일을 같은 모드의 " .. tostring(({ "팔", "몸통", "머리", "다리", "허리" })[e.part] or e.part) .. " 부위가 고른 것으로 끼움 — " .. want:sub(-70))
    else
        tl(go, "물리: 다른 부위가 고른 물리 파일이 빠져서 프리팹이 가리키던 원래 파일로 되돌림 — " .. path:sub(-60))
    end
    return true
end
local function apply(go, d)
    local o = capture(go)
    if o.applied == d.sig and o.skin_code == d.skin then
        if o.xkey then pcall(CH.xphys_sync, go, o, nil) end
        return false
    end
    -- 같은 외형에서 몸 피부만 바뀌는 경우: 새 재질(사본)을 먼저 불러 두고 잠깐 기다린 뒤에 바꿔 끼운다.
    -- (바로 끼우면 텍스처가 올라올 때까지 검게 보이고, 그사이 다시 끼우기가 걸려 원래 방어구가 잠깐 보인다)
    if o.applied == d.sig and d.mdf2 then
        get_holder(d.mdf2, "mdf2")
        local wc = res_cache[d.mdf2]
        local sw = wc and (os.clock() - wc.t) or SKIN_WARM
        local s_idle = settings.warm_mode ~= "fixed" and CH.rm_idle ~= nil and CH.rm_idle >= 5 and sw >= 0.1
        if not s_idle and sw < SKIN_WARM then o.skin_warming = true; return false end
        if o.skin_warming then tl(go, string.format("피부 불러 두기 끝 (%.2f초, %s)", sw, s_idle and "불러오기가 끝난 것을 확인" or "정해진 시간")) end
        o.skin_warming = nil
    end
    -- 다른 외형으로 바꾸는 경우: 방금 처음 불러오기 시작한 리소스면 잠깐 기다렸다가 끼운다.
    -- (바로 끼우면 불러오는 동안 부위가 사라지거나 체크무늬로 보이고, 다시 끼우기가 한 번 걸린다)
    if o.applied ~= d.sig and settings.warm_outfit ~= false then
        get_holder(d.mesh, "mesh"); get_holder(d.mdf2, "mdf2")
        -- 끼울 때 쓰는 물리·충돌 리소스도 여기서 미리 요청한다. 끼우는 순간에 새로 만들면
        -- 한가한 프레임 수가 0으로 돌아가 뒤 부위가 한 박자씩 밀리고, 부위가 하나씩 따로 바뀌어 보인다.
        if d.chain2 then get_holder(d.chain2, "chain2") end
        if d.clsp then get_holder(d.clsp, "clsp") end
        local wm, wt = res_cache[d.mesh], d.mdf2 and res_cache[d.mdf2]
        local newest = math.max(wm and wm.t or 0, wt and wt.t or 0)
        local waited = os.clock() - newest
        -- 끝났는지 판단: 게임의 리소스 관리자가 '불러오는 중이 아님'인 프레임이 연달아 5번 (그리고 최소 0.1초).
        -- 신호를 읽지 못하면(nil) 예전처럼 정해진 시간(OUTFIT_WARM)을 기다린다. settings.warm_mode = "fixed" 면 항상 정해진 시간.
        local idle_ok = settings.warm_mode ~= "fixed" and CH.rm_idle ~= nil and CH.rm_idle >= 5 and waited >= 0.1
        if not idle_ok and waited < OUTFIT_WARM then
            if not o.warming then tl(go, "불러 두기 시작") end
            o.warming = true; return false
        end
        if o.warming then tl(go, string.format("불러 두기 끝 (%.2f초, %s)", waited, idle_ok and "불러오기가 끝난 것을 확인" or "정해진 시간")) end
    end
    o.warming = nil
    if o.hold_until and os.clock() < o.hold_until then return false end
    o.hold_until = nil
    local mesh = comp(go, "via.render.Mesh")
    if not mesh then return false end
    local hm, ht = get_holder(d.mesh, "mesh"), get_holder(d.mdf2, "mdf2")
    if not hm then return false end
    -- 이 몸체의 메쉬가 이미 이 외형의 것인지 (게임이 '외형의 메쉬를 직접 가리키는 프리팹 사본'으로 만든 부위).
    -- 그런 부위는 설치했을 때와 같은 순서로 만들어진 것이므로 메쉬와 물리를 건드리지 않고 재질만 끼운다.
    o.direct = nil
    if d.mesh and d.mesh ~= "" then
        local curp = norm(str(mesh:getMesh()))
        local gn0 = ""
        pcall(function() gn0 = tostring(go:call("get_Name")) end)
        local stem0 = d.mesh:match("/([cm]h0[23]_%d%d%d_%d%d%d%d)%.mesh$")
        -- 우리가 메쉬를 끼운 적이 없는 몸체이고(o.swapped 아님), 몸체가 이 외형의 짝 방어구 것이며, 물고 있는 메쉬가 이 외형의 것일 때
        -- (몸체 이름과 메쉬 이름은 머리글자(ch03/mh03)를 뺀 번호 부분으로 견준다: 일부 모드는 자기 파일을 mh03 이름으로 둔다)
        if not o.swapped and gn0 ~= "" and stem0 and stem0:sub(5) == gn0:sub(5) and (curp:find(norm(d.mesh) .. "]", 1, true) or curp == norm(d.mesh)) then
            o.direct = { mesh = d.mesh }
            tl(go, "직접 만든 부위: 게임이 처음부터 이 외형의 메쉬로 만듦 — 메쉬·물리는 건드리지 않음" .. (d.direct and (" (조합 " .. tostring(d.direct) .. ")") or ""))
        elseif d.direct then
            tl(go, "직접 만든 부위가 아님 (예전 방식으로 끼움): 지금 메쉬 = " .. curp)
        end
    end
    o.via_meshsetting = set_mesh_mat(go, mesh, hm, ht)
    if o.direct then hm = o.mesh or hm else o.swapped = true end
    tl(go, "끼움 " .. tostring(d.sig):sub(-40))
    -- 파츠 그룹 표시를 모두 '보임'으로 초기화 (이전 외형/이전 스크립트가 숨긴 그룹이 남지 않게). 이후 규칙이 필요한 그룹만 숨김
    -- (직접 만든 부위는 게임이 그 방어구의 규칙대로 이미 맞춰 둔 상태이므로 초기화하지 않는다)
    if not o.direct then
        pcall(function()
            local okn, total = pcall(function() return mesh:call("getPartsEnableCount") end)
            for gi = 0, ((okn and total) or 256) - 1 do mesh:call("setPartsEnable", gi, true) end
        end)
    end
    o.parts_rule = nil
    o.cur_mesh, o.cur_mat = hm, ht
    o.cur_mesh_path, o.cur_mat_path = o.direct and o.direct.mesh or d.mesh, d.mdf2
    o.tries, o.gave_up = 0, nil
    -- 준비 상태 감시 시작 (reapply_pending 이 계속 확인)
    o.ready_flags = nil
    o.wait, o.retry_gap, o.last_retry = { t0 = os.clock() }, nil, os.clock()
    -- 몸체(게임 오브젝트)가 이미 이 외형의 짝 방어구 것인지: 이름이 외형 메쉬 파일 이름과 같으면 그렇다.
    -- 그 경우 물리·충돌·관절 제약·천 시뮬레이션 구성 요소는 짝 방어구의 프리팹이 붙인 그대로이므로(= Fluffy 로 설치한 상태와 같음)
    -- 모드가 직접 가진 파일만 갈아 끼우고 나머지는 건드리지 않는다. (2026-12-15)
    local same_slot = false
    if settings.same_slot_keep ~= false and d.mesh then
        local gn = ""
        pcall(function() gn = tostring(go:call("get_Name")) end)
        local stem = d.mesh:match("/([cm]h0[23]_%d%d%d_%d%d%d%d)%.mesh$")
        same_slot = gn ~= "" and stem ~= nil and stem:sub(5) == gn:sub(5)   -- 머리글자(ch03/mh03)를 뺀 번호 부분으로 견줌
    end
    local ch = comp(go, "via.motion.Chain2")
    if ch and o.direct then
        -- 물리 옵션은 조합별 프리팹 사본에 이미 들어 있다. 고른 조합이 바뀌면 부위를 다시 만들게 하므로 여기서는 손대지 않는다.
        local curp = ""
        pcall(function() curp = norm(str(ch:get_ChainAsset())) end)
        tl(go, "물리: 게임이 만든 그대로 둠 (지금 파일 = " .. curp .. ")")
        ch = nil
    end
    if ch then
        -- 메쉬를 갈아 끼우면 뼈가 새로 생기므로 물리를 다시 걸어 줘야 한다 (다시 걸지 않으면 예전 뼈에 묶인 채라 굳어 보인다 — 2026-12-15 추정, 확인 필요).
        -- 몸체가 짝 방어구의 것이고 모드에 물리 파일이 없는 경우에도, 같은 원본 파일을 다시 끼워서 새 뼈에 다시 걸리게 한다.
        -- 원본 파일 경로를 모르는 자리(목록에 없는 방어구)는 지금 물려 있는 파일을 그대로 다시 끼운다.
        local rechain = settings.same_slot_rechain ~= false
        local hc = (rechain or not (same_slot and d.vanilla_chain)) and get_holder(d.chain2, "chain2") or nil
        if hc then
            pcall(function() ch:set_ChainAsset(hc) end)
            pcall(function() ch:set_Enabled(true) end)
            if same_slot and d.vanilla_chain then tl(go, "물리: 몸체가 짝 방어구의 것 — 같은 원본 파일을 다시 끼움 (새 뼈에 다시 걸기)")
            elseif d.vanilla_chain then tl(go, "물리: 짝 방어구의 게임 원본 것을 끼움") end
        elseif same_slot then
            local redo = false
            -- 프리팹이 가리키는 파일이 무엇인지 적어 두고, 같은 모드의 다른 부위가 그 파일을 고르고 있으면 그것을 끼운다
            local crossed = false
            pcall(function()
                local cur = ch:get_ChainAsset()
                local curp = cur ~= nil and tostring(str(cur)):match("%[(.-)%]") or nil
                local pkg = tostring(d.id or ""):match("^([^/]+)/")
                o.xkey, o.xorig, o.xcur = nil, nil, nil
                if curp and curp ~= "" and pkg then
                    o.xkey = pkg .. "|" .. curp:match("([^/]+)$"):lower()
                    if not curp:find("/wardrobe/", 1, true) then o.xorig = curp end
                    tl(go, "물리: 프리팹이 가리키는 물리 파일 = " .. curp)
                    crossed = CH.xphys_sync(go, o, ch)
                end
            end)
            if rechain and not crossed then
                pcall(function()
                    local cur = ch:get_ChainAsset()
                    if cur ~= nil then ch:set_ChainAsset(cur); redo = true end
                end)
            end
            if crossed then redo = true end
            tl(go, crossed and "물리: 몸체가 짝 방어구의 것 — 다른 부위가 고른 물리 파일로 걸림" or redo and "물리: 몸체가 짝 방어구의 것 — 물려 있던 파일을 다시 끼움 (새 뼈에 다시 걸기)" or "물리: 몸체가 짝 방어구의 것이라 그대로 둠")
        elseif settings.disable_orig_physics and not d.keep_physics then
            pcall(function() ch:set_Enabled(false) end)
        end
    end
    local cl = comp(go, "via.character.CollisionShapePreset")
    if o.direct then cl = nil end   -- 직접 만든 부위: 충돌 모양도 프리팹이 정한 그대로
    local hcl = not (same_slot and d.vanilla_clsp) and get_holder(d.clsp, "clsp") or nil
    if cl and hcl then
        pcall(function() cl:getCollisionShapePresetInfos(0):set_Resource(hcl); cl:reset() end)
    end
    -- 원래 방어구의 관절 제약은 새 외형의 뼈를 붙잡아 물리가 안 먹고 일부가 굳어 보이게 하므로 끈다 (몸체가 짝 방어구의 것이면 그대로 둔다)
    local jc = comp(go, "via.motion.JointConstraints")
    if jc and settings.disable_orig_jcns and not d.jcns and not d.keep_physics and not same_slot then
        pcall(function() jc:set_Enabled(false) end)
    end
    local gc = comp(go, "via.dynamics.GpuCloth")
    if gc and not same_slot then pcall(function() gc:set_Enabled(false) end) end
    o.applied = d.sig
    o.fit_t = os.clock()
    o.skin_code = d.skin
    o.tiny = d.tiny
    o.tiny_ok = nil
    sc_dirty[key_of(go)] = true
    return true
end

---------------------------------------------------------------- 원래 짝 방어구의 외형 설정(파츠 표시 규칙) 재현
-- 게임 공용 데이터 PlayerArmorVisualSetting.user 의 각 항목:
--   PartsPairs[] = { PartsSettings[] = { PartsNumber, PartsType(조건 만족 시), DefaultPartsType }, Pairs[] = { ArmorID, SubID, ArmorParts }, IsUseAnd }
--   타입 1 = 숨김, 2 = 보임 (앵파 다리 그룹 100 으로 확인)
-- 다른 방어구 위에 씌우면 이 규칙이 적용되지 않으므로, 씌운 외형의 원래 짝 방어구 기준으로 직접 적용한다.
local RULES_PATH = "wardrobe/visual_rules.json"
local PART_TO_ARMOR = { [3] = 0, [2] = 1, [1] = 2, [5] = 3, [4] = 4 }  -- 우리 부위 번호 → app.ArmorDef.ARMOR_PARTS
local visual_rules = json.load_file(RULES_PATH)
if type(visual_rules) ~= "table" or #visual_rules == 0 then visual_rules = nil end

local function parse_visual_setting(vs)
    local rules = {}
    local arr = vs:get_field("_ArmorVisualSettings")
    local elems = {}
    pcall(function() elems = arr:get_elements() end)
    for _, e in ipairs(elems) do
        local entry = { guid = str(e:get_field("_Guid")), pairs_list = {} }
        local pp = {}
        pcall(function() pp = e:get_field("_ArmorSettingPartsPairs"):get_elements() end)
        for _, ppe in ipairs(pp) do
            local r = { settings = {}, pairs = {}, use_and = ppe:get_field("_IsUseAnd") == true }
            local ss, ps = {}, {}
            pcall(function() ss = ppe:get_field("_ArmorVisualPartsSettings"):get_elements() end)
            pcall(function() ps = ppe:get_field("_ArmorPairSettings"):get_elements() end)
            for _, x in ipairs(ss) do
                r.settings[#r.settings + 1] = { num = x:get_field("_PartsNumber"), type = x:get_field("_PartsType"), def = x:get_field("_DefaultPartsType"), atype = x:get_field("_ArmorType") }
            end
            for _, x in ipairs(ps) do
                local id = x:get_field("_ArmorID")
                r.pairs[#r.pairs + 1] = { id = id:get_field("_ID"), sub = id:get_field("_SubID"), part = x:get_field("_ArmorParts") }
            end
            entry.pairs_list[#entry.pairs_list + 1] = r
        end
        rules[#rules + 1] = entry
    end
    return rules
end
-- 장착 중인 어느 부위의 외형 파라미터든 공용 설정을 들고 있으면 읽어서 캐시
local function try_load_visual_rules()
    if visual_rules then return end
    local ctrl = find_armor_ctrl()
    if not ctrl then return end
    for part = 0, 4 do
        local ok = pcall(function()
            local vp = ctrl:call("getArmorVisualParam(app.ArmorDef.ARMOR_PARTS)", part)
            local vs = vp and vp:get_field("_ArmorVisualSetting")
            if vs then
                local r = parse_visual_setting(vs)
                if #r > 0 then visual_rules = r; json.dump_file(RULES_PATH, r) end
            end
        end)
        if visual_rules then return end
    end
end
-- 부위의 '실제 외형 출처'(씌운 외형이면 그 원래 짝, 아니면 착용 장비): { id, sub }
local function source_of_part(p, part_info)
    local it = items_by_id[settings.sel[tostring(p)] or ""]
    if it and settings.enabled and it.files and it.files.mesh then
        local a, g = it.files.mesh:match("/[cm]h0[23]_(%d%d%d)_(%d%d%d)%d%.mesh$")
        if a then return { id = tonumber(a), sub = tonumber(g), avp = eff_avp(p) } end
        return nil
    end
    if part_info and part_info.slot then
        local a, g = part_info.slot:match("^(%d%d%d)_(%d%d%d)$")
        if a then return { id = tonumber(a), sub = tonumber(g) } end
    end
end
-- 원래 짝 방어구의 외형 파라미터(avp)를 직접 불러와, 그 부위가 가리키는 규칙 GUID 를 얻는다
local GRID_FIELD = { [0] = "_ArmorVisualSettingGridHead", [1] = "_ArmorVisualSettingGridBody", [2] = "_ArmorVisualSettingGridArm", [3] = "_ArmorVisualSettingGridWaist", [4] = "_ArmorVisualSettingGridLeg" }
local avp_cache = {}   -- ["AAA_GGG"] = { [armor part] = guid 문자열 } / false(불러오기 실패)
local function avp_grids(id, sub, priv)
    local key = priv or string.format("%03d_%03d", id, sub)
    if avp_cache[key] ~= nil then return avp_cache[key] end
    local grids = false
    local vp, pend = avp_open(string.format("%03d", id), string.format("%03d", sub), priv)
    if vp then
        grids = {}
        for ap, fname in pairs(GRID_FIELD) do
            pcall(function() grids[ap] = str(vp:get_field(fname)) end)
        end
    end
    if not pend then avp_cache[key] = grids end
    return grids
end
local function parts_rule_for(p, src_by_part)
    local me = src_by_part[p]
    local apart = PART_TO_ARMOR[p]
    if not visual_rules or not me or apart == nil then return nil end
    local grids = avp_grids(me.id, me.sub, me.avp)
    if not grids then return nil end
    local guid = grids[apart]
    if not guid or guid == ZERO_GUID or guid == "" then return nil end
    local result
    for _, entry in ipairs(visual_rules) do
        if entry.guid == guid then
            for _, r in ipairs(entry.pairs_list) do
                local hits, total = 0, #r.pairs
                for _, pr in ipairs(r.pairs) do
                    local ourp
                    for k, v in pairs(PART_TO_ARMOR) do if v == pr.part then ourp = k end end
                    local s2 = ourp and src_by_part[ourp]
                    if s2 and s2.id == pr.id and s2.sub == pr.sub then hits = hits + 1 end
                end
                local cond = (total > 0) and ((r.use_and and hits == total) or ((not r.use_and) and hits > 0))
                for _, st in ipairs(r.settings) do
                    local t = cond and st.type or st.def
                    result = result or {}
                    result[st.num] = (t ~= 1)
                end
            end
        end
    end
    return result
end

---------------------------------------------------------------- 외형별 재질 숨김
-- 원래 짝 방어구의 외형 설정이 숨기던 조각(예: 앵파 다리의 lambert1 패널)은 다른 방어구 위에서 드러나므로 숨긴다
local function mat_hidden(item, name)
    if not item then return false end
    local ov = settings.mat_vis and settings.mat_vis[item.id]
    if ov and ov[name] ~= nil then return ov[name] end
    for _, n in ipairs(item.hide_materials or {}) do if n == name then return true end end
    return false
end
---------------------------------------------------------------- 피부 톤 보정
-- 씌운 외형의 피부 재질(이름에 skin, 특수색 재질 제외)의 ColorParam(색 배율)을 조정해 얼굴 톤에 맞춘다.
-- 얼굴/목 재질은 건드리지 않는다. 메쉬를 바꾸면 값이 초기화되므로 주기마다 확인해 다시 넣는다.
local tone_cache = {}   -- [GameObject 주소] = { sig, slots = { {mi, vi, orig = {x,y,z,w}} } }
local function tone_slots(mesh, key)
    local sig = str(mesh:getMesh()) .. "|" .. str(mesh:get_Material())
    local c = tone_cache[key]
    if c and c.sig == sig then return c.slots end
    local slots = {}
    local n = mesh:call("get_MaterialNum") or 0
    for mi = 0, n - 1 do
        local nm = tostring(mesh:call("getMaterialName", mi)):lower()
        if nm:find("skin") and not nm:find("usesc") then
            local vn = mesh:call("getMaterialVariableNum", mi) or 0
            for vi = 0, vn - 1 do
                if tostring(mesh:call("getMaterialVariableName", mi, vi)) == "ColorParam" then
                    local f = mesh:call("getMaterialFloat4", mi, vi)
                    slots[#slots + 1] = { mi = mi, vi = vi, orig = { f.x, f.y, f.z, f.w } }
                    break
                end
            end
        end
    end
    tone_cache[key] = { sig = sig, slots = slots }
    return slots
end
local function tone_mul()
    local t = settings.skin_tone or {}
    if not t.on then return nil end
    local v, st = t.v or 1, t.s or 1
    local function f(c) c = math.min(1, math.max(0, c or 1)); return 1 + (c * v - 1) * st end
    return { f(t.r), f(t.g), f(t.b) }
end
-- want: {r,g,b} 배율 또는 nil(원래 값)
local function sync_tone(mesh, key, want)
    local slots = tone_slots(mesh, key)
    for _, sl in ipairs(slots) do
        local o = sl.orig
        local tx, ty, tz = o[1], o[2], o[3]
        if want then tx, ty, tz = o[1] * want[1], o[2] * want[2], o[3] * want[3] end
        local cur = mesh:call("getMaterialFloat4", sl.mi, sl.vi)
        if not cur or math.abs(cur.x - tx) > 0.001 or math.abs(cur.y - ty) > 0.001 or math.abs(cur.z - tz) > 0.001 then
            mesh:call("setMaterialFloat4", sl.mi, sl.vi, Vector4f.new(tx, ty, tz, o[4]))
        end
    end
    return #slots
end

local function sync_materials(go, part, item)
    local mesh = comp(go, "via.render.Mesh")
    if not mesh or not item then return end
    local names, hide_idx = {}, {}
    local okn, n = pcall(function() return mesh:call("get_MaterialNum") end)
    for mi = 0, (okn and n or 0) - 1 do
        local nm = tostring(mesh:call("getMaterialName", mi))
        names[#names + 1] = nm
        local hide = mat_hidden(item, nm)
        if hide then hide_idx[#hide_idx + 1] = mi end
        local oke, en = pcall(function() return mesh:call("getMaterialsEnable", mi) end)
        if oke and en == hide then pcall(function() mesh:call("setMaterialsEnable", mi, not hide) end) end
    end
    last_status.matnames = last_status.matnames or {}
    last_status.matnames[part] = names
    local o = originals[key_of(go)]
    if o then o.hide_idx = hide_idx end
end

-- 매 프레임: 숨길 재질이 있는 부위만 빠르게 확인 (메쉬를 끼운 순간 재질이 다시 보이는 깜빡임 방지)
local function frame_hide_materials()
    for k, o in pairs(originals) do
        if o.applied and (o.parts_rule or (o.hide_idx and #o.hide_idx > 0)) then
            local mesh, dead = comp(o.go, "via.render.Mesh")
            if dead then
                -- 오브젝트가 없어졌다(화면 전환으로 모델이 새로 만들어진 경우 등). 기록만 버린다.
                -- (버리지 않으면 매 프레임 예외가 나서 REFramework 기록에 초당 수십 건씩 오류가 쌓인다: 2026-12-14 확인)
                originals[k] = nil
            elseif mesh then
                if o.parts_rule then
                    for num, en in pairs(o.parts_rule) do
                        local okg, cur = pcall(function() return mesh:call("getPartsEnable", num) end)
                        if okg and cur ~= en then pcall(function() mesh:call("setPartsEnable", num, en) end) end
                    end
                end
                if o.hide_idx and #o.hide_idx > 0 then
                    for _, mi in ipairs(o.hide_idx) do
                        local oke, en = pcall(function() return mesh:call("getMaterialsEnable", mi) end)
                        if oke and en ~= false then pcall(function() mesh:call("setMaterialsEnable", mi, false) end) end
                    end
                end
            end
        end
    end
end

-- 게임을 켠 직후에 읽힌 경우, 내 캐릭터가 '준비 완료'가 된 뒤 이만큼 더 기다렸다가 동작한다.
-- 처음엔 근거 없이 8초로 넉넉히 잡았다. 추적 기록으로 본 위험 구간은 '준비 완료 전'(캐릭터를 만드는 동안)이고,
-- 준비 완료 뒤 바로 동작해도 진입된 사례가 있어(2026-12-14) 1초로 줄였다. 문제가 생기면 settings.startup_delay 로 늘린다.
local STARTUP_DELAY = (os.clock() < 120) and (tonumber(settings.startup_delay) or 1.0) or 0
local player_since = nil
---------------------------------------------------------------- 머리카락 보정 (투구별로 머리 모양을 눌러 주는 값)
-- (지역 변수 개수 제한 때문에 한 덩어리로 묶고, 밖에서는 HA 를 통해서만 쓴다)
local HA = {}
do
-- 투구 오브젝트의 app.HairAdjustController 는 '지금 입은 투구'의 보정 목록으로 머리 관절을 누른다.
-- 투구 외형을 씌웠으면 '씌운 외형의 투구' 기준 목록으로 바꿔 준다. (어떤 호출 순서가 맞는지 시험 중: HA.mode)
HA.mode = "E"      -- 적용 방식. 게임에서 시험한 결과 A·E·F 가 동작(목록을 바꾸고 다시 계산하라는 표시만 세우는 E 를 씀). nil = 끔
local hair_lists = {}             -- [경로] = { ud, t }
HA.state = nil            -- { key, hc, orig_list, orig_param, orig_helm, target, mode, t }
HA.log = {}
local function hlog(msg) HA.log[#HA.log + 1] = string.format("%.1f %s", os.clock(), msg); if #HA.log > 40 then table.remove(HA.log, 1) end end
local function hair_list_open(path)
    local c = hair_lists[path]
    if not c then
        CH.T("머리 보정 목록 열기 시작 " .. tostring(path))
        local ok, ud = pcall(function() if CH.miss(path) then error("없는 파일 (동기화가 판단)") end return sdk.create_userdata("app.user_data.HairAdjustList", path) end)
        CH.T("머리 보정 목록 열기 끝 " .. ((ok and ud) and "성공" or "실패"))
        c = { ud = ok and ud or nil, t = os.clock(), err = (not ok) and tostring(ud) or nil }
        hair_lists[path] = c
    end
    if not c.ud then return nil, c.err or "만들지 못함" end
    local n
    pcall(function() n = c.ud:get_field("ParamList"):call("get_Length") end)
    if n and n > 0 then return c.ud, n end
    if os.clock() - c.t < 5 then return nil, "읽는 중" end
    -- (2026-12-26) 다 읽었는데 0개 = 머리카락을 누르지 않는 투구라는 뜻 (Hirabami Girl 등 7개 모드). 못 읽은 것이 아니다
    if n == 0 then return c.ud, 0 end
    return nil, "목록을 읽지 못함"
end
-- 모드가 머리 모양별 보정값 파일을 따로 들고 온 경우(Ver.R 계열): 지금 머리 모양의 보정값 경로
local hair_params = {}            -- [경로] = { ud, t }
local function hair_param_path(it, hc)
    if not it or not it.hair_params then return nil end
    local hid
    pcall(function() hid = tostring(hc:get_field("_HairObj"):call("get_Name")):match("_(%d%d%d%d)$") end)
    if not hid then return nil end
    return it.hair_params .. "/p_" .. hid .. ".user"
end
local function hair_param_open(path)
    local c = hair_params[path]
    if not c then
        CH.T("머리 보정값 열기 시작 " .. tostring(path))
        local ok, ud = pcall(function() if CH.miss(path) then error("없는 파일 (동기화가 판단)") end return sdk.create_userdata("app.user_data.HairAdjustParam", path) end)
        CH.T("머리 보정값 열기 끝 " .. ((ok and ud) and "성공" or "실패"))
        c = { ud = ok and ud or nil, t = os.clock() }
        hair_params[path] = c
    end
    if not c.ud then return nil, "만들지 못함" end
    if os.clock() - c.t < 0.6 then return nil, "읽는 중" end   -- 처음 여는 파일은 내용이 조금 뒤에 채워진다
    return c.ud
end
-- 씌운 투구 외형의 보정 목록 경로: 모드가 들고 온 사본이 있으면 그것, 없으면 그 외형의 원래 짝 투구의 게임 경로
local function hair_target_path(it)
    if not it then return nil end
    if it.hair_adjust then return it.hair_adjust end
    local pa, pg = ((it.files and it.files.mesh) or ""):match("/[cm]h0[23]_(%d%d%d)_(%d%d%d)%d%.mesh$")
    if not pa then return nil end
    return string.format("Art/Model/Character/%s/%s/%s/3/Hair/%s_%s_%s3_HairAdjustList.user", CH.pre(), pa, pg, CH.pre(), pa, pg)
end
local function hair_ctrl_info(hc)
    local out = {}
    pcall(function() out.list = tostring(hc:get_field("_AdjustList"):call("ToString")) end)
    pcall(function() local p = hc:get_field("_AdjustParam"); out.param = p and tostring(p:call("ToString")) or "nil" end)
    pcall(function() out.helm = tostring(hc:get_field("_HelmParam"):call("ToString")) end)
    for _, fn in ipairs({ "_HairStyle", "_HairDispType", "_EyebrowsDispType", "_BeardDispType", "_EyelashDispType", "_JointOffsetUpdateRequired", "_IsNeedForceUpdateParts" }) do
        pcall(function() out[fn] = tostring(hc:get_field(fn)) end)
    end
    out.face = {}
    pcall(function()
        local ftr = hc:get_field("_FaceObj"):call("get_Transform")
        for _, fn in ipairs({ "_FaceHeadHash", "_FaceBackHeadHash", "_FaceEarHash" }) do
            local okj, j = pcall(function() return ftr:call("getJointByHash", hc:get_field(fn)) end)
            if okj and j then
                local sc = j:call("get_LocalScale")
                out.face[#out.face + 1] = fn .. " " .. tostring(j:call("get_Name")) .. string.format(" s=%.3f,%.3f,%.3f", sc.x, sc.y, sc.z)
            else
                out.face[#out.face + 1] = fn .. " 관절을 못 찾음"
            end
        end
    end)
    out.joints = {}
    pcall(function()
        local jl = hc:get_field("_JointList")
        for i = 0, math.min(jl:call("get_Count"), 40) - 1 do
            local j = jl:call("get_Item", i)
            local sc, ps = j:call("get_LocalScale"), j:call("get_LocalPosition")
            local row = tostring(j:call("get_Name")) .. string.format(" s=%.3f,%.3f,%.3f p=%.4f,%.4f,%.4f", sc.x, sc.y, sc.z, ps.x, ps.y, ps.z)
            -- 크기나 위치가 기본과 다른 관절만 (전부 적으면 길어짐)
            if math.abs(sc.x - 1) > 0.001 or math.abs(sc.y - 1) > 0.001 or math.abs(sc.z - 1) > 0.001 then out.joints[#out.joints + 1] = row end
        end
        out.joint_count = jl:call("get_Count")
    end)
    return out
end
-- 보정 목록의 항목 수 (못 읽으면 nil)
function HA.list_len(list)
    local ok, n = pcall(function() return list:get_field("ParamList"):call("get_Length") end)
    return ok and n or nil
end
-- 제어기에 보정 목록(과 방어구 설정)을 넣고 다시 계산시킨다. mode 는 시험할 호출 순서
local function hair_apply(hc, list, helm_vp, mode, param)
    local style = hc:get_field("_HairStyle")
    local function try(label, f) local ok, e = pcall(f); if not ok then hlog(mode .. " " .. label .. " 오류: " .. tostring(e)) end; return ok end
    if mode == "A" then
        try("list", function() hc:set_field("_AdjustList", list) end)
        try("setHairStyle", function() hc:call("setHairStyle", style) end)
    elseif mode == "B" then
        try("list", function() hc:set_field("_AdjustList", list) end)
        try("param", function() hc:set_field("_AdjustParam", list:call("getParam", style)) end)
        try("resetJointOffset", function() hc:call("resetJointOffset") end)
        try("setupJointOffset", function() hc:call("setupJointOffset") end)
        try("updateJoint", function() hc:call("updateJoint") end)
    elseif mode == "C" then
        try("list", function() hc:set_field("_AdjustList", list) end)
        if helm_vp then try("setup", function() hc:call("setup", helm_vp) end) end
    elseif mode == "D" then
        try("list", function() hc:set_field("_AdjustList", list) end)
        if helm_vp then try("setHelmParam", function() hc:call("setHelmParam", helm_vp) end) end
        try("setHairStyle", function() hc:call("setHairStyle", style) end)
    elseif mode == "E" and HA.list_len(list) == 0 then
        -- 빈 목록: 보정값 없음으로 두고, 원래 투구가 눌러 둔 머리 관절을 푼다
        try("scale reset", function() hc:call("updateJointScaleReset") end)
        try("offset reset", function() hc:call("resetJointOffset") end)
        try("list", function() hc:set_field("_AdjustList", list) end)
        try("param", function() hc:set_field("_AdjustParam", nil) end)
        try("flags", function() hc:set_field("_JointOffsetUpdateRequired", true); hc:set_field("_IsNeedForceUpdateParts", true) end)
    elseif mode == "E" then
        try("list", function() hc:set_field("_AdjustList", list) end)
        try("param", function() hc:set_field("_AdjustParam", list:call("getParam", style)) end)
        try("flags", function() hc:set_field("_JointOffsetUpdateRequired", true); hc:set_field("_IsNeedForceUpdateParts", true) end)
    elseif mode == "F" then
        try("list", function() hc:set_field("_AdjustList", list) end)
        try("param", function() hc:set_field("_AdjustParam", list:call("getParam", style)) end)
        try("updateJointScaleReset", function() hc:call("updateJointScaleReset") end)
        try("setupJointOffset", function() hc:call("setupJointOffset") end)
        try("updateJointList", function() hc:call("updateJointList") end)
        try("updateJoint", function() hc:call("updateJoint") end)
        try("updateChain2", function() hc:call("updateChain2") end)
    end
    -- 모드가 이 머리 모양용 보정값을 따로 들고 왔으면 그것으로 덮어쓰고 관절을 다시 계산
    if param then
        try("param(모드 것)", function() hc:set_field("_AdjustParam", param) end)
        try("flags", function() hc:set_field("_JointOffsetUpdateRequired", true); hc:set_field("_IsNeedForceUpdateParts", true) end)
    end
end
local function hair_restore()
    local st = HA.state
    HA.state = nil
    if not st then return end
    pcall(function()
        if st.orig_helm and (st.mode == "C" or st.mode == "D") then
            hair_apply(st.hc, st.orig_list, st.orig_helm, st.mode)
        else
            hair_apply(st.hc, st.orig_list, nil, st.mode == "C" and "B" or st.mode)
        end
    end)
    hlog("되돌림")
end
-- 매 주기: 씌운 투구 기준으로 유지 (HA.mode 가 정해져 있을 때만)
local function hair_follow(parts, female)
    local mode = HA.mode
    local it = items_by_id[settings.sel["3"] or ""]
    local pt = parts and parts[3]
    local on = mode and settings.enabled and not (settings.pause_on_menu and paused_by_menu) and female and it and pt
    local hc = on and comp(pt.go, "app.HairAdjustController") or nil
    if not hc then if HA.state then hair_restore() end return end
    local key = key_of(pt.go)
    if HA.state and (HA.state.key ~= key or HA.state.item ~= it.id or HA.state.mode ~= mode) then hair_restore() end
    local target = hair_target_path(it)
    if not target then return end
    local cur, curp = nil, nil
    pcall(function() cur = tostring(hc:get_field("_AdjustList"):call("ToString")) end)
    pcall(function() local p = hc:get_field("_AdjustParam"); curp = p and tostring(p:call("ToString")) or "" end)
    local ppath = hair_param_path(it, hc)
    if cur and cur:find(target, 1, true) and (not ppath or (curp and curp:find(ppath, 1, true))) then return end   -- 이미 맞춰져 있음
    if HA.state and (os.clock() - (HA.state.t or 0)) < 1.0 then return end
    local list, why = hair_list_open(target)
    if not list then
        if why ~= "읽는 중" and not (HA.state and HA.state.failed == target) then hlog("목록을 못 읽음: " .. target .. " (" .. tostring(why) .. ")") end
        if why ~= "읽는 중" then HA.state = HA.state or { key = key, hc = hc, item = it.id, mode = mode, t = os.clock(), orig_list = hc:get_field("_AdjustList"), orig_param = hc:get_field("_AdjustParam"), orig_helm = hc:get_field("_HelmParam") }; HA.state.failed = target; HA.state.t = os.clock() + 30 end
        return
    end
    -- 게임이 외형의 프리팹으로 직접 만든 투구는 이미 (다른 자리에 있는) 빈 목록을 갖고 있다: 할 일 없음
    if why == 0 and HA.list_len(hc:get_field("_AdjustList")) == 0 then return end
    if not HA.state then
        HA.state = { key = key, hc = hc, item = it.id, mode = mode, t = 0, orig_list = hc:get_field("_AdjustList"), orig_param = hc:get_field("_AdjustParam"), orig_helm = hc:get_field("_HelmParam") }
    end
    local param = nil
    if ppath then
        local pu, pwhy = hair_param_open(ppath)
        if not pu and pwhy == "읽는 중" then return end
        param = pu
    end
    HA.state.t = os.clock()
    local pa, pg = ((it.files and it.files.mesh) or ""):match("/[cm]h0[23]_(%d%d%d)_(%d%d%d)%d%.mesh$")
    local vp = pa and avp_open(pa, pg, eff_avp(3)) or nil
    hair_apply(hc, list, vp, mode, param)
    HA.state.applied = (HA.state.applied or 0) + 1
    hlog(string.format("적용 %s → %s (%d번째)", mode, target, HA.state.applied))
end
HA.follow, HA.restore, HA.ctrl_info, HA.target_path, HA.list_open, HA.param_path = hair_follow, hair_restore, hair_ctrl_info, hair_target_path, hair_list_open, hair_param_path

-- 방어구 설정 따라가기:
-- 게임의 방어구 제어 객체는 부위별 방어구 설정을 _VisualParamCache 에서 먼저 찾고, 비어 있으면 입은 방어구의 것을 쓴다.
-- 씌운 부위의 칸에 '씌운 외형의 설정'을 넣어 두면, 게임이 맨몸 숨김·무기 꺼냄 규칙·머리/눈썹/수염 표시·머리 크기 등을
-- 스스로 그 외형 기준으로 처리한다. (2026-12 게임에서 확인: 칸에 넣은 값이 유지되고, 머리 표시가 그 설정대로 바뀜)
HA.avp_on = true
HA.avp_set = {}        -- [방어구 부위 번호 0~4] = 우리가 넣어 둔 설정
HA.avp_log = {}
local function alog(msg) HA.avp_log[#HA.avp_log + 1] = string.format("%.1f %s", os.clock(), msg); if #HA.avp_log > 30 then table.remove(HA.avp_log, 1) end end
local function avp_game_update(ctrl, idxs, helm_changed, parts)
    local function try(label, f) local ok, e = pcall(f); if not ok then alog(label .. " 오류: " .. tostring(e)) end end
    -- 순서가 중요하다: applyUpdateArmorParts 는 그 부위의 조각 표시를 기본값으로 되돌리므로 먼저 부르고,
    -- 그 뒤에 몸통/허리 조각과 무기 꺼냄·넣음 조각을 지금 상태 기준으로 다시 맞춘다.
    -- (Zoh Shia 로 확인: 무기 조각을 맞춘 뒤 applyUpdateArmorParts 를 부르면 숨긴 조각이 다시 켜짐)
    for _, idx in ipairs(idxs) do try("applyUpdateArmorParts " .. idx, function() ctrl:call("applyUpdateArmorParts", idx) end) end
    try("setBodyPartsEnable", function() ctrl:call("setBodyPartsEnable") end)
    try("setWaistPartsEnable", function() ctrl:call("setWaistPartsEnable") end)
    try("updateWpOnParts", function() ctrl:call("updateWpOnParts", ctrl:call("get_IsWeaponOn") == true) end)
    if helm_changed and parts and parts[3] then
        local hc = comp(parts[3].go, "app.HairAdjustController")
        if hc then
            try("setHelmParam", function() hc:call("setHelmParam", ctrl:call("getArmorVisualParam", 0)) end)
            try("flags", function() hc:set_field("_JointOffsetUpdateRequired", true); hc:set_field("_IsNeedForceUpdateParts", true) end)
        end
    end
end
-- early = 방금 메쉬를 바꿔 끼운 바퀴(아직 '준비 완료' 전). 이때는 이미 끼워진 부위만 다루고, 자리 잡은 뒤 한 번 더 맞춘다
-- (자리 잡을 때까지 기다리면 그사이 1초 가까이 조각이 전부 보인다: Zoh Shia 날개가 잠깐 펼쳐져 보이는 현상)
local function stage_helm_sync(parts, female)
    local hc = parts and parts[3] and comp(parts[3].go, "app.HairAdjustController")
    if not hc then return end
    local on = HA.avp_on and settings.enabled and female
    local want
    local it = on and items_by_id[settings.sel["3"] or ""] or nil
    if it then
        local o = originals[key_of(parts[3].go)]
        if not o or not o.applied or o.warming then return end   -- 아직 끼우기 전
        local pa, pg = ((it.files and it.files.mesh) or ""):match("/[cm]h0[23]_(%d%d%d)_(%d%d%d)%d%.mesh$")
        if pa then
            local vp, pend = avp_open(pa, pg, eff_avp(3))
            if pend then return end
            want = vp
        end
    end
    local key = key_of(parts[3].go)
    local st = HA.stage_helm
    if st and st.key ~= key then st = nil; HA.stage_helm = nil end
    local function push(vp)
        local ok, e = pcall(function()
            hc:call("setHelmParam", vp)
            hc:set_field("_JointOffsetUpdateRequired", true); hc:set_field("_IsNeedForceUpdateParts", true)
        end)
        if not ok then alog("머리 설정 오류: " .. tostring(e)) end
        return ok
    end
    if want then
        if not st then st = { key = key, orig = hc:get_field("_HelmParam") }; HA.stage_helm = st end
        -- 2026-12-17: '내가 넣었다'는 기억(st.cur)이 아니라 지금 실제로 들어 있는 설정과 비교한다.
        -- (캐릭터 선택 화면에서는 게임이 장비를 다시 반영하면서 머리 설정을 원래 것으로 되돌린다. 기억만 보면 되돌려진 것을 모르고,
        --  그 결과 머리 부위 외형이 '머리카락 숨김'인데도 캐릭터의 원래 머리카락이 같이 보였다.)
        -- 되돌려질 때마다 다시 넣되, 게임과 매 프레임 다투지 않도록 0.3초에 한 번까지만, 연속 30번이면 그만둔다.
        local same = false
        pcall(function() local now = hc:get_field("_HelmParam"); same = now ~= nil and now:get_address() == want:get_address() end)
        if same then
            st.n = 0
        elseif (st.n or 0) < 30 and os.clock() - (st.t or 0) >= 0.3 then
            local again = st.cur ~= nil
            if push(want) then
                st.cur = want; st.t = os.clock(); st.n = (st.n or 0) + 1
                if not again then alog("머리 설정 반영 (타이틀/캐릭터 선택 모델)")
                elseif st.n <= 3 or st.n == 30 then alog("머리 설정: 게임이 원래 것으로 되돌려서 다시 넣음 (" .. st.n .. "번째" .. (st.n == 30 and ", 더는 넣지 않음" or "") .. ")") end
            end
        end
    elseif st then
        if st.orig then push(st.orig) end
        HA.stage_helm = nil
        alog("머리 설정 되돌림 (타이틀/캐릭터 선택 모델)")
    end
end
local function avp_sync(parts, female, early)
    local ctrl = find_armor_ctrl()
    if not ctrl then HA.avp_set = {}; stage_helm_sync(parts, female) return end
    local okc, cache = pcall(function() return ctrl:get_field("_VisualParamCache") end)
    if not okc or not cache then return end
    local on = HA.avp_on and settings.enabled and not (settings.pause_on_menu and paused_by_menu) and female
    local changed, helm_changed = {}, false
    -- 먼저 부위별로 넣을 설정을 구한다. 하나라도 아직 읽는 중이면 이번 바퀴는 아무것도 바꾸지 않는다
    -- (읽는 중에는 임시로 게임 원본 설정이 돌아오는데, 그것을 넣으면 잠깐 엉뚱한 설정으로 보이고 갱신도 두 번 걸린다)
    local wants, skip = {}, {}
    for p = 1, 5 do
        local it = on and parts and parts[p] and not (CH.off_parts and CH.off_parts[p]) and items_by_id[settings.sel[tostring(p)] or ""] or nil
        if early then
            local o = parts and parts[p] and originals[key_of(parts[p].go)]
            if not it or not o or not o.applied or o.warming then skip[p] = true; it = nil end
        end
        if it then
            local pa, pg = ((it.files and it.files.mesh) or ""):match("/[cm]h0[23]_(%d%d%d)_(%d%d%d)%d%.mesh$")
            if pa then
                local vp, pend = avp_open(pa, pg, eff_avp(p))
                if pend then return end
                wants[p] = vp
            end
        end
    end
    for p = 1, 5 do if not skip[p] then
        local idx = PART_TO_ARMOR[p]
        local want = wants[p]
        local cur = nil
        pcall(function() cur = cache:call("GetValue(System.Int32)", idx) end)
        local mine = HA.avp_set[idx]
        if want then
            local same = false
            pcall(function() same = cur ~= nil and cur:get_address() == want:get_address() end)
            if not same then
                local okw = pcall(function() cache:call("Set", idx, want) end)
                if okw then
                    HA.avp_set[idx] = want
                    changed[#changed + 1] = idx
                    if idx == 0 then helm_changed = true end
                    -- 설정이 바뀌면 기본색 규칙도 달라질 수 있으므로 그 부위를 다시 칠한다 (다른 부위의 항목을 바꿔서 설정이 따라 바뀐 경우 포함)
                    local o = parts[p] and originals[key_of(parts[p].go)]
                    if o then o.repaint = true end
                end
            end
        elseif mine then
            pcall(function() if cur ~= nil and cur:get_address() == mine:get_address() then cache:call("Set", idx, nil) end end)
            HA.avp_set[idx] = nil
            changed[#changed + 1] = idx
            if idx == 0 then helm_changed = true end
        end
    end end
    -- 메쉬를 바꿔 끼우면 조각 표시가 모두 '보임'으로 돌아간다. 설정은 그대로여도(같은 모드의 다른 변형 등) 끼운 것이 달라졌으면 다시 맞춘다
    local sig, over = {}, {}
    for p = 1, 5 do
        local o = parts and parts[p] and originals[key_of(parts[p].go)]
        sig[#sig + 1] = o and (tostring(o.applied) .. "#" .. tostring(o.reapplied or 0) .. "#" .. tostring(o.hard_total or 0)) or "-"
        if HA.avp_set[PART_TO_ARMOR[p]] then over[#over + 1] = PART_TO_ARMOR[p] end
    end
    sig = table.concat(sig, "|")
    if #changed > 0 then
        avp_game_update(ctrl, changed, helm_changed, parts)
        alog("설정 반영: 부위 " .. table.concat(changed, ","))
        HA.avp_sig = sig
    elseif sig ~= HA.avp_sig then
        HA.avp_sig = sig
        if #over > 0 then
            avp_game_update(ctrl, over, false, parts)
            alog("조각 다시 맞춤: 부위 " .. table.concat(over, ","))
        end
    end
    if early then HA.avp_sig = nil end   -- 자리 잡은 뒤 한 번 더 맞추도록
end
local function avp_clear()
    local ctrl = find_armor_ctrl()
    if not ctrl then
        HA.avp_set = {}
        -- 타이틀/캐릭터 선택 모델: 머리 제어기에 넣었던 설정을 원래 것으로
        local st = HA.stage_helm
        HA.stage_helm = nil
        if st and st.orig and last_parts and last_parts[3] and key_of(last_parts[3].go) == st.key then
            pcall(function()
                local hc = comp(last_parts[3].go, "app.HairAdjustController")
                hc:call("setHelmParam", st.orig)
                hc:set_field("_JointOffsetUpdateRequired", true); hc:set_field("_IsNeedForceUpdateParts", true)
            end)
        end
        return
    end
    local changed, helm_changed = {}, false
    pcall(function()
        local cache = ctrl:get_field("_VisualParamCache")
        for idx = 0, 4 do
            local mine = HA.avp_set[idx]
            if mine then
                local cur = cache:call("GetValue(System.Int32)", idx)
                if cur ~= nil and cur:get_address() == mine:get_address() then cache:call("Set", idx, nil) end
                changed[#changed + 1] = idx
                if idx == 0 then helm_changed = true end
            end
        end
    end)
    HA.avp_set = {}
    if #changed > 0 then avp_game_update(ctrl, changed, helm_changed, last_parts) end
end
HA.avp_sync, HA.avp_clear = avp_sync, avp_clear
-- 타이틀·캐릭터 선택 모델용: 끼우고 칠한 직후의 재질 값을 기억해 두었다가, 게임이 덮어쓰면 되돌린다.
-- 이 모델들은 화면을 고칠 때(슬롯을 옮겼다 돌아올 때 등) 게임이 피부·색 값을 '재질 번호와 변수 번호'로 다시 써 넣는다.
-- 번호는 원래 입은 방어구의 재질 배열 기준이라, 씌운 외형에서는 엉뚱한 변수에 들어가 색이 틀어진다 (Blader 로 확인: VFX_Param4/9 에 피부 값이 들어감).
function HA.snap_take(mesh)
    local snap = {}
    for mi = 0, (mesh:call("get_MaterialNum") or 0) - 1 do
        local row = {}
        for vi = 0, (mesh:call("getMaterialVariableNum", mi) or 0) - 1 do
            if tonumber(mesh:call("getMaterialVariableType", mi, vi)) == 4 then
                local f = mesh:call("getMaterialFloat4", mi, vi)
                if f then row[vi] = { f.x, f.y, f.z, f.w } end
            else
                local okf, v = pcall(function() return mesh:call("getMaterialFloat", mi, vi) end)
                if okf and tonumber(v) then row[vi] = tonumber(v) end
            end
        end
        snap[mi] = row
        -- 재질에 물린 텍스처 (게임이 피부 텍스처를 '몇 번째 칸'으로 다시 꽂는다: 씌운 외형에서는 엉뚱한 칸에 들어감)
        local tx = {}
        pcall(function()
            for ti = 0, (mesh:call("getMaterialTextureNum", mi) or 0) - 1 do
                tx[ti] = { path = str(mesh:call("getMaterialTexture", mi, ti)) }
            end
        end)
        row.__tex = tx
    end
    return snap
end
-- 값 네 개짜리 변수만 빠르게 비교 (매 주기용). 달라진 것이 있으면 true
function HA.snap_changed(mesh, snap)
    for mi, row in pairs(snap) do
        for ti, t in pairs(row.__tex or {}) do
            if str(mesh:call("getMaterialTexture", mi, ti)) ~= t.path then return true end
        end
        for vi, v in pairs(row) do
            if vi ~= "__tex" and type(v) == "table" then
                local f = mesh:call("getMaterialFloat4", mi, vi)
                if f and (math.abs(f.x - v[1]) > 0.002 or math.abs(f.y - v[2]) > 0.002 or math.abs(f.z - v[3]) > 0.002 or math.abs(f.w - v[4]) > 0.002) then return true end
            end
        end
    end
    return false
end
-- 모든 변수를 기억해 둔 값으로 되돌림. 되돌린 개수
-- 텍스처가 바뀐 칸의 수. (텍스처를 직접 다시 꽂는 setMaterialTexture 는 쓰지 않는다: 호출하면 게임이 강제 종료됨 - 2026-12-14 확인)
function HA.snap_tex_changed(mesh, snap)
    local n = 0
    for mi, row in pairs(snap) do
        for ti, t in pairs(row.__tex or {}) do
            if str(mesh:call("getMaterialTexture", mi, ti)) ~= t.path then n = n + 1 end
        end
    end
    return n
end
function HA.snap_restore(mesh, snap)
    local n = 0
    -- 되돌려도 곧바로 또 바뀌기를 거듭하는 값은 게임이 계속 움직이는 값(재질 애니메이션)이다. 덮어쓴 것이 아니므로 기억에서 빼고 그대로 둔다
    -- (2026-12-27: CYPURRPUNK 팔을 타이틀에서 0.1초마다 되돌려 효과가 멈칫거리고 기록이 쌓임)
    HA.snap_live = HA.snap_live or setmetatable({}, { __mode = "k" })
    local lv, now, live = HA.snap_live[snap], os.clock(), nil
    if not lv or now - lv.t > 0.5 then lv = { t = now, c = {} }; HA.snap_live[snap] = lv end
    lv.t = now
    local function again(mi, row, vi)
        local k = mi * 10000 + vi
        lv.c[k] = (lv.c[k] or 0) + 1
        if lv.c[k] < 8 then return end
        row[vi] = nil
        live = live or {}
        pcall(function() live[#live + 1] = str(mesh:call("getMaterialName", mi)) .. "." .. str(mesh:call("getMaterialVariableName", mi, vi)) end)
    end
    for mi, row in pairs(snap) do
        for vi, v in pairs(row) do
            if vi == "__tex" then
                -- 위에서 처리
            elseif type(v) == "table" then
                local f = mesh:call("getMaterialFloat4", mi, vi)
                if f and (math.abs(f.x - v[1]) > 0.002 or math.abs(f.y - v[2]) > 0.002 or math.abs(f.z - v[3]) > 0.002 or math.abs(f.w - v[4]) > 0.002) then
                    mesh:call("setMaterialFloat4", mi, vi, Vector4f.new(v[1], v[2], v[3], v[4]))
                    n = n + 1
                    again(mi, row, vi)
                end
            else
                local okf, cur = pcall(function() return mesh:call("getMaterialFloat", mi, vi) end)
                if okf and tonumber(cur) and math.abs(tonumber(cur) - v) > 0.0005 then
                    mesh:call("setMaterialFloat", mi, vi, v)
                    n = n + 1
                    again(mi, row, vi)
                end
            end
        end
    end
    return n, live
end
HA.prefetch = function(parts)
    if not (settings.enabled and parts) then return end
    for p = 1, 5 do
        local it = parts[p] and items_by_id[settings.sel[tostring(p)] or ""] or nil
        if it then
            local pa, pg = ((it.files and it.files.mesh) or ""):match("/[cm]h0[23]_(%d%d%d)_(%d%d%d)%d%.mesh$")
            if pa then avp_open(pa, pg, eff_avp(p)) end
            if p == 3 then
                local target = hair_target_path(it)
                if target then hair_list_open(target) end
                local hc = comp(parts[3].go, "app.HairAdjustController")
                local ppath = hc and hair_param_path(it, hc) or nil
                if ppath then hair_param_open(ppath) end
            end
        end
    end
end
end

local install_hooks   -- 아래(후킹 정의 부분)에서 채움
---------------------------------------------------------------- 캐릭터별 외형
-- 지금 캐릭터: 세이브 관리자의 현재 슬롯. 열쇠는 헌터 ID(캐릭터를 지우고 새로 만들면 달라짐), 없으면 슬롯 번호.
function CH.now()
    local id, name, slot
    pcall(function()
        local function S(v)
            if v == nil or type(v) == "string" then return v end
            local ok, r = pcall(function() return v:call("ToString") end)
            return ok and tostring(r) or nil
        end
        local sdm = sdk.get_managed_singleton("app.SaveDataManager")
        if not sdm then return end
        slot = tonumber(sdm:get_field("CurrentUserDataIndex"))
        local sv = sdm:call("getCurrentUserSaveData")
        if not sv then return end
        local hid = S(sv:get_field("HunterId"))
        local bd = sv:get_field("_BasicData")
        name = bd and S(bd:get_field("CharName")) or nil
        if hid and hid ~= "" then id = hid elseif slot and slot >= 0 then id = "slot" .. tostring(slot) end
    end)
    return id, name, slot
end
function CH.blank()
    -- sc_custom = 게임의 방어구 채색에서 직접 지정한 색을 필드에서 확인해 적어 둔 것 (타이틀·캐릭터 선택 화면에서 쓰기 위함)
    return { sel = {}, addons = {}, item_skin = {}, hair = {}, skin_tone = { on = false, s = 1.0, v = 1.0, r = 1.0, g = 1.0, b = 1.0 }, sc_custom = {} }
end
function CH.sync()
    local now = os.clock()
    if now - CH.rt.t < 1.0 then return end
    CH.rt.t = now
    local id, name, slot = CH.now()
    last_status.char = { id = id, name = name, slot = slot, bound = CH.rt.id }
    if not id or settings_frozen then return end
    if type(settings.chars) ~= "table" then settings.chars = {} end
    if id == CH.rt.id then
        local p = settings.chars[id]
        if p and (p.name ~= name or p.slot ~= slot) then p.name, p.slot = name or p.name, slot end
        return
    end
    -- 이전 캐릭터의 구성을 그 칸에 남긴다
    local old = CH.rt.id and settings.chars[CH.rt.id]
    if old then for _, k in ipairs(CH.keys) do old[k] = settings[k] end end
    local p = settings.chars[id]
    if type(p) ~= "table" then
        local sk = slot and ("slot" .. tostring(slot))
        if sk and sk ~= id and type(settings.chars[sk]) == "table" then
            p = settings.chars[sk]; settings.chars[sk] = nil          -- 헌터 ID 가 나중에 생긴 경우: 슬롯 번호로 적어 둔 것을 옮김
        elseif next(settings.chars) == nil then
            p = {}; for _, k in ipairs(CH.keys) do p[k] = settings[k] end   -- 처음 한 번: 지금까지의 구성은 지금 캐릭터의 것
        else
            p = CH.blank()                                          -- 처음 보는 캐릭터: 빈 구성에서 시작
        end
        settings.chars[id] = p
    end
    p.name, p.slot = name or p.name, slot
    local blank = CH.blank()
    for _, k in ipairs(CH.keys) do
        -- 빈 표는 파일에 남지 않으므로 다시 만든다. 표가 아닌 값(얼굴 피부 face_skin = 코드 글자)은 그대로 둔다
        -- (2026-12-22: 예전에는 표가 아니면 모두 기본값으로 바꿔서, 게임을 다시 켜면 고른 얼굴 피부가 지워졌음)
        if p[k] == nil or (type(blank[k]) == "table" and type(p[k]) ~= "table") then p[k] = blank[k] end
        settings[k] = p[k]
    end
    CH.rt.id = id
    CH.T("캐릭터 구성 묶음: 슬롯 " .. tostring(slot) .. " " .. tostring(name))
    save_settings()
end
-- 다른 구성을 지금 캐릭터에 덮어쓴다 (피부 톤은 캐릭터 얼굴에 맞춘 값이라 옮기지 않는다)
function CH.deep(v)
    if type(v) ~= "table" then return v end
    local r = {}
    for k, x in pairs(v) do r[k] = CH.deep(x) end
    return r
end
function CH.take(src)
    if type(src) ~= "table" then return end
    -- 부위별 외형과 애드온은 통째로 바꾸고, 외형별로 적어 두는 것(피부 고르기·머리카락 숨김)은 가져온 것만 덮어쓴다
    for _, k in ipairs({ "sel", "addons" }) do settings[k] = CH.deep(src[k] or {}) end
    for _, k in ipairs({ "item_skin", "hair" }) do
        if type(settings[k]) ~= "table" then settings[k] = {} end
        for id, v in pairs(type(src[k]) == "table" and src[k] or {}) do settings[k][id] = CH.deep(v) end
    end
    save_settings()
end

-- 타이틀·캐릭터 선택 화면의 캐릭터: 필드의 플레이어가 아니라 이벤트용/진열용 모델이다 (방어구 제어 객체 없음).
-- 부위 오브젝트 구성은 필드와 같고 투구에 머리 제어기(HairAdjustController)가 붙어 있으므로, 그것을 실마리로 찾는다.
-- 헌터 캐릭터(다른 플레이어·동행 헌터)나 NPC 는 제외. 둘 다 있으면 진열용(캐릭터 선택)을 이벤트용(타이틀)보다 우선.
function CH.stage()
    CH.st_calls = (CH.st_calls or 0) + 1
    if CH.st_calls <= 3 or CH.st_calls % 40 == 0 then CH.T("타이틀/선택 모델 찾기 (" .. CH.st_calls .. "번째)") end
    local scene = sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"), sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
    if not scene then return nil end
    local arr = scene:call("findComponents(System.Type)", sdk.typeof("app.HairAdjustController"))
    local n = arr and arr:call("get_Length") or 0
    local best, best_rank
    for i = 0, n - 1 do
        local hc = arr:call("GetValue(System.Int32)", i)
        local hgo = hc and hc:call("get_GameObject")
        local htr = hgo and hgo:call("get_Transform")
        local par = htr and htr:call("get_Parent")
        local rgo = par and par:call("get_GameObject")
        if rgo and not comp(rgo, "app.HunterCharacter") and not comp(rgo, "app.NpcAccessor") then
            local draw = true
            pcall(function() draw = rgo:call("get_DrawSelf") ~= false end)
            if draw then
                local rank = comp(rgo, "app.EventModelSetupper") and 1 or 2
                if not best or rank > best_rank then best, best_rank = rgo, rank end
            end
        end
    end
    if not best then return nil end
    CH.stage_found = true
    return best, best:call("get_Transform"), best_rank
end

-- 타이틀/선택 모델에 관해 들고 있던 것을 모두 놓는다: 오브젝트 기록, 불러 둔 리소스, 스크립트가 잡고 있는 참조.
-- 게임이 내 캐릭터를 만들기 시작하는 순간에 부른다 (첫 진입이 끝나지 않는 문제 조사: 2026-12-14).
-- 씌울 대상(캐릭터 오브젝트)이 다른 것으로 바뀌었을 때: 이전 대상의 부위 오브젝트는 게임이 이미 없앴으므로 되돌리지 않고 기록만 버린다.
-- 리소스는 그대로 둔다 (새 대상에 곧바로 다시 쓰인다).
function CH.forget_objects(why)
    local n = 0
    for k in pairs(originals) do originals[k] = nil; n = n + 1 end
    for k in pairs(hair_hidden) do hair_hidden[k] = nil end
    for k in pairs(hair_parts_forced) do hair_parts_forced[k] = nil end
    for _, t in ipairs({ sc_dirty, sc_info, sc_restore, sc_pre, game_sc, tone_cache, CH.sc_own2, CH.sc_own1 }) do for k in pairs(t) do t[k] = nil end end
    last_parts = nil
    if n > 0 then CH.T("이전 대상의 기록을 버림 (" .. tostring(why) .. ", 부위 " .. n .. "개)") end
end
function CH.drop_stage(why)
    CH.T("타이틀/선택 모델 정리 시작 (" .. tostring(why) .. ")")
    for k in pairs(originals) do originals[k] = nil end
    for k in pairs(hair_hidden) do hair_hidden[k] = nil end
    for k in pairs(hair_parts_forced) do hair_parts_forced[k] = nil end
    for _, t in ipairs({ sc_dirty, sc_info, sc_restore, sc_pre, game_sc, tone_cache }) do for k in pairs(t) do t[k] = nil end end
    last_parts = nil
    armor_ctrl = nil
    HA.state, HA.stage_helm, HA.avp_sig = nil, nil, nil
    HA.avp_set = {}
    HA.addon_sig = nil   -- 필드에서 애드온을 다시 미리 불러 두도록
    last_status.parts = {}
    last_status.face = nil
    local n = 0
    for _ in pairs(res_cache) do n = n + 1 end
    release_all_resources()
    collectgarbage("collect")
    collectgarbage("collect")
    CH.had_stage = nil
    CH.T("타이틀/선택 모델 정리 끝 (리소스 " .. n .. "개 놓음)")
end

-- 헌터 본래 머리카락을 옷장이 직접(통째로) 숨길지. 돌려주는 값: 숨김 여부, 기본 동작인지.
-- 기본은 숨기지 않는다. 머리카락 처리는 외형 모드가 들고 온 방어구 설정대로 게임이 한다(모드가 정한 조각만 숨김 = 설치했을 때와 같음).
-- 예전에는 '머리카락이 든 투구 외형이면 자동으로 통째로 숨김'이었는데, 모드가 남겨 두라고 한 조각까지 숨겨서 모드의 원래 모습과 달랐다(2026-12-14).
-- 사용자가 그 투구 외형에 '숨김 고정'을 걸어 둔 경우에만 직접 숨긴다. 방어구 설정 따르기를 끈 경우(개발용)는 예전 방식.
function CH.hair_force()
    if HA.avp_on then
        local it = items_by_id[settings.sel["3"] or ""]
        local o = it and type(settings.hair) == "table" and settings.hair[it.id]
        return o == true, o ~= true
    end
    return hair_hide_wanted()
end
-- 게임이 부위별로 들고 있는 '방어구를 입혀 보이는 중인지' 표시. 장비 외형 설정의 '모델 표시'를 끄면 게임은 그 부위를 속옷 모델로 바꿔 끼운다.
-- 돌려주는 값: { [방어구 부위 번호 0~4] = true/false }. 읽지 못했거나 값의 뜻을 믿을 수 없으면 nil (그러면 예전처럼 전부 씌운다).
function CH.equip_shown(parts)
    local ctrl = find_armor_ctrl()
    if not ctrl then return nil end
    local out, any_true, txt = {}, false, {}
    local ok = pcall(function()
        local arr = ctrl:get_field("_EquipArmor")
        for i = 0, (arr:call("get_Length") or 0) - 1 do
            local v = arr:call("GetValue(System.Int32)", i)
            if type(v) == "userdata" then
                local got = nil
                for _, fn in ipairs({ "m_value", "mValue" }) do
                    local okv, mv = pcall(function() return v:get_field(fn) end)
                    if okv and mv ~= nil and got == nil then got = mv end
                end
                v = got
            end
            txt[#txt + 1] = tostring(v)
            if type(v) == "boolean" then out[i] = v; if v then any_true = true end end
        end
    end)
    local nm = {}
    for p = 1, 6 do nm[#nm + 1] = (parts and parts[p] and parts[p].name) or "-" end
    local line = (ok and ("[" .. table.concat(txt, ",") .. "]") or "읽지 못함") .. " | 부위 오브젝트 " .. table.concat(nm, " ")
    if CH.eq_line ~= line then CH.eq_line = line; CH.T("표시 감시: 입힘 표시 " .. line) end
    if not ok or not any_true then return nil end   -- 전부 false 면 값의 뜻이 예상과 다른 것일 수 있어 쓰지 않는다
    return out
end
local function tick()
    local pgo, root, female, sex_known = get_player()
    local stage = false
    -- 게임이 내 캐릭터를 만드는 중(플레이어는 생겼는데 아직 준비 전)에는 아무것도 찾거나 건드리지 않는다.
    -- 타이틀/선택 모델에 손댔던 흔적도 이 시점에 모두 놓는다.
    local building = (not pgo) and CH.pstate ~= "내 플레이어 없음" and CH.pstate ~= "플레이어 관리자 없음"
    if building and CH.had_stage then pcall(CH.drop_stage, "내 캐릭터를 만드는 중") end
    -- 타이틀·캐릭터 선택 화면 적용은 기본으로 꺼 둔다 (켜야만 동작).
    -- 2026-12-14: 게임을 켠 직후 타이틀에서 적용하면 이어지는 진입이 끝나지 않았다. 추적 기록으로 본 원인 구간은
    -- '게임이 내 캐릭터를 만드는 동안'(플레이어는 생겼는데 준비 전)이고, 그때 옷장이 모델 찾기를 계속 돌리며 리소스·오브젝트 기록을 쥐고 있었다.
    -- 그 구간에 들어서는 순간 찾기를 멈추고 쥐고 있던 것을 모두 놓게(CH.drop_stage) 한 뒤로는 진입됨 (1회 확인).
    if CH.pstate ~= CH.tr_pstate then CH.tr_pstate = CH.pstate; CH.T("플레이어 상태: " .. tostring(CH.pstate)) end
    -- 내 캐릭터가 있거나 만들어지는 중이면(필드, 필드로 들어가는 로딩) 타이틀·선택 화면용 가로채기는 아무것도 하지 않는다
    CH.in_field = not (CH.pstate == "내 플레이어 없음" or CH.pstate == "플레이어 관리자 없음")
    -- 필드를 떠나면(내 캐릭터가 없어지면) 방어구 목록에 바꿔 둔 프리팹 경로를 원래대로 되돌린다.
    -- 2026-12-17: 되돌리지 않아서, 입은 방어구가 고른 외형의 짝 방어구와 같을 때(예: 008_001 과 Echidna)
    -- 타이틀·선택 화면의 캐릭터가 그 외형의 프리팹으로 만들어졌다 (타이틀·선택 화면 적용을 꺼도 머리 애드온이 남아 보임).
    -- 아직 불러오기가 걸려 있으면 실패하므로, 다 되돌려질 때까지 0.3초마다 다시 해 본다 (최대 60번).
    if not CH.in_field and CH.pair and CH.pair.slots and next(CH.pair.slots) ~= nil then
        local P = CH.pair
        local left = 0
        for _, S in pairs(P.slots) do if S.path then left = left + 1 end end
        if left == 0 then
            P.exit_n, P.exit_t = nil, nil
        elseif (P.exit_n or 0) < 60 and (not P.exit_t or os.clock() - P.exit_t >= 0.3) then
            P.exit_t = os.clock()
            P.exit_n = (P.exit_n or 0) + 1
            if P.exit_n == 1 then CH.T("짝 몸체: 필드를 떠남 → 방어구 목록의 프리팹 경로 " .. left .. "곳을 원래대로 되돌림") end
            for key, S in pairs(P.slots) do
                if S.path then
                    local id, sub, idx = key:match("^(%d+)_(%d+)/(%d+)$")
                    local ok, r1, r2 = pcall(CH.pair_slot_set, tonumber(id), tonumber(sub), tonumber(idx), nil)
                    if (not ok or r1 == false) and (P.exit_n == 1 or P.exit_n == 60) then
                        CH.T("짝 몸체: 프리팹 경로 되돌리기 " .. (P.exit_n == 60 and "포기" or "아직 안 됨(다시 시도)") .. " [" .. key .. "] " .. tostring(ok and r2 or r1))
                    end
                end
            end
        end
    elseif CH.in_field and CH.pair then
        CH.pair.exit_n, CH.pair.exit_t = nil, nil
    end
    -- settings.stage_fresh = false 로 두면 필드에 한 번 들어갔다 나온 뒤에만 적용 (문제가 다시 생길 때를 위한 스위치. 화면에는 없는 설정)
    if not pgo and not building and settings.stage_apply == true and not (CH.run and CH.run.hold) and (HA.field_seen or settings.stage_fresh ~= false) then
        local oks, g, t, rank = pcall(CH.stage)
        if oks and g then pgo, root, stage = g, t, (rank == 2 and "select" or "title"); CH.had_stage = true end
    end
    last_status.player = pgo ~= nil
    last_status.stage = stage
    last_status.female = female
    do
        local tg = (pgo and ((stage or "field") .. ":" .. tostring(key_of(pgo)))) or "없음"
        if tg ~= CH.tr_target then CH.tr_target = tg; CH.T("외형을 씌울 대상: " .. tg) end
    end
    if not pgo then player_since = nil; last_status.player_key = nil; armor_ctrl = nil; CH.wait_done, CH.rdy_n = nil, 0 return end
    if CH.last_target_key ~= nil and CH.last_target_key ~= key_of(pgo) then pcall(CH.forget_objects, "대상이 바뀜") end
    CH.last_target_key = key_of(pgo)
    if last_status.player_key ~= key_of(pgo) then
        -- 대상 캐릭터 오브젝트가 바뀌었다(화면 전환 등). 이전 오브젝트는 이미 없어졌을 수 있으므로 건드리지 않고 기록만 버린다
        HA.state, HA.stage_helm, HA.avp_sig = nil, nil, nil
        HA.avp_set = {}
        armor_ctrl = nil
    end
    last_status.player_key = key_of(pgo)
    player_since = player_since or os.clock()
    -- 필드: 게임을 막 켠 직후에는 한동안 기다린다. 타이틀·캐릭터 선택: 화면이 이미 떠 있는 상태라 잠깐만 기다린다
    do
        local lim = stage and (tonumber(settings.stage_delay) or 1.0) or STARTUP_DELAY
        local waited = os.clock() - player_since
        local waiting = waited < lim
        if CH.wait_done == last_status.player_key then
            waiting = false   -- 이 대상은 이미 '준비됨'으로 확인하고 넘어갔다 (우리가 끼운 뒤 잠깐 준비 안 됨이 되어도 다시 기다리지 않는다)
        elseif waiting and settings.start_mode ~= "fixed" then
            -- 시간 대신 상태로 판단: 대상 모델의 방어구 부위 메쉬가 모두 준비됐으면(연달아 2번 확인) 게임이 모델을 다 만든 것으로 보고 기다리지 않는다.
            -- 확인하지 못하면 예전처럼 정해진 시간(lim)을 기다린다. settings.start_mode = "fixed" 면 항상 정해진 시간.
            local n, okall = 0, true
            pcall(function()
                local found = scan_parts(root)
                for p = 1, 6 do
                    local e = found[p]
                    local msh = e and comp(e.go, "via.render.Mesh")
                    if msh then
                        n = n + 1
                        if not mesh_ready(msh) then okall = false end
                    end
                end
            end)
            if n >= 5 and okall then CH.rdy_n = (CH.rdy_n or 0) + 1 else CH.rdy_n = 0 end
            if CH.rdy_n >= 2 then
                waiting = false
                CH.T(string.format("대기 구간: 모델이 준비된 것을 확인 (%.2f초, 부위 %d개)", waited, n))
            end
        end
        if not waiting then CH.wait_done = last_status.player_key; CH.rdy_n = 0 end
        last_status.startup_wait = waiting
    end
    -- 게임을 켠 직후, 미뤄 둔 모드의 동기화가 끝날 때까지는 외형을 씌우지 않고 기다린다 (CH.run_boot)
    if CH.run and CH.run.hold then last_status.startup_wait = true end
    if last_status.startup_wait ~= CH.tr_wait then CH.tr_wait = last_status.startup_wait; CH.T("대기 구간: " .. (last_status.startup_wait and "기다리는 중" or "끝 (이제부터 동작)")) end
    if last_status.startup_wait then return end
    if not stage then install_hooks(); HA.field_seen = true end
    -- 조사용 단계 스위치 (화면에는 없는 설정): 타이틀/선택 모델에서 어디까지 할지
    --   "find"    = 모델을 찾기만 한다 (아무것도 불러오거나 바꾸지 않음)
    --   "preload" = 고른 외형의 리소스를 불러 두기만 한다 (끼우지 않음)
    --   그 밖     = 전부 (끼우기까지)
    if stage and settings.stage_mode == "find" then return end
    pcall(CH.sync)
    if stage == "title" and settings.title_pfb ~= false then
        local okt, hold = pcall(CH.tpf_tick, pgo)
        if not okt then
            if CH.tpf.err ~= tostring(hold) then CH.tpf.err = tostring(hold); CH.T("타이틀 새 방식: 틱 오류 " .. tostring(hold)) end
        elseif hold then return end
    end
    if stage and settings.stage_mode == "preload" then
        for p = 1, 5 do
            local it = items_by_id[settings.sel[tostring(p)] or ""]
            for k, v in pairs(it and it.files or {}) do pcall(get_holder, v, k) end
        end
        return
    end   -- 지금 캐릭터의 구성으로 바꿔 끼움 (아래에서 외형을 적용하기 전에)
    -- 켜 둔 애드온 파일 미리 불러오기: 캐릭터가 필드에 뜬 뒤에만 한다.
    -- (로딩 화면 도중에는 게임에 아무것도 요청하지 않는다 - 요청한 파일이 걸리면 로딩이 끝나지 않을 수 있음)
    if #pending_preload > 0 then
        for _, opt in ipairs(pending_preload) do
            for _, it in pairs(items_by_id) do
                if it.opt == opt then for k, v in pairs(it.files or {}) do pcall(get_holder, v, k) end end
            end
        end
        pending_preload = {}
    end
    local parts, names = scan_parts(root)
    last_parts = parts
    if stage then
        -- 진열/이벤트 모델은 성별을 알려 주는 구성요소가 없다: 부위 오브젝트 이름으로 판단 (ch03 = 여성 헌터 방어구)
        female = false
        for p = 1, 5 do if parts[p] and parts[p].name:match("^ch03_") then female = true break end end
        last_status.female = female
        sex_known = female
    end
    -- 다루는 몸 정하기. 남성 몸은 게임이 남성이라고 알려 주고 부위 오브젝트 이름(ch02_)으로도 확인될 때만 남성으로 본다
    -- (읽기가 한 번 어긋났다고 여성 캐릭터의 외형 목록이 비워지는 일이 없게).
    do
        local sex_now = nil
        if pgo and sex_known and female then
            sex_now = "f"
        elseif pgo and ((not stage and sex_known and female == false) or stage) then
            for p = 1, 5 do if parts[p] and parts[p].name:match("^ch02_") then sex_now = "m" break end end
        end
        last_status.sex = sex_now
        if sex_now == "m" and settings.male ~= false then
            if CH.sex ~= "m" then pcall(CH.sex_switch, "m") end
            if CH.sex == "m" then female = true end   -- 아래에서 female 은 '옷장이 다루는 몸인가'의 뜻으로 쓰인다
        elseif sex_now == "f" and CH.sex ~= "f" then
            pcall(CH.sex_switch, "f")
        end
    end
    last_status.names = names
    last_status.meshobjs = parts.meshobjs or {}
    pcall(try_load_visual_rules)
    -- 고른 외형의 방어구 설정·머리 보정 파일은 미리 열어 둔다 (외형을 불러 두는 동안 같이 읽히도록)
    pcall(HA.prefetch, parts)
    do
        local sg = {}
        for p = 1, 5 do sg[p] = settings.sel[tostring(p)] or "-" end
        sg = table.concat(sg, "|")
        if settings.enabled and sg ~= HA.addon_sig then
            HA.addon_sig = sg
            for p = 1, 5 do
                local it = items_by_id[settings.sel[tostring(p)] or ""]
                for _, ad in ipairs(it and addons_by_key[(it.addon_group or "") .. "#" .. p] or {}) do
                    for k, v in pairs(ad.files or {}) do pcall(get_holder, v, k) end
                    if ad.avp then local pa, pg = ((it.files and it.files.mesh) or ""):match("/[cm]h0[23]_(%d%d%d)_(%d%d%d)%d%.mesh$"); if pa then pcall(avp_open, pa, pg, ad.avp) end end
                end
            end
        end
    end
    local src_by_part = {}
    for p2 = 1, 5 do src_by_part[p2] = source_of_part(p2, parts[p2]) end
    -- 얼굴 하위 오브젝트 (머리카락 찾기용)
    last_status.face = {}
    if parts.face then
        local okc, c = pcall(function() return parts.face:call("get_Child") end)
        local guard = 0
        while okc and c ~= nil and guard < 64 do
            guard = guard + 1
            local go = c:call("get_GameObject")
            local nm = go and tostring(go:call("get_Name")) or "?"
            local mesh = go and comp(go, "via.render.Mesh")
            if mesh then
                -- 머리카락 조각: 투구 외형을 씌웠으면 원래 짝 투구의 규칙으로 맞춘다
                if nm:match("^ch01_%d%d%d_0%d%d%d$") then
                    local helm_it = items_by_id[settings.sel["3"] or ""]
                    local on = (not HA.avp_on) and settings.enabled and not (settings.pause_on_menu and paused_by_menu) and female and helm_it ~= nil and parts[3] ~= nil
                    local done = false
                    if on then
                        local pa, pg = ((helm_it.files and helm_it.files.mesh) or ""):match("/[cm]h0[23]_(%d%d%d)_(%d%d%d)%d%.mesh$")
                        local ea, eg = parts[3].name:match("^[cm]h0[23]_(%d%d%d)_(%d%d%d)%d$")
                        local P, E = pa and avp_hair(pa, pg, eff_avp(3)), ea and avp_hair(ea, eg)
                        if P and E and not (pa == ea and pg == eg) then
                            local want = {}
                            local eqoff = E.off
                            if #eqoff == 0 then
                                -- 목록이 비어 있는데도 게임이 조각을 꺼 둔 경우(다른 설정으로 끄는 경우): 처음 본 '꺼진 조각'을 장착 투구 몫으로 본다
                                eqoff = hair_parts_forced[nm] and hair_parts_forced[nm].eq
                                if not eqoff then
                                    eqoff = {}
                                    pcall(function()
                                        for gi = 0, (mesh:call("getPartsEnableCount") or 0) - 1 do
                                            if mesh:call("getPartsEnable", gi) == false then eqoff[#eqoff + 1] = gi end
                                        end
                                    end)
                                end
                            end
                            for _, gi in ipairs(eqoff) do want[gi] = true end     -- 장착 투구가 끈 조각은 다시 켜고
                            for _, gi in ipairs(P.off) do want[gi] = false end    -- 짝 투구가 끄는 조각은 끈다
                            if P.other0 and not E.other0 then
                                -- 짝 투구만 '다른 조각 숨김'인 경우: 0번 외의 조각을 끈다 (장착 투구가 그 표시일 때 게임이 0번만 남기는 것을 본 데서 추정 - 미검증)
                                for gi = 1, 255 do want[gi] = false end
                            end
                            for gi, en in pairs(want) do
                                pcall(function() if mesh:call("getPartsEnable", gi) ~= en then mesh:call("setPartsEnable", gi, en) end end)
                            end
                            hair_parts_forced[nm] = { mesh = mesh, eq = eqoff, pr = P.off }
                            last_status.hair_rule = { paired = pa .. "_" .. pg, equipped = ea .. "_" .. eg, P = P.off, E = E.off, Eobs = eqoff, P0 = P.other0, E0 = E.other0 }
                            done = true
                        end
                    end
                    if not done and hair_parts_forced[nm] then
                        -- 되돌리기: 장착 투구 기준 상태로
                        local fr = hair_parts_forced[nm]
                        for _, gi in ipairs(fr.pr) do pcall(function() mesh:call("setPartsEnable", gi, true) end) end
                        for _, gi in ipairs(fr.eq) do pcall(function() mesh:call("setPartsEnable", gi, false) end) end
                        hair_parts_forced[nm] = nil
                        last_status.hair_rule = nil
                    end
                end
                -- 투구 외형에 머리카락이 포함되면 헌터 머리카락을 숨긴다.
                -- 얼굴 아래의 ch01_* 오브젝트에는 머리카락만 있는 것이 아니다(눈썹 등). 예전에는 전부 숨겨서 눈썹까지 사라졌다(2026-12-14 확인).
                -- 재질 이름으로 눈썹·속눈썹·수염 오브젝트를 가려내 그것들은 건드리지 않는다.
                if nm:find("^ch01_") then
                    CH.face_other = CH.face_other or {}
                    if CH.face_other[nm] == nil then
                        local other = false
                        pcall(function()
                            for mi = 0, (mesh:call("get_MaterialNum") or 0) - 1 do
                                local mn = tostring(mesh:call("getMaterialName", mi)):lower()
                                if mn:find("eyebrow") or mn:find("eyelash") or mn:find("beard") or mn:find("moustache") or mn:find("mustache") or mn:find("facial") then other = true end
                            end
                        end)
                        CH.face_other[nm] = other
                    end
                    local want_hide = (not CH.face_other[nm]) and settings.enabled and not (settings.pause_on_menu and paused_by_menu) and female and CH.hair_force()
                    if want_hide then
                        local oke, en = pcall(function() return mesh:get_Enabled() end)
                        if not oke or en ~= false then pcall(function() mesh:set_Enabled(false) end) end
                        hair_hidden[nm] = mesh
                    elseif hair_hidden[nm] then
                        pcall(function() mesh:set_Enabled(true) end)
                        hair_hidden[nm] = nil
                    end
                end
                if face_hide[nm] then pcall(function() mesh:set_Enabled(false) end)
                elseif face_hide[nm] == false then pcall(function() mesh:set_Enabled(true) end); face_hide[nm] = nil end
                local oke, en = pcall(function() return mesh:get_Enabled() end)
                local frow = { name = nm, mesh = str(mesh:getMesh()), enabled = oke and en }
                -- 조사용(임시): 머리카락 메쉬의 재질/파츠 표시 상태
                if nm:find("^ch01_") then
                    pcall(function()
                        local mats = {}
                        for mi = 0, (mesh:call("get_MaterialNum") or 0) - 1 do
                            mats[#mats + 1] = tostring(mesh:call("getMaterialName", mi)) .. "=" .. tostring(mesh:call("getMaterialsEnable", mi))
                        end
                        frow.mats = mats
                        local cnt = mesh:call("getPartsEnableCount") or 0
                        local off = {}
                        for gi = 0, cnt - 1 do if mesh:call("getPartsEnable", gi) == false then off[#off + 1] = gi end end
                        frow.parts_count, frow.parts_off = cnt, off
                        frow.draw = tostring(go:call("get_DrawSelf"))
                    end)
                end
                last_status.face[#last_status.face + 1] = frow
            end
            okc, c = pcall(function() return c:call("get_Next") end)
        end
    end
    local changed = false
    local active = settings.enabled and not (settings.pause_on_menu and paused_by_menu)
    last_status.paused = settings.enabled and paused_by_menu and settings.pause_on_menu
    local repaint_all = avp_resolved   -- 전용 설정 사본이 뒤늦게 읽혔으면 이번 바퀴에 모든 부위를 다시 칠함
    avp_resolved = false
    local settle_now = true   -- 씌운 부위가 모두 '고른 외형 그대로 + 준비 완료'인지 (게임에 방어구 설정을 넘기는 시점 판단용)
    -- 게임에서 '모델 표시'를 꺼 둔 부위에는 씌우지 않는다. 게임이 그 부위를 속옷 모델로 바꿔 두는데, 그 위에 외형을 씌우면
    -- 꺼 둔 부위가 다시 나타난다(설치했을 때는 속옷 모델이 보인다). 2026-12-14 확인.
    local okes, shown = pcall(CH.equip_shown, parts)
    if not okes then shown = nil end
    -- 고른 외형의 짝 방어구로 게임이 부위를 만들게 한다 (필드의 내 캐릭터만)
    if CH.pair_tick and not stage then
        local okpt, ept = pcall(CH.pair_tick, active and female and true or false)
        if not okpt then CH.pair.errs = (CH.pair.errs or 0) + 1; CH.T("짝 몸체: 주기 처리 오류 — " .. tostring(ept)); if CH.pair.errs >= 3 then CH.pair.dead = true end end
    end
    -- 얼굴 피부 (필드의 내 캐릭터만)
    if CH.face_tick and not stage then
        local okft, eft = pcall(CH.face_tick)
        if not okft and CH.face.err ~= tostring(eft) then CH.face.err = tostring(eft); CH.T("얼굴 피부: 주기 처리 오류 — " .. tostring(eft)) end
    end
    CH.off_parts = {}
    CH.uin = {}
    for p = 1, 6 do
        local pt = parts[p]
        local st = { slot = pt and pt.slot or "-", name = pt and pt.name or "-" }
        if pt then
            local game_off = (not stage) and shown ~= nil and p <= 5 and shown[PART_TO_ARMOR[p]] == false
            -- 옷장이 속옷 모델을 짝 방어구로 써서 만든 부위도 게임은 '입힘 표시'를 꺼 둔다. 그것은 사용자가 모델 표시를 끈 것이 아니므로 씌운다.
            -- (2026-12-16: 속옷 계열 외형을 짝 방어구로 만들게 한 뒤, 이 판단에 걸려 피부·색이 끼워지지 않았다)
            local uinner = false   -- 옷장이 속옷 모델을 짝 방어구로 써서 만든 부위인지
            if game_off and CH.pair_user_shown then
                local oku, us = pcall(CH.pair_user_shown, p, pt.slot)
                if oku and us == true then game_off = false; uinner = true; st.uinner = true; CH.uin[p] = true end
            end
            if game_off then CH.off_parts[p] = true; st.game_off = true end
            local d = active and female and (not game_off) and desired_for(p) or nil
            local defer = false
            if d and (not stage) and p <= 5 then
                local okdf, df = pcall(CH.pair_defer, p, pt.name or "")
                defer = okdf and df == true
            end
            if d and defer then
                st.want = d.sig; st.deferred = true
                settle_now = false
            elseif d then
                if apply(pt.go, d) then changed = true
                else reapply_pending(pt.go) end  -- 다시 끼우기는 모션 리셋 없이
                local o = originals[key_of(pt.go)]
                st.applied = (o and o.applied == d.sig) and d.sig or nil   -- 미리 불러 두는 동안은 아직 '씌워지지 않음'
                st.want = d.sig
                if p <= 5 and (not o or o.applied ~= d.sig or o.wait ~= nil or o.hold_until ~= nil) then settle_now = false end
                st.warming = o and o.warming
                st.waiting = o and o.wait ~= nil
                st.flags = o and o.ready_flags
                st.reapplied = o and o.reapplied
                st.forced_on = o and o.forced_on
                st.via_ms = o and o.via_meshsetting
                st.relinked = o and o.relinked
                st.gave_up = o and o.gave_up
                st.hard_resets = o and o.hard_total
                st.sc = sc_info[key_of(pt.go)]
                if st.sc and st.sc.pending and os.clock() - st.sc.t > 0.4 then
                    local mm = comp(pt.go, "via.render.Mesh")
                    if mm then pcall(finish_sc, mm, st.sc) end
                elseif st.sc and st.sc.diag and st.sc.diag.step < 6 then
                    local mm = comp(pt.go, "via.render.Mesh")
                    if mm then pcall(sc_diag_step, mm, st.sc.diag, originals[key_of(pt.go)]) end
                end
            else
                if restore(pt.go) then
                    changed = true
                    if settings.fix_scolor then sc_restore[key_of(pt.go)] = true end
                end
                if p <= 5 and female then pcall(capture_ref, pt.go, p, pt.slot) end
                -- 원래 메쉬로 돌아간 뒤 재질이 준비되면 게임이 지금 쓰는 색으로 다시 칠한다 (바로 칠하면 새 재질에 안 먹음)
                local kr = key_of(pt.go)
                if sc_restore[kr] then
                    local mr = comp(pt.go, "via.render.Mesh")
                    local mo = false
                    if mr then local _, _, _, m4 = mesh_ready(mr); mo = m4 end
                    if mo then sc_restore[kr] = nil; pcall(restore_scolor, pt.go, p) end
                end
            end
            -- 씌운 부위 특수색: 새로 씌웠거나 게임이 다시 칠했으면, 재질이 준비된 뒤 외형 기본색으로 칠함
            local kk = key_of(pt.go)
            local oo = originals[kk]
            if d and oo and oo.applied == d.sig then
                local sel_item = items_by_id[settings.sel[tostring(p)] or ""]
                if sel_item then pcall(sync_materials, pt.go, p, sel_item) end
                if settings.auto_parts_rules then
                    local okr, rule = pcall(parts_rule_for, p, src_by_part)
                    rule = okr and rule or nil
                    -- 이전 규칙으로 숨겼던 그룹이 새 규칙에 없으면 다시 보이게
                    if oo.parts_rule then
                        local m3 = comp(pt.go, "via.render.Mesh")
                        for num, en in pairs(oo.parts_rule) do
                            if en == false and not (rule and rule[num] ~= nil) and m3 then
                                pcall(function() m3:call("setPartsEnable", num, true) end)
                            end
                        end
                    end
                    oo.parts_rule = rule
                    st.parts_rule = oo.parts_rule and json.dump_string and json.dump_string(oo.parts_rule) or (oo.parts_rule and "있음" or nil)
                else
                    oo.parts_rule = nil
                end
            end
            if repaint_all and oo then oo.repaint = true end
            -- 타이틀·캐릭터 선택 모델: 게임이 재질 값을 덮어썼으면 기억해 둔 값으로 되돌린다 (색 포함)
            if stage and d and oo and oo.applied == d.sig and oo.snap and oo.snap_sig == d.sig and not oo.wait then
                local msn = comp(pt.go, "via.render.Mesh")
                local okc, chg = pcall(HA.snap_changed, msn, oo.snap)
                if okc and chg then
                    local okt, ntex = pcall(HA.snap_tex_changed, msn, oo.snap)
                    if okt and ntex > 0 then
                        -- 텍스처가 바뀌었으면 재질을 새로 끼워 텍스처를 재질 파일대로 되돌린다.
                        -- 같은 재질을 그대로 다시 끼우는 것은 효과가 없다(게임이 같은 것으로 보고 넘어감: 2026-12-14 기록으로 확인).
                        -- 그래서 원래 방어구의 것으로 한 번 바꿨다가 씌운 외형의 것으로 되돌린다. 처음엔 재질만, 그래도 안 되면 메쉬까지.
                        -- 기억해 둔 값은 버리지 않는다: 새로 끼운 뒤 준비되면 아래의 '값 되돌리기'가 색을 포함해 모두 되돌린다.
                        -- 횟수는 '연달아 실패한' 것만 센다: 방금(1초 안에) 새로 끼웠는데 또 다르면 이어지는 시도, 아니면 새 사건.
                        -- (슬롯을 여러 번 옮기면 게임이 매번 다시 쓰는데, 그것까지 세면 금방 한도에 걸려 한동안 틀어진 채로 남는다)
                        local nowf = os.clock()
                        if oo.texfix_gave and nowf - oo.texfix_gave < 5 then
                            -- 연달아 실패해서 쉬는 중 (5초)
                        else
                        oo.texfix_gave = nil
                        if oo.texfix_t and nowf - oo.texfix_t < 1.0 then oo.texfix_n = (oo.texfix_n or 0) + 1 else oo.texfix_n = 1 end
                        if oo.texfix_n <= 6 then
                            oo.texfix_t = nowf
                            local full = oo.texfix_n >= 3   -- 처음 두 번은 재질만(게임이 0.25초 간격으로 두 번 쓰는 일이 흔함), 그래도 안 되면 메쉬까지
                            if full then
                                if oo.mesh then set_mesh_mat(pt.go, msn, oo.mesh, oo.mat) end
                                set_mesh_mat(pt.go, msn, oo.cur_mesh, oo.cur_mat)
                            else
                                if oo.mat then pcall(function() msn:set_Material(oo.mat) end) end
                                pcall(function() msn:set_Material(oo.cur_mat) end)
                                link_instance_param(pt.go, msn)
                            end
                            -- 준비될 때까지 기다린다 (그동안은 비교하지 않음)
                            oo.wait, oo.retry_gap, oo.last_retry, oo.tries = { t0 = nowf }, nil, nowf, 0
                            tl(pt.go, string.format("게임이 텍스처 %d칸을 바꿈 → %s 새로 끼움 (연속 %d번째)", ntex, full and "메쉬와 재질을" or "재질을", oo.texfix_n))
                        else
                            oo.texfix_gave = nowf
                            oo.texfix_t = nil   -- 5초 뒤 처음부터 다시 시도
                            tl(pt.go, "텍스처를 되돌리지 못함 (5초 뒤 다시 시도)")
                        end
                        end
                    else
                        -- 텍스처는 제자리다 = 새로 끼우기가 성공했다. 연속 실패 횟수를 처음으로 되돌린다.
                        -- (이걸 하지 않으면 슬롯을 빠르게 여러 번 옮길 때 성공한 것까지 실패로 세어 5초 동안 쉬게 된다: 2026-12-14 기록)
                        oo.texfix_n, oo.texfix_t = 0, nil
                        local okr, nr, live = pcall(HA.snap_restore, msn, oo.snap)
                        tl(pt.go, "게임이 재질 값을 덮어씀 → " .. (okr and (tostring(nr) .. "개 되돌림") or ("되돌리기 오류: " .. tostring(nr))))
                        if okr and live then tl(pt.go, "게임이 계속 움직이는 값 " .. #live .. "개 → 되돌리지 않고 그대로 둠: " .. table.concat(live, ", ", 1, math.min(#live, 8))) end
                        sc_dirty[kk] = nil   -- 색도 함께 되돌렸으므로 다시 칠할 필요 없음
                    end
                    -- 게임이 조각 표시도 다시 정했을 수 있다: 규칙으로 숨긴 것 말고는 모두 보이게
                    pcall(function()
                        for gi = 0, (msn:call("getPartsEnableCount") or 0) - 1 do
                            local hide = oo.parts_rule and (oo.parts_rule[gi] == false or oo.parts_rule[tostring(gi)] == false)
                            if not hide and msn:call("getPartsEnable", gi) == false then msn:call("setPartsEnable", gi, true) end
                        end
                    end)
                end
            end
            -- 필드: 속옷 모델로 만든 부위. 다른 부위가 다시 만들어지면 게임이 이 부위의 피부 텍스처를 자기 것(기본 경로의 피부)으로 다시 꽂는다.
            -- 재질 파일 이름은 그대로라 겉으로는 알 수 없고, 화면에는 고른 피부가 아닌 그림이 나온다
            -- (2026-12-16: 속옷 몸통을 입은 채 다리를 바꾸자 몸통 피부가 어긋남. 재질을 뺐다 다시 끼우니 돌아옴).
            -- 텍스처만 본다. 색은 필드에서 게임이 칠하는 것을 가로채기로 알고 다시 칠하므로, 값은 되돌리지 않는다.
            if (not stage) and d and oo and oo.applied == d.sig and oo.snap and oo.snap_sig == d.sig and not oo.wait then
                local msn = comp(pt.go, "via.render.Mesh")
                local okt, ntex = pcall(HA.snap_tex_changed, msn, oo.snap)
                if okt and ntex > 0 then
                    local nowf = os.clock()
                    if oo.texfix_gave and nowf - oo.texfix_gave < 5 then
                        -- 연달아 실패해서 쉬는 중 (5초)
                    else
                        oo.texfix_gave = nil
                        if oo.texfix_t and nowf - oo.texfix_t < 1.0 then oo.texfix_n = (oo.texfix_n or 0) + 1 else oo.texfix_n = 1 end
                        if oo.texfix_n <= 4 then
                            oo.texfix_t = nowf
                            -- 무엇이 무엇으로 바뀌었는지 한 칸만 적어 둔다
                            local what = ""
                            pcall(function()
                                for mi, row in pairs(oo.snap) do
                                    for ti, t0 in pairs(row.__tex or {}) do
                                        local nowp = str(msn:call("getMaterialTexture", mi, ti))
                                        if what == "" and nowp ~= t0.path then what = string.format(" [재질 %d 칸 %d: %s → %s]", mi, ti, tostring(t0.path):sub(-58), tostring(nowp):sub(-58)) end
                                    end
                                end
                            end)
                            -- 같은 재질을 그대로 다시 끼우는 것은 효과가 없으므로, 부위의 원래 재질로 한 번 바꿨다가 되돌린다
                            if oo.mat then pcall(function() msn:set_Material(oo.mat) end) end
                            pcall(function() msn:set_Material(oo.cur_mat) end)
                            link_instance_param(pt.go, msn)
                            if oo.hide_idx then
                                for _, mi in ipairs(oo.hide_idx) do pcall(function() msn:call("setMaterialsEnable", mi, false) end) end
                            end
                            oo.wait, oo.retry_gap, oo.last_retry, oo.tries = { t0 = nowf }, nil, nowf, 0
                            oo.fit_t = nowf
                            oo.repaint = true   -- 재질을 새로 끼우면 색이 기본값으로 돌아가므로 다시 칠한다
                            oo.snap = nil       -- 칠한 뒤 다시 기억 (텍스처 기준은 tex_ref 로 유지됨)
                            tl(pt.go, string.format("게임이 텍스처 %d칸을 바꿈 → 재질을 새로 끼움 (연속 %d번째)%s", ntex, oo.texfix_n, what))
                        else
                            oo.texfix_gave = nowf
                            oo.texfix_t = nil
                            tl(pt.go, "텍스처를 되돌리지 못함 (5초 뒤 다시 시도)")
                        end
                    end
                end
            end
            -- 타이틀·캐릭터 선택 모델: 게임이 색을 다시 칠해도 알려 주는 곳이 없다(필드에서는 가로채기로 안다).
            -- 그래서 칠해 둔 색이 그대로인지 매 주기 확인하고, 덮였으면 다시 칠한다. (슬롯을 옮겼다 돌아오면 게임이 색을 다시 칠함)
            if stage and settings.fix_scolor and d and oo and oo.applied == d.sig and oo.sc and not oo.wait and not sc_dirty[kk] and not oo.repaint then
                local mv = comp(pt.go, "via.render.Mesh")
                local okv, _, bad = pcall(verify_sc, mv, oo.sc[1], oo.sc[2], oo.sc[3], oo.sc[4])
                if okv and bad and bad > 0 then
                    -- 계속 덮이는 경우 무한히 되풀이하지 않도록: 10초에 5번까지
                    local nowv = os.clock()
                    if not oo.scfix_t or nowv - oo.scfix_t > 10 then oo.scfix_t, oo.scfix_n = nowv, 0 end
                    if oo.scfix_n < 5 then
                        oo.scfix_n = oo.scfix_n + 1
                        oo.repaint = true
                        tl(pt.go, "색이 덮여 있음 → 다시 칠함")
                    end
                end
            end
            if settings.fix_scolor and d and oo and oo.applied == d.sig and (sc_dirty[kk] or oo.repaint) then
                local m2 = comp(pt.go, "via.render.Mesh")
                local all_ok = false
                if m2 then
                    -- 메쉬와 재질이 모두 준비된 뒤에 칠한다 (재질만 먼저 준비된 상태에서 칠하면, 이어지는 메쉬 다시 끼우기 때 지워짐)
                    local rdy, _, _, mo = mesh_ready(m2)
                    all_ok = rdy or (mo and oo.tiny_ok)
                end
                if m2 and all_ok and not oo.wait then
                    sc_dirty[kk] = nil
                    oo.repaint = nil
                    pcall(apply_scolor, pt.go, p)
                    tl(pt.go, "색 칠함")
                    oo.snap = nil   -- 칠한 뒤의 값으로 다시 기억
                end
            end
            local mesh = comp(pt.go, "via.render.Mesh")
            -- 피부 톤: 씌운 부위만, 재질이 준비된 뒤
            if mesh then
                local tk = key_of(pt.go)
                local ot = originals[tk]
                local applied_here = d and ot and ot.applied
                local tt = settings.skin_tone or {}
                local all_here = tt.on and tt.all and female   -- 착용 방어구(씌우지 않은 부위)에도 적용
                if applied_here or all_here then
                    local _, _, _, mo = mesh_ready(mesh)
                    if mo then
                        local okt, nt = pcall(sync_tone, mesh, tk, tone_mul())
                        if okt then st.tone_slots = nt; tone_cache[tk].on_orig = not applied_here
                        else last_status.err = "피부 톤: " .. tostring(nt) end
                    end
                elseif tone_cache[tk] then
                    -- 착용 방어구에 넣었던 값은 직접 되돌림 (씌웠던 메쉬는 원래 메쉬로 돌아가며 초기화됨)
                    if tone_cache[tk].on_orig then pcall(sync_tone, mesh, tk, nil) end
                    tone_cache[tk] = nil
                end
            end
            -- 타이틀·캐릭터 선택 모델: 끼우고 칠한 뒤(다시 칠할 일이 남아 있지 않을 때)의 재질 값을 기억
            -- 필드에서도 속옷 모델로 만든 부위는 기억해 둔다 (게임이 그 부위의 피부 텍스처를 다시 꽂는 것을 알아채기 위해)
            if d and mesh then
                local ksn = key_of(pt.go)
                local osn = originals[ksn]
                if osn and osn.applied == d.sig and not osn.wait and not osn.repaint and not sc_dirty[ksn] and (not osn.snap or osn.snap_sig ~= d.sig) then
                    local _, _, _, mo = mesh_ready(mesh)
                    if mo then
                        local okt, sn = pcall(HA.snap_take, mesh)
                        -- 피부 사본 재질(…/_skin/<피부>/…)인데 몸 피부 텍스처가 그 피부의 것이 아니면, 이미 게임이 자기 피부를 꽂아 놓은 상태다
                        -- (2026-12-17: 일반 방어구 모델인 몸통에서도 일어남 → 유륜이 어긋나 보임). 그 상태를 기준으로 기억하지 않고 재질을 새로 끼운다.
                        -- (2026-12-18: 피부가 '그림별 구역' 조합이 되어, 사본마다 적어 둔 '이 그림은 이 구역이어야 함'으로 견준다)
                        local expect = CH.skin_expect and CH.skin_expect[tostring(osn.cur_mat_path or "")] or nil
                        local zone = tostring(osn.skin_code or "?")
                        local badtex = nil
                        if okt and expect and not stage and not osn.texbad_gave then
                            for mi, row in pairs(sn) do
                                for ti, t0 in pairs(row.__tex or {}) do
                                    local tp = tostring(t0.path)
                                    if not badtex and tp:find("/CommonTextures/skin/", 1, true) then
                                        for fname, code in pairs(expect) do
                                            if tp:find("/" .. fname, 1, true) and not tp:find("[" .. code .. "/", 1, true) then badtex = tp end
                                        end
                                    end
                                end
                            end
                        end
                        if badtex then
                            okt = false
                            local nowb = os.clock()
                            if osn.texbad_t and nowb - osn.texbad_t < 2.0 then osn.texbad_n = (osn.texbad_n or 0) + 1 else osn.texbad_n = 1 end
                            if osn.texbad_n <= 4 then
                                osn.texbad_t = nowb
                                if osn.mat then pcall(function() mesh:set_Material(osn.mat) end) end
                                pcall(function() mesh:set_Material(osn.cur_mat) end)
                                link_instance_param(pt.go, mesh)
                                if osn.hide_idx then
                                    for _, mi in ipairs(osn.hide_idx) do pcall(function() mesh:call("setMaterialsEnable", mi, false) end) end
                                end
                                osn.wait, osn.retry_gap, osn.last_retry, osn.tries = { t0 = nowb }, nil, nowb, 0
                                osn.fit_t = nowb
                                osn.repaint = true
                                tl(pt.go, string.format("피부 텍스처가 고른 피부(%s)의 것이 아님 → 재질을 새로 끼움 (연속 %d번째) [%s]", zone, osn.texbad_n, badtex:sub(-70)))
                            else
                                osn.texbad_gave = true
                                tl(pt.go, "피부 텍스처: 새로 끼워도 게임이 계속 바꿈 — 그대로 둠")
                            end
                        end
                        if okt then
                            -- 텍스처 기준은 '이 재질을 처음 끼웠을 때'의 것을 유지한다. 색을 다시 칠해서 다시 기억하는 경우에도
                            -- 그 시점에 게임이 바꿔 놓은 텍스처를 정상으로 잘못 기억하지 않도록.
                            local tkey = tostring(d.sig) .. "|" .. tostring(osn.cur_mat_path) .. "|" .. tostring(osn.cur_mat_path and mdf2_alias[osn.cur_mat_path])
                            if osn.tex_ref and osn.tex_ref_key == tkey then
                                for mi, row in pairs(sn) do if osn.tex_ref[mi] then row.__tex = osn.tex_ref[mi] end end
                            else
                                osn.tex_ref, osn.tex_ref_key = {}, tkey
                                for mi, row in pairs(sn) do osn.tex_ref[mi] = row.__tex end
                            end
                            osn.snap, osn.snap_sig = sn, d.sig
                        end
                    end
                end
            end
            st.mesh = mesh and str(mesh:getMesh()) or "-"
            st.mat = mesh and str(mesh:get_Material()) or "-"
            if mesh then
                local oke, en = pcall(function() return mesh:get_Enabled() end)
                st.enabled = oke and en or nil
            end
            local o = originals[key_of(pt.go)]
            st.orig_mesh = o and o.mesh and str(o.mesh) or nil
            st.orig_mat = o and o.mat and str(o.mat) or nil
        end
        last_status.parts[p] = st
    end
    -- 씌운 부위가 모두 자리 잡았는지. 15초 넘게 자리 잡지 못하면(리소스를 못 여는 부위 등) 더 기다리지 않는다
    if settle_now then HA.unsettled_t = nil
    else
        HA.unsettled_t = HA.unsettled_t or os.clock()
        if os.clock() - HA.unsettled_t > 15 then settle_now = true end
    end
    HA.settled = settle_now
    -- 외형이 바뀌는 중(불러오는 중)에는 건드리지 않고, 화면에 자리 잡은 뒤에 한 번에 넘긴다
    if settle_now or changed then
        do local oka, ea = pcall(HA.avp_sync, parts, female, not settle_now); if not oka then HA.avp_log[#HA.avp_log + 1] = "오류: " .. tostring(ea) end end
        do local okh, eh = pcall(HA.follow, parts, female); if not okh then HA.log[#HA.log + 1] = "오류: " .. tostring(eh) end end
    end
    if changed then reset_motion(pgo) end
    -- 상태 파일 (외부에서 현재 착용 상태 확인용)
    local now = os.clock()
    if now - (last_status.dump_t or 0) > 2 then
        last_status.dump_t = now
        pcall(json.dump_file, "wardrobe/status.json", { stage = last_status.stage, char = last_status.char, chars = (function() local n = 0 for _ in pairs(type(settings.chars) == "table" and settings.chars or {}) do n = n + 1 end return n end)(), timeline = last_status.tl, settled = HA.settled, avp_on = HA.avp_on, avp_log = HA.avp_log, hair_mode = HA.mode, hair_log = HA.log, item_skin = settings.item_skin, skins = #skin_lib, avp_priv_fail = avp_priv_fail, avp_priv_info = avp_priv_info, alias_log = alias_log, alias_failed = alias_failed, face = last_status.face, hair_rule = last_status.hair_rule, sc_debug = sc_debug, perf = perf, names = last_status.names, parts = last_status.parts, female = female, enabled = settings.enabled, paused = last_status.paused, sel = settings.sel, addons = settings.addons })
    end
end

local function restore_all()
    for _, o in pairs(originals) do pcall(restore, o.go) end
end

---------------------------------------------------------------- 메뉴 일시정지(장비 화면)
local function try_hook(tname, open_m, close_m)
    local td = sdk.find_type_definition(tname)
    if not td then return end
    local mo, mc = td:get_method(open_m), td:get_method(close_m)
    if mo then sdk.hook(mo, function() paused_by_menu = true; CH.T("가로채기 호출: 장비 화면 열림") end) end
    if mc then sdk.hook(mc, function() paused_by_menu = false; CH.T("가로채기 호출: 장비 화면 닫힘") end) end
end
-- 후킹은 스크립트를 읽을 때 바로 걸지 않고, 캐릭터가 필드에 뜬 뒤에 건다 (install_hooks).
-- 로딩 화면 도중 게임이 캐릭터를 조립하는 동안에는 옷장이 게임 함수에 끼어들지 않게 하기 위함.
local hooks_installed = false
local install_sc_hook
install_hooks = function()
    if hooks_installed then return end
    hooks_installed = true
    CH.T("가로채기 설치 시작")
    pcall(try_hook, "app.GUI080200", "onOpen", "onCloseApp")
    pcall(install_sc_hook)
    -- 짝 몸체 기능용 가로채기는 그 기능을 켰을 때만 건다 (pair_tick 에서)
    CH.T("가로채기 설치 끝")
end

---------------------------------------------------------------- 게임의 특수색 호출 감시 (원래 색 기억, 씌운 부위면 다시 칠하도록 표시)
-- 시험용 (2026-12-15): 입은 방어구 대신 외형의 짝 방어구 프리팹으로 부위를 만들게 할 수 있는지 확인하는 장치.
-- 게임이 캐릭터 부위를 다시 불러오는 흐름의 의심 지점 전부에 기록을 심고, 바꿔치기 방식 후보를 여러 개 넣어 원격 명령으로 골라 켠다.
-- 켜기 전에는 기록만 하고 아무것도 바꾸지 않는다. 원본 생성 정보는 고치지 않고 항상 사본을 만들어 넘긴다.
--   방식 standby : 불러오기 담당이 프리팹을 고르는 함수(prefabStandby)에 넘어가는 정보만 사본으로 바꿈
--   방식 prefab  : 생성 정보는 그대로 두고, 불러온 프리팹을 꺼내 주는 함수(getLoadedPrefab)의 결과만 짝 방어구 프리팹으로 바꿈
--   방식 start   : 다시 불러오기 시작 함수(startReload)에 넘어가는 정보를 사본으로 바꿈
--   방식 request : 다시 불러오기 요청 함수(requestStartReload)에 넘어가는 정보를 사본으로 바꿈
CH.pfb_parts = { "_Helm", "_Body", "_Arm", "_Waist", "_Leg", "_Slinger" }
CH.pfb_load_idx = { _Helm = 2, _Body = 3, _Arm = 4, _Waist = 5, _Leg = 6, _Slinger = 7 }
CH.pfb_dir = { _Helm = "Helm", _Body = "Body", _Arm = "Arm", _Waist = "Waist", _Leg = "Leg", _Slinger = "Slinger" }
CH.pfb_digit = { _Helm = 3, _Body = 2, _Arm = 1, _Waist = 5, _Leg = 4, _Slinger = 6 }
CH.pfb_ids = function(ci)
    if ci == nil then return "없음", {} end
    local out, raw = {}, {}
    local wb = ci:get_field("ArmorSetID_WholeBody")
    for _, k in ipairs(CH.pfb_parts) do
        local x = wb:get_field(k)
        local id, sub = x:get_field("_ID"), x:get_field("_SubID")
        raw[k] = { id, sub }
        out[#out + 1] = k:sub(2, 2) .. tostring(id) .. "_" .. tostring(sub)
    end
    return table.concat(out, " "), raw
end
CH.pfb_arr_idx = { _Helm = 0, _Body = 1, _Arm = 2, _Waist = 3, _Leg = 4, _Slinger = 5 }
CH.pfb_unb = function(v)
    if type(v) ~= "userdata" then return v end
    for _, f in ipairs({ "m_value", "mValue", "value__" }) do
        local okf, x = pcall(function() return v:get_field(f) end)
        if okf and x ~= nil and type(x) ~= "userdata" then return x end
    end
    return tostring(v)
end
CH.pfb_arr = function(a)
    local out = {}
    if a == nil then return out end
    for i = 0, a:call("get_Length") - 1 do out[#out + 1] = CH.pfb_unb(a:call("GetValue(System.Int32)", i)) end
    return out
end
-- 생성 정보의 방어구 관련 칸 전부 (겉모습 번호 / 장착 시리즈 / 겹쳐 입기 시리즈 / 가공소 미리보기 여부)
CH.pfb_full = function(ci)
    if ci == nil then return "없음" end
    local ids = CH.pfb_ids(ci)
    local function j(f) local okj, r = pcall(function() return table.concat((function() local o = {} for _, v in ipairs(CH.pfb_arr(ci:get_field(f))) do o[#o + 1] = tostring(v) end return o end)(), ",") end); return okj and r or "?" end
    local fit = "?"
    pcall(function() fit = tostring(CH.pfb_unb(ci:get_field("_IsFittingMode"))) end)
    return ids .. " | 장착 " .. j("_ArmorSeriesID") .. " | 겹쳐 입기 " .. j("_OuterArmorSeriesID") .. " | 미리보기 " .. fit
end
-- 사본의 정수 배열 칸 하나를 바꾼다. 얕은 복사라 배열은 원본과 같은 것을 가리키므로, 배열을 따로 복제해서 사본에만 끼운다.
CH.pfb_set_array = function(copy, orig, field, idx, value)
    local oa = orig:get_field(field)
    local before = CH.pfb_arr(oa)
    local tried = {}
    for _, how in ipairs({ "setvalue", "index" }) do
        local ok, e = pcall(function()
            local na = oa:call("Clone")
            if na == nil then error("복제 결과 없음") end
            na = na:add_ref()
            if na:get_address() == oa:get_address() then error("복제본이 원본과 같은 객체") end
            if how == "setvalue" then
                na:call("SetValue(System.Object, System.Int32)", sdk.create_int32(value), idx)
            else
                na[idx] = value
            end
            local got = CH.pfb_arr(na)
            for i, v in ipairs(before) do
                local want = (i - 1 == idx) and value or v
                if got[i] ~= want then error("쓴 뒤 확인 실패: " .. table.concat((function() local o = {} for _, x in ipairs(got) do o[#o + 1] = tostring(x) end return o end)(), ",")) end
            end
            copy:set_field(field, na)
            if copy:get_field(field):get_address() ~= na:get_address() then error("사본에 끼우기 실패") end
            CH.pfb_copies[#CH.pfb_copies + 1] = na
        end)
        -- 원본 배열이 그대로인지 항상 확인
        local after = CH.pfb_arr(oa)
        for i, v in ipairs(before) do if after[i] ~= v then return false, "원본 배열이 바뀜!! (" .. field .. ")" end end
        if ok then return true, how end
        tried[#tried + 1] = how .. "=" .. tostring(e)
    end
    return false, field .. " 쓰기 실패: " .. table.concat(tried, " / ")
end
-- 시험 설정(t)대로 바꾼 사본을 만든다. 무엇을 바꿀지는 선택 값 set 으로 고른다: w=겉모습 번호, o=겹쳐 입기 시리즈, s=장착 시리즈 (기본 "wo")
CH.pfb_modify = function(ci, t)
    local set = (CH.pfb_opt or {}).set or "wo"
    local cp, msg
    if set:find("w", 1, true) then cp, msg = CH.pfb_copy_with(ci, t.part, t.to) else cp, msg = CH.pfb_copy_with(ci, nil, nil) end
    if not cp then return nil, msg end
    local notes = { "set=" .. set }
    for _, pr in ipairs({ { "o", "_OuterArmorSeriesID" }, { "s", "_ArmorSeriesID" } }) do
        if set:find(pr[1], 1, true) then
            if not t.series then return nil, "시리즈 번호가 주어지지 않음" end
            local ok, e = CH.pfb_set_array(cp, ci, pr[2], CH.pfb_arr_idx[t.part], t.series)
            if not ok then return nil, tostring(e) end
            notes[#notes + 1] = pr[2] .. ":" .. tostring(e)
        end
    end
    return cp, CH.pfb_full(cp) .. " (" .. table.concat(notes, " ") .. ")"
end
CH.pfb_note = function(msg)
    if CH.pfb_direct_until and os.clock() > CH.pfb_direct_until then CH.pfb_direct_until = nil; CH.pfb_direct = false end
    CH.pfb_log = CH.pfb_log or {}
    if #CH.pfb_log < 500 then CH.pfb_log[#CH.pfb_log + 1] = string.format("%.2f %s", os.clock(), msg) end
    CH.T("프리팹 시험: " .. msg)
end
-- 내 캐릭터의 관리 객체들 (1초 동안 기억)
CH.pfb_master = function()
    local c = CH.pfb_mcache
    if c and os.clock() - c.t < 1.0 then return c end
    local pm = sdk.get_managed_singleton("app.PlayerManager")
    local mi = pm and pm:getMasterPlayer()
    if not mi then return nil end
    local ma = mi:get_address()
    local pl = pm:get_field("_PlayerList")
    local out = { t = os.clock(), pm = pm }
    for i = 0, pl:call("get_Length") - 1 do
        local pc = pl:call("GetValue(System.Int32)", i)
        if pc ~= nil then
            local okp, pi = pcall(function() return pc:call("get_PlayerInfo") end)
            if okp and pi ~= nil and pi:get_address() == ma then out.ctrl, out.index = pc, i; break end
        end
    end
    if not out.ctrl then return nil end
    out.ctrl_addr = out.ctrl:get_address()
    pcall(function() out.loader = out.ctrl:get_field("_HunterLoader"); out.loader_addr = out.loader:get_address() end)
    pcall(function()
        out.chr = mi:get_field("<Character>k__BackingField")
        out.ctx = out.chr:call("get_HunterContext"); out.ctx_addr = out.ctx:get_address()
        out.actrl_addr = out.chr:call("get_ArmorCtrl"):get_address()
    end)
    CH.pfb_mcache = out
    return out
end
-- 생성 정보의 사본을 만든다 (여러 방법을 차례로 시도하고, 어느 것이 됐는지 적어 둔다). 원격 명령의 copy 값으로 한 방법만 고를 수도 있다.
CH.pfb_clone = function(ci, raw)
    local tried = {}
    local one = CH.pfb_opt and CH.pfb_opt.copy
    local order = one and { one } or { "clone", "ctor_copy", "ctor_then_copy", "simple_then_copy" }
    for _, how in ipairs(order) do
        local ok, r = pcall(function()
            local c
            if how == "clone" then
                c = ci:call("MemberwiseClone")           -- 얕은 복사: 우리가 고치는 번호 칸은 객체 안에 들어 있는 값이라 이것으로 충분
            elseif how == "ctor_copy" then
                c = sdk.create_instance("app.cHunterCreateInfo"); c:call(".ctor(app.cHunterCreateInfo)", ci)
            elseif how == "ctor_then_copy" then
                c = sdk.create_instance("app.cHunterCreateInfo"); c:call(".ctor()"); c:call("copy(app.cHunterCreateInfo)", ci)
            elseif how == "simple_then_copy" then
                c = sdk.create_instance("app.cHunterCreateInfo", true); c:call("copy(app.cHunterCreateInfo)", ci)
            end
            if c == nil then error("결과 없음") end
            c = c:add_ref()
            if c:get_address() == ci:get_address() then error("원본과 같은 객체") end
            local s0, r0 = CH.pfb_ids(c)
            for _, k in ipairs(CH.pfb_parts) do
                if r0[k][1] ~= raw[k][1] or r0[k][2] ~= raw[k][2] then error("사본이 원본과 다름: " .. s0) end
            end
            return c
        end)
        if ok and r then
            if CH.pfb_clone_how ~= how then CH.pfb_clone_how = how; CH.pfb_note("사본 만들기 방법: " .. how .. (#tried > 0 and (" (실패한 방법: " .. table.concat(tried, " / ") .. ")") or "")) end
            return r
        end
        tried[#tried + 1] = how .. "=" .. tostring(r)
    end
    return nil, "사본 만들기 실패: " .. table.concat(tried, " / ")
end
-- 사본의 한 부위 번호를 바꾼다 (두 방법: 자리 계산해서 쓰기 / 게임의 값 넣기 경로). 쓴 뒤 읽어서 확인하고, 어긋나면 nil.
CH.pfb_copy_with = function(ci, part, to)
    local _, raw = CH.pfb_ids(ci)
    local copy, cmsg = CH.pfb_clone(ci, raw)
    if not copy then return nil, cmsg end
    local s0 = CH.pfb_ids(copy)
    if part then
        local function verify()
            local s1, r1 = CH.pfb_ids(copy)
            for _, k in ipairs(CH.pfb_parts) do
                local want = (k == part) and to or raw[k]
                if r1[k][1] ~= want[1] or r1[k][2] ~= want[2] then return false, s1 end
            end
            return true, s1
        end
        local tried = {}
        local one = CH.pfb_opt and CH.pfb_opt.write
        local done = false
        for _, how in ipairs(one and { one } or { "offset", "field" }) do
            local ok, e = pcall(function()
                if how == "offset" then
                    local td = sdk.find_type_definition("app.cHunterCreateInfo")
                    local wtd = sdk.find_type_definition("app.ARMOR_SET_ID_WHOLE_BODY")
                    local std = sdk.find_type_definition("app.ARMOR_SET_ID")
                    local at = td:get_field("ArmorSetID_WholeBody"):get_offset_from_base() + wtd:get_field(part):get_offset_from_fieldptr()
                    local ioff, soff = std:get_field("_ID"):get_offset_from_fieldptr(), std:get_field("_SubID"):get_offset_from_fieldptr()
                    local cur = raw[part]
                    local rid, rsub = copy:read_dword(at + ioff), copy:read_dword(at + soff)
                    if rid ~= cur[1] or rsub ~= cur[2] then
                        error(string.format("위치 확인 실패 (자리 %d 에서 읽은 값 %s_%s, 기대 %s_%s)", at, tostring(rid), tostring(rsub), tostring(cur[1]), tostring(cur[2])))
                    end
                    copy:write_dword(at + ioff, to[1])
                    copy:write_dword(at + soff, to[2])
                else
                    local wb = copy:get_field("ArmorSetID_WholeBody")
                    local x = wb:get_field(part)
                    x:set_field("_ID", to[1]); x:set_field("_SubID", to[2])
                    wb:set_field(part, x)
                    copy:set_field("ArmorSetID_WholeBody", wb)
                end
            end)
            local vok, vs = verify()
            if ok and vok then
                if CH.pfb_write_how ~= how then CH.pfb_write_how = how; CH.pfb_note("번호 쓰기 방법: " .. how .. (#tried > 0 and (" (실패한 방법: " .. table.concat(tried, " / ") .. ")") or "")) end
                s0 = vs; done = true
                break
            end
            tried[#tried + 1] = how .. "=" .. (ok and ("쓴 뒤 확인 실패 " .. tostring(vs)) or tostring(e))
            -- 어중간하게 바뀐 사본은 버리고 새로 만든다
            if not vok or not ok then
                local c2 = CH.pfb_clone(ci, raw)
                if not c2 then return nil, "사본 다시 만들기 실패" end
                copy = c2
            end
        end
        if not done then return nil, "번호 쓰기 실패: " .. table.concat(tried, " / ") end
    end
    CH.pfb_copies = CH.pfb_copies or {}
    CH.pfb_copies[#CH.pfb_copies + 1] = copy   -- 게임이 쓰는 동안 사라지지 않게 잡아 둔다
    return copy, s0
end
CH.pfb_is = function(raw, part, v) local c = raw and raw[part]; return c ~= nil and c[1] == v[1] and c[2] == v[2] end
-- 가로채기 걸기 (오류는 함수마다 처음 5번만 적는다)
CH.pfb_hook = function(tname, mname, pre, post)
    local td = sdk.find_type_definition(tname)
    local m = td and td:get_method(mname)
    local short = mname:match("^[%w_]+") or mname
    if not m then CH.pfb_note("가로채기 대상 없음: " .. tname .. "." .. mname); return false end
    local errs = 0
    local function bad(where, e)
        errs = errs + 1
        if errs <= 5 then CH.pfb_note("오류(" .. short .. " " .. where .. "): " .. tostring(e)) end
    end
    sdk.hook(m, function(args)
        if pre then local ok, e = pcall(pre, args); if not ok then bad("전", e) end end
    end, function(ret)
        if post then
            local ok, r = pcall(post, ret)
            if not ok then bad("후", r) elseif r ~= nil then return r end
        end
        return ret
    end)
    return true
end
-- [정식 기능의 일부 — 개발용 기록을 걷어낼 때도 남길 것]
-- 다른 사람에게 보내는 '생성 정보 꾸러미'에는 지금 캐릭터의 생성 정보(우리가 짝 방어구로 바꿔 둔 것)가 실린다.
-- 설치해서 쓸 때 남에게 보이는 것은 게임에서 고른 원래 겹쳐 입기이므로, 나가기 직전에 그 두 칸(겹쳐 입기 / 겉모습 번호)을 원래 값으로 되돌려 보낸다.
-- 꾸러미의 여섯 칸이 전부 '지금 캐릭터 정보에서 나온 값'일 때만 손대고, 하나라도 다르면(이미 원래 값이거나 모르는 모양) 그대로 둔다.
CH.pair_net_fix = function(pk)
    local P = CH.pair
    if P.netfix_off or P.netfix_dead or settings.pair_netfix == false then return nil end
    local nat = P.nat
    if not (nat and nat.raw and nat.outer) then return nil end
    local M = CH.pfb_master()
    if not (M and M.ctx) then return nil end
    local ctx = M.ctx:get_field("<CreateInfo>k__BackingField")
    if ctx == nil or CH.pair_forced(ctx) then return nil end
    local _, craw = CH.pfb_ids(ctx)
    local cal = ctx:get_field("_OuterArmorSeriesID")
    local couter = CH.pfb_arr(cal)
    local oa, va = pk:get_field("OuterArmorID"), pk:get_field("VisualArmorID")
    if oa == nil or va == nil then return nil end
    if cal ~= nil and oa:get_address() == cal:get_address() then return "꾸러미가 캐릭터 정보의 배열을 그대로 물고 있어 손대지 않음" end
    local po, pv = CH.pfb_arr(oa), CH.pfb_arr(va)
    if #po ~= 6 or #pv ~= 6 or #couter ~= 6 or #nat.outer ~= 6 then return nil end
    local function vis(w) return w[2] * 10000 + w[1] end
    local wo, wv, diff = {}, {}, false
    for K, i0 in pairs(CH.pfb_arr_idx) do
        local c, n = craw[K], nat.raw[K]
        if not (c and n) then return nil end
        if po[i0 + 1] ~= couter[i0 + 1] or pv[i0 + 1] ~= vis(c) then return nil end
        wo[i0 + 1] = nat.outer[i0 + 1]; wv[i0 + 1] = vis(n)
        if wo[i0 + 1] ~= po[i0 + 1] or wv[i0 + 1] ~= pv[i0 + 1] then diff = true end
    end
    if not diff then return nil end
    local function get(a, i0) return CH.pfb_unb(a:call("GetValue(System.Int32)", i0)) end
    local function put(a, i0, v)
        if get(a, i0) == v then return true end
        pcall(function() a[i0] = v end)
        if get(a, i0) == v then return true end
        pcall(function() a:call("SetValue(System.Object, System.Int32)", sdk.create_int32(v), i0) end)
        return get(a, i0) == v
    end
    local good = true
    for i = 1, 6 do
        if not (put(oa, i - 1, wo[i]) and put(va, i - 1, wv[i])) then good = false; break end
    end
    if not good then
        -- 하나라도 못 썼으면 전부 처음 값으로 되돌리고, 이번 실행에서는 다시 시도하지 않는다
        for i = 1, 6 do put(oa, i - 1, po[i]); put(va, i - 1, pv[i]) end
        P.netfix_dead = true
        return "꾸러미 값을 바꿔 쓰지 못해 그만둠 (보내는 값은 처음 그대로)"
    end
    P.netfix_n = (P.netfix_n or 0) + 1
    return "원래 값으로 되돌려 보냄: 겹쳐 입기 " .. table.concat(po, ",") .. " → " .. table.concat(wo, ",") .. " | 겉모습 " .. table.concat(pv, ",") .. " → " .. table.concat(wv, ",")
end
CH.install_pfb_hook = function()
    if CH.pfb_hooked then return end
    CH.pfb_hooked = true
    CH.pfb_cnt = {}
    local function cnt(k) CH.pfb_cnt[k] = (CH.pfb_cnt[k] or 0) + 1; return CH.pfb_cnt[k] end
    local BS = "ace.Bitset`1<app.HunterDef.CREATE_HUNTER_OPTION>"

    -- 1) 다시 불러오기 요청 / 시작
    -- 바꿔치기는 우리가 원격으로 직접 부른 경우에만 한다 (그때는 게임 함수 안에서 문제가 나도 스크립트 엔진이 잡아 준다).
    -- 게임이 스스로 부른 경우에는 기록만 한다 (선택 값 natural=on 으로 풀 수 있음).
    for _, mn in ipairs({ "requestStartReload(app.cHunterCreateInfo, " .. BS .. ")", "startReload(app.cHunterCreateInfo)" }) do
        local short = mn:match("^[%w_]+")
        local mode = short == "startReload" and "start" or "request"
        CH.pfb_hook("app.cPlayerManageControl", mn, function(args)
            local M = CH.pfb_master()
            if not (M and sdk.to_int64(args[2]) == M.ctrl_addr) then return end
            cnt(short)
            local ci = sdk.to_managed_object(args[3])
            local ids, raw = CH.pfb_ids(ci)
            local note = ""
            local t = CH.pfb
            if short == "startReload" then
                -- 정식 기능의 일부 (개발용 기록을 걷어낼 때도 남길 것): 우리가 넣은 요청을 게임이 처리하기 시작했음을 알린다
                local rq = CH.pair and CH.pair.req
                if rq and not rq.started then
                    rq.started = true
                    if rq.n <= 12 then CH.T(string.format("짝 몸체: 요청 뒤 %.0f밀리초에 다시 만들기 시작", (os.clock() - rq.t) * 1000)) end
                end
                CH.pfb_last_start = ci:add_ref()
                -- 게임이 스스로 만든 정보는 겉모습 번호별로 하나씩 잡아 둔다 (나중에 그대로 다시 넘겨 보는 시험용)
                if not CH.pfb_direct then CH.pfb_seen = CH.pfb_seen or {}; CH.pfb_seen[ids] = CH.pfb_last_start end
            else
                -- 요청 때 같이 넘어오는 선택 값(게임이 만든 것)을 잡아 둔다
                local a4 = sdk.to_int64(args[4])
                note = note .. string.format(" | 선택 값 %X", a4)
                if not CH.pfb_direct and a4 ~= 0 then
                    local oko, oo = pcall(function() return sdk.to_managed_object(args[4]) end)
                    if oko and oo ~= nil then CH.pfb_opt_obj = oo:add_ref(); note = note .. " (" .. tostring(oo:get_type_definition():get_full_name()) .. ", 잡아 둠)" else note = note .. " (객체로 다룰 수 없음)" end
                end
            end
            if short == "requestStartReload" and not CH.pfb_direct then
                local okp, r = pcall(CH.pair_on_game_request, args, ci, raw)
                if not okp then CH.T("짝 몸체: 게임 요청 처리 오류 — " .. tostring(r)); CH.pair.errs = CH.pair.errs + 1; if CH.pair.errs >= 3 then CH.pair.dead = true end
                elseif r then note = note .. " | " .. r end
            end
            local allowed = CH.pfb_direct or (CH.pfb_opt or {}).natural == "on"
            if t and t.on and t.mode == mode and allowed and CH.pfb_is(raw, t.part, t.from) then
                local cp, msg = CH.pfb_modify(ci, t)
                note = note .. " | 바꿈: " .. tostring(msg)
                if cp then
                    args[3] = sdk.to_ptr(cp)
                    -- 이 흐름 안에서 캐릭터의 원본 정보에도 같은 객체가 적용되므로, 그 지점(applyCreateInfo)에서는 원래 것을 넘기도록 기억해 둔다
                    CH.pfb_keep = { mod = cp:get_address(), orig = ci:add_ref() }
                end
            end
            CH.pfb_note(short .. (CH.pfb_direct and " (우리가 부름) " or " (게임이 부름) ") .. CH.pfb_full(ci) .. note)
        end)
    end
    -- 2) 다시 불러와야 하는지 판단 (결과가 바뀔 때만 적음)
    CH.pfb_hook("app.cPlayerManageControl", "checkNeedReload(app.cHunterCreateInfo)", function(args)
        local M = CH.pfb_master()
        CH.pfb_cnr = nil
        if not (M and sdk.to_int64(args[2]) == M.ctrl_addr) then return end
        CH.pfb_cnr = CH.pfb_ids(sdk.to_managed_object(args[3]))
    end, function(ret)
        if not CH.pfb_cnr then return end
        local n = cnt("checkNeedReload")
        local key = CH.pfb_cnr .. " → " .. tostring((sdk.to_int64(ret) & 1) == 1)
        if key ~= CH.pfb_cnr_last then CH.pfb_cnr_last = key; CH.pfb_note("checkNeedReload " .. key .. " (" .. n .. "번째 호출)") end
    end)
    -- 3) 불러오기 담당: 시작 (인자를 객체로 다룰 수 없어 횟수만)
    CH.pfb_hook("app.cHunterLoader", "beginLoad(app.cHunterLoader.cLoadInfo)", function(args)
        local M = CH.pfb_master()
        CH.pfb_bl_master = false
        if M and sdk.to_int64(args[2]) == M.loader_addr then CH.pfb_bl_master = true; CH.pfb_note("beginLoad (" .. cnt("beginLoad") .. "번째)") end
    end)
    -- 불러오는 동안의 갱신 함수들: 모드가 프리팹을 들고 온 부위는 그 프리팹으로 바꿔 끼운다. 어느 함수가 언제 불리는지도 처음 몇 번 적는다.
    CH.pair_install_swap_hooks = function()
      if CH.pair.swap_hooked then return end
      CH.pair.swap_hooked = true
      CH.T("짝 몸체: 프리팹 바꿔 끼우기용 가로채기 설치")
      for _, mn in ipairs({ "update()", "updateWaitLoading()", "checkLoadEndAll()" }) do
        local short = mn:match("^[%w_]+")
        CH.pfb_hook("app.cHunterLoader", mn, function(args)
            local M = CH.pfb_master()
            if not (M and sdk.to_int64(args[2]) == M.loader_addr) then return end
            local phase = CH.pfb_unb(M.loader:get_field("_Phase"))
            if phase == 0 then return end
            local n = cnt(short)
            if n <= 12 then
                local arr = M.loader:get_field("_LoadPrefabs")
                local lst = {}
                for i = 2, 7 do
                    local e = arr and arr:call("GetValue(System.Int32)", i)
                    local pth = "-"
                    if e ~= nil then pcall(function() pth = tostring(e:call("get_Path")):match("([^/]+)$") .. (e:call("get_Ready") and "(준비됨)" or "(불러오는 중)") end) end
                    lst[#lst + 1] = pth
                end
                CH.pfb_note(short .. " 단계 " .. tostring(phase) .. " (" .. n .. "번째) 프리팹 칸: " .. table.concat(lst, " "))
            end
            local oks, es = pcall(CH.pair_swap_prefabs, short)
            if not oks then CH.T("짝 몸체: 프리팹 바꿔 끼우기 오류 — " .. tostring(es)) end
        end)
      end
    end
    -- 4) 불러오기 담당: 프리팹 고르기 (이전 정보 / 새 정보)
    -- 이 함수의 인자는 스크립트에서 객체로 다룰 수 없는 경우가 있어(2026-12-15 기록) 인자를 읽지 않는다.
    -- 주소만 적고, 내용은 담당이 들고 있는 정보와 시작 함수에서 본 정보로 안다. 바꿀 때는 그것들의 사본을 넘긴다.
    CH.pfb_hook("app.cHunterLoader", "prefabStandby(app.cHunterCreateInfo, app.cHunterCreateInfo)", function(args)
        local M = CH.pfb_master()
        if not (M and sdk.to_int64(args[2]) == M.loader_addr) then return end
        cnt("prefabStandby")
        local function fld(name)
            local o = M.loader:get_field(name)
            if o == nil then return 0, nil, "없음", {} end
            local sid, r = CH.pfb_ids(o)
            return o:get_address(), o, sid, r
        end
        local ao, oo, so, ro = fld("_OldCreateInfo")
        local ac, oc, sc, rc = fld("_CurrentCreateInfo")
        local an, on, sn, rn = fld("_NextCreateInfo")
        local ls = CH.pfb_last_start
        local sl, rl = CH.pfb_ids(ls)
        local note = string.format("인자 %X / %X | 담당이 든 정보: 이전 %X [%s] 지금 %X [%s] 다음 %X [%s] | 시작 때 받은 정보 %X [%s]",
            sdk.to_int64(args[3]), sdk.to_int64(args[4]), ao, so, ac, sc, an, sn, ls and ls:get_address() or 0, sl)
        local t = CH.pfb
        local O = CH.pfb_opt or {}
        local i_old, i_new = 3, 4
        if O.order == "new_old" then i_old, i_new = 4, 3 end
        local src_old = oc or oo            -- '이전' 쪽으로 넘길 정보의 바탕
        local rold = oc and rc or ro
        -- 이전 정보: 지난번에 우리가 바꿔서 불러오게 한 부위는 실제로 불러와 있는 번호로 맞춰서 넘긴다 (시험을 끈 뒤에도)
        local L = CH.pfb_loaded
        local old_copy = nil
        if src_old and L and CH.pfb_is(rold, L.part, L.from) then
            local co, mo = CH.pfb_copy_with(src_old, L.part, L.to)
            note = note .. " | 이전 정보를 실제 상태로: " .. tostring(mo)
            if co then old_copy = co; local s2, r2 = CH.pfb_ids(co); rold = r2 end
        end
        CH.pfb_loaded = nil
        CH.pfb_target_now = t ~= nil and t.on == true and CH.pfb_is(rl, t.part, t.from)
        if t and t.on and t.mode == "standby" and ls and CH.pfb_is(rl, t.part, t.from) then
            local cn, mn = CH.pfb_copy_with(ls, t.part, t.to)
            note = note .. " | 새 정보 바꿈: " .. tostring(mn)
            if cn then
                args[i_new] = sdk.to_ptr(cn)
                CH.pfb_loaded = { part = t.part, from = t.from, to = t.to }
                if O.fields == "on" then
                    local okf, ef = pcall(function() M.loader:set_field("_NextCreateInfo", cn) end)
                    note = note .. " | 담당의 '다음' 칸에도 넣음: " .. tostring(okf and "됨" or ef)
                end
            end
        end
        -- 억지로 '바뀜'을 만들기: 이전 정보의 그 부위를 속옷 번호(2_1)로 바꿔 넘겨서, 번호가 같아도 그 부위를 다시 불러오게 한다
        local fp = CH.pfb_force
        if fp and src_old then
            local co, mo = CH.pfb_copy_with(old_copy or src_old, fp, { 2, 1 })
            note = note .. " | 억지로 바뀜 만들기: " .. tostring(mo)
            if co then old_copy = co end
        end
        CH.pfb_force = nil
        if old_copy then args[i_old] = sdk.to_ptr(old_copy) end
        CH.pfb_note("prefabStandby " .. note)
    end)
    -- 5) 불러오기 담당: 불러온 프리팹 꺼내 주기
    CH.pfb_hook("app.cHunterLoader", "getLoadedPrefab(app.PlayerDef.LOAD_CONTENTS)", function(args)
        local M = CH.pfb_master()
        CH.pfb_glp = nil
        if not (M and sdk.to_int64(args[2]) == M.loader_addr) then return end
        CH.pfb_glp = sdk.to_int64(args[3]) & 0xFF
    end, function(ret)
        local idx = CH.pfb_glp
        if idx == nil then return end
        local n = cnt("getLoadedPrefab")
        local path = "없음"
        if sdk.to_int64(ret) ~= 0 then pcall(function() path = tostring(sdk.to_managed_object(ret):call("get_Path")) end) end
        local t = CH.pfb
        local swap = nil
        if t and t.on and t.mode == "prefab" and idx == CH.pfb_load_idx[t.part] and CH.pfb_target_now and CH.pfb_pair then
            local rdy = false
            pcall(function() rdy = CH.pfb_pair:call("get_Ready") end)
            if rdy then swap = CH.pfb_pair else CH.pfb_note("getLoadedPrefab: 짝 프리팹이 아직 준비되지 않아 바꾸지 않음") end
        end
        if n <= 120 or swap then CH.pfb_note("getLoadedPrefab[" .. idx .. "] → " .. path .. (swap and (" | 바꿈 → " .. tostring(CH.pfb_pair_path)) or "")) end
        if swap then return sdk.to_ptr(swap) end
    end)
    CH.pfb_hook("app.cHunterLoader", "onLoadTarget(app.PlayerDef.LOAD_CONTENTS)", function(args)
        local M = CH.pfb_master()
        if M and sdk.to_int64(args[2]) == M.loader_addr and cnt("onLoadTarget") <= 80 then CH.pfb_note("onLoadTarget[" .. (sdk.to_int64(args[3]) & 0xFF) .. "]") end
    end)
    -- 6) 캐릭터의 원본 생성 정보가 바뀌는 지점 (다른 사람에게 보내는 정보의 바탕)
    CH.pfb_hook("app.cHunterContext", "applyCreateInfo(app.cHunterCreateInfo, System.Boolean)", function(args)
        local M = CH.pfb_master()
        if not (M and sdk.to_int64(args[2]) == M.ctx_addr) then return end
        local n = cnt("applyCreateInfo")
        local note = ""
        local K = CH.pfb_keep
        if K and sdk.to_int64(args[3]) == K.mod then
            if (CH.pfb_opt or {}).keepctx == "off" then
                note = " | 바꾼 사본이 그대로 원본 정보에 적용됨 (되돌리기 꺼 둠)"
            else
                args[3] = sdk.to_ptr(K.orig)
                note = " | 바꾼 사본 대신 원래 정보를 넘김"
            end
            CH.pfb_keep = nil
        end
        if n <= 60 then CH.pfb_note("applyCreateInfo " .. CH.pfb_full(sdk.to_managed_object(args[3])) .. " 인자=" .. tostring(sdk.to_int64(args[4]) & 1) .. note) end
    end)
    -- 7) 생성 정보를 새로 만드는 지점 (결과만 적음)
    for _, mn in ipairs({ "generateHunterCreateInfo", "getHunterCreateInfo" }) do
        CH.pfb_hook("app.PlayerManager", mn, nil, function(ret)
            local n = cnt(mn)
            if n <= 25 and sdk.to_int64(ret) ~= 0 then CH.pfb_note(mn .. " 결과 " .. CH.pfb_ids(sdk.to_managed_object(ret)) .. " (" .. n .. "번째)") end
        end)
    end
    -- 8) 부위 만들기가 끝났다는 알림
    CH.pfb_hook("app.mcHunterArmorControl", "onEquipBuildEnd(app.IHunterPartsBuilder)", function(args)
        local M = CH.pfb_master()
        if M and sdk.to_int64(args[2]) == M.actrl_addr and cnt("onEquipBuildEnd") <= 40 then CH.pfb_note("onEquipBuildEnd") end
    end)
    -- 9) 다른 사람에게 보내는 꾸러미: 생성 정보 꾸러미면 방어구 번호를 적는다 (읽기만 함)
    local function arr(a)
        if a == nil then return "없음" end
        local out = {}
        for i = 0, a:call("get_Length") - 1 do
            local v = a:call("GetValue(System.Int32)", i)
            if type(v) == "userdata" then
                local okf, x = pcall(function() return v:get_field("m_value") end)
                v = (okf and x ~= nil) and x or tostring(v)
            end
            out[#out + 1] = tostring(v)
        end
        return table.concat(out, ",")
    end
    local function on_packet(pk)
        local tn = pk:get_type_definition():get_full_name()
        CH.pfb_pk = CH.pfb_pk or {}
        CH.pfb_pk[tn] = (CH.pfb_pk[tn] or 0) + 1
        if tn == "app.net_packet.cPlCreateInfo" and cnt("sendCreateInfo") <= 30 then
            CH.pfb_note("보내는 생성 정보 꾸러미: 방어구 " .. arr(pk:get_field("ArmorID")) .. " | 겹쳐 입기 " .. arr(pk:get_field("OuterArmorID")) .. " | 겉모습 " .. arr(pk:get_field("VisualArmorID")))
        end
    end
    -- 보내는 경로가 무엇이든, 꾸러미는 나가기 전에 '직렬화'를 거친다. 생성 정보 꾸러미의 직렬화 함수 자체에 건다 (읽기만 함).
    for _, mn in ipairs({ "serialize()", "serializeb()" }) do
        CH.pfb_hook("app.net_packet.cPlCreateInfo", mn, function(args)
            local pk = sdk.to_managed_object(args[2])
            local okx, fx = pcall(CH.pair_net_fix, pk)
            if not okx then
                CH.pair.netfix_err = (CH.pair.netfix_err or 0) + 1
                if CH.pair.netfix_err <= 3 then CH.T("짝 몸체: 보내는 꾸러미 고치기 오류 — " .. tostring(fx)) end
                if CH.pair.netfix_err >= 3 then CH.pair.netfix_dead = true end
            elseif fx then
                CH.pair.netfix_msgs = (CH.pair.netfix_msgs or 0) + 1
                if CH.pair.netfix_msgs <= 12 then CH.pfb_note(fx) end
            end
            local n = cnt("직렬화")
            if n > 40 then return end
            CH.pfb_note("생성 정보 꾸러미 직렬화(" .. mn .. ", " .. n .. "번째): 방어구 " .. arr(pk:get_field("ArmorID")) .. " | 겹쳐 입기 " .. arr(pk:get_field("OuterArmorID")) .. " | 겉모습 " .. arr(pk:get_field("VisualArmorID")))
        end)
    end
    -- 받는 쪽(다른 사람의 꾸러미)도 몇 개 적어 둔다: 값의 모양을 비교하는 기준으로 쓴다
    for _, mn in ipairs({ "deserialize(System.Byte[], System.Int32)", "deserializeb(System.Byte[], System.Int32)" }) do
        local held = nil
        CH.pfb_hook("app.net_packet.cPlCreateInfo", mn, function(args)
            held = sdk.to_managed_object(args[2])
        end, function(ret)
            local pk = held; held = nil
            if pk == nil then return end
            local n = cnt("역직렬화")
            if n > 12 then return end
            CH.pfb_note("받은 생성 정보 꾸러미(" .. n .. "번째): 방어구 " .. arr(pk:get_field("ArmorID")) .. " | 겹쳐 입기 " .. arr(pk:get_field("OuterArmorID")) .. " | 겉모습 " .. arr(pk:get_field("VisualArmorID")))
        end)
    end
    -- 통신 관련 일이 일어나고 있는지 (횟수만)
    CH.pfb_hook("app.PlayerManager", "sendPleaseCreateInfoPacket(app.net_session_manager.SESSION_TYPE, System.Int32)", function(args)
        if cnt("생성 정보 요청 보냄") <= 10 then CH.pfb_note("다른 사람에게 생성 정보를 달라고 요청함") end
    end)
    CH.pfb_hook("app.PlayerManager", "evNetJoinMember(app.net_session_manager.SESSION_TYPE, System.Int32, System.Boolean, System.Guid)", function(args)
        if cnt("참가자 들어옴") <= 20 then CH.pfb_note("통신: 참가자 들어옴") end
    end)
    CH.pfb_hook("app.PlayerManager", "doSendPacketReliable(app.net_packet.cPlBase, app.net_session_manager.SEND_OPTION)", function(args)
        on_packet(sdk.to_managed_object(args[3]))
    end)
    CH.pfb_hook("app.PlayerManager", "doSendPacketReliable(app.net_session_manager.SESSION_TYPE, app.net_packet.cPlBase, app.net_session_manager.SEND_OPTION)", function(args)
        on_packet(sdk.to_managed_object(args[4]))
    end)
    CH.T("프리팹 시험: 가로채기 설치함 (꺼진 상태)")
end
-- 시험 켜기/끄기 (원격 명령에서 부름)
CH.pfb_arm = function(c)
    if not c.on then CH.pfb = nil; return true end
    local okpart = false
    for _, k in ipairs(CH.pfb_parts) do if k == c.part then okpart = true end end
    local modes = { standby = true, prefab = true, start = true, request = true, arg = true }   -- arg: 가로채기에서는 아무것도 안 바꾸고, 우리가 부를 때 바꾼 사본을 인자로 직접 넘김
    local f, t2 = c.from, c.to
    if not (okpart and modes[c.mode or ""] and type(f) == "table" and type(t2) == "table" and tonumber(f[1]) and tonumber(f[2]) and tonumber(t2[1]) and tonumber(t2[2])) then
        return false, "인자가 맞지 않음"
    end
    local t = { on = true, mode = c.mode, part = c.part, from = { math.floor(tonumber(f[1])), math.floor(tonumber(f[2])) }, to = { math.floor(tonumber(t2[1])), math.floor(tonumber(t2[2])) }, series = tonumber(c.series) and math.floor(tonumber(c.series)) or nil }
    local msg = nil
    if t.mode == "prefab" then
        -- 짝 방어구의 프리팹을 미리 불러 둔다
        local path = string.format("GameDesign/Equip/_Prefab/Armor/Female/%03d/%03d/%s/ch03_%03d_%03d%d.pfb", t.to[1], t.to[2], CH.pfb_dir[t.part], t.to[1], t.to[2], CH.pfb_digit[t.part])
        local okp, e = pcall(function()
            local p = sdk.create_instance("via.Prefab"):add_ref()
            p:call("set_Path(System.String)", path)
            p:call("set_Standby(System.Boolean)", true)
            CH.pfb_pair, CH.pfb_pair_path = p, path
        end)
        msg = okp and ("짝 프리팹 요청: " .. path) or ("짝 프리팹 만들기 실패: " .. tostring(e))
        if not okp then return false, msg end
    end
    CH.pfb = t
    CH.pfb_note("시험 켬: 방식 " .. t.mode .. " " .. t.part .. " " .. t.from[1] .. "_" .. t.from[2] .. " → " .. t.to[1] .. "_" .. t.to[2] .. (msg and (" | " .. msg) or ""))
    return true, msg
end
-- 내 캐릭터를 게임 자체 함수로 다시 불러오게 한다 (원격 명령에서 부름)
-- seen_key 가 있으면, 게임이 스스로 만들어 넘겼던 정보 중 그 겉모습 번호의 것을 그대로 다시 넘긴다.
CH.pfb_reload = function(how, force_part, seen_key, src)
    CH.pfb_mcache = nil
    local M = CH.pfb_master()
    if not M then return false, "내 캐릭터 관리 객체 없음" end
    local BS = "ace.Bitset`1<app.HunterDef.CREATE_HUNTER_OPTION>"
    local cp, msg
    if src == "mod" then
        -- 켜 둔 시험 설정대로 바꾼 사본을 인자로 직접 넘긴다 (게임이 겹쳐 입기를 바꿨을 때와 같은 모양의 요청)
        local t = CH.pfb
        if not (t and t.on) then return false, "시험이 켜져 있지 않음" end
        local ci = M.ctx:get_field("<CreateInfo>k__BackingField")
        local _, raw = CH.pfb_ids(ci)
        if not CH.pfb_is(raw, t.part, t.from) then return false, "지금 그 부위가 바꿀 대상 번호가 아님: " .. CH.pfb_ids(ci) end
        cp, msg = CH.pfb_modify(ci, t)
        if not cp then return false, msg end
    elseif src == "natural" then
        -- 게임이 저장 데이터에서 만든 원래 정보의 사본 (되돌릴 때)
        local ci = M.pm:call("getHunterCreateInfo")
        if ci == nil then return false, "게임의 원래 정보를 얻지 못함" end
        cp, msg = CH.pfb_copy_with(ci, nil, nil)
        if not cp then return false, msg end
    elseif seen_key then
        cp = CH.pfb_seen and CH.pfb_seen[seen_key]
        if not cp then return false, "그 번호의 잡아 둔 정보가 없음" end
    else
        local ci = M.ctx:get_field("<CreateInfo>k__BackingField")
        cp = ci
        if not (CH.pfb_opt and CH.pfb_opt.src == "ctx") then
            cp, msg = CH.pfb_copy_with(ci, nil, nil)
            if not cp then return false, msg end
        end
    end
    local opt = CH.pfb_opt_obj
    if force_part then CH.pfb_force = force_part end
    CH.pfb_note("다시 불러오기 부름: " .. how .. (seen_key and " (잡아 둔 정보)" or "") .. (force_part and (" (억지로 바뀜: " .. force_part .. ")") or "") .. " | 넘길 정보 " .. CH.pfb_full(cp) .. " | 선택 값 " .. (opt and "잡아 둔 것" or "없음"))
    CH.pfb_direct = true
    local okc, e = pcall(function()
        if how == "request" then
            M.ctrl:call("requestStartReload(app.cHunterCreateInfo, " .. BS .. ")", cp, opt)
        elseif how == "start" then
            M.ctrl:call("startReload(app.cHunterCreateInfo)", cp)
        elseif how == "pm" then
            M.pm:call("startReloadPlayer(System.Int32, app.cHunterCreateInfo, " .. BS .. ")", M.index, cp, opt)
        elseif how == "restore" then
            M.pm:call("startReloadPlayerRestoreArmor(System.Int32, " .. BS .. ")", M.index, opt)
        else
            error("모르는 방법")
        end
    end)
    -- 요청 방식은 실제 다시 불러오기가 몇 프레임 뒤에 게임 쪽에서 시작되므로, 그때까지 '우리가 부름' 표시를 잠깐 남겨 둔다
    if how == "request" or how == "pm" or how == "restore" then CH.pfb_direct_until = os.clock() + 3.0 else CH.pfb_direct = false end
    if not okc then CH.pfb_direct = false; CH.pfb_keep = nil; CH.pfb_note("다시 불러오기 실패: " .. tostring(e)); return false, tostring(e) end
    return true
end
-- 불러오기 담당의 상태 (읽기만)
CH.pfb_loader_state = function()
    CH.pfb_mcache = nil
    local M = CH.pfb_master()
    if not (M and M.loader) then return "담당 없음" end
    local out = {}
    for _, f in ipairs({ "_Phase", "_NowLoading", "_LoadingOnlyArmor", "_LoadingOnlyWeapon", "_ChangeOnlySColor", "_LoadingOnlyAppearance" }) do
        local okf, v = pcall(function() return CH.pfb_unb(M.loader:get_field(f)) end)
        out[#out + 1] = f .. "=" .. tostring(okf and v or "?")
    end
    for _, f in ipairs({ "_ReloadPhase", "_IsRequestedReloadCreating" }) do
        local okf, v = pcall(function() return CH.pfb_unb(M.ctrl:get_field(f)) end)
        out[#out + 1] = f .. "=" .. tostring(okf and v or "?")
    end
    return table.concat(out, " ")
end

---------------------------------------------------------------- 짝 방어구의 몸체로 부위 만들기 (2026-12-15)
-- 옷장에서 고른 외형의 짝 방어구(메쉬 파일 이름의 모델 번호)로, 게임이 그 부위를 직접 만들게 한다.
-- 게임의 '겹쳐 입는 장비'와 같은 길을 쓴다: 생성 정보의 부위별 겉모습 번호 + 겹쳐 입기 시리즈 번호를 바꾼 사본을
-- 게임의 다시 불러오기 '요청' 함수에 넘기면, 판단·불러오기·부위 만들기는 게임이 자기 순서대로 한다.
-- 그러면 그 부위의 물리·충돌·관절 제약·천 시뮬레이션이 짝 방어구의 프리팹 그대로 붙는다 (= Fluffy 로 설치한 상태와 같음).
-- 저장 데이터는 건드리지 않는다 (게임이 저장 데이터에서 만드는 원래 정보는 그대로임을 확인).
-- '시작' 함수를 직접 부르면 부위 만들기 단계에서 게임이 튕긴다 (2026-12-15 확인). 반드시 '요청' 함수로만 넘긴다.
CH.pair = { last_t = 0, tries = {}, errs = 0, cool = 0 }
-- 기본은 꺼짐 (2026-12-15: 게임을 새로 켠 직후의 동작은 아직 확인하지 못했으므로, 확인이 끝날 때까지는 직접 켠 경우에만 동작)
--  · 짝 몸체로 만들기: 설정의 체크박스(settings.pair_prefab, 기본 켬) 또는 원격 명령으로 이번 실행에서만 켬(session_on)
--  · 모드 프리팹으로 만들기: settings.pair_modpfb == true 또는 원격 명령으로 이번 실행에서만 켬(modpfb_on)
--  (2026-12-16: 확인을 마쳐 기본으로 켬. 설정 창에는 체크박스 하나만 둔다. 끄려면 pair_prefab = false.
--   pair_modpfb = false 는 창에 없는 개발용 값: 짝 방어구로 만들되 프리팹 사본은 쓰지 않음)
CH.pair_on = function() return settings.pair_prefab ~= false or CH.pair.session_on == true end
CH.pair_modpfb_on = function() return CH.pair_on() and (settings.pair_modpfb ~= false or CH.pair.modpfb_on == true) end
CH.pair_partkey = { [1] = "_Arm", [2] = "_Body", [3] = "_Helm", [4] = "_Leg", [5] = "_Waist" }
CH.pair_T = function(msg) if CH.pair.last_msg ~= msg then CH.pair.last_msg = msg; CH.T("짝 몸체: " .. msg) end end
-- 모델 번호(예: 32, 1) → 방어구 시리즈 번호. 게임의 방어구 정의표를 한 번 읽어 둔다.
-- 그 모델(번호_하위번호)을 쓰는 방어구 시리즈를 고른다. 같은 모델을 여러 시리즈가 함께 쓴다 (예: 호프 = 2(기본 방어구), 37(덧입는 장비 호프α), …).
-- 우리가 바꿔 넣는 자리는 '덧입는 장비의 시리즈' 칸이므로 덧입는 장비로 쓸 수 있는 시리즈여야 한다.
-- (2026-12-16: 맨 앞의 시리즈(기본 방어구)를 넣었더니 게임이 사용자가 지정한 채색을 칠하지 않고 그 시리즈의 기본색으로 칠했다.
--  덧입는 장비 호프α(37)를 직접 입었을 때는 지정한 색으로 칠해졌다.)
-- 고르는 순서: ① 지금 입은 덧입는 장비의 시리즈가 같은 모델을 쓰면 그것 ② 그 부위에 덧입는 장비 자료가 있는 시리즈 중 맨 앞 ③ 맨 앞
CH.pair_series = function(id, sub, K, nat_series)
    if not CH.pair_map then
        local map, n = {}, 0
        local td = sdk.find_type_definition("app.ArmorDef")
        local mI, mF, mM = td:get_method("ModId(app.ArmorDef.SERIES)"), td:get_method("ModSubFemaleId(app.ArmorDef.SERIES)"), td:get_method("ModSubMaleId(app.ArmorDef.SERIES)")
        local miss = 0
        for sidx = 1, 700 do
            local okr, a, f, m2 = pcall(function() return mI:call(nil, sidx), mF:call(nil, sidx), mM:call(nil, sidx) end)
            if okr and type(a) == "number" then
                miss = 0
                local seen = {}
                for _, sb in ipairs({ f, m2 }) do
                    if type(sb) == "number" and not seen[sb] then
                        seen[sb] = true
                        local k = a .. "_" .. sb
                        if map[k] == nil then map[k] = {}; n = n + 1 end
                        table.insert(map[k], sidx)
                    end
                end
            else
                miss = miss + 1
                if miss >= 12 then break end
            end
        end
        CH.pair_map = map
        CH.pair_pick = {}
        CH.T("짝 몸체: 방어구 정의표 읽음 (모델 번호 " .. n .. "가지)")
    end
    local list = CH.pair_map[id .. "_" .. sub]
    if not list then return nil end
    if nat_series then
        for _, sx in ipairs(list) do if sx == nat_series then return sx end end
    end
    local pk = id .. "_" .. sub .. "/" .. tostring(K)
    local got = CH.pair_pick[pk]
    if got == nil then
        got = list[1]
        local how = "맨 앞"
        if K and #list > 1 then
            pcall(function()
                local m = sdk.find_type_definition("app.ArmorDef"):get_method("OuterArmorData(app.ArmorDef.ARMOR_PARTS, app.ArmorDef.SERIES)")
                for _, sx in ipairs(list) do
                    local okd, dt = pcall(function() return m:call(nil, CH.pfb_arr_idx[K], sx) end)
                    if okd and dt ~= nil then got = sx; how = "덧입는 장비 자료가 있는 것"; break end
                end
            end)
        end
        CH.pair_pick[pk] = got
        if #list > 1 then CH.T("짝 몸체: 시리즈 고름 [" .. pk .. "] 후보 " .. table.concat(list, ",") .. " → " .. tostring(got) .. " (" .. how .. ")") end
    end
    return got
end
-- 시리즈가 없는 모델(속옷 모델 등)을 짝 방어구로 써도 되는지: 게임의 방어구 목록에 그 번호·부위의 프리팹 자리가 있을 때만.
-- pair_series 가 nil 을 준 뒤(= 그 모델을 쓰는 시리즈가 하나도 없음)에만 부른다. 끄려면 settings.pair_noseries = false (창에 없는 개발용 값)
CH.pair_noseries_ok = function(id, sub, K)
    local P = CH.pair
    if settings.pair_noseries == false or not CH.pair_map or CH.pair_map[id .. "_" .. sub] ~= nil then return false end
    P.hasslot = P.hasslot or {}
    local key = id .. "_" .. sub .. "/" .. CH.pfb_arr_idx[K]
    if P.hasslot[key] == nil then
        local okc, obj = pcall(CH.pair_slot_obj, id, sub, CH.pfb_arr_idx[K])
        P.hasslot[key] = (okc and obj ~= nil) == true
        CH.T("짝 몸체: 시리즈 없는 모델 [" .. key .. "] 게임 목록에 자리 " .. (P.hasslot[key] and "있음 → 번호만 바꿔 만듦 (시리즈는 그대로)" or "없음 → 예전 방식"))
    end
    return P.hasslot[key]
end
-- 그 부위가 '모델 표시 끔'(속옷 모델) 상태인지: 생성 정보의 겉모습 번호가 게임이 알려 주는 속옷 번호와 같으면 그렇다
CH.pair_is_inner = function(ci, part, cur)
    local okk, r = pcall(function()
        local x = ci:call("getInnerArmorSetID(app.ArmorDef.ARMOR_PARTS)", CH.pfb_arr_idx[part])
        return x:get_field("_ID") == cur[1] and x:get_field("_SubID") == cur[2]
    end)
    if okk then return r end
    return cur[1] == 2
end
-- 게임이 정해진 모습을 쓰는 상태인지 (가공소 미리보기, 투기장)
CH.pair_forced = function(ci)
    for _, f in ipairs({ "_IsFittingMode", "_IsArenaQuestMode" }) do
        local okf, v = pcall(function() return CH.pfb_unb(ci:get_field(f)) end)
        if okf and v == true then return true end
    end
    return false
end
-- 모드가 들고 온 프리팹 (2026-12-15): 설치하면 그 부위는 모드의 프리팹으로 만들어진다 (예: 게임 원본 팔에는 없는 물리 구성 요소를 붙여 줌).
-- 게임이 불러올 프리팹을 정한 직후에 그 부위의 프리팹만 모드 것(변환기가 만든 사본)으로 바꿔 끼운다.
CH.pair.pf, CH.pair.pfx, CH.pair.inst, CH.pair.force, CH.pair.badpfb, CH.pair.forced_n = {}, {}, {}, {}, {}, {}
-- 덧입는 장비가 고른 외형의 짝 방어구와 같은 부위: 번호가 같아서 게임이 다시 만들지 않으므로, 한 번 다른 방어구로 바꿨다가 되돌려서
-- 목록에 끼워 둔 프리팹 사본으로 다시 만들어지게 한다. bounce[부위] = "out"(다른 방어구로 보내는 중) / "back"(되돌리는 중)
CH.pair.bounce = {}
-- 그 부위에 지금 고른 외형(애드온 포함)이 쓰는 프리팹 사본의 경로 (없으면 nil), 그 외형의 짝 모델 번호
CH.pair_item_pfb = function(p)
    if not CH.pair_modpfb_on() then return nil end
    local okd, d = pcall(desired_for, p)
    local path = okd and d and d.pfb or nil
    if not path or CH.pair.badpfb[path] then return nil end
    if CH.pair.pfx[path] == nil then CH.pair.pfx[path] = read_file("$natives/STM/" .. path .. ".18") ~= nil end
    if not CH.pair.pfx[path] then return nil end
    local a, g = (d.mesh or ""):match("/[cm]h0[23]_(%d%d%d)_(%d%d%d)%d%.mesh$")
    return path, tonumber(a), tonumber(g)
end
-- 프리팹 객체 만들기. 2026-12-15: 생성자를 부르지 않고 만든 객체는 경로가 들어가지 않았고(읽으면 빈 값),
-- 그런 객체를 게임의 프리팹 칸에 넣었더니 그 부위가 만들어지지 않고 얼마 뒤 게임이 튕겼다.
-- 그래서 여러 방법을 차례로 시도하고, 경로를 다시 읽어 같은지 확인된 객체만 쓴다. 확인되지 않으면 만들지 않은 것으로 친다.
CH.pair_prefab_obj = function(path)
    local c = CH.pair.pf[path]
    if c then return c.obj, c end
    local tried = {}
    local one = CH.pfb_opt and CH.pfb_opt.pfbmake
    for _, how in ipairs(one and { one } or { "ctor", "plain" }) do
        local ok, r = pcall(function()
            local p = sdk.create_instance("via.Prefab")
            if p == nil then error("객체를 만들지 못함") end
            p = p:add_ref()
            if how == "ctor" then p:call(".ctor()") end
            p:call("set_Path(System.String)", path)
            local back = tostring(p:call("get_Path"))
            if back ~= path then error("경로가 들어가지 않음 (읽은 값: " .. back .. ")") end
            p:call("set_Standby(System.Boolean)", true)
            return p
        end)
        if ok and r then
            c = { obj = r, how = how, t0 = os.clock() }
            CH.pair.pf[path] = c
            CH.T("짝 몸체: 프리팹 객체 만듦 (방법 " .. how .. (#tried > 0 and (", 실패한 방법: " .. table.concat(tried, " / ")) or "") .. ") " .. path)
            return c.obj, c
        end
        tried[#tried + 1] = how .. "=" .. tostring(r)
    end
    error("프리팹 객체 만들기 실패: " .. table.concat(tried, " / "))
end
-- 그 프리팹이 다 불러와졌는지. 아직이면 false (객체가 없으면 만들고 불러오기를 시작한다). 8초 안에 안 되면 그 프리팹은 이번 실행에서 쓰지 않는다.
CH.pair_prefab_ready = function(path)
    local P = CH.pair
    if P.badpfb[path] then return false end
    local okc, obj, c = pcall(CH.pair_prefab_obj, path)
    if not okc or not obj then
        P.badpfb[path] = true
        CH.T("짝 몸체: " .. tostring(obj) .. " → 이 프리팹은 이번 실행에서 쓰지 않음 (게임 원본 프리팹으로 진행)")
        return false
    end
    local okr, r = pcall(function() return obj:call("get_Ready") end)
    if okr and r == true then
        if not c.ready_logged then c.ready_logged = true; CH.T(string.format("짝 몸체: 프리팹 준비됨 (%.2f초) %s", os.clock() - c.t0, path)) end
        return true
    end
    if os.clock() - c.t0 > 8.0 then
        P.badpfb[path] = true
        CH.T("짝 몸체: 프리팹이 8초 안에 준비되지 않음 → 이번 실행에서 쓰지 않음 " .. path)
    end
    return false
end
-- 불러오는 동안 매 프레임 불린다 (불러오기 담당의 갱신 함수 가로채기에서).
-- 게임은 '불러오기 시작' 뒤의 갱신 단계에서 프리팹 칸을 채우므로(시작 직후에 바꾸면 덮어써진다 — 2026-12-15 확인),
-- 칸에 든 것이 우리 것이 아니면 그때마다 바꿔 끼운다.
CH.pair_swap_prefabs = function(where)
    local P = CH.pair
    if not CH.pair_modpfb_on() or P.dead then return end
    local M = CH.pfb_master()
    if not (M and M.loader) then return end
    local phase = CH.pfb_unb(M.loader:get_field("_Phase"))
    if phase == 0 then return end
    local arr = M.loader:get_field("_LoadPrefabs")
    if arr == nil then return end
    local _, nraw = CH.pfb_ids(M.loader:get_field("_NextCreateInfo"))
    for p, K in pairs(CH.pair_partkey) do
        local idx = CH.pfb_load_idx[K]
        local cur = arr:call("GetValue(System.Int32)", idx)
        if cur ~= nil then
            local cur_path = "?"
            pcall(function() cur_path = tostring(cur:call("get_Path")) end)
            local path, a, g = nil, nil, nil
            if P.active then path, a, g = CH.pair_item_pfb(p) end
            local nr = nraw[K]
            if path and cur_path == path then
                P.inst[K] = path
            elseif path and nr and nr[1] == a and nr[2] == g and cur_path:lower():find(string.format("/%03d/%03d/", a, g), 1, true) then
                -- 게임이 이 부위에 짝 방어구의 원본 프리팹을 넣어 둔 상태 → 모드 프리팹으로 바꿈
                local sw = P.swap and P.swap[K]
                local n = (sw and sw.path == path and sw.n or 0) + 1
                if n > 30 then
                    if not P.badpfb[path] then P.badpfb[path] = true; CH.T("짝 몸체: 프리팹이 계속 덮어써져서 그만둠 [" .. K .. "]") end
                else
                    local okk, e = pcall(function()
                        if not CH.pair_prefab_ready(path) then return end   -- 준비된 것만 끼운다 (준비 안 된 채로 끼우지 않음)
                        local pf = CH.pair_prefab_obj(path)
                        local keep = cur:add_ref()
                        arr[idx] = pf
                        local back = arr:call("GetValue(System.Int32)", idx)
                        if back == nil or back:get_address() ~= pf:get_address() then
                            arr:call("SetValue(System.Object, System.Int32)", pf, idx)
                            back = arr:call("GetValue(System.Int32)", idx)
                            if back == nil or back:get_address() ~= pf:get_address() then error("배열에 끼우지 못함") end
                        end
                        P.inst[K] = path
                        P.swap = P.swap or {}
                        P.swap[K] = { idx = idx, orig = keep, path = path, t = sw and sw.path == path and sw.t or os.clock(), n = n }
                        if n <= 5 then CH.T("짝 몸체: 프리팹 바꿔 끼움 [" .. K .. "] (" .. tostring(where) .. ", 단계 " .. tostring(phase) .. ", " .. n .. "번째) " .. path .. " ← 게임이 넣은 것: " .. cur_path) end
                    end)
                    if not okk then P.badpfb[path] = true; CH.T("짝 몸체: 프리팹 바꿔 끼우기 실패 [" .. K .. "] " .. tostring(e)) end
                end
            else
                P.inst[K] = false
            end
        end
    end
end
-- 바꿔 끼운 프리팹이 끝내 불러와지지 않으면(파일 문제 등) 게임이 고른 원래 프리팹으로 되돌린다
CH.pair_swap_watch = function(M, now)
    local P = CH.pair
    if not P.swap then return end
    if CH.pfb_unb(M.loader:get_field("_Phase")) == 0 then P.swap = nil; return end
    for K, sw in pairs(P.swap) do
        if now - sw.t > 6.0 then
            pcall(function()
                local arr = M.loader:get_field("_LoadPrefabs")
                arr[sw.idx] = sw.orig
            end)
            P.badpfb[sw.path] = true
            P.inst[K] = false
            P.swap[K] = nil
            CH.T("짝 몸체: 바꿔 끼운 프리팹이 6초 안에 불러와지지 않아 원래 것으로 되돌림 [" .. K .. "] " .. sw.path)
        end
    end
end
-- 모드 프리팹으로 부위 만들기 (2026-12-15 확정된 방법)
-- 게임은 방어구 세트마다 '여섯 부위의 프리팹 묶음'을 목록(app.cPlayerCatalogHolder 의 방어구 목록)에 들고 있고, 부위를 만들 때 거기서 꺼내 쓴다.
-- 그 프리팹 객체는 +0x18 에 경로 문자열(System.String)을 가리키는 값을 들고 있다 (불러오기를 걸기 전에는 +0x10 의 리소스 칸이 0).
-- 그 경로만 모드 프리팹 사본의 경로로 바꾸면, 그 뒤로 만들어지는 그 부위는 모드 프리팹으로 만들어진다 (= Fluffy 로 설치했을 때와 같은 결과).
-- 새 프리팹 객체를 만들어 끼우는 방법은 쓰지 않는다: 이 게임 버전의 프리팹 객체에는 경로를 넣는 기능이 없어 빈 객체가 되고, 그것을 끼우면 튕긴다.
CH.pair.slots = {}   -- ["번호_하위/부위칸"] = { obj, orig(원래 문자열 주소), orig_path, path(지금 넣어 둔 모드 경로 또는 nil), str }
CH.pair.badslot = {} -- 상태를 확인할 수 없게 된 자리: 그 자리를 쓰는 부위는 이번 실행에서 짝 몸체로 만들지 않는다
-- 게임 객체에 꽂아 둘 문자열 만들기. 반드시 '영구히' 잡아 둔다.
-- 2026-12-15: 보통 방식(add_ref)으로 잡아 둔 문자열은 스크립트를 다시 읽을 때 풀려서 사라진다. 그 문자열을 가리키던 프리팹은
-- 없는 것을 가리키게 되고, 그 프리팹으로 부위를 만들면 부위가 안 만들어지며 다음 불러오기에서 게임이 튕긴다 (실제로 튕김).
CH.pair_perm_string = function(text)
    local ns = sdk.create_managed_string(text)
    if ns == nil then return nil, "문자열을 만들지 못함" end
    if type(ns.add_ref_permanent) ~= "function" then return nil, "문자열을 영구히 잡아 두는 기능이 없음" end
    ns = ns:add_ref_permanent() or ns
    if tostring(ns:call("ToString")) ~= text then return nil, "만든 문자열이 경로와 다름" end
    return ns
end
CH.pair_slot_obj = function(id, sub, idx)
    local pm = sdk.get_managed_singleton("app.PlayerManager")
    local dict = pm:get_field("_Catalog"):get_field(CH.sex == "m" and "_MaleArmorList" or "_FemaleArmorList"):get_field("<ArmorPackages>k__BackingField")
    local entries = dict:get_field("_entries")
    for i = 0, entries:call("get_Length") - 1 do
        local e = entries:call("GetValue(System.Int32)", i)
        local v = e:get_field("value")
        if v ~= nil then
            local k = e:get_field("key")
            if k:get_field("_ID") == id and k:get_field("_SubID") == sub then
                return v:get_field("_PartsPrefabs"):call("GetValue(System.Int32)", idx)
            end
        end
    end
    return nil
end
-- 그 자리(방어구 번호·하위 번호·부위 칸)의 프리팹 경로를 want(모드 프리팹 경로) 로 맞춘다. want 가 nil 이면 원래 경로로 되돌린다.
-- 성공하면 true 와 지금 경로, 손대지 못했으면 false 와 이유.
CH.pair_slot_set = function(id, sub, idx, want)
    if want and CH.miss(want) then return false, "없는 파일" end
    local P = CH.pair
    local key = id .. "_" .. sub .. "/" .. idx
    local S = P.slots[key]
    if not S then
        if not want then return true, nil end   -- 바꾼 적 없는 자리를 되돌릴 일은 없다
        local obj = CH.pair_slot_obj(id, sub, idx)
        if obj == nil then return false, "목록에 그 자리가 없음" end
        S = { obj = obj:add_ref() }
        P.slots[key] = S
    end
    local obj = S.obj
    local cur = tostring(obj:call("get_Path"))
    if not S.orig_path then
        if cur:find("/wardrobe/", 1, true) then
            -- 이전 스크립트가 바꿔 둔 채로 남은 자리: 원래 경로는 게임의 규칙대로 다시 만든다
            local dir = ({ [0] = "Helm", "Body", "Arm", "Waist", "Leg", "Slinger" })[idx]
            local dg = ({ [0] = 3, 2, 1, 5, 4, 6 })[idx]
            S.orig_path = string.format("GameDesign/Equip/_Prefab/Armor/%s/%03d/%03d/%s/%s_%03d_%03d%d.pfb", CH.sexdir(), id, sub, dir, CH.pre(), id, sub, dg)
            S.path = cur
        else
            S.orig_path, S.orig = cur, obj:read_qword(0x18)
        end
    end
    local target = want or S.orig_path
    if cur == target then S.path = want; return true, cur end
    -- 안전 확인: 경로 칸이 정말 지금 경로의 문자열을 가리키는지, 불러오기가 걸려 있지 않은지
    local a18 = obj:read_qword(0x18)
    local okm, so = pcall(function() return sdk.to_managed_object(a18) end)
    if not okm or so == nil or tostring(so:call("ToString")) ~= cur then P.badslot[key] = true; return false, "경로 칸이 문자열이 아님" end
    if obj:read_qword(0x10) ~= 0 or obj:call("get_Standby") == true then return false, "불러오기가 걸려 있음" end
    local new_addr, keep = nil, nil
    if not want and S.orig then
        new_addr = S.orig
    else
        local ns, why = CH.pair_perm_string(target)
        if not ns then return false, why end
        new_addr, keep = ns:get_address(), ns
    end
    obj:write_qword(0x18, new_addr)
    local after = tostring(obj:call("get_Path"))
    local exist = true
    pcall(function() exist = obj:call("get_Exist") end)
    if after ~= target or exist == false then
        obj:write_qword(0x18, a18)
        if tostring(obj:call("get_Path")) ~= cur then P.badslot[key] = true end
        return false, "바꾼 뒤 확인 실패 (읽힌 경로 " .. after .. ", 파일 있음 " .. tostring(exist) .. ") → 되돌림"
    end
    S.keep = S.keep or {}
    if keep then S.keep[#S.keep + 1] = keep end
    S.path = want
    CH.T("짝 몸체: 프리팹 경로 [" .. key .. "] " .. cur:match("([^/]+/[^/]+)$") .. " → " .. target)
    return true, after
end
-- 바꿔 둔 자리를 전부 원래 경로로 (스크립트를 다시 읽을 때, 기능을 끌 때)
CH.pair_slots_restore = function(except)
    for key, S in pairs(CH.pair.slots) do
        if S.path and not (except and except[key]) then
            local id, sub, idx = key:match("^(%d+)_(%d+)/(%d+)$")
            local ok, r1, r2 = pcall(CH.pair_slot_set, tonumber(id), tonumber(sub), tonumber(idx), nil)
            if not ok or r1 == false then CH.T("짝 몸체: 프리팹 경로 되돌리기 실패 [" .. key .. "] " .. tostring(ok and r2 or r1)) end
        end
    end
end
-- 지금 고른 외형들에 맞게 목록의 프리팹 경로를 맞춘다: 모드 프리팹이 있는 부위의 자리는 모드 경로로, 더는 쓰지 않는 자리는 원래 경로로.
-- 부위별로 '그 자리에 지금 들어 있는 모드 경로(없으면 false)'를 돌려준다.
CH.pair_slots_sync = function()
    local P = CH.pair
    local want, per = {}, {}
    for p, K in pairs(CH.pair_partkey) do
        per[K] = false
        if P.active and CH.pair_modpfb_on() then
            local path, a, g = CH.pair_item_pfb(p)
            if path and a then
                local idx = CH.pfb_arr_idx[K]
                local key = a .. "_" .. g .. "/" .. idx
                local ok, r1, r2 = pcall(CH.pair_slot_set, a, g, idx, path)
                if ok and r1 then
                    want[key] = true; per[K] = path
                else
                    P.badpfb[path] = true
                    if not ok then P.badslot[key] = true end
                    CH.T("짝 몸체: 프리팹 경로를 바꾸지 못함 [" .. key .. "] " .. tostring(ok and r2 or r1) .. " → 이 프리팹은 이번 실행에서 쓰지 않음"
                        .. (P.badslot[key] and " — 그 자리의 상태를 확인할 수 없어, 이 부위는 이번 실행에서 짝 몸체로 만들지 않음 (입은 방어구 몸체로 동작)" or " (게임 원본 프리팹으로 진행)"))
                end
            end
        end
    end
    CH.pair_slots_restore(want)
    return per
end
-- 그 부위가 곧 짝 방어구로 바뀔 것인지 (pair_overrides 가 바꿔 넣는 조건과 같다)
CH.pair_will_override = function(p, K, cur)
    local P = CH.pair
    if not P.active or not cur or (cur[1] == 0 and cur[2] == 0) or P.force[K] then return false end
    local it = items_by_id[settings.sel[tostring(p)] or ""]
    local a, g = ((it and it.files and it.files.mesh) or ""):match("/[cm]h0[23]_(%d%d%d)_(%d%d%d)%d%.mesh$")
    if not a then return false end
    local id, sub = tonumber(a), tonumber(g)
    if cur[1] == id and cur[2] == sub then return false end
    if P.badslot[id .. "_" .. sub .. "/" .. CH.pfb_arr_idx[K]] then return false end
    if P.nat_obj == nil or CH.pair_is_inner(P.nat_obj, K, cur) then return false end
    return CH.pair_series(id, sub, K) ~= nil or CH.pair_noseries_ok(id, sub, K)
end
-- 부위가 지금 만들어져 있는 프리팹이 원하는 것과 다르면(모드 프리팹 ↔ 게임 원본 프리팹), 그 부위를 한 번 원래 방어구로 돌렸다가 다시 만들게 한다
CH.pair_pfb_reconcile = function(craw, nat)
    local P = CH.pair
    for p, K in pairs(CH.pair_partkey) do
        local c, n = craw[K], nat.raw[K]
        local overridden = c and n and not (c[1] == n[1] and c[2] == n[2])
        if P.force[K] and not overridden then P.force[K] = nil end
        -- 번호를 바꾸지 않은 부위(덧입는 장비 그대로): 지금 만들어져 있는 프리팹이 원하는 것과 다르면 되돌려 만들기를 건다
        if c and n and not overridden and not P.force[K] and P.bounce[K] == nil and not (c[1] == 0 and c[2] == 0) then
            local wp = nil
            if P.active then
                local pth, a, g = CH.pair_item_pfb(p)
                if pth and a == c[1] and g == c[2] then wp = pth end   -- 고른 외형의 짝이 지금 입은 방어구와 같을 때만
            end
            local have = P.inst[K]
            -- 곧 짝 방어구로 바뀔 부위(방금 다른 방어구 짝의 외형으로 바꿔 고른 경우)는 어차피 새 프리팹으로 다시 만들어지므로 걸지 않는다
            local soon = false
            if wp == nil and type(have) == "string" then
                local oks, rs = pcall(CH.pair_will_override, p, K, n)
                soon = oks and rs == true
            end
            if not soon and ((wp ~= nil and have ~= wp) or (wp == nil and type(have) == "string")) then
                local key = K .. "|same|" .. tostring(wp)
                local nf = P.forced_n[key] or 0
                if nf < 2 then
                    P.forced_n[key] = nf + 1
                    P.bounce[K] = "out"
                    CH.T("짝 몸체: [" .. K .. "] 덧입는 장비가 짝 방어구와 같음 — 프리팹을 바꾸려고 한 번 다른 방어구로 바꿨다가 되돌림 (지금 " .. tostring(have) .. " → 원하는 것 " .. tostring(wp) .. ")")
                end
            elseif wp ~= nil then
                for fk in pairs(P.forced_n) do if fk:sub(1, #K + 6) == K .. "|same|" then P.forced_n[fk] = nil end end
            end
        end
        if P.active and overridden and not P.force[K] and P.bounce[K] == nil then
            local wp = CH.pair_item_pfb(p)
            local have = P.inst[K]
            local mismatch = (have == nil and wp ~= nil) or (have ~= nil and have ~= (wp or false))
            if not mismatch and have ~= nil then
                -- 원하는 프리팹으로 만들어져 있다: 다음에 또 바꿀 수 있게 횟수 기록을 지운다
                for fk in pairs(P.forced_n) do if fk:sub(1, #K + 1) == K .. "|" then P.forced_n[fk] = nil end end
            end
            if mismatch then
                local key = K .. "|" .. tostring(wp)
                local nf = P.forced_n[key] or 0
                if nf < 2 then
                    P.forced_n[key] = nf + 1
                    P.force[K] = true
                    CH.T("짝 몸체: [" .. K .. "] 프리팹을 바꾸기 위해 다시 만들게 함 (지금 " .. tostring(have) .. " → 원하는 것 " .. tostring(wp) .. ")")
                end
            end
        end
    end
end
-- 원래 정보(nat)에 대해, 부위별로 바꿔 넣을 값 { 모델 번호, 하위 번호, 시리즈 번호 }
CH.pair_overrides = function(nat, nraw)
    local ov, n = {}, 0
    for K, st in pairs(CH.pair.bounce) do
        if st == "out" then
            local cur = nraw[K]
            local id, sub = 1, 1
            if cur and cur[1] == 1 then id, sub = 8, 1 end
            local series = cur and not (cur[1] == 0 and cur[2] == 0) and CH.pair_series(id, sub, K) or nil
            if series then ov[K] = { id, sub, series, bounce = true }; n = n + 1 else CH.pair.bounce[K] = nil end
        end
    end
    if not CH.pair.active then return ov, n end
    for p, K in pairs(CH.pair_partkey) do
        local it = items_by_id[settings.sel[tostring(p)] or ""]
        local a, g = ((it and it.files and it.files.mesh) or ""):match("/[cm]h0[23]_(%d%d%d)_(%d%d%d)%d%.mesh$")
        local cur = nraw[K]
        -- 게임이 그 부위에 모델을 만들지 않기로 한 상태(번호 0_0: 모델 표시를 껐거나 아무것도 안 입음)면 손대지 않는다.
        -- 설치해서 쓸 때도 그 부위는 보이지 않으므로 그대로 따른다.
        local none = cur and cur[1] == 0 and cur[2] == 0
        if a and cur and not none and not CH.pair.force[K] and ov[K] == nil then
            local id, sub = tonumber(a), tonumber(g)
            if not (cur[1] == id and cur[2] == sub) and not CH.pair_is_inner(nat, K, cur)
                and not CH.pair.badslot[id .. "_" .. sub .. "/" .. CH.pfb_arr_idx[K]] then
                local nser = nil
                pcall(function() nser = CH.pfb_arr(nat:get_field("_OuterArmorSeriesID"))[CH.pfb_arr_idx[K] + 1] end)
                local series = CH.pair_series(id, sub, K, nser)
                -- 그 모델을 쓰는 방어구 시리즈가 하나도 없는 경우(속옷 모델 등): 게임의 목록에 그 자리가 있으면 번호만 바꾸고 시리즈는 그대로 둔다.
                -- (게임도 '모델 표시'를 끈 부위는 시리즈를 그대로 둔 채 번호만 속옷 모델로 바꾼다)
                if series == nil and nser ~= nil and CH.pair_noseries_ok(id, sub, K) then series = nser end
                if series then ov[K] = { id, sub, series }; n = n + 1 end
            end
        end
    end
    return ov, n
end
-- 원래 정보의 사본에 여러 부위를 한꺼번에 바꿔 넣는다. 쓰기 전후로 확인하고, 하나라도 어긋나면 nil.
CH.pair_build = function(src, ov)
    local _, raw = CH.pfb_ids(src)
    CH.pfb_copies = CH.pfb_copies or {}
    local copy, msg = CH.pfb_clone(src, raw)
    if not copy then return nil, msg end
    local td = sdk.find_type_definition("app.cHunterCreateInfo")
    local wtd = sdk.find_type_definition("app.ARMOR_SET_ID_WHOLE_BODY")
    local std = sdk.find_type_definition("app.ARMOR_SET_ID")
    local base = td:get_field("ArmorSetID_WholeBody"):get_offset_from_base()
    local ioff, soff = std:get_field("_ID"):get_offset_from_fieldptr(), std:get_field("_SubID"):get_offset_from_fieldptr()
    for part, v in pairs(ov) do
        local at = base + wtd:get_field(part):get_offset_from_fieldptr()
        if copy:read_dword(at + ioff) ~= raw[part][1] or copy:read_dword(at + soff) ~= raw[part][2] then return nil, "위치 확인 실패 (" .. part .. ")" end
        copy:write_dword(at + ioff, v[1])
        copy:write_dword(at + soff, v[2])
    end
    local s1, r1 = CH.pfb_ids(copy)
    for _, k in ipairs(CH.pfb_parts) do
        local want = ov[k] or raw[k]
        if r1[k][1] ~= want[1] or r1[k][2] ~= want[2] then return nil, "쓴 뒤 확인 실패: " .. s1 end
    end
    -- 겹쳐 입기 시리즈 배열: 원본과 같은 배열을 가리키고 있으므로 복제해서 사본에만 끼운다
    local oa = src:get_field("_OuterArmorSeriesID")
    local before = CH.pfb_arr(oa)
    local na = oa:call("Clone")
    if na == nil then return nil, "배열 복제 실패" end
    na = na:add_ref()
    if na:get_address() == oa:get_address() then return nil, "배열 복제본이 원본과 같은 객체" end
    for part, v in pairs(ov) do na[CH.pfb_arr_idx[part]] = v[3] end
    local got, after = CH.pfb_arr(na), CH.pfb_arr(oa)
    for i, v in ipairs(before) do
        if after[i] ~= v then return nil, "원본 배열이 바뀜" end
        local want = v
        for part, o2 in pairs(ov) do if CH.pfb_arr_idx[part] == i - 1 then want = o2[3] end end
        if got[i] ~= want then return nil, "배열 쓴 뒤 확인 실패" end
    end
    copy:set_field("_OuterArmorSeriesID", na)
    if copy:get_field("_OuterArmorSeriesID"):get_address() ~= na:get_address() then return nil, "배열 끼우기 실패" end
    -- 게임이 요청을 받으면 내용을 자기 쪽으로 옮겨 적으므로 오래 잡아 둘 필요는 없다. 최근 것 몇 개만 잡아 둔다.
    local keep = CH.pfb_copies
    keep[#keep + 1] = copy; keep[#keep + 1] = na
    while #keep > 24 do table.remove(keep, 1) end
    return copy, CH.pfb_full(copy)
end
-- 원하는 모습(sig)과 지금 캐릭터의 생성 정보가 같은지
CH.pair_sig = function(raw, outer, ov)
    local out = {}
    for p = 1, 5 do
        local K = CH.pair_partkey[p]
        local o2 = ov and ov[K]
        local w = o2 or raw[K] or { "?", "?" }
        out[#out + 1] = K:sub(2, 2) .. tostring(w[1]) .. "_" .. tostring(w[2]) .. "/" .. tostring(o2 and o2[3] or outer[CH.pfb_arr_idx[K] + 1])
    end
    return table.concat(out, " ")
end
CH.pair_snapshot = function(ci)
    local _, raw = CH.pfb_ids(ci)
    -- 부위별로 '원래 정보에서 모델 표시가 꺼져 있는지(속옷 모델인지)'도 같이 적어 둔다
    local inner = {}
    for _, K in pairs(CH.pair_partkey) do
        if raw[K] then
            local okk, r = pcall(CH.pair_is_inner, ci, K, raw[K])
            if okk then inner[K] = (r == true) end
        end
    end
    CH.pair.nat = { raw = raw, outer = CH.pfb_arr(ci:get_field("_OuterArmorSeriesID")), inner = inner, use = CH.pair_read_use(ci) }
    return CH.pair.nat
end
-- 생성 정보에서 부위별로 '사용자가 채색 1·2 를 켜 두었는지'를 읽는다 (게임이 넣어 둔 표시)
CH.pair_read_use = function(ci)
    local use = {}
    for _, K in pairs(CH.pair_partkey) do
        local idx = CH.pfb_arr_idx[K]
        local oku, ua, ub = pcall(function()
            return CH.pfb_unb(ci:call("isUseArmorSColor_A(System.Int32)", idx)), CH.pfb_unb(ci:call("isUseArmorSColor_B(System.Int32)", idx))
        end)
        if oku and type(ua) == "boolean" and type(ub) == "boolean" then use[K] = { a = ua, b = ub } end
    end
    return use
end
-- 그 부위에 사용자가 채색 1·2 를 켜 두었는지 (게임의 원래 정보 기준). 알 수 없으면 nil.
-- 채색은 부위를 다시 만들지 않고도 바뀌므로, 기억해 둔 것 대신 게임에서 새로 받아 본다 (0.5초에 한 번까지)
CH.pair_nat_use = function(p)
    local K = CH.pair_partkey[p]
    if not K then return nil, nil end
    local P = CH.pair
    local now = os.clock()
    if not P.use_t or now - P.use_t > 0.5 then
        P.use_t = now
        pcall(function()
            local M = CH.pfb_master()
            local ci = M and M.pm and M.pm:call("getHunterCreateInfo")
            if ci ~= nil then P.use_live = CH.pair_read_use(ci) end
        end)
    end
    local u = (P.use_live and P.use_live[K]) or (P.nat and P.nat.use and P.nat.use[K])
    if not u then return nil, nil end
    return u.a, u.b
end
-- 사용자는 그 부위의 모델 표시를 켜 두었는데(원래 정보가 속옷 모델이 아님), 지금 몸체가 원래 방어구와 다른 번호로 만들어져 있는지.
-- = 옷장이 짝 방어구로 바꿔 만든 부위. 게임의 '입힘 표시'가 꺼져 있어도 사용자가 끈 것이 아니다.
CH.pair_user_shown = function(p, slot)
    local P = CH.pair
    local K = CH.pair_partkey[p]
    local nat = P.nat
    if not K or not P.live or not P.active or not nat or not nat.inner or nat.inner[K] ~= false then return false end
    local n = nat.raw[K]
    if not n or (n[1] == 0 and n[2] == 0) then return false end
    return type(slot) == "string" and slot ~= string.format("%03d_%03d", n[1], n[2])
end
-- 주기적으로: 원하는 모습과 다르면 게임에 다시 불러오기를 요청한다
-- ===== 얼굴 피부 (2026-12-20, 시안 FaceA·FaceB) =====
-- 고른 얼굴 피부의 재질 사본을, 다 불러온 뒤에 얼굴 메쉬에 끼우고, 꾸밈 다시 입히기 표시를 세운다 (CH.face_reapply).
-- (끼우기만 하면 꾸밈(화장·얼굴 모양)이 빠지고, 다시 불러오면 게임이 그 재질 위에 꾸밈을 다시 덧입힌다. 다 불러오기 전에 끼우면 재질이 0개가 되어 얼굴이 검게 된다)
-- 다시 불러와도 얼굴 오브젝트는 그대로라 사본이 남는다. 얼굴 오브젝트가 새로 생기거나(지역 이동 등) 고른 것이 바뀌면 다시 한다.
-- 고르지 않았거나 외형을 껐으면, 사본이 끼워져 있을 때만 원래 재질로 되돌린다.
CH.face = { t = 0 }
CH.face_reload = function(why)
    -- (2026-12-20 확인) 모습이 그대로인 다시 불러오기(가벼운 다시 만들기)에서는 꾸밈이 다시 입혀지지 않는다.
    -- '외형 켜기'를 껐다 켤 때처럼 원래 방어구로 한 번, 다시 외형으로 한 번 처음부터 다시 만들게 한다 (짝 몸체 처리의 flip)
    if CH.pair_on() and not (CH.pair and CH.pair.dead) then
        CH.pair.flip = { st = "off", t = os.clock(), why = why or "얼굴 피부" }
        CH.T("얼굴 피부: 처음부터 다시 만들기 — 원래 방어구로 한 번 (" .. tostring(why) .. ")")
        return true
    end
    local ok, e = pcall(CH.pfb_reload, "request")
    CH.T("얼굴 피부: 다시 불러오기 요청 (" .. tostring(why) .. ") " .. (ok and "함" or tostring(e)))
    return ok
end
-- (2026-12-21 확인) 얼굴 꾸밈만 다시 입히게 하는 표시: 얼굴의 CharacterEditRegion._Root.UnappliedSincePartsChanged = true.
-- 게임이 다음 갱신에서 꾸밈을 지금 재질 위에 다시 입히고 표시를 false 로 되돌린다 (약 1초). 다시 만들기가 없어 방어구가 깜빡이지 않는다.
-- 표시를 세우지 못하면 처음부터 다시 만들기(CH.face_reload)로 대신한다.
CH.face_reapply = function(why)
    local ok, e = pcall(function()
        local fgo = (last_parts or {}).face:call("get_GameObject")
        local reg = comp(fgo, "app.CharacterEditRegion")
        local root = reg and reg:get_field("_Root")
        if not root then error("꾸밈 영역 없음") end
        root:set_field("UnappliedSincePartsChanged", true)
    end)
    if ok then CH.T("얼굴 피부: 꾸밈 다시 입히기 표시를 세움 (" .. tostring(why) .. ")"); return true end
    CH.T("얼굴 피부: 꾸밈 다시 입히기 표시를 세우지 못함 (" .. tostring(e) .. ") → 처음부터 다시 만들기로")
    return CH.face_reload(why)
end
-- 얼굴 텍스처 모양 (2026-12-21 확인, 시험 fts_test): 꾸밈의 얼굴 텍스처 모양 목록(FacialTextureStyleCatalogue)은 게임 전체가 함께 쓰는 데이터다.
-- 항목마다 여성용(_XX) 색 그림·광택 그림 리소스를 쥐고 있고, 꾸밈을 입힐 때 그 리소스를 얼굴 재질에 꽂는다.
-- 고른 얼굴 피부가 가진 얼굴 텍스처 모양 그림(f_face_blend_01~06)을 그 자리에 넣으면 모드 매니저로 설치했을 때와 같은 범위로 바뀐다.
-- 원래 리소스는 처음 본 것을 쥐어 두고, 고르지 않았거나 외형을 끄면 되돌린다. 남성 캐릭터면 남성용(_XY, m_face_blend) — 남성은 게임 안에서 시험하지 않음.
CH.face_cat = function()
    local cat = nil
    pcall(function()
        cat = sdk.get_managed_singleton("app.PlayerManager"):getMasterPlayer():get_field("<Character>k__BackingField"):get_field("_MiniComponents")
            :get_field("_CharaMakeController"):get_field("_Editor"):get_field("_GenderIdentity"):get_field("_Context"):get_field("_Catalogue")
            :get_field("_OutfitCatalogue"):get_field("_FacialTextureStyleCatalogue")
    end)
    return cat
end
-- 목록을 고른 얼굴 피부(fe, 없으면 원래대로)에 맞춘다. 돌려주는 값: "same"(바꿀 것 없음) / "wait"(그림을 불러오는 중) / "set"(바꿈) / nil(목록 없음)
CH.face_styles = function(fe)
    local F = CH.face
    local cat = CH.face_cat()
    if not cat then return nil end
    local els = cat:get_field("_Entries"):get_elements()
    local sx = (CH.sex == "m") and "m" or "f"
    local slot_name = (sx == "m") and "_XY" or "_XX"
    F.cat_orig = F.cat_orig or {}
    local have = {}
    for _, n in ipairs(fe and fe.files or {}) do have[n] = true end
    local todo, waiting = {}, false
    for i, e in ipairs(els) do
        local px = e:get_field("_Value"):get_field(slot_name)
        for _, sl in ipairs({ { "_BaseDielectricMap", "ALBD" }, { "_NormalRoughnessOcclusionMap", "NRRO" } }) do
            local key = sx .. i .. sl[2]
            local cur = px:get_field(sl[1])
            local cp = cur and str(cur) or ""
            -- 원래 리소스: 게임 원래 경로(Art/)를 가리키는 것을 처음 보았을 때 쥐어 둔다
            if not F.cat_orig[key] and cp:find("Resource%[Art/") then
                F.cat_orig[key] = cur
                pcall(function() cur:add_ref_permanent() end)
            end
            -- 스크립트를 다시 읽은 뒤처럼 옷장 그림이 끼워진 채로 처음 보면, 원래 경로(Art/)로 리소스를 새로 만들어 원래 것으로 쓴다
            if not F.cat_orig[key] then
                local fn0 = cp:match("^Resource%[%w%w%w/Model/Character/ch00/CommonTextures/FaceSkin/" .. sx .. "/(" .. sx .. "_face_blend_%d%d_%u+%.tex)%]$")
                if fn0 then
                    local h0 = get_holder("Art/Model/Character/ch00/CommonTextures/FaceSkin/" .. sx .. "/" .. fn0, "tex")
                    if h0 then F.cat_orig[key] = h0; pcall(function() h0:add_ref_permanent() end) end
                end
            end
            local orig = F.cat_orig[key]
            local num = (str(orig or cur):match(sx .. "_face_blend_(%d%d)_") or "")
            local fname = sx .. "_face_blend_" .. num .. "_" .. sl[2] .. ".tex"
            local want_h, want_p = orig, orig and str(orig) or nil
            if fe and num ~= "" and num ~= "00" and have[fname] then
                local path = fe.code .. "/Model/Character/ch00/CommonTextures/FaceSkin/" .. sx .. "/" .. fname
                want_p = "Resource[" .. path .. "]"
                if cp ~= want_p then
                    want_h = get_holder(path, "tex")
                    local rc = res_cache[path]
                    if want_h and rc and not ((CH.rm_idle or 0) >= 5 and os.clock() - rc.t >= 0.3) and os.clock() - rc.t < 3.0 then waiting = true end
                end
            end
            if want_h and want_p and cp ~= want_p then todo[#todo + 1] = { px = px, f = sl[1], h = want_h, p = want_p } end
        end
    end
    if #todo == 0 then return "same" end
    if waiting then return "wait" end
    for _, t in ipairs(todo) do
        pcall(function() t.h:add_ref_permanent() end)
        pcall(function() t.px:set_field(t.f, t.h) end)
    end
    CH.T("얼굴 피부: 얼굴 텍스처 모양 목록의 그림 " .. #todo .. "개를 " .. (fe and tostring(fe.code) or "원래 그림") .. "(으)로")
    return "set"
end
CH.face_tick = function()
    local F = CH.face
    local now = os.clock()
    if now - F.t < 0.25 then return end
    F.t = now
    if CH.pstate ~= "캐릭터 준비 완료" then return end
    if CH.run_busy and CH.run_busy() then return end
    local fgo = nil
    pcall(function() fgo = (last_parts or {}).face:call("get_GameObject") end)
    local mesh = fgo and comp(fgo, "via.render.Mesh")
    if not mesh then return end
    local cur = ""
    pcall(function() cur = str(mesh:get_Material()) end)
    cur = cur:match("Resource%[(.-)%]") or cur
    load_skins(catalog_msg)
    local code = (settings.enabled ~= false) and settings.face_skin or nil
    local fe = code and CH.face_by_code[code] or nil
    if fe and fe.sex and fe.sex ~= (CH.sex or "f") then fe = nil end
    local orig = (fe and fe.orig) or F.orig
    if cur:find("^Art/") then F.orig = cur end
    local want = fe and fe.mdf2 or nil
    if not want then
        -- 고르지 않음: 옷장이 끼운 사본(피부 구역 경로)이 남아 있을 때만 되돌린다
        local any = nil
        for _, f in ipairs(CH.face_lib or {}) do if f.mdf2 == cur then any = f end end
        if not any then
            F.busy = nil
            -- 얼굴 텍스처 모양 목록에 옷장 그림이 남아 있으면 원래 그림으로
            local oks, st = pcall(CH.face_styles, nil)
            if oks and st == "set" then CH.face_reapply("얼굴 텍스처 모양 원래대로") end
            return
        end
        want = any.orig or orig
        if not want then return end
    end
    if cur == want then
        if F.busy and not F.busy.ok then F.busy.ok = true; CH.T("얼굴 피부: 지금 " .. cur) end
        -- 얼굴 재질이 맞춰진 뒤 얼굴 텍스처 모양 목록도 맞춘다. 바꿨으면 꾸밈을 다시 입혀 얼굴에 반영
        local oks, st = pcall(CH.face_styles, fe)
        if oks and st == "set" then CH.face_reapply("얼굴 텍스처 모양") end
        if not oks and F.st_err ~= tostring(st) then F.st_err = tostring(st); CH.T("얼굴 피부: 얼굴 텍스처 모양 목록 처리 오류 — " .. tostring(st)) end
        return
    end
    local B = F.busy
    if not B or B.want ~= want then B = { want = want, t = now, n = 0, st = "warm" }; F.busy = B end
    if B.gave then return end
    if B.st == "warm" then
        local h = get_holder(want, "mdf2")
        if not h then B.gave = true; CH.T("얼굴 피부: 재질 사본을 불러오지 못해 그만둠 " .. want); return end
        local rc = res_cache[want]
        local waited = now - (rc and rc.t or now)
        local idle_ok = CH.rm_idle ~= nil and CH.rm_idle >= 5 and waited >= 0.3
        if not idle_ok and waited < 3.0 then return end
        B.n = B.n + 1
        if B.n > 3 then B.gave = true; CH.T("얼굴 피부: 3번 끼워도 바뀌지 않아 그만둠 " .. want .. " (지금 " .. cur .. ")"); return end
        local prev = nil
        pcall(function() prev = mesh:get_Material() end)
        local oks, es = pcall(function() mesh:set_Material(h) end)
        local nm = -1
        pcall(function() nm = mesh:call("get_MaterialNum") or 0 end)
        CH.T(string.format("얼굴 피부: 재질 끼움 %s → %s (%s, 재질 %d개, %d번째)", cur, want, oks and "함" or tostring(es), nm, B.n))
        if nm == 0 and prev then
            -- 재질이 0개(얼굴이 검게 됨): 앞의 재질로 바로 되돌리고 조금 뒤에 다시
            pcall(function() mesh:set_Material(prev) end)
            CH.T("얼굴 피부: 재질이 0개라 되돌림, 잠시 뒤 다시 시도")
            B.t = now
            return
        end
        CH.face_reapply("얼굴 피부 " .. tostring(code or "원래대로"))
        B.st, B.t = "wait", now
    elseif B.st == "wait" then
        -- 끼운 재질이 남아 있으면 위의 cur == want 에서 끝난다. 아니면(다시 불러오며 바뀜) 4초 뒤 다시
        if now - B.t >= 4.0 then B.st = "warm"; B.t = now end
    end
end
CH.pair_tick = function(active)
    local P = CH.pair
    -- 얼굴 피부의 flip: 원래 방어구로 한 번 만들게 하는 동안은 외형을 뺀 것처럼 (3초 넘게 진행이 없으면 그만둠)
    if P.flip and os.clock() - P.flip.t > 3.0 then
        CH.T("얼굴 피부: 처음부터 다시 만들기가 진행되지 않아 그만둠 (" .. tostring(P.flip.st) .. ")")
        P.flip = nil
    end
    P.active = active and CH.pair_on() and not (P.flip and P.flip.st == "off")
    if not CH.pair_on() and not P.touched then return end   -- 한 번도 바꾼 적 없고 꺼져 있으면 아무것도 안 함
    -- 가로채기는 이 기능을 켰을 때 처음으로 건다 (꺼 둔 동안에는 게임 함수에 아무것도 걸지 않음)
    if CH.pair_on() and not CH.pfb_hooked then
        local okh, eh = pcall(CH.install_pfb_hook)
        if not okh then CH.T("짝 몸체: 가로채기 설치 오류 — " .. tostring(eh)) end
    end
    -- 기능을 껐거나 외형을 뺐으면, 바꿔 둔 프리팹 경로를 원래대로 돌려 둔다
    if not (P.active and CH.pair_modpfb_on()) and next(P.slots) ~= nil then pcall(CH.pair_slots_restore) end
    if P.dead then return end
    local now = os.clock()
    -- 넣어 둔 요청을 게임이 처리하기 시작할 때까지 기다린다 (시작하면 startReload 가로채기가 표시해 준다)
    if P.req then
        if P.req.started then
            if P.flip and P.flip.n1 == P.req.n then P.flip.st, P.flip.t = "on", os.clock(); CH.T("얼굴 피부: 원래 방어구로 다시 만드는 중 → 다시 외형으로")
            elseif P.flip and P.flip.n2 == P.req.n then CH.T("얼굴 피부: 처음부터 다시 만들기 끝"); P.flip = nil end
            P.req = nil
        elseif now - P.req.t >= 1.0 then
            if (P.cool_notes or 0) < 6 then
                P.cool_notes = (P.cool_notes or 0) + 1
                CH.T("짝 몸체: 요청한 지 1초가 지나도록 다시 만들기가 시작되지 않음 — 다시 살펴봄")
            end
            P.req = nil
        else
            return
        end
    end
    -- 부위를 다시 만드는 중(요청해 둔 것이 있거나 되돌려 만드는 중)에는 자주 본다. 평소에는 0.3초마다.
    local busy = (P.pending and next(P.pending) ~= nil) or next(P.force) ~= nil or next(P.bounce) ~= nil
    if now - P.last_t < (busy and 0.03 or 0.3) or now < P.cool then return end
    P.last_t = now
    local M = CH.pfb_master()
    if not (M and M.ctx and M.loader and M.pm) then P.live = false; return end
    P.live = true
    -- 게임이 다시 불러오는 중이거나, 넣어 둔 요청을 아직 처리하지 않았으면 기다린다 (시간이 아니라 게임의 상태로 판단)
    do
        local rp, lp = CH.pfb_unb(M.ctrl:get_field("_ReloadPhase")), CH.pfb_unb(M.loader:get_field("_Phase"))
        if rp ~= 0 and lp ~= 0 then
            -- 불러오기 담당이 프리팹 준비를 오래 기다림 (2026-12-26): 정상일 때는 1초를 넘지 않는다. 기록을 남기고 창에 알린다
            P.load_t = P.load_t or now
            if not P.load_long and now - P.load_t > 6.0 then
                P.load_long = true
                local w = {}
                for k, v in pairs(P.pending or {}) do w[#w + 1] = tostring(k) .. "=" .. tostring(type(v) == "table" and v.path or v) end
                CH.T(string.format("짝 몸체: 게임이 프리팹 준비를 6초 넘게 기다림 (다시 만들기 단계 %s, 불러오기 단계 %s, 리소스 관리자 불러오는 중 %s) 기다리는 부위: %s",
                    tostring(rp), tostring(lp), (function() local ok, a, b = pcall(CH.rm_loading); return ok and (tostring(a) .. " " .. tostring(b)) or "?" end)(), table.concat(w, " | ")))
                -- 불러오기 담당이 기다리는 프리팹마다 상태 (읽기만)
                pcall(function()
                    local arr = M.loader:get_field("_LoadPrefabs")
                    for i = 0, arr:call("get_Length") - 1 do
                        local pf = arr:call("GetValue(System.Int32)", i)
                        if pf ~= nil then
                            local o = {}
                            for _, gn in ipairs({ "get_Path", "get_Standby", "get_Ready", "get_Valid", "get_Exist" }) do
                                local okg, gv = pcall(function() return pf:call(gn) end)
                                if okg and gv ~= nil then o[#o + 1] = gn:sub(5) .. "=" .. tostring(gv):sub(-90) end
                            end
                            CH.T("짝 몸체:   기다리는 프리팹 " .. i .. " " .. table.concat(o, " "))
                        end
                    end
                end)
            end
        else
            P.load_t, P.load_long = nil, nil
        end
        if rp ~= 0 or lp ~= 0 then
            -- 멈춤 감시 (2026-12-17): 게임의 '다시 만들기' 단계가 0 이 아닌데 불러오기 담당은 쉬고 있는 상태가 5초 넘게 이어지면,
            -- 게임의 다시 만들기가 멈춘 것으로 본다 (예: 프리팹이 없는 파일을 가리켜 준비가 끝나지 않음. 정상일 때 이 상태는 1초를 넘지 않는다).
            -- 멈춘 동안에는 우리가 넣는 요청도 처리되지 않으므로, 부위를 기다리게 두지 않고 지금 몸체에 예전 방식으로 끼운다 (pair_defer 가 봄).
            -- 이 상태는 게임을 다시 시작해야 풀린다 (타이틀을 다녀와도 단계 값이 남는 것을 확인함).
            if rp ~= 0 and lp == 0 then
                P.stall_t = P.stall_t or now
                if not P.stuck and now - P.stall_t > 5.0 then
                    P.stuck = true
                    CH.T(string.format("짝 몸체: 게임의 다시 만들기가 멈춰 있음 (단계 %s 가 5초 넘게 그대로, 불러오기 담당은 쉼) → 기다리지 않고 지금 몸체에 예전 방식으로 끼움. 게임을 다시 시작하면 풀림", tostring(rp)))
                end
            else
                P.stall_t = nil
            end
            return
        end
        P.stall_t = nil
        if P.stuck then P.stuck = nil; CH.T("짝 몸체: 게임의 다시 만들기가 다시 움직임 → 원래 방식으로 돌아감") end
    end
    do
        local okq, rq = pcall(function() return CH.pfb_unb(M.ctrl:get_field("_IsRequestedReloadCreating")) end)
        if okq and rq == true then return end
    end
    local ctx = M.ctx:get_field("<CreateInfo>k__BackingField")
    if ctx == nil then P.unknown_n = (P.unknown_n or 0) + 1; return end
    -- 가공소 미리보기·투기장처럼 게임이 정해진 모습을 쓰는 중이면 손대지 않는다
    if CH.pair_forced(ctx) then P.forced_now = true; return end
    P.forced_now = false
    local _, craw = CH.pfb_ids(ctx)
    local couter = CH.pfb_arr(ctx:get_field("_OuterArmorSeriesID"))
    local cur = CH.pair_sig(craw, couter, nil)
    -- 되돌려 만들기: 다른 방어구로 만들어졌으면 '되돌리는 중'으로, 원래 번호로 돌아왔으면 끝
    if P.nat then
        for K, st in pairs(P.bounce) do
            local c2, n2 = craw[K], P.nat.raw[K]
            -- 거쳐 가는 방어구 (pair_overrides 와 같은 규칙). 그 방어구로 만들어졌으면 '되돌리는 중',
            -- 그 뒤 다른 무엇으로든(원래 방어구든 짝 방어구든) 다시 만들어졌으면 끝.
            -- (2026-12-16: '원래 번호로 돌아왔을 때만 끝'으로 두었더니, 거쳐 간 뒤 짝 방어구로 바로 넘어간 부위가
            --  영영 '되돌리는 중'으로 남아 외형 끼우기(피부·색)가 계속 미뤄졌다.)
            local bi, bs = 1, 1
            if n2 and n2[1] == 1 then bi, bs = 8, 1 end
            local atb = c2 and c2[1] == bi and c2[2] == bs
            if st == "out" and atb then P.bounce[K] = "back"
            elseif st == "back" and c2 and not atb then P.bounce[K] = nil end
        end
    end
    -- 요청해 둔 부위가 다 만들어졌으면, 그 부위가 어느 프리팹으로 만들어졌는지 적어 둔다
    if P.pending then
        for K, pd in pairs(P.pending) do
            local c2 = craw[K]
            if c2 and c2[1] == pd.id and c2[2] == pd.sub then P.inst[K] = pd.path; P.pending[K] = nil end
        end
    end
    -- 먼저 기억해 둔 원래 정보로 가볍게 비교하고, 다를 때만 게임에서 원래 정보를 새로 받아 온다
    local nat = P.nat
    if nat then pcall(CH.pair_pfb_reconcile, craw, nat) end
    if nat and P.nat_obj then
        local ov = CH.pair_overrides(P.nat_obj, nat.raw)
        CH.pair_note_nopair(ov, nat.raw)
        if CH.pair_sig(nat.raw, nat.outer, ov) == cur then P.tries = {}; P.gaveup = nil; return end
    end
    local nobj = M.pm:call("getHunterCreateInfo")
    if nobj == nil then P.unknown_n = (P.unknown_n or 0) + 1; return end
    P.unknown_n = 0
    if CH.pair_forced(nobj) then P.cool = now + 2.0; return end
    P.nat_obj = nobj:add_ref()
    nat = CH.pair_snapshot(nobj)
    local ov, n = CH.pair_overrides(nobj, nat.raw)
    CH.pair_note_nopair(ov, nat.raw)
    local want = CH.pair_sig(nat.raw, nat.outer, ov)
    if want == cur then P.tries = {}; P.gaveup = nil; return end
    -- 목록의 프리팹 경로를 먼저 맞춘다. 여기서 상태를 확인할 수 없는 자리가 나오면 그 부위는 덮어쓸 대상에서 빠지므로 다시 계산한다.
    do
        local nb = 0
        for _ in pairs(P.badslot) do nb = nb + 1 end
        CH.pair_mark_pending(ov, craw)
        local nb2 = 0
        for _ in pairs(P.badslot) do nb2 = nb2 + 1 end
        if nb2 ~= nb then
            ov, n = CH.pair_overrides(nobj, nat.raw)
            want = CH.pair_sig(nat.raw, nat.outer, ov)
            P.pending = nil
            CH.pair_mark_pending(ov, craw)
            if want == cur then return end
        end
    end
    local tr = P.tries[want] or 0
    if tr >= 3 then CH.pair_T("요청을 3번 했는데도 그 모습이 되지 않아 그만둠: " .. want .. " (지금 " .. cur .. ")"); P.cool = now + 2.0; P.gaveup = want; return end
    P.tries[want] = tr + 1
    local okb, cp, msg = pcall(function()
        if n > 0 then return CH.pair_build(nobj, ov) end
        return CH.pfb_copy_with(nobj, nil, nil)
    end)
    if not okb or not cp then
        P.errs = P.errs + 1
        CH.T("짝 몸체: 사본 만들기 실패 — " .. tostring(okb and msg or cp))
        if P.errs >= 3 then P.dead = true; CH.T("짝 몸체: 오류가 거듭되어 이번 실행에서는 이 기능을 끔 (예전 방식으로 동작)") end
        return
    end
    CH.T("짝 몸체: 요청 " .. want .. " (지금 " .. cur .. ", " .. (tr + 1) .. "번째)")
    P.touched = true
    CH.pfb_direct = true
    local okc, e = pcall(function()
        M.ctrl:call("requestStartReload(app.cHunterCreateInfo, ace.Bitset`1<app.HunterDef.CREATE_HUNTER_OPTION>)", cp, nil)
    end)
    CH.pfb_direct = false
    -- 요청한 뒤에는 게임이 다시 만들기를 시작할 때까지만 기다린다. 시작은 startReload 가로채기가 알려 준다 (보통 0.01~0.02초 뒤).
    -- 시작한 뒤로는 위의 '다시 불러오는 단계' 확인이 끝날 때까지 기다려 준다. 정해 둔 시간(1초)은 시작이 끝내 확인되지 않을 때만 쓴다.
    -- (2026-12-16: 요청 직후에 게임의 표시·단계를 읽어서는 시작을 알 수 없었다 — 그 시점에는 전부 '아직'으로 나와 늘 1초를 기다렸다.)
    P.cool = 0
    if okc then
        P.req_n = (P.req_n or 0) + 1
        P.req = { t = now, n = P.req_n }
        if P.flip and P.flip.st == "off" and not P.flip.n1 then P.flip.n1 = P.req.n; P.flip.t = now
        elseif P.flip and P.flip.st == "on" and not P.flip.n2 then P.flip.n2 = P.req.n; P.flip.t = now end
    end
    if not okc then
        P.errs = P.errs + 1
        CH.T("짝 몸체: 요청 실패 — " .. tostring(e))
        if P.errs >= 3 then P.dead = true; CH.T("짝 몸체: 오류가 거듭되어 이번 실행에서는 이 기능을 끔 (예전 방식으로 동작)") end
    end
end
-- 고른 외형이 있는데 짝 방어구로 만들 수 없는 부위(시리즈 없음, 자리 확인 불가, 속옷 상태 등)를 적어 둔다 → 그런 부위는 예전 방식으로 바로 끼운다
CH.pair_note_nopair = function(ov, nraw)
    local P = CH.pair
    local np = {}
    for p, K in pairs(CH.pair_partkey) do
        local it = items_by_id[settings.sel[tostring(p)] or ""]
        local a, g = ((it and it.files and it.files.mesh) or ""):match("/[cm]h0[23]_(%d%d%d)_(%d%d%d)%d%.mesh$")
        local cur = nraw[K]
        if a and cur and not ov[K] and not P.force[K] and not P.bounce[K] and not (cur[1] == tonumber(a) and cur[2] == tonumber(g)) then np[K] = true end
    end
    P.nopair = np
end
-- 이 부위가 곧 짝 방어구의 몸체로 다시 만들어질 것인지. 그렇다면 지금 있는 몸체(입은 방어구 것)에는 외형을 끼우지 않고 기다린다.
-- (끼워 봤자 곧 없어질 몸체이고, 만든 뒤에 메쉬를 바꾸는 일을 한 번 더 하게 될 뿐이다. 게임을 켠 직후와 부위를 다시 만드는 사이가 해당)
CH.pair_defer = function(p, gname)
    local P = CH.pair
    local K = CH.pair_partkey[p]
    if not K or not P.live or not P.active or P.dead or P.forced_now or P.gaveup or P.stuck or not CH.pair_on() then return false end
    if P.force[K] or P.bounce[K] or (P.pending and P.pending[K]) then return true end
    local it = items_by_id[settings.sel[tostring(p)] or ""]
    local a, g = ((it and it.files and it.files.mesh) or ""):match("/[cm]h0[23]_(%d%d%d)_(%d%d%d)%d%.mesh$")
    if not a then return false end
    if tostring(gname):sub(5, 12) == "_" .. a .. "_" .. g then return false end   -- 이미 짝 방어구의 몸체
    -- 아직 판단 전이면 기다리고(게임에서 정보를 계속 못 받으면 기다리지 않는다), 만들 수 없는 부위면 바로 끼운다
    if P.nopair == nil then return (P.unknown_n or 0) < 20 end
    if P.nopair[K] then return false end
    return true
end
-- 목록의 프리팹 경로를 맞추고, 이번 요청으로 새로 만들어질 부위(지금 번호와 다른 부위)에 '어느 프리팹으로 만들어지는지'를 적어 둔다
CH.pair_mark_pending = function(ov, craw, nraw)
    local P = CH.pair
    local okp, per = pcall(CH.pair_slots_sync)
    if not okp then CH.T("짝 몸체: 프리팹 경로 맞추기 오류 — " .. tostring(per)); per = {} end
    P.pending = P.pending or {}
    nraw = nraw or (P.nat and P.nat.raw) or {}
    for p, K in pairs(CH.pair_partkey) do
        local v = ov[K]
        local c2 = craw and craw[K]
        local tgt = v or nraw[K]
        if tgt and not (c2 and c2[1] == tgt[1] and c2[2] == tgt[2]) then
            local path = false
            if v and not v.bounce then
                path = per[K] or false
            elseif not v then
                -- 원래 방어구로 만들어지는 부위: 고른 외형의 짝이 바로 그 방어구면 목록에 끼워 둔 사본으로 만들어진다
                local pth, a, g = nil, nil, nil
                if P.active then pth, a, g = CH.pair_item_pfb(p) end
                if pth and per[K] == pth and a == tgt[1] and g == tgt[2] then path = pth end
            end
            P.pending[K] = { id = tgt[1], sub = tgt[2], path = path }
        end
    end
end
-- 게임이 스스로 다시 불러오기를 요청할 때(장비 변경, 모델 표시 등): 넘어온 원래 정보를 기억하고, 고른 외형의 짝으로 바꾼 사본을 대신 넘긴다.
-- (이렇게 하지 않으면 원래 방어구로 한 번 만들어진 뒤 우리가 다시 요청해서 두 번 깜빡인다)
CH.pair_on_game_request = function(args, ci, raw)
    local P = CH.pair
    if not (CH.pair_on() or P.touched) or P.dead then return nil end
    if CH.pair_forced(ci) then return nil end
    P.nat_obj = ci:add_ref()
    CH.pair_snapshot(ci)
    if settings.pair_hook == false then return nil end
    local ov, n = CH.pair_overrides(ci, raw)
    if n == 0 then
        pcall(function()
            local M = CH.pfb_master()
            local _, craw = CH.pfb_ids(M.ctx:get_field("<CreateInfo>k__BackingField"))
            CH.pair_mark_pending(ov, craw, raw)
        end)
        return nil
    end
    local cp, msg = CH.pair_build(ci, ov)
    if not cp then CH.T("짝 몸체: 게임 요청에 끼워 넣기 실패 — " .. tostring(msg)); return nil end
    pcall(function()
        local M = CH.pfb_master()
        local _, craw = CH.pfb_ids(M.ctx:get_field("<CreateInfo>k__BackingField"))
        CH.pair_mark_pending(ov, craw, raw)
    end)
    args[3] = sdk.to_ptr(cp)
    P.touched = true
    return "짝 몸체로 바꿔 넘김: " .. tostring(msg)
end

install_sc_hook = function()
    local td = sdk.find_type_definition("app.mcHunterArmorControlBase")
    local m = td and td:get_method("applySColorCore(via.render.Mesh, via.Color, via.Color, System.Int32)")
    if not m then return end
    sdk.hook(m, function(args)
        CH.sc_calls = (CH.sc_calls or 0) + 1
        if CH.sc_calls <= 30 or CH.sc_calls % 100 == 0 then CH.T("가로채기 호출: 게임의 색 칠하기 (" .. CH.sc_calls .. "번째)") end
        pcall(function()
            local mesh = sdk.to_managed_object(args[3])
            -- via.Color 는 참조(주소)로 넘어오므로 값을 읽어 온다
            local function rd(arg)
                local addr = sdk.to_int64(arg)
                local out = string.format("ptr=%X", addr)
                pcall(function()
                    local vt = sdk.to_valuetype(addr, "via.Color")
                    local okf, v = pcall(function() return vt:get_field("rgba") end)
                    if okf and v then out = string.format("%08X", v & 0xFFFFFFFF)
                    else out = string.format("%08X", vt:read_dword(0) & 0xFFFFFFFF) end
                end)
                return out
            end
            local c1, c2 = rd(args[4]), rd(args[5])
            -- 헌터 본인의 제어 객체일 때만 기억 (장비 화면 미리보기 인형 등은 같은 부위 이름을 쓰므로 이름으로는 구분 불가)
            -- 판별: 제어 객체의 얼굴 오브젝트(_FaceParts)의 부모가 마스터 플레이어인지 (FBS 와 같은 방식)
            if not armor_ctrl and last_status.player_key then
                pcall(function()
                    local c = sdk.to_managed_object(args[2])
                    local face = c:get_field("_FaceParts")
                    local parent = face:get_Transform():get_Parent():get_GameObject()
                    if key_of(parent) == last_status.player_key then armor_ctrl = c end
                end)
            end
            if not applying_sc and mesh then
                local okg, go = pcall(function() return mesh:call("get_GameObject") end)
                if okg and go then
                    local k = key_of(go)
                    local n1, n2 = tonumber(c1, 16), tonumber(c2, 16)
                    if n1 and n2 then game_sc[k] = { n1, n2 } end
                    CH.gp_t = CH.gp_t or {}
                    CH.gp_t[k] = os.clock()   -- 게임이 이 부위를 마지막으로 칠한 시각 (재질 기본색을 깨끗하게 읽었는지 판단용)
                    local o = originals[k]
                    if o and o.applied then tl(go, "게임이 색을 칠함 (1번 " .. tostring(c1) .. " / 2번 " .. tostring(c2) .. ") → 다시 칠할 예정") end
                    if o and o.applied then sc_dirty[k] = true end   -- 게임이 씌운 부위를 다시 칠함 → 우리 색으로 다시
                end
            end
        end)
    end)
end

---------------------------------------------------------------- 프레임
local last_t = 0
local boot_t = 0
-- 추적 기록: 2초마다 '살아 있음' 한 줄. 무한 로딩 중에도 계속 쌓여야 정상(스크립트는 돌고 있다는 뜻).
-- settings.trace_probe = true 면 게임의 저장/불러오기 관리자 상태도 같이 적는다 (게임 쪽 진행 상황을 보기 위함. 기본은 끔)
function CH.heartbeat()
    -- 언어 '자동': 평소에는 메뉴·창이 열릴 때만 읽음(CH.lang_seen). 여기서는 예외만 — 읽은 값이 기본값(0)이고
    -- 헌터가 아직 들어오기 전이며 메뉴나 창이 열려 있는 동안에만 2초마다 다시 읽음
    -- (2026-12-20 사용자 결정) 헌터가 필드에 들어온 뒤 읽은 게임 표시 언어를 '이 사람의 실제 언어'로 저장(settings.lang_last_game).
    -- 저장된 값이 0(일본어)이면 게임을 켤 때 0 이 읽혀도 실제 값으로 보고 2초 확인을 하지 않는다 (일본어 사용자는 첫 실행 한 번만 확인).
    if CH.lang.pending then pcall(CH.lang_apply)
    elseif (settings.lang or "auto") == "auto" and CH.lang.game_n == 0 and settings.lang_last_game ~= 0
        and not (last_status and last_status.player) and CH.lang_open_now() then
        pcall(CH.lang_apply)
    end
    if last_status and last_status.player and not CH.lang.saved_run then
        CH.lang.saved_run = true
        local _, n = CH.game_lang()
        if n ~= nil and settings.lang_last_game ~= n then
            CH.T("언어: 필드에서 읽은 게임 표시 언어 " .. tostring(n) .. " 를 저장 (이전 " .. tostring(settings.lang_last_game) .. ")")
            settings.lang_last_game = n
            pcall(save_settings)
        end
        if (settings.lang or "auto") == "auto" then pcall(CH.lang_apply) end
    end
    if (CH.comp_fail or 0) ~= (CH.comp_fail_seen or 0) then
        local t = {}
        for k, v in pairs(CH.comp_fail_by or {}) do t[#t + 1] = k .. "=" .. v end
        CH.T("구성 요소 찾기 실패 누계 " .. tostring(CH.comp_fail) .. " (2초 전보다 +" .. tostring((CH.comp_fail or 0) - (CH.comp_fail_seen or 0)) .. "): " .. table.concat(t, ", "))
        CH.comp_fail_seen = CH.comp_fail
    end
    if CH.sc_save and os.clock() - CH.sc_save >= 2 then CH.sc_save = nil; pcall(save_settings) end
    local nres = 0
    for _ in pairs(res_cache) do nres = nres + 1 end
    local line = string.format("살아 있음 | %s | 리소스 %d | 가로채기 %s | 주기 %d", tostring(CH.pstate), nres, tostring(hooks_installed), perf.ticks or 0)
    if settings.trace_probe == true then
        pcall(function()
            local sdm = sdk.get_managed_singleton("app.SaveDataManager")
            if not sdm then line = line .. " | 저장 관리자 없음" return end
            local function tn(o) if o == nil then return "없음" end local ok, n = pcall(function() return o:get_type_definition():get_full_name() end) return ok and n or "?" end
            line = line .. string.format(" | 슬롯 %s 불러오기표시 %s 저장표시 %s 지금흐름 %s 다음흐름 %s",
                tostring(sdm:get_field("CurrentUserDataIndex")), tostring(sdm:get_field("<IsShowLoading>k__BackingField")),
                tostring(sdm:get_field("<IsShowSaving>k__BackingField")), tn(sdm:get_field("_CurFlow")), tn(sdm:get_field("_NextFlow")))
        end)
    end
    CH.T(line)
end
-- 조사용(읽기만 함): 게임의 리소스 관리자가 지금 무언가 불러오는 중인지. 고정 대기 시간을 '다 불러왔는지 확인'으로 바꿀 수 있는지 보려는 것
function CH.rm_loading()
    local rm = sdk.get_native_singleton("via.ResourceManager")
    if not rm then return nil end
    local td = sdk.find_type_definition("via.ResourceManager")
    local v = sdk.call_native_func(rm, td, "get_Loading")
    local path = nil
    pcall(function() path = tostring(sdk.call_native_func(rm, td, "get_LoadingPath")) end)
    return v == true, path
end
-- 조사용(읽기만 함): 게임의 방어구 제어 객체가 들고 있는 부위별 '지금 색'·'기본 색'과, 부위 재질의 실제 색 값이 바뀔 때마다 기록한다.
-- (방어구 채색 화면에서 미리보기 색이 취소 뒤에도 남는 문제를 보기 위함)
function CH.sc_watch()
    local parts = last_parts
    if not parts or not paused_by_menu then return end
    CH.scw = CH.scw or {}
    local names = { [0] = "머리", [1] = "몸통", [2] = "팔", [3] = "허리", [4] = "다리" }
    for idx = 0, 4 do
        local a, b = game_current_sc(idx)
        local da, db = game_default_sc(idx)
        local line = string.format("지금 %s/%s 기본 %s/%s", a and string.format("%08X", a) or "?", b and string.format("%08X", b) or "?",
            da and string.format("%08X", da) or "?", db and string.format("%08X", db) or "?")
        if CH.scw["c" .. idx] ~= line then CH.scw["c" .. idx] = line; CH.T("색 감시 [게임 값] " .. names[idx] .. ": " .. line) end
    end
    -- 조사용(읽기만 함): 게임이 부위별로 들고 있는 '방어구를 입혀 보이는 중인지' 표시와, 지금 부위 오브젝트의 이름.
    -- (장비 외형 설정의 '모델 표시'를 끄면 게임이 그 부위를 무엇으로 바꾸는지 보기 위함)
    pcall(function()
        local ctrl = find_armor_ctrl()
        local t = {}
        if ctrl then
            local arr = ctrl:get_field("_EquipArmor")
            local n = arr and arr:call("get_Length") or 0
            for i = 0, n - 1 do
                local v = arr:call("GetValue(System.Int32)", i)
                if type(v) == "userdata" then
                    local got = nil
                    for _, fn in ipairs({ "m_value", "mValue" }) do
                        local okv, mv = pcall(function() return v:get_field(fn) end)
                        if okv and mv ~= nil and got == nil then got = mv end
                    end
                    v = (got ~= nil) and got or "?"
                end
                t[#t + 1] = tostring(v)
            end
            t[#t + 1] = "투구끔=" .. tostring(ctrl:get_field("_IsHelmOff")) .. " 장갑끔=" .. tostring(ctrl:get_field("_IsGloveOff")) .. " 보이는부위수=" .. tostring(ctrl:get_field("_ShowPartsNum"))
        end
        local nm = {}
        for p = 1, 6 do nm[#nm + 1] = (parts[p] and parts[p].name) or "-" end
        local line = "입힘 표시 [" .. table.concat(t, ",") .. "] | 부위 오브젝트 " .. table.concat(nm, " ")
        if CH.scw.eq ~= line then CH.scw.eq = line; CH.T("표시 감시: " .. line) end
    end)
    for p = 1, 5 do
        local e = parts[p]
        local mesh = e and e.go and comp(e.go, "via.render.Mesh")
        if mesh then
            local okm, mats = pcall(read_sc_mats, mesh)
            if okm and mats then
                local t = {}
                for nm, row in pairs(mats) do
                    t[#t + 1] = string.format("%s R=%s G=%s", nm:sub(-16), row.R and string.format("%.2f,%.2f,%.2f", row.R[1], row.R[2], row.R[3]) or "-",
                        row.G and string.format("%.2f,%.2f,%.2f", row.G[1], row.G[2], row.G[3]) or "-")
                end
                table.sort(t)
                local line = table.concat(t, " | ")
                if CH.scw["m" .. p] ~= line then CH.scw["m" .. p] = line; CH.T("색 감시 [재질 값] " .. tostring(PART_NAMES[p]) .. ": " .. line) end
            end
        end
    end
end
re.on_frame(function()
    pcall(frame_hide_materials)
    local t = os.clock()
    if CH.rm_until and t < CH.rm_until then
        local okr, ld, path = pcall(CH.rm_loading)
        local key = okr and tostring(ld) or ("오류: " .. tostring(ld))
        CH.rm_frames = (CH.rm_frames or 0) + 1
        if okr and ld == false then CH.rm_idle = (CH.rm_idle or 0) + 1 else CH.rm_idle = (okr and ld == true) and 0 or nil end
        if key ~= CH.rm_last then
            CH.T("리소스 관리자: 불러오는 중 = " .. key .. (path and path ~= "" and path ~= "nil" and (" | " .. path:sub(-70)) or "") .. " (프레임 " .. CH.rm_frames .. ")")
            CH.rm_last = key
        end
    elseif CH.rm_until then
        CH.T("리소스 관리자: 기록 끝 (마지막 상태 " .. tostring(CH.rm_last) .. ", 프레임 " .. tostring(CH.rm_frames) .. ")")
        CH.rm_until, CH.rm_last, CH.rm_frames = nil, nil, nil
        CH.rm_idle = 9999   -- 기록 구간이 끝났다 = 그동안 한가했다
    end
    if t - last_t >= (last_status.stage and 0.1 or TICK) then   -- 타이틀·선택 화면에서는 게임이 덮어쓴 것을 빨리 되돌리도록 더 자주 확인
        last_t = t
        if (CH.hb_t or 0) + 2 <= t then CH.hb_t = t; pcall(CH.heartbeat) end
        if CH.dev_frame then pcall(CH.dev_frame, t) end   -- 개발용 (배포본에는 없음)
        pcall(CH.sc_watch)
        -- 시작 구간 기록 (개발용): 캐릭터가 뜨기 전에도 스크립트가 무엇을 하고 있는지 남긴다
        if (boot_t or 0) + 2 <= t then boot_t = t; pcall(function()
            local nres, paths = 0, {}
            for p, _ in pairs(res_cache) do nres = nres + 1; if nres <= 40 then paths[#paths + 1] = p end end
            json.dump_file("wardrobe/boot.json", { clock = os.clock(), ticks = perf.ticks, player = last_status.player, startup_wait = last_status.startup_wait,
                enabled = settings.enabled, res_count = nres, res = paths, res_fail = res_fail, err = last_status.err, autotest = CH.at_active and CH.at_active() or nil, hooks = hooks_installed })
        end) end
        local ok, err = pcall(tick)
        if not ok then last_status.err = tostring(err) end
        local dt = (os.clock() - t) * 1000
        perf.ticks = perf.ticks + 1
        if perf.ticks <= 200 then perf.tick_max = math.max(perf.tick_max, dt) end   -- 리셋 직후 구간의 가장 긴 주기
        perf.tick_last = dt
    end
end)

re.on_script_reset(function()
    CH.T("스크립트 리셋: 되돌리기 시작")
    pcall(function() if CH.pair_slots_restore then CH.pair_slots_restore() end end)
    pcall(HA.restore)
    pcall(HA.avp_clear)
    if CH.dev_reset then pcall(CH.dev_reset) end
    restore_all()
    for _, m in pairs(hair_hidden) do pcall(function() m:set_Enabled(true) end) end
    hair_hidden = {}
    for _, fr in pairs(hair_parts_forced) do
        for _, gi in ipairs(fr.pr) do pcall(function() fr.mesh:call("setPartsEnable", gi, true) end) end
        for _, gi in ipairs(fr.eq) do pcall(function() fr.mesh:call("setPartsEnable", gi, false) end) end
    end
    hair_parts_forced = {}
    release_all_resources()
end)

---------------------------------------------------------------- UI
local search = {}
-- 고르는 순간 미리 로딩을 걸어 둔다
local function preload(it)
    if not it then return end
    for k, v in pairs(it.files or {}) do pcall(get_holder, v, k) end
    if it.material_fallback then pcall(get_holder, it.material_fallback, "mdf2") end
end
-- 꼭 필요한 애드온 켜기 (2026-12-17): 고른 외형이 '지금 켜진 애드온 조합'으로는 설치했을 때처럼 만들 수 없으면
-- (동기화가 그 조합의 프리팹을 쓸 수 없다고 적어 둠 = 모드가 애드온 중 하나를 꼭 깔게 만든 경우. 예: 물리 HEAVY/LIGHT 중 하나),
-- 쓸 수 있는 조합이 되도록 아직 고르지 않은 묶음의 애드온을 켠다: 새로 켜는 수가 가장 적은 조합, 같으면 목록의 앞쪽 것.
-- 부위에 외형을 고르는 모든 길(직접 고르기·세트 적용)이 select_item 을 거치므로 똑같이 적용된다.
-- 켜도 해결되지 않으면(그 애드온이 딸린 부위에 아직 다른 모드의 외형이 있는 경우 등) 아무것도 바꾸지 않는다.
-- 돌려주는 값: 켠 애드온 이름들 (없으면 nil)
function CH.need_addons(it)
    if not (it and type(it.direct) == "table" and CH.missing) then return nil end
    CH.act_cache = nil
    local okp, pth, _, set = pcall(CH.direct_pick, it)
    if not (okp and pth and CH.missing[pth] and set and type(set.deps) == "table" and type(set.vars) == "table") then return nil end
    local act = CH.active_ids()
    -- 묶음마다 고를 수 있는 것: 이미 켜진 것이 있으면 그것만, 없으면 '켜지 않음'과 후보 전부
    local opts = {}
    for i, dep in ipairs(set.deps) do
        local on = nil
        for _, pv in ipairs(dep) do if act[pv[1]] then on = pv end end
        if on then opts[i] = { { tag = on[2] } } else
            local list = { { tag = "-" } }
            for _, pv in ipairs(dep) do list[#list + 1] = { tag = pv[2], id = pv[1] } end
            opts[i] = list
        end
    end
    local best, best_n, tried = nil, nil, 0
    local pick = {}
    local function walk(i)
        if tried > 256 then return end
        if i > #opts then
            tried = tried + 1
            local keys, n = {}, 0
            for k = 1, #opts do keys[k] = pick[k].tag; if pick[k].id then n = n + 1 end end
            local v = set.vars[table.concat(keys, ".")]
            if v and not CH.missing[v] and n > 0 and (best_n == nil or n < best_n) then
                best_n = n
                best = {}
                for k = 1, #opts do best[k] = pick[k] end
            end
            return
        end
        for _, o in ipairs(opts[i]) do pick[i] = o; walk(i + 1) end
    end
    walk(1)
    if not best then return nil end
    local before = {}
    for k, v in pairs(settings.addons) do before[k] = v end
    local names = {}
    for _, o in ipairs(best) do
        local ad = o.id and items_by_id[o.id]
        if ad and ad.opt then set_addon(ad.opt, true); names[#names + 1] = tostring(ad.name) end
    end
    CH.act_cache = nil
    local ok2, p2 = pcall(CH.direct_pick, it)
    if #names == 0 or not ok2 or not p2 or CH.missing[p2] then
        -- 켜도 이 외형의 조합이 바뀌지 않음 (애드온이 딸린 부위의 외형이 아직 이 모드 것이 아님): 되돌린다
        settings.addons = before
        CH.act_cache = nil
        return nil
    end
    CH.ui.auto_on = CH.ui.auto_on or {}
    CH.ui.auto_on[it.id] = names
    if CH.T then CH.T("꼭 필요한 애드온을 켬: " .. table.concat(names, ", ") .. " ← " .. tostring(it.name) .. " (이 외형은 애드온 없이는 설치했을 때처럼 만들 수 없음)") end
    return names
end
local function select_item(part, it)
    settings.sel[tostring(part)] = it and it.id or nil
    CH.act_cache = nil
    if it then
        local okn, en = pcall(CH.need_addons, it)
        if not okn and CH.T then CH.T("꼭 필요한 애드온 확인 중 오류: " .. tostring(en)) end
    end
    preload(it)
    save_settings()
end
-- 미리보기 그림: REFramework 에는 그림을 그리는 기능이 없어 Direct2D 플러그인(reframework-d2d)이 있을 때만 그린다. 없으면 글자 설명만.
--  · 그림은 모드가 들고 온 미리보기를 동기화가 reframework/wardrobe_files/previews 에 꺼내 둔 것 (항목의 preview)
--  · 플러그인은 reframework/images 폴더를 기준으로 읽으므로 "../wardrobe_files/…" 로 가리킨다
--  · 마우스를 잠깐 올려 두었을 때만 불러오고, 최근 것 몇 장만 기억한다 (그림 한 장이 수백 KB~수 MB)
CH.pv = { cache = {}, order = {}, max = 12, hold = 0.25, budget = 36000000 }   -- budget: 기억해 둘 그림의 화소 수 합 (약 144MB)
-- 그림은 REFramework 창(메뉴)보다 아래층에 그려져서, 창과 겹치면 창에 가려진다 (플러그인이 그리는 층을 바꿀 방법은 없다).
-- 그래서 옷장 창과 펼쳐진 목록들이 차지한 자리를 매 프레임 적어 두고, 그림은 그 바깥의 가장 넓은 빈자리에 놓는다.
function CH.pv_rect()
    local pv = CH.pv
    if not pv.on or not pv.rects then return end
    pcall(function()
        local p, sz = imgui.get_window_pos(), imgui.get_window_size()
        if p and sz and sz.x > 0 and sz.y > 0 then pv.rects[#pv.rects + 1] = { p.x, p.y, p.x + sz.x, p.y + sz.y } end
    end)
end
function CH.pv_hover(it)
    local pv = CH.pv
    if not pv.on or not it or settings.preview == false then return end
    -- 그림 한 장(외형 항목) 또는 여러 장(세트: it.list = { { preview =, label = }, … }, it.key = 묶음 이름)
    local list, key = it.list, it.key
    if not list then
        if type(it.preview) ~= "string" then return end
        if not it.pv1 then it.pv1 = { { preview = it.preview } } end
        list, key = it.pv1, it.preview
    end
    if #list == 0 then return end
    CH.pv_rect()
    local now = os.clock()
    if pv.want ~= key or now - (pv.t or 0) > 0.15 then pv.since = now end
    pv.want, pv.list, pv.t = key, list, now
    pcall(function() local m = imgui.get_mouse(); pv.x, pv.y = m.x, m.y end)
end
-- 그림 한 장을 불러 기억한다. 큰 그림이 많으면 메모리를 많이 쓰므로, 기억해 둔 그림의 화소 수 합이 한도를 넘으면 지금 안 쓰는 오래된 것부터 버린다.
function CH.pv_get(path, keep)
    local pv = CH.pv
    local e = pv.cache[path]
    if e ~= nil then return e, false end
    e = {}
    local rel = path:gsub("^reframework/", "../")
    local okl, img = pcall(function() return d2d.Image.new(rel) end)
    if okl and img ~= nil then
        e.img = img
        pcall(function() local w, h = img:size(); e.w, e.h = w, h end)
    else
        e.err = tostring(img)
    end
    pv.cache[path] = e
    pv.order[#pv.order + 1] = path
    local total = 0
    for _, pth in ipairs(pv.order) do local c = pv.cache[pth]; total = total + ((c and c.w and c.h) and c.w * c.h or 0) end
    local i = 1
    while i <= #pv.order and (total > pv.budget or #pv.order > pv.max) do
        local pth = pv.order[i]
        if keep[pth] then i = i + 1 else
            local c = pv.cache[pth]
            total = total - ((c and c.w and c.h) and c.w * c.h or 0)
            pv.cache[pth] = nil
            table.remove(pv.order, i)
        end
    end
    pv.n = (pv.n or 0) + 1
    if pv.n <= 12 or e.err then CH.T("미리보기 그림 " .. (e.img and ("불러옴 " .. tostring(e.w) .. "x" .. tostring(e.h)) or ("못 불러옴: " .. tostring(e.err))) .. " — " .. rel:sub(-60)) end
    return e, true
end
function CH.pv_draw()
    local pv = CH.pv
    local now = os.clock()
    if not pv.want or not pv.list or now - (pv.t or 0) > 0.15 or now - (pv.since or 0) < pv.hold then return end
    -- 그림 불러오기: 한 번에 한 장씩만 (여러 장을 한꺼번에 읽어 화면이 멈칫하지 않게). 다 모일 때까지는 그리지 않는다.
    local keep = {}
    for _, it in ipairs(pv.list) do keep[it.preview] = true end
    local imgs, pending = {}, false
    for _, it in ipairs(pv.list) do
        local e = pv.cache[it.preview]
        if e == nil then
            if pending then break end
            e = CH.pv_get(it.preview, keep)
            pending = true
        end
        if e and e.img and e.w and e.h and e.w > 0 and e.h > 0 then imgs[#imgs + 1] = { e = e, label = it.label } end
    end
    for _, it in ipairs(pv.list) do if pv.cache[it.preview] == nil then return end end
    local n = #imgs
    if n == 0 then return end
    local sw, sh = 1920, 1080
    pcall(function() local a, b = d2d.surface_size(); if a and b then sw, sh = a, b end end)
    local box = math.floor(math.min(sw, sh) * math.max(0.15, math.min(0.8, (tonumber(settings.preview_size) or 42) / 100)))   -- 그림 한 장의 크기 한도 (화면 짧은 쪽의 %. 설정 탭에서 바꿈)
    local mx, my = pv.x or sw / 2, pv.y or sh / 2
    local gap = 12
    local cap = (n > 1 and pv.font) and 32 or 0              -- 여러 장일 때 그림 위에 부위 이름 띠
    -- 주어진 넓이(aw x ah)에 n 장을 한 줄에 c 장씩 놓는다. 같은 줄의 그림은 높이를 맞추고 너비는 그림 비율대로 (크기가 제각각이면 어수선해 보인다).
    -- 점수 = 보이는 넓이의 합. 그림 한 장은 높이 box, 너비 box 의 1.25배를 넘지 않는다.
    local function plan(aw, ah)
        local best = nil
        for c = 1, n do
            local nrows = math.ceil(n / c)
            local availh = (ah - gap * (nrows - 1)) / nrows - cap
            if availh > 40 then
                local rows, score, W, Ht, ok = {}, 0, 0, 0, true
                for r = 1, nrows do
                    local items, ratio, hmax = {}, 0, box
                    for i = (r - 1) * c + 1, math.min(n, r * c) do
                        local im = imgs[i]
                        items[#items + 1] = im
                        ratio = ratio + im.e.w / im.e.h
                        hmax = math.min(hmax, box * 1.25 * im.e.h / im.e.w)
                    end
                    local hrow = math.floor(math.min(availh, hmax, (aw - gap * (#items - 1)) / ratio))
                    if hrow < 40 then ok = false break end
                    local roww = gap * (#items - 1)
                    for _, im in ipairs(items) do
                        local w = math.floor(im.e.w * hrow / im.e.h)
                        roww = roww + w
                        score = score + w * hrow
                    end
                    rows[#rows + 1] = { items = items, H = hrow, W = roww }
                    W = math.max(W, roww)
                    Ht = Ht + hrow + cap
                end
                if ok then
                    Ht = Ht + gap * (nrows - 1)
                    if not best or score > best.score * 1.02 then best = { score = score, c = c, rows = rows, W = W, H = Ht } end
                end
            end
        end
        return best
    end
    -- 옷장 창·펼쳐진 목록·설명 풍선이 차지한 자리 전체(한 덩어리로 본다)의 바깥에서 가장 크게 보이는 곳을 고른다
    local U = nil
    for _, r in ipairs(pv.rects_last or {}) do
        if not U then U = { r[1], r[2], r[3], r[4] }
        else U[1], U[2], U[3], U[4] = math.min(U[1], r[1]), math.min(U[2], r[2]), math.max(U[3], r[3]), math.max(U[4], r[4]) end
    end
    local P, x, y = nil, nil, nil
    if U then
        U[3], U[4] = math.max(U[3], math.min(sw, mx + 460)), math.max(U[4], math.min(sh, my + 130))   -- 설명 풍선(마우스 오른쪽 아래, 크기는 어림)
        -- 그림 둘레에 바탕(8픽셀)이 붙으므로 그만큼 안쪽으로 잡는다
        local areas = {
            { "L", 16, 16, U[1] - 20, sh - 16 }, { "R", U[3] + 20, 16, sw - 16, sh - 16 },
            { "T", 16, 16, sw - 16, U[2] - 20 }, { "B", 16, U[4] + 20, sw - 16, sh - 16 },
        }
        local ba = nil
        for _, a in ipairs(areas) do
            local pl = (a[4] - a[2] > 40 and a[5] - a[3] > 40) and plan(a[4] - a[2], a[5] - a[3]) or nil
            if pl and (not P or pl.score > P.score * 1.05) then P, ba = pl, a end   -- 비슷하면 앞의 것(왼쪽 → 오른쪽 → 위 → 아래)
        end
        if P then
            local a = ba
            if a[1] == "L" then x, y = a[4] - P.W, my - P.H / 2
            elseif a[1] == "R" then x, y = a[2], my - P.H / 2
            elseif a[1] == "T" then x, y = mx - P.W / 2, a[5] - P.H
            else x, y = mx - P.W / 2, a[3] end
            x = math.max(a[2], math.min(x, a[4] - P.W))
            y = math.max(a[3], math.min(y, a[5] - P.H))
            local sidekey = a[1] .. n
            if pv.side ~= sidekey then pv.side = sidekey; CH.T(string.format("미리보기 그림 자리: %s (창 덩어리 %d,%d~%d,%d / 화면 %dx%d / 그림 %d장 %d열 묶음 %dx%d)", a[1], U[1], U[2], U[3], U[4], sw, sh, n, P.c, P.W, P.H)) end
        end
    end
    if not P then
        -- 창 자리를 알 수 없을 때: 예전처럼 마우스 왼쪽
        P = plan(math.max(120, mx - 32), sh - 16) or plan(sw - 16, sh - 16)
        if not P then return end
        x, y = mx - P.W - 24, my - P.H / 2
        if x < 8 then x = mx + 24 end
        if x + P.W > sw - 8 then x = sw - 8 - P.W end
        if y < 8 then y = 8 end
        if y + P.H > sh - 8 then y = sh - 8 - P.H end
    end
    x, y = math.floor(x), math.floor(y)
    -- 불투명한 바탕 + 테두리 (반투명이면 게임 화면과 섞여 보기 어렵다)
    d2d.fill_rect(x - 8, y - 8, P.W + 16, P.H + 16, 0xFF0F1012)
    pcall(d2d.outline_rect, x - 8, y - 8, P.W + 16, P.H + 16, 1, 0xFF50545C)
    local cy = y
    for _, row in ipairs(P.rows) do
        local cx = x
        for _, im in ipairs(row.items) do
            local w = math.floor(im.e.w * row.H / im.e.h)
            if cap > 0 then
                -- 그림 위의 이름 띠 (어느 부위의 그림인지)
                d2d.fill_rect(cx, cy, w, cap - 4, 0xFF2B2D31)
                if im.label then pcall(function() d2d.text(pv.font, CH.Lw(im.label), cx + 8, cy + 2, 0xFFFFFFFF) end) end
            end
            d2d.image(im.e.img, cx, cy + cap, w, row.H)
            cx = cx + w + gap
        end
        cy = cy + cap + row.H + gap
    end
end
if d2d and d2d.register then
    local okr, er = pcall(function()
        d2d.register(function()
            CH.pv.init = true
            -- 부위 이름을 적을 글꼴 (없거나 만들지 못하면 이름 없이 그림만)
            local okf, f = pcall(function() return d2d.Font.new("Malgun Gothic", 20, true) end)
            if not (okf and f) then okf, f = pcall(function() return d2d.Font.new("Malgun Gothic", 20) end) end
            if okf and f then CH.pv.font = f else CH.T("미리보기 그림: 글꼴을 만들지 못함 (이름 없이 그림만) — " .. tostring(f)) end
        end, function()
            local okd, ed = pcall(CH.pv_draw)
            if not okd and CH.pv.err ~= tostring(ed) then CH.pv.err = tostring(ed); CH.T("미리보기 그림 오류: " .. CH.pv.err) end
        end)
    end)
    CH.pv.on = okr
    if not okr then CH.T("미리보기 그림: Direct2D 등록 실패 — " .. tostring(er)) end
end
local function item_tooltip(it)
    CH.pv_hover(it)
    local lines = {
        it.name,
        "경로: " .. table.concat(it.menu or {}, " › "),
        "출처: " .. (it.source or "") .. "  (" .. (it.origin == "vortex" and "Vortex" or "직접 설치")
            .. (it.version and (" · v" .. it.version) or "") .. (it.modid and (" · 넥서스 " .. it.modid) or "") .. ")",
        "파일: " .. table.concat((function() local t = {} for k in pairs(it.files) do t[#t + 1] = k end if it.tex then t[#t + 1] = "tex" end return t end)(), ", "),
    }
    if it.updated then lines[#lines + 1] = "업데이트 반영: " .. it.updated end
    if it.material_fallback then lines[#lines + 1] = "재질: 원래 슬롯 재질 사용" end
    if it.fallback_shadowed then lines[#lines + 1] = "주의: 그 원본 재질 자리에 다른 모드의 재질 파일이 설치되어 있어 모습이 다를 수 있음" end
    if it.preview and not CH.pv.on then lines[#lines + 1] = "미리보기 그림을 보려면 REFramework D2D HDR Support 플러그인이 필요합니다 (도움말 참고)" end
    CH.tip(table.concat(lines, "\n"))
end

local function draw_tree(node, part)
    for _, seg in ipairs(node.order) do
        if imgui.begin_menu(seg .. "##" .. part .. seg, true) then
            CH.pv_rect()
            draw_tree(node.children[seg], part)
            imgui.end_menu()
        end
    end
    for _, it in ipairs(node.items) do
        local selected = settings.sel[tostring(part)] == it.id
        if imgui.menu_item(it.name .. "##" .. it.id, "", selected, true) then select_item(part, it) end
        if imgui.is_item_hovered() then item_tooltip(it) end
    end
end

local function draw_flat(node, part, q, prefix)
    for _, seg in ipairs(node.order) do
        draw_flat(node.children[seg], part, q, (prefix and (prefix .. " › ") or "") .. seg)
    end
    for _, it in ipairs(node.items) do
        local label = (prefix and (prefix .. " › ") or "") .. it.name
        if label:lower():find(q, 1, true) then
            if imgui.menu_item(label .. "##f" .. it.id, "", settings.sel[tostring(part)] == it.id, true) then
                select_item(part, it)
                imgui.close_current_popup()
            end
            if imgui.is_item_hovered() then item_tooltip(it) end
        end
    end
end

-- ============================================================================================
-- 화면 구성 (2026-12-17 정리): 위쪽 탭(외형·피부·프리셋·설정·도움말·디버깅) + 외형 탭은 왼쪽 부위 목록 / 오른쪽 그 부위의 설정.
-- REFramework 판에 따라 없는 화면 기능(버튼 색·너비 지정, 칸 나누기)이 있을 수 있어, 처음 실패하면 그 기능만 끄고 기본 모양으로 그린다.
CH.ui = { tab = "look", part = 3 }
-- 마우스 풍선 (2026-12-18 사용자 요청: 테두리 안쪽 여백). 풍선도 작은 창이라, 만들기 직전에 '창 안쪽 여백'을 바꿔 두고 바로 되돌린다.
-- (모양 값 바꾸기를 쓸 수 없는 판이면 그냥 띄운다. 다른 스크립트와 같이 쓰는 imgui 표는 건드리지 않고, 이 스크립트의 풍선만 이 함수로 띄운다.)
function CH.tip(text)
    local pushed = false
    if CH.ui.no_stylevar ~= true and imgui.push_style_var then pushed = pcall(imgui.push_style_var, 2, Vector2f.new(12, 9)) end
    local ok, e = pcall(imgui.set_tooltip, text)
    if pushed then pcall(imgui.pop_style_var, 1) end
    if not ok then error(e, 0) end
end
-- 쓰지 않는 파일 풍선 (2026-12-19, 시안 UnusedA): 요약 줄 + 안내 + 왜 남았는지별 머리글 아래 자리 줄(오른쪽 개수·크기) + 흐린 파일 이름.
-- begin_tooltip 이 없으면 글자만 이어 쓴 풍선.
CH.UNUSED_HEAD = { { "gone", "지우거나 끈 모드의 파일" }, { "live", "설치된 모드의 남은 파일" }, { "", "그 밖" } }
function CH.unused_kind(st)
    if st == "gone" or st == "지금 없는 모드" then return "gone" end
    if st == "live" or st == "지금 있는 모드" then return "live" end
    return ""
end
function CH.unused_tip(un)
    local DIMC, ACC = 0xFFB0A7A3, 0xFFFFD9A6
    local total = tostring(un.n or 0) .. "개" .. (((tonumber(un.bytes) or 0) > 0) and (" · " .. CH.run_size(un.bytes)) or "")
    local function amount(g) return tostring(g.n or 0) .. "개" .. (((tonumber(g.bytes) or 0) > 0) and (" · " .. CH.run_size(g.bytes)) or "") end
    local secs, shown = {}, 0
    for _, h in ipairs(CH.UNUSED_HEAD) do
        local rows = {}
        for _, g in ipairs(un.groups) do
            if type(g) == "table" and CH.unused_kind(g.state) == h[1] then rows[#rows + 1] = g; shown = shown + (tonumber(g.n) or 0) end
        end
        if #rows > 0 then secs[#secs + 1] = { head = h[2], rows = rows } end
    end
    local rest = (tonumber(un.n) or 0) - shown
    local can = CH.ui.no_begin_tip ~= true and imgui.begin_tooltip ~= nil
    if not can then
        local L = { "쓰지 않는 파일 " .. total, "지난 동기화 때 셈 · '정리'를 누르면 치웁니다", "" }
        for _, sc in ipairs(secs) do
            L[#L + 1] = sc.head
            for _, g in ipairs(sc.rows) do
                L[#L + 1] = "  " .. tostring(g.place or "?") .. "  —  " .. amount(g)
                for _, nm in ipairs(type(g.names) == "table" and g.names or {}) do L[#L + 1] = "      " .. tostring(nm) end
                local more = (tonumber(g.n) or 0) - (type(g.names) == "table" and #g.names or 0)
                if more > 0 then L[#L + 1] = "      외 " .. more .. "개" end
            end
        end
        if rest > 0 then L[#L + 1] = "그 밖의 자리에 " .. rest .. "개" end
        CH.tip(table.concat(L, "\n"))
        return
    end
    -- 오른쪽 맞춤 폭: 자리 이름 + 간격 + 개수·크기 중 가장 긴 줄
    local IND1, IND2, GAP = 10, 22, 24
    local W = 360
    for _, sc in ipairs(secs) do
        for _, g in ipairs(sc.rows) do
            W = math.max(W, IND1 + CH.ui_tw(tostring(g.place or "?")) + GAP + CH.ui_tw(amount(g)))
        end
    end
    local pushed = false
    if CH.ui.no_stylevar ~= true and imgui.push_style_var then pushed = pcall(imgui.push_style_var, 2, Vector2f.new(12, 9)) end
    local okb = pcall(imgui.begin_tooltip)
    if pushed then pcall(imgui.pop_style_var, 1) end
    if not okb then CH.ui.no_begin_tip = true; return end
    local ok, e = pcall(function()
        imgui.text_colored("쓰지 않는 파일 " .. total, 0xFFFFFFFF)
        imgui.text_colored("지난 동기화 때 셈 · '정리'를 누르면 치웁니다", DIMC)
        pcall(imgui.separator)
        for _, sc in ipairs(secs) do
            pcall(imgui.spacing)
            imgui.text_colored(sc.head, ACC)
            for _, g in ipairs(sc.rows) do
                local q = imgui.get_cursor_pos()
                imgui.set_cursor_pos(Vector2f.new(q.x + IND1, q.y))
                imgui.text_colored(tostring(g.place or "?"), 0xFFE8E8EA)
                local am = amount(g)
                imgui.set_cursor_pos(Vector2f.new(q.x + W - CH.ui_tw(am), q.y))
                imgui.text_colored(am, 0xFFE8E8EA)
                local names = type(g.names) == "table" and g.names or {}
                for _, nm in ipairs(names) do
                    local q2 = imgui.get_cursor_pos()
                    imgui.set_cursor_pos(Vector2f.new(q2.x + IND2, q2.y))
                    imgui.text_colored(tostring(nm), DIMC)
                end
                local more = (tonumber(g.n) or 0) - #names
                if more > 0 then
                    local q3 = imgui.get_cursor_pos()
                    imgui.set_cursor_pos(Vector2f.new(q3.x + IND2, q3.y))
                    imgui.text_colored("외 " .. more .. "개", DIMC)
                end
            end
        end
        if rest > 0 then pcall(imgui.spacing); imgui.text_colored("그 밖의 자리에 " .. rest .. "개", DIMC) end
    end)
    pcall(imgui.end_tooltip)
    if not ok then error(e, 0) end
end
-- 펼침 칸 모양의 고르기 칸 (시안 PickBtnA): [외형] [이름 ……… ▾]. 칸 전체가 버튼. right = 오른쪽에 남길 너비(옆 버튼 자리).
-- 돌려주는 값: 눌렀는지, 칸 높이. 그릴 수 없는 환경이면 오류를 내어 부른 쪽이 예전 버튼으로 그린다.
function CH.ui_pick_field(id, text, dim, right)
    text = CH.Lw(text)
    local U = CH.ui
    local DIMC = 0xFFB0A7A3
    local ws, q = imgui.get_window_size(), imgui.get_cursor_pos()
    local th = imgui.calc_text_size("가").y
    local h = math.floor(th + 14)
    -- 이름표 (칸 높이의 가운데)
    imgui.set_cursor_pos(Vector2f.new(q.x, q.y + (h - th) / 2))
    imgui.text_colored("외형", DIMC)
    imgui.same_line()
    local q2 = imgui.get_cursor_pos()
    local fx = q2.x + 4
    U.pick_fx = fx   -- (2026-12-20) 아래 '색' 줄이 이 칸과 같은 왼쪽 선에서 시작하도록 (CH.ct_row)
    imgui.set_cursor_pos(Vector2f.new(fx, q.y))
    local w = math.floor(ws.x - fx - q.x - (right or 0))
    if w < 80 then error("칸이 너무 좁음") end
    U.pick_y, U.pick_x2 = q.y, fx + w   -- (2026-12-20) 오른쪽 '원래 외형으로' 버튼을 이 칸과 같은 줄 가운데에 두기 위해
    local x, y = CH.ui_spos()
    -- 칸 바탕은 버튼으로 (누르기·마우스 올림을 ImGui 가 처리), 모서리 4
    local pc, pv = 0, false
    if U.no_color ~= true then
        for _, cc in ipairs({ { 21, 0xFF241F1D }, { 22, 0xFF302B28 }, { 23, 0xFF3A3431 } }) do if pcall(imgui.push_style_color, cc[1], cc[2]) then pc = pc + 1 end end
    end
    if U.no_stylevar ~= true and imgui.push_style_var then pv = pcall(imgui.push_style_var, 12, 4.0) end
    local clicked = imgui.button("##" .. id, Vector2f.new(w, h))
    if pv then pcall(imgui.pop_style_var, 1) end
    if pc > 0 then pcall(imgui.pop_style_color, pc) end
    local hov = imgui.is_item_hovered()
    -- 테두리 · 이름 · ▾
    local dl = imgui.get_window_draw_list()
    dl:add_rect(Vector2f.new(x, y), Vector2f.new(x + w, y + h), hov and 0xFF8A857F or 0xFF6D635F, 4, 0, 1)
    local txt, k = CH.ui_fit_begin(text, w - 12 - 34)
    local tth = th
    pcall(function() tth = imgui.calc_text_size(txt).y end)
    dl:add_text(Vector2f.new(x + 12, y + (h - tth) / 2), dim and DIMC or 0xFFFFFFFF, txt)
    CH.ui_font_pop(k)
    local cx, cy = x + w - 18, y + h / 2
    dl:add_line(Vector2f.new(cx - 5, cy - 2.5), Vector2f.new(cx, cy + 2.5), 0xFFD1CBC9, 2)
    dl:add_line(Vector2f.new(cx, cy + 2.5), Vector2f.new(cx + 5, cy - 2.5), 0xFFD1CBC9, 2)
    return clicked, h
end
function CH.ui_button(label, w, on, h, hover)
    -- on: true = 고른 것 강조(기본 강조색), 숫자 = 그 색으로. hover: 마우스를 올렸을 때의 색(숫자). h: 높이.
    local U = CH.ui
    local pushed = 0
    if on and not U.no_color then
        local col = type(on) == "number" and on or 0xFF9E5F2F
        if pcall(imgui.push_style_color, 21, col) then
            pushed = 1
            if pcall(imgui.push_style_color, 22, type(hover) == "number" and hover or 0xFFB8743C) then pushed = 2 end
        else
            U.no_color = true
            CH.T("화면: 버튼 색 바꾸기를 쓸 수 없음 → 글자 표시로 대신함")
        end
    end
    local clicked = false
    if (w or h) and U.btn_size ~= false then
        local okb, r = pcall(imgui.button, label, Vector2f.new(w or 0, h or 0))
        if okb then clicked = r else
            U.btn_size = false
            CH.T("화면: 버튼 크기 지정을 쓸 수 없음 → 기본 크기 (" .. tostring(r) .. ")")
            clicked = imgui.button(label)
        end
    else
        clicked = imgui.button(label)
    end
    if pushed > 0 then pcall(imgui.pop_style_color, pushed) end
    return clicked == true
end
-- 글자 크기 (설정 탭의 '화면'): settings.ui_font = 크기(픽셀). 없으면 REFramework 설정 그대로.
-- 새 판의 REFramework 는 크기만 바꾸는 기능이 있고, 없으면 그 크기의 글꼴을 따로 불러 쓴다. 돌려주는 값은 ui_font_pop 에 넘긴다.
function CH.ui_font_push(want)
    local U = CH.ui
    local size = tonumber(want) or tonumber(settings.ui_font)
    if not size or size < 8 then return 0 end
    size = math.floor(size + 0.5)
    if U.font_way ~= 2 and imgui.push_font_size and imgui.pop_font_size then
        if pcall(imgui.push_font_size, size) then U.font_way = 1; return 1 end
    end
    if imgui.load_font and imgui.push_font and imgui.pop_font then
        U.fonts = U.fonts or {}
        local f = U.fonts[size]
        if f == nil then
            local okl, lf = pcall(imgui.load_font, nil, size)
            f = { font = okl and lf or nil, t = os.clock() }
            U.fonts[size] = f
            CH.T("화면: 글자 크기 " .. size .. " 글꼴 " .. (f.font and "불러옴" or ("못 불러옴 — " .. tostring(lf))))
        end
        -- 방금 불러온 글꼴은 다음 프레임부터 쓴다
        if f.font and os.clock() - f.t > 0.2 and pcall(imgui.push_font, f.font) then U.font_way = 2; return 2 end
    end
    return 0
end
function CH.ui_font_pop(k)
    if k == 1 then pcall(imgui.pop_font_size) elseif k == 2 then pcall(imgui.pop_font) end
end
-- 긴 글자를 주어진 너비에 맞게 여러 줄로 나눈다 (버튼은 스스로 줄을 바꾸지 않으므로 줄바꿈을 직접 넣는다).
-- 띄어쓰기에서 나누고, 한 낱말이 너비보다 길면 글자 단위로 나눈다. 너비는 화면 도구로 재고, 잴 수 없으면 글자 수로 어림한다.
function CH.ui_wrap(text, maxw)
    text = CH.Lw(text)   -- 고른 언어로 바꾼 뒤에 줄을 나눈다
    local U = CH.ui
    local fs = tonumber(settings.ui_font) or 14
    local key = text .. "|" .. math.floor(maxw) .. "|" .. fs
    U.wrap = U.wrap or {}
    if U.wrap[key] then return U.wrap[key] end
    local function width(t)
        if U.no_calc ~= true then
            local okc, sz = pcall(imgui.calc_text_size, t)
            if okc and sz and sz.x then return sz.x end
            U.no_calc = true
        end
        local w = 0
        for _, c in utf8.codes(t) do w = w + ((c < 0x2E80) and fs * 0.56 or fs) end
        return w
    end
    local lines, line = {}, ""
    local function push_word(word)
        local try = (line == "") and word or (line .. " " .. word)
        if width(try) <= maxw then line = try return end
        if line ~= "" then lines[#lines + 1] = line; line = "" end
        if width(word) <= maxw then line = word return end
        -- 낱말 하나가 너비보다 길다: 글자 단위로
        local part = ""
        for _, c in utf8.codes(word) do
            local ch = utf8.char(c)
            if part ~= "" and width(part .. ch) > maxw then lines[#lines + 1] = part; part = ch else part = part .. ch end
        end
        line = part
    end
    local okw = pcall(function() for word in tostring(text):gmatch("%S+") do push_word(word) end end)
    if line ~= "" then lines[#lines + 1] = line end
    local out = (okw and #lines > 0) and table.concat(lines, "\n") or tostring(text)
    local n = 0
    for _ in pairs(U.wrap) do n = n + 1 end
    if n > 200 then U.wrap = {} end
    U.wrap[key] = out
    return out
end
function CH.ui_sec(title)
    pcall(imgui.spacing)
    imgui.text_colored(title, 0xFFFFD9A6)
    imgui.separator()
    return true
end
function CH.ui_tabs(defs)
    local U = CH.ui
    local seen = false
    for _, d in ipairs(defs) do if d[1] == U.tab then seen = true end end
    if not seen then U.tab = defs[1][1] end
    -- 창 너비를 탭 수로 똑같이 나눠 가로를 꽉 채운다 (자리를 직접 잡는다: 줄 시작 x, 창 너비, 탭 사이 4).
    -- 너비·자리를 읽을 수 없으면 예전처럼 글자 길이만큼의 버튼을 나란히 놓는다.
    local x0, y0, bw, bh
    local gap = 4
    if U.no_cursor ~= true and U.btn_size ~= false and U.tab_fill ~= false then
        local okp = pcall(function()
            local cp, ws = imgui.get_cursor_pos(), imgui.get_window_size()
            local total = ws.x - cp.x * 2
            if total > 60 * #defs then
                x0, y0 = cp.x, cp.y
                bw = math.floor((total - gap * (#defs - 1)) / #defs)
                local fs = tonumber(settings.ui_font) or 14
                bh = math.floor(fs * 1.15 + 18)
                if U.no_calc ~= true then
                    local sz = imgui.calc_text_size("외형")
                    if sz and sz.y and sz.y > 0 then bh = math.floor(sz.y + 16) end
                end
            end
        end)
        if not okp then x0 = nil; U.tab_fill = false; CH.T("화면: 탭을 가로로 채울 수 없음 → 글자 길이만큼의 버튼") end
    end
    -- 탭 이름이 칸보다 길면(다른 언어 등) 가장 긴 이름에 맞춰 탭 글자를 전부 같은 크기로 줄인다. 그래도 넘치면 자른다.
    local tabk = 0
    if x0 then
        local need = 0
        for _, d in ipairs(defs) do need = math.max(need, CH.ui_tw(d[2])) end
        if need > bw - 12 then tabk = CH.ui_shrink_push(CH.ui_fit_scale(need, bw - 12)) end
    end
    for i, d in ipairs(defs) do
        if i > 1 then imgui.same_line() end
        local on = U.tab == d[1]
        if x0 then
            if not pcall(imgui.set_cursor_pos, Vector2f.new(x0 + (i - 1) * (bw + gap), y0)) then U.tab_fill = false end
            local name = CH.ui_cut(d[2], bw - 12)
            local label = (on and U.no_color) and ("[ " .. name .. " ]") or name
            if CH.ui_button(label .. "##tab" .. d[1], bw, on, bh) then U.tab = d[1] end
        else
            local label = (on and U.no_color) and ("[ " .. d[2] .. " ]") or ("  " .. d[2] .. "  ")
            if CH.ui_button(label .. "##tab" .. d[1], nil, on) then U.tab = d[1] end
        end
    end
    CH.ui_font_pop(tabk)
    -- 탭 아래 여백: 탭과 구분선 사이, 구분선과 내용 사이를 띄운다
    for _ = 1, 2 do pcall(imgui.spacing) end
    imgui.separator()
    for _ = 1, 3 do pcall(imgui.spacing) end
end
-- 창 안의 칸 하나 (w, h: 0 = 남은 자리 전부). 칸을 만들 수 없으면 그냥 이어서 그린다. 돌려주는 값: 칸을 만들었는지
function CH.ui_child(name, w, h, fn, border, roomy, wflags)
    -- roomy: 시안처럼 넉넉하게 — 칸 안쪽 여백 12·10, 줄 사이 9, 버튼·입력 칸 안쪽 여백 10·4 (모양 값 번호: 2 = 창 안쪽 여백, 11 = 칸 안쪽 여백, 14 = 줄 사이)
    local U = CH.ui
    local began = false
    local idp = pcall(imgui.push_id, name)
    local can_style = roomy and U.no_stylevar ~= true and imgui.push_style_var ~= nil and imgui.pop_style_var ~= nil
    if roomy and U.no_stylevar == nil and not can_style then U.no_stylevar = true; CH.T("화면: 모양 값 바꾸기(push_style_var)가 없음 → 기본 여백 그대로") end
    if can_style and U.stylevar_said == nil then U.stylevar_said = true; CH.T("화면: 칸을 넉넉한 모양으로 그림 (안쪽 여백·줄 사이·칸 여백을 바꿈)") end
    local padded = false
    if can_style and U.child_mode ~= 0 then
        padded = pcall(imgui.push_style_var, 2, Vector2f.new(12, 10))
        if not padded then U.no_stylevar = true; can_style = false; CH.T("화면: 모양 값 바꾸기를 쓸 수 없음 → 기본 여백 그대로") end
    end
    if U.child_mode ~= 0 then
        -- 이 REFramework 의 칸 만들기는 (이름, 크기, 테두리, 표시) 순서다.
        -- (2026-12-17: 이름 없이 (크기, 테두리, 표시)로 부르면 오류 없이 받아들이지만 크기를 못 읽어 칸이 창 전체로 잡혔다)
        began = pcall(imgui.begin_child_window, name, Vector2f.new(w, h), border ~= false, wflags or 0)
        if not began then
            U.child_mode = 0
            CH.T("화면: 칸 나누기를 쓸 수 없음 → 위아래로 이어서 그림")
        end
    end
    if padded then pcall(imgui.pop_style_var, 1) end   -- 칸의 안쪽 여백은 칸을 만들 때 정해지므로 바로 되돌린다
    local pushed, was_roomy = 0, U.roomy
    -- roomy = "pad": 칸 안쪽 여백만 준다 (줄 사이·버튼 여백은 그대로. 외형 탭: 안의 배치는 이미 맞춰 둔 것이라 가장자리만 띄움)
    if can_style and roomy ~= "pad" then
        if pcall(imgui.push_style_var, 14, Vector2f.new(8, 9)) then pushed = 1 end
        if pushed == 1 and pcall(imgui.push_style_var, 11, Vector2f.new(10, 4)) then pushed = 2 end
    end
    U.roomy = (pushed == 2) and true or nil
    local okf, ef = pcall(fn)
    U.roomy = was_roomy
    if pushed > 0 then pcall(imgui.pop_style_var, pushed) end
    if began then pcall(imgui.end_child_window) end
    if idp then pcall(imgui.pop_id) end
    if not okf then
        if U.err ~= tostring(ef) then U.err = tostring(ef); CH.T("화면: 그리는 중 오류 (" .. name .. ") " .. tostring(ef)) end
        imgui.text_colored("화면 오류: " .. tostring(ef), 0xFF0000FF)
    end
    return began
end
-- ===== 나머지 탭(피부·프리셋·설정·도움말·디버깅)의 칸 배치에 쓰는 도구 (2026-12-17, 시안 그대로 옮김) =====
-- 줄 높이, 글자 크기
function CH.ui_lh()
    local U = CH.ui
    local fs = tonumber(settings.ui_font) or 14
    if U.no_calc ~= true then
        local okc, sz = pcall(imgui.calc_text_size, "가")
        if okc and sz and sz.y and sz.y > 0 then return sz.y + 2, fs end
        U.no_calc = true
    end
    return fs + 4, fs
end
-- 글자의 가로 길이 (잴 수 없으면 글자 수로 어림)
function CH.ui_tw(text)
    local U = CH.ui
    if U.no_calc ~= true then
        local okc, sz = pcall(imgui.calc_text_size, text)
        if okc and sz and sz.x then return sz.x end
        U.no_calc = true
    end
    local fs = tonumber(settings.ui_font) or 14
    local w = 0
    for _, c in utf8.codes(text) do w = w + ((c < 0x2E80) and fs * 0.56 or fs) end
    return w
end
-- ===== 글자 줄이기 (2026-12-18): 너비가 정해진 자리에 글자가 넘치면 글자 크기를 줄여서 그린다 =====
-- (언어가 바뀌어 글자가 길어져도 칸 안에 들어가게. 줄이는 한도는 원래 크기의 75%, 그래도 넘치면 뒤를 ' ..' 로 자른다.)
-- 글자 크기를 그 자리에서 바로 바꾸는 기능(push_font_size)이 있는 판에서만 줄인다. 없는 판에서는 자르기만 한다.
function CH.ui_fit_scale(need, avail)
    if not (need and avail) or avail <= 0 or need <= avail then return 1 end
    return math.max(0.75, avail / need * 0.98)
end
-- 지금 글자 크기의 scale 배로 그리기 시작. 돌려주는 값은 CH.ui_font_pop 에 넘긴다 (0 = 바꾸지 않음).
function CH.ui_shrink_push(scale)
    local U = CH.ui
    if not scale or scale >= 0.999 or U.font_way == 2 or U.no_shrink == true then return 0 end
    if not (imgui.push_font_size and imgui.pop_font_size) then U.no_shrink = true; return 0 end
    local cur = nil
    if U.no_calc ~= true then
        local okc, sz = pcall(imgui.calc_text_size, "가")
        if okc and sz and sz.y and sz.y > 0 then cur = sz.y end
    end
    if not cur then return 0 end
    if pcall(imgui.push_font_size, math.max(8, math.floor(cur * scale))) then return 1 end
    U.no_shrink = true
    return 0
end
-- 글자를 maxw 안에 들어가게 뒤에서 자른다 (지금 글자 크기로 잼)
function CH.ui_cut(text, maxw)
    text = CH.Lw(tostring(text))
    if CH.ui_tw(text) <= maxw then return text end
    local U = CH.ui
    local lh = CH.ui_lh()
    local key = text .. "|" .. math.floor(maxw) .. "|" .. tostring(lh)
    U.cutc = U.cutc or {}
    if U.cutc[key] then return U.cutc[key] end
    local out = ""
    local okw = pcall(function()
        for _, c in utf8.codes(text) do
            local ch = utf8.char(c)
            if CH.ui_tw(out .. ch .. " ..") > maxw then break end
            out = out .. ch
        end
    end)
    local res = okw and (out .. " ..") or text
    local n = 0
    for _ in pairs(U.cutc) do n = n + 1 end
    if n > 300 then U.cutc = {} end
    U.cutc[key] = res
    return res
end
-- 정해진 너비(avail) 안에 글자를 그릴 준비: 넘치면 글자 크기를 줄이고, 그래도 넘치면 자른다.
-- 돌려주는 값: 그릴 글자, 되돌릴 때 넘길 값 k (그린 뒤 CH.ui_font_pop(k)), 줄였는지
function CH.ui_fit_begin(text, avail)
    text = CH.Lw(tostring(text))
    local need = CH.ui_tw(text)
    if need <= avail then return text, 0, false end
    local k = CH.ui_shrink_push(CH.ui_fit_scale(need, avail))
    return CH.ui_cut(text, avail), k, k ~= 0
end
-- 여러 글자 중 가장 긴 것의 가로 길이. 표의 이름표 칸 너비는 특정 낱말이 아니라 실제로 들어갈 이름표 전부를 재서 정한다
-- (언어가 바뀌어 이름이 길어져도 칸이 따라 넓어지게).
function CH.ui_maxw(list)
    local m = 0
    for _, t in ipairs(list) do local w = CH.ui_tw(tostring(t)); if w > m then m = w end end
    return m
end
function CH.ui_partw()   -- 부위 이름(머리·몸통·팔·허리·다리) 중 가장 긴 것
    local l = {}
    for _, p in ipairs(PART_ORDER) do l[#l + 1] = PART_NAMES[p] end
    return CH.ui_maxw(l)
end
-- 지금 칸(또는 창)에서 글을 쓸 수 있는 너비
function CH.ui_w()
    -- 칸을 그리기 시작할 때 부른다: 그때의 커서 x 가 칸의 안쪽 여백이므로, 칸 너비에서 양쪽 여백을 뺀 것이 쓸 수 있는 너비다.
    local w = 400
    pcall(function() w = imgui.get_window_size().x - 24 end)
    if CH.ui.no_cursor ~= true then
        pcall(function()
            local ws, cp = imgui.get_window_size(), imgui.get_cursor_pos()
            if cp.x >= 0 and cp.x < 60 then w = ws.x - cp.x * 2 end
        end)
    end
    return math.max(160, w)
end
-- 체크 칸에서 글자가 시작하는 자리까지의 너비 (네모 = 글자 높이 + 위아래 여백, 그 뒤 4)
function CH.ui_boxw()
    local lh = CH.ui_lh()
    return math.floor((lh - 2) + (CH.ui.roomy and 4 or 3) * 2 + 4)
end
-- 칸 안의 머리글: 색 글자 (+ 옆에 흐린 설명) + 밑줄
function CH.ui_head(title, note, first)
    if not first then for _ = 1, 3 do pcall(imgui.spacing) end end
    imgui.text_colored(title, 0xFFFFD9A6)
    if note then imgui.same_line(); imgui.text_colored(note, 0xFFB0A7A3) end
    imgui.separator()
    pcall(imgui.spacing)
end
-- 흐린 설명 글 (너비에 맞춰 줄바꿈, indent 만큼 들여 씀)
-- 줄마다 앞에 '· '를 붙인 글과 그 줄 수. 한 줄이 넘어가면 다음 줄은 점 뒤 글자 자리에 맞춰 빈칸으로 들여 쓴다
function CH.ui_bullets(text, w)
    local dot = "· "
    local dw = math.max(1, CH.ui_tw(dot))
    local sw = math.max(1, CH.ui_tw(" "))
    local pad = string.rep(" ", math.max(1, math.floor(dw / sw + 0.5)))
    local out, n = {}, 0
    for para in (tostring(text) .. "\n"):gmatch("(.-)\n") do
        local wr = CH.ui_wrap(para, math.max(80, w - dw))
        local first = true
        for ln in (wr .. "\n"):gmatch("(.-)\n") do
            out[#out + 1] = (first and dot or pad) .. ln
            first = false
            n = n + 1
        end
    end
    return table.concat(out, "\n"), math.max(1, n)
end
-- 피부 탭 · 얼굴 (시안 FaceA·FaceB): 바탕 한 칸 = 원래 피부 + 얼굴 피부 그림을 가진 모드. 아래에 점 붙은 설명
function CH.face_ui(w, lh)
    local DIMC = 0xFFB0A7A3
    CH.ui_big("얼굴")
    local note = "모든 외형에 같은 얼굴 피부 (캐릭터마다)"
    if CH.ui_tw("얼굴") * 1.45 + 14 + CH.ui_tw(note) <= w then imgui.same_line() end
    imgui.text_colored(note, DIMC)
    pcall(imgui.spacing)
    local lib = {}
    local sx = CH.sex or "f"
    for _, f in ipairs(CH.face_lib or {}) do if not f.sex or f.sex == sx then lib[#lib + 1] = f end end
    table.sort(lib, function(a, b)
        local ga, gb = CH.skin_group(a):lower(), CH.skin_group(b):lower()
        if ga ~= gb then return ga < gb end
        return CH.skin_name(a):lower() < CH.skin_name(b):lower()
    end)
    local foot = "얼굴 피부 그림을 가진 모드만 나옵니다.\n화장·얼굴 모양 같은 꾸밈은 게임의 캐릭터 꾸밈 그대로 덧입혀집니다.\n얼굴 텍스처 모양 그림도 바꾸므로, 같은 얼굴 텍스처 모양을 쓰는 다른 헌터와 꾸밈 화면에도 적용됩니다 (모드 매니저로 설치한 것과 같음).\n바꾸면 캐릭터를 한 번 다시 불러옵니다 (잠깐 깜빡일 수 있음).\n줄에 마우스를 올리면 미리보기 그림이 뜹니다."
    local foot_text, foot_lines = CH.ui_bullets(foot, w)
    local colw = math.floor((w - 24) / 4)
    local hcol = 260
    pcall(function()
        local ws, cp = imgui.get_window_size(), imgui.get_cursor_pos()
        hcol = math.max(140, ws.y - cp.y - foot_lines * lh - 34)
    end)
    CH.ui_child("wd_fcc", colw, hcol, function()
        imgui.text_colored("바탕", 0xFFFFD9A6)
        if CH.ui_tw("바탕") + 12 + CH.ui_tw("하나") <= colw then imgui.same_line(); imgui.text_colored("하나", DIMC) end
        imgui.separator()
        pcall(imgui.spacing)
        local cur = settings.face_skin
        if cur and not (CH.face_by_code and CH.face_by_code[cur]) then cur = nil end
        local c0, h0 = CH.ui_row1("fc0", "원래 피부", cur == nil, colw)
        if c0 and settings.face_skin ~= nil then settings.face_skin = nil; save_settings() end
        if cur == nil then CH.ui_note("지금: 게임에 설치된 얼굴 피부", colw, 4, DIMC) end
        if h0 then CH.tip("옷장이 얼굴 피부를 바꾸지 않고, 게임에 설치된 얼굴 피부를 그대로 씁니다.") end
        local last_group = nil
        for i, f in ipairs(lib) do
            local g = CH.skin_group(f)
            if g ~= last_group then
                last_group = g
                -- 몸 피부 칸의 모드 이름 머리글과 같은 모양 (작은 글자 0.85, 한 줄로 자름)
                CH.ui_gap(5)
                local k = CH.ui_shrink_push(0.85)
                imgui.text_colored(CH.ui_cut(g ~= "" and g or "(모드 이름 없음)", math.max(40, colw - 4)), DIMC)
                CH.ui_font_pop(k)
            end
            local c, h = CH.ui_row1("fc" .. i, CH.skin_name(f), cur == f.code, colw)
            if c and settings.face_skin ~= f.code then settings.face_skin = f.code; save_settings() end
            if h then
                if f.preview then pcall(CH.pv_hover, f) end
                CH.tip(CH.skin_name(f) .. "\n" .. g)
            end
        end
        if #lib == 0 then CH.ui_note("얼굴 피부 그림을 가진 모드가 없습니다 (마지막 동기화 기준).", colw) end
        pcall(imgui.spacing)
    end, false)
    CH.ui_bottom(foot_lines * lh)
    imgui.text_colored(foot_text, DIMC)
end
function CH.ui_note(text, w, indent, color)
    local ind = indent or 0
    local t = CH.ui_wrap(text, math.max(100, w - ind))
    if ind > 0 and CH.ui.no_cursor ~= true then
        pcall(function() local cp = imgui.get_cursor_pos(); imgui.set_cursor_pos(Vector2f.new(cp.x + ind, cp.y)) end)
    end
    imgui.text_colored(t, color or 0xFFB0A7A3)
end
-- 한 줄의 왼쪽 이름표: 글자를 쓰고, 같은 줄에서 colw 만큼 떨어진 자리에 다음 것이 오게 한다
function CH.ui_label(text, colw, color, flat)
    -- flat: 뒤에 오는 것이 테두리 없는 글자일 때 (이름표를 3 내려 쓰지 않는다. 내려 쓰는 것은 고르기·입력 칸의 글자 높이에 맞추기 위한 것)
    local U = CH.ui
    local cp = nil
    if U.no_cursor ~= true then
        local okp, pp = pcall(imgui.get_cursor_pos)
        if okp and pp and pp.x then cp = { x = pp.x, y = pp.y } end
    end
    if cp and not flat then pcall(imgui.set_cursor_pos, Vector2f.new(cp.x, cp.y + (U.roomy and 4 or 3))) end
    if color then imgui.text_colored(text, color) else imgui.text(text) end
    -- 다음 것의 자리는 직접 잡는다. 여기서 '같은 줄에 이어 그리기'를 함께 쓰면, 칸이 여러 개인 것(색 칸의 R·G·B)의 첫 칸만 줄 높이가 어긋난다
    -- (2026-12-18: 피부 색의 R 칸만 아래로 내려가 보였다). 자리를 읽을 수 없는 판에서만 '같은 줄'을 쓴다.
    if cp then pcall(imgui.set_cursor_pos, Vector2f.new(cp.x + colw, cp.y)) else imgui.same_line() end
end
-- 체크 칸: 긴 이름은 너비에 맞춰 줄을 바꾸고, 흐린 덧말은 자리가 되면 옆에, 안 되면 아래 줄에 쓴다
function CH.ui_check(label, id, value, w, note, tip)
    local boxw = CH.ui_boxw()
    local t = CH.ui_wrap(label, math.max(100, w - boxw))
    local ch, v = imgui.checkbox(t .. "##" .. id, value == true)
    if tip and imgui.is_item_hovered() then CH.tip(tip) end
    if note and note ~= "" then
        if not t:find("\n", 1, true) and boxw + CH.ui_tw(label) + 12 + CH.ui_tw(note) <= w then
            imgui.same_line()
            imgui.text_colored(note, 0xFFB0A7A3)
        else
            CH.ui_note(note, w, boxw)
        end
    end
    return ch, v
end
-- 여백을 준 버튼 (글자 길이 + 좌우 padx, 줄 높이 + 위아래 pady)
function CH.ui_btn(label, id, padx, pady, color, hover)
    local lh = CH.ui_lh()
    return CH.ui_button(label .. "##" .. id, math.floor(CH.ui_tw(label) + (padx or 12) * 2), color, math.floor(lh + (pady or 5) * 2), hover)
end
-- 큰 제목 (보통 글자의 1.45배)
function CH.ui_big(text)
    local base = tonumber(settings.ui_font) or 14
    local okt, fk = pcall(CH.ui_font_push, math.floor(base * 1.45 + 0.5))
    imgui.text_colored(text, 0xFFFFFFFF)
    if okt then CH.ui_font_pop(fk) end
end
-- 칸의 맨 아래에 붙여 쓰는 흐린 글 (내용이 칸보다 길면 그냥 이어서 쓴다)
-- 세로로 조금 띄운다 (px 만큼. 커서를 옮길 수 없는 환경에서는 그냥 넘어간다)
function CH.ui_gap(px)
    if CH.ui.no_cursor == true then return end
    pcall(function()
        local cp = imgui.get_cursor_pos()
        imgui.set_cursor_pos(Vector2f.new(cp.x, cp.y + px))
    end)
end
function CH.ui_bottom(need)
    local U = CH.ui
    if U.no_cursor == true or U.child_mode == 0 then pcall(imgui.spacing); return end
    pcall(function()
        local ws, cp = imgui.get_window_size(), imgui.get_cursor_pos()
        local y = ws.y - need - (U.roomy and 12 or 8)
        if y > cp.y then imgui.set_cursor_pos(Vector2f.new(cp.x, y)) end
    end)
end
function CH.ui_bottom_note(text, w)
    local t = CH.ui_wrap(text, math.max(100, w))
    local _, nl = t:gsub("\n", "")
    local lh = CH.ui_lh()
    CH.ui_bottom((nl + 1) * lh)
    imgui.text_colored(t, 0xFFB0A7A3)
end
-- 두 줄짜리 목록 줄 (제목 / 흐린 설명, 왼쪽 정렬). 외형 탭의 부위 목록과 같은 모양. 돌려주는 값: 눌렀는지
function CH.ui_row2(id, title, sub, sel, listw, man)
    local U = CH.ui
    local p0 = nil
    if U.no_cursor ~= true then
        local okp, pp = pcall(imgui.get_cursor_pos)
        if okp and pp and pp.x then p0 = { x = pp.x, y = pp.y } else U.no_cursor = true end
    end
    if not p0 then
        return CH.ui_button(((sel and U.no_color) and "› " or "") .. title .. "##" .. id, -1, sel and 0xFFFA9642 or nil)
    end
    local lh = CH.ui_lh()
    -- man = 부위 표: 왼쪽에 마네킹 (2026-12-18 시안 SkinIcon). 줄 키는 마네킹이 들어가게
    local ih = man and math.floor((lh + 4) * CH.MAN_SCALE) or 0
    local rh = math.max(lh * 2 + 14, man and (ih + 12) or 0)
    local s0 = nil
    if man then pcall(function() local x, y = CH.ui_spos(); s0 = { x = x, y = y } end) end
    local clicked = CH.ui_button("##" .. id, -1, sel and 0xFFFA9642 or nil, rh, sel and 0xFFFFAE66 or nil)
    local p1 = nil
    pcall(function() local q = imgui.get_cursor_pos(); p1 = Vector2f.new(q.x, q.y) end)
    local tx = 10
    if man and s0 and CH.ui_man(s0.x + 10, s0.y + math.floor((rh - ih) / 2), ih, man, sel and 0xFF20130B or nil, sel and 0xFFBF6F2F or nil) then tx = 10 + CH.ui_man_w(ih) + 12 end
    local ty = p0.y + math.floor((rh - lh * 2) / 2) - 1
    -- 한 줄: 칸보다 길면 글자를 줄이고, 그래도 길면 뒤를 자른다
    local aw = math.max(80, listw - (U.roomy and 56 or 44) - (tx - 10))
    local function line(t, y, col)
        local txt, k = CH.ui_fit_begin(t, aw)
        imgui.set_cursor_pos(Vector2f.new(p0.x + tx, y))
        local okx, ex = pcall(imgui.text_colored, txt, col)
        CH.ui_font_pop(k)
        if not okx then error(ex, 0) end
    end
    local okt = pcall(function()
        line(title, ty, sel and 0xFF20130B or 0xFFFFFFFF)
        line(sub, ty + lh, sel and 0xFF20130B or 0xFFB0A7A3)
    end)
    if p1 then pcall(imgui.set_cursor_pos, p1) end
    if not okt then U.no_cursor = true end
    return clicked
end
-- 한 줄짜리 목록 줄 (왼쪽 정렬, 고른 줄은 강조). tag = 이름 뒤에 붙는 흐린 덧말. 돌려주는 값: 눌렀는지, 마우스가 올라와 있는지
-- (피부 탭의 세 칸에 씀. 줄을 다 그린 뒤에는 무언가 하나를 더 그려야 한다: 커서 자리를 직접 옮기기 때문)
function CH.ui_row1(id, text, sel, w, tag, chip)
    local U = CH.ui
    local lh = CH.ui_lh()
    local has_tag = tag ~= nil and tag ~= ""
    -- chip (2026-12-20 시안 SkinW2): 첫 줄 오른쪽 끝의 작은 표 (예: '다른 모드'). 그만큼 이름 줄을 좁힌다
    local chip_w = 0
    if chip then chip = CH.Lw(chip); chip_w = math.floor(CH.ui_tw(chip) * 0.85 + 18) end
    -- 이름이 칸보다 길면 줄이거나 자르지 않고 여러 줄로 나눠 적는다 (2026-12-18: 네 칸이 되어 좁아지자 '… + Skinny' 같은 이름의 뒷부분이 잘려 서로 구별되지 않았음. 시안도 줄바꿈)
    local lines = {}
    for ln in (CH.ui_wrap(tostring(text), math.max(40, w - 20 - chip_w)) .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = ln end
    if #lines == 0 then lines[1] = tostring(text) end
    if U.no_cursor == true then
        local c = CH.ui_button(((sel and U.no_color) and "› " or "") .. table.concat(lines, "\n") .. (has_tag and ("\n" .. tag) or "") .. "##" .. id, -1, sel and 0xFFFA9642 or nil)
        return c, imgui.is_item_hovered()
    end
    local p0 = nil
    pcall(function() local q = imgui.get_cursor_pos(); p0 = { x = q.x, y = q.y } end)
    local sx, sy = nil, nil
    if chip then pcall(function() sx, sy = CH.ui_spos() end) end
    -- 줄 높이 = 이름 줄 수 + (덧말이 있으면 한 줄)
    local clicked = CH.ui_button("##" .. id, -1, sel and 0xFFFA9642 or nil, lh * (#lines + (has_tag and 1 or 0)) + 10, sel and 0xFFFFAE66 or nil)
    local hovered = imgui.is_item_hovered()
    if p0 then
        local p1 = nil
        pcall(function() local q = imgui.get_cursor_pos(); p1 = Vector2f.new(q.x, q.y) end)
        pcall(function()
            local function line(t, y, col, scale)
                local k0 = scale and CH.ui_shrink_push(scale) or 0
                local txt, k = CH.ui_fit_begin(t, math.max(40, w - 20))
                imgui.set_cursor_pos(Vector2f.new(p0.x + 10, y))
                pcall(imgui.text_colored, txt, col)
                CH.ui_font_pop(k)
                CH.ui_font_pop(k0)
            end
            for i, ln in ipairs(lines) do line(ln, p0.y + 5 + lh * (i - 1), sel and 0xFF20130B or 0xFFFFFFFF) end
            if has_tag then line(tag, p0.y + 5 + lh * #lines, sel and 0xFF20130B or 0xFFB0A7A3, 0.88) end
            if chip and sx then
                -- 표: 바탕 #6b5a2e, 글 #ffe2a0, 모서리 3 (시안 SkinW2)
                local dl = imgui.get_window_draw_list()
                local x1 = sx + w - 8
                pcall(function() local r = imgui.get_item_rect_size(); if r and r.x and r.x > 0 then x1 = sx + r.x - 8 end end)
                local k = CH.ui_shrink_push(0.85)
                pcall(function()
                    local tw = CH.ui_tw(chip)
                    local th = lh * 0.85
                    local x0 = x1 - tw - 12
                    local y0 = sy + 5 + (lh - th - 4) / 2
                    dl:add_rect_filled(Vector2f.new(x0, y0), Vector2f.new(x1, y0 + th + 4), 0xFF2E5A6B, 3, 0)
                    dl:add_text(Vector2f.new(x0 + 6, y0 + 2), 0xFFA0E2FF, chip)
                end)
                CH.ui_font_pop(k)
            end
        end)
        if p1 then pcall(imgui.set_cursor_pos, p1) end
    end
    return clicked, hovered
end
-- 좌우 두 칸 (창에 남은 높이를 다 씀). leftw 가 없으면 반반.
function CH.ui_split(name, leftw, fnL, fnR)
    local lw = leftw
    if not lw then
        lw = 440
        pcall(function()
            local ws, cp = imgui.get_window_size(), imgui.get_cursor_pos()
            lw = math.floor((ws.x - cp.x * 2 - 8) / 2)
        end)
    end
    local made = CH.ui_child(name .. "L", math.max(180, lw), 0, fnL, true, true)
    if made then imgui.same_line() else imgui.separator() end
    CH.ui_child(name .. "R", 0, 0, fnR, true, true)
end
-- 도움말 주제: { 제목, 목록에 보일 한 줄 설명, 내용 }. 내용의 글자는 문단, { h = } 는 머리글, { dim = } 은 흐린 글.
function CH.help_topics()
    return {
        { "처음 쓰는 법", "동기화 → 외형 고르기", {
            "REFramework 메뉴(기본 Insert 키) › '옷장' › '옷장 창 열기'로 이 창을 엽니다. '외형 켜기'를 끄면 옷장 외형이 모두 꺼집니다.",
            "'관리' 탭에서 '동기화'를 누르면 설치한 외형 모드가 목록에 들어옵니다. 게임을 켠 채로 할 수 있습니다.",
            "'외형' 탭 왼쪽에서 부위를 고르고, 오른쪽 '외형' 칸에서 모음 → 세트 → 외형 순으로 고르면 바로 씌워집니다.",
            "입은 방어구와 상관없이 고른 외형으로 보입니다. '원래 외형으로'는 그 부위만 되돌립니다.",
            { h = "부위 그림" },
            "사람 모양 그림의 밝은 곳이 그 부위입니다. 마우스를 올리면 부위 이름이 뜹니다.",
            { h = "모드 매니저" },
            "외형 모드와 그 애드온·텍스처 모드(예: Ver.R Basic Textures)는 모드 매니저에서 켜 두지 않아도 됩니다. 동기화가 모드 파일에서 직접 가져옵니다.",
            { h = "캐릭터" },
            "외형은 캐릭터마다 저장됩니다. 맨 위의 '외형 복사'·'가져오기'로 다른 캐릭터에 옮깁니다.",
        } },
        { "세트와 프리셋", "한 번에 고르기, 저장해 두기", {
            "'세트 적용'은 세트 하나를 골라 부위별 첫 외형을 한 번에 고릅니다.",
            "왼쪽에서 모음을 고르면 오른쪽에 세트가 나옵니다. 모음이 없는 모드는 '모음 없는 모드'에 있고, 찾기 칸으로 바로 찾을 수도 있습니다.",
            "모드가 꼭 켜게 만든 애드온(예: 물리 HEAVY·LIGHT 중 하나)은 첫 번째 것이 자동으로 켜집니다.",
            "'텍스처' 애드온은 같은 모드에 든 색·무늬 판입니다. 필요한 재질 애드온은 함께 켜지고, 끄면 그 외형의 원래 모습으로 돌아갑니다.",
            "다른 외형용 애드온은 흐리게 '이 외형에는 적용할 수 없음'으로 나옵니다.",
            "'세트에 없는 부위는 원래 외형으로'를 켜면, 세트에 없는 부위는 되돌립니다.",
            { h = "프리셋" },
            "지금 고른 외형·애드온·피부 톤을 이름을 붙여 저장하고 불러옵니다. 모든 캐릭터가 함께 씁니다.",
            "'프리셋' 탭에서 이름을 적고 '현재 구성 저장'을 누릅니다. 저장한 것을 고르면 불러오기·덮어쓰기·지우기를 할 수 있습니다.",
        } },
        { "색", "방어구 채색 1·2", {
            "씌운 외형은 그 모드가 정한 기본색으로 칠합니다.",
            "같은 모양을 여러 방어구가 함께 쓰면, '외형' 탭의 '색' 줄에서 어느 방어구의 색으로 칠할지 고릅니다.",
            "모드가 채색 1·2를 정하지 않았으면, 제작자가 재질에 넣어 둔 색을 그대로 씁니다.",
            "그래서 모드 매니저로 설치했을 때와 색이 다를 수 있습니다 (예: Echidna 머리 애드온, 83.GALA SUIT 의 금색 장식). 같게 하려면 '설정' 탭 '색'의 '제작자가 재질에 넣어 둔 색 그대로 쓰기'를 끕니다.",
            { h = "게임에서 채색을 바꿨을 때" },
            "입은 방어구의 채색을 바꿔 두면, 어떤 외형이든 바꾼 칸만 그 색을 따릅니다. '오리지널 색상'으로 되돌리면 기본색으로 돌아갑니다.",
            { dim = "어두운 색은 고른 것보다 밝게 보일 수 있습니다 (명도 0 만 완전한 검정)." },
        } },
        { "미리보기 그림", "필요한 플러그인, 한계", {
            "외형이나 세트에 마우스를 올려 두면 그 모드의 미리보기 그림이 뜹니다.",
            { h = "필요한 것" },
            "REFramework D2D HDR Support 플러그인 (넥서스 4033). HDR 을 쓰지 않아도 됩니다. 없으면 글자 설명만 나옵니다.",
            { dim = CH.pv.on and "지금: 플러그인 있음" or "지금: 플러그인 없음" },
            { h = "한계" },
            "그림은 REFramework 창들보다 아래층에 그려집니다 (플러그인의 방식). 그래서 옷장 창 옆 빈자리에 놓으며, 다른 창에 가려지면 그 창을 옮겨 주세요.",
        } },
        { "타이틀·캐릭터 선택 화면", "선택 화면에서는 물리 없음", {
            "'설정' 탭에서 켜면 타이틀·캐릭터 선택 화면의 캐릭터에도 외형을 씌웁니다.",
            "캐릭터 선택 화면에서는 물리(치마 흔들림 등)가 적용되지 않습니다. 필드에서는 적용됩니다.",
            { dim = "게임 진입이 끝나지 않으면 이 옵션을 끄고 보고용 묶음을 보내 주세요 (도움말 '문제가 생겼을 때')." },
        } },
        { "피부", "원래 피부·바탕·옵션·애드온", {
            "몸 피부가 엉뚱하게 보이면 '피부' 탭에서 기본 피부를 바꿉니다. 한 외형만 어긋나면 '부위별'에서 그 부위의 피부를 고릅니다.",
            "'외형' 탭의 '이 외형의 피부'에 그 외형에 지금 쓰이는 피부와 그 까닭이 나옵니다.",
            { h = "바탕과 옵션" },
            "몸 피부는 색 그림과 광택·요철 그림 두 장입니다. 두 장을 다 가진 것이 '바탕', 한 장만 가진 것이 '옵션'(색 옵션·광택 옵션)입니다.",
            "옵션은 바탕 위에 겹치는 것이 아니라, 그 모드의 바탕 그림을 통째로 고친 판입니다 (예: Mangie's Mods 의 Tanline).",
            "그래서 다른 모드의 바탕과 섞으면 어긋나 보일 수 있습니다. 막지는 않고 '바탕과 다른 모드' 표시와 노란 상자로 알립니다.",
            "같은 zip, 같은 폴더(하나의 상위 모드), 같은 넥서스 번호인 모드를 같은 모드로 봅니다.",
            { h = "원래 피부" },
            "그 외형을 모드 매니저로 설치했을 때 보였을 피부입니다. 아래에서 먼저 맞는 것 하나를 씁니다.",
            "1. 모드가 정한 피부 — 도구의 규칙, 넥서스 번호 기준 (예: Ver.R 계열 → Ver.R Basic Textures)",
            "2. 같은 모드의 피부 — 같은 zip·폴더·넥서스 번호에 든 바탕 피부가 하나일 때",
            "3. 변환할 때 설치돼 있던 피부",
            "4. 게임에 설치된 피부 — 바꾸지 않음",
            "특정 피부를 원래 피부로 쓰게 하려면, 그 피부 모드를 외형 모드와 같은 폴더로 묶어 설치합니다. 이름은 보지 않습니다.",
            "기본 피부는 3·4로 정해진 외형에만 씌워집니다.",
            { h = "얼굴 피부" },
            "'피부' 탭의 '얼굴'에서 고릅니다. 얼굴 피부 그림을 가진 모드만 나오고, 모든 외형에 같게 씁니다 (캐릭터마다).",
            "화장·얼굴 모양 같은 꾸밈은 게임의 캐릭터 꾸밈 그대로 덧입혀집니다.",
            "그 모드가 얼굴 텍스처 모양 그림도 바꾸면 함께 바꿉니다. 이 그림은 게임 전체가 함께 쓰므로, 같은 얼굴 텍스처 모양을 쓰는 다른 헌터와 꾸밈 화면에도 적용됩니다 (모드 매니저로 설치한 것과 같음).",
            { h = "부위별로 고를 때" },
            "옵션·애드온은 그 부위의 외형에 보이는 자리에만 적용됩니다.",
            "옵션이 고친 자리가 그 부위에 없으면(예: 가슴 쪽 옵션을 팔에서 고름) 달라지지 않고, 여러 부위에 걸치면 같이 골라야 경계가 이어집니다.",
            "'따로 고르지 않음'에서 고르면 지금 쓰이는 피부를 이어받아 그 외형만 따로 고른 것이 됩니다.",
            { h = "애드온" },
            "몸 피부 그림이 아니라 외형이 따로 쓰는 텍스처를 바꿉니다 (예: Custom Addons 의 털·문신·엘프 귀). 어느 바탕과도 함께 쓸 수 있습니다.",
            "그 텍스처를 쓰는 외형에만 적용되고, 끄면 원래 텍스처를 씁니다.",
            "같은 파일을 바꾸는 것끼리는 하나만 고를 수 있어 고르기 버튼으로 나옵니다 (예: '-4- elf ear color').",
            { dim = "외형을 바꾼 직후 잠깐 어긋나 보였다가 돌아오는 것은 정상입니다." },
        } },
        { "동기화와 정리", "모드를 넣고 뺐을 때", {
            "외형 모드를 넣거나 뺐으면 '관리' 탭에서 '동기화'를 누릅니다. 어느 화면에서나 할 수 있고, 진행 중에는 외형·피부·프리셋 탭을 쓸 수 없습니다.",
            "이번 실행에서 입었던 외형의 모드는 다음에 게임을 켤 때 마저 동기화합니다 (게임이 이미 불러온 파일은 끌 때까지 바뀌지 않아서).",
            "게임을 켜지 않고 동기화하려면 '게임 밖에서 관리하기'의 바로 가기를 쓰세요. 바뀐 모드와 문제 있는 모드도 볼 수 있습니다.",
            { dim = "앱 위치: 게임 폴더의 reframework/wardrobe_tool/Wardrobe Manager.bat" },
            "게임이 업데이트되면 다시 동기화할 때까지 외형을 씌우지 않습니다. 창에 안내가 나오면 '동기화'를 누르세요.",
            "다른 모드의 텍스처를 쓰는 외형은 그 모드를 끄거나 지워도 그대로 보입니다. 텍스처 모드를 나중에 넣었다면 다시 동기화하면 됩니다.",
            { h = "정리" },
            "'정리'는 더는 쓰이지 않는 파일(지운 모드의 사본 등)을 치웁니다. 치운 파일은 다음 정리 때 지워집니다.",
            "'옷장이 만든 파일 모두 지우기'는 사본·목록·미리보기 그림을 모두 지웁니다 (설정은 남김). 두 번 눌러야 실행됩니다.",
            { h = "모드 매니저 없이 넣기" },
            "'Mods 폴더 열기'로 연 폴더에 외형 모드 zip(또는 푼 폴더)을 넣고 동기화하면 목록에 들어옵니다.",
            "모드 매니저에서 지운 모드는 다음 동기화 때 목록에서도 빠집니다. 계속 쓰려면 Mods 폴더에 넣어 두세요.",
            { h = "점검" },
            "동기화 뒤 점검이 돌고, 게임이 읽을 수 없는 파일이 있으면 '관리' 탭에 알리고 그 조합은 막습니다.",
            { h = "필요한 것" },
            "동기화·정리는 옷장 본체와 함께 설치하는 'Wardrobe Runtime' 으로 돕니다. 없어도 이미 목록에 있는 외형은 고를 수 있습니다.",
        } },
        { "화면과 언어", "언어, HDR 색 낮추기", {
            "'설정' 탭 '화면'의 '언어'에서 고릅니다. '자동'은 게임 표시 언어를 따르고, 언어 표가 없는 언어면 영어로 보입니다.",
            { dim = "reframework/data/wardrobe/lang 폴더에 언어 표 파일(json)을 넣으면 목록에 추가됩니다." },
            { h = "HDR 색 낮추기" },
            "게임이 HDR 로 출력하면 옷장 창 색이 쨍해 보입니다. '설정' 탭 '화면'의 'HDR 색 낮추기'로 채도·밝기를 낮춥니다.",
            "'자동'은 필드에서 옷장 창을 열 때 게임의 HDR 설정을 읽어 따릅니다.",
        } },
        { "문제가 생겼을 때", "보고용 묶음 보내기", {
            "'문제 해결' 탭의 '보고용 묶음 만들기'로 zip 하나를 만들어 보내 주세요 (Wardrobe Runtime 필요). '묶음 폴더 열기'로 그 폴더를 엽니다.",
            "'동작 기록 남기기'가 켜져 있어야(기본 켜짐) 그때의 기록이 들어갑니다.",
            "들어가는 것: 동작 기록, 마지막 동기화·정리 기록, 파일 검사 결과, 옷장 설정과 고른 외형, 모드 목록과 구조 정보(파일·재질 이름, 경로. 모델과 그림은 제외), 게임·REFramework·옷장 버전. Windows 사용자 이름, 캐릭터 이름, 헌터 ID 는 가립니다.",
            "목록에 안 나오거나 이상하게 보이는 외형 모드가 있으면 모드 이름과 넥서스 링크를 알려 주세요. 넥서스에 없는 모드(유료 후원 모드 포함)면 모드 이름·제작자·받은 곳을 적고 보고용 묶음을 함께 보내 주세요. 모드 파일은 보내지 마세요. 유료 모드는 제작자의 허락 없이 전달하면 안 됩니다.",
            { dim = "'문제 해결' 탭은 '설정' 탭의 '문제 해결 탭 보이기'로 숨길 수 있습니다." },
        } },
    }
end
-- 표의 이름표 칸과 내용 칸 사이에 긋는 얇은 세로 구분선 (2026-12-18).
-- 쓰는 법: 줄들을 그리기 전에 st = CH.ui_vline_begin(선의 x 위치(칸 안에서의 거리)) → 줄마다 CH.ui_vline_row(st) → 다 그린 뒤 CH.ui_vline_end(st).
-- 화면 도구에 선 긋기가 있으면 위에서 아래까지 한 줄로 긋고, 없으면 줄마다 세로 막대 글자(│)를 그 자리에 찍는다.
function CH.ui_spos()   -- 지금 커서의 화면 좌표
    local okc, q = pcall(imgui.get_cursor_screen_pos)
    if okc and q and q.x then return q.x, q.y end
    local wp, cp = imgui.get_window_pos(), imgui.get_cursor_pos()
    return wp.x + cp.x, wp.y + cp.y
end
function CH.ui_vline_begin(dx)
    local st = { dx = dx }
    pcall(function() local x, y = CH.ui_spos(); st.x, st.y0 = x + dx, y end)
    return st
end
function CH.ui_vline_row(st)
    -- 선 긋기를 쓸 수 없는 판: 이 줄의 그 자리에 세로 막대 글자를 찍는다 (커서는 원래 자리로 되돌림)
    if CH.ui.no_drawline ~= true or CH.ui.no_cursor == true then return end
    pcall(function()
        local cp = imgui.get_cursor_pos()
        imgui.set_cursor_pos(Vector2f.new(cp.x + st.dx - 3, cp.y))
        imgui.text_colored("│", 0xFF5A5450)
        imgui.set_cursor_pos(Vector2f.new(cp.x, cp.y))
    end)
end
function CH.ui_vline_end(st)
    local U = CH.ui
    if U.no_drawline == true or not st.x then return end
    local okd, ed = pcall(function()
        local _, y1 = CH.ui_spos()
        y1 = y1 - (U.roomy and 9 or 4)   -- 마지막 줄 아래의 줄 사이 여백은 뺀다
        if y1 <= st.y0 then return end
        imgui.draw_list_path_clear()
        imgui.draw_list_path_line_to(Vector2f.new(st.x, st.y0))
        imgui.draw_list_path_line_to(Vector2f.new(st.x, y1))
        imgui.draw_list_path_stroke(0xFF5A5450, false, 1.0)
    end)
    if not okd then
        U.no_drawline = true
        CH.T("화면: 선 긋기를 쓸 수 없음 → 세로 막대 글자로 대신함 (" .. tostring(ed):sub(1, 120) .. ")")
    elseif U.drawline_said == nil then
        U.drawline_said = true
        CH.T("화면: 표의 세로 구분선을 선 긋기로 그림")
    end
end
-- 글 뒤에 까는 바탕 띠 (2026-12-18): 굵기가 띠 높이만큼인 가로선 하나로 칠한다 (선 긋기는 이 판에서 되는 것을 확인함).
-- 바탕은 글보다 먼저 그려야 하므로, 높이는 그리는 쪽에서 '지난 프레임에 잰 값'을 넘겨준다.
function CH.ui_band(x, y, w, h, color)
    if CH.ui.no_drawline == true or not (x and y and w and h) or h < 3 or w < 3 then return end
    local okb = pcall(function()
        imgui.draw_list_path_clear()
        imgui.draw_list_path_line_to(Vector2f.new(x, y + h / 2))
        imgui.draw_list_path_line_to(Vector2f.new(x + w, y + h / 2))
        imgui.draw_list_path_stroke(color or 0xFF2E2927, false, h)
    end)
    if not okb then CH.ui.no_drawline = true end
end
-- 목록에서 사라진 외형 (2026-12-18): 고른 외형의 id 가 지금 목록에 없으면(모드를 지우고 동기화함 등) 그 부위는 원래 외형으로 보인다.
-- 왜 그런지 알 수 있게 이름을 보여 주려고, 고른 외형의 이름을 settings.sel_names[id] 에 적어 둔다 (목록에 있을 때 창이 적음).
-- 돌려주는 값: 사라진 외형이면 보여 줄 이름, 아니면 nil
function CH.gone_name(part)
    local id = settings.sel[tostring(part)]
    if not id or items_by_id[id] then return nil end
    local nm = type(settings.sel_names) == "table" and settings.sel_names[id] or nil
    return tostring(nm or (tostring(id):match("^[^/]+/([^/]+)") or id))
end
function CH.note_name(it)
    if not (it and it.id and it.name) then return end
    if type(settings.sel_names) ~= "table" then settings.sel_names = {} end
    local want = tostring(it.name) .. ((it.source and it.source ~= "") and ("  ·  " .. tostring(it.source)) or "")
    if settings.sel_names[it.id] ~= want then
        settings.sel_names[it.id] = want
        CH.ui.save_at = os.clock() + 0.6   -- 창을 그리는 중이므로 잠시 뒤 한 번만 저장
    end
end
-- 외형 탭의 부위 하나: mode = "list" 는 왼쪽 목록의 한 줄, "detail" 은 오른쪽의 그 부위 설정
local function draw_part_row(part, mode)
    local UI = CH.ui
    local cur = items_by_id[settings.sel[tostring(part)] or ""]
    local addon_list = cur and addons_by_key[(cur.addon_group or "") .. "#" .. part] or nil
    local DIM, HEAD = 0xFFB0A7A3, 0xFFFFD9A6
    if mode == "list" then
        local on = 0
        for _, ad in ipairs(addon_list or {}) do if CH.addon_on(ad) and CH.addon_fits(ad, cur) then on = on + 1 end end
        local sel = UI.part == part
        local fs = tonumber(settings.ui_font) or 14
        local gone = (not cur) and CH.gone_name(part) or nil
        if cur then CH.note_name(cur) end
        local name = (cur and cur.name or (gone and ("(목록에서 사라진 외형: " .. gone .. ")") or "원래 외형")) .. (on > 0 and ("  · 애드온 " .. on .. "개") or "")
        -- 두 줄짜리 줄(부위 이름 / 외형 이름, 왼쪽 정렬): 빈 버튼을 먼저 그리고 그 위에 글자를 직접 올린다
        -- (버튼 글자는 가운데로만 정렬되기 때문). 커서 옮기기를 쓸 수 없는 판이면 버튼 두 개짜리 한 줄로 대신한다.
        local p0 = nil
        if UI.no_cursor ~= true then
            local okp, pp = pcall(imgui.get_cursor_pos)
            if okp and pp and pp.x then p0 = { x = pp.x, y = pp.y } else UI.no_cursor = true; CH.T("화면: 커서 자리 읽기를 쓸 수 없음 → 목록을 한 줄짜리로 그림") end
        end
        if p0 then
            local lh = fs + 4
            if UI.no_calc ~= true then
                local okc, sz = pcall(imgui.calc_text_size, "가")
                if okc and sz and sz.y and sz.y > 0 then lh = sz.y + 2 else UI.no_calc = true end
            end
            -- (2026-12-18 시안 LookIcon2) 부위 이름 글자 대신 마네킹(그 부위만 밝게, 고르기 창과 같은 크기) + 외형 이름 한 줄
            local ih = math.floor((lh + 4) * CH.MAN_SCALE)
            local iw = CH.ui_man_w(ih)
            local rh = ih + 12
            local s0 = nil
            pcall(function() local x, y = CH.ui_spos(); s0 = { x = x, y = y } end)
            local clicked = CH.ui_button("##pl" .. part, -1, sel and 0xFFFA9642 or nil, rh, sel and 0xFFFFAE66 or nil)
            local hovered = imgui.is_item_hovered()
            local p1 = nil
            pcall(function() local q = imgui.get_cursor_pos(); p1 = Vector2f.new(q.x, q.y) end)
            local has_man = s0 and CH.ui_man(s0.x + 10, s0.y + 6, ih, { [part] = true }, sel and 0xFF20130B or nil, sel and 0xFFBF6F2F or nil)
            local okt = pcall(function()
                -- 칸보다 긴 이름은 글자를 줄이고(한도 75%), 그래도 길면 뒤를 ".." 로 자른다
                local tx = has_man and (10 + iw + 12) or 10
                local aw = math.max(80, (tonumber(settings.ui_list_w) or 320) - 34 - tx)
                local txt, k = CH.ui_fit_begin(has_man and name or (CH.Lw(PART_NAMES[part]) .. "  " .. CH.Lw(name)), aw)
                imgui.set_cursor_pos(Vector2f.new(p0.x + tx, p0.y + math.floor((rh - lh) / 2) + 1))
                local okx, ex = pcall(imgui.text_colored, txt, sel and 0xFF20130B or (gone and 0xFF00CCFF or 0xFFFFFFFF))
                CH.ui_font_pop(k)
                if not okx then error(ex, 0) end
            end)
            if p1 then pcall(imgui.set_cursor_pos, p1) end
            if not okt then UI.no_cursor = true; CH.T("화면: 커서 옮기기를 쓸 수 없음 → 목록을 한 줄짜리로 그림") end
            if clicked then UI.part = part end
            -- 목록에서는 긴 설명 풍선을 띄우지 않는다 (풍선이 목록을 가린다. 설명은 오른쪽 칸에 있다). 부위 이름만 짧게 + 미리보기 그림.
            if hovered then CH.tip(PART_NAMES[part]) end
            if cur and hovered then CH.pv_hover(cur) end
            return
        end
        if CH.ui_button(((sel and UI.no_color) and "› " or "") .. PART_NAMES[part] .. "##pl" .. part, math.floor(fs * 4.2), sel) then UI.part = part end
        imgui.same_line()
        local namew = math.max(80, (tonumber(settings.ui_list_w) or 320) - math.floor(fs * 4.2) - 52)
        if CH.ui_button(CH.ui_wrap(name, namew) .. "##pn" .. part, nil, sel) then UI.part = part end
        if cur and imgui.is_item_hovered() then CH.pv_hover(cur) end
        pcall(imgui.spacing)
        return
    end
    -- ===== 오른쪽: 이 부위의 설정 =====
    -- 제목 (2026-12-18 시안 LookIcon2): 큰 마네킹 + 두 줄(부위 이름 크게 / 모드 안에서의 경로 흐리게). 커서를 옮길 수 없는 판이면 예전처럼 한 줄.
    local crumb = (cur and cur.menu and #cur.menu > 0) and table.concat(cur.menu, " › ") or nil
    local titled = false
    if UI.no_cursor ~= true then
        titled = pcall(function()
            local q0 = imgui.get_cursor_pos()
            local x, y = CH.ui_spos()
            local base = tonumber(settings.ui_font) or 14
            local lh0 = CH.ui_lh()
            local okt, fk = pcall(CH.ui_font_push, math.floor(base * 1.45 + 0.5))
            local bh = CH.ui_lh()
            if okt then CH.ui_font_pop(fk) end
            local th = bh + (crumb and lh0 or 0)
            local ih = math.max(th, math.floor(lh0 * 2.2))
            local iw = CH.ui_man(x, y, ih, { [part] = true }) and (CH.ui_man_w(ih) + 12) or 0
            local ty = q0.y + math.floor((ih - th) / 2)
            imgui.set_cursor_pos(Vector2f.new(q0.x + iw, ty))
            local okt2, fk2 = pcall(CH.ui_font_push, math.floor(base * 1.45 + 0.5))
            imgui.text_colored(PART_NAMES[part], 0xFFFFFFFF)
            if okt2 then CH.ui_font_pop(fk2) end
            if crumb then
                imgui.set_cursor_pos(Vector2f.new(q0.x + iw, ty + bh))
                imgui.text_colored(crumb, DIM)
            end
            -- 다음 줄은 마네킹 아래에서
            imgui.set_cursor_pos(Vector2f.new(q0.x, q0.y + ih + 4))
            pcall(imgui.spacing)
        end)
    end
    if not titled then
        local base = tonumber(settings.ui_font) or 14
        local okt, fk = pcall(CH.ui_font_push, math.floor(base * 1.45 + 0.5))
        imgui.text_colored(PART_NAMES[part], 0xFFFFFFFF)
        if okt then CH.ui_font_pop(fk) end
        if crumb then
            imgui.same_line()
            imgui.text_colored(crumb, DIM)
        end
    end
    -- 외형 고르기 + 원래 외형으로 (2026-12-19 시안 PickBtnA: 「외형」 이름표 + 펼침 칸(이름 + ▾). 예전의 파란 띠는 이름표처럼 보여 누르는 곳인지 몰랐음)
    local fs2 = tonumber(settings.ui_font) or 14
    local clr_w = math.floor(fs2 * 7.5)
    local sel_clicked = false
    local field_h = nil
    do
        local raw = tostring(cur and cur.name or "원래 외형 (씌우지 않음)")
        local okf, c, h = false, nil, nil
        if CH.ui.no_pick_field ~= true then okf, c, h = pcall(CH.ui_pick_field, "btn" .. part, raw, cur == nil, cur and (clr_w + 10) or 0) end
        if okf then sel_clicked, field_h = c, h else
            if CH.ui.no_pick_field ~= true then CH.ui.no_pick_field = true; CH.T("화면: 외형 고르기 칸을 그릴 수 없음 → 예전 버튼으로 (" .. tostring(c) .. ")") end
            sel_clicked = CH.ui_button(raw .. "##btn" .. part, cur and -(clr_w + 10) or -1, 0xFF6E5036, nil, 0xFF86633F)
        end
    end
    if sel_clicked then CH.ui.pk_part = nil; imgui.open_popup("wd_sel" .. part) end
    if cur and imgui.is_item_hovered() then CH.pv_hover(cur) end
    -- 부위 외형 고르기 창 (시안 MPickB2)
    CH.pk_place(1000, 590)
    local wp_sel = CH.pk_pad_push()
    local open_sel = imgui.begin_popup("wd_sel" .. part)
    CH.pk_pop(wp_sel)
    if open_sel then
        CH.pk_dim()
        CH.pv_rect()
        local okp, ep = pcall(CH.part_window, part, cur)
        imgui.end_popup()
        if not okp then error(ep, 0) end
    end
    if not cur then
        local gone = CH.gone_name(part)
        if gone then
            local ww = 600
            pcall(function() ww = math.max(200, imgui.get_window_size().x - 28) end)
            imgui.text_colored(CH.ui_wrap("목록에서 사라진 외형: " .. gone, ww), 0xFF00CCFF)
            imgui.text_colored(CH.ui_wrap("이 부위에 골라 둔 외형이 지금 목록에 없어서 원래 외형으로 보입니다 (모드를 지웠거나 동기화에서 빠진 경우). 같은 모드를 다시 넣고 동기화하면 그대로 돌아옵니다.", ww), DIM)
            if imgui.button("이 선택 지우기##gone" .. part) then
                settings.sel[tostring(part)] = nil
                save_settings()
            end
            if imgui.is_item_hovered() then CH.tip("골라 둔 것을 지우고 이 부위를 '원래 외형'으로 둡니다") end
            return
        end
        imgui.text_colored("지금 입은 방어구(덧입는 장비) 그대로 보입니다. 위 칸을 눌러 외형을 고르세요.", DIM)
        return
    end
    -- '원래 외형으로' (2026-12-20 시안 ColorB 처럼 칸과 같은 줄의 가운데): 칸 높이보다 6 낮게, 위아래 3씩 들여서 자리를 직접 정함.
    -- (예전에는 같은 줄 이어 붙이기(same_line)라 이름표 글자 높이에 맞춰져 칸보다 아래로 내려가 있었음)
    local placed = false
    if field_h and CH.ui.pick_y and CH.ui.pick_x2 then
        placed = pcall(imgui.set_cursor_pos, Vector2f.new(CH.ui.pick_x2 + 10, CH.ui.pick_y + 3))
    end
    if not placed then imgui.same_line() end
    do
        local hfix = nil
        pcall(function() hfix = imgui.calc_text_size("가").y + 6 end)
        local txt, k, shr = CH.ui_fit_begin("원래 외형으로", clr_w - 12)
        local clr = CH.ui_button(txt .. "##clr" .. part, clr_w, nil, placed and (field_h - 6) or (field_h or (shr and hfix or nil)))
        CH.ui_font_pop(k)
        if placed then pcall(function() local e = imgui.get_cursor_pos(); imgui.set_cursor_pos(Vector2f.new(e.x, e.y + 3)) end) end   -- 다음 줄은 칸 아래에서
        if clr then
            settings.sel[tostring(part)] = nil
            save_settings()
            return
        end
    end
    pcall(CH.ct_row, part, cur)
    do
        local fl = {}
        for k in pairs(cur.files or {}) do fl[#fl + 1] = k end
        table.sort(fl)
        local wsrc = 600
        pcall(function() wsrc = math.max(200, imgui.get_window_size().x - 28) end)
        imgui.text_colored(CH.ui_wrap("출처: " .. (cur.source or "") .. "  (" .. (cur.origin == "vortex" and "Vortex" or (cur.origin == "folder" and "옷장의 Mods 폴더" or "직접 설치"))
            .. (cur.version and (" · v" .. cur.version) or "") .. (cur.modid and (" · 넥서스 " .. cur.modid) or "") .. ")  · 파일: " .. table.concat(fl, ", "), wsrc), DIM)
    end
    if cur.fallback_shadowed then imgui.text_colored("주의: 원본 재질 자리에 다른 모드의 재질 파일이 설치되어 있어 모습이 다를 수 있음", 0xFF00CCFF) end
    -- 지금 고른 조합의 프리팹을 쓸 수 없는 외형 (동기화가 판단: 그 프리팹이 없는 물리 파일을 가리킴 = 물리 애드온을 하나 골라야 하는 모드).
    -- 그런 프리팹으로 부위를 만들게 하면 게임의 다시 만들기가 끝나지 않으므로 쓰지 않고, 예전 방식(물리 없음)으로 끼운다. 그 사실을 알려 준다.
    do
        local okp, pth = pcall(CH.direct_pick, cur)
        if okp and pth and CH.missing and CH.missing[pth] then
            local ww = 600
            pcall(function() ww = math.max(200, imgui.get_window_size().x - 28) end)
            imgui.text_colored(CH.ui_wrap("주의: 이 외형은 물리 애드온을 하나 켜야 설치했을 때와 같게 만들어집니다 (모드가 그렇게 만들어져 있음). 켜지 않은 지금은 물리 없이 보여 줍니다.", ww), 0xFF00CCFF)
        elseif UI.auto_on and UI.auto_on[cur.id] then
            -- 이 외형을 고를 때 옷장이 켠 애드온 (모드가 꼭 켜게 만든 것)
            local ww = 600
            pcall(function() ww = math.max(200, imgui.get_window_size().x - 28) end)
            imgui.text_colored(CH.ui_wrap("이 외형에 꼭 필요한 애드온을 자동으로 켰습니다: " .. table.concat(UI.auto_on[cur.id], ", ") .. "  (아래 애드온에서 바꿀 수 있습니다)", ww), DIM)
        end
    end
    pcall(imgui.spacing); pcall(imgui.spacing); pcall(imgui.spacing)
    imgui.separator()
    pcall(imgui.spacing)
    -- 애드온(왼쪽) | 재질 숨김(오른쪽) 두 단. 이 REFramework 에는 단 나누기가 없어 칸 두 개를 나란히 놓는다 (칸을 못 만들거나 애드온이 없으면 위아래로).
    local has_addon = addon_list and #addon_list > 0
    local names = (last_status.matnames or {})[part] or {}
    local groups, addon_rows = {}, 0
    if has_addon then
        for _, ad in ipairs(addon_list) do
            local info = opt_info[ad.opt]
            local gk = info and info.group and info.group[1] or ad.opt
            if not groups[gk] then groups[gk] = {}; table.insert(groups, gk) end
            table.insert(groups[gk], ad)
        end
        addon_rows = #addon_list
        for _, gk in ipairs(groups) do if #groups[gk] > 1 and opt_info[groups[gk][1].opt] and opt_info[groups[gk][1].opt].group ~= nil then addon_rows = addon_rows + 1 end end
    end
    -- 단 너비: 나란히 놓을 수 있으면 칸의 절반, 아니면 칸 전체. 긴 이름은 이 너비에 맞춰 줄을 바꾼다 (잘리지 않게).
    local cw = 0
    pcall(function() cw = imgui.get_window_size().x end)
    local can_side = has_addon and UI.child_mode ~= 0 and cw >= fs2 * 30
    local colw = can_side and math.floor(cw / 2 - 16) or math.max(200, cw - 24)
    local textw = math.max(120, colw - math.floor(fs2 * 1.6) - 22)
    local h_addon, h_mat = fs2 + 12 + 10, fs2 + 12 + 10   -- 제목 줄 + 제목 아래 여백
    local function fit(label)   -- 돌려주는 값: 줄바꿈을 넣은 글자, 그 줄의 높이
        local t = CH.ui_wrap(label, textw)
        local _, nl = t:gsub("\n", "")
        return t, (nl + 1) * (fs2 + 3) + 9
    end
    -- 애드온은 종류별로 묶어 머리글(메쉬 교체 / 재질 / 물리) 아래에 이름만 적는다. 그릴 줄을 먼저 만들어 두고(높이 계산에도 씀) 그대로 그린다.
    local arows = {}
    if has_addon then
        local function link_of(ad)
            local info = opt_info[ad.opt]
            if info and #info.parts > 1 then
                local ns = {}
                for _, pp in ipairs(info.parts) do ns[#ns + 1] = PART_NAMES[pp] end
                return "  (" .. table.concat(ns, "·") .. " 함께)"
            end
            return ""
        end
        local seen_kind, kinds = {}, {}
        for _, k0 in ipairs({ "addon_extra", "addon_mesh", "addon_material", "addon_texture", "addon_physics" }) do seen_kind[k0] = true; kinds[#kinds + 1] = k0 end
        for _, ad in ipairs(addon_list) do if not seen_kind[ad.kind] then seen_kind[ad.kind] = true; kinds[#kinds + 1] = ad.kind end end
        local shown = {}
        for _, kind in ipairs(kinds) do
            local head_done = false
            for _, gk in ipairs(groups) do
                local members = {}
                for _, ad in ipairs(groups[gk]) do if ad.kind == kind and not shown[ad.opt] then members[#members + 1] = ad end end
                if #members > 0 then
                    if not head_done then
                        head_done = true
                        arows[#arows + 1] = { t = "head", text = KIND_LABEL[kind] or tostring(kind) }
                        h_addon = h_addon + fs2 + 12 + 12   -- 분류 사이 여백 몫
                        if kind == "addon_extra" then   -- (2026-12-26 사용자) 다리 비늘 등이 왜 이 부위에 있는지 한 번만 안내
                            local ht = CH.ui_wrap("이 부위의 외형에 딸린 조각입니다. 몸의 다른 곳에 보일 수도 있고, 이 외형을 벗으면 함께 사라집니다.", math.max(120, colw - 28 - 14))
                            local _, hn = ht:gsub("\n", "")
                            arows[#arows + 1] = { t = "quote", text = ht }
                            h_addon = h_addon + (hn + 1) * (fs2 + 3) + 15
                        end
                    end
                    for _, ad in ipairs(members) do
                        shown[ad.opt] = true
                        local lbl, hh1 = fit(ad.name .. link_of(ad))
                        -- 이 외형과 방어구 자리가 다른 애드온: 흐리게 막고 어느 외형용인지 적는다 (2026-12-19 사용자 선택)
                        local nofit = not CH.addon_fits(ad, cur)
                        arows[#arows + 1] = { t = "item", ad = ad, text = lbl, nofit = nofit }
                        h_addon = h_addon + hh1
                        if nofit then
                            local ns = CH.addon_for_names(ad)
                            local who = (#ns == 0) and "" or ("\n(" .. table.concat({ ns[1], ns[2] }, "·") .. (#ns > 2 and (" 외 " .. (#ns - 2) .. "개") or "") .. " 용)")
                            local nt, hh2 = CH.warn_layout("이 외형에는 적용할 수 없음" .. who, textw)
                            arows[#arows + 1] = { t = "nofit", text = nt, w = textw }
                            h_addon = h_addon + hh2
                        end
                    end
                    local grouped = opt_info[members[1].opt] and opt_info[members[1].opt].group ~= nil
                    if grouped and #members > 1 then
                        arows[#arows + 1] = { t = "hint", text = "위 " .. #members .. "개는 하나만 선택" }
                        h_addon = h_addon + fs2 + 8
                    end
                end
            end
        end
    end
    local function addons_block()
        local on = 0
        for _, ad in ipairs(addon_list) do if CH.addon_on(ad) and CH.addon_fits(ad, cur) then on = on + 1 end end
        imgui.text_colored("애드온", 0xFFFFFFFF)
        imgui.same_line()
        imgui.text_colored(string.format("%d / %d", on, #addon_list), DIM)
        -- 제목 아래를 조금 띄우고, 분류(메쉬 교체·재질·물리) 사이도 조금 띄운다
        for _ = 1, 2 do pcall(imgui.spacing) end
        local first_head = true
        for _, r in ipairs(arows) do
            if r.t == "head" then
                if not first_head then for _ = 1, 3 do pcall(imgui.spacing) end end
                first_head = false
                imgui.text_colored(r.text, HEAD)
            elseif r.t == "hint" then
                imgui.text_colored(r.text, DIM)
            elseif r.t == "quote" then
                -- 마크다운 인용문처럼: 왼쪽 세로 막대 + 14 들여쓰기 ('이 외형의 피부' 안내와 같은 모양)
                local _, _, qy0 = pcall(CH.ui_spos)
                pcall(function() local q = imgui.get_cursor_pos(); imgui.set_cursor_pos(Vector2f.new(q.x + 14, q.y)) end)
                imgui.text_colored(r.text, DIM)
                pcall(function()
                    local _, x, y = pcall(CH.ui_spos)
                    if type(qy0) ~= "number" or type(y) ~= "number" or UI.no_warnbox == true then return end
                    imgui.get_window_draw_list():add_rect_filled(Vector2f.new(x + 2, qy0), Vector2f.new(x + 5, y - 4), 0xFF6B625F, 0, 0)
                end)
                pcall(imgui.spacing)
            elseif r.t == "nofit" then
                -- 체크 상자 칸만큼 들여 쓴 경고 상자
                pcall(function() local q = imgui.get_cursor_pos(); imgui.set_cursor_pos(Vector2f.new(q.x + CH.ui_boxw(), q.y)) end)
                CH.ui_warn_box(r.text, r.w)
            else
                local dis = false
                if r.nofit and imgui.begin_disabled and UI.no_disable ~= true then
                    dis = pcall(imgui.begin_disabled, true)
                    if not dis then UI.no_disable = true end
                end
                local ch, v = imgui.checkbox(r.text .. "##" .. r.ad.opt, CH.addon_on(r.ad))
                if dis then pcall(imgui.end_disabled) end
                if ch and not r.nofit then set_addon(r.ad.opt, v); save_settings() end
                if imgui.is_item_hovered() then item_tooltip(r.ad) end
            end
        end
    end
    if #names == 0 then h_mat = h_mat + fs2 + 8 end
    for _, nm in ipairs(names) do
        local def = false
        for _, n in ipairs(cur.hide_materials or {}) do if n == nm then def = true end end
        local _, hh2 = fit(nm .. (def and "  (기본 숨김)" or ""))
        h_mat = h_mat + hh2
    end
    local function mats_block()
        local hidden = 0
        for _, nm in ipairs(names) do if mat_hidden(cur, nm) then hidden = hidden + 1 end end
        imgui.text_colored("재질 숨김", 0xFFFFFFFF)
        imgui.same_line()
        imgui.text_colored(string.format("%d / %d", hidden, #names), DIM)
        if imgui.is_item_hovered() then CH.tip("다른 방어구 위에 씌울 때 드러나는 보조 조각(하얀 패널 등)을 숨깁니다.\n외형마다 저장됩니다. (기본 숨김) = 카탈로그 기본 설정") end
        for _ = 1, 2 do pcall(imgui.spacing) end   -- 애드온 쪽과 같은 높이에서 시작하도록 제목 아래를 같이 띄운다
        if #names == 0 then imgui.text_colored("외형이 적용된 뒤 목록이 나옵니다", DIM) end
        for _, nm in ipairs(names) do
            local def = false
            for _, n in ipairs(cur.hide_materials or {}) do if n == nm then def = true end end
            local lbl = fit(nm .. (def and "  (기본 숨김)" or ""))
            local ch, v = imgui.checkbox(lbl .. "##mv" .. part .. nm, mat_hidden(cur, nm))
            if ch then
                settings.mat_vis = settings.mat_vis or {}
                settings.mat_vis[cur.id] = settings.mat_vis[cur.id] or {}
                settings.mat_vis[cur.id][nm] = v
                save_settings()
            end
        end
    end
    local side = false
    if can_side then
        local hcol = math.floor(math.max(h_addon, h_mat) + 14)
        side = CH.ui_child("wd_ca" .. part, colw, hcol, addons_block, false)
        if side then
            imgui.same_line()
            CH.ui_child("wd_cm" .. part, 0, hcol, mats_block, false)
        end
    end
    if not side then
        if has_addon and UI.child_mode == 0 then addons_block(); pcall(imgui.spacing) elseif has_addon then addons_block(); pcall(imgui.spacing) end
        mats_block()
    end
    pcall(imgui.spacing)
    -- 이 외형의 피부: 지금 쓰이는 조합을 보여 주고, 고르는 것은 '피부' 탭에서 한다 (바탕·색 옵션·광택 옵션 세 칸)
    -- (2026-12-19) 외형 탭 오른쪽 칸에서는 위쪽 내용이 길어져도 밀리지 않게, 칸 아래 고정 자리(UI.pd_foot_fn)로 넘겨 그린다
    local skin_zone = #skin_lib > 0 and item_uses_skin(cur) or nil
    local function skin_foot(foot)
        local zone = skin_zone
        if zone then
            settings.item_skin = type(settings.item_skin) == "table" and settings.item_skin or {}
            if not foot then pcall(imgui.spacing) end
            CH.ui_bang()
            imgui.text_colored("이 외형의 피부", 0xFFFFFFFF)
            local wsk = math.max(200, cw - 28)
            local defv, own = CH.skin_pick("*"), CH.skin_pick(cur.id)
            local fixed = settings.item_skin["!"] == true and not CH.skin_empty(defv)
            -- (2026-12-19 사용자, 시안 SkinFoot1/2) 이름표 한 줄 + 칸별 줄(흐린 칸 이름 + 모드 이름, 한 줄에 하나)
            local label, rows
            if fixed then
                label, rows = "피부 고정됨", CH.skin_rows(defv)
            elseif not CH.skin_empty(own) then
                label, rows = "외형별 피부", CH.skin_rows(own)
            else
                local oks, _, _, from = pcall(CH.skin_for, cur.id, zone)
                if oks and from == "def" then
                    label, rows = "기본 피부 따름", CH.skin_rows(defv)
                else
                    -- (2026-12-20 사용자, 시안 OrigA) 바탕 이름 아래에 왜 그 피부인지 한 줄
                    local nm, by, sk = CH.skin_orig(cur, zone)
                    label, rows = "원래 피부", { { "바탕", nm, CH.skin_orig_line(cur, by, sk) } }
                end
            end
            imgui.text_colored(label, fixed and CH.RICH.accent or 0xFFE8E8EA)
            CH.ui_kv_rows(rows, wsk, DIM, 0xFFE8E8EA)
            -- (2026-12-19 사용자) 버튼과 안내를 마크다운 인용문처럼: 왼쪽 세로 막대 + 들여쓰기
            local qi = 14
            local qy0
            local function q_indent()
                pcall(function()
                    local q = imgui.get_cursor_pos()
                    if not qy0 then local _, _, y = pcall(CH.ui_spos); qy0 = y end
                    imgui.set_cursor_pos(Vector2f.new(q.x + qi, q.y))
                end)
            end
            q_indent()
            if CH.ui_button("피부 탭에서 바꾸기##dskin" .. part) then
                UI.tab = "skin"
                UI.skin_sel = fixed and "def" or part
            end
            if fixed then q_indent(); CH.ui_rich("'피부' 탭에서 \3고정\4을 풀면 외형마다 따로 고를 수 있습니다.", wsk - qi, DIM) end
            pcall(function()
                local _, x, y = pcall(CH.ui_spos)
                if type(qy0) ~= "number" or type(y) ~= "number" or CH.ui.no_warnbox == true then return end
                local dl = imgui.get_window_draw_list()
                dl:add_rect_filled(Vector2f.new(x + 2, qy0), Vector2f.new(x + 5, y - 4), 0xFF6B625F, 0, 0)
            end)
        end
    end
    if skin_zone then
        if mode == "detail" and UI.pd_foot_collect then UI.pd_foot_fn = function() skin_foot(true) end else skin_foot(false) end
    end
    -- 머리 부위: 헌터 머리카락
    if part == 3 then
        local hide, auto = CH.hair_force()
        pcall(imgui.spacing)
        imgui.text_colored("머리카락", 0xFFFFFFFF)
        imgui.same_line()
        if HA.avp_on then
            if imgui.button((auto and "모드 설정대로" or "통째로 숨김 (고정)") .. "##hair") then
                settings.hair = settings.hair or {}
                settings.hair[cur.id] = auto and true or nil
                save_settings()
            end
            if imgui.is_item_hovered() then CH.tip("기본은 외형 모드의 설정대로입니다: 모드가 숨기라고 정한 머리카락 조각만 게임이 숨깁니다(설치했을 때와 같음).\n누르면 이 투구 외형을 쓸 때 헌터 머리카락을 통째로 숨깁니다. 다시 누르면 모드 설정대로 돌아갑니다.") end
        else
            local lbl = (hide and "머리카락 숨김" or "머리카락 보임") .. (auto and " (자동)" or "")
            if imgui.button(lbl .. "##hair") then
                -- 자동 → 반대로 고정 → 자동 순서로 바뀜
                settings.hair = settings.hair or {}
                if auto then settings.hair[cur.id] = not hide else settings.hair[cur.id] = nil end
                save_settings()
            end
            if imgui.is_item_hovered() then CH.tip("투구 외형에 머리카락이 들어 있으면 헌터 본래 머리카락을 숨깁니다.\n누를 때마다: 자동 → 반대로 고정 → 자동") end
        end
    end
end

local preset_name = ""
local tone_face_hex, tone_body_hex, tone_fit_msg = "", "", ""
local set_search = ""
local function apply_set(st)
    for p = 1, 5 do
        if st.parts[p] then select_item(p, st.parts[p])
        elseif settings.set_clear_missing then settings.sel[tostring(p)] = nil end
    end
    -- 먼저 고른 부위가, 나중에 고른 부위에 딸린 애드온을 필요로 하는 경우가 있어(예: 팔 프리팹이 몸통 물리를 가리킴) 한 번 더 확인한다
    for p = 1, 5 do if st.parts[p] then pcall(CH.need_addons, st.parts[p]) end end
    save_settings()
end
-- ===== 외형 고르기 창 (시안 MPickB1·MPickB2, 2026-12-18) =====
-- 펼침 메뉴 대신 칸으로 나눈 창 하나. 줄은 직접 그린다(빈 버튼 + 그 위에 글자·개수·마네킹) → 줄 높이·여백·강조를 시안대로 정할 수 있다.
--   세트 적용:   모음 | 세트(누르면 바로 적용)
--   부위 외형:   모음 | 세트 | 외형(누르면 바로 적용)
-- '모음' = 하위 갈래가 있는 맨 위 갈래(Just Cleavage 등). 하위 갈래 없이 바로 세트·외형인 모드들은 '모음 없는 모드' 한 줄로 묶는다.
-- 창을 열면 지금 입은 것이 있는 자리가 골라져 있다. 찾기 칸에 글자를 넣으면 칸 대신 맞는 것만 한 목록으로.
-- 마네킹: 16x23 눈금의 곧은 획들 { 부위, 모양("o" 팔각형 / "l" 선), 점들…, 굵기 }
CH.MAN = { { 3, "o", 8, 3.4, 1.3, 2.8 }, { 2, "l", 8, 7.2, 8, 12, 5.8 }, { 1, "l", 3.4, 7.3, 2.4, 12.8, 1.9 }, { 1, "l", 12.6, 7.3, 13.6, 12.8, 1.9 },
    { 5, "l", 5.1, 13.6, 10.9, 13.6, 2.3 }, { 4, "l", 6.4, 15.5, 6, 21.6, 2.4 }, { 4, "l", 9.6, 15.5, 10, 21.6, 2.4 } }
-- (x, y) = 화면 좌표의 왼쪽 위, h = 높이(너비는 h*16/23). have = { [부위 번호] = true }. 그리지 못하면 false
-- 경고 안내 상자 (2026-12-19): 호박색 테두리·옅은 바탕의 상자 안에 왼쪽 경고 삼각형(!) + 글자.
-- 지금 커서 자리에서 너비 w 로 그리고, 커서를 상자 아래로 옮긴다. 그리기 함수가 없으면 "!" 를 앞에 붙인 글자만.
-- 꾸민 글자 (2026-12-19): \1…\2 = 코드 칩(마크다운 `…` 처럼 어두운 바탕), \3…\4 = 강조색. 너비 w 에서 낱말 단위로 줄바꿈.
-- 그릴 수 없으면 표시를 뺀 글자를 그대로.
-- (2026-12-19 사용자: 칩 바탕은 버튼과 구분이 안 됨 → 모드 이름도 바탕 없이 강조색. chip_bg = nil 이면 바탕을 그리지 않음)
-- (2026-12-19 사용자: 모드 이름은 강조색 빼고, 이름마다 ⌜ ⌟ 로 감싸기. 게임 글꼴에 그 글자가 없을 수 있어 선으로 그린다)
CH.RICH = { accent = 0xFFFFD9A6, chip_bg = nil, chip_text = nil, corner = 0xFFB0A7A3, pad = 7 }
function CH.ui_rich(text, w, col)
    text = CH.Lw(text)
    local plain = text:gsub("[\1\2\3\4]", "")
    local okq, q0 = pcall(imgui.get_cursor_pos)
    local x0, y0
    if okq and q0 then okq, x0, y0 = pcall(CH.ui_spos) end
    if not (okq and q0 and x0) or not text:find("[\1\3]") or CH.ui.no_warnbox == true then
        imgui.text_colored(CH.ui_wrap(plain, w), col); return
    end
    local function tw(t)
        local ok, sz = pcall(imgui.calc_text_size, t)
        return (ok and sz and sz.x) or (#t * 7)
    end
    local lh = 15
    pcall(function() local sz = imgui.calc_text_size("가"); if sz and sz.y > 0 then lh = sz.y end end)
    local P = CH.RICH
    local lineh = P.chip_bg and (lh + 7) or (lh + 4)
    -- 조각: { k = "p"|"c"|"a", t = 글자 }
    local segs, kind, buf = {}, "p", {}
    for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        local nk = (ch == "\1" and "c") or (ch == "\3" and "a") or ((ch == "\2" or ch == "\4") and "p") or nil
        if nk then
            if #buf > 0 then segs[#segs + 1] = { k = kind, t = table.concat(buf) } end
            buf, kind = {}, nk
        else buf[#buf + 1] = ch end
    end
    if #buf > 0 then segs[#segs + 1] = { k = kind, t = table.concat(buf) } end
    -- 낱말로 나누고 자리 잡기
    local toks, x, line = {}, 0, 0
    for si, sg in ipairs(segs) do
        local words = {}
        for wd in sg.t:gmatch("%s*[^%s]+%s*") do words[#words + 1] = wd end
        if #words == 0 then words[1] = sg.t end
        for wi, wd in ipairs(words) do
            local padl = (sg.k == "c" and wi == 1) and P.pad or 0
            local last = (sg.k == "c" and wi == #words)
            local t = last and wd:gsub("%s+$", "") or wd
            local wdt = padl + tw(t) + (last and P.pad or 0)
            if x > 0 and x + wdt > w then line = line + 1; x = 0 end
            toks[#toks + 1] = { k = sg.k, t = t, x = x, line = line, w = wdt, padl = padl, seg = si, last = last }
            x = x + wdt
            if last and wd ~= t then x = x + tw(" ") end
        end
    end
    -- 칩 바탕 먼저 (같은 줄·같은 조각끼리 한 덩어리)
    local okd = (P.chip_bg == nil and P.corner == nil) or pcall(function()
        local dl = imgui.get_window_draw_list()
        local function R(ax, ay, bx, by) dl:add_rect_filled(Vector2f.new(ax, ay), Vector2f.new(bx, by), P.corner, 0, 0) end
        if P.corner then
            for _, tk in ipairs(toks) do
                if tk.k == "c" then
                    local yy = y0 + tk.line * lineh
                    if tk.padl > 0 then local xa = x0 + tk.x + 1; R(xa, yy, xa + 1.5, yy + lh * 0.5); R(xa, yy, xa + 5, yy + 1.5) end
                    if tk.last then local xe = x0 + tk.x + tk.w - 1; R(xe - 1.5, yy + lh * 0.5, xe, yy + lh); R(xe - 5, yy + lh - 1.5, xe, yy + lh) end
                end
            end
        end
        if not P.chip_bg then return end
        local i = 1
        while i <= #toks do
            local a = toks[i]
            if a.k == "c" then
                local j = i
                while toks[j + 1] and toks[j + 1].k == "c" and toks[j + 1].seg == a.seg and toks[j + 1].line == a.line do j = j + 1 end
                local b = toks[j]
                local yy = y0 + a.line * lineh
                dl:add_rect_filled(Vector2f.new(x0 + a.x, yy - 2), Vector2f.new(x0 + b.x + b.w, yy + lh + 2), P.chip_bg, 3, 0)
                i = j + 1
            else i = i + 1 end
        end
    end)
    if not okd then CH.ui.no_warnbox = true; imgui.text_colored(CH.ui_wrap(plain, w), col); return end
    for _, tk in ipairs(toks) do
        imgui.set_cursor_pos(Vector2f.new(q0.x + tk.x + tk.padl, q0.y + tk.line * lineh))
        imgui.text_colored(tk.t, (tk.k == "c" and (P.chip_text or col)) or (tk.k == "a" and P.accent) or col)
    end
end
-- 칸 이름 + 값 줄들 (2026-12-19): 칸 이름은 흐린 색으로 고정 폭, 값은 그 오른쪽에서 시작하고 넘치면 같은 시작 위치에서 줄바꿈.
-- 커서를 못 옮기면 "칸 이름  값" 한 줄로.
function CH.ui_kv_rows(rows, w, kcol, vcol)
    local kw = 0
    for _, k in ipairs({ "바탕", "색", "광택", "애드온" }) do
        local ok, sz = pcall(imgui.calc_text_size, k)
        if ok and sz and sz.x and sz.x > kw then kw = sz.x end
    end
    if kw == 0 then kw = 42 end
    kw = math.floor(kw + 12)
    local ind = 4
    for _, r in ipairs(rows) do
        local okq, q = pcall(imgui.get_cursor_pos)
        if okq and q and q.x then
            imgui.set_cursor_pos(Vector2f.new(q.x + ind, q.y))
            imgui.text_colored(r[1], kcol)
            imgui.set_cursor_pos(Vector2f.new(q.x + ind + kw, q.y))
            imgui.text_colored(CH.ui_wrap(r[2], math.max(80, w - ind - kw)), vcol)
            -- 셋째 값: 값 아래에 흐린 글 한 줄 (시안 OrigA: 원래 피부의 까닭)
            if r[3] then
                local okr, q2 = pcall(imgui.get_cursor_pos)
                if okr and q2 and q2.y then imgui.set_cursor_pos(Vector2f.new(q.x + ind + kw, q2.y - 2)) end
                imgui.text_colored(CH.ui_wrap(r[3], math.max(80, w - ind - kw)), kcol)
            end
        else
            imgui.text_colored(CH.ui_wrap(CH.Lw(r[1]) .. "  " .. CH.Lw(r[2]), w), vcol)
        end
    end
end
-- 어두운 바탕의 안내 상자 (문제 해결 탭의 '들어가는 것'): 줄마다 감싸서 흐린 글자로. 그릴 수 없으면 글자만.
function CH.ui_dark_note(lines, w)
    local DIMC = 0xFFB0A7A3
    local t = {}
    for _, l in ipairs(lines) do t[#t + 1] = CH.ui_wrap(l, math.max(100, w - 20)) end   -- (ui_wrap 이 언어를 바꿈)
    local txt = table.concat(t, "\n")
    local okq, q = pcall(imgui.get_cursor_pos)
    local okp, x, y = false, nil, nil
    if okq and q then okp, x, y = pcall(CH.ui_spos) end
    if not (okq and q and okp and x) or CH.ui.no_warnbox == true then imgui.text_colored(txt, DIMC); return end
    local _, nl = txt:gsub("\n", "")
    local th = (nl + 1) * CH.ui_lh()
    pcall(function() local sz = imgui.calc_text_size(txt); if sz and sz.y > 0 then th = sz.y end end)
    local h = th + 16
    local drew = pcall(function() imgui.get_window_draw_list():add_rect_filled(Vector2f.new(x, y), Vector2f.new(x + w, y + h), 0xFF181514, 0, 0) end)
    if not drew then imgui.text_colored(txt, DIMC); return end
    imgui.set_cursor_pos(Vector2f.new(q.x + 10, q.y + 8))
    imgui.text_colored(txt, DIMC)
    imgui.set_cursor_pos(Vector2f.new(q.x, q.y + h))
    pcall(imgui.spacing)
end
-- 노란 느낌표 아이콘 (동그라미 + !) 을 지금 커서 자리에 그리고 같은 줄 오른쪽으로 커서를 옮긴다. 그릴 수 없으면 "! " 글자.
function CH.ui_bang()
    local fs = tonumber(settings.ui_font) or 14
    local ic = math.floor(fs * 1.0)
    local okq, q0 = pcall(imgui.get_cursor_pos)
    local x, y
    if okq and q0 then okq, x, y = pcall(CH.ui_spos) end
    local lh = fs
    pcall(function() local sz = imgui.calc_text_size("가"); if sz and sz.y > 0 then lh = sz.y end end)
    local drew = okq and q0 and x and CH.ui.no_warnbox ~= true and pcall(function()
        local dl = imgui.get_window_draw_list()
        local function R(ax, ay, bx, by, col) dl:add_rect_filled(Vector2f.new(ax, ay), Vector2f.new(bx, by), col, 0, 0) end
        local r = ic / 2
        local cx, ty = x + r, math.floor(y + math.max(0, (lh - ic) / 2))
        for i = 0, ic - 1 do
            local dy = (i + 0.5) - r
            local half = math.sqrt(math.max(0, r * r - dy * dy))
            R(cx - half, ty + i, cx + half, ty + i + 1, 0xFF00CCFF)
        end
        local bw = math.max(2, math.floor(ic / 7 + 0.5))
        R(cx - bw / 2, ty + ic * 0.22, cx + bw / 2, ty + ic * 0.60, 0xFF1E1A18)
        R(cx - bw / 2, ty + ic * 0.70, cx + bw / 2, ty + ic * 0.70 + bw, 0xFF1E1A18)
    end)
    if okq and q0 and x and not drew then CH.ui.no_warnbox = true end
    if drew then
        imgui.set_cursor_pos(Vector2f.new(q0.x + ic + 6, q0.y))
    else
        imgui.text_colored("!", 0xFF00CCFF)
        imgui.same_line()
    end
end
-- 외형 탭 오른쪽 칸 (2026-12-19): 위는 스크롤되는 안쪽 칸(wd_pdm), 아래는 '이 외형의 피부' 고정 자리.
-- 고정 자리 높이는 지난번에 그린 높이(UI.pd_foot_h)를 쓴다. 바깥 칸은 스크롤하지 않는다.
function CH.pd_body(hh)
    return function()
        local U = CH.ui
        local fh = U.pd_foot_h or 0
        U.pd_foot_fn = nil
        U.pd_foot_collect = true
        local inner = math.max(80, hh - 20 - fh)
        local okd, ed = pcall(CH.ui_child, "wd_pdm", 0, inner, function() draw_part_row(U.part, "detail") end, false)
        U.pd_foot_collect = nil
        if not okd then error(ed) end
        local fn = U.pd_foot_fn
        U.pd_foot_fn = nil
        if fn then
            local _, _, y0 = pcall(CH.ui_spos)   -- pcall 은 (성공, x, y) 를 돌려준다
            pcall(imgui.separator)
            pcall(imgui.spacing)
            fn()
            local _, _, y1 = pcall(CH.ui_spos)
            if type(y0) == "number" and type(y1) == "number" then
                local nh = math.ceil(y1 - y0) + 2
                if nh ~= U.pd_foot_h then CH.T("화면: 피부 고정 자리 높이 " .. tostring(U.pd_foot_h) .. " → " .. nh .. " (칸 " .. hh .. ")") end
                U.pd_foot_h = nh
            else
                CH.T("화면: 피부 고정 자리 높이를 잴 수 없음 (" .. tostring(y0) .. ", " .. tostring(y1) .. ")")
            end
        else
            U.pd_foot_h = 0
        end
    end
end
CH.WARN = { line = 0xFF28B4FF, bg = 0x2E28B4FF, edge = 0xB028B4FF, text = 0xFFA8DCFF, mark = 0xFF1E1A18, padx = 8, pady = 6, gap = 7 }
function CH.warn_layout(text, w)   -- 상자 안 글자 줄바꿈과 상자 높이(대략, 칸 높이 계산용)
    text = CH.Lw(text)
    local fs = tonumber(settings.ui_font) or 14
    local W = CH.WARN
    local ic = math.floor(fs * 1.05)
    -- 글자에 넣어 둔 줄바꿈은 그대로 두고, 줄마다 따로 감싼다
    local parts = {}
    for seg in (text .. "\n"):gmatch("(.-)\n") do parts[#parts + 1] = CH.ui_wrap(seg, math.max(60, w - W.padx * 2 - ic - W.gap)) end
    local t = table.concat(parts, "\n")
    local _, nl = t:gsub("\n", "")
    return t, math.max((nl + 1) * (fs + 3), ic) + W.pady * 2 + 6
end
function CH.ui_warn_box(text, w)
    local fs = tonumber(settings.ui_font) or 14
    local W = CH.WARN
    local ic = math.floor(fs * 1.05)
    local _, nl = text:gsub("\n", "")
    local okc, sz = pcall(imgui.calc_text_size, text)
    local th = (okc and sz and sz.y and sz.y > 0) and sz.y or (nl + 1) * (fs + 3)
    local lh1 = th / (nl + 1)
    local h = math.max(th, ic) + W.pady * 2
    local okq, q0 = pcall(imgui.get_cursor_pos)
    local x, y
    if okq and q0 then okq, x, y = pcall(CH.ui_spos) end
    local drew = okq and q0 and x and CH.ui.no_warnbox ~= true and pcall(function()
        local dl = imgui.get_window_draw_list()
        local function R(ax, ay, bx, by, col, rr) dl:add_rect_filled(Vector2f.new(ax, ay), Vector2f.new(bx, by), col, rr or 0, 0) end
        R(x, y, x + w, y + h, W.bg, 4)
        imgui.draw_list_path_clear()
        imgui.draw_list_path_line_to(Vector2f.new(x + 0.5, y + 0.5))
        imgui.draw_list_path_line_to(Vector2f.new(x + w - 0.5, y + 0.5))
        imgui.draw_list_path_line_to(Vector2f.new(x + w - 0.5, y + h - 0.5))
        imgui.draw_list_path_line_to(Vector2f.new(x + 0.5, y + h - 0.5))
        imgui.draw_list_path_stroke(W.edge, true, 1)
        -- 경고 삼각형: 한 줄(1px)씩 채운다. 첫 글줄 가운데에 맞춤
        local cx = x + W.padx + ic / 2
        local ty = math.floor(y + W.pady + math.max(0, (lh1 - ic) / 2))
        for i = 0, ic - 1 do
            local half = (i + 1) / ic * ic / 2
            R(cx - half, ty + i, cx + half, ty + i + 1, W.line)
        end
        -- 느낌표
        local bw = math.max(2, math.floor(ic / 7 + 0.5))
        R(cx - bw / 2, ty + ic * 0.34, cx + bw / 2, ty + ic * 0.70, W.mark)
        R(cx - bw / 2, ty + ic * 0.78, cx + bw / 2, ty + ic * 0.78 + bw, W.mark)
    end)
    if okq and q0 and x and not drew then CH.ui.no_warnbox = true end
    if drew then
        imgui.set_cursor_pos(Vector2f.new(q0.x + W.padx + ic + W.gap, q0.y + W.pady))
        imgui.text_colored(text, W.text)
        imgui.set_cursor_pos(Vector2f.new(q0.x, q0.y + h))
        pcall(imgui.spacing)
    else
        imgui.text_colored("! " .. text, W.text)
    end
end
function CH.ui_man(x, y, h, have, lit, off)
    if CH.ui.no_drawline == true then return false end
    local s = h / 23
    local ok = pcall(function()
        for _, m in ipairs(CH.MAN) do
            local col = (have and have[m[1]]) and (lit or 0xFFEAE8E8) or (off or 0xFF685E5A)
            imgui.draw_list_path_clear()
            if m[2] == "o" then
                for i = 0, 7 do
                    local a = math.rad(22.5 + 45 * i)
                    imgui.draw_list_path_line_to(Vector2f.new(x + (m[3] + m[5] * math.cos(a)) * s, y + (m[4] + m[5] * math.sin(a)) * s))
                end
                imgui.draw_list_path_stroke(col, true, m[6] * s)
            else
                imgui.draw_list_path_line_to(Vector2f.new(x + m[3] * s, y + m[4] * s))
                imgui.draw_list_path_line_to(Vector2f.new(x + m[5] * s, y + m[6] * s))
                imgui.draw_list_path_stroke(col, false, m[7] * s)
            end
        end
    end)
    if not ok then CH.ui.no_drawline = true; CH.T("화면: 선 긋기를 쓸 수 없음 → 부위 마네킹 없이 그림") end
    return ok
end
CH.MAN_SCALE = 1.5   -- 고르기 창의 마네킹 크기 배율 (처음 시안 크기 대비)
function CH.ui_man_w(h) return math.floor(h * 16 / 23 + 0.5) end
-- 지금 입은 외형들의 메뉴 경로 (갈래 경로마다 true). 키 = 경로 조각을 "\1" 로 이어 붙이고 끝에 "\1"
function CH.pick_worn()
    local w = {}
    for p = 1, 5 do
        local it = items_by_id[settings.sel[tostring(p)] or ""]
        if it and type(it.menu) == "table" then
            local k = ""
            for _, sg in ipairs(it.menu) do k = k .. sg .. "\1"; w[k] = true end
        end
    end
    return w
end
function CH.set_parts(st)
    local h = {}
    for p = 1, 5 do if st.parts[p] then h[p] = true end end
    return h
end
function CH.set_key(st) return (tostring(st.label):gsub(" › ", "\1")) .. "\1" end
-- 줄 하나 (시안의 mrow). o = { sel, worn, note(이름 뒤 흐린 글), count(오른쪽 개수), man(오른쪽 마네킹 부위 표) }. w = 줄 너비
function CH.pk_row(id, label, o, w)
    local U = CH.ui
    local lh = CH.ui_lh()
    -- 마네킹 키 (2026-12-18 사용자: 처음 크기의 1.2배 → 더 키워 1.5배). 줄 키는 마네킹이 들어가도록 필요하면 늘린다
    local ih = math.floor((lh + 4) * CH.MAN_SCALE)
    -- (2026-12-18 사용자: 마네킹 위아래에 여백 → 마네킹 + 12)
    local h = math.max(lh + 10, (o.man and (ih + 12)) or 0)
    if U.no_cursor == true then
        local t = ((o.sel and U.no_color) and "› " or "") .. CH.Lw(label) .. (o.worn and CH.Lw("  (입는 중)") or "") .. (o.count and ("  " .. o.count) or "")
        local c = CH.ui_button(t .. "##pk" .. id, -1, o.sel and 0xFFFA9642 or nil)
        return c, imgui.is_item_hovered()
    end
    local p0, s0 = nil, nil
    pcall(function() local q = imgui.get_cursor_pos(); p0 = { x = q.x, y = q.y } end)
    pcall(function() local x, y = CH.ui_spos(); s0 = { x = x, y = y } end)
    -- 바탕 (2026-12-18 사용자 요청: 관리 탭 알림 줄처럼 한 줄 걸러 바탕 띠, 띠끼리 붙게).
    -- 띠는 줄 사이 여백까지 덮도록 '줄 높이 + 줄 사이'(지난번에 잰 값)로 칠하고, 칸 안쪽 여백까지 좌우로 넓힌다. 버튼은 투명(올리면 회색, 고른 줄은 강조색).
    -- o.plain: 띠 없이 처음 모양 (모음 칸, 2026-12-18 사용자: 띠는 외형·세트 줄에만)
    U.pk_n = (U.pk_n or 0) + 1
    if not o.plain and U.pk_n % 2 == 1 and s0 then CH.ui_band(s0.x, s0.y - math.floor((U.pk_sp or 4) / 2), w, h + (U.pk_sp or 4)) end
    local clicked = CH.ui_button("##pk" .. id, -1, o.sel and 0xFFFA9642 or 0x00000000, h, o.sel and 0xFFFFAE66 or 0xFF46403D)
    local hovered = imgui.is_item_hovered()
    if p0 then
        local p1 = nil
        pcall(function() local q = imgui.get_cursor_pos(); p1 = Vector2f.new(q.x, q.y) end)
        if p1 then U.pk_sp = math.max(0, math.floor(p1.y - p0.y - h + 0.5)) end
        pcall(function()
            local fg = o.sel and 0xFF20130B or 0xFFFFFFFF
            local dim = o.sel and 0xFF20130B or 0xFFB0A7A3
            -- 오른쪽 칸 (개수 또는 마네킹) 너비
            local rw = 0
            if o.man then rw = CH.ui_man_w(ih) elseif o.count then rw = CH.ui_tw(tostring(o.count)) end
            -- 이름 뒤 덧말 너비
            local k85 = 0.85
            local tagw = (o.worn and (CH.ui_tw("입는 중") * k85 + 8) or 0) + (o.note and (CH.ui_tw(o.note) * k85 + 8) or 0)
            local avail = math.max(40, w - 20 - (rw > 0 and rw + (o.man and 24 or 12) or 0) - tagw)
            local txt, k = CH.ui_fit_begin(label, avail)
            imgui.set_cursor_pos(Vector2f.new(p0.x + 10, p0.y + 5))
            imgui.text_colored(txt, fg)
            local x = p0.x + 10 + CH.ui_tw(txt) + 8
            CH.ui_font_pop(k)
            if o.worn then
                local kk = CH.ui_shrink_push(k85)
                imgui.set_cursor_pos(Vector2f.new(x, p0.y + 6))
                imgui.text_colored("입는 중", o.sel and 0xFF20130B or 0xFFFFB47D)
                x = x + CH.ui_tw("입는 중") + 8
                CH.ui_font_pop(kk)
            end
            if o.note then
                local kk = CH.ui_shrink_push(k85)
                local nt = CH.ui_cut(o.note, math.max(30, p0.x + w - 10 - (rw > 0 and rw + 12 or 0) - x))
                imgui.set_cursor_pos(Vector2f.new(x, p0.y + 6))
                imgui.text_colored(nt, dim)
                CH.ui_font_pop(kk)
            end
            if o.man and s0 then
                CH.ui_man(s0.x + w - 22 - rw, s0.y + math.floor((h - ih) / 2), ih, o.man, o.sel and 0xFF20130B or nil, o.sel and 0xFFBF6F2F or nil)
            elseif o.count then
                local t = tostring(o.count)
                local kk = CH.ui_shrink_push(k85)
                imgui.set_cursor_pos(Vector2f.new(p0.x + w - 10 - CH.ui_tw(t), p0.y + 6))
                imgui.text_colored(t, dim)
                CH.ui_font_pop(kk)
            end
        end)
        if p1 then pcall(imgui.set_cursor_pos, p1) end
    end
    return clicked, hovered
end
-- 칸 하나 (테두리, 제목 + 흐린 덧말 + 밑줄). fn(줄 너비)
-- (2026-12-18 사용자: 제목은 스크롤과 상관없이 위에 고정) → 바깥 칸에 제목을 두고, 줄들은 안쪽 칸(테두리 없음, 남은 높이 전부)에 넣어 그 칸만 스크롤한다.
-- 안쪽 칸은 안쪽 여백이 없으므로 줄 너비 = 칸 너비 (세로 스크롤 막대가 생기면 그만큼 뺀다).
function CH.pk_col(id, w, h, title, sub, fn)
    CH.ui_child(id, w, h, function()
        imgui.text_colored(title, 0xFFFFD9A6)
        if sub then imgui.same_line(); imgui.text_colored(sub, 0xFFB0A7A3) end
        imgui.separator()
        pcall(imgui.spacing)
        CH.ui_child(id .. "_l", 0, 0, function()
            local cw = 400
            pcall(function() cw = imgui.get_window_size().x end)
            pcall(function() if (imgui.get_scroll_max_y() or 0) > 0 then cw = cw - 14 end end)
            CH.ui.pk_n = 0
            local ok, e = pcall(fn, cw)
            pcall(imgui.spacing)   -- 줄마다 커서를 되돌렸으므로 끝에 항목 하나 (없으면 ImGui 경고)
            if not ok then error(e, 0) end
        end, false)
    end, true, "pad")
end
-- 창 크기·자리: 시안 크기(글자 15 기준)를 글자 크기에 맞춰 늘리고, 옷장 창 가운데에 놓는다. begin_popup 바로 앞에서 부른다.
function CH.pk_place(w, h)
    local U = CH.ui
    local k = (tonumber(settings.ui_font) or 14) / 15
    w, h = math.floor(w * k), math.floor(h * k)
    if U.win_w then w = math.min(w, U.win_w - 24); h = math.min(h, U.win_h - 40) end
    pcall(imgui.set_next_window_size, Vector2f.new(w, h), 0)
    if U.win_x then pcall(imgui.set_next_window_pos, Vector2f.new(U.win_x + U.win_w / 2, U.win_y + U.win_h / 2), 0, Vector2f.new(0.5, 0.5)) end
end
-- 고르기 창이 떠 있는 동안 뒤의 옷장 창을 어둡게 (2026-12-18 사용자 요청).
-- 고르기 창의 그리기 목록에 '창 밖까지 그리기'(push_clip_rect_fullscreen)를 켜고, 옷장 창 영역에서 고르기 창 자리를 뺀 네 조각을 반투명 검정으로 칠한다.
-- (고르기 창 내용보다 먼저 칠하므로 고르기 창 위에는 덮이지 않고, 마우스 풍선·미리보기 그림은 그 위에 뜬다.) 이 그리기가 없는 판이면 그냥 넘어간다.
function CH.pk_dim()
    local U = CH.ui
    if U.no_dim == true or not U.win_x or not imgui.get_window_draw_list then return end
    local ok, e = pcall(function()
        local dl = imgui.get_window_draw_list()
        local pp, ps = imgui.get_window_pos(), imgui.get_window_size()
        local x0, y0, x1, y1 = U.win_x, U.win_y, U.win_x + U.win_w, U.win_y + U.win_h
        local a0, b0, a1, b1 = pp.x, pp.y, pp.x + ps.x, pp.y + ps.y
        local col = 0x8C000000
        dl:push_clip_rect_fullscreen()
        local function fill(ax, ay, bx, by) if bx > ax and by > ay then dl:add_rect_filled(Vector2f.new(ax, ay), Vector2f.new(bx, by), col, 0, 0) end end
        fill(x0, y0, x1, math.min(y1, b0))
        fill(x0, math.max(y0, b1), x1, y1)
        fill(x0, math.max(y0, b0), math.max(x0, math.min(x1, a0)), math.min(y1, b1))
        fill(math.min(x1, math.max(x0, a1)), math.max(y0, b0), x1, math.min(y1, b1))
        dl:pop_clip_rect()
    end)
    if not ok then U.no_dim = true; CH.T("화면: 고르기 창 뒤 어둡게 하기를 쓸 수 없음 — " .. tostring(e):sub(1, 120)) end
end
function CH.pk_pad_push()
    if CH.ui.no_stylevar == true or not imgui.push_style_var then return 0 end
    return pcall(imgui.push_style_var, 2, Vector2f.new(10, 10)) and 1 or 0
end
function CH.pk_pop(n) if n > 0 then pcall(imgui.pop_style_var, n) end end
-- 맨 윗줄: 굵은 제목(+ 앞에 그림) + 찾기 칸(남은 너비) + 오른쪽 버튼. 돌려주는 값: 찾기 글, 버튼 눌림
function CH.pk_top(title, man, find_id, find_val, btn)
    local fs = tonumber(settings.ui_font) or 14
    local lh = CH.ui_lh()
    if man and CH.ui.no_cursor ~= true then
        pcall(function()
            local x, y = CH.ui_spos()
            local ih = math.floor(lh * 1.3 * CH.MAN_SCALE)
            if CH.ui_man(x, y - math.floor((ih - lh) / 2) + 1, ih, man) then
                local q = imgui.get_cursor_pos()
                imgui.set_cursor_pos(Vector2f.new(q.x + CH.ui_man_w(ih) + 8, q.y))
            end
        end)
    end
    local okf, fk = pcall(CH.ui_font_push, math.floor(fs * 1.15 + 0.5))
    imgui.text_colored(title, 0xFFFFFFFF)
    if okf then CH.ui_font_pop(fk) end
    imgui.same_line()
    imgui.text_colored("찾기", 0xFFB0A7A3)
    imgui.same_line()
    local bw = btn and (CH.ui_tw(btn) + 24 + 8) or 0
    pcall(function()
        local ws, cp = imgui.get_window_size(), imgui.get_cursor_pos()
        imgui.set_next_item_width(math.max(120, ws.x - cp.x - 10 - bw))
    end)
    local _, q = imgui.input_text("##" .. find_id, find_val or "")
    local pressed = false
    if btn then
        imgui.same_line()
        pressed = CH.ui_button(btn .. "##" .. find_id .. "b", math.floor(CH.ui_tw(btn) + 24))
    end
    return q, pressed
end
-- 칸 높이: 창에 남은 높이에서 아래 설명 한 줄을 뺀 것
function CH.pk_colh(note_lines)
    local h = 300
    pcall(function()
        local ws, cp = imgui.get_window_size(), imgui.get_cursor_pos()
        h = math.max(160, ws.y - cp.y - 10 - (note_lines or 1) * CH.ui_lh() - 12)
    end)
    return h
end
function CH.pk_note(t)
    local w = 600
    pcall(function() w = imgui.get_window_size().x - 20 end)
    imgui.text_colored(CH.ui_wrap(t, w), 0xFFB0A7A3)
end

-- ---- 세트 적용 창 ----
function CH.pk_nsets(nd)
    local n = #nd.sets
    for _, sg in ipairs(nd.order) do n = n + CH.pk_nsets(nd.children[sg]) end
    return n
end
-- 갈래 아래 세트를 모두 (더 깊은 갈래는 이름 앞에 경로를 덧말로)
function CH.pk_sets_in(nd, pre, out)
    for _, st in ipairs(nd.sets) do out[#out + 1] = { st = st, label = st.short or st.label, note = pre } end
    for _, sg in ipairs(nd.order) do CH.pk_sets_in(nd.children[sg], (pre and (pre .. " › ") or "") .. sg, out) end
    return out
end
function CH.set_window()
    local U = CH.ui
    local worn = CH.pick_worn()
    local groups = { { key = "*all", label = "전체", count = #outfit_sets } }
    for _, sg in ipairs(set_tree.order) do
        local c = set_tree.children[sg]
        groups[#groups + 1] = { key = sg, label = sg, nd = c, count = CH.pk_nsets(c), worn = worn[sg .. "\1"] }
    end
    if #set_tree.sets > 0 then
        local w = false
        for _, st in ipairs(set_tree.sets) do if worn[CH.set_key(st)] then w = true end end
        groups[#groups + 1] = { key = "*solo", label = "모음 없는 모드", count = #set_tree.sets, worn = w }
    end
    -- 처음 열 때: 지금 입은 것이 든 모음 (없으면 전체)
    if U.pk_set == nil then
        U.pk_set = "*all"
        for _, g in ipairs(groups) do if g.worn then U.pk_set = g.key; break end end
    end
    set_search = CH.pk_top("세트 적용", nil, "setq", set_search)
    local ql = (set_search or ""):lower()
    local colh = CH.pk_colh(1)
    local function set_rows(list, w)
        for _, r in ipairs(list) do CH.set_item_row(r.st, r.label, { worn = worn[CH.set_key(r.st)], note = r.note, man = CH.set_parts(r.st) }, w) end
        if #list == 0 then CH.ui_note("맞는 세트가 없습니다.", w) end
    end
    if ql ~= "" then
        local hits = {}
        for _, r in ipairs(CH.pk_sets_in(set_tree, nil, {})) do
            if (r.st.label .. "  (" .. r.st.source .. ")"):lower():find(ql, 1, true) then hits[#hits + 1] = r end
        end
        CH.pk_col("wd_pks_f", 0, colh, "세트 " .. #hits .. "개", "누르면 바로 적용", function(w) set_rows(hits, w) end)
    else
        local lw = math.floor(270 * (tonumber(settings.ui_font) or 14) / 15)
        local made = CH.pk_col("wd_pks_g", lw, colh, "모음", nil, function(w)
            for _, g in ipairs(groups) do
                if CH.pk_row("g" .. g.key, g.label, { sel = U.pk_set == g.key, worn = g.worn, count = g.count, plain = true }, w) then U.pk_set = g.key end
            end
        end)
        imgui.same_line()
        CH.pk_col("wd_pks_s", 0, colh, "세트", "누르면 바로 적용", function(w)
            local list
            if U.pk_set == "*all" then list = CH.pk_sets_in(set_tree, nil, {})
            elseif U.pk_set == "*solo" then list = {}; for _, st in ipairs(set_tree.sets) do list[#list + 1] = { st = st, label = st.short or st.label } end
            elseif set_tree.children[U.pk_set] then list = CH.pk_sets_in(set_tree.children[U.pk_set], nil, {})
            else list = {} end
            set_rows(list, w)
        end)
    end
    CH.pk_note("왼쪽에서 모음을 고르면 오른쪽에 그 모음의 세트가 나옵니다. 줄에 마우스를 올리면 미리보기 그림이 창 옆에 뜹니다.")
end

-- ---- 부위 외형 고르기 창 ----
-- 갈래 아래 외형을 모두
function CH.pk_items_in(nd, out)
    for _, it in ipairs(nd.items) do out[#out + 1] = it end
    for _, sg in ipairs(nd.order) do CH.pk_items_in(nd.children[sg], out) end
    return out
end
-- 그 갈래의 '세트' 칸 줄들: 하위 갈래 하나하나(더 깊으면 경로를 이어 붙임) + 갈래 바로 아래 외형이 있으면 그것도 한 줄
function CH.pk_part_sets(nd, label, pre, out)
    if #nd.items > 0 and label then out[#out + 1] = { key = (pre or "") .. label, label = label, nd = nd, direct = true } end
    for _, sg in ipairs(nd.order) do
        local c = nd.children[sg]
        if #c.order == 0 then out[#out + 1] = { key = (pre or "") .. sg, label = (pre and (pre:gsub("\1", " › ")) or "") .. sg, nd = c }
        else CH.pk_part_sets(c, nil, (pre or "") .. sg .. "\1", out) end
    end
    return out
end
function CH.part_window(part, cur)
    local U = CH.ui
    local root = tree_by_part[part]
    local worn = CH.pick_worn()
    local cur_id = settings.sel[tostring(part)]
    local groups, solo = {}, {}
    if root then
        for _, sg in ipairs(root.order) do
            local c = root.children[sg]
            if #c.order > 0 then
                local sets = CH.pk_part_sets(c, sg, nil, {})
                groups[#groups + 1] = { key = sg, label = sg, sets = sets, count = #sets, worn = worn[sg .. "\1"] }
            else
                solo[#solo + 1] = { key = sg, label = sg, nd = c }
            end
        end
        if #root.items > 0 then solo[#solo + 1] = { key = "*root", label = "(모드 이름 없음)", nd = { items = root.items, order = {}, children = {} } } end
    end
    if #solo > 0 then
        local w = false
        for _, s in ipairs(solo) do if worn[s.key .. "\1"] then w = true end end
        groups[#groups + 1] = { key = "*solo", label = "모음 없는 모드", sets = solo, count = #solo, worn = w }
    end
    -- 처음 열 때(또는 다른 부위): 지금 입은 외형이 있는 자리
    local st = U.pk_part
    if not st or st.part ~= part then
        st = { part = part }
        U.pk_part = st
        local it = items_by_id[cur_id or ""]
        local m = it and it.menu or {}
        for _, g in ipairs(groups) do
            for _, s in ipairs(g.sets) do
                if not st.g then
                    for _, x in ipairs(CH.pk_items_in(s.nd, {})) do if x.id == cur_id then st.g, st.s = g.key, s.key end end
                end
            end
        end
        if not st.g and groups[1] then st.g = groups[1].key end
    end
    local q, none = CH.pk_top("외형 고르기", { [part] = true }, "q" .. part, search[part], "원래 외형 (씌우지 않음)")
    search[part] = q
    if none then settings.sel[tostring(part)] = nil; save_settings() end
    local ql = (q or ""):lower()
    local colh = CH.pk_colh(1)
    local function item_rows(list, w, with_path)
        for _, it in ipairs(list) do
            local note = with_path and table.concat(it.menu or {}, " › ") or nil
            local c, h = CH.pk_row("i" .. it.id, it.name, { sel = cur_id == it.id, worn = cur_id == it.id, note = note }, w)
            if c then select_item(part, it); cur_id = settings.sel[tostring(part)] end
            if h then item_tooltip(it) end
        end
        if #list == 0 then CH.ui_note("맞는 외형이 없습니다.", w) end
    end
    if not root then
        CH.ui_note("이 부위에 등록된 외형이 없습니다.", 400)
    elseif ql ~= "" then
        local hits = {}
        for _, it in ipairs(CH.pk_items_in(root, {})) do
            if (table.concat(it.menu or {}, " › ") .. " › " .. it.name):lower():find(ql, 1, true) then hits[#hits + 1] = it end
        end
        CH.pk_col("wd_pkp_f" .. part, 0, colh, "외형 " .. #hits .. "개", "누르면 바로 적용", function(w) item_rows(hits, w, true) end)
    else
        local k = (tonumber(settings.ui_font) or 14) / 15
        local g = nil
        for _, x in ipairs(groups) do if x.key == st.g then g = x end end
        CH.pk_col("wd_pkp_g" .. part, math.floor(250 * k), colh, "모음", nil, function(w)
            for _, x in ipairs(groups) do
                if CH.pk_row("g" .. x.key, x.label, { sel = st.g == x.key, worn = x.worn, count = x.count, plain = true }, w) then st.g = x.key; st.s = nil end
            end
        end)
        imgui.same_line()
        local sset = nil
        CH.pk_col("wd_pkp_s" .. part, math.floor(290 * k), colh, "세트", nil, function(w)
            for _, s in ipairs(g and g.sets or {}) do
                local n = #CH.pk_items_in(s.nd, {})
                local wk = (s.direct and false) or worn[(s.key):gsub("^%*root$", "") .. "\1"]
                if g.key ~= "*solo" and not s.direct then wk = worn[g.key .. "\1" .. s.key .. "\1"] end
                if CH.pk_row("s" .. s.key, s.label, { sel = st.s == s.key, worn = wk, count = n }, w) then st.s = s.key end
            end
        end)
        for _, s in ipairs(g and g.sets or {}) do if s.key == st.s then sset = s end end
        imgui.same_line()
        CH.pk_col("wd_pkp_i" .. part, 0, colh, "외형", "누르면 바로 적용", function(w)
            if sset then item_rows(sset.direct and sset.nd.items or CH.pk_items_in(sset.nd, {}), w, false)
            else CH.ui_note("가운데에서 세트를 고르세요.", w) end
        end)
    end
    CH.pk_note("모음 → 세트 → 외형 순서로 고릅니다. 창을 열면 지금 입은 외형이 있는 자리가 골라져 있습니다.")
end
function CH.set_item_row(st, label, o, w)
    local clicked, hov = CH.pk_row("set" .. st.source .. st.label, label, o or {}, w or 400)
    if clicked then apply_set(st) end
    if hov then
        local lines = { st.label, "출처: " .. st.source, "" }
        for _, p in ipairs(PART_ORDER) do
            if st.parts[p] then lines[#lines + 1] = CH.Lw(PART_NAMES[p]) .. ": " .. st.parts[p].name end
        end
        CH.tip(table.concat(lines, "\n"))
        -- 세트의 미리보기 그림: 부위마다 그림이 다르면 전부(서로 다른 것만), 같은 그림을 같이 쓰는 부위들은 한 장으로 묶어 이름을 나란히 적는다.
        if st.pv == nil then
            local list, at = {}, {}
            for _, pp in ipairs(PART_ORDER) do
                local pvw = st.parts[pp] and st.parts[pp].preview
                if type(pvw) == "string" then
                    if at[pvw] then at[pvw].label = at[pvw].label .. "·" .. PART_NAMES[pp]
                    else at[pvw] = { preview = pvw, label = PART_NAMES[pp] }; list[#list + 1] = at[pvw] end
                end
            end
            st.pv = #list > 0 and { list = list, key = "set:" .. tostring(st.source) .. "/" .. tostring(st.label) } or false
        end
        if st.pv then CH.pv_hover(st.pv) end
    end
end
local function copy_tbl(t) local r = {} for k, v in pairs(t or {}) do r[k] = v end return r end

---------------------------------------------------------------- 관리: 동기화·정리를 창에서 실행 (2026-12-18)
-- 옷장 실행 플러그인(reframework/plugins/wardrobe_runner.dll)이 있어야 동작한다. 스크립트는 다른 프로그램을 실행할 수 없어서,
-- 요청을 파일로 적으면 플러그인이 정해진 도구(동기화·정리·점검·모두 지우기)를 실행하고 상태를 파일로 알려 준다.
--   요청 wardrobe/run_request.json · 상태 run_status.json · 도구가 찍은 글 run_log.txt · 결과 요약 run_result.json
-- 진행 중에는 외형·피부·프리셋을 바꾸지 못하게 잠근다 (도구가 파일을 쓰는 도중에 그 파일을 게임이 읽지 않게).
CH.run = { st = nil, t_read = -10, res = nil, res_t = -10, log = {}, prog = nil, row_h = {}, sent = nil, hold_t = os.clock() }
function CH.run_now() local ok, t = pcall(os.time); return (ok and type(t) == "number") and t or 0 end
-- JSON 파일 읽기: 파일이 없으면 그냥 nil (없는 파일을 읽히면 REFramework 기록에 오류 줄이 남으므로 먼저 있는지 본다)
function CH.run_json(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    f:close()
    local okl, t = pcall(json.load_file, path)
    return (okl and type(t) == "table") and t or nil
end
function CH.run_result(force)
    local R = CH.run
    local t = os.clock()
    if not force and t - R.res_t < 3 then return R.res end
    R.res_t = t
    R.res = CH.run_json("wardrobe/run_result.json")
    return R.res
end
-- 게임을 켠 직후에 할 일이 있는지: 지난 동기화가 '이번 실행에서 불러온 외형이라 미룬' 모드가 있으면,
-- 이번에 게임을 켠 직후(아직 아무 외형도 불러오기 전)에 그 모드들을 동기화한다. 확인이 끝날 때까지 외형 적용을 잠깐 붙들어 둔다.
-- (이 파일의 맨 바깥에는 지역 변수를 더 둘 수 없어서 함수 안에서 한다)
-- 게임이 업데이트됐는지 (2026-12-28 사용자 결정: 업데이트 뒤에는 다시 동기화할 때까지 외형을 씌우지 않는다).
-- 게임 업데이트는 방어구 프리팹을 거의 전부 새로 만들어 내므로(지난 두 번의 업데이트에서 확인), 예전 게임으로 만든 사본을 그대로 쓰면 맞지 않을 수 있다.
-- 게임 판은 실행 플러그인이 상태 파일의 game 에 적고, 동기화는 카탈로그의 game 에 적는다. 둘 중 하나라도 모르면 막지 않는다.
-- 돌려주는 값: "game" = 다시 동기화해야 함 / "ver" = 파일 형식이 바뀌어 새 옷장이 필요함 / nil = 문제없음
-- 게임 밖 관리 화면(wardrobe_manager.py)의 작업이 도는 중인지: 그 도구가 2초마다 ext_run.json 에 시각을 적는다.
-- 그동안에는 파일이 바뀌고 있으므로 외형을 씌우지 않고 기다린다 (관리 화면은 게임이 켜져 있으면 시작하지 않으므로, 작업 도중에 게임을 켠 경우다)
function CH.run_ext()
    local R = CH.run
    local t = os.clock()
    if t - (R.ext_t or -10) < 1 then return R.ext == true end
    R.ext_t = t
    local e = CH.run_json("wardrobe/ext_run.json")
    R.ext = e ~= nil and type(e.alive) == "number" and math.abs(CH.run_now() - e.alive) <= 10
    return R.ext
end
function CH.run_gate()
    local R = CH.run
    if CH.run_ext() then return "ext" end
    -- (플러그인이 살아 있을 때 읽은 값만 쓴다: 플러그인이 없어진 뒤 남아 있는 예전 상태 파일로 판단하지 않게)
    if R.st and type(R.st.game) == "string" and R.st.game ~= "" and CH.run_present() then R.game = R.st.game end
    if R.game and CH.cat_game and R.game ~= CH.cat_game then return "game" end
    if CH.cat_newer then return "ver" end
    return nil
end
function CH.run_gated() local h = CH.run and CH.run.hold; return h == "game" or h == "ver" or h == "ext" end
function CH.run_init()
    local res = CH.run_result(true)
    CH.run.boot_need = (res ~= nil and res.action == "sync" and type(res.deferred) == "table" and #res.deferred > 0)
    -- 플러그인의 첫 소식(게임 판)을 볼 때까지는 붙들어 둔다. 보통은 이 스크립트보다 먼저 떠 있어 바로 풀린다
    CH.run.hold = "boot"
end
pcall(CH.run_init)
function CH.run_read()
    local R = CH.run
    local t = os.clock()
    local fast = R.sent or R.hold or (R.st and R.st.state == "running")
    local gap = fast and 0.25 or ((settings.window_open and CH.ui.tab == "manage") and 0.5 or 2.0)
    if t - R.t_read < gap then return R.st end
    R.t_read = t
    local s = CH.run_json("wardrobe/run_status.json")
    if s and s.runner then R.st = s end   -- 바뀌는 순간에 읽어 실패하면 지난 값을 그대로 둔다
    return R.st
end
-- 실행 플러그인이 지금 살아 있는지 (상태 파일의 '살아 있음' 시각이 최근인지)
function CH.run_present()
    local s = CH.run.st
    return s ~= nil and type(s.alive) == "number" and math.abs(CH.run_now() - s.alive) <= 15
end
-- 도구가 돌고 있는지 (= 외형을 바꾸지 못하게 잠글지)
function CH.run_busy()
    local R = CH.run
    if R.sent then return true end
    return R.st ~= nil and R.st.state == "running" and CH.run_present()
end
-- 이번 실행에서 불러온 것 기록을 파일과 맞춘다: 처음 한 번은 같은 게임 실행의 기록을 이어 읽고, 그 뒤로는 새로 생긴 것이 있으면 2초마다 쓴다
function CH.used_tick(st)
    local R = CH.run
    local boot = st and CH.run_present() and type(st.boot) == "number" and st.boot or nil
    if not boot then return end
    if not R.used_loaded then
        R.used_loaded = true
        local u = CH.run_json("wardrobe/used.json")
        if u and u.boot == boot then
            local n = 0
            for _, kind in ipairs({ "used_ids", "used_paths", "used_codes" }) do
                local t = CH[kind] or {}
                CH[kind] = t
                for _, k in ipairs(type(u[kind]) == "table" and u[kind] or {}) do
                    if type(k) == "string" and not t[k] then t[k] = true; n = n + 1 end
                end
            end
            CH.T("관리: 이번 게임 실행에서 불러온 것 기록을 이어 읽음 (" .. n .. "개, 스크립트를 다시 시작하기 전 것)")
        end
        CH.used_dirty = true
    end
    if not CH.used_dirty or os.clock() - (R.used_t or -10) < 2 then return end
    R.used_t = os.clock()
    CH.used_dirty = false
    local out = { boot = boot }
    for _, kind in ipairs({ "used_ids", "used_paths", "used_codes" }) do
        local a = {}
        for k in pairs(CH[kind] or {}) do a[#a + 1] = k end
        table.sort(a)
        out[kind] = a
    end
    pcall(json.dump_file, "wardrobe/used.json", out)
end
-- 지금 고른 외형과, 이번 실행에서 한 번이라도 불러온 외형·애드온·텍스처 애드온 구역을 적어 둔다. 동기화는 이것들을 이번에 건드리지 않고 미룬다.
-- (2026-12-20 게임 시험: 게임은 한 번 불러온 경로를 게임을 끌 때까지 메모리의 것으로 쓴다 — 옷장이 놓아도, 로딩·타이틀을 다녀와도 같은 리소스.
--  같은 경로에 새 내용을 쓰면 이번 실행에는 반영되지 않고, 아직 안 불러온 파일만 새 내용이라 옛 것과 섞일 수 있다)
function CH.run_worn(startup)
    local ids, seen = {}, {}
    local function add(t)
        if type(t) ~= "table" then return end
        for _, v in pairs(t) do if type(v) == "string" and not seen[v] then seen[v] = true; ids[#ids + 1] = v end end
    end
    local function addk(t)
        if type(t) ~= "table" then return end
        for k, v in pairs(t) do if v and type(k) == "string" and not seen[k] then seen[k] = true; ids[#ids + 1] = k end end
    end
    local codes = {}
    if not startup then
        -- (2026-12-20) 켜 둔 애드온 전부·다른 캐릭터의 고른 외형을 통째로 넣던 것은 뺌: 입지 않은 외형의 애드온 켜기 상태도 설정에 남아 있어
        -- 불러온 적 없는 모드까지 미뤘다. 이제 실제로 불러온 것(used_ids·used_paths)과 지금 고른 외형만 넣는다.
        add(settings.sel)
        addk(CH.used_ids)
        local up = CH.used_paths or {}
        if next(up) ~= nil then
            for id, it in pairs(items_by_id) do
                if not seen[id] and type(it.files) == "table" then
                    for _, v in pairs(it.files) do
                        if up[v] then seen[id] = true; ids[#ids + 1] = id; break end
                    end
                end
            end
        end
        for c in pairs(CH.used_codes or {}) do codes[#codes + 1] = c end
    end
    json.dump_file("wardrobe/worn.json", { items = ids, n = #ids, codes = codes, unix = CH.run_now(), startup = startup == true })
end
function CH.run_request(action, startup)
    local R = CH.run
    if R.sent or CH.run_busy() or (CH.run_ext() and action ~= "open_mods" and action ~= "open_report" and action ~= "shortcut") then return false end
    local id = CH.run_now()
    if R.last_id and id <= R.last_id then id = R.last_id + 1 end
    R.last_id = id
    if action == "sync" then pcall(CH.run_worn, startup) end
    if not pcall(json.dump_file, "wardrobe/run_request.json", { action = action, id = id }) then
        R.err = "요청 파일을 쓰지 못했습니다."
        return false
    end
    if action == "shortcut" then R.sc = { id = id, t = os.clock() } end
    if action ~= "open_mods" and action ~= "open_report" and action ~= "shortcut" then
        R.sent = { action = action, id = id, t = os.clock() }
        R.err, R.log, R.prog, R.log_t = nil, {}, nil, nil
    end
    CH.T("관리: 요청 보냄 " .. action .. " #" .. id .. (startup and " (게임을 켠 직후)" or ""))
    return true
end
-- 도구가 찍은 글의 끝부분을 읽는다. '@@p 지금 전체 이름' 줄은 진행 막대용.
function CH.run_log_read()
    local R = CH.run
    local t = os.clock()
    if R.log_t and t - R.log_t < 0.4 then return end
    R.log_t = t
    local f = io.open("wardrobe/run_log.txt", "rb")
    if not f then return end
    local size = f:seek("end") or 0
    f:seek("set", math.max(0, size - 4000))
    local data = f:read("*a") or ""
    f:close()
    local lines = {}
    for ln in data:gmatch("[^\r\n]+") do lines[#lines + 1] = ln end
    if size > 4000 and #lines > 0 then table.remove(lines, 1) end   -- 중간에서 잘린 첫 줄
    local out, prog = {}, R.prog
    for _, ln in ipairs(lines) do
        local a, b, lab = ln:match("^@@p (%d+) (%d+) ?(.*)$")
        if a then
            prog = { i = tonumber(a), n = tonumber(b), label = lab }
        elseif not ln:match("^%s*$") and not ln:match("^%-%-%- ") then
            out[#out + 1] = (ln:gsub("^%s+", ""))
        end
    end
    while #out > 7 do table.remove(out, 1) end
    R.log, R.prog = out, prog
end
function CH.run_reload()
    local okc, e = pcall(load_catalog)
    skin_lib_stamp = nil
    pcall(load_skins, catalog_msg)
    CH.run.stats = nil
    CH.T("관리: 목록을 다시 읽음 — " .. (okc and tostring(catalog_msg) or ("오류: " .. tostring(e))))
end
-- 도구가 끝났을 때: 결과를 읽고, 목록(외형·피부)을 다시 읽는다. 스크립트를 다시 시작하지 않아도 새 외형이 목록에 나온다.
function CH.run_finished(st)
    local R = CH.run
    pcall(CH.run_log_read)
    CH.run_result(true)
    CH.T("관리: " .. tostring(st.action) .. " 끝 (" .. tostring(st.state) .. ", 결과 " .. tostring(st.exit) .. (st.note ~= "" and (", " .. tostring(st.note)) or "") .. ")")
    if st.action == "sync" or st.action == "clean" or st.action == "remove" then CH.run_reload() end
    R.done_t = os.clock()
    R.done = { action = st.action, state = st.state, note = st.note, exit = st.exit }
    R.hold = CH.run_gate()
    if R.hold then CH.T("관리: 동기화 뒤에도 외형을 씌우지 않음 (" .. R.hold .. ")") end
end
function CH.run_boot(st)
    local R = CH.run
    if R.boot_done then return end
    if CH.run_ext() then R.hold, R.hold_t, R.was_ext = "ext", os.clock(), true; return end   -- 게임 밖의 작업이 끝날 때까지 기다린다
    if R.was_ext then
        -- 게임을 켜는 동안 게임 밖에서 바꾼 목록과 결과를 새로 읽고, 처음부터 다시 판단한다
        R.was_ext = nil
        CH.T("관리: 게임 밖의 작업이 끝남")
        CH.run_reload()
        CH.run_init()
    end
    local fresh = st ~= nil and CH.run_present() and type(st.boot) == "number"
    if not fresh then
        -- 플러그인이 없으면(또는 아직 안 떴으면) 5초만 기다려 보고 그만둔다
        if os.clock() - R.hold_t > 5 then
            R.boot_done = true
            if R.hold == "boot" then R.hold = CH.cat_newer and "ver" or nil; CH.T("관리: 실행 플러그인이 보이지 않아, 미뤄 둔 모드의 동기화와 게임 업데이트 확인은 하지 않음") end
        end
        return
    end
    R.boot_done = true
    -- 이번에 게임을 켠 뒤 스크립트가 처음 뜬 것인지 (Reset Scripts 로 다시 뜬 것과 구분: 그때는 이미 외형을 불러와 쓰고 있다)
    local seen = nil
    pcall(function() local b = CH.run_json("wardrobe/boot_seen.json"); seen = b and b.boot or nil end)
    local first = seen ~= st.boot
    if first then pcall(json.dump_file, "wardrobe/boot_seen.json", { boot = st.boot }) end
    local gate = CH.run_gate()
    CH.T("관리: 게임 판 " .. tostring(st.game) .. " / 마지막 동기화 때 " .. tostring(CH.cat_game) .. (gate and (" → 다시 동기화할 때까지 외형을 씌우지 않음 (" .. gate .. ")") or ""))
    if not R.boot_need then
        if st.state ~= "running" then R.hold = gate end
        return
    end
    if st.state == "running" then return end   -- 지난번에 돌던 도구가 아직 돌고 있다: 끝날 때까지 붙들어 둔 채로 둔다
    if not first then
        R.hold = gate
        CH.T("관리: 스크립트만 다시 시작한 것 → 미뤄 둔 모드는 다음에 게임을 켤 때 동기화")
        return
    end
    if CH.run_request("sync", true) then
        CH.T("관리: 게임을 켠 직후 → 미뤄 둔 모드를 지금 동기화 (끝날 때까지 외형 적용을 기다림)")
    else
        R.hold = gate
    end
end
function CH.run_tick()
    local R = CH.run
    local st = CH.run_read()
    if R.boot_done and CH.run_ext() ~= (R.hold == "ext") and not R.sent and not R.track then
        if R.ext then R.hold = "ext"
        else CH.run_reload(); CH.run_result(true); R.hold = CH.run_gate() end
        CH.T("관리: 게임 밖의 작업 " .. (R.ext and "진행 중 → 외형을 씌우지 않고 기다림" or "끝남"))
    end
    local t = os.clock()
    if R.sent then
        if st and st.id == R.sent.id and (st.state == "running" or st.state == "done" or st.state == "failed") then
            R.track, R.sent = st.id, nil
        elseif t - R.sent.t > 6 then
            R.err, R.sent, R.hold = "Wardrobe Runtime 이 응답하지 않습니다.", nil, CH.run_gate()
            CH.T("관리: 요청에 응답이 없음")
        end
    end
    if st then
        local key = tostring(st.id) .. ":" .. tostring(st.state)
        if R.seen == nil then
            R.seen = key
            if st.state == "running" and CH.run_present() then R.track = st.id end   -- 스크립트를 다시 시작한 뒤: 돌고 있던 것을 이어서 지켜본다
        elseif key ~= R.seen then
            R.seen = key
            if st.state == "running" then R.track = st.id end
            if (st.state == "done" or st.state == "failed") and R.track == st.id then
                R.track = nil
                pcall(CH.run_finished, st)
            end
        end
    end
    -- (2026-12-19) 기록은 플러그인이 '진행 중'이라고 알린 뒤(R.track)에만 읽는다. 요청만 보낸 동안(R.sent)에는 아직 지난번 실행의
    -- 기록이 남아 있어 마지막 '@@p 80 80'(100%)이 먼저 보였다가 새 실행의 96% 로 내려가는 일이 있었다.
    -- (플러그인은 기록 파일을 새로 만든 뒤에 상태를 '진행 중'으로 바꾼다)
    if R.track then pcall(CH.run_log_read) end
    -- 붙들어 둔 채로 플러그인이 사라지면(15초 넘게 소식 없음) 풀어 준다
    if R.hold and R.boot_done and not R.sent and not CH.run_busy() and not R.track then R.hold = CH.run_gate() end
    pcall(CH.run_boot, st)
    pcall(CH.used_tick, st)
end
-- 왼쪽 칸에 보일 숫자 (목록이 바뀔 때만 다시 센다)
function CH.run_stats()
    local R = CH.run
    if R.stats and R.stats.stamp == catalog_msg then return R.stats end
    local s = { stamp = catalog_msg, mods = 0, outfits = 0, by = {} }
    local src = {}
    for id, it in pairs(items_by_id) do
        if it.kind == "main" and type(it.part) == "number" and it.part >= 1 and it.part <= 5 then s.outfits = s.outfits + 1 end
        local nm = it.source or tostring(id):match("^[^/]+")
        if nm and not src[nm] then
            src[nm] = true
            s.mods = s.mods + 1
            local o = it.origin or "?"
            s.by[o] = (s.by[o] or 0) + 1
        end
    end
    pcall(load_skins, catalog_msg)
    s.skins = #skin_lib
    R.stats = s
    return s
end
function CH.run_size(bytes)
    local b = tonumber(bytes) or 0
    if b >= 1073741824 then return string.format("%.1f GB", b / 1073741824) end
    if b >= 1048576 then return string.format("%.0f MB", b / 1048576) end
    if b >= 1024 then return string.format("%.1f KB", b / 1024) end   -- (2026-12-19) 작은 파일이 '0 MB' 로 보이지 않게
    return string.format("%d B", math.floor(b))
end
function CH.run_when(unix)
    if type(unix) ~= "number" or unix <= 0 then return "—" end
    local okd, d = pcall(os.date, "%Y-%m-%d %H:%M", unix)
    if not okd or type(d) ~= "string" then return "—" end
    local okt, today = pcall(os.date, "%Y-%m-%d")
    if okt and d:sub(1, 10) == today then return "오늘 " .. d:sub(12) end
    return d:sub(6)
end
CH.RUN_NOTE = {   -- 플러그인이 알려 주는 실패 까닭 → 화면 글
    no_python = "Wardrobe Runtime 의 Python 을 찾지 못했습니다 (reframework/wardrobe_tool/python). Wardrobe Runtime 을 다시 설치해 주세요.",
    no_script = "옷장 도구 파일을 찾지 못했습니다 (reframework/wardrobe_tool). 옷장 본체(Wardrobe Main)를 다시 설치해 주세요.",
    no_log = "기록 파일을 만들지 못했습니다.",
    interrupted = "지난번 작업이 중간에 끊겼습니다. 다시 실행하면 이어서 진행합니다.",
    exit_nonzero = "도구가 문제를 알리고 끝났습니다. 아래 기록을 확인해 주세요.",
}
CH.RUN_ACT = { sync = "동기화", clean = "정리", check = "파일 검사", remove = "모두 지우기", report = "보고용 묶음 만들기" }
-- 잠겨 있을 때 외형·피부·프리셋 탭에 대신 보여 주는 안내
function CH.run_lock_notice()
    local R = CH.run
    local act = (R.sent and R.sent.action) or (R.st and R.st.action) or "sync"
    for _ = 1, 3 do pcall(imgui.spacing) end
    CH.ui_big((CH.RUN_ACT[act] or "작업") .. " 중입니다")
    for _ = 1, 2 do pcall(imgui.spacing) end
    imgui.text_colored(CH.ui_wrap("진행 중에는 외형·피부·프리셋을 바꿀 수 없습니다. 게임은 계속 하셔도 됩니다.", CH.ui_w()), 0xFFB0A7A3)
    if R.prog and R.prog.label and R.prog.label ~= "" then
        pcall(imgui.spacing)
        imgui.text(CH.ui_cut(R.prog.label, CH.ui_w()))
    end
    for _ = 1, 2 do pcall(imgui.spacing) end
    if CH.ui_btn("진행 상태 보기", "lockgo", 14, 5) then CH.ui.tab = "manage" end
end
-- 게임이 업데이트되어 외형을 씌우지 않는 동안: 외형·피부·프리셋 탭에 대신 보여 주는 안내 (배치는 run_lock_notice 와 같음)
CH.GATE_TEXT = {
    game = { "게임이 업데이트되었습니다", "외형을 지금 게임에 맞게 다시 변환해야 합니다. 동기화가 끝날 때까지 외형을 씌우지 않습니다.",
        "게임이 업데이트되었습니다. 창의 '관리' 탭에서 동기화하세요." },
    ver = { "게임의 파일 형식이 바뀌었습니다", "지금 있는 외형 파일을 게임이 읽지 못해 외형을 씌우지 않습니다. 옷장과 외형 모드를 새 버전으로 바꾼 뒤 동기화해 주세요.",
        "게임의 파일 형식이 바뀌었습니다. 옷장과 외형 모드를 새 버전으로 바꿔 주세요." },
    ext = { "게임 밖에서 작업하는 중입니다", "Wardrobe Manager 의 작업이 끝나면 자동으로 이어집니다. 그때까지 외형을 씌우지 않습니다.",
        "게임 밖에서 작업하는 중입니다. 끝나면 자동으로 이어집니다." },
}
function CH.run_gate_notice()
    local g = CH.GATE_TEXT[CH.run.hold] or CH.GATE_TEXT.game
    for _ = 1, 3 do pcall(imgui.spacing) end
    CH.ui_big(g[1])
    for _ = 1, 2 do pcall(imgui.spacing) end
    imgui.text_colored(CH.ui_wrap(g[2], CH.ui_w()), 0xFFB0A7A3)
    for _ = 1, 2 do pcall(imgui.spacing) end
    if CH.run.hold ~= "ext" and CH.ui_btn("동기화", "gatego", 14, 5) then
        CH.run_request("sync")
        CH.ui.tab = "manage"
    end
end
-- ===== 관리 탭: 왼쪽 '동기화'·'정리'(+맨 아래 모두 지우기) / 오른쪽 '모드를 읽는 곳'·결과(또는 진행 상태) =====
function CH.manage_tab()
    local R, UI = CH.run, CH.ui
    local DIM = 0xFFB0A7A3
    local lw = math.max(180, tonumber(settings.ui_list_w) or 320)
    local st = R.st
    local present = CH.run_present()
    local busy = CH.run_busy()
    local res = CH.run_result()
    local stats = CH.run_stats()
    local lh = CH.ui_lh()
    local act = (R.sent and R.sent.action) or (st and st.action) or nil
    -- 한 줄: 왼쪽 흐린 이름, 오른쪽 끝에 값
    local function stat(a, b, w)
        local p0 = nil
        if UI.no_cursor ~= true then pcall(function() local q = imgui.get_cursor_pos(); p0 = { x = q.x, y = q.y } end) end
        imgui.text_colored(a, DIM)
        if p0 then
            imgui.same_line()
            pcall(imgui.set_cursor_pos, Vector2f.new(math.max(p0.x + CH.ui_tw(a) + 8, p0.x + w - CH.ui_tw(b)), p0.y))
            imgui.text(b)
        else
            imgui.same_line(); imgui.text(b)
        end
    end
    -- 칸 너비만큼의 버튼 (off = 누를 수 없는 상태: 흐리게 그리고 눌러도 아무 일 없음)
    local function wide(label, id, w, off, h, color, hover)
        local pushed = false
        if off and imgui.begin_disabled then pushed = pcall(imgui.begin_disabled, true) end
        local c = CH.ui_button(label .. "##" .. id, w, color, h or (lh + 10), hover)
        if pushed then pcall(imgui.end_disabled) end
        return c and not off
    end
    CH.ui_split("wd_mg", lw, function()
        local w = CH.ui_w()
        local off = busy or not present or CH.run.hold == "ext"
        CH.ui_head("동기화", nil, true)
        stat("외형 모드", tostring(stats.mods) .. "개", w)
        stat("고를 수 있는 외형", tostring(stats.outfits) .. "개", w)
        stat("피부", tostring(stats.skins or 0) .. "개", w)
        stat("마지막 동기화", (res and res.action == "sync") and CH.run_when(res.unix) or "—", w)
        pcall(imgui.spacing)
        do
            local fk = CH.ui_font_push(math.floor((tonumber(settings.ui_font) or 14) * 1.13 + 0.5))
            local running = busy and act == "sync"
            if wide(running and "동기화 중…" or "동기화", "mgsync", w, off, lh + 22, (not off) and 0xFF6E5036 or nil, 0xFF86633F) then
                UI.mg_wipe = nil
                CH.run_request("sync")
            end
            CH.ui_font_pop(fk)
        end
        CH.ui_note("모드 매니저와 Mods 폴더를 다시 읽고, 바뀐 모드만 옷장용으로 변환합니다.", w)
        pcall(imgui.spacing)
        if wide("Mods 폴더 열기", "mgmods", w, off) then CH.run_request("open_mods") end
        if imgui.is_item_hovered() then CH.tip("모드 매니저를 거치지 않고 외형 모드를 직접 넣어 두는 폴더입니다 (zip 또는 압축을 푼 폴더).\n넣은 뒤 '동기화'를 누르면 목록에 들어옵니다.") end
        CH.ui_head("정리")
        do
            local un = res and res.unused or nil
            local txt = "—"
            if type(un) == "table" and type(un.n) == "number" then
                txt = un.n == 0 and "없음" or (tostring(un.n) .. "개" .. ((un.bytes or 0) > 0 and (" · " .. CH.run_size(un.bytes)) or ""))
            end
            stat("쓰지 않는 파일", txt, w)
            if txt == "—" and imgui.is_item_hovered() then CH.tip("동기화를 한 번 하면 계산됩니다") end
            -- (2026-12-19) 어떤 파일인지: 동기화가 자리별로 묶어 적어 둔 목록 (wardrobe_sync.unused_groups) — 시안 UnusedA
            if type(un) == "table" and type(un.groups) == "table" and #un.groups > 0 and imgui.is_item_hovered() then CH.unused_tip(un) end
        end
        pcall(imgui.spacing)
        if wide((busy and act == "clean") and "정리 중…" or "정리", "mgclean", w, off) then
            UI.mg_wipe = nil
            CH.run_request("clean")
        end
        CH.ui_note("지워진 모드의 사본처럼 더는 쓰이지 않는 파일을 치웁니다. 치운 파일은 다음 정리 때 지워집니다.", w)
        -- 맨 아래: 모두 지우기 (한 번 누르면 '한 번 더 눌러 확인'으로 바뀐다)
        -- 필요한 높이: 구분선(1+9) + 빈 줄(9) + 버튼(줄 높이+10) = 줄 높이+29. 모자라면 칸에 스크롤 막대가 생긴다 (2026-12-18: 22 로 잡아 7 모자랐음)
        CH.ui_bottom(lh + 31)
        imgui.separator()
        pcall(imgui.spacing)
        do
            local asking = UI.mg_wipe == true
            local pushed = false
            if not asking and not off then pushed = pcall(imgui.push_style_color, 0, 0xFF8A9CFF) end
            local label = asking and "한 번 더 누르면 지웁니다" or "옷장이 만든 파일 모두 지우기"
            local c = wide(label, "mgwipe", w, off, nil, asking and 0xFF3030B0 or nil, asking and 0xFF4040D0 or nil)
            if pushed then pcall(imgui.pop_style_color, 1) end
            if imgui.is_item_hovered() then
                CH.tip("옷장을 제거하기 전에 쓰는 기능입니다.\n변환해 둔 외형·텍스처·미리보기 그림·목록을 모두 지웁니다. 원본 모드 파일과 설정(고른 외형·프리셋)은 지우지 않습니다.\n외형 켜기를 끄고 진행합니다. 다시 쓰려면 동기화를 하면 됩니다.")
            end
            if c then
                if asking then
                    UI.mg_wipe = nil
                    settings.enabled = false
                    save_settings()
                    pcall(restore_all); pcall(release_all_resources)
                    CH.run_request("remove")
                else
                    UI.mg_wipe = true
                end
            end
        end
    end, function()
        local w = CH.ui_w()
        -- 모드를 읽는 곳: 이름 | 어디 | 개수(오른쪽 끝)
        CH.ui_head("모드를 읽는 곳", nil, true)
        do
            local c1 = math.floor(CH.ui_maxw({ "Vortex", "Fluffy 모드 매니저", "옷장 Mods 폴더" }) + 24)
            local function srow(name, where, n)
                local p0 = nil
                if UI.no_cursor ~= true then pcall(function() local q = imgui.get_cursor_pos(); p0 = { x = q.x, y = q.y } end) end
                local cnt = tostring(n or 0) .. "개"
                CH.ui_label(name, c1, 0xFFFFFFFF, true)
                imgui.text_colored(CH.ui_cut(where, math.max(60, w - c1 - CH.ui_tw(cnt) - 16)), DIM)
                if p0 then
                    imgui.same_line()
                    pcall(imgui.set_cursor_pos, Vector2f.new(p0.x + w - CH.ui_tw(cnt), p0.y))
                    imgui.text(cnt)
                else
                    imgui.same_line(); imgui.text(cnt)
                end
            end
            srow("Vortex", "설치 기록에서 읽음", stats.by.vortex)
            srow("Fluffy 모드 매니저", "Games/MonsterHunterWilds/Mods", stats.by["local"])
            srow("옷장 Mods 폴더", "reframework/wardrobe_tool/Mods", stats.by.folder)
        end
        -- 게임 밖 관리 화면(Wardrobe Manager)의 바탕 화면 바로 가기
        if present and not busy then
            CH.ui_head("게임 밖에서 관리하기")
            CH.ui_note("게임을 켜지 않고도 바뀐 모드를 확인하고 동기화할 수 있습니다.", w)
            CH.ui_note("앱 위치: 게임 폴더의 reframework/wardrobe_tool/Wardrobe Manager.bat", w)
            if CH.ui_btn("바탕 화면에 바로 가기 만들기", "mgsc", 14, 5) then CH.run_request("shortcut") end
            if R.sc and st then
                if st.sc_id == R.sc.id then
                    imgui.text_colored(CH.ui_wrap(st.sc_ok == 1 and "바탕 화면에 'Wardrobe Manager' 를 만들었습니다. 게임을 끈 뒤에 쓰세요."
                        or "바로 가기를 만들지 못했습니다. wardrobe_tool 폴더의 Wardrobe Manager.bat 를 실행해 주세요.", w), st.sc_ok == 1 and 0xFF8FE38F or 0xFF66CCFF)
                elseif os.clock() - R.sc.t > 6 then
                    imgui.text_colored(CH.ui_wrap("바로 가기를 만들지 못했습니다. wardrobe_tool 폴더의 Wardrobe Manager.bat 를 실행해 주세요.", w), 0xFF66CCFF)
                end
            end
        end
        -- 번갈아 바탕이 깔리는 알림 줄: 종류(색 글자) | 내용
        local kw = math.floor(CH.ui_maxw({ "추가", "바뀜", "사라짐", "주의", "참고", "오류" }) + 14)
        local nrow = 0
        local function row(kind, color, text, extra)   -- extra: 같은 줄(띠) 안에 이어 그릴 것
            nrow = nrow + 1
            local key = nrow .. ":" .. math.floor(w) .. ":" .. tostring(settings.ui_font) .. ":" .. #text
            local x0, y0 = nil, nil
            pcall(function() x0, y0 = CH.ui_spos() end)
            if nrow % 2 == 1 and y0 and R.row_h[key] then CH.ui_band(x0 - 8, y0 - 2, w + 16, R.row_h[key]) end
            pcall(imgui.spacing)
            CH.ui_label(kind, kw, color, true)
            imgui.text(CH.ui_wrap(text, math.max(120, w - kw)))
            if extra then extra() end
            pcall(imgui.spacing)
            if y0 then pcall(function() local _, y1 = CH.ui_spos(); R.row_h[key] = y1 - y0 end) end
        end
        local foot = "동기화와 정리는 게임을 켠 채로 할 수 있습니다. 진행 중에는 외형을 바꿀 수 없고, 끝나면 목록이 자동으로 바뀝니다."
        if busy then
            -- 진행 중: 막대 + 지금 하는 것 + 도구가 찍은 글
            CH.ui_head((CH.RUN_ACT[act] or "작업") .. " 진행 중")
            local frac = (R.prog and R.prog.n and R.prog.n > 0) and math.max(0, math.min(1, R.prog.i / R.prog.n)) or 0
            do
                local pct = string.format("%d%%", math.floor(frac * 100 + 0.5))
                local bw = math.max(60, w - CH.ui_tw("100%") - 12)
                local x0, y0 = nil, nil
                pcall(function() x0, y0 = CH.ui_spos() end)
                if x0 and UI.no_drawline ~= true then
                    CH.ui_band(x0, y0 + 3, bw, 14, 0xFF36312F)
                    if frac > 0 then CH.ui_band(x0, y0 + 3, math.max(3, bw * frac), 14, 0xFFFA9642) end
                    pcall(function() local q = imgui.get_cursor_pos(); imgui.set_cursor_pos(Vector2f.new(q.x + bw + 12, q.y)) end)
                    imgui.text(pct)
                else
                    imgui.text(pct)
                end
            end
            pcall(imgui.spacing)
            if R.prog and R.prog.label and R.prog.label ~= "" then
                imgui.text(CH.ui_cut(R.prog.label, w))
            elseif R.sent then
                imgui.text_colored("요청을 보냈습니다…", DIM)
            end
            pcall(imgui.spacing)
            for _, ln in ipairs(R.log) do imgui.text_colored(CH.ui_cut(ln, w), DIM) end
            foot = "동기화 중에는 외형·피부·프리셋을 바꿀 수 없습니다. 게임은 계속 하셔도 됩니다. 새 외형은 끝난 뒤에 목록에 나옵니다."
        elseif not present then
            CH.ui_head("Wardrobe Runtime 을 찾지 못했습니다")
            imgui.text(CH.ui_wrap("동기화와 정리는 'Wardrobe Runtime' 이 있어야 합니다. 넥서스의 옷장 페이지 'Files' 탭에서 받아 모드 매니저로 설치한 뒤 게임을 다시 켜 주세요.", w))
            pcall(imgui.spacing)
            CH.ui_note("없어도 이미 목록에 있는 외형을 고르고 입는 기능은 그대로 동작합니다.", w)
        else
            -- 평소 / 끝난 뒤: 마지막 결과
            local last = (res and res.last) or nil            -- 동기화가 아닌 마지막 동작(정리·모두 지우기)의 결과
            local sync = (res and res.action == "sync") and res or nil
            local fresh = R.done and R.done_t and (os.clock() - R.done_t) < 600
            if CH.run_gated() then
                local g = CH.GATE_TEXT[R.hold]
                CH.ui_head(g[1])
                row("주의", 0xFF66CCFF, g[2])
            end
            if R.err then
                CH.ui_head("요청하지 못했습니다")
                row("오류", 0xFF8A9CFF, R.err)
            end
            if st and st.state == "failed" and st.action ~= "" and (st["end"] or 0) >= math.max((sync and sync.unix) or 0, (last and last.unix) or 0) - 2 then
                CH.ui_head((CH.RUN_ACT[st.action] or "작업") .. "이(가) 끝나지 못했습니다")
                row("오류", 0xFF8A9CFF, CH.RUN_NOTE[st.note] or ("도구가 문제를 알리고 끝났습니다 (" .. tostring(st.note) .. ")."))
                for _, ln in ipairs(R.log) do imgui.text_colored(CH.ui_cut(ln, w), DIM) end
            end
            if last and (not sync or (last.unix or 0) >= (sync.unix or 0)) then
                if last.action == "remove" then
                    CH.ui_head("모두 지웠습니다", CH.run_when(last.unix))
                    row("지움", 0xFF8FE38F, "파일 " .. tostring(last.removed_files or 0) .. "개를 지웠습니다. 이제 모드 매니저에서 옷장을 제거하면 됩니다. 계속 쓰려면 '동기화'를 누른 뒤 '외형 켜기'를 다시 켜 주세요.")
                else
                    CH.ui_head("정리 결과", CH.run_when(last.unix))
                    local t = "쓰지 않는 파일 " .. tostring(last.moved or 0) .. "개를 치웠습니다."
                    if type(last.purged) == "table" and (last.purged.n or 0) > 0 then t = t .. " 지난번에 치워 둔 " .. tostring(last.purged.n) .. "개(" .. CH.run_size(last.purged.bytes) .. ")는 지웠습니다." end
                    row("정리", 0xFF8FE38F, t)
                end
                for _, nt in ipairs(type(last.notes) == "table" and last.notes or {}) do
                    row(nt.k == "warn" and "주의" or "참고", nt.k == "warn" and 0xFF66CCFF or 0xFFFFD9A6, tostring(nt.t))
                end
            end
            if sync then
                local na = #(sync.added or {})
                local nu = #(sync.updated or {}) + #(sync.reconverted or {})
                local nr = #(sync.removed or {})
                CH.ui_head((fresh and R.done.action == "sync" and R.done.state == "done") and "동기화가 끝났습니다" or "마지막 동기화 결과",
                    CH.run_when(sync.unix) .. " · 새로 추가 " .. na .. " · 바뀜 " .. nu .. " · 사라짐 " .. nr)
                for _, a in ipairs(sync.added or {}) do row("추가", 0xFF8FE38F, tostring(a.label) .. " — 외형 " .. tostring(a.n) .. "개. 목록에 바로 나옵니다.") end
                for _, a in ipairs(sync.updated or {}) do row("바뀜", 0xFF66CCFF, tostring(a.label) .. " — 외형 " .. tostring(a.n) .. "개를 새 내용으로 바꿨습니다.") end
                -- 다시 변환한 모드 (2026-12-19): 많으면(4개 이상) 한 줄로 접고, 눌러서 펼친다. 피부 모드를 바꾸거나 변환 규칙이 바뀌면 수십 개가 되어
                -- 봐야 할 추가·오류·주의 줄이 밀려 내려가기 때문
                local rc = sync.reconverted or {}
                if #rc <= 3 then
                    for _, a in ipairs(rc) do row("바뀜", 0xFF66CCFF, tostring(a.label) .. " — 다시 변환했습니다.") end
                else
                    local open = UI.mg_rc_open == true
                    row("바뀜", 0xFF66CCFF, "모드 " .. #rc .. "개를 다시 변환했습니다. 모드 파일은 그대로이고, 옷장이 새로 변환했습니다.", function()
                        pcall(function() local q = imgui.get_cursor_pos(); imgui.set_cursor_pos(Vector2f.new(q.x + kw, q.y)) end)
                        if CH.ui_button((open and "▼ 접기" or "▶ 모드 목록") .. "##mgrc") then UI.mg_rc_open = not open end
                        if open then
                            for _, a in ipairs(rc) do
                                pcall(function() local q = imgui.get_cursor_pos(); imgui.set_cursor_pos(Vector2f.new(q.x + kw, q.y)) end)
                                imgui.text_colored(CH.ui_wrap(tostring(a.label), math.max(120, w - kw)), DIM)
                            end
                        end
                    end)
                end
                for _, a in ipairs(sync.deferred or {}) do row("바뀜", 0xFF66CCFF, tostring(a) .. " — 이번에 게임을 켠 뒤 불러온 적이 있어 이번에는 바꾸지 않았습니다. 다음에 게임을 켜면 옷장이 마저 동기화합니다.") end
                for _, a in ipairs(sync.removed or {}) do row("사라짐", DIM, tostring(a) .. " — 모드가 없어져 목록에서 뺐습니다.") end
                for _, a in ipairs(sync.failed or {}) do row("오류", 0xFF8A9CFF, tostring(a) .. " — 변환하지 못했습니다.") end
                for _, nt in ipairs(type(sync.notes) == "table" and sync.notes or {}) do
                    row(nt.k == "warn" and "주의" or "참고", nt.k == "warn" and 0xFF66CCFF or 0xFFFFD9A6, tostring(nt.t))
                end
                if nrow == 0 then CH.ui_note("바뀐 것이 없습니다.", w) end
            elseif not last and not R.err then
                CH.ui_head("마지막 동기화 결과")
                CH.ui_note("이 화면에서 동기화한 적이 아직 없습니다. '동기화'를 누르면 여기에 결과가 나옵니다.", w)
            end
        end
        CH.ui_bottom_note(foot, w)
    end)
end
-- ===== 피부 탭의 네 번째 칸: 텍스처 애드온 (시안 SkinC1, 2026-12-18) =====
-- key = settings.item_skin 의 자리("*" = 기본 피부, 그 밖에는 외형 id). disabled = '기본 피부를 따름' 상태(흐리게 막음)
function CH.addon_hover(ad)
    if ad.preview then CH.pv_hover(ad) end
    local names = {}
    for _, rest in ipairs(ad.files or {}) do names[#names + 1] = tostring(rest):match("([^/]+)$") or tostring(rest) end
    local tip = tostring(ad.name) .. "\n" .. tostring(ad.group or "")
    tip = tip .. "\n\n바꾸는 텍스처: " .. table.concat(names, ", ")
    if ad.base and ad.base ~= "" then tip = tip .. "\n끄면 쓰는 것: " .. tostring(ad.base) .. " 의 같은 이름 텍스처" end
    if ad.mods then tip = tip .. "\n이 텍스처를 쓰는 외형 모드: " .. tostring(ad.mods) .. "개 (마지막 동기화 기준)" end
    CH.tip(tip)
end
function CH.addon_foot()
    local lib = CH.addon_lib or {}
    if #lib == 0 then return nil end
    local cnt, best, bn = {}, nil, 0
    for _, ad in ipairs(lib) do
        local b = tostring(ad.base or "")
        if b ~= "" then
            cnt[b] = (cnt[b] or 0) + 1
            if cnt[b] > bn then best, bn = b, cnt[b] end
        end
    end
    return "애드온은 그 텍스처를 쓰는 외형에만 적용됩니다. 끄면 " .. (best and (best .. "의 기본 텍스처") or "기본 텍스처") .. "를 씁니다. 모드 매니저에 무엇이 켜져 있는지는 보지 않습니다."
end
function CH.addon_column(colw, hcol, key, disabled, can_disable)
    local UI = CH.ui
    local DIM = 0xFFB0A7A3
    local lh = CH.ui_lh()
    CH.ui_child("wd_skca", colw, hcol, function()
        imgui.text_colored("애드온", 0xFFFFD9A6)
        if CH.ui_tw("애드온") + 12 + CH.ui_tw("여러 개") <= colw then
            imgui.same_line()
            imgui.text_colored("여러 개", DIM)
        end
        imgui.separator()
        pcall(imgui.spacing)
        local lib = CH.addon_lib or {}
        if #lib == 0 then
            CH.ui_note("고를 수 있는 애드온이 없습니다 (동기화가 찾은 것이 없음).", colw)
            pcall(imgui.spacing)
            return
        end
        local dis = false
        if disabled and can_disable then
            dis = pcall(imgui.begin_disabled, true)
            if not dis then UI.no_disable = true end
        end
        local okc, ec = pcall(function()
            local cur = CH.skin_pick(key)
            local inh = CH.skin_inherit_from
            if inh and inh.key == key and CH.skin_empty(cur) then cur = inh.v end
            local on = ((not disabled) and type(cur) == "table" and type(cur.a) == "table") and cur.a or {}
            -- 여러 개 켤 수 있는 것은 모드별로, 같은 파일을 바꾸는 것끼리는 '하나만' 묶음으로 나눈다 (묶음은 동기화가 파일 내용으로 정해 둔 것)
            local groups, gorder, sets, sorder = {}, {}, {}, {}
            for _, ad in ipairs(lib) do
                if ad.set then
                    local sk = tostring(ad.set)
                    if not sets[sk] then sets[sk] = {}; sorder[#sorder + 1] = sk end
                    table.insert(sets[sk], ad)
                else
                    local g = tostring(ad.group or "")
                    if not groups[g] then groups[g] = {}; gorder[#gorder + 1] = g end
                    table.insert(groups[g], ad)
                end
            end
            local nhead = 0
            local function ghead(t)
                nhead = nhead + 1
                if nhead > 1 then CH.ui_gap(5) end   -- 머리글 위를 살짝 띄운다 (첫 머리글은 칸 제목 밑줄 바로 아래라 그대로)
                local k = CH.ui_shrink_push(0.85)
                imgui.text_colored(CH.ui_cut(t ~= "" and t or "(모드 이름 없음)", colw - 4), DIM)
                CH.ui_font_pop(k)
            end
            for _, g in ipairs(gorder) do
                ghead(g)
                for _, ad in ipairs(groups[g]) do
                    local ch, v = CH.ui_check(tostring(ad.name), "ta" .. ad.id, on[ad.id] == true, colw - 8)
                    if imgui.is_item_hovered() then CH.addon_hover(ad) end
                    if ch and not disabled then
                        CH.addon_set(key, ad.id, v == true)
                        save_settings()
                    end
                end
            end
            for _, sk in ipairs(sorder) do
                local list = sets[sk]
                ghead(tostring(list[1].group or "") .. " · 하나만")
                -- 버튼 글자: 묶음 안 이름들의 앞쪽 같은 부분 + 흐린 '끔'. 고른 것이 있으면 그 이름.
                local pre = tostring(list[1].name)
                for _, ad in ipairs(list) do
                    local nm = tostring(ad.name)
                    local n = 0
                    while n < #pre and n < #nm and pre:byte(n + 1) == nm:byte(n + 1) do n = n + 1 end
                    pre = pre:sub(1, n)
                end
                while #pre > 0 and not utf8.len(pre) do pre = pre:sub(1, #pre - 1) end
                pre = pre:gsub("%s+$", "")
                if #pre < 3 then pre = "고르기" end
                local chosen = nil
                for _, ad in ipairs(list) do if on[ad.id] then chosen = ad end end
                local text, tag = chosen and tostring(chosen.name) or pre, (not chosen) and "끔" or nil
                local clicked = false
                if UI.no_cursor == true then
                    clicked = CH.ui_button(CH.ui_cut(text .. (tag and (" " .. tag) or ""), math.max(40, colw - 44)) .. " ▼##tas" .. sk, -1)
                else
                    local p0 = nil
                    pcall(function() local q = imgui.get_cursor_pos(); p0 = { x = q.x, y = q.y } end)
                    clicked = CH.ui_button("##tas" .. sk, -1, nil, lh + 10)
                    if p0 then
                        local p1 = nil
                        pcall(function() local q = imgui.get_cursor_pos(); p1 = Vector2f.new(q.x, q.y) end)
                        pcall(function()
                            local aw = CH.ui_tw("▼")
                            local room = math.max(40, colw - 34 - aw - (tag and (CH.ui_tw(tag) + 8) or 0))
                            local txt, k = CH.ui_fit_begin(text, room)
                            imgui.set_cursor_pos(Vector2f.new(p0.x + 10, p0.y + 5))
                            pcall(imgui.text_colored, txt, 0xFFFFFFFF)
                            local tw = CH.ui_tw(txt)
                            CH.ui_font_pop(k)
                            if tag then
                                imgui.set_cursor_pos(Vector2f.new(p0.x + 10 + tw + 8, p0.y + 5))
                                pcall(imgui.text_colored, tag, DIM)
                            end
                            imgui.set_cursor_pos(Vector2f.new(p0.x + colw - 26 - aw, p0.y + 5))
                            pcall(imgui.text_colored, "▼", DIM)
                        end)
                        if p1 then pcall(imgui.set_cursor_pos, p1) end
                    end
                end
                if chosen and imgui.is_item_hovered() then CH.addon_hover(chosen) end
                if clicked and not disabled then imgui.open_popup("wd_tas" .. sk) end
                if imgui.begin_popup("wd_tas" .. sk) then
                    CH.pv_rect()
                    if imgui.menu_item("끔##tas0" .. sk, "", chosen == nil, true) then
                        if chosen then CH.addon_set(key, chosen.id, false); save_settings() end
                    end
                    for _, ad in ipairs(list) do
                        if imgui.menu_item(tostring(ad.name) .. "##tasm" .. ad.id, "", on[ad.id] == true, true) then
                            CH.addon_set(key, ad.id, true)
                            save_settings()
                        end
                        if imgui.is_item_hovered() then CH.addon_hover(ad) end
                    end
                    imgui.end_popup()
                end
            end
        end)
        if dis then pcall(imgui.end_disabled) end
        pcall(imgui.spacing)
        if not okc then error(ec, 0) end
    end, false)
end
local function draw_window()
    local UI = CH.ui
    pcall(function()
        local p, z = imgui.get_window_pos(), imgui.get_window_size()
        UI.win_x, UI.win_y, UI.win_w, UI.win_h = p.x, p.y, z.x, z.y
    end)
    load_skins(catalog_msg)
    -- 끌어서 바꾸는 값(너비·크기)은 손을 뗀 뒤 한 번만 저장한다
    if UI.save_at and os.clock() > UI.save_at then UI.save_at = nil; save_settings() end
    -- 맨 위 줄(외형 켜기·캐릭터·복사)과 탭은 다른 글자보다 조금 크게 (1.15배). 탭을 그린 뒤 되돌린다.
    local top_ok, top_fk = pcall(CH.ui_font_push, math.floor((tonumber(settings.ui_font) or 14) * 1.15 + 0.5))
    -- 맨 위 줄에 놓일 것들의 너비를 미리 더해 보고, 창 너비를 넘으면 그 줄만 글자를 줄인다 (탭을 그리기 전에 되돌림)
    local top_shrink = 0
    pcall(function()
        local st0 = last_status.paused and "(장비 화면: 원래 외형으로 보는 중)" or (CH.run.hold == "ext" and "(게임 밖에서 작업 중)" or CH.run_gated() and "(게임 업데이트됨: 동기화 필요)" or last_status.startup_wait and "(게임 로딩 대기 중...)" or "")
        local lh0 = CH.ui_lh()
        local need = (lh0 + 4) + 4 + CH.ui_tw("외형 켜기") + 8 + CH.ui_tw(st0)
        local curc = CH.rt.id and type(settings.chars) == "table" and settings.chars[CH.rt.id]
        if curc then
            need = need + 8 + CH.ui_tw("   캐릭터: " .. tostring(curc.name or "?") .. (curc.slot and string.format(" (슬롯 %d)", curc.slot + 1) or ""))
            need = need + 8 + CH.ui_tw("외형 복사") + 12
            if type(settings.clip) == "table" then need = need + 8 + CH.ui_tw("붙여넣기 ← " .. tostring(settings.clip.from or "?")) + 12 end
            local others = 0
            for cid, pc in pairs(settings.chars) do if cid ~= CH.rt.id and type(pc) == "table" then others = others + 1 end end
            if others > 0 then need = need + 8 + CH.ui_tw("가져오기") + 12 end
        end
        local ws, cp = imgui.get_window_size(), imgui.get_cursor_pos()
        local avail = ws.x - cp.x * 2
        if need > avail then top_shrink = CH.ui_shrink_push(CH.ui_fit_scale(need, avail)) end
    end)
    -- 동기화·정리 중에는 맨 위 줄(외형 켜기·복사·붙여넣기·가져오기)도 잠근다
    local top_lock = CH.run_busy() and imgui.begin_disabled ~= nil and pcall(imgui.begin_disabled, true)
    local ch, v = imgui.checkbox("외형 켜기", settings.enabled)
    if ch and not CH.run_busy() then settings.enabled = v; save_settings() end
    imgui.same_line()
    imgui.text(last_status.paused and "(장비 화면: 원래 외형으로 보는 중)" or (CH.run.hold == "ext" and "(게임 밖에서 작업 중)" or CH.run_gated() and "(게임 업데이트됨: 동기화 필요)" or last_status.startup_wait and "(게임 로딩 대기 중...)" or ""))
    if not last_status.player then
        imgui.text_colored("헌터를 찾는 중... (게임에 들어가면 적용됩니다)", 0xFF00CCFF)
    elseif last_status.sex == "m" and settings.male == false then
        imgui.text_colored("남성 헌터 지원이 꺼져 있습니다 (settings.male)", 0xFF0000FF)
    elseif last_status.sex == "m" then
        imgui.text_colored("남성 캐릭터는 따로 테스트를 진행하지 않았습니다. 문제가 생기면 제보 바랍니다.", 0xFF00CCFF)
    end
    -- 캐릭터별 외형: 지금 캐릭터 표시 + 복사/붙여넣기
    do
        local cc = last_status.char
        local cur = CH.rt.id and type(settings.chars) == "table" and settings.chars[CH.rt.id]
        local function label(p) return (p.name or "?") .. (p.slot and string.format(" (슬롯 %d)", p.slot + 1) or "") end
        if cur then
            imgui.same_line()
            imgui.text_colored("   캐릭터: " .. label(cur), 0xFFB0A7A3)
            if imgui.is_item_hovered() then CH.tip("외형은 캐릭터마다 따로 저장됩니다") end
            imgui.same_line()
            if imgui.button("외형 복사##chcopy") then
                settings.clip = { sel = CH.deep(settings.sel), addons = CH.deep(settings.addons), item_skin = CH.deep(settings.item_skin), hair = CH.deep(settings.hair), from = label(cur) }
                save_settings()
            end
            if type(settings.clip) == "table" then
                imgui.same_line()
                if imgui.button("붙여넣기 ← " .. tostring(settings.clip.from or "?") .. "##chpaste") then CH.take(settings.clip) end
                if imgui.is_item_hovered() then CH.tip("복사해 둔 외형 구성(부위별 외형·애드온·피부 고르기·머리카락 숨김)을 지금 캐릭터에 덮어씁니다.\n피부 톤 보정은 캐릭터 얼굴에 맞춘 값이라 옮기지 않습니다.") end
            end
            local others = {}
            for cid, p in pairs(settings.chars) do if cid ~= CH.rt.id and type(p) == "table" then others[#others + 1] = p end end
            if #others > 0 then
                table.sort(others, function(x, y) return (x.slot or 99) < (y.slot or 99) end)
                imgui.same_line()
                if imgui.button("가져오기##chfrom") then imgui.open_popup("wd_chfrom") end
                if imgui.is_item_hovered() then CH.tip("다른 캐릭터의 외형 구성을 지금 캐릭터로 가져옵니다") end
                if imgui.begin_popup("wd_chfrom") then
                    for i, p in ipairs(others) do
                        if imgui.menu_item(label(p) .. "##chf" .. i, "", false, true) then CH.take(p) end
                    end
                    imgui.end_popup()
                end
            end
        elseif cc and not cc.id then
            imgui.same_line()
            imgui.text_colored("   캐릭터: (확인 중)", 0xFFB0A7A3)
        end
    end
    if top_lock then pcall(imgui.end_disabled) end
    CH.ui_font_pop(top_shrink)
    pcall(imgui.spacing)
    do
        local defs = { { "look", "외형" }, { "skin", "피부" }, { "preset", "프리셋" }, { "manage", "관리" }, { "set", "설정" }, { "help", "도움말" } }
        if settings.show_debug ~= false then defs[#defs + 1] = { "debug", "문제 해결" } end
        CH.ui_tabs(defs)
    end
    if top_ok then CH.ui_font_pop(top_fk) end
    -- 동기화·정리가 돌고 있는 동안에는 외형·피부·프리셋 탭 대신 안내만 보여 준다 (바꾸지 못하게)
    if CH.run_busy() and (UI.tab == "look" or UI.tab == "skin" or UI.tab == "preset") then CH.run_lock_notice() return end
    if CH.run_gated() and (UI.tab == "look" or UI.tab == "skin" or UI.tab == "preset") then CH.run_gate_notice() return end
    if UI.tab == "manage" then CH.manage_tab() return end
    if UI.tab == "look" then
    -- 세트 적용: 한 외형 모드 세트의 부위별 첫 외형을 한 번에 고른다 (부위마다 외형을 하나씩 고르는 것과 같은 길 = select_item)
    do
        -- 자주 쓰는 버튼이라 보통 버튼의 1.2배 크기로 (글자 크기를 재서 계산. 잴 수 없으면 글자 크기 설정으로 어림)
        local fsb = tonumber(settings.ui_font) or 14
        local tw, th = fsb * 4.6, fsb + 2
        if UI.no_calc ~= true then
            local okc, sz = pcall(imgui.calc_text_size, "세트 적용")
            if okc and sz and sz.x and sz.x > 0 then tw, th = sz.x, sz.y else UI.no_calc = true end
        end
        UI.setbtn_h = math.floor((th + 7) * 1.2)
        if CH.ui_button("세트 적용##setbtn", math.floor((tw + 10) * 1.2), 0xFF6E5036, UI.setbtn_h, 0xFF86633F) then UI.pk_set = nil; imgui.open_popup("wd_set") end
    end
    if imgui.is_item_hovered() then CH.tip("외형 모드 세트 하나를 골라 부위별 첫 번째 외형을 한 번에 고릅니다.\n부위마다 외형을 하나씩 고르는 것과 같습니다 (모드가 꼭 켜게 만든 애드온은 자동으로 켜짐).") end
    -- (2026-12-19 사용자) '세트에 없는 부위는 원래 외형으로'는 세트 적용에 딸린 옵션이라 버튼 바로 옆에 둔다 (버튼 높이의 가운데에 맞춤)
    imgui.same_line()
    pcall(function()
        local q = imgui.get_cursor_pos()
        imgui.set_cursor_pos(Vector2f.new(q.x + 8, q.y + math.max(0, ((UI.setbtn_h or 0) - CH.ui_lh()) / 2)))
    end)
    do
        local cs, sv = imgui.checkbox("세트에 없는 부위는 원래 외형으로##setclear", settings.set_clear_missing == true)
        if cs then settings.set_clear_missing = sv; save_settings() end
        if imgui.is_item_hovered() then CH.tip("'세트 적용'을 할 때, 그 세트에 없는 부위는 원래 외형(씌우지 않음)으로 돌립니다") end
    end
    -- 세트 적용 창 (시안 MPickB1): 크기·자리를 정하고 연다
    CH.pk_place(820, 590)
    local wp_set = CH.pk_pad_push()
    local open_set = imgui.begin_popup("wd_set")
    CH.pk_pop(wp_set)
    if open_set then
        CH.pk_dim()
        CH.pv_rect()
        local okp, ep = pcall(CH.set_window)
        imgui.end_popup()
        if not okp then error(ep, 0) end
    end
    pcall(imgui.spacing)
    do
        -- 왼쪽: 부위 목록 / 오른쪽: 고른 부위의 설정. 높이는 창에 남은 자리에 맞춘다.
        local hh = 330
        pcall(function()
            local ws, cp = imgui.get_window_size(), imgui.get_cursor_pos()
            -- 칸 아래에는 '몇 부위 적용됨' 한 줄이 들어간다: 그 줄 높이 + 줄 사이 + 창 아래 여백만큼 남긴다
            local lh1 = CH.ui_lh()
            if ws and cp then hh = math.max(220, ws.y - cp.y - math.max(44, lh1 + 10 + (UI.win_pad and 14 or 6))) end
        end)
        -- (2026-12-18: 다른 탭처럼 칸 가장자리에서 띄운다 — 안쪽 여백만)
        local made = CH.ui_child("wd_pl", math.max(180, tonumber(settings.ui_list_w) or 320), hh, function()
            imgui.text_colored(CH.ui_wrap("부위를 누르면 오른쪽에 그 부위의 설정이 나옵니다", math.max(120, (tonumber(settings.ui_list_w) or 320) - 28)), 0xFFB0A7A3)
            for _, p in ipairs(PART_ORDER) do draw_part_row(p, "list") end
            -- 부위 줄은 커서를 옮겨 다음 줄 자리를 잡으므로, 칸이 끝나기 전에 항목을 하나 넣어야 한다
            -- (2026-12-19: 세트 옵션을 버튼 옆으로 옮기며 뒤에 남은 항목이 없어져 ImGui 경고 'SetCursorPos ... extend window' 가 뜸)
            pcall(imgui.spacing)
        end, true, "pad")
        if made then imgui.same_line() else imgui.separator() end
        CH.ui_child("wd_pd", 0, hh, CH.pd_body(hh), true, "pad", 8 + 16)   -- 8 = 스크롤 막대 없음, 16 = 휠 스크롤 없음 (안쪽 칸이 스크롤)
    end
    do
        local na = 0
        for p = 1, 5 do local stp = last_status.parts and last_status.parts[p]; if stp and stp.applied then na = na + 1 end end
        if CH.pair and CH.pair.load_long then
            imgui.text_colored("게임이 부위를 다시 만들다가 멈췄습니다. 게임을 다시 시작하면 풀립니다.", 0xFF00CCFF)
        end
        if CH.pair and CH.pair.stuck then
            imgui.text_colored("게임의 '부위 다시 만들기'가 멈춰 있습니다. 예전 방식으로 보여 주는 중이며, 게임을 다시 시작하면 풀립니다.", 0xFF00CCFF)
        end
        imgui.text_colored(na > 0 and string.format("%d부위 적용됨", na) or "적용된 외형 없음", na > 0 and 0xFF8ADC7D or 0xFFB0A7A3)
    end
    end   -- 외형 탭
    -- ===== 피부 탭 (2026-12-18, 시안 'B 수정' 그대로): 왼쪽 = 기본 / 부위별 / 보정, 오른쪽 = 고른 대상의 바탕·색 옵션·광택 옵션 세 칸 (또는 피부 톤) =====
    if UI.tab == "skin" then
        local DIM = 0xFFB0A7A3
        local fs = tonumber(settings.ui_font) or 14
        local lh = CH.ui_lh()
        settings.item_skin = type(settings.item_skin) == "table" and settings.item_skin or {}
        load_skins(catalog_msg)
        local has_skins = #skin_lib > 0 or (CH.addon_lib ~= nil and #CH.addon_lib > 0)
        local fixed = settings.item_skin["!"] == true
        -- 부위별 줄에 나올 것: 지금 고른 외형 중 몸 피부를 쓰는 것
        local parts = {}
        for _, p in ipairs(PART_ORDER) do
            local it = items_by_id[settings.sel[tostring(p)] or ""]
            if it and item_uses_skin(it) then parts[#parts + 1] = { p = p, it = it } end
        end
        local sel = UI.skin_sel or "def"
        if type(sel) == "number" then
            local okp = false
            for _, r in ipairs(parts) do if r.p == sel then okp = true end end
            if not okp or fixed then sel = "def" end
        end
        if not has_skins and sel ~= "face" then sel = "tone" end
        UI.skin_sel = sel
        local can_disable = imgui.begin_disabled ~= nil and imgui.end_disabled ~= nil and UI.no_disable ~= true
        local lw = math.max(180, tonumber(settings.ui_list_w) or 320)
        -- 피부 톤 설정 (오른쪽 칸에 '피부 톤'을 골랐을 때)
        local function tone_ui(w)
            local t = settings.skin_tone
            local changed = false
            -- 막대와 입력 칸은 너무 길어지지 않게 너비를 정해 둔다 (아래 설명 글은 칸 너비 전부)
            local wfull = w
            w = math.min(w, math.floor(fs * 34))
            local c0, on = imgui.checkbox("사용##tone", t.on == true)
            if c0 then t.on = on; changed = true end
            local ca, av = CH.ui_check("씌우지 않은 부위(착용 방어구 그대로)에도 적용", "toneall", t.all == true, w)
            if ca then t.all = av; changed = true end
            local lw2 = math.floor(CH.ui_maxw({ "적용 강도", "밝기", "피부 색" }) + 16)
            local vw = math.floor(CH.ui_tw("0.00") + 14)
            local function sl(label, key, lo, hi)
                CH.ui_label(label, lw2)
                pcall(imgui.set_next_item_width, math.max(80, w - lw2 - vw))
                local c, v = imgui.slider_float("##tone" .. key, t[key] or 1.0, lo, hi, " ")
                if c then t[key] = v; changed = true end
                imgui.same_line()
                imgui.text_colored(string.format("%.2f", t[key] or 1.0), DIM)
            end
            sl("적용 강도", "s", 0.0, 1.0)
            sl("밝기", "v", 0.5, 2.0)
            -- 색: 흰색 = 원래 색, 고른 색으로 물들임 (색 칸을 누르면 고르는 창이 열림)
            do
                local col = Vector3f.new(math.min(1, t.r or 1), math.min(1, t.g or 1), math.min(1, t.b or 1))
                local wbtn = math.floor(CH.ui_tw("흰색으로") + 24)
                CH.ui_label("피부 색", lw2)
                pcall(imgui.set_next_item_width, math.max(120, math.min(fs * 16, w - lw2 - wbtn - 12)))
                local okp, cc, nv = pcall(imgui.color_edit3, "##tonepick", col)
                if not okp then okp, cc, nv = pcall(imgui.color_picker3, "##tonepick", col) end
                if okp and cc and nv then t.r, t.g, t.b = nv.x, nv.y, nv.z; changed = true end
                imgui.same_line()
                if imgui.button("흰색으로##tone") then t.r, t.g, t.b = 1.0, 1.0, 1.0; changed = true end
            end
            -- 두 점 맞추기: 화면에서 얼굴/몸 피부 색을 찍어(스포이드 도구) 넣으면 비율로 자동 계산
            -- (2026-12-18 사용자 결정: 바깥 도구로 색을 읽어 와야 해서 쓰기 번거로움 → 기능은 두고 화면에서만 뺌. settings.tone_fit_ui = true 면 다시 보임)
            if settings.tone_fit_ui == true then
            for _ = 1, 3 do pcall(imgui.spacing) end
            imgui.text("두 색으로 자동 맞추기")
            CH.ui_note("목 근처 얼굴 피부와 가슴 위쪽 몸 피부를 화면 스포이드로 찍어 #RRGGBB 로 넣습니다.", w)
            do
                local hw = math.floor(CH.ui_maxw({ "얼굴 색", "몸 색" }) + 16)
                CH.ui_label("얼굴 색", hw)
                pcall(imgui.set_next_item_width, math.floor(fs * 9))
                local _, fh = imgui.input_text("##tonefh", tone_face_hex); tone_face_hex = fh
                CH.ui_label("몸 색", hw)
                pcall(imgui.set_next_item_width, math.floor(fs * 9))
                local _, bh = imgui.input_text("##tonebh", tone_body_hex); tone_body_hex = bh
            end
            local function lin(hex)
                local h = tostring(hex or ""):gsub("[^%x]", "")
                if #h ~= 6 then return nil end
                local function c(i) return math.max(1, tonumber(h:sub(i, i + 1), 16)) / 255 end
                return { c(1) ^ 2.2, c(3) ^ 2.2, c(5) ^ 2.2 }
            end
            if CH.ui_button("맞추기##tonefit", nil, 0xFF6E5036, nil, 0xFF86633F) then
                local fa, bo = lin(tone_face_hex), lin(tone_body_hex)
                if fa and bo then
                    local cur = tone_mul() or { 1, 1, 1 }     -- 몸 색은 현재 보정이 들어간 상태로 찍힌 값
                    local m = { cur[1] * fa[1] / bo[1], cur[2] * fa[2] / bo[2], cur[3] * fa[3] / bo[3] }
                    local v = math.min(2.0, math.max(0.5, math.max(m[1], m[2], m[3])))
                    t.on, t.s, t.v = true, 1.0, v
                    t.r, t.g, t.b = math.min(1, m[1] / v), math.min(1, m[2] / v), math.min(1, m[3] / v)
                    tone_fit_msg = string.format("적용: 밝기 %.2f, 색 %.2f / %.2f / %.2f", t.v, t.r, t.g, t.b)
                    changed = true
                else
                    tone_fit_msg = "색 값을 #RRGGBB 형식으로 두 칸 모두 넣어 주세요"
                end
            end
            imgui.same_line()
            else
                pcall(imgui.spacing)
            end   -- 두 색으로 자동 맞추기 (화면에서 뺌)
            if imgui.button("초기화##tone") then t.s, t.v, t.r, t.g, t.b = 1.0, 1.0, 1.0, 1.0, 1.0; changed = true end
            if imgui.is_item_hovered() then CH.tip("적용 강도·밝기·색을 처음 값으로 되돌립니다") end
            if settings.tone_fit_ui == true and tone_fit_msg ~= "" then CH.ui_note(tone_fit_msg, w) end
            CH.ui_bottom_note("고른 피부(바탕·옵션)와 상관없이, 씌운 외형의 몸 피부 전체에 적용됩니다. 얼굴·목은 바뀌지 않습니다.", wfull)
            if changed then save_settings() end
        end
        CH.ui_split("wd_sk", lw, function()
            local w = CH.ui_w()
            -- 구역 머리글: 색 글자 + (자리가 되면 옆에, 안 되면 아래 줄에) 흐린 설명 + 밑줄
            local function lhead(title, note, first)
                if not first then for _ = 1, 2 do pcall(imgui.spacing) end end
                imgui.text_colored(title, 0xFFFFD9A6)
                if note then
                    if CH.ui_tw(title) + 12 + CH.ui_tw(note) <= w then
                        imgui.same_line()
                        imgui.text_colored(note, DIM)
                    else
                        CH.ui_note(note, w)
                    end
                end
                imgui.separator()
                pcall(imgui.spacing)
            end
            -- (2026-12-20 사용자, 시안 FaceA·FaceB) 얼굴: 기본 아래, 부위별 위
            local function face_left()
                lhead("얼굴", "모든 외형에 같음")
                local fe = settings.face_skin and CH.face_by_code and CH.face_by_code[settings.face_skin]
                if CH.ui_row2("skface", "얼굴 피부", fe and CH.skin_name(fe) or "원래 피부", sel == "face", lw) then UI.skin_sel = "face" end
            end
            lhead("기본", "따로 고르지 않은 외형에 쓰는 피부", true)
            if not has_skins then
                CH.ui_note("고를 수 있는 몸 피부가 없습니다 (동기화가 찾은 피부 모드가 없음).", w)
                face_left()
            else
                if CH.ui_row2("skdef", "기본 피부", CH.skin_summary(CH.skin_pick("*"), "원래 피부"), sel == "def", lw) then UI.skin_sel = "def" end
                local chf, vf = CH.ui_check("기본 피부로 고정", "skinfix", fixed, w, "모든 외형에 같은 피부",
                    "켜면 몸 피부를 쓰는 모든 외형에 기본 피부의 조합(바탕·옵션)만 씁니다.\n모드가 지정한 전용 피부와 부위별로 골라 둔 피부는 쓰지 않습니다.\n부위별 선택은 지워지지 않고, 고정을 풀면 다시 적용됩니다.")
                if chf then settings.item_skin["!"] = vf and true or nil; save_settings() end
                face_left()
                lhead("부위별", "외형마다 따로 고름")
                if #parts == 0 then CH.ui_note("지금 고른 외형 중 몸 피부를 쓰는 것이 없습니다.", w) end
                -- 고정 중에는 부위별 줄을 흐리게 막는다
                local dis = false
                if fixed and can_disable then
                    dis = pcall(imgui.begin_disabled, true)
                    if not dis then UI.no_disable = true end
                end
                local okr, er = pcall(function()
                    for _, r in ipairs(parts) do
                        local sub = CH.skin_summary(CH.skin_pick(r.it.id), "따로 고르지 않음")
                        if CH.ui_row2("skp" .. r.p, PART_NAMES[r.p], sub, sel == r.p, lw, { [r.p] = true }) and not fixed then UI.skin_sel = r.p end
                    end
                end)
                if dis then pcall(imgui.end_disabled) end
                if not okr then error(er, 0) end
                if fixed then CH.ui_note("고정 중에는 부위별 선택을 쓰지 않습니다. 선택은 지워지지 않고, 고정을 풀면 다시 적용됩니다.", w) end
            end
            -- 맨 아래: 보정 (피부 톤)
            CH.ui_bottom(lh * 3 + 58)
            lhead("보정", nil, true)
            local tn = settings.skin_tone
            local tsub = (tn.on == true) and string.format("밝기 %.2f · 강도 %.2f", tn.v or 1.0, tn.s or 1.0) or "사용 안 함"
            if CH.ui_row2("sktone", "피부 톤", tsub, sel == "tone", lw) then UI.skin_sel = "tone" end
            pcall(imgui.spacing)
        end, function()
            local w = CH.ui_w()
            if sel == "face" then
                CH.face_ui(w, lh)
                return
            end
            if sel == "tone" then
                CH.ui_big("피부 톤")
                if CH.ui_tw("피부 톤") * 1.45 + 14 + CH.ui_tw("몸 피부를 얼굴 톤에 맞추기") <= w then imgui.same_line() end
                imgui.text_colored("몸 피부를 얼굴 톤에 맞추기", DIM)
                pcall(imgui.spacing)
                tone_ui(w)
                return
            end
            local is_def = sel == "def"
            local it = nil
            if not is_def then for _, r in ipairs(parts) do if r.p == sel then it = r.it end end end
            if not is_def and not it then return end
            local key = is_def and "*" or it.id
            local cur = CH.skin_pick(key)
            -- 제목 + 흐린 설명
            do
                local title = is_def and "기본 피부" or PART_NAMES[sel]
                local note = is_def and "외형마다 따로 고르지 않았을 때 쓰는 피부" or tostring(it.name or it.id)
                CH.ui_big(title)
                if CH.ui_tw(title) * 1.45 + 14 + CH.ui_tw(note) <= w then
                    imgui.same_line()
                    imgui.text_colored(note, DIM)
                else
                    CH.ui_note(note, w)
                end
                pcall(imgui.spacing)
            end
            -- 피부를 종류별로 나눈다 (들고 있는 그림으로: 두 장 다 = 바탕, 색 그림만 = 색 옵션, 광택 그림만 = 광택 옵션)
            local lists = { base = {}, color = {}, gloss = {} }
            for _, sk in ipairs(skin_lib) do
                local k = CH.skin_kind(sk)
                if k and lists[k] then table.insert(lists[k], sk) end
            end
            for _, l in pairs(lists) do
                table.sort(l, function(a, b)
                    local ga, gb = CH.skin_group(a):lower(), CH.skin_group(b):lower()
                    if ga ~= gb then return ga < gb end
                    return CH.skin_name(a):lower() < CH.skin_name(b):lower()
                end)
            end
            -- 부위: 이 외형에 따로 고른 것이 없으면 '기본 피부를 따름' 상태 → 옵션 두 칸은 흐리게 막는다
            local follow = (not is_def) and CH.skin_empty(cur)
            -- (2026-12-20 사용자) 견줄 바탕 = 이 외형에 실제로 쓰이는 바탕. '따로 고르지 않음'이면 기본 피부가 씌워지는 외형만 기본 피부의 바탕,
            -- 아니면(모드가 정한 피부·같은 모드의 피부, 또는 기본 피부가 비어 있음) 그 외형의 원래 피부. 따로 골랐는데 바탕이 '원래 피부'여도 원래 피부.
            local dv0 = CH.skin_pick("*")
            local o_sk, uses_def = nil, false
            if not is_def then
                local _, by0, sk0 = CH.skin_orig(it, item_uses_skin(it))
                o_sk = sk0
                uses_def = follow and not CH.skin_empty(dv0) and (by0 == "snap" or by0 == "art")
            end
            -- 칸에 '골라져 있음'으로 보일 값: 따로 고르지 않았으면 실제로 쓰이는 것 (기본 피부가 씌워지면 기본 피부, 아니면 없음)
            local view = cur
            if follow then view = uses_def and dv0 or {} end
            -- '따로 고르지 않음'에서 옵션·애드온을 고르면 지금 쓰이는 것을 이어받는다 (기본 피부가 씌워지는 외형이면 기본 피부를 옮겨 온 뒤 바꿈)
            CH.skin_inherit_from = (follow and uses_def) and { key = it.id, v = dv0 } or nil
            -- (2026-12-20 시안 SkinW1·W2) 옵션 칸에는 모든 모드의 옵션. 지금 바탕과 같은 모드의 묶음을 맨 위로. 따름 상태면 기본 피부의 바탕 기준
            local base_sk = nil
            if is_def then base_sk = cur and cur.b and skin_by_code[cur.b] or nil
            elseif view and view.b then base_sk = skin_by_code[view.b]
            else base_sk = o_sk end
            if CH.skin_kind(base_sk) ~= "base" then base_sk = nil end
            for _, k in ipairs({ "color", "gloss" }) do
                table.sort(lists[k], function(a, b)
                    local sa, sb = base_sk and CH.skin_same_mod(base_sk, a) or false, base_sk and CH.skin_same_mod(base_sk, b) or false
                    if sa ~= sb then return sa end
                    local ga, gb = CH.skin_group(a):lower(), CH.skin_group(b):lower()
                    if ga ~= gb then return ga < gb end
                    return CH.skin_name(a):lower() < CH.skin_name(b):lower()
                end)
            end
            -- 다른 모드의 옵션을 고른 경우 (시안 SkinW2): 막지 않고 노란 상자로 알림
            local warn = {}
            if not follow and cur and base_sk then
                for _, sl in ipairs({ "c", "g" }) do
                    local o = cur[sl] and skin_by_code[cur[sl]]
                    if o and not CH.skin_same_mod(base_sk, o) then warn[sl] = o end
                end
            end
            local off_txt = nil
            if warn.c or warn.g then
                local t = {}
                local bname = CH.skin_group(base_sk) .. " " .. CH.skin_name(base_sk)
                for _, sl in ipairs({ { "c", "색 옵션" }, { "g", "광택 옵션" } }) do
                    local o = warn[sl[1]]
                    if o then
                        t[#t + 1] = string.format("%s %s 는 바탕(%s)과 다른 모드(%s)에서 나온 것입니다. 그 모드의 바탕에 맞춰 그려진 그림이라, 이 바탕과는 어긋나 보일 수 있습니다.",
                            CH.Lw(sl[2]), CH.skin_name(o), bname, CH.skin_group(o))
                    end
                end
                off_txt = table.concat(t, "\n")
            end
            -- 아래 설명 글과 그 높이 (칸 높이는 남는 자리 전부)
            -- 아래 설명 글 (2026-12-20 사용자: 한 줄에 한 가지, 짧게. 까닭은 도움말 '피부')
            local foot = "옵션은 그 모드의 바탕 그림을 고친 판이라, 다른 모드의 바탕과 섞으면 어긋나 보일 수 있습니다.\n줄에 마우스를 올리면 미리보기 그림이 뜹니다."
            if not is_def then
                local ad = CH.addon_foot() and true or false
                foot = (ad and "옵션·애드온은 이 부위의 외형에 보이는 자리에만 적용됩니다 (자세한 내용은 도움말 '피부')." or "옵션은 이 부위의 외형에 보이는 자리에만 적용됩니다 (자세한 내용은 도움말 '피부').") .. "\n" .. (ad and "'따로 고르지 않음'에서 옵션·애드온을 고르면, 지금 쓰이는 피부를 이어받아 이 외형만 따로 고른 것이 됩니다." or "'따로 고르지 않음'에서 옵션을 고르면, 지금 쓰이는 피부를 이어받아 이 외형만 따로 고른 것이 됩니다.") .. "\n" .. foot
            end
            -- (2026-12-20 사용자) 줄마다 앞에 점, 넘어간 줄은 점 뒤에 맞춰 들여 씀
            local foot_text, foot_lines = CH.ui_bullets(foot, w)
            local colw = math.floor((w - 24) / 4)   -- 네 칸: 바탕 / 색 옵션 / 광택 옵션 / 애드온
            local hcol = 260
            pcall(function()
                local ws, cp = imgui.get_window_size(), imgui.get_cursor_pos()
                hcol = math.max(140, ws.y - cp.y - foot_lines * lh - 34)
            end)
            -- 알림 줄 자리 (시안 SkinV3: 칸 아래, 설명 위)
            local off_lines = 0
            if off_txt then
                local _, nl = CH.ui_wrap(off_txt, w - 24):gsub("\n", "")
                off_lines = nl + 1
                hcol = math.max(140, hcol - (off_lines * lh + 28))
            end
            local function pick(slot, code)
                local key2 = is_def and "*" or it.id
                CH.skin_inherit(key2)
                CH.skin_set(key2, slot, code)
                -- (시안 SkinW2) 바탕을 바꿔도 옵션은 그대로 둔다. 다른 모드가 되면 경고만
                save_settings()
            end
            local function hover(sk)
                if sk.preview then CH.pv_hover(sk) end
                local inst = sk.installed == true or (sk.installed == nil and sk.current)
                local tip = CH.skin_name(sk) .. "\n" .. CH.skin_group(sk)
                if inst then tip = tip .. "\n\n모드 매니저: 설치됨 — 모드 매니저로 게임에 설치되어 있는 피부입니다 (마지막 동기화 기준)." end
                if sk.current then tip = tip .. "\n모드 매니저: 적용 중 — 설치된 것들 중 게임이 실제로 쓰는 피부입니다. 옷장이 씌우지 않은 부위는 이 피부로 보입니다." end
                if inst or sk.current then tip = tip .. "\n(옷장에서 고른 피부는 파란 줄로 표시됩니다. 옷장은 사본을 쓰므로 모드 매니저에 설치하지 않은 피부도 고를 수 있습니다.)" end
                CH.tip(tip)
            end
            local function column(name, title, sub, slot, list, disabled)
                CH.ui_child("wd_skc" .. name, colw, hcol, function()
                    imgui.text_colored(title, 0xFFFFD9A6)
                    if CH.ui_tw(title) + 12 + CH.ui_tw(sub) <= colw then
                        imgui.same_line()
                        imgui.text_colored(sub, DIM)
                    end
                    imgui.separator()
                    pcall(imgui.spacing)
                    local dis = false
                    if disabled and can_disable then
                        dis = pcall(imgui.begin_disabled, true)
                        if not dis then UI.no_disable = true end
                    end
                    local okc, ec = pcall(function()
                        local now = nil
                        if slot == "b" then now = cur and cur.b or nil else now = view and view[slot] or nil end
                        if slot == "b" then
                            if is_def then
                                local c0, h0 = CH.ui_row1("sk0" .. name, "원래 피부", now == nil, colw)
                                if c0 then pick("b", nil) end
                                -- (2026-12-20 사용자, 시안 OrigB) 버튼에는 이름만, 정하는 규칙은 풍선으로
                                if h0 then CH.tip_lines({ { "외형마다 원래 정해진 피부를 씁니다.", 0xFFE8E8EA },
                                    { "모드가 정한 피부가 있으면 그것, 없으면 같은 모드에 든 피부, 그것도 없으면 변환할 때 설치돼 있던 피부.", 0xFFE8E8EA },
                                    { "외형마다 실제로 쓰이는 피부는 외형 탭의 「이 외형의 피부」에서 볼 수 있습니다.", DIM } }, 360) end
                            else
                                -- (2026-12-20 사용자, 시안 OrigC·OrigC2) 이름표는 '따로 고르지 않음'. 지금 쓰이는 피부와 까닭은 풍선으로,
                                -- 기본 피부가 이 외형에 씌워지지 않을 때(모드가 정한 피부·같은 모드의 피부)만 줄 아래에 흐린 한 줄
                                local c0, h0 = CH.ui_row1("sk0" .. name, "따로 고르지 않음", follow, colw)
                                if c0 then
                                    settings.item_skin[it.id] = nil
                                    save_settings()
                                end
                                local zone = item_uses_skin(it)
                                if follow and zone then
                                    local dv = CH.skin_pick("*")
                                    local nm, by = CH.skin_orig(it, zone)
                                    local has_def = not CH.skin_empty(dv)
                                    local uses_def = has_def and (by == "snap" or by == "art")
                                    if has_def and not uses_def then CH.ui_note("기본 피부 대신 모드의 피부를 씀", colw, 4, DIM) end
                                    if h0 then
                                        local L
                                        if uses_def then
                                            L = { { "지금: 기본 피부 (" .. CH.skin_summary(dv, "원래 피부") .. ")", 0xFFE8E8EA },
                                                  { "이 외형의 원래 피부(" .. CH.SKIN_WHY[by] .. ") 대신 기본 피부를 씌웁니다", DIM } }
                                        elseif has_def then
                                            L = { { "지금: " .. nm, 0xFFE8E8EA }, { CH.SKIN_WHY[by] .. " — 이 외형은 기본 피부를 씌우지 않습니다", DIM } }
                                        else
                                            L = { { "지금: " .. nm, 0xFFE8E8EA }, { CH.SKIN_WHY[by], DIM } }
                                        end
                                        CH.tip_lines(L, 360)
                                    end
                                end
                                -- 예전 설정에서 넘어온 경우: 바탕은 고르지 않고 옵션만 골라 둔 상태
                                -- 바탕은 원래 피부, 옵션·애드온만 따로 고른 상태 ('따로 고르지 않음'에서 옵션을 골라 이어받은 경우 등)
                                if not follow and now == nil then
                                    local _, h1 = CH.ui_row1("sk1" .. name, "원래 피부", true, colw)
                                    -- (2026-12-20 사용자, 시안 OrigC 첫 판) 버튼 바로 아래에 그 외형의 원래 피부와 까닭
                                    local nm1, by1 = CH.skin_orig(it, item_uses_skin(it))
                                    CH.ui_note("지금: " .. nm1, colw, 4, DIM)
                                    CH.ui_note(CH.SKIN_WHY[by1], colw, 4, DIM)
                                    if h1 then CH.tip_lines({ { "옷장이 바탕을 바꾸지 않고, 이 외형의 원래 피부를 씁니다.", 0xFFE8E8EA },
                                        { "외형마다 실제로 쓰이는 피부는 외형 탭의 「이 외형의 피부」에서 볼 수 있습니다.", DIM } }, 360) end
                                end
                            end
                        else
                            if CH.ui_row1("sk0" .. name, "없음", (not disabled) and now == nil, colw) and not disabled then pick(slot, nil) end
                            if #list == 0 then CH.ui_note("이 종류의 옵션이 없습니다.", colw) end
                        end
                        local last_group = nil
                        for i, sk in ipairs(list) do
                            local g = CH.skin_group(sk)
                            -- 모드 이름 머리글 (시안 SkinC1 / SkinW1: 옵션 칸에서는 바탕과 다른 모드의 묶음에 노란 「· 바탕과 다른 모드」)
                            local other = slot ~= "b" and base_sk ~= nil and not CH.skin_same_mod(base_sk, sk)
                            if g ~= last_group then
                                last_group = g
                                CH.ui_gap(5)   -- 머리글 위를 살짝 띄운다 (시안: 머리글마다 위쪽 여백)
                                local k = CH.ui_shrink_push(0.85)
                                local suffix = other and CH.Lw("· 바탕과 다른 모드") or nil
                                local gw = colw - 4 - (suffix and (CH.ui_tw(suffix) + 6) or 0)
                                imgui.text_colored(CH.ui_cut(g ~= "" and g or "(모드 이름 없음)", math.max(40, gw)), DIM)
                                if suffix and pcall(imgui.same_line) then imgui.text_colored(suffix, 0xFF66CCFF) end
                                CH.ui_font_pop(k)
                            end
                            -- 덧말: 모드 매니저에 설치되어 있으면 '설치됨', 그중 게임이 실제로 쓰는 것이면 '적용 중'도 붙인다
                            local tag = nil
                            -- (어디에서 설치했고 무엇이 적용하고 있는지가 보이게: 둘 다 모드 매니저 쪽 이야기다. 옷장이 고른 것은 줄의 강조색으로 보인다)
                            if sk.installed == true or (sk.installed == nil and sk.current) then tag = "모드 매니저: 설치됨" end
                            if sk.current then tag = (tag and (tag .. " · 적용 중") or "모드 매니저: 적용 중") end
                            local is_sel = (not disabled) and now == sk.code
                            local c, h = CH.ui_row1("sk" .. name .. i, CH.skin_name(sk), is_sel, colw, tag, (is_sel and other) and "다른 모드" or nil)
                            if c and not disabled then pick(slot, sk.code) end
                            if h then hover(sk) end
                        end

                    end)
                    if dis then pcall(imgui.end_disabled) end
                    pcall(imgui.spacing)   -- 줄을 그리며 커서 자리를 직접 옮겼으므로, 끝에 하나를 그려 칸의 크기를 확정한다
                    if not okc then error(ec, 0) end
                end, false)
            end
            column("b", "바탕", "하나", "b", lists.base, false)
            imgui.same_line()
            column("c", "색 옵션", "없음 또는 하나", "c", lists.color, false)
            imgui.same_line()
            column("g", "광택 옵션", "없음 또는 하나", "g", lists.gloss, false)
            imgui.same_line()
            CH.addon_column(colw, hcol, key, false, can_disable)
            -- 알림 상자 (시안 SkinW2): 노란 테두리 상자, 버튼 없음 (막지 않고 알리기만)
            if off_txt then
                pcall(imgui.spacing)
                local txt = CH.ui_wrap(off_txt, w - 24)
                local bh = off_lines * lh + 16
                pcall(function()
                    local x, y = CH.ui_spos()
                    local dl = imgui.get_window_draw_list()
                    dl:add_rect_filled(Vector2f.new(x, y), Vector2f.new(x + w, y + bh), 0xFF18242A, 0, 0)
                    dl:add_rect(Vector2f.new(x, y), Vector2f.new(x + w, y + bh), 0xFF2E5A6B, 0, 0, 1)
                end)
                local okq, q = pcall(imgui.get_cursor_pos)
                if okq and q and pcall(imgui.set_cursor_pos, Vector2f.new(q.x + 10, q.y + 8)) then
                    imgui.text_colored(txt, 0xFF66CCFF)
                    pcall(imgui.set_cursor_pos, Vector2f.new(q.x, q.y + bh + 4))
                else
                    imgui.text_colored(txt, 0xFF66CCFF)   -- 자리를 옮길 수 없는 판: 상자 없이 글만
                end
                pcall(imgui.spacing)
            end
            -- 아래 설명
            do
                CH.ui_bottom(foot_lines * lh)
                imgui.text_colored(foot_text, DIM)
            end
        end)
    end
    -- ===== 프리셋 탭: 위에 이름+저장, 왼쪽 목록 / 오른쪽 내용 =====
    if UI.tab == "preset" then
        local DIM = 0xFFB0A7A3
        local fs = tonumber(settings.ui_font) or 14
        local function snapshot() return { sel = copy_tbl(settings.sel), addons = copy_tbl(settings.addons), skin_tone = copy_tbl(settings.skin_tone) } end
        -- 프리셋 한 줄 요약: "5부위 · 애드온 1개"
        local function summary(pr)
            local np, na, seen = 0, 0, {}
            for p = 1, 5 do
                local id = type(pr.sel) == "table" and pr.sel[tostring(p)] or nil
                if id then
                    np = np + 1
                    local it = items_by_id[id]
                    for _, ad in ipairs(it and addons_by_key[(it.addon_group or "") .. "#" .. p] or {}) do
                        if type(pr.addons) == "table" and pr.addons[ad.opt] and not seen[ad.opt] then seen[ad.opt] = true; na = na + 1 end
                    end
                end
            end
            return np .. "부위" .. (na > 0 and (" · 애드온 " .. na .. "개") or "")
        end
        do
            -- 이름 칸(비어 있으면 흐린 안내 글을 위에 올림) + 저장 버튼 + 설명
            local p0 = nil
            if UI.no_cursor ~= true then pcall(function() local q = imgui.get_cursor_pos(); p0 = { x = q.x, y = q.y } end) end
            pcall(imgui.set_next_item_width, math.floor(fs * 20))
            local _, nm = imgui.input_text("##presetname", preset_name)
            preset_name = nm
            imgui.same_line()
            if p0 and preset_name == "" then
                pcall(function()
                    local q = imgui.get_cursor_pos()
                    imgui.set_cursor_pos(Vector2f.new(p0.x + 8, p0.y + 3))
                    imgui.text_colored("새 프리셋 이름", 0xFF7D7773)
                    imgui.same_line()
                    imgui.set_cursor_pos(Vector2f.new(q.x, q.y))
                end)
            end
            if CH.ui_button("현재 구성 저장##presave", math.floor(CH.ui_tw("현재 구성 저장") + 32), 0xFF6E5036, 0, 0xFF86633F) and preset_name ~= "" then
                settings.presets[preset_name] = snapshot()
                UI.preset_sel, UI.preset_del = preset_name, nil
                save_settings()
            end
            local hint = "지금 고른 외형·애드온·피부 톤을 저장합니다"
            local room = 0
            pcall(function() room = imgui.get_window_size().x - (fs * 20 + CH.ui_tw("현재 구성 저장") + 32 + 40) end)
            if room >= CH.ui_tw(hint) then imgui.same_line() end
            imgui.text_colored(hint, DIM)
        end
        local names = {}
        for k in pairs(settings.presets) do names[#names + 1] = k end
        table.sort(names)
        if not (UI.preset_sel and settings.presets[UI.preset_sel]) then UI.preset_sel = names[1] end
        pcall(imgui.spacing)
        local lw = math.max(180, tonumber(settings.ui_list_w) or 320)
        CH.ui_split("wd_pr", lw, function()
            CH.ui_note("프리셋을 누르면 오른쪽에 내용이 나옵니다", lw - 28)
            if #names == 0 then CH.ui_note("저장한 프리셋이 없습니다.", lw - 28) end
            for i, k in ipairs(names) do
                if CH.ui_row2("prl" .. i, k, summary(settings.presets[k]), UI.preset_sel == k, lw) then UI.preset_sel, UI.preset_del = k, nil end
            end
            pcall(imgui.spacing)   -- 줄을 그리며 커서 자리를 직접 옮겼으므로, 끝에 하나를 그려 칸의 크기를 확정한다
        end, function()
            local w = CH.ui_w()
            local k = UI.preset_sel
            local pr = k and settings.presets[k]
            if type(pr) ~= "table" then
                CH.ui_note("위 칸에 이름을 적고 '현재 구성 저장'을 누르면, 지금 구성이 프리셋으로 저장되어 여기에 나옵니다.", w)
                return
            end
            CH.ui_big(k)
            imgui.same_line()
            imgui.text_colored(summary(pr), DIM)
            if CH.ui_btn("불러오기", "prload", 18, 5, 0xFF6E5036, 0xFF86633F) then
                settings.sel = copy_tbl(pr.sel)
                settings.addons = copy_tbl(pr.addons)
                if pr.skin_tone then settings.skin_tone = copy_tbl(pr.skin_tone) end
                for _, id in pairs(settings.sel) do preload(items_by_id[id]) end
                UI.preset_del = nil
                save_settings()
            end
            imgui.same_line()
            if CH.ui_btn("지금 구성으로 덮어쓰기", "prover", 14, 5) then
                settings.presets[k] = snapshot()
                UI.preset_del = nil
                save_settings()
                return
            end
            if imgui.is_item_hovered() then CH.tip("이 프리셋의 내용을 지금 고른 외형·애드온·피부 톤으로 바꿉니다") end
            -- 삭제는 오른쪽 끝에. 한 번 누르면 '삭제 확인'으로 바뀌고, 한 번 더 눌러야 지워진다.
            do
                local asking = UI.preset_del == k
                local dl = asking and "삭제 확인" or "삭제"
                local dw = math.floor(CH.ui_tw(dl) + 28)
                imgui.same_line()
                if UI.no_cursor ~= true then
                    pcall(function()
                        local q = imgui.get_cursor_pos()
                        local x = w + 12 - dw
                        if x > q.x then imgui.set_cursor_pos(Vector2f.new(x, q.y)) end
                    end)
                end
                if CH.ui_btn(dl, "prdel", 14, 5, asking and 0xFF3030B0 or nil, asking and 0xFF4040D0 or nil) then
                    if asking then
                        settings.presets[k] = nil
                        UI.preset_sel, UI.preset_del = nil, nil
                        save_settings()
                        return
                    end
                    UI.preset_del = k
                end
            end
            for _ = 1, 2 do pcall(imgui.spacing) end
            imgui.separator()
            for _ = 1, 2 do pcall(imgui.spacing) end
            -- 부위 이름 | (여백 16) 세로 구분선 (여백 16) | 외형 이름
            local lw0 = math.floor(CH.ui_partw())
            local pw = lw0 + 33
            local vl = CH.ui_vline_begin(lw0 + 16)
            for _, p in ipairs(PART_ORDER) do
                local id = type(pr.sel) == "table" and pr.sel[tostring(p)] or nil
                local it = id and items_by_id[id] or nil
                CH.ui_vline_row(vl)
                CH.ui_label(PART_NAMES[p], pw, 0xFFFFFFFF, true)
                if it then
                    imgui.text(CH.ui_wrap(tostring(it.name or id), math.max(120, w - pw)))
                    if imgui.is_item_hovered() then CH.pv_hover(it) end
                    local ons = {}
                    for _, ad in ipairs(addons_by_key[(it.addon_group or "") .. "#" .. p] or {}) do
                        if type(pr.addons) == "table" and pr.addons[ad.opt] then ons[#ons + 1] = tostring(ad.name) end
                    end
                    if #ons > 0 then CH.ui_note("애드온: " .. table.concat(ons, ", "), w, pw) end
                elseif id then
                    imgui.text_colored(CH.ui_wrap("(목록에서 사라진 외형: " .. tostring((type(settings.sel_names) == "table" and settings.sel_names[id]) or (tostring(id):match("^[^/]+/([^/]+)") or id)) .. ")", math.max(120, w - pw)), 0xFF00CCFF)
                else
                    imgui.text_colored("원래 외형", DIM)
                end
            end
            CH.ui_vline_end(vl)
            if pr.skin_tone then
                for _ = 1, 2 do pcall(imgui.spacing) end
                CH.ui_note("피부 톤: 저장할 때의 값도 함께 불러옵니다.", w)
            end
        end)
    end
    -- ===== 설정 탭: 왼쪽 '화면'·'일반'(+맨 아래 디버깅 탭 보이기) / 오른쪽 '색'·'모드에 파일이 없을 때' =====
    if UI.tab == "set" then
        local DIM = 0xFFB0A7A3
        CH.ui_split("wd_st", nil, function()
            local w = CH.ui_w()
            CH.ui_head("화면", nil, true)
            do
                local curf = tonumber(settings.ui_font)
                UI.font_edit = UI.font_edit or (curf and math.floor(curf + 0.5)) or 14
                local lw2 = math.floor(CH.ui_maxw({ "언어", "글자 크기", "부위 목록 너비", "미리보기 그림 크기", "HDR 색 낮추기", "채도 낮추기", "밝기 낮추기" }) + 16)
                local vw = math.floor(CH.ui_tw("000%") + 14)
                -- 언어 (2026-12-19, 드롭다운): 자동(게임 표시 언어) + 한국어 + 언어 표 파일마다 하나(CH.lang_list). 언어 이름은 표의 "name" 그대로, '자동'만 번역
                do
                    CH.ui_label("언어", lw2)
                    local cur = settings.lang or "auto"
                    local codes, shown = { "auto" }, { CH.Lw("자동") }
                    for _, e in ipairs(CH.lang_list()) do codes[#codes + 1] = e.code; shown[#shown + 1] = e.name end
                    local idx = 1
                    for i, c in ipairs(codes) do if c == cur then idx = i end end
                    pcall(imgui.set_next_item_width, math.max(80, w - lw2 - vw))
                    local ch, v = imgui.combo("##lang", idx, shown)
                    if ch and codes[v] and codes[v] ~= cur then
                        settings.lang = codes[v]
                        save_settings()
                        pcall(CH.lang_apply)
                    end
                    if cur == "auto" then
                        CH.ui_note(CH.lang.auto_got and string.format("게임 표시 언어를 따릅니다: %s", CH.lang_name(CH.lang.auto_got))
                            or "게임 표시 언어를 읽지 못해 영어로 보입니다", w, lw2)
                    end
                end
                local function row(label, id, val, lo, hi, unit)
                    CH.ui_label(label, lw2)
                    pcall(imgui.set_next_item_width, math.max(80, w - lw2 - vw))
                    local c, v = imgui.slider_int("##" .. id, val, lo, hi, " ")
                    imgui.same_line()
                    imgui.text_colored(tostring(c and v or val) .. (unit or ""), DIM)
                    return c, v
                end
                local cfz, vfz = row("글자 크기", "uifont", UI.font_edit, 10, 32)
                if cfz then UI.font_edit = vfz end
                local clw, vlw = row("부위 목록 너비", "uilw", math.floor(tonumber(settings.ui_list_w) or 320), 180, 600)
                if clw then settings.ui_list_w = vlw; UI.save_at = os.clock() + 0.6 end
                local cps, vps = row("미리보기 그림 크기", "uips", math.floor(tonumber(settings.preview_size) or 42), 15, 80, "%")
                if cps then settings.preview_size = vps; UI.save_at = os.clock() + 0.6 end
                if CH.ui_button("글자 크기 적용##uifont", nil, 0xFF6E5036, nil, 0xFF86633F) then settings.ui_font = UI.font_edit; save_settings() end
                imgui.same_line()
                if imgui.button("REFramework 설정 그대로##uifont") then settings.ui_font = nil; save_settings() end
                if imgui.is_item_hovered() then CH.tip("글자 크기를 따로 정하지 않고 REFramework 메뉴의 글자 크기를 그대로 씁니다") end
                CH.ui_note(curf and string.format("지금 글자 크기: %d", math.floor(curf + 0.5)) or "지금 글자 크기: REFramework 설정 그대로", w)
                -- HDR 색 낮추기 (2026-12-20, 시안 HdrB2): 자동(게임 HDR 출력 중일 때만) / 항상 / 끄기 + 채도 낮추기·밝기 낮추기
                do
                    -- (2026-12-20 시안 HdrB2) 이 묶음 왼쪽의 파란 세로줄: 어디부터 어디까지가 HDR 설정인지
                    local okb, bx, by = pcall(CH.ui_spos)
                    CH.ui_label("HDR 색 낮추기", lw2)
                    local cur = settings.hdr_dim or "auto"
                    local codes, shown = { "auto", "on", "off" }, { CH.Lw("자동 (게임 HDR 설정을 따름)"), CH.Lw("항상"), CH.Lw("끄기") }
                    local idx = 1
                    for i, c in ipairs(codes) do if c == cur then idx = i end end
                    pcall(imgui.set_next_item_width, math.max(80, w - lw2 - vw))
                    local ch, v = imgui.combo("##hdrdim", idx, shown)
                    if ch and codes[v] and codes[v] ~= cur then
                        settings.hdr_dim = codes[v]
                        save_settings()
                        CH.T("HDR: 색 낮추기 = " .. codes[v])
                    end
                    if cur == "auto" then
                        local gv = CH.hdr.game
                        CH.ui_note(gv == true and "게임 HDR: 켜짐 → 낮추는 중" or gv == false and "게임 HDR: 꺼짐 → 낮추지 않음"
                            or "게임 HDR 설정은 필드에서 옷장 창을 열 때 읽습니다 (아직 읽지 않아 낮추지 않음)", w, lw2)
                    end
                    local sv, vv = CH.hdr_vals()
                    local csa, vsa = row("채도 낮추기", "hdrsat", sv, 0, 100, "%")
                    if csa then settings.hdr_sat = vsa; settings.hdr_val = settings.hdr_val or vv; settings.hdr_amt = nil; UI.save_at = os.clock() + 0.6 end
                    local cva, vva = row("밝기 낮추기", "hdrval", vv, 0, 80, "%")
                    if cva then settings.hdr_val = vva; settings.hdr_sat = settings.hdr_sat or sv; settings.hdr_amt = nil; UI.save_at = os.clock() + 0.6 end
                    CH.ui_note("옷장 창에만 적용됩니다. REFramework 메뉴와 다른 모드 창은 그대로입니다.", w)
                    if okb and bx then
                        pcall(function()
                            local _, ey = CH.ui_spos()
                            imgui.get_window_draw_list():add_rect_filled(Vector2f.new(bx - 11, by), Vector2f.new(bx - 8, ey - 4), 0xFFFA9642, 0, 0)
                        end)
                    end
                end
            end
            CH.ui_head("일반")
            local c1, v1 = CH.ui_check("장비 화면에서는 원래 외형으로 보기", "pausemenu", settings.pause_on_menu, w, nil,
                "장비 화면을 열어 둔 동안에는 옷장 외형을 잠시 끄고, 실제로 입은 장비를 보여 줍니다.\n화면을 닫으면 다시 씌웁니다.")
            if c1 then settings.pause_on_menu = v1; save_settings() end
            local cs2, vs2 = CH.ui_check("타이틀·캐릭터 선택 화면에도 적용", "stage", settings.stage_apply == true, w, nil,
                "타이틀 화면과 캐릭터 선택 화면의 캐릭터에도 외형을 씌웁니다. 기본은 꺼짐.\n캐릭터 선택 화면에서는 외형의 물리(치마 흔들림 등)가 적용되지 않습니다.\n게임 진입이 끝나지 않는 일이 생기면 이 옵션을 꺼 주세요.")
            if cs2 then settings.stage_apply = vs2; save_settings() end
            CH.ui_note("선택 화면에서는 외형의 물리가 적용되지 않습니다.", w, CH.ui_boxw())
            local cpv, vpv = CH.ui_check("미리보기 그림 표시", "pvshow", settings.preview ~= false, w, CH.pv.on and "플러그인 있음" or "플러그인 없음 — 도움말의 '미리보기 그림' 참고")
            if cpv then settings.preview = vpv; save_settings() end
            -- 맨 아래: 디버깅 탭 보이기
            local lh = CH.ui_lh()
            CH.ui_bottom(lh + 22)
            imgui.separator()
            pcall(imgui.spacing)
            local cdb, vdb = CH.ui_check("문제 해결 탭 보이기", "showdbg", settings.show_debug ~= false, w, "기록·문제 보고")
            if cdb then settings.show_debug = vdb; save_settings() end
        end, function()
            local w = CH.ui_w()
            local ind = CH.ui_boxw()
            CH.ui_head("색", nil, true)
            local c7, v7 = CH.ui_check("씌운 부위 방어구 특수색을 외형 기본색으로 칠하기", "fixsc", settings.fix_scolor, w)
            if c7 then settings.fix_scolor = v7; save_settings() end
            -- 채색 규칙 (2026-12-14 에 정한 것을 2026-12-15 에 선택 항목으로 꺼냄. 2026-12-18 채색 1 도 같이 — 하나의 항목으로 두 칸 모두)
            local c9, v9 = CH.ui_check("제작자가 재질에 넣어 둔 색 그대로 쓰기", "sckeep", settings.sc_keep_default ~= false, w, nil,
                "모드가 채색 1이나 2의 색을 따로 정하지 않았으면, 그 칸은 덮어 칠하지 않고 제작자가 재질마다 넣어 둔 색을 그대로 씁니다.\n자세한 내용은 도움말의 '색'.")
            if c9 then
                settings.sc_keep_default = v9
                save_settings()
                for _, o in pairs(originals) do o.repaint = true end   -- 바로 다시 칠해서 반영
            end
            CH.ui_note("채색 1·2 모두에 적용됩니다. 끄면 모드 매니저로 설치했을 때처럼 칸마다 색 한 가지로 덮습니다.", w, ind)
            CH.ui_head("모드에 파일이 없을 때")
            local c2, v2 = CH.ui_check("물리 파일이 없으면 원래 방어구 물리 끄기", "nophys", settings.disable_orig_physics, w)
            if c2 then settings.disable_orig_physics = v2; save_settings() end
            local c6, v6 = CH.ui_check("관절 제약 파일이 없으면 원래 관절 제약 끄기", "nojcns", settings.disable_orig_jcns, w)
            if c6 then settings.disable_orig_jcns = v6; save_settings() end
            local c3, v3 = CH.ui_check("몸통 외형의 기본 몸 함께 적용", "part6", settings.follow_part6, w, nil, "몸통 외형에 딸린 '기본 몸'(6번 부위)을 함께 씌웁니다")
            if c3 then settings.follow_part6 = v3; save_settings() end
            local c5, v5 = CH.ui_check("기본 몸이 없으면 게임 원본 기본 몸 사용", "part6fb", settings.part6_fallback, w, nil, "몸통 외형에 기본 몸(6번)이 없으면, 그 외형의 원래 짝인 게임 원본 기본 몸을 씁니다")
            if c5 then settings.part6_fallback = v5; save_settings() end
            local c4, v4 = CH.ui_check("씌운 부위가 꺼져 있으면 강제로 표시", "forcevis", settings.force_visible, w)
            if c4 then settings.force_visible = v4; save_settings() end
            local c8, v8 = CH.ui_check("짝 방어구의 파츠 표시 규칙 자동 적용", "partsrule", settings.auto_parts_rules, w,
                visual_rules and string.format("규칙 %d개", #visual_rules) or "규칙 없음: 외형 설정이 있는 방어구를 한 번 착용하면 수집")
            if c8 then settings.auto_parts_rules = v8; save_settings() end
        end)
    end
    -- ===== 도움말 탭: 왼쪽 주제 목록 / 오른쪽 내용 =====
    if UI.tab == "help" then
        local topics = CH.help_topics()
        UI.help_sel = math.max(1, math.min(#topics, math.floor(tonumber(UI.help_sel) or 1)))
        local lw = math.max(180, tonumber(settings.ui_list_w) or 320)
        CH.ui_split("wd_hp", lw, function()
            for i, tp in ipairs(topics) do
                if CH.ui_row2("hpl" .. i, tp[1], tp[2], UI.help_sel == i, lw) then UI.help_sel = i end
            end
            pcall(imgui.spacing)   -- 줄을 그리며 커서 자리를 직접 옮겼으므로, 끝에 하나를 그려 칸의 크기를 확정한다
        end, function()
            local w = CH.ui_w()
            local tp = topics[UI.help_sel]
            CH.ui_big(tp[1])
            pcall(imgui.spacing)
            -- 내용을 머리글 단위의 묶음으로 나눈다 (머리글 앞의 글은 첫 묶음). 묶음마다 바탕을 번갈아 깐다: 기본 바탕 → 회색 → 기본 → …
            local secs = { { items = {} } }
            for _, b in ipairs(tp[3]) do
                if type(b) == "table" and b.h then secs[#secs + 1] = { head = b.h, items = {} }
                else local sc = secs[#secs]; sc.items[#sc.items + 1] = b end
            end
            UI.help_h = UI.help_h or {}
            local drawn = 0
            for si, sec in ipairs(secs) do
                if sec.head or #sec.items > 0 then
                    drawn = drawn + 1
                    -- 띠의 높이는 지난 프레임에 이 묶음을 그리며 잰 값 (주제·칸 너비·글자 크기가 바뀌면 한 프레임 뒤에 맞춰진다)
                    local key = tostring(UI.help_sel) .. ":" .. si .. ":" .. math.floor(w) .. ":" .. tostring(settings.ui_font)
                    local x0, y0 = nil, nil
                    pcall(function() x0, y0 = CH.ui_spos() end)
                    if drawn % 2 == 0 and y0 and UI.help_h[key] then CH.ui_band(x0 - 8, y0 - 3, w + 16, UI.help_h[key]) end
                    for _ = 1, 2 do pcall(imgui.spacing) end
                    if sec.head then CH.ui_head(sec.head, nil, true) end
                    for _, b in ipairs(sec.items) do
                        if type(b) == "string" then
                            imgui.text(CH.ui_wrap(b, w))
                            for _ = 1, 2 do pcall(imgui.spacing) end
                        elseif b.dim then
                            CH.ui_note(b.dim, w)
                            for _ = 1, 2 do pcall(imgui.spacing) end
                        end
                    end
                    if y0 then pcall(function() local _, y1 = CH.ui_spos(); UI.help_h[key] = y1 - y0 end) end
                end
            end
        end)
    end
    -- ===== 디버깅 탭: 왼쪽 '기록'·'실험 옵션'·'도구' / 오른쪽 '자동 점검'·'진단' =====
    if UI.tab == "debug" then
        -- 문제 해결 탭 (2026-12-19, 시안 TroubleRel): 왼쪽 = 문제 보고 + 기록 / 오른쪽 = 진단 + 호환 설정
        local DIM = 0xFFB0A7A3
        CH.ui_split("wd_db", nil, function()
            local w = CH.ui_w()
            local lh = CH.ui_lh()
            local R = CH.run
            local busy, present = CH.run_busy(), CH.run_present()
            local act = (R.sent and R.sent.action) or (R.st and R.st.action)
            CH.ui_head("문제 보고", nil, true)
            CH.ui_note("문제가 생기면 아래 버튼으로 보고용 묶음을 만들어 그 zip 파일 하나를 보내 주세요.", w)
            pcall(imgui.spacing)
            local off = busy or not present or CH.run.hold == "ext"
            do
                local pushed = false
                if off and imgui.begin_disabled then pushed = pcall(imgui.begin_disabled, true) end
                local fk = CH.ui_font_push(math.floor((tonumber(settings.ui_font) or 14) * 1.13 + 0.5))
                local c = CH.ui_button(((busy and act == "report") and "만드는 중…" or "보고용 묶음 만들기") .. "##dbreport", w, (not off) and 0xFF6E5036 or nil, lh + 22, 0xFF86633F)
                CH.ui_font_pop(fk)
                if pushed then pcall(imgui.end_disabled) end
                if c and not off then CH.run_request("report") end
                if not present and imgui.is_item_hovered() then CH.tip("Wardrobe Runtime 이 보이지 않아 만들 수 없습니다") end
            end
            local res = CH.run_result()
            local rp = type(res) == "table" and res.report or nil
            if type(rp) == "table" and rp.file then
                pcall(imgui.spacing)
                imgui.text_colored("마지막으로 만든 묶음", DIM)
                imgui.text(CH.ui_wrap(tostring(rp.file) .. " · " .. CH.run_size(rp.bytes), w))
            end
            pcall(imgui.spacing)
            do
                local pushed = false
                if not present and imgui.begin_disabled then pushed = pcall(imgui.begin_disabled, true) end
                local c = CH.ui_button("묶음 폴더 열기##dbrepdir", w, nil, lh + 10)
                if pushed then pcall(imgui.end_disabled) end
                if c and present then CH.run_request("open_report") end
            end
            pcall(imgui.spacing)
            CH.ui_dark_note({ "들어가는 것: 동작 기록(trace.log) · 마지막 동기화·정리 기록 · 파일 검사 결과",
                "옷장 설정과 고른 외형 · 모드 목록과 구조 정보(파일·재질 이름, 경로. 모델과 그림은 제외) · 게임·REFramework·옷장 버전",
                "Windows 사용자 이름, 캐릭터 이름, 헌터 ID 는 가려서 넣습니다" }, w)
            CH.ui_head("기록")
            local ct, vt = CH.ui_check("동작 기록 남기기", "trace", settings.trace ~= false, w, "trace.log", "reframework/data/wardrobe/trace.log")
            if ct then settings.trace = vt; CH.trace_off = not vt; save_settings() end
            CH.ui_note("옷장이 게임에 손대는 지점과 상태 변화를 시간순으로 남깁니다. 2 MB가 넘으면 새로 시작합니다.", w, CH.ui_boxw())
        end, function()
            local w = CH.ui_w()
            local ind = CH.ui_boxw()
            CH.ui_head("진단", nil, true)
            do
                local bad = last_status.err ~= nil
                imgui.text(string.format("헌터: %s · %s · ", last_status.player and "찾음" or "찾는 중", last_status.female and "여성" or (last_status.sex == "m" and "남성" or "-")))
                imgui.same_line()
                imgui.text_colored(bad and "오류 있음" or "오류 없음", bad and 0xFF0000FF or 0xFF8ADC7D)
            end
            local pw = math.floor(CH.ui_partw() + 20)
            local sw = math.floor(CH.ui_maxw({ "로딩 실패", "로딩 대기", "불러오는 중", "적용됨", "대기" }) + 16)
            for _, p in ipairs(PART_ORDER) do
                local st = last_status.parts and last_status.parts[p]
                local it = items_by_id[settings.sel[tostring(p)] or ""]
                local word, col = "-", DIM
                if st and st.gave_up then word, col = "로딩 실패", 0xFF0000FF
                elseif st and st.waiting then word, col = "로딩 대기", 0xFF00CCFF
                elseif st and st.warming then word, col = "불러오는 중", 0xFF00CCFF
                elseif st and st.applied then word, col = "적용됨", 0xFF8ADC7D
                elseif it then word, col = "대기", 0xFF00CCFF end
                local p0 = nil
                if UI.no_cursor ~= true then pcall(function() local q = imgui.get_cursor_pos(); p0 = { x = q.x, y = q.y } end) end
                CH.ui_label(PART_NAMES[p], pw, 0xFFFFFFFF, true)
                local nm = CH.ui_wrap(it and tostring(it.name or it.id) or "원래 외형", math.max(100, w - pw - sw))
                local cut = nm:find("\n", 1, true)
                if it then imgui.text(cut and (nm:sub(1, cut - 1) .. " ..") or nm) else imgui.text_colored(nm, DIM) end
                imgui.same_line()
                if p0 then pcall(imgui.set_cursor_pos, Vector2f.new(p0.x + w - sw + 8, p0.y)) end
                imgui.text_colored(word, col)
            end
            if last_status.err then imgui.text_colored(CH.ui_wrap("오류: " .. tostring(last_status.err), w), 0xFF0000FF) end
            if last_status.note then imgui.text_colored(CH.ui_wrap(tostring(last_status.note), w), 0xFF00CCFF) end
            for path, why in pairs(res_fail) do imgui.text_colored(CH.ui_wrap("리소스 실패: " .. path .. " (" .. why .. ")", w), 0xFF0000FF) end
            pcall(imgui.spacing)
            do
                local open = UI.dbg_open == "detail"
                local label = (open and "▼ " or "▶ ") .. "부위별 자세한 상태"
                if CH.ui_button(label .. "##dbgdetail", nil, open and 0xFF6E5036 or nil, nil, open and 0xFF86633F or nil) then UI.dbg_open = (not open) and "detail" or nil end
            end
            if UI.dbg_open == "detail" then
                for p = 1, 6 do
                    local st = last_status.parts and last_status.parts[p]
                    if st then
                        local ap = st.applied and st.applied:gsub("^[^/]*/", "") or "-"
                        local extra = ""
                        if st.waiting then extra = extra .. "  (로딩 대기)" end
                        if st.warming then extra = extra .. "  (새 외형 불러오는 중)" end
                        if st.enabled == false then extra = extra .. "  [표시 꺼짐]" end
                        if st.forced_on then extra = extra .. string.format("  표시 강제 %d회", st.forced_on) end
                        if st.via_ms ~= nil then extra = extra .. (st.via_ms and "  [MS]" or "  [직접]") end
                        if st.relinked then extra = extra .. string.format("  파라미터 재연결 %d회", st.relinked) end
                        if st.parts_rule then extra = extra .. "  파츠규칙:" .. tostring(st.parts_rule) end
                        if st.hard_resets then extra = extra .. string.format("  완전 초기화 %d회", st.hard_resets) end
                        if st.gave_up then extra = extra .. "  (로딩 실패 - 다시 고르거나 Reset Scripts)" end
                        if st.tone_slots and st.tone_slots > 0 then extra = extra .. string.format("  피부재질 %d", st.tone_slots) end
                        if st.flags then extra = extra .. "  준비:" .. st.flags end
                        if st.reapplied then extra = extra .. string.format("  재적용 %d회", st.reapplied) end
                        imgui.text(CH.ui_wrap(string.format("%s(%d) %s  적용: %s%s", PART_NAMES[p], p, tostring(st.name), ap, extra), w))
                        local m = (st.mesh or "-"):gsub("Art/Model/Character/", ""):gsub("^Resource%[", "["):gsub("wardrobe/[^/]+/", "…/")
                        CH.ui_note("mesh: " .. m, w, 16)
                    end
                end
            end
            CH.ui_head("호환 설정")
            CH.ui_note("외형이 제대로 나오지 않을 때 하나씩 꺼 보세요.", w)
            local cp7, vp7 = CH.ui_check("외형의 파일로 부위를 처음부터 만들기", "pairpfb", settings.pair_prefab ~= false, w, nil, "물리·천까지 모드 매니저로 설치했을 때와 같게 만듭니다")
            if cp7 then
                settings.pair_prefab = vp7
                if vp7 then settings.pair_modpfb = nil end
                save_settings()
            end
            if CH.pair and CH.pair.dead then CH.ui_note("(오류가 거듭되어 이번 실행에서는 꺼진 상태입니다)", w, ind, 0xFF00CCFF) end
            local ctp, vtp = CH.ui_check("타이틀 화면도 같은 방식으로 만들기", "titlepfb", settings.title_pfb ~= false, w, "다음 리셋부터")
            if ctp then settings.title_pfb = vtp; save_settings() end
            local cm8, vm8 = CH.ui_check("메쉬 교체에 게임 메쉬 설정 경로 사용", "ms2", settings.use_meshsetting2, w)
            if cm8 then settings.use_meshsetting2 = vm8; save_settings() end
            CH.ui_bottom_note("평소 사용에는 필요하지 않은 탭입니다. 문제가 생겼을 때 여기서 기록을 묶어 보내 주세요.", w)
        end)
    end
end


re.on_draw_ui(function()
    pcall(CH.lang_seen, "menu")
    if imgui.tree_node("옷장") then
        -- REFramework 메뉴의 진입점 (2026-12-19 정리): 창 위쪽과 같은 이름, 개발용 숫자 대신 외형 수와 마지막 동기화(이 PC 시각)
        local ch, v = imgui.checkbox("외형 켜기", settings.enabled)
        if ch and not CH.run_busy() then settings.enabled = v; save_settings() end
        if imgui.button(settings.window_open and "옷장 창 닫기" or "옷장 창 열기") then
            settings.window_open = not settings.window_open
            save_settings()
        end
        if CH.run_gated() then
            imgui.text_colored(CH.GATE_TEXT[CH.run.hold][3], 0xFF66CCFF)
        elseif CH.cat_n then
            local res = CH.run_result()
            local when = (type(res) == "table" and res.action == "sync" and type(res.unix) == "number") and CH.run_when(res.unix)
                or (CH.cat_synced and tostring(CH.cat_synced)) or "—"
            imgui.text_colored("외형 " .. tostring(CH.cat_n) .. "개 · 마지막 동기화 " .. when, 0xFFB0A7A3)
        else
            imgui.text_colored(catalog_msg ~= "" and catalog_msg or "외형 목록이 없습니다. 창의 '관리' 탭에서 동기화하세요.", 0xFFB0A7A3)
        end
        imgui.tree_pop()
    end
end)

re.on_frame(function()
    CH.lang.fr = CH.lang.fr + 1
    if not settings.window_open then return end
    pcall(CH.lang_seen, "win")
    imgui.set_next_window_size(Vector2f.new(940, 600), 4) -- FirstUseEver
    local okfp, fk = pcall(CH.ui_font_push)
    -- 창 테두리와 내용 사이의 여백 (시안처럼 12). 창의 안쪽 여백은 창을 시작할 때 정해지므로 시작 직후에 바로 되돌린다.
    -- (모양 값 바꾸기는 이 판에서 되는 것을 확인함. 안 되는 판이면 기본 여백 그대로)
    local wpad = false
    if CH.ui.no_stylevar ~= true and imgui.push_style_var and imgui.pop_style_var then
        wpad = pcall(imgui.push_style_var, 2, Vector2f.new(12, 12))
    end
    pcall(CH.hdr_tick)
    local okh, hn = pcall(CH.hdr_push)
    local open = imgui.begin_window("옷장", true, 0)
    if wpad then pcall(imgui.pop_style_var, 1) end
    CH.ui.win_pad = wpad
    CH.pv.rects = {}
    CH.pv_rect()
    local ok, err = pcall(draw_window)
    if not ok then imgui.text_colored("UI 오류: " .. tostring(err), 0xFF0000FF) end
    imgui.end_window()
    if okh and (tonumber(hn) or 0) > 0 then pcall(imgui.pop_style_color, hn) end
    if okfp then CH.ui_font_pop(fk) end
    CH.pv.rects_last = CH.pv.rects
    if open == false then
        settings.window_open = false
        save_settings()
    end
end)
-- (2026-12-20) 게임의 갱신·그리기 단계 앞뒤 기록(re.on_pre_application_entry / on_application_entry)은 넣었다가 뺌:
-- 그것을 넣은 판에서 게임을 켜자 타이틀 로딩 중 멈춤(옷장은 아무것도 불러오기 전). 그리기 단계에서 스크립트가 불리면 서로 기다리다 멈출 수 있음.
perf.script_init = (os.clock() - T_SCRIPT0) * 1000
CH.trace_off = settings.trace == false
-- 타이틀 화면 새 방식 (기본 켬. settings.json 의 title_pfb = false 로 끔):
-- 타이틀 모델을 만드는 장치(app.EventModelSetupper)가 부위 프리팹을 불러오기 시작한 직후, 옷장에서 외형을 고른 부위의 프리팹 경로를
-- 그 외형의 프리팹 사본으로 바꿔 게임이 처음부터 그것으로 부위를 만들게 한다. (그 장치가 만든 자기 프리팹 객체만 건드린다. 게임의 방어구 목록은 건드리지 않음)
CH.tpf = { tried = {}, skip = {}, orig = {} }
CH.tpf_idx = { [3] = 0, [2] = 1, [1] = 2, [5] = 3, [4] = 4 }
-- 프리팹 객체의 경로를 path 로 바꾸고 다시 불러오게 한다. 돌려주는 값: 됐는지, 설명, (바꿨을 때) 되돌릴 때 쓸 옛 경로 문자열의 주소
function CH.tpf_swap(pf, path)
    if CH.miss(path) then return false, "없는 파일" end
    local cur = tostring(pf:call("get_Path"))
    if cur == path then return true, "이미 같음" end
    local a18 = pf:read_qword(0x18)
    local so = sdk.to_managed_object(a18)
    if so == nil or tostring(so:call("ToString")) ~= cur then return false, "경로 칸이 문자열이 아님" end
    local ns, e = CH.pair_perm_string(path)
    if not ns then return false, tostring(e) end
    pf:call("set_Standby(System.Boolean)", false)
    local h, sb = pf:read_qword(0x10), pf:call("get_Standby")
    if h ~= 0 or sb == true then
        pf:call("set_Standby(System.Boolean)", true)
        return false, "불러오기를 풀지 못함 (칸 " .. tostring(h) .. ", 대기 " .. tostring(sb) .. ") → 그대로 둠"
    end
    pf:write_qword(0x18, ns:get_address())
    local after = tostring(pf:call("get_Path"))
    local exist = true
    pcall(function() exist = pf:call("get_Exist") end)
    if after ~= path or exist == false then
        pf:write_qword(0x18, a18)
        pf:call("set_Standby(System.Boolean)", true)
        return false, "바꾼 뒤 확인 실패 (읽힌 경로 " .. after .. ", 파일 있음 " .. tostring(exist) .. ") → 되돌림"
    end
    pf:call("set_Standby(System.Boolean)", true)
    return true, "바꿈 " .. tostring(cur:match("([^/]+)$")) .. " → " .. path, a18
end
-- 게임이 부위 하나를 만들기 직전 (createPlArmor 앞). 다시 만들 때는 원본 프리팹이 이미 불러와져 있어 게임이 기다리지 않고 곧바로 만들기 때문에,
-- 프리팹을 불러오기 시작한 직후에 끼어들 틈이 없다. 그래서 여기서 바꾼다. 우리 프리팹은 미리 불러 둔 상태여야 하고(틱에서 준비),
-- 바꾼 뒤 바로 준비되지 않으면 원본으로 되돌려 게임이 준비 안 된 프리팹으로 만들지 않게 한다.
function CH.tpf_before_create(o, idx)
    if tostring(o:get_field("_SetupType")) ~= "1" then return false end
    local T = CH.tpf
    local addr = o:get_address()
    if T.skip[addr] then return true end   -- 이번 회차는 건너뛰는 중
    if idx ~= 0 then return false end      -- 첫 부위를 만들기 직전에 다섯 부위를 한꺼번에 본다 (같이 불러오게)
    if settings.enabled == false or settings.stage_apply ~= true or (CH.run and CH.run.hold) then return false end
    local arr = o:get_field("_PlEquipPrefab")
    if arr == nil then return false end
    local notready = false
    for p, i in pairs(CH.tpf_idx) do
        local path = CH.pair_item_pfb(p)
        local pf = path and arr:call("GetValue(System.Int32)", i) or nil
        if pf ~= nil then
            if tostring(pf:call("get_Path")) ~= path then
                local ok, why, a18 = CH.tpf_swap(pf, path)
                if ok and a18 then T.orig[addr] = T.orig[addr] or {}; T.orig[addr][i] = a18 end
                CH.T("타이틀 새 방식: 만들기 직전 부위 " .. p .. " " .. tostring(why))
            end
            if pf:call("get_Ready") ~= true then notready = true end
        end
    end
    if notready then
        T.skip[addr] = os.clock()
        CH.T("타이틀 새 방식: 바꾼 프리팹이 아직 불러와지는 중 → 이번 회차의 만들기를 건너뛰고, 게임이 준비될 때까지 기다리게 함")
        return true
    end
    return false
end
-- 타이틀 모델에서 직접 만든 부위가 '원래 입고 있는 방어구'로는 무엇인지 (부위 이름이 외형의 짝 방어구 이름으로 바뀌어 있으므로 만드는 장치에서 읽는다)
function CH.tpf_nat(go, part)
    local ok, a, g = pcall(function()
        local root = go:call("get_Transform"):call("get_Parent"):call("get_GameObject")
        local ems = getComponent:call(root, sdk.typeof("app.EventModelSetupper"))
        if not ems then return nil end
        local key = ({ [3] = "_Helm", [2] = "_Body", [1] = "_Arm", [5] = "_Waist", [4] = "_Leg", [6] = "_Slinger" })[part]
        local x = ems:get_field("_ArmorSet"):get_field(key)
        return string.format("%03d", math.floor(tonumber(x:get_field("_ID")))), string.format("%03d", math.floor(tonumber(x:get_field("_SubID"))))
    end)
    if ok and a then return a, g end
    return nil
end
function CH.tpf_apply(o)
    if tostring(o:get_field("_SetupType")) ~= "1" then return end
    if o:get_field("_SetupPhase") ~= 2 then return end
    local arr = o:get_field("_PlEquipPrefab")
    if arr == nil then return end
    local addr = o:get_address()
    local now = os.clock()
    if CH.tpf.tried[addr] and now - CH.tpf.tried[addr] < 30 then return end
    CH.tpf.tried[addr] = now
    pcall(function() CH.rt.t = 0; CH.sync() end)
    if settings.enabled == false or settings.stage_apply ~= true or (CH.run and CH.run.hold) then CH.T("타이틀 새 방식: 옷장(또는 타이틀 적용)이 꺼져 있어 건너뜀") return end
    for p, idx in pairs(CH.tpf_idx) do
        local okp, why = pcall(function()
            local path = CH.pair_item_pfb(p)
            if not path then return "고른 외형이 없거나 프리팹 사본이 없음" end
            local pf = arr:call("GetValue(System.Int32)", idx)
            if pf == nil then return "칸이 비어 있음" end
            local _, w = CH.tpf_swap(pf, path)
            return w
        end)
        CH.T("타이틀 새 방식: 부위 " .. p .. " " .. tostring(why))
    end
end
-- 지금 고른 외형대로라면 타이틀 모델의 부위 프리팹이 무엇이어야 하는지 (칸 순서: 머리, 몸통, 팔, 허리, 다리. 외형이 없으면 "-")
function CH.tpf_want()
    if settings.enabled == false or settings.stage_apply ~= true or (CH.run and CH.run.hold) then return "-|-|-|-|-" end
    local t = {}
    for _, p in ipairs({ 3, 2, 1, 5, 4 }) do
        local ok, path = pcall(CH.pair_item_pfb, p)
        t[#t + 1] = (ok and path) or "-"
    end
    return table.concat(t, "|")
end
-- 지금 타이틀 모델이 실제로 어떤 프리팹으로 만들어져 있는지 (옷장의 것이 아니면 "-")
function CH.tpf_have(ems)
    local arr = ems:get_field("_PlEquipPrefab")
    if arr == nil then return nil end
    local t = {}
    for idx = 0, 4 do
        local pf = arr:call("GetValue(System.Int32)", idx)
        local pth = pf and tostring(pf:call("get_Path")) or ""
        t[#t + 1] = pth:find("/wardrobe/", 1, true) and pth or "-"
    end
    return table.concat(t, "|")
end
-- 타이틀 화면에서 틱마다: 만들어져 있는 모델과 지금 고른 외형이 다르면(외형을 바꿈, 옷장을 끔/켬) 게임에 모델을 다시 만들게 한다.
-- true 를 돌려주면 이번 틱에는 옷장이 부위를 건드리지 않는다 (만드는 중이거나 곧 다시 만들 것이므로).
function CH.tpf_tick(pgo)
    local ems = nil
    pcall(function() ems = getComponent:call(pgo, sdk.typeof("app.EventModelSetupper")) end)
    if not ems then return false end
    local T = CH.tpf
    local now = os.clock()
    if ems:get_field("_VisualState") ~= 3 then
        -- 게임이 만드는 중. 우리가 바꾼 프리팹이 끝내 준비되지 않으면(6초) 원본 경로로 되돌려 게임이 멈춰 있지 않게 한다
        if T.req_t and now - T.req_t > 6 and T.rescued ~= T.req_t then
            T.rescued = T.req_t
            pcall(function()
                local addr = ems:get_address()
                local arr = ems:get_field("_PlEquipPrefab")
                for i = 0, 4 do
                    local pf = arr and arr:call("GetValue(System.Int32)", i)
                    local a18 = T.orig[addr] and T.orig[addr][i]
                    if pf ~= nil and a18 and pf:call("get_Ready") ~= true then
                        pf:call("set_Standby(System.Boolean)", false)
                        pf:write_qword(0x18, a18)
                        pf:call("set_Standby(System.Boolean)", true)
                        CH.T("타이틀 새 방식: 칸 " .. i .. " 의 프리팹이 6초 안에 준비되지 않아 원본으로 되돌림")
                    end
                end
            end)
            T.gave_up = T.req_want
        end
        T.busy = now
        return true
    end
    if T.busy and now - T.busy < 0.3 then return true end                      -- 막 끝남: 한 박자 쉼
    if T.req_t and ems:get_field("_IsReload") == true then ems:set_field("_IsReload", false) end
    local want, have = CH.tpf_want(), CH.tpf_have(ems)
    if not have or want == have then T.pending, T.want_t = nil, nil; return false end
    if T.gave_up == want then return false end   -- 이 구성은 다시 만들어도 맞지 않았다 → 예전 방식에 맡김
    if T.pending ~= want then T.pending, T.want_t = want, now end
    if now - T.want_t < 0.3 then return true end   -- 고르는 도중일 수 있으니 잠깐 모았다가
    if T.req_want == want and T.req_t and now - T.req_t < 10 then
        T.gave_up = want
        CH.T("타이틀 새 방식: 다시 만들었지만 고른 것과 다름 → 이 구성은 예전 방식에 맡김 | 지금 " .. have)
        return false
    end
    T.req_want, T.req_t = want, now
    T.tried[ems:get_address()] = nil
    pcall(CH.forget_objects, "타이틀 모델을 다시 만듦")
    last_status.player_key = nil   -- 대상이 바뀐 것처럼: 머리카락 규칙 등 부위에 묶인 기록을 새로 잡게 한다
    ems:set_field("_IsReload", true)
    ems:set_field("_SetupPhase", 0)
    ems:call("requestInstantiateVisual")
    T.busy = now
    CH.T("타이틀 새 방식: 고른 외형과 지금 모델이 달라 모델을 다시 만들게 함")
    return true
end
function CH.tpf_hooks()
    local td = sdk.find_type_definition("app.EventModelSetupper")
    local m = td and td:get_method("setupModelPartsPlayer")
    local md = td and td:get_method("doOnDestroy")
    if not m then CH.T("타이틀 새 방식: 메서드 없음") return end
    local cur = nil
    sdk.hook(m, function(args)
        cur = nil
        if CH.in_field then return end
        pcall(function() cur = sdk.to_managed_object(args[2]) end)
    end, function(ret)
        local o = cur
        cur = nil
        if o then
            pcall(function()
                local addr = o:get_address()
                if CH.tpf.skip[addr] then
                    -- 건너뛴 회차: 단계를 '부위 만들기'로 되돌려, 게임이 프리팹이 준비되기를 기다렸다가 다시 만들게 한다
                    o:set_field("_SetupPhase", 2)
                    CH.tpf.skip[addr] = nil
                    CH.T("타이틀 새 방식: 단계를 2(부위 만들기)로 되돌림")
                end
            end)
            local ok, e = pcall(CH.tpf_apply, o)
            if not ok then CH.T("타이틀 새 방식: 오류 " .. tostring(e)) end
        end
        return ret
    end)
    if md then sdk.hook(md, function(args) pcall(function() local ad = sdk.to_int64(args[2]); CH.tpf.tried[ad] = nil; CH.tpf.skip[ad] = nil; CH.tpf.orig[ad] = nil end) end, function(ret) return ret end) end
    local mc = td:get_method("createPlArmor(System.Int32)")
    if mc then
        sdk.hook(mc, function(args)
            if CH.in_field then return end
            local ok, skip = pcall(function() return CH.tpf_before_create(sdk.to_managed_object(args[2]), sdk.to_int64(args[3]) & 0xFFFFFFFF) end)
            if not ok then CH.T("타이틀 새 방식: 만들기 직전 오류 " .. tostring(skip)) return end
            if skip == true then return sdk.PreHookResult.SKIP_ORIGINAL end
        end, function(ret) return ret end)
    end
    local mi = td:get_method("instantiateRequest")
    if mi then
        sdk.hook(mi, function(args)
            local skip = false
            pcall(function() skip = CH.tpf.skip[sdk.to_int64(args[2])] ~= nil end)
            if skip then return sdk.PreHookResult.SKIP_ORIGINAL end
        end, function(ret) return ret end)
    else
        CH.T("타이틀 새 방식: instantiateRequest 를 찾지 못함")
    end
    CH.T("타이틀 새 방식: 가로채기 걸림")
end
-- 타이틀 화면: 게임이 고른 외형의 프리팹으로 부위를 직접 만들게 한다 (기본 켬. settings.json 의 title_pfb = false 로 끌 수 있음).
if settings.title_pfb ~= false then pcall(CH.tpf_hooks) end
-- 캐릭터 선택 화면은 게임이 만든 부위에 메쉬·재질을 끼우는 방식으로 둔다 (2026-12-17 결정).
--   프리팹으로 직접 만들게 하는 방식은 들어올 때의 첫 생성까지만 가능했다: 선택 화면에서 외형을 바꾸거나 껐을 때 게임이 부위를 다시 만들게 할
--   안전한 방법이 없다 (마네킹·겉모습 장치의 '다시 준비' 표시 4종은 게임이 가져가기만 하고 부위를 다시 만들지 않음. 부위를 바꾸는 것은
--   저장 장비 반영 함수이고, 그것을 스크립트에서 직접 부르면 게임이 꺼진다). 그래서 선택 화면에서는 외형의 물리가 적용되지 않는다 (사용자가 정한 예외).
CH.T("스크립트 읽기 끝")
-- 관리(동기화·정리): 실행 플러그인의 상태를 주기적으로 읽는다 (창이 닫혀 있어도. 끝났을 때 목록을 다시 읽어야 하므로)
re.on_frame(function() pcall(CH.run_tick) end)
