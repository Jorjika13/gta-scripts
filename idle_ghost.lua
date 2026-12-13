script_name('IdleGhost')

require 'lib.moonloader'
local bit = require 'bit'

-- პარამეტრები
local IDLE_TIME = 5           -- რამდენი წამი გაუნძრევლად უნდა იდგე
local GHOST_SIZE = 1.0         -- ზომა (1.0 = ჩვეულებრივი, 1.5 = უფრო დიდი)
local SIDE = 1.1               -- რამდენი მეტრით მარჯვნივ დგას შენგან
local R, G, B = 120, 200, 255  -- ნათების ფერი
local GREETING = 'Zdarovaa!'         -- რას წერს თავზე (ცარიელი '' = არაფერს)

local enabled = true
local font = nil

local function argb(a, r, g, b)
    a = math.max(0, math.min(255, math.floor(a)))
    return bit.bor(bit.lshift(a, 24), bit.lshift(r, 16), bit.lshift(g, 8), b)
end

local function circle(x, y, r, color)
    renderDrawPolygon(x, y, r, r, 24, 0, color)
end

local function drawGhost(sx, sy, u, a, now)
    local body  = argb(235 * a, 255, 255, 255)
    local glow  = argb(45 * a, R, G, B)
    local black = argb(255 * a, 20, 20, 30)

    circle(sx, sy, u * 2.2, glow)                                 -- ნათება

    circle(sx, sy - u * 0.5, u, body)                             -- თავი
    renderDrawBox(sx - u, sy - u * 0.5, u * 2, u * 1.6, body)     -- ტანი
    for i = -1, 1 do                                              -- ტალღოვანი ძირი
        circle(sx + i * u * 0.67, sy + u * 1.1, u * 0.34, body)
    end

    -- თვალები და ციმციმი
    local blink = (now % 3.2) < 0.15
    for i = -1, 1, 2 do
        if blink then
            renderDrawBox(sx + i * u * 0.4 - u * 0.16, sy - u * 0.52, u * 0.32, math.max(1, u * 0.05), black)
        else
            circle(sx + i * u * 0.4, sy - u * 0.5, u * 0.16, black)
        end
    end
    circle(sx, sy - u * 0.1, u * 0.12, black)                     -- პირი

    -- მარჯვენა ხელი ეფრიალება
    local ang = math.sin(now * 8) * 0.6 + 0.9
    local hx = sx + u + math.cos(ang) * u * 0.9
    local hy = sy + u * 0.1 - math.sin(ang) * u * 0.9
    renderDrawLine(sx + u * 0.9, sy + u * 0.1, hx, hy, math.max(2, u * 0.28), body)
    circle(hx, hy, u * 0.25, body)

    -- მარცხენა ხელი დაშვებულია
    renderDrawLine(sx - u * 0.9, sy + u * 0.1, sx - u * 1.3, sy + u * 0.8, math.max(2, u * 0.28), body)

    if GREETING ~= '' and font then
        renderFontDrawText(font, GREETING, sx - u * 0.6, sy - u * 2.6 + math.sin(now * 8) * u * 0.1,
            argb(255 * a, 255, 255, 255))
    end
end

function main()
    if not isSampLoaded() or not isSampfuncsLoaded() then return end
    while not isSampAvailable() do wait(100) end

    local _, sh0 = getScreenResolution()
    font = renderCreateFont('Arial', math.max(10, math.floor(sh0 / 50)), 5)

    sampRegisterChatCommand('idleghost', function()
        enabled = not enabled
        sampAddChatMessage('IdleGhost: ' .. (enabled and 'ON' or 'OFF'), -1)
    end)

    local ax, ay, az = getCharCoordinates(PLAYER_PED)
    local idleStart = os.clock()
    local alpha = 0
    local last = os.clock()

    while true do
        wait(0)
        local now = os.clock()
        local dt = math.min(now - last, 0.1)
        last = now

        local x, y, z = getCharCoordinates(PLAYER_PED)
        local moved = math.sqrt((x - ax) ^ 2 + (y - ay) ^ 2 + (z - az) ^ 2) > 0.25
        local busy = isCharInAnyCar(PLAYER_PED) or isCharDead(PLAYER_PED) or isCharShooting(PLAYER_PED)

        if moved or busy then
            ax, ay, az = x, y, z
            idleStart = now
        end

        local target = (enabled and now - idleStart >= IDLE_TIME) and 1 or 0
        if alpha < target then alpha = math.min(target, alpha + dt)          -- ნელა ჩნდება
        else alpha = math.max(target, alpha - dt * 2) end                    -- სწრაფად ქრება

        if alpha > 0 and not isPauseMenuActive() then
            -- მარჯვენა მხარე პერსონაჟის მიხედვით
            local h = math.rad(getCharHeading(PLAYER_PED))
            local gx = x + math.cos(h) * SIDE
            local gy = y + math.sin(h) * SIDE
            local gz = z + 0.3 + math.sin(now * 2) * 0.08                    -- ტივტივი

            if isPointOnScreen(gx, gy, gz, 0.5) then
                local sx, sy = convert3DCoordsToScreen(gx, gy, gz)
                local _, sy2 = convert3DCoordsToScreen(gx, gy, gz + 1)
                local ppm = math.max(10, math.abs(sy - sy2))
                drawGhost(sx, sy, ppm * 0.25 * GHOST_SIZE, alpha, now)
                drawLightWithRange(gx, gy, gz, R, G, B, 2.5 * alpha)
            end
        end
    end
end
