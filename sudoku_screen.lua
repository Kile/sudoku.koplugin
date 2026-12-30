--[[
The full-screen app: home, game, result and statistics.
Everything is drawn by hand onto one widget. Sizes are given for a 632 x 840
page (half a Colorsoft screen) and scaled to the device; P() converts them.
]]
local bit = require("bit")
local ButtonDialog = require("ui/widget/buttondialog")
local API = require("sudoku_api")
local Canvas = require("sudoku_canvas")
local Device = require("device")
local Engine = require("sudoku_engine")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local Store = require("sudoku_store")
local UIManager = require("ui/uimanager")
local datetime = require("datetime")
local _ = require("gettext")
local T = require("ffi/util").template
local Screen = Device.screen

local PAGE_W, PAGE_H = 632, 840
local MARGIN = 28
local INNER = PAGE_W - 2 * MARGIN
-- Where the buttons in the title row start.
local TITLE_TOP = 22
-- Board updates before one flashing refresh clears the ghosting.
local FLASH_EVERY = 30
-- Percent from which the battery turns red.
local BATTERY_LOW = 15

local MODE_NAMES = API.MODE_NAMES

local SudokuScreen = InputContainer:extend{
    name = "sudoku_screen",
    covers_fullscreen = true,
    view = "home",
}

local function clock(secs)
    secs = math.floor(secs)
    if secs >= 3600 then
        return string.format("%d:%02d:%02d", math.floor(secs / 3600), math.floor(secs / 60) % 60, secs % 60)
    end
    return string.format("%d:%02d", math.floor(secs / 60), secs % 60)
end

local function longDate(day, with_weekday)
    local t = Store.dayTime(day)
    local date = tonumber(os.date("%d", t)) .. " " .. os.date("%B", t)
    return with_weekday and os.date("%A", t) .. ", " .. date or date
end

-- ---------- opening and closing ----------

local instance

-- what: see API.open
function SudokuScreen.open(what)
    if not instance then
        instance = SudokuScreen:new{}
        UIManager:show(instance, "full")
    end
    if what then instance:jump(what) end
end

function SudokuScreen:jump(what)
    local store = self.store
    self:pauseClock()
    self:saveGame()
    if what == "continue" then
        local last = store:lastPlayed()
        if last and last.kind == "free" then return self:play(store:openFree(last.mode)) end
        if last then return self:play(store:openDaily(last.mode, last.day)) end
        what = self:nextDaily()
    end
    if not MODE_NAMES[what] then return self:goHome() end
    local result = store:dailyResult(what)
    if result and result.solved then return self:goHome() end
    self:play(store:openDaily(what))
end

function SudokuScreen:init()
    self.canvas = Canvas.new()
    self.store = Store.shared()
    self.store:prune()
    self.hits = {}
    self:measure()
    self.tick = function() self:onMinute() end
    self:readStatus()
    self:scheduleTick()
    local everywhere = function() return self.dimen end
    self.ges_events = {
        TapSudoku = { GestureRange:new{ ges = "tap", range = everywhere } },
        HoldSudoku = { GestureRange:new{ ges = "hold", range = everywhere } },
    }
    if Device:hasKeys() then
        self.key_events = { Back = { { Device.input.group.Back } } }
    end
end

function SudokuScreen:measure()
    local w, h = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = w, h = h }
    self.scale = math.min(w / PAGE_W, h / PAGE_H)
    self.left = math.floor((w - PAGE_W * self.scale) / 2)
    self.top = math.floor((h - PAGE_H * self.scale) / 2)
end

function SudokuScreen:onScreenResize()
    self:measure()
    UIManager:setDirty(self, "full")
end
SudokuScreen.onSetDimensions = SudokuScreen.onScreenResize

function SudokuScreen:onCloseWidget()
    self:pauseClock()
    self:saveGame()
    UIManager:unschedule(self.tick)
    instance = nil
    API.changed()
end

function SudokuScreen:onBack()
    if self.view == "home" then
        UIManager:close(self, "full")
    else
        self:goHome()
    end
    return true
end

-- ---------- time ----------

function SudokuScreen:startClock()
    if self.view ~= "game" or self.started or self.paused then return end
    self.started = os.time()
end

function SudokuScreen:pauseClock()
    if self.started then
        self.game.elapsed = self:elapsed()
        self.started = nil
    end
end

function SudokuScreen:elapsed()
    local running = self.started and math.max(0, os.time() - self.started) or 0
    return self.game.elapsed + running
end

-- Both clocks show minutes and change together, when the time of day does, so
-- the screen only updates once a minute.
function SudokuScreen:scheduleTick()
    UIManager:unschedule(self.tick)
    UIManager:scheduleIn(60 - os.time() % 60, self.tick)
end

function SudokuScreen:onMinute()
    self:saveGame()
    self:readStatus()
    self:refreshStatus()
    self:scheduleTick()
end

-- What the status line shows. Kept, so that it only changes on screen together
-- with a refresh of that part.
function SudokuScreen:readStatus()
    local status = { time = datetime.secondsToHour(os.time(), G_reader_settings:isTrue("twelve_hour_clock")) }
    if Device:hasBattery() then
        local powerd = Device:getPowerDevice()
        local percent = powerd:getCapacity()
        status.battery = percent > 0 and percent or nil -- 0 means it can't be read
        status.charging = powerd:isCharging() or powerd:isCharged()
    end
    self.status = status
end

-- The result has no title row to show it in.
function SudokuScreen:refreshStatus()
    if self.view ~= "result" then self:redraw("bar") end
end

function SudokuScreen:onCharging()
    if self.asleep then return end
    self:readStatus()
    self:refreshStatus()
end
SudokuScreen.onNotCharging = SudokuScreen.onCharging

function SudokuScreen:saveGame()
    if self.view ~= "game" or not self.game then return end
    if self.started then
        self.game.elapsed = self:elapsed()
        self.started = os.time()
    end
    self.store:save(self.game)
end

function SudokuScreen:onSuspend()
    self.asleep = true
    UIManager:unschedule(self.tick)
    self:pauseClock()
    self:saveGame()
end

function SudokuScreen:onResume()
    self.asleep = false
    self:startClock()
    self:readStatus()
    self:scheduleTick()
    -- It may be a new day.
    if self.view == "home" then
        self.store:prune()
        self:redraw()
    else
        self:refreshStatus()
    end
end

function SudokuScreen:onFlushSettings()
    self:saveGame()
end

-- ---------- refreshing ----------

-- part: nil for the whole screen, "bar" for the title row with the time and
-- battery (in a game also the lives), or in a game "play" for everything below it
function SudokuScreen:redraw(part, mode)
    UIManager:setDirty(self, function()
        return mode or "ui", part and self.regions and self.regions[part] or self.dimen
    end)
end

function SudokuScreen:show(view)
    self.view = view
    self.hits = {}
    self.regions = nil
    self.updates = 0
    self:readStatus()
    UIManager:setDirty(self, "full")
end

function SudokuScreen:refreshPlay(lost_life)
    self.updates = self.updates + 1
    if self.updates >= FLASH_EVERY then
        self.updates = 0
        self:redraw(nil, "full")
    else
        self:redraw(not lost_life and "play" or nil)
    end
end

-- ---------- input ----------

function SudokuScreen:P(v) return math.floor(v * self.scale + 0.5) end

-- Registers a touch area, in screen pixels.
function SudokuScreen:hit(x, y, w, h, tap, hold)
    table.insert(self.hits, { x = x, y = y, w = w, h = h, tap = tap, hold = hold })
end

function SudokuScreen:dispatch(ges, kind)
    for i = #self.hits, 1, -1 do
        local h = self.hits[i]
        if ges.pos.x >= h.x and ges.pos.x < h.x + h.w and ges.pos.y >= h.y and ges.pos.y < h.y + h.h then
            local fn = kind == "hold" and h.hold or h.tap
            if fn then fn() end
            return true
        end
    end
    return true
end

function SudokuScreen:onTapSudoku(_arg, ges) return self:dispatch(ges, "tap") end
function SudokuScreen:onHoldSudoku(_arg, ges) return self:dispatch(ges, "hold") end

-- ---------- moving around ----------

function SudokuScreen:goHome()
    self:pauseClock()
    self:saveGame()
    self.game = nil
    self.store:prune()
    self:show("home")
end

function SudokuScreen:play(game)
    self.game = game
    self.selected, self.just = nil, nil
    self.noting = false
    self.paused = false     -- the board is hidden and the clock stands still
    self.asking = false     -- the hint panel is open
    self.marks = nil        -- impossible notes found by a check: cell -> bitmask
    self.message = nil
    local hint = game.hint_step
    if hint and hint.show_cell then self.selected = hint.cell end
    self:show("game")
    self:startClock()
end

function SudokuScreen:tapDaily(mode)
    local result = self.store:dailyResult(mode)
    if result and result.solved then
        self.toast = mode
        return self:redraw()
    end
    self:play(self.store:openDaily(mode))
end

function SudokuScreen:tapFree(mode)
    if not self.store:savedGame("free:" .. mode) then
        return self:play(self.store:openFree(mode))
    end
    local dialog
    local function choose(fresh)
        return function()
            UIManager:close(dialog)
            self:play(self.store:openFree(mode, fresh))
        end
    end
    dialog = ButtonDialog:new{
        title = T(_("%1: you have an unfinished puzzle"), MODE_NAMES[mode]),
        title_align = "center",
        buttons = {
            { { text = _("Continue it"), callback = choose(false) } },
            { { text = _("Start a new one"), callback = choose(true) } },
        },
    }
    UIManager:show(dialog)
end

-- ---------- playing ----------

local PATTERNS = {
    locked = _("A number locked to one line of a box clears the way."),
    pair = _("Look for a pair nearby first."),
    triple = _("Look for a triple nearby first."),
    xwing = _("It takes an X-wing first."),
    wing = _("It takes an XY-wing first."),
    swordfish = _("It takes a swordfish first."),
}

-- What the open hint says. It stays on screen until it's used.
function SudokuScreen:hintText(step)
    if step.show_number and step.show_cell then
        return T(_("The %1 goes in the green cell."), step.digit)
    elseif step.show_number then
        return T(_("You can place a %1 now."), step.digit)
    end
    local where = {
        box = _("One number can only go here in this box."),
        row = _("One number can only go here in this row."),
        col = _("One number can only go here in this column."),
        cell = _("Only one number still fits here."),
    }
    local text = where[step.why] or _("Solve this one next.")
    if step.technique then text = text .. " " .. PATTERNS[step.technique] end
    return text
end

local function livesLeft(n)
    return n == 1 and _("1 life left.") or T(_("%1 lives left."), n)
end

function SudokuScreen:select(c)
    self.just = nil
    self.asking = false
    self.selected = c
    self.message = nil
    self:refreshPlay()
end

function SudokuScreen:enter(d, as_note)
    local g, c = self.game, self.selected
    if not c then
        self.message = { text = _("Tap a cell first, then a number.") }
        return self:refreshPlay()
    end
    if g:value(c) then return end
    if as_note then
        if not g:toggleNote(c, d) then return end
        self.just = nil
        self:unmark(c, d)
        return self:refreshPlay()
    end
    local result = g:place(c, d)
    if not result then return end
    self.just = result
    self.marks = nil
    if result == "wrong" then
        self.message = { text = T(_("%1 doesn't go here."), d) .. " " .. livesLeft(g.lives), color = "red" }
    else
        self.message = nil
    end
    self:afterMove(result == "wrong")
end

function SudokuScreen:setPaused(paused)
    self.paused = paused
    if paused then
        self:pauseClock()
        self:saveGame()
    else
        self:startClock()
    end
    -- Flash when hiding the board, or its ghost would still be readable.
    self:redraw(nil, paused and "full" or "ui")
end

function SudokuScreen:erase()
    if self.selected and self.game:erase(self.selected) then
        self.just = nil
        self.message = nil
        if self.marks then self.marks[self.selected] = nil end
        self:refreshPlay()
    end
end

-- A marked note that was tapped is dealt with.
function SudokuScreen:unmark(c, d)
    local m = self.marks and self.marks[c]
    if m then self.marks[c] = bit.band(m, bit.bnot(bit.lshift(1, d - 1))) end
end

function SudokuScreen:askHint(open)
    self.asking = open
    self.message = nil
    self:refreshPlay()
end

function SudokuScreen:hint(kind)
    local g = self.game
    if not g:hint(kind) then
        self.message = { text = _("Not on your last life: it would end the puzzle."), color = "red" }
        return self:refreshPlay()
    end
    self.asking = false
    self.just = nil
    self.marks = nil
    self.message = nil
    -- Only the number: clear the selection, so every one of them stands out.
    self.selected = g.hint_step.show_cell and g.hint_step.cell or nil
    self:afterMove(true)
end

function SudokuScreen:checkNotes()
    local bad, count = self.game:checkNotes()
    self.asking = false
    if not bad then
        self.message = { text = _("You have no notes to check yet.") }
    elseif count == 0 then
        self.message = { text = _("No impossible notes."), color = "green" }
    else
        self.marks = bad
        self.selected, self.just = nil, nil
        self.message = { text = count == 1 and _("1 note can't be right: its number is already in that row, column or box.")
            or T(_("%1 notes can't be right: their numbers are already in that row, column or box."), count), color = "red" }
    end
    self:saveGame()
    self:refreshPlay()
end

function SudokuScreen:afterMove(lost_life)
    local g = self.game
    if g:isSolved() or g:isLost() then
        self:pauseClock()
        self.result = self.store:finish(g)
        return self:show("result")
    end
    -- Lives are written down at once, the rest when leaving or falling asleep.
    if lost_life then self:saveGame() end
    self:refreshPlay(lost_life)
end

-- ---------- shared drawing ----------

function SudokuScreen:label(str, x, y, size, weight, color, align, max_w)
    return self.canvas:text(str, self.left + self:P(x), self.top + self:P(y), self:P(size), weight, color,
        align, max_w and self:P(max_w))
end

function SudokuScreen:line(x, y, w, color)
    self.canvas:rect(self.left + self:P(x), self.top + self:P(y), self:P(w), math.max(1, self:P(1)), color or "hair")
end

-- style: "solid", "outline", "on" (a switched-on toggle), "off" (not available)
function SudokuScreen:button(str, x, y, w, h, style, tap, size)
    local cv = self.canvas
    local px, py, pw, ph = self.left + self:P(x), self.top + self:P(y), self:P(w), self:P(h)
    local fg = "ink"
    if style == "solid" then
        cv:round(px, py, pw, ph, self:P(8), "ink")
        fg = "white"
    elseif style == "on" then
        cv:outline(px, py, pw, ph, self:P(8), self:P(2), "ink", "amber")
    elseif style == "off" then
        cv:outline(px, py, pw, ph, self:P(8), self:P(1), "hair")
        fg = "off"
    else
        cv:outline(px, py, pw, ph, self:P(8), self:P(1.5), "ink")
    end
    cv:text(str, px + pw / 2, py + ph / 2, self:P(size or 20), "bold", fg, "center", pw - self:P(16))
    if tap then self:hit(px, py, pw, ph, tap) end
end

function SudokuScreen:header(title)
    self.canvas:chevron(self.left + self:P(MARGIN), self.top + self:P(28), self:P(13), self:P(24), self:P(4), "left", "ink")
    self:label(title, MARGIN + 34, 40, 28, "serif")
    self:hit(self.left, self.top, self:P(330), self:P(70), function() self:onBack() end)
end

-- The minutes played, as the button that pauses and goes on. right: its right edge.
function SudokuScreen:pauseButton(right)
    local cv = self.canvas
    local str = T(_("%1 min"), math.floor(self:elapsed() / 60))
    local w = cv:width(str, self:P(17), "regular") / self.scale + 42
    local x, h = right - w, 34
    cv:outline(self.left + self:P(x), self.top + self:P(40 - h / 2), self:P(w), self:P(h), self:P(8), self:P(1.5), "ink")
    local ix, iy, ih = self.left + self:P(x + 11), self.top + self:P(33), self:P(14)
    if self.paused then
        cv:play(ix, iy, self:P(12), ih, "ink")
    else
        cv:rect(ix, iy, self:P(4), ih, "ink")
        cv:rect(ix + self:P(7), iy, self:P(4), ih, "ink")
    end
    self:label(str, right - 11, 40, 17, "regular", "ink", "right")
    self:hit(self.left + self:P(x - 8), self.top, self:P(w + 14), self:P(70), function() self:setPaused(not self.paused) end)
end

-- Four bars, filled up to the difficulty.
function SudokuScreen:levelBars(x, y, level)
    for i = 1, 4 do
        local h = 6 + i * 5
        self.canvas:rect(self.left + self:P(x + (i - 1) * 8), self.top + self:P(y + 26 - h), self:P(6), self:P(h),
            i <= level and "blue" or "hair")
    end
end

-- align: "left" (x is the left edge), "center" or "right"
function SudokuScreen:hearts(x, y, size, gap, lives, max, align)
    local px, ps, pg = self.left + self:P(x), self:P(size), self:P(gap)
    local w = self.canvas:livesWidth(ps, pg, max)
    if align == "right" then px = px - w elseif align == "center" then px = px - math.floor(w / 2) end
    self.canvas:lives(px, self.top + self:P(y), ps, pg, lives, max)
    return w / self.scale
end

-- Time and battery, small and grey, at the top in the middle. The battery ends
-- where the Close button starts, so nothing in the title row can touch them.
function SudokuScreen:paintStatus()
    local cv, st = self.canvas, self.status
    local y, size, gap, bw, h = TITLE_TOP - 6, 15, 9, 22, self:P(12)
    local time_w = cv:width(st.time, self:P(size)) / self.scale
    local w = time_w + (st.battery and gap + bw or 0)
    local x = (PAGE_W - w) / 2
    self:label(st.time, x, y, size, "regular", "text2")
    if not st.battery then return end
    local low = st.battery <= BATTERY_LOW and not st.charging
    cv:battery(self.left + self:P(x + time_w + gap), self.top + self:P(TITLE_TOP) - h, self:P(bw), h,
        math.max(1, self:P(1)), st.battery, low and "red" or "text2", st.charging)
end

-- ---------- home ----------

function SudokuScreen:paintHome()
    local cv, store = self.canvas, self.store
    local today = store:today()
    local right = PAGE_W - MARGIN

    self:label(_("Sudoku"), MARGIN, 44, 36, "serif")
    self:paintStatus()
    self:button(_("Close"), right - 88, TITLE_TOP, 88, 44, "outline", function() self:onBack() end, 18)

    -- Streak: the number, and this week day by day.
    local streak, done = store:streak()
    local w = self:label(tostring(streak), MARGIN, 124, 60, "serif", streak > 0 and "ink" or "off")
    local tx = MARGIN + w / self.scale + 14
    self:label(streak == 1 and _("day in a row") or _("days in a row"), tx, 113, 19, "bold")
    self:label(done and _("Today is done") or streak > 0 and _("Solve one today to keep it") or _("Solve one to start a streak"),
        tx, 138, 16, "regular", "text2", nil, 330 - tx)
    local names = { _("M"), _("T"), _("W"), _("T"), _("F"), _("S"), _("S") }
    local monday = today - Store.weekday(today) + 1
    for i = 0, 6 do
        local day, x = monday + i, right - 7 * 36 + i * 36
        local px, py, size = self.left + self:P(x + 4), self.top + self:P(118), self:P(28)
        self:label(names[i + 1], x + 18, 101, 14, day == today and "bold" or "regular", day == today and "ink" or "text2", "center")
        if store.days[day] then
            cv:round(px, py, size, size, self:P(14), "good")
            cv:tick(px + self:P(7), py + self:P(6), self:P(14), "green")
        else
            cv:outline(px, py, size, size, self:P(14), self:P(day == today and 2 or 1), day == today and "ink" or "line")
        end
    end

    -- Today's four puzzles.
    local y = 192
    self:label(_("Today's puzzles"), MARGIN, y, 21, "bold")
    self:label(longDate(today, true), right, y, 16, "regular", "text2", "right")
    y = y + 20
    local old = store:leftover()
    local row = old and 70 or 81
    for i, mode in ipairs(Store.MODES) do
        local result = store:dailyResult(mode, today)
        local saved = store.games["daily:" .. today .. ":" .. mode]
        local cy = y + row / 2
        self:line(MARGIN, y, INNER, "line")
        self:levelBars(MARGIN + 2, cy - 14, i)
        self:label(MODE_NAMES[mode], MARGIN + 50, cy, 23, "bold")
        if result and result.solved then
            if self.toast == mode then
                self:label(_("Done. A new one comes tomorrow"), right, cy, 16, "regular", "text2", "right")
            else
                self:label(clock(result.time), right, cy, 21, "bold", "ink", "right")
                local w = self:hearts(right - 104, cy - 9, 18, 5, result.lives, result.max_lives, "right")
                self:label(result.perfect and _("Perfect") or _("Solved"), right - 122 - w, cy, 18, "bold", "green", "right")
            end
        elseif saved then
            self:label(clock(saved.elapsed), right - 112, cy, 17, "regular", "text2", "right")
            self:hearts(right - 182, cy - 9, 18, 5, saved.lives, saved.max_lives or 3, "right")
            self:button(_("Continue"), right - 100, cy - 21, 100, 42, "solid", nil, 17)
        elseif result then
            self:label(_("Out of lives"), right - 112, cy, 17, "regular", "red", "right")
            self:button(_("Try again"), right - 100, cy - 21, 100, 42, "outline", nil, 17)
        else
            self:button(_("Play"), right - 100, cy - 21, 100, 42, "outline", nil, 17)
        end
        self:hit(self.left, self.top + self:P(y), self:P(PAGE_W), self:P(row), function() self:tapDaily(mode) end)
        y = y + row
    end
    self:line(MARGIN, y, INNER, "line")

    if old then
        self:label(T(_("Yesterday's %1 is unfinished"), MODE_NAMES[old.mode]), MARGIN, y + 31, 17, "regular", "text2")
        self:button(_("Finish it"), right - 100, y + 10, 100, 42, "outline", function()
            self:play(store:openDaily(old.mode, old.day))
        end, 17)
    end

    -- As many as you like.
    y = 580
    self:label(_("Free play"), MARGIN, y, 21, "bold")
    self:label(_("as many as you like"), right, y, 16, "regular", "text2", "right")
    local bw = (INNER - 3 * 12) / 4
    for i, mode in ipairs(Store.MODES) do
        local saved = store.games["free:" .. mode]
        self:button(MODE_NAMES[mode], MARGIN + (i - 1) * (bw + 12), y + 22, bw, 52, saved and "solid" or "outline",
            function() self:tapFree(mode) end, 19)
    end

    -- More lives leave room for more hints.
    y = 694
    self:label(_("Lives"), MARGIN, y + 16, 21, "bold")
    self:label(_("for new puzzles"), MARGIN, y + 37, 14, "regular", "text2")
    local lw = (INNER - 140 - 2 * 12) / 3
    for i, lives in ipairs(Store.LIVES) do
        self:button(tostring(lives), MARGIN + 140 + (i - 1) * (lw + 12), y, lw, 46,
            store.prefs.lives == lives and "on" or "outline", function()
                store:setLives(lives)
                self:redraw()
            end, 20)
    end

    local half = INNER / 2 - 6
    self:button(_("Statistics"), MARGIN, 766, half, 52, "outline", function() self:show("stats") end, 20)
    local left = store.prefs.left_handed
    self:button(left and _("Left-handed") or _("Right-handed"), right - half, 766, half, 52, "outline", function()
        store:setLeftHanded(not left)
        self:redraw()
    end, 20)
    self.toast = nil
end

-- ---------- game ----------

function SudokuScreen:gameTitle(g)
    if g.kind ~= "daily" then return _("Free play") end
    return g.day == self.store:today() and _("Today's puzzle") or longDate(g.day)
end

function SudokuScreen:paintGame()
    local cv, g = self.canvas, self.game
    local right = PAGE_W - MARGIN

    self:header(MODE_NAMES[g.mode])
    local heart = g.max_lives == 5 and 20 or 26
    local hearts_w = self:hearts(right, 40 - heart / 2, heart, g.max_lives == 5 and 4 or 5, g.lives, g.max_lives, "right")
    self:pauseButton(right - hearts_w - 14)
    self:paintStatus()

    -- Board
    local cell = self:P(63)
    local thick, thin = math.max(2, self:P(2)), math.max(1, self:P(0.75))
    local size = cell * 9
    local bx = math.floor((self.dimen.w - size) / 2)
    local by = self.top + self:P(74)
    local bar_h = self.top + self:P(70)
    self.regions = {
        bar = Geom:new{ x = 0, y = 0, w = self.dimen.w, h = bar_h },
        play = Geom:new{ x = 0, y = bar_h, w = self.dimen.w, h = self.dimen.h - bar_h },
    }
    if self.paused then return self:paintPaused(bx, by, size, thick) end
    local sel = self.selected
    local hint = g.hint_step
    local hint_cell = hint and hint.show_cell and hint.cell
    local hint_digit = hint and hint.show_number and hint.digit
    local digit = sel and g:shown(sel) or hint_digit
    -- Thin strokes lose their colour on colour e-ink. In black and white the
    -- weight is what tells your numbers from the given ones.
    local colorful = Screen:isColorEnabled()
    for c = 1, 81 do
        local x, y = bx + (Engine.COL[c] - 1) * cell, by + (Engine.ROW[c] - 1) * cell
        local value, wrong = g:value(c), g.wrong[c]
        local bg
        if c == sel then
            bg = self.just == "right" and "good" or wrong and "bad" or c == hint_cell and "good" or "amber"
        elseif wrong then bg = "bad"
        elseif c == hint_cell then bg = "good"
        elseif digit and value == digit then bg = "same"
        elseif sel and Engine.SEES[sel][c] then bg = "peer"
        end
        if bg then cv:rect(x, y, cell, cell, bg) end
        if value or wrong then
            local color = wrong and "red" or g:isGiven(c) and "ink" or g.hinted[c] and "green" or "blue"
            cv:text(tostring(value or wrong), x + cell / 2, y + cell / 2, self:P(39),
                (colorful or g:isGiven(c)) and "bold" or "regular", color, "center")
        elseif g.notes[c] then
            local step = cell / 3.3
            for d = 1, 9 do
                if g:hasNote(c, d) then
                    local nx = x + cell / 2 + ((d - 1) % 3 - 1) * step
                    local ny = y + cell / 2 + (math.floor((d - 1) / 3) - 1) * step
                    local match = d == digit
                    local bad = self.marks and bit.band(self.marks[c] or 0, bit.lshift(1, d - 1)) ~= 0
                    if match or bad then
                        local s = math.floor(step)
                        cv:rect(math.floor(nx - s / 2), math.floor(ny - s / 2), s, s, bad and "bad" or "same")
                    end
                    cv:text(tostring(d), nx, ny, self:P(16.5), (match or bad) and "bold" or "regular",
                        bad and "red" or match and "blue" or "text2", "center")
                end
            end
        end
        self:hit(x, y, cell, cell, function() self:select(c) end)
    end
    for i = 1, 8 do
        if i % 3 ~= 0 then
            cv:rect(bx + i * cell, by, thin, size, "line")
            cv:rect(bx, by + i * cell, size, thin, "line")
        end
    end
    for i = 0, 3 do
        cv:rect(bx + i * 3 * cell - math.floor(thick / 2), by - math.floor(thick / 2), thick, size + thick, "ink")
        cv:rect(bx - math.floor(thick / 2), by + i * 3 * cell - math.floor(thick / 2), size + thick, thick, "ink")
    end
    if sel then
        cv:frame(bx + (Engine.COL[sel] - 1) * cell, by + (Engine.ROW[sel] - 1) * cell, cell + thin, cell + thin, self:P(2.5), "ink")
    end

    -- One line of feedback
    local msg = self.message
    if not msg and self.asking then msg = { text = _("What would help?") } end
    if not msg and hint then msg = { text = self:hintText(hint), color = "green" } end
    if msg then
        local lines = cv:wrap(msg.text, self:P(17), "bold", self:P(INNER + 10))
        for i, str in ipairs(lines) do
            self:label(str, PAGE_W / 2, 673 + (i - 1 - (#lines - 1) / 2) * 23, 17, "bold", msg.color or "ink", "center")
        end
    end

    if self.asking then return self:paintHintPanel() end

    -- Number keys, one under each column of the board
    local ky, kh = self.top + self:P(701), self:P(70)
    for d = 1, 9 do
        local x, left = bx + (d - 1) * cell, g:remaining(d)
        local kx, kw = x + self:P(2.5), cell - self:P(5)
        local active = self.noting and sel and not g:value(sel) and g:hasNote(sel, d)
        cv:outline(kx, ky, kw, kh, self:P(8), self:P(left > 0 and 1.5 or 1), left > 0 and "ink" or "hair",
            d == hint_digit and "good" or active and "amber" or "white")
        if left > 0 then
            cv:text(tostring(d), x + cell / 2, ky + self:P(28), self:P(self.noting and 25 or 35), "bold",
                self.noting and "text2" or "blue", "center")
            cv:text(tostring(left), x + cell / 2, ky + self:P(57), self:P(14), "regular", "text2", "center")
            self:hit(x, ky, cell, kh, function() self:enter(d, self.noting) end, function() self:enter(d, not self.noting) end)
        else
            cv:tick(x + cell / 2 - self:P(10), ky + self:P(24), self:P(20), "green")
        end
    end

    -- Actions, with the notes under the hand that plays
    local bw = (567 - 2 * 10) / 3
    local x0 = (PAGE_W - 567) / 2
    local notes_x, hint_x = x0 + 2 * (bw + 10), x0
    if self.store.prefs.left_handed then notes_x, hint_x = hint_x, notes_x end
    self:button(self.noting and _("Notes: on") or _("Notes: off"), notes_x, 780, bw, 48, self.noting and "on" or "outline", function()
        self.noting = not self.noting
        self:refreshPlay()
    end)
    local can_erase = sel and (g.wrong[sel] or g.notes[sel])
    self:button(_("Erase"), x0 + bw + 10, 780, bw, 48, can_erase and "outline" or "off", function() self:erase() end)
    self:button(_("Hint"), hint_x, 780, bw, 48, "outline", function() self:askHint(true) end)
end

-- An empty board with nothing of the puzzle on it. Tapping it goes on.
function SudokuScreen:paintPaused(bx, by, size, thick)
    local cv = self.canvas
    local mid = PAGE_W / 2
    local go_on = function() self:setPaused(false) end
    for i = 1, 2 do
        cv:rect(bx + math.floor(i * size / 3), by, thick, size, "hair")
        cv:rect(bx, by + math.floor(i * size / 3), size, thick, "hair")
    end
    cv:frame(bx, by, size, size, thick, "ink")
    self:label(_("Paused"), mid, 344, 44, "serif", "ink", "center", 176)
    self:label(clock(self:elapsed()), mid, 386, 21, "regular", "text2", "center")
    self:label(self:gameTitle(self.game), mid, 414, 17, "regular", "text2", "center", 176)
    self:hit(bx, by, size, size, go_on)
    self:button(_("Continue"), MARGIN, 732, INNER / 2 - 7, 60, "solid", go_on, 21)
    self:button(_("Home"), MARGIN + INNER / 2 + 7, 732, INNER / 2 - 7, 60, "outline", function() self:goHome() end, 21)
end

-- Takes the place of the number keys. Every choice says what it costs.
function SudokuScreen:paintHintPanel()
    local g = self.game
    local hint = g.hint_step or {}
    local w, h = 278, 60
    local x1, x2, y1, y2 = (PAGE_W - 567) / 2, PAGE_W / 2 + 5.5, 700, 768
    local function option(x, y, title, price, style, tap)
        self:button("", x, y, w, h, style, tap)
        local color = style == "off" and "off" or "ink"
        self:label(title, x + w / 2, y + (price and 21 or h / 2), 20, "bold", color, "center", w - 16)
        if price then
            self:label(price, x + w / 2, y + 43, 15, "regular", style == "off" and "off" or "text2", "center", w - 16)
        end
    end
    local function half(x, kind, title, shown)
        if shown then 
            return option(x, y1, title, _("already shown"), "off", function() self:askHint(false) end)
        end
        option(x, y1, title, g:canHint() and _("1 life") or _("not on your last life"),
            g:canHint() and "outline" or "off", function() self:hint(kind) end)
    end
    half(x1, "number", hint.show_cell and _("And which number?") or _("Which number?"), hint.show_number)
    half(x2, "cell", hint.show_number and _("And which cell?") or _("Which cell?"), hint.show_cell)
    -- Back goes where Hint was, so that a double tap there does no harm.
    local check_x, back_x = x2, x1
    if self.store.prefs.left_handed then check_x, back_x = x1, x2 end
    option(check_x, y2, _("Check my notes"),
        g:isPerfect() and _("no life, but not Perfect") or g.checked and _("free") or _("no life, counts as a slip"),
        "outline", function() self:checkNotes() end)
    option(back_x, y2, _("Back"), nil, "outline", function() self:askHint(false) end)
end

-- ---------- result ----------

local SLIPS = { _("perfect"), _("1 slip"), _("2 slips"), _("3+ slips") }

function SudokuScreen:nextDaily()
    for _i, mode in ipairs(Store.MODES) do
        local result = self.store:dailyResult(mode)
        if not (result and result.solved) then return mode end
    end
end

function SudokuScreen:paintResult()
    local cv, g, res = self.canvas, self.game, self.result
    local mid, right = PAGE_W / 2, PAGE_W - MARGIN
    local solved = g:isSolved()
    local title = not solved and _("Out of lives") or g:isPerfect() and _("Perfect") or _("Solved")

    if solved and g:isPerfect() then
        local w = cv:width(title, self:P(64), "serif") + self:P(72)
        cv:round(math.floor((self.dimen.w - w) / 2), self.top + self:P(40), w, self:P(98), self:P(49), "amber")
    end
    self:label(title, mid, 89, 64, "serif", "ink", "center", INNER)
    self:label(MODE_NAMES[g.mode] .. ", " .. self:gameTitle(g):lower(), mid, 163, 20, "regular", "text2", "center")
    self:hearts(mid, 187, 36, 8, g.lives, g.max_lives, "center")

    -- The finished board, one colour per number.
    local cell = self:P(33)
    local size = cell * 9
    local bx, by = math.floor((self.dimen.w - size) / 2), self.top + self:P(244)
    local gap = math.max(1, self:P(1))
    for c = 1, 81 do
        local x, y = bx + (Engine.COL[c] - 1) * cell, by + (Engine.ROW[c] - 1) * cell
        local v = g:value(c)
        if v then
            cv:rect(x + gap, y + gap, cell - gap, cell - gap, cv.DIGIT_COLORS[v])
            cv:text(tostring(v), x + cell / 2, y + cell / 2, self:P(19), g:isGiven(c) and "bold" or "regular", "ink", "center")
        end
    end
    for i = 0, 3 do
        cv:rect(bx + i * 3 * cell, by, self:P(1.5), size, "ink")
        cv:rect(bx, by + i * 3 * cell, size + self:P(1.5), self:P(1.5), "ink")
    end

    -- Three facts
    local facts
    if solved then
        facts = {
            { clock(g.elapsed), _("your time") },
            { res.best and clock(res.best) or "–", T(_("your best, %1"), SLIPS[res.class]) },
            { tostring(res.streak), res.streak == 1 and _("day in a row") or _("days in a row") },
        }
    else
        facts = {
            { clock(g.elapsed), _("your time") },
            { g:countFilled() .. "/81", _("cells filled") },
            { tostring(res.streak), res.streak == 1 and _("day in a row") or _("days in a row") },
        }
    end
    for i, f in ipairs(facts) do
        local x = MARGIN + INNER * (i - 0.5) / 3
        self:label(f[1], x, 583, 34, "bold", "ink", "center", INNER / 3 - 8)
        self:label(f[2], x, 616, 17, "regular", "text2", "center", INNER / 3 - 8)
    end

    local note
    if res.record then
        note = res.class == 1 and T(_("New record: your fastest perfect %1"), MODE_NAMES[g.mode])
            or T(_("New record: your fastest %1 with %2"), MODE_NAMES[g.mode], SLIPS[res.class])
    elseif not solved then
        note = _("You can try the same puzzle again. It still counts for your streak, but not for records.")
    elseif g.attempt > 1 then
        note = _("Counts for your streak. Records need a first try.")
    elseif res.first_today then
        note = _("Today is done. See you tomorrow!")
    end
    if note then
        for i, str in ipairs(cv:wrap(note, self:P(18), "bold", self:P(INNER))) do
            self:label(str, mid, 660 + (i - 1) * 25, 18, "bold", res.record and "green" or "ink", "center")
        end
    end

    local first, action
    if not solved then
        first, action = _("Try again"), function() self:play(self.store:retry(g)) end
    elseif g.kind == "free" then
        first, action = T(_("Another %1"), MODE_NAMES[g.mode]), function() self:play(self.store:openFree(g.mode)) end
    else
        local mode = self:nextDaily()
        if mode then first, action = T(_("Play %1"), MODE_NAMES[mode]), function() self:play(self.store:openDaily(mode)) end end
    end
    if first then
        self:button(first, MARGIN, 732, INNER / 2 - 7, 60, "solid", action, 21)
        self:button(_("Home"), right - INNER / 2 + 7, 732, INNER / 2 - 7, 60, "outline", function() self:goHome() end, 21)
    else
        self:button(_("Home"), MARGIN, 732, INNER, 60, "solid", function() self:goHome() end, 21)
    end
end

-- ---------- statistics ----------

function SudokuScreen:paintStats()
    local cv, store = self.canvas, self.store
    local right = PAGE_W - MARGIN
    self:header(_("Statistics"))
    self:paintStatus()

    local totals = store:totals()
    local facts = {
        { totals.solved, _("solved") }, { totals.perfect, _("perfect") },
        { (store:streak()), _("day streak") }, { store:bestStreak(), _("best streak") },
    }
    for i, f in ipairs(facts) do
        local x = MARGIN + INNER * (i - 0.5) / 4
        self:label(tostring(f[1]), x, 112, 42, "serif", "ink", "center", INNER / 4 - 8)
        self:label(f[2], x, 148, 17, "regular", "text2", "center", INNER / 4 - 8)
    end

    -- Records, by what went wrong
    local y = 204
    self:label(_("Fastest times"), MARGIN, y, 21, "bold")
    local cols = { 300, 402, 502, right }
    for class, x in ipairs(cols) do
        self:label(SLIPS[class], x, y, 16, class == 1 and "bold" or "regular", class == 1 and "blue" or "text2", "right")
    end
    for _i, mode in ipairs(Store.MODES) do
        y = y + 41
        self:line(MARGIN, y - 20.5, INNER, "line")
        self:label(MODE_NAMES[mode], MARGIN, y, 19, "regular")
        for class, x in ipairs(cols) do
            local best = store.stats[mode].fastest[class]
            self:label(best and clock(best) or "–", x, y, 20, best and "bold" or "regular",
                not best and "off" or class == 1 and "blue" or "ink", "right")
        end
    end

    -- How it's going
    self:label(_("A slip is a lost life or a notes check."), MARGIN, y + 34, 15, "regular", "text2")
    y = y + 80
    self:label(_("First tries"), MARGIN, y, 21, "bold")
    local heads = { { 300, _("solved") }, { 440, _("perfect") }, { right, _("average") } }
    for _i, h in ipairs(heads) do self:label(h[2], h[1], y, 16, "regular", "text2", "right") end
    for _i, mode in ipairs(Store.MODES) do
        local t = store.stats[mode]
        y = y + 41
        self:line(MARGIN, y - 20.5, INNER, "line")
        self:label(MODE_NAMES[mode], MARGIN, y, 19, "regular")
        local none = t.played == 0
        local color = none and "off" or "ink"
        self:label(none and "–" or T(_("%1 of %2"), t.solved, t.played), 300, y, 19, "regular", color, "right")
        self:label(none and "–" or tostring(t.perfect), 440, y, 19, "regular", color, "right")
        self:label(t.timed > 0 and clock(t.time / t.timed) or "–", right, y, 19, "regular", t.timed > 0 and "ink" or "off", "right")
    end

    -- Half a year of days, one column per week
    y = y + 54
    self:label(_("Last 26 weeks"), MARGIN, y, 21, "bold")
    local today = store:today()
    local start = today - Store.weekday(today) + 1 - 25 * 7
    local step = INNER / 26
    for i = 0, 26 * 7 - 1 do
        local day = start + i
        if day <= today then
            local px = self.left + self:P(MARGIN + math.floor(i / 7) * step)
            local py = self.top + self:P(y + 22 + (i % 7) * 17)
            local n = store.days[day] or 0
            cv:rect(px, py, self:P(step - 3), self:P(14), n == 0 and "peer" or n == 1 and "good" or "green")
        end
    end
end

-- ---------- painting ----------

function SudokuScreen:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self.canvas:start(bb)
    self.hits = {}
    bb:paintRectRGB32(x, y, self.dimen.w, self.dimen.h, self.canvas:color("white"))
    self.regions = { bar = Geom:new{ x = 0, y = 0, w = self.dimen.w, h = self.top + self:P(70) } }
    if self.view == "game" then self:paintGame()
    elseif self.view == "result" then self:paintResult()
    elseif self.view == "stats" then self:paintStats()
    else self:paintHome() end
end

return SudokuScreen
