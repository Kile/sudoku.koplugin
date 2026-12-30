-- Simulator only: opens Sudoku at the start, and again whenever one of its
-- files changes (unfinished games are saved on the way).
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local DIR = "/ko/plugins/sudoku.koplugin"

-- With Bookshelf there, start on the shelf instead of in the game.
local with_shelf = lfs.attributes("/ko/plugins/bookshelf.koplugin/main.lua", "mode") == "file"
G_reader_settings:saveSetting("start_with", with_shelf and "bookshelf" or "filemanager")
G_reader_settings:saveSetting("quickstart_shown_version", 999999999999)

local function stamp()
    local parts = {}
    for f in lfs.dir(DIR) do
        if f:match("^sudoku_.*%.lua$") then
            parts[#parts + 1] = f .. tostring(lfs.attributes(DIR .. "/" .. f, "modification"))
        end
    end
    table.sort(parts)
    return table.concat(parts, " ")
end

local function openGame()
    local ok, err = pcall(function() require("sudoku_screen").open() end)
    if not ok then logger.err("sudoku simulator:", err) end
end

local function reload()
    for f in lfs.dir(DIR) do
        if f:match("^sudoku_.*%.lua$") then
            local chunk, err = loadfile(DIR .. "/" .. f)
            if not chunk then return logger.err("sudoku simulator: not reloading,", err) end
        end
    end
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if w.name == "sudoku_screen" then UIManager:close(w) end
    end
    for name in pairs(package.loaded) do
        if name:match("^sudoku_") then package.loaded[name] = nil end
    end
    openGame()
    logger.info("sudoku simulator: reloaded")
end

local last = stamp()
local function watch()
    local now = stamp()
    if now ~= last then
        last = now
        reload()
    end
    UIManager:scheduleIn(1, watch)
end
UIManager:scheduleIn(1, function()
    if not with_shelf then openGame() end
    watch()
end)

-- A pretend battery, plugged in every other minute, to see both icons.
local Device = require("device")
local powerd = Device:getPowerDevice()
Device.hasBattery = function() return true end
powerd.getCapacity = function() return 82 end
powerd.isCharging = function() return math.floor(os.time() / 60) % 2 == 1 end
powerd.isCharged = function() return false end
