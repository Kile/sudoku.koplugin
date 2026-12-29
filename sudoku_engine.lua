--[[
Sudoku logic with no UI: a human-style solver (used to grade puzzles and to
give hints), a brute-force solver, and the seeded shuffle that turns one stored
puzzle into a fresh-looking one.

A grid is an array of 81 numbers, row by row, 0 = empty.
Candidates are bitmasks: digit d is bit 2^(d-1).
]]
local bit = require("bit")
local band, bor, bnot, lshift = bit.band, bit.bor, bit.bnot, bit.lshift

local Engine = {}

local ALL = 0x1FF

-- ---------- geometry ----------

local ROW, COL, BOX = {}, {}, {}
local UNITS = {}            -- 1-9 rows, 10-18 columns, 19-27 boxes
local PEERS = {}            -- PEERS[c] = array of the 20 cells sharing a unit
local SEES = {}             -- SEES[c][d] = true

for u = 1, 27 do UNITS[u] = {} end
for c = 1, 81 do
    local r, k = math.floor((c - 1) / 9) + 1, (c - 1) % 9 + 1
    local b = math.floor((r - 1) / 3) * 3 + math.floor((k - 1) / 3) + 1
    ROW[c], COL[c], BOX[c] = r, k, b
    table.insert(UNITS[r], c)
    table.insert(UNITS[9 + k], c)
    table.insert(UNITS[18 + b], c)
end
for c = 1, 81 do
    PEERS[c], SEES[c] = {}, {}
    for d = 1, 81 do
        if d ~= c and (ROW[c] == ROW[d] or COL[c] == COL[d] or BOX[c] == BOX[d]) then
            table.insert(PEERS[c], d)
            SEES[c][d] = true
        end
    end
end

local COUNT, DIGIT, DIGITS = {}, {}, {}
for m = 0, ALL do
    local n, list = 0, {}
    for d = 1, 9 do
        if band(m, lshift(1, d - 1)) ~= 0 then n = n + 1; list[n] = d end
    end
    COUNT[m], DIGITS[m] = n, list
    if n == 1 then DIGIT[m] = list[1] end
end

Engine.ROW, Engine.COL, Engine.BOX = ROW, COL, BOX
Engine.UNITS, Engine.PEERS, Engine.SEES = UNITS, PEERS, SEES

-- ---------- text ----------

function Engine.parse(str)
    local g = {}
    for i = 1, 81 do g[i] = tonumber(str:sub(i, i)) or 0 end
    return g
end

function Engine.format(g)
    return table.concat(g)
end

-- ---------- random numbers ----------

-- Small own generator (Park-Miller), so the same seed gives the same puzzle on
-- every device, whatever math.random does there.
function Engine.rng(seed)
    local s = seed % 2147483646 + 1
    local function rnd(n)
        s = (s * 16807) % 2147483647
        return s % n + 1
    end
    for _ = 1, 8 do rnd(2) end
    return rnd
end

function Engine.shuffle(list, rnd)
    for i = #list, 2, -1 do
        local j = rnd(i)
        list[i], list[j] = list[j], list[i]
    end
    return list
end

-- ---------- brute force ----------

-- Counts solutions up to `limit`; also returns the first one found.
function Engine.solve(grid, limit, rnd)
    limit = limit or 2
    local g, rows, cols, boxes = {}, {}, {}, {}
    for i = 1, 9 do rows[i], cols[i], boxes[i] = 0, 0, 0 end
    for c = 1, 81 do
        g[c] = grid[c]
        if g[c] ~= 0 then
            local m = lshift(1, g[c] - 1)
            if band(bor(rows[ROW[c]], cols[COL[c]], boxes[BOX[c]]), m) ~= 0 then return 0 end
            rows[ROW[c]] = bor(rows[ROW[c]], m)
            cols[COL[c]] = bor(cols[COL[c]], m)
            boxes[BOX[c]] = bor(boxes[BOX[c]], m)
        end
    end
    local found, first = 0, nil
    local function step()
        local best, best_mask, best_n
        for c = 1, 81 do
            if g[c] == 0 then
                local m = band(bnot(bor(rows[ROW[c]], cols[COL[c]], boxes[BOX[c]])), ALL)
                local n = COUNT[m]
                if n == 0 then return end
                if not best_n or n < best_n then
                    best, best_mask, best_n = c, m, n
                    if n == 1 then break end
                end
            end
        end
        if not best then
            found = found + 1
            if not first then
                first = {}
                for c = 1, 81 do first[c] = g[c] end
            end
            return
        end
        local r, k, b = ROW[best], COL[best], BOX[best]
        local list = DIGITS[best_mask]
        if rnd then
            local copy = {}
            for i = 1, #list do copy[i] = list[i] end
            list = Engine.shuffle(copy, rnd)
        end
        for i = 1, #list do
            local m = lshift(1, list[i] - 1)
            g[best] = list[i]
            rows[r], cols[k], boxes[b] = bor(rows[r], m), bor(cols[k], m), bor(boxes[b], m)
            step()
            g[best] = 0
            rows[r], cols[k], boxes[b] = band(rows[r], bnot(m)), band(cols[k], bnot(m)), band(boxes[b], bnot(m))
            if found >= limit then return end
        end
    end
    step()
    return found, first
end

-- ---------- human-style solver ----------

local function candidates(grid)
    local cand = {}
    for c = 1, 81 do
        if grid[c] ~= 0 then
            cand[c] = 0
        else
            local used = 0
            for _, p in ipairs(PEERS[c]) do
                if grid[p] ~= 0 then used = bor(used, lshift(1, grid[p] - 1)) end
            end
            cand[c] = band(bnot(used), ALL)
        end
    end
    return cand
end
Engine.candidates = candidates

-- The next number that can be placed right now. Hidden singles in a box are
-- what people spot first, then rows and columns, then a cell with one option.
local function findSingle(cand)
    for pass = 1, 2 do
        local from, to = 19, 27
        if pass == 2 then from, to = 1, 18 end
        for u = from, to do
            local once, twice = 0, 0
            for _, c in ipairs(UNITS[u]) do
                twice = bor(twice, band(once, cand[c]))
                once = bor(once, cand[c])
            end
            local single = band(once, bnot(twice))
            if single ~= 0 then
                local d = DIGITS[single][1]
                for _, c in ipairs(UNITS[u]) do
                    if band(cand[c], lshift(1, d - 1)) ~= 0 then
                        return c, d, pass == 1 and "box" or (u <= 9 and "row" or "col")
                    end
                end
            end
        end
    end
    for c = 1, 81 do
        if COUNT[cand[c]] == 1 then return c, DIGIT[cand[c]], "cell" end
    end
end

local function drop(cand, c, mask)
    if band(cand[c], mask) == 0 then return false end
    cand[c] = band(cand[c], bnot(mask))
    return true
end

-- A digit confined to one line inside a box (or one box inside a line).
local function lockedCandidates(cand)
    for u = 1, 27 do
        for d = 1, 9 do
            local m = lshift(1, d - 1)
            local first, row, col, box = nil, true, true, true
            local n = 0
            for _, c in ipairs(UNITS[u]) do
                if band(cand[c], m) ~= 0 then
                    n = n + 1
                    if not first then
                        first = c
                    else
                        row = row and ROW[c] == ROW[first]
                        col = col and COL[c] == COL[first]
                        box = box and BOX[c] == BOX[first]
                    end
                end
            end
            if n > 1 then
                local target
                if u >= 19 then
                    target = row and ROW[first] or col and 9 + COL[first]
                elseif box then
                    target = 18 + BOX[first]
                end
                if target then
                    local inside = {}
                    for _, c in ipairs(UNITS[u]) do inside[c] = true end
                    local changed = false
                    for _, c in ipairs(UNITS[target]) do
                        if not inside[c] and drop(cand, c, m) then changed = true end
                    end
                    if changed then return true end
                end
            end
        end
    end
end

-- All ways to pick k items out of list; stops when fn returns true.
local function combos(list, k, fn)
    local pick = {}
    local function go(start, depth)
        if depth > k then return fn(pick) end
        for i = start, #list - (k - depth) do
            pick[depth] = list[i]
            if go(i + 1, depth + 1) then return true end
        end
    end
    return go(1, 1)
end

local function nakedSet(cand, k)
    for u = 1, 27 do
        local open = {}
        for _, c in ipairs(UNITS[u]) do
            if COUNT[cand[c]] >= 2 and COUNT[cand[c]] <= k then open[#open + 1] = c end
        end
        if #open >= k and combos(open, k, function(pick)
            local m = 0
            for i = 1, k do m = bor(m, cand[pick[i]]) end
            if COUNT[m] ~= k then return end
            local own = {}
            for i = 1, k do own[pick[i]] = true end
            local changed = false
            for _, c in ipairs(UNITS[u]) do
                if not own[c] and drop(cand, c, m) then changed = true end
            end
            return changed
        end) then return true end
    end
end

local function hiddenSet(cand, k)
    for u = 1, 27 do
        local where, digits = {}, {}
        for d = 1, 9 do
            local pos = 0
            for i, c in ipairs(UNITS[u]) do
                if band(cand[c], lshift(1, d - 1)) ~= 0 then pos = bor(pos, lshift(1, i - 1)) end
            end
            where[d] = pos
            if COUNT[pos] >= 2 and COUNT[pos] <= k then digits[#digits + 1] = d end
        end
        if #digits >= k and combos(digits, k, function(pick)
            local pos, keep = 0, 0
            for i = 1, k do
                pos = bor(pos, where[pick[i]])
                keep = bor(keep, lshift(1, pick[i] - 1))
            end
            if COUNT[pos] ~= k then return end
            local changed = false
            for _, i in ipairs(DIGITS[pos]) do
                if drop(cand, UNITS[u][i], band(bnot(keep), ALL)) then changed = true end
            end
            return changed
        end) then return true end
    end
end

-- X-wing (k = 2) and swordfish (k = 3).
local function fish(cand, k)
    for d = 1, 9 do
        local m = lshift(1, d - 1)
        for dir = 0, 1 do
            local base, cover = dir * 9, (1 - dir) * 9
            local where, lines = {}, {}
            for l = 1, 9 do
                local pos = 0
                for i, c in ipairs(UNITS[base + l]) do
                    if band(cand[c], m) ~= 0 then pos = bor(pos, lshift(1, i - 1)) end
                end
                where[l] = pos
                if COUNT[pos] >= 2 and COUNT[pos] <= k then lines[#lines + 1] = l end
            end
            if #lines >= k and combos(lines, k, function(pick)
                local pos, own = 0, {}
                for i = 1, k do
                    pos = bor(pos, where[pick[i]])
                    own[pick[i]] = true
                end
                if COUNT[pos] ~= k then return end
                local changed = false
                for _, i in ipairs(DIGITS[pos]) do
                    for l, c in ipairs(UNITS[cover + i]) do
                        if not own[l] and drop(cand, c, m) then changed = true end
                    end
                end
                return changed
            end) then return true end
        end
    end
end

-- XY-wing (pivot with two options) and XYZ-wing (pivot with three).
local function wing(cand, pivot_size)
    for p = 1, 81 do
        if COUNT[cand[p]] == pivot_size then
            local arms = {}
            for _, c in ipairs(PEERS[p]) do
                if COUNT[cand[c]] == 2 then arms[#arms + 1] = c end
            end
            if combos(arms, 2, function(pick)
                local a, b = pick[1], pick[2]
                local z = band(cand[a], cand[b])
                if COUNT[z] ~= 1 or COUNT[bor(cand[p], cand[a], cand[b])] ~= 3 then return end
                if (band(cand[p], z) ~= 0) ~= (pivot_size == 3) then return end
                local changed = false
                for _, c in ipairs(PEERS[a]) do
                    if c ~= p and SEES[b][c] and (pivot_size == 2 or SEES[p][c]) and drop(cand, c, z) then
                        changed = true
                    end
                end
                return changed
            end) then return true end
        end
    end
end

-- In order of how hard they are to see. level: 3 = hard, 4 = extreme.
local TECHNIQUES = {
    { id = "locked", level = 3, run = lockedCandidates },
    { id = "pair", level = 3, run = function(c) return nakedSet(c, 2) or hiddenSet(c, 2) end },
    { id = "triple", level = 3, run = function(c) return nakedSet(c, 3) or hiddenSet(c, 3) end },
    { id = "xwing", level = 4, run = function(c) return fish(c, 2) end },
    { id = "wing", level = 4, run = function(c) return wing(c, 2) or wing(c, 3) end },
    { id = "swordfish", level = 4, run = function(c) return fish(c, 3) end },
}

-- The next number a person could place from this position.
-- Returns { cell, digit, why = "box"|"row"|"col"|"cell", technique = nil or the
-- hardest pattern needed first, level }, or nil when these techniques don't
-- get any further.
local function nextStep(cand)
    local hardest
    while true do
        local c, d, why = findSingle(cand)
        if c then
            return {
                cell = c, digit = d, why = why,
                technique = hardest and hardest.id,
                level = hardest and hardest.level or (why == "box" and 1 or 2),
            }
        end
        local progressed
        for i, t in ipairs(TECHNIQUES) do
            if t.run(cand) then
                if not hardest or i > hardest.rank then
                    hardest = { id = t.id, level = t.level, rank = i }
                end
                progressed = true
                break
            end
        end
        if not progressed then return nil end
    end
end

function Engine.nextStep(grid)
    return nextStep(candidates(grid))
end

-- Solves the way a person would. Returns the hardest level needed (1-4) and how
-- many placements needed a pattern first, or nil if it needs guessing.
function Engine.grade(grid)
    local g, cand, left = {}, candidates(grid), 0
    for c = 1, 81 do
        g[c] = grid[c]
        if g[c] == 0 then left = left + 1 end
    end
    local level, steps = 1, 0
    while left > 0 do
        local s = nextStep(cand)
        if not s then return nil end
        if s.level > level then level = s.level end
        if s.level >= 3 then steps = steps + 1 end
        g[s.cell] = s.digit
        cand[s.cell] = 0
        local m = lshift(1, s.digit - 1)
        for _, p in ipairs(PEERS[s.cell]) do cand[p] = band(cand[p], bnot(m)) end
        left = left - 1
    end
    return level, steps
end

-- ---------- disguise ----------

-- Same puzzle logic, different look: relabels digits, swaps rows and columns
-- within their bands, swaps the bands, and maybe mirrors the grid.
function Engine.transform(seed, puzzle, solution)
    local rnd = Engine.rng(seed)
    local digits = Engine.shuffle({ 1, 2, 3, 4, 5, 6, 7, 8, 9 }, rnd)
    local function lines()
        local out = {}
        for _, b in ipairs(Engine.shuffle({ 0, 1, 2 }, rnd)) do
            for _, l in ipairs(Engine.shuffle({ 1, 2, 3 }, rnd)) do out[#out + 1] = b * 3 + l end
        end
        return out
    end
    local rows, cols, mirror = lines(), lines(), rnd(2) == 1
    local function apply(g)
        local out = {}
        for r = 1, 9 do
            for k = 1, 9 do
                local sr, sk = rows[r], cols[k]
                if mirror then sr, sk = sk, sr end
                local v = g[(sr - 1) * 9 + sk]
                out[#out + 1] = v == 0 and 0 or digits[v]
            end
        end
        return out
    end
    return apply(puzzle), apply(solution)
end

return Engine
