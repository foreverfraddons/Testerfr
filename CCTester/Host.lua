-- CC Tester host: runs the tester inside Command Center when it is installed, on its own otherwise
-- (the Command Center module standard, claude/standalone-module-standard.md).
-- Either way the testers' results live in CCTesterDB: one place, so nothing splits and ForeverDB Sync knows where to look.
local ADDON, own = ...
own.ADDON = ADDON
own.MEDIA = "Interface\\AddOns\\" .. ADDON .. "\\Media\\"
local CC = _G.CommandCenter
if type(CC) == "table" and CC.RegisterTool and CC.On and CC.Listen and CC.UI then
  own.withCC, own.S = true, CC
  return
end

-- On its own: the small part of Command Center the window and the UI kit need ------------
local S = {}
own.S = S
S.name, S.standalone = "CC Tester", true
S.ACCENT_HEX = "4fd1c5"
function S:ModuleRev() end
function S:RegisterTool() return false end
function S:Print(msg)
  local f = DEFAULT_CHAT_FRAME or ChatFrame1
  if f then f:AddMessage("|cff" .. S.ACCENT_HEX .. "CC Tester|r: " .. tostring(msg)) end
end
function S:Debug() end
function S.now() return (GetServerTime and GetServerTime()) or time() end
function S.Trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
S.defaults = { font = "Friz Quadrata", fontSize = 12, theme = "horde", anim = "smooth", angle = 175, hide = false }

-- own.db = CCTesterDB (Tester.lua calls this when the saved data is there)
function own.HostReady(db)
  db.look = type(db.look) == "table" and db.look or {}
  for k, v in pairs(S.defaults) do if db.look[k] == nil then db.look[k] = v end end
  S.db = { global = db.look }
  if S.UI and S.UI.ApplyTheme then pcall(S.UI.ApplyTheme, S.UI) end
end

function own.HostLogin(T)
  if not Minimap or own.mini then return end
  local look = S.db.global
  local b = CreateFrame("Button", "CCTester_MinimapButton", Minimap)
  own.mini = b
  b:SetSize(31, 31); b:SetFrameStrata("MEDIUM"); b:SetFrameLevel(8)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp"); b:RegisterForDrag("LeftButton")
  local bg = b:CreateTexture(nil, "BACKGROUND", nil, -1)
  bg:SetSize(22, 22); bg:SetPoint("CENTER", 0, 1); bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  local icon = b:CreateTexture(nil, "BACKGROUND")
  icon:SetSize(20, 20); icon:SetPoint("CENTER", 0, 1); icon:SetTexture("Interface\\AddOns\\" .. ADDON .. "\\icon")
  local ring = b:CreateTexture(nil, "OVERLAY")
  ring:SetSize(53, 53); ring:SetPoint("TOPLEFT"); ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  local function place()
    local a, r = math.rad(look.angle or 175), (Minimap:GetWidth() / 2) + 10
    b:ClearAllPoints(); b:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
  end
  b:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local cx, cy = GetCursorPosition()
      local sc = Minimap:GetEffectiveScale()
      look.angle = math.deg(math.atan2(cy / sc - my, cx / sc - mx))
      place()
    end)
  end)
  b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  b:SetScript("OnClick", function() T:Toggle() end)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("CC Tester", 0.88, 0.69, 0.29)
    GameTooltip:AddLine(T:Summary(), 1, 1, 1, true)
    GameTooltip:AddLine("Click: open. Drag: move this button.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  place()
  b:SetShown(not look.hide)
end
function own.HostMinimap()
  local look = S.db.global
  look.hide = not look.hide
  if own.mini then own.mini:SetShown(not look.hide) end
  S:Print("Minimap button " .. (look.hide and "hidden." or "shown."))
end
