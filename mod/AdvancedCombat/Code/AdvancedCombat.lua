-- Advanced Combat: the shared core. Loaded first; every feature file after it
-- registers itself with AC.register(name, feature).
--
-- Other mods use the public API below (AC.describe / set / toggle / is_on).
--
-- A feature is a table with any of:
--   install()   called on load and every Config.install_every_ms (idempotent:
--               add restrictions, UI entries, ...); returns true once in place
--   active()    true when tick() has work to do (cheap check)
--   tick()      one pass of the feature's logic, every Config.tick_ms (real time)
--   game_time   true: tick every Config.tick_ms of game time instead, so more
--               often at higher game speeds
-- Errors in one feature are caught and printed; they never stop the others.
--
-- The mod sandbox has no math library and errors on undefined globals, so
-- every engine global is read with rawget (AC.global) and every engine call is
-- pcall'ed (AC.call). All code files of the mod share one environment, so the
-- AdvancedCombat table set here is visible to the feature files.

local AC = rawget(_G, "AdvancedCombat")
if not AC then AC = {}; rawset(_G, "AdvancedCombat", AC) end

AC.Version = "1.0.0"

AC.Config = AC.Config or {
	tick_ms = 250,
	min_tick_ms = 50, -- shortest real time between two ticks of the game_time features
	install_every_ms = 3000,
	-- Enemies come from the game's threat notifications (g_NotificationObjs).
	notifications = { "AnimalAttack", "AnimalAttack_Spawned", "AnimalsBerserk",
		"RobotAttack", "RobotAttack_Spawned", "AnimalPest_Spawned" },
}

---------------------------------------------------------------- helpers

local U = {}
AC.Util = U

function U.global(name)
	local ok, v = pcall(rawget, _G, name)
	if ok then return v end
end

function U.call(obj, method, ...)
	local fn = obj and obj[method]
	if type(fn) ~= "function" then return nil end
	local ok, a, b = pcall(fn, obj, ...)
	if ok then return a, b end
end

function U.field(obj, name)
	local ok, v = pcall(function() return obj[name] end)
	if ok then return v end
end

function U.valid(obj)
	local fn = U.global("IsValid")
	if type(fn) == "function" then
		local ok, r = pcall(fn, obj)
		return ok and r and true or false
	end
	return type(obj) == "table"
end

function U.real_time()
	local fn = U.global("RealTime")
	if type(fn) == "function" then
		local ok, t = pcall(fn)
		if ok and type(t) == "number" then return t end
	end
	return 0
end

-- Game time (ms; stops while paused, runs faster at higher speeds). Weapon
-- cooldowns are in game time.
function U.game_time()
	local fn = U.global("GameTime")
	if type(fn) == "function" then
		local ok, t = pcall(fn)
		if ok and type(t) == "number" then return t end
	end
	return U.real_time()
end

function U.log(msg)
	local p = U.global("print")
	if p then pcall(p, "[AdvancedCombat] " .. tostring(msg)) end
end

-- Translated text when T() is available, else the plain string.
function U.text(id, s)
	local T = U.global("T")
	if type(T) == "function" then
		local ok, v = pcall(T, id, s)
		if ok and v then return v end
	end
	return s
end

-- An object's position as { x = , y = } (mm), or nil.
function U.pos_of(obj)
	return U.xy(U.call(obj, "GetPos"))
end

-- An engine point as { x = , y = } (mm), or nil.
function U.xy(p)
	if type(p) ~= "table" and type(p) ~= "userdata" then return nil end
	local ok, x, y = pcall(function()
		if type(p.x) == "function" then return p:x(), p:y() end
		return p[1], p[2]
	end)
	if ok and type(x) == "number" then return { x = x, y = y } end
end

function U.isqrt(n)
	local sq = U.global("sqrt")
	if type(sq) == "function" then
		local ok, r = pcall(sq, n // 1)
		if ok and type(r) == "number" then return r end
	end
	return (n + 0.0) ^ 0.5 // 1
end

function U.dist(p, q)
	if not p or not q then return nil end
	local dx, dy = p.x - q.x, p.y - q.y
	return U.isqrt(dx * dx + dy * dy)
end

function U.point(x, y, z)
	local fn = U.global("point")
	if type(fn) == "function" then
		local ok, p = pcall(fn, x // 1, y // 1, z)
		if ok then return p end
	end
	return { x, y, z }
end

-- A passable point at (or near) x, y on the walkable surface.
function U.walkable(x, y)
	local z
	local wz = U.global("GetWalkableZ")
	if type(wz) == "function" then
		local ok, gz = pcall(wz, U.point(x, y))
		if ok then z = gz end
	end
	local p = U.point(x, y, z)
	local terr = U.global("terrain")
	if type(terr) == "table" and type(terr.FindPassable) == "function" then
		local ok, q = pcall(terr.FindPassable, p, 0, 3000)
		if ok and q then return q end
	end
	return p
end

-- The unit's attack target (GetAttackTarget exists only in developer builds).
function U.target_of(o)
	local fn = o and o.GetAttackTarget
	if type(fn) == "function" then
		local ok, t = pcall(fn, o)
		if ok then return t end
	end
	return U.field(o, "attack_target")
end

-- The importance the UI uses for orders to drafted units.
function U.draft_importance()
	local c = U.global("const")
	return type(c) == "table" and c.CommandImportance and c.CommandImportance.CmdDraftMode or 50
end

-- The player's survivors.
function U.survivors()
	local p = U.global("UIPlayer")
	local list = type(p) == "table" and p.labels and p.labels.Survivors
	return type(list) == "table" and list or {}
end

-- A creature the player wants alive: pacified, tamed, or marked for taming (unless it's
-- attacking someone again). The game still counts it as a valid target, except for
-- pacifying weapons (UnitAnimal:CanBeTargeted), and it can stay in the notifications.
function U.spared(o)
	if U.field(o, "forced_pacification") or U.field(o, "is_tamed") then return true end
	if U.field(o, "attack_target") then return false end
	return U.call(o, "GetTamingActivityObject") and true or false
end

-- Living enemies from the game's threat notifications: { obj, pos, command,
-- active } (active: coming at someone, not idle / eating / sleeping / fleeing).
-- Leaves out the ones to spare.
local PASSIVE = { Idle = true, CmdEat = true, CmdSleep = true, CmdRoam = true,
	CmdDespawn = true, Flee = true, CmdIdle = true }
function U.enemies()
	local objs = U.global("g_NotificationObjs")
	if type(objs) ~= "table" then return {} end
	local out, seen = {}, {}
	for _, id in ipairs(AC.Config.notifications) do
		local list = objs[id]
		for _, o in ipairs(type(list) == "table" and list or {}) do
			if not seen[o] and U.valid(o) and not U.call(o, "IsDead") and not U.spared(o) then
				seen[o] = true
				local p = U.pos_of(o)
				if p then
					local cmd = U.field(o, "command")
					out[#out + 1] = { obj = o, pos = p, command = cmd, active = not PASSIVE[cmd or ""] }
				end
			end
		end
	end
	return out
end

-- A weapon's definition (Resources[id]), or nil.
function U.weapon_def(id)
	local res = U.global("Resources")
	local def = type(res) == "table" and id and res[id]
	return type(def) == "table" and def or nil
end

-- Is the survivor piloting a mech? The mech does the fighting then, and any
-- order to the pilot (e.g. a Skirmish run) would pull them out of it.
function U.in_mech(s)
	local m = U.field(s, "operated_mech")
	return m ~= nil and m ~= false
end

-- The tower (FortificationTower) the unit stands on, or nil. The game sets
-- on_tower while climbing up (HumanoidCompositeBody:TraverseTower) and clears it
-- on the way down or a fall.
function U.on_tower(s)
	local t = U.field(s, "on_tower")
	if t and U.valid(t) then return t end
end

-- In a fight: in the attack command, or with a target (scheduled or live).
function U.fighting(s)
	if U.field(s, "command") == "WaitAttackTarget" or U.field(s, "attack_target_scheduled") then
		return true
	end
	local t = U.field(s, "attack_target")
	return U.valid(t) and not U.call(t, "IsDead")
end

-- Orders a survivor to attack t the way a right-click does, and remembers the
-- order as the mod's. Every order runs in a new command thread, so one the
-- player gives later, even on the same target, isn't mistaken for it.
local ATTACK_FLAGS = 904 -- COMBAT_FORCE_AGGRESSION | KEEP_TARGET | NO_DISENGAGE | ANY_TARGET
AC.orders = AC.orders or setmetatable({}, { __mode = "k" })
function U.order_attack(s, t)
	local ok = U.call(s, "TryAttackTargetReason", "DirectOrder", t, ATTACK_FLAGS)
	if ok then AC.orders[s] = { target = t, thread = U.field(s, "command_thread") } end
	return ok
end

-- Is the survivor carrying out an attack the mod ordered (not the player)?
function U.on_our_order(s)
	local o = AC.orders[s]
	return o ~= nil and U.field(s, "command") == "WaitAttackTarget"
		and U.target_of(s) == o.target and U.field(s, "command_thread") == o.thread
end

-- Is the enemy running away?
function U.is_fleeing(o)
	return U.field(o, "command") == "Flee" or U.field(o, "fleeing") == true
end

-- Drafted (manually controlled), conscious, living survivors with `toggle` on,
-- not piloting a mech.
function U.drafted_with(toggle)
	local out = {}
	for _, s in ipairs(U.survivors()) do
		if U.valid(s) and U.field(s, toggle) == true and U.call(s, "IsManuallyControlled")
			and not U.call(s, "IsUnconscious") and not U.call(s, "IsDead") and not U.in_mech(s) then
			out[#out + 1] = s
		end
	end
	return out
end

-- Some survivor has `toggle` on (cheap check for a feature's active()).
function U.any_with(toggle)
	for _, s in ipairs(U.survivors()) do
		if U.field(s, toggle) == true then return true end
	end
	return false
end

-- A table with weak keys (per-unit state: dead units drop out).
function U.weak() return setmetatable({}, { __mode = "k" }) end

-- Adds a toggle to every survivor's Other restrictions (character panel).
-- The panel's checkbox calls rfnSetRestriction(id, value), which sets unit[id].
-- spec: { id, display_name, rollover_text, condition = function(unit) }.
function U.install_restriction(spec)
	local classes = U.global("g_Classes")
	local human = type(classes) == "table" and classes.Human
	local list = type(human) == "table" and human.UnitRestrictions
	if type(list) ~= "table" then return false end
	for _, r in ipairs(list) do
		if r.id == spec.id then return true end
	end
	list[#list + 1] = {
		id = spec.id,
		display_name = spec.display_name,
		rollover_title = spec.rollover_title or spec.display_name,
		rollover_text = spec.rollover_text,
		default = false,
		condition = spec.condition,
	}
	if rawget(human, spec.id) == nil then human[spec.id] = false end
	return true
end

---------------------------------------------------------------- features

AC.features = AC.features or {}   -- in load order
AC.by_name = AC.by_name or {}

function AC.register(name, feature)
	feature.name = name
	if not AC.by_name[name] then AC.features[#AC.features + 1] = feature end
	AC.by_name[name] = feature
	AC[name] = feature
	if feature.install then pcall(feature.install) end
	return feature
end

---------------------------------------------------------------- public API
-- For other mods (e.g. the SAD Bridge). Each mod runs in its own environment,
-- so they find this table through the game's ModsLoaded list
-- (mod.id == "AdvancedCombat", mod.env.AdvancedCombat) and check AC.API.
--
-- A feature may declare:
--   Version         string
--   toggle          id of its per-survivor toggle (a field on the unit, shown
--                   in the Other restrictions; set with rfnSetRestriction)
--   Config          its settings (numbers, booleans, strings)
--   Limits          { key = { min, max } } for numeric settings
--   stats()         a small table of counters for status views

AC.API = 1

local function copy_settings(cfg)
	local out = {}
	for k, v in pairs(cfg or {}) do
		local t = type(v)
		if t == "number" or t == "boolean" or t == "string" then out[k] = v end
	end
	return out
end

-- { version, api, features = { [name] = { version, toggle, config, limits, stats } } }
function AC.describe()
	local features = {}
	for _, f in ipairs(AC.features) do
		local d = { version = f.Version, toggle = f.toggle, config = copy_settings(f.Config), limits = f.Limits }
		if type(f.stats) == "function" then
			local ok, s = pcall(f.stats)
			if ok then d.stats = s end
		end
		features[f.name] = d
	end
	return { version = AC.Version, api = AC.API, features = features }
end

-- Changes one setting. Only existing settings of the same type; numbers are
-- clamped to the feature's Limits. Returns the value set, or nil and an error.
function AC.set(name, key, value)
	local f = AC.by_name[name]
	if not f then return nil, "no feature '" .. tostring(name) .. "'" end
	local cfg = f.Config
	local cur = type(cfg) == "table" and cfg[key]
	local t = type(cur)
	if t ~= "number" and t ~= "boolean" and t ~= "string" then
		return nil, name .. " has no setting '" .. tostring(key) .. "'"
	end
	if t == "number" then value = tonumber(value) end
	if type(value) ~= t then return nil, name .. "." .. key .. " must be a " .. t end
	local lim = f.Limits and f.Limits[key]
	if t == "number" and type(lim) == "table" then
		if lim[1] and value < lim[1] then value = lim[1] end
		if lim[2] and value > lim[2] then value = lim[2] end
	end
	cfg[key] = value
	return value
end

-- Turns a feature's per-survivor toggle on or off, the way the panel's
-- checkbox does. Returns true, or nil and an error.
function AC.toggle(name, unit, on)
	local f = AC.by_name[name]
	if not f then return nil, "no feature '" .. tostring(name) .. "'" end
	if not f.toggle then return nil, name .. " has no per-survivor toggle" end
	if not U.valid(unit) then return nil, "not a valid unit" end
	on = on and true or false
	if type(unit.rfnSetRestriction) == "function" then
		U.call(unit, "rfnSetRestriction", f.toggle, on)
	end
	if U.field(unit, f.toggle) ~= on then unit[f.toggle] = on end
	return true
end

function AC.is_on(name, unit)
	local f = AC.by_name[name]
	return f and f.toggle and U.field(unit, f.toggle) == true or false
end

local function run(feature, what)
	local fn = feature[what]
	if type(fn) ~= "function" then return true end
	local ok, r = pcall(fn)
	if not ok then U.log(feature.name .. " " .. what .. " error: " .. tostring(r)) end
	return ok, r
end

-- One pass of the loop at real time `now`: installs (when due) and ticks
-- every active feature. With `quick` (the extra passes at higher game speeds)
-- only ticks the game_time features.
function AC.step(now, quick)
	if not quick and now - (AC.last_install or -1e9) >= AC.Config.install_every_ms then
		for _, f in ipairs(AC.features) do run(f, "install") end
		AC.last_install = now
	end
	for _, f in ipairs(AC.features) do
		if f.game_time or not quick then
			local ok, active = true, true
			if f.active then ok, active = run(f, "active") end
			if ok and active then run(f, "tick") end
		end
	end
end

-- Real ms until the next pass: tick_ms of game time (1000 = normal speed).
function AC.interval()
	local tick = AC.Config.tick_ms
	local fn = U.global("GetTimeFactor")
	local ok, factor = false, nil
	if type(fn) == "function" then ok, factor = pcall(fn) end
	if not ok or type(factor) ~= "number" or factor <= 1000 then return tick end
	local ms = tick * 1000 // factor
	local least = AC.Config.min_tick_ms
	if ms < least then ms = least end
	return ms < tick and ms or tick
end

function AC.Start()
	if AC.running then return end
	local create, sleep = U.global("CreateRealTimeThread"), U.global("Sleep")
	if type(create) ~= "function" or type(sleep) ~= "function" then return end
	AC.running = true
	create(function()
		local waited = AC.Config.tick_ms
		while AC.running do
			local quick = waited < AC.Config.tick_ms
			if not quick then waited = 0 end
			AC.step(U.real_time(), quick)
			local ms = AC.interval()
			waited = waited + ms
			sleep(ms)
		end
	end)
end

-- The thread first runs after loading, so features registered by the later
-- code files are in the list by then.
AC.Start()
