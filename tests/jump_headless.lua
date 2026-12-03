-- nvim --headless -u NONE -l tests/jump_headless.lua

vim.opt.runtimepath:prepend(vim.fn.getcwd())
local labels = require("nvim-labels")
local targets = require("nvim-labels.targets")
local label = require("nvim-labels.label")
labels.setup({ subwords = true })

local failures = 0
local function check(name, cond, extra)
  print((cond and "ok   - " or "FAIL - ") .. name .. (cond and "" or (" (" .. tostring(extra) .. ")")))
  if not cond then
    failures = failures + 1
  end
end

local function scratch(lines)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_win_set_buf(0, buf)
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  return buf
end

-- Word starts, cursor word excluded.
scratch({ "alpha beta gamma", "delta epsilon zeta", "eta theta iota kappa" })
local list = targets.collect(0)
check("collect skips the cursor word", #list == 9, #list)

-- Single-key label jumps to a word start.
vim.api.nvim_feedkeys("f", "t", false)
labels.jump()
local pos = vim.api.nvim_win_get_cursor(0)
local landed = vim.api.nvim_buf_get_lines(0, pos[1] - 1, pos[1], false)[1]:sub(pos[2] + 1):match("^[%w_]+")
check("single-key label jumps to a word start", landed ~= nil and not (pos[1] == 1 and pos[2] == 0), vim.inspect(pos))

-- Multi-key label jumps to its exact target.
do
  local lines = {}
  for i = 1, 12 do
    lines[i] = "word" .. i .. " item" .. i .. " node" .. i
  end
  scratch(lines)
  local t = targets.collect(0)
  targets.sort_by_distance(t, 0, 0)
  local ll = label.generate(#t, require("nvim-labels.config").options.keys)
  local pick
  for i, lab in ipairs(ll) do
    if #lab == 2 then
      pick = { label = lab, tgt = t[i] }
      break
    end
  end
  check("some label needs 2 keys", pick ~= nil)
  vim.api.nvim_feedkeys(pick.label, "t", false)
  labels.jump()
  local p = vim.api.nvim_win_get_cursor(0)
  check("2-key label jumps to its target", p[1] - 1 == pick.tgt.row and p[2] == pick.tgt.col, vim.inspect(p))
end

-- Subword targets: camelCase, snake_case, kebab-case, acronym boundaries.
scratch({ "fooBar baz_qux one-two HTMLElement", "cursor line" })
vim.api.nvim_win_set_cursor(0, { 2, 0 })
local cols = {}
for _, t in ipairs(targets.collect(0)) do
  if t.row == 0 then
    cols[#cols + 1] = t.col
  end
end
check(
  "splits on case / _ / - and acronyms, with punctuation runs as their own targets",
  vim.deep_equal(cols, { 0, 3, 7, 11, 15, 18, 19, 23, 27 }),
  vim.inspect(cols)
)

do
  require("nvim-labels.config").options.subwords = false
  local plain = {}
  for _, t in ipairs(targets.collect(0)) do
    if t.row == 0 then
      plain[#plain + 1] = t.col
    end
  end
  check("subwords = false -> plain word starts", vim.deep_equal(plain, { 0, 7, 15, 18, 19, 23 }), vim.inspect(plain))
  require("nvim-labels.config").options.subwords = true
end

-- Esc cancels without moving.
scratch({ "alpha beta gamma" })
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "t", false)
labels.jump()
local p = vim.api.nvim_win_get_cursor(0)
check("esc leaves the cursor put", p[1] == 1 and p[2] == 0, vim.inspect(p))

-- Empty buffer does not error.
scratch({})
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "t", false)
check("empty buffer does not error", pcall(labels.jump))

-- delete(): charwise delete from the cursor through a hinted word.
---@param lines string[]
---@param cursor_position integer[] { row (1-indexed), col (0-indexed) }
---@param target_row integer 0-indexed
---@param target_col integer 0-indexed
---@return string[] resulting_lines
---@return string unnamed_register
local function delete_to(lines, cursor_position, target_row, target_col)
  scratch(lines)
  vim.api.nvim_win_set_cursor(0, cursor_position)
  vim.fn.setreg('"', "")

  local candidates = targets.collect(0)
  targets.sort_by_distance(candidates, cursor_position[1] - 1, cursor_position[2])
  local labels_for_candidates = label.generate(#candidates, require("nvim-labels.config").options.keys)
  local chosen_label
  for index, candidate in ipairs(candidates) do
    if candidate.row == target_row and candidate.col == target_col then
      chosen_label = labels_for_candidates[index]
    end
  end
  assert(chosen_label, "no target at " .. target_row .. ":" .. target_col)

  vim.api.nvim_feedkeys(chosen_label, "t", false)
  labels.delete()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false), vim.fn.getreg('"')
end

do
  local result, register = delete_to({ "alpha beta gamma" }, { 1, 0 }, 0, 6)
  check("delete right stops before the hinted word, like dw", vim.deep_equal(result, { "beta gamma" }), vim.inspect(result))
  check("delete right fills the unnamed register", register == "alpha ", register)

  result, register = delete_to({ "alpha beta gamma" }, { 1, 11 }, 0, 6)
  check("delete left keeps the cursor char, like db", vim.deep_equal(result, { "alpha gamma" }), vim.inspect(result))
  check("delete left fills the unnamed register", register == "beta ", register)

  result = delete_to({ "alpha beta", "gamma delta" }, { 1, 6 }, 1, 6)
  check("delete to a hint on the line below stops before it", vim.deep_equal(result, { "alpha delta" }), vim.inspect(result))

  result, register = delete_to({ "alpha beta", "gamma delta" }, { 2, 6 }, 0, 6)
  check("delete to a hint on the line above", vim.deep_equal(result, { "alpha delta" }), vim.inspect(result))
  check("multi-line delete register holds the span", register == "beta\ngamma ", vim.inspect(register))

  result = delete_to({ "alpha beta", "gamma delta" }, { 1, 6 }, 1, 0)
  check("hint at column 0 below removes the line break only", vim.deep_equal(result, { "alpha gamma delta" }), vim.inspect(result))

  result = delete_to({ "one", "", "two three" }, { 1, 0 }, 2, 4)
  check("delete across an empty line", vim.deep_equal(result, { "three" }), vim.inspect(result))

  result = delete_to({ "alpha beta gamma" }, { 1, 0 }, 0, 11)
  check("delete up to the last word of a line", vim.deep_equal(result, { "gamma" }), vim.inspect(result))

  result = delete_to({ "alpha beta gamma." }, { 1, 0 }, 0, 11)
  check("delete to a word before trailing punctuation", vim.deep_equal(result, { "gamma." }), vim.inspect(result))

  result = delete_to({ "alpha beta gamma." }, { 1, 0 }, 0, 16)
  check("delete up to a punctuation target leaves it in place", vim.deep_equal(result, { "." }), vim.inspect(result))

  result = delete_to({ "Label-based y" }, { 1, 0 }, 0, 5)
  check("cursor on L, hint on '-' deletes only Label", vim.deep_equal(result, { "-based y" }), vim.inspect(result))

  result = delete_to({ "alpha (beta) gamma" }, { 1, 0 }, 0, 11)
  check("delete up to a closing bracket", vim.deep_equal(result, { ") gamma" }), vim.inspect(result))

  result = delete_to({ "x (alpha beta" }, { 1, 12 }, 0, 2)
  check("delete left up to a bracket removes it, keeps the cursor char", vim.deep_equal(result, { "x a" }), vim.inspect(result))

  local punctuation_columns = {}
  scratch({ "neovim. nvim-labels" })
  vim.api.nvim_win_set_cursor(0, { 1, 18 })
  for _, t in ipairs(targets.collect(0)) do
    punctuation_columns[#punctuation_columns + 1] = t.col
  end
  check(
    "words follow Vim: neovim, '.', nvim, '-' are separate targets",
    vim.deep_equal(punctuation_columns, { 0, 6, 8, 12 }),
    vim.inspect(punctuation_columns)
  )

  result = delete_to({ "x fooBar baz" }, { 1, 0 }, 0, 2)
  check("delete does not swallow adjacent subwords", vim.deep_equal(result, { "fooBar baz" }), vim.inspect(result))

  result = delete_to({ "alpha beta gamma", "delta" }, { 2, 0 }, 0, 11)
  check("hint on the line above joins the remainder", vim.deep_equal(result, { "alpha beta delta" }), vim.inspect(result))
end

do
  scratch({ "fooBar baz", "cursor line" })
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  local stops = {}
  for _, t in ipairs(targets.collect(0)) do
    if t.row == 0 then
      stops[#stops + 1] = t.stop
    end
  end
  check("targets carry the exclusive end of their (sub)word", vim.deep_equal(stops, { 3, 6, 10 }), vim.inspect(stops))
end

do
  local result = delete_to({ "fooBar baz" }, { 1, 0 }, 0, 3)
  check("delete to a subword ends at that subword, not the whole identifier", vim.deep_equal(result, { "Bar baz" }), vim.inspect(result))
end

do
  vim.o.selection = "exclusive"
  local result = delete_to({ "alpha beta", "gamma delta" }, { 1, 6 }, 1, 6)
  check("delete is correct under selection=exclusive", vim.deep_equal(result, { "alpha delta" }), vim.inspect(result))
  check("selection option is restored after delete", vim.o.selection == "exclusive", vim.o.selection)
  vim.o.selection = "inclusive"
end

do
  scratch({ "alpha beta gamma" })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "t", false)
  labels.delete()
  check(
    "esc cancels delete without changing the buffer",
    vim.deep_equal(vim.api.nvim_buf_get_lines(0, 0, -1, false), { "alpha beta gamma" })
  )
end

do
  local input = require("nvim-labels.input")
  local original_run = input.run
  local function label_columns(run_picker)
    scratch({ "alpha beta gamma" })
    vim.api.nvim_win_set_cursor(0, { 1, 6 })
    local columns
    input.run = function()
      local namespace = vim.api.nvim_get_namespaces()["nvim-labels"]
      columns = {}
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, namespace, 0, -1, { details = true })) do
        if mark[4].virt_text then
          columns[#columns + 1] = mark[3]
        end
      end
      table.sort(columns)
      return nil
    end
    run_picker()
    input.run = original_run
    return columns
  end

  local delete_columns = label_columns(labels.delete)
  check(
    "delete labels sit at word starts, like jump",
    vim.deep_equal(delete_columns, { 0, 11 }),
    vim.inspect(delete_columns)
  )
  local jump_columns = label_columns(labels.jump)
  check("jump keeps labels at word starts", vim.deep_equal(jump_columns, { 0, 11 }), vim.inspect(jump_columns))
end

-- Default targets match Vim's `w` / `b` stops.
do
  local config_options = require("nvim-labels.config").options
  local saved = { subwords = config_options.subwords }
  config_options.subwords = false
  scratch({ "fooBar, baz_qux-x é—ü", "", "  ", "end" })
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  local stops = {}
  for _, t in ipairs(targets.collect(0)) do
    stops[#stops + 1] = t.row .. ":" .. t.col
  end
  -- Vim w from 1:0 stops at: fooBar , baz_qux - x é — ü, then the empty line (no stop on blank-only line)
  check("defaults mirror w: classes, empty line, no subwords", vim.deep_equal(stops, { "0:0", "0:6", "0:8", "0:15", "0:16", "0:18", "0:20", "0:23", "1:0" }), vim.inspect(stops))
  config_options.subwords = saved.subwords
end

-- visual(): hints in visual mode.
do
  local input = require("nvim-labels.input")
  scratch({ "alpha beta gamma", "delta epsilon" })
  local function visual_target_label()
    local candidates = targets.collect(0)
    targets.sort_by_distance(candidates, 0, 0)
    local visual_keys = vim.fn.substitute(require("nvim-labels.config").options.keys, "[hjkl]", "", "g")
    local generated = label.generate(#candidates, visual_keys)
    for index, candidate in ipairs(candidates) do
      if candidate.row == 0 and candidate.col == 11 then
        return generated[index]
      end
    end
  end
  local hint = visual_target_label()
  vim.api.nvim_feedkeys(hint, "t", false)
  labels.visual()
  local position = vim.api.nvim_win_get_cursor(0)
  check("visual hint extends the selection to the word start", vim.fn.mode() == "v" and position[1] == 1 and position[2] == 11, vim.fn.mode() .. vim.inspect(position))
  check("visual selection is anchored at the start", vim.fn.getpos("v")[3] == 1, vim.inspect(vim.fn.getpos("v")))
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "x", false)

  scratch({ "alpha beta gamma" })
  vim.api.nvim_feedkeys("l", "t", false)
  labels.visual()
  local replayed = vim.fn.getcharstr()
  check("hjkl dismiss the hints and are replayed, staying in visual mode", replayed == "l" and vim.fn.mode() == "v", replayed .. vim.fn.mode())
  local namespace = vim.api.nvim_get_namespaces()["nvim-labels"]
  check("hints are gone after dismissing", #vim.api.nvim_buf_get_extmarks(0, namespace, 0, -1, {}) == 0)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "x", false)

  scratch({ "alpha beta gamma" })
  local original_run = input.run
  local shown = {}
  input.run = function()
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, namespace, 0, -1, { details = true })) do
      if mark[4].virt_text then
        shown[#shown + 1] = mark[4].virt_text[1][1]
      end
    end
    return nil, nil
  end
  labels.visual()
  input.run = original_run
  local uses_reserved = false
  for _, text in ipairs(shown) do
    uses_reserved = uses_reserved or text:find("[hjkl]") ~= nil
  end
  check("visual labels never use hjkl", #shown > 0 and not uses_reserved, vim.inspect(shown))
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "x", false)
end

-- Highlights survive :colorscheme (which runs :hi clear).
vim.cmd("colorscheme blue")
check("LabelPick re-applied after colorscheme", next(vim.api.nvim_get_hl(0, { name = "LabelPick" })) ~= nil)

print(failures == 0 and "all passed" or failures .. " failure(s)")
os.exit(failures == 0 and 0 or 1)
