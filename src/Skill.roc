## The skills, which a build file calls by their ids and the screen by their names.
Skill := [].{

	## The name of the skill with an id such as "BoneCage". Most ids are the name without its spaces
	## and punctuation, which `is_same` leaves out.
	name_of : Str -> Str
	name_of = |id| renamed.find_first(|skill| skill.id == id).map_ok(|skill| skill.name).ok_or(id.drop_prefix("Ascendancy"))

	is_same : Str, Str -> Bool
	is_same = |one, other| only_letters(one) == only_letters(other)

	## Whether a line such as "Level 3 Skeletal Warrior Minion" names the skill.
	is_named_in : Str, Str -> Bool
	is_named_in = |name, line| Str.from_utf8_lossy(only_letters(line)).contains(Str.from_utf8_lossy(only_letters(name)))

	## The uncut gem a skill is cut from. Skills that reserve Spirit come from spirit gems, except some
	## minions.
	uncut_gem : Str, { reserves_spirit : Bool } -> [SkillGem, SpiritGem]
	uncut_gem = |name, { reserves_spirit }|
		if (reserves_spirit and !(spirit_minions.any(|minion| Skill.is_same(minion, name)))) SpiritGem else SkillGem
}

only_letters : Str -> List(U8)
only_letters = |name| name.with_ascii_lowercased().to_utf8().keep_if(|byte| byte >= 'a' and byte <= 'z')

## The gems that can be cut and the skills from ascendancies whose names can't be told from their ids,
## in version 1.0 of the game. https://repoe-fork.github.io/poe2/skill_gems.json has every id and name.
## Skills that come with gear are only here if their id is the name of another one, or its name is
## another one's id. Those that are named after characters in the story are left out.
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
spirit_minions = ["Bind Spectre", "Skeletal Arsonist", "Skeletal Brute", "Skeletal Cleric", "Skeletal Frost Mage", "Skeletal Reaver", "Skeletal Sniper", "Skeletal Storm Mage", "Tame Beast"]

is_named : Str, Str -> Bool
is_named = |id, name| Skill.is_same(Skill.name_of(id), name)

expect is_named("BoneCage", "BONE CAGE")
expect is_named("AlchemistsBoon", "Alchemist's Boon")
expect is_named("AscendancyLifeRemnants", "Life Remnants")

# A wolf's skills are called by its name in their ids, but that's the whole name of this one.
expect is_named("WolfPounce", "Pounce") and is_named("WolfPack", "Wolf Pack")

# Two ids are the name of another skill.
expect ["Siege Ballista", "Artillery Ballista"].map(|name| ["ArtilleryBallista", "RipwireBallista"].map(|id| is_named(id, name))) == [[True, False], [False, True]]
expect ["Skeletal Sniper", "Skeletal Warrior"].map(|name| ["SkeletalWarrior", "SkeletalWarriorWeaponSkill"].map(|id| is_named(id, name))) == [[True, False], [False, True]]

# Gear adds words to the name of the skill it grants.
expect Skill.is_named_in("Skeletal Warrior", "LEVEL 3 SKELETAL WARRIOR MINION")
expect !(Skill.is_named_in("Bone Blast", "Level 3 Bone Cage"))

expect Skill.uncut_gem("RAVENOUS SWARM", { reserves_spirit: True }) == SpiritGem
expect Skill.uncut_gem("Bone Cage", { reserves_spirit: False }) == SkillGem
expect Skill.uncut_gem("SKELETAL SNIPER", { reserves_spirit: True }) == SkillGem
