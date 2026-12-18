script_name("DipperLarec")
script_author("Dipper")
script_version("1.5")

require "lib.moonloader"
local ev = require("lib.samp.events")
local encoding = require("encoding")
encoding.default = "CP1251"
local u8 = encoding.UTF8
local ok_req, requests = pcall(require, "requests")
local socket = require("socket")

local MOJ_SERVER_URL = "https://dipper-server.onrender.com"
local CFG_DIR = getWorkingDirectory() .. "\\config\\DipperLarec"
local WEB_HTML_PATH = CFG_DIR .. "\\web\\index.html"

local arz_uid = nil
local my_nick = nil
local server_id = "0"
local token = nil
local acc_id = nil
local acc_role = nil
local auth_done = false
local spawned_once = false

local bridge_events = {}
local pending_cmds = {}

-- ---------- helpers ----------

local function cfg_ensure()
    createDirectory(CFG_DIR)
    createDirectory(CFG_DIR .. "\\web")
end

local function msg_chat(s)
    sampAddChatMessage("{6C9BF5}[Larec] {FFFFFF}" .. tostring(s), -1)
end

local function to_b64(data)
    local chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local out = {}
    for i = 1, #data, 3 do
        local a, b, c = data:byte(i), data:byte(i + 1), data:byte(i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local w1 = math.floor(n / 262144) % 64
        local w2 = math.floor(n / 4096) % 64
        local w3 = math.floor(n / 64) % 64
        local w4 = n % 64
        out[#out + 1] = chars:sub(w1 + 1, w1 + 1) .. chars:sub(w2 + 1, w2 + 1)
        if b then out[#out] = out[#out] .. chars:sub(w3 + 1, w3 + 1) else out[#out] = out[#out] .. "=" end
        if c then out[#out] = out[#out] .. chars:sub(w4 + 1, w4 + 1) else out[#out] = out[#out] .. "=" end
    end
    return table.concat(out)
end

local function save_file(name, text)
    local f = io.open(CFG_DIR .. "\\" .. name, "w")
    if f then f:write(tostring(text)) f:close() end
end

local function push_event(kind, data)
    local payload = encodeJson(data or {})
    table.insert(bridge_events, { t = kind, d = to_b64(payload or "{}") })
    while #bridge_events > 100 do table.remove(bridge_events, 1) end
end

-- ---------- сервер јризоны: номер из названи€ (обычный или мобильный) ----------

local function parse_server_id(sname)
    sname = tostring(sname or "")
    local n = sname:match("#%s*(%d+)") or sname:match("(%d+)")
    if n then return n end
    local roman_map = { I = 1, II = 2, III = 3, IV = 4, V = 5, VI = 6, VII = 7, VIII = 8, IX = 9, X = 10 }
    local r = sname:match("[Mm]obile%s*([IVXivx]+)")
        or sname:match("^%s*M([1-9])%s*$")
    if r then
        local num = tonumber(r) or roman_map[r:upper()] or 0
        return "m" .. tostring(num)
    end
    return "0"
end

-- ---------- UID из /stats: "»м€: Nick_Name [є173070]" ----------

local function try_parse_uid(text)
    if arz_uid or type(text) ~= "string" then return end
    for line in text:gmatch("[^\r\n]+") do
        if line:find("\xc8\xec\xff", 1, true)
        or line:find("\xd0\x98\xd0\xbc\xd1\x8f", 1, true) then
            local uid = line:match("%[%D-(%d+)%]")
            if uid and tonumber(uid) and tonumber(uid) > 0 then
                arz_uid = uid
                msg_chat("UID аккаунта получен: " .. uid .. " Ч прив€зываю аккаунт")
                lua_thread.create(function()
                    wait(300)
                    auth_player()
                end)
                return
            end
        end
    end
    local u = text:match("[Uu][Ii][Dd]:%s*(%d+)")
    if u and tonumber(u) and tonumber(u) > 0 then
        arz_uid = u
        msg_chat("UID аккаунта получен: " .. u .. " Ч прив€зываю аккаунт")
        lua_thread.create(function()
            wait(300)
            auth_player()
        end)
    end
end

-- ---------- HTTP ----------

local function http_post_json(path, body)
    if not requests then return false, "нет библиотеки requests (moonloader/lib/requests.lua)" end
    local ok, res = pcall(function()
        return requests.post(MOJ_SERVER_URL .. path,
            { ["Content-Type"] = "application/json" }, body)
    end)
    if not ok or not res then
        ok, res = pcall(function()
            return requests.post(MOJ_SERVER_URL .. path,
                { headers = { ["Content-Type"] = "application/json" }, body = body })
        end)
    end
    if not ok or not res then
        return false, "сервер недоступен"
    end
    return true, tostring(res.text or ""), res.status_code
end

local function get_my_nick()
    local ok, id = pcall(function()
        return select(2, sampGetPlayerIdByCharHandle(PLAYER_PED))
    end)
    if ok and id then
        local ok2, name = pcall(sampGetPlayerNickname, id)
        if ok2 and name and name ~= "" then return name end
    end
    return nil
end

-- ---------- авторизаци€ игрока (сервер + UID) ----------

function auth_player()
    local nick = get_my_nick()
    if not nick or nick == "" then return end
    my_nick = nick
    local sname = ""
    pcall(function()
        sname = sampGetCurrentServerName() or ""
    end)
    server_id = parse_server_id(sname)

    local payload = encodeJson({
        nick = u8:encode(nick),
        server = server_id,
        uid = arz_uid or "pending"
    })
    save_file("auth_payload.json", payload)

    lua_thread.create(function()
        local ok, txt, status = http_post_json("/api/auth/player", payload)
        save_file("auth_resp.json", txt or "")
        if not ok then
            msg_chat("ќшибка входа: " .. tostring(txt))
            return
        end
        local data = decodeJson(txt) or {}
        if data.ok then
            token = data.token
            acc_id = data.id
            acc_role = data.role
            auth_done = true
            msg_chat("¬ход выполнен: " .. nick .. " [" .. server_id .. "] (id " .. tostring(acc_id) .. ")")
            send_full_init()
            push_event("auth", {
                token = token, id = acc_id, role = acc_role,
                name = nick, server = server_id, uid = arz_uid
            })
        else
            msg_chat("ќшибка входа: " .. tostring(data.error or "неизвестно"))
        end
    end)
end

function send_full_init()
    push_event("full_init", {
        token = token, id = acc_id, role = acc_role,
        name = my_nick, server = server_id, uid = arz_uid
    })
end

-- ---------- вход разработчика ----------

function auth_dev(nick, pass)
    lua_thread.create(function()
        if nick == "" or pass == "" then
            msg_chat("‘ормат: /larec dev ник пароль")
            return
        end
        local payload = encodeJson({
            nick = u8:encode(nick),
            username = u8:encode(nick),
            password = u8:encode(pass)
        })
        save_file("dev_payload.json", payload)
        local ok, txt = http_post_json("/api/auth/dev", payload)
        save_file("dev_resp.json", txt or "")
        if not ok then
            msg_chat("ќшибка dev-входа: " .. tostring(txt))
            return
        end
        local data = decodeJson(txt) or {}
        if data.ok then
            token = data.token
            acc_role = data.role
            msg_chat("¬ход разработчика выполнен: " .. u8:decode(tostring(data.name or nick)))
            push_event("auth", { token = data.token, role = data.role, name = data.name or nick, dev = true })
        else
            msg_chat("ќшибка dev-входа: " .. tostring(data.error or "неверный логин или пароль"))
        end
    end)
end

-- ---------- команды ----------

local function open_web()
    if doesFileExist(WEB_HTML_PATH) then
        os.execute('start "" "' .. WEB_HTML_PATH .. '"')
        msg_chat("ќткрываю меню...")
    else
        os.execute('start "" "' .. MOJ_SERVER_URL .. '"')
        msg_chat("index.html не найден в " .. WEB_HTML_PATH .. " Ч открыл сайт сервера")
    end
end

local function cmd_larec(arg)
    local a, b, c = tostring(arg or ""):match("^(%S*)%s*(%S*)%s*(.*)$")
    if a == "auth" then
        auth_player()
    elseif a == "dev" and b ~= "" and c ~= "" then
        auth_dev(b, c)
    else
        open_web()
    end
end

-- ---------- локальный мост дл€ HTML ----------

local BRIDGE_PORT = 8333

local function bridge_respond(client, status, ctype, body)
    local resp = "HTTP/1.1 " .. status .. "\r\n"
        .. "Content-Type: " .. ctype .. "\r\n"
        .. "Access-Control-Allow-Origin: *\r\n"
        .. "Content-Length: " .. #body .. "\r\n"
        .. "Connection: close\r\n\r\n" .. body
    pcall(function() client:send(resp) end)
    pcall(function() client:close() end)
end

local function handle_cmd(data)
    if data.cmd == "auth_dev" then
        auth_dev(tostring(data.nick or data.username or ""), tostring(data.password or ""))
    elseif data.cmd == "ping" then
        push_event("pong", { time = os.time() })
    end
end

local function start_bridge()
    lua_thread.create(function()
        local srv = socket.tcp()
        pcall(function()
            srv:setoption("reuseaddr", true)
            srv:bind("127.0.0.1", BRIDGE_PORT)
            srv:listen(5)
            srv:settimeout(0)
        end)
        while true do
            local client = srv:accept()
            if client then
                client:settimeout(1)
                local line = client:receive("*l")
                if line then
                    local method, path = line:match("^(%S+)%s+(%S+)")
                    local content_len = 0
                    while true do
                        local h = client:receive("*l")
                        if not h or h == "" then break end
                        local l = h:lower():match("content%-length:%s*(%d+)")
                        if l then content_len = tonumber(l) end
                    end
                    local body = ""
                    if method == "POST" and content_len > 0 then
                        body = client:receive(content_len) or ""
                    end
                    if path == "/events" then
                        local payload = encodeJson({ events = bridge_events }) or "{}"
                        bridge_events = {}
                        bridge_respond(client, "200 OK", "application/json", payload)
                    elseif method == "POST" and path == "/cmd" then
                        bridge_respond(client, "200 OK", "application/json", '{"ok":true}')
                        local data = decodeJson(body) or {}
                        if data.cmd then table.insert(pending_cmds, data) end
                    else
                        bridge_respond(client, "200 OK", "application/json", '{"ok":true}')
                    end
                else
                    pcall(function() client:close() end)
                end
            end
            wait(50)
        end
    end)
end

-- ---------- событи€ SAMP ----------

function ev.onShowDialog(dialogId, style, title, button1, button2, text)
    try_parse_uid(text)
end

function ev.onServerMessage(color, text)
    try_parse_uid(text)
end

-- ---------- main ----------

function main()
    if not isSampfuncsLoaded() or not isSampLoaded() then return end
    while not isSampAvailable() do wait(100) end

    cfg_ensure()
    sampRegisterChatCommand("larec", cmd_larec)
    start_bridge()

    if not requests then
        msg_chat("Ќе найдена библиотека requests Ч положи requests.lua в moonloader/lib/")
    end

    while true do
        wait(100)

        while #pending_cmds > 0 do
            local c = table.remove(pending_cmds, 1)
            handle_cmd(c)
        end

        if sampIsLocalPlayerSpawned() then
            if not spawned_once then
                spawned_once = true
                lua_thread.create(function()
                    wait(5000)
                    auth_player()
                end)
            end
            if auth_done and not arz_uid and os.time() - (last_stats or 0) >= 15 then
                last_stats = os.time()
                pcall(function() sampProcessChatMessage("/stats") end)
            end
        else
            spawned_once = false
            auth_done = false
        end
    end
end

function onScriptTerminate(script, quit)
    if script == thisScript() then
        push_event("shutdown", { time = os.time() })
    end
end
