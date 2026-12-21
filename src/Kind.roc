## The kinds of item.
Kind :: [].{

	## What the game calls the class of an item. Other is for a class that nothing has to be known
	## about, such as "Waystones". The text the game copies, the build file and saved files all
	## name a class the way `name` does.
	Class := [
		Amulets,
		Belts,
		BodyArmours,
		Boots,
		Bows,
		Bucklers,
		Charms,
		Claws,
		CrestShields,
		Crossbows,
		Daggers,
		Flails,
		Foci,
		Gloves,
		Helmets,
		Jewels,
		LifeFlasks,
		ManaFlasks,
		OneHandAxes,
		OneHandMaces,
		OneHandSwords,
		Quarterstaves,
		Quivers,
		Rings,
		Sceptres,
		Spears,
		Staves,
		Talismans,
		Targes,
		TowerShields,
		Traps,
		TwoHandAxes,
		TwoHandMaces,
		TwoHandSwords,
		Wands,
		QuestItems,
		SkillGems,
		StackableCurrency,
		SupportGems,
		UncutGems,
		Other(Str),
	].{
		is_eq : _

		encoder_for : encoding -> (Kind.Class, state -> Try(state, err))
			where [encoding.encode_str : Str, state -> Try(state, err)]
		encoder_for = |_encoding| {
			Encoding : encoding
			|class, state| Encoding.encode_str(name(class), state)
		}

		parser_for : encoding -> (state -> Parsed(Kind.Class, state))
			where [encoding.parse_str : encoding, state -> Parsed(Str, state)]
		parser_for = |encoding| {
			Encoding : encoding
			|state| {
				{ value, rest } = Encoding.parse_str(encoding, state)?
				Ok({ value: named(value), rest })
			}
		}

		## The class with a name, such as "Body Armours".
		named : Str -> Kind.Class
		named = |text|
			Kind.all_classes
				.concat([QuestItems, SkillGems, StackableCurrency, SupportGems, UncutGems])
				.find_first(|class| name(class) == text)
				?? Other(text)

		## What the game calls it where it copies an item, such as "Body Armours".
		name : Kind.Class -> Str
		name = |class| facts(class).name
	}

	## Finds the class that a tooltip names its own way, such as "WAND".
	find_shown : (Str -> Bool) -> Try(Kind.Class, [NotFound])
	find_shown = |is_shown| Kind.all_classes.find_first(|class| is_shown(facts(class).shown))

	## Finds the class with exactly this name, such as "Body Armours".
	find : Str -> Try(Kind.Class, [NotFound])
	find = |name| Kind.all_classes.find_first(|class| class.name() == name)

	## What a worn one is called in a sentence, such as "your body armour".
	called : Kind.Class -> Str
	called = |class| facts(class).shown.with_ascii_lowercased()

	## Life and mana flasks.
	is_flask : Kind.Class -> Bool
	is_flask = |class|
		match use_of(class) {
			Flask(_) => True
			Martial(_) | Caster(_) | OffHand | Armour(_) | Jewellery(_) | NotGear => False
		}

	## Rings, amulets and belts.
	is_jewellery : Kind.Class -> Bool
	is_jewellery = |class|
		match use_of(class) {
			Jewellery(_) => True
			Martial(_) | Caster(_) | OffHand | Armour(_) | Flask(_) | NotGear => False
		}

	## Whether a rune can call some gear this.
	is_gear_name : Str -> Bool
	is_gear_name = |name| Kind.all_classes.any(|class| is_named(name, class))

	## Whether a rune's name for some gear, such as "Wand or Staff" or "Body Armours", is for this
	## class. Shields, foci and bucklers aren't counted as armour, because it isn't known whether
	## they are.
	is_named : Str, Kind.Class -> Bool
	is_named = |gear, class|
		gear.with_ascii_lowercased().split_on(", ").join_map(|part| part.split_on(" or ")).any(
			|part|
				match part {
					"all equipment" => is_gear(class)
					"weapon" => is_martial(class) or is_caster(class)
					"martial weapon" => is_martial(class)
					"caster weapon" => is_caster(class)
					"armour" => is_armour(class)
					"shields" => [Bucklers, CrestShields, Targes, TowerShields]
						.contains(class)
					"parrying shields" => [Bucklers, Targes].contains(class)
					"sword" => [OneHandSwords, TwoHandSwords].contains(class)
					_ => find_meant(part) == Ok(class)
				},
		)

	## Whether it goes in a gear slot. Charms and jewels don't.
	is_gear : Kind.Class -> Bool
	is_gear = |class| use_of(class) != NotGear

	## A weapon for attacks.
	is_martial : Kind.Class -> Bool
	is_martial = |class|
		match use_of(class) {
			Martial(_) => True
			Caster(_) | OffHand | Armour(_) | Jewellery(_) | Flask(_) | NotGear => False
		}

	## A weapon for spells: a wand or a staff.
	is_caster : Kind.Class -> Bool
	is_caster = |class|
		match use_of(class) {
			Caster(_) => True
			Martial(_) | OffHand | Armour(_) | Jewellery(_) | Flask(_) | NotGear => False
		}

	## Whether it goes in the helmet, body armour, gloves or boots slot.
	is_armour : Kind.Class -> Bool
	is_armour = |class|
		match use_of(class) {
			Armour(_) => True
			Martial(_) | Caster(_) | OffHand | Jewellery(_) | Flask(_) | NotGear => False
		}

	## Finds the class that a name probably means but doesn't spell the way the game copies it,
	## such as "Helmet", "body armours" or "WAND".
	find_meant : Str -> Try(Kind.Class, [NotFound])
	find_meant = |name| {
		plain = |text| text.with_ascii_lowercased().drop_suffix("s")
		is_meant = |class|
			[class.name(), facts(class).shown].any(|known| plain(known) == plain(name))
		Kind.all_classes.find_first(is_meant)
	}

	## Whether two kinds compete for the same slots. A bow needs both hands, but leaves room for
	## a quiver.
	compete : Kind.Class, Kind.Class -> Bool
	compete = |one, other| {
		shares_slot = slots_for(one).any(|slot| slots_for(other).contains(slot))
		fills_hands =
			(needs_both_hands(one) and is_held(other)) or (needs_both_hands(other) and is_held(one))
		is_bow_and_quiver =
			(one == Bows and other == Quivers) or (one == Quivers and other == Bows)
		shares_slot or (fills_hands and !is_bow_and_quiver)
	}

	## Whether it goes in the weapon or off-hand slot.
	is_held : Kind.Class -> Bool
	is_held = |class|
		match use_of(class) {
			Martial(_) | Caster(_) | OffHand => True
			Armour(_) | Jewellery(_) | Flask(_) | NotGear => False
		}

	## A place on the character where gear is worn. Saved files name it the way `name` does.
	Slot := [
		Weapon,
		OffHand,
		Helmet,
		Amulet,
		LeftRing,
		RightRing,
		BodyArmour,
		Gloves,
		Belt,
		Boots,
		LifeFlask,
		ManaFlask,
	].{
		is_eq : _

		encoder_for : encoding -> (Kind.Slot, state -> Try(state, err))
			where [encoding.encode_str : Str, state -> Try(state, err)]
		encoder_for = |_encoding| {
			Encoding : encoding
			|slot, state| Encoding.encode_str(name(slot), state)
		}

		parser_for : encoding -> (state -> Parsed(Kind.Slot, state))
			where [encoding.parse_str : encoding, state -> Parsed(Str, state)]
		parser_for = |encoding| {
			Encoding : encoding
			|state| {
				{ value, rest } = Encoding.parse_str(encoding, state)?
				slot = named(value) ? |_| InvalidJson("\"${value}\" isn't a gear slot")
				Ok({ value: slot, rest })
			}
		}

		## The slot with a name, such as "left ring".
		named : Str -> Try(Kind.Slot, [UnknownSlot])
		named = |text| Kind.all_slots.find_first(|slot| name(slot) == text).map_err(|_| UnknownSlot)

		## What it's called, such as "left ring".
		name : Kind.Slot -> Str
		name = |slot|
			match slot {
				Weapon => "weapon"
				OffHand => "off hand"
				Helmet => "helmet"
				Amulet => "amulet"
				LeftRing => "left ring"
				RightRing => "right ring"
				BodyArmour => "body armour"
				Gloves => "gloves"
				Belt => "belt"
				Boots => "boots"
				LifeFlask => "life flask"
				ManaFlask => "mana flask"
			}
	}

	## Every gear slot.
	all_slots : List(Kind.Slot)
	all_slots = Kind.all_classes.join_map(slots_for)

	## Every class of what can be worn or socketed, which are the ones a build file can name.
	all_classes : List(Kind.Class)
	all_classes = [
		Amulets,
		Belts,
		BodyArmours,
		Boots,
		Bows,
		Bucklers,
		Charms,
		Claws,
		CrestShields,
		Crossbows,
		Daggers,
		Flails,
		Foci,
		Gloves,
		Helmets,
		Jewels,
		LifeFlasks,
		ManaFlasks,
		OneHandAxes,
		OneHandMaces,
		OneHandSwords,
		Quarterstaves,
		Quivers,
		Rings,
		Sceptres,
		Spears,
		Staves,
		Talismans,
		Targes,
		TowerShields,
		Traps,
		TwoHandAxes,
		TwoHandMaces,
		TwoHandSwords,
		Wands,
	]

	## The slots where nothing else can be while it's worn, or where one of two rings can. A bow
	## leaves room for a quiver. Some passives and uniques let a two-handed axe, mace or sword leave
	## room for anything, and a talisman for a sceptre.
	takes_up : Kind.Class -> List(Kind.Slot)
	takes_up = |class|
		if [Crossbows, Quarterstaves, Staves, Traps].contains(class) {
			[Weapon, OffHand]
		} else {
			Kind.slots_for(class)
		}

	## The slots it can go in. A weapon that needs both hands is only shown in the first.
	slots_for : Kind.Class -> List(Kind.Slot)
	slots_for = |class|
		match use_of(class) {
			Martial(_) | Caster(_) => [Weapon]
			OffHand => [OffHand]
			Armour(slot) | Flask(slot) => [slot]
			Jewellery(slots) => slots
			NotGear => []
		}
}

## A value read from where JSON is, with what's left.
Parsed(value, state) : Try({ value : value, rest : state }, [InvalidJson(Str)])

needs_both_hands : Kind.Class -> Bool
needs_both_hands = |class|
	match use_of(class) {
		Martial(BothHands) | Caster(BothHands) => True
		Martial(OneHand)
		| Caster(OneHand)
		| OffHand
		| Armour(_)
		| Jewellery(_)
		| Flask(_)
		| NotGear => False
	}

Hands : [OneHand, BothHands]

Use : [
	Martial(Hands),
	Caster(Hands),
	OffHand,
	Armour(Kind.Slot),
	Jewellery(List(Kind.Slot)),
	Flask(Kind.Slot),
	NotGear,
]

use_of : Kind.Class -> Use
use_of = |class| facts(class).use

## The class's name, what a tooltip calls one item of it, and where that goes.
facts : Kind.Class -> { name : Str, shown : Str, use : Use }
facts = |class|
	match class {
		Amulets => { name: "Amulets", shown: "AMULET", use: Jewellery([Amulet]) }
		Belts => { name: "Belts", shown: "BELT", use: Jewellery([Belt]) }
		BodyArmours => { name: "Body Armours", shown: "BODY ARMOUR", use: Armour(BodyArmour) }
		Boots => { name: "Boots", shown: "BOOTS", use: Armour(Boots) }
		Bows => { name: "Bows", shown: "BOW", use: Martial(BothHands) }
		Bucklers => { name: "Bucklers", shown: "BUCKLER", use: OffHand }
		Charms => { name: "Charms", shown: "CHARM", use: NotGear }
		Claws => { name: "Claws", shown: "CLAW", use: Martial(OneHand) }
		CrestShields => { name: "Crest Shields", shown: "CREST SHIELD", use: OffHand }
		Crossbows => { name: "Crossbows", shown: "CROSSBOW", use: Martial(BothHands) }
		Daggers => { name: "Daggers", shown: "DAGGER", use: Martial(OneHand) }
		Flails => { name: "Flails", shown: "FLAIL", use: Martial(OneHand) }
		Foci => { name: "Foci", shown: "FOCUS", use: OffHand }
		Gloves => { name: "Gloves", shown: "GLOVES", use: Armour(Gloves) }
		Helmets => { name: "Helmets", shown: "HELMET", use: Armour(Helmet) }
		Jewels => { name: "Jewels", shown: "JEWEL", use: NotGear }
		LifeFlasks => { name: "Life Flasks", shown: "LIFE FLASK", use: Flask(LifeFlask) }
		ManaFlasks => { name: "Mana Flasks", shown: "MANA FLASK", use: Flask(ManaFlask) }
		OneHandAxes => { name: "One Hand Axes", shown: "ONE HAND AXE", use: Martial(OneHand) }
		OneHandMaces => { name: "One Hand Maces", shown: "ONE HAND MACE", use: Martial(OneHand) }
		OneHandSwords => { name: "One Hand Swords", shown: "ONE HAND SWORD", use: Martial(OneHand) }
		Quarterstaves => { name: "Quarterstaves", shown: "QUARTERSTAFF", use: Martial(BothHands) }
		Quivers => { name: "Quivers", shown: "QUIVER", use: OffHand }
		Rings => { name: "Rings", shown: "RING", use: Jewellery([LeftRing, RightRing]) }
		Sceptres => { name: "Sceptres", shown: "SCEPTRE", use: OffHand }
		Spears => { name: "Spears", shown: "SPEAR", use: Martial(OneHand) }
		Staves => { name: "Staves", shown: "STAFF", use: Caster(BothHands) }
		Talismans => { name: "Talismans", shown: "TALISMAN", use: Martial(BothHands) }
		Targes => { name: "Targes", shown: "TARGE", use: OffHand }
		TowerShields => { name: "Tower Shields", shown: "TOWER SHIELD", use: OffHand }
		Traps => { name: "Traps", shown: "TRAP", use: Martial(BothHands) }
		TwoHandAxes => { name: "Two Hand Axes", shown: "TWO HAND AXE", use: Martial(BothHands) }
		TwoHandMaces => { name: "Two Hand Maces", shown: "TWO HAND MACE", use: Martial(BothHands) }
		TwoHandSwords => {
			name: "Two Hand Swords",
			shown: "TWO HAND SWORD",
			use: Martial(BothHands),
		}
		Wands => { name: "Wands", shown: "WAND", use: Caster(OneHand) }
		QuestItems => { name: "Quest Items", shown: "QUEST ITEM", use: NotGear }
		SkillGems => { name: "Skill Gems", shown: "SKILL GEM", use: NotGear }
		StackableCurrency => {
			name: "Stackable Currency",
			shown: "STACKABLE CURRENCY",
			use: NotGear,
		}
		SupportGems => { name: "Support Gems", shown: "SUPPORT GEM", use: NotGear }
		UncutGems => { name: "Uncut Gems", shown: "UNCUT GEM", use: NotGear }
		Other(name) => { name, shown: name, use: NotGear }
	}

expect Kind.all_classes.all(|class| Kind.Class.named(class.name()) == class)
expect ["Quest Items", "Skill Gems", "Stackable Currency", "Support Gems", "Waystones"]
	.map(Kind.Class.named) == [
	QuestItems,
	SkillGems,
	StackableCurrency,
	SupportGems,
	Other("Waystones"),
]

# One that isn't known keeps its name.
expect Kind.Class.named("Waystones").name() == "Waystones"

# Saved files name a class the way the game does.
expect Json.to_str(Kind.Class.named("Body Armours")) == "\"Body Armours\""
expect {
	read : Try(List(Kind.Class), [InvalidJson(Str)])
	read = Json.parse("[\"Body Armours\",\"Waystones\"]")
	read == Ok([BodyArmours, Other("Waystones")])
}

expect Kind.all_slots.all(|slot| Kind.Slot.named(slot.name()) == Ok(slot))
expect [LeftRing, OffHand, BodyArmour, ManaFlask].map(Kind.Slot.name) == [
	"left ring",
	"off hand",
	"body armour",
	"mana flask",
]
expect Kind.Slot.named("hat") == Err(UnknownSlot)

## The classes that a rune's effect is for, going by the words of version 1.0 of the game.
classes_named : Str -> List(Kind.Class)
classes_named = |gear| Kind.all_classes.keep_if(|class| Kind.is_named(gear, class))

expect classes_named("Wand Or Staff") == [Staves, Wands]
expect classes_named("Caster Weapon") == [Staves, Wands]
expect classes_named("Armour") == [BodyArmours, Boots, Gloves, Helmets]
expect classes_named("Shields") == [Bucklers, CrestShields, Targes, TowerShields]
expect classes_named("Crossbow, Bow or Spear") == [Bows, Crossbows, Spears]
expect classes_named("One Hand Mace, Two Hand Mace or Talisman") == [
	OneHandMaces,
	Talismans,
	TwoHandMaces,
]
expect ["Sceptres", "Body Armours", "Foci", "Staves", "Quarterstaves"].all(
	|gear| classes_named(gear).map(|class| class.name()) == [gear],
)
expect Kind.is_named("Weapon", Bows)
expect Kind.is_named("Weapon", Wands)
expect !Kind.is_named("Weapon", Sceptres)
expect ["Stack Size", "Requires", "Limited to", "Bonded"].all(|name| !Kind.is_gear_name(name))

expect [Wands, Sceptres, Rings].map(Kind.is_held) == [True, True, False]
expect Kind.compete(Staves, Bucklers)
expect [TowerShields, CrestShields, Targes].all(
	|class| Kind.compete(class, TwoHandMaces) and Kind.compete(class, Bucklers),
)
expect Kind.compete(Foci, Sceptres)
expect !Kind.compete(Wands, Sceptres)
expect !Kind.compete(Bows, Quivers)
expect Kind.compete(Quarterstaves, Quivers)
expect !Kind.compete(Staves, Rings)
expect !Kind.compete(Jewels, Jewels)
expect [Staves, Bows, Wands, Sceptres].map(Kind.takes_up) == [
	[Weapon, OffHand],
	[Weapon],
	[Weapon],
	[OffHand],
]
expect Kind.all_classes.keep_if(|class| Kind.takes_up(class) == [Weapon, OffHand]) == [
	Crossbows,
	Quarterstaves,
	Staves,
	Traps,
]
expect Kind.find("Body Armours") == Ok(BodyArmours)
expect Kind.find("Body Armour") == Err(NotFound)

# The game has no class for every shield, so a filter can't use one.
expect Kind.find("Shields") == Err(NotFound)
expect {
	names = ["Helmet", "wands", "BODY ARMOUR", "Quarterstaff", "One Hand Sword"]
	names.map(Kind.find_meant) == [
		Ok(Helmets),
		Ok(Wands),
		Ok(BodyArmours),
		Ok(Quarterstaves),
		Ok(OneHandSwords),
	]
}
expect Kind.find_meant("Hat") == Err(NotFound)
