GLOBAL.setmetatable(env, { __index = function(t, k) return GLOBAL.rawget(GLOBAL, k) end })

local FoodProfile = require("net/food_profile")

AddPrefabPostInit("player_classified", function(inst)
    inst.net_csp_foodprofile = GLOBAL.net_string(inst.GUID, "csp_foodprofile.", "csp_foodprofile_dirty")
    if FoodProfile.CLIENT_SIDE then
        inst:ListenForEvent("csp_foodprofile_dirty", function(inst)
            local Popup = require("ui/recipe_popup")
            Popup.OnFoodProfileChanged(inst)
        end)
    end
end)

if TheNet ~= nil and TheNet:GetIsServer() then
    AddPlayerPostInit(function(player)
        if not (TheWorld and TheWorld.ismastersim) then return end
        local queued = false
        local function push()
            if player:IsValid() then
                FoodProfile.Send(player)
            end
        end
        local function push_soon()
            if queued or not player:IsValid() then return end
            queued = true
            player:DoTaskInTime(0, function()
                queued = false
                push()
            end)
        end
        player:ListenForEvent("oneat", push_soon)
        player:ListenForEvent("equip", push_soon)
        player:ListenForEvent("unequip", push_soon)
        player:DoTaskInTime(0, push)
        player:DoTaskInTime(1, push)
    end)
end

AddComponentPostInit("foodmemory", function(self)
    if not (TheWorld and TheWorld.ismastersim) then return end
    local function wrap_expiry(rec, prefab)
        if rec == nil or rec.task == nil then return end
        local remaining = GLOBAL.GetTaskRemaining(rec.task)
        if remaining == nil or remaining < 0 then
            remaining = self.duration
        end
        rec.task:Cancel()
        rec.task = self.inst:DoTaskInTime(remaining, function()
            self.foods[prefab] = nil
            if self.inst ~= nil and self.inst:IsValid() then
                FoodProfile.Send(self.inst)
            end
        end)
    end
    local RememberFood = self.RememberFood
    self.RememberFood = function(self, prefab, ...)
        RememberFood(self, prefab, ...)
        local base = self:GetBaseFood(prefab)
        wrap_expiry(self.foods[base], base)
    end
    local OnLoad = self.OnLoad
    self.OnLoad = function(self, data, ...)
        OnLoad(self, data, ...)
        for prefab, rec in pairs(self.foods) do
            wrap_expiry(rec, prefab)
        end
    end
end)

if TheNet ~= nil and TheNet:IsDedicated() then
    return
end

Assets = Assets or {}
table.insert(Assets, Asset("ATLAS", "images/food_tags.xml"))
table.insert(Assets, Asset("IMAGE", "images/food_tags.tex"))
table.insert(Assets, Asset("ATLAS", "images/food_types.xml"))
table.insert(Assets, Asset("IMAGE", "images/food_types.tex"))

require "ingredienttags"
require "foodatlas"
local cooking = require("cooking")

local Config = require("config/config_manager")

local function ClientConfig(name)
    local v = GetModConfigData(name, true)
    if v == nil then v = GetModConfigData(name) end
    return v
end

Config.Setup({
    language               = ClientConfig("language"),
    enable_auto_cook       = ClientConfig("enable_auto_cook"),
    auto_cook_mode         = ClientConfig("auto_cook_mode"),
    auto_cook_range        = ClientConfig("auto_cook_range"),
    enable_backpack_check  = ClientConfig("enable_backpack_check"),
    recipe_select_behavior = ClientConfig("recipe_select_behavior"),
    enable_hof_compat      = GetModConfigData("enable_hof_compat"),
    enable_myth_compat     = GetModConfigData("enable_myth_compat"),
    enable_xd_compat       = GetModConfigData("enable_xd_compat"),
    enable_water_compat    = GetModConfigData("enable_water_compat"),
    enable_lj_compat       = GetModConfigData("enable_lj_compat"),
    combo_calc_limit       = ClientConfig("combo_calc_limit"),
    show_viewport_border   = ClientConfig("show_viewport_border"),
    enable_debug_logging   = GetModConfigData("enable_debug_logging"),
    enable_ui_drag         = ClientConfig("enable_ui_drag"),
})

local _language_map = {
    zh = "cn",  zhr = "cn", zht = "cn",
    ch = "cn",  chs = "cn", sc = "cn", chinese = "cn",
    ru = "ru",  russian = "ru",
}
local function LoadLanguage()
    local lang = Config.language
    if lang == "auto" then
        lang = _language_map[_G.LanguageTranslator and _G.LanguageTranslator.defaultlang] or "en"
    else
        lang = _language_map[lang] or lang
    end
    if lang == "cn" then
        modimport("scripts/language/cn.lua")
    else
        modimport("scripts/language/en.lua")
    end
end
LoadLanguage()

local ContainerDetector = require("container/container_detector")
local CookbookData = require("data/cookbook_data")
local PanelManager = require("ui/recipe_panel_manager")
local Logger = require("debug/logger")
local ContainerUiDrag = require("ui/container_ui_drag")

local g_cookbook_data = CookbookData()
PanelManager.Setup(g_cookbook_data)
ContainerUiDrag.Init(Config, PanelManager, AddClassPostConstruct)

local _last_env_fingerprint = nil

local function RefreshOnEnvironmentChange()
    local fp = Logger.GetEnvironmentFingerprint()
    if fp == _last_env_fingerprint then return end
    _last_env_fingerprint = fp
    local n = g_cookbook_data:RefreshEnvironmentLocked()
    if Logger.IsEnabled() then
        print(string.format("[智能锅] 环境变化(%s)，局部刷新受环境影响料理 %d 个", fp, n))
    end
    PanelManager.ForceRefreshPanels()
end

local function DumpInitStats()
    if not Logger.IsEnabled() then return end
    local db = g_cookbook_data
    local ing_count = 0
    for _ in pairs(cooking.ingredients or {}) do ing_count = ing_count + 1 end
    print("[智能锅] 初始化完成: 料理共" .. #db.all .. "种, 食材材料共" .. ing_count .. "种")
end

local function InstallConsoleCommands()
    rawset(GLOBAL, "ClearAutoCookMemory", function()
        PanelManager.ClearAllAutoCookMemory()
        print(STRINGS.CSP.MEMORY_CLEARED)
    end)
end

AddSimPostInit(function()
    InstallConsoleCommands()
    g_cookbook_data:Collect()
    _last_env_fingerprint = Logger.GetEnvironmentFingerprint()
    DumpInitStats()

    local TheWorld = _G.TheWorld
    if TheWorld then
        TheWorld:ListenForEvent("seasontick", RefreshOnEnvironmentChange)
        TheWorld:ListenForEvent("moonphasechanged2", RefreshOnEnvironmentChange)
    end
end)

AddClassPostConstruct("cameras/followcamera", function(self)
    local _ZoomIn = self.ZoomIn
    self.ZoomIn = function(self, ...)
        if PanelManager.HasPanels() then return end
        return _ZoomIn(self, ...)
    end
    local _ZoomOut = self.ZoomOut
    self.ZoomOut = function(self, ...)
        if PanelManager.HasPanels() then return end
        return _ZoomOut(self, ...)
    end
end)

AddClassPostConstruct("screens/playerhud", function(self)
    local _OpenContainer = self.OpenContainer
    self.OpenContainer = function(self, container, side)
        _OpenContainer(self, container, side)

        local device = ContainerDetector.Match(container)
        if device then
            PanelManager.CreatePanel(self, container, device.is_brewer)
        else
            PanelManager.BindExtContainer(container)
            PanelManager.NotifyAll()
        end
    end

    local _CloseContainer = self.CloseContainer
    self.CloseContainer = function(self, container, side)
        if ContainerDetector.Match(container) then
            PanelManager.DestroyPanel(container)
        else
            PanelManager.UnbindExtContainer(container)
            PanelManager.NotifyAll()
        end
        _CloseContainer(self, container, side)
    end
end)
