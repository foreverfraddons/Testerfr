-- CC Tester: signs that a test was really done. While a test is running this file notes what the game itself shows: time spent
-- playing, being in the right place, fights, bosses, loot, the addon's window open, casts ... Each test says what it needs (.pr in Tests.lua).
-- It never blocks an answer: one without all the signs is kept, and its points wait until the developer approves it.
-- Nothing here can stop somebody who edits the saved file; the sync server compares with what it knows (claude/cctester-notes.md).
local _, own = ...
local S, T = own.S, own.T
if not S or not T then return end
local UI = S.UI
local P = {}
T.Proof = P

local db, run, work                     -- CCTesterDB, the running test's key, its notes
local panel
local QUICK, IDLE = 0.3, 60             -- how often windows are looked at; how long without a sign of life still counts
local MAXSHOTS = 2

local function num(v) return type(v) == "number" and v == v and v > -1e10 and v < 1e10 and v or 0 end
local function hidden(v) return issecretvalue ~= nil and issecretvalue(v) or false end
local function call(fn, ...)            -- a game function's answer, or nil when it's missing, fails or is hidden from addons
  if type(fn) ~= "function" then return nil end
  local ok, a, b = pcall(fn, ...)
  if not ok or hidden(a) then return nil end
  return a, b
end
local function clock(s) s = math.max(0, math.floor(s)); return ("%d:%02d"):format(math.floor(s / 60), s % 60) end

---------------------------------------------------------------------------
-- What can be asked for: "kind" or "kind:argument". text(arg, need); need = how many (or seconds) before it counts
---------------------------------------------------------------------------
local function some(n, one, many) return n == 1 and one or (many):format(n) end
local KIND = {
  dungeon = { secs = 60, place = true, text = function() return "a minute or more in a dungeon or raid" end },
  raid = { secs = 60, place = true, text = function() return "a minute or more in a raid" end },
  zone = { secs = 10, place = true, arg = true, text = function(a)
    local names = {}
    for id in a:gmatch("%d+") do
      local info = call(C_Map and C_Map.GetMapInfo, tonumber(id))
      names[#names + 1] = type(info) == "table" and type(info.name) == "string" and info.name or "the right zone"
    end
    return "in " .. table.concat(names, " or ")
  end },
  group = { secs = 30, text = function() return "in a group" end },
  class = { secs = 1, arg = true, text = function(a) return "on a " .. a:lower() end },
  addon = { secs = 1, arg = true, text = function(a) return a:gsub("|", " or ") .. " switched on" end },
  window = { secs = 0.5, arg = true, result = true, text = function() return "its window on the screen" end },
  worldmap = { secs = 1, text = function() return "the world map open" end },
  fight = { count = true, text = function(_, n) return some(n, "a fight", "%d fights") end },
  loot = { count = true, text = function(_, n) return some(n, "something looted", "%d bodies or chests looted") end },
  boss = { count = true, text = function(_, n) return some(n, "a boss killed", "%d bosses killed") end },
  death = { count = true, text = function() return "you died" end },
  quest = { count = true, text = function(_, n) return some(n, "a quest taken or handed in", "%d quests taken or handed in") end },
  reload = { count = true, text = function() return "a /reload or new login" end },
  relog = { count = true, need = 2, text = function() return "played on two characters" end },
  cast = { count = true, arg = true, text = function(a)
    local id = tonumber(a:match("%d+"))
    local name = call(C_Spell and C_Spell.GetSpellName, id)
    return "cast " .. (type(name) == "string" and name or "the spell")
  end },
  bank = { count = true, text = function() return "at the bank" end },
  vendor = { count = true, text = function() return "at a vendor" end },
  auction = { count = true, text = function() return "at the auction house" end },
  flightmap = { count = true, text = function() return "a flight master's map open" end },
  talk = { count = true, text = function() return "talked to an NPC" end },
  whisper = { count = true, text = function() return "a whisper sent" end },
  mark = { count = true, text = function() return "a raid icon set" end },
  screenshot = { count = true, text = function() return "a screenshot taken" end },
  picture = { count = true, result = true, picture = true, text = function() return "a proof picture (button below)" end },
}
P.KIND = KIND

-- "fight:3" -> kind, argument, how many, own words. Counted kinds take a number, the others a name; "=words" after it is what testers read.
local function parse(s)
  local head, words = tostring(s):match("^([^=]*)=(.+)$")
  local k, a = (head or tostring(s)):match("^(%a+):?(.*)$")
  local K = k and KIND[k]
  if not K then return nil end
  if K.arg then if a == "" then return nil end return k, a, K.need or K.secs or 1, words end
  return k, "", K.count and math.max(1, math.min(50, tonumber(a) or K.need or 1)) or K.secs, words
end
P.Parse = parse
function P:Known(s) return parse(s) ~= nil end

---------------------------------------------------------------------------
-- A test's notes: db.work[key] = { st, t (seconds), n = { [sign] = count or seconds }, shots = { unix times }, chars = { [code] = true } }
---------------------------------------------------------------------------
local function key(t) return t.id .. "@" .. t.rev end
local function notes(t) local w = db and db.work[key(t)]; return type(w) == "table" and w or nil end

-- how long the test has to run before it counts: 40% of its estimate, at least 20 seconds; half of that for "Not working"
function P:Time(t, r)
  local s = math.max(20, math.floor(num(t.m) * 60 * 0.4))
  return r == "fail" and math.floor(s / 2) or s
end
-- the steps the tester ticked off on the small panel: all of them?
function P:Ticked(t, i)
  local w = notes(t)
  local d = w and type(w.done) == "table" and w.done or nil
  if i then return d ~= nil and d[i] ~= nil and d[i] == t.s[i] end        -- (the words are kept: a rewritten step has to be ticked again)
  if not d or #t.s == 0 then return false end
  for n = 1, #t.s do if d[n] ~= t.s[n] then return false end end
  return true
end
function P:Tick(t, i)
  local w = notes(t)
  if not w or not t.s[i] then return end
  w.done = type(w.done) == "table" and w.done or {}
  if self:Ticked(t, i) then w.done[i] = nil else w.done[i] = t.s[i] end
  T:Changed()
end
-- returns: everything there, the signs, seconds played, seconds needed, done early (all steps ticked and the game saw its signs:
-- the rest of the time isn't needed then. A test without any sign has nothing to show for it, so there the time still counts.)
-- every sign with whether it's there. For "Not working" the signs that need a working addon aren't asked for.
function P:Look(t, r)
  local w, rows, all, any = notes(t), {}, true, false
  local n = w and type(w.n) == "table" and w.n or {}
  for _, s in ipairs(t.pr or {}) do
    local k, a, need, words = parse(s)
    if k then
      local K = KIND[k]
      local ok = num(n[s]) >= need
      local asked = not (r == "fail" and K.result)
      rows[#rows + 1] = { s = s, text = words or K.text(a, need), ok = ok, asked = asked, have = num(n[s]), need = need, count = K.count }
      if asked and not ok then all = false end
      any = any or ok
    end
  end
  local need, t0 = self:Time(t, r), w and num(w.t) or 0
  local early = t0 < need and all and any and self:Ticked(t)
  if t0 < need and not early then all = false end
  return all, rows, t0, need, early
end
-- what goes along with the answer
function P:Evidence(t, r)
  local all, rows, sec, need, early = self:Look(t, r)
  local w = notes(t)
  -- need = 0 tells the server: finished before the time, every step ticked off (requests-sync-app.md R-3)
  local e = { t = math.floor(sec), need = early and 0 or need, st = w and w.st or nil, ok = {}, miss = {}, n = {}, shots = {} }
  for _, o in ipairs(rows) do
    if o.ok then e.ok[#e.ok + 1] = o.s else e.miss[#e.miss + 1] = o.s end
    e.n[o.s] = math.ceil(o.have)
  end
  for i, v in ipairs(w and type(w.shots) == "table" and w.shots or {}) do e.shots[i] = v end
  return all, e
end

---------------------------------------------------------------------------
-- Running
---------------------------------------------------------------------------
function P:Running() return run end
function P:IsRunning(t) return t ~= nil and run == key(t) end
local function test() return run and T:ByKey(run) or nil end

local wants = {}                        -- the running test's signs, taken apart once: { s, k, a, names }
local function prepare()
  wipe(wants)
  local t = test()
  work = t and notes(t) or nil
  for _, s in ipairs(t and t.pr or {}) do
    local k, a = parse(s)
    if k then
      local names = {}
      for v in a:gmatch("[^|]+") do names[#names + 1] = v end
      wants[#wants + 1] = { s = s, k = k, a = a, names = names }
    end
  end
end
local function add(k, amount, match)
  if not work then return end
  for _, w in ipairs(wants) do
    if w.k == k and (not match or match(w)) then work.n[w.s] = num(work.n[w.s]) + (amount or 1) end
  end
end
-- this character as a short number: only to see that there were two, never sent
local function character()
  local s = tostring(call(UnitGUID, "player") or "") .. tostring(call(UnitName, "player") or "")
  local h = 7
  for i = 1, #s do h = (h * 31 + s:byte(i)) % 1000003 end
  return h
end
local function here()
  if not work then return end
  work.chars = type(work.chars) == "table" and work.chars or {}
  work.chars[character()] = true
  local n = 0
  for _ in pairs(work.chars) do n = n + 1 end
  for _, w in ipairs(wants) do if w.k == "relog" then work.n[w.s] = n end end
end

function P:Start(t)
  if not db or not t or t.closed then return end
  local k = key(t)
  local w = db.work[k]
  if type(w) ~= "table" then w = {}; db.work[k] = w end
  w.n = type(w.n) == "table" and w.n or {}
  w.shots = type(w.shots) == "table" and w.shots or {}
  w.t = num(w.t)
  w.st = num(w.st) > 0 and w.st or T.Now()
  db.run, run = k, k
  prepare(); here()
  self:ShowPanel()
  T:Changed()
end
function P:Stop()
  if db then db.run = nil end
  run, work = nil, nil
  wipe(wants)
  if panel then panel:Hide() end
  T:Changed()
end

---------------------------------------------------------------------------
-- Looking: a few times a second while a test runs, not at all otherwise
---------------------------------------------------------------------------
local function visible(name)
  local f = rawget(_G, name)
  if type(f) ~= "table" or type(f.IsVisible) ~= "function" then return false end
  return call(f.IsVisible, f) and true or false
end
local function inZone(a)
  local id = call(C_Map and C_Map.GetBestMapForUnit, "player")
  for _ = 1, 6 do
    if type(id) ~= "number" or id == 0 then return false end
    for v in a:gmatch("%d+") do if tonumber(v) == id then return true end end
    local info = call(C_Map.GetMapInfo, id)
    id = type(info) == "table" and info.parentMapID or nil
  end
  return false
end
local function isLoaded(name)
  return call((C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded, name) and true or false
end
local function instance()
  local ok, inside, kind = pcall(IsInInstance)
  if not ok or hidden(inside) or hidden(kind) then return nil end
  return inside and kind or nil
end
local NOW = {
  dungeon = function() local k = instance(); return k == "party" or k == "raid" end,
  raid = function() return instance() == "raid" end,
  zone = function(w) return inZone(w.a) end,
  group = function() return call(IsInGroup) end,
  class = function(w) return select(2, UnitClass("player")) == w.a end,
  addon = function(w) for _, n in ipairs(w.names) do if isLoaded(n) then return true end end end,
  window = function(w) for _, n in ipairs(w.names) do if visible(n) then return true end end end,
  worldmap = function() return visible("WorldMapFrame") end,
}
local lastX, lastY, alive
local function awake(now)
  local x, y = GetCursorPosition()
  if not hidden(x) and (x ~= lastX or y ~= lastY) then lastX, lastY = x, y; alive = now end
  if num(call(GetUnitSpeed, "player")) > 0 or call(InCombatLockdown) then alive = now end
  if call(UnitIsAFK, "player") then return false end
  return alive ~= nil and now - alive <= IDLE
end

local paintPanel
local passed, painted = 0, 0
local function tick(_, elapsed)
  passed = passed + elapsed
  if passed < QUICK or not work then return end
  local dt = math.min(passed, 1)        -- (a loading screen is one long frame: not time spent)
  passed = 0
  local place, there = false, true
  for _, w in ipairs(wants) do
    local fn = NOW[w.k]
    if fn then
      local on = fn(w) and true or false
      if on then work.n[w.s] = math.min(36000, num(work.n[w.s]) + dt) end
      if KIND[w.k].place then place = true; there = there and on end
    end
  end
  -- time counts while you play, in the right place when the test has one, and not while this list is open
  P.counting = awake(GetTime()) and (not place or there) and (not T:IsOpen() or test().f == "CCTester")
  P.away = place and not there
  if P.counting then work.t = math.min(36000, num(work.t) + dt) end
  painted = painted + dt
  if painted >= 1 then painted = 0; paintPanel() end
end

---------------------------------------------------------------------------
-- The small panel beside the game while a test runs
---------------------------------------------------------------------------
local W = 290
local function build()
  panel = CreateFrame("Frame", "CCTester_Running", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  panel:SetSize(W, 100); panel:SetFrameStrata("DIALOG"); panel:SetClampedToScreen(true)
  UI:DialogBackdrop(panel)
  local at = type(db.panelAt) == "table" and db.panelAt or nil
  if at and num(at[1]) ~= 0 then panel:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", num(at[1]), num(at[2])) else panel:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -230, -220) end
  panel:EnableMouse(true); panel:SetMovable(true); panel:RegisterForDrag("LeftButton")
  panel:SetScript("OnDragStart", panel.StartMoving)
  panel:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local l, t = self:GetLeft(), self:GetTop()
    if l and t then
      db.panelAt = { l, t }
      self:ClearAllPoints(); self:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l, t)
    end
  end)
  panel:SetScript("OnUpdate", tick)
  UI:Tip(panel, function() local t = test() return t and (t.t:gsub("|", "||")) or "" end, function()
    local t, l = test(), {}
    if not t then return l end
    for i, s in ipairs(t.s) do l[i] = i .. ".  " .. s:gsub("|", "||") end
    l[#l + 1] = "|cffffd100Should happen:|r " .. t.x:gsub("|", "||")
    if t.q ~= "" then l[#l + 1] = "|cffffd100Answer this:|r " .. t.q:gsub("|", "||") end
    return l
  end)
  panel.title = UI:Text(panel, "", nil); panel.title:SetPoint("TOPLEFT", 12, -10); panel.title:SetWidth(W - 44); panel.title:SetMaxLines(2)
  panel.stop = UI:CloseIcon(panel, 20); panel.stop:SetPoint("TOPRIGHT", -6, -6)
  panel.stop:SetScript("OnClick", function() P:Stop() end)
  UI:Tip(panel.stop, "Pause", "Stops watching. What was seen so far is kept: start the test again to go on.")
  panel.rows, panel.steps = {}, {}
  panel.done = UI:PrimaryButton(panel, "Answer", 84, 22, function() local t = test(); if t then T:Open(); T:Show(t) end end, "Opens the test: working or not, and what you saw.")
  panel.pic = UI:Button(panel, "Take picture", 124, 22, function() P:Picture() end, "Takes a screenshot of the game as it is now and sends it with your answer. Only the developer sees it. Close chats you don't want in it.")
  panel.done:SetPoint("BOTTOMRIGHT", -10, 10); panel.pic:SetPoint("RIGHT", panel.done, "LEFT", -6, 0)
end
local OK, NO = "|cff7fdc5a", "|cff9a8f80"
local function mark(ok) return ok and "|T" .. UI.ICON.check .. ":12:12:0:0:128:128:0:128:0:128:127:220:90|t " or "|cff9a8f80-|r  " end
P.Mark = mark
-- one step of the test with a box to tick
local function stepRow(i)
  local b = CreateFrame("Button", nil, panel)
  b.box = b:CreateTexture(nil, "ARTWORK"); b.box:SetSize(12, 12); b.box:SetPoint("TOPLEFT", 1, -2); b.box:SetColorTexture(0.55, 0.45, 0.28, 1)
  b.hole = b:CreateTexture(nil, "ARTWORK", nil, 1); b.hole:SetSize(10, 10); b.hole:SetPoint("CENTER", b.box); b.hole:SetColorTexture(0.08, 0.06, 0.05, 1)
  b.tick = b:CreateTexture(nil, "OVERLAY"); b.tick:SetSize(12, 12); b.tick:SetPoint("CENTER", b.box); b.tick:SetTexture(UI.ICON.check); b.tick:SetVertexColor(0.5, 0.86, 0.35)
  b.text = UI:Text(b, "", "small"); b.text:SetPoint("TOPLEFT", 19, -1); b.text:SetWidth(W - 42); b.text:SetMaxLines(5); b.text:SetJustifyH("LEFT")
  b:RegisterForClicks("LeftButtonUp"); b:RegisterForDrag("LeftButton")
  b:SetScript("OnDragStart", function() panel:StartMoving() end)
  b:SetScript("OnDragStop", function() panel:GetScript("OnDragStop")(panel) end)
  b:SetScript("OnClick", function() local t = test(); if t then P:Tick(t, i); paintPanel() end end)
  UI:Tip(b, "Step " .. i, "Click when you've done it. With every step ticked and everything below seen, you can finish before the time is up.")
  panel.steps[i] = b
  return b
end
paintPanel = function()
  local t = test()
  if not panel or not t then return end
  local all, rows, sec, need, early = P:Look(t)
  local inTime = sec >= need or early
  panel.title:SetText((t.t:gsub("|", "||")))
  local th = UI:Theme(); panel.title:SetTextColor(th.gold[1], th.gold[2], th.gold[3])
  local lines = { mark(inTime) .. (inTime and OK or "") .. clock(sec) .. (early and "  all steps done" or " of " .. clock(need)) .. (inTime and "|r" or "")
    .. (not inTime and not P.counting and NO .. (P.away and "  not there yet|r" or "  paused|r") or "") }
  for _, o in ipairs(rows) do
    lines[#lines + 1] = mark(o.ok) .. (o.ok and OK or "") .. o.text .. (o.count and o.need > 1 and not o.ok and (" (" .. o.have .. ")") or "") .. (o.ok and "|r" or "")
  end
  local y = -12 - math.ceil(panel.title:GetStringHeight() or 14) - 4
  for i = 1, math.max(#t.s, #panel.steps) do
    local b = panel.steps[i]
    if t.s[i] then
      b = b or stepRow(i)
      local on = P:Ticked(t, i)
      b.tick:SetShown(on)
      b.text:SetText((on and OK or "") .. t.s[i]:gsub("|", "||") .. (on and "|r" or ""))
      local h = math.max(16, math.ceil(b.text:GetStringHeight() or 13) + 2)
      b:ClearAllPoints(); b:SetPoint("TOPLEFT", 10, y); b:SetSize(W - 20, h); b:Show()
      y = y - h - 3
    elseif b then b:Hide() end
  end
  y = y - 5
  for i = 1, math.max(#lines, #panel.rows) do
    local fs = panel.rows[i]
    if lines[i] then
      if not fs then fs = UI:Text(panel, "", "small"); fs:SetWidth(W - 24); fs:SetJustifyH("LEFT"); panel.rows[i] = fs end
      fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", 12, y); fs:SetText(lines[i]); fs:Show()
      y = y - math.ceil(fs:GetStringHeight() or 13) - 3
    elseif fs then fs:Hide() end
  end
  panel.done:SetText(all and "Done" or "Answer")
  panel:SetHeight(-y + 40)
end
function P:ShowPanel()
  if not test() then return end
  if not panel then build() end
  passed, painted, alive = 0, 0, GetTime()
  paintPanel()
  panel:Show()
end

---------------------------------------------------------------------------
-- Proof pictures: the game's own screenshot; ForeverDB Sync finds the file by its time
---------------------------------------------------------------------------
local pending
local function shotDone(ok)
  local p = pending
  if not p then return end
  pending = nil
  local set = (C_CVar and C_CVar.SetCVar) or SetCVar
  if p.format and set then pcall(set, "screenshotFormat", p.format) end
  db.format = nil
  if ok and p.work then
    p.work.shots[#p.work.shots + 1] = time()
    while #p.work.shots > MAXSHOTS do table.remove(p.work.shots, 1) end
    if p.work == work then add("picture") end
  end
  if p.panel and run and panel then panel:Show(); paintPanel() end
  if p.list then T:Open() end
  if not ok then S:Print("The picture didn't work. Try it again.") end
  T:Changed()
end
function P:Picture()
  if pending or not work or not Screenshot then return end
  local get, set = (C_CVar and C_CVar.GetCVar) or GetCVar, (C_CVar and C_CVar.SetCVar) or SetCVar
  local f = call(get, "screenshotFormat")
  local jpg = f == "jpg" or f == "jpeg"
  pending = { work = work, format = not jpg and f or nil, panel = panel and panel:IsShown(), list = T:IsOpen() }
  if pending.format and set then db.format = pending.format; pcall(set, "screenshotFormat", "jpg") end
  if panel then panel:Hide() end
  T:Close()
  GameTooltip:Hide()
  local this = pending
  C_Timer.After(0.2, function() if pending == this then pcall(Screenshot) end end)
  C_Timer.After(4, function() if pending == this then shotDone(false) end end)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local lastLoot, lastBoss = -10, -10
local PLACE = { Banker = "bank", Merchant = "vendor", Auctioneer = "auction", TaxiNode = "flightmap", Gossip = "talk", QuestGiver = "talk" }
local lastAt = {}
local function at(k) if GetTime() - (lastAt[k] or -10) > 1 then lastAt[k] = GetTime(); add(k) end end     -- old and new event for one visit
local ON = {
  PLAYER_REGEN_DISABLED = function() add("fight") end,
  PLAYER_DEAD = function() add("death") end,
  LOOT_READY = function() if GetTime() - lastLoot > 0.7 then lastLoot = GetTime(); add("loot") end end,
  LOOT_OPENED = function() if GetTime() - lastLoot > 0.7 then lastLoot = GetTime(); add("loot") end end,
  ENCOUNTER_END = function(_, _, _, _, won) if not hidden(won) and (won == 1 or won == true) and GetTime() - lastBoss > 5 then lastBoss = GetTime(); add("boss") end end,
  BOSS_KILL = function() if GetTime() - lastBoss > 5 then lastBoss = GetTime(); add("boss") end end,
  QUEST_ACCEPTED = function() add("quest") end,
  QUEST_TURNED_IN = function() add("quest") end,
  BANKFRAME_OPENED = function() at("bank") end,
  MERCHANT_SHOW = function() at("vendor"); at("talk") end,
  AUCTION_HOUSE_SHOW = function() at("auction") end,
  TAXIMAP_OPENED = function() at("flightmap"); at("talk") end,
  GOSSIP_SHOW = function() at("talk") end,
  QUEST_GREETING = function() at("talk") end,
  QUEST_DETAIL = function() at("talk") end,
  QUEST_PROGRESS = function() at("talk") end,
  QUEST_COMPLETE = function() at("talk") end,
  TRAINER_SHOW = function() at("talk") end,
  PLAYER_INTERACTION_MANAGER_FRAME_SHOW = function(kind)
    if hidden(kind) or not (Enum and Enum.PlayerInteractionType) then return end
    for name, k in pairs(PLACE) do if Enum.PlayerInteractionType[name] == kind then at(k) end end
  end,
  CHAT_MSG_WHISPER_INFORM = function() add("whisper") end,
  RAID_TARGET_UPDATE = function() add("mark") end,
  UNIT_SPELLCAST_SUCCEEDED = function(unit, _, id)
    if hidden(id) or hidden(unit) or unit ~= "player" then return end
    add("cast", 1, function(w) for _, v in ipairs(w.names) do if tonumber(v) == id then return true end end end)
  end,
  SCREENSHOT_SUCCEEDED = function() if pending then shotDone(true) else add("screenshot") end end,
  SCREENSHOT_FAILED = function() shotDone(false) end,
}
local ev = CreateFrame("Frame")
for name in pairs(ON) do
  if name == "UNIT_SPELLCAST_SUCCEEDED" then pcall(ev.RegisterUnitEvent, ev, name, "player") else pcall(ev.RegisterEvent, ev, name) end
end
ev:SetScript("OnEvent", function(_, event, ...) if (work or pending) and ON[event] then ON[event](...) end end)

-- T calls this when the saved data is there, and again (login = true) when the player is in the world
function P:Load(d)
  db = d
  db.work = type(db.work) == "table" and db.work or {}
  for k, w in pairs(db.work) do
    if type(k) ~= "string" or type(w) ~= "table" or (T:Total() > 0 and not T:ByKey(k)) then db.work[k] = nil
    else w.n = type(w.n) == "table" and w.n or {}; w.shots = type(w.shots) == "table" and w.shots or {}; w.t = num(w.t); w.done = type(w.done) == "table" and w.done or nil end
  end
  run = type(db.run) == "string" and db.work[db.run] and T:ByKey(db.run) and db.run or nil
  if T:Total() > 0 then db.run = run end
  prepare()
end
function P:Login()
  local set = (C_CVar and C_CVar.SetCVar) or SetCVar
  if type(db.format) == "string" and set then pcall(set, "screenshotFormat", db.format) end     -- a /reload came in the middle of a picture
  db.format = nil
  if not run then return end
  add("reload"); here()
  self:ShowPanel()
end
