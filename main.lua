--[[
Sudoku for KOReader.
Adds a "Sudoku" entry to the Tools menu, and an "Open Sudoku" action for gestures
and shortcuts.
]]
local Dispatcher = require("dispatcher")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")

local Sudoku = WidgetContainer:extend{
    name = "sudoku",
    is_doc_only = false,
}

function Sudoku:onDispatcherRegisterActions()
    Dispatcher:registerAction("sudoku_open", {
        category = "none",
        event = "SudokuOpen",
        title = _("Open Sudoku"),
        general = true,
    })
    Dispatcher:registerAction("sudoku_continue", {
        category = "none",
        event = "SudokuContinue",
        title = _("Continue Sudoku"),
        general = true,
    })
end

function Sudoku:init()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
end

-- what: see sudoku_api.lua, which is also where other plugins get our data.
function Sudoku:open(what)
    -- Loaded on first use, so it doesn't slow KOReader's start.
    require("sudoku_api").open(what)
end

function Sudoku:onSudokuOpen()
    self:open()
    return true
end

function Sudoku:onSudokuContinue()
    self:open("continue")
    return true
end

function Sudoku:addToMainMenu(menu_items)
    menu_items.sudoku = {
        text = _("Sudoku"),
        sorting_hint = "tools",
        callback = function() self:open() end,
    }
end

return Sudoku
