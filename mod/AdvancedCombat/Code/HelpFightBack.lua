-- Advanced Combat / Help fight back attackers: extends the game's own "Fight back
-- attackers" restriction. No toggle of its own.
--
-- The game's Fight back attackers (allow_counter_strike) makes an undrafted survivor
-- counter-attack when hit. When a survivor is hit, the game also sends a distress call:
-- every survivor within 15 m (first hit) / 20 m runs RespondToAttack(attacker, _, true)
-- and, with Fight back attackers on, attacks too
-- (CommonLua/Libs/Camp/UnitComponents/UnitCombat.lua, EmitDistressCall). After the
-- target dies they go back to work: the game only searches for a next target for
-- drafted survivors (Human:IsAttackSearchActive).
--
-- An undrafted survivor with Fight back attackers on also responds, with the game's own
-- RespondToAttack (the way a distress call does), within their help range (the Hunt
-- Threats radius with Hunt Threats on, else their weapon range; at least min_radius_m):
--   * an enemy is coming at a survivor in range: its attack_target is set as soon as
--     it starts its attack, before it closes in (the helper themself counts too);
--   * a survivor in range is hit (Msg "HumanAttacked", sent on every attack on a
--     survivor from Human:TryRespondToAttack): handled at once, between ticks;
--   * keep fighting: once the helper has been in a fight, they take on the closest
--     active threat in range whenever they're out of targets, until none is left in
--     range; then the game sends them back to work.
-- Skipped: survivors the game doesn't count as aggressive (RespondToAttack would make
-- them flee instead), drafted survivors, mech pilots, fleeing survivors, and anyone
-- already fighting. At most one order per helper every retry_ms (game time).
--
-- install() adds the handler and rewrites Fight back attackers' rollover text. Loaded
-- after HuntThreats.lua (reads its radius).

local AC = rawget(_G, "AdvancedCombat")
local U = AC.Util

local HF = AC.HelpFightBack or {}

HF.Version = "1.1.0"
HF.FIGHT_BACK = "allow_counter_strike" -- the game's Fight back attackers

HF.Config = HF.Config or {
	min_radius_m = 20,  -- help range is never shorter than this (the game's own distress range)
	retry_ms = 1000,    -- at most one order per helper this often (game ms)
}

HF.Limits = { min_radius_m = { 0, 200 }, retry_ms = { 250, 30000 } }

HF.state = HF.state or {}
HF.state.responses = HF.state.responses or 0
HF.state.last = HF.state.last or U.weak()       -- helper -> game time of the last order
HF.state.engaged = HF.state.engaged or U.weak() -- helpers who have been in this fight

-- A helper's range (mm): the Hunt Threats radius with Hunt Threats on, else their
-- weapon range; at least min_radius_m.
function HF.radius(s)
	local ht = AC.HuntThreats
	local r
	if ht and ht.radius and U.field(s, ht.toggle) == true then
		r = ht.radius(s)
	else
		r = U.call(s, "GetAttackRange")
	end
	r = type(r) == "number" and r // 1 or 0
	local floor = HF.Config.min_radius_m * 1000
	return r > floor and r or floor
end

-- Would the game's RespondToAttack make s attack the attacker (not flee)? The checks
-- UnitCombat:RespondToAttack makes before TryAttackTarget, plus Fight back attackers.
local function would_fight(s, attacker)
	return U.field(s, HF.FIGHT_BACK) == true
		and U.field(s, "can_attack")
		and not U.call(s, "IsAttackTargetIgnored", attacker)
		and U.call(attacker, "CanBeAttacked", s)
		and U.call(s, "IsAggressive", "responding_to_attack")
end

-- A survivor with Fight back attackers on who could be sent to help right now.
local function helper(s)
	return U.valid(s) and U.field(s, HF.FIGHT_BACK) == true
		and not U.call(s, "IsManuallyControlled") and not U.in_mech(s)
		and not U.field(s, "fleeing") and not U.call(s, "IsDead")
end

-- Already fighting: in the attack command, or with a target (scheduled or live).
local function fighting(s)
	if U.field(s, "command") == "WaitAttackTarget" or U.field(s, "attack_target_scheduled") then
		return true
	end
	local t = U.field(s, "attack_target")
	return U.valid(t) and not U.call(t, "IsDead")
end

-- Sends s after enemy with the game's response, if the game agrees. Returns true if sent.
function HF.respond(s, enemy)
	if not would_fight(s, enemy) or not U.call(s, "ShouldRespondToAttack", enemy) then
		return false
	end
	U.call(s, "RespondToAttack", enemy, 0, true)
	HF.state.responses = HF.state.responses + 1
	HF.state.last[s] = U.game_time()
	HF.state.engaged[s] = true
	return true
end

-- Called (from Msg "HumanAttacked") when `victim` is attacked by `attacker`.
-- Returns how many survivors were sent to help.
function HF.on_attacked(victim, attacker)
	if not U.valid(victim) or not U.valid(attacker) then return 0 end
	local vpos = U.pos_of(victim)
	if not vpos then return 0 end
	local n = 0
	for _, s in ipairs(U.survivors()) do
		if s ~= victim and s ~= attacker and helper(s) and not fighting(s) then
			local d = U.dist(U.pos_of(s), vpos)
			if d and d <= HF.radius(s) and HF.respond(s, attacker) then n = n + 1 end
		end
	end
	return n
end

-- The enemy for helper s at pos within radius, or nil: the closest one coming at a
-- survivor in range; else, if s has been in this fight, the closest active one in range.
function HF.pick(s, pos, radius, enemies, targets)
	local best, best_d, keep, keep_d
	for _, e in ipairs(enemies) do
		local d = U.dist(pos, e.pos)
		local victim = targets[e.obj]
		if victim then
			local vd = victim == s and 0 or U.dist(pos, U.pos_of(victim))
			if vd and vd <= radius and d and (not best or d < best_d) then best, best_d = e.obj, d end
		end
		if e.active and d and d <= radius and (not keep or d < keep_d) then keep, keep_d = e.obj, d end
	end
	if best then return best end
	if HF.state.engaged[s] then return keep end
end

-- One pass. Returns how many survivors were sent after an enemy.
function HF.tick()
	local enemies = U.enemies()
	local engaged = HF.state.engaged
	if #enemies == 0 then
		for s in pairs(engaged) do engaged[s] = nil end
		return 0
	end
	local list = U.survivors()
	local is_survivor = {}
	for _, s in ipairs(list) do is_survivor[s] = true end
	-- Who each enemy is coming at (survivors only).
	local targets = {}
	for _, e in ipairs(enemies) do
		local t = U.field(e.obj, "attack_target")
		if t and is_survivor[t] then targets[e.obj] = t end
	end
	local now, n = U.game_time(), 0
	for _, s in ipairs(list) do
		if helper(s) then
			local pos = U.pos_of(s)
			if fighting(s) then
				engaged[s] = true
			elseif pos and now - (HF.state.last[s] or -1e9) >= HF.Config.retry_ms then
				local e = HF.pick(s, pos, HF.radius(s), enemies, targets)
				if e and HF.respond(s, e) then n = n + 1 end
				-- out of threats in range: the fight is over for them
				if not e then engaged[s] = nil end
			end
		end
	end
	return n
end

function HF.active()
	return U.any_with(HF.FIGHT_BACK)
end

function HF.stats()
	return { responses = HF.state.responses }
end

-- Adds one OnMsg.HumanAttacked handler. OnMsg only appends (it can't replace a
-- handler), and a reload of the mod runs in a fresh environment, so the marker lives
-- on the Human class, as for Ranged Weapons Only: while it's there our handler is in
-- place, and it calls the on_attacked stored on the marker, which every hook()
-- refreshes. A Lua reload rebuilds the class and OnMsg together, so we hook again.
-- Returns true once in place.
function HF.hook()
	local classes = U.global("g_Classes")
	local human = type(classes) == "table" and classes.Human
	local onmsg = U.global("OnMsg")
	if type(human) ~= "table" or type(onmsg) ~= "table" then return false end
	local m = rawget(human, "AdvancedCombat_HelpFightBack")
	if type(m) ~= "table" then
		m = {}
		human.AdvancedCombat_HelpFightBack = m
		onmsg.HumanAttacked = function(victim, attacker)
			local ok, err = pcall(m.on_attacked, victim, attacker)
			if not ok then m.log("HelpFightBack error: " .. tostring(err)) end
		end
	end
	m.on_attacked, m.log = HF.on_attacked, U.log
	return true
end

-- Fight back attackers' rollover text, saying what it does now. The game's own text is
-- kept on the entry (ac_original_rollover_text). Returns true once in place.
function HF.describe_fight_back()
	local classes = U.global("g_Classes")
	local human = type(classes) == "table" and classes.Human
	local list = type(human) == "table" and human.UnitRestrictions
	if type(list) ~= "table" then return false end
	for _, r in ipairs(list) do
		if r.id == HF.FIGHT_BACK then
			if r.ac_original_rollover_text == nil then
				r.ac_original_rollover_text = r.rollover_text or false
			end
			r.rollover_text = U.text(846736455380, "Instruct the survivor to counter attack when being attacked, instead of fleeing the danger. They also join the fight when an enemy goes for a survivor nearby, and keep fighting while threats are near.")
			return true
		end
	end
	return false
end

function HF.install()
	local ok = HF.describe_fight_back()
	return HF.hook() and ok
end

AC.register("HelpFightBack", HF)
