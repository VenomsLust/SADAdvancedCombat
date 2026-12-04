return PlaceObj('ModDef', {
	'title', "Advanced Combat",
	'description', "Combat enhancements for your survivors.\n\nSkirmish: adds a \"Skirmish\" toggle to every survivor's Other restrictions. A drafted survivor with it on keeps enemies near the edge of their weapon range: when an enemy that is after them comes too close, they step back away from the enemies around them, then keep shooting. Slowed survivors (e.g. a lightning injury) hold their ground, and a survivor whose pursuer keeps up stops retreating and fights.",
	'id', "AdvancedCombat",
	'content_path', "Mod/AdvancedCombat/",
	'author', "SAD Advanced Combat",
	'version', 1,
	'lua_revision', 373414,
	'saved_with_revision', 373414,
	'code', {
		"Code/AdvancedCombat.lua",
		"Code/Skirmish.lua",
	},
	'has_options', false,
})
