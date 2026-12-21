import Fixture
import Item
import Kind
import Next
import Resisted
import Start
import Upgrade
import Verdict
import Worn

## Decides whether to buy a random item, which doesn't show its stats before it's bought. How likely
## a good one is isn't known, so this only goes by how little there is to lose.
Gamble :: [].{

	## The gear is what's worn and what's in the bag, with what the build wants. An empty slot only
	## counts as one when it can be seen.
	Known : {
		gear : Upgrade.Known,
		gold : Try(U64, [Unclear]),
		unsure_of : List(Kind.Slot),
		seen_slots : List(Kind.Slot),
	}

	## A kind of item that a random one could well be better than, and how many good stats the worn
	## one has. Armour with another defence also needs attributes that a build for energy shield has
	## little of.
	Weak : {
		class : Kind.Class,
		good_stats : Try(U64, [EmptySlot]),
		needs_only_energy_shield : Bool,
	}

	## Why to buy a random item or not, for `Cards` to word.
	Reason : [
		NotUsed,
		UsedFrom(List(Start.Need)),
		NeedsSkill(Str),
		LosesSkills(List(Str)),
		HasBetter,
		WearsUnique,
		Unsure,
		Good(U64),
		UnreadDefences,
		NotOnlyEnergyShield,
		TooMuchGold({ needed : U64 }),
		TryFirst({ class : Kind.Class, most_gold : U64 }),
		Weak(Weak),
		UnreadPrice,
		UnknownKind,
	]

	## Whether a random item is worth its price, going by its class and the defences it shows.
	advise :
		Kind.Class,
		{ defences : List(Str), price : Try(U64, [Unclear]), known : Known } -> {
			action : Verdict.Action,
			reason : Reason,
		}
	advise = |class, { defences, price, known }|
		match look_at_slot(class, known) {
			NotUsed => { action: DontBuy, reason: NotUsed }
			UsedFrom(needs) => { action: DontBuyYet, reason: UsedFrom(needs) }
			NeedsSkill(skill) => { action: DontBuy, reason: NeedsSkill(skill) }
			LosesSkills(skills) => { action: DontBuy, reason: LosesSkills(skills) }
			HasBetter => { action: DontBuy, reason: HasBetter }
			WearsUnique => { action: YourCall, reason: WearsUnique }
			Unsure => { action: CantTellYet, reason: Unsure }
			Good(count) => { action: DontBuy, reason: Good(count) }
			Weak({ needs_only_energy_shield: True, .. }) if defences.is_empty() => {
				action: LookAgain,
				reason: UnreadDefences,
			}
			Weak({ needs_only_energy_shield: True, .. }) if defences != ["ENERGY SHIELD"] => {
				action: DontBuy,
				reason: NotOnlyEnergyShield,
			}
			Weak(weak) =>
				match (price, known.gold) {
					(Ok(cost), Ok(owned)) if cost > Upgrade.gold_to_risk(owned) => {
						action: DontBuyYet,
						reason: TooMuchGold({ needed: Upgrade.gold_needed_to_risk(cost) }),
					}
					(Ok(_), Ok(owned)) =>
						match Gamble.best(known) {
							Ok(first) if rank(first) < rank(weak) => {
								action: TryAnotherFirst,
								reason: TryFirst({
									class: first.class,
									most_gold: Upgrade.gold_to_risk(owned),
								}),
							}
							_ => { action: WorthATry, reason: Weak(weak) }
						}
					_ => { action: LookAgain, reason: UnreadPrice }
				}
		}

	## The kind that's worth a try before any other, if its price is right.
	best : Known -> Try(Weak, [NoneWeak])
	best = |known|
		known.gear.profile.slots
			.keep_oks(
				|{ class, .. }|
					match look_at_slot(class, known) {
						Weak(weak) => Ok(weak)
						_ => Err(NotWeak)
					},
			)
			.sort_by(rank)
			.first()
			.map_err(|_| NoneWeak)
}

look_at_slot :
	Kind.Class,
	Gamble.Known -> [
		NotUsed,
		UsedFrom(List(Start.Need)),
		NeedsSkill(Str),
		LosesSkills(List(Str)),
		HasBetter,
		WearsUnique,
		Unsure,
		Good(U64),
		Weak(Gamble.Weak),
	]
look_at_slot = |class, { gear, unsure_of, seen_slots, .. }| {
	profile = gear.profile
	match (profile.slots.find_first(|slot| slot.class == class), random_item(class)) {
		(Ok(_), Ok(item)) if Kind.is_gear(class) and !Kind.is_flask(class) => {
			replaced = Worn.replaced_by(gear.worn, { item, profile })
			good_stats = replaced.map(|worn| Verdict.count_good_stats(worn, profile)).sum()
			wants_energy_shield = profile.energy_shield_weight > 0
			weak = {
				class,
				good_stats: if (replaced.is_empty()) Err(EmptySlot) else Ok(good_stats),
				needs_only_energy_shield: Kind.is_armour(class) and wants_energy_shield,
			}
			has_better = Upgrade.replacements(gear).any(|other| Kind.compete(other.class, class))
			{ skills: lost_skills, .. } = Verdict.takes_off(class, { replaced, profile })
			is_slot_seen = Kind.takes_up(class).all(|slot| seen_slots.contains(slot))
			match needed_skill(class, { replaced, profile }) {
				Ok(skill) => NeedsSkill(skill)
				_ if !lost_skills.is_empty() => LosesSkills(lost_skills)
				_ if has_better => HasBetter
				_ if Next.is_unsure(item, unsure_of) => Unsure
				_ if replaced.is_empty() and !is_slot_seen => Unsure
				_ if replaced.any(|worn| worn.rarity == Unique) => WearsUnique
				_ if good_stats > most_good_stats => Good(good_stats)
				_ => Weak(weak)
			}
		}
		_ =>
			profile.later_slots.find_first(|{ slot, .. }| slot.class == class)
				.map_ok(|{ needs, .. }| UsedFrom(needs))
				?? NotUsed
	}
}

## Stands in for the item that would be bought.
random_item : Kind.Class -> Try(Item, [NotAnItem])
random_item = |class| Item.parse(
	\\Item Class: ${class.name()}
	\\Rarity: Normal
	\\Random ${Kind.called(class)}
)

## The skill that this kind of item has to come with, or that a worn one of its kind does. Which
## skill a random one has is up to chance.
needed_skill :
	Kind.Class, { replaced : List(Item), profile : Verdict.Profile } -> Try(Str, [NoneNeeded])
needed_skill = |class, { replaced, profile }| {
	wanted = profile.granted_skills.find_first(|entry| entry.class == class)
		.map_ok(|entry| entry.skill)
	worth_granting = |item|
		match item.granted_skill {
			Ok(skill) if Verdict.worth_of(skill, { item, profile }) > 0 => {
				Ok(Item.stat_of(skill).pattern.drop_prefix("Level # "))
			}
			_ => Err(NotWorthIt)
		}
	from_worn = replaced.keep_if(|item| item.class == class).keep_oks(worth_granting).first()
	match (wanted, from_worn) {
		(Ok(skill), _) | (_, Ok(skill)) => Ok(skill)
		_ => Err(NoneNeeded)
	}
}

## With more good stats than this, what's worn is hard to beat.
most_good_stats : U64
most_good_stats = 1

## Jewellery costs several times as much as the rest, so it comes last. Then the fewer good stats,
## the better.
rank : Gamble.Weak -> U64
rank = |{ class, good_stats, .. }| {
	stats_to_beat = good_stats.map_ok(|count| count + 1) ?? 0
	if (Kind.is_jewellery(class)) 100 + stats_to_beat else stats_to_beat
}

action_for : Kind.Class, { price : U64, known : Gamble.Known } -> Verdict.Action
action_for = |class, { price, known }|
	Gamble.advise(class, { defences: ["ENERGY SHIELD"], price: Ok(price), known }).action

## What's worn instead of the gear with two good stats, next to some gold.
known_with : List(Str), { instead_of : List(Kind.Class), gold : U64 } -> Gamble.Known
known_with = |others, { instead_of, gold }| {
	kept = all_good.map(Fixture.item).drop_if(|item| instead_of.contains(item.class))
	{
		gear: {
			worn: kept.concat(others.map(Fixture.item)),
			found: [],
			level: Ok(10),
			can_salvage: False,
			orbs: Verdict.no_orbs,
			refused: Err(NoneRefused),
			profile: test_profile,
		},
		gold: Ok(gold),
		unsure_of: [],
		seen_slots: Kind.all_slots,
	}
}

all_good : List(Str)
all_good = [Wands, Sceptres, Boots, Belts, Rings, Rings, Amulets, Gloves]
	.map(
		|class| worn_with(
			class,
			2,
		),
	)

## Something worn, with this many good stats.
worn_with : Kind.Class, U64 -> Str
worn_with = |class, good_stats| {
	stats = ["+5 to maximum Life", "+6 to maximum Mana"]
		.take_first(good_stats)
		.append("5% increased Light Radius")
		|> Str.join_with("\n")
	"Item Class: ${class.name()}\nRarity: Magic\nThing\n--------\n${stats}"
}

test_profile : Verdict.Profile
test_profile = {
	..Fixture.profile,
	slots: [Wands, Sceptres, Boots, Belts, Rings, Amulets, Charms, LifeFlasks]
		.map(|class| { class, needs_energy_shield: False })
		.append({ class: Gloves, needs_energy_shield: True }),
	granted_skills: [{ class: Sceptres, skill: "Skeletal Warrior", bases: [] }],
	energy_shield_weight: 0.3,
	resisted: Resisted.unknown,
	weights: [
		{ stat: "+# to maximum Life", weight: 1 },
		{ stat: "+# to maximum Mana", weight: 1 },
		{ stat: "Level # Bone Blast", weight: 15 },
	],
}

# It takes a slot with one good stat at most, and a quarter of the gold at most.
expect [0, 1, 2].map(
	|good_stats| action_for(
		Boots,
		{
			price: 500,
			known: known_with(
				[worn_with(Boots, good_stats)],
				{ instead_of: [Boots], gold: 2000 },
			),
		},
	),
) == [
	WorthATry,
	WorthATry,
	DontBuy,
]
expect {
	known = known_with([], { instead_of: [Boots], gold: 2175 })
	[543, 544].map(|price| action_for(Boots, { price, known })) == [WorthATry, DontBuyYet]
}
expect {
	known = known_with([], { instead_of: [Boots], gold: 2175 })
	Gamble.advise(Boots, { defences: ["ENERGY SHIELD"], price: Ok(635), known })
		.reason == TooMuchGold({ needed: 2540 })
}
expect {
	known = known_with([], { instead_of: [Boots], gold: 2175 })
	Gamble.advise(Boots, { defences: ["ENERGY SHIELD"], price: Err(Unclear), known })
		.action == LookAgain
}

# Nothing is bought for a slot the build has no use for, or that isn't sold here.
expect [Bows, Charms, LifeFlasks].map(
	|class| action_for(class, { price: 1, known: known_with([], { instead_of: [], gold: 2000 }) }),
) == [
	DontBuy,
	DontBuy,
	DontBuy,
]

best_class : Gamble.Known -> Try(Kind.Class, [NoneWeak])
best_class = |known| Gamble.best(known).map_ok(|weak| weak.class)

expect best_class(known_with([], { instead_of: [], gold: 2000 })) == Err(NoneWeak)

# A random sceptre or wand can come with a skill this build has no use for.
expect action_for(
	Sceptres,
	{ price: 1, known: known_with([], { instead_of: [Sceptres], gold: 2000 }) },
) == DontBuy
expect {
	wand = |skill|
		\\Item Class: Wands
		\\Rarity: Normal
		\\Bone Wand
		\\--------
		\\Grants Skill: Level 3 ${skill}
	["Bone Blast", "Chaos Bolt"].map(
		|skill| action_for(
			Wands,
			{ price: 1, known: known_with([wand(skill)], { instead_of: [Wands], gold: 2000 }) },
		),
	) == [
		DontBuy,
		WorthATry,
	]
}

# Only one kind is worth a try at a time. Jewellery costs more, so it waits for the rest.
expect {
	known = known_with(
		[worn_with(Boots, 1), worn_with(Belts, 0), worn_with(Rings, 2)],
		{ instead_of: [Boots, Belts, Rings], gold: 2000 },
	)
	dressed = known_with(
		[worn_with(Belts, 0), worn_with(Rings, 2)],
		{ instead_of: [Belts, Rings], gold: 2000 },
	)
	[known, dressed].map(best_class) == [Ok(Boots), Ok(Rings)]
}
expect {
	known = known_with(
		[worn_with(Boots, 1), worn_with(Belts, 0), worn_with(Rings, 2)],
		{ instead_of: [Boots, Belts, Rings], gold: 2000 },
	)
	[Boots, Rings, Belts].map(|class| action_for(class, { price: 500, known })) == [
		WorthATry,
		TryAnotherFirst,
		TryAnotherFirst,
	]
}
expect {
	known = known_with(
		[worn_with(Boots, 1), worn_with(Belts, 0), worn_with(Rings, 2)],
		{ instead_of: [Boots, Belts, Rings], gold: 2000 },
	)
	Gamble.advise(Rings, { defences: ["ENERGY SHIELD"], price: Ok(500), known })
		.reason == TryFirst({
		class: Boots,
		most_gold: 500,
	})
}
expect {
	dressed = known_with(
		[worn_with(Belts, 0), worn_with(Rings, 2)],
		{ instead_of: [Belts, Rings], gold: 2000 },
	)
	Gamble.advise(Belts, { defences: ["ENERGY SHIELD"], price: Ok(500), known: dressed })
		.reason == TryFirst({
		class: Rings,
		most_gold: 500,
	})
}

# The weaker of two rings is the one to beat.
expect [0, 2].map(
	|good_stats| action_for(
		Rings,
		{
			price: 500,
			known: known_with(
				[worn_with(Rings, 2), worn_with(Rings, good_stats)],
				{ instead_of: [Rings], gold: 2000 },
			),
		},
	),
) == [
	WorthATry,
	DontBuy,
]

# Something better in the bag comes first.
expect {
	known = known_with([worn_with(Boots, 0)], { instead_of: [Boots], gold: 2000 })
	with_found = |class|
		{ ..known, gear: { ..known.gear, found: [Fixture.item(worn_with(class, 2))] } }
	[Boots, Bows].map(
		|class| action_for(Boots, { price: 500, known: with_found(class) }),
	) == [
		DontBuy,
		WorthATry,
	]
}

# A unique item's special effects can't be scored, so it isn't taken to be weak.
expect {
	known = known_with(
		[worn_with(Boots, 0).replace_first("Magic", "Unique")],
		{ instead_of: [Boots], gold: 2000 },
	)
	action_for(Boots, { price: 500, known }) == YourCall
}
expect {
	known = known_with(
		[worn_with(Boots, 0).replace_first("Magic", "Unique")],
		{ instead_of: [Boots], gold: 2000 },
	)
	best_class(known) == Err(NoneWeak)
}

# What's worn there has to be known, and a slot that can't be seen may not be empty.
expect {
	known = known_with([], { instead_of: [Boots], gold: 2000 })
	others = known.seen_slots.drop_if(|slot| slot == Boots)
	[{ ..known, unsure_of: [Boots] }, { ..known, seen_slots: others }, known].map(
		|about| (action_for(Boots, { price: 500, known: about }), best_class(about)),
	) == [
		(CantTellYet, Err(NoneWeak)),
		(CantTellYet, Err(NoneWeak)),
		(WorthATry, Ok(Boots)),
	]
}

## What to do about armour with each defence and each pair of them, at the same price.
actions : Kind.Class, { known : Gamble.Known, profile : Verdict.Profile } -> List(Verdict.Action)
actions = |class, { known, profile }| {
	known_to_build = { ..known, gear: { ..known.gear, profile } }
	action_for_defences = |defences|
		Gamble.advise(class, { defences, price: Ok(500), known: known_to_build }).action
	[["ENERGY SHIELD"], ["ARMOUR", "ENERGY SHIELD"], ["ARMOUR"], []].map(action_for_defences)
}

# Sellers have armour with each defence and each pair of them. Which one to get only matters to a
# build that wants energy shield, and only for armour.
expect {
	known = known_with([worn_with(Gloves, 0)], { instead_of: [Gloves], gold: 2000 })
	actions(Gloves, { known, profile: test_profile }) == [WorthATry, DontBuy, DontBuy, LookAgain]
}
expect {
	known = known_with([worn_with(Gloves, 0)], { instead_of: [Gloves], gold: 2000 })
	without_energy_shield = { ..test_profile, energy_shield_weight: 0 }
	actions(Gloves, { known, profile: without_energy_shield }) == List.repeat(WorthATry, 4)
}
expect {
	known = known_with([worn_with(Belts, 0)], { instead_of: [Belts], gold: 2000 })
	actions(Belts, { known, profile: test_profile }) == List.repeat(WorthATry, 4)
}
expect {
	known = known_with([worn_with(Gloves, 0)], { instead_of: [Gloves], gold: 2000 })
	Gamble.best(known) == Ok({ class: Gloves, good_stats: Ok(0), needs_only_energy_shield: True })
}

# A random staff waits for the level the build changes to staves. From then on, it has to have both
# hands in sight, and isn't worth the skills that come with a wand and a sceptre.
expect {
	slot = { class: Staves, needs_energy_shield: False }
	later = { ..test_profile, later_slots: [{ slot, needs: [Level(31)] }] }
	granting = |class, skill|
		\\Item Class: ${class}
		\\Rarity: Normal
		\\Thing
		\\--------
		\\Grants Skill: ${skill}
	advice_at = |level, others| {
		known = known_with(others, { instead_of: [Wands, Sceptres], gold: 2000 })
		character = { level: Ok(level), skills: [], worn: [] }
		gear = { ..known.gear, profile: Verdict.wanted_now(later, character) }
		without_off_hand = known.seen_slots.drop_if(|seen| seen == OffHand)
		[known.seen_slots, without_off_hand].map(
			|seen_slots| {
				{ action, reason, .. } = Gamble.advise(
					Staves,
					{ defences: [], price: Ok(1), known: { ..known, gear, seen_slots } },
				)
				(action, reason)
			},
		)
	}
	held = [
		granting("Wands", "Level 3 Bone Blast"),
		granting("Sceptres", "Level 3 Skeletal Warrior Minion"),
	]
	empty = Weak({ class: Staves, good_stats: Err(EmptySlot), needs_only_energy_shield: False })
	[advice_at(30, held), advice_at(31, held), advice_at(31, [])] == [
		List.repeat((DontBuyYet, UsedFrom([Level(31)])), 2),
		List.repeat((DontBuy, LosesSkills(["Bone Blast", "Skeletal Warrior"])), 2),
		[(WorthATry, empty), (CantTellYet, Unsure)],
	]
}
