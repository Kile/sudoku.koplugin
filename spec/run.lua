-- Tests for everything without a UI:  luajit spec/run.lua
package.path = "./?.lua;" .. package.path
local Engine = require("sudoku_engine")
local Game = require("sudoku_game")
local Puzzles = require("sudoku_puzzles")
local Store = require("sudoku_store")

local passed, failed = 0, 0
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. "\n     " .. tostring(err)) end
end
local function eq(a, b, what)
    if a ~= b then error((what or "") .. ": got " .. tostring(a) .. ", want " .. tostring(b), 2) end
end

local clock
local function at(y, m, d, h) clock = os.time({ year = y, month = m, day = d, hour = h or 12 }) end
local function newStore()
    local data = {}
    return Store.new({
        readSetting = function(_, k, default) if data[k] == nil then data[k] = default end return data[k] end,
        flush = function() end,
    }, function() return clock end)
end
local function solve(g, secs)
    for c = 1, 81 do if not g:value(c) then eq(g:place(c, g:answer(c)), "right") end end
    g.elapsed = secs or 100
end
local function wrongDigit(g, c) return g:answer(c) % 9 + 1 end
local function firstEmpty(g) for c = 1, 81 do if not g:value(c) then return c end end end

test("every stored puzzle is unique, solvable, and of its difficulty, also when disguised", function()
    local level = { easy = 1, medium = 2, hard = 3, extreme = 4 }
    for mode, want in pairs(level) do
        eq(#Puzzles[mode], 500, mode)
        for i, line in ipairs(Puzzles[mode]) do
            eq(#line, 81)
            local p = Engine.parse(line)
            local n, sol = Engine.solve(p, 2)
            eq(n, 1, mode .. i)
            local tp, ts = Engine.transform(i * 31, p, sol)
            eq((Engine.grade(tp)), want, mode .. i)
            local _, check = Engine.solve(tp, 2)
            eq(Engine.format(check), Engine.format(ts))
        end
    end
end)

test("hints are always right, from any point in a game", function()
    local rnd = Engine.rng(5)
    for _, mode in ipairs(Store.MODES) do
        for i = 1, 60 do
            local p = Engine.parse(Puzzles[mode][i])
            local _, sol = Engine.solve(p, 1)
            for c = 1, 81 do if rnd(4) == 1 then p[c] = sol[c] end end
            local s = Engine.nextStep(p)
            if s then
                eq(p[s.cell], 0)
                eq(s.digit, sol[s.cell], mode .. i)
            else
                eq(Engine.format(p), Engine.format(sol), "stuck " .. mode .. i)
            end
        end
    end
end)

test("day numbers and weekdays", function()
    eq(Store.dayNumber(1970, 1, 1), 0)
    eq(Store.dayNumber(2000, 3, 1), 11017)
    eq(Store.dayNumber(2027, 1, 1) - Store.dayNumber(2026, 12, 31), 1)
    eq(Store.dayNumber(2028, 3, 1) - Store.dayNumber(2028, 2, 28), 2)
    eq(Store.weekday(Store.dayNumber(2026, 12, 29)), 2)
    eq(os.date("%Y-%m-%d", Store.dayTime(Store.dayNumber(2026, 12, 29))), "2026-12-29")
end)

test("daily is the same for everyone, and changes by day and difficulty", function()
    at(2026, 12, 29)
    local a, b = newStore(), newStore()
    eq(a:openDaily("hard").puzzle, b:openDaily("hard").puzzle)
    local seen = {}
    for d = 1, 28 do
        at(2027, 2, d)
        for _, m in ipairs(Store.MODES) do
            local p = a:openDaily(m).puzzle
            assert(not seen[p], "repeat")
            seen[p] = true
        end
    end
end)

test("lives: wrong numbers cost one, repeating the same one doesn't", function()
    at(2026, 12, 29)
    local g = newStore():openDaily("easy")
    local c = firstEmpty(g)
    g:toggleNote(c, 3)
    eq(g:place(c, wrongDigit(g, c)), "wrong"); eq(g.lives, 2)
    eq(g:place(c, wrongDigit(g, c)), nil); eq(g.lives, 2)
    eq(g:erase(c), true); eq(g:hasNote(c, 3), true, "notes come back")
    eq(g:place(c, g:answer(c)), "right"); eq(g.lives, 2)
    eq(g:place(c, wrongDigit(g, c)), nil, "right numbers are locked")
    eq(g:isPerfect(), false)
end)

test("notes: a placed number leaves the notes it rules out", function()
    at(2026, 12, 29)
    local g = newStore():openDaily("hard")
    local c = firstEmpty(g)
    local d = g:answer(c)
    local peer
    for _, p in ipairs(Engine.PEERS[c]) do if not g:value(p) then peer = p break end end
    g:toggleNote(peer, d); g:toggleNote(peer, d % 9 + 1)
    g:place(c, d)
    eq(g:hasNote(peer, d), false); eq(g:hasNote(peer, d % 9 + 1), true)
end)

test("hints: two halves of one move, a life each, never the last one", function()
    at(2026, 12, 29)
    local g = newStore():openDaily("extreme")
    local s = g:hint("number")
    eq(g.lives, 2); eq(s.digit, g:answer(s.cell)); eq(s.show_cell, nil)
    eq(g:hint("number"), s); eq(g.lives, 2, "asking again is free")
    local cell = s.cell
    eq(g:hint("cell").cell, cell, "same move"); eq(g.lives, 1); eq(g:value(cell), nil, "not filled in")
    g:place(cell, g:answer(cell)); eq(g.hint_step, nil)
    eq(g:hint("cell"), nil); eq(g.lives, 1)
end)

test("a number hint is used up by placing that number anywhere", function()
    at(2026, 12, 29)
    local g = newStore():openDaily("easy")
    local s = g:hint("number")
    for c = 1, 81 do
        if not g:value(c) and c ~= s.cell and g:answer(c) == s.digit then g:place(c, s.digit) break end
    end
    eq(g.hint_step, nil)
end)

test("checking notes never depends on the solution", function()
    at(2026, 12, 29)
    local g = newStore():openDaily("hard")
    eq(g:checkNotes(), nil); eq(g:isPerfect(), true, "no notes, no harm")
    local possible = Engine.candidates(g:grid())
    for c = 1, 81 do if not g:value(c) then for d = 1, 9 do g:toggleNote(c, d) end end end
    local bad = g:checkNotes()
    for c = 1, 81 do if not g:value(c) then eq(bad[c] or 0, 511 - possible[c], c) end end
    -- Take the right number out of a cell's notes: nothing may be reported.
    local c = firstEmpty(g)
    g.notes = { [c] = possible[c] }
    g:toggleNote(c, g:answer(c))
    local _, n = g:checkNotes()
    eq(n, 0)
    eq(g.lives, 3); eq(g:isPerfect(), false); eq(g:slips(), 1)
end)

test("lives can be chosen; records compare by slips", function()
    at(2026, 12, 29)
    local s = newStore()
    eq(s.prefs.left_handed, nil); s:setLeftHanded(true); eq(s.prefs.left_handed, true)
    s:setLives(10)
    local g = s:openFree("hard"); eq(g.lives, 10)
    for _ = 1, 5 do local h = g:hint("cell"); g:place(h.cell, g:answer(h.cell)) end
    solve(g, 50); eq(g:slips(), 5); eq(s:finish(g).class, 4)
    g = s:openFree("hard"); solve(g, 90); eq(g:isPerfect(), true); eq(s:finish(g).class, 1)
    s:setLives(3)
    g = s:openFree("hard"); eq(g.lives, 3)
    g:toggleNote(firstEmpty(g), 1); g:checkNotes(); solve(g, 70)
    eq(s:finish(g).class, 2)
    eq(s.stats.hard.fastest[1], 90); eq(s.stats.hard.fastest[2], 70); eq(s.stats.hard.fastest[4], 50)
    eq(s.stats.hard.perfect, 1)
end)

test("progress from the first version carries over", function()
    at(2026, 12, 29)
    local g = newStore():openDaily("hard")
    local c = firstEmpty(g)
    local old = { key = g.key, kind = "daily", mode = "hard", day = g.day, attempt = 1, puzzle = g.puzzle,
        solution = g.solution, lives = 2, elapsed = 9, filled = {}, hinted = {}, wrong = {}, notes = {},
        hint_cell = c, hint_step = { cell = c, why = "box" } }
    local data = { prefs = { hint = "number" }, games = { [g.key] = old },
        stats = { easy = { played = 3, solved = 3, perfect = 1, timed = 3, time = 600, best = { [3] = 300, [1] = 100 } } },
        daily = { [g.day .. ":easy"] = { solved = true, time = 300, lives = 3, attempt = 1 } } }
    local s = Store.new({ flush = function() end,
        readSetting = function(_, k, d) if data[k] == nil then data[k] = d end return data[k] end }, function() return clock end)
    eq(s.stats.easy.fastest[1], 300); eq(s.stats.easy.fastest[2], nil); eq(s.stats.easy.fastest[3], 100)
    eq(s:dailyResult("easy").perfect, true)
    local r = s:openDaily("hard")
    eq(r.max_lives, 3); eq(r.lives, 2); eq(r.hint_step.show_cell, true); eq(r.hint_step.digit, r:answer(c))
    eq(s.prefs.lives, 3)
end)

test("streak: counts days, survives until today is over, then breaks", function()
    local s = newStore()
    for d = 28, 30 do
        at(2026, 12, d)
        local g = s:openDaily("easy"); solve(g); s:finish(g)
    end
    eq((s:streak()), 3)
    at(2026, 12, 31); eq((s:streak()), 3); eq(select(2, s:streak()), false)
    local g = s:openFree("medium"); solve(g); s:finish(g)
    eq((s:streak()), 4, "free play counts, across the year end next")
    at(2027, 1, 1); g = s:openDaily("hard"); solve(g); s:finish(g)
    eq((s:streak()), 5)
    at(2027, 1, 3); eq((s:streak()), 0); eq(s:bestStreak(), 5)
end)

test("a daily finished just after midnight counts for its evening", function()
    local s = newStore()
    at(2026, 12, 29, 23); local g = s:openDaily("easy"); solve(g)
    at(2026, 12, 30, 1); s:finish(g)
    local n, today = s:streak()
    eq(n, 1); eq(today, false)
end)

test("records: per lives left, first attempts only", function()
    at(2026, 12, 29)
    local s = newStore()
    local g = s:openFree("easy"); solve(g, 300)
    eq(s:finish(g).record, true)
    g = s:openFree("easy"); solve(g, 400); eq(s:finish(g).record, nil)
    g = s:openFree("easy"); solve(g, 200); eq(s:finish(g).record, true)
    eq(s.stats.easy.fastest[1], 200)
    g = s:openFree("easy"); g:hint("cell"); solve(g, 500); eq(s:finish(g).record, true)
    eq(s.stats.easy.fastest[2], 500); eq(s.stats.easy.perfect, 3)

    g = s:openDaily("hard")
    local c = firstEmpty(g)
    for i = 1, 3 do g:place(c, (g:answer(c) + i - 1) % 9 + 1) end
    eq(g:isLost(), true); s:finish(g)
    eq(s:dailyResult("hard").solved, false)
    g = s:openDaily("hard"); eq(g.attempt, 2); eq(g.lives, 3)
    solve(g, 10); eq(g:isPerfect(), false); eq(s:finish(g).record, nil)
    eq(s.stats.hard.played, 1); eq(s.stats.hard.fastest[1], nil)
    eq(s:dailyResult("hard").solved, true)
end)

test("unfinished games come back; yesterday's is kept, older ones go", function()
    at(2026, 12, 29)
    local s = newStore()
    local g = s:openDaily("hard")
    local c = firstEmpty(g)
    g:place(c, g:answer(c)); g.elapsed = 60; s:save(g)
    eq(s:openDaily("hard"):value(c), g:answer(c))
    at(2026, 12, 30); s:prune(); eq(s:leftover().mode, "hard"); eq(s:openDaily("hard").elapsed, 0)
    at(2026, 12, 31); s:prune(); eq(s:leftover(), nil); eq(next(s.games), nil)
end)

test("last played: newest first, never one that can't be opened any more", function()
    at(2026, 12, 29, 10)
    local s = newStore()
    eq(s:lastPlayed(), nil)
    s:save(s:openDaily("hard")); clock = clock + 60
    s:save(s:openFree("easy")); eq(s:lastPlayed().kind, "free")
    clock = clock + 60; s:save(s:openDaily("hard")); eq(s:lastPlayed().mode, "hard")
    at(2026, 12, 31); eq(s:lastPlayed().kind, "free", "the old daily is out")
end)

test("the data for other plugins", function()
    package.loaded.gettext = function(t) return t end
    package.loaded.logger = { warn = function() end }
    local API = require("sudoku_api")
    at(2026, 12, 28); local s = newStore(); Store.shared = function() return s end
    local st = API.status()
    eq(st.streak.current, 0); eq(st.next_mode, "easy"); eq(st.current, nil); eq(st.puzzles[1].state, "new")
    local g = s:openDaily("easy"); solve(g); s:finish(g)
    at(2026, 12, 29)
    g = s:openDaily("easy"); solve(g, 200); s:finish(g)
    g = s:openDaily("medium"); local c = firstEmpty(g)
    for i = 1, 3 do g:place(c, (g:answer(c) + i - 1) % 9 + 1) end
    s:finish(g)
    g = s:openDaily("hard"); g:hint("cell"); g.elapsed = 77; s:save(g)
    st = API.status()
    eq(st.date, "2026-12-29"); eq(st.weekday, 2); eq(st.week[1], true); eq(st.week[2], true); eq(st.week[3], false)
    eq(st.streak.current, 2); eq(st.streak.today_done, true); eq(st.days["2026-12-28"], 1)
    eq(st.puzzles[1].state, "solved"); eq(st.puzzles[1].perfect, true); eq(st.puzzles[1].time, 200)
    eq(st.puzzles[2].state, "lost"); eq(st.puzzles[3].state, "playing"); eq(st.puzzles[3].lives, 2)
    eq(st.next_mode, "medium"); eq(st.current.mode, "hard"); eq(st.current.time, 77)
    eq(st.current.filled, g:countFilled()); eq(st.fastest.easy.perfect, 100)
    st.streak.current = 99; st.days["2026-12-28"] = nil; st.fastest.easy.perfect = 1
    eq(API.status().streak.current, 2, "a copy"); eq(API.status().fastest.easy.perfect, 100, "a copy")
    local n = 0
    API.onChange("a", function() n = n + 1 end); API.onChange("b", function() error("x") end)
    API.changed(); eq(n, 1); API.onChange("a", nil); API.changed(); eq(n, 1)
end)

print(passed .. " passed, " .. failed .. " failed")
os.exit(failed == 0 and 0 or 1)
