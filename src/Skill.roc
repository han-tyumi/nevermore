## The skills, which a build file calls by their ids and the screen by their names.
Skill :: [].{

	## The name of the skill with an id such as "BoneCage". Most ids are the name without its spaces
	## and punctuation, which [Skill.is_same] leaves out.
	name_of : Str -> Str
	name_of = |id| {
		found = renamed.find_first(|skill| skill.id == id)
		found.map_ok(|skill| skill.name) ?? id.drop_prefix("Ascendancy")
	}

	## Whether a line such as "Level 3 Skeletal Warrior Minion" names the skill.
	is_named_in : Str, Str -> Bool
	is_named_in = |name, line|
		Str.from_utf8_lossy(only_letters(line)).contains(Str.from_utf8_lossy(only_letters(name)))

	## The uncut gem a skill is cut from. Skills that reserve Spirit come from spirit gems, except
	## some minions.
	uncut_gem : Str, { reserves_spirit : Bool } -> [SkillGem, SpiritGem]
	uncut_gem = |name, { reserves_spirit }|
		if reserves_spirit and !spirit_minions.any(|minion| Skill.is_same(minion, name)) {
			SpiritGem
		} else {
			SkillGem
		}

	## The uncut gem a skill is cut from, and the least level that can cut it, unless it isn't cut.
	cut_from : Str -> Try({ gem : [SkillGem, SpiritGem], level : U64 }, [NotCut])
	cut_from = |name|
		least_levels.find_first(|group| group.skills.any(|skill| Skill.is_same(skill, name)))
			.map_ok(|{ gem, level, .. }| { gem, level })
			.map_err(|_| NotCut)

	## The name of the skill in the title of a tooltip. The icon beside it can be read as one more
	## letter, and the name with a space too many. A skill that isn't known keeps the name that was
	## read.
	titled : Str -> Str
	titled = |title| {
		name = match title {
			"${icon} ${rest}" if icon.count_utf8_bytes() == 1 => rest
			_ => title
		}
		least_levels.join_map(|group| group.skills)
			.find_first(|skill| Skill.is_same(skill, name)) ?? name
	}

	## Whether two names are the same skill, however they're spaced or written.
	is_same : Str, Str -> Bool
	is_same = |one, other| only_letters(one) == only_letters(other)

	## The name with spaces between its words, as "Bone Cage" for "BoneCage".
	readable : Str -> Str
	readable = |name|
		if name.contains(" ") {
			name
		} else {
			bytes = name.to_utf8()
			spaced = bytes.map_with_index(
				|byte, index| {
					is_word_start = index > 0 and byte >= 'A' and byte <= 'Z'
					if (is_word_start) [' ', byte] else [byte]
				},
			)
			Str.from_utf8_lossy(spaced.join())
		}
}

## The gems that can be cut and the skills from ascendancies whose names can't be told from their
## ids, in version 1.0 of the game. https://repoe-fork.github.io/poe2/skill_gems.json has every id
## and name. Skills that come with gear are only here if their id is the name of another one, or its
## name is another one's id. Those that are named after characters in the story are left out.
renamed : List({ id : Str, name : Str })
renamed = [
	{ id: "ArtilleryBallista", name: "Siege Ballista" },
	{ id: "AscendancyCommandSquireLeapSlam", name: "Rapid Reposition" },
	{ id: "AscendancyCommandSquireShieldWall", name: "Bolstered Bulwark" },
	{ id: "AscendancyCommandSquireWarcry", name: "Fervent Cry" },
	{ id: "AscendancyEncasedInJade", name: "Encase in Jade" },
	{ id: "AscendancyInfuseWeapon", name: "Elemental Surge" },
	{ id: "AscendancyPoisonousConcoction", name: "Acidic Concoction" },
	{ id: "AscendancyRedbladeForge", name: "Forge of the Molten One" },
	{ id: "AscendancySandOfTheSlums", name: "Sand of the Dunes" },
	{ id: "AscendancySquireCompanion", name: "Summon Squire" },
	{ id: "AscendanyMetaDeadeyeMarks", name: "Called Shots" },
	{ id: "BearFuryOfTheMountain", name: "Fury of the Mountain" },
	{ id: "BearRampage", name: "Rampage" },
	{ id: "ChargeInfusion", name: "Charge Regulation" },
	{ id: "ColdSnap", name: "Snap" },
	{ id: "GalvanicShards", name: "Shockburst Shards" },
	{ id: "LivingBombPlayer", name: "Living Bomb" },
	{ id: "MirageArcher", name: "Projected Mirage" },
	{ id: "RipwireBallista", name: "Artillery Ballista" },
	{ id: "ShockburstRounds", name: "Galvanic Rounds" },
	{ id: "SkeletalWarrior", name: "Skeletal Sniper" },
	{ id: "SkeletalWarriorWeaponSkill", name: "Skeletal Warrior" },
	{ id: "WeaverTrap", name: "Weaver's Trap" },
	{ id: "WolfArcticHowl", name: "Arctic Howl" },
	{ id: "WolfCrossSlash", name: "Cross Slash" },
	{ id: "WolfLunarBlessing", name: "Lunar Blessing" },
	{ id: "WolfPounce", name: "Pounce" },
	{ id: "WyvernDevour", name: "Devour" },
	{ id: "WyvernFlameBreath", name: "Flame Breath" },
]

## Minions that reserve Spirit, but are cut from skill gems, in version 1.0 of the game.
## https://poe2db.tw/us/Uncut_Skill_Gem lists them.
spirit_minions : List(Str)
spirit_minions = [
	"Bind Spectre",
	"Skeletal Arsonist",
	"Skeletal Brute",
	"Skeletal Cleric",
	"Skeletal Frost Mage",
	"Skeletal Reaver",
	"Skeletal Sniper",
	"Skeletal Storm Mage",
	"Tame Beast",
]

## The skills that can be cut, by the least level of the uncut gem that cuts them, in version 1.0 of
## the game. https://repoe-fork.github.io/poe2/skill_gems.json has them as crafting_level. Skills
## that only come with gear, passives or ascendancies aren't here, nor those named after the story.
least_levels : List({ gem : [SkillGem, SpiritGem], level : U64, skills : List(Str) })
least_levels = [
	{
		gem: SkillGem,
		level: 1,
		skills: [
			"Armour Piercing Rounds",
			"Bloodied Blade",
			"Boneshatter",
			"Charged Slash",
			"Contagion",
			"Disengage",
			"Earthquake",
			"Engage",
			"Entangle",
			"Escape Shot",
			"Ethereal Knives",
			"Explosive Grenade",
			"Explosive Spear",
			"Falling Thunder",
			"Flame Wall",
			"Fragmentation Rounds",
			"Freezing Trap",
			"Frost Bomb",
			"Frozen Locus",
			"Furious Slam",
			"Glacial Cascade",
			"Ice Nova",
			"Killing Palm",
			"Lightning Arrow",
			"Lightning Rod",
			"Lunar Assault",
			"Molten Forge",
			"Permafrost Bolts",
			"Poisonburst Arrow",
			"Rolling Slam",
			"Sand Scour",
			"Shroud",
			"Skeletal Sniper",
			"Spark",
			"Twister",
			"Unearth",
			"Viper Strike",
			"Volcano",
			"Whirling Slash",
		],
	},
	{
		gem: SkillGem,
		level: 3,
		skills: [
			"Armour Breaker",
			"Blade of Night",
			"Bone Cage",
			"Concussive Trap",
			"Cull The Weak",
			"Earthrend",
			"Enfeeble",
			"Essence Drain",
			"Fangs of Frost",
			"Fireball",
			"Flash Grenade",
			"Freezing Salvo",
			"Frost Darts",
			"Haemorrhage",
			"High Velocity Rounds",
			"Incendiary Shot",
			"Infernal Cry",
			"Intimidate",
			"Lightning Spear",
			"Living Bomb",
			"Pestilent Volley",
			"Pounce",
			"Rake",
			"Rolling Magma",
			"Shield Charge",
			"Shockwave Totem",
			"Skeletal Arsonist",
			"Snap",
			"Snipe",
			"Staggering Palm",
			"Stormcaller Arrow",
			"Tempest Bell",
			"Vine Arrow",
			"Wind Blast",
			"Wing Blast",
		],
	},
	{
		gem: SpiritGem,
		level: 4,
		skills: [
			"Alchemist's Boon",
			"Arcane Parry",
			"Arctic Armour",
			"Attrition",
			"Briarpatch",
			"Convalescence",
			"Ghost Dance",
			"Grim Feast",
			"Herald of Ash",
			"Herald of Blood",
			"Herald of Ice",
			"Herald of Thunder",
			"Iron Ward",
			"Jagged Edge",
			"Magma Barrier",
			"Mana Remnants",
			"Plague Bearer",
			"Raging Spirits",
			"Ravenous Swarm",
			"Savage Fury",
			"Scavenged Plating",
			"Scrap Collector",
			"Seething Metal",
			"War Banner",
			"Wind Dancer",
			"Withering Presence",
		],
	},
	{
		gem: SkillGem,
		level: 5,
		skills: [
			"Arc",
			"Arctic Howl",
			"Barrage",
			"Blade Plunge",
			"Bonestorm",
			"Cobra Lash",
			"Devour",
			"Electrocuting Arrow",
			"Ember Fusillade",
			"Fire Trap",
			"Frostbolt",
			"Fury of the Mountain",
			"Galvanic Rounds",
			"Gas Grenade",
			"Ice Shards",
			"Ice Shot",
			"Ice Strike",
			"Molten Blast",
			"Orb of Storms",
			"Pain Offering",
			"Perfect Strike",
			"Perforate",
			"Raise Zombie",
			"Rapid Assault",
			"Rapid Shot",
			"Rending Dash",
			"Resonating Shield",
			"Shadow Assault",
			"Skeletal Frost Mage",
			"Spearfield",
			"Storm Lance",
			"Tempest Flurry",
			"Thunderstorm",
			"Toxic Growth",
			"Vaulting Impact",
			"Whispers of the Damned",
		],
	},
	{
		gem: SkillGem,
		level: 7,
		skills: [
			"Artillery Ballista",
			"Bind Spectre",
			"Blood Hunt",
			"Blood Rage",
			"Cross Slash",
			"Cyclone",
			"Detonate Dead",
			"Earthshatter",
			"Elemental Weakness",
			"Explosive Shot",
			"Ferocious Roar",
			"Freezing Mark",
			"Gas Arrow",
			"Glacial Bolt",
			"Glacial Lance",
			"Leap Slam",
			"Mana Tempest",
			"Poison Trap",
			"Profane Ritual",
			"Shadow Extraction",
			"Shield Wall",
			"Siphoning Strike",
			"Skewer",
			"Slicing Winds",
			"Sniper's Mark",
			"Spell Totem",
			"Storm Wave",
			"Tame Beast",
			"Temporal Chains",
			"Volcanic Fissure",
			"Voltaic Grenade",
			"Voltaic Mark",
			"Vulnerability",
			"Wave of Frost",
			"Whirling Blades",
		],
	},
	{
		gem: SpiritGem,
		level: 8,
		skills: [
			"Barkskin",
			"Barrier Invocation",
			"Blasphemy",
			"Blink",
			"Cast on Minion Death",
			"Combat Frenzy",
			"Defiance Banner",
			"Elemental Invocation",
			"Grim Bargain",
			"Herald of Plague",
			"Lingering Illusion",
			"Overwhelming Presence",
			"Projected Mirage",
			"Shard Scavenger",
			"Siphon Elements",
			"Time of Need",
			"Trail of Caltrops",
			"Wolf Pack",
		],
	},
	{
		gem: SkillGem,
		level: 9,
		skills: [
			"Blade Conduit",
			"Bloodhound's Mark",
			"Charged Staff",
			"Dark Effigy",
			"Despair",
			"Detonate",
			"Detonating Arrow",
			"Duplicity",
			"Echoing Strikes",
			"Electrocution Trap",
			"Forge Hammer",
			"Fortifying Cry",
			"Frost Wall",
			"Gladiator's Prowess",
			"Ice-Tipped Arrows",
			"Incinerate",
			"Lightning Warp",
			"Mantra of Destruction",
			"Oil Barrage",
			"Oil Grenade",
			"Primal Strikes",
			"Rain of Arrows",
			"Shockburst Shards",
			"Siege Ballista",
			"Skeletal Reaver",
			"Sunder",
			"Thrashing Vines",
			"Thunderous Leap",
			"Viper's Bite",
		],
	},
	{
		gem: SkillGem,
		level: 11,
		skills: [
			"Ball Lightning",
			"Blade Vortex",
			"Bone Offering",
			"Comet",
			"Contingency Plan",
			"Elemental Sundering",
			"Emergency Reload",
			"Eviscerate",
			"Firestorm",
			"Hailstorm Rounds",
			"Hexblast",
			"Mortar Cannon",
			"Null Trap",
			"Rampage",
			"Seismic Cry",
			"Shattering Palm",
			"Shockchain Arrow",
			"Skeletal Storm Mage",
			"Soul Extraction",
			"Stampede",
			"Stormblast Bolts",
			"Supercharged Slam",
			"Tornado",
			"Tornado Shot",
			"Whirling Assault",
			"Whirlwind Lance",
			"Worldcutter",
		],
	},
	{
		gem: SkillGem,
		level: 13,
		skills: [
			"Ancestral Cry",
			"Ancestral Warrior Totem",
			"Cluster Grenade",
			"Cluster Trap",
			"Eclipse",
			"Eye of Winter",
			"Flame Breath",
			"Flameblast",
			"Flicker Strike",
			"Gathering Storm",
			"Hammer of the Gods",
			"Lightning Conduit",
			"Lunar Blessing",
			"Magnetic Salvo",
			"Nightmare",
			"Plasma Blast",
			"Rain of Steel",
			"Sandblast",
			"Shock and Awe",
			"Siege Cascade",
			"Skeletal Brute",
			"Skeletal Cleric",
			"Soul Offering",
			"Spiral Volley",
			"Toxic Domain",
			"Walking Calamity",
			"Weaver's Trap",
			"Wind Serpent's Fury",
		],
	},
	{
		gem: SpiritGem,
		level: 14,
		skills: [
			"Archmage",
			"Berserk",
			"Cast on Critical",
			"Cast on Dodge",
			"Cast on Elemental Ailment",
			"Charge Regulation",
			"Cloak of Darkness",
			"Dread Banner",
			"Elemental Conflux",
			"Eternal Rage",
			"Feral Invocation",
			"Reaper's Invocation",
			"Rhoa Mount",
			"Sacrifice",
			"Trinity",
		],
	},
]

only_letters : Str -> List(U8)
only_letters = |name|
	name.with_ascii_lowercased().to_utf8().keep_if(|byte| byte >= 'a' and byte <= 'z')

is_named : Str, Str -> Bool
is_named = |id, name| Skill.is_same(Skill.name_of(id), name)

expect is_named("BoneCage", "BONE CAGE")
expect is_named("AlchemistsBoon", "Alchemist's Boon")
expect is_named("AscendancyLifeRemnants", "Life Remnants")

# A wolf's skills are called by its name in their ids, but that's the whole name of this one.
expect is_named("WolfPounce", "Pounce")
expect is_named("WolfPack", "Wolf Pack")

# Two ids are the name of another skill.
expect ["Siege Ballista", "Artillery Ballista"].map(
	|name| ["ArtilleryBallista", "RipwireBallista"].map(|id| is_named(id, name)),
) == [[True, False], [False, True]]
expect ["Skeletal Sniper", "Skeletal Warrior"].map(
	|name| ["SkeletalWarrior", "SkeletalWarriorWeaponSkill"].map(|id| is_named(id, name)),
) == [[True, False], [False, True]]

# Gear adds words to the name of the skill it grants.
expect Skill.is_named_in("Skeletal Warrior", "LEVEL 3 SKELETAL WARRIOR MINION")
expect !Skill.is_named_in("Bone Blast", "Level 3 Bone Cage")

expect Skill.uncut_gem("RAVENOUS SWARM", { reserves_spirit: True }) == SpiritGem
expect Skill.uncut_gem("Bone Cage", { reserves_spirit: False }) == SkillGem
expect Skill.uncut_gem("SKELETAL SNIPER", { reserves_spirit: True }) == SkillGem

# A build file calls skills by ids, and the skills window by names in capitals.
expect ["RavenousSwarm", "BoneCage", "SKELETAL SNIPER", "Exsanguinate"].map(Skill.cut_from) == [
	Ok({ gem: SpiritGem, level: 4 }),
	Ok({ gem: SkillGem, level: 3 }),
	Ok({ gem: SkillGem, level: 1 }),
	Err(NotCut),
]

expect ["1 Contagion", "Bon E Cage", "Unearth", "I Shield W All", "X Life Remnants"]
	.map(Skill.titled) == ["Contagion", "Bone Cage", "Unearth", "Shield Wall", "Life Remnants"]

# A letter that's missing or different isn't put right, because it could be another skill's.
expect ["Bone Cag", "Bone Cane", "Snapp"].map(Skill.titled) == ["Bone Cag", "Bone Cane", "Snapp"]

# No two skills have the same letters, and none starts with a word of one letter, so a title can't
# stand for another skill.
expect {
	skills = least_levels.join_map(|group| group.skills)
	skills.all(|skill| skills.count_if(|other| Skill.is_same(skill, other)) == 1)
}
expect least_levels.join_map(|group| group.skills).all(|skill| Skill.titled(skill) == skill)

expect ["BoneCage", "Unearth", "Siege Ballista"].map(Skill.readable) == [
	"Bone Cage",
	"Unearth",
	"Siege Ballista",
]
