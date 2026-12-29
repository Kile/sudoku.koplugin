--[[
Sudoku for KOReader.
Adds a "Sudoku" entry to the Tools menu, and an "Open Sudoku" action for gestures
and shortcuts.
]]
local Dispatcher = require("dispatcher")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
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
end

function Sudoku:init()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
end

function Sudoku:open()
    UIManager:show(InfoMessage:new{ text = _("Sudoku is coming soon.") })
end

function Sudoku:onSudokuOpen()
    self:open()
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
