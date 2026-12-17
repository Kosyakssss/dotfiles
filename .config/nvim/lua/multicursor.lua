-- Native Normal-first multicursor helpers on top of Neovim 0.13's nvim.multicursor.
--
-- Mental model:
--   Everything lands in Normal mode (with `follow` on) so all Vim commands
--   (i, a, cw, ci", u, w, f, ...) keep working naturally. Per-cursor `gv` is
--   still populated after regex select/split when you want the exact match.
--
--   Plain keys = Vim (+ native 0.13: Q, q=, zq, gQ, g<C-a>, <C-l>).
--   Visual s/S = select / split regex inside selection(s) -> Normal cursors.
--   Alt layer  = multicursor manipulation (Shift = opposite/inverse):
--     <M-s>         select regex across whole buffer -> Normal cursors + follow
--     <M-k> / <M-K> keep / drop cursors matching regex (span text if fresh, else line)
--     <M-c> / <M-C> add cursor down / up at same column (skipping shorter lines)
--     ( / )         rotate primary cursor prev / next (falls back to Vim when inactive)
--     <M-(> / <M-)> rotate contents left / right (Normal: fresh spans or word; Visual: selections)
--     <M-x> / <M-,> drop primary cursor and move to next
--     <M-a>         align cursors vertically (multi-column & UTF-8 aware)

local M = {}

local MC_NS = vim.api.nvim_create_namespace("nvim.multicursor")
local VIS_NS = vim.api.nvim_create_namespace("nvim.multicursor.visual")
local PREVIEW_NS = vim.api.nvim_create_namespace("multicursor.preview")

-- Per-buffer cache of exact spans from s / S / <M-s> / rotate so Normal-mode
-- rotate and same-line filter work without keeping you trapped in Visual mode.
-- Entry: { tick = integer, ranges = { { sr, sc, er, ec }, ... } }
local span_cache = {}

local function is_active()
  return #vim.api.nvim_buf_get_extmarks(0, MC_NS, 0, -1, { limit = 1 }) > 0
end

local function is_visual()
  local m = vim.fn.mode()
  return m == "v" or m == "V" or m == "\22"
end

local function line_text(row0)
  return vim.api.nvim_buf_get_lines(0, row0, row0 + 1, false)[1] or ""
end

local function char_byte_len(line, col0)
  if col0 >= #line then return 0 end
  local ch = vim.fn.strcharpart(line:sub(col0 + 1), 0, 1)
  return math.max(1, #ch)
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

local function exit_visual()
  if is_visual() then
    vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
  end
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

local function set_normal_cursors(pts, pidx, follow)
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
    if follow then
      vim.o.follow = true
    end
  end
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

local function save_spans(ranges)
  local buf = vim.api.nvim_get_current_buf()
  span_cache[buf] = {
    tick = vim.api.nvim_buf_get_changedtick(buf),
    ranges = vim.deepcopy(ranges),
  }
end

local function clear_spans()
  span_cache[vim.api.nvim_get_current_buf()] = nil
end

-- Returns cached spans and primary index only if the buffer has not been edited
-- and every active cursor still sits at the start of its cached span.
local function get_fresh_spans()
  local buf = vim.api.nvim_get_current_buf()
  local entry = span_cache[buf]
  if not entry or entry.tick ~= vim.api.nvim_buf_get_changedtick(buf) then
    return nil
  end
  local pts, pidx = get_normal_cursors()
  if #pts ~= #entry.ranges then
    return nil
  end
  for i, pt in ipairs(pts) do
    local r = entry.ranges[i]
    if pt.row ~= r.sr or pt.col ~= r.sc then
      return nil
    end
  end
  return entry.ranges, pidx
end

-- Place Normal-mode cursors at the start of each range (with follow mode on),
-- cache the exact spans, and populate per-cursor `gv` via `zqn` without entering Visual.
local function set_cursors_from_ranges(ranges, primary_idx, populate_gv)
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
    vim.api.nvim_echo({ { "No matches" } }, false, {})
    return
  end

  sort_ranges(valid)
  exit_visual()
  vim.api.nvim_buf_clear_namespace(0, MC_NS, 0, -1)

  if #valid == 1 then
    local r = valid[1]
    vim.api.nvim_win_set_cursor(0, { r.sr + 1, r.sc })
    save_spans(valid)
    return
  end

  if populate_gv then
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
    save_spans(valid)

    vim.api.nvim_feedkeys(vim.keycode("zqn1q="), "nt", false)
    vim.schedule(function()
      vim.fn.setreg("/", saved_reg, saved_type)
      vim.o.wrapscan = saved_ws
      if saved_hl == 0 then
        vim.cmd.nohlsearch()
      end
      vim.api.nvim_echo({}, false, {})
    end)
    return
  end

  local pts = {}
  for _, r in ipairs(valid) do
    pts[#pts + 1] = { row = r.sr, col = r.sc }
  end
  set_normal_cursors(pts, mapped_primary, true)
  save_spans(valid)
end

local function highlight_ranges(ranges, hl_group, priority)
  local buf = vim.api.nvim_get_current_buf()
  for _, r in ipairs(ranges) do
    if r.er > r.sr or r.ec > r.sc then
      vim.api.nvim_buf_set_extmark(buf, PREVIEW_NS, r.sr, r.sc, {
        end_row = r.er,
        end_col = r.ec,
        hl_group = hl_group,
        priority = priority or 4200,
      })
    end
  end
end

local function prompt_regex(prompt, preview_fn, visual_base)
  local buf = vim.api.nvim_get_current_buf()
  local aug = vim.api.nvim_create_augroup("MulticursorPreview", { clear = true })
  local was_visual = is_visual()

  -- Neovim's native Visual highlight always draws over extmarks, hiding live preview.
  -- Temporarily replace it with a lower-priority Visual extmark so preview highlights
  -- (priority 4200) render crisply on top of the grey selection.
  if was_visual and visual_base then
    exit_visual()
    highlight_ranges(visual_base, "Visual", 4100)
    vim.cmd.redraw()
  end

  if preview_fn then
    vim.api.nvim_create_autocmd("CmdlineChanged", {
      group = aug,
      pattern = "@",
      callback = function()
        vim.api.nvim_buf_clear_namespace(buf, PREVIEW_NS, 0, -1)
        if was_visual and visual_base then
          highlight_ranges(visual_base, "Visual", 4100)
        end
        local pat = vim.fn.getcmdline()
        if pat ~= "" then
          pcall(preview_fn, pat)
        end
        vim.cmd.redraw()
      end,
    })
  end

  local ok, pat = pcall(vim.fn.input, prompt)
  vim.api.nvim_del_augroup_by_id(aug)
  vim.api.nvim_buf_clear_namespace(buf, PREVIEW_NS, 0, -1)
  if not ok or pat == "" then
    if was_visual and visual_base then
      vim.cmd("normal! gv")
    end
    return nil
  end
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
    rem = rem - #l - 1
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

-- Find word range (`\k\+`) containing (row0, col0), or nil if cursor is not on a keyword char.
local function word_range_at(row0, col0)
  local l = line_text(row0)
  if col0 >= #l then return nil end
  local pos = 0
  while pos < #l do
    local res = vim.fn.matchstrpos(l, [[\k\+]], pos)
    local s, e = res[2], res[3]
    if s == -1 then return nil end
    if col0 >= s and col0 < e then
      return { sr = row0, sc = s, er = row0, ec = e }
    end
    if s > col0 then return nil end
    pos = e
  end
  return nil
end

local function match_ranges_in_ranges(ranges, pat)
  local found = {}
  for _, r in ipairs(ranges) do
    local lines = vim.api.nvim_buf_get_text(0, r.sr, r.sc, r.er, r.ec, {})
    local text = table.concat(lines, "\n")
    local matches = find_matches_in_text(text, pat)
    for _, m in ipairs(matches) do
      if m.e > m.s then
        local msr, msc = offset_to_pos(r.sr, r.sc, lines, m.s)
        local mer, mec = offset_to_pos(r.sr, r.sc, lines, m.e)
        found[#found + 1] = { sr = msr, sc = msc, er = mer, ec = mec }
      end
    end
  end
  return found
end

local function split_ranges_in_ranges(ranges, pat)
  local pieces, delims = {}, {}
  for _, r in ipairs(ranges) do
    local lines = vim.api.nvim_buf_get_text(0, r.sr, r.sc, r.er, r.ec, {})
    local text = table.concat(lines, "\n")
    local matches = find_matches_in_text(text, pat)
    local prev = 0
    for _, m in ipairs(matches) do
      if m.s > prev then
        local psr, psc = offset_to_pos(r.sr, r.sc, lines, prev)
        local per, pec = offset_to_pos(r.sr, r.sc, lines, m.s)
        pieces[#pieces + 1] = { sr = psr, sc = psc, er = per, ec = pec }
      end
      if m.e > m.s then
        local dsr, dsc = offset_to_pos(r.sr, r.sc, lines, m.s)
        local der, dec = offset_to_pos(r.sr, r.sc, lines, m.e)
        delims[#delims + 1] = { sr = dsr, sc = dsc, er = der, ec = dec }
      end
      prev = m.e
    end
    if prev < #text then
      local psr, psc = offset_to_pos(r.sr, r.sc, lines, prev)
      local per, pec = offset_to_pos(r.sr, r.sc, lines, #text)
      pieces[#pieces + 1] = { sr = psr, sc = psc, er = per, ec = pec }
    end
  end
  return pieces, delims
end

-- 1. Visual `s`: select regex matches inside current Visual selection(s) -> Normal cursors.
function M.select_regex_visual()
  local ranges = get_visual_ranges()
  local pat = prompt_regex("Select regex: ", function(p)
    highlight_ranges(match_ranges_in_ranges(ranges, p), "Search")
  end, ranges)
  if not pat then return end

  local ok, found = pcall(match_ranges_in_ranges, ranges, pat)
  if not ok then
    vim.api.nvim_echo({ { "Invalid regex: " .. pat, "ErrorMsg" } }, false, {})
    return
  end

  if #found == 0 then
    vim.api.nvim_echo({ { "No matches: " .. pat } }, false, {})
    return
  end
  set_cursors_from_ranges(found, 1, true)
end

-- 2. Normal `<M-s>`: select regex matches across whole buffer -> Normal cursors + follow + `gv`.
function M.select_regex_buffer()
  local top = vim.fn.line("w0") - 1
  local bot = vim.fn.line("w$") - 1
  local vis_lines = vim.api.nvim_buf_get_lines(0, top, bot + 1, false)
  local vis_text = table.concat(vis_lines, "\n")

  local pat = prompt_regex("Select regex: ", function(p)
    local found = {}
    for _, m in ipairs(find_matches_in_text(vis_text, p)) do
      if m.e > m.s then
        local msr, msc = offset_to_pos(top, 0, vis_lines, m.s)
        local mer, mec = offset_to_pos(top, 0, vis_lines, m.e)
        found[#found + 1] = { sr = msr, sc = msc, er = mer, ec = mec }
      end
    end
    highlight_ranges(found, "Search")
  end)
  if not pat then return end

  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local text = table.concat(lines, "\n")
  local ok, matches = pcall(find_matches_in_text, text, pat)
  if not ok then
    vim.api.nvim_echo({ { "Invalid regex: " .. pat, "ErrorMsg" } }, false, {})
    return
  end

  local found = {}
  for _, m in ipairs(matches) do
    if m.e > m.s then
      local msr, msc = offset_to_pos(0, 0, lines, m.s)
      local mer, mec = offset_to_pos(0, 0, lines, m.e)
      found[#found + 1] = { sr = msr, sc = msc, er = mer, ec = mec }
    end
  end

  if #found == 0 then
    vim.api.nvim_echo({ { "No matches: " .. pat } }, false, {})
    return
  end

  vim.api.nvim_buf_clear_namespace(0, MC_NS, 0, -1)
  save_spans(found)

  if #found == 1 then
    vim.api.nvim_win_set_cursor(0, { found[1].sr + 1, found[1].sc })
    return
  end

  local saved_ws = vim.o.wrapscan
  vim.o.wrapscan = true
  vim.fn.setreg("/", pat)
  vim.api.nvim_win_set_cursor(0, { found[1].sr + 1, found[1].sc })
  vim.api.nvim_feedkeys(vim.keycode("zqn1q="), "nt", false)
  vim.schedule(function()
    vim.o.wrapscan = saved_ws
  end)
end

-- 3. Visual `S`: split selection(s) on regex delimiter -> Normal cursors + follow + `gv`.
function M.split_regex_visual()
  local ranges = get_visual_ranges()
  local pat = prompt_regex("Split regex: ", function(p)
    local pieces, delims = split_ranges_in_ranges(ranges, p)
    highlight_ranges(pieces, "Search")
    highlight_ranges(delims, "DiffDelete")
  end, ranges)
  if not pat then return end

  local ok, pieces = pcall(split_ranges_in_ranges, ranges, pat)
  if not ok then
    vim.api.nvim_echo({ { "Invalid regex: " .. pat, "ErrorMsg" } }, false, {})
    return
  end

  if #pieces == 0 then
    vim.api.nvim_echo({ { "Nothing left after split" } }, false, {})
    return
  end
  set_cursors_from_ranges(pieces, 1, true)
end

-- 4. `<M-k>` / `<M-K>`: keep or drop cursors matching regex.
--    Tests each span's text if spans are fresh (or in Visual), otherwise each cursor's line.
function M.filter_regex(keep)
  local ranges, pidx
  local pts, cur_pidx
  if is_visual() then
    ranges, pidx = get_visual_ranges()
  else
    ranges, pidx = get_fresh_spans()
    if not ranges then
      pts, cur_pidx = get_normal_cursors()
    end
  end

  local visual_base = is_visual() and ranges or nil
  local pat = prompt_regex(keep and "Keep regex: " or "Drop regex: ", function(p)
    local kept_hl, drop_hl = {}, {}
    if ranges then
      for _, r in ipairs(ranges) do
        local txt = table.concat(vim.api.nvim_buf_get_text(0, r.sr, r.sc, r.er, r.ec, {}), "\n")
        if (vim.fn.match(txt, p) ~= -1) == keep then
          kept_hl[#kept_hl + 1] = r
        else
          drop_hl[#drop_hl + 1] = r
        end
      end
    else
      for _, pt in ipairs(pts) do
        local l = line_text(pt.row)
        local r = { sr = pt.row, sc = 0, er = pt.row, ec = #l }
        if (vim.fn.match(l, p) ~= -1) == keep then
          kept_hl[#kept_hl + 1] = r
        else
          drop_hl[#drop_hl + 1] = r
        end
      end
    end
    highlight_ranges(kept_hl, "Search")
    highlight_ranges(drop_hl, "DiffDelete")
  end, visual_base)
  if not pat then return end

  if ranges then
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
      vim.api.nvim_echo({ { "No cursors matched filter" } }, false, {})
      return
    end
    set_cursors_from_ranges(kept, new_pidx, true)
    return
  end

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
      if i == cur_pidx then new_pidx = #kept end
    end
  end
  if #kept == 0 then
    vim.api.nvim_echo({ { "No cursors matched filter" } }, false, {})
    return
  end
  clear_spans()
  set_normal_cursors(kept, new_pidx, vim.o.follow)
end

-- 5. `<M-(>` / `<M-)>`: rotate text contents left (dir=-1) or right (dir=1).
--    Works in Visual mode (selected ranges) AND Normal mode (fresh spans from s/S/<M-s>,
--    or the word under each cursor when placed manually), landing cleanly in Normal mode
--    with updated spans cached so repeated taps keep cycling.
function M.rotate_contents(dir)
  local ranges, pidx
  local from_visual = is_visual()

  if from_visual then
    ranges, pidx = get_visual_ranges()
  else
    ranges, pidx = get_fresh_spans()
    if not ranges then
      if not is_active() then return end
      local pts
      pts, pidx = get_normal_cursors()
      ranges = {}
      for _, pt in ipairs(pts) do
        local wr = word_range_at(pt.row, pt.col)
        if not wr then
          vim.api.nvim_echo({ { "Select text or place cursors on words to rotate" } }, false, {})
          return
        end
        ranges[#ranges + 1] = wr
      end
    end
  end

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

  if from_visual then
    exit_visual()
  end
  vim.api.nvim_buf_clear_namespace(0, MC_NS, 0, -1)

  -- Apply bottom-to-top in one undo block.
  for i = n, 1, -1 do
    local o = ranges[i]
    vim.api.nvim_buf_set_text(0, o.sr, o.sc, o.er, o.ec, rotated[i])
  end

  -- Place cursors at each rotated chunk's start in Normal mode, keeping spans cached
  -- so pressing <M-)> / <M-(> again cycles immediately.
  set_cursors_from_ranges(new_ranges, pidx, true)
end

-- 6. `<M-c>` / `<M-C>`: add cursor down (dir=1) or up (dir=-1) at same column, skipping shorter lines.
function M.add_cursor_vertical(dir)
  if is_visual() then
    exit_visual()
  end
  clear_spans()
  local count = vim.v.count1
  local last = vim.api.nvim_buf_line_count(0)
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

-- 7. `(` / `)`: rotate primary cursor backward (dir=-1) or forward (dir=1).
--    Falls back to native Vim sentence motion when multicursors are inactive.
function M.rotate_primary(dir)
  local count = vim.v.count1
  if not is_active() then
    vim.api.nvim_feedkeys(tostring(count) .. (dir > 0 and ")" or "("), "nt", false)
    return
  end

  local pts, pidx = get_normal_cursors()
  if #pts < 2 then return end
  local next_idx = ((pidx - 1 + dir * count) % #pts) + 1
  set_normal_cursors(pts, next_idx, vim.o.follow)
end

-- 8. `<M-x>` / `<M-,>`: drop primary cursor and move focus to the next cursor.
function M.drop_primary()
  if not is_active() then return end
  local spans = get_fresh_spans()
  local pts, pidx = get_normal_cursors()
  if #pts < 2 then return end

  table.remove(pts, pidx)
  local next_idx = pidx <= #pts and pidx or 1
  set_normal_cursors(pts, next_idx, vim.o.follow)

  if spans then
    table.remove(spans, pidx)
    save_spans(spans)
  end
end

-- 9. `<M-a>`: align cursors vertically (multi-column & UTF-8 aware).
function M.align()
  if is_visual() then
    exit_visual()
  end
  if not is_active() then return end

  local spans = get_fresh_spans()
  local items, pidx = get_normal_cursors()
  if #items < 2 then return end

  local rows_order = {}
  local by_row = {}
  for i, it in ipairs(items) do
    local r = it.row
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

  local buf_lines = {}
  for _, r in ipairs(rows_order) do
    buf_lines[r] = line_text(r)
  end

  local updated = vim.deepcopy(items)
  local updated_spans = spans and vim.deepcopy(spans) or nil

  for k = 1, max_cols do
    local target_vcol = 0
    local vcols = {}
    for _, r in ipairs(rows_order) do
      local idx = by_row[r][k]
      if idx then
        local c = updated[idx].col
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
          local c = updated[idx].col
          local spaces = string.rep(" ", pad)
          buf_lines[r] = buf_lines[r]:sub(1, c) .. spaces .. buf_lines[r]:sub(c + 1)
          for j = k, #by_row[r] do
            local jidx = by_row[r][j]
            updated[jidx].col = updated[jidx].col + pad
            if updated_spans then
              updated_spans[jidx].sc = updated_spans[jidx].sc + pad
              if updated_spans[jidx].er == r then
                updated_spans[jidx].ec = updated_spans[jidx].ec + pad
              end
            end
          end
        end
      end
    end
  end

  vim.api.nvim_buf_clear_namespace(0, MC_NS, 0, -1)
  for _, r in ipairs(rows_order) do
    vim.api.nvim_buf_set_lines(0, r, r + 1, false, { buf_lines[r] })
  end

  set_normal_cursors(updated, pidx, vim.o.follow)
  if updated_spans then
    save_spans(updated_spans)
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

  map("n", "(", function() M.rotate_primary(-1) end, { desc = "Multicursor: previous cursor" })
  map("n", ")", function() M.rotate_primary(1) end, { desc = "Multicursor: next cursor" })

  -- Bind standard and Ghostty/Kitty CSI-u shifted Alt-paren variants.
  map({ "n", "x" }, { "<M-(>", "<M-S-(>", "<M-S-9>" }, function() M.rotate_contents(-1) end, { desc = "Multicursor: rotate contents left" })
  map({ "n", "x" }, { "<M-)>", "<M-S-)>", "<M-S-0>" }, function() M.rotate_contents(1) end, { desc = "Multicursor: rotate contents right" })

  map("n", { "<M-x>", "<M-,>" }, M.drop_primary, { desc = "Multicursor: drop primary cursor" })
  map({ "n", "x" }, "<M-a>", M.align, { desc = "Multicursor: align cursors" })
end

return M
