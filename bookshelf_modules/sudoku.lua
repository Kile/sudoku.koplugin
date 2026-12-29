--[[
Widgets for the Bookshelf plugin, which finds this folder by itself and lists
them in its Add picker. They only read sudoku_api.lua.
]]
local _ = require("gettext")
local T = require("ffi/util").template

local GREEN = { hex = "#6CC76C" }
local GREEN_DARK = { hex = "#4E9E4E" }

-- For the picker, where an empty board would say little.
local SAMPLE = {
    streak = { current = 12, best = 30, today_done = true },
    week = { true, true, true, true, false, false, false }, weekday = 4,
    puzzles = {
        { name = _("Easy"), mode = "easy", state = "solved", perfect = true, time = 214 },
        { name = _("Medium"), mode = "medium", state = "solved", time = 562 },
        { name = _("Hard"), mode = "hard", state = "playing", time = 275, lives = 2 },
        { name = _("Extreme"), mode = "extreme", state = "new" },
    },
    current = { name = _("Hard"), mode = "hard", kind = "daily", time = 275, lives = 2, filled = 52 },
    next_mode = "hard",
}

local function api()
    local ok, API = pcall(require, "sudoku_api")
    return ok and API or nil
end

-- Shared by all three: the data, and a redraw after a game or on a new day.
local function load(ctx, key)
    if ctx.preview then return SAMPLE end
    local API = api()
    if not API then return nil end
    if ctx.refresh then
        local entry = type(ctx.entry) == "table" and ctx.entry.id or ""
        API.onChange("bookshelf:" .. key .. ":" .. tostring(ctx.surface) .. ":" .. tostring(entry), ctx.refresh)
    end
    return API.status()
end

local shown_on = {}
local function newDay(key)
    return function(ctx)
        local today = os.date("%Y-%m-%d")
        if shown_on[key] and shown_on[key] ~= today and ctx.refresh then ctx.refresh() end
        shown_on[key] = today
    end
end

local function clock(secs)
    secs = math.floor(secs)
    if secs >= 3600 then
        return string.format("%d:%02d:%02d", math.floor(secs / 3600), math.floor(secs / 60) % 60, secs % 60)
    end
    return string.format("%d:%02d", math.floor(secs / 60), secs % 60)
end

local function text(Kit, str, size, scale, color, max_w, opts)
    local face, bold = Kit.face(size, scale, opts)
    return require("lib/bookshelf_colour_text"):new{
        text = str, face = face, bold = bold, fgcolor = color, max_width = max_w and math.max(10, max_w),
    }
end

-- Bookshelf enlarges a card until it's full from top to bottom, even if lines
-- get cut off at the side. This caps the scale where the widest line still fits.
-- lines: { { string, size, bold }, ... }
local function fitScale(Kit, lines, scale, width)
    local widest = 0
    for _i, l in ipairs(lines) do
        local w = text(Kit, l[1], l[2], scale, Kit.COLOR_PRIMARY, nil, { bold = l[3] })
        widest = math.max(widest, w:getSize().w)
        w:free()
    end
    if widest <= width then return scale end
    return math.max(10, math.floor(scale * width / widest * 0.98))
end

-- Makes a column as wide as the card, so its lines start at the left edge.
local function fullWidth(group, width)
    table.insert(group, 1, require("ui/widget/horizontalspan"):new{ width = width })
    return group
end

-- Seven dots, Monday first: filled when solved, ringed for today.
local function weekDots(Kit, status, width, scale, done_color)
    local Color = require("lib/bookshelf_color")
    local Geom = require("ui/geometry")
    local Widget = require("ui/widget/widget")
    local sc = Kit.sc(scale)
    local size = math.min(sc(17), math.floor(width / 9.7))
    local step = math.min(math.floor(size * 1.45), math.floor((width - size) / 6))
    local ink, muted, card = Kit.COLOR_PRIMARY, Kit.COLOR_MUTED, Kit.CARD_BG
    local dimen = Geom:new{ w = step * 6 + size, h = size }
    local function disc(bb, x, y, d, c)
        local r = d / 2
        for i = 0, d - 1 do
            local dy = i + 0.5 - r
            local half = math.floor(math.sqrt(r * r - dy * dy) + 0.5)
            Color.paintRect(bb, x + math.floor(r) - half, y + i, math.max(1, 2 * half), 1, c)
        end
    end
    local Dots = Widget:extend{}
    function Dots:getSize() return dimen end
    function Dots:paintTo(bb, x, y)
        for i = 1, 7 do
            local dx = x + (i - 1) * step
            local today = i == status.weekday
            local ring = math.max(1, math.floor(size * (today and 0.16 or 0.07) + 0.5))
            disc(bb, dx, y, size, today and ink or muted)
            disc(bb, dx + ring, y + ring, size - 2 * ring, status.week[i] and done_color or card)
        end
    end
    return Dots:new{}
end

local function missing(Kit, ctx)
    return text(Kit, _("Sudoku isn't running"), 15, ctx.scale, Kit.COLOR_MUTED, ctx.width)
end

local function open(what)
    local API = api()
    if API then API.open(what) end
end

-- ---------- streak ----------

local streak = {
    key = "sudoku_streak",
    title = _("Sudoku streak"),
    summary = _("Days in a row, and this week. Works offline."),
    pack = _("Sudoku"),
    min_w = 2,
    tap_feedback = true,
    colors = { { id = "done", text = _("Solved days"), default = GREEN, default_dark = GREEN_DARK } },
    on_minute = newDay("streak"),
    on_tap = function() open() end,
}

function streak.render(ctx)
    local Kit = require("lib/bookshelf_module_kit")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local s = load(ctx, "streak")
    if not s then return missing(Kit, ctx) end
    local sc = Kit.sc(ctx.scale)
    local width = math.max(60, ctx.width)
    local n = s.streak.current
    local suffix = n == 1 and _("day in a row") or _("days in a row")
    local note = s.streak.today_done and _("Today is done")
        or n > 0 and _("Solve one today to keep it") or _("Solve one to start")

    if Kit.isStrip(width, ctx.height) then
        -- A low, wide cell: the number on the left, the rest beside it.
        local num = text(Kit, tostring(n), 36, ctx.scale, Kit.COLOR_PRIMARY, nil, { bold = true })
        local gap = sc(14)
        local rest = width - num:getSize().w - gap
        return HorizontalGroup:new{ align = "center", num, HorizontalSpan:new{ width = gap },
            VerticalGroup:new{ align = "left",
                text(Kit, suffix, 14, ctx.scale, Kit.COLOR_PRIMARY, rest, { bold = true }),
                text(Kit, note, 12, ctx.scale, Kit.COLOR_MUTED, rest),
                VerticalSpan:new{ width = sc(5) },
                weekDots(Kit, s, rest, ctx.scale, ctx.colors.done),
            } }
    end
    -- A narrow cell has the words under the number, others beside it.
    local stacked = ctx.shape == "tall"
    local title = _("Sudoku streak")
    local scale = fitScale(Kit, { { title, 15, true }, { note, 13 },
        { stacked and suffix or tostring(n) .. "  " .. suffix, stacked and 14 or 18, not stacked } }, ctx.scale, width)
    sc = Kit.sc(scale)
    local num = text(Kit, tostring(n), stacked and 40 or 30, scale, Kit.COLOR_PRIMARY, width, { bold = true })
    local unit = text(Kit, (stacked and "" or " ") .. suffix, 14, scale, Kit.COLOR_PRIMARY,
        stacked and width or width - num:getSize().w)
    local card = VerticalGroup:new{ align = "left",
        text(Kit, title, 15, scale, Kit.COLOR_MUTED, width, { bold = true }) }
    if stacked then
        card[#card + 1] = num
        card[#card + 1] = unit
    else
        card[#card + 1] = HorizontalGroup:new{ align = "top", num, VerticalGroup:new{
            VerticalSpan:new{ width = math.max(0, num:getBaseline() - unit:getBaseline()) }, unit } }
    end
    card[#card + 1] = VerticalSpan:new{ width = sc(5) }
    card[#card + 1] = weekDots(Kit, s, width, scale, ctx.colors.done)
    card[#card + 1] = VerticalSpan:new{ width = sc(5) }
    card[#card + 1] = text(Kit, note, 13, scale, Kit.COLOR_MUTED, width)
    return fullWidth(card, width)
end

-- ---------- today's puzzles ----------

local today = {
    key = "sudoku_today",
    title = _("Today's Sudoku puzzles"),
    summary = _("All four and how they're going. Tap one to play it. Works offline."),
    pack = _("Sudoku"),
    min_w = 2,
    tap_feedback = true,
    on_minute = newDay("today"),
    -- A row opens its puzzle, anywhere else the game's home screen.
    on_tap = function(ctx) open(ctx.tapped_region) end,
}

local function stateText(p)
    if p.state == "solved" then return (p.perfect and "★ " or "✓ ") .. clock(p.time), true end
    if p.state == "playing" then return "♥" .. p.lives .. "  " .. clock(p.time), true end
    if p.state == "lost" then return _("out of lives"), false end
    return _("new"), false
end

function today.render(ctx)
    local Kit = require("lib/bookshelf_module_kit")
    local Geom = require("ui/geometry")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local LeftContainer = require("ui/widget/container/leftcontainer")
    local OverlapGroup = require("ui/widget/overlapgroup")
    local RightContainer = require("ui/widget/container/rightcontainer")
    local s = load(ctx, "today")
    if not s then return missing(Kit, ctx) end
    local sc = Kit.sc(ctx.scale)
    local width = math.max(60, ctx.width)
    -- Too small for four rows: say how far along the day is instead.
    if ctx.clamp and ctx.height and not Kit.isStrip(width, ctx.height) then
        local solved, next_name = 0, nil
        for _i, p in ipairs(s.puzzles) do
            if p.state == "solved" then solved = solved + 1 end
            if p.mode == s.next_mode then next_name = p.name end
        end
        return fullWidth(VerticalGroup:new{ align = "left",
            text(Kit, _("Today's Sudoku"), 15, ctx.scale, Kit.COLOR_MUTED, width, { bold = true }),
            text(Kit, T(_("%1 of 4 solved"), solved), 18, ctx.scale, Kit.COLOR_PRIMARY, width, { bold = true }),
            text(Kit, next_name and T(_("Next: %1"), next_name) or _("New puzzles tomorrow"), 13, ctx.scale,
                Kit.COLOR_MUTED, width),
        }, width)
    end
    -- Two columns where one would leave most of a wide cell empty.
    local cols = Kit.isStrip(width, ctx.height) and 2 or 1
    local gap = cols == 2 and math.max(sc(24), math.floor(width / 12)) or 0
    local col_w = math.floor((width - gap * (cols - 1)) / cols)

    local heading = text(Kit, _("Today's Sudoku"), 15, ctx.scale, Kit.COLOR_MUTED, width, { bold = true })
    local top = heading:getSize().h + sc(3)
    local cells, row_h = {}, 0
    for i, p in ipairs(s.puzzles) do
        local str, strong = stateText(p)
        local state = text(Kit, str, 14, ctx.scale, strong and Kit.COLOR_PRIMARY or Kit.COLOR_MUTED, col_w * 0.6)
        local name = text(Kit, p.name, 16, ctx.scale, Kit.COLOR_PRIMARY,
            col_w - state:getSize().w - sc(8), { bold = true })
        cells[i] = { p = p, name = name, state = state }
        row_h = math.max(row_h, name:getSize().h + sc(5), state:getSize().h + sc(5))
    end
    local columns, regions = HorizontalGroup:new{ align = "top" }, {}
    local per_col = #cells / cols
    for c = 0, cols - 1 do
        local column = VerticalGroup:new{ align = "left" }
        for r = 0, per_col - 1 do
            local cell = cells[c * per_col + r + 1]
            local dimen = Geom:new{ w = col_w, h = row_h }
            column[#column + 1] = OverlapGroup:new{ dimen = dimen,
                LeftContainer:new{ dimen = dimen:copy(), cell.name },
                RightContainer:new{ dimen = dimen:copy(), cell.state } }
            regions[#regions + 1] = { id = cell.p.mode, x = c * (col_w + gap), y = top + r * row_h, w = col_w, h = row_h }
        end
        if c > 0 then columns[#columns + 1] = HorizontalSpan:new{ width = gap } end
        columns[#columns + 1] = column
    end
    if ctx.set_tap_regions then ctx.set_tap_regions(regions) end
    return VerticalGroup:new{ align = "left", heading, VerticalSpan:new{ width = sc(3) }, columns }
end

-- ---------- continue ----------

local continue = {
    key = "sudoku_continue",
    title = _("Continue Sudoku"),
    summary = _("Straight back into your puzzle, or on to the next. Works offline."),
    pack = _("Sudoku"),
    min_w = 2,
    tap_feedback = true,
    colors = { { id = "bar", text = _("Progress bar"), default = GREEN, default_dark = GREEN_DARK } },
    on_minute = newDay("continue"),
    on_tap = function() open("continue") end,
}

function continue.render(ctx)
    local Kit = require("lib/bookshelf_module_kit")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local s = load(ctx, "continue")
    if not s then return missing(Kit, ctx) end
    local width = math.max(60, ctx.width)
    local heading, value, sub, fraction
    local g = s.current
    if g then
        heading, value, fraction = _("Continue Sudoku"), g.name, g.filled / 81
        sub = T(_("%1 min"), math.floor(g.time / 60)) .. ", "
            .. (g.lives == 1 and _("1 life left") or T(_("%1 lives left"), g.lives))
    elseif s.next_mode then
        heading, sub = _("Next Sudoku"), _("Today's puzzle")
        for _i, p in ipairs(s.puzzles) do
            if p.mode == s.next_mode then
                value = p.name
                if p.state == "lost" then sub = _("Out of lives, try again") end
            end
        end
    else
        heading, value, sub = _("Sudoku"), _("All done"), _("New puzzles tomorrow")
    end
    local bar = fraction and function(w, scale)
        local Color = require("lib/bookshelf_color")
        local Geom = require("ui/geometry")
        local Widget = require("ui/widget/widget")
        local h = Kit.sc(scale)(8)
        -- Read now: they only hold this card's colours while it renders.
        local edge, card_bg, fill = Kit.COLOR_MUTED, Kit.CARD_BG, ctx.colors.bar
        local Bar = Widget:extend{}
        function Bar:getSize() return Geom:new{ w = w, h = h } end
        function Bar:paintTo(bb, x, y)
            -- Outlined, so the empty part reads on any card colour.
            local b = math.max(1, math.floor(h / 7))
            Color.paintRect(bb, x, y, w, h, edge)
            Color.paintRect(bb, x + b, y + b, w - 2 * b, h - 2 * b, card_bg)
            Color.paintRect(bb, x + b, y + b, math.floor((w - 2 * b) * fraction), h - 2 * b, fill)
        end
        return Bar:new{}
    end

    if Kit.isStrip(width, ctx.height) and width / ctx.height > 4 then
        -- A low, wide cell: the puzzle on the left, how far along on the right.
        local gap = math.floor(width / 14)
        local left_w = math.floor((width - gap) * 0.45)
        local right_w = width - gap - left_w
        local scale = fitScale(Kit, { { heading, 15, true }, { value, 26, true } }, ctx.scale, left_w)
        scale = fitScale(Kit, { { sub, 16 } }, scale, right_w)
        local right = VerticalGroup:new{ align = "left" }
        if bar then
            right[1] = bar(right_w, scale)
            right[2] = VerticalSpan:new{ width = Kit.sc(scale)(5) }
        end
        right[#right + 1] = text(Kit, sub, 16, scale, Kit.COLOR_MUTED, right_w)
        return require("ui/widget/horizontalgroup"):new{ align = "center",
            fullWidth(VerticalGroup:new{ align = "left",
                text(Kit, heading, 15, scale, Kit.COLOR_MUTED, left_w, { bold = true }),
                text(Kit, value, 26, scale, Kit.COLOR_PRIMARY, left_w, { bold = true }) }, left_w),
            require("ui/widget/horizontalspan"):new{ width = gap },
            fullWidth(right, right_w) }
    end

    local scale = fitScale(Kit, { { heading, 15, true }, { value, 24, true }, { sub, 13 } }, ctx.scale, width)
    local sc = Kit.sc(scale)
    local card = VerticalGroup:new{ align = "left",
        text(Kit, heading, 15, scale, Kit.COLOR_MUTED, width, { bold = true }),
        text(Kit, value, 24, scale, Kit.COLOR_PRIMARY, width, { bold = true }),
    }
    if bar then
        card[#card + 1] = VerticalSpan:new{ width = sc(4) }
        card[#card + 1] = bar(width, scale)
        card[#card + 1] = VerticalSpan:new{ width = sc(3) }
    end
    card[#card + 1] = text(Kit, sub, 13, scale, Kit.COLOR_MUTED, width)
    return fullWidth(card, width)
end

return { continue, today, streak }
