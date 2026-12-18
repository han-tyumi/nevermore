import Fixture
import Item
import Kind
import Verdict

## Advice on forgemarks, which change a modifier when the item is reforged. That can be done once
## for each item, and the new modifier can't be changed.
Forgemark :: [].{

	## What happens to the modifier that's picked. It goes up a tier, or a random one takes its
	## place.
	Effect : [Upgrades, Swaps]

	## What the window for picking a modifier says happens to the one picked, if it says.
	PickEffect : [Upgrades, Swaps, Unknown]

	## What something that leaves a forgemark does, as its own text says it, and the kinds of item
	## it goes on, such as "weapon or quiver".
	Material : { effect : Effect, goes_on : Str, highest_item_level : Try(U64, [AnyLevel]) }

	## What a forgemark material does, read from its text. Any other item isn't one.
	material : Item -> Try(Material, [NotAMaterial])
	material = |item| {
		text = item.text.with_ascii_lowercased().replace_each("\n", " ")
		effect = if text.contains("upgrading forgemark to a modifier") {
			Upgrades
		} else if text.contains("forgemark in place of a modifier") {
			Swaps
		} else {
			return Err(NotAMaterial)
		}
		goes_on = places.find_first(|place| text.contains(" ${place.kinds}")) ? |_| NotAMaterial
		level = item.text.split_on("\n").find_first(|line| line.with_ascii_lowercased().starts_with(level_limit))
		highest_item_level = level.map_ok(|line| Item.stat_of(line).value.to_u64_wrap()).map_err(|_| AnyLevel)
		Ok({ effect, goes_on: goes_on.kinds, highest_item_level })
	}

	## Why to use a material on an item or what to keep it for, for `Cards` to word.
	Reason : [
		Mark({ effect : Effect, modifier : Str }),
		PastLimit({ effect : Effect, limit : U64 }),
		KeepFor({ effect : Effect, goes_on : Str, limit : Try(U64, [AnyLevel]) }),
	]

	## The best use of a material on some worn gear, or what to keep it for.
	advise : Material, { worn : List(Item), level : U64, profile : Verdict.Profile } -> { target : Try(Item, [NoneFits]), action : Verdict.Action, reason : Reason }
	advise = |{ effect, goes_on, highest_item_level }, { worn, level, profile }| {
		highest = highest_item_level ?? Verdict.unknown_level
		fits = |item| item.rarity == Rare and !item.is_corrupted and !item.is_fractured and item.lowest_item_level <= highest and goes_on_class(goes_on, item.class) and Verdict.suits(item, profile)
		fitting = worn.keep_if(fits)
		best = match effect {
			Upgrades => best_to_upgrade(fitting, profile)
			Swaps => best_to_swap(fitting, profile)
		}
		match (best, highest_item_level) {
			(Ok({ item, modifier }), _) => { target: Ok(item), action: UseIt, reason: Mark({ effect, modifier }) }
			(Err(NoneFits), Ok(limit)) if level > limit and level != Verdict.unknown_level => { target: Err(NoneFits), action: YourCall, reason: PastLimit({ effect, limit }) }
			(Err(NoneFits), _) => { target: Err(NoneFits), action: Stash, reason: KeepFor({ effect, goes_on, limit: highest_item_level }) }
		}
	}

	## An item's score and that of what's worn in its place.
	Scores : Try({ score : Dec, worn_score : Dec }, [NotShown])

	## Why to pick a modifier or none, for `Cards` to word.
	PickReason : [
		Pick({ modifier : Str, why : [MostWorth, Useless({ may_take_another : Bool })] }),
		PickAnyway({ modifier : Str, scores : Scores }),
		UseElsewhere(Scores),
		NoUseForAny,
		WantsAll,
		UnknownEffect({ most_wanted : Try(Str, [NoneFits]) }),
	]

	## Which of the modifiers the game lets you pick to mark. The item comes with the score of
	## what's worn in its place.
	pick : Item, { effect : PickEffect, choices : List(Str), worn_score : Dec, profile : Verdict.Profile } -> { action : Verdict.Action, reason : PickReason }
	pick = |item, { effect, choices, worn_score, profile }| {
		modifiers = choices.map(Item.without_ranges)
		most_wanted = best_to_upgrade([{ ..item, modifiers }], profile)
		to_lose = safest_to_lose(modifiers, { item, profile })
		choice = match (effect, most_wanted, to_lose) {
			(Upgrades, Ok({ modifier, .. }), _) => Ok({ modifier, why: MostWorth })
			(Swaps, _, Ok({ modifier, may_take_another })) => Ok({ modifier, why: Useless({ may_take_another: may_take_another }) })
			_ => Err(NoneFits)
		}
		score = Verdict.score(item, profile)
		warning = if !Verdict.suits(item, profile) {
			Ok({ problem: NotForThisBuild, scores: Err(NotShown) })
		} else if score < worn_score {
			Ok({ problem: WorseThanYours, scores: Ok({ score, worn_score }) })
		} else {
			Err(NoneNeeded)
		}
		match (choice, warning) {
			(Ok({ modifier, .. }), Ok({ problem, scores })) => { action: problem, reason: PickAnyway({ modifier, scores }) }
			(Ok({ modifier, why }), Err(NoneNeeded)) => { action: PickThis, reason: Pick({ modifier, why }) }
			(Err(NoneFits), Ok({ problem, scores })) => { action: problem, reason: UseElsewhere(scores) }
			(Err(NoneFits), Err(NoneNeeded)) =>
				match effect {
					Upgrades => { action: DontPickOne, reason: NoUseForAny }
					Swaps => { action: DontPickOne, reason: WantsAll }
					Unknown => { action: YourCall, reason: UnknownEffect({ most_wanted: most_wanted.map_ok(|{ modifier, .. }| modifier) }) }
				}
		}
	}
}

level_limit : Str
level_limit = "maximum item level"

## Shields, foci, bucklers and sceptres are left out, because it isn't known whether they count.
places : List({ kinds : Str, takes : (Str -> Bool) })
places = [
	{ kinds: "weapon or quiver", takes: |class| Kind.is_martial(class) or Kind.is_caster(class) or class == "Quivers" },
	{ kinds: "armour or belt", takes: |class| Kind.is_armour(class) or class == "Belts" },
	{ kinds: "amulet or ring", takes: |class| class == "Amulets" or class == "Rings" },
	{ kinds: "jewel", takes: |class| class == "Jewels" },
]

goes_on_class : Str, Str -> Bool
goes_on_class = |kinds, class| places.any(|place| place.kinds == kinds and (place.takes)(class))

## The modifier that's worth the most, out of those on some items.
best_to_upgrade : List(Item), Verdict.Profile -> Try({ item : Item, modifier : Str }, [NoneFits])
best_to_upgrade = |items, profile| {
	var $best = { worth: 0, found: Err(NoneFits) }
	for item in items {
		for modifier in item.modifiers {
			worth = Verdict.worth_of(modifier, { item, profile })
			if worth > $best.worth {
				$best = { worth, found: Ok({ item, modifier }) }
			}
		}
	}
	$best.found
}

## A modifier to lose from the item that's most worth keeping.
best_to_swap : List(Item), Verdict.Profile -> Try({ item : Item, modifier : Str }, [NoneFits])
best_to_swap = |items, profile|
	items
		.keep_if(|item| Verdict.is_keeper(item, profile))
		.sort_by_reversed(|item| Verdict.count_good_stats(item, profile))
		.keep_oks(|item| safest_to_lose(item.modifiers, { item, profile }).map_ok(|{ modifier, .. }| { item, modifier }))
		.first()
		.map_err(|_| NoneFits)

## A modifier this build has no use for. One modifier can have two lines, so a line that's next to a
## wanted one might take it along.
safest_to_lose : List(Str), { item : Item, profile : Verdict.Profile } -> Try({ modifier : Str, may_take_another : Bool }, [NoneFits])
safest_to_lose = |modifiers, { item, profile }| {
	is_wanted = |modifier| Verdict.worth_of(modifier, { item, profile }) > 0
	before = [""].concat(modifiers)
	after = modifiers.drop_first(1).append("")
	useless = modifiers
		.map_with_index(|modifier, index| { modifier, may_take_another: [before, after].any(|others| others.get(index).map_ok(is_wanted) ?? False) })
		.drop_if(|{ modifier, .. }| is_wanted(modifier))
	first = useless.first() ? |_| NoneFits
	Ok(useless.find_first(|{ may_take_another, .. }| !may_take_another) ?? first)
}

test_profile : Verdict.Profile
test_profile = {
	..Fixture.profile,
	slots: ["Wands", "Belts", "Gloves"].map(|class| { class, needs_energy_shield: False }),
	energy_shield_weight: 0.5,
	weights: [{ stat: "#% increased Spell Damage", weight: 1 }, { stat: "#% increased Cast Speed", weight: 5 }, { stat: "+# to maximum Life", weight: 1 }],
}

test_item : Str -> Item
test_item = |text| Fixture.item("Item Class: ${text}")

## A stack of something, with what its tooltip says it does.
stack : Str -> Item
stack = |text| test_item("Stackable Currency\nRarity: Currency\nThing\n--------\nStack Size: 1/20\n--------\n${text}")

# The screen breaks a sentence over several lines, and copied text doesn't.
expect Forgemark.material(stack("Maximum Item Level: 35\nApply an Upgrading Forgemark to a Modifier of Your Choice\non a Weapon or Quiver, Allowing You to Upgrade the Tier of")) == Ok({ effect: Upgrades, goes_on: "weapon or quiver", highest_item_level: Ok(35) })
expect ["a Forgemark in place of a modifier of your choice on an Armour or Belt", "a Greater Forgemark in place of a modifier of your choice on an Amulet or Ring", "a Perfect Forgemark in place of a modifier of your choice on a Jewel"].map(|text| Forgemark.material(stack("Applies ${text}"))) == ["armour or belt", "amulet or ring", "jewel"].map(|goes_on| Ok({ effect: Swaps, goes_on, highest_item_level: Err(AnyLevel) }))
expect Forgemark.material(stack("Upgrades a Magic item to a Rare item, adding 1 modifier")) == Err(NotAMaterial)

wand : Item
wand = test_item("Wands\nRarity: Rare\nDoom Song\nBone Wand\n--------\nRequires: Level 12\n20% increased Spell Damage\n9% increased Cast Speed\nGain 6 Life per Enemy Killed")

better_belt : Item
better_belt = test_item("Belts\nRarity: Rare\nDoom Lash\nBelt\n--------\n+90 to maximum Life (implicit)\n+50 to maximum Life")

upgrading : Str -> Forgemark.Material
upgrading = |goes_on| { effect: Upgrades, goes_on, highest_item_level: Ok(35) }

advice_for : Forgemark.Material, List(Item), { level : U64 } -> (Verdict.Action, Str, Forgemark.Reason)
advice_for = |material, worn, { level }| {
	{ target, action, reason } = Forgemark.advise(material, { worn, level, profile: test_profile })
	(action, target.map_ok(|item| item.name) ?? "nothing", reason)
}

# The modifier that's worth the most counts, out of the ones on the right kind of item.
expect advice_for(upgrading("weapon or quiver"), [better_belt, wand], { level: 9 }) == (UseIt, "Doom Song", Mark({ effect: Upgrades, modifier: "9% increased Cast Speed" }))
expect advice_for(upgrading("armour or belt"), [better_belt, wand], { level: 9 }) == (UseIt, "Doom Lash", Mark({ effect: Upgrades, modifier: "+50 to maximum Life" }))

# These can't be marked, or aren't worth it.
expect [
	test_item(wand.text.replace_first("Item Class: ", "").replace_first("Rare", "Magic")),
	test_item("${wand.text.replace_first("Item Class: ", "")}\n+2 to Level of all Spell Skills (fractured)"),
	test_item("${wand.text.replace_first("Item Class: ", "")}\nCorrupted"),
	test_item("${wand.text.replace_first("Item Class: ", "")}\nItem Level: 36"),
	test_item(wand.text.replace_first("Item Class: Wands", "Bows")),
].all(|item| Forgemark.advise(upgrading("weapon or quiver"), { worn: [item], level: 9, profile: test_profile }).action == Stash)
expect Forgemark.advise(upgrading("weapon or quiver"), { worn: [], level: 9, profile: test_profile }).reason == KeepFor({ effect: Upgrades, goes_on: "weapon or quiver", limit: Ok(35) })

# Past its limit, there's little left to keep it for.
expect [36, Verdict.unknown_level].map(|level| Forgemark.advise(upgrading("jewel"), { worn: [], level, profile: test_profile }).action) == [YourCall, Stash]

swapping : Forgemark.Material
swapping = { effect: Swaps, goes_on: "weapon or quiver", highest_item_level: Err(AnyLevel) }

expect advice_for(swapping, [wand], { level: 40 }) == (UseIt, "Doom Song", Mark({ effect: Swaps, modifier: "Gain 6 Life per Enemy Killed" }))
expect advice_for(swapping, [test_item("Wands\nRarity: Rare\nDoom Song\nBone Wand\n--------\n20% increased Spell Damage\n+5 to Strength")], { level: 40 }).0 == Stash

picked : Forgemark.PickEffect, { choices : List(Str), worn_score : Dec } -> { action : Verdict.Action, reason : Forgemark.PickReason }
picked = |effect, { choices, worn_score }| Forgemark.pick(wand, { effect, choices, worn_score, profile: test_profile })

expect picked(Upgrades, { choices: ["20(15-25)% increased Spell Damage", "9(8-12)% increased Cast Speed"], worn_score: 0 }) == { action: PickThis, reason: Pick({ modifier: "9% increased Cast Speed", why: MostWorth }) }
expect picked(Upgrades, { choices: ["+5(4-6) to Strength"], worn_score: 0 }).action == DontPickOne
expect picked(Upgrades, { choices: ["20% increased Spell Damage"], worn_score: 90 }) == { action: WorseThanYours, reason: PickAnyway({ modifier: "20% increased Spell Damage", scores: Ok({ score: 65, worn_score: 90 }) }) }

# A line next to a wanted one could be part of the same modifier, so one further away is better.
expect picked(Swaps, { choices: ["5% increased Light Radius", "9% increased Cast Speed", "+5 to Strength", "Gain 6 Life per Enemy Killed"], worn_score: 0 }).reason == Pick({ modifier: "Gain 6 Life per Enemy Killed", why: Useless({ may_take_another: False }) })
expect picked(Swaps, { choices: ["9% increased Cast Speed", "5% increased Light Radius"], worn_score: 0 }).reason == Pick({ modifier: "5% increased Light Radius", why: Useless({ may_take_another: True }) })
expect picked(Unknown, { choices: ["9% increased Cast Speed"], worn_score: 0 }) == { action: YourCall, reason: UnknownEffect({ most_wanted: Ok("9% increased Cast Speed") }) }

# Energy shield has no weight of its own on armour, where it's part of the item's.
expect {
	gloves = test_item("Gloves\nRarity: Rare\nDoom Grip\nGloves\n--------\nEnergy Shield: 30\n50% increased Energy Shield\n+5 to Strength")
	Forgemark.pick(gloves, { effect: Swaps, choices: gloves.modifiers, worn_score: 0, profile: test_profile }).reason == Pick({ modifier: "+5 to Strength", why: Useless({ may_take_another: True }) })
}
