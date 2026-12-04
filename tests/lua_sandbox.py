"""Engine stubs and a copy of the game's mod sandbox (LuaModEnv) for running mod Lua
in an embedded Lua 5.4. Copied from SAD Framework agent/tests/test_lua_mod.py."""

ENGINE_STUBS = r"""
local P = {}
P.__index = P
function P:x() return self[1] end
function P:y() return self[2] end
function P:z() return self[3] end
function point(x, y, z) return setmetatable({x, y, z or 0}, P) end
function IsPoint(v) return getmetatable(v) == P end

g_Classes = {
  CObject = {},
  Human = { SetActivity = function(self, a) self.current_activity = a; return a, "ok" end,
            GetHunger = function(self) return 35 end },
  Building = {},
}
local parents = { Human = "CObject", Building = "CObject" }
function IsKindOf(o, cls)
  local c = type(o) == "table" and o.class
  while c do
    if c == cls then return true end
    c = parents[c]
  end
  return false
end
HandleToObject = {}
local objs = {}
function make(cls, h, fields)
  local o = setmetatable(fields, { __index = g_Classes[cls] })
  o.class = cls; o.handle = h
  o.GetPos = function(self) return point(h, h * 2, 0) end
  HandleToObject[h] = o
  objs[#objs + 1] = o
  return o
end
function IsValid(o) return type(o) == "table" and o.handle ~= nil end
function MapForEach(scope, cls, fn)
  for _, o in ipairs(objs) do
    if IsKindOf(o, cls) then if fn(o) == "break" then break end end
  end
end
function GameTime() return 12345 end
function RealTime() return 999 end
function GetTimeFactor() return 1000 end
function IsPaused() return false end
SpeedCalls = {}
function SetGameSpeed(s) SpeedCalls[#SpeedCalls + 1] = s end
CurrentMap = "TestMap"
local ada = make("Human", 1, { Name = "Ada", Health = 90000, Fatigue = 20000, current_activity = "Idle" })
local bram = make("Human", 2, { Name = "Bram <color blue>(Sleeping)</color>", Health = 40000 })
local raider = make("Human", 4, { Name = "Raider" })
make("Building", 3, { Name = "Shelter" })
UIPlayer = {
  labels = { Survivors = { ada, bram } },
  GetDisplayedResAmount = function(self, id) if id == "Food" then return 12000 end end,
  research_center = { active_tech = "Farming", research_queue = { "Farming", "Tools" },
    rfnEnqueueTech = function(self, id) self.research_queue[#self.research_queue + 1] = id; return true end },
}
-- An open story-event popup, stored like Lua/StoryBits.lua's WaitStoryBitPopup does.
g_StoryBitPopupParams = { { "TachyonSource", "Tachyon source", nil, "Our sensors are reacting<newline>to bursts.",
  nil, nil, { "Most curious!", "Ignore it" }, { true, false }, { "(unlock <em>Tachyon source</em> expedition)", "" } } }
PopupAnswers = {}
function NetSyncEvent(name, id, choice) PopupAnswers[#PopupAnswers + 1] = name .. ":" .. id .. ":" .. choice end
UIPlayer_research_calls = {}
-- Main-menu API (shapes from Lua/GameStart.lua, Lua/PreGameSetup.lua, CommonLua/Savegame.lua).
local presets = {
  ScenarioDef = { { id = "CrashLanding", display_name = "Crash Landing", description = "Survive." } },
  RegionDef = { { id = "Sobrius" }, { id = "Gradient" } },
  MoonDef = { { id = "Concordia" } },
  GameDifficultyDef = { { id = "Medium" } },
  GameRuleDef = { { id = "RandomSurvivors" } },
  CharacterDef = { { id = "Hann", SelectableOnNewGame = true, FirstName = "Hann", LastName = "Tae" }, { id = "Laara", SelectableOnNewGame = true },
                   { id = "Villain", SelectableOnNewGame = false } },
}
function ForEachPreset(class, fn) for _, p in ipairs(presets[class] or {}) do fn(p, "Default") end end
GameSettings = { scenario = "CrashLanding", region = "Sobrius", moon = "Concordia", game_difficulty = "Medium" }
GameSettings.__index = GameSettings
function GameSettings:new() return setmetatable({ seed_text = "alpha-beta", game_rules = {} }, self) end
function GameSettings:SetProperty(k, v) self[k] = v end
function GameSettings:CanAddGameRule(r) return true end
function GameSettings:AddGameRule(r) self.game_rules[r] = true end
function GameSettings:ThrowRandom() if self.region == "Random" then self.region = "Gradient" end end
StartedGames = {}
function StartGameFromMenu(settings) StartedGames[#StartedGames + 1] = settings end
function xxhash(s) return 7 end
function PGSurvivorsSelectorCreate(game, seed)
  return { ExtractRecruitedHumanDefs = function() return { presets.CharacterDef[1] } end }
end
function PGSurvivorsSelectorDestroy() end
Savegame = { ListForTag = function(tag)
  return nil, { { savename = "Colony.savegame.sav", displayname = "Colony <em>1</em>", timestamp = 5, extra = {}, TerrainHash = 99 } } end }
LoadedSaves = {}
function LoadGame(name, params) LoadedSaves[#LoadedSaves + 1] = name; if name == "bad" then return "File is corrupt" end end
MenuOpened = 0
function OpenPreGameMainMenu() MenuOpened = MenuOpened + 1; CurrentMap = '' end
function GetDialog(id) return nil end
-- Runs jobs synchronously; without Sleep the bridge's own loop still won't start.
function CreateRealTimeThread(f, ...) f(...) end
-- Things the real sandbox hides from mods; the bridge must not need them.
AsyncStringToFile = function() error("blacklisted") end
"""

# A faithful copy of CommonLua/Classes/Mod.lua LuaModEnv (blacklist subset).
MOD_ENV = r"""
local blacklist = { io = true, load = true, loadstring = true, dofile = true,
  AsyncStringToFile = true, AsyncFileToString = true, AsyncFileDelete = true,
  AsyncFileRename = true, AsyncCreatePath = true, os = true, _G = true,
  -- The game's Lua has no math library at all.
  math = true }
function MakeModEnv()
  local original_G = _G
  local env = {}
  local meta = {}
  meta.__index = function(e, key)
    if blacklist[key] then return end
    local value = rawget(original_G, key)
    if value ~= nil then return value end
    error("Attempt to use an undefined global '" .. tostring(key) .. "'", 1)
  end
  meta.__newindex = function(e, key, value)
    if blacklist[key] then return end
    if not Loading and rawget(original_G, key) == nil then
      error("Attempt to create a new global '" .. tostring(key) .. "'", 1)
    end
    rawset(original_G, key, value)
  end
  env._G = env
  env.rawget = function(t, key)
    local v = rawget(t, key)
    if rawequal(t, env) and v == nil and not blacklist[key] then return rawget(original_G, key) end
    return v
  end
  env.os = { time = os.time }
  -- The game's release build makes error() and assert() return instead of raise.
  env.error = function() end
  env.assert = function(v, ...) return v, ... end
  return setmetatable(env, meta)
end
"""

