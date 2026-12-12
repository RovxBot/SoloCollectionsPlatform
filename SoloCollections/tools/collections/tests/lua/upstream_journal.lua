-- Usage: lua5.1 upstream_journal.lua SoloCollections DragonUI DragonUI_NewEra [!!!ClassicAPI]
-- Arguments are addon roots. Load the upstream Lua files without modifying them.
local addon, dragon, newEra, classic = unpack(arg)
local function noop() end
local function unexpected() error("unexpected native action") end
local creature, pickup, summon, favoriteCallback, previewCallback, changed
local ready, combat, enabled = true, false, true
local frames = {}
function CreateFrame(kind, name, parent)
    local children, regions, scripts = {}, {}, {}
    local frame = setmetatable({
        children = children, regions = regions,
        SetScript = function(_, k, v) scripts[k] = v end,
        GetScript = function(_, k) return scripts[k] end,
        GetChildren = function() return unpack(children) end,
        GetRegions = function() return unpack(regions) end,
        IsObjectType = function(_, t) return t == kind end,
        CreateTexture = function(self) return CreateFrame("Texture", nil, self) end,
        CreateFontString = function(self) return CreateFrame("FontString", nil, self) end,
        GetFrameLevel = function() return 1 end,
        GetHeight = function() return 360 end,
        GetWidth = function() return 240 end,
        IsShown = function() return true end,
        NumLines = function() return 0 end,
        SetCreature = function(_, id) creature = id end,
    }, { __index = function(_, key) if key:sub(1, 1):match("%u") then return noop end end })
    if parent then
        local list = (kind == "Texture" or kind == "FontString") and parent.regions or parent.children
        list[#list + 1] = frame
    end
    if name then _G[name] = frame end
    frames[#frames + 1] = frame
    return frame
end
function hooksecurefunc(t, k, post)
    local original = assert(t[k])
    t[k] = function(...)
        local results = { original(...) }
        post(...)
        return unpack(results)
    end
end
function wipe(t) for k in pairs(t) do t[k] = nil end end
FauxScrollFrame_Update, FauxScrollFrame_GetOffset = noop, noop
IsModifiedClick = noop
bit = { band = function(value) assert(value == 0) return 0 end }
function UnitAura(_, i)
    if i == 1 then return "Other", nil,nil,nil,nil,nil,nil,nil,nil,nil,1234 end
    if i == 2 then return "Albino Drake", nil,nil,nil,nil,nil,nil,nil,nil,nil,60025 end
end
UnitBuff = UnitAura
if classic then dofile(classic .. "/Util/AuraUtil.lua") end
function InCombatLockdown() return combat end
UIErrorsFrame = { AddMessage = noop }
PlaySound = noop
CallCompanion = unexpected
PickupCompanion = function(kind, index) pickup = kind .. index end
function GetNumCompanions() return 1 end
function GetCompanionInfo(kind)
    if kind == "MOUNT" then return 284, "Warhorse", 13819 end
    return 444, "Kitten", 123
end
function IsMounted() return true end
DragonUI = {
    _dir = "", L = {}, ModelPivot = {}, WireModelView = noop, ResetModelRotation = noop,
    IsModuleEnabled = function() return enabled end,
    ToggleCollections = function() return "dragon" end,
}
local CP = {}
DragonUI.CharacterPanel = CP
DragonUI.SkinRedButton, DragonUI.SkinIconButton, DragonUI.After = noop, noop, noop
for _, file in ipairs({"characterpanel/listpane", "collections/core", "collections/journal"}) do
    assert(loadfile(dragon .. "/modules/" .. file .. ".lua"))("DragonUI", DragonUI)
end
CP.ListRevealShift = function() return 0 end
CP.ListRevealAlpha = function() return 1 end
local CO = DragonUI.Collections
CO.Kind, CO.IsShown = "MOUNT", function() return true end
CO.LeftInset, CO.RightInset, CO.TopBand, CO.BottomBand = CreateFrame(), CreateFrame(), CreateFrame(), CreateFrame()
DragonUI_NewEra = { dragon = DragonUI, L = {} }
for _, file in ipairs({"core/FrameUtil", "core/PanelChrome", "core/Tabs", "integration/Register"}) do
    dofile(newEra .. "/" .. file .. ".lua")
end
local mount = { id = 100001, spellId = 60025, previewCreatureEntry = 32158,
    collected = true, actionable = true, name = "Albino Drake", favorite = true }
local pet = { id = 200001, spellId = 123, previewCreatureEntry = 444, name = "Kitten",
    actionable = true, collected = true }
SoloCollections = {
    db = {}, ToggleJournal = function() return "fallback" end,
    Catalog = { Get = function(category) return {category == "MOUNTS" and mount or pet} end },
    CollectionState = { GetCategoryState = function() return ready and "Ready" or "Loading" end },
    Bridge = {
        RegisterStateListener = function(fn) changed = fn end,
        RequestCreaturePreview = function(kind, id, cb)
            assert(kind == 10 and id == mount.id)
            previewCallback = cb
            return 1
        end,
        SummonMount = function(id) summon = id end,
        GetCategoryState = function() return "Ready" end,
        SetMountFavorite = function(id, wanted, cb)
            assert(id == mount.id and not wanted and not favoriteCallback)
            favoriteCallback = cb
            return 2
        end,
    },
    MountActions = { Pickup = function(id) pickup = id end, PickupRandom = function() pickup = "random" end },
}
SoloCollections.UI = {}
dofile(addon .. "/Core/UIPlatform.lua")
assert(SoloCollections.UIPlatform:IsReady())
assert(SoloCollections.UIPlatform:RegisterFeature())
dofile(addon .. "/UI/DragonUI/CollectionsBridge.lua")
CO.BuildJournal(CreateFrame())
CO.RefreshJournal()
local entry = CO.Find("MOUNT", mount.spellId)
assert(entry.index == 0 and not entry.nativeIndex and entry.active and CO.CollectedCount("MOUNT") == 2)
assert(not CO.IsNew("MOUNT", entry.creatureID))
local row, native, detail
for _, f in ipairs(frames) do
    if f._entry == entry then row = f end
    if f._entry and f._entry.spellID == 13819 then native = f end
end
for _, f in ipairs(CO.RightInset.children[1].children) do
    if f:GetScript("OnDragStart") then detail = f end
end
local function drag(f) f:GetScript("OnDragStart")(f) end
drag(row)
assert(pickup == mount.id)
pickup, combat = nil, true
drag(row)
assert(not pickup)
combat = false
assert(creature == 32158 and previewCallback)
native:GetScript("OnClick")(native, "LeftButton")
previewCallback(true)
assert(creature == 284, "stale preview")
row:GetScript("OnClick")(row, "LeftButton")
previewCallback(true)
assert(creature == 32158)
drag(detail)
assert(pickup == mount.id)
drag(CO.TopBand.children[2])
assert(pickup == "random")
CO.Drag("CRITTER", CO.Find("CRITTER", pet.spellId))
assert(pickup == "CRITTER1")
CO.Drag("MOUNT", CO.Find("MOUNT", 13819))
assert(pickup == "MOUNT1")
CO.Summon("MOUNT", entry)
assert(summon == mount.id)
assert(CO.IsFavorite("MOUNT", entry.creatureID))
CO.ToggleFavorite("MOUNT", entry.creatureID)
CO.ToggleFavorite("MOUNT", entry.creatureID)
assert(not CO.IsFavorite("MOUNT", entry.creatureID))
favoriteCallback(false, "TIMEOUT")
assert(CO.IsFavorite("MOUNT", entry.creatureID))
favoriteCallback = nil
CO.ToggleFavorite("MOUNT", entry.creatureID)
mount.favorite = false
changed("Ready", 16)
favoriteCallback(false, "TIMEOUT")
assert(not CO.IsFavorite("MOUNT", entry.creatureID))
mount.collected = false
changed("Ready", 10)
pickup, summon = nil, nil
assert(row._entry.spellID == 13819 and native._entry.spellID == mount.spellId, "pool reused after re-sort")
drag(native)
drag(detail)
CO.Summon("MOUNT", entry)
assert(not pickup and not summon)
previewCallback(true)
assert(creature == 32158)
mount.collected = true
changed("Ready", 10)
assert(SoloCollections:ToggleJournal() == "dragon")
enabled = false
assert(SoloCollections:ToggleJournal() == "fallback")
ready, summon, pickup = false, nil, nil
CO.Summon("MOUNT", entry)
CO.Drag("MOUNT", entry)
CO.SummonRandomFavorite("MOUNT")
assert(not summon and not pickup)
print("DragonUI journal integration passed")

-- Run the actual transport and catalog through the ClassicAPI namespaces.
-- Change the globals after ClassicAPI captures them to detect accidental bypass.
local sent, loaded
function UnitName() return "Tester" end
function GetTime() return 5 end
function SendAddonMessage(prefix, message, channel, target)
    assert(prefix == "SC2" and channel == "WHISPER" and target == "Tester")
    sent = message
end
function LoadAddOn(name) loaded = name end
if classic then
    local private = {
        True = function() return true end, Void = noop, EventHandler = {},
        Tooltip = { ClearLines = noop, SetHyperlink = noop, NumLines = function() return 2 end },
    }
    CAPI_ScanTooltipTextLeft2 = { GetText = function() return "Mount description" end }
    for _, file in ipairs({"C_ChatInfo", "C_AddOns", "C_Spell"}) do
        assert(loadfile(classic .. "/Util/" .. file .. ".lua"))("!!!ClassicAPI", private)
    end
    SendAddonMessage, LoadAddOn = unexpected, unexpected
end
SoloCollections = {
    Localize = function(en) return en end,
    CollectionState = { SetSender = noop, SetChangedCallback = noop, BeginConnect = noop },
}
dofile(addon .. "/Core/Bridge.lua")
SoloCollections.Bridge.ConnectSC2(true)
assert(sent and sent:match("^H|1|"))
dofile(addon .. "/Core/Catalog.lua")
SoloCollections.Catalog.GetAppearanceSlotIndex()
assert(loaded == "SoloCollections_WardrobeData")
if classic then assert(SoloCollections.Catalog.ResolveMountDescription(mount) == "Mount description") end
print("Transport and catalog passed", classic and "with ClassicAPI" or "without ClassicAPI")
