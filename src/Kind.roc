## The kinds of item. Classes are named the way the game copies them, such as "Wands".
Kind :: [].{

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

		## The slot with a name, such as "left ring".
		named : Str -> Try(Kind.Slot, [UnknownSlot])
		named = |text| Kind.all_slots.find_first(|slot| name(slot) == text).map_err(|_| UnknownSlot)

		encoder_for = |encoding| |slot, state| Json.encode_str(encoding, name(slot), state)

		parser_for = |encoding| |state| {
			parsed = Json.parse_str(encoding, state)?
			slot = named(parsed.value) ? |_| InvalidJson("\"${parsed.value}\" isn't a gear slot")
			Ok({ value: slot, rest: parsed.rest })
		}
	}

	## Finds the class that a tooltip names its own way, such as "WAND".
	find_shown : (Str -> Bool) -> Try(Str, [NotFound])
	find_shown = |is_shown| kinds.find_first(|kind| is_shown(kind.shown)).map_ok(|kind| kind.class)

	## Whether the game has a class with exactly this name.
	is_class : Str -> Bool
	is_class = |name| kinds.any(|kind| kind.class == name)

	## Finds the class that a name probably means but doesn't spell the way the game copies it,
	## such as "Helmet", "body armours" or "WAND".
	find_meant : Str -> Try(Str, [NotFound])
	find_meant = |name| {
		plain = |text| text.with_ascii_lowercased().drop_suffix("s")
		is_meant = |kind| plain(kind.class) == plain(name) or plain(kind.shown) == plain(name)
		kinds.find_first(is_meant).map_ok(|kind| kind.class)
	}

	## The slots it can go in. A weapon that needs both hands is only shown in the first.
	slots_for : Str -> List(Kind.Slot)
	slots_for = |class|
		match use_of(class) {
			Martial(_) | Caster(_) => [Weapon]
			OffHand => [OffHand]
			Armour(slot) | Flask(slot) => [slot]
			Jewellery(slots) => slots
			NotGear => []
		}

	## What a worn one is called in a sentence, such as "your body armour".
	called : Str -> Str
	called = |class|
		(kinds.find_first(|kind| kind.class == class).map_ok(|kind| kind.shown) ?? class)
			.with_ascii_lowercased()

	## Whether it goes in a gear slot. Charms and jewels don't.
	is_gear : Str -> Bool
	is_gear = |class| use_of(class) != NotGear

	## Whether it goes in the weapon or off-hand slot.
	is_held : Str -> Bool
	is_held = |class|
		match use_of(class) {
			Martial(_) | Caster(_) | OffHand => True
			Armour(_) | Jewellery(_) | Flask(_) | NotGear => False
		}

	## Whether it goes in the helmet, body armour, gloves or boots slot.
	is_armour : Str -> Bool
	is_armour = |class|
		match use_of(class) {
			Armour(_) => True
			Martial(_) | Caster(_) | OffHand | Jewellery(_) | Flask(_) | NotGear => False
		}

	## Life and mana flasks.
	is_flask : Str -> Bool
	is_flask = |class|
		match use_of(class) {
			Flask(_) => True
			Martial(_) | Caster(_) | OffHand | Armour(_) | Jewellery(_) | NotGear => False
		}

	## Rings, amulets and belts.
	is_jewellery : Str -> Bool
	is_jewellery = |class|
		match use_of(class) {
			Jewellery(_) => True
			Martial(_) | Caster(_) | OffHand | Armour(_) | Flask(_) | NotGear => False
		}

	## A weapon for attacks.
	is_martial : Str -> Bool
	is_martial = |class|
		match use_of(class) {
			Martial(_) => True
			Caster(_) | OffHand | Armour(_) | Jewellery(_) | Flask(_) | NotGear => False
		}

	## A weapon for spells: a wand or a staff.
	is_caster : Str -> Bool
	is_caster = |class|
		match use_of(class) {
			Caster(_) => True
			Martial(_) | OffHand | Armour(_) | Jewellery(_) | Flask(_) | NotGear => False
		}

	## Whether a rune's name for some gear, such as "Wand or Staff" or "Body Armours", is for this
	## class. Shields, foci and bucklers aren't counted as armour, because it isn't known whether
	## they are.
	is_named : Str, Str -> Bool
	is_named = |gear, class|
		gear.with_ascii_lowercased().split_on(", ").join_map(|part| part.split_on(" or ")).any(
			|part|
				match part {
					"all equipment" => is_gear(class)
					"weapon" => is_martial(class) or is_caster(class)
					"martial weapon" => is_martial(class)
					"caster weapon" => is_caster(class)
					"armour" => is_armour(class)
					"shields" => ["Bucklers", "Crest Shields", "Targes", "Tower Shields"]
						.contains(class)
					"parrying shields" => ["Bucklers", "Targes"].contains(class)
					"sword" => ["One Hand Swords", "Two Hand Swords"].contains(class)
					_ => find_meant(part) == Ok(class)
				},
		)

	## Whether a rune can call some gear this.
	is_gear_name : Str -> Bool
	is_gear_name = |name| kinds.any(|kind| is_named(name, kind.class))

	## Whether two kinds compete for the same slots. A bow needs both hands, but leaves room for
	## a quiver.
	compete : Str, Str -> Bool
	compete = |one, other| {
		shares_slot = slots_for(one).any(|slot| slots_for(other).contains(slot))
		fills_hands =
			(needs_both_hands(one) and is_held(other)) or (needs_both_hands(other) and is_held(one))
		is_bow_and_quiver =
			(one == "Bows" and other == "Quivers") or (one == "Quivers" and other == "Bows")
		shares_slot or (fills_hands and !is_bow_and_quiver)
	}

	## Every gear slot.
	all_slots : List(Kind.Slot)
	all_slots = kinds.join_map(|kind| slots_for(kind.class))

	## Every class the game copies, such as "Wands".
	all_classes : List(Str)
	all_classes = kinds.map(|kind| kind.class)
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

kinds : List({ class : Str, shown : Str, use : Use })
kinds = [
	{ class: "Amulets", shown: "AMULET", use: Jewellery([Amulet]) },
	{ class: "Belts", shown: "BELT", use: Jewellery([Belt]) },
	{ class: "Body Armours", shown: "BODY ARMOUR", use: Armour(BodyArmour) },
	{ class: "Boots", shown: "BOOTS", use: Armour(Boots) },
	{ class: "Bows", shown: "BOW", use: Martial(BothHands) },
	{ class: "Bucklers", shown: "BUCKLER", use: OffHand },
	{ class: "Charms", shown: "CHARM", use: NotGear },
	{ class: "Claws", shown: "CLAW", use: Martial(OneHand) },
	{ class: "Crest Shields", shown: "CREST SHIELD", use: OffHand },
	{ class: "Crossbows", shown: "CROSSBOW", use: Martial(BothHands) },
	{ class: "Daggers", shown: "DAGGER", use: Martial(OneHand) },
	{ class: "Flails", shown: "FLAIL", use: Martial(OneHand) },
	{ class: "Foci", shown: "FOCUS", use: OffHand },
	{ class: "Gloves", shown: "GLOVES", use: Armour(Gloves) },
	{ class: "Helmets", shown: "HELMET", use: Armour(Helmet) },
	{ class: "Jewels", shown: "JEWEL", use: NotGear },
	{ class: "Life Flasks", shown: "LIFE FLASK", use: Flask(LifeFlask) },
	{ class: "Mana Flasks", shown: "MANA FLASK", use: Flask(ManaFlask) },
	{ class: "One Hand Axes", shown: "ONE HAND AXE", use: Martial(OneHand) },
	{ class: "One Hand Maces", shown: "ONE HAND MACE", use: Martial(OneHand) },
	{ class: "One Hand Swords", shown: "ONE HAND SWORD", use: Martial(OneHand) },
	{ class: "Quarterstaves", shown: "QUARTERSTAFF", use: Martial(BothHands) },
	{ class: "Quivers", shown: "QUIVER", use: OffHand },
	{ class: "Rings", shown: "RING", use: Jewellery([LeftRing, RightRing]) },
	{ class: "Sceptres", shown: "SCEPTRE", use: OffHand },
	{ class: "Spears", shown: "SPEAR", use: Martial(OneHand) },
	{ class: "Staves", shown: "STAFF", use: Caster(BothHands) },
	{ class: "Talismans", shown: "TALISMAN", use: Martial(BothHands) },
	{ class: "Targes", shown: "TARGE", use: OffHand },
	{ class: "Tower Shields", shown: "TOWER SHIELD", use: OffHand },
	{ class: "Traps", shown: "TRAP", use: Martial(BothHands) },
	{ class: "Two Hand Axes", shown: "TWO HAND AXE", use: Martial(BothHands) },
	{ class: "Two Hand Maces", shown: "TWO HAND MACE", use: Martial(BothHands) },
	{ class: "Two Hand Swords", shown: "TWO HAND SWORD", use: Martial(BothHands) },
	{ class: "Wands", shown: "WAND", use: Caster(OneHand) },
]

use_of : Str -> Use
use_of = |class| kinds.find_first(|kind| kind.class == class).map_ok(|kind| kind.use) ?? NotGear

needs_both_hands : Str -> Bool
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

expect Kind.all_slots.all(|slot| Kind.Slot.named(slot.name()) == Ok(slot))
expect [LeftRing, OffHand, BodyArmour, ManaFlask].map(Kind.Slot.name) == [
	"left ring",
	"off hand",
	"body armour",
	"mana flask",
]
expect Kind.Slot.named("hat") == Err(UnknownSlot)

## The classes that a rune's effect is for, going by the words of version 1.0 of the game.
classes_named : Str -> List(Str)
classes_named = |gear| kinds.map(|kind| kind.class).keep_if(|class| Kind.is_named(gear, class))

expect classes_named("Wand Or Staff") == ["Staves", "Wands"]
expect classes_named("Caster Weapon") == ["Staves", "Wands"]
expect classes_named("Armour") == ["Body Armours", "Boots", "Gloves", "Helmets"]
expect classes_named("Shields") == ["Bucklers", "Crest Shields", "Targes", "Tower Shields"]
expect classes_named("Crossbow, Bow or Spear") == ["Bows", "Crossbows", "Spears"]
expect classes_named("One Hand Mace, Two Hand Mace or Talisman") == [
	"One Hand Maces",
	"Talismans",
	"Two Hand Maces",
]
expect ["Sceptres", "Body Armours", "Foci", "Staves", "Quarterstaves"].all(
	|gear| classes_named(gear) == [gear],
)
expect Kind.is_named("Weapon", "Bows")
expect Kind.is_named("Weapon", "Wands")
expect !Kind.is_named("Weapon", "Sceptres")
expect ["Stack Size", "Requires", "Limited to", "Bonded"].all(|name| !Kind.is_gear_name(name))

expect ["Wands", "Sceptres", "Rings"].map(Kind.is_held) == [True, True, False]
expect Kind.compete("Staves", "Bucklers")
expect ["Tower Shields", "Crest Shields", "Targes"].all(
	|class| Kind.compete(class, "Two Hand Maces") and Kind.compete(class, "Bucklers"),
)
expect Kind.compete("Foci", "Sceptres")
expect !Kind.compete("Wands", "Sceptres")
expect !Kind.compete("Bows", "Quivers")
expect Kind.compete("Quarterstaves", "Quivers")
expect !Kind.compete("Staves", "Rings")
expect !Kind.compete("Jewels", "Jewels")
expect Kind.is_class("Body Armours")
expect !Kind.is_class("Body Armour")

# The game has no class for every shield, so a filter can't use one.
expect !Kind.is_class("Shields")
expect {
	names = ["Helmet", "wands", "BODY ARMOUR", "Quarterstaff", "One Hand Sword"]
	names.map(Kind.find_meant) == [
		Ok("Helmets"),
		Ok("Wands"),
		Ok("Body Armours"),
		Ok("Quarterstaves"),
		Ok("One Hand Swords"),
	]
}
expect Kind.find_meant("Hat") == Err(NotFound)
