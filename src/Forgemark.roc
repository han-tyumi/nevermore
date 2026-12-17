import Item
import Kind
import Reach
import Verdict

## Advice on forgemarks, which change a modifier when the item is reforged. That can be done once for
## each item, and the new modifier can't be changed.
Forgemark := [].{

	## What happens to the modifier that's picked. It goes up a tier, or a random one takes its place.
	Effect : [Upgrades, Swaps]

	## What something that leaves a forgemark does, as its own text says it, and the kinds of item it
	## goes on, such as "weapon or quiver".
	Material : { effect : Effect, goes_on : Str, highest_item_level : Try(U64, [AnyLevel]) }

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

	## The best use of a material on some worn gear, or what to keep it for.
	advise : Material, { worn : List(Item), level : U64 }, Verdict.Profile -> { target : Try(Item, [NoneFits]), action : Str, reason : Str }
	advise = |{ effect, goes_on, highest_item_level }, { worn, level }, profile| {
		highest = highest_item_level.ok_or(Verdict.unknown_level)
		fits = |item| item.rarity == "Rare" and !(item.is_corrupted) and !(item.is_fractured) and item.lowest_item_level <= highest and goes_on_class(goes_on, item.class) and Verdict.suits(item, profile)
		fitting = worn.keep_if(fits)
		best = match effect {
			Upgrades => best_to_upgrade(fitting, profile)
			Swaps => best_to_swap(fitting, profile)
		}
		match (best, highest_item_level) {
			(Ok({ item, modifier }), _) => {
				why = match effect {
					Upgrades => "Mark its ${modifier}. Reforging raises that a tier."
					Swaps => "Mark its ${modifier}, which this build has no use for. Reforging swaps it for a random one."
				}
				{ target: Ok(item), action: "Use it", reason: "${why} An item can only be reforged once, so look again before you pick." }
			}
			(Err(NoneFits), Ok(limit)) if level > limit and level != Verdict.unknown_level => { target: Err(NoneFits), action: "Your call", reason: "${purpose(effect)} It only works up to item level ${limit.to_str()}, and what you find by now is likely higher." }
			(Err(NoneFits), _) => {
				wanted = match effect {
					Upgrades => "a stat this build wants"
					Swaps => "two good stats and one to lose"
				}
				limit = highest_item_level.map_ok(|highest_level| ", up to item level ${highest_level.to_str()}").ok_or("")
				{ target: Err(NoneFits), action: "Stash", reason: "${purpose(effect)} Keep it for a yellow ${goes_on} with ${wanted}${limit}." }
			}
		}
	}

	## Which of the modifiers the game lets you pick to mark. The item comes with the score of what's
	## worn in its place.
	pick : { effect : [Upgrades, Swaps, Unknown], choices : List(Str), worn_score : Dec }, Item, Verdict.Profile -> { action : Str, reason : Str }
	pick = |{ effect, choices, worn_score }, item, profile| {
		modifiers = choices.map(Item.without_ranges)
		most_wanted = best_to_upgrade([{ ..item, modifiers }], profile)
		to_lose = safest_to_lose(modifiers, item, profile)
		choice = match (effect, most_wanted, to_lose) {
			(Upgrades, Ok({ modifier, .. }), _) => Ok({ modifier, why: "It's worth the most to this build." })
			(Swaps, _, Ok({ modifier, may_take_another })) => Ok({ modifier, why: if (may_take_another) "This build has no use for it. If it shares its tier with the line above or below, they go together." else "This build has no use for it." })
			_ => Err(NoneFits)
		}
		score = Verdict.score(item, profile)
		shown = |number| number.to_str().drop_suffix(".0")
		warning = if !(Verdict.suits(item, profile)) {
			Ok({ problem: "This build doesn't use it", scores: "" })
		} else if score < worn_score {
			Ok({ problem: "It's worse than yours", scores: "Score ${shown(score)}, yours ${shown(worn_score)}. " })
		} else {
			Err(NoneNeeded)
		}
		match (choice, warning) {
			(Ok({ modifier, .. }), Ok({ problem, scores })) => { action: problem, reason: "${scores}An item can only be reforged once. If you still want to, pick ${modifier}." }
			(Ok({ modifier, why }), Err(NoneNeeded)) => { action: "Pick this", reason: "${modifier}. ${why}" }
			(Err(NoneFits), Ok({ problem, scores })) => { action: problem, reason: "${scores}Go back and use this on another item." }
			(Err(NoneFits), Err(NoneNeeded)) =>
				match effect {
					Upgrades => { action: "Don't pick one", reason: "This build has no use for any of these. Go back and use this on another item." }
					Swaps => { action: "Don't pick one", reason: "This build wants all of these. Go back and use this on another item." }
					Unknown => { action: "Your call", reason: "I don't know what happens to the one you pick.${most_wanted.map_ok(|{ modifier, .. }| " This build wants ${modifier} most.").ok_or("")}" }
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

purpose : Forgemark.Effect -> Str
purpose = |effect|
	match effect {
		Upgrades => "It raises one modifier a tier when you reforge the item."
		Swaps => "It swaps one modifier for a random one when you reforge the item."
	}

## The modifier that's worth the most, out of those on some items.
best_to_upgrade : List(Item), Verdict.Profile -> Try({ item : Item, modifier : Str }, [NoneFits])
best_to_upgrade = |items, profile| {
	var $best = { worth: 0, found: Err(NoneFits) }
	for item in items {
		for modifier in item.modifiers {
			worth = Verdict.worth_of(modifier, item, profile)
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
		.sort_by(|item| 20 - Verdict.count_good_stats(item, profile).to_i64_wrap())
		.map(|item| safest_to_lose(item.modifiers, item, profile).map_ok(|{ modifier, .. }| { item, modifier }))
		.keep_oks(|found| found)
		.first()
		.map_err(|_| NoneFits)

## A modifier this build has no use for. One modifier can have two lines, so a line that's next to a
## wanted one might take it along.
safest_to_lose : List(Str), Item, Verdict.Profile -> Try({ modifier : Str, may_take_another : Bool }, [NoneFits])
safest_to_lose = |modifiers, item, profile| {
	is_wanted = |modifier| Verdict.worth_of(modifier, item, profile) > 0
	before = [""].concat(modifiers)
	after = modifiers.drop_first(1).append("")
	useless = modifiers
		.map_with_index(|modifier, index| { modifier, may_take_another: [before, after].any(|others| is_wanted(others.get(index).ok_or(""))) })
		.drop_if(|{ modifier, .. }| is_wanted(modifier))
	first = useless.first() ? |_| NoneFits
	Ok(useless.find_first(|{ may_take_another, .. }| !(may_take_another)).ok_or(first))
}

test_profile : Verdict.Profile
test_profile = {
	slots: ["Wands", "Belts", "Gloves"].map(|class| { class, needs_energy_shield: False }),
	granted_skills: [],
	energy_shield_weight: 0.5,
	pure_energy_shield_after_level: Err(NotSet),
	weights: [{ stat: "#% increased Spell Damage", weight: 1 }, { stat: "#% increased Cast Speed", weight: 5 }, { stat: "+# to maximum Life", weight: 1 }],
	skills: [],
	plan: Reach.no_plan,
	play: { sources: [], stages: [] },
}

test_item : Str -> Item
test_item = |text|
	match Item.parse("Item Class: ${text}") {
		Ok(item) => item
		Err(NotAnItem) => crash "This should be an item"
	}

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

advice_for : Forgemark.Material, List(Item), { level : U64 } -> Str
advice_for = |material, worn, { level }| {
	{ target, action, reason } = Forgemark.advise(material, { worn, level }, test_profile)
	"${action} ${target.map_ok(|item| item.name).ok_or("nothing")}: ${reason.split_first(". ").map_ok(|parts| parts.before).ok_or(reason)}"
}

# The modifier that's worth the most counts, out of the ones on the right kind of item.
expect advice_for(upgrading("weapon or quiver"), [better_belt, wand], { level: 9 }) == "Use it Doom Song: Mark its 9% increased Cast Speed"
expect advice_for(upgrading("armour or belt"), [better_belt, wand], { level: 9 }) == "Use it Doom Lash: Mark its +50 to maximum Life"

# These can't be marked, or aren't worth it.
expect [
	test_item(wand.text.replace_first("Item Class: ", "").replace_first("Rare", "Magic")),
	test_item("${wand.text.replace_first("Item Class: ", "")}\n+2 to Level of all Spell Skills (fractured)"),
	test_item("${wand.text.replace_first("Item Class: ", "")}\nCorrupted"),
	test_item("${wand.text.replace_first("Item Class: ", "")}\nItem Level: 36"),
	test_item(wand.text.replace_first("Item Class: Wands", "Bows")),
].all(|item| Forgemark.advise(upgrading("weapon or quiver"), { worn: [item], level: 9 }, test_profile).action == "Stash")
expect Forgemark.advise(upgrading("weapon or quiver"), { worn: [], level: 9 }, test_profile).reason == "It raises one modifier a tier when you reforge the item. Keep it for a yellow weapon or quiver with a stat this build wants, up to item level 35."

# Past its limit, there's little left to keep it for.
expect [36, Verdict.unknown_level].map(|level| Forgemark.advise(upgrading("jewel"), { worn: [], level }, test_profile).action) == ["Your call", "Stash"]

swapping : Forgemark.Material
swapping = { effect: Swaps, goes_on: "weapon or quiver", highest_item_level: Err(AnyLevel) }

expect advice_for(swapping, [wand], { level: 40 }) == "Use it Doom Song: Mark its Gain 6 Life per Enemy Killed, which this build has no use for"
expect advice_for(swapping, [test_item("Wands\nRarity: Rare\nDoom Song\nBone Wand\n--------\n20% increased Spell Damage\n+5 to Strength")], { level: 40 }).starts_with("Stash")

picked : [Upgrades, Swaps, Unknown], List(Str), Dec -> { action : Str, reason : Str }
picked = |effect, choices, worn_score| Forgemark.pick({ effect, choices, worn_score }, wand, test_profile)

expect picked(Upgrades, ["20(15-25)% increased Spell Damage", "9(8-12)% increased Cast Speed"], 0) == { action: "Pick this", reason: "9% increased Cast Speed. It's worth the most to this build." }
expect picked(Upgrades, ["+5(4-6) to Strength"], 0).action == "Don't pick one"
expect picked(Upgrades, ["20% increased Spell Damage"], 90) == { action: "It's worse than yours", reason: "Score 65, yours 90. An item can only be reforged once. If you still want to, pick 20% increased Spell Damage." }

# A line next to a wanted one could be part of the same modifier, so one further away is better.
expect picked(Swaps, ["5% increased Light Radius", "9% increased Cast Speed", "+5 to Strength", "Gain 6 Life per Enemy Killed"], 0).reason == "Gain 6 Life per Enemy Killed. This build has no use for it."
expect picked(Swaps, ["9% increased Cast Speed", "5% increased Light Radius"], 0).reason == "5% increased Light Radius. This build has no use for it. If it shares its tier with the line above or below, they go together."
expect picked(Unknown, ["9% increased Cast Speed"], 0) == { action: "Your call", reason: "I don't know what happens to the one you pick. This build wants 9% increased Cast Speed most." }

# Energy shield has no weight of its own on armour, where it's part of the item's.
expect {
	gloves = test_item("Gloves\nRarity: Rare\nDoom Grip\nGloves\n--------\nEnergy Shield: 30\n50% increased Energy Shield\n+5 to Strength")
	Forgemark.pick({ effect: Swaps, choices: gloves.modifiers, worn_score: 0 }, gloves, test_profile).reason.starts_with("+5 to Strength.")
}
