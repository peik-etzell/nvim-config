vim.opt_local.shiftwidth = 2
vim.opt_local.softtabstop = 2

local tbl = require('mdtable')

vim.keymap.set('n', '<leader>ta', function()
    tbl.add_column({})
end, { buffer = true, desc = 'Table: add column' })

vim.keymap.set('n', '<leader>tr', function()
    tbl.add_row({ insert = true })
end, { buffer = true, desc = 'Table: add row' })

for _, d in ipairs({ 'h', 'j', 'k', 'l' }) do
    vim.keymap.set('n', '<C-' .. d .. '>', function()
        tbl.move(d)
    end, { buffer = true, desc = 'Table: cell ' .. d })
end
