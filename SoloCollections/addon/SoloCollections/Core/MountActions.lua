local SC = SoloCollections
local Actions = {}
SC.MountActions = Actions
SC.CompanionActions = Actions

local function notice(enUS, zhCN)
    local message = SC.Localize(enUS, zhCN)
    if UIErrorsFrame and UIErrorsFrame.AddMessage then
        UIErrorsFrame:AddMessage(message, 1, 0.35, 0.2, 1)
    end
end

local function companionRecord(category, collectionId)
    if SC.Bridge.sc2Connected == false or not SC.CollectionState
        or SC.CollectionState.GetCategoryState(category) ~= "Ready" then
        return nil
    end
    for _, record in ipairs(SC.Catalog.Get(category) or {}) do
        if record.id == collectionId and record.collected and record.actionable
            and (category == "PETS" or record.draggable) and
            tonumber(record.canonicalActionSpellId or 0) > 0 then
            return record
        end
    end
end

local function result(ok, reason)
    if not ok then
        notice("Mount summon failed: " .. tostring(reason), "坐骑召唤失败：" .. tostring(reason))
    end
end

function Actions.Summon(collectionId)
    if not companionRecord("MOUNTS", collectionId) then
        notice("This mount is not collected or collections are still syncing.", "尚未收集该坐骑或收藏仍在同步。")
        return false
    end
    return SC.Bridge.SummonMount(collectionId, result)
end

function Actions.SummonRandom()
    return SC.Bridge.SummonRandomMount(result)
end

local function iconIndex(path)
    if type(path) ~= "string" or not (GetNumMacroIcons and GetMacroIconInfo) then return 1 end
    local wanted = path:lower():gsub("/", "\\")
    for index = 1, GetNumMacroIcons() do
        local icon = GetMacroIconInfo(index)
        if type(icon) == "string" and icon:lower():gsub("/", "\\") == wanted then return index end
    end
    return 1
end

local function pickup(name, action, icon, spellId)
    if InCombatLockdown and InCombatLockdown() then
        notice("Collection shortcuts cannot be dragged in combat.", "战斗中不能拖拽收藏快捷方式。")
        return false
    end
    if not (GetNumMacros and GetMacroInfo and CreateMacro and PickupMacro) then return false end
    local account, character = GetNumMacros()
    local accountLimit = MAX_ACCOUNT_MACROS or 36
    local characterLimit = MAX_CHARACTER_MACROS or 18
    local function find(first, last)
        for index = first, last do
            local _, _, body = GetMacroInfo(index)
            -- Match the action, not a user-editable name or localized tooltip.
            local storedAction = body and body:gsub("%s+$", ""):match("([^\n]+)$")
            if storedAction == action then return index end
        end
    end
    local index = find(1, account) or find(accountLimit + 1, accountLimit + character)
    if not index then
        local perCharacter = account >= accountLimit
        if perCharacter and character >= characterLimit then
            notice("Free a macro slot to drag this shortcut to an action bar.", "请腾出一个宏栏位以拖拽此快捷方式。")
            return false
        end
        local spellName = spellId and GetSpellInfo and GetSpellInfo(spellId)
        local body = (spellName and ("#showtooltip " .. spellName .. "\n") or "") .. action
        local ok, created = pcall(CreateMacro, name, iconIndex(icon), body, perCharacter)
        if not ok or not created or created == 0 then
            notice("Could not create the shortcut.", "无法创建快捷方式。")
            return false
        end
        index = created
    end
    PickupMacro(index)
    return true
end

function Actions.Pickup(collectionId)
    local record = companionRecord("MOUNTS", collectionId)
    if not record then
        notice("This mount is not collected or collections are still syncing.", "尚未收集该坐骑或收藏仍在同步。")
        return false
    end
    return pickup("SCM" .. collectionId,
        "/run SoloCollections.MountActions.Summon(" .. collectionId .. ")",
        record.icon, record.canonicalActionSpellId)
end

function Actions.PickupRandom()
    return pickup("SC Random Mount", "/run SoloCollections.MountActions.SummonRandom()",
        "Interface\\Icons\\Ability_Mount_RidingHorse")
end

-- A pet shared from another character has no PickupCompanion index.
function Actions.PickupPet(collectionId)
    local record = companionRecord("PETS", collectionId)
    if not record then return false end
    return pickup("SCP" .. collectionId,
        "/run SoloCollections.CompanionActions.SummonPet(" .. collectionId .. ")",
        record.icon, record.canonicalActionSpellId)
end

function Actions.SummonPet(collectionId)
    if not companionRecord("PETS", collectionId) then
        notice("This pet is unavailable or collections are still syncing.", "小宠物不可用或收藏仍在同步。")
        return false
    end
    return SC.Bridge.SummonPet(collectionId, function(ok, reason)
        if not ok then notice("Pet summon failed: " .. tostring(reason), "小宠物召唤失败：" .. tostring(reason)) end
    end)
end
