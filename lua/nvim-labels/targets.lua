local config = require("nvim-labels.config")

local M = {}

local function is_lower(b)
  return b and b >= 97 and b <= 122
end
local function is_upper(b)
  return b and b >= 65 and b <= 90
end
local function is_digit(b)
  return b and b >= 48 and b <= 57
end

-- Byte offsets (0-indexed) where a sub-word begins inside `chunk`: after "_" or
-- "-", and at camelCase / PascalCase boundaries. Mirrors nvim-spider's motion.
local function subword_starts(chunk)
  local starts, prev = {}, nil
  for i = 1, #chunk do
    local b = chunk:byte(i)
    if b == 95 or b == 45 then -- "_" / "-": delimiters, never a target
      prev = nil
    else
      local nb = chunk:byte(i + 1)
      local boundary = prev == nil
        or ((is_lower(prev) or is_digit(prev)) and is_upper(b)) -- fooBar
        or (is_upper(prev) and is_upper(b) and is_lower(nb)) -- HTMLElement
      if boundary then
        starts[#starts + 1] = i - 1
      end
      prev = b
    end
  end
  return starts
end

-- Runs of same-class characters as Vim's `word` motions see them (`charclass`
-- honours 'iskeyword'): 1-based inclusive byte ranges with their class
-- (1 punctuation, 2 keyword, >2 e.g. emoji). Blanks separate runs.
local function vim_word_runs(line)
  local runs, current = {}, nil
  local starts = vim.str_utf_pos(line)
  for index, first in ipairs(starts) do
    local last = (starts[index + 1] or #line + 1) - 1
    local class = vim.fn.charclass(line:sub(first, last))
    if class == 0 then
      current = nil
    elseif current and current.class == class then
      current.stop = last
    else
      current = { class = class, start = first, stop = last }
      runs[#runs + 1] = current
    end
  end
  return runs
end

-- Target positions ({ row, col }, 0-indexed) in the visible area of `win`:
-- the start of each `pattern` chunk, split by `subwords` when enabled. `stop`
-- is the exclusive end column of the word.
function M.collect(win)
  win = win or vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_win_get_buf(win)
  local opts = config.options
  local targets = {}

  vim.api.nvim_win_call(win, function()
    local top = vim.fn.line("w0")
    local bot = vim.fn.line("w$")
    local leftcol = vim.fn.winsaveview().leftcol or 0
    local width = vim.api.nvim_win_get_width(win) - ((vim.fn.getwininfo(win)[1] or {}).textoff or 0)
    local wrap = vim.wo[win].wrap
    local cursor = vim.api.nvim_win_get_cursor(win)
    local cur_row, cur_col = cursor[1] - 1, cursor[2]

    for i, line in ipairs(vim.api.nvim_buf_get_lines(buf, top - 1, bot, false)) do
      local lnum = top - 1 + i
      if vim.fn.foldclosed(lnum) == -1 then
        local row, col = lnum - 1, 1

        local function add_target(start, stop)
          local hidden = not wrap and (start < leftcol or start >= leftcol + width)
          local on_cursor = opts.exclude_cursor_word and row == cur_row and cur_col >= start and cur_col < stop
          if not hidden and not on_cursor then
            targets[#targets + 1] = { row = row, col = start, stop = stop }
          end
        end

        local function add_punctuation_runs(from, to)
          if not opts.punctuation or from > to then
            return
          end
          local search = from
          while true do
            local s, e = line:find("%S+", search)
            if not s or s > to then
              break
            end
            e = math.min(e, to)
            add_target(s - 1, e)
            search = e + 1
          end
        end

        local function add_keyword_chunk(first, last)
          local chunk = line:sub(first, last)
          local offsets = opts.subwords and subword_starts(chunk) or { 0 }
          for j, off in ipairs(offsets) do
            add_target(first - 1 + off, first - 1 + (offsets[j + 1] or #chunk))
          end
        end

        if opts.pattern then
          while true do
            local s, e = line:find(opts.pattern, col)
            if not s then
              break
            end
            e = e or s
            add_punctuation_runs(col, s - 1)
            add_keyword_chunk(s, e)
            col = e + 1
          end
          add_punctuation_runs(col, #line)
        elseif line == "" then
          add_target(0, 0)
        else
          for _, run in ipairs(vim_word_runs(line)) do
            if run.class == 2 then
              add_keyword_chunk(run.start, run.stop)
            elseif run.class ~= 1 or opts.punctuation then
              add_target(run.start - 1, run.stop)
            end
          end
        end
      end
    end
  end)

  return targets
end

-- Sort in place, nearest to (cur_row, cur_col) first.
function M.sort_by_distance(targets, cur_row, cur_col)
  table.sort(targets, function(a, b)
    local da = math.abs(a.row - cur_row) * 1000 + math.abs(a.col - cur_col)
    local db = math.abs(b.row - cur_row) * 1000 + math.abs(b.col - cur_col)
    if da ~= db then
      return da < db
    end
    if a.row ~= b.row then
      return a.row < b.row
    end
    return a.col < b.col
  end)
end

return M
