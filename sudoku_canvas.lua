--[[
Drawing helpers: colours, shapes and text straight onto the screen buffer.
KOReader's own text and box widgets only draw in grey; these keep the colour.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local RenderText = require("ui/rendertext")
local Screen = Device.screen

local Canvas = {}
Canvas.__index = Canvas

-- Strong hues on purpose: colour e-ink washes pale tints out. Each one also
-- has its own brightness, so the board still reads on a black and white Kindle.
Canvas.COLORS = {
    white = { 255, 255, 255 },
    ink = { 0, 0, 0 },
    text2 = { 70, 70, 70 },
    line = { 150, 150, 150 },
    hair = { 205, 205, 205 },
    off = { 175, 175, 175 },
    blue = { 0, 62, 190 },
    red = { 200, 0, 20 },
    green = { 0, 112, 44 },
    charge = { 60, 180, 90 },
    amber = { 255, 200, 40 },
    peer = { 222, 234, 250 },
    same = { 158, 200, 255 },
    good = { 150, 226, 150 },
    bad = { 255, 178, 178 },
}

-- One soft tint per digit, for the finished board.
Canvas.DIGIT_COLORS = {
    { 255, 158, 150 }, { 255, 196, 120 }, { 255, 232, 110 },
    { 190, 232, 120 }, { 130, 220, 170 }, { 130, 212, 236 },
    { 150, 184, 255 }, { 196, 166, 250 }, { 250, 168, 220 },
}

function Canvas.new()
    -- The size Font scales by; undone here so sizes can be given in pixels.
    return setmetatable({ font_scale = Screen:scaleBySize(1000) / 1000, faces = {} }, Canvas)
end

function Canvas:start(bb) self.bb = bb end

function Canvas:color(c)
    if type(c) == "string" then c = self.COLORS[c] end
    local r, g, b = c[1], c[2], c[3]
    if Screen.night_mode then
        -- Night mode inverts the screen. Turn the hue around first, so red
        -- stays red and only light and dark swap.
        local sum = math.max(r, g, b) + math.min(r, g, b)
        r, g, b = sum - r, sum - g, sum - b
    end
    return Blitbuffer.ColorRGB32(r, g, b, 0xFF)
end

-- ---------- shapes ----------

function Canvas:rect(x, y, w, h, color)
    self.bb:paintRectRGB32(x, y, w, h, self:color(color))
end

-- Filled rounded rectangle, one strip per line in the corners.
function Canvas:round(x, y, w, h, r, color)
    local c = self:color(color)
    r = math.min(r, math.floor(w / 2), math.floor(h / 2))
    for i = 0, r - 1 do
        local dy = r - i - 0.5
        local inset = math.floor(r - math.sqrt(r * r - dy * dy) + 0.5)
        self.bb:paintRectRGB32(x + inset, y + i, w - 2 * inset, 1, c)
        self.bb:paintRectRGB32(x + inset, y + h - 1 - i, w - 2 * inset, 1, c)
    end
    self.bb:paintRectRGB32(x, y + r, w, h - 2 * r, c)
end

function Canvas:outline(x, y, w, h, r, border, color, fill)
    self:round(x, y, w, h, r, color)
    self:round(x + border, y + border, w - 2 * border, h - 2 * border, math.max(0, r - border), fill or "white")
end

function Canvas:frame(x, y, w, h, border, color)
    self:rect(x, y, w, border, color)
    self:rect(x, y + h - border, w, border, color)
    self:rect(x, y, border, h, color)
    self:rect(x + w - border, y, border, h, color)
end

-- The heart curve (x2 + y2 - 1)^3 = x2 * y3, as strips; worked out once per size.
local hearts = {}
local function heartStrips(size)
    if hearts[size] then return hearts[size] end
    local strips = {}
    for py = 0, size - 1 do
        local y = 1.22 - (py + 0.5) / size * 2.24
        local start
        for px = 0, size do
            local x = ((px + 0.5) / size - 0.5) * 2.3
            local q = x * x + y * y - 1
            local inside = px < size and q * q * q - x * x * y * y * y <= 0
            if inside and not start then start = px end
            if not inside and start then
                strips[#strips + 1] = { start, py, px - start }
                start = nil
            end
        end
    end
    hearts[size] = strips
    return strips
end

function Canvas:heart(x, y, size, color)
    local c = self:color(color)
    for _, s in ipairs(heartStrips(size)) do
        self.bb:paintRectRGB32(x + s[1], y + s[2], s[3], 1, c)
    end
end

-- A row of lives. Lost ones stay visible in grey. Too many become a number.
function Canvas:lives(x, y, size, gap, lives, max)
    if max > 5 then
        self:heart(x, y, size, lives > 0 and "red" or "hair")
        self:text(tostring(lives), x + size + gap, y + size / 2, size, "bold", "ink", "left")
        return
    end
    for i = 1, max do
        self:heart(x + (i - 1) * (size + gap), y, size, i <= lives and "red" or "hair")
    end
end

function Canvas:livesWidth(size, gap, max)
    if max > 5 then return size + gap + self:width("10", size, "bold") end
    return max * size + (max - 1) * gap
end

-- Arrow head pointing left ("<") or right (">").
function Canvas:chevron(x, y, w, h, stroke, dir, color)
    local c = self:color(color)
    for i = 0, h - 1 do
        local t = math.abs(i + 0.5 - h / 2) / (h / 2)
        local off = math.floor((dir == "left" and t or 1 - t) * (w - stroke) + 0.5)
        self.bb:paintRectRGB32(x + off, y + i, stroke, 1, c)
    end
end

-- A filled triangle pointing right.
function Canvas:play(x, y, w, h, color)
    local c = self:color(color)
    for i = 0, h - 1 do
        local len = math.floor((1 - math.abs(i + 0.5 - h / 2) / (h / 2)) * w + 0.5)
        if len > 0 then self.bb:paintRectRGB32(x, y + i, len, 1, c) end
    end
end

function Canvas:tick(x, y, size, color)
    local c = self:color(color)
    local th = math.max(2, math.floor(size * 0.2))
    local knee = math.floor(size * 0.36)
    for i = 0, size - 1 do
        local py = i < knee and size * 0.5 + i or size * 0.5 + knee - (i - knee) * 1.05
        self.bb:paintRectRGB32(x + i, math.floor(y + py - th / 2), 2, th, c)
    end
end

-- A lightning bolt: its left and right edge at a few heights, as parts of the box.
local BOLT = { { 0, 0.62, 0.74 }, { 0.41, 0.19, 0.64 }, { 0.411, 0.19, 1 }, { 0.61, 0, 0.80 },
    { 0.611, 0.40, 0.80 }, { 1, 0.28, 0.40 } }
function Canvas:bolt(x, y, w, h, color)
    local c = self:color(color)
    local k = 1
    for i = 0, h - 1 do
        local t = (i + 0.5) / h
        while t > BOLT[k + 1][1] do k = k + 1 end
        local a, b = BOLT[k], BOLT[k + 1]
        local f = (t - a[1]) / (b[1] - a[1])
        local l = math.floor((a[2] + (b[2] - a[2]) * f) * w + 0.5)
        local r = math.floor((a[3] + (b[3] - a[3]) * f) * w + 0.5)
        self.bb:paintRectRGB32(x + l, y + i, math.max(1, r - l), 1, c)
    end
end

-- A battery lying down, filled up to percent. border: the width of its lines.
-- charging: green inside, with a bolt across it, taller than the battery and
-- with a gap around.
function Canvas:battery(x, y, w, h, border, percent, color, charging)
    local nub = math.max(2, border)
    local body = w - nub
    self:outline(x, y, body, h, border * 2, border, color)
    self:rect(x + body, y + math.floor(h * 0.3), nub, h - 2 * math.floor(h * 0.3), color)
    local pad = border * 2
    local fill = math.floor((body - 2 * pad) * math.min(100, math.max(0, percent)) / 100 + 0.5)
    if fill > 0 then self:rect(x + pad, y + pad, fill, h - 2 * pad, charging and "charge" or color) end
    if charging then
        local over = math.floor(h * 0.07 + 0.5)
        local bh = h + 2 * over
        local bw = math.floor(bh * 0.58 + 0.5)
        local bx, by = x + math.floor((body - bw) / 2 + 0.5), y - over
        local gap = math.max(2, math.floor(h * 0.11 + 0.5))
        for dy = -gap, gap do
            local dx = math.floor(math.sqrt(gap * gap - dy * dy) + 0.5)
            for i = -dx, dx do self:bolt(bx + i, by + dy, bw, bh, "white") end
        end
        self:bolt(bx, by, bw, bh, "ink")
    end
end

-- ---------- text ----------

local FILES = {
    regular = "NotoSans-Regular.ttf",
    bold = "NotoSans-Bold.ttf",
    serif = "NotoSerif-Bold.ttf",
}

function Canvas:face(px, weight)
    local key = weight .. px
    if not self.faces[key] then
        local size = math.max(6, math.floor(px / self.font_scale + 0.5))
        local face = Font:getFace(FILES[weight], size)
        self.faces[key] = {
            face = face,
            -- height of a digit, to centre text by what the eye sees
            cap = RenderText:sizeUtf8Text(0, 9999, face, "0", false, false).y_top,
        }
    end
    return self.faces[key]
end

function Canvas:width(str, px, weight)
    return RenderText:sizeUtf8Text(0, 99999, self:face(px, weight or "regular").face, str, true, false).x
end

-- Draws text centred vertically on y. align: "left" (x is the left edge),
-- "center" or "right". Shrinks to max_w if given. Returns the width.
function Canvas:text(str, x, y, px, weight, color, align, max_w)
    weight = weight or "regular"
    local w = self:width(str, px, weight)
    while max_w and w > max_w and px > 12 do
        px = px - 1
        w = self:width(str, px, weight)
    end
    local f = self:face(px, weight)
    if align == "center" then x = x - w / 2 elseif align == "right" then x = x - w end
    x = math.floor(x + 0.5)
    local baseline = math.floor(y + f.cap / 2 + 0.5)
    local c = self:color(color or "ink")
    local pen, prev = 0, 0
    for uchar in str:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        local code = self.codepoint(uchar)
        local glyph = RenderText:getGlyph(f.face, code, false)
        if prev ~= 0 then pen = pen + f.face.ftsize:getKerning(prev, code) end
        self.bb:colorblitFromRGB32(glyph.bb, x + pen + glyph.l, baseline - glyph.t, 0, 0,
            glyph.bb:getWidth(), glyph.bb:getHeight(), c)
        pen, prev = pen + glyph.ax, code
    end
    return w
end

function Canvas.codepoint(ch)
    local a, b, c, d = ch:byte(1, 4)
    if not b then return a end
    if not c then return (a - 192) * 64 + b - 128 end
    if not d then return (a - 224) * 4096 + (b - 128) * 64 + c - 128 end
    return (a - 240) * 262144 + (b - 128) * 4096 + (c - 128) * 64 + d - 128
end

-- Breaks text into lines no wider than max_w.
function Canvas:wrap(str, px, weight, max_w)
    local lines, line = {}, ""
    for word in str:gmatch("%S+") do
        local try = line == "" and word or line .. " " .. word
        if line ~= "" and self:width(try, px, weight) > max_w then
            lines[#lines + 1] = line
            line = word
        else
            line = try
        end
    end
    if line ~= "" then lines[#lines + 1] = line end
    return lines
end

return Canvas
