import Fixture
import Item
import Kind
import Level
import Start
import Verdict
import Worn

## Decides which gear to use orbs on. An item that's no better than what's worn can still be worth
## one, if a good stat or two would change that. Which stat an orb adds is up to chance.
Upgrade :: [].{

	## What's worn, the items that were found, what there is to improve them with, and what the
	## build wants.
	Known : {
		worn : List(Item),
		found : List(Item),
		level : Level.Known,
		can_salvage : Bool,
		orbs : Verdict.Orbs,
		refused : Refused,
		profile : Verdict.Profile,
	}

	## The orbs that the game says can't be used on an item as it is.
	Refused : Try({ item : Item, orbs : List(Verdict.Orb) }, [NoneRefused])

	## What to do with one more item, next to the others that were found.
	decide : Item, Known -> Verdict
	decide = |item, known| {
		judged = Upgrade.judge({ ..known, found: known.found.append(item) })
		judged.last() ?? judge_alone(item, known)
	}

	## What to do with each item that was found, in the same order. They share the orbs, so only as
	## many are upgrades as those can serve.
	judge : Known -> List(Verdict)
	judge = |known| {
		judged = judge_each(known)
		chosen = share_out(known, judged)
		judged.map_with_index(
			|{ item, verdict: on_its_own }, place| {
				verdict = { ..on_its_own, better_find: best_rival(item, { on_its_own, judged }) }
				match chosen.find_first(|use| use.place == Found(place)) {
					Ok({ orb, missing_stats: 0, .. }) => {
						..verdict,
						orb_tip: Ok(tip_for(orb, known.orbs)),
					}
					Ok({ orb, missing_stats, .. }) => {
						..verdict,
						action: Upgrade,
						reason: WouldBeat({ missing_stats, level_to_check: Err(LevelIsFine) }),
						orb_tip: Ok(tip_for(orb, known.orbs)),
					}
					Err(_) => verdict
				}
			},
		)
	}

	## The orb to use next on an item that's worn.
	improve : Item, Known -> Verdict.OrbTip
	improve = |item, known| {
		profile = known.profile
		is_on_it = |use| use.place == Worn and Worn.holds([use.item], { item, profile })
		Upgrade.uses(known)
			.find_first(is_on_it)
			.map_ok(|{ orb, .. }| tip_for(orb, known.orbs))
			.map_err(|_| NoOrb)
	}

	## Whether an item for sale is worth its price as it is, or to use an orb on. That can go wrong,
	## so one more good stat has to be enough, for a quarter of the gold at most.
	buy : Item, Known, { price : Try(U64, [Unclear]), gold : Try(U64, [Unclear]) } -> Verdict
	buy = |item, known, { price, gold }| {
		{ worn, found, level, can_salvage, orbs, profile, .. } = known
		{ missing_gold, is_cheap } = match (price, gold) {
			(Ok(cost), Ok(owned)) => {
				missing_gold: cost.minus_saturated(owned),
				is_cheap: cost <= Upgrade.gold_to_risk(owned),
			}
			_ => { missing_gold: 0, is_cheap: False }
		}
		as_it_is = Verdict.buy(
			item,
			{
				worn_score: Worn.score_to_beat(worn, { item, profile }),
				profile,
				player: { level, can_salvage, gear: Worn.beside(worn, { item, profile }) },
				missing_gold,
			},
		)
		upgrade = Upgrade.uses({ ..known, found: found.append(item) }).find_first(
			|{ place, missing_stats, .. }| place == Found(found.len()) and missing_stats == 1,
		)
		match upgrade {
			Ok({ orb, .. }) if is_cheap => {
				level_to_check = if level.is_err() and item.level_needed > 0 {
					Ok(item.level_needed)
				} else {
					Err(LevelIsFine)
				}
				{
					..as_it_is,
					action: BuyToUpgrade,
					reason: WouldBeat({ missing_stats: 1, level_to_check }),
					orb_tip: Ok(tip_for(orb, orbs)),
				}
			}
			_ => as_it_is
		}
	}

	## The most gold to spend on something that can turn out to be no use.
	gold_to_risk : U64 -> U64
	gold_to_risk = |owned| owned // share_to_risk

	## How much gold there has to be before a price isn't more than that.
	gold_needed_to_risk : U64 -> U64
	gold_needed_to_risk = |price| price * share_to_risk

	## An orb the crafting menu can show, going by its name there.
	MenuOrb : [Counted(Verdict.Orb), Artificers, Material(Verdict.Material), Unknown]

	## Why to use an orb in the crafting menu or not, for `Cards` to word. What to do with the item
	## as it is can be the reason.
	Reason : [
		NotForBuild,
		UsedFrom(List(Start.Need)),
		UnknownOrb,
		Adds({ orb : Verdict.Orb, good_stats : U64 }),
		WouldBeat({ missing_stats : U64, level_to_check : Try(U64, [LevelIsFine]) }),
		LastOne,
		TooFewGoodStats,
		FlasksWaitUntil(U64),
		RoomForAugmentation,
		BetterInBag,
		NeedsItMore({ name : Str, class : Kind.Class, is_worn : Bool }),
		NeedsTwoGoodStats,
		AddsSocket,
		MaterialFor({ material : Verdict.Material, use : Verdict.MaterialUse }),
		AsItIs(Verdict.Reason),
	]

	## Whether to use an orb on an item in the crafting menu.
	craft : Item, { orb : MenuOrb, known : Known } -> { action : Verdict.Action, reason : Reason }
	craft = |item, { orb: in_menu, known }| {
		profile = known.profile
		if !Verdict.suits(item, profile) {
			return {
				action: SaveIt,
				reason: Verdict.used_from(item, profile).map_ok(|needs| UsedFrom(needs))
					?? NotForBuild,
			}
		}
		match in_menu {
			Artificers => add_socket(item, known)
			Material(material) => use_material(item, { material, known })
			Unknown => { action: YourCall, reason: UnknownOrb }
			Counted(orb) => {
				# The menu only lets an orb be used that's owned, on an item with room for what it
				# adds.
				count = Verdict.count_of(known.orbs, orb)
				orbs = if (count == 0) Verdict.with_count(
					known.orbs,
					{ orb, count: 2 },
				) else known.orbs
				target = if (orb == Regal) item else { ..item, modifier_lines: 1 }
				is_same = |other| Worn.holds([other], { item, profile })
				about = if known.worn.any(is_same) {
					{
						..known,
						orbs,
						worn: known.worn.map(|other| if (is_same(other)) target else other),
					}
				} else {
					{ ..known, orbs, found: known.found.append(target) }
				}
				fitting_orb = next_orb(target, { ..known, orbs })
				good_stats = Verdict.count_good_stats(item, profile)
				is_last_exalted = orb == Exalted and count == 1 and good_stats >= 3
				all_uses = Upgrade.uses(about)
				match all_uses.find_first(|use| use.item == target) {
					Ok({ orb: best_orb, missing_stats, .. }) if best_orb == orb => {
						action: UseIt,
						reason: if (missing_stats == 0) Adds({ orb, good_stats }) else WouldBeat({
							missing_stats,
							level_to_check: Err(LevelIsFine),
						}),
					}
					_ if is_early_flask(item, known.level) => {
						action: SaveIt,
						reason: FlasksWaitUntil(flask_level),
					}
					_ if fitting_orb.is_err() => {
						action: SaveIt,
						reason: if (is_last_exalted) LastOne else TooFewGoodStats,
					}
					_ if fitting_orb != Ok(orb) => { action: SaveIt, reason: RoomForAugmentation }
					_ => { action: SaveIt, reason: why_not(target, about, { all_uses, orb }) }
				}
			}
		}
	}

	## An orb for an item that's worn, or that was found, by its place in that list. It takes this
	## many more good stats to beat what's worn, or none if it already does.
	Use : { orb : Verdict.Orb, item : Item, place : [Worn, Found(U64)], missing_stats : U64 }

	## The best uses of the orbs, with the best first. Each item takes its orb out of what the ones
	## before it leave, so whatever says where an orb goes has to go by this.
	uses : Known -> List(Use)
	uses = |known| share_out(known, judge_each(known))

	## What's worn, without what's about to be replaced. Nothing that can't be undone is worth it on
	## that.
	staying : Known -> List(Item)
	staying = |known| staying_beside(next_worn(known, judge_each(known)), known)

	## The best item that was found for each slot, to wear now or soon.
	replacements : Known -> List(Item)
	replacements = |known| next_worn(known, judge_each(known)).map(|{ item, .. }| item)

	## The gear to add a socket to with an Artificer's Orb, with the best first. A weapon gets the
	## most out of a rune.
	without_socket : Known -> List(Item)
	without_socket = |known| {
		gear = keepers(known).keep_if(|item| item.socket == NoSocket)
		weapons = gear.keep_if(is_weapon)
		weapons.concat(gear.keep_if(|item| Kind.is_armour(item.class)))
	}

	## What to use an Orb of Alchemy or a quality material on, or why to save it. Gear that may not
	## be worn any more is left out.
	material_use :
		Verdict.Material, Known, { is_unsure : (Item -> Bool) } -> Verdict.MaterialUse
	material_use = |material, known, { is_unsure }| {
		{ worn, level, profile, .. } = known
		is_for_build = match material {
			Alchemy => True
			Scrap => profile.energy_shield_weight > 0
			Whetstone | Etcher => profile.slots.any(|{ class, .. }| takes(material, class))
		}
		has_started = material == Alchemy or (level.map_ok(|now| now >= quality_level) ?? False)
		gear = if material == Alchemy {
			gear_for_alchemy(known)
		} else {
			gear_for_quality(material, known)
		}
		if !is_for_build {
			NothingTakesIt
		} else if !has_started {
			SaveUntil(quality_level)
		} else {
			match gear.find_first(|item| !is_unsure(item)) {
				Ok(item) => UseOn({ gear: item, is_worn: worn.contains(item) })
				Err(_) => NoneGoodEnough
			}
		}
	}

	## Which orb the crafting menu shows, going by its name there.
	menu_orb : Str -> MenuOrb
	menu_orb = |name|
		match Verdict.orb_named(name) {
			Ok(orb) => Counted(orb)
			Err(NotAnOrb) if name == "Artificer's Orb" => Artificers
			Err(NotAnOrb) =>
				Verdict.material_named(name).map_ok(|material| Material(material)) ?? Unknown
		}
}

## The white gear an Orb of Alchemy makes the most of, with the best first. It goes by where Orbs of
## Transmutation would go if there were enough. The orb is too rare for anything but a weapon that
## isn't far behind, which does the most, or an amulet, which lasts.
gear_for_alchemy : Upgrade.Known -> List(Item)
gear_for_alchemy = |known| {
	orbs = { ..Verdict.no_orbs, transmutation: known.worn.len() + known.found.len() }
	is_recent = |item| !Level.is_above(known.level, item.level_needed + levels_between_bases)
	white = Upgrade.uses({ ..known, orbs }).map(|{ item, .. }| item).keep_if(is_recent)
	white.keep_if(is_weapon).concat(white.keep_if(|item| item.class == Amulets))
}

## A better base for the same kind of gear comes up within this many levels.
levels_between_bases : U64
levels_between_bases = 10

## The gear that gets something this build wants from more quality, with the best first.
gear_for_quality : Verdict.Material, Upgrade.Known -> List(Item)
gear_for_quality = |material, known| {
	gains = |item|
		match material {
			Scrap => item.energy_shield > 0
			Etcher => Verdict.grants_wanted_skill(item, known.profile)
			Whetstone | Alchemy => True
		}
	keepers(known).keep_if(
		|item| takes(material, item.class) and gains(item) and item.quality < most_quality,
	)
}

## Whether the game lets a quality material be used on a kind of gear.
takes : Verdict.Material, Kind.Class -> Bool
takes = |material, class|
	match material {
		Scrap => Kind.is_armour(class)
		Whetstone => Kind.is_martial(class)
		Etcher => Kind.is_caster(class) or class == Sceptres
		Alchemy => False
	}

## The gear worth something that can't be undone, with the best first.
keepers : Upgrade.Known -> List(Item)
keepers = |known|
	gear_to_keep(known, next_worn(known, judge_each(known)))
		.map(|{ item, .. }| item)
		.keep_if(|item| !item.is_corrupted and Verdict.is_keeper(item, known.profile))

is_weapon : Item -> Bool
is_weapon = |item| Kind.is_martial(item.class) or Kind.is_caster(item.class)

## Below this level, gear is replaced too soon to be worth a quality material.
quality_level : U64
quality_level = 30

## Quality materials don't raise it above this.
most_quality : Dec
most_quality = 20

## The best of the other items to wear in the place of one that's worth wearing too.
best_rival :
	Item,
	{ on_its_own : Verdict, judged : List({ item : Item, verdict : Verdict }) } -> Try(
		Str,
		[NoneBetter],
	)
best_rival = |item, { on_its_own, judged }| {
	gain = |verdict| verdict.score - verdict.worn_score
	if on_its_own.action != Wear {
		return Err(NoneBetter)
	}
	judged
		.keep_if(
			|other| other.verdict.action == Wear and Kind.compete(other.item.class, item.class)
				and gain(other.verdict) > gain(on_its_own),
		)
		.sort_by_reversed(|other| gain(other.verdict))
		.first()
		.map_ok(|best| best.item.name)
		.map_err(|_| NoneBetter)
}

tip_for : Verdict.Orb, Verdict.Orbs -> { orb : Verdict.Orb, last_count : U64 }
tip_for = |orb, orbs| { orb, last_count: Verdict.count_of(orbs, orb) }

## It leaves enough for anything else that comes up.
share_to_risk : U64
share_to_risk = 4

## Whether to use an Artificer's Orb on an item. How many there are is only known from a stack in
## the bag, so otherwise it counts as the only one.
add_socket : Item, Upgrade.Known -> { action : Verdict.Action, reason : Upgrade.Reason }
add_socket = |item, known| {
	profile = known.profile
	is_same = |other| Worn.holds([other], { item, profile })
	about = if (known.worn.any(is_same)) known else { ..known, found: known.found.append(item) }
	waiting = Upgrade.without_socket(about)
	count = known.found.keep_if(|other| other.name == "Artificer's Orb")
		.map(|stack| stack.stack_size)
		.sum()
		.max(1)
	is_kept = gear_to_keep(about, next_worn(about, judge_each(about)))
		.any(|gear| is_same(gear.item))
	if !Verdict.is_keeper(item, profile) {
		{ action: SaveIt, reason: NeedsTwoGoodStats }
	} else if !is_kept {
		{
			action: SaveIt,
			reason: if (known.worn.any(is_same)) BetterInBag else AsItIs(
				judge_alone(item, known).reason,
			),
		}
	} else {
		match waiting.first() {
			Ok(first) if (waiting.find_first_index(is_same) ?? waiting.len()) >= count => {
				action: SaveIt,
				reason: NeedsItMore({
					name: first.name,
					class: first.class,
					is_worn: known.worn.contains(first),
				}),
			}
			_ => { action: UseIt, reason: AddsSocket }
		}
	}
}

## Whether to use a material on an item. There may be only one, so it goes on the best.
use_material :
	Item,
	{ material : Verdict.Material, known : Upgrade.Known } -> {
		action : Verdict.Action,
		reason : Upgrade.Reason,
	}
use_material = |item, { material, known }| {
	is_same = |other| Worn.holds([other], { item, profile: known.profile })
	about = if (known.worn.any(is_same)) known else { ..known, found: known.found.append(item) }
	use = Upgrade.material_use(material, about, { is_unsure: |_| False })
	action = match use {
		UseOn({ gear, .. }) if is_same(gear) => UseIt
		UseOn(_) | SaveUntil(_) | NoneGoodEnough | NothingTakesIt => SaveIt
	}
	{ action, reason: MaterialFor({ material, use }) }
}

## Why an orb that suits an item goes to something else.
why_not : Item, Upgrade.Known, { all_uses : List(Upgrade.Use), orb : Verdict.Orb } -> Upgrade.Reason
why_not = |item, known, { all_uses, orb }| {
	is_worn = known.worn.contains(item)
	verdict = judge_alone(item, known)
	gap = verdict.worn_score - verdict.score
	in_bag = next_worn(known, judge_each(known))
		.map(|other| other.item)
		.concat(all_uses.keep_if(|use| use.place != Worn).map(|use| use.item))
	has_better = if (is_worn) !Upgrade.staying(known).contains(item) else in_bag.any(
		|other| other != item and Kind.compete(other.class, item.class),
	)
	could_use_it = is_worn or verdict.action == Wear or use_on_find(item, { gap, known }).is_ok()
	match all_uses.find_first(|use| use.orb == orb) {
		_ if has_better => BetterInBag
		Ok(first) if could_use_it => NeedsItMore({
			name: first.item.name,
			class: first.item.class,
			is_worn: first.place == Worn,
		})
		_ => AsItIs(verdict.reason)
	}
}

## Hands out the orbs. They add the most to what's worn, or is about to be, so that comes first. The
## closest find for each slot comes after.
share_out : Upgrade.Known, List({ item : Item, verdict : Verdict }) -> List(Upgrade.Use)
share_out = |known, judged| {
	replacements = next_worn(known, judged)
	on_gear = gear_to_keep(known, replacements).fold(
		{ chosen: [], spare: known.orbs },
		|before, { item, place }| {
			match next_orb(item, { ..known, orbs: before.spare }) {
				Ok(orb) => {
					chosen: before.chosen.append({ orb, item, place, missing_stats: 0 }),
					spare: Verdict.use_one(before.spare, orb),
				}
				Err(NoOrb) => before
			}
		},
	)
	start = {
		chosen: on_gear.chosen,
		spare: on_gear.spare,
		served: replacements.map(|{ item, .. }| item),
	}
	share_find = |before, { item, place, gap }| {
		is_served = before.served.any(|other| Kind.compete(item.class, other.class))
		match use_on_find(item, { gap, known: { ..known, orbs: before.spare } }) {
			Ok({ orb, then, missing_stats }) if !is_served => {
				spare = Verdict.use_one(before.spare, orb)
				{
					chosen: before.chosen.append({ orb, item, place: Found(place), missing_stats }),
					spare: then.map_ok(|next| Verdict.use_one(spare, next)) ?? spare,
					served: before.served.append(item),
				}
			}
			_ => before
		}
	}
	shared = judged
		.map_with_index(
			|{ item, verdict }, place| { item, place, gap: verdict.worn_score - verdict.score },
		)
		.sort_by(|{ gap, .. }| gap)
		.fold(start, share_find)
	shared.chosen
}

## The orb that could make a find better than what's worn, and the one to follow it if it takes two.
## Only the common ones are worth using when it does. A good stat is taken to be worth what it
## usually is.
use_on_find :
	Item,
	{ gap : Dec, known : Upgrade.Known } -> Try(
		{ orb : Verdict.Orb, then : Try(Verdict.Orb, [NoOrb]), missing_stats : U64 },
		[NotWorthIt],
	)
use_on_find = |item, { gap, known }| {
	{ worn, level, orbs, profile, .. } = known
	orb = next_orb(item, known) ? |_| NotWorthIt
	{ worth, is_common } = usual_stat_on(worn, profile)
	has_good_stat = [item]
		.concat(Worn.replaced_by(worn, { item, profile }))
		.any(|either| Verdict.count_good_stats(either, profile) > 0)
	then = orb_after(orb, item, { profile, orbs })

	# A flask is mostly worth what it recovers, which says nothing about its stats.
	if !has_good_stat or !Verdict.missing_for(item, level).is_empty() or Kind.is_flask(item.class) {
		Err(NotWorthIt)
	} else if worth > gap {
		Ok({ orb, then: Err(NoOrb), missing_stats: 1 })
	} else if worth * 2 > gap and is_common and Verdict.count_of(
		orbs,
		orb,
	) >= several and then.is_ok() {
		Ok({ orb, then, missing_stats: 2 })
	} else {
		Err(NotWorthIt)
	}
}

## The orb that can make the most of an item, if any. The more there are, the fewer good stats it
## takes. The last Exalted Orb is kept, and a flask can't be yellow.
next_orb : Item, Upgrade.Known -> Try(Verdict.Orb, [NoOrb])
next_orb = |item, known| {
	{ profile, .. } = known
	orbs = orbs_for(item, known)
	good_stats = Verdict.count_good_stats(item, profile)
	can_use_one = !item.is_corrupted and item.is_identified and Verdict.suits(item, profile)
	if !can_use_one or is_early_flask(item, known.level) {
		return Err(NoOrb)
	}
	has_room = item.has_room()
	is_flask = Kind.is_flask(item.class)
	is_worth_augmentation =
		good_stats >= needed(1, orbs.augmentation) and has_room and orbs.augmentation > 0
	is_worth_regal = good_stats >= needed(2, orbs.regal) and !is_flask and orbs.regal > 0
	is_worth_exalted = good_stats >= needed(3, orbs.exalted) and has_room and orbs.exalted > 1
	match item.rarity {
		Normal if orbs.transmutation > 0 => Ok(Transmutation)
		Magic if is_worth_augmentation => Ok(Augmentation)
		Magic if is_worth_regal => Ok(Regal)
		Rare if is_worth_exalted => Ok(Exalted)
		Normal | Magic | Rare | Unique | Currency | Gem | Other(_) => Err(NoOrb)
	}
}

## Whether an item is a flask and it's too early to spend an orb on one.
is_early_flask : Item, Try(U64, [UnknownLevel]) -> Bool
is_early_flask = |item, level|
	Kind.is_flask(item.class) and (level.map_ok(|now| now < flask_level) ?? True)

## Below this level, flasks are drunk from too little to be worth an orb.
flask_level : U64
flask_level = 26

## The orbs that are left for an item, without any that the game refuses to use on it.
orbs_for : Item, Upgrade.Known -> Verdict.Orbs
orbs_for = |item, { orbs, refused, profile, .. }|
	match refused {
		Ok(refusal) if Worn.holds([refusal.item], { item, profile }) => refusal.orbs.fold(
			orbs,
			|left, orb| Verdict.with_count(left, { orb, count: 0 }),
		)
		_ => orbs
	}

## What a good stat is worth by now, going by the one in the middle of those on the worn gear, and
## whether at least a third of the stats there are good.
usual_stat_on : List(Item), Verdict.Profile -> { worth : Dec, is_common : Bool }
usual_stat_on = |worn, profile| {
	worths = worn.drop_if(|item| Kind.is_flask(item.class) or item.rarity == Unique).join_map(
		|item| item.modifiers.map(|modifier| Verdict.worth_of(modifier, { item, profile })),
	)
	good = worths.keep_if(|worth| worth > 0).sort_by(|worth| worth)
	{ worth: good.get(good.len() // 2) ?? 0, is_common: good.len() * 3 >= worths.len() }
}

## The orb that can add another stat after one of the common ones has added a good one.
orb_after :
	Verdict.Orb,
	Item,
	{
		profile : Verdict.Profile,
		orbs : Verdict.Orbs,
	} -> Try(Verdict.Orb, [NoOrb])
orb_after = |orb, item, { profile, orbs }| {
	is_worth_regal = Verdict.count_good_stats(item, profile) + 1 >= needed(2, orbs.regal)
	match orb {
		Transmutation if orbs.augmentation > 0 => Ok(Augmentation)
		Augmentation if orbs.regal > 0 and is_worth_regal => Ok(Regal)
		Transmutation | Augmentation | Regal | Exalted => Err(NoOrb)
	}
}

## How many good stats an item has to have for an orb, going by how many of that there are.
needed : U64, U64 -> U64
needed = |usually, count| if (count >= several) usually - 1 else usually

## With this many of an orb, one can go on something less certain.
several : U64
several = 3

## An item that was found, by its place among the finds, and whether it can be worn now.
Replacement : { item : Item, place : U64, is_wearable : Bool }

## What's worn or about to be, with the best first. The more an item's own stats are worth, the
## longer it lasts. Flasks come last.
gear_to_keep : Upgrade.Known, List(Replacement) -> List({ item : Item, place : [Worn, Found(U64)] })
gear_to_keep = |known, replacements| {
	about_to_be_worn = replacements.keep_if(|{ is_wearable, .. }| is_wearable).map(
		|{ item, place, .. }| { item, place: Found(place) },
	)
	gear = staying_beside(replacements, known)
		.map(|item| { item, place: Worn })
		.concat(about_to_be_worn)
		.sort_by_reversed(|{ item, .. }| Verdict.worth_of_own(item, known.profile))
	gear.drop_if(|{ item, .. }| Kind.is_flask(item.class)).concat(
		gear.keep_if(|{ item, .. }| Kind.is_flask(item.class)),
	)
}

staying_beside : List(Replacement), Upgrade.Known -> List(Item)
staying_beside = |replacements, { worn, profile, .. }|
	worn.drop_if(
		|item| replacements.any(
			|other| Worn.replaced_by(worn, { item: other.item, profile }).contains(item),
		),
	)

## The best item that was found for each slot, if it can be worn now or soon.
next_worn : Upgrade.Known, List({ item : Item, verdict : Verdict }) -> List(Replacement)
next_worn = |known, judged| {
	level = known.level.map_ok(|now| now + levels_ahead)

	# What the profile still waits for is what wasn't met by what the character had, so the skills
	# it had don't have to be known again.
	soon_profile = Verdict.wanted_now(known.profile, { level, skills: [], worn: known.worn })
	soon = { ..known, level, profile: soon_profile }
	is_wearable_soon = |item| judge_alone(item, soon).action == Wear
	is_taken = |best, item| best.any(|other| Kind.compete(item.class, other.item.class))
	judged
		.map_with_index(
			|{ item, verdict }, place| {
				item,
				place,
				is_wearable: verdict.action == Wear,
				gap: verdict.worn_score - verdict.score,
			},
		)
		.keep_if(|{ item, is_wearable, .. }| is_wearable or is_wearable_soon(item))
		.sort_by(|{ gap, .. }| gap)
		.fold(
			[],
			|best, { item, place, is_wearable, .. }|
				if (is_taken(best, item)) best else best.append({ item, place, is_wearable }),
		)
}

## What's kept for a higher level is about to be worn when it's this close.
levels_ahead : U64
levels_ahead = 2

## What to do with each item that was found, without any orbs.
judge_each : Upgrade.Known -> List({ item : Item, verdict : Verdict })
judge_each = |known| known.found.map(|item| { item, verdict: judge_alone(item, known) })

judge_alone : Item, Upgrade.Known -> Verdict
judge_alone = |item, { worn, level, can_salvage, profile, .. }|
	Verdict.decide(
		item,
		{
			worn_score: Worn.score_to_beat(worn, { item, profile }),
			profile,
			player: { level, can_salvage, gear: Worn.beside(worn, { item, profile }) },
		},
	)

advice : Item, Upgrade.Known -> (Verdict.Action, Try(Verdict.Orb, [NoOrb]))
advice = |item, about| {
	verdict = Upgrade.decide(item, about)
	(verdict.action, verdict.orb_tip.map_ok(|tip| tip.orb))
}

## A blue item with room for a prefix, and a yellow one with room for any.
blue : Str, Str -> Item
blue = |class, stats| test_item("${class}\nRarity: Magic\nThing of Skill\n--------\n${stats}")

life : U64 -> Str
life = |amount| "+${amount.to_str()} to maximum Life"

wearing : Str, Str -> Upgrade.Known
wearing = |class, stats| {
	accuracy = Str.join_with(List.repeat("+1 to Accuracy", 5), "\n")
	{ ..known, worn: known.worn.append(yellow(class, "${stats}\n${accuracy}")) }
}

## A good stat on this gear is usually worth 10, and all of it is full.
known : Upgrade.Known
known = {
	boots = yellow(
		"Boots",
		\\+10 to maximum Life
		\\+10 to maximum Mana
		\\+10 to Spirit
		\\+9 to maximum Life
		\\+10 to maximum Life
		\\+11 to maximum Mana
	)
	{
		worn: [boots],
		found: [],
		level: Ok(8),
		can_salvage: False,
		orbs: one_each,
		refused: Err(NoneRefused),
		profile: test_profile,
	}
}

yellow : Str, Str -> Item
yellow = |class, stats| test_item("${class}\nRarity: Rare\nGood Thing\nThing\n--------\n${stats}")

test_item : Str -> Item
test_item = |text| Fixture.item("Item Class: ${text}")

one_each : Verdict.Orbs
one_each = { transmutation: 1, augmentation: 1, regal: 1, exalted: 1 }

test_profile : Verdict.Profile
test_profile = {
	..Fixture.profile,
	slots: [Wands, Boots, Gloves, Belts, Rings, LifeFlasks].map(
		|class| { class, needs_energy_shield: False },
	),
	weights: [
		{ stat: "+# to maximum Life", weight: 1 },
		{ stat: "+# to maximum Mana", weight: 1 },
		{ stat: "+# to Spirit", weight: 1 },
	],
}

# Gloves with 5 life are as good as any with 14 after one more stat, but not with 15.
expect [14, 15].map(|amount| advice(blue("Gloves", life(5)), wearing("Gloves", life(amount)))) == [
	(Upgrade, Ok(Augmentation)),
	(Disenchant, Err(NoOrb)),
]
expect {
	about = { ..wearing("Gloves", life(14)), orbs: { ..one_each, augmentation: 2 } }
	decided = Upgrade.decide(blue("Gloves", life(5)), about)
	decided.orb_tip == Ok({ orb: Augmentation, last_count: 2 })
}

# With three of a common orb, it can take two more stats.
expect {
	far = |amount, augmentation|
		Upgrade.decide(
			blue("Gloves", life(5)),
			{ ..wearing("Gloves", life(amount)), orbs: { ..one_each, augmentation } },
		)
	[far(24, 2).action, far(25, 3).action] == [Disenchant, Disenchant]
}

## Says that this many more good stats would beat what's worn.
beat : U64 -> Verdict.Reason
beat = |missing_stats| WouldBeat({ missing_stats, level_to_check: Err(LevelIsFine) })

expect {
	far = |amount, augmentation|
		Upgrade.decide(
			blue("Gloves", life(5)),
			{ ..wearing("Gloves", life(amount)), orbs: { ..one_each, augmentation } },
		)
	[far(24, 3).reason, far(14, 3).reason] == [beat(2), beat(1)]
}

ten_each : Verdict.Orbs
ten_each = { transmutation: 10, augmentation: 10, regal: 10, exalted: 10 }

# That's too hopeful when less than a third of the worn stats are good: 7 of 21 here, and then of
# 22.
expect {
	among = |others| {
		poor_gear = [Str.join_with(List.repeat("+1 to Accuracy", others), "\n")].map(
			|stats| yellow("Belts", stats),
		)
		gloves = yellow("Gloves", "+24 to maximum Life")
		advice(
			blue("Gloves", life(5)),
			{ ..known, worn: known.worn.concat(poor_gear).append(gloves), orbs: ten_each },
		).0
	}
	[among(14), among(15)] == [Upgrade, Disenchant]
}

# A Regal Orb takes two good stats, or one with three orbs. It only counts on one more.
expect {
	full = |stats, worn, regal|
		advice(
			blue("Gloves", stats),
			{ ..wearing("Gloves", life(worn)), orbs: { ..one_each, augmentation: 0, regal } },
		).0
	two_good = "+5 to maximum Life\n+5 to maximum Mana"
	one_good = "+10 to maximum Life\n+5 to Accuracy"
	[
		full(two_good, 19, 1),
		full(two_good, 20, 10),
		full(one_good, 19, 2),
		full(one_good, 19, 3),
	] == [Upgrade, Disenchant, Disenchant, Upgrade]
}

# An Exalted Orb takes three, or two with three orbs, and the last one is kept.
expect {
	worth_it = |stats, exalted|
		advice(
			yellow("Gloves", stats),
			{ ..wearing("Gloves", life(19)), orbs: { ..Verdict.no_orbs, exalted } },
		).0
	two_good = "+5 to maximum Life\n+5 to maximum Mana"
	[
		worth_it("${two_good}\n+1 to Spirit", 1),
		worth_it("${two_good}\n+1 to Spirit", 2),
		worth_it(two_good, 2),
		worth_it(two_good, 3),
	] == [Disenchant, Upgrade, Disenchant, Upgrade]
}

# An orb is no use on an item that's full, corrupted, for another build, or for a higher level or
# more of an attribute.
expect [
	blue("Gloves", "+5 to maximum Life\n+1 to Accuracy"),
	blue("Gloves", "+5 to maximum Life\nCorrupted"),
	blue("Helmets", life(5)),
	blue("Gloves", "Requires: Level 9\n+5 to maximum Life"),
	blue("Gloves", "Requires: 9 (unmet) Str\n+5 to maximum Life"),
	blue("Life Flasks", life(5)),
].map(
	|item| {
		worn = wearing(item.class.name(), life(5))
		advice(item, { ..worn, orbs: { ..one_each, regal: 0 } }).0
	},
) == [Disenchant, Disenchant, Disenchant, Disenchant, Disenchant, Disenchant]

# An orb that the game refuses to use on an item is left for another one.
expect {
	gloves = blue("Gloves", life(9))
	belt = blue("Belts", life(5))
	about = { ..known, worn: [gloves, belt], orbs: { ..Verdict.no_orbs, augmentation: 1 } }
	improved_by = |refused|
		[gloves, belt].map(
			|item| Upgrade.improve(item, { ..about, refused }).map_ok(|{ orb, .. }| orb),
		)
	[
		improved_by(Err(NoneRefused)),
		improved_by(Ok({ item: gloves, orbs: [Augmentation] })),
		improved_by(Ok({ item: gloves, orbs: [Exalted] })),
	] == [
		[Ok(Augmentation), Err(NoOrb)],
		[Err(NoOrb), Ok(Augmentation)],
		[Ok(Augmentation), Err(NoOrb)],
	]
}

# Nothing is known to be good about either of these.
expect advice(
	test_item("Gloves\nRarity: Normal\nThing"),
	{ ..known, worn: known.worn.append(blue("Gloves", "+1 to Accuracy\n+1 to Accuracy")) },
).0 == Sell
expect advice(test_item("Gloves\nRarity: Normal\nThing"), wearing("Gloves", life(5))) == (
	Upgrade,
	Ok(Transmutation),
)

# What an item replaces can be what makes it wearable, when it gives an attribute the item needs.
# Gems can need it too, but a loss of less than 5 is too small to say.
expect {
	reasons = |requirements, stats| {
		gloves = blue("Gloves", "Requires: ${requirements}\n+15 to maximum Life")
		about = {
			..known,
			worn: [
				yellow("Gloves", "+5 to maximum Life\n${stats}"),
				yellow("Belts", "+9 to Intelligence"),
			],
		}
		[
			Upgrade.decide(gloves, about).reason,
			Upgrade.buy(gloves, about, { price: Ok(1), gold: Ok(100) }).reason,
		]
	}
	intelligence = { name: Intelligence, amount: 20, is_unmet: False }
	strength = { name: Strength, amount: 9, is_unmet: False }
	[
		reasons("Level 5, 20 Int", "+9 to Intelligence"),
		reasons("20 Int, 9 Str", "+9 to all Attributes"),
		reasons("20 Int", "+9 to Strength"),
		reasons("Level 5", "+9 to Intelligence"),
		reasons("Level 5", "+4 to Intelligence"),
		reasons("20 (unmet) Int", "+9 to Intelligence"),
	] == [
		List.repeat(BetterIfYouKeep([intelligence]), 2),
		List.repeat(BetterIfYouKeep([intelligence, strength]), 2),
		List.repeat(BetterButLoses({ attributes: [strength], is_needed_by_gear: False }), 2),
		List.repeat(
			BetterButLoses({
				attributes: [{ name: Intelligence, amount: 9, is_unmet: False }],
				is_needed_by_gear: False,
			}),
			2,
		),
		[Better, Better],
		List.repeat(
			Needs({
				missing: [Attribute({ ..intelligence, is_unmet: True })],
				near: [{ name: Intelligence, passives: 1 }],
			}),
			2,
		),
	]
}

## What each of some items would be.
actions : List(Item), Upgrade.Known -> List(Verdict.Action)
actions = |found, about| Upgrade.judge({ ..about, found }).map(|verdict| verdict.action)

well_dressed : Upgrade.Known
well_dressed = {
	..known,
	worn: wearing("Gloves", life(14)).worn.append(
		yellow(
			"Belts",
			"+14 to maximum Life\n${Str.join_with(List.repeat("+1 to Accuracy", 5), "\n")}",
		),
	),
}

# The closest one gets the only orb. With more, each slot gets one.
expect {
	found = [
		blue("Gloves", life(5)),
		blue("Belts", life(6)),
		blue("Gloves", life(7)),
		blue("Gloves", life(7)),
	]
	owning = |augmentation| actions(found, { ..well_dressed, orbs: { ..one_each, augmentation } })
	[owning(0), owning(1), owning(2), owning(9)] == [
		List.repeat(Disenchant, 4),
		[Disenchant, Disenchant, Upgrade, Disenchant],
		[Disenchant, Upgrade, Upgrade, Disenchant],
		[Disenchant, Upgrade, Upgrade, Disenchant],
	]
}

# What's worn needs the orb more, and so does what's about to be, which is better to begin with.
expect {
	find = blue("Gloves", life(7))
	with_ring = { ..well_dressed, worn: well_dressed.worn.append(blue("Rings", life(10))) }
	actions([find], with_ring) == [Disenchant]
}
expect {
	find = blue("Gloves", life(7))
	better_belt = blue("Belts", life(15))
	actions([find, better_belt], well_dressed) == [Disenchant, Wear]
}
expect {
	better_belt = blue("Belts", life(15))
	actions([blue("Belts", life(14)), better_belt], { ..well_dressed, orbs: ten_each }) == [
		Disenchant,
		Wear,
	]
}
expect advice(blue("Belts", life(15)), well_dressed) == (Wear, Ok(Augmentation))

## What the card says about some gloves for sale, with 100 gold.
for_sale :
	Item,
	{ price : U64, about : Upgrade.Known } -> {
		action : Verdict.Action,
		reason : Verdict.Reason,
		orb : Try(Verdict.Orb, [NoOrb]),
	}
for_sale = |item, { price, about }| {
	{ action, reason, orb_tip, .. } = Upgrade.buy(item, about, { price: Ok(price), gold: Ok(100) })
	{ action, reason, orb: orb_tip.map_ok(|tip| tip.orb) }
}

no_better : { action : Verdict.Action, reason : Verdict.Reason, orb : Try(Verdict.Orb, [NoOrb]) }
no_better = { action: DontBuy, reason: Recycle(NoBetter), orb: Err(NoOrb) }

# Only a cheap item is worth the risk, when one stat is enough and the orb is there to be used.
expect {
	gloves = blue("Gloves", life(5))
	near = wearing("Gloves", life(14))
	[
		for_sale(gloves, { price: 25, about: near }),
		for_sale(gloves, { price: 26, about: near }),
		for_sale(gloves, { price: 25, about: { ..wearing("Gloves", life(24)), orbs: ten_each } }),
		for_sale(gloves, { price: 25, about: { ..near, orbs: Verdict.no_orbs } }),
		for_sale(gloves, { price: 25, about: { ..near, found: [blue("Gloves", life(6))] } }),
	] == [
		{ action: BuyToUpgrade, reason: beat(1), orb: Ok(Augmentation) },
		no_better,
		no_better,
		no_better,
		no_better,
	]
}
expect {
	gloves = blue("Gloves", "Requires: Level 8\n+5 to maximum Life")
	about = wearing("Gloves", life(14))
	sold_at = |level| for_sale(gloves, { price: 1, about: { ..about, level } })
	[Ok(100), Err(UnknownLevel)].map(|level| sold_at(level).reason) == [
		WouldBeat({ missing_stats: 1, level_to_check: Err(LevelIsFine) }),
		WouldBeat({ missing_stats: 1, level_to_check: Ok(8) }),
	]
}
expect {
	sold = for_sale(blue("Gloves", life(15)), { price: 100, about: wearing("Gloves", life(14)) })
	sold.action == Buy
}
expect {
	priced = { price: Err(Unclear), gold: Ok(100) }
	Upgrade.buy(blue("Gloves", life(5)), wearing("Gloves", life(14)), priced).action == DontBuy
}

suggested_for : Str -> Try(Verdict.Orb, [NoOrb])
suggested_for = |text| {
	item = test_item(text)
	Upgrade.improve(item, { ..known, worn: [item], orbs: { ..one_each, exalted: 2 } })
		.map_ok(|tip| tip.orb)
}

# What's worn gets a common orb whenever there's room, but what its base comes with has to be told
# apart.
expect ["", " (implicit)"].map(
	|tag| suggested_for(
		\\Rings
		\\Rarity: Magic
		\\Ring of Skill
		\\--------
		\\+9 to Strength${tag}
		\\--------
		\\+9 to maximum Life
	),
) == [Err(NoOrb), Ok(Augmentation)]
expect ["Rings", "Life Flasks"].map(
	|class| suggested_for(
		\\${class}
		\\Rarity: Magic
		\\Thing of Skill
		\\--------
		\\+9 to maximum Life
		\\+9 to maximum Mana
	),
) == [Ok(Regal), Err(NoOrb)]

# The menu shows any orb, and only some are counted.
expect ["Regal Orb", "Artificer's Orb", "Orb of Alchemy", "Chaos Orb"].map(Upgrade.menu_orb) == [
	Counted(Regal),
	Artificers,
	Material(Alchemy),
	Unknown,
]

## What the crafting menu's card says about an orb on some gloves.
crafting :
	Item,
	{
		orb : Str,
		known : Upgrade.Known,
	} -> { action : Verdict.Action, reason : Upgrade.Reason }
crafting = |item, { orb, known: about }|
	Upgrade.craft(item, { orb: Upgrade.menu_orb(orb), known: about })

# The menu agrees with the item's own card, even when the orbs haven't been counted.
expect [life(5), "+5 to Accuracy"].map(
	|stats| crafting(
		blue("Gloves", stats),
		{
			orb: "Orb of Augmentation",
			known: { ..wearing("Gloves", life(14)), orbs: Verdict.no_orbs },
		},
	),
) == [
	{ action: UseIt, reason: WouldBeat({ missing_stats: 1, level_to_check: Err(LevelIsFine) }) },
	{ action: SaveIt, reason: TooFewGoodStats },
]
expect crafting(
	blue("Gloves", "Requires: 9 (unmet) Str\n+15 to maximum Life"),
	{ orb: "Orb of Augmentation", known: wearing("Gloves", life(14)) },
) == {
	action: SaveIt,
	reason: AsItIs(
		Needs({
			missing: [Attribute({ name: Strength, amount: 9, is_unmet: True })],
			near: [{ name: Strength, passives: 1 }],
		}),
	),
}
expect {
	worn_gloves = blue("Gloves", "+5 to maximum Life\n+5 to Accuracy")
	about = { ..known, worn: [worn_gloves] }
	[
		crafting(worn_gloves, { orb: "Regal Orb", known: about }),
		crafting(worn_gloves, { orb: "Regal Orb", known: { ..about, orbs: ten_each } }),
	] == [
		{ action: SaveIt, reason: TooFewGoodStats },
		{ action: UseIt, reason: Adds({ orb: Regal, good_stats: 1 }) },
	]
}
expect {
	worn_gloves = yellow("Gloves", "+5 to maximum Life\n+5 to maximum Mana\n+5 to Spirit")
	reason_with = |exalted| {
		about = { ..known, worn: [worn_gloves], orbs: { ..one_each, exalted } }
		crafting(worn_gloves, { orb: "Exalted Orb", known: about }).reason
	}
	[1, 2].map(reason_with) == [LastOne, Adds({ orb: Exalted, good_stats: 3 })]
}

# More energy shield is a good stat on armour, where it's part of the item's.
expect {
	worn_gloves = blue(
		"Gloves",
		"Energy Shield: 30\n50% increased Energy Shield\n+5 to maximum Life",
	)
	about = {
		..known,
		worn: [worn_gloves],
		profile: { ..test_profile, energy_shield_weight: 0.5 },
	}
	crafted = Upgrade.craft(worn_gloves, { orb: Counted(Regal), known: about })
	crafted.reason == Adds({ orb: Regal, good_stats: 2 })
}

# Gear the build doesn't wear is kept for another, whatever the orb.
expect {
	helmet = blue("Helmets", "+5 to maximum Life")
	[Counted(Augmentation), Artificers, Unknown].map(
		|orb| Upgrade.craft(helmet, { orb, known: { ..known, worn: [helmet] } }),
	) == List.repeat({ action: SaveIt, reason: NotForBuild }, 3)
}

# The menu wouldn't offer an orb for a full item, so two lines must be from one modifier.
expect {
	gloves = blue("Gloves", "+5 to maximum Life\n+5 to Accuracy")
	crafted = crafting(gloves, { orb: "Orb of Augmentation", known: wearing("Gloves", life(14)) })
	crafted.action == UseIt
}

## Which items the orbs go on, in order.
served : List(Item), Upgrade.Known -> List(Str)
served = |worn, about|
	Upgrade.uses({ ..about, worn }).map(
		|{ orb, item, .. }| "${Verdict.orb_name(orb)} on ${item.class.name()}",
	)

# What's worth the most goes first, not what has the most good stats. A flask comes last.
expect {
	strong_gloves = blue("Gloves", "+30 to maximum Life\n+1 to Accuracy")
	two_weak_stats = blue("Belts", "+5 to maximum Life\n+5 to maximum Mana")
	served([two_weak_stats, strong_gloves], { ..known, orbs: { ..Verdict.no_orbs, regal: 3 } }) == [
		"Regal Orb on Gloves",
		"Regal Orb on Belts",
	]
}
expect served([blue("Life Flasks", life(30)), blue("Gloves", life(5))], known) == [
	"Orb of Augmentation on Gloves",
]

# From level 26, a flask gets orbs like gear does, but only when there's one left for it.
expect {
	flask = test_item("Life Flasks\nRarity: Normal\nFlask\n---\nRecovers 90 Life over 5 Seconds")
	gloves = test_item("Gloves\nRarity: Normal\nMitts")
	on_both = |level, transmutation|
		served(
			[flask, gloves],
			{ ..known, level, orbs: { ..Verdict.no_orbs, transmutation } },
		)
	[on_both(Ok(26), 1), on_both(Ok(26), 2), on_both(Ok(25), 2), on_both(Err(UnknownLevel), 2)] == [
		["Orb of Transmutation on Gloves"],
		["Orb of Transmutation on Gloves", "Orb of Transmutation on Life Flasks"],
		["Orb of Transmutation on Gloves"],
		["Orb of Transmutation on Gloves"],
	]
}

# The flask's own card and the crafting menu agree.
expect {
	flask = blue("Life Flasks", life(30))
	advice_at = |level| {
		about = { ..known, level: Ok(level), worn: [flask] }
		(
			Upgrade.improve(flask, about).map_ok(|{ orb, .. }| orb),
			crafting(flask, { orb: "Orb of Augmentation", known: about }),
		)
	}
	[25, 26].map(advice_at) == [
		(Err(NoOrb), { action: SaveIt, reason: FlasksWaitUntil(26) }),
		(Ok(Augmentation), { action: UseIt, reason: Adds({ orb: Augmentation, good_stats: 1 }) }),
	]
}

# What a belt comes with is there on any other like it, so it doesn't count.
expect served(
	[
		blue("Belts", "+30 to maximum Life (implicit)\n--------\n+4 to maximum Life"),
		blue("Gloves", life(5)),
	],
	known,
) == ["Orb of Augmentation on Gloves"]

# An Orb of Augmentation takes a good stat, or three orbs.
expect [2, 3].map(
	|augmentation| served(
		[blue("Gloves", "+5 to Accuracy")],
		{ ..known, orbs: { ..Verdict.no_orbs, augmentation } },
	),
) == [[], ["Orb of Augmentation on Gloves"]]

# An upgrade that takes two stats takes both orbs, so another can't count on the second one.
expect {
	about = |regal| {
		..well_dressed,
		worn: well_dressed.worn.map(
			|item| if (item.class == Boots) item else yellow(
				item.class.name(),
				"+24 to maximum Life\n+1 to Accuracy",
			),
		),
		orbs: { ..Verdict.no_orbs, augmentation: 9, regal },
	}
	[0, 1, 2].map(
		|regal| actions([blue("Gloves", life(6)), blue("Belts", life(5))], about(regal)),
	) == [[Disenchant, Disenchant], [Upgrade, Disenchant], [Upgrade, Upgrade]]
}

# Worn gear gets nothing when there's something better in the bag to wear now or within two levels.
expect {
	gloves = blue("Gloves", life(5))
	better_at = |level|
		blue("Gloves", "Requires: Level ${level.to_str()}\n+50 to maximum Life\n+1 to Accuracy")
	[8, 10, 11].map(|level| served([gloves], { ..known, found: [better_at(level)] })) == [
		[],
		[],
		["Orb of Augmentation on Gloves"],
	]
}
expect {
	gloves = blue("Gloves", life(5))
	better_at = |level|
		blue("Gloves", "Requires: Level ${level.to_str()}\n+50 to maximum Life\n+1 to Accuracy")
	[8, 10, 11].map(
		|level| Upgrade.staying({ ..known, worn: [gloves], found: [better_at(level)] }),
	) == [[], [], [gloves]]
}
expect {
	gloves = blue("Gloves", life(5))
	better_at = |level|
		blue("Gloves", "Requires: Level ${level.to_str()}\n+50 to maximum Life\n+1 to Accuracy")
	crafting(
		gloves,
		{ orb: "Orb of Augmentation", known: { ..known, worn: [gloves], found: [better_at(10)] } },
	) == {
		action: SaveIt,
		reason: BetterInBag,
	}
}

# A better item that only lacks an attribute can take long to wear, so worn gear still gets the orb.
expect {
	gloves = blue("Gloves", life(5))
	lacking = {
		..known,
		worn: [gloves],
		found: [
			blue("Gloves", "Requires: Level 8, 9 (unmet) Str\n+50 to maximum Life\n+1 to Accuracy"),
		],
	}
	served([gloves], lacking) == ["Orb of Augmentation on Gloves"]
}
expect {
	gloves = blue("Gloves", life(5))
	lacking = {
		..known,
		worn: [gloves],
		found: [
			blue("Gloves", "Requires: Level 8, 9 (unmet) Str\n+50 to maximum Life\n+1 to Accuracy"),
		],
	}
	Upgrade.staying(lacking) == [gloves]
}
expect {
	gloves = blue("Gloves", life(5))
	lacking = {
		..known,
		worn: [gloves],
		found: [
			blue("Gloves", "Requires: Level 8, 9 (unmet) Str\n+50 to maximum Life\n+1 to Accuracy"),
		],
	}
	crafting(gloves, { orb: "Orb of Augmentation", known: lacking }).action == UseIt
}

# The menu names what needs the orb more, but only when there isn't enough for both.
expect {
	gloves = blue("Gloves", life(5))
	saved_for = |other, augmentation| {
		about = { ..known, worn: [gloves, other], orbs: { ..Verdict.no_orbs, augmentation } }
		crafting(gloves, { orb: "Orb of Augmentation", known: about }).reason
	}
	worn_for = |class| NeedsItMore({ name: "Thing of Skill", class, is_worn: True })
	[
		saved_for(blue("Boots", life(9)), 1),
		saved_for(blue("Belts", life(9)), 1),
		saved_for(blue("Rings", life(9)), 1),
		saved_for(blue("Belts", life(9)), 2),
	] == [
		worn_for(Boots),
		worn_for(Belts),
		worn_for(Rings),
		Adds({ orb: Augmentation, good_stats: 1 }),
	]
}

## Gear with two good stats, with or without a socket.
keeper : Str, { life : U64, others : Str } -> Item
keeper = |class, stats|
	blue(class, "${stats.others}+${stats.life.to_str()} to maximum Life\n+1 to maximum Mana")

# An Artificer's Orb goes on a weapon first, then on the armour that's worth the most. Anything else
# can't have a socket, and one is enough.
expect {
	wand = keeper("Wands", { life: 3, others: "" })
	gloves = keeper("Gloves", { life: 5, others: "" })
	boots = keeper("Boots", { life: 9, others: "" })
	about = { ..known, worn: [gloves, keeper("Rings", { life: 30, others: "" }), boots, wand] }
	Upgrade.without_socket(about) == [wand, boots, gloves]
}
expect {
	open_gloves = keeper("Gloves", { life: 5, others: "Sockets: S\n--------\n" })
	Upgrade.without_socket({
		..known,
		worn: [
			open_gloves,
			blue("Boots", life(5)),
			keeper("Wands", { life: 5, others: "Corrupted\n" }),
		],
	}) == []
}

# The menu goes by the same order, and by how many there are in the bag.
expect {
	gloves = keeper("Gloves", { life: 5, others: "" })
	boots = keeper("Boots", { life: 9, others: "" })
	stack = test_item(
		\\Stackable Currency
		\\Rarity: Currency
		\\Artificer's Orb
		\\--------
		\\Stack Size: 2/20
	)
	about = { ..known, worn: [gloves, boots] }
	better_gloves = keeper("Gloves", { life: 50, others: "" })
	add_to = |item, found| crafting(item, { orb: "Artificer's Orb", known: { ..about, found } })
	[
		add_to(boots, []),
		add_to(gloves, []),
		add_to(gloves, [stack]),
		add_to(gloves, [stack, better_gloves]),
		add_to(blue("Gloves", life(50)), []),
	] == [
		{ action: UseIt, reason: AddsSocket },
		{
			action: SaveIt,
			reason: NeedsItMore({ name: "Thing of Skill", class: Boots, is_worn: True }),
		},
		{ action: UseIt, reason: AddsSocket },
		{ action: SaveIt, reason: BetterInBag },
		{ action: SaveIt, reason: NeedsTwoGoodStats },
	]
}

## A build that changes to staves at level 31.
staves_later : Verdict.Profile
staves_later = {
	..test_profile,
	slots: test_profile.slots.append({ class: Sceptres, needs_energy_shield: False }),
	later_slots: [{ slot: { class: Staves, needs_energy_shield: False }, needs: [Level(31)] }],
}

# A staff is judged against the wand and sceptre together: 19 life doesn't beat 10 and 9.
expect {
	held = [blue("Wands", life(10)), blue("Sceptres", life(9))]
	profile = Verdict.wanted_now(staves_later, { level: Ok(31), skills: [], worn: [] })
	about = { ..known, worn: held, level: Ok(31), orbs: Verdict.no_orbs, profile }
	[19, 20].map(|amount| Upgrade.decide(yellow("Staves", life(amount)), about).action) == [
		Disenchant,
		Wear,
	]
}

# No orb goes on a staff before its level, and the menu says why.
expect {
	staff = blue("Staves", life(5))
	about = { ..known, orbs: ten_each, profile: staves_later }
	crafted = Upgrade.craft(staff, { orb: Counted(Augmentation), known: about })
	(Upgrade.decide(staff, about).orb_tip, crafted) == (
		Err(NoOrb),
		{ action: SaveIt, reason: UsedFrom([Level(31)]) },
	)
}

# Two levels before, what a better staff takes the place of isn't worth anything that can't be
# undone.
expect {
	held = [blue("Wands", life(10)), blue("Sceptres", life(9))]
	staying = |level| {
		found = [yellow("Staves", life(20))]
		Upgrade.staying({ ..known, worn: held, found, level: Ok(level), profile: staves_later })
	}
	[28, 29].map(staying) == [held, []]
}

# Of two finds to wear in the same place, the one that isn't the best says which one is. One that
# can't be worn yet, or goes somewhere else, isn't better still.
expect {
	better_finds = |found|
		Upgrade.judge({ ..wearing("Gloves", life(5)), found, orbs: Verdict.no_orbs })
			.map(|{ better_find, .. }| better_find)
	named = |name, { class, stats }|
		test_item("${class}\nRarity: Magic\n${name}\n--------\n${stats}")
	good = named("Good Gloves", { class: "Gloves", stats: life(9) })
	best = named("Best Gloves", { class: "Gloves", stats: life(12) })
	later = named("Later Gloves", { class: "Gloves", stats: "Requires: Level 90\n${life(40)}" })
	belt = named("Belt", { class: "Belts", stats: life(40) })
	useless = named("Useless Gloves", { class: "Gloves", stats: life(1) })
	better = named("Better Gloves", { class: "Gloves", stats: life(11) })
	[
		better_finds([good, better, best]),
		better_finds([good, later, belt, useless]),
		better_finds([good, good]),
		better_finds([useless, best]),
	] == [
		[Ok("Best Gloves"), Ok("Best Gloves"), Err(NoneBetter)],
		List.repeat(Err(NoneBetter), 4),
		List.repeat(Err(NoneBetter), 2),
		List.repeat(Err(NoneBetter), 2),
	]
}

## What a material is for, as the name of the gear to use it on or why to save it.
use_at : U64, Verdict.Material, Upgrade.Known -> Str
use_at = |level, material, about|
	match Upgrade.material_use(material, { ..about, level: Ok(level) }, { is_unsure: |_| False }) {
		UseOn({ gear, is_worn }) => if (is_worn) "worn ${gear.name}" else "found ${gear.name}"
		SaveUntil(needed_level) => "level ${needed_level.to_str()}"
		NoneGoodEnough => "none good enough"
		NothingTakesIt => "nothing"
	}

white : Str, { name : Str, level : U64 } -> Item
white = |class, { name, level }|
	test_item(
		\\${class}
		\\Rarity: Normal
		\\${name}
		\\--------
		\\Requires: Level ${level.to_str()}
	)

with_amulets : Upgrade.Known
with_amulets = {
	slot = |class| { class, needs_energy_shield: False }
	{ ..known, profile: { ..test_profile, slots: test_profile.slots.append(slot(Amulets)) } }
}

# An Orb of Alchemy goes on a white weapon first, then on an amulet. Other gear isn't worth one.
expect {
	gloves = white("Gloves", { name: "Mitts", level: 5 })
	amulet = white("Amulets", { name: "Old Amulet", level: 5 })
	wand = white("Wands", { name: "Old Wand", level: 5 })
	use_with = |worn| use_at(8, Alchemy, { ..with_amulets, worn })
	[
		use_with([gloves, amulet, wand]),
		use_with([gloves, amulet]),
		use_with([gloves]),
		use_with([blue("Wands", "+1 to Accuracy")]),
	] == ["worn Old Wand", "worn Old Amulet", "none good enough", "none good enough"]
}

# It isn't for a base the character has left behind.
expect {
	about = { ..known, worn: [white("Wands", { name: "Old Wand", level: 5 })] }
	[15, 16].map(|level| use_at(level, Alchemy, about)) == ["worn Old Wand", "none good enough"]
}

# A white one that was found is worth it when one good stat would beat what's worn.
expect {
	wand = white("Wands", { name: "New Wand", level: 5 })
	use_beside = |amount|
		use_at(
			8,
			Alchemy,
			{ ..known, worn: known.worn.append(blue("Wands", life(amount))), found: [wand] },
		)
	[use_beside(9), use_beside(30)] == ["found New Wand", "none good enough"]
}

## Gear with two good stats, and these lines above them.
good_gear : Str, { life : U64, top : Str } -> Item
good_gear = |class, { life: amount, top }|
	test_item(
		\\${class}
		\\Rarity: Magic
		\\${class} of Life ${amount.to_str()}
		\\--------
		\\${top}
		\\--------
		\\${life(amount)}
		\\+1 to maximum Mana
	)

quality_profile : Verdict.Profile
quality_profile = {
	..test_profile,
	energy_shield_weight: 1,
	granted_skills: [{ class: Wands, skill: "Bone Blast", bases: ["Bone Wand"] }],
}

# Quality goes on what's worth the most, has energy shield and isn't at 20% yet, from level 30 on.
expect {
	gloves = good_gear("Gloves", { life: 5, top: "Energy Shield: 9" })
	boots = good_gear("Boots", { life: 9, top: "Quality: +19%\nEnergy Shield: 9" })
	full_boots = good_gear("Boots", { life: 9, top: "Quality: +20%\nEnergy Shield: 9" })
	plain_boots = good_gear("Boots", { life: 9, top: "Armour: 9" })
	dressed = |worn| { ..known, worn, profile: quality_profile }
	[
		use_at(30, Scrap, dressed([gloves, boots])),
		use_at(30, Scrap, dressed([gloves, full_boots])),
		use_at(30, Scrap, dressed([gloves, plain_boots])),
		use_at(30, Scrap, dressed([full_boots, plain_boots])),
		use_at(29, Scrap, dressed([gloves, boots])),
		use_at(30, Scrap, { ..known, worn: [gloves, boots] }),
	] == [
		"worn Boots of Life 9",
		"worn Gloves of Life 5",
		"worn Gloves of Life 5",
		"none good enough",
		"level 30",
		"nothing",
	]
}

# An unknown level is no reason to use it.
expect Upgrade.material_use(
	Scrap,
	{ ..known, level: Err(UnknownLevel), profile: quality_profile },
	{ is_unsure: |_| False },
) == SaveUntil(30)

# An etcher is only for a skill this build uses, and a whetstone for a martial weapon.
expect {
	wand = |skill| good_gear("Wands", { life: 5, top: "Grants Skill: Level 3 ${skill}" })
	bow = good_gear("Bows", { life: 5, top: "Item Level: 5" })
	with_bow = {
		..quality_profile,
		slots: quality_profile.slots.append({ class: Bows, needs_energy_shield: False }),
	}
	use_on = |material, item, profile| use_at(30, material, { ..known, worn: [item], profile })
	[
		use_on(Etcher, wand("Bone Blast"), quality_profile),
		use_on(Etcher, wand("Spark"), { ..quality_profile, granted_skills: [] }),
		use_on(Etcher, bow, with_bow),
		use_on(Whetstone, wand("Bone Blast"), quality_profile),
		use_on(Whetstone, wand("Bone Blast"), with_bow),
		use_on(Whetstone, bow, with_bow),
	] == [
		"worn Wands of Life 5",
		"none good enough",
		"none good enough",
		"nothing",
		"none good enough",
		"worn Bows of Life 5",
	]
}

# A sceptre takes an etcher too.
expect {
	sceptre = good_gear("Sceptres", { life: 5, top: "Grants Skill: Level 3 Bone Blast" })
	profile = {
		..quality_profile,
		slots: [{ class: Sceptres, needs_energy_shield: False }],
		granted_skills: [{ class: Sceptres, skill: "Bone Blast", bases: [] }],
	}
	use_at(30, Etcher, { ..known, worn: [sceptre], profile }) == "worn Sceptres of Life 5"
}

# Gear that may have changed is left out.
expect {
	gloves = good_gear("Gloves", { life: 5, top: "Energy Shield: 9" })
	about = { ..known, worn: [gloves], level: Ok(30), profile: quality_profile }
	Upgrade.material_use(Scrap, about, { is_unsure: |item| item == gloves }) == NoneGoodEnough
}

# In the menu, a material is for the same gear as on its own card, whether it's worn or found.
expect {
	wand = white("Wands", { name: "Old Wand", level: 5 })
	gloves = white("Gloves", { name: "Mitts", level: 5 })
	action_on = |item, worn|
		crafting(item, { orb: "Orb of Alchemy", known: { ..known, worn } }).action
	[action_on(wand, [wand, gloves]), action_on(gloves, [wand, gloves]), action_on(gloves, [])]
		== [UseIt, SaveIt, SaveIt]
}
expect {
	wand = white("Wands", { name: "New Wand", level: 5 })
	worn = known.worn.append(blue("Wands", life(9)))
	crafting(wand, { orb: "Orb of Alchemy", known: { ..known, worn } }) == {
		action: UseIt,
		reason: MaterialFor({
			material: Alchemy,
			use: UseOn({ gear: wand, is_worn: False }),
		}),
	}
}
