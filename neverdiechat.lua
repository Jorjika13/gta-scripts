require 'lib.moonloader'
local effil = require 'effil'
local bit = require 'bit'

-- !!! შეცვალე ორივე და მიეცი მხოლოდ მეგობრებს. ყველას ერთნაირი უნდა ჰქონდეს !!!
local TOPIC  = 'nd_room_PUT_RANDOM_LETTERS_HERE_7q2x'
local SECRET = 'PUT-A-LONG-PASSWORD-HERE-at-least-20-chars'

local BASE       = 'http://ntfy.sh/' .. TOPIC
local PREFIX     = '{65997b}[Neverdie] {FFFFFF}'
local NICK_COLOR = '{657399}'   -- ყველა ნიკის ფერი (RRGGBB)
local WHO_WAIT   = 2000         -- მილიწამი

------------------------------------------------------------
-- ChaCha20
------------------------------------------------------------
local band, bxor, rol, rshift, tobit = bit.band, bit.bxor, bit.rol, bit.rshift, bit.tobit

local function qr(s, a, b, c, d)
    s[a] = tobit(s[a] + s[b]); s[d] = rol(bxor(s[d], s[a]), 16)
    s[c] = tobit(s[c] + s[d]); s[b] = rol(bxor(s[b], s[c]), 12)
    s[a] = tobit(s[a] + s[b]); s[d] = rol(bxor(s[d], s[a]), 8)
    s[c] = tobit(s[c] + s[d]); s[b] = rol(bxor(s[b], s[c]), 7)
end

local function word(t, i)
    return tobit(t[i] + t[i+1] * 256 + t[i+2] * 65536 + t[i+3] * 16777216)
end

local function block(key, counter, nonce)
    local st = {0x61707865, 0x3320646e, 0x79622d32, 0x6b206574}
    for i = 0, 7 do st[5 + i] = word(key, i * 4 + 1) end
    st[13] = tobit(counter)
    for i = 0, 2 do st[14 + i] = word(nonce, i * 4 + 1) end
    local w = {}
    for i = 1, 16 do w[i] = st[i] end
    for _ = 1, 10 do
        qr(w, 1, 5, 9, 13); qr(w, 2, 6, 10, 14); qr(w, 3, 7, 11, 15); qr(w, 4, 8, 12, 16)
        qr(w, 1, 6, 11, 16); qr(w, 2, 7, 12, 13); qr(w, 3, 8, 9, 14); qr(w, 4, 5, 10, 15)
    end
    local out = {}
    for i = 1, 16 do
        local v = tobit(w[i] + st[i])
        out[#out + 1] = band(v, 255)
        out[#out + 1] = band(rshift(v, 8), 255)
        out[#out + 1] = band(rshift(v, 16), 255)
        out[#out + 1] = band(rshift(v, 24), 255)
    end
    return out
end

local function deriveKey(pass)
    local k = {}
    for i = 1, 32 do k[i] = (i * 31 + 7) % 256 end
    for i = 1, #pass do
        local idx = (i - 1) % 32 + 1
        k[idx] = (k[idx] * 5 + pass:byte(i) + i) % 256
    end
    local zero = {0,0,0,0,0,0,0,0,0,0,0,0}
    for c = 1, 3000 do
        local b = block(k, c, zero)
        for i = 1, 32 do k[i] = bxor(b[i], b[i + 32]) end
    end
    return k
end

local KEY = deriveKey(SECRET)

local function crypt(data, nonce)
    local out, ctr, pos, ks = {}, 1, 65, nil
    for i = 1, #data do
        if pos > 64 then ks = block(KEY, ctr, nonce); ctr = ctr + 1; pos = 1 end
        out[i] = string.char(bxor(data:byte(i), ks[pos]))
        pos = pos + 1
    end
    return table.concat(out)
end

local function toHex(s)
    return (s:gsub('.', function(c) return string.format('%02x', c:byte()) end))
end

local function fromHex(h)
    if #h % 2 ~= 0 or h:find('%X') then return nil end
    return (h:gsub('%x%x', function(x) return string.char(tonumber(x, 16)) end))
end

math.randomseed(os.time() + math.floor(os.clock() * 1000000))

local function encrypt(plain)
    local n = {}
    for i = 1, 12 do n[i] = math.random(0, 255) end
    return toHex(string.char(unpack(n)) .. crypt(plain, n))
end

local function decrypt(hex)
    local raw = fromHex(hex or '')
    if not raw or #raw < 13 then return nil end
    local n = {raw:byte(1, 12)}
    local plain = crypt(raw:sub(13), n)
    if plain:sub(1, 4) ~= 'ND1|' then return nil end
    return plain
end

------------------------------------------------------------
-- ქსელი
------------------------------------------------------------
-- გაგზავნა (ცალკე thread-ში, თამაშს არ ახმობს)
local function post(body)
    local th = effil.thread(function(url, body)
        local http = require 'socket.http'
        local ltn12 = require 'ltn12'
        local resp = {}
        http.TIMEOUT = 8
        http.request{
            url = url, method = 'POST',
            source = ltn12.source.string(body),
            sink = ltn12.sink.table(resp),
            headers = {['Content-Length'] = #body}
        }
        return true
    end)
    return th(BASE, body)
end

-- მიღება: მუდმივი კავშირი, ხაზები ეგზავნება არხს
local inbox = effil.channel()
local ctl = effil.table({stop = false})
local listener = effil.thread(function(url, ch, ctl, startTs)
    local http = require 'socket.http'
    local socket = require 'socket'
    local lastId = nil
    while not ctl.stop do
        local buf = ''
        local since = lastId or tostring(startTs)
        http.TIMEOUT = 20
        http.request{
            url = url .. '/json?since=' .. since,
            sink = function(chunk)
                if ctl.stop then return nil, 'stop' end
                if chunk then
                    buf = buf .. chunk
                    while true do
                        local line, rest = buf:match('^([^\n]*)\n(.*)$')
                        if not line then break end
                        buf = rest
                        local id = line:match('"id":"([^"]+)"')
                        if id and line:find('"event":"message"', 1, true) then
                            lastId = id
                            ch:push(line)
                        end
                    end
                end
                return 1
            end
        }
        if ctl.stop then break end
        socket.sleep(1)
    end
end)(BASE, inbox, ctl, os.time())

------------------------------------------------------------
-- ლოგიკა
------------------------------------------------------------
local function myNick()
    local ok, id = sampGetPlayerIdByCharHandle(PLAYER_PED)
    if not ok then return nil end
    return sampGetPlayerNickname(id)
end

local function clean(s) return (s:gsub('{%x%x%x%x%x%x}', '')) end

local function send(kind, text)
    local me = myNick()
    if not me then return end
    post(encrypt('ND1|' .. kind .. '|' .. me .. '|' .. (text or '')))
end

local function showMsg(nick, text)
    sampAddChatMessage(PREFIX .. NICK_COLOR .. nick .. '{FFFFFF}: ' .. clean(text), -1)
end

local online = {}

local function handleLine(line)
    local d = decodeJson(line)
    if type(d) ~= 'table' or not d.message then return end
    local plain = decrypt(d.message)
    if not plain then return end
    local kind, nick, text = plain:match('^ND1|(%a)|([^|]*)|(.*)$')
    if not kind or nick == '' then return end
    nick = clean(nick)
    if nick == myNick() then return end

    if kind == 'M' then
        showMsg(nick, text)
    elseif kind == 'W' then   -- ვიღაც ეკითხება ვინ არის აქ
        online[nick] = true
        send('H')
    elseif kind == 'H' then   -- "აქ ვარ"
        online[nick] = true
    elseif kind == 'B' then   -- "გავდივარ"
        online[nick] = nil
    end
end

function main()
    while not isSampAvailable() do wait(100) end
    while not myNick() do wait(500) end

    sampRegisterChatCommand('n', function(arg)
        if not arg or arg == '' then
            sampAddChatMessage(PREFIX .. 'CMD: /n (Teqsti)  |  /nwho', -1)
            return
        end
        send('M', arg)
        showMsg(myNick(), arg)
    end)

    sampRegisterChatCommand('nwho', function()
        online = {}
        send('W')
        lua_thread.create(function()
            wait(WHO_WAIT)
            local list = {}
            for nick in pairs(online) do list[#list + 1] = nick end
            table.sort(list)
            if #list == 0 then
                sampAddChatMessage(PREFIX .. 'Aravin Araris Online (Shen Garda)', -1)
            else
                sampAddChatMessage(PREFIX .. 'Neverdie Members (' .. #list .. '): ' ..
                    NICK_COLOR .. table.concat(list, '{FFFFFF}, ' .. NICK_COLOR), -1)
            end
        end)
    end)

    sampAddChatMessage(PREFIX .. 'Chat Chairto. /n (Teqsti)  /nwho', -1)
    send('W') -- ყველას ვაცნობთ, რომ შემოვედით

    while true do
        wait(0)
        for _ = 1, 20 do
            local line = inbox:pop(0)
            if not line then break end
            pcall(handleLine, line)
        end
    end
end

function onScriptTerminate(s, quit)
    if s == thisScript() then
        ctl.stop = true
        pcall(function()
            local me = myNick()
            if me then post(encrypt('ND1|B|' .. me .. '|')) end
        end)
    end
end