--[[
Everything that outlives one game: which puzzle belongs to which day, unfinished
games, the streak, and the records. Works on any object with KOReader's
LuaSettings methods (readSetting, saveSetting, flush).
]]
local Engine = require("sudoku_engine")
local Game = require("sudoku_game")

local Store = {}
Store.__index = Store

-- Lives to choose from.
Store.LIVES = { 3, 5, 10 }
Store.MODES = { "easy", "medium", "hard", "extreme" }
local MODE_NR = { easy = 1, medium = 2, hard = 3, extreme = 4 }

-- ---------- days ----------

-- Days since 1970-01-01 for a calendar date, whatever the time zone.
function Store.dayNumber(y, m, d)
    if m <= 2 then y, m = y - 1, m + 12 end
    return 365 * y + math.floor(y / 4) - math.floor(y / 100) + math.floor(y / 400)
        + math.floor((153 * (m - 3) + 2) / 5) + d - 719469
end

-- 1 = Monday ... 7 = Sunday
function Store.weekday(day) return (day + 3) % 7 + 1 end

-- A time safely inside that calendar day, for os.date.
function Store.dayTime(day)
    return os.time({ year = 1970, month = 1, day = 1 + day, hour = 12 })
end

-- ---------- store ----------

-- now: function returning the current time (replaced in tests)
function Store.new(settings, now)
    local s = setmetatable({ settings = settings, now = now or os.time }, Store)
    s.days = settings:readSetting("days", {})         -- day -> puzzles solved
    s.daily = settings:readSetting("daily", {})       -- "day:mode" -> result
    s.games = settings:readSetting("games", {})       -- key -> unfinished game
    s.stats = settings:readSetting("stats", {})       -- mode -> totals and records
    s.prefs = settings:readSetting("prefs", {})
    s.free_count = settings:readSetting("free_count", {})
    s.prefs.hint = nil -- from before hints were chosen in the game
    s.prefs.lives = s.prefs.lives or Game.DEFAULT_LIVES
    for _, mode in ipairs(Store.MODES) do
        s.stats[mode] = s.stats[mode] or {}
        local t = s.stats[mode]
        for _, k in ipairs({ "played", "solved", "perfect", "timed", "time" }) do t[k] = t[k] or 0 end
        -- Fastest time by slips: [1] perfect, [2] one, [3] two, [4] three or more.
        if not t.fastest then
            -- Before the number of lives could be chosen: by lives left out of 3.
            local old = t.best or {}
            t.fastest = { old[3], old[2], old[1] }
            t.best = nil
        end
    end
    return s
end

-- The one store everything in KOReader shares, so widgets see what the game sees.
local shared
function Store.shared()
    if not shared then
        local file = require("datastorage"):getSettingsDir() .. "/sudoku.lua"
        shared = Store.new(require("luasettings"):open(file))
    end
    return shared
end

function Store:today()
    local t = os.date("*t", self.now())
    return Store.dayNumber(t.year, t.month, t.day)
end

function Store:save(game)
    if game then
        game.played_at = self.now()
        self.games[game.key] = game
    end
    self.settings:flush()
end

-- For puzzles started from now on.
function Store:setLives(lives)
    self.prefs.lives = lives
    self:save()
end

function Store:setLeftHanded(left)
    self.prefs.left_handed = left
    self:save()
end

-- ---------- puzzles ----------

local function dailyKey(day, mode) return day .. ":" .. mode end

local function build(mode, index, seed)
    local bank = require("sudoku_puzzles")[mode] -- big, so only once a puzzle is needed
    local line = bank[index % #bank + 1]
    local puzzle = Engine.parse(line)
    local _, solution = Engine.solve(puzzle, 1)
    return Engine.transform(seed, puzzle, solution)
end

function Store:savedGame(key)
    local data = self.games[key]
    if data then return Game.restore(data) end
end

function Store:dailyResult(mode, day)
    local result = self.daily[dailyKey(day or self:today(), mode)]
    if result and not result.max_lives then
        result.max_lives = Game.DEFAULT_LIVES
        result.perfect = result.solved and result.lives == result.max_lives and result.attempt == 1
    end
    return result
end

-- The day's puzzle: an unfinished game if there is one, else a fresh start.
function Store:openDaily(mode, day)
    day = day or self:today()
    local key = "daily:" .. dailyKey(day, mode)
    local saved = self:savedGame(key)
    if saved then return saved end
    local puzzle, solution = build(mode, day * 7, day * 10 + MODE_NR[mode])
    local before = self:dailyResult(mode, day)
    return Game.new{
        key = key, kind = "daily", mode = mode, day = day,
        attempt = before and before.attempt + 1 or 1,
        lives = self.prefs.lives,
        puzzle = puzzle, solution = solution,
    }
end

function Store:openFree(mode, fresh)
    local key = "free:" .. mode
    if fresh then self.games[key] = nil end
    local saved = self:savedGame(key)
    if saved then return saved end
    local n = (self.free_count[mode] or self.now() % 1000) + 1
    self.free_count[mode] = n
    local puzzle, solution = build(mode, n, self.now() + n * 7919)
    return Game.new{ key = key, kind = "free", mode = mode, lives = self.prefs.lives,
        puzzle = puzzle, solution = solution }
end

-- The same puzzle again after running out of lives.
function Store:retry(game)
    return Game.new{
        key = game.key, kind = game.kind, mode = game.mode, day = game.day,
        attempt = game.attempt + 1,
        lives = self.prefs.lives,
        puzzle = Engine.parse(game.puzzle), solution = Engine.parse(game.solution),
    }
end

-- Yesterday's puzzle can still be finished; older ones are cleared away.
function Store:prune()
    local today = self:today()
    for key, g in pairs(self.games) do
        if type(g) ~= "table" or (g.kind == "daily" and (g.day or 0) < today - 1) then
            self.games[key] = nil
        end
    end
    for key in pairs(self.daily) do
        if (tonumber(key:match("^(%d+):")) or 0) < today - 31 then self.daily[key] = nil end
    end
end

-- Yesterday's unfinished puzzle with the most done, if any.
function Store:leftover()
    local best
    for _, g in pairs(self.games) do
        if g.kind == "daily" and g.day == self:today() - 1 and (not best or g.elapsed > best.elapsed) then
            best = g
        end
    end
    return best
end

-- The unfinished puzzle played last that can still be opened, if any.
function Store:lastPlayed()
    local best
    for _, g in pairs(self.games) do
        if (g.kind == "free" or (g.day or 0) >= self:today() - 1)
            and (not best or (g.played_at or 0) > (best.played_at or 0)) then
            best = g
        end
    end
    return best
end

-- ---------- finishing ----------

-- Books a finished game. Only the first attempt at a puzzle counts for records
-- and averages (after that you've seen it), any solve counts for the streak.
-- Returns { record = bool, streak = n, first_today = bool, best = seconds,
-- class = which of the fastest times it competes for }.
function Store:finish(game)
    local solved = game:isSolved()
    local t = self.stats[game.mode]
    local class = math.min(game:slips(), 3) + 1
    local out = { class = class }
    self.games[game.key] = nil

    if game.attempt == 1 then t.played = t.played + 1 end
    if solved then
        if game.attempt == 1 then
            t.timed = t.timed + 1
            t.time = t.time + game.elapsed
            local old = t.fastest[class]
            if not old or game.elapsed < old then
                t.fastest[class] = game.elapsed
                out.record = true
            end
            t.solved = t.solved + 1
        end
        if game:isPerfect() then t.perfect = t.perfect + 1 end
        out.best = t.fastest[class]

        local day = self:today()
        -- A daily finished shortly after midnight still belongs to its evening.
        if game.kind == "daily" and game.day == day - 1
            and tonumber(os.date("%H", self.now())) < 3 then
            day = game.day
        end
        out.first_today = not self.days[day]
        self.days[day] = (self.days[day] or 0) + 1
    end
    if game.kind == "daily" then
        self.daily[dailyKey(game.day, game.mode)] = {
            solved = solved, time = game.elapsed, lives = game.lives, attempt = game.attempt,
            max_lives = game.max_lives, perfect = solved and game:isPerfect(),
        }
    end
    out.streak = self:streak()
    self:save()
    return out
end

-- ---------- streak ----------

-- Days in a row with at least one solved puzzle. Today only breaks it once
-- it's over. Second value: whether today is already in.
function Store:streak()
    local today = self:today()
    local done = self.days[today] ~= nil
    local day, n = done and today or today - 1, 0
    while self.days[day] do n = n + 1; day = day - 1 end
    return n, done
end

function Store:bestStreak()
    local best = 0
    for day in pairs(self.days) do
        if not self.days[day - 1] then
            local n = 0
            while self.days[day + n] do n = n + 1 end
            if n > best then best = n end
        end
    end
    return best
end

function Store:totals()
    local solved, perfect = 0, 0
    for _, n in pairs(self.days) do solved = solved + n end
    for _, mode in ipairs(Store.MODES) do perfect = perfect + self.stats[mode].perfect end
    return { solved = solved, perfect = perfect }
end

return Store
