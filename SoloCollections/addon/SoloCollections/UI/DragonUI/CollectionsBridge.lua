-- Present the account-authoritative SoloCollections mount and companion state
-- in DragonUI's existing Pets & Mounts journal.  DragonUI owns the window,
-- microbar button and visual behaviour; this adapter only replaces the
-- character-local companion API projection once the SC2 snapshot is ready.
local SC = SoloCollections
local Catalog = SC.Catalog
local State = SC.CollectionState
local Bridge = SC.Bridge
local DragonUI = _G.DragonUI
local CO = DragonUI and DragonUI.Collections

if not (Catalog and State and Bridge and CO) or CO.scAccountCollectionsBridge then
    return
end

CO.scAccountCollectionsBridge = true
SC.DragonUICollectionsBridge = true

local CATEGORY_BY_KIND = { MOUNT = "MOUNTS", CRITTER = "PETS" }
local TYPE_BY_KIND = { MOUNT = 10, CRITTER = 11 }
local FAVORITE_TYPE_BY_KIND = { MOUNT = 16, CRITTER = 17 }
local SOURCE_OFFSET = 1 -- SoloCollections uses 0-based source types; DragonUI uses 1-based values.

local original = {
    Description = CO.Description,
    MountCategory = CO.MountCategory,
    List = CO.List,
    CollectedCount = CO.CollectedCount,
    Find = CO.Find,
    Active = CO.Active,
    IsFavorite = CO.IsFavorite,
    ToggleFavorite = CO.ToggleFavorite,
    Summon = CO.Summon,
    SummonRandomFavorite = CO.SummonRandomFavorite,
    SourceIndex = CO.SourceIndex,
    HasNew = CO.HasNew,
    IsNew = CO.IsNew,
    MarkSeen = CO.MarkSeen,
}

local CP = DragonUI.CharacterPanel
local supported = CP and type(CP.PrewarmRowPools) == "function"
    and type(CO.BuildJournal) == "function" and type(CO.Description) == "function"
    and type(CO.IsShown) == "function" and type(hooksecurefunc) == "function"
local journalReady = false
local selectedEntry
local detailModel, uncollectedHint

function SC:UsesDragonUIJournal()
    return supported and (not CO.Enabled or CO:Enabled())
        and type(DragonUI.ToggleCollections) == "function"
end

local originalToggleJournal = SC.ToggleJournal
function SC:ToggleJournal()
    if self:UsesDragonUIJournal() then
        local result = DragonUI.ToggleCollections()
        if supported then return result end
        if CO.Close then CO.Close() end
    end
    return originalToggleJournal(self)
end

local cache = {
    MOUNT = { entries = nil, byCollectionId = {}, sourceBySpell = {} },
    CRITTER = { entries = nil, byCollectionId = {}, sourceBySpell = {} },
}
local pendingFavorites = { MOUNT = {}, CRITTER = {} }
local activeMountSpell
local mountSpells = {}

local function isMountAura(spells, _, _, ...)
    return spells[select(10, ...)] ~= nil
end

local function mountedSpell()
    if not IsMounted or not IsMounted() then return end
    if AuraUtil and AuraUtil.FindAura then
        -- ClassicAPI removes the legacy rank field from UnitAura.
        local spell = select(10, AuraUtil.FindAura(isMountAura, "player", "HELPFUL", mountSpells))
        return mountSpells[spell]
    end
    if not UnitBuff then return end
    for i = 1, 40 do
        local name, _, _, _, _, _, _, _, _, _, spell = UnitBuff("player", i)
        if not name then break end
        if mountSpells[spell] then return mountSpells[spell] end
    end
end

local function categoryFor(kind)
    return CATEGORY_BY_KIND[kind]
end

local function accountStateReady(kind)
    if State.HasAuthority and (not State.HasAuthority() or not State.sessionNonce) then return false end
    local category = categoryFor(kind)
    return category and Bridge.sc2Connected ~= false and State.GetCategoryState and State.GetCategoryState(category) == "Ready"
end

local function invalidate(kind)
    if kind then
        cache[kind].entries = nil
        cache[kind].byCollectionId = {}
        -- Retain the creature map during reconnect so stale account favorites
        -- cannot fall through to DragonUI’s character-local favorites.
        cache[kind].bySpell = {}
        cache[kind].sourceBySpell = {}
        return
    end
    invalidate("MOUNT")
    invalidate("CRITTER")
end

local function nativeBySpell(kind)
    local result = {}
    if type(GetNumCompanions) ~= "function" or type(GetCompanionInfo) ~= "function" then
        return result
    end
    for index = 1, (GetNumCompanions(kind) or 0) do
        local creatureId, name, spellId, icon, active = GetCompanionInfo(kind, index)
        spellId = tonumber(spellId)
        if creatureId and spellId then
            result[spellId] = {
                index = index,
                creatureId = creatureId,
                name = name,
                icon = icon,
                active = active and true or false,
            }
        end
    end
    return result
end

local function visibleName(value)
    return type(value) == "string" and value ~= "" and value ~= "?"
end

local function companionName(record, companion, spellId, fallback)
    if record and visibleName(record.name) then return record.name end
    if companion and visibleName(companion.name) then return companion.name end
    if type(GetSpellInfo) == "function" then
        local name = GetSpellInfo(spellId)
        if visibleName(name) then return name end
    end
    return fallback
end

local function accountEntries(kind)
    local kindCache = cache[kind]
    if kindCache.entries then
        return kindCache.entries
    end

    local category = categoryFor(kind)
    local native = nativeBySpell(kind)
    local records = Catalog.Get(category) or {}
    if kind == "MOUNT" then
        mountSpells = {}
        for _, record in ipairs(records) do
            local spell = record.spellId or record.canonicalActionSpellId
            if spell then
                mountSpells[spell] = spell
                mountSpells[record.canonicalActionSpellId or spell] = spell
            end
        end
        activeMountSpell = mountedSpell()
    end
    local entries = {}
    local byCollectionId, byCreature, bySpell = {}, {}, {}
    local sourceBySpell = {}
    local catalogSpellIds = {}
    for _, record in ipairs(records) do
        local collectionId = tonumber(record.id)
        local spellId = tonumber(record.spellId or record.canonicalActionSpellId)
        if collectionId and spellId then
            local localCompanion = native[spellId]
            local icon = record.icon or (localCompanion and localCompanion.icon)
            if not icon and GetSpellInfo then
                local _, _, spellIcon = GetSpellInfo(spellId)
                icon = spellIcon
            end
            local entry = {
                -- DragonUI uses a non-nil index for owned rows. Zero marks an
                -- account-only row. Native actions only receive nativeIndex.
                index = record.collected and (localCompanion and localCompanion.index or 0) or nil,
                nativeIndex = localCompanion and localCompanion.index,
                collectionId = collectionId,
                creatureID = record.previewCreatureEntry or (localCompanion and localCompanion.creatureId),
                collected = record.collected == true,
                actionable = record.actionable == true,
                favorite = record.favorite == true,
                mountCategories = record.mountCategories,
                description = record.description ~= "" and record.description or nil,
                name = companionName(record, localCompanion, spellId, "Collection #" .. collectionId),
                spellID = spellId,
                icon = icon,
                active = record.collected and ((kind == "MOUNT" and activeMountSpell == spellId)
                    or (localCompanion and localCompanion.active)) or false,
                scAccountCollection = true,
            }
            entries[#entries + 1] = entry
            byCollectionId[collectionId] = entry
            if entry.creatureID then
                -- Never authorize a write through an ambiguous preview identity.
                if byCreature[entry.creatureID] ~= nil then
                    byCreature[entry.creatureID] = false
                else
                    byCreature[entry.creatureID] = collectionId
                end
            end
            sourceBySpell[spellId] = (tonumber(record.sourceType) or 11) + SOURCE_OFFSET
            catalogSpellIds[spellId] = true
        end
    end

    -- Class summons are intentionally excluded from the account catalog: they
    -- are character-native spells rather than account rewards.  DragonUI
    -- should still display the class mounts that the client exposes, such as
    -- a Paladin's Summon Warhorse, and leave their actions to the native API.
    for spellId, companion in pairs(native) do
        if not catalogSpellIds[spellId] then
            if byCreature[companion.creatureId] then byCreature[companion.creatureId] = false end
            entries[#entries + 1] = {
                index = companion.index,
                collected = true,
                creatureID = companion.creatureId,
                name = companionName(nil, companion, spellId, "Companion #" .. spellId),
                spellID = spellId,
                icon = companion.icon,
                active = companion.active,
                scAccountCollection = false,
            }
        end
    end

    for _, entry in ipairs(entries) do bySpell[entry.spellID] = entry end
    table.sort(entries, function(left, right)
        if left.collected ~= right.collected then
            return left.collected
        end
        return tostring(left.name or "") < tostring(right.name or "")
    end)
    -- Seed each account category once. Native DragonUI tracks only learned
    -- companions and would otherwise flash every account unlock on first login.
    if SC.db then
        if type(SC.db.journalSeen) ~= "table" then SC.db.journalSeen = {} end
        if type(SC.db.journalSeen[kind]) ~= "table" then
            local seen = {}
            for id, entry in pairs(byCollectionId) do
                if entry.collected then seen[id] = true end
            end
            SC.db.journalSeen[kind] = seen
        end
    end
    kindCache.entries = entries
    kindCache.byCollectionId = byCollectionId
    kindCache.byCreature = byCreature
    kindCache.bySpell = bySpell
    kindCache.sourceBySpell = sourceBySpell
    return entries
end

function CO.List(kind)
    if not journalReady or not accountStateReady(kind) then
        return original.List(kind)
    end
    return accountEntries(kind)
end

function CO.CollectedCount(kind)
    if not journalReady or not accountStateReady(kind) then
        return original.CollectedCount(kind)
    end
    local count = 0
    for _, entry in ipairs(CO.List(kind)) do
        if entry.collected then count = count + 1 end
    end
    return count
end

function CO.Find(kind, spellId)
    if not journalReady or not accountStateReady(kind) then
        return original.Find(kind, spellId)
    end
    accountEntries(kind)
    return cache[kind].bySpell[tonumber(spellId)]
end

function CO.Active(kind)
    if not journalReady or not accountStateReady(kind) then
        return original.Active(kind)
    end
    for _, entry in ipairs(CO.List(kind)) do
        if entry.active then return entry end
    end
    return nil
end

local function accountId(kind, creatureID)
    if not journalReady then return end
    if cache[kind] and not cache[kind].entries and accountStateReady(kind) then accountEntries(kind) end
    local map = cache[kind] and cache[kind].byCreature
    if map then return map[creatureID] end
end

local function currentEntry(kind, id)
    if not accountStateReady(kind) then return end
    accountEntries(kind)
    return cache[kind].byCollectionId[id]
end

function CO.IsNew(kind, key)
    local id = accountId(kind, key)
    if id == false then return false end
    if not id then return original.IsNew(kind, key) end
    local entry = currentEntry(kind, id)
    local seen = SC.db and SC.db.journalSeen and SC.db.journalSeen[kind]
    return entry and entry.collected and seen and not seen[id] or false
end

function CO.MarkSeen(kind, key)
    local id = accountId(kind, key)
    if id == false then return false end
    if not id then return original.MarkSeen(kind, key) end
    if CO.IsNew(kind, key) then SC.db.journalSeen[kind][id] = true end
end

function CO.HasNew(kind)
    if not journalReady or not accountStateReady(kind) then return original.HasNew(kind) end
    for _, entry in ipairs(accountEntries(kind)) do
        if entry.collected and CO.IsNew(kind, entry.creatureID) then return true end
    end
    return false
end

function CO.IsFavorite(kind, key)
    local id = accountId(kind, key)
    if id == false then return false end
    if not id then return original.IsFavorite(kind, key) end
    local entry = currentEntry(kind, id)
    if not entry then return false end
    local pending = pendingFavorites[kind][id]
    if pending then return pending.wanted end
    return entry.favorite
end

local function refreshJournalSoon()
    if CO.RefreshJournal then CO.RefreshJournal() end
end

local function reportActionFailure(kind, reason)
    local prefix = kind == "MOUNT" and "Mount action failed: " or "Pet action failed: "
    local message = prefix .. tostring(reason or "UNKNOWN")
    if UIErrorsFrame and UIErrorsFrame.AddMessage then
        UIErrorsFrame:AddMessage(message, 1, 0.35, 0.2, 1)
    elseif DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage("|cffff9f40SoloCollections:|r " .. message)
    end
end

function CO.ToggleFavorite(kind, key)
    local id = accountId(kind, key)
    if id == false then return false end
    if not id then return original.ToggleFavorite(kind, key) end
    local entry = currentEntry(kind, id)
    if not entry or not entry.collected or not Bridge.GetCategoryState
        or Bridge.GetCategoryState(FAVORITE_TYPE_BY_KIND[kind]) ~= "Ready" then
        reportActionFailure(kind, "FAVORITES_SYNCING")
        return false
    end
    local pending = pendingFavorites[kind]
    if pending[id] then return pending[id].wanted end
    local setFavorite = kind == "MOUNT" and Bridge.SetMountFavorite
        or kind == "CRITTER" and Bridge.SetPetFavorite
    if type(setFavorite) ~= "function" then
        reportActionFailure(kind, "BRIDGE_UNAVAILABLE")
        return false
    end
    -- Keep the last authoritative value intact. A newer snapshot supersedes
    -- the optimistic write, even if its callback arrives after reconnection.
    local request = { wanted = not entry.favorite }
    pending[id] = request
    refreshJournalSoon()
    local function finish(ok, reason)
        if pendingFavorites[kind][id] ~= request then return end
        pending[id] = nil
        if ok then
            invalidate(kind)
        else
            reportActionFailure(kind, reason)
        end
        refreshJournalSoon()
    end
    if not setFavorite(id, request.wanted, finish) and pending[id] == request then
        finish(false, "BRIDGE_UNAVAILABLE")
    end
    return CO.IsFavorite(kind, key)
end

function CO.Summon(kind, entry)
    if not (entry and entry.scAccountCollection) then return original.Summon(kind, entry) end
    local current = currentEntry(kind, entry.collectionId)
    if not current or not current.collected or not current.actionable or current.spellID ~= entry.spellID then
        reportActionFailure(kind, "UNAVAILABLE_OR_SYNCING")
        return
    end
    local summon = kind == "MOUNT" and Bridge.SummonMount
        or kind == "CRITTER" and Bridge.SummonPet
    if type(summon) ~= "function" then
        reportActionFailure(kind, "BRIDGE_UNAVAILABLE")
        return
    end
    summon(entry.collectionId, function(ok, reason)
        if not ok then reportActionFailure(kind, reason) end
        invalidate(kind)
        refreshJournalSoon()
    end)
end

function CO.SummonRandomFavorite(kind)
    if not supported then return original.SummonRandomFavorite(kind) end
    if not accountStateReady(kind) then
        reportActionFailure(kind, "COLLECTIONS_SYNCING")
        return
    end
    local summon = kind == "MOUNT" and Bridge.SummonRandomMount
        or kind == "CRITTER" and Bridge.SummonRandomPet
    if type(summon) ~= "function" then
        reportActionFailure(kind, "BRIDGE_UNAVAILABLE")
        return
    end
    summon(function(ok, reason)
        if not ok then reportActionFailure(kind, reason) end
        invalidate(kind)
        refreshJournalSoon()
    end)
end

-- Account mounts use the same server-authorized action on the bar and in the
-- journal, including on characters that never learned the native mount spell.
function CO.Drag(kind, entry)
    if InCombatLockdown and InCombatLockdown() then return false end
    if entry and entry.scAccountCollection then
        if entry.collected == false or not accountStateReady(kind) then return false end
        if kind == "MOUNT" then
            return SC.MountActions.Pickup(entry.collectionId)
        end
        local current = currentEntry(kind, entry.collectionId)
        if not (current and current.collected and current.spellID == entry.spellID) then return false end
        if not current.nativeIndex then return SC.CompanionActions.PickupPet(entry.collectionId) end
        return PickupCompanion(kind, current.nativeIndex)
    end
    if entry and entry.index and entry.index > 0 and PickupCompanion then PickupCompanion(kind, entry.index) end
end

function CO.DragRandom(kind)
    if InCombatLockdown and InCombatLockdown() then return end
    if kind == "MOUNT" then return SC.MountActions.PickupRandom() end
    local index = CO.EnsureRandomMacro(kind)
    if index then PickupMacro(index) end
end

function CO.MountCategory(spellID)
    local entry = cache.MOUNT.bySpell and cache.MOUNT.bySpell[spellID]
    local categories = entry and entry.mountCategories
    if categories then return categories.ground, categories.flying, categories.aquatic end
    return original.MountCategory(spellID)
end

-- DragonUI requests the description when it paints the selected detail,
-- including after a filter, tab change or automatic selection.
function CO.Description(spellID)
    local kind = CO.Kind or "MOUNT"
    local entry = CO.Find(kind, spellID)
    local changed = selectedEntry ~= entry
    selectedEntry = entry
    if entry and entry.scAccountCollection then
        if detailModel and entry.creatureID and not entry.nativeIndex then
            local function showPreview()
                if selectedEntry ~= entry or not CO.IsShown() or CO.Kind ~= kind
                    or currentEntry(kind, entry.collectionId) ~= entry then return end
                if uncollectedHint then uncollectedHint:Hide() end
                detailModel:Show()
                detailModel:SetCreature(entry.creatureID)
            end
            if entry.previewReady and not entry.collected then
                -- DragonUI hides unlearned models after painting the description.
                -- Restore only the still-selected, server-approved preview.
                C_Timer.After(0, showPreview)
            elseif changed and not entry.previewReady and Bridge.RequestCreaturePreview then
                Bridge.RequestCreaturePreview(TYPE_BY_KIND[kind], entry.collectionId, function(ok)
                    if not ok then return end
                    entry.previewReady = true
                    showPreview()
                end)
            end
        end
        if entry.description and SC.IsChineseLocale and SC.IsChineseLocale() then return entry.description end
    end
    return original.Description(spellID)
end

-- Bind only DragonUI's own journal widgets. Its shared pool creates rows lazily,
-- so bind each row once when acquired, including rows created after resizing.
local function dragRow(row)
    return CO.Drag(CO.Kind, row._entry)
end

local function bindPool(scroll, _, pools)
    if not supported or not scroll or scroll ~= _G.DragonUICollectionsScroll then return end
    local pool = pools and pools[1]
    if not pool or type(pool.acquire) ~= "function" then return end
    local acquire = pool.acquire
    function pool:acquire()
        local row = acquire(self)
        if not row.scDragBound then
            row:SetScript("OnDragStart", dragRow)
            row.scDragBound = true
        end
        return row
    end
    journalReady = true
end

local function dragButton(parent)
    for _, child in ipairs({parent:GetChildren()}) do
        if child:IsObjectType("Button") and child:GetScript("OnDragStart") then return child end
    end
end

local function bindJournal()
    local detail
    if CO.RightInset then
        for _, pane in ipairs({CO.RightInset:GetChildren()}) do
            detail = dragButton(pane)
            if detail then
                for _, child in ipairs({pane:GetChildren()}) do
                    if child:IsObjectType("PlayerModel") then detailModel = child end
                end
                for _, region in ipairs({pane:GetRegions()}) do
                    if region:IsObjectType("FontString") and region:GetText() == DragonUI.L["Not collected yet"] then
                        uncollectedHint = region
                    end
                end
                break
            end
        end
    end
    if not journalReady or not detail or not detailModel then
        supported, journalReady = false, false
        return
    end
    detail:SetScript("OnDragStart", function() CO.Drag(CO.Kind, selectedEntry) end)
    local random = CO.TopBand and dragButton(CO.TopBand)
    if random then random:SetScript("OnDragStart", function() CO.DragRandom(CO.Kind) end) end
end

if supported then
    hooksecurefunc(CP, "PrewarmRowPools", bindPool)
    hooksecurefunc(CO, "BuildJournal", bindJournal)
end

function CO.SourceIndex(kind, spellId)
    if accountStateReady(kind) then
        local index = cache[kind].sourceBySpell[tonumber(spellId)]
        if index then return index end
    end
    return original.SourceIndex(kind, spellId)
end

local events = CreateFrame("Frame")
events:RegisterEvent("COMPANION_UPDATE")
events:RegisterEvent("COMPANION_LEARNED")
events:RegisterEvent("COMPANION_UNLEARNED")
events:RegisterEvent("UNIT_AURA")
events:SetScript("OnEvent", function(_, event, unit)
    if event == "UNIT_AURA" then
        if unit ~= "player" or not cache.MOUNT.entries or mountedSpell() == activeMountSpell then return end
        invalidate("MOUNT")
        refreshJournalSoon()
        return
    end
    invalidate()
    refreshJournalSoon()
end)

if Bridge.RegisterStateListener then
    Bridge.RegisterStateListener(function(_, typeId, change)
        typeId = tonumber(typeId)
        local changed = false
        for kind, ownedType in pairs(TYPE_BY_KIND) do
            if not typeId or typeId == ownedType or typeId == FAVORITE_TYPE_BY_KIND[kind] then
                if not typeId or typeId == FAVORITE_TYPE_BY_KIND[kind] then
                    if change and change.kind == "DELTA" and change.collectionId then
                        pendingFavorites[kind][change.collectionId] = nil
                    else
                        pendingFavorites[kind] = {}
                    end
                end
                invalidate(kind)
                changed = true
            end
        end
        if changed then refreshJournalSoon() end
        return false
    end)
end
