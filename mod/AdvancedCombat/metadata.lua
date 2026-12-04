return PlaceObj('ModDef', {
	'title', "Advanced Combat",
	'description', "Combat enhancements for your survivors.\n\nSkirmish: adds a \"Skirmish\" toggle to every survivor's Other restrictions. A drafted survivor with a ranged weapon and it on runs while reloading when an enemy that is after them comes too close, then turns and fires at the closest enemy. Slowed survivors (e.g. a lightning injury) hold their ground.\n\nHunt Threats: a drafted survivor with it on who stands idle with no target attacks the closest threat within twice their weapon range.\n\nRanged Weapons Only: a survivor with it on and a ranged weapon equipped never switches to their melee weapon; they step back to shoot instead.",
	'id', "AdvancedCombat",
	'content_path', "Mod/AdvancedCombat/",
	'author', "SAD Advanced Combat",
	'version', 1,
	'lua_revision', 373414,
	'saved_with_revision', 373414,
	'code', {
		"Code/AdvancedCombat.lua",
		"Code/Skirmish.lua",
		"Code/HuntThreats.lua",
		"Code/RangedOnly.lua",
	},
	'has_options', false,
})
