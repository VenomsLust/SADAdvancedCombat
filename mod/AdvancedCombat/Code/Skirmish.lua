-- Advanced Combat / Skirmish: a "Skirmish" toggle in every survivor's Other restrictions.
--
-- A drafted survivor with it on keeps enemies near the edge of their weapon
-- range. Every 0.5 s (real time):
--   * an enemy that is after this survivor (its attack_target) and closer than
--     range * (1 - give) makes them step back, away from every active enemy in
--     range, to ~95% of the range; then they go back to their own target;
--   * the step ends early when that pursuer dies, turns on someone else or
--     falls back past ~95% of range (then: back to the target, or stop);
--   * enemies that are idle, eating, sleeping or fleeing are ignored;
--   * survivors under 90% movement (slowed, e.g. a lightning injury) hold their
--     ground: they can't outrun a skarabei anyway;
--   * 2 steps within 8 s "pin" a survivor for 8 s (stand and shoot), so an
--     equally fast pursuer can't keep them walking;
--   * melee survivors (range under 4 m) are left alone.
-- Undrafted survivors are left to the game's AI. A survivor whose target died
-- mid-step is not given a new one: the player chooses targets.
--
-- Engine facts (CommonLua/Libs/Camp/Unit.lua, UnitCombat.lua, Lua/Human.lua):
-- Human.UnitRestrictions lists the Other restrictions; the panel's checkbox
-- calls rfnSetRestriction(id, value), which sets unit[id]. The attack target is
-- the attack_target field (GetAttackTarget exists only in developer builds).
-- Orders are the UI's: TrySetCommandImportance(CmdDraftMode importance,
-- "CmdGotoPos", pos) to walk, TryAttackTargetReason("DirectOrder", t, 904).
--
-- Runs in the Advanced Combat loop (Code/AdvancedCombat.lua, loaded first),
-- which also provides the sandbox-safe helpers (AC.Util).

local AC = rawget(_G, "AdvancedCombat")
local U = AC.Util

local SM = AC.Skirmish or {}

SM.Version = "1.0.0"
SM.RESTRICTION_ID = "sad_skirmish" -- the id older SAD Bridge / Skirmish Mode saves used
SM.toggle = SM.RESTRICTION_ID

SM.Config = SM.Config or {
	give = 0.45,              -- step back when an enemy is closer than (1 - give) * range
	keep = 95,                -- step back to this % of range
	min_range_m = 4,          -- shorter weapons are melee: no kiting
	slow_movement = 90000,    -- Movement (x1000) below this: hold ground
	cooldown_ms = 1500,       -- between steps of one survivor
	pin_steps = 2,            -- this many steps within pin_window_ms ...
	pin_window_ms = 8000,     -- ... pin the survivor (stand and shoot) this long
	min_step = 2500,          -- shortest step (mm)
	-- Enemies come from the game's threat notifications (g_NotificationObjs).
	notifications = { "AnimalAttack", "AnimalAttack_Spawned", "AnimalsBerserk",
		"RobotAttack", "RobotAttack_Spawned", "AnimalPest_Spawned" },
}

-- Allowed ranges for AdvancedCombat.set (0.2 for give made fighters walk more than shoot).
SM.Limits = {
	give = { 0.05, 0.6 }, keep = { 50, 100 }, min_range_m = { 0, 100 }, slow_movement = { 0, 200000 },
	cooldown_ms = { 0, 60000 }, pin_steps = { 1, 20 }, pin_window_ms = { 0, 60000 }, min_step = { 0, 20000 },
}

-- Commands of enemies that aren't coming at anyone.
local PASSIVE = { Idle = true, CmdEat = true, CmdSleep = true, CmdRoam = true,
	CmdDespawn = true, Flee = true, CmdIdle = true }
local ATTACK_FLAGS = 904 -- COMBAT_FORCE_AGGRESSION | KEEP_TARGET | NO_DISENGAGE | ANY_TARGET

---------------------------------------------------------------- the toggle

function SM.install_restriction()
	return U.install_restriction({
		id = SM.RESTRICTION_ID,
		display_name = U.text(904173120, "Skirmish"),
		rollover_text = U.text(904173121, "When drafted with a ranged weapon, keep enemies near the edge of weapon range: step back when an enemy that is after you comes too close, then keep shooting."),
		condition = function(self)
			local fn = self.IsSkillForbidden
			return not (type(fn) == "function" and fn(self, "Combat"))
		end,
	})
end

---------------------------------------------------------------- kiting

-- Living enemies from the game's threat notifications: { obj, pos, command }.
function SM.enemies()
	local objs = U.global("g_NotificationObjs")
	if type(objs) ~= "table" then return {} end
	local out, seen = {}, {}
	for _, id in ipairs(SM.Config.notifications) do
		local list = objs[id]
		for _, o in ipairs(type(list) == "table" and list or {}) do
			if not seen[o] and U.valid(o) and not U.call(o, "IsDead") then
				seen[o] = true
				local p = U.pos_of(o)
				if p then out[#out + 1] = { obj = o, pos = p, command = U.field(o, "command") } end
			end
		end
	end
	return out
end

function SM.is_slow(s)
	local m = U.field(s, "Movement")
	return type(m) == "number" and m < SM.Config.slow_movement
end

-- The point to step back to: away from the enemies within `range` (closer ones
-- count more), far enough that the nearest ends up at `keep`.
function SM.kite_point(pos, enemies, range, keep)
	local vx, vy, nearest = 0, 0, nil
	for _, e in ipairs(enemies) do
		local d = U.dist(pos, e.pos)
		if d and d < range then
			if not nearest or d < nearest then nearest = d end
			local w = range - d
			local len = d > 0 and d or 1
			vx = vx + (pos.x - e.pos.x) * w // len
			vy = vy + (pos.y - e.pos.y) * w // len
		end
	end
	if not nearest then return nil end
	local len = U.isqrt(vx * vx + vy * vy)
	if len == 0 then vx, vy, len = 0, 1000, 1000 end
	local step = keep - nearest
	if step < SM.Config.min_step then step = SM.Config.min_step end
	return { x = pos.x + vx * step // len, y = pos.y + vy * step // len }
end

-- Per-survivor state, keyed by the unit (weak keys: dead units drop out).
local weak = U.weak
SM.state = SM.state or { last = weak(), resume = weak(), from = weak(), recent = weak(), pinned = weak(),
	steps = 0, pins = 0 }

local function attack(s, t)
	return U.call(s, "TryAttackTargetReason", "DirectOrder", t, ATTACK_FLAGS)
end

-- Drafted survivors with the toggle on.
function SM.fighters()
	local out = {}
	for _, s in ipairs(U.survivors()) do
		if U.valid(s) and U.field(s, SM.RESTRICTION_ID) == true and U.call(s, "IsManuallyControlled")
			and not U.call(s, "IsUnconscious") and not U.call(s, "IsDead") then
			out[#out + 1] = s
		end
	end
	return out
end

-- One pass. Returns how many survivors stepped back.
function SM.tick()
	local fighters = SM.fighters()
	local st = SM.state
	if #fighters == 0 then return 0 end
	local cfg = SM.Config
	local imp = U.draft_importance()
	local enemies = SM.enemies()
	if #enemies == 0 then
		-- Fight over: anyone still stepping back stops where they are.
		for _, s in ipairs(fighters) do
			if st.resume[s] and U.field(s, "command") == "CmdGotoPos" then
				U.call(s, "TrySetCommandImportance", imp, "CmdDraftMode")
			end
		end
		st.resume, st.from = weak(), weak()
		return 0
	end
	local active = {}
	for _, e in ipairs(enemies) do
		if not PASSIVE[e.command or ""] then active[#active + 1] = e end
	end
	local now = U.real_time()
	local give = cfg.give
	local n = 0
	for _, s in ipairs(fighters) do
		local range = U.call(s, "GetAttackRange")
		local cmd = U.field(s, "command")
		local pos = U.pos_of(s)
		local resume = st.resume[s]
		local stop_early = false
		if resume and cmd == "CmdGotoPos" then
			local p = st.from[s]
			if not U.valid(p) or U.call(p, "IsDead") or U.target_of(p) ~= s then
				stop_early = true
			elseif type(range) == "number" then
				local d = U.dist(pos, U.pos_of(p))
				if d and d >= range * cfg.keep // 100 then stop_early = true end
			end
		end
		if resume and (cmd == "CmdDraftMode" or stop_early) then
			st.resume[s], st.from[s] = nil, nil
			local t = resume ~= true and resume or nil
			if t and U.valid(t) and not U.call(t, "IsDead") then
				attack(s, t)
			elseif stop_early then
				U.call(s, "TrySetCommandImportance", imp, "CmdDraftMode")
			end
		elseif type(range) == "number" and range >= cfg.min_range_m * 1000 and cmd ~= "CmdGotoPos"
			and pos and #active > 0 and not SM.is_slow(s)
			and now - (st.last[s] or -1e9) >= cfg.cooldown_ms
			and now >= (st.pinned[s] or -1e9) then
			local close = range * (100 - (give * 100) // 1) // 100
			local nearest, pursuer
			for _, e in ipairs(active) do
				local d = U.dist(pos, e.pos)
				if d and d < close and (not nearest or d < nearest) and U.target_of(e.obj) == s then
					nearest, pursuer = d, e.obj
				end
			end
			if pursuer then
				local to = SM.kite_point(pos, active, range, range * cfg.keep // 100)
				if to then
					local target = U.target_of(s)
					if U.call(s, "TrySetCommandImportance", imp, "CmdGotoPos", U.walkable(to.x, to.y)) then
						st.last[s] = now
						st.resume[s] = U.valid(target) and target or true
						st.from[s] = pursuer
						st.steps = st.steps + 1
						n = n + 1
						local recent = {}
						for _, t0 in ipairs(st.recent[s] or {}) do
							if now - t0 < cfg.pin_window_ms then recent[#recent + 1] = t0 end
						end
						recent[#recent + 1] = now
						st.recent[s] = recent
						if #recent >= cfg.pin_steps then
							st.pinned[s] = now + cfg.pin_window_ms
							st.recent[s] = {}
							st.pins = st.pins + 1
						end
					end
				end
			end
		end
	end
	return n
end

---------------------------------------------------------------- registration

-- True while the survivor is stepping back (others shouldn't re-order them).
function SM.is_stepping(unit)
	return SM.state.resume[unit] ~= nil
end

function SM.stats()
	return { steps_back = SM.state.steps, pinned = SM.state.pins }
end

-- Tick only while some survivor has the toggle on.
function SM.active()
	for _, s in ipairs(U.survivors()) do
		if U.field(s, SM.RESTRICTION_ID) == true then return true end
	end
	return false
end

SM.install = SM.install_restriction
AC.register("Skirmish", SM)
