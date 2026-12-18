-- Advanced Combat / Escort: an undrafted battle drone follows a survivor and
-- protects them. Select the drone, right-click a survivor: "Escort <name>", or
-- "Stop escorting <name>".
--
-- The entries are two DirectOrder presets, added to the game's right-click menu
-- through Msg "GenerateDirectOrders" (Lua/UI/DirectOrders.lua). That menu only opens
-- for undrafted units: a drafted drone's right-click stays move / attack, and
-- drafting a drone ends its escort.
--
-- Following is the game's own CmdFollowLeader (CommonLua/Libs/Camp/Unit.lua), with the
-- drone's `leader` set directly instead of with SetLeader. SetLeader also puts the
-- drone in the survivor's `followers`, and the game then
--   * drops it when the survivor is drafted (Unit:SetManualControl), and
--   * calls TryForceSleep on it when they fall asleep, which drones don't have.
--
-- The assignment is a field on the drone (ac_escort = the survivor), so it is saved
-- with the game. Every tick, an escorting drone:
--   * ends the escort when it's drafted or garrisoned, or the survivor is dead / gone;
--   * waits while it's being repaired, its station is off, or the survivor is on an
--     expedition;
--   * never fights more than leash_m from the survivor: breaks off and returns (a drone
--     that hasn't been that close yet may defend itself on the way);
--   * attacks the hostile closest to the survivor, within guard_m of them, with the game's
--     own RespondToAttack. One that is attacking the survivor comes first;
--   * leaves creatures alone that are pacified, tamed or marked for taming (U.spared), and
--     breaks off when its target becomes one;
--   * switches target mid-fight by the same rule, but only to one at least switch_m closer
--     to the survivor, so it doesn't keep switching in a swarm;
--   * while the survivor is indoors, waits outside: hovers where it is if that's near,
--     else goes to the closest spot outside. Following them in made it land, walk in,
--     give up and start over;
--   * otherwise follows. A docked drone first leaves with CmdGotoPos: CmdFollowLeader
--     doesn't take a unit out of its station.
-- An idle drone flies home, and at 5x speed over a second of game time passes between
-- ticks: enough to dock again and loop. So hovering is queued behind every CmdGotoPos
-- and attack, and an escorting drone is never idle in between. Idle, the game's work
-- scheduler also hands it a "Combat" job at once, with a target of its own. Hovering is the game's
-- CmdDraftMode, at importance 0 so anything can replace it (the drone isn't drafted).
-- An attacker that hits the survivor is handled at once (Msg "HumanAttacked").
--
-- The drone's info panel shows "Escorting <name>" as its Activity (GetIPActivityCurrent)
-- where the game would say "Idle".

local AC = rawget(_G, "AdvancedCombat")
local U = AC.Util

local ES = AC.Escort or {}

ES.Version = "1.3.2"
ES.FIELD = "ac_escort"
ES.ORDER = "AdvancedCombat_Escort"
ES.STOP_ORDER = "AdvancedCombat_StopEscort"

ES.Config = ES.Config or {
	follow_m = 6,      -- follow within this distance
	wait_m = 15,       -- survivor indoors: near enough to wait where it is
	spot_m = 40,       -- ... else look for a spot outside up to this far from them
	guard_m = 60,      -- attack hostiles this close to the survivor
	switch_m = 5,      -- mid-fight, switch only to one this much closer to them
	leash_m = 80,      -- never fight further than this from the survivor
	retry_ms = 1000,   -- at most one attack order per drone this often (game ms)
	recall_ms = 3000,  -- no new attack order this long after breaking off (game ms)
}

ES.Limits = { follow_m = { 2, 40 }, wait_m = { 5, 100 }, spot_m = { 5, 100 },
	guard_m = { 0, 100 }, switch_m = { 0, 50 },
	leash_m = { 10, 200 }, retry_ms = { 250, 30000 }, recall_ms = { 0, 30000 } }

ES.state = ES.state or {}
ES.state.attacks = ES.state.attacks or 0
ES.state.next = ES.state.next or U.weak()       -- drone -> game time of the next attack order
ES.state.arrived = ES.state.arrived or U.weak() -- drone -> the survivor it has been within leash_m of
ES.state.target = ES.state.target or U.weak()   -- drone -> the enemy it was last sent after
ES.state.wait = ES.state.wait or U.weak()       -- drone -> where the survivor was when it was sent to wait

---------------------------------------------------------------- who

local function is_kind(obj, class)
	local fn = U.global("IsKindOf")
	if type(fn) ~= "function" or not obj then return false end
	local ok, r = pcall(fn, obj, class)
	return ok and r and true or false
end

-- The player's living, finished battle drone.
function ES.is_drone(d)
	return U.valid(d) and is_kind(d, "CombatQuadcopterBase")
		and not U.field(d, "Invader") and not U.field(d, "under_construction")
		and U.field(d, "player") == U.global("UIPlayer")
		and not U.call(d, "IsDead")
end

local function is_survivor(s)
	for _, x in ipairs(U.survivors()) do
		if x == s then return true end
	end
	return false
end

function ES.drones()
	local p = U.global("UIPlayer")
	local list = type(p) == "table" and p.labels and p.labels.Robots
	return type(list) == "table" and list or {}
end

-- The survivor drone d escorts, or nil.
function ES.escorted(d)
	return U.field(d, ES.FIELD) or nil
end

-- What to follow: the survivor, or the mech they pilot.
local function body(s)
	local mech = U.in_mech(s) and U.field(s, "operated_mech")
	return mech and U.valid(mech) and mech or s
end

-- On the map (not on an expedition).
local function on_map(s)
	if U.call(s, "IsOnExpedition") then return false end
	local fn = U.global("IsValidPos")
	if type(fn) == "function" then
		local ok, r = pcall(fn, body(s))
		if ok and not r then return false end
	end
	return true
end

-- Is obj (or an engine point) outside? True when the game can't tell.
local function outside(obj)
	local fn = U.global("IsPosOutside")
	if type(fn) ~= "function" then return true end
	local ok, r = pcall(fn, obj)
	return not ok or (r and true or false)
end

---------------------------------------------------------------- orders

local HOVER = "CmdDraftMode"

-- Hover after the current command instead of going idle (and home).
local function then_hover(d)
	U.call(d, "QueueCommandImportance", 0, HOVER)
end

local function hover(d)
	if U.field(d, "command") == HOVER then
		if U.field(d, "current_activity") then U.call(d, "SetActivity", false) end
		return
	end
	if not U.call(d, "CanSetCommand", HOVER, 0) then return end
	if U.field(d, "current_activity") then U.call(d, "SetActivity", false) end
	U.call(d, "TrySetCommandImportance", 0, HOVER)
end

-- Ends d's fight. An attack runs at the draft importance; a plain CmdInterrupt wouldn't.
local function break_off(d)
	if U.field(d, "current_activity") then U.call(d, "SetActivity", false) end
	if U.call(d, "TrySetCommandImportance", U.draft_importance(), "CmdInterrupt") then then_hover(d) end
end

local function go(d, p)
	if not p or not U.call(d, "TrySetCommand", "CmdGotoPos", p) then return false end
	then_hover(d)
	return true
end

-- Still on its way out of the station: CmdGotoPos that hasn't started moving.
local function leaving(d)
	return U.field(d, "command") == "CmdGotoPos" and not U.field(d, "goto_target")
end

---------------------------------------------------------------- start / stop

local function modified(obj)
	local fn = U.global("ObjModified")
	if type(fn) == "function" then pcall(fn, obj) end
end

-- Stops following (not a fight); the game then sends the drone home.
local function stop_following(d)
	if U.field(d, "leader") then d.leader = nil end
	ES.state.wait[d] = nil
	if U.call(d, "IsManuallyControlled") then return end
	local cmd = U.field(d, "command")
	if cmd == "CmdFollowLeader" or cmd == "CmdGotoPos" or cmd == HOVER then
		U.call(d, "TrySetCommand", "CmdInterrupt")
	else
		U.call(d, "ClearCommandQueue") -- our queued hover: it would never go home
	end
end

-- Undrafted drone d escorts survivor s from now on. Returns true if it does.
function ES.start(d, s)
	if not ES.is_drone(d) or U.call(d, "IsManuallyControlled") then return false end
	if not U.valid(s) or not is_survivor(s) or U.call(s, "IsDead") then return false end
	if U.field(d, "garrisoned") then U.call(d, "rfnToggleGarrisoned", false) end
	d[ES.FIELD] = s
	ES.state.arrived[d] = nil
	ES.state.next[d] = nil
	ES.state.wait[d] = nil
	modified(d)
	return true
end

function ES.stop(d)
	if not ES.escorted(d) then return false end
	d[ES.FIELD] = nil
	ES.state.arrived[d] = nil
	ES.state.next[d] = nil
	stop_following(d)
	modified(d)
	return true
end

---------------------------------------------------------------- fighting

local function can_fight(d, enemy)
	return U.field(d, "can_attack")
		and not U.call(d, "IsAttackTargetIgnored", enemy)
		and U.call(enemy, "CanBeAttacked", d)
		and not U.spared(enemy)
		and U.call(d, "IsAggressive", "responding_to_attack")
end

-- Away for repair, or its station is off: not available.
local function out_of_service(d)
	if U.field(d, "awaiting_repair") or U.field(d, "command") == "CmdAwaitRepair" then return true end
	local station = U.field(d, "robot_station")
	return station and U.valid(station) and not U.field(station, "working") or false
end

-- Sends d after enemy with the game's response. Returns true if sent. With `switch`, also
-- when it's fighting: ShouldRespondToAttack refuses that while its target fights back.
function ES.attack(d, enemy, switch)
	if not can_fight(d, enemy) then return false end
	if not switch and not U.call(d, "ShouldRespondToAttack", enemy) then return false end
	U.call(d, "RespondToAttack", enemy, 0, true)
	if U.field(d, "command") == "WaitAttackTarget" then then_hover(d) end
	ES.state.target[d] = enemy
	ES.state.attacks = ES.state.attacks + 1
	ES.state.next[d] = U.game_time() + ES.Config.retry_ms
	return true
end

-- Is enemy attacking survivor s (or their mech)?
local function coming_at(enemy, s)
	local t = U.field(enemy, "attack_target")
	return t and (t == s or t == body(s)) or false
end

-- The enemy d should take on for survivor s at spos, or nil: the closest to s within
-- guard_m of those attacking them, else of the active ones. Also returns its distance
-- to s and whether it's attacking them.
function ES.pick(d, s, spos, enemies)
	local guard = ES.Config.guard_m * 1000
	local best, best_d, best_coming
	for _, e in ipairs(enemies) do
		local dist = U.dist(spos, e.pos)
		local coming = coming_at(e.obj, s)
		if dist and dist <= guard and (coming or e.active) then
			local better = not best or (coming and not best_coming)
				or (coming == best_coming and dist < best_d)
			if better and can_fight(d, e.obj) then best, best_d, best_coming = e.obj, dist, coming end
		end
	end
	return best, best_d, best_coming
end

-- What d is fighting. The game briefly targets whatever blocks its shot
-- (attack_obstruction): then it's still the enemy it was sent after.
local function current_target(d)
	local sent = ES.state.target[d]
	if U.field(d, "attack_obstruction") and U.valid(sent) then return sent end
	return U.field(d, "attack_target") or U.field(d, "attack_target_scheduled") or nil
end

-- Mid-fight: the enemy d should switch to, or nil to stay on its target.
local function better_target(d, s, spos, enemies)
	local cur = current_target(d)
	if not U.valid(cur) then return nil end
	local e, dist, coming = ES.pick(d, s, spos, enemies)
	if not e or e == cur then return nil end
	if U.spared(cur) then return e end
	local cur_coming = coming_at(cur, s)
	if coming ~= cur_coming then return coming and e or nil end
	local cur_dist = U.dist(spos, U.pos_of(cur))
	return cur_dist and dist + ES.Config.switch_m * 1000 <= cur_dist and e or nil
end

-- Called (from Msg "HumanAttacked") when a survivor is attacked.
-- Returns how many drones were sent after the attacker.
function ES.on_attacked(victim, attacker)
	if not U.valid(victim) or not U.valid(attacker) then return 0 end
	local spos = U.pos_of(body(victim))
	local d_enemy = U.dist(spos, U.pos_of(attacker))
	if not d_enemy or d_enemy > ES.Config.guard_m * 1000 then return 0 end
	local n = 0
	for _, d in ipairs(ES.drones()) do
		if ES.escorted(d) == victim and ES.is_drone(d) and not U.call(d, "IsManuallyControlled")
			and not U.field(d, "garrisoned") and not out_of_service(d)
			and U.game_time() >= (ES.state.next[d] or 0) then
			local dist = U.dist(spos, U.pos_of(d))
			local fighting = U.fighting(d)
			local cur = fighting and current_target(d)
			-- Already on one that's attacking them: stay on it.
			local stay = fighting and (not U.valid(cur) or cur == attacker or coming_at(cur, victim))
			if dist and dist <= ES.Config.leash_m * 1000 and not stay
				and ES.attack(d, attacker, fighting) then
				n = n + 1
			end
		end
	end
	return n
end

---------------------------------------------------------------- tick

-- The closest walkable spot outside around spos, on the drone's side, or nil.
function ES.find_spot(spos, dpos)
	local sin, cos = U.global("sin"), U.global("cos")
	if type(sin) ~= "function" or type(cos) ~= "function" then return nil end
	for r = 4000, ES.Config.spot_m * 1000, 3000 do
		local best, best_d
		for i = 0, 11 do
			local a = i * 30 * 60 -- engine angles: minutes, sin / cos scaled by 4096
			local p = U.walkable(spos.x + r * cos(a) // 4096, spos.y + r * sin(a) // 4096)
			local xy = U.xy(p)
			if xy and outside(p) then
				local dist = U.dist(xy, dpos)
				if not best or dist < best_d then best, best_d = p, dist end
			end
		end
		if best then return best end
	end
end

-- The survivor is indoors: wait outside, near them.
local function wait_outside(d, spos, dpos)
	if leaving(d) then return end
	local w = ES.state.wait[d]
	local near = ES.Config.wait_m * 1000
	local same = w and U.dist(w, spos) <= near
	local docked = U.field(d, "holder")
	if same then
		if not docked and U.field(d, "command") ~= "CmdGotoPos" then hover(d) end
		return
	end
	if not docked and U.dist(dpos, spos) <= near and outside(d) then
		hover(d)
	else
		local p = ES.find_spot(spos, dpos)
		if p then
			if not go(d, p) then return end -- busy with something more important
		elseif not docked then
			hover(d)
		end
	end
	ES.state.wait[d] = { x = spos.x, y = spos.y }
end

-- Keeps d with s, unless something more important is going on.
local function follow(d, s, spos, dpos)
	local target = body(s)
	if d.leader ~= target then d.leader = target end
	if not outside(target) then return wait_outside(d, spos, dpos) end
	ES.state.wait[d] = nil
	if U.field(d, "command") == "CmdFollowLeader" or leaving(d) then return end
	if U.field(d, "holder") then
		go(d, U.call(target, "GetPos"))
	elseif U.call(d, "CanSetCommand", "CmdFollowLeader") then
		if U.field(d, "current_activity") then U.call(d, "SetActivity", false) end
		U.call(d, "TrySetCommand", "CmdFollowLeader")
	end
end

local function step(d, s, enemies)
	if U.call(d, "IsManuallyControlled") or U.field(d, "garrisoned")
		or not U.valid(s) or U.call(s, "IsDead") then
		ES.stop(d)
		return
	end
	if out_of_service(d) then return end
	if not on_map(s) then
		stop_following(d)
		ES.state.arrived[d] = nil
		return
	end
	local spos, dpos = U.pos_of(body(s)), U.pos_of(d)
	local dist = U.dist(spos, dpos)
	if not dist then return end
	local near = dist <= ES.Config.leash_m * 1000
	if near then ES.state.arrived[d] = s end
	local now = U.game_time()
	if U.fighting(d) then
		ES.state.wait[d] = nil
		if not near and ES.state.arrived[d] == s then
			ES.state.next[d] = now + ES.Config.recall_ms
			return break_off(d)
		elseif near and now >= (ES.state.next[d] or 0) then
			local e = better_target(d, s, spos, enemies)
			if e and ES.attack(d, e, true) then return end
		end
		-- The game would fight on until its target is dead.
		local cur = current_target(d)
		if U.valid(cur) and U.spared(cur) then return break_off(d) end
		-- A fight the game started (its Combat job, hitting back) has no hover queued.
		if not U.call(d, "HasCommandsInQueue") then then_hover(d) end
		return
	end
	-- Beyond the leash, come closer first: the fight would be broken off at once.
	if near and now >= (ES.state.next[d] or 0) then
		local e = ES.pick(d, s, spos, enemies)
		if e and ES.attack(d, e) then return end
	end
	follow(d, s, spos, dpos)
end

function ES.tick()
	local enemies = U.enemies()
	for _, d in ipairs(ES.drones()) do
		local s = ES.escorted(d)
		if s and ES.is_drone(d) then step(d, s, enemies) end
	end
end

function ES.active()
	for _, d in ipairs(ES.drones()) do
		if ES.escorted(d) then return true end
	end
	return false
end

function ES.stats()
	local n = 0
	for _, d in ipairs(ES.drones()) do
		if ES.escorted(d) then n = n + 1 end
	end
	return { escorting = n, attacks = ES.state.attacks }
end

---------------------------------------------------------------- right-click menu

local function named(id, text, s)
	local name = U.call(s, "GetDisplayNameNoStatus") or ""
	local T = U.global("T")
	if type(T) == "function" then
		local ok, v = pcall(T, { id, text, name = name })
		if ok and v then return v end
	end
	return (text:gsub("<name>", function() return tostring(name) end))
end

local function no_error() end
local function no() return false end

local function order_defs()
	return {
		[ES.ORDER] = {
			id = ES.ORDER, group = "Default", SortKey = 10,
			RequireUnit = true, EnableCanceling = false,
			ShouldCheckForApproachPoints = no,
			GetErrorStatus = no_error,
			GetButtonText = function(self, unit, target)
				return named(318224907761, "Escort <name>", target)
			end,
			Activate = function(self, unit, target) ES.start(unit, target) end,
		},
		[ES.STOP_ORDER] = {
			id = ES.STOP_ORDER, group = "Default", SortKey = 10,
			RequireUnit = true, EnableCanceling = false,
			ShouldCheckForApproachPoints = no,
			GetErrorStatus = no_error,
			GetButtonText = function(self, unit, target)
				return named(590417736128, "Stop escorting <name>", target)
			end,
			Activate = function(self, unit, target)
				if ES.escorted(unit) == target then ES.stop(unit) end
			end,
		},
	}
end

-- Registers the two orders (again after a data reload). An order left by an earlier
-- load of the mod gets this load's functions. Returns true once in place.
local placed = {}
function ES.install_orders()
	local orders, place = U.global("DirectOrders"), U.global("PlaceObj")
	if type(orders) ~= "table" or type(place) ~= "function" then return false end
	local ok = true
	for id, def in pairs(order_defs()) do
		if orders[id] == nil then
			pcall(place, "DirectOrder", def)
		elseif placed[id] ~= orders[id] then
			for k, v in pairs(def) do orders[id][k] = v end
		end
		placed[id] = orders[id]
		ok = ok and orders[id] ~= nil
	end
	return ok
end

-- Msg "GenerateDirectOrders": adds the entries for the survivors under the cursor.
function ES.add_orders(button_defs, unit, objs)
	if not ES.is_drone(unit) or U.call(unit, "IsManuallyControlled") then return end
	local orders, create = U.global("DirectOrders"), U.global("CreateDirectOrderButtons")
	if type(orders) ~= "table" or type(create) ~= "function" then return end
	for _, s in ipairs(objs or {}) do
		if is_survivor(s) and U.valid(s) and not U.call(s, "IsDead") then
			local order = orders[ES.escorted(unit) == s and ES.STOP_ORDER or ES.ORDER]
			if order then create(button_defs, order, s) end
		end
	end
end

---------------------------------------------------------------- install

-- One handler per Msg, kept across mod reloads (see HelpFightBack.hook).
function ES.hook()
	local classes = U.global("g_Classes")
	local human = type(classes) == "table" and classes.Human
	local onmsg = U.global("OnMsg")
	if type(human) ~= "table" or type(onmsg) ~= "table" then return false end
	local m = rawget(human, "AdvancedCombat_Escort")
	if type(m) ~= "table" then
		m = {}
		human.AdvancedCombat_Escort = m
		onmsg.HumanAttacked = function(victim, attacker)
			local ok, err = pcall(m.on_attacked, victim, attacker)
			if not ok then m.log("Escort error: " .. tostring(err)) end
		end
		onmsg.GenerateDirectOrders = function(button_defs, unit, pos, objs)
			local ok, err = pcall(m.add_orders, button_defs, unit, objs)
			if not ok then m.log("Escort error: " .. tostring(err)) end
		end
	end
	m.on_attacked, m.add_orders, m.log = ES.on_attacked, ES.add_orders, U.log
	return true
end

-- The follow distance of an escorting drone (mm): min, max; nil for any other unit.
-- No minimum: with one it backs away whenever the survivor walks toward it.
function ES.follow_dist(d)
	if not ES.escorted(d) then return nil end
	return 0, ES.Config.follow_m * 1000 // 1
end

-- The info panel's Activity for an escorting drone; nil to leave it to the game: not
-- escorting, drafted, doing one of the game's activities, or out of service.
function ES.status(d)
	local s = ES.escorted(d)
	if not s or not U.valid(s) or U.field(d, "current_activity")
		or U.call(d, "IsManuallyControlled") or out_of_service(d) then return nil end
	return named(706143825519, "Escorting <name>", s)
end

-- The game follows at about one body length, and calls an escorting drone "Idle". Wraps
-- the drone class's GetMinMaxLeaderDist and GetIPActivityCurrent once each (marked on
-- the class, as in RangedOnly.patch).
function ES.patch()
	local classes = U.global("g_Classes")
	local drone = type(classes) == "table" and classes.CombatQuadcopter
	if type(drone) ~= "table" then return false end -- no Robots DLC
	local m = rawget(drone, "AdvancedCombat_Escort")
	if type(m) ~= "table" then
		local original = drone.GetMinMaxLeaderDist
		if type(original) ~= "function" then return false end
		m = { original = original }
		drone.AdvancedCombat_Escort = m
		drone.GetMinMaxLeaderDist = function(self, ...)
			local lo, hi = m.follow_dist(self)
			if lo then return lo, hi end
			return m.original(self, ...)
		end
	end
	m.follow_dist = ES.follow_dist
	m.status = ES.status
	if not m.original_status and type(drone.GetIPActivityCurrent) == "function" then
		m.original_status = drone.GetIPActivityCurrent
		drone.GetIPActivityCurrent = function(self, ...)
			local ok, text = pcall(m.status, self)
			if ok and text then return text end
			return m.original_status(self, ...)
		end
	end
	return true
end

function ES.install()
	local orders, hooked, patched = ES.install_orders(), ES.hook(), ES.patch()
	return orders and hooked and patched
end

AC.register("Escort", ES)
