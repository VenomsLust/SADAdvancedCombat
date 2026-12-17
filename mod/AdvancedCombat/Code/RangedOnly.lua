-- Advanced Combat / Ranged Weapons Only: a "Ranged Weapons Only" toggle in
-- every survivor's Other restrictions.
--
-- A survivor with it on and a ranged weapon equipped never switches to their
-- melee weapon. When an enemy is inside the ranged weapon's minimum range
-- (1.5 m), the game moves them back to firing range instead.
--
-- Engine facts (Lua/HumanExtension/HumanCombat.lua, HumanVisuals.lua,
-- CommonLua/Libs/Camp/UnitComponents/UnitCombat.lua): before every attack
-- step AttackTargetStep picks a weapon with ChooseAttackWeapon among
-- self:GetAttackWeapons(target). Human:GetAttackWeapons returns the ranged
-- weapon id then the melee one (or only the melee one); ChooseAttackWeapon
-- takes the one whose range fits the distance best, so the knife wins at
-- close range. With only the ranged id in the list, AttackTargetStep finds the
-- target too close and moves away (COMBAT_MOVE_AWAY) to shoot.
--
-- This wraps Human.GetAttackWeapons once (the wrapper is marked on the class
-- so a reload of the mod, or another mod wrapping over ours, doesn't make us
-- wrap it twice); survivors with the toggle off get the game's answer unchanged.

local AC = rawget(_G, "AdvancedCombat")
local U = AC.Util

local RO = AC.RangedOnly or {}

RO.Version = "1.0.0"
RO.toggle = "ac_ranged_only"
RO.Config = RO.Config or {}

-- Only the ranged weapon: the toggle is on, or Skirmish holds them on a tower
-- (the knife would take them down to the enemy).
local function ranged_only(unit)
	if U.field(unit, RO.toggle) == true then return true end
	local sm = AC.Skirmish
	return sm and sm.holds_tower and sm.holds_tower(unit) or false
end

-- The weapons to offer: only the ranged one when ranged_only and the first
-- weapon is ranged. `...` is what the game's GetAttackWeapons returned.
function RO.filter(unit, first, ...)
	if first ~= nil and select("#", ...) > 0 and ranged_only(unit) then
		local def = U.weapon_def(first)
		if def and def.AttackType == "ranged" then return first end
	end
	return first, ...
end

-- Wraps Human.GetAttackWeapons once; the wrapper calls the filter stored on
-- the class, which every patch() refreshes (so a reloaded mod's code is used).
-- Returns true once in place.
function RO.patch()
	local classes = U.global("g_Classes")
	local human = type(classes) == "table" and classes.Human
	if type(human) ~= "table" then return false end
	local current = rawget(human, "GetAttackWeapons")
	if type(current) ~= "function" then return false end
	-- The marker is a raw field of the class, so it's gone when the class is
	-- rebuilt (a Lua reload) and we wrap the new method. While it's there our
	-- wrapper is in place, even when another mod has wrapped over it: wrapping
	-- again then would make the two mods wrap each other, a chain that grows
	-- with every install pass.
	local m = rawget(human, "AdvancedCombat_RangedOnly")
	if type(m) ~= "table" then
		m = { original = current }
		m.wrapper = function(self, ...)
			return m.filter(self, m.original(self, ...))
		end
		human.AdvancedCombat_RangedOnly = m
		human.GetAttackWeapons = m.wrapper
	end
	m.filter = RO.filter
	return true
end

function RO.install()
	local ok = U.install_restriction({
		id = RO.toggle,
		display_name = U.text(783702425676, "Ranged Weapons Only"),
		rollover_text = U.text(780756910707, "With a ranged weapon equipped, never switch to the melee weapon: step back to shoot instead."),
		condition = function(self)
			local fn = self.IsSkillForbidden
			return not (type(fn) == "function" and fn(self, "Combat"))
		end,
	})
	return RO.patch() and ok
end

AC.register("RangedOnly", RO)
