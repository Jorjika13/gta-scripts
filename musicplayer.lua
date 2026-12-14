script_name("MusicPlayer")
script_author("Goofy")
script_version("2.1")

local imgui = require("mimgui")
local ffi   = require("ffi")
local bit   = require("bit")
local json  = require("dkjson")

-- ფაილი უნდა იყოს შენახული UTF-8 კოდირებით

-- ============================================================
--  ტექსტები (აქ შეგიძლია ნებისმიერი წარწერა შეცვალო)
-- ============================================================
local S = {
    title        = "MUSICPLAYER",
    tabSearch    = "Dzebna",
    tabFavs      = "Favoritebi",
    tabRadio     = "Radio",
    searchHint   = "Chawere Saxeli...",
    searchBtn    = "Dzebna",
    searchIdle   = "Musika Modis Ufaso Audius Katalogidan",
    searching    = "Idzebneba...",
    found        = "Napovnia Musika: ",
    notFound     = "Verafer Moidzebna",
    netError     = "Internetis Kavshiris Shecdoma",
    timeout      = "Didi Xania Edzebs",
    searchEmpty  = "Chawere Saxeli",
    favEmpty     = "Favoritebi Carielia. Dzebnashi Daachire Gulis Xatulas.",
    playAll      = "Yvelas Dakvra",
    nothing      = "Araferi Ukravs",
    live         = "LIVE",
    liveArtist   = "Pirdapiri Eteri",
    shuffle      = "Shemtxveviti",
    repeatAll    = "Gameoreba",
    addStation   = "Sakutari Radios Damateba",
    stationName  = "Saxeli",
    stationUrl   = "Strimis Linki (https://...)",
    add          = "Damateba",
    tipAddFav    = "Favoritebshi damateba",
    tipInFav     = "Favoritebshia (Daachire Wasashlelad)",
    tipRemFav    = "Favoritebidan Washla",
    tipRemStn    = "Sadguris Washla",
    tipPrev      = "Wina",
    tipNext      = "Shemdegi",
    tipPlay      = "Dakvra",
    tipPause     = "Pauza",
    tipMute      = "Xmis Gamortva / Chartva",
}

-- ============================================================
--  მდგომარეობა
-- ============================================================
local renderWindow = imgui.new.bool(false)
local currentTab   = 1 -- 1 ძებნა, 2 ფავორიტები, 3 რადიო

local searchInput   = imgui.new.char[256]("")
local searchResults = {}
local statusText    = S.searchIdle
local isSearching   = false

local radioNameInput = imgui.new.char[128]("")
local radioUrlInput  = imgui.new.char[256]("")

local cfgDir        = getWorkingDirectory() .. "\\config\\"
local favFile       = cfgDir .. "musicplayer_favs.json"
local radiosFile    = cfgDir .. "musicplayer_radios.json"
local tmpResp       = cfgDir .. "audius_temp.json"
local tmpFlag       = cfgDir .. "audius_done.flag"
local tmpScript     = cfgDir .. "audius_search.ps1"

local API_HOST = "https://api.audius.co"
local APP_NAME = "MusicPlayer"

local favorites = {}
local radioStations = {}   -- { name, url, custom }
local radioTracks   = {}   -- იგივე სია, ოღონდ ტრეკის ფორმატში

local defaultStations = {
    { name = "bigFM Oldschool Rap & Hip-Hop", url = "https://stream.bigfm.de/oldschoolrap/mp3-128/" },
    { name = "Mtverifm Radio",   url = "https://stream.laut.fm/mtverifmradio" },
    { name = "Radio Amra International",     url = "https://streamer.radio.co/s34b5469e0/listen" },
    { name = "Radio Record - Deep",     url = "https://radiorecord.hostingradio.ru/deep96.aacp" },
}

-- პლეერი
local audioStream   = nil
local current       = nil      -- მიმდინარე ტრეკი
local queue         = {}       -- რიგი (იმ სიის ასლი, საიდანაც დაიკვრა)
local queueIndex    = 0
local isPaused      = false
local shuffleOn     = false
local repeatOn      = false
local volume        = imgui.new.float(0.5)
local prevVolume    = 0.5
local elapsedBase   = 0
local resumeClock   = nil
local startedClock  = 0

local waitingForResponse = false
local frameReady = false
local cursorOn = false

-- სარეზერვო რეჟიმი: თუ imgui-ს კურსორი საერთოდ არ მუშაობს, შეცვალე true-ზე
local USE_SAMP_CURSOR = false
local searchStartClock   = 0

-- ფერები და ფონტი (OnInitialize-ში ივსება)
local C = {}
local coverColors = {}
local glyphRanges = nil

local function V2(x, y) return imgui.ImVec2(x, y) end
local function V4(r, g, b, a) return imgui.ImVec4(r, g, b, a) end
local function U32(r, g, b, a) return imgui.ColorConvertFloat4ToU32(imgui.ImVec4(r, g, b, a)) end

pcall(ffi.cdef, [[ unsigned int WinExec(const char* lpCmdLine, unsigned int uCmdShow); ]])

-- ============================================================
--  ფაილები: ფავორიტები და რადიოები
-- ============================================================
local function ensureConfigDir()
    local d = getWorkingDirectory() .. "\\config"
    if not doesDirectoryExist(d) then createDirectory(d) end
end

local function readJson(path)
    if not doesFileExist(path) then return nil end
    local f = io.open(path, "rb")
    if not f then return nil end
    local raw = f:read("*a")
    f:close()
    raw = raw:gsub("^\239\187\191", "")
    local ok, data = pcall(json.decode, raw)
    if ok and type(data) == "table" then return data end
    return nil
end

local function writeJson(path, data)
    ensureConfigDir()
    local f = io.open(path, "wb")
    if f then
        f:write(json.encode(data, { indent = true }))
        f:close()
    end
end

local function saveFavorites() writeJson(favFile, favorites) end

local function rebuildRadio()
    radioTracks = {}
    for _, st in ipairs(radioStations) do
        table.insert(radioTracks, {
            id = "radio:" .. st.url,
            title = st.name,
            artist = S.liveArtist,
            streamUrl = st.url,
            live = true,
            custom = st.custom,
        })
    end
end

local function saveRadios()
    local custom = {}
    for _, st in ipairs(radioStations) do
        if st.custom then table.insert(custom, { name = st.name, url = st.url }) end
    end
    writeJson(radiosFile, custom)
end

local function loadAll()
    ensureConfigDir()
    favorites = readJson(favFile) or readJson(cfgDir .. "goofy_player_favs.json") or {}
    radioStations = {}
    for _, st in ipairs(defaultStations) do
        table.insert(radioStations, { name = st.name, url = st.url, custom = false })
    end
    local custom = readJson(radiosFile) or readJson(cfgDir .. "goofy_player_radios.json") or {}
    for _, st in ipairs(custom) do
        if st.name and st.url then
            table.insert(radioStations, { name = st.name, url = st.url, custom = true })
        end
    end
    rebuildRadio()
end

local function isFavorite(id)
    for _, item in ipairs(favorites) do
        if item.id == id then return true end
    end
    return false
end

local function addFavorite(track)
    if isFavorite(track.id) then return end
    table.insert(favorites, {
        id = track.id, title = track.title, artist = track.artist,
        streamUrl = track.streamUrl, duration = track.duration,
    })
    saveFavorites()
end

local function removeFavorite(id)
    for i, item in ipairs(favorites) do
        if item.id == id then
            table.remove(favorites, i)
            saveFavorites()
            return
        end
    end
end

local function toggleFavorite(track)
    if isFavorite(track.id) then removeFavorite(track.id) else addFavorite(track) end
end

local function removeStation(track)
    for i, st in ipairs(radioStations) do
        if st.custom and st.url == track.streamUrl then
            table.remove(radioStations, i)
            break
        end
    end
    saveRadios()
    rebuildRadio()
end

-- ============================================================
--  აუდიო
-- ============================================================
local function getElapsed()
    return elapsedBase + (resumeClock and (os.clock() - resumeClock) or 0)
end

local function stopPlayback()
    if audioStream ~= nil then
        pcall(setAudioStreamState, audioStream, 0)
        pcall(releaseAudioStream, audioStream)
        audioStream = nil
    end
    isPaused = false
    elapsedBase = 0
    resumeClock = nil
end

local function startStream(track)
    stopPlayback()
    current = track
    if not track or not track.streamUrl or track.streamUrl == "" then return end
    local ok, stream = pcall(loadAudioStream, track.streamUrl)
    if ok and stream then
        audioStream = stream
        setAudioStreamVolume(audioStream, volume[0])
        setAudioStreamState(audioStream, 1)
        isPaused = false
        elapsedBase = 0
        resumeClock = os.clock()
        startedClock = os.clock()
    else
        sampAddChatMessage("[Player] Sadguri Ver Chairto.", 0xFF5555)
    end
end

local function playFromList(list, index)
    queue = {}
    for i, t in ipairs(list) do queue[i] = t end
    queueIndex = index
    startStream(queue[index])
end

local function togglePause()
    if audioStream == nil then
        if current then startStream(current) end
        return
    end
    if isPaused then
        setAudioStreamState(audioStream, 3)
        resumeClock = os.clock()
        isPaused = false
    else
        setAudioStreamState(audioStream, 2)
        elapsedBase = getElapsed()
        resumeClock = nil
        isPaused = true
    end
end

local function nextTrack(auto)
    local n = #queue
    if n == 0 then return end
    local idx = queueIndex
    if shuffleOn and n > 1 then
        repeat idx = math.random(n) until idx ~= queueIndex
    else
        idx = idx + 1
        if idx > n then
            if repeatOn or not auto then
                idx = 1
            else
                stopPlayback()
                return
            end
        end
    end
    queueIndex = idx
    startStream(queue[idx])
end

local function prevTrack()
    local n = #queue
    if n == 0 then return end
    if current and not current.live and getElapsed() > 3 then
        startStream(current)
        return
    end
    local idx = queueIndex - 1
    if idx < 1 then idx = n end
    queueIndex = idx
    startStream(queue[idx])
end

local function setVolume(v)
    volume[0] = v
    if audioStream ~= nil then setAudioStreamVolume(audioStream, v) end
end

-- ============================================================
--  Audius ძებნა (ფონურად, თამაში არ იყინება)
-- ============================================================
local function urlEncode(str)
    str = tostring(str or "")
    str = str:gsub("([^%w%-%._~])", function(c)
        return string.format("%%%02X", string.byte(c))
    end)
    return str
end

local function startSearch(query)
    query = query:gsub("^%s*(.-)%s*$", "%1")
    if query == "" then
        statusText = S.searchEmpty
        return
    end
    ensureConfigDir()
    os.remove(tmpResp)
    os.remove(tmpFlag)

    local url = API_HOST .. "/v1/tracks/search?query=" .. urlEncode(query)
        .. "&limit=30&app_name=" .. APP_NAME

    local ps = table.concat({
        "$ProgressPreference = 'SilentlyContinue'",
        "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12",
        "try {",
        "  $r = Invoke-WebRequest -UseBasicParsing -Uri '" .. url .. "' -TimeoutSec 12",
        "  [IO.File]::WriteAllBytes('" .. tmpResp .. "', $r.RawContentStream.ToArray())",
        "} catch {",
        "  [IO.File]::WriteAllText('" .. tmpResp .. "', '{\"error\":true}')",
        "}",
        "New-Item -Path '" .. tmpFlag .. "' -ItemType File -Force | Out-Null",
    }, "\r\n")

    local f = io.open(tmpScript, "wb")
    if not f then
        statusText = S.netError
        return
    end
    f:write(ps)
    f:close()

    isSearching = true
    waitingForResponse = true
    searchStartClock = os.clock()
    statusText = S.searching

    local cmd = 'powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' .. tmpScript .. '"'
    ffi.C.WinExec(cmd, 0)
end

local function parseSearchResponse()
    isSearching = false
    local f = io.open(tmpResp, "rb")
    if not f then
        statusText = S.netError
        return
    end
    local raw = f:read("*a")
    f:close()
    raw = raw:gsub("^\239\187\191", "")

    local ok, decoded = pcall(json.decode, raw)
    searchResults = {}

    if not ok or type(decoded) ~= "table" or decoded.error then
        statusText = S.netError
    else
        if type(decoded.data) == "table" then
            for _, t in ipairs(decoded.data) do
                if t.id and t.title then
                    local artist = "Unknown"
                    if type(t.user) == "table" and t.user.name then artist = t.user.name end
                    table.insert(searchResults, {
                        id = tostring(t.id),
                        title = tostring(t.title),
                        artist = tostring(artist),
                        duration = tonumber(t.duration),
                        streamUrl = API_HOST .. "/v1/tracks/" .. tostring(t.id) .. "/stream?app_name=" .. APP_NAME,
                    })
                end
            end
        end
        if #searchResults > 0 then
            statusText = S.found .. #searchResults
        else
            statusText = S.notFound
        end
    end
    os.remove(tmpResp)
    os.remove(tmpFlag)
end

-- ============================================================
--  დიზაინი: თემა, ფონტი
-- ============================================================
local function applyTheme()
    local style = imgui.GetStyle()
    local c = style.Colors

    style.WindowRounding   = 10
    style.ChildRounding    = 8
    style.FrameRounding    = 20
    style.GrabRounding     = 20
    style.PopupRounding    = 8
    style.ScrollbarRounding = 6
    style.WindowBorderSize = 0
    style.ChildBorderSize  = 0
    style.FrameBorderSize  = 0
    style.WindowPadding    = V2(14, 12)
    style.FramePadding     = V2(12, 7)
    style.ItemSpacing      = V2(8, 6)
    style.ScrollbarSize    = 10
    style.GrabMinSize      = 12

    c[imgui.Col.WindowBg]          = V4(0.07, 0.07, 0.07, 0.98)
    c[imgui.Col.ChildBg]           = V4(0.09, 0.09, 0.09, 1.00)
    c[imgui.Col.PopupBg]           = V4(0.12, 0.12, 0.12, 0.98)
    c[imgui.Col.Border]            = V4(0.20, 0.20, 0.20, 0.60)
    c[imgui.Col.Text]              = V4(0.96, 0.96, 0.96, 1.00)
    c[imgui.Col.TextDisabled]      = V4(0.60, 0.60, 0.60, 1.00)
    c[imgui.Col.FrameBg]           = V4(0.17, 0.17, 0.17, 1.00)
    c[imgui.Col.FrameBgHovered]    = V4(0.21, 0.21, 0.21, 1.00)
    c[imgui.Col.FrameBgActive]     = V4(0.24, 0.24, 0.24, 1.00)
    c[imgui.Col.Button]            = V4(0.20, 0.20, 0.20, 1.00)
    c[imgui.Col.ButtonHovered]     = V4(0.28, 0.28, 0.28, 1.00)
    c[imgui.Col.ButtonActive]      = V4(0.16, 0.16, 0.16, 1.00)
    c[imgui.Col.Header]            = V4(0.11, 0.73, 0.33, 0.16)
    c[imgui.Col.HeaderHovered]     = V4(1.00, 1.00, 1.00, 0.07)
    c[imgui.Col.HeaderActive]      = V4(0.11, 0.73, 0.33, 0.26)
    c[imgui.Col.SliderGrab]        = V4(1.00, 1.00, 1.00, 1.00)
    c[imgui.Col.SliderGrabActive]  = V4(0.11, 0.85, 0.38, 1.00)
    c[imgui.Col.ScrollbarBg]       = V4(0.00, 0.00, 0.00, 0.00)
    c[imgui.Col.ScrollbarGrab]     = V4(0.30, 0.30, 0.30, 1.00)
    c[imgui.Col.ScrollbarGrabHovered] = V4(0.40, 0.40, 0.40, 1.00)
    c[imgui.Col.ScrollbarGrabActive]  = V4(0.50, 0.50, 0.50, 1.00)
    c[imgui.Col.Separator]         = V4(0.20, 0.20, 0.20, 1.00)
end

local function loadFont()
    local fonts = imgui.GetIO().Fonts
    glyphRanges = imgui.new.ImWchar[11]({
        0x0020, 0x00FF,   -- ლათინური
        0x0400, 0x052F,   -- კირილიცა
        0x2000, 0x206F,   -- პუნქტუაცია
        0x10A0, 0x10FF,   -- ქართული
        0x2D00, 0x2D2F,   -- ქართული (დამატებითი)
        0,
    })
    local winDir = os.getenv("WINDIR") or "C:\\Windows"
    for _, name in ipairs({ "segoeui.ttf", "sylfaen.ttf", "tahoma.ttf", "arial.ttf" }) do
        local path = winDir .. "\\Fonts\\" .. name
        if doesFileExist(path) then
            fonts:AddFontFromFileTTF(path, 17, nil, glyphRanges)
            return
        end
    end
end

imgui.OnInitialize(function()
    imgui.GetIO().IniFilename = nil
    imgui.GetIO().MouseDrawCursor = true
    imgui.GetStyle().MouseCursorScale = 1
    loadFont()
    applyTheme()

    C.white  = U32(1, 1, 1, 1)
    C.gray   = U32(0.62, 0.62, 0.62, 1)
    C.gray2  = U32(0.72, 0.72, 0.72, 1)
    C.dark   = U32(0.05, 0.05, 0.05, 1)
    C.green  = U32(0.12, 0.84, 0.38, 1)
    C.red    = U32(0.95, 0.30, 0.30, 1)
    C.track  = U32(0.30, 0.30, 0.30, 1)
    C.empty  = U32(0.16, 0.16, 0.16, 1)

    local palette = {
        { 0.11, 0.55, 0.33 }, { 0.36, 0.25, 0.75 }, { 0.80, 0.30, 0.35 }, { 0.90, 0.55, 0.15 },
        { 0.15, 0.50, 0.80 }, { 0.70, 0.25, 0.60 }, { 0.25, 0.65, 0.65 }, { 0.55, 0.45, 0.30 },
    }
    for i, p in ipairs(palette) do coverColors[i] = U32(p[1], p[2], p[3], 1) end
end)

-- ============================================================
--  დამხმარე UI ფუნქციები
-- ============================================================
local function fmtTime(sec)
    sec = math.floor(tonumber(sec) or 0)
    if sec < 0 then sec = 0 end
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end

-- ტექსტის შეკვეცა "..."-ით, რომ არ გადავიდეს სხვა ელემენტზე
local function fitText(str, maxW)
    str = tostring(str or "")
    if maxW < 20 then return "" end
    if imgui.CalcTextSize(str).x <= maxW then return str end
    local s = str
    while #s > 0 do
        s = s:gsub("[^\128-\191][\128-\191]*$", "")
        if imgui.CalcTextSize(s .. "...").x <= maxW then return s .. "..." end
    end
    return "..."
end

local function firstChar(s)
    return (s or ""):match("^[\1-\127\194-\244][\128-\191]*") or "?"
end

local function drawCover(dl, x, y, size, track)
    if not track then
        dl:AddRectFilled(V2(x, y), V2(x + size, y + size), C.empty, 6)
        return
    end
    local title = track.title or ""
    local h = 0
    for k = 1, #title do h = (h * 31 + title:byte(k)) % 100003 end
    local col = coverColors[h % #coverColors + 1]
    dl:AddRectFilled(V2(x, y), V2(x + size, y + size), col, 6)
    local ch = firstChar(title):upper()
    local ts = imgui.CalcTextSize(ch)
    dl:AddText(V2(x + (size - ts.x) / 2, y + (size - ts.y) / 2), C.white, ch)
end

-- ხატულები ხატვით (ფონტზე დამოკიდებული არ არის)
local function drawIcon(kind, mn, mx, hovered)
    local dl = imgui.GetWindowDrawList()
    local cx, cy = (mn.x + mx.x) / 2, (mn.y + mx.y) / 2
    local s = math.min(mx.x - mn.x, mx.y - mn.y)
    local col = hovered and C.white or C.gray2

    if kind == "bigplay" or kind == "bigpause" then
        local rad = s / 2 - (hovered and 0 or 2)
        dl:AddCircleFilled(V2(cx, cy), rad, C.white, 32)
        local r = s * 0.17
        if kind == "bigplay" then
            dl:AddTriangleFilled(V2(cx - r * 0.7, cy - r * 1.2), V2(cx - r * 0.7, cy + r * 1.2), V2(cx + r * 1.2, cy), C.dark)
        else
            dl:AddRectFilled(V2(cx - r * 1.0, cy - r), V2(cx - r * 0.25, cy + r), C.dark, 1)
            dl:AddRectFilled(V2(cx + r * 0.25, cy - r), V2(cx + r * 1.0, cy + r), C.dark, 1)
        end
    elseif kind == "next" then
        local r = s * 0.22
        dl:AddTriangleFilled(V2(cx - r * 1.1, cy - r), V2(cx - r * 1.1, cy + r), V2(cx + r * 0.7, cy), col)
        dl:AddRectFilled(V2(cx + r * 0.8, cy - r), V2(cx + r * 1.2, cy + r), col, 1)
    elseif kind == "prev" then
        local r = s * 0.22
        dl:AddTriangleFilled(V2(cx + r * 1.1, cy - r), V2(cx + r * 1.1, cy + r), V2(cx - r * 0.7, cy), col)
        dl:AddRectFilled(V2(cx - r * 1.2, cy - r), V2(cx - r * 0.8, cy + r), col, 1)
    elseif kind == "heart" or kind == "heartOn" then
        local hc = (kind == "heartOn") and C.green or col
        local rr = s * 0.17
        dl:AddCircleFilled(V2(cx - rr * 0.95, cy - rr * 0.6), rr, hc, 20)
        dl:AddCircleFilled(V2(cx + rr * 0.95, cy - rr * 0.6), rr, hc, 20)
        dl:AddTriangleFilled(V2(cx - rr * 1.93, cy - rr * 0.25), V2(cx + rr * 1.93, cy - rr * 0.25), V2(cx, cy + rr * 2.1), hc)
    elseif kind == "close" then
        local r = s * 0.17
        dl:AddLine(V2(cx - r, cy - r), V2(cx + r, cy + r), hovered and C.red or col, 2)
        dl:AddLine(V2(cx - r, cy + r), V2(cx + r, cy - r), hovered and C.red or col, 2)
    elseif kind == "speaker" or kind == "speakerMute" then
        dl:AddRectFilled(V2(cx - 8, cy - 3), V2(cx - 3, cy + 3), col, 1)
        dl:AddTriangleFilled(V2(cx + 3, cy - 8), V2(cx + 3, cy + 8), V2(cx - 4, cy), col)
        if kind == "speaker" then
            dl:AddLine(V2(cx + 7, cy - 4), V2(cx + 7, cy + 4), col, 2)
        else
            dl:AddLine(V2(cx + 6, cy - 4), V2(cx + 12, cy + 4), C.red, 2)
            dl:AddLine(V2(cx + 6, cy + 4), V2(cx + 12, cy - 4), C.red, 2)
        end
    end
end

local function iconButton(id, w, h, kind, tip)
    local clicked = imgui.InvisibleButton(id, V2(w, h))
    local hovered = imgui.IsItemHovered()
    drawIcon(kind, imgui.GetItemRectMin(), imgui.GetItemRectMax(), hovered)
    if hovered and tip then imgui.SetTooltip(tip) end
    return clicked
end

local function primaryButton(label, size)
    imgui.PushStyleColor(imgui.Col.Button,        V4(0.12, 0.84, 0.38, 1.0))
    imgui.PushStyleColor(imgui.Col.ButtonHovered, V4(0.20, 0.92, 0.46, 1.0))
    imgui.PushStyleColor(imgui.Col.ButtonActive,  V4(0.09, 0.65, 0.29, 1.0))
    imgui.PushStyleColor(imgui.Col.Text,          V4(0.03, 0.03, 0.03, 1.0))
    local r = imgui.Button(label, size)
    imgui.PopStyleColor(4)
    return r
end

local function chipButton(label, active, size)
    if active then
        imgui.PushStyleColor(imgui.Col.Button,        V4(0.12, 0.84, 0.38, 1.0))
        imgui.PushStyleColor(imgui.Col.ButtonHovered, V4(0.20, 0.92, 0.46, 1.0))
        imgui.PushStyleColor(imgui.Col.ButtonActive,  V4(0.09, 0.65, 0.29, 1.0))
        imgui.PushStyleColor(imgui.Col.Text,          V4(0.03, 0.03, 0.03, 1.0))
    else
        imgui.PushStyleColor(imgui.Col.Button,        V4(0.18, 0.18, 0.18, 1.0))
        imgui.PushStyleColor(imgui.Col.ButtonHovered, V4(0.26, 0.26, 0.26, 1.0))
        imgui.PushStyleColor(imgui.Col.ButtonActive,  V4(0.14, 0.14, 0.14, 1.0))
        imgui.PushStyleColor(imgui.Col.Text,          V4(0.80, 0.80, 0.80, 1.0))
    end
    local r = imgui.Button(label, size)
    imgui.PopStyleColor(4)
    return r
end

local function heading(text)
    imgui.SetWindowFontScale(1.45)
    imgui.Text(text)
    imgui.SetWindowFontScale(1.0)
end

local function anchor(x, y)
    imgui.SetCursorPos(V2(x, y))
    return imgui.GetCursorScreenPos()
end

-- ============================================================
--  ტრეკის სტრიქონი
--  mode: "search" (გული), "fav" (წაშლა), "radio" (წაშლა მხოლოდ საკუთარზე)
-- ============================================================
local function drawTrackRow(list, i, mode)
    local track = list[i]
    local dl = imgui.GetWindowDrawList()
    local rowH, actionW = 56, 44
    local hasAction = (mode ~= "radio") or track.custom
    local fullW = imgui.GetContentRegionAvail().x
    local rowW = hasAction and (fullW - actionW - 6) or fullW
    local isCur = current ~= nil and current.id == track.id
    local removed = false

    imgui.PushIDInt(i)

    if imgui.Selectable("##row", isCur, 0, V2(rowW, rowH)) then
        playFromList(list, i)
    end
    local hovered = imgui.IsItemHovered()
    local mn, mx = imgui.GetItemRectMin(), imgui.GetItemRectMax()
    local cy = (mn.y + mx.y) / 2

    -- ნომერი / დაკვრის მაჩვენებელი
    if isCur then
        dl:AddTriangleFilled(V2(mn.x + 16, cy - 6), V2(mn.x + 16, cy + 6), V2(mn.x + 26, cy), C.green)
    elseif hovered then
        dl:AddTriangleFilled(V2(mn.x + 16, cy - 6), V2(mn.x + 16, cy + 6), V2(mn.x + 26, cy), C.white)
    else
        local num = tostring(i)
        local ts = imgui.CalcTextSize(num)
        dl:AddText(V2(mn.x + 21 - ts.x / 2, cy - ts.y / 2), C.gray, num)
    end

    drawCover(dl, mn.x + 40, cy - 20, 40, track)

    local tx = mn.x + 92
    local maxW = rowW - 92 - 84
    dl:AddText(V2(tx, cy - 20), isCur and C.green or C.white, fitText(track.title, maxW))
    dl:AddText(V2(tx, cy + 2), C.gray, fitText(track.artist, maxW))

    if track.live then
        local label = S.live
        local ts = imgui.CalcTextSize(label)
        dl:AddCircleFilled(V2(mx.x - ts.x - 26, cy), 4, C.red, 12)
        dl:AddText(V2(mx.x - ts.x - 14, cy - ts.y / 2), C.red, label)
    elseif track.duration then
        local label = fmtTime(track.duration)
        local ts = imgui.CalcTextSize(label)
        dl:AddText(V2(mx.x - ts.x - 14, cy - ts.y / 2), C.gray, label)
    end

    if hasAction then
        imgui.SameLine()
        if mode == "search" then
            local fav = isFavorite(track.id)
            if iconButton("##act", actionW, rowH, fav and "heartOn" or "heart", fav and S.tipInFav or S.tipAddFav) then
                toggleFavorite(track)
            end
        elseif mode == "fav" then
            if iconButton("##act", actionW, rowH, "close", S.tipRemFav) then
                removeFavorite(track.id)
                removed = true
            end
        else
            if iconButton("##act", actionW, rowH, "close", S.tipRemStn) then
                removeStation(track)
                removed = true
            end
        end
    end

    imgui.PopID()
    return removed
end

local function drawTrackList(list, mode)
    for i = 1, #list do
        if drawTrackRow(list, i, mode) then break end
    end
end

-- ============================================================
--  გვერდები
-- ============================================================
local function drawSearchTab()
    heading(S.tabSearch)
    imgui.Spacing()

    local btnW = 110
    imgui.PushItemWidth(imgui.GetContentRegionAvail().x - btnW - 8)
    local enter = imgui.InputTextWithHint("##q", S.searchHint, searchInput, 256, imgui.InputTextFlags.EnterReturnsTrue)
    imgui.PopItemWidth()
    imgui.SameLine()
    local pressed = primaryButton(S.searchBtn, V2(btnW, 0))
    if pressed or enter then startSearch(ffi.string(searchInput)) end

    imgui.TextDisabled(statusText)
    imgui.Spacing()

    imgui.BeginChild("##results", V2(0, 0), false)
    if #searchResults == 0 and not isSearching then
        imgui.Spacing()
        imgui.TextDisabled(S.searchEmpty)
    else
        drawTrackList(searchResults, "search")
    end
    imgui.EndChild()
end

local function drawFavsTab()
    heading(S.tabFavs)
    if #favorites > 0 then
        imgui.SameLine(imgui.GetWindowWidth() - 190)
        if primaryButton(S.playAll, V2(170, 0)) then
            playFromList(favorites, 1)
        end
    end
    imgui.Spacing()

    imgui.BeginChild("##favlist", V2(0, 0), false)
    if #favorites == 0 then
        imgui.Spacing()
        imgui.TextDisabled(S.favEmpty)
    else
        drawTrackList(favorites, "fav")
    end
    imgui.EndChild()
end

local function drawRadioTab()
    heading(S.tabRadio)
    imgui.Spacing()

    imgui.BeginChild("##radiolist", V2(0, -96), false)
    drawTrackList(radioTracks, "radio")
    imgui.EndChild()

    imgui.Separator()
    imgui.TextDisabled(S.addStation)
    local totalW = imgui.GetContentRegionAvail().x
    local btnW = 110
    local nameW = 170
    local urlW = totalW - nameW - btnW - 16
    imgui.PushItemWidth(nameW)
    imgui.InputTextWithHint("##rn", S.stationName, radioNameInput, 128)
    imgui.PopItemWidth()
    imgui.SameLine()
    imgui.PushItemWidth(urlW)
    imgui.InputTextWithHint("##ru", S.stationUrl, radioUrlInput, 256)
    imgui.PopItemWidth()
    imgui.SameLine()
    if primaryButton(S.add, V2(btnW, 0)) then
        local name = ffi.string(radioNameInput):gsub("^%s*(.-)%s*$", "%1")
        local url  = ffi.string(radioUrlInput):gsub("^%s*(.-)%s*$", "%1")
        if name ~= "" and url:match("^https?://") then
            table.insert(radioStations, { name = name, url = url, custom = true })
            saveRadios()
            rebuildRadio()
            ffi.copy(radioNameInput, "")
            ffi.copy(radioUrlInput, "")
        end
    end
end

-- ============================================================
--  ქვედა პლეერის პანელი
-- ============================================================
local function drawPlayerBar()
    local w = imgui.GetWindowWidth()
    local dl = imgui.GetWindowDrawList()
    local cx = w / 2
    local playing = audioStream ~= nil and not isPaused
    local elapsed = getElapsed()

    -- პროგრესის ზოლის პარამეტრები
    local barW = math.max(200, math.min(w * 0.30, 400))
    local bx = cx - barW / 2

    -- მარცხენა: ყდა + სახელი
    local a = anchor(14, 12)
    drawCover(dl, a.x, a.y, 62, current)
    local textMax = bx - 52 - 92
    if current then
        local t = anchor(90, 22)
        dl:AddText(t, C.white, fitText(current.title, textMax))
        local t2 = anchor(90, 46)
        dl:AddText(t2, C.gray, fitText(current.artist, textMax))
    else
        local t = anchor(90, 34)
        dl:AddText(t, C.gray, S.nothing)
    end

    -- ცენტრი: წინა / დაკვრა / შემდეგი
    imgui.SetCursorPos(V2(cx - 80, 14))
    if iconButton("##prev", 34, 34, "prev", S.tipPrev) then prevTrack() end
    imgui.SetCursorPos(V2(cx - 23, 8))
    if iconButton("##play", 46, 46, playing and "bigpause" or "bigplay", playing and S.tipPause or S.tipPlay) then
        togglePause()
    end
    imgui.SetCursorPos(V2(cx + 46, 14))
    if iconButton("##next", 34, 34, "next", S.tipNext) then nextTrack(false) end

    -- პროგრესი
    local by = 64
    if current and current.live then
        local label = S.live
        local ts = imgui.CalcTextSize(label)
        local p = anchor(cx - (ts.x + 14) / 2, by - 2)
        dl:AddCircleFilled(V2(p.x + 4, p.y + ts.y / 2), 4, C.red, 12)
        dl:AddText(V2(p.x + 14, p.y), C.red, label)
    else
        local p = anchor(bx, by - 4)
        local my = p.y + 8
        dl:AddRectFilled(V2(p.x, my - 2), V2(p.x + barW, my + 2), C.track, 2)
        local frac = 0
        if current and current.duration and current.duration > 0 then
            frac = math.max(0, math.min(1, elapsed / current.duration))
        end
        if frac > 0 then
            dl:AddRectFilled(V2(p.x, my - 2), V2(p.x + barW * frac, my + 2), C.white, 2)
        end

        local tl = fmtTime(math.min(elapsed, (current and current.duration) or elapsed))
        local tr = (current and current.duration) and fmtTime(current.duration) or "0:00"
        local lsz = imgui.CalcTextSize(tl)
        local pl = anchor(bx - lsz.x - 10, by - 6)
        dl:AddText(pl, C.gray, tl)
        local pr = anchor(bx + barW + 10, by - 6)
        dl:AddText(pr, C.gray, tr)
    end

    -- მარჯვენა: შემთხვევითი / გამეორება / ხმა
    local rx = w - 250
    imgui.SetCursorPos(V2(rx, 14))
    if chipButton(S.shuffle .. "##sh", shuffleOn, V2(122, 28)) then shuffleOn = not shuffleOn end
    imgui.SameLine()
    if chipButton(S.repeatAll .. "##rp", repeatOn, V2(104, 28)) then repeatOn = not repeatOn end

    imgui.SetCursorPos(V2(rx, 54))
    local muted = volume[0] <= 0.001
    if iconButton("##mute", 30, 28, muted and "speakerMute" or "speaker", S.tipMute) then
        if muted then setVolume(prevVolume > 0.01 and prevVolume or 0.5)
        else prevVolume = volume[0]; setVolume(0) end
    end
    imgui.SameLine()
    imgui.PushItemWidth(170)
    if imgui.SliderFloat("##vol", volume, 0.0, 1.0, "") then
        setVolume(volume[0])
    end
    imgui.PopItemWidth()
end

-- ============================================================
--  მთავარი ფანჯარა
-- ============================================================
imgui.OnFrame(
    function() return renderWindow[0] end,
    function(frame)
        if not frameReady then
            frameReady = true
            frame.HideCursor = false
            frame.LockPlayer = not USE_SAMP_CURSOR
        end
        local io = imgui.GetIO()
        local w, h = 940, 600
        imgui.SetNextWindowPos(V2((io.DisplaySize.x - w) / 2, (io.DisplaySize.y - h) / 2), imgui.Cond.FirstUseEver)
        imgui.SetNextWindowSize(V2(w, h), imgui.Cond.FirstUseEver)
        imgui.SetNextWindowSizeConstraints(V2(780, 480), V2(4000, 4000))

        local flags = bit.bor(imgui.WindowFlags.NoCollapse, imgui.WindowFlags.NoScrollbar, imgui.WindowFlags.NoScrollWithMouse)
        if imgui.Begin("MusicPlayer##main", renderWindow, flags) then
            local barH = 92
            local bodyH = imgui.GetContentRegionAvail().y - barH - 8

            -- მარცხენა მენიუ
            imgui.BeginChild("##side", V2(200, bodyH), false)
            imgui.SetWindowFontScale(1.25)
            imgui.TextColored(V4(0.12, 0.84, 0.38, 1.0), S.title)
            imgui.SetWindowFontScale(1.0)
            imgui.Spacing()
            imgui.Separator()
            imgui.Spacing()

            local items = {
                { S.tabSearch, 1 },
                { S.tabFavs .. "  (" .. #favorites .. ")", 2 },
                { S.tabRadio, 3 },
            }
            for _, it in ipairs(items) do
                if imgui.Selectable("   " .. it[1], currentTab == it[2], 0, V2(0, 40)) then
                    currentTab = it[2]
                end
            end
            imgui.EndChild()

            imgui.SameLine()

            -- ცენტრალური ნაწილი
            imgui.BeginChild("##main", V2(0, bodyH), false)
            if currentTab == 1 then
                drawSearchTab()
            elseif currentTab == 2 then
                drawFavsTab()
            else
                drawRadioTab()
            end
            imgui.EndChild()

            -- ქვედა პლეერის პანელი
            local barFlags = bit.bor(imgui.WindowFlags.NoScrollbar, imgui.WindowFlags.NoScrollWithMouse)
            imgui.BeginChild("##bar", V2(0, barH), true, barFlags)
            drawPlayerBar()
            imgui.EndChild()
        end
        imgui.SetMouseCursor(0)
        imgui.End()
    end
)

-- ============================================================
--  მთავარი ციკლი
-- ============================================================
function onWindowMessage(msg, wparam, lparam)
    if not renderWindow[0] then return end
    -- 0x100 KEYDOWN, 0x101 KEYUP, 0x102 CHAR
    if msg == 0x100 or msg == 0x101 or msg == 0x102 then
        if (msg == 0x100 or msg == 0x101) and wparam == 0x1B then
            if msg == 0x100 then renderWindow[0] = false end
            consumeWindowMessage(true, false)
            return
        end
        if not imgui.GetIO().WantTextInput then
            -- T და F6 არ უნდა გახსნას SA-MP ჩატი, სანამ პლეერი ღიაა
            if wparam == 0x54 or wparam == 0x74 or wparam == 0x75 then
                consumeWindowMessage(true, false)
            end
        end
    end
end

function main()
    while not isSampAvailable() do wait(100) end
    math.randomseed(os.time())
    loadAll()

    sampRegisterChatCommand("mus", function()
        renderWindow[0] = not renderWindow[0]
    end)
    sampAddChatMessage("[MusicPlayer] Dawere /mus", 0x1DB954)

    while true do
        wait(50)

        -- კურსორის რეჟიმი ერთ ადგილას იმართება (ბრძანება, X ღილაკი, ESC)
        if renderWindow[0] ~= cursorOn then
            cursorOn = renderWindow[0]
            if USE_SAMP_CURSOR then sampToggleCursor(cursorOn) end
        end

        if renderWindow[0] and sampIsChatInputActive() then
            sampSetChatInputEnabled(false)
        end

        if waitingForResponse then
            if doesFileExist(tmpFlag) then
                waitingForResponse = false
                parseSearchResponse()
            elseif os.clock() - searchStartClock > 20 then
                waitingForResponse = false
                isSearching = false
                statusText = S.timeout
            end
        end

        -- ტრეკის დასრულება -> შემდეგზე გადასვლა
        if audioStream ~= nil and not isPaused and (os.clock() - startedClock) > 2.5 then
            local ok, state = pcall(getAudioStreamState, audioStream)
            if ok and state == 0 then
                if current and current.live then
                    stopPlayback()
                else
                    nextTrack(true)
                end
            end
        end
    end
end

function onScriptTerminate(scr, quitGame)
    if scr == thisScript() then
        stopPlayback()
        if USE_SAMP_CURSOR and cursorOn then pcall(sampToggleCursor, false) end
    end
end
