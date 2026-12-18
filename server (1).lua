script_name("DipperLarec")
script_author("TG: @ivtop")
script_version("1.4.4")

local encoding = require("encoding")
encoding.default = "CP1251"
local u8 = encoding.UTF8
local ffi = require("ffi")
local imgui = require("mimgui")
local sampev = require("samp.events")
local MONET_VERSION = rawget(_G, "MONET_VERSION")

-- ===== WEBVIEW (HTML МЕНЮ) =====
local webviews_ok, webviews = pcall(require, "webviews")
local WEB_BROWSER_ID = 9100
local web_state = { created = false, loaded = false }
local last_wv_event = 0 -- время последнего события от нашего WebView (для watchdog)
local WEB_DEBUG = false
local web_send -- forward declaration: объявлена до игровых функций, чтобы скан не падал на nil

local MIN_INTERVAL_SEC = 0.01
local LOOT_WAIT_MS = 3000
local SCRIPT_TITLE = "DipperLarec"
local SCRIPT_TG = "@ivtop"

local _MH_CP2U = {
 "\208\130 ", "\208\131 ", "\226\128\154 ", "\209\147 ", "\226\128\158 ",
 "\226\128\166 ", "\226\128\160 ", "\226\128\161 ", "\226\130\172 ",
 "\226\128\176 ", "\208\137 ", "\226\128\185 ", "\208\138 ", "\208\140 ",
 "\208\139 ", "\208\143 ", "\209\146 ", "\226\128\152 ", "\226\128\153 ",
 "\226\128\156 ", "\226\128\157 ", "\226\128\162 ", "\226\128\147 ",
 "\226\128\148 ", "\63 ", "\226\132\162 ", "\209\153 ", "\226\128\186 ",
 "\209\154 ", "\209\156 ", "\209\155 ", "\209\159 ", "\194\160 ",
 "\208\142 ", "\209\158 ", "\208\136 ", "\194\164 ", "\210\144 ",
 "\194\166 ", "\194\167 ", "\208\129 ", "\194\169 ", "\208\132 ",
 "\194\171 ", "\194\172 ", "\194\173 ", "\194\174 ", "\208\135 ",
 "\194\176 ", "\194\177 ", "\208\134 ", "\209\150 ", "\210\145 ",
 "\194\181 ", "\194\182 ", "\194\183 ", "\209\145 ", "\226\132\150 ",
 "\209\148 ", "\194\187 ", "\209\152 ", "\208\133 ", "\209\149 ",
 "\209\151 ", "\208\144 ", "\208\145 ", "\208\146 ", "\208\147 ",
 "\208\148 ", "\208\149 ", "\208\150 ", "\208\151 ", "\208\152 ",
 "\208\153 ", "\208\154 ", "\208\155 ", "\208\156 ", "\208\157 ",
 "\208\158 ", "\208\159 ", "\208\160 ", "\208\161 ", "\208\162 ",
 "\208\163 ", "\208\164 ", "\208\165 ", "\208\166 ", "\208\167 ",
 "\208\168 ", "\208\169 ", "\208\170 ", "\208\171 ", "\208\172 ",
 "\208\173 ", "\208\174 ", "\208\175 ", "\208\176 ", "\208\177 ",
 "\208\178 ", "\208\179 ", "\208\180 ", "\208\181 ", "\208\182 ",
 "\208\183 ", "\208\184 ", "\208\185 ", "\208\186 ", "\208\187 ",
 "\208\188 ", "\208\189 ", "\208\190 ", "\208\191 ", "\209\128 ",
 "\209\129 ", "\209\130 ", "\209\131 ", "\209\132 ", "\209\133 ",
 "\209\134 ", "\209\135 ", "\209\136 ", "\209\137 ", "\209\138 ",
 "\209\139 ", "\209\140 ", "\209\141 ", "\209\142 ", "\209\143 ",
}
local function is_valid_utf8(s)
    if type(s) ~= "string" or s == "" then return false end
    local i = 1
    local n = #s
    while i <= n do
        local b = s:byte(i)
        if b < 0x80 then i = i + 1
        elseif b >= 0xC2 and b <= 0xDF then
            if i + 1 > n then return false end
            local b2 = s:byte(i + 1)
            if b2 < 0x80 or b2 > 0xBF then return false end
            i = i + 2
        elseif b >= 0xE0 and b <= 0xEF then
            if i + 2 > n then return false end
            local b2, b3 = s:byte(i + 1, i + 2)
            if b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF then return false end
            if b == 0xE0 and b2 < 0xA0 then return false end
            i = i + 3
        elseif b >= 0xF0 and b <= 0xF4 then
            if i + 3 > n then return false end
            local b2, b3, b4 = s:byte(i + 1, i + 3)
            if b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF or b4 < 0x80 or b4 > 0xBF then return false end
            if b == 0xF0 and b2 < 0x90 then return false end
            i = i + 4
        else return false end
    end
    return true
end

local function mh_cp1251_to_utf8(s)
    if type(s) ~= "string" then s = tostring(s or "") end
    return (s:gsub("[\128-\255]", function(c) return _MH_CP2U[c:byte() - 127] end))
end

local function mh_dlg_cp(s)
    if type(s) ~= "string" or s == "" then return s or "" end
    if not s:find("[\128-\255]") then return s end
    local rest = s:gsub("[\194-\223][\128-\191]", "")
        :gsub("[\224-\239][\128-\191][\128-\191]", "")
        :gsub("[\240-\244][\128-\191][\128-\191][\128-\191]", "")
    if rest:find("[\128-\255]") then return s end
    return (s:gsub("[\194-\244][\128-\191]*", function(c)
        local n = #c
        if n == 2 then
            local a, b = c:byte(1, 2)
            if a == 208 or a == 209 then
                local cp = (a - 192) * 64 + (b - 128)
                if cp >= 1040 and cp <= 1103 then return string.char(cp - 1040 + 192) end
                if cp == 1025 then return "\168" end
                if cp == 1105 then return "\184" end
            elseif c == "\194\160" then return " "
            elseif c == "\194\171" then return "\171"
            elseif c == "\194\187" then return "\187" end
            return c
        elseif c == "\226\132\150" then return "\185"
        elseif c == "\226\128\147" or c == "\226\128\148" then return "-" end
        return "?"
    end))
end

local function is_mobile_client() return MONET_VERSION ~= nil end
local function to_utf8(s)
    if type(s) ~= "string" or s == "" then return "" end
    if is_valid_utf8(s) and s:find("[\208\209]") then return s end
    local ok, res = pcall(u8, s)
    if ok and type(res) == "string" and #res > 0 then return res end
    local fixed = mh_cp1251_to_utf8(s)
    if #fixed > 0 then return fixed end
    return s
end

local function to_cp1251(s)
    if type(s) ~= "string" or s == "" then return "" end
    local dlg = mh_dlg_cp(s)
    if dlg ~= s then return dlg end
    local ok, res = pcall(function() return encoding.UTF8:decode(s) end)
    if ok and type(res) == "string" then return res end
    return s
end

local function strip_colors(s)
    if type(s) ~= "string" then return "" end
    return s:gsub("{%x%x%x%x%x%x}", ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function fh_lower(s)
    if not s then return "" end
    s = tostring(s):lower()
    return (s:gsub("[\192-\223\168]", function(c)
        if c == "\168" then return "\184" end
        return string.char(c:byte() + 32)
    end))
end

local function fh_search_key(s) return (fh_lower(s):gsub("\184", "\229")) end
local function mh_fix_item_name(nm, id)
    if type(nm) ~= "string" or nm == "" then return nm end
    local db = rawget(_G, "mh_arz_items_db")
    if type(db) ~= "table" then return nm end
    local i = tonumber(id)
    local first = nm:sub(1, 1)
    local broken = first == "?" or first == ":" or nm:find("\203\184", 1, true) == 1
    if not broken then return nm end
    if not _G._mh_cat_names or (os.clock() - (_G._mh_cat_names_t or 0)) > 120 then
        local set = {}
        for k, v in pairs(db) do
            if type(k) == "number" and k < 899999 and type(v) == "string" then set[v] = true end
        end
        _G._mh_cat_names, _G._mh_cat_names_t = set, os.clock()
    end
    local set = _G._mh_cat_names
    if set[nm] then return nm end
    if i and i > 0 and i < 899999 and type(db[i]) == "string" and db[i] ~= "" then return db[i] end
    local rest = (first == "?" or first == ":") and nm:sub(2) or nm:sub(3)
    local found
    for b = 0xC2, 0xDF do
        for _, y in ipairs({ "\184", "\168" }) do
            local cand = string.char(b) .. y .. rest
            if set[cand] then
                if found and found ~= cand then return nm end
                found = cand
            end
        end
    end
    return found or nm
end

local function ensure_dir(path)
    if type(path) ~= "string" or path == "" then return end
    if doesDirectoryExist(path) then return end
    local norm = path:gsub("/", "\\")
    local cur = ""
    for part in norm:gmatch("[^\\]+") do
        if part:match("^[A-Za-z]:$") and cur == "" then cur = part
        else cur = (cur == "") and part or (cur .. "\\" .. part) end
        if not doesDirectoryExist(cur) then pcall(createDirectory, cur) end
    end
end
local function json_encode(v)
    local t = type(v)
    if t == "nil" then return "null" end
    if t == "boolean" then return v and "true" or "false" end
    if t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return "0" end
        return tostring(v)
    end
    if t == "string" then
        local esc = v:gsub("\\", "\\\\"):gsub('"', '\\"')
            :gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t")
        return '"' .. esc .. '"'
    end
    if t == "table" then
        local is_arr = true; local max_i = 0; local count = 0
        for k in pairs(v) do
            count = count + 1
            if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then is_arr = false; break end
            if k > max_i then max_i = k end
        end
        if is_arr and max_i == count then
            local parts = {}
            for i = 1, max_i do parts[#parts + 1] = json_encode(v[i]) end
            return "[" .. table.concat(parts, ", ") .. "]"
        else
            local parts = {}
            for k, val in pairs(v) do
                parts[#parts + 1] = json_encode(tostring(k)) .. ": " .. json_encode(val)
            end
            return "{" .. table.concat(parts, ", ") .. "}"
        end
    end
    return "null"
end
local function json_decode(str)
    if type(str) ~= "string" or str == "" then return nil end
    local pos = 1; local len = #str
    local function skip_ws()
        while pos <= len do
            local b = string.byte(str, pos)
            if b == 32 or b == 9 or b == 10 or b == 13 then pos = pos + 1 else break end
        end
    end
    local parse_val
    local function parse_str()
        pos = pos + 1; local out = {}
        while pos <= len do
            local c = str:sub(pos, pos)
            if c == '"' then pos = pos + 1; return table.concat(out)
            elseif c == "\\" then
                pos = pos + 1; local e = str:sub(pos, pos)
                if e == '"' or e == "\\" or e == "/" then out[#out + 1] = e
                elseif e == "n" then out[#out + 1] = "\n"
                elseif e == "r" then out[#out + 1] = "\r"
                elseif e == "t" then out[#out + 1] = "\t"
                elseif e == "u" then
                    local hex = str:sub(pos + 1, pos + 4); local code = tonumber(hex, 16)
                    if code then
                        if code < 0x80 then out[#out + 1] = string.char(code)
                        elseif code < 0x800 then out[#out + 1] = string.char(0xC0 + math.floor(code / 64), 0x80 + (code % 64))
                        else out[#out + 1] = string.char(0xE0 + math.floor(code / 4096), 0x80 + (math.floor(code / 64) % 64), 0x80 + (code % 64)) end
                        pos = pos + 4
                    end
                end
                pos = pos + 1
            else out[#out + 1] = c; pos = pos + 1 end
        end
        return nil
    end
    local function parse_arr()
        pos = pos + 1; local arr = {}; skip_ws()
        if str:sub(pos, pos) == "]" then pos = pos + 1; return arr end
        while pos <= len do
            local v = parse_val(); arr[#arr + 1] = v; skip_ws()
            local ch = str:sub(pos, pos)
            if ch == "]" then pos = pos + 1; return arr
            elseif ch == "," then pos = pos + 1
            else return nil end
        end
        return nil
    end
    local function parse_obj()
        pos = pos + 1; local obj = {}; skip_ws()
        if str:sub(pos, pos) == "}" then pos = pos + 1; return obj end
        while pos <= len do
            skip_ws()
            if str:sub(pos, pos) ~= '"' then return nil end
            local k = parse_str()
            if k == nil then return nil end
            skip_ws()
            if str:sub(pos, pos) ~= ":" then return nil end
            pos = pos + 1
            local v = parse_val(); obj[k] = v; skip_ws()
            local ch = str:sub(pos, pos)
            if ch == "}" then pos = pos + 1; return obj
            elseif ch == "," then pos = pos + 1
            else return nil end
        end
        return nil
    end
    parse_val = function()
        skip_ws(); local ch = str:sub(pos, pos)
        if ch == '"' then return parse_str()
        elseif ch == "{" then return parse_obj()
        elseif ch == "[" then return parse_arr()
        elseif ch == "t" and str:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
        elseif ch == "f" and str:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
        elseif ch == "n" and str:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil
        else
            local num_s = str:match("^%-?%d+%.?%d*[eE]?[%+%-]?%d*", pos)
            if num_s then pos = pos + #num_s; return tonumber(num_s) end
        end
        return nil
    end
    return parse_val()
end
local BASE_DIR = getWorkingDirectory() .. "\\config\\DipperLarec"
ensure_dir(BASE_DIR)
local CFG_FILE = BASE_DIR .. "\\config.json"
local LOOT_FILE = BASE_DIR .. "\\catch_loot_log.json"

local cfg = {
    selected_name = "",
    selected_slot = -1,
    selected_item_id = 0,
    open_count = 1,
}

local loot_log = {
    opens_by_day = {},
    drops_by_day = {},
    items_total = {},
    box_stats = {},
    total_money = 0,
    total_exp = 0,
    total_guard_exp = 0,
    total_opened = 0,
}

local inventory_list = {}
local inv_scanning = false
local inv_dialog_step = 0
local ao_item_to_slot = {}
local ao_slot_to_item = {}
local ao_session_open = false
local ao_loot_capture_until = 0
local ao_open_seq = 0
local ao_loot_seen = {}
local ao_recent_loot = {}
local queue_list = {}
local ui_tab = 0
local selected_info_box = nil
local running = false
local busy_cycle = false
local session_done = 0
local status_text = "Ожидание (нажми «Сканировать инв.»)"
local open_confirm_token = 0
local waiting_for_exp_second_line = false
local current_queue_idx = 1
local current_box_name = ""
local ui_hunter_mode = imgui.new.bool(false)
local hunter_abort_current = false

local function mark_open_confirmed() open_confirm_token = open_confirm_token + 1 end

local function msg_chat(txt)
    if type(sampAddChatMessage) == "function" then
        sampAddChatMessage("[" .. SCRIPT_TITLE .. "] " .. to_cp1251(txt), 0x4FC3F7)
    end
end
local function save_cfg()
    ensure_dir(BASE_DIR)
    local f = io.open(CFG_FILE, "w")
    if not f then return end
    f:write(json_encode(cfg))
    f:close()
end

local function load_cfg()
    local f = io.open(CFG_FILE, "r")
    if not f then return end
    local raw = f:read("*a")
    f:close()
    local d = json_decode(raw)
    if type(d) == "table" then
        if type(d.selected_name) == "string" then cfg.selected_name = d.selected_name end
        if type(d.selected_slot) == "number" then cfg.selected_slot = math.floor(d.selected_slot) end
        if type(d.selected_item_id) == "number" then cfg.selected_item_id = math.floor(d.selected_item_id) end
        if type(d.open_count) == "number" and d.open_count >= 0 then cfg.open_count = math.floor(d.open_count) end
    end
end

local function save_loot_log()
    ensure_dir(BASE_DIR)
    local f = io.open(LOOT_FILE, "w")
    if not f then return end
    f:write(json_encode(loot_log))
    f:close()
end

local function load_loot_log()
    local f = io.open(LOOT_FILE, "r")
    if not f then return end
    local raw = f:read("*a")
    f:close()
    local d = json_decode(raw)
    if type(d) == "table" then
        loot_log.opens_by_day = type(d.opens_by_day) == "table" and d.opens_by_day or {}
        loot_log.drops_by_day = type(d.drops_by_day) == "table" and d.drops_by_day or {}
        loot_log.items_total = type(d.items_total) == "table" and d.items_total or {}
        loot_log.box_stats = type(d.box_stats) == "table" and d.box_stats or {}
        loot_log.total_opened = tonumber(d.total_opened) or 0
        loot_log.total_money = tonumber(d.total_money) or 0
        loot_log.total_exp = tonumber(d.total_exp) or 0
        loot_log.total_guard_exp = tonumber(d.total_guard_exp) or 0
        for nm, stat in pairs(loot_log.box_stats) do
            if type(stat) ~= "table" then
                loot_log.box_stats[nm] = { opened = 0, items = {}, money = 0, exp = 0, guard_exp = 0 }
            else
                if type(stat.items) ~= "table" then stat.items = {} end
                if type(stat.money) ~= "number" then stat.money = 0 end
                if type(stat.exp) ~= "number" then stat.exp = 0 end
                if type(stat.guard_exp) ~= "number" then stat.guard_exp = 0 end
            end
        end
    end
end

local MOJ_SERVER_URL = "https://dipper-server.onrender.com/api/sync"

local WEB_HTML_PATH = getWorkingDirectory() .. "\\config\\DipperLarec\\web\\index.html"
-- можно указать ссылку, тогда Lua откроет страницу прямо с сервера:
-- local WEB_HTML_PATH = "https://ваш-аккаунт.github.io/gravity-world/index.html"

local AUTH_PLAYER_URL = "https://dipper-server.onrender.com/api/auth/player"
local AUTH_DEV_URL    = "https://dipper-server.onrender.com/api/auth/dev"
local auth_token, auth_id, auth_role, auth_display = nil, nil, nil, nil

-- ===== UID аккаунта Аризоны (главная привязка аккаунта: сервер + UID) =====
local auth_player -- forward declaration: вызывается из парсера UID до определения
local arz_uid = nil           -- UID из /stats, nil пока не получен
local arz_uid_requesting = false -- защита от повторного запроса в тот же момент

local function try_parse_uid(text)
    if arz_uid or type(text) ~= "string" then return end
    local u = text:match("[Uu][Ii][Dd]:%s*(%d+)")
    if u and #u >= 3 then
        arz_uid = u
        msg_chat("UID аккаунта получен: " .. u .. " — привязываю аккаунт")
        lua_thread.create(function()
            wait(300)
            auth_player()
        end)
    end
end

local function push_loot_to_server()
    local f = io.open(LOOT_FILE, "r")
    if not f then return end
    local content = f:read("*a")
    f:close()
    local payload = '{"log":' .. content .. '}'
    local tmp = BASE_DIR .. "push_payload.json"
    local t = io.open(tmp, "w")
    t:write(payload)
    t:close()
    os.execute(string.format('curl -s -X POST -H "Content-Type: application/json" --data @"%s" "%s"', tmp, MOJ_SERVER_URL))
end
local function pc_cef_send(text)
    local bs = raknetNewBitStream()
    raknetBitStreamWriteInt8(bs, 220)
    raknetBitStreamWriteInt8(bs, 18)
    raknetBitStreamWriteInt16(bs, #text)
    raknetBitStreamWriteString(bs, text)
    raknetBitStreamWriteInt32(bs, 0)
    raknetSendBitStreamEx(bs, 1, 7, 1)
    raknetDeleteBitStream(bs)
end

local function yzr1t(interfaceid, id, subid, json_str)
    json_str = tostring(json_str or "")
    if not is_mobile_client() then
        local slot = tonumber(json_str:match('"slot"%s*:%s*(%d+)'))
        local tp = tonumber(json_str:match('"type"%s*:%s*(%d+)'))
        if interfaceid == 52 and subid == 2 and slot and tp then
            pc_cef_send(string.format('clickOnBlock|{"slot":%d,"type":%d}', slot, tp))
        elseif interfaceid == 52 and subid == 3 and slot and tp then
            pc_cef_send(string.format('useItem|{"action":1,"id":0,"slot":%d,"type":%d}', slot, tp))
        end
        return
    end
    local bs = raknetNewBitStream()
    raknetBitStreamWriteInt8(bs, 220)
    raknetBitStreamWriteInt8(bs, 63)
    raknetBitStreamWriteInt8(bs, interfaceid)
    raknetBitStreamWriteInt32(bs, id)
    raknetBitStreamWriteInt32(bs, subid)
    raknetBitStreamWriteInt16(bs, #json_str)
    raknetBitStreamWriteString(bs, json_str)
    raknetSendBitStreamEx(bs, 1, 7, 1)
    raknetDeleteBitStream(bs)
end

local function record_open(box_name)
    local day = os.date("%Y-%m-%d")
    if type(loot_log.opens_by_day[day]) ~= "table" then
        loot_log.opens_by_day[day] = { total = 0, boxes = {} }
    end
    loot_log.opens_by_day[day].total = (tonumber(loot_log.opens_by_day[day].total) or 0) + 1
    loot_log.total_opened = (tonumber(loot_log.total_opened) or 0) + 1
    local nm = strip_colors(box_name or "")
    if nm ~= "" then
        if type(loot_log.opens_by_day[day].boxes) ~= "table" then
            loot_log.opens_by_day[day].boxes = {}
        end
        loot_log.opens_by_day[day].boxes[nm] = (tonumber(loot_log.opens_by_day[day].boxes[nm]) or 0) + 1
        if type(loot_log.box_stats[nm]) ~= "table" then
            loot_log.box_stats[nm] = { opened = 0, items = {}, money = 0, exp = 0, guard_exp = 0 }
        end
        loot_log.box_stats[nm].opened = loot_log.box_stats[nm].opened + 1
        loot_log.box_stats[nm].money = tonumber(loot_log.box_stats[nm].money) or 0
        loot_log.box_stats[nm].exp = tonumber(loot_log.box_stats[nm].exp) or 0
        loot_log.box_stats[nm].guard_exp = tonumber(loot_log.box_stats[nm].guard_exp) or 0
    end
    save_loot_log()
    push_loot_to_server()
    -- Обновляем HTML статистику
    web_send("stats_update", {
        total_opened = loot_log.total_opened,
        total_money = loot_log.total_money,
        total_exp = loot_log.total_exp,
        total_guard_exp = loot_log.total_guard_exp,
        box_stats = loot_log.box_stats,
    })
end
local function record_loot_from_text(text)
    if type(text) ~= "string" or text == "" then return false end
    local clean = strip_colors(text)
    local item = clean:match("Вам был добавлен предмет%s*:%s*'(.-)'")
        or clean:match("Вам был добавлен предмет%s*'(.-)'")
        or clean:match('Вам был добавлен предмет%s*:%s*"(.-)"')
        or clean:match('Вам был добавлен предмет%s*"(.-)"')
        or clean:match("Вам начислено%s*([%d%.,$]+)")
    if not item or item == "" then
        local u_clean = strip_colors(to_utf8(text))
        item = u_clean:match("Вам был добавлен предмет%s*:%s*'(.-)'")
            or u_clean:match("Вам был добавлен предмет%s*'(.-)'")
            or u_clean:match('Вам был добавлен предмет%s*:%s*"(.-)"')
            or u_clean:match('Вам был добавлен предмет%s*"(.-)"')
            or u_clean:match("Вам начислено%s*([%d%.,$]+)")
        clean = u_clean
    end
    if not item or item == "" then
        local nm = clean:match("«([^«»]+)»") or clean:match('"([^"]+)"')
        if nm and #nm > 2 and #nm < 60 then
            local low2 = clean:lower()
            if low2:find("предмет",1,true) or low2:find("получил",1,true) or low2:find("выиграл",1,true) or low2:find("приз",1,true) or low2:find("ларец",1,true) then
                item = nm
            end
        end
    end
    if not item or item == "" then return false end
    item = to_utf8(item):gsub("^%s+", ""):gsub("%s+$", "")
    if item == "" then return false end
    local box_nm = strip_colors(current_box_name or "")

    -- Охотник за авто
    if ui_hunter_mode[0] and running then
        if item:find("Сертификат", 1, true) or item:find("Автомобиль", 1, true) or item:find("Авто", 1, true) then
            hunter_abort_current = true
            mark_open_confirmed()
            status_text = "Сертификат найден! Пропуск остатка ларца."
            return true
        end
    end

    -- ПАССИВНЫЕ (прилипала и передаваемый EXP)
    local is_passive = item:find("охранни", 1, true)
        or item:find("Передаваемые", 1, true)
        or item:find("Передаваемый", 1, true)
    if is_passive then
        local qty = tonumber(clean:match("['\"»][^'\"«]+['\"«]%s*[xх]%s*(%d+)"))
            or tonumber(clean:match("[xх]%s*(%d+)"))
            or tonumber(clean:match("%((%d+)%s*шт"))
            or 1
        if qty < 1 then qty = 1 end
        qty = math.floor(qty)
        local day = os.date("%Y-%m-%d")
        if type(loot_log.drops_by_day[day]) ~= "table" then loot_log.drops_by_day[day] = {} end
        loot_log.drops_by_day[day][item] = (tonumber(loot_log.drops_by_day[day][item]) or 0) + qty
        loot_log.items_total[item] = (tonumber(loot_log.items_total[item]) or 0) + qty
        if box_nm ~= "" then
            if type(loot_log.box_stats[box_nm]) ~= "table" then
                loot_log.box_stats[box_nm] = { opened = 0, items = {}, money = 0, exp = 0, guard_exp = 0 }
            end
            if item:find("охранни", 1, true) then
                loot_log.total_guard_exp = (tonumber(loot_log.total_guard_exp) or 0) + qty
                loot_log.box_stats[box_nm].guard_exp = (tonumber(loot_log.box_stats[box_nm].guard_exp) or 0) + qty
                local display_name = "Талон для охранника: +1 EXP"
                loot_log.box_stats[box_nm].items[display_name] = (tonumber(loot_log.box_stats[box_nm].items[display_name]) or 0) + qty
            else
                local display_name = "Талон: +1 EXP (Передаваемые)"
                loot_log.box_stats[box_nm].items[display_name] = (tonumber(loot_log.box_stats[box_nm].items[display_name]) or 0) + qty
            end
        end
        save_loot_log()
        push_loot_to_server()
        web_send("stats_update", {
            total_opened = loot_log.total_opened,
            total_money = loot_log.total_money,
            total_exp = loot_log.total_exp,
            total_guard_exp = loot_log.total_guard_exp,
            box_stats = loot_log.box_stats,
            items_total = loot_log.items_total,
        })
        return false
    end
    -- ЛОГИКА ПОДТВЕРЖДЕНИЯ
    local is_exp_item = item:find("EXP", 1, true) or item:find("exp", 1, true)
    local is_nachisleno = clean:find("Вам начислено", 1, true)
    local is_money = item:find("$", 1, true) or item:match("^%d+[%.,]?%d*$")
    local already_confirmed_this_cycle = false
    if is_nachisleno then
        mark_open_confirmed()
        waiting_for_exp_second_line = false
        already_confirmed_this_cycle = true
    elseif is_exp_item then
        waiting_for_exp_second_line = true
    elseif not waiting_for_exp_second_line and not already_confirmed_this_cycle then
        mark_open_confirmed()
        already_confirmed_this_cycle = true
    end

    -- ПОДСЧЁТ EXP И ДЕНЕГ
    if is_nachisleno then
        local exp_sys = clean:match("Вам начислено%s*([%d%.,]+)%s*очк")
            or clean:match("Вам начислено%s*([%d%.,]+)%s*[Ee][Xx][Pp]")
            or clean:match("Вам начислено%s*([%d%.,]+)%s*опыт")
        if exp_sys then
            local n = tonumber((exp_sys:gsub("[^%d]", "")))
            if n and n > 0 then
                loot_log.total_exp = (tonumber(loot_log.total_exp) or 0) + n
                if box_nm ~= "" then
                    if type(loot_log.box_stats[box_nm]) ~= "table" then
                        loot_log.box_stats[box_nm] = { opened = 0, items = {}, money = 0, exp = 0, guard_exp = 0 }
                    end
                    loot_log.box_stats[box_nm].exp = (tonumber(loot_log.box_stats[box_nm].exp) or 0) + n
                end
            end
        end
        if not clean:find("[Ee][Xx][Pp]", 1) and not clean:find("опыт", 1, true) and not clean:find("очк", 1, true) then
            local money_val = clean:match("%$%s*([%d%.,]+)")
            if money_val then
                local money_amount = tonumber((money_val:gsub("[^%d]", "")))
                if money_amount and money_amount > 0 then
                    loot_log.total_money = (tonumber(loot_log.total_money) or 0) + money_amount
                    if box_nm ~= "" then
                        if type(loot_log.box_stats[box_nm]) ~= "table" then
                            loot_log.box_stats[box_nm] = { opened = 0, items = {}, money = 0, exp = 0, guard_exp = 0 }
                        end
                        loot_log.box_stats[box_nm].money = (tonumber(loot_log.box_stats[box_nm].money) or 0) + money_amount
                        local display_name = "Деньги ($)"
                        loot_log.box_stats[box_nm].items[display_name] = (tonumber(loot_log.box_stats[box_nm].items[display_name]) or 0) + money_amount
                    end
                end
            end
        end
    end

    -- ЛОГИКА СТАТИСТИКИ (ОСТАЛЬНОЙ ЛУТ)
    local qty = tonumber(clean:match("['\"»][^'\"«]+['\"«]%s*[xх]%s*(%d+)"))
        or tonumber(clean:match("[xх]%s*(%d+)"))
        or tonumber(clean:match("%((%d+)%s*шт"))
        or 1
    if qty < 1 then qty = 1 end
    qty = math.floor(qty)
    local is_auto_capture = ao_session_open or (ao_loot_capture_until >= os.time())
    if is_auto_capture then
        local seq = tonumber(ao_open_seq) or 0
        ao_loot_seen[seq] = ao_loot_seen[seq] or {}
        local sig = item .. "\31" .. tostring(qty)
        if ao_loot_seen[seq][sig] then return false end
        ao_loot_seen[seq][sig] = true
        if box_nm ~= "" and not is_money then
            if type(loot_log.box_stats[box_nm]) ~= "table" then
                loot_log.box_stats[box_nm] = { opened = 0, items = {} }
            end
            loot_log.box_stats[box_nm].items[item] =
                (tonumber(loot_log.box_stats[box_nm].items[item]) or 0) + qty
        end
    else
        local sig = item .. "\31" .. tostring(qty)
        local now = os.clock()
        local prev = ao_recent_loot[sig]
        if prev and (now - prev) < 0.8 then return false end
        ao_recent_loot[sig] = now
    end
    local day = os.date("%Y-%m-%d")
    if type(loot_log.drops_by_day[day]) ~= "table" then
        loot_log.drops_by_day[day] = {}
    end
    loot_log.drops_by_day[day][item] = (tonumber(loot_log.drops_by_day[day][item]) or 0) + qty
    loot_log.items_total[item] = (tonumber(loot_log.items_total[item]) or 0) + qty
    save_loot_log()
    push_loot_to_server()
    web_send("stats_update", {
        total_opened = loot_log.total_opened,
        total_money = loot_log.total_money,
        total_exp = loot_log.total_exp,
        total_guard_exp = loot_log.total_guard_exp,
        box_stats = loot_log.box_stats,
        items_total = loot_log.items_total,
    })
    return true
end
local function parse_inventory_dialog(dlg_text)
    local norm_dlg = mh_dlg_cp(tostring(dlg_text or ""))
    local raw_items = {}
    for line in norm_dlg:gmatch("[^\r\n]+") do
        local clean = line:gsub("{%x+}", "")
        local slot_s, name, cnt_s = clean:match("%[(%d+)%]%s+(.-)%s+%{[^}]+%}%[(%d+)%s+")
        if not slot_s then
            slot_s, name, cnt_s = clean:match("%[(%d+)%]%s+(.-)%s+%[(%d+)%s+")
        end
        if not slot_s then
            slot_s, name, cnt_s = clean:match("%[(%d+)%]%s+(.-)%s+%[(%d+)%]")
        end
        if slot_s and name and cnt_s then
            local _slot = tonumber(slot_s)
            local _cnt = tonumber(cnt_s) or 1
            local fixed_cp = mh_fix_item_name(name:match("^%s*(.-)%s*$") or name, ao_slot_to_item[_slot])
            local u_name = to_utf8(fixed_cp):match("^%s*(.-)%s*$") or ""
            if u_name ~= "" and u_name ~= "Название" then
                table.insert(raw_items, { slot = _slot, name = u_name, count = _cnt })
            end
        end
    end
    local grouped = {}
    local name_map = {}
    for _, item in ipairs(raw_items) do
        local mapped_id = ao_slot_to_item[item.slot]
        if name_map[item.name] then
            local g = name_map[item.name]
            g.count = g.count + item.count
            table.insert(g.stacks, { slot = item.slot, count = item.count })
            if not g.item_id and mapped_id then g.item_id = mapped_id end
        else
            local g = { name = item.name, count = item.count, item_id = mapped_id, stacks = { { slot = item.slot, count = item.count } } }
            table.insert(grouped, g)
            name_map[item.name] = g
        end
    end
    for _, g in ipairs(grouped) do
        local found = false
        for _, v in ipairs(inventory_list) do
            if v.name == g.name then
                v.count = v.count + g.count
                for _, st in ipairs(g.stacks) do table.insert(v.stacks, st) end
                if not v.item_id and g.item_id then v.item_id = g.item_id end
                found = true
                break
            end
        end
        if not found then table.insert(inventory_list, g) end
    end
end
local function get_selected_entry()
    if cfg.selected_name == "" then return nil end
    for _, it in ipairs(inventory_list) do
        if it.name == cfg.selected_name then return it end
    end
    return nil
end

local function get_inventory_entry_by_name(name)
    if type(name) ~= "string" or name == "" then return nil end
    for _, it in ipairs(inventory_list) do
        if it.name == name then return it end
    end
    return nil
end

local function refresh_selection_after_scan()
    for _, q in ipairs(queue_list) do
        local ent = get_inventory_entry_by_name(q.name)
        if ent then
            q.item_id = ent.item_id or q.item_id
            if ent.stacks and ent.stacks[1] then q.slot = ent.stacks[1].slot end
        end
    end
    local ent = get_selected_entry()
    if ent and ent.stacks and ent.stacks[1] then
        cfg.selected_slot = ent.stacks[1].slot
        if ent.item_id then cfg.selected_item_id = ent.item_id end
        if cfg.open_count <= 0 or cfg.open_count > ent.count then cfg.open_count = ent.count end
        save_cfg()
        return
    end
    if inventory_list[1] and inventory_list[1].stacks and inventory_list[1].stacks[1] then
        cfg.selected_name = inventory_list[1].name
        cfg.selected_slot = inventory_list[1].stacks[1].slot
        cfg.selected_item_id = inventory_list[1].item_id or 0
        cfg.open_count = inventory_list[1].count
        save_cfg()
    end
end

local function start_inventory_scan()
    if inv_scanning then return end
    inv_scanning = true
    inv_dialog_step = 0
    inventory_list = {}
    status_text = "Сканирую инвентарь..."
    msg_chat("Сканирую инвентарь через /mm...")
    web_send("status", { active = true, text = "Сканирую..." })
    sampSendChat("/mm")
    lua_thread.create(function()
        local w = 0
        while inv_scanning and w < 1000 do
            wait(10); w = w + 1
        end
        if inv_scanning then
            inv_scanning = false
            inv_dialog_step = 0
            status_text = "Таймаут сканирования инвентаря"
            msg_chat("Инвентарь не получен (таймаут).")
            web_send("status", { active = false, text = "Таймаут" })
        end
    end)
end

local function resolve_current_slot()
    if cfg.selected_item_id and cfg.selected_item_id > 0 and ao_item_to_slot[cfg.selected_item_id] then
        return tonumber(ao_item_to_slot[cfg.selected_item_id])
    end
    local ent = get_selected_entry()
    if ent and ent.stacks and ent.stacks[1] and tonumber(ent.stacks[1].slot) then
        return tonumber(ent.stacks[1].slot)
    end
    if cfg.selected_slot and cfg.selected_slot >= 0 then return tonumber(cfg.selected_slot) end
    return nil
end
local function stop_opening(reason_status)
    running = false
    busy_cycle = false
    ao_session_open = false
    waiting_for_exp_second_line = false
    hunter_abort_current = false
    status_text = reason_status or "Остановлено"
    web_send("status", { active = false, text = reason_status or "Остановлено" })
end

local function start_opening_loop()
    if running or busy_cycle then return end
    if #queue_list == 0 then
        msg_chat("Очередь пуста. Добавь ларцы в очередь.")
        return
    end
    session_done = 0
    current_queue_idx = 1
    ao_session_open = false
    waiting_for_exp_second_line = false
    hunter_abort_current = false
    running = true
    busy_cycle = true
    status_text = "Запуск..."
    msg_chat("Старт очереди...")
    web_send("status", { active = true, text = "Запуск очереди..." })
    lua_thread.create(function()
        while running and current_queue_idx <= #queue_list do
            local box = queue_list[current_queue_idx]
            if not box then break end
            current_box_name = box.name
            cfg.selected_name = box.name
            cfg.selected_item_id = box.item_id or 0
            local ent = get_inventory_entry_by_name(box.name)
            if ent and ent.stacks and ent.stacks[1] then
                cfg.selected_slot = ent.stacks[1].slot
                if ent.item_id then cfg.selected_item_id = ent.item_id end
            end
            cfg.open_count = box.count
            session_done = 0
            hunter_abort_current = false
            while running do
                while inv_scanning and running do wait(100) end
                if not running then break end
                if hunter_abort_current then
                    hunter_abort_current = false
                    status_text = string.format("Пропуск остатка: %s", box.name)
                    break
                end
                if cfg.open_count > 0 and session_done >= cfg.open_count then break end
                local real_slot = resolve_current_slot()
                if not real_slot or real_slot < 0 then
                    stop_opening("Слот не найден! Просканируй инвентарь.")
                    msg_chat("Слот ларца не найден. Просканируй инвентарь.")
                    break
                end
                if not ao_session_open then
                    yzr1t(52, -1, 0, '""')
                    wait(300)
                    ao_session_open = true
                end
                if not running then break end
                local confirmed = false
                local token_before = open_confirm_token
                ao_open_seq = (tonumber(ao_open_seq) or 0) + 1
                ao_loot_seen[ao_open_seq] = {}
                waiting_for_exp_second_line = false
                ao_loot_capture_until = os.time() + 15
                yzr1t(52, -1, 2, '{"slot":' .. tostring(real_slot) .. ',"type":1}')
                wait(30)
                yzr1t(52, -1, 3, '{"action":1,"id":0,"slot":' .. tostring(real_slot) .. ',"type":1}')
                local elapsed = 0
                while elapsed < LOOT_WAIT_MS do
                    if not running then break end
                    if open_confirm_token ~= token_before then
                        confirmed = true
                        break
                    end
                    wait(10)
                    elapsed = elapsed + 10
                end
                if not running then break end
                if confirmed then
                    session_done = session_done + 1
                    record_open(cfg.selected_name)
                    local ent2 = get_inventory_entry_by_name(box.name)
                    if ent2 and ent2.count and ent2.count > 0 then
                        ent2.count = ent2.count - 1
                        if ent2.stacks and ent2.stacks[1] then
                            ent2.stacks[1].count = ent2.stacks[1].count - 1
                            if ent2.stacks[1].count <= 0 then
                                table.remove(ent2.stacks, 1)
                            end
                        end
                    end
                    status_text = string.format("Очередь: %s (%d/%d)", box.name, session_done, box.count)
                else
                    if not hunter_abort_current then
                        stop_opening("Сервер не ответил")
                        msg_chat("Ошибка: нет ответа от сервера.")
                        break
                    end
                end
                wait(MIN_INTERVAL_SEC)
            end
            if not running then break end
            current_queue_idx = current_queue_idx + 1
            wait(100)
        end
        if running then
            stop_opening("Очередь завершена")
            msg_chat("Все ларцы из очереди открыты.")
        end
        busy_cycle = false
    end)
end
function sampev.onServerMessage(color, text)
    try_parse_uid(text)
    record_loot_from_text(text)
end

function sampev.onShowDialog(dialogId, style, title, button1, button2, text)
    try_parse_uid(text)
    if not inv_scanning then return end
    if dialogId == 722 or dialogId == 600 or dialogId == 235 then
        inv_dialog_step = inv_dialog_step + 1
        lua_thread.create(function()
            wait(150)
            sampSendDialogResponse(dialogId, 1, 0, "")
        end)
        return false
    end
    local t = mh_dlg_cp(tostring(text or ""))
    local is_inv_dlg = dialogId == 25492 or dialogId == 25494 or dialogId == 25493
        or (t:find("%[%d+%]") and t:find("%[%d+ шт%]"))
        or t:find("\xc8\xed\xe2\xe5\xed\xf2\xe0\xf0\xfc:", 1, true)
        or t:find("\xd1\xeb\xe5\xe4\xf3\xfe\xf9\xe0\xff \xf1\xf2\xf0\xe0\xed\xe8\xf6\xe0", 1, true)
        or t:find("\xcf\xf0\xe5\xd4\xfb\xe4\xf3\xf9\xe0\xff \xf1\xf2\xf0\xe0\xed\xe8\xf6\xe0", 1, true)
    if is_inv_dlg then
        parse_inventory_dialog(t)
        local next_idx = nil
        local iline = 0
        for ln in t:gmatch("[^\n]+") do
            iline = iline + 1
            if iline > 1 and ln:find("\xd1\xeb\xe5\xe4\xf3\xfe\xf9\xe0\xff \xf1\xf2\xf0\xe0\xed\xe8\xf6\xe0", 1, true) then
                next_idx = iline - 2
                break
            end
        end
        if next_idx then
            status_text = "Листаю инвентарь (" .. tostring(#inventory_list) .. " поз.)..."
            lua_thread.create(function()
                wait(150)
                sampSendDialogResponse(dialogId, 1, next_idx, "")
            end)
        else
            inv_scanning = false
            inv_dialog_step = 0
            refresh_selection_after_scan()
            status_text = "Инвентарь: " .. tostring(#inventory_list) .. " позиций"
            msg_chat("Инвентарь готов: " .. tostring(#inventory_list) .. " позиций.")
            web_send("inventory_update", { inventory = inventory_list })
            web_send("status", { active = false, text = status_text or "" })
            lua_thread.create(function()
                wait(80)
                sampSendDialogResponse(dialogId, 0, 0, "")
            end)
        end
        return false
    end
end
function sampev.onSendPacket(id, bs)
    if id == 220 then
        local cur_pos = raknetBitStreamGetReadOffset(bs)
        raknetBitStreamSetReadOffset(bs, 8)
        local subid = raknetBitStreamReadInt8(bs)
        if subid == 63 then
            local iface = raknetBitStreamReadInt8(bs)
            if iface == 255 then ao_session_open = false end
        end
        raknetBitStreamSetReadOffset(bs, cur_pos)
    end
end

function sampev.onReceivePacket(id, bs)
    if id == 220 then
        local cur_pos = raknetBitStreamGetReadOffset(bs)
        raknetBitStreamSetReadOffset(bs, 8)
        local subid = raknetBitStreamReadInt8(bs)
        if subid == 63 or subid == 84 then
            local iface = raknetBitStreamReadInt8(bs)
            local _id = raknetBitStreamReadInt32(bs)
            local _sub = raknetBitStreamReadInt32(bs)
            local len = raknetBitStreamReadInt16(bs)
            if iface == 52 then
                if _sub == 1 then
                    _G._ao_inv_ready = true
                elseif _sub == 2 and len > 0 and len < 65536 then
                    local json_s = raknetBitStreamReadString(bs, len)
                    local pkt_type_52 = tonumber(json_s:match('"type"%s*:%s*(%d+)')) or 0
                    if pkt_type_52 == 1 then
                        local slots_list = {}
                        for item_obj in json_s:gmatch('{"[^}]+}') do
                            local slot = tonumber(item_obj:match('"slot"%s*:%s*(%d+)'))
                            local item = tonumber(item_obj:match('"item"%s*:%s*(%d+)'))
                            if slot and item then table.insert(slots_list, { slot = slot, item = item }) end
                        end
                        if #slots_list > 0 then
                            table.sort(slots_list, function(a, b) return a.slot < b.slot end)
                            for _, _e in ipairs(slots_list) do
                                ao_item_to_slot[_e.item] = _e.slot
                                ao_slot_to_item[_e.slot] = _e.item
                            end
                        end
                    end
                elseif _sub == 3 and len > 0 and len < 65536 then
                    local json_s = raknetBitStreamReadString(bs, len)
                    local ao_sl = tonumber(json_s:match('"slot"%s*:%s*(%d+)'))
                    _G._ao_ctx_slot = ao_sl or true
                elseif _sub == 5 then
                    ao_session_open = false
                end
            end
        elseif subid == 17 then
            local len = raknetBitStreamReadInt32(bs)
            if len > 0 and len < 131072 then
                local raw_str = raknetBitStreamReadString(bs, len)
                if raw_str:find("event.inventory.playerInventory", 1, true) then
                    for _, body in raw_str:gmatch('"action"%s*:%s*(%d+)%s*,%s*"data"%s*:%s*(%b{})') do
                        local tp = tonumber(body:match('"type"%s*:%s*(%d+)'))
                        if tp == 1 then
                            local arr = body:match('"items"%s*:%s*(%b[])') or ""
                            for obj in arr:gmatch("%b{}") do
                                local sl = tonumber(obj:match('"slot"%s*:%s*(%d+)'))
                                local it = tonumber(obj:match('"item"%s*:%s*(%d+)'))
                                if sl and it then
                                    ao_item_to_slot[it] = sl
                                    ao_slot_to_item[sl] = it
                                end
                            end
                        end
                    end
                end
            end
        end
        raknetBitStreamSetReadOffset(bs, cur_pos)
    end
end
local win_open = imgui.new.bool(false)
local ui_count = imgui.new.int(1)
local ui_search = imgui.new.char[128]("")

local function sync_ui() ui_count[0] = cfg.open_count end
local function apply_ui() cfg.open_count = math.max(0, ui_count[0]); save_cfg() end

local function calc_btn_width(label, min_w, pad_x)
    local sz = imgui.CalcTextSize(label)
    local w = (sz and sz.x or 0) + (pad_x or 28)
    if min_w and w < min_w then w = min_w end
    return w
end

local function get_filtered_items()
    local q_raw = ffi.string(ui_search)
    local qk = fh_search_key(to_cp1251(q_raw)):match("^%s*(.-)%s*$") or ""
    if qk == "" then return inventory_list end
    local words = {}
    for w in qk:gmatch("%S+") do words[#words + 1] = w end
    local hits = {}
    for _, it in ipairs(inventory_list) do
        local nm = it.name or ""
        local k = fh_search_key(to_cp1251(nm))
        local ok = true
        for _, w in ipairs(words) do
            if not k:find(w, 1, true) then ok = false; break end
        end
        if ok then
            local r = 3
            if k == qk then r = 0
            elseif k:sub(1, #qk) == qk then r = 1
            elseif words[1] and k:find(" " .. words[1], 1, true) then r = 2 end
            hits[#hits + 1] = { item = it, r = r, n = #nm }
        end
    end
    table.sort(hits, function(a, b)
        if a.r ~= b.r then return a.r < b.r end
        if a.n ~= b.n then return a.n < b.n end
        return tostring(a.item.name) < tostring(b.item.name)
    end)
    local out = {}
    for i = 1, #hits do out[i] = hits[i].item end
    return out
end

imgui.OnInitialize(function()
    imgui.GetIO().IniFilename = nil
    local st = imgui.GetStyle()
    st.WindowRounding = 12.0
    st.FrameRounding = 8.0
    st.ChildRounding = 10.0
    st.GrabRounding = 8.0
    st.WindowPadding = imgui.ImVec2(14, 12)
    st.ItemSpacing = imgui.ImVec2(10, 8)
    st.FramePadding = imgui.ImVec2(12, 8)
    local clr = st.Colors
    clr[imgui.Col.WindowBg] = imgui.ImVec4(0.08, 0.10, 0.14, 0.96)
    clr[imgui.Col.ChildBg] = imgui.ImVec4(0.11, 0.14, 0.19, 0.90)
    clr[imgui.Col.TitleBg] = imgui.ImVec4(0.10, 0.14, 0.20, 1.00)
    clr[imgui.Col.TitleBgActive] = imgui.ImVec4(0.13, 0.22, 0.34, 1.00)
    clr[imgui.Col.Button] = imgui.ImVec4(0.16, 0.34, 0.54, 1.00)
    clr[imgui.Col.ButtonHovered] = imgui.ImVec4(0.22, 0.45, 0.70, 1.00)
    clr[imgui.Col.ButtonActive] = imgui.ImVec4(0.12, 0.27, 0.44, 1.00)
    clr[imgui.Col.FrameBg] = imgui.ImVec4(0.14, 0.18, 0.24, 0.95)
    clr[imgui.Col.FrameBgHovered] = imgui.ImVec4(0.18, 0.24, 0.32, 1.00)
    clr[imgui.Col.Header] = imgui.ImVec4(0.17, 0.36, 0.56, 0.85)
    clr[imgui.Col.HeaderHovered] = imgui.ImVec4(0.23, 0.47, 0.72, 0.95)
    clr[imgui.Col.HeaderActive] = imgui.ImVec4(0.14, 0.30, 0.48, 1.00)
    clr[imgui.Col.Separator] = imgui.ImVec4(0.24, 0.32, 0.44, 0.65)
end)
imgui.OnFrame(
function() return win_open[0] end,
function()
    imgui.SetNextWindowSize(imgui.ImVec2(760, 680), imgui.Cond.FirstUseEver)
    if imgui.Begin(u8(SCRIPT_TITLE .. " — авто-открытие ларцов (/larec)"), win_open) then
        imgui.TextDisabled(u8(SCRIPT_TITLE .. " | TG: " .. SCRIPT_TG))
        imgui.TextColored(
            imgui.ImVec4(0.68, 0.90, 1.0, 1.0),
            u8(string.format("%s | Всего открыто: %d", status_text, loot_log.total_opened))
        )
        imgui.Separator()
        local tab1 = u8"1. Инвентарь"
        local tab2 = u8"2. Очередь"
        local tab3 = u8"3. Инфо"
        if imgui.Button(tab1) then ui_tab = 0 end
        imgui.SameLine()
        if imgui.Button(tab2) then ui_tab = 1 end
        imgui.SameLine()
        if imgui.Button(tab3) then ui_tab = 2 end
        imgui.Separator()
        imgui.Spacing()
        if ui_tab == 0 then
            local scan_lbl = u8"Сканировать инвентарь"
            local scan_w = calc_btn_width(scan_lbl, 220, 32)
            if imgui.Button(scan_lbl, imgui.ImVec2(scan_w, 38)) then start_inventory_scan() end
            imgui.SameLine()
            imgui.PushItemWidth(250)
            imgui.InputText(u8"Поиск", ui_search, 128)
            imgui.PopItemWidth()
            if imgui.BeginChild(u8"inv_items_box", imgui.ImVec2(0, 410), true) then
                if #inventory_list == 0 then
                    imgui.TextDisabled(u8"Список пуст. Нажми «Сканировать инвентарь».")
                else
                    local filtered = get_filtered_items()
                    for _, it in ipairs(filtered) do
                        local first_slot = (it.stacks and it.stacks[1]) and it.stacks[1].slot or -1
                        local label = string.format("%s — %d шт. (слот %d)", it.name, it.count, first_slot)
                        if imgui.Selectable(u8(label), false, 0, imgui.ImVec2(0, 50)) then
                            local found = false
                            for _, q in ipairs(queue_list) do
                                if q.name == it.name then
                                    q.count = q.count + it.count
                                    q.item_id = it.item_id or q.item_id
                                    found = true
                                    break
                                end
                            end
                            if not found then
                                table.insert(queue_list, { name = it.name, count = it.count, item_id = it.item_id or 0 })
                            end
                            ui_tab = 1
                        end
                    end
                end
            end
            imgui.EndChild()
        elseif ui_tab == 1 then
            imgui.Text(u8"Очередь на открытие:")
            if imgui.BeginChild(u8"queue_box", imgui.ImVec2(0, 360), true) then
                if #queue_list == 0 then
                    imgui.TextDisabled(u8"Очередь пуста. Нажми на ларец во вкладке «Инвентарь», чтобы добавить его.")
                else
                    local to_remove = {}
                    for i = 1, #queue_list do
                        local q = queue_list[i]
                        imgui.PushID(i)
                        imgui.AlignTextToFramePadding()
                        imgui.Text(u8(q.name))
                        local del_lbl = u8"Удалить##" .. i
                        local del_w = calc_btn_width(del_lbl, 90, 20)
                        local avail_w = imgui.GetContentRegionAvail().x
                        local input_w = 250
                        local block_w = input_w + del_w + 25
                        imgui.SameLine(avail_w - block_w + 10)
                        imgui.PushItemWidth(input_w)
                        local cnt_buf = imgui.new.int(q.count)
                        if imgui.InputInt(u8"##cnt" .. i, cnt_buf) then
                            q.count = math.max(1, cnt_buf[0])
                        end
                        imgui.PopItemWidth()
                        imgui.SameLine()
                        if imgui.Button(del_lbl, imgui.ImVec2(del_w, 0)) then
                            table.insert(to_remove, i)
                        end
                        imgui.PopID()
                        imgui.Spacing()
                    end
                    for _, idx in ipairs(to_remove) do
                        table.remove(queue_list, idx)
                    end
                end
            end
            imgui.EndChild()
            imgui.Checkbox(u8"Охотник за авто (пропуск остатка ларца при сертификате)", ui_hunter_mode)
            imgui.Spacing()
            if not running then
                local start_lbl = u8"Старт очереди"
                local start_w = calc_btn_width(start_lbl, 200, 36)
                if imgui.Button(start_lbl, imgui.ImVec2(start_w, 40)) then
                    start_opening_loop()
                end
            else
                local stop_lbl = u8"Стоп"
                local stop_w = calc_btn_width(stop_lbl, 200, 36)
                if imgui.Button(stop_lbl, imgui.ImVec2(stop_w, 40)) then
                    stop_opening("Остановлено пользователем")
                    msg_chat("Остановлено.")
                end
            end
        elseif ui_tab == 2 then
            imgui.Text(u8"Статистика по ларцам:")
            local format_num = function(n)
                return tostring(math.floor(n or 0)):reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^%s+", "")
            end
            local boxes = {}
            for box_name in pairs(loot_log.box_stats) do
                table.insert(boxes, box_name)
            end
            table.sort(boxes)
            if #boxes == 0 then
                imgui.TextDisabled(u8"Нет данных. Открой хотя бы один ларец.")
            else
                if imgui.BeginChild(u8"info_left", imgui.ImVec2(260, 420), true) then
                    for _, b_name in ipairs(boxes) do
                        if imgui.Selectable(u8(b_name), (selected_info_box == b_name), 0, imgui.ImVec2(0, 30)) then
                            selected_info_box = b_name
                        end
                    end
                end
                imgui.EndChild()
                imgui.SameLine()
                if imgui.BeginChild(u8"info_right", imgui.ImVec2(0, 420), true) then
                    if not selected_info_box then
                        imgui.TextDisabled(u8"Выбери ларец слева.")
                    else
                        local stat = loot_log.box_stats[selected_info_box]
                        if stat then
                            imgui.TextColored(imgui.ImVec4(0.5, 0.9, 0.5, 1.0),
                                u8(string.format("Открыто раз: %d", stat.opened or 0)))
                            imgui.Separator()
                            local arr = {}
                            for k, v in pairs(stat.items or {}) do
                                table.insert(arr, { name = k, cnt = v })
                            end
                            table.sort(arr, function(a, b)
                                local sys_a = (a.name == "Деньги ($)" or a.name:find("Талон", 1, true))
                                local sys_b = (b.name == "Деньги ($)" or b.name:find("Талон", 1, true))
                                if sys_a and not sys_b then return true end
                                if not sys_a and sys_b then return false end
                                return a.cnt > b.cnt
                            end)
                            if #arr == 0 then
                                imgui.TextDisabled(u8"Лут ещё не зафиксирован.")
                            else
                                for _, row in ipairs(arr) do
                                    if row.name == "Деньги ($)" then
                                        imgui.TextColored(imgui.ImVec4(0.4, 1.0, 0.4, 1.0), u8(string.format("• Деньги — $%s", format_num(row.cnt))))
                                    elseif row.name == "Талон для охранника: +1 EXP" then
                                        imgui.Text(u8(string.format("• %s — %d шт.", row.name, row.cnt)))
                                    elseif row.name == "Талон: +1 EXP (Передаваемые)" then
                                        imgui.Text(u8(string.format("• %s — %d шт.", row.name, row.cnt)))
                                    else
                                        imgui.Text(u8(string.format("• %s — %d шт.", row.name, row.cnt)))
                                    end
                                end
                            end
                        end
                    end
                end
                imgui.EndChild()
            end
        end
    end
    imgui.End()
end)
-- ===== WEBVIEW ФУНКЦИИ =====
web_send = function(kind, data)
    if not (webviews and web_state.created and web_state.loaded) then return end
    local payload = { kind = kind, data = data }
    local ok_j, j = pcall(encodeJson, payload)
    if not ok_j then return end
    local b64chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local function to_base64(str)
        return ((str:gsub('.', function(x)
            local r, b = "", x:byte()
            for i = 8, 1, -1 do r = r .. (b % 2^i - b % 2^(i-1) > 0 and "1" or "0") end
            return r
        end) .. "0000"):gsub("%d%d%d?%d?%d?%d?", function(x)
            if #x < 6 then return "" end
            local c = 0
            for i = 1, 6 do c = c + (x:sub(i, i) == "1" and 2^(6-i) or 0) end
            return b64chars:sub(c+1, c+1)
        end) .. ({"", "==", "="})[#str % 3 + 1])
    end
    local b64 = to_base64(j)
    pcall(webviews.executeJS, WEB_BROWSER_ID,
        "window.mhReceive && window.mhReceive('" .. b64 .. "')")
end



-- ===== АВТОРИЗАЦИЯ (Neon Postgres через Render) =====
local function http_post_json(url, payload_path, out_path)
    local ok = os.execute(string.format(
        'curl -s -X POST -H "Content-Type: application/json" --data @"%s" -o "%s" "%s"',
        payload_path, out_path, url))
    if not ok then return nil end
    local f = io.open(out_path, "r")
    if not f then return nil end
    local content = f:read("*a")
    f:close()
    return content
end

local function auth_apply(obj)
    auth_token = obj.token
    auth_id = obj.id
    auth_role = obj.role or "player"
    auth_display = obj.display or obj.name or ""
    web_send("auth", {
        token = auth_token, id = auth_id,
        role = auth_role, display = auth_display,
    })
end

function auth_player()
    local nick, server_num = "", 0
    pcall(function()
        local _, myid = sampGetPlayerIdByCharHandle(PLAYER_HANDLE)
        nick = sampGetPlayerNickname(myid) or ""
    end)
    pcall(function()
        local sname = sampGetCurrentServerName() or ""
        server_num = tonumber(sname:match("(%d+)%s*$") or sname:match("(%d+)")) or 0
    end)
    nick = to_utf8(nick)
    if nick == "" then return end
    local payload = json_encode({ nick = nick, server = server_num, uid = arz_uid or "pending" })
    local pf = io.open(BASE_DIR .. "auth_payload.json", "w")
    if not pf then return end
    pf:write(payload); pf:close()
    local resp = http_post_json(AUTH_PLAYER_URL,
        BASE_DIR .. "auth_payload.json", BASE_DIR .. "auth_resp.json")
    local ok, obj = pcall(decodeJson, resp or "")
    if ok and type(obj) == "table" and obj.ok then
        auth_apply(obj)
        msg_chat("Вход выполнен: " .. tostring(auth_display))
    else
        msg_chat("Авторизация игрока не удалась")
    end
end

local function auth_dev(user, pass)
    local payload = json_encode({ user = user, pass = pass })
    local pf = io.open(BASE_DIR .. "auth_payload.json", "w")
    if not pf then
        web_send("auth_result", { ok = false, error = "Не удалось записать запрос" })
        return
    end
    pf:write(payload); pf:close()
    local resp = http_post_json(AUTH_DEV_URL,
        BASE_DIR .. "auth_payload.json", BASE_DIR .. "auth_resp.json")
    local ok, obj = pcall(decodeJson, resp or "")
    if ok and type(obj) == "table" and obj.ok then
        auth_apply(obj)
        web_send("auth_result", { ok = true, role = obj.role, id = obj.id, token = obj.token, name = obj.name })
        msg_chat("Вход разработчика: " .. tostring(obj.name or user))
    else
        local err = (ok and type(obj) == "table" and obj.error) or "Ошибка сервера"
        web_send("auth_result", { ok = false, error = err })
    end
end

local function send_full_init()
    web_send("init", {
        inventory = inventory_list,
        queue = queue_list,
        stats = {
            total_opened = loot_log.total_opened,
            total_money = loot_log.total_money,
            total_exp = loot_log.total_exp,
            total_guard_exp = loot_log.total_guard_exp,
            box_stats = loot_log.box_stats,
            items_total = loot_log.items_total,
        },
        running = running,
        status = status_text,
        auth = { token = auth_token, id = auth_id, role = auth_role, display = auth_display },
    })
    web_send("hunter_mode", { on = ui_hunter_mode[0] })
end


local function web_create()
    if not webviews then return false end
    if web_state.created then return true end
    local url = WEB_HTML_PATH
    if not url:match("^https?://") then
        url = "file:///" .. url:gsub("\\", "/")
    end
    local ok = pcall(webviews.createBrowser, WEB_BROWSER_ID, url)
    if ok then
        web_state.created = true
        web_state.loaded = false
        last_wv_event = os.time()
    end
    return ok
end

local function web_show()
    if not web_state.created then return end
    local sw, sh = getScreenResolution()
    local w, h = math.floor(sw * 0.92), math.floor(sh * 0.85)
    local x, y = math.floor((sw - w) / 2), math.floor((sh - h) / 2)
    pcall(webviews.setPos, WEB_BROWSER_ID, x, y)
    pcall(webviews.setSize, WEB_BROWSER_ID, w, h)
    pcall(webviews.setClickable, WEB_BROWSER_ID, true)
    pcall(webviews.setVisible, WEB_BROWSER_ID, true)
end

local function web_hide()
    if not web_state.created then return end
    pcall(webviews.setClickable, WEB_BROWSER_ID, false)
    pcall(webviews.setVisible, WEB_BROWSER_ID, false)
    pcall(webviews.deleteBrowser, WEB_BROWSER_ID)
    web_state.created = false
    web_state.loaded = false
end

-- Обработчик событий WebView
if webviews then
    local prev_onAction = webviews.onAction
    webviews.onAction = function(data)
        if not data then return end
        if tonumber(data.browserid) == WEB_BROWSER_ID then
            last_wv_event = os.time()
            if data.type == "WV_ANSWER" or data.type == "WV_LOG" then
                web_state.loaded = true -- страница жива: раз что-то шлёт, флаг больше не гейт
            end
            if data.type == "WV_LOADED" then
                web_state.loaded = true
                send_full_init()
            elseif data.type == "WV_DIE" then
                web_state.created = false
                web_state.loaded = false
            elseif data.type == "WV_ANSWER" or data.type == "WV_LOG" then
                local raw = tostring(data.msg or "")
                local prefix = "MH_BRIDGE:"
                local idx = raw:find(prefix, 1, true)
                if idx then
                    local json_part = raw:sub(idx + #prefix)
                    local ok, obj = pcall(decodeJson, json_part)
                    if not (ok and type(obj) == "table" and obj.kind) then
                        if WEB_DEBUG then msg_chat("DBG: битая команда: " .. tostring(json_part):sub(1, 80)) end
                    else
                        local kind = obj.kind
                        local d = obj.data or {}
                        if kind == "ready" then
                            send_full_init()
                        elseif kind == "scan_inventory" then
                            start_inventory_scan()
                        elseif kind == "start_queue" then
                            start_opening_loop()
                        elseif kind == "stop_queue" then
                            stop_opening("Остановлено")
                            msg_chat("Остановлено.")
                        elseif kind == "add_to_queue" then
                            local n = tonumber(d.index) or tonumber(d.i) or 0
                            local it = inventory_list[n]
                            local name = (it and it.name) or d.name
                            local count = tonumber(d.count) or 1
                            if name and name ~= "" then
                                local found = false
                                for _, q in ipairs(queue_list) do
                                    if q.name == name then
                                        q.count = q.count + count
                                        q.item_id = (it and it.item_id) or q.item_id
                                        found = true
                                        break
                                    end
                                end
                                if not found then
                                    table.insert(queue_list, {
                                        name = name,
                                        count = count,
                                        item_id = (it and it.item_id) or 0,
                                        slot = (it and it.stacks and it.stacks[1]) and it.stacks[1].slot or -1,
                                    })
                                end
                                msg_chat("В очередь: " .. name .. " — " .. count .. " шт.")
                                pcall(save_cfg)
                                web_send("queue_update", { queue = queue_list })
                            end
                        elseif kind == "remove_from_queue" then
                            local i = tonumber(d.index) or tonumber(d.i)
                            if queue_list[i] then
                                table.remove(queue_list, i)
                                web_send("queue_update", { queue = queue_list })
                            end
                        elseif kind == "update_queue_count" then
                            local i = tonumber(d.index) or tonumber(d.i)
                            local count = d.count or 1
                            if queue_list[i] then
                                queue_list[i].count = math.max(1, count)
                                web_send("queue_update", { queue = queue_list })
                            end
                        elseif kind == "toggle_hunter" then
                            ui_hunter_mode[0] = d.on and true or false
                        elseif kind == "clear_queue" then
                            queue_list = {}
                            pcall(save_cfg)
                            web_send("queue_update", { queue = queue_list })
                        elseif kind == "add_all" then
                            local added = 0
                            for _, it in ipairs(inventory_list) do
                                if it.count and it.count > 0 then
                                    table.insert(queue_list, {
                                        name = it.name,
                                        count = it.count,
                                        item_id = it.item_id or 0,
                                        slot = (it.stacks and it.stacks[1]) and it.stacks[1].slot or -1,
                                    })
                                    added = added + 1
                                end
                            end
                            msg_chat("В очередь добавлено ларцов: " .. added)
                            pcall(save_cfg)
                            web_send("queue_update", { queue = queue_list })
                        elseif kind == "request_inventory" then
                            web_send("inventory_update", { inventory = inventory_list })
                        elseif kind == "auth_dev" then
                            lua_thread.create(function()
                                auth_dev(tostring(d.user or ""), tostring(d.pass or ""))
                            end)
                        elseif kind == "close" then
                            web_hide()
                        elseif kind == "reset_stats" then
                            loot_log = {
                                opens_by_day = {},
                                drops_by_day = {},
                                items_total = {},
                                box_stats = {},
                                total_money = 0,
                                total_exp = 0,
                                total_guard_exp = 0,
                                total_opened = 0,
                            }
                            save_loot_log()
                            push_loot_to_server()
                            web_send("stats_update", {
                                total_opened = 0, total_money = 0,
                                total_exp = 0, total_guard_exp = 0,
                                box_stats = {},
                                items_total = {},
                            })
                            msg_chat("Статистика сброшена.")
                        end
                    end
                end
            end
            return
        end
        if prev_onAction then return prev_onAction(data) end
    end
end

local function register_cmd()
    if type(sampRegisterChatCommand) == "function" then
        sampRegisterChatCommand("larec", function(arg)
            arg = to_utf8(arg or ""):gsub("^%s+", ""):gsub("%s+$", "")
            if arg == "" or arg == "web" or arg == "menu" then
                if webviews then
                    if web_state.created then
                        web_hide()
                    else
                        if web_create() then
                            web_show()
                        else
                            msg_chat("WebView недоступен, открываю ImGui меню")
                            sync_ui()
                            win_open[0] = not win_open[0]
                        end
                    end
                else
                    msg_chat("Библиотека webviews не найдена, открываю ImGui меню")
                    sync_ui()
                    win_open[0] = not win_open[0]
                end
            elseif arg == "scan" then
                start_inventory_scan()
            elseif arg == "start" or arg == "on" then
                start_opening_loop()
            elseif arg == "stop" or arg == "off" then
                stop_opening("Остановлено")
                msg_chat("Остановлено.")
            elseif arg == "close" then
                web_hide()
            elseif arg == "auth" then
                lua_thread.create(auth_player)
            else
                if webviews and not web_state.created then
                    if web_create() then web_show() end
                else
                    sync_ui()
                    win_open[0] = true
                end
            end
        end)
    end
end

function main()
    while not isSampAvailable() do wait(200) end
    load_cfg()
    load_loot_log()
    sync_ui()
    register_cmd()
    lua_thread.create(function()
        wait(5000)
        auth_player() -- сначала вход по нику (uid pending), аккаунт появится сразу
        -- затем добываем UID: просим /stats, пока не получим ответ
        while not arz_uid do
            wait(15000)
            if not arz_uid_requesting and sampIsLocalPlayerSpawned() then
                arz_uid_requesting = true
                pcall(sampSendChat, "/stats")
                lua_thread.create(function()
                    wait(5000)
                    arz_uid_requesting = false
                end)
            end
        end
    end)
    if type(sampRegisterChatCommand) == "function" then
        sampRegisterChatCommand("larecdebug", function()
            WEB_DEBUG = not WEB_DEBUG
            msg_chat("DipperLarec отладка: " .. (WEB_DEBUG and "ВКЛ" or "ВЫКЛ"))
        end)
    end
    msg_chat("Скрипт готов (" .. SCRIPT_TG .. "). Команда: /larec")
    if webviews then
        msg_chat("HTML меню доступно. /larec — открыть меню")
    else
        msg_chat("WebView не найден, используется стандартное ImGui меню")
    end
    while true do
        wait(2000)
        web_send("ping", { t = os.time() })
        if os.time() - (mp_nick_t or 0) > 8 then
            mp_nick_t = os.time()
            local ok_n, nnick = pcall(function()
                local _, myid = sampGetPlayerIdByCharHandle(PLAYER_HANDLE)
                return sampGetPlayerNickname(myid)
            end)
            if ok_n and type(nnick) == "string" and #nnick > 0 then
                web_send("mp_nick", { n = u8(nnick) })
            end
        end
        -- watchdog: если поток событий перехватил другой webviews-скрипт (market helper),
        -- периодически перезанимаем его своим CONNECT (restartCallback делает resetPort + CONNECT)
        if web_state.created and webviews and webviews.restartCallback
            and (os.time() - last_wv_event) > 15 then
            last_wv_event = os.time()
            pcall(webviews.restartCallback)
        end
    end
end
    