--- Markdown table helpers: add row, add column, move between cells.
local M = {}

local api = vim.api

local function trim(s)
    return (s:gsub('^%s+', ''):gsub('%s+$', ''))
end

--- Split a table line into trimmed cells ("\|" is treated as a literal pipe).
local function split_row(line)
    local s = trim(line):gsub('^|', ''):gsub('|$', '')
    local cells, buf, i, n = {}, {}, 1, #s
    while i <= n do
        local ch = s:sub(i, i)
        if ch == '\\' and i < n then
            buf[#buf + 1] = s:sub(i, i + 1)
            i = i + 2
        elseif ch == '|' then
            cells[#cells + 1] = trim(table.concat(buf))
            buf, i = {}, i + 1
        else
            buf[#buf + 1] = ch
            i = i + 1
        end
    end
    cells[#cells + 1] = trim(table.concat(buf))
    return cells
end

--- Byte offsets of every unescaped "|" in `line`.
local function pipe_positions(line)
    local pos, i, n = {}, 1, #line
    while i <= n do
        local ch = line:sub(i, i)
        if ch == '\\' then
            i = i + 2
        elseif ch == '|' then
            pos[#pos + 1], i = i, i + 1
        else
            i = i + 1
        end
    end
    return pos
end

local function is_delim_row(cells)
    for _, c in ipairs(cells) do
        if not c:match('^:?%-+:?$') then
            return false
        end
    end
    return #cells > 0
end

--- Build a table model from buffer lines `first..last` (1-based, inclusive).
local function parse_table(lines, first, last)
    local rows, delim = {}, nil
    for i = first, last do
        rows[#rows + 1] = split_row(lines[i])
        if not delim and is_delim_row(rows[#rows]) then
            delim = #rows
        end
    end
    if not delim then
        return nil
    end

    local aligns = {}
    for _, cell in ipairs(rows[delim]) do
        local l, r = cell:sub(1, 1) == ':', cell:sub(-1) == ':'
        if l and r then
            aligns[#aligns + 1] = 'center'
        elseif r then
            aligns[#aligns + 1] = 'right'
        else
            aligns[#aligns + 1] = 'left'
        end
    end

    local ncols = #aligns
    for _, row in ipairs(rows) do
        for c = #row + 1, ncols do
            row[c] = ''
        end
        for c = ncols + 1, #row do
            row[c] = nil
        end
    end
    return {
        first = first,
        last = last,
        rows = rows,
        aligns = aligns,
        delim = delim,
    }
end

local function collect_block(lines, lnum, matches)
    if not lines[lnum] or not matches(lines[lnum]) then
        return nil
    end
    local first, last = lnum, lnum
    while first > 1 and matches(lines[first - 1]) do
        first = first - 1
    end
    while last < #lines and matches(lines[last + 1]) do
        last = last + 1
    end
    return first, last
end

--- Table containing `lnum`, or nil. Accepts "| a | b |" and "a | b" styles.
local function table_at(lines, lnum)
    local matchers = {
        function(l)
            return l:match('^%s*|') ~= nil
        end,
        function(l)
            return l:find('|', 1, true) ~= nil
        end,
    }
    for _, m in ipairs(matchers) do
        local first, last = collect_block(lines, lnum, m)
        if first then
            local t = parse_table(lines, first, last)
            if t then
                return t
            end
        end
    end
    return nil
end

--- Which cell (1-based) byte column `col1` falls into.
local function cell_index(line, col1)
    local n = 0
    for _, p in ipairs(pipe_positions(line)) do
        if p < col1 then
            n = n + 1
        end
    end
    if line:match('^%s*|') then
        return math.max(n, 1)
    end
    return n + 1
end

local function render(t)
    local ncols = #t.aligns
    local widths = {}
    for c = 1, ncols do
        widths[c] = 3
    end
    for r, row in ipairs(t.rows) do
        if r ~= t.delim then
            for c = 1, ncols do
                widths[c] =
                    math.max(widths[c], vim.fn.strdisplaywidth(row[c] or ''))
            end
        end
    end

    local out = {}
    for r, row in ipairs(t.rows) do
        local cells = {}
        for c = 1, ncols do
            local w, a = widths[c], t.aligns[c]
            if r == t.delim then
                if a == 'center' then
                    cells[c] = ':' .. string.rep('-', w - 2) .. ':'
                elseif a == 'right' then
                    cells[c] = string.rep('-', w - 1) .. ':'
                else
                    cells[c] = string.rep('-', w)
                end
            else
                local text = row[c] or ''
                local pad = math.max(w - vim.fn.strdisplaywidth(text), 0)
                if a == 'right' then
                    cells[c] = string.rep(' ', pad) .. text
                elseif a == 'center' then
                    local l = math.floor(pad / 2)
                    cells[c] = string.rep(' ', l)
                        .. text
                        .. string.rep(' ', pad - l)
                else
                    cells[c] = text .. string.rep(' ', pad)
                end
            end
        end
        out[#out + 1] = '| ' .. table.concat(cells, ' | ') .. ' |'
    end
    return out
end

local function insert_like()
    local m = vim.api.nvim_get_mode().mode
    return m == 'i' or m == 'R'
end

local function write(bufnr, t, join)
    if join then
        pcall(vim.cmd.undojoin) -- E790 if nothing to join
    end
    api.nvim_buf_set_lines(bufnr, t.first - 1, t.last, false, render(t))
    t.last = t.first + #t.rows - 1
end

--- Put the cursor at the start of cell `c` on buffer line `lnum`.
local function goto_cell(bufnr, lnum, c, insert)
    local line = api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, false)[1]
    if not line then
        return
    end
    local pos = pipe_positions(line)
    if not line:match('^%s*|') then
        table.insert(pos, 1, (line:find('%S') or 1) - 1) -- virtual leading pipe
    end
    local left = pos[c] or #line
    local right = pos[c + 1] or (#line + 1)

    if insert then
        -- last non-blank byte of the cell; 1-based e is the 0-based column
        -- of the byte *after* it, which is where insert-mode typing goes.
        local e = right - 1
        while e > left and line:sub(e, e):match('%s') do
            e = e - 1
        end
        api.nvim_win_set_cursor(0, { lnum, math.min(e, #line - 1) })
        return
    end

    local i = left + 1
    while i < right and line:sub(i, i) == ' ' do
        i = i + 1
    end
    if i >= right then
        i = math.min(left + 2, #line)
    end
    api.nvim_win_set_cursor(0, { lnum, i - 1 })
end

local function resolve(o)
    o = o or {}
    local bufnr = o.bufnr or api.nvim_get_current_buf()
    local lnum, col = o.lnum, o.col
    if not lnum or not col then
        local pos = api.nvim_win_get_cursor(0) -- window showing `bufnr`, in practice
        lnum = lnum or pos[1]
        col = col or (pos[2] + 1)
    end
    return bufnr, lnum, col
end

local function notify(msg)
    vim.notify('mdtable: ' .. msg, vim.log.levels.WARN)
end

--- True if `lnum` is inside a markdown table.
function M.in_table(bufnr, lnum)
    return table_at(api.nvim_buf_get_lines(bufnr or 0, 0, -1, false), lnum)
        ~= nil
end

--- Insert an empty row below the cursor's row (or below the header rule).
--- @param opts? { bufnr?: integer, lnum?: integer, col?: integer}
function M.add_row(opts)
    local bufnr, lnum, col = resolve(opts)
    local lines = api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local t = table_at(lines, lnum)
    if not t then
        return notify('not inside a table')
    end

    local r = lnum - t.first + 1
    local c = math.min(cell_index(lines[lnum], col), #t.aligns)
    local insert_at = math.max(r + 1, t.delim + 1) -- never above the header rule
    local new = {}
    for i = 1, #t.aligns do
        new[i] = ''
    end
    table.insert(t.rows, insert_at, new)

    local ins = insert_like()
    write(bufnr, t, ins)
    goto_cell(bufnr, t.first + insert_at - 1, c, ins)
end

--- Insert an empty column to the right of the cursor's cell.
--- @param opts? { bufnr?: integer, lnum?: integer, col?: integer }
function M.add_column(opts)
    local bufnr, lnum, col = resolve(opts)
    local lines = api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local t = table_at(lines, lnum)
    if not t then
        return notify('not inside a table')
    end

    local c = math.min(cell_index(lines[lnum], col), #t.aligns)
    local insert_at = c + 1
    for _, row in ipairs(t.rows) do
        table.insert(row, insert_at, '')
    end
    table.insert(t.aligns, insert_at, t.aligns[c] or 'left')

    write(bufnr, t)
    goto_cell(bufnr, lnum, insert_at, insert_like())
end

--- Move to the neighbouring cell. `dir` is "h"/"j"/"k"/"l" (or left/right/up/down).
--- The header rule line is skipped by j/k.
--- @param dir "h"|"j"|"k"|"l"|"left"|"right"|"up"|"down"
--- @param opts? { bufnr?: integer, lnum?: integer, col?: integer }
function M.move(dir, opts)
    local bufnr, lnum, col = resolve(opts)
    local lines = api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local t = table_at(lines, lnum)
    if not t then
        return notify('not inside a table')
    end

    local r = lnum - t.first + 1
    local c = cell_index(lines[lnum], col)
    local nrows, ncols = #t.rows, #t.aligns

    if dir == 'h' or dir == 'left' then
        c = math.max(c - 1, 1)
    elseif dir == 'l' or dir == 'right' then
        c = math.min(c + 1, ncols)
    elseif dir == 'k' or dir == 'up' then
        repeat
            r = r - 1
        until r < 1 or r ~= t.delim
        if r < 1 then
            return
        end
    elseif dir == 'j' or dir == 'down' then
        repeat
            r = r + 1
        until r > nrows or r ~= t.delim
        if r > nrows then
            return
        end
    else
        return notify('unknown direction: ' .. tostring(dir))
    end

    goto_cell(bufnr, t.first + r - 1, c, insert_like())
end

return M
