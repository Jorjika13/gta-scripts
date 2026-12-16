script_name('HUD Color Editor')

local imgui = require 'mimgui'
local ffi = require 'ffi'
local inicfg = require 'inicfg'
local new = imgui.new

local CFG = 'HudColorEditor'
local menu = new.bool(false)

-- GTA SA 1.0 US: ორიგინალი HUD-ის ფერების მისამართები
local list = {
    { id = 'health', name = 'სიცოცხლე',          addr = 0xBAB22C },
    { id = 'money',  name = 'ფული',              addr = 0xBAB230 },
    { id = 'armor',  name = 'ჯავშანი და საათი',  addr = 0xBAB23C },
    { id = 'ammo',   name = 'ტყვიები და ჰაერი',  addr = 0xBAB238 },
    { id = 'stars',  name = 'Wanted ვარსკვლავები', addr = 0xBAB244 },
}

local function ptr(e) return ffi.cast('uint8_t*', e.addr) end

local function read(e)
    local p = ptr(e)
    return { p[0] / 255, p[1] / 255, p[2] / 255 }
end

local function write(e, r, g, b)
    local p = ptr(e)
    p[0] = math.floor(r * 255 + 0.5)
    p[1] = math.floor(g * 255 + 0.5)
    p[2] = math.floor(b * 255 + 0.5)
end

-- საწყისი ფერები, რომ აღდგენა შეიძლებოდეს
local original = {}
local defaults = {}
for _, e in ipairs(list) do
    local c = read(e)
    original[e.id] = c
    defaults[e.id] = { r = c[1], g = c[2], b = c[3] }
end

createDirectory(getWorkingDirectory() .. '\\config')
local cfg = inicfg.load(defaults, CFG)

local colors = {}

local function apply()
    for _, e in ipairs(list) do
        local c = colors[e.id]
        write(e, c[0], c[1], c[2])
    end
end

for _, e in ipairs(list) do
    local c = cfg[e.id]
    colors[e.id] = new.float[3](c.r, c.g, c.b)
end

local ranges = new.ImWchar[5](0x0020, 0x00FF, 0x10A0, 0x10FF, 0)

imgui.OnInitialize(function()
    local io = imgui.GetIO()
    io.IniFilename = nil
    local path = getFolderPath(0x14) .. '\\sylfaen.ttf'
    if doesFileExist(path) then
        io.Fonts:Clear()
        io.Fonts:AddFontFromFileTTF(path, 17, nil, ranges)
    end
    local s = imgui.GetStyle()
    s.WindowRounding, s.FrameRounding = 12, 6
    s.WindowPadding = imgui.ImVec2(16, 16)
    s.ItemSpacing = imgui.ImVec2(8, 10)
    s.Colors[imgui.Col.WindowBg] = imgui.ImVec4(0.08, 0.09, 0.12, 0.97)
    s.Colors[imgui.Col.TitleBgActive] = imgui.ImVec4(0.36, 0.42, 0.95, 1)
end)

imgui.OnFrame(
    function() return menu[0] and not isPauseMenuActive() end,
    function()
        local sw, sh = getScreenResolution()
        imgui.SetNextWindowPos(imgui.ImVec2(sw / 2, sh / 2),
            imgui.Cond.FirstUseEver, imgui.ImVec2(0.5, 0.5))
        imgui.Begin('HUD Color Editor', menu,
            imgui.WindowFlags.NoCollapse + imgui.WindowFlags.AlwaysAutoResize)

        local changed = false
        for _, e in ipairs(list) do
            if imgui.ColorEdit3(e.name, colors[e.id], imgui.ColorEditFlags.NoInputs) then
                changed = true
            end
        end

        imgui.Separator()
        if changed then apply() end

        if imgui.Button('შენახვა', imgui.ImVec2(130, 32)) then
            for _, e in ipairs(list) do
                local c = colors[e.id]
                cfg[e.id] = { r = c[0], g = c[1], b = c[2] }
            end
            inicfg.save(cfg, CFG)
            sampAddChatMessage('[HUD Editor] Saved!', 0x55DD88)
        end
        imgui.SameLine()
        if imgui.Button('საწყისი', imgui.ImVec2(130, 32)) then
            for _, e in ipairs(list) do
                local c = original[e.id]
                colors[e.id] = new.float[3](c[1], c[2], c[3])
            end
            apply()
        end

        imgui.End()
    end
)

function main()
    while not isSampAvailable() do wait(100) end
    sampRegisterChatCommand('hud', function() menu[0] = not menu[0] end)
    apply()
    sampAddChatMessage('[HUD Editor] Command: /hud', 0x6677FF)
    wait(-1)
end

function onScriptTerminate(s)
    if s == thisScript() then
        for _, e in ipairs(list) do
            local c = original[e.id]
            write(e, c[1], c[2], c[3])
        end
    end
end
