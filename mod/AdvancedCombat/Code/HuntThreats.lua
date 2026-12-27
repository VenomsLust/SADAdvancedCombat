-- Advanced Combat / Hunt Threats: a "Hunt Threats" toggle in every survivor's
-- Other restrictions.
--
-- A drafted survivor with it on doesn't stand idle while threats are near:
-- when they have no living target and stand idle (CmdDraftMode), they attack
-- the closest threat within their hunt radius (weapon range * range_factor,
-- at least min_radius_m), preferring ones that are coming at someone over
-- idle / grazing ones.
--   * only idle drafted survivors: between shots the game reports
--     WaitAttackTarget with no target, and re-ordering then interrupts the
--     fight (the SAD Bridge's hold learnt this: 47 orders in 20 s);
--   * at most one order per survivor every retry_ms (game time);
--   * they pursue a target that flees, but attack orders keep their target, so
--     they'd follow it blindly into the pack: once another threat that isn't
--     fleeing is within their weapon range, they switch to that one (checked
--     every tick, not every retry_ms). A target the player ordered is kept;
--   * a survivor Skirmish has running is left alone;
--   * on a tower they only hunt within their weapon range, so they stay up;
--   * undrafted survivors are left to the game's AI.
--
-- Runs in the Advanced Combat loop (Code/AdvancedCombat.lua, loaded first).

local AC = rawget(_G, "AdvancedCombat")
local U = AC.Util

local HT = AC.HuntThreats or {}

HT.Version = "1.2.0"
HT.toggle = "ac_hunt_threats"
HT.game_time = true -- a pursuit covers ground in game time: look around as often at any speed

HT.Config = HT.Config or {
	range_factor = 2.0,  -- hunt threats within this many times the survivor's weapon range
	min_radius_m = 20,   -- ... but at least this far (melee fighters)
	retry_ms = 2000,     -- at most one order per survivor this often (game ms)
}

HT.Limits = { range_factor = { 1, 5 }, min_radius_m = { 0, 200 }, retry_ms = { 250, 30000 } }

-- A survivor's hunt radius (mm): weapon range * range_factor, at least min_radius_m.
-- On a tower only their weapon range: a target further out would walk them down.
function HT.radius(s)
	local range = U.call(s, "GetAttackRange")
	if U.on_tower(s) then return type(range) == "number" and range // 1 or 0 end
	local r = type(range) == "number" and range * HT.Config.range_factor // 1 or 0
	local floor = HT.Config.min_radius_m * 1000
	return r > floor and r or floor
end

function HT.install()
	return U.install_restriction({
		id = HT.toggle,
		display_name = U.text(575768345983, "Hunt Threats"),
		rollover_text = U.text(367857719760, "When drafted and idle with no target, attack the closest threat nearby instead of standing there."),
		condition = function(self)
			local fn = self.IsSkillForbidden
			return not (type(fn) == "function" and fn(self, "Combat"))
		end,
	})
end

HT.state = HT.state or { last = U.weak(), orders = 0, switched = 0 }

-- The closest threat within radius of pos: active ones first, then any. With
-- `standing` only ones that aren't fleeing.
function HT.pick(pos, enemies, radius, standing)
	local best, best_d, best_active
	for _, e in ipairs(enemies) do
		local d = U.dist(pos, e.pos)
		if d and d <= radius and not (standing and U.is_fleeing(e.obj)) then
			local better = not best
				or (e.active and not best_active)
				or (e.active == best_active and d < best_d)
			if better then best, best_d, best_active = e.obj, d, e.active end
		end
	end
	return best
end

local function has_target(s)
	local t = U.target_of(s)
	return U.valid(t) and not U.call(t, "IsDead")
end

-- Is the survivor following a target the mod gave them that flees, out of range?
local function chasing_runaway(s, pos, range)
	if not U.on_our_order(s) then return false end
	local t = U.target_of(s)
	if not U.is_fleeing(t) then return false end
	local d = U.dist(pos, U.pos_of(t))
	return d ~= nil and d > range
end

-- One pass. Returns how many survivors were sent after a threat.
function HT.tick()
	local hunters = U.drafted_with(HT.toggle)
	if #hunters == 0 then return 0 end
	local enemies = U.enemies()
	if #enemies == 0 then return 0 end
	local skirmish = AC.Skirmish
	local now = U.game_time()
	local n = 0
	for _, s in ipairs(hunters) do
		local pos = U.pos_of(s)
		local range = U.call(s, "GetAttackRange")
		if type(range) ~= "number" then range = 0 end
		local runaway = pos and chasing_runaway(s, pos, range)
		if runaway then
			-- Skirmish isn't running them: they are in the attack command.
			local t = HT.pick(pos, enemies, range, true)
			if t and U.order_attack(s, t) then
				HT.state.last[s] = now
				HT.state.switched = HT.state.switched + 1
				n = n + 1
			end
		elseif U.field(s, "command") == "CmdDraftMode" and not has_target(s)
			and not (skirmish and skirmish.is_stepping and skirmish.is_stepping(s))
			and now - (HT.state.last[s] or -1e9) >= HT.Config.retry_ms then
			local t = pos and HT.pick(pos, enemies, HT.radius(s))
			if t then
				HT.state.last[s] = now
				if U.order_attack(s, t) then
					HT.state.orders = HT.state.orders + 1
					n = n + 1
				end
			end
		end
	end
	return n
end

function HT.active()
	return U.any_with(HT.toggle)
end

function HT.stats()
	return { orders = HT.state.orders, switched = HT.state.switched }
end

AC.register("HuntThreats", HT)
