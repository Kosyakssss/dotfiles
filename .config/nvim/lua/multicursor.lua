-- Native multicursor helpers built on Neovim 0.13's nvim.multicursor engine.
--
-- Mental model:
--   Plain keys = Vim (+ native 0.13: Q, q=, zq, gQ, g<C-a>, <C-l>).
--   Visual s/S = select / split regex inside selection(s).
--   Alt layer  = multicursor selection manipulation (Shift = opposite/inverse):
--     <M-s>         select regex across whole buffer (lands in Visual + follow)
--     <M-k> / <M-K> keep / drop cursors or selections matching regex
--     <M-c> / <M-C> add cursor down / up at same column (skipping shorter lines)
--     ( / )         rotate primary cursor prev / next (when multicursors active)
--     <M-(> / <M-)> rotate selection contents left / right
--     <M-x> / <M-,> drop primary cursor and move to next
--     <M-a>         align cursors vertically (multi-column aware)

local M = {}

local MC_NS = vim.api.nvim_create_namespace("nvim.multicursor")
local VIS_NS = vim.api.nvim_create_namespace("nvim.multicursor.visual")

local function is_active()
  return #vim.api.nvim_buf_get_extmarks(0, MC_NS, 0, -1, { limit = 1 }) > 0
end

local function is_visual()
  local m = vim.fn.mode()
  return m == "v" or m == "V" or m == "\22"
end

local function char_byte_len(line, col0)
  if col0 >= #line then return 0 end
  local ch = vim.fn.strcharpart(line:sub(col0 + 1), 0, 1)
  return math.max(1, #ch)
end

local function line_text(row0)
  return vim.api.nvim_buf_get_lines(0, row0, row0 + 1, false)[1] or ""
end

local function sort_ranges(ranges)
  table.sort(ranges, function(a, b)
    if a.sr ~= b.sr then return a.sr < b.sr end
    if a.sc ~= b.sc then return a.sc < b.sc end
    if a.er ~= b.er then return a.er < b.er end
    return a.ec < b.ec
  end)
end

local function range_eq(a, b)
  return a.sr == b.sr and a.sc == b.sc and a.er == b.er and a.ec == b.ec
end

-- Returns sorted visual ranges { sr, sc, er, ec } (0-based, end-exclusive)
-- and the 1-based index of the primary range.
local function get_visual_ranges()
  local mode = vim.fn.mode()
  local ranges = {}
  local primary

  if mode == "\22" then
    for _, seg in ipairs(vim.fn.getregionpos(vim.fn.getpos("v"), vim.fn.getpos("."), { type = mode })) do
      local sr, sc = seg[1][2] - 1, seg[1][3] - 1
      local er, ec = seg[2][2] - 1, seg[2][3] - 1
      local l = line_text(er)
      local ec_excl = math.min(#l, ec + char_byte_len(l, ec))
      ranges[#ranges + 1] = { sr = sr, sc = sc, er = er, ec = ec_excl }
    end
    primary = ranges[1]
  else
    local p1 = vim.fn.getpos("v")
    local p2 = vim.fn.getpos(".")
    local r1, c1 = p1[2] - 1, p1[3] - 1
    local r2, c2 = p2[2] - 1, p2[3] - 1
    if r1 > r2 or (r1 == r2 and c1 > c2) then
      r1, c1, r2, c2 = r2, c2, r1, c1
    end
    local l2 = line_text(r2)
    if mode == "V" then
      c1 = 0
      c2 = #l2
    else
      c2 = math.min(#l2, c2 + char_byte_len(l2, c2))
    end
    primary = { sr = r1, sc = c1, er = r2, ec = c2 }
    ranges[1] = primary

    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(0, VIS_NS, 0, -1, { details = true })) do
      local d = m[4]
      local r = { sr = m[2], sc = m[3], er = d.end_row, ec = d.end_col }
      if not range_eq(r, primary) then
        ranges[#ranges + 1] = r
      end
    end
  end

  sort_ranges(ranges)
  local pidx = 1
  if primary then
    for i, r in ipairs(ranges) do
      if range_eq(r, primary) then
        pidx = i
        break
      end
    end
  end
  return ranges, pidx
end

-- Returns sorted unique normal-mode cursor positions { row, col } (0-based)
-- and the 1-based index of the primary cursor.
local function get_normal_cursors()
  local cur = vim.api.nvim_win_get_cursor(0)
  local prow, pcol = cur[1] - 1, cur[2]
  local last = vim.api.nvim_buf_line_count(0)
  local pts = { { row = prow, col = pcol } }
  local seen = { [prow .. ":" .. pcol] = true }

  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(0, MC_NS, 0, -1, {})) do
    local r, c = m[2], m[3]
    local key = r .. ":" .. c
    if r < last and not seen[key] then
      seen[key] = true
      pts[#pts + 1] = { row = r, col = c }
    end
  end

  table.sort(pts, function(a, b)
    if a.row ~= b.row then return a.row < b.row end
    return a.col < b.col
  end)

  local pidx = 1
  for i, p in ipairs(pts) do
    if p.row == prow and p.col == pcol then
      pidx = i
      break
    end
  end
  return pts, pidx
end

local function set_normal_cursors(pts, pidx)
  vim.api.nvim_buf_clear_namespace(0, MC_NS, 0, -1)
  if #pts == 0 then return end
  pidx = math.max(1, math.min(pidx or 1, #pts))
  local p = pts[pidx]
  vim.api.nvim_win_set_cursor(0, { p.row + 1, p.col })
  if #pts > 1 then
    for i, pt in ipairs(pts) do
      if i ~= pidx then
        vim.api.nvim_buf_set_extmark(0, MC_NS, pt.row, pt.col, {})
      end
    end
  end
end

local function exit_visual()
  if is_visual() then
    vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
  end
end

-- Select a single 0-based end-exclusive range in Visual charwise mode.
local function select_single(r)
  exit_visual()
  vim.api.nvim_buf_clear_namespace(0, MC_NS, 0, -1)
  local end_line = line_text(r.er)
  local end_col = r.ec
  if end_col > 0 then
    -- Step back one UTF-8 character from exclusive end_col.
    local prefix = end_line:sub(1, end_col)
    local chars = vim.fn.strchars(prefix)
    end_col = chars > 0 and #vim.fn.strcharpart(prefix, 0, chars - 1) or 0
  end
  vim.api.nvim_win_set_cursor(0, { r.sr + 1, r.sc })
  vim.api.nvim_feedkeys("v", "nx", false)
  vim.api.nvim_win_set_cursor(0, { r.er + 1, end_col })
end

-- Hydrate arbitrary 0-based end-exclusive ranges into live native Visual multi-selections
-- with follow mode enabled, keeping `@/` and search highlight untouched.
local function set_selections(ranges, primary_idx)
  local valid = {}
  local mapped_primary = 1
  for i, r in ipairs(ranges) do
    if r.er > r.sr or r.ec > r.sc then
      valid[#valid + 1] = r
      if i == (primary_idx or 1) then
        mapped_primary = #valid
      end
    end
  end

  if #valid == 0 then
    vim.api.nvim_echo({ { "No selections" } }, false, {})
    return
  end

  if #valid == 1 then
    select_single(valid[1])
    return
  end

  exit_visual()
  vim.api.nvim_buf_clear_namespace(0, MC_NS, 0, -1)

  local parts = {}
  for _, r in ipairs(valid) do
    parts[#parts + 1] = string.format(
      [[\%%%dl\%%%dc\_.\{-}\%%%dl\%%%dc]],
      r.sr + 1, r.sc + 1, r.er + 1, r.ec + 1
    )
  end

  local saved_reg = vim.fn.getreg("/")
  local saved_type = vim.fn.getregtype("/")
  local saved_hl = vim.v.hlsearch
  local saved_ws = vim.o.wrapscan

  vim.o.wrapscan = true
  vim.fn.setreg("/", table.concat(parts, [[\|]]))

  local target = valid[mapped_primary]
  vim.api.nvim_win_set_cursor(0, { target.sr + 1, target.sc })

  vim.api.nvim_feedkeys(vim.keycode("zqn1q=gv"), "nt", false)
  vim.schedule(function()
    vim.fn.setreg("/", saved_reg, saved_type)
    vim.o.wrapscan = saved_ws
    if saved_hl == 0 then
      vim.cmd.nohlsearch()
    end
    vim.api.nvim_echo({}, false, {})
  end)
end

local function prompt_regex(prompt)
  local ok, pat = pcall(vim.fn.input, prompt)
  if not ok or pat == "" then return nil end
  return pat
end

-- Map a 0-based byte offset inside `lines` (joined by "\n") anchored at (sr, sc)
-- back to buffer (row0, col0).
local function offset_to_pos(sr, sc, lines, offset)
  local rem = offset
  for i, l in ipairs(lines) do
    if rem <= #l then
      return sr + i - 1, (i == 1 and sc or 0) + rem
    end
    rem = rem - #l - 1 -- +1 for "\n"
  end
  local last = #lines
  return sr + last - 1, (last == 1 and sc or 0) + #lines[last]
end

local function find_matches_in_text(text, pat)
  local matches = {}
  local pos = 0
  while pos <= #text do
    local res = vim.fn.matchstrpos(text, pat, pos)
    local s, e = res[2], res[3]
    if s == -1 then break end
    matches[#matches + 1] = { s = s, e = e }
    if e > s then
      pos = e
    else
      if pos >= #text then break end
      pos = pos + char_byte_len(text, pos)
    end
  end
  return matches
end

-- 1. Select regex matches inside current Visual selection(s).
function M.select_regex_visual()
  local ranges = get_visual_ranges()
  local pat = prompt_regex("Select regex: ")
  if not pat then return end

  local found = {}
  for _, r in ipairs(ranges) do
    local lines = vim.api.nvim_buf_get_text(0, r.sr, r.sc, r.er, r.ec, {})
    local text = table.concat(lines, "\n")
    local ok, matches = pcall(find_matches_in_text, text, pat)
    if not ok then
      vim.api.nvim_echo({ { "Invalid regex: " .. pat, "ErrorMsg" } }, false, {})
      return
    end
    for _, m in ipairs(matches) do
      if m.e > m.s then
        local msr, msc = offset_to_pos(r.sr, r.sc, lines, m.s)
        local mer, mec = offset_to_pos(r.sr, r.sc, lines, m.e)
        found[#found + 1] = { sr = msr, sc = msc, er = mer, ec = mec }
      end
    end
  end

  if #found == 0 then
    vim.api.nvim_echo({ { "No matches: " .. pat } }, false, {})
    return
  end
  set_selections(found, 1)
end

-- 2. Select regex matches across whole buffer (Normal <M-s>), landing in Visual + follow.
function M.select_regex_buffer()
  local pat = prompt_regex("Select regex: ")
  if not pat then return end

  local orig_cur = vim.api.nvim_win_get_cursor(0)
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local ok, first = pcall(vim.fn.searchpos, pat, "cnw")
  if not ok then
    vim.api.nvim_win_set_cursor(0, orig_cur)
    vim.api.nvim_echo({ { "Invalid regex: " .. pat, "ErrorMsg" } }, false, {})
    return
  end
  if first[1] == 0 then
    vim.api.nvim_win_set_cursor(0, orig_cur)
    vim.api.nvim_echo({ { "No matches: " .. pat } }, false, {})
    return
  end

  vim.api.nvim_buf_clear_namespace(0, MC_NS, 0, -1)
  vim.api.nvim_win_set_cursor(0, { first[1], first[2] - 1 })
  local second = vim.fn.searchpos(pat, "nW")
  if second[1] == 0 then
    -- Only a single match in the buffer: select it cleanly (supports multiline).
    local endpos = vim.fn.searchpos(pat, "cenW")
    local er, ec0 = endpos[1] - 1, endpos[2] - 1
    local el = line_text(er)
    select_single({
      sr = first[1] - 1,
      sc = first[2] - 1,
      er = er,
      ec = math.min(#el, ec0 + char_byte_len(el, ec0)),
    })
    return
  end

  local saved_ws = vim.o.wrapscan
  vim.o.wrapscan = true
  vim.fn.setreg("/", pat)
  vim.api.nvim_feedkeys(vim.keycode("zqn1q=gv"), "nt", false)
  vim.schedule(function()
    vim.o.wrapscan = saved_ws
  end)
end

-- 3. Split Visual selection(s) on regex delimiter (Visual S).
function M.split_regex_visual()
  local ranges = get_visual_ranges()
  local pat = prompt_regex("Split regex: ")
  if not pat then return end

  local pieces = {}
  for _, r in ipairs(ranges) do
    local lines = vim.api.nvim_buf_get_text(0, r.sr, r.sc, r.er, r.ec, {})
    local text = table.concat(lines, "\n")
    local ok, matches = pcall(find_matches_in_text, text, pat)
    if not ok then
      vim.api.nvim_echo({ { "Invalid regex: " .. pat, "ErrorMsg" } }, false, {})
      return
    end
    local prev = 0
    for _, m in ipairs(matches) do
      if m.s > prev then
        local psr, psc = offset_to_pos(r.sr, r.sc, lines, prev)
        local per, pec = offset_to_pos(r.sr, r.sc, lines, m.s)
        pieces[#pieces + 1] = { sr = psr, sc = psc, er = per, ec = pec }
      end
      prev = m.e
    end
    if prev < #text then
      local psr, psc = offset_to_pos(r.sr, r.sc, lines, prev)
      local per, pec = offset_to_pos(r.sr, r.sc, lines, #text)
      pieces[#pieces + 1] = { sr = psr, sc = psc, er = per, ec = pec }
    end
  end

  if #pieces == 0 then
    vim.api.nvim_echo({ { "Nothing left after split" } }, false, {})
    return
  end
  set_selections(pieces, 1)
end

-- 4. Keep (keep=true) or drop (keep=false) cursors/selections matching regex.
function M.filter_regex(keep)
  local pat = prompt_regex(keep and "Keep regex: " or "Drop regex: ")
  if not pat then return end

  if is_visual() then
    local ranges, pidx = get_visual_ranges()
    local kept = {}
    local new_pidx = 1
    for i, r in ipairs(ranges) do
      local lines = vim.api.nvim_buf_get_text(0, r.sr, r.sc, r.er, r.ec, {})
      local ok, idx = pcall(vim.fn.match, table.concat(lines, "\n"), pat)
      if not ok then
        vim.api.nvim_echo({ { "Invalid regex: " .. pat, "ErrorMsg" } }, false, {})
        return
      end
      if (idx ~= -1) == keep then
        kept[#kept + 1] = r
        if i == pidx then new_pidx = #kept end
      end
    end
    if #kept == 0 then
      vim.api.nvim_echo({ { "No selections matched filter" } }, false, {})
      return
    end
    set_selections(kept, new_pidx)
  else
    local pts, pidx = get_normal_cursors()
    local kept = {}
    local new_pidx = 1
    for i, pt in ipairs(pts) do
      local ok, idx = pcall(vim.fn.match, line_text(pt.row), pat)
      if not ok then
        vim.api.nvim_echo({ { "Invalid regex: " .. pat, "ErrorMsg" } }, false, {})
        return
      end
      if (idx ~= -1) == keep then
        kept[#kept + 1] = pt
        if i == pidx then new_pidx = #kept end
      end
    end
    if #kept == 0 then
      vim.api.nvim_echo({ { "No cursors matched filter" } }, false, {})
      return
    end
    set_normal_cursors(kept, new_pidx)
  end
end

-- 5. Rotate selection contents forward (dir=1, <M-)>) or backward (dir=-1, <M-(>).
function M.rotate_contents(dir)
  if not is_visual() then return end
  local ranges, pidx = get_visual_ranges()
  local n = #ranges
  if n < 2 then return end

  local count = vim.v.count1
  local shift = (dir * count) % n
  if shift == 0 then return end

  local texts = {}
  for i, r in ipairs(ranges) do
    texts[i] = vim.api.nvim_buf_get_text(0, r.sr, r.sc, r.er, r.ec, {})
  end

  local rotated = {}
  for i = 1, n do
    -- dir = 1: [A, B, C] -> [C, A, B]; dir = -1: [A, B, C] -> [B, C, A]
    local src = ((i - 1 - shift) % n) + 1
    rotated[i] = texts[src]
  end

  -- Compute post-edit ranges top-to-bottom.
  local new_ranges = {}
  local row_delta, col_delta, prev_orig_er = 0, 0, -1
  for i = 1, n do
    local o = ranges[i]
    local t = rotated[i]
    local nsr = o.sr + row_delta
    local nsc = (o.sr == prev_orig_er) and (o.sc + col_delta) or o.sc
    local ner, nec
    if #t == 1 then
      ner = nsr
      nec = nsc + #t[1]
    else
      ner = nsr + #t - 1
      nec = #t[#t]
    end
    new_ranges[i] = { sr = nsr, sc = nsc, er = ner, ec = nec }
    row_delta = ner - o.er
    col_delta = nec - o.ec
    prev_orig_er = o.er
  end

  exit_visual()
  vim.api.nvim_buf_clear_namespace(0, MC_NS, 0, -1)

  -- Apply bottom-to-top so earlier offsets remain valid in one undo block.
  for i = n, 1, -1 do
    local o = ranges[i]
    vim.api.nvim_buf_set_text(0, o.sr, o.sc, o.er, o.ec, rotated[i])
  end

  set_selections(new_ranges, pidx)
end

-- 6. Add cursor down (dir=1, <M-c>) or up (dir=-1, <M-C>) at same column, skipping shorter lines.
function M.add_cursor_vertical(dir)
  local count = vim.v.count1
  local last = vim.api.nvim_buf_line_count(0)

  if is_visual() then
    local ranges, pidx = get_visual_ranges()
    local cur = ranges[pidx]
    local width_lines = cur.er - cur.sr
    local added = vim.deepcopy(ranges)
    local r = cur.sr
    local target_idx = pidx

    for _ = 1, count do
      local candidate = r + dir
      while candidate >= 0 and candidate + width_lines < last do
        local start_l = line_text(candidate)
        local end_l = line_text(candidate + width_lines)
        local fits_start = cur.sc == 0 or cur.sc < #start_l
        local fits_end = cur.ec <= #end_l and (width_lines > 0 or cur.ec > cur.sc)
        if fits_start and fits_end then
          local nr = { sr = candidate, sc = cur.sc, er = candidate + width_lines, ec = cur.ec }
          local dup = false
          for _, ex in ipairs(added) do
            if range_eq(ex, nr) then dup = true; break end
          end
          if not dup then
            added[#added + 1] = nr
            r = candidate
            break
          end
        end
        candidate = candidate + dir
      end
    end

    if #added == #ranges then return end
    local last_added = added[#added]
    sort_ranges(added)
    for i, x in ipairs(added) do
      if range_eq(x, last_added) then target_idx = i; break end
    end
    set_selections(added, target_idx)
    return
  end

  local cur = vim.api.nvim_win_get_cursor(0)
  local row, col = cur[1] - 1, cur[2]
  local moved = false

  for _ = 1, count do
    local candidate = row + dir
    while candidate >= 0 and candidate < last do
      local l = line_text(candidate)
      if col == 0 or col < #l then
        vim.api.nvim_buf_set_extmark(0, MC_NS, row, col, {})
        row = candidate
        moved = true
        break
      end
      candidate = candidate + dir
    end
  end

  if moved then
    vim.api.nvim_win_set_cursor(0, { row + 1, col })
    vim.o.follow = true
  end
end

-- 7. Rotate primary cursor forward (dir=1, `)`) or backward (dir=-1, `(`).
function M.rotate_primary(dir)
  local count = vim.v.count1
  if is_visual() then
    local ranges, pidx = get_visual_ranges()
    if #ranges < 2 then
      vim.api.nvim_feedkeys(tostring(count) .. (dir > 0 and ")" or "("), "nt", false)
      return
    end
    local next_idx = ((pidx - 1 + dir * count) % #ranges) + 1
    set_selections(ranges, next_idx)
    return
  end

  if not is_active() then
    vim.api.nvim_feedkeys(tostring(count) .. (dir > 0 and ")" or "("), "nt", false)
    return
  end

  local pts, pidx = get_normal_cursors()
  if #pts < 2 then return end
  local next_idx = ((pidx - 1 + dir * count) % #pts) + 1
  set_normal_cursors(pts, next_idx)
end

-- 8. Drop primary cursor and move focus to the next cursor (<M-x> / <M-,>).
function M.drop_primary()
  if is_visual() then
    local ranges, pidx = get_visual_ranges()
    if #ranges < 2 then return end
    table.remove(ranges, pidx)
    local next_idx = pidx <= #ranges and pidx or 1
    set_selections(ranges, next_idx)
    return
  end

  if not is_active() then return end
  local pts, pidx = get_normal_cursors()
  if #pts < 2 then return end
  table.remove(pts, pidx)
  local next_idx = pidx <= #pts and pidx or 1
  set_normal_cursors(pts, next_idx)
end

-- 9. Align cursors vertically (multi-column aware, <M-a>).
function M.align()
  local visual = is_visual()
  local items, pidx

  if visual then
    items, pidx = get_visual_ranges()
    if #items < 2 then return end
  else
    if not is_active() then return end
    items, pidx = get_normal_cursors()
    if #items < 2 then return end
  end

  -- Group item indices by starting row, preserving left-to-right column order.
  local rows_order = {}
  local by_row = {}
  for i, it in ipairs(items) do
    local r = visual and it.sr or it.row
    if not by_row[r] then
      by_row[r] = {}
      rows_order[#rows_order + 1] = r
    end
    by_row[r][#by_row[r] + 1] = i
  end

  local max_cols = 0
  for _, r in ipairs(rows_order) do
    if #by_row[r] > max_cols then max_cols = #by_row[r] end
  end

  -- Snapshot mutable lines so we compute multi-column padding accurately before writing.
  local buf_lines = {}
  for _, r in ipairs(rows_order) do
    buf_lines[r] = line_text(r)
  end

  -- Track current byte column of each item as earlier columns insert spaces.
  local updated = vim.deepcopy(items)

  for k = 1, max_cols do
    local target_vcol = 0
    local vcols = {}
    for _, r in ipairs(rows_order) do
      local idx = by_row[r][k]
      if idx then
        local c = visual and updated[idx].sc or updated[idx].col
        local vc = vim.fn.strdisplaywidth(buf_lines[r]:sub(1, c))
        vcols[r] = vc
        if vc > target_vcol then target_vcol = vc end
      end
    end

    for _, r in ipairs(rows_order) do
      local idx = by_row[r][k]
      if idx then
        local pad = target_vcol - vcols[r]
        if pad > 0 then
          local c = visual and updated[idx].sc or updated[idx].col
          local spaces = string.rep(" ", pad)
          buf_lines[r] = buf_lines[r]:sub(1, c) .. spaces .. buf_lines[r]:sub(c + 1)
          -- Shift this item and all later items on the same row.
          for j = k, #by_row[r] do
            local jidx = by_row[r][j]
            if visual then
              updated[jidx].sc = updated[jidx].sc + pad
              if updated[jidx].er == r then
                updated[jidx].ec = updated[jidx].ec + pad
              end
            else
              updated[jidx].col = updated[jidx].col + pad
            end
          end
        end
      end
    end
  end

  if visual then
    exit_visual()
  end
  vim.api.nvim_buf_clear_namespace(0, MC_NS, 0, -1)

  for _, r in ipairs(rows_order) do
    vim.api.nvim_buf_set_lines(0, r, r + 1, false, { buf_lines[r] })
  end

  if visual then
    set_selections(updated, pidx)
  else
    set_normal_cursors(updated, pidx)
  end
end

function M.setup()
  local map = vim.keymap.set
  map("x", "s", M.select_regex_visual, { desc = "Multicursor: select regex inside selection" })
  map("x", "S", M.split_regex_visual, { desc = "Multicursor: split selection on regex" })
  map("n", "<M-s>", M.select_regex_buffer, { desc = "Multicursor: select regex in buffer" })

  map({ "n", "x" }, "<M-k>", function() M.filter_regex(true) end, { desc = "Multicursor: keep matching regex" })
  map({ "n", "x" }, "<M-K>", function() M.filter_regex(false) end, { desc = "Multicursor: drop matching regex" })

  map({ "n", "x" }, "<M-c>", function() M.add_cursor_vertical(1) end, { desc = "Multicursor: add cursor down" })
  map({ "n", "x" }, "<M-C>", function() M.add_cursor_vertical(-1) end, { desc = "Multicursor: add cursor up" })

  map({ "n", "x" }, "(", function() M.rotate_primary(-1) end, { desc = "Multicursor: previous cursor" })
  map({ "n", "x" }, ")", function() M.rotate_primary(1) end, { desc = "Multicursor: next cursor" })
  map("x", "<M-(>", function() M.rotate_contents(-1) end, { desc = "Multicursor: rotate contents left" })
  map("x", "<M-)>", function() M.rotate_contents(1) end, { desc = "Multicursor: rotate contents right" })

  map({ "n", "x" }, "<M-x>", M.drop_primary, { desc = "Multicursor: drop primary cursor" })
  map({ "n", "x" }, "<M-,>", M.drop_primary, { desc = "Multicursor: drop primary cursor" })

  map({ "n", "x" }, "<M-a>", M.align, { desc = "Multicursor: align cursors" })
end

return M
