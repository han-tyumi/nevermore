import Item
import Kind
import Next
import Reach
import Upgrade
import Verdict
import Worn

## Decides whether to buy a random item, which doesn't show its stats before it's bought. How likely a
## good one is isn't known, so this only goes by how little there is to lose.
Gamble := [].{

	## The gear is what's worn and what's in the bag. An empty slot only counts as one when it can be
	## seen.
	Known : { gear : Upgrade.Known, gold : Try(U64, [Unclear]), unsure_of : List(Str), seen_slots : List(Str) }

	## Whether a random item of some class is worth its price.
	advise : Str, Try(U64, [Unclear]), { known : Known, profile : Verdict.Profile } -> { action : Str, reason : Str }
	advise = |class, price, { known, profile }|
		match look_at_slot(class, known, profile) {
			NotUsed => { action: "Don't buy", reason: "This build doesn't use it." }
			NeedsSkill(skill) => { action: "Don't buy", reason: "This build wants one with ${skill}, and a random one can come with another skill." }
			HasBetter => { action: "Don't buy", reason: "There's a better one in your bag." }
			WearsUnique => { action: "Your call", reason: "I can't compare it with the unique item you're wearing there." }
			Unsure => { action: "Can't tell yet", reason: "Point at what you're wearing there first, so I can compare." }
			Good(count) => { action: "Don't buy", reason: "What you're wearing there already has ${count.to_str()} good stats." }
			Weak(weak) =>
				match (price, known.gold) {
					(Ok(cost), Ok(owned)) if cost > Upgrade.gold_to_risk(owned) => { action: "Don't buy yet", reason: "It could help, but it's too much gold to risk. Wait until you have ${Upgrade.gold_needed_to_risk(cost).to_str()}." }
					(Ok(_), Ok(owned)) =>
						match Gamble.best(known, profile) {
							Ok(first) if rank(first) < rank(weak) => { action: "Try another first", reason: "Look at ${Gamble.a_random(first.class)} first. If that costs more than ${Upgrade.gold_to_risk(owned).to_str()} gold, this one is worth a try." }
							_ => { action: if (weak.needs_energy_shield) "Only for Intelligence" else "Worth a try", reason: Gamble.reason_for(weak) }
						}
					_ => { action: "Look again", reason: "I couldn't read the price or your gold." }
				}
		}

	## A kind of item that a random one could well be better than, and how many good stats the worn one
	## has.
	Weak : { class : Str, good_stats : Try(U64, [EmptySlot]), needs_energy_shield : Bool }

	## The kind that's worth a try before any other, if its price is right.
	best : Known, Verdict.Profile -> Try(Weak, [NoneWeak])
	best = |known, profile|
		profile.slots
			.keep_oks(
				|{ class, .. }|
					match look_at_slot(class, known, profile) {
						Weak(weak) => Ok(weak)
						_ => Err(NotWeak)
					},
			)
			.sort_by(rank)
			.first()
			.map_err(|_| NoneWeak)

	reason_for : Weak -> Str
	reason_for = |{ good_stats, needs_energy_shield, .. }| {
		slot = match good_stats {
			Err(EmptySlot) => "You have an empty slot for it."
			Ok(0) => "What you're wearing there has no good stats."
			Ok(_) => "What you're wearing there has just one good stat."
		}
		if (needs_energy_shield) "${slot} The one for just Intelligence has the energy shield this build needs." else slot
	}

	## Such as "a random belt" or "random boots".
	a_random : Str -> Str
	a_random = |class| {
		called = Kind.called(class)
		"${if (class.caseless_ascii_equals(called)) "" else "a "}random ${called}"
	}
}

## With more good stats than this, what's worn is hard to beat.
most_good_stats : U64
most_good_stats = 1

look_at_slot : Str, Gamble.Known, Verdict.Profile -> [NotUsed, NeedsSkill(Str), HasBetter, WearsUnique, Unsure, Good(U64), Weak(Gamble.Weak)]
look_at_slot = |class, { gear, unsure_of, seen_slots, .. }, profile|
	match (profile.slots.find_first(|slot| slot.class == class), random_item(class)) {
		(Ok({ needs_energy_shield, .. }), Ok(item)) if Kind.is_gear(class) and !(Kind.is_flask(class)) => {
			replaced = Worn.replaced_by(gear.worn, item, profile)
			good_stats = replaced.map(|worn| Verdict.count_good_stats(worn, profile)).sum()
			weak = { class, good_stats: if (replaced.is_empty()) Err(EmptySlot) else Ok(good_stats), needs_energy_shield }
			match needed_skill(class, replaced, profile) {
				Ok(skill) => NeedsSkill(skill)
				_ if Upgrade.replacements(gear, profile).any(|other| Kind.compete(other.class, class)) => HasBetter
				_ if Next.is_unsure(item, unsure_of) => Unsure
				_ if replaced.is_empty() and !(Kind.slots_for(class).all(|slot| seen_slots.contains(slot))) => Unsure
				_ if replaced.any(|worn| worn.rarity == "Unique") => WearsUnique
				_ if good_stats > most_good_stats => Good(good_stats)
				_ => Weak(weak)
			}
		}
		_ => NotUsed
	}

## The skill that this kind of item has to come with, or that the worn one does. Which skill a random
## one has is up to chance.
needed_skill : Str, List(Item), Verdict.Profile -> Try(Str, [NoneNeeded])
needed_skill = |class, replaced, profile| {
	wanted = profile.granted_skills.find_first(|entry| entry.class == class).map_ok(|entry| entry.skill)
	from_worn = replaced
		.find_first(|item| Verdict.worth_of(item.granted_skill, item, profile) > 0)
		.map_ok(|item| Item.stat_of(item.granted_skill).pattern.drop_prefix("Level # "))
	match (wanted, from_worn) {
		(Ok(skill), _) | (_, Ok(skill)) => Ok(skill)
		_ => Err(NoneNeeded)
	}
}

## Stands in for the item that would be bought.
random_item : Str -> Try(Item, [NotAnItem])
random_item = |class| Item.parse("Item Class: ${class}\nRarity: Normal\nRandom ${Kind.called(class)}")

## Jewellery costs several times as much as the rest, so it comes last. Then the fewer good stats, the
## better.
rank : Gamble.Weak -> U64
rank = |{ class, good_stats, .. }| {
	stats_to_beat = good_stats.map_ok(|count| count + 1).ok_or(0)
	if (Kind.is_jewellery(class)) 100 + stats_to_beat else stats_to_beat
}

test_profile : Verdict.Profile
test_profile = {
	slots: ["Wands", "Sceptres", "Boots", "Belts", "Rings", "Amulets", "Charms", "Life Flasks"].map(|class| { class, needs_energy_shield: False }).append({ class: "Gloves", needs_energy_shield: True }),
	granted_skills: [{ class: "Sceptres", skill: "Skeletal Warrior", bases: [] }],
	energy_shield_weight: 0.3,
	pure_energy_shield_after_level: Err(NotSet),
	weights: [{ stat: "+# to maximum Life", weight: 1 }, { stat: "+# to maximum Mana", weight: 1 }, { stat: "Level # Bone Blast", weight: 15 }],
	skills: [],
	plan: Reach.no_plan,
}

## Something worn, with this many good stats.
worn_with : Str, U64 -> Str
worn_with = |class, good_stats| {
	stats = ["+5 to maximum Life", "+6 to maximum Mana"].take_first(good_stats).append("5% increased Light Radius") |> Str.join_with("\n")
	"Item Class: ${class}\nRarity: Magic\nThing\n--------\n${stats}"
}

all_good = ["Wands", "Sceptres", "Boots", "Belts", "Rings", "Rings", "Amulets", "Gloves"].map(|class| worn_with(class, 2))

## What's worn instead of the gear with two good stats, next to some gold.
known_with : List(Str), { instead_of : List(Str), gold : U64 } -> Gamble.Known
known_with = |others, { instead_of, gold }| {
	kept = all_good.keep_oks(Item.parse).drop_if(|item| instead_of.contains(item.class))
	{ gear: { worn: kept.concat(others.keep_oks(Item.parse)), found: [], level: 10, can_salvage: False, orbs: Verdict.no_orbs }, gold: Ok(gold), unsure_of: [], seen_slots: Kind.all_slots }
}

action_for : Str, U64, Gamble.Known -> Str
action_for = |class, price, known| Gamble.advise(class, Ok(price), { known, profile: test_profile }).action

best_class : Gamble.Known -> Str
best_class = |known| Gamble.best(known, test_profile).map_ok(|weak| weak.class).ok_or("")

# It takes a slot with one good stat at most, and a quarter of the gold at most.
expect [0, 1, 2].map(|good_stats| action_for("Boots", 500, known_with([worn_with("Boots", good_stats)], { instead_of: ["Boots"], gold: 2000 }))) == ["Worth a try", "Worth a try", "Don't buy"]
expect {
	known = known_with([], { instead_of: ["Boots"], gold: 2175 })
	[543, 544].map(|price| action_for("Boots", price, known)) == ["Worth a try", "Don't buy yet"]
		and Gamble.advise("Boots", Ok(635), { known, profile: test_profile }).reason == "It could help, but it's too much gold to risk. Wait until you have 2540."
		and Gamble.advise("Boots", Err(Unclear), { known, profile: test_profile }).action == "Look again"
}

# Nothing is bought for a slot the build has no use for, or that isn't sold here.
expect ["Bows", "Charms", "Life Flasks"].map(|class| action_for(class, 1, known_with([], { instead_of: [], gold: 2000 }))) == ["Don't buy", "Don't buy", "Don't buy"]
expect best_class(known_with([], { instead_of: [], gold: 2000 })) == ""

# A random sceptre or wand can come with a skill this build has no use for.
expect action_for("Sceptres", 1, known_with([], { instead_of: ["Sceptres"], gold: 2000 })) == "Don't buy"
expect {
	wand = |skill| "Item Class: Wands\nRarity: Normal\nBone Wand\n--------\nGrants Skill: Level 3 ${skill}"
	["Bone Blast", "Chaos Bolt"].map(|skill| action_for("Wands", 1, known_with([wand(skill)], { instead_of: ["Wands"], gold: 2000 }))) == ["Don't buy", "Worth a try"]
}

# Only one kind is worth a try at a time. Jewellery costs more, so it waits for the rest.
expect {
	known = known_with([worn_with("Boots", 1), worn_with("Belts", 0), worn_with("Rings", 2)], { instead_of: ["Boots", "Belts", "Rings"], gold: 2000 })
	dressed = known_with([worn_with("Belts", 0), worn_with("Rings", 2)], { instead_of: ["Belts", "Rings"], gold: 2000 })
	[known, dressed].map(best_class) == ["Boots", "Rings"]
		and ["Boots", "Rings", "Belts"].map(|class| action_for(class, 500, known)) == ["Worth a try", "Try another first", "Try another first"]
		and Gamble.advise("Rings", Ok(500), { known, profile: test_profile }).reason == "Look at random boots first. If that costs more than 500 gold, this one is worth a try."
		and Gamble.advise("Belts", Ok(500), { known: dressed, profile: test_profile }).reason == "Look at a random ring first. If that costs more than 500 gold, this one is worth a try."
}

# The weaker of two rings is the one to beat.
expect [0, 2].map(|good_stats| action_for("Rings", 500, known_with([worn_with("Rings", 2), worn_with("Rings", good_stats)], { instead_of: ["Rings"], gold: 2000 }))) == ["Worth a try", "Don't buy"]

# Something better in the bag comes first.
expect {
	known = known_with([worn_with("Boots", 0)], { instead_of: ["Boots"], gold: 2000 })
	with_found = |class| { ..known, gear: { ..known.gear, found: [worn_with(class, 2)].keep_oks(Item.parse) } }
	["Boots", "Bows"].map(|class| action_for("Boots", 500, with_found(class))) == ["Don't buy", "Worth a try"]
}

# A unique item's special effects can't be scored, so it isn't taken to be weak.
expect {
	known = known_with([worn_with("Boots", 0).replace_first("Magic", "Unique")], { instead_of: ["Boots"], gold: 2000 })
	action_for("Boots", 500, known) == "Your call" and best_class(known) == ""
}

# What's worn there has to be known, and a slot that can't be seen may not be empty.
expect {
	known = known_with([], { instead_of: ["Boots"], gold: 2000 })
	others = known.seen_slots.drop_if(|slot| slot == "boots")
	[{ ..known, unsure_of: ["boots"] }, { ..known, seen_slots: others }, known].map(|about| (action_for("Boots", 500, about), best_class(about))) == [("Can't tell yet", ""), ("Can't tell yet", ""), ("Worth a try", "Boots")]
}

# Sellers have armour for each attribute, and only some of it has energy shield.
expect {
	advice = Gamble.advise("Gloves", Ok(500), { known: known_with([worn_with("Gloves", 0)], { instead_of: ["Gloves"], gold: 2000 }), profile: test_profile })
	advice == { action: "Only for Intelligence", reason: "What you're wearing there has no good stats. The one for just Intelligence has the energy shield this build needs." }
}
