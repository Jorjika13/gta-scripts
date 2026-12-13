script_name("HideChat")

local memory = require "memory"

local hidden = false
local saved = {}
local timestamp = 0

local function redraw()
    -- ჩათის განახლება (SA-MP 0.3.7 R1)
    memory.write(sampGetChatInfoPtr() + 0x63DA, 1, 1)
end

local function collect()
    local changed = false
    for i = 0, 99 do
        local text, prefix, color, pcolor = sampGetChatString(i)
        if text ~= "" or prefix ~= "" then
            table.insert(saved, {text, prefix, color, pcolor})
            if #saved > 100 then table.remove(saved, 1) end
            sampSetChatString(i, "", "", 0, 0)
            changed = true
        end
    end
    if changed then redraw() end
end

local function hide()
    local addr = sampGetChatInfoPtr() + 0xC
    timestamp = memory.read(addr, 1)
    memory.write(addr, 0, 1) -- დროის გამორთვა
    hidden = true
    collect()
    redraw()
end

local function show()
    hidden = false
    local offset = 100 - #saved
    for i, s in ipairs(saved) do
        sampSetChatString(offset + i - 1, s[1], s[2], s[3], s[4])
    end
    saved = {}
    memory.write(sampGetChatInfoPtr() + 0xC, timestamp, 1) -- დროის დაბრუნება
    redraw()
end

function main()
    if not isSampLoaded() or not isSampfuncsLoaded() then return end
    while not isSampAvailable() do wait(100) end

    sampRegisterChatCommand("sc", function()
        if hidden then show() else hide() end
    end)

    sampAddChatMessage("Hide/Show Chat: /sc", 0x392d70)

    while true do
        wait(0)
        if hidden then collect() end
    end
end