return PlaceObj('ModDef', {
	'title', "Advanced Combat",
	'description', "Smarter survivors in a fight. Adds three toggles to every survivor's Other restrictions (character panel). All are off by default, so you choose who uses them.\n\nSkirmish: a drafted survivor with a ranged weapon runs while reloading when an enemy gets too close, then turns and fires at the closest enemy. They run toward allies who can cover them unless that path is cut off, and step back from any bug that crowds them. A survivor slowed to half their normal speed or less (e.g. an injury) stands and fights instead.\n\nHunt Threats: a drafted survivor standing idle with no target attacks the closest threat within twice their weapon range (at least 20 m), preferring enemies that are attacking someone.\n\nRanged Weapons Only: a survivor with a ranged weapon equipped never switches to their melee weapon; they step back to shoot instead.\n\nSurvivors who can't fight (e.g. Pacifists) can't use these toggles, the same as Fight back attackers.\n\nSafe to add to an existing save. Works on its own; no other mods needed.",
	'id', "AdvancedCombat",
	'content_path', "Mod/AdvancedCombat/",
	'author', "VenomsLust",
	'image', "Mod/AdvancedCombat/Images/Preview.jpg",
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
