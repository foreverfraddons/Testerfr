-- CC Tester: everything in the addons that has to be tried in the game. Testers pick a test, do what it says, mark it
-- Working or Not working, give the change a thumb up or down and write what they saw. A test is worth
-- more points the longer, harder or farther away it is (tests.py works them out), and points are worth money (Earnings).
--
-- Files and who writes them (contract with ForeverDB Sync: claude/cctester-notes.md):
--   Tests.lua    CCTesterTests   = { at, list = { test, ... } }          written by the app (or tests.py on the developer's PC)
--   Results.lua  CCTesterResults = { at, me, got, failed, by, board }    written by the app
--   CCTesterDB   .mine["<test>@<rev>"] = your result                     read by the app after /reload or logout
local _, own = ...
local S = own.S
if not S then return end
local REV = 4
if S.ModuleRev then S:ModuleRev("Tester", REV) end
local UI = S.UI
local T = { REV = REV }
own.T = T
_G.CCTester = T

local MAXTEXT = 1000                    -- letters of feedback
local db                                -- CCTesterDB
local tests, byId = {}, {}              -- the checked list
local cents = 0.0528374                 -- what a point is worth (the list says)
local res = {}                          -- the checked results file
local onDisk = setmetatable({}, { __mode = "k" })   -- results that were in the saved file when this session began
local win, tbl, board, earn, tabs
local tab, picked, filter, query = 1, nil, "", ""
local draft                             -- the answer being written for the picked test

local function now() return (GetServerTime and GetServerTime()) or time() end
local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
local function tab_(v) return type(v) == "table" and v or {} end
local function str(v) return type(v) == "string" and v or "" end
local function num(v) return type(v) == "number" and v == v and v > -1e10 and v < 1e10 and v or 0 end
local function pts(v) return math.max(0, math.min(1000, math.floor(num(v)))) end
-- text from files and other people: never colours, textures or links
local function safe(s) return (str(s):gsub("|", "||")) end
local function plural(n, one, many) return n .. " " .. (n == 1 and one or (many or one .. "s")) end
local GOOD, BAD, DIM = "|cff7fdc5a", "|cffff6b5a", "|cff9a8f80"

---------------------------------------------------------------------------
-- The two files
---------------------------------------------------------------------------
local KINDS = { new = "New", change = "Changed", fix = "Fixed" }
local function key(t) return t.id .. "@" .. t.rev end

local function readTests()
  wipe(tests); wipe(byId)
  local c = tab_(rawget(_G, "CCTesterTests")).cents
  cents = num(c) > 0 and c or 0.0528374
  for _, r in ipairs(tab_(tab_(rawget(_G, "CCTesterTests")).list)) do
    if type(r) == "table" and str(r.id) ~= "" and str(r.t) ~= "" and not byId[r.id] then
      local t = { id = r.id, rev = math.max(1, math.floor(num(r.rev))), a = str(r.a), n = str(r.n) ~= "" and r.n or str(r.a), f = str(r.f), v = str(r.v),
        t = r.t, x = str(r.x), k = KINDS[r.k] and r.k or "change", p = (r.p == 1 or r.p == 3) and r.p or 2, d = num(r.d),
        needs = str(r.needs), closed = r.closed == true, s = {},
        w = math.max(1, pts(r.w)), m = num(r.m), h = num(r.h), g = num(r.g), o = num(r.o),
        pr = {}, q = str(r.q) }
      for _, s in ipairs(tab_(r.pr)) do if type(s) == "string" and T.Proof and T.Proof:Known(s) and #t.pr < 6 then t.pr[#t.pr + 1] = s end end
      for _, s in ipairs(tab_(r.s)) do if str(s) ~= "" then t.s[#t.s + 1] = s end end
      tests[#tests + 1] = t; byId[t.id] = t
    end
  end
  table.sort(tests, function(a, b)
    if a.p ~= b.p then return a.p < b.p end
    if a.d ~= b.d then return a.d > b.d end
    return a.id < b.id
  end)
end
local function readResults()
  local r = tab_(rawget(_G, "CCTesterResults"))
  res = { at = num(r.at), me = tab_(r.me), got = tab_(r.got), failed = tab_(r.failed), by = tab_(r.by), board = tab_(r.board) }
  if type(res.me.points) == "number" then res.me.points = num(res.me.points) end
  for _, m in pairs(db.mine) do
    -- what the server says about it: refused or voided (failed), arrived (got: remembered, the app may stop listing it),
    -- or known from another PC / account of yours (a "me" row). Its points are the server's, not the game's.
    -- (newly refused: what was seen for it doesn't count for the next answer. Proof.lua reads db.work after this.)
    if res.failed[m.rid] and not m.no and type(db.work) == "table" then db.work[tostring(m.id) .. "@" .. tostring(m.rev)] = nil end
    if res.failed[m.rid] then m.no, m.got, m.once = str(res.failed[m.rid]), nil, nil          -- (changing the answer gives it a new rid)
    else
      m.no = nil
      if res.got[m.rid] and num(res.got[m.rid]) >= num(m.at) then m.got = true end
      if type(res.me.points) == "number" then
        for _, r in ipairs(tab_(res.by[m.id])) do
          if type(r) == "table" and r.me and num(r.rev) == num(m.rev) then
            m.once = true
            if type(r.p) == "number" then m.p = pts(r.p) end
            m.c = r.c == "wait" and "wait" or "ok"
          end
        end
      end
    end
    if type(m.p) ~= "number" then m.p = byId[m.id] and byId[m.id].w or 1 end                 -- saved by 1.0.0: worth what the test is worth now, for good
    onDisk[m] = true
  end
end

---------------------------------------------------------------------------
-- Results
---------------------------------------------------------------------------
-- everybody's results for a test as it is now (rev), newest first; yours from this PC when it has one
function T:Results(t)
  local out, mine = {}, db.mine[key(t)]
  for _, r in ipairs(tab_(res.by[t.id])) do             -- a newer answer of yours from another PC or account counts
    if mine and type(r) == "table" and r.me and num(r.rev) == t.rev and (r.r == "ok" or r.r == "fail") and num(r.at) > num(mine.at) then mine = nil end
  end
  if mine then out[1] = { me = true, w = str(res.me.name) ~= "" and res.me.name or "You", r = mine.r, u = mine.u, x = mine.x, at = mine.at, av = mine.av } end
  for _, r in ipairs(tab_(res.by[t.id])) do
    if type(r) == "table" and num(r.rev) == t.rev and (r.r == "ok" or r.r == "fail") and not (r.me and mine) then
      out[#out + 1] = { me = r.me == true, w = str(r.w) ~= "" and r.w or "A tester", r = r.r, u = num(r.u), x = str(r.x), at = num(r.at), av = str(r.av), p = r.p, server = true }
    end
  end
  table.sort(out, function(a, b) return num(a.at) > num(b.at) end)
  return out
end
function T:Mine(t)
  for _, r in ipairs(self:Results(t)) do if r.me then return r end end
end
function T:Count(t)
  local c = { ok = 0, fail = 0, up = 0, down = 0, n = 0, at = 0 }
  for _, r in ipairs(self:Results(t)) do
    c.n = c.n + 1; c[r.r] = c[r.r] + 1; c.at = math.max(c.at, num(r.at))
    if num(r.u) > 0 then c.up = c.up + 1 elseif num(r.u) < 0 then c.down = c.down + 1 end
  end
  return c
end
-- waiting = saved here, not arrived at the sync server yet
function T:Waiting()
  local n = 0
  local fresh = 0                       -- not even on disk: this session's
  for _, m in pairs(db.mine) do
    if not m.got and not m.no then n = n + 1; if not onDisk[m] then fresh = fresh + 1 end end
  end
  return n, fresh
end
-- points a saved result earned: what the test was worth when it was first answered, so changing the list later takes nothing away
local function worth(m) return pts(m.p) end
-- totals only, to the nearest cent; what one point or one test is worth is never shown
local function money(points) return ("$%.2f"):format(math.floor(points * cents + 0.5) / 100) end
T.Money = money
-- does this saved answer count already (or will it, once sent), or does it wait for an OK?
local function counts(m)
  if m.got or m.once then if m.c then return m.c == "ok" end end
  return m.pr == true
end
-- the server's points plus what it hasn't got. Changing an answer (got before) adds nothing.
function T:Points()
  local n, base = 0, res.me.points
  for _, m in pairs(db.mine) do
    if not m.no and (type(base) ~= "number" or not (m.got or m.once)) and counts(m) then n = n + worth(m) end
  end
  return (type(base) == "number" and base or 0) + n
end
-- points of answers that wait for the developer's OK: the server's count plus those here it hasn't got
function T:Pending()
  local n = type(res.me.points) == "number" and num(res.me.wait) or 0
  for _, m in pairs(db.mine) do
    if not m.no and (type(res.me.points) ~= "number" or not (m.got or m.once)) and not counts(m) then n = n + worth(m) end
  end
  return n
end
function T:ToDo(addon)
  local n = 0
  for _, t in ipairs(tests) do if not t.closed and (not addon or t.a == addon) and not self:Mine(t) then n = n + 1 end end
  return n
end
-- your tests with what each earned, newest first
function T:Earned()
  local out, sum, have = {}, 0, {}
  for k, m in pairs(db.mine) do
    if not m.no then
      local t = byId[m.id]
      have[k] = true
      out[#out + 1] = { n = t and t.n or str(m.a), t = t and t.t or m.id, p = worth(m), at = num(m.at), sent = (m.got or m.once) and true or false, ok = counts(m) }
    end
  end
  for id, l in pairs(type(res.me.points) == "number" and res.by or {}) do
    for _, r in ipairs(tab_(l)) do
      if type(r) == "table" and r.me and type(id) == "string" and not have[id .. "@" .. num(r.rev)] then
        local t = byId[id]
        out[#out + 1] = { n = t and t.n or "", t = t and t.t or id, p = type(r.p) == "number" and pts(r.p) or t and t.w or 1, at = num(r.at), sent = true, ok = r.c ~= "wait" }
      end
    end
  end
  local waits = 0
  for _, e in ipairs(out) do if e.ok then sum = sum + e.p else waits = waits + e.p end end
  local rest, restw = self:Points() - sum, self:Pending() - waits
  if restw ~= 0 then out[#out + 1] = { n = "", t = restw > 0 and "Earlier tests" or "Corrections", p = restw, at = 0, sent = true, ok = false } end
  if rest ~= 0 then out[#out + 1] = { n = "", t = rest > 0 and "Earlier tests" or "Corrections", p = rest, at = 0, sent = true, ok = true } end
  return out
end
function T:Summary()
  local n = self:ToDo()
  return (n == 0 and "Nothing left to test" or plural(n, "thing") .. " to test") .. " - " .. plural(self:Points(), "point") .. ", " .. money(self:Points())
end

local function newId()
  local abc, s = "0123456789abcdefghijklmnopqrstuvwxyz", ""
  for _ = 1, 12 do local i = math.random(36); s = s .. abc:sub(i, i) end
  return s
end
local function meta(folder, field)
  local fn = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  if folder == "" or not fn then return "" end
  local ok, v = pcall(fn, folder, field)
  return ok and str(v) or ""
end
local function loaded(folder)
  local fn = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
  if folder == "" or not fn then return true end
  local ok, v = pcall(fn, folder)
  return not ok or (v and true or false)
end
local function older(have, want)
  local function parts(v) local p = {}; for n in v:gmatch("%d+") do p[#p + 1] = tonumber(n) end return p end
  local a, b = parts(have), parts(want)
  if #a == 0 or #b == 0 then return false end
  for i = 1, math.max(#a, #b) do
    local x, y = a[i] or 0, b[i] or 0
    if x ~= y then return x < y end
  end
  return false
end
-- why this test can't be done right now on this character, or nil
function T:Problem(t)
  if not loaded(t.f) then return t.n .. " isn't loaded on this character." end
  local have = meta(t.f, "Version")
  if t.v ~= "" and have ~= "" and older(have, t.v) then return "This needs " .. t.n .. " " .. t.v .. ", you have " .. have .. ". Update it first." end
end

-- r = "ok" / "fail", u = 1 / -1 / 0, x = feedback -> true, or false and why not
function T:Save(t, r, u, x)
  if r ~= "ok" and r ~= "fail" then return false, "Choose Working or Not working first." end
  x = trim(x)
  if r == "fail" and #x < 3 then return false, "Write what went wrong first." end
  if t.q ~= "" and #x < 3 then return false, "Answer the question first." end
  local old = db.mine[key(t)]
  local at = now()
  local shown = self:Mine(t)
  if shown and at <= num(shown.at) then at = shown.at + 1 end        -- a change is always newer than what it changes
  local all, ev = false, nil
  if T.Proof then all, ev = T.Proof:Evidence(t, r) end
  if old and not old.no and old.pr and old.r == r and not all then all, ev = true, old.ev end     -- seen for this answer before: rewording it keeps that
  local there, state                                                         -- the server has an answer of yours to this test
  if type(res.me.points) == "number" then
    for _, v in ipairs(tab_(res.by[t.id])) do if type(v) == "table" and v.me and num(v.rev) == t.rev then there, state = true, v.c == "wait" and "wait" or "ok" end end
  end
  db.mine[key(t)] = {
    rid = old and not old.no and old.rid or newId(), id = t.id, rev = t.rev, a = t.a, r = r, u = u == 1 and 1 or u == -1 and -1 or 0, x = x, at = at,
    p = old and worth(old) or shown and type(shown.p) == "number" and pts(shown.p) or t.w,
    av = meta(t.f, "Version"), gv = GetBuildInfo and tostring((GetBuildInfo())) or "", lv = UnitLevel and UnitLevel("player") or 0,
    cl = UnitClass and select(2, UnitClass("player")) or "", fa = UnitFactionGroup and UnitFactionGroup("player") or "",
    pr = all and true or nil, ev = ev, c = old and old.c or state,
    once = old and (old.got or old.once) or (shown and shown.server) or there and true or nil,       -- its point is on the server already
  }
  db.drafts[key(t)] = nil
  if T.Proof and T.Proof:IsRunning(t) then T.Proof:Stop() end
  return true
end

-- for Proof.lua
function T:ByKey(k)
  local id, rev = tostring(k):match("^(.*)@(%d+)$")
  local t = id and byId[id]
  return t and t.rev == tonumber(rev) and t or nil
end
function T:Total() return #tests end
T.Now = now

-- old results the server has, for tests that are gone from the list
local function tidy()
  for k, m in pairs(db.mine) do
    if type(k) ~= "string" or type(m) ~= "table" or type(m.rid) ~= "string" or (m.r ~= "ok" and m.r ~= "fail") then db.mine[k] = nil
    elseif #tests > 0 and m.got and not byId[m.id] and now() - num(m.at) > 60 * 86400 then db.mine[k] = nil end
  end
  for k, d in pairs(db.drafts) do
    local id, rev = tostring(k):match("^(.*)@(%d+)$")
    if not id or type(d) ~= "table" or (#tests > 0 and (not byId[id] or byId[id].rev ~= tonumber(rev))) then db.drafts[k] = nil end
  end
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local W, H, LEFT = 1020, 650, 530
local function ago(at)
  if num(at) <= 0 then return "" end
  local s = math.max(0, now() - at)
  if s < 3600 then return math.max(1, math.floor(s / 60)) .. " min ago" end
  if s < 86400 then return math.floor(s / 3600) .. " h ago" end
  return date("%b %d", at)
end
-- the thumb as a small picture in a line of text (the same drawing, turned over for down)
local THUMB = "|T" .. own.MEDIA .. "i_thumb:13:13:0:0:128:128:%s|t"
local UP, DOWN = THUMB:format("0:128:0:128:127:220:90"), THUMB:format("0:128:128:0:255:107:90")
local function thumbs(c)
  return (c.up > 0 and " " .. UP .. (c.up > 1 and c.up or "") or "") .. (c.down > 0 and " " .. DOWN .. (c.down > 1 and c.down or "") or "")
end
local function verdict(c)
  if c.n == 0 then return DIM .. "not tested|r" end
  local s = {}
  if c.ok > 0 then s[#s + 1] = GOOD .. c.ok .. " ok|r" end
  if c.fail > 0 then s[#s + 1] = BAD .. c.fail .. " not|r" end
  return table.concat(s, ", ")
end
T.Verdict = verdict

local function matches(t)
  if filter ~= "" and t.a ~= filter then return false end
  if query == "" then return true end
  return (t.t .. " " .. t.n .. " " .. t.x .. " " .. table.concat(t.s, " ")):lower():find(query, 1, true) ~= nil
end
function T:List()
  local out = {}
  for _, t in ipairs(tests) do
    if matches(t) then
      if tab == 1 then if not t.closed and not self:Mine(t) then out[#out + 1] = t end
      elseif tab == 2 and self:Count(t).n > 0 then out[#out + 1] = t end
    end
  end
  if tab == 2 then
    local at = {}
    for _, t in ipairs(out) do at[t] = self:Count(t).at end
    table.sort(out, function(a, b) if at[a] ~= at[b] then return at[a] > at[b] end return a.id < b.id end)
  end
  return out
end
local function addonOptions()
  local out, have = { { value = "", text = "All addons (" .. T:ToDo() .. " to test)" } }, {}
  local names = {}
  for _, t in ipairs(tests) do if not have[t.a] then have[t.a] = true; names[#names + 1] = t end end
  table.sort(names, function(a, b) return a.n:lower() < b.n:lower() end)
  for _, t in ipairs(names) do out[#out + 1] = { value = t.a, text = safe(t.n) .. " (" .. T:ToDo(t.a) .. ")" } end
  return out
end

-- a button that stays pressed: the two answers and the two thumbs
local function choice(parent, w, label, col, icon, flip, onClick)
  local b = CreateFrame("Button", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  b:SetSize(w, 28)
  if icon then
    b.icon = b:CreateTexture(nil, "ARTWORK"); b.icon:SetSize(18, 18); b.icon:SetTexture(icon)
    b.icon:SetPoint("CENTER")
    if flip then b.icon:SetTexCoord(0, 1, 1, 0) end
  end
  if label then b.text = UI:Text(b, label, nil, "CENTER"); b.text:SetPoint("CENTER") end
  local function paint(self, th)
    th = th or UI:Theme()
    local on = self.on
    local c = (on or self.hot) and col or th.edge
    UI.Flat(self, on and { col[1] * 0.35, col[2] * 0.35, col[3] * 0.35 } or th.panel2, 1, c, 1)
    if self.icon then if on or self.hot then self.icon:SetVertexColor(col[1], col[2], col[3]) else self.icon:SetVertexColor(th.muted[1], th.muted[2], th.muted[3]) end end
    if self.text then if on then self.text:SetTextColor(1, 1, 1) else self.text:SetTextColor(th.text[1], th.text[2], th.text[3]) end end
  end
  UI:Skin(b, paint)
  b:SetScript("OnEnter", function(self) self.hot = true; paint(self) end)
  b:SetScript("OnLeave", function(self) self.hot = false; paint(self) end)
  b:SetScript("OnClick", function() onClick() end)
  function b:Set(on) self.on = on and true or false; paint(self) end
  return b
end

local function paintForm()
  local f = win.form
  if not picked then return end
  f.ok:Set(draft.r == "ok"); f.fail:Set(draft.r == "fail")
  f.up:Set(draft.u == 1); f.down:Set(draft.u == -1)
  f.hint:SetShown(f.edit:GetText() == "" and not f.edit:HasFocus())
  local mine = db.mine[key(picked)]
  local all, rows, sec, need, early = T.Proof:Look(picked, draft.r)
  local n = (sec >= need or early) and 1 or 0
  for _, o in ipairs(rows) do if o.ok or not o.asked then n = n + 1 end end
  f.start:SetText(T.Proof:IsRunning(picked) and "Pause" or sec > 0 and "Go on" or "Start test")
  f.start:SetShown(not picked.closed)
  local signs, seen = true, false
  for _, o in ipairs(rows) do signs = signs and (o.ok or not o.asked); seen = seen or o.ok end
  if all then f.seen:SetText(GOOD .. "The game has seen everything this test needs.|r")
  elseif mine and mine.pr then f.seen:SetText(GOOD .. "Your saved answer has all it needs.|r")
  elseif signs and seen and T.Proof:IsRunning(picked) then f.seen:SetText("Done with every step? Tick them on the small panel, then you needn't wait for the time.")
  else f.seen:SetText("Seen " .. n .. " of " .. (#rows + 1) .. ". You can save now, but the points then wait for the developer's OK.") end
  f.shot:SetShown(draft.r == "fail" and type(_G.ForeverDBBugReport) == "table" and type(_G.ForeverDBBugReport.Open) == "function")
end
-- what you typed survives picking another test and a /reload (many tests ask for one)
local function keep()
  if picked and draft and draft.touched then db.drafts[key(picked)] = { r = draft.r, u = draft.u, x = draft.x } end
end
local function touch(field, v)
  if not picked then return end
  if draft[field] == v and field ~= "x" then v = field == "u" and 0 or nil end       -- a second click takes it back
  draft[field] = v; draft.touched = true
  win.form.note:SetText("")
  keep(); paintForm()
end

local function showDetail()
  local d, pool = win.detail, win.pool
  pool:Reset()
  local on = picked ~= nil
  win.form:SetShown(on and (not picked.closed or T:Mine(picked) ~= nil)); win.none:SetShown(not on)
  if not on then d.child:SetHeight(10); return end
  local w, y = d.child:GetWidth() - 8, -2
  local function line(text, size, gap, indent)
    local fs = pool:Get(text, size)
    fs:SetPoint("TOPLEFT", indent or 0, y); fs:SetWidth(w - (indent or 0)); fs:SetJustifyH("LEFT")
    y = y - math.ceil(fs:GetStringHeight() or 14) - (gap or 4)
    return fs
  end
  local t, th = picked, UI:Theme()
  line(safe(t.t), "large", 5)
  local info = { safe(t.n) .. (t.v ~= "" and " " .. safe(t.v) or ""), KINDS[t.k] }
  if t.d > 0 then info[#info + 1] = "added " .. date("%b %d", t.d) end
  if t.p == 1 then info[#info + 1] = "important" end
  if t.closed then info[#info + 1] = "closed" end
  local m = line(table.concat(info, "  -  "), "small", 8); m:SetTextColor(th.muted[1], th.muted[2], th.muted[3])
  local bad = T:Problem(t)
  if bad then line(BAD .. safe(bad) .. "|r", nil, 8) end
  local why = {}
  if t.m > 0 then why[#why + 1] = "about " .. t.m .. " min" end
  if t.h >= 2 then why[#why + 1] = ({ "a few steps", "takes some skill", "hard to set up", "very hard" })[math.min(t.h, 5) - 1] end
  if t.g >= 1 then why[#why + 1] = ({ "a short way", "a trip", "far away" })[math.min(t.g, 3)] end
  if t.o >= 1 then why[#why + 1] = t.o >= 2 and "needs a raid" or "needs others" end
  line("|cffffd100Worth " .. plural(t.w, "point") .. "|r" .. (#why > 0 and ":  " .. table.concat(why, ", ") or ""), nil, 8)
  if t.needs ~= "" then line("|cffffd100You need:|r " .. safe(t.needs), nil, 8) end
  if #t.s > 0 then
    line("What to do", "large", 5)
    for i, s in ipairs(t.s) do line((#t.s > 1 and i .. ".  " or "") .. safe(s), nil, 4) end
    y = y - 5
  end
  if t.x ~= "" then line("What should happen", "large", 5); line(safe(t.x), nil, 9) end
  if t.q ~= "" then line("|cffffd100Answer this in your feedback:|r " .. safe(t.q), nil, 9) end
  if T.Proof and not t.closed then
    local _, rows, sec, need, early = T.Proof:Look(t)
    line("What the game has to see", "large", 5)
    line(T.Proof.Mark(sec >= need or early) .. "about " .. plural(math.max(1, math.ceil(need / 60)), "minute") .. " of playing with the test running" .. (#rows > 0 and ", or every step ticked off" or ""), nil, 3)
    for _, o in ipairs(rows) do line(T.Proof.Mark(o.ok) .. safe(o.text), nil, 3) end
    y = y - 6
  end
  local list = T:Results(t)
  line(#list == 0 and "Nobody has tested this yet" or "Tested by", "large", 5)
  for _, r in ipairs(list) do
    local thumb = num(r.u) > 0 and "  " .. UP or num(r.u) < 0 and "  " .. DOWN or ""
    line(safe(r.w) .. (r.me and r.w ~= "You" and " (you)" or "") .. ":  " .. (r.r == "ok" and GOOD .. "Working|r" or BAD .. "Not working|r") .. thumb
      .. "  " .. DIM .. ago(r.at) .. (str(r.av) ~= "" and ", version " .. safe(r.av) or "") .. "|r", nil, str(r.x) ~= "" and 2 or 6)
    if str(r.x) ~= "" then line("\"" .. safe(r.x) .. "\"", "small", 7, 12) end
  end
  d.child:SetHeight(-y + 6)
end

-- Proof.lua: something about the running test changed
function T:Changed()
  if win and win:IsShown() and tab <= 2 and picked then paintForm(); showDetail() end
end
-- open the window on one test (the small panel's Answer button)
function T:Show(t)
  if not win or not t then return end
  filter, query = "", ""
  win.search:SetText("")
  tabs:Select(self:Mine(t) and 2 or 1)
  for i, v in ipairs(tbl.view) do
    if v == t then tbl.offset = math.max(0, math.min(i - 3, #tbl.view - tbl.visible)) end
  end
  tbl.bar:SetValue(tbl.offset)
  self:Pick(t)
end
function T:Pick(t)
  keep()
  picked, draft = t, nil
  if t then
    local d, m = db.drafts[key(t)], T:Mine(t)
    draft = d and { r = d.r, u = d.u, x = str(d.x), touched = true } or m and { r = m.r, u = num(m.u), x = str(m.x) } or { u = 0, x = "" }
    db.seen[t.id] = t.rev
    win.form.edit:SetText(safe(draft.x))
    win.form.edit:ClearFocus()
    win.form.save:SetText(m and "Save changes" or "Save  (+" .. plural(t.w, "point") .. ")")
    win.form.note:SetText("")
    win.detail:SetVerticalScroll(0)
    paintForm()
  end
  tbl.selected = t; tbl:Draw()
  showDetail()
end

local function status()
  local n, fresh = T:Waiting()
  win.points:SetText(plural(T:Points(), "point") .. "  -  " .. money(T:Points()) .. (T:Pending() > 0 and "  " .. DIM .. "(+" .. T:Pending() .. " waiting)|r" or ""))
  local refused, why = 0, nil
  for _, m in pairs(db.mine) do if m.no then refused, why = refused + 1, m.no end end
  local text
  if refused > 0 then text = BAD .. plural(refused, "result") .. " refused by the server|r" .. (why ~= "" and ": " .. safe(why) or "")
  elseif res.at > 0 and res.me.ok == false then text = "ForeverDB Sync isn't signed in as a tester on this PC. Your results wait here until it is."
  elseif n == 0 then text = res.at > 0 and "Everything is sent. Last sync " .. ago(res.at) .. "." or "Results are sent by ForeverDB Sync."
  elseif res.at == 0 then text = plural(n, "result") .. " saved on this PC. ForeverDB Sync hasn't picked up any yet."
  elseif fresh == 0 then text = plural(n, "result") .. " handed to ForeverDB Sync. Shows as sent after the next /reload."
  else text = plural(n, "result") .. " waiting to be sent." end
  win.status:SetText(text)
  win.send:SetShown(fresh > 0)
end

local function top() if tbl then tbl.offset = 0 end end
function T:Refresh(keepPick)
  if not win or not win:IsShown() then return end
  status()
  win.drop:SetValue(filter)
  local people, list_ = tab == 3, tab <= 2
  tbl:SetShown(list_); win.right:SetShown(list_); win.drop:SetShown(list_); win.search:SetShown(list_)
  board:SetShown(people); earn:SetShown(tab == 4)
  if tab == 4 then
    local wait, all = 0, 0
    local rows = T:Earned()
    for _, e in ipairs(rows) do if not e.sent and e.ok then wait = wait + e.p end end
    earn.total:SetText(money(T:Points()))
    earn.how:SetText("for " .. plural(T:Points(), "point"))
    local pend = T:Pending()
    earn.wait:SetText((pend > 0 and plural(pend, "point") .. " waiting for the developer's OK.  " or "") .. (wait > 0 and plural(wait, "point") .. " " .. (wait == 1 and "hasn't" or "haven't") .. " reached ForeverDB Sync yet." or ""))
    local me = false
    for _, b in ipairs(tab_(res.board)) do
      if type(b) == "table" then if b.me then me = true; all = all + T:Points() else all = all + num(b.p) end end
    end
    if not me then all = all + T:Points() end
    earn.all:SetText("All testers together: " .. plural(all, "point") .. ", " .. money(all))
    earn.tbl:SetData(rows)
    return
  end
  if people then
    local rows = {}
    for _, b in ipairs(tab_(res.board)) do
      if type(b) == "table" and str(b.w) ~= "" then
        rows[#rows + 1] = { w = b.w, p = b.me and T:Points() or num(b.p), ok = num(b.ok), fail = num(b.fail), at = num(b.at), me = b.me == true }
      end
    end
    local mine = false
    for _, r in ipairs(rows) do mine = mine or r.me end
    if not mine and T:Points() > 0 then
      local r = { w = str(res.me.name) ~= "" and res.me.name or "You", p = T:Points(), ok = 0, fail = 0, at = 0, me = true }
      for _, m in pairs(db.mine) do r[m.r] = (r[m.r] or 0) + 1; r.at = math.max(r.at, num(m.at)) end
      rows[#rows + 1] = r
    end
    board:SetData(rows)
    return
  end
  win.none:SetText("Pick a test on the left.")
  local list = T:List()
  tbl.empty:SetText(#tests == 0 and "The list is empty. ForeverDB Sync fills it; type /reload after a sync."
    or (query ~= "" or filter ~= "") and "Nothing here matches." or tab == 1 and "All tested. New tests show up here after a sync and a /reload." or "No results yet.")
  tbl:SetData(list)
  if not keepPick then
    local still
    for _, t in ipairs(list) do if t == picked then still = true end end
    T:Pick(still and picked or tbl.view[1])
  end
end

function T:SendNow()
  if InCombatLockdown and InCombatLockdown() then S:Print("Not in a fight - press it again afterwards.") return end
  keep()
  ReloadUI()
end

local function build()
  win = UI:Window("CC_Tester", "Tester", W, H)
  win:SetFrameStrata("HIGH")
  tabs = UI:SubTabs(win, { "To test", "Tested", "Testers", "Earnings" }, function(i)
    tab = i; top()
    if win:IsShown() then T:Refresh() end
  end)
  tabs:SetPoint("TOPLEFT", 14, -36); tabs:SetPoint("RIGHT", win, "RIGHT", -14, 0)
  win.points = UI:Text(win, "", "large", "RIGHT"); win.points:SetPoint("TOPRIGHT", -18, -42)

  win.drop = UI:Dropdown(win, 210, addonOptions, "", function(v) filter = v; top(); T:Refresh() end)
  win.drop:SetPoint("TOPLEFT", 14, -74)
  win.search = UI:Edit(win, LEFT - 218, 24, "Search")
  win.search:SetPoint("LEFT", win.drop, "RIGHT", 8, 0)
  win.search:HookScript("OnTextChanged", function(self)
    local q = trim(self:GetText()):lower()
    if q ~= query then query = q; top(); T:Refresh() end
  end)

  tbl = UI:Table(win, LEFT, H - 146, {
    { title = "Addon", w = 100, get = function(t) return safe(t.n) end },
    { title = "Test", w = 246, get = function(t)
        return (tab == 1 and db.seen[t.id] ~= t.rev and "|cffffd100New|r  " or "") .. safe(t.t)
      end, sort = function(t) return t.t end },
    { title = "Points", w = 56, get = function(t) return "|cffffd100" .. t.w .. "|r" end, sort = function(t) return t.w end },
    { title = "So far", w = 112, get = function(t) local c = T:Count(t); return verdict(c) .. thumbs(c) end, sort = function(t) return T:Count(t).n end },
  }, { rowH = 22, selectable = true, onClick = function(t) T:Pick(t) end })
  tbl:SetPoint("TOPLEFT", 14, -106)

  board = UI:Table(win, W - 28, H - 114, {
    { title = "Tester", w = 260, get = function(r) return safe(r.w) .. (r.me and r.w ~= "You" and "  " .. DIM .. "(you)|r" or "") end, sort = function(r) return r.w end },
    { title = "Points", w = 120, get = function(r) return "|cffffd100" .. r.p .. "|r" end, sort = function(r) return r.p end },
    { title = "Working", w = 140, get = function(r) return GOOD .. r.ok .. "|r" end, sort = function(r) return r.ok end },
    { title = "Not working", w = 140, get = function(r) return BAD .. r.fail .. "|r" end, sort = function(r) return r.fail end },
    { title = "Last test", w = 160, get = function(r) return ago(r.at) end, sort = function(r) return r.at end },
  }, { rowH = 24, sortCol = 2, sortAsc = false, emptyText = "Nobody has a point yet. Test something and you're first." })
  board:SetPoint("TOPLEFT", 14, -74)

  earn = CreateFrame("Frame", nil, win)
  earn:SetPoint("TOPLEFT", 14, -74); earn:SetPoint("BOTTOMRIGHT", -14, 40)
  earn.total = UI:Text(earn, "", "title"); earn.total:SetPoint("TOPLEFT", 4, -2)
  earn.how = UI:Text(earn, "", nil); earn.how:SetPoint("LEFT", earn.total, "RIGHT", 14, 0)
  earn.wait = UI:Text(earn, "", "muted"); earn.wait:SetPoint("TOPLEFT", 4, -30)
  earn.all = UI:Text(earn, "", nil, "RIGHT"); earn.all:SetPoint("TOPRIGHT", -4, -8)
  earn.tbl = UI:Table(earn, W - 28, H - 164, {
    { title = "Addon", w = 150, get = function(e) return safe(e.n) end },
    { title = "Test", w = 500, get = function(e) return safe(e.t) end },
    { title = "Points", w = 80, get = function(e) return "|cffffd100" .. e.p .. "|r" end, sort = function(e) return e.p end },
    { title = "State", w = 230, get = function(e)
        local s = ago(e.at)
        return (e.ok and (e.sent and GOOD .. "counts|r" or "to be sent") or "|cffffd100waits for an OK|r") .. (s ~= "" and DIM .. ", " .. s .. "|r" or "")
      end, sort = function(e) return e.at end },
  }, { rowH = 22, sortCol = 5, sortAsc = false, emptyText = "Nothing earned yet. Every test on the first tab says what it's worth." })
  earn.tbl:SetPoint("TOPLEFT", 0, -50)

  local right = CreateFrame("Frame", nil, win)
  win.right = right
  right:SetPoint("TOPLEFT", LEFT + 28, -74); right:SetPoint("BOTTOMRIGHT", -14, 40)
  local rw = W - LEFT - 42
  win.none = UI:Text(right, "Pick a test on the left.", "muted"); win.none:SetPoint("TOPLEFT", 4, -4)
  local sf, child = UI:Scroll(right, rw, H - 114 - 222)
  sf:SetPoint("TOPLEFT", 0, 0)
  win.detail, win.pool = sf, UI:TextPool(child)

  local f = CreateFrame("Frame", nil, right)
  win.form = f
  f:SetPoint("BOTTOMLEFT"); f:SetSize(rw, 212)
  local ln = UI:Line(f, rw); ln:SetPoint("TOPLEFT", 0, 0)
  f.start = UI:PrimaryButton(f, "Start test", 110, 26, function()
    if not picked then return end
    if T.Proof:IsRunning(picked) then T.Proof:Stop() else T.Proof:Start(picked); T:Close() end
  end, "Starts watching: a small panel shows what the game has seen. Without it your answer is kept too, but its points wait for the developer's OK.")
  f.start:SetPoint("TOPLEFT", 0, -10)
  f.seen = UI:Text(f, "", "small"); f.seen:SetPoint("TOPLEFT", 122, -9); f.seen:SetSize(rw - 122, 28); f.seen:SetJustifyH("LEFT"); f.seen:SetJustifyV("MIDDLE")
  local green, red = { 0.5, 0.86, 0.35 }, { 1, 0.42, 0.35 }
  local thumb = own.MEDIA .. "i_thumb"
  f.ok = choice(f, 130, "Working", green, nil, false, function() touch("r", "ok") end); f.ok:SetPoint("TOPLEFT", 0, -44)
  f.fail = choice(f, 130, "Not working", red, nil, false, function() touch("r", "fail") end); f.fail:SetPoint("LEFT", f.ok, "RIGHT", 6, 0)
  f.down = choice(f, 40, nil, red, thumb, true, function() touch("u", -1) end); f.down:SetPoint("TOPRIGHT", 0, -44)
  f.up = choice(f, 40, nil, green, thumb, false, function() touch("u", 1) end); f.up:SetPoint("RIGHT", f.down, "LEFT", -6, 0)
  UI:Tip(f.up, "Thumbs up", "You like this change.")
  UI:Tip(f.down, "Thumbs down", "You don't like this change, even if it works. Say why below.")
  UI:Tip(f.ok, "Working", "It did what it should.")
  UI:Tip(f.fail, "Not working", "Something went wrong. Write what you saw.")

  local box = UI:Panel(f, rw, 78); box:SetPoint("TOPLEFT", 0, -80)
  local es = CreateFrame("ScrollFrame", "CCTester_Feedback", box, "UIPanelScrollFrameTemplate")
  es:SetPoint("TOPLEFT", 8, -6); es:SetPoint("BOTTOMRIGHT", -26, 6)
  UI:SkinScrollFrame(es)
  local e = CreateFrame("EditBox", nil, es)
  f.edit = e
  e:SetMultiLine(true); e:SetFontObject(UI.fNormal); e:SetWidth(rw - 40); e:SetAutoFocus(false); e:SetMaxLetters(MAXTEXT)
  es:SetScrollChild(e)
  es:EnableMouse(true); es:SetScript("OnMouseDown", function() e:SetFocus() end)
  f.hint = UI:Text(box, "Your feedback: what you saw, what could be better", "muted"); f.hint:SetPoint("TOPLEFT", 10, -8)
  e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  e:SetScript("OnTextChanged", function(self, typed)
    if picked and typed then draft.x = (self:GetText():gsub("||", "|")); draft.touched = true; keep() end
    f.hint:SetShown(self:GetText() == "" and not self:HasFocus())
  end)
  e:SetScript("OnEditFocusGained", function() f.hint:Hide() end)
  e:SetScript("OnEditFocusLost", function(self) f.hint:SetShown(self:GetText() == "") end)
  e:SetScript("OnCursorChanged", function(_, _, y, _, h)
    local top, view = es:GetVerticalScroll(), es:GetHeight()
    y = -y
    if y < top then es:SetVerticalScroll(y) elseif y + h > top + view then es:SetVerticalScroll(y + h - view) end
  end)

  f.save = UI:PrimaryButton(f, "Save", 140, 26, function()
    local t = picked
    if not t then return end
    e:ClearFocus()
    local had, at = T:Mine(t), 1
    for i, v in ipairs(tbl.view) do if v == t then at = i end end
    local ok, why = T:Save(t, draft.r, draft.u, draft.x)
    if not ok then f.note:SetText(BAD .. why .. "|r") return end
    draft = nil; picked = nil
    T:Refresh(true)
    T:Pick(tab == 1 and tbl.view[math.min(at, #tbl.view)] or tab ~= 1 and t or nil)
    local m = db.mine[key(t)]
    local said = had and "Changes saved." or m and m.pr and "Saved: +" .. plural(t.w, "point") .. "." or "Saved. " .. plural(t.w, "point") .. " waiting for an OK."
    f.note:SetText(GOOD .. said .. "|r")
    win.none:SetText(said .. " Nothing left in this list.")
  end)
  f.save:SetPoint("TOPRIGHT", 0, -164)
  f.shot = UI:Button(f, "Add a screenshot", 130, 26, function()
    if picked then ForeverDBBugReport:Open(picked.f) end
  end, "Opens the bug report (/bug) for this addon, where you can take pictures.")
  f.shot:SetPoint("RIGHT", f.save, "LEFT", -6, 0)
  f.note = UI:Text(f, "", nil); f.note:SetPoint("TOPLEFT", 0, -164); f.note:SetWidth(rw - 286); f.note:SetHeight(30); f.note:SetJustifyV("MIDDLE")
  local sent = UI:Text(f, "Also sent: versions, class, level, faction, what the game saw. Never your name.", "muted")
  sent:SetPoint("TOPLEFT", 0, -196); sent:SetWidth(rw); sent:SetWordWrap(false)

  win.send = UI:Button(win, "Send now (reloads)", 150, 24, function() T:SendNow() end, "The game only writes your results to disk on a /reload or when you log out. ForeverDB Sync takes them from there.")
  win.send:SetPoint("BOTTOMRIGHT", -14, 10)
  win.status = UI:Text(win, "", "muted"); win.status:SetPoint("BOTTOMLEFT", 16, 15); win.status:SetPoint("RIGHT", win.send, "LEFT", -10, 0); win.status:SetWordWrap(false)
  win:HookScript("OnShow", function() T:Refresh() end)
  win:HookScript("OnHide", keep)
  tabs:Select(1)
end

function T:Open()
  if not db then return end
  local fresh = not win
  if fresh then build() end
  if fresh or not win:IsShown() then win:Show(); if fresh then T:Refresh() end end
  win:Raise()
end
function T:IsOpen() return win ~= nil and win:IsShown() end
function T:Close() if win then win:Hide() end end
function T:Toggle() if self:IsOpen() then self:Close() else self:Open() end end

---------------------------------------------------------------------------
-- Start
---------------------------------------------------------------------------
local function loadDB()
  CCTesterDB = type(CCTesterDB) == "table" and CCTesterDB or {}
  db = CCTesterDB
  db.v = 1
  for _, k in ipairs({ "mine", "drafts", "seen", "told" }) do db[k] = type(db[k]) == "table" and db[k] or {} end
  readTests()
  tidy()
  readResults()
  if T.Proof then T.Proof:Load(db) end
  if own.HostReady then own.HostReady(db) end
end
T.Reload = loadDB                       -- (tests)

local function greet()
  local new, first = 0, next(db.told) == nil
  for _, t in ipairs(tests) do
    if db.told[t.id] ~= t.rev then
      if not t.closed and not T:Mine(t) then new = new + 1 end
      db.told[t.id] = t.rev
    end
  end
  for id in pairs(db.told) do if #tests > 0 and not byId[id] then db.told[id] = nil end end
  if new == 0 or db.quiet then return end
  S:Print((first and "" or "New: ") .. plural(new, "thing") .. " to test in the addons. |cffffff00/cctest|r opens the list.")
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED"); ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(self, event, name)
  if event == "ADDON_LOADED" then
    if name ~= own.ADDON then return end
    self:UnregisterEvent("ADDON_LOADED")
    loadDB()
  else
    if not db then return end
    if own.HostLogin then own.HostLogin(T) end
    if T.Proof then T.Proof:Login() end
    if own.withCC then
      pcall(S.RegisterTool, S, {
        label = "Tester", desc = "What still needs a look in the game: test it, say if it works, earn a point",
        icon = own.MEDIA .. "i_tester", tint = true, window = "CC_Tester",
        isOn = function() return T:IsOpen() end, set = function(on) if on then T:Open() else T:Close() end end,
      })
    end
    C_Timer.After(8, greet)
  end
end)

SLASH_CCTESTER1, SLASH_CCTESTER2 = "/cctest", "/cctester"
SlashCmdList.CCTESTER = function(input)
  if not db then return end
  local cmd = trim(input):lower()
  if cmd == "quiet" then
    db.quiet = not db.quiet or nil
    S:Print(db.quiet and "No more line about new tests at login." or "New tests are announced at login again.")
  elseif cmd == "minimap" and own.HostMinimap then own.HostMinimap()
  elseif cmd == "help" then
    S:Print("|cffffff00/cctest|r opens the list, |cffffff00/cctest quiet|r switches the line at login" .. (own.HostMinimap and ", |cffffff00/cctest minimap|r the minimap button" or "") .. ".")
  else T:Toggle() end
end
