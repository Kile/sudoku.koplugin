--[[
Sudoku's data for other plugins: widgets, status bars, home screens.

    local ok, Sudoku = pcall(require, "sudoku_api")
    if ok then
        local s = Sudoku.status()
        print(s.streak.current, s.streak.today_done)
    end

This is the only file others should rely on. Fields may be added, but the ones
here keep their name and meaning for as long as Sudoku.version stays the same.
The save file (settings/sudoku.lua) is private and can change at any time.
]]
local Store = require("sudoku_store")
local logger = require("logger")
local _ = require("gettext")

local API = { version = 1 }

API.MODES = { "easy", "medium", "hard", "extreme" }
API.MODE_NAMES = {
    easy = _("Easy"), medium = _("Medium"), hard = _("Hard"), extreme = _("Extreme"),
}

local function isoDate(day) return os.date("%Y-%m-%d", Store.dayTime(day)) end

local function countFilled(game)
    local n = 0
    for c = 1, 81 do
        if game.puzzle:sub(c, c) ~= "0" or game.filled[c] then n = n + 1 end
    end
    return n
end

--[[ Everything there is to know, as a fresh table the caller may keep or change:

    date      "2026-12-29", the day this is about
    streak    { current, best, today_done }
    week      7 booleans, Monday first: was a puzzle solved that day
    weekday   today's place in it, 1 = Monday
    puzzles   today's four, easiest first: { mode, name, state, time, lives, max_lives, perfect }
              state: "new", "playing", "solved" or "lost"; time in seconds;
              time and lives are nil while "new"
    current   the unfinished puzzle played last, or nil:
              { mode, name, kind = "daily"|"free", date (daily only), time, lives, max_lives, filled (of 81) }
    next_mode the first of today's puzzles not solved yet, or nil
    totals    { solved, perfect }
    fastest   per mode: { perfect, one_slip, two_slips, more_slips }, seconds or nil
    days      "2026-12-29" -> puzzles solved that day (days without one are missing)
]]
function API.status()
    local store = Store.shared()
    local today = store:today()
    local streak, done = store:streak()
    local out = {
        date = isoDate(today),
        streak = { current = streak, best = store:bestStreak(), today_done = done },
        week = {}, weekday = Store.weekday(today),
        puzzles = {}, fastest = {}, days = {},
        totals = store:totals(),
    }
    for i = 1, 7 do out.week[i] = store.days[today - out.weekday + i] ~= nil end
    for i, mode in ipairs(API.MODES) do
        local p = { mode = mode, name = API.MODE_NAMES[mode], state = "new", perfect = false }
        local result = store:dailyResult(mode, today)
        local saved = store.games["daily:" .. today .. ":" .. mode]
        if result and result.solved then
            p.state, p.time, p.lives, p.max_lives = "solved", result.time, result.lives, result.max_lives
            p.perfect = result.perfect == true
        elseif saved then
            p.state, p.time, p.lives, p.max_lives = "playing", saved.elapsed, saved.lives, saved.max_lives or 3
        elseif result then
            p.state, p.time, p.lives, p.max_lives = "lost", result.time, result.lives, result.max_lives
        end
        if p.state ~= "solved" and not out.next_mode then out.next_mode = mode end
        out.puzzles[i] = p
        local f = store.stats[mode].fastest
        out.fastest[mode] = { perfect = f[1], one_slip = f[2], two_slips = f[3], more_slips = f[4] }
    end
    local game = store:lastPlayed()
    if game then
        out.current = {
            mode = game.mode, name = API.MODE_NAMES[game.mode], kind = game.kind,
            date = game.kind == "daily" and isoDate(game.day) or nil,
            time = game.elapsed, lives = game.lives, max_lives = game.max_lives or 3,
            filled = countFilled(game),
        }
    end
    for day, n in pairs(store.days) do out.days[isoDate(day)] = n end
    return out
end

-- Opens the game. what: nil for its home screen, "easy" ... "extreme" for that
-- one of today's puzzles, or "continue" for the unfinished puzzle played last
-- (without one, the next of today's). Lands on the home screen when there is
-- nothing left to play.
function API.open(what)
    require("sudoku_screen").open(what)
end

-- Calls fn() when the player leaves the game, the time to redraw. id is a name
-- of your own: registering it again replaces the old fn, nil removes it.
local listeners = {}
function API.onChange(id, fn) listeners[id] = fn end

function API.changed()
    for id, fn in pairs(listeners) do
        local ok, err = pcall(fn)
        if not ok then logger.warn("sudoku: listener", id, "failed:", err) end
    end
end

return API
