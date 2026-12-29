--[[
The rules of one game: placing numbers, notes, lives, hints. No UI.
A game is a plain table, so it can be written to the save file as is.
]]
local bit = require("bit")
local Engine = require("sudoku_engine")
local band, bnot, bxor, lshift = bit.band, bit.bnot, bit.bxor, bit.lshift

local Game = {}
Game.__index = Game

Game.DEFAULT_LIVES = 3

local function mask(d) return lshift(1, d - 1) end

-- opts: key, kind ("daily"|"free"), mode, day, attempt, lives, puzzle and solution (grids)
function Game.new(opts)
    local g = setmetatable({
        key = opts.key, kind = opts.kind, mode = opts.mode, day = opts.day,
        attempt = opts.attempt or 1,
        puzzle = Engine.format(opts.puzzle),
        solution = Engine.format(opts.solution),
        lives = opts.lives or Game.DEFAULT_LIVES,
        max_lives = opts.lives or Game.DEFAULT_LIVES,
        elapsed = 0,
        filled = {},   -- cell -> true: right numbers the player (or a hint) put in
        hinted = {},   -- cell -> true: the ones a hint put in
        wrong = {},    -- cell -> the wrong number showing there
        notes = {},    -- cell -> bitmask
    }, Game)
    return g:prepare()
end

function Game.restore(data)
    if type(data) ~= "table" or type(data.puzzle) ~= "string" or #data.puzzle ~= 81
        or type(data.solution) ~= "string" or #data.solution ~= 81 then return nil end
    for _, k in ipairs({ "filled", "hinted", "wrong", "notes" }) do
        if type(data[k]) ~= "table" then data[k] = {} end
    end
    data.max_lives = data.max_lives or Game.DEFAULT_LIVES
    local g = setmetatable(data, Game):prepare()
    -- Games saved before hints came in two halves.
    if g.hint_cell then
        local old = type(g.hint_step) == "table" and g.hint_step or {}
        g.hint_step = { cell = g.hint_cell, digit = g:answer(g.hint_cell), why = old.why,
            technique = old.technique, show_cell = true }
        g.hint_cell = nil
    end
    return g
end

-- Unpacked grids live outside the table, so they don't end up in the save file.
local grids = setmetatable({}, { __mode = "k" })

function Game:prepare()
    grids[self] = { puzzle = Engine.parse(self.puzzle), solution = Engine.parse(self.solution) }
    return self
end

function Game:isGiven(c) return grids[self].puzzle[c] ~= 0 end
function Game:answer(c) return grids[self].solution[c] end

-- The right number showing in a cell, or nil.
function Game:value(c)
    if grids[self].puzzle[c] ~= 0 then return grids[self].puzzle[c] end
    if self.filled[c] then return grids[self].solution[c] end
end

-- Whatever number is showing, right or wrong.
function Game:shown(c) return self:value(c) or self.wrong[c] end

function Game:grid()
    local g = {}
    for c = 1, 81 do g[c] = self:value(c) or 0 end
    return g
end

function Game:hasNote(c, d) return band(self.notes[c] or 0, mask(d)) ~= 0 end

-- How many of this digit still have to be placed.
function Game:remaining(d)
    local n = 9
    for c = 1, 81 do if self:value(c) == d then n = n - 1 end end
    return n
end

function Game:countFilled()
    local n = 0
    for c = 1, 81 do if self:value(c) then n = n + 1 end end
    return n
end

function Game:isSolved() return self:countFilled() == 81 end
function Game:isLost() return self.lives <= 0 end

-- What a game is scored by: lives lost, plus one for having the notes checked.
function Game:slips() return self.max_lives - self.lives + (self.checked and 1 or 0) end
function Game:isPerfect() return self:slips() == 0 and self.attempt == 1 end

function Game:fill(c)
    local d = self:answer(c)
    self.filled[c] = true
    self.wrong[c] = nil
    self.notes[c] = nil
    for _, p in ipairs(Engine.PEERS[c]) do
        if self.notes[p] then
            local m = band(self.notes[p], bnot(mask(d)))
            self.notes[p] = m ~= 0 and m or nil
        end
    end
    -- A hint is used up once its cell is filled, or, if only the number was
    -- given away, once that number is placed anywhere.
    local h = self.hint_step
    if h and (h.cell == c or not h.show_cell and h.digit == d) then self.hint_step = nil end
end

-- Returns "right", "wrong", or nil when nothing happened.
function Game:place(c, d)
    if self:value(c) or self.wrong[c] == d or self:isLost() then return nil end
    if self:answer(c) == d then
        self:fill(c)
        return "right"
    end
    self.wrong[c] = d
    self.lives = self.lives - 1
    return "wrong"
end

-- Returns true if the note changed.
function Game:toggleNote(c, d)
    if self:value(c) or self.wrong[c] then return false end
    local m = bxor(self.notes[c] or 0, mask(d))
    self.notes[c] = m ~= 0 and m or nil
    return true
end

-- Clears a wrong number first (the notes under it come back), then the notes.
function Game:erase(c)
    if self.wrong[c] then self.wrong[c] = nil return true end
    if self.notes[c] then self.notes[c] = nil return true end
    return false
end

-- A hint may never take the last life.
function Game:canHint() return self.lives > 1 end

-- Gives away one half of the next move: kind is "number" or "cell". The other
-- half belongs to the same move and costs another life; a half already paid for
-- stays until it's used. Returns the move ({ cell, digit, why, technique,
-- show_number, show_cell }), or nil if there's no life to spare.
function Game:hint(kind)
    local flag = kind == "number" and "show_number" or "show_cell"
    local step = self.hint_step
    if step and step[flag] then return step end
    if not self:canHint() then return nil end
    if not step then
        step = Engine.nextStep(self:grid())
        if not step then
            for c = 1, 81 do
                if not self:value(c) then step = { cell = c } break end
            end
        end
        if not step then return nil end
        step = { cell = step.cell, digit = self:answer(step.cell), why = step.why, technique = step.technique }
        self.hint_step = step
    end
    step[flag] = true
    self.lives = self.lives - 1
    return step
end

-- Finds notes for numbers already standing in the same row, column or box.
-- It must never look at the solution: otherwise taking a note away and checking
-- again would give the answer. Returns cell -> bitmask and how many, or nil if
-- there are no notes at all.
function Game:checkNotes()
    if next(self.notes) == nil then return nil end
    self.checked = true
    local bad, count = {}, 0
    local possible = Engine.candidates(self:grid())
    for c, notes in pairs(self.notes) do
        local m = band(notes, bnot(possible[c]))
        if m ~= 0 then
            bad[c] = m
            for d = 1, 9 do if band(m, mask(d)) ~= 0 then count = count + 1 end end
        end
    end
    return bad, count
end

return Game
