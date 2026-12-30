local TheNet = TheNet
local SERVER_SIDE = TheNet:GetIsServer()
local CLIENT_SIDE = TheNet:GetIsClient() or (SERVER_SIDE and not TheNet:IsDedicated())

local function _CollectEdibleTags(values, out)
    for _, v in ipairs(values or {}) do
        if type(v) == "table" then
            for _, t in ipairs(v.types or {}) do
                out["edible_" .. t] = true
            end
        elseif type(v) == "string" then
            out["edible_" .. v] = true
        end
    end
end

local function _Keys(set)
    local list = {}
    for k in pairs(set) do
        table.insert(list, k)
    end
    return list
end

local function Build(player)
    if player == nil or not player:IsValid() then return nil end
    local comps = player.components
    local eater = comps ~= nil and comps.eater or nil
    if eater == nil then return nil end
    local affinity = comps.foodaffinity
    local memory = comps.foodmemory

    local prefer_set = {}
    _CollectEdibleTags(eater.preferseating, prefer_set)

    local profile = {
        prefer = _Keys(prefer_set),
        preferred = eater.preferseatingtags or {},
        strong = eater.strongstomach == true or player:HasTag("strongstomach"),
        raw = eater.eatsrawmeat == true or player:HasTag("eatsrawmeat"),
        absorb = {
            eater.healthabsorption or 1,
            eater.hungerabsorption or 1,
            eater.sanityabsorption or 1,
        },
    }

    if affinity ~= nil then
        profile.prefab_aff = affinity.prefab_affinities or {}
        profile.foodtype_aff = affinity.foodtype_affinities or {}
        profile.tag_aff = affinity.tag_affinities or {}
    end

    if memory ~= nil then
        local counts = {}
        for prefab, rec in pairs(memory.foods or {}) do
            counts[prefab] = rec.count or 0
        end
        profile.memory_counts = counts
        profile.memory_mults = memory.mults or {}
    end

    return json.encode(profile)
end

local function Send(player)
    if TheWorld == nil or not TheWorld.ismastersim then return end
    local classified = player ~= nil and player.player_classified or nil
    if classified == nil or classified.net_csp_foodprofile == nil then return end
    local str = Build(player)
    if str ~= nil and classified.net_csp_foodprofile:value() ~= str then
        classified.net_csp_foodprofile:set(str)
    end
end

local function Decode(str)
    if type(str) ~= "string" or str == "" then return nil end
    local ok, profile = pcall(json.decode, str)
    if ok and type(profile) == "table" then
        return profile
    end
    return nil
end

local _last_raw = nil
local _last_profile = nil

local function GetProfile(player)
    local classified = player ~= nil and player.player_classified or nil
    if classified == nil or classified.net_csp_foodprofile == nil then return nil end
    local raw = classified.net_csp_foodprofile:value()
    if type(raw) ~= "string" or raw == "" then return nil end
    if raw ~= _last_raw then
        _last_raw = raw
        _last_profile = Decode(raw)
    end
    return _last_profile
end

return {
    CLIENT_SIDE = CLIENT_SIDE,
    Send = Send,
    GetProfile = GetProfile,
}
