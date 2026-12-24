import Flask
import Item
import Kind
import Level
import Play
import Reach
import Resisted
import Skill
import Start
import Support

## What to do with an item, given a build profile and what's worn in that slot.
Verdict := {
	action : Action,
	reason : Reason,
	score : Dec,
	worn_score : Dec,
	good_stats : List(Str),
	takes_off : TakesOff,

	## What the flask it would take the place of does.
	worn_flask : Try(Flask.Facts, [NotAFlask]),

	## What it would do to the resistances, if that decides it.
	resistance : Try(Resisted.Change, [NothingToSay]),

	## Another item that was found for the same place, if that's better still.
	better_find : Try(Str, [NoneBetter]),
	orb_tip : OrbTip,
}.{

	## What to do with an item, or with an orb, a material or the gold it's about. `Cards` words
	## each.
	Action : [
		Wear,
		Keep,
		Identify,
		Use,
		Upgrade,
		Sell,
		Disenchant,
		Salvage,
		Stash,
		QuestItem,
		Buy,
		BuyToUpgrade,
		DontBuy,
		DontBuyYet,
		YourCall,
		UseIt,
		SaveIt,
		PickThis,
		DontPickOne,
		NotForThisBuild,
		WorseThanYours,
		WorthATry,
		TryAnotherFirst,
		LookAgain,
		CantTellYet,
	]

	## Why an item is no use to this build.
	Waste : [
		NotForBuild,
		WantsSkill(Str),
		Unreachable(List(Item.AttributeNeeded)),
		Outgrown,
		SkillBeaten,
		NoBetter,
	]

	## What the character still lacks to wear an item.
	Missing : [Level(U64), Attribute(Item.AttributeNeeded)]

	## Why to do what the action says, for `Cards` to word. `Upgrade` says when an orb would make an
	## item better than what's worn, and `Advice` which skill a gem or a Jeweller's Orb is for and
	## where an Artificer's Orb goes.
	Reason : [
		UsesSkill,
		NotForBuild,
		ForQuest,
		UnknownKind,
		CharmForBelt,
		CouldSuit,
		Recycle(Waste),
		SalvageLater(Waste),
		TooPlainToDisenchant(Waste),
		Needs({ missing : List(Missing), near : List({ name : Item.Attribute, passives : U64 }) }),
		Better,
		WouldBeat({ missing_stats : U64, level_to_check : Try(U64, [LevelIsFine]) }),
		BetterIfYouKeep(List(Item.AttributeNeeded)),
		BetterButLoses({ attributes : List(Item.AttributeNeeded), is_needed_by_gear : Bool }),
		UniqueToIdentify,
		UniqueWithStats,
		UniqueWithoutStats,
		UncutSupport,
		UncutSkill,
		Shard(U64),
		Stack({ name : Str, count : U64 }),
		UselessRune,
		UnknownSkill,
		Rune(List({ gear : Str, stat : Str })),
		NeedsGold(U64),
		BetterAtLevel(U64),
		BetterFrom(List(Start.Need)),
		CantTellWorth,
		CutSkill(Str),
		LevelSkill({ skill : Str, to : U64, why : [UsedMost, UsedNow, NextInBuild] }),
		SeeSkills,
		NoneBelow(U64),
		MakeSupport(Support.Making),
		NoSupportToMake(Support.NoMaking),
		PutSupport(Support.Placing),
		NoPlaceForSupport(Support.NoPlacing),
		ArtificerFor({ count : U64, gear : Item, is_worn : Bool }),
		MaterialFor({ count : U64, material : Material, use : MaterialUse }),
		JewellerFor({ count : U64, skill : Str, next : Try(Str, [NoneNext]), sockets : U64 }),
	]

	## An Orb of Alchemy, an Armourer's Scrap, a Blacksmith's Whetstone or an Arcanist's Etcher. How
	## many there are isn't counted.
	Material : [Alchemy, Scrap, Whetstone, Etcher]

	## What to use a material on, or why to save it: until a level, until something that's worn is
	## good for it, or because the build never wears anything that is.
	MaterialUse : [
		UseOn({ gear : Item, is_worn : Bool }),
		SaveUntil(U64),
		NoneGoodEnough,
		NothingTakesIt,
	]

	## The orbs that are counted, and suggested for gear.
	Orb : [Transmutation, Augmentation, Regal, Exalted]

	## An orb to use, and how many there were when its stack was last read. Some can have been used
	## since.
	OrbTip : Try({ orb : Orb, last_count : U64 }, [NoOrb])

	## The kinds of gear that another kind takes the place of, and the skills this build wants that
	## go with them. A staff takes the place of what's in both hands. A ring takes the place of one
	## of two, which goes by its name.
	TakesOff : { gear : List(Kind.Class), skills : List(Str), one_of_two : List(Str) }

	## A kind of item that has to come with a skill, and the bases that do.
	GrantedSkill : { class : Kind.Class, skill : Str, bases : List(Str) }

	## How much a build wants each point of a stat, named as in the build file.
	Weight : { stat : Str, weight : Dec }

	## A kind of gear the build wears.
	Slot : { class : Kind.Class, needs_energy_shield : Bool }

	## What a build wants, from its build file.
	Profile : {
		slots : List(Verdict.Slot),

		## The gear the build only wears once the character has what it needs, until
		## [Verdict.wanted_now] finds it has.
		later_slots : List({ slot : Verdict.Slot, needs : List(Start.Need) }),

		## The skill some kinds of item have to come with, and the items that do.
		granted_skills : List(Verdict.GrantedSkill),
		energy_shield_weight : Dec,

		## From then on, armour is only worth a look when energy shield is all it has.
		pure_energy_shield_after_level : Try(U64, [NotSet]),
		weights : List(Verdict.Weight),

		## What the character resists, which says how much of a resistance's weight counts. A build
		## file has no such thing, so it's unknown until `Advice` fills it in.
		resisted : Resisted.Now,

		## The stats a search for gear looks for, named as in the weights, in the order they matter.
		search : Try(List(Str), [NotSet]),

		## By name, which can be without spaces and punctuation, such as "BoneCage", with the
		## build's note on each, in the build's order, and the character's level it's used from.
		## A skill that comes from gear, a passive or an ascendancy isn't cut from a gem.
		skills : List({ name : Str, note : Try(Str, [NoNote]), from_level : U64, is_cut : Bool }),

		## The skills the build wants levelled first, by name, if it says.
		level_order : List(Str),

		## The skills to give more support sockets with orbs, by name, in the order they get them.
		support_order : List(Str),

		## The supports for each skill, in the build's order.
		supports : List(Support.InSkill),
		plan : Reach.Plan,
		play : Play.Plan,
	}

	## The gear is what's worn besides an item and what that replaces.
	Player : { level : Level.Known, can_salvage : Bool, gear : Reach.Gear }

	## What the build wants now. Gear that has all it needs counts like the rest, and the gear that
	## waits keeps only what it still needs. A need that isn't known to be met, such as a level that
	## isn't known yet, isn't met.
	wanted_now : Profile, Start.Character -> Profile
	wanted_now = |profile, character| {
		waiting = profile.later_slots.map(
			|later| { ..later, needs: Start.unmet(later.needs, character) },
		)
		has_started = |{ needs, .. }| needs.is_empty()
		{
			..profile,
			slots: profile.slots.concat(waiting.keep_if(has_started).map(|{ slot, .. }| slot)),
			later_slots: waiting.drop_if(has_started),
		}
	}

	## Whether an item for sale is worth its price. What to do with it otherwise only matters once
	## it's owned, so this doesn't say.
	buy :
		Item,
		{
			worn_score : Dec,
			profile : Profile,
			player : Player,
			missing_gold : U64,
		} -> Verdict
	buy = |item, { worn_score, profile, player, missing_gold }| {
		# Being able to salvage leaves what to do until then out of the reason.
		owned = decide(item, { worn_score, profile, player: { ..player, can_salvage: True } })
		{ action, reason } = match owned.action {
			Wear if missing_gold > 0 => { action: DontBuyYet, reason: NeedsGold(missing_gold) }
			Wear if player.level.is_err() and item.level_needed > 0 => {
				action: Buy,
				reason: BetterAtLevel(item.level_needed),
			}
			Wear => { action: Buy, reason: owned.reason }
			Stash if Kind.is_gear(item.class) and item.rarity != Unique => {
				action: DontBuyYet,
				reason: owned.reason,
			}
			Stash if item.rarity != Unique => { action: DontBuy, reason: owned.reason }
			Keep if item.class == Charms => { action: YourCall, reason: owned.reason }
			Stash | Keep | Identify | Use | YourCall => { action: YourCall, reason: CantTellWorth }
			Upgrade
			| Sell
			| Disenchant
			| Salvage
			| QuestItem
			| Buy
			| BuyToUpgrade
			| DontBuy
			| DontBuyYet
			| UseIt
			| SaveIt
			| PickThis
			| DontPickOne
			| NotForThisBuild
			| WorseThanYours
			| WorthATry
			| TryAnotherFirst
			| LookAgain
			| CantTellYet => { action: DontBuy, reason: owned.reason }
		}
		{ ..owned, action, reason }
	}

	## What to do with an item as it is. `Upgrade` knows whether an orb could change that.
	decide : Item, { worn_score : Dec, profile : Profile, player : Player } -> Verdict
	decide = |item, { worn_score, profile, player }| {
		replaced = player.gear.replaced
		item_score = Verdict.score_beside([item], { replaced, profile })
		good_stats = item.stats.keep_if(|stat| worth_to(stat, { item, profile }) > 0)
		{ action, reason } = choose({ item, item_score, worn_score, profile, player })

		{
			action,
			reason,
			score: item_score,
			worn_score,
			good_stats: good_stats.map(|stat| shown_stat(stat, profile)),
			takes_off: if action == Wear {
				Verdict.takes_off(item.class, { replaced, profile })
			} else {
				{ gear: [], skills: [], one_of_two: [] }
			},
			worn_flask: replaced.keep_oks(|worn| worn.flask).first().map_err(|_| NotAFlask),
			resistance: if action == Wear {
				Resisted.why_better(profile.resisted, { item, replaced })
			} else if is_no_better(reason) and scores_more(item, { replaced, profile }) {
				Resisted.why_worse(profile.resisted, { item, replaced })
			} else {
				Err(NothingToSay)
			},
			better_find: Err(NoneBetter),
			orb_tip: no_orb_tip,
		}
	}

	## What wearing a kind of gear takes off, besides the only one of its kind.
	takes_off : Kind.Class, { replaced : List(Item), profile : Profile } -> TakesOff
	takes_off = |class, { replaced, profile }| {
		others = replaced.drop_if(|other| other.class == class)
		is_one_of_two = Kind.slots_for(class).len() == 2
		{
			gear: others.map(|other| other.class),
			skills: others.keep_oks(|other| wanted_skill(other, profile)),
			one_of_two: if (is_one_of_two) replaced.map(|ring| ring.name) else [],
		}
	}

	## How much the build wants some items in place of others, by what a resistance is worth then.
	score_beside : List(Item), { replaced : List(Item), profile : Profile } -> Dec
	score_beside = |items, { replaced, profile }| {
		now = profile.resisted
		left_out = |{ pattern, value }|
			value * weight_of(pattern, profile)
				* (1 - Resisted.share(pattern, { now, items, replaced }))
		items.map(|item| Verdict.score(item, profile) - item.stats.map(left_out).sum()).sum()
	}

	## How much the build wants an item, from its stats and their weights.
	score : Item, Profile -> Dec
	score = |item, profile| {
		# An armour piece's own energy shield already includes this modifier.
		is_shield = |stat| Item.is_same_stat(stat.pattern, "+# to maximum Energy Shield")
		is_flask = Kind.is_flask(item.class)
		counted = item.stats.drop_if(
			|stat| (item.energy_shield > 0 and is_shield(stat))
				or (is_flask and Flask.is_counted(stat.pattern)),
		)
		from_stats = counted.map(|stat| stat.value * weight_of(stat.pattern, profile)).sum()
		from_shield = item.energy_shield * profile.energy_shield_weight
		from_flask = item.flask.map_ok(Flask.score) ?? 0
		from_stats + from_shield + from_flask + skill_score(item, profile)
	}

	## How many there are of each orb.
	Orbs : { transmutation : U64, augmentation : U64, regal : U64, exalted : U64 }

	## None of any orb.
	no_orbs : Orbs
	no_orbs = { transmutation: 0, augmentation: 0, regal: 0, exalted: 0 }

	## The orb the game calls this, as on its stack and in the stash.
	orb_named : Str -> Try(Orb, [NotAnOrb])
	orb_named = |name|
		Verdict.every_orb.find_first(|orb| Verdict.orb_name(orb) == name).map_err(|_| NotAnOrb)

	## Every orb that's counted.
	every_orb : List(Orb)
	every_orb = [Transmutation, Augmentation, Regal, Exalted]

	## What the game calls an orb, on its stack and in the stash.
	orb_name : Orb -> Str
	orb_name = |orb|
		match orb {
			Transmutation => "Orb of Transmutation"
			Augmentation => "Orb of Augmentation"
			Regal => "Regal Orb"
			Exalted => "Exalted Orb"
		}

	## The material the game calls this, as on its stack.
	material_named : Str -> Try(Material, [NotAMaterial])
	material_named = |name|
		Verdict.every_material
			.find_first(|material| Verdict.material_name(material) == name)
			.map_err(|_| NotAMaterial)

	## Every material that can be used on gear and isn't counted.
	every_material : List(Material)
	every_material = [Alchemy, Scrap, Whetstone, Etcher]

	## What the game calls a material, on its stack.
	material_name : Material -> Str
	material_name = |material|
		match material {
			Alchemy => "Orb of Alchemy"
			Scrap => "Armourer's Scrap"
			Whetstone => "Blacksmith's Whetstone"
			Etcher => "Arcanist's Etcher"
		}

	## What the character lacks to use an item at a level: the level, then the attributes.
	missing_for : Item, Level.Known -> List(Missing)
	missing_for = |item, level| {
		attributes = item.attributes_needed.keep_if(|{ is_unmet, .. }| is_unmet).map(
			|attribute| Attribute(attribute),
		)
		if Level.is_below(level, item.level_needed) {
			[Level(item.level_needed)].concat(attributes)
		} else {
			attributes
		}
	}

	## One less of an orb, if there's any.
	use_one : Orbs, Orb -> Orbs
	use_one = |orbs, orb|
		Verdict.with_count(orbs, { orb, count: Verdict.count_of(orbs, orb).minus_saturated(1) })

	## Sets how many there are of one orb.
	with_count : Orbs, { orb : Orb, count : U64 } -> Orbs
	with_count = |orbs, { orb, count }|
		match orb {
			Transmutation => { ..orbs, transmutation: count }
			Augmentation => { ..orbs, augmentation: count }
			Regal => { ..orbs, regal: count }
			Exalted => { ..orbs, exalted: count }
		}

	## How many there are of one orb.
	count_of : Orbs, Orb -> U64
	count_of = |orbs, orb|
		match orb {
			Transmutation => orbs.transmutation
			Augmentation => orbs.augmentation
			Regal => orbs.regal
			Exalted => orbs.exalted
		}

	## The orb that turned one of some known items into this one, if any. The last orb of a stack
	## leaves nothing to count, so this is the only sign that it was used.
	spent_orb : { known : List(Item), now : Item } -> Try(Orb, [NoneSpent])
	spent_orb = |{ known, now }|
		known.keep_oks(|before| orb_between(before, now)).first().map_err(|_| NoneSpent)

	## What an item's own stats add to its score.
	worth_of_own : Item, Profile -> Dec
	worth_of_own = |item, profile|
		item.own_stats.map(|stat| worth_to(stat, { item, profile })).sum()

	## What one modifier adds to the item's score.
	worth_of : Str, { item : Item, profile : Profile } -> Dec
	worth_of = |modifier, { item, profile }| worth_to(Item.stat_of(modifier), { item, profile })

	## The rune that does the most for gear that's being worn. A rune can't be taken back out, so it
	## only goes on gear with two good stats, like the sockets from Artificer's Orbs.
	best_rune :
		List(Item),
		{ worn : List(Item), level : Level.Known, profile : Profile } -> Try(
			{ rune : Item, item : Item, stat : Str },
			[NoneFits],
		)
	best_rune = |runes, { worn, level, profile }| {
		is_open = |item| (item.socket == Empty or item.socket == Unsure) and !item.is_corrupted
		keepers = worn.keep_if(|item| is_open(item) and Verdict.is_keeper(item, profile))
		var $best = { worth: 0, found: Err(NoneFits) }
		for rune in runes.drop_if(|known| Level.is_below(level, known.level_needed)) {
			for { gear, stat } in rune.rune_effects {
				{ pattern, value } = Item.stat_of(stat)

				# A stat that's already there can be from a rune.
				has_stat = |item| item.stats.any(|known| Item.is_same_stat(known.pattern, pattern))
				is_for = |item| item.socket == Empty or !has_stat(item)
				fitting = keepers.keep_if(|item| Kind.is_named(gear, item.class) and is_for(item))
				for item in fitting {
					worth = worth_of_adding({ pattern, value }, { item, profile })
					if worth > $best.worth {
						$best = { worth, found: Ok({ rune, item, stat }) }
					}
				}
			}
		}
		$best.found
	}

	## Whether an item is worth something that can't be undone. A blue one with two good stats
	## lasts about as long as a yellow one.
	is_keeper : Item, Profile -> Bool
	is_keeper = |item, profile| {
		is_coloured = item.rarity == Magic or item.rarity == Rare
		good_stats = Verdict.count_good_stats(item, profile)
		is_coloured and Verdict.suits(item, profile) and good_stats >= 2
	}

	## How many of its own stats are good. Every item of its base has the rest, so those are no
	## reason to put anything into this one.
	count_good_stats : Item, Profile -> U64
	count_good_stats = |item, profile|
		item.own_stats.count_if(|stat| worth_to(stat, { item, profile }) > 0)

	## What this build still waits for before it uses an item, if it doesn't yet. Of several
	## slots it fits, the one with the lowest level counts, and one that waits for no level comes
	## first.
	used_from : Item, Profile -> Try(List(Start.Need), [NotLater])
	used_from = |item, profile| {
		waiting = profile.later_slots.keep_if(|{ slot, .. }| fits(item, slot))
			.map(|{ needs, .. }| needs)
		if Verdict.suits(item, profile) or missing_skill(item, profile).is_ok() {
			Err(NotLater)
		} else {
			waiting.sort_by(|needs| Start.only_level(needs) ?? 0).first().map_err(|_| NotLater)
		}
	}

	## Whether the skill an item grants is worth something to this build.
	grants_wanted_skill : Item, Profile -> Bool
	grants_wanted_skill = |item, profile| wanted_skill(item, profile).is_ok()

	## Whether this build uses the item.
	suits : Item, Profile -> Bool
	suits = |item, profile|
		profile.slots.any(|slot| fits(item, slot)) and missing_skill(item, profile).is_err()
}

choose : {
	item : Item,
	item_score : Dec,
	worn_score : Dec,
	profile : Verdict.Profile,
	player : Verdict.Player,
} -> {
	action : Verdict.Action,
	reason : Verdict.Reason,
}
choose = |{ item, item_score, worn_score, profile, player }| {
	unmet = item.attributes_needed.keep_if(|{ is_unmet, .. }| is_unmet)
	wanted = Reach.attributes.keep_if(
		|name| weight_of("+# to ${Item.attribute_name(name)}", profile) > 0 or weight_of(
			"+# to all Attributes",
			profile,
		) > 0,
	)
	used_from = Verdict.used_from(item, profile)
	reach = Reach.judge(unmet, profile.plan, { gear: player.gear, level: player.level, wanted })
	if item.rarity == Unique {
		unique_advice(item, profile)
	} else if item.rarity == Currency {
		currency_advice(item, profile)
	} else if item.class == SkillGems {
		if uses_skill(item.name, profile) {
			{ action: Keep, reason: UsesSkill }
		} else if Skill.cut_from(item.name).is_ok() {
			{ action: Stash, reason: NotForBuild }
		} else {
			{ action: YourCall, reason: UnknownSkill }
		}
	} else if item.is_for_quest() {
		{ action: QuestItem, reason: ForQuest }
	} else if item.class == Charms {
		{ action: Keep, reason: CharmForBelt }
	} else if !Kind.is_gear(item.class) {
		# Nothing else is ever recommended for recycling, so a jewel is safe.
		{ action: Keep, reason: UnknownKind }
	} else if !Verdict.suits(item, profile) and used_from.is_err() {
		recycle(
			item,
			{
				player,
				waste: missing_skill(item, profile)
					.map_ok(|skill| WantsSkill(skill)) ?? NotForBuild,
			},
		)
	} else if !never_reached(reach).is_empty() {
		recycle(item, { player, waste: Unreachable(never_reached(reach)) })
	} else if !item.is_identified and is_outgrown(item, { profile, level: player.level }) {
		recycle(item, { player, waste: Outgrown })
	} else if !item.is_identified and is_beaten_for_its_skill(item, { worn_score, profile }) {
		recycle(item, { player, waste: SkillBeaten })
	} else if !item.is_identified {
		{ action: Identify, reason: CouldSuit }
	} else if item_score <= worn_score {
		recycle(item, { player, waste: NoBetter })
	} else {
		match used_from {
			Ok(needs) => { action: Stash, reason: BetterFrom(needs) }
			Err(NotLater) if !Verdict.missing_for(item, player.level).is_empty() => {
				action: Stash,
				reason: Needs({
					missing: Verdict.missing_for(item, player.level),
					near: near(reach),
				}),
			}
			Err(NotLater) => { action: Wear, reason: better_reason(item, player.gear) }
		}
	}
}

## A unique's special effects can't be scored, so this never says to wear or recycle one.
unique_advice : Item, Verdict.Profile -> { action : Verdict.Action, reason : Verdict.Reason }
unique_advice = |item, profile|
	if !item.is_identified {
		{ action: Identify, reason: UniqueToIdentify }
	} else if item.stats.any(|stat| worth_to(stat, { item, profile }) > 0) {
		{ action: Keep, reason: UniqueWithStats }
	} else {
		{ action: Stash, reason: UniqueWithoutStats }
	}

currency_advice : Item, Verdict.Profile -> { action : Verdict.Action, reason : Verdict.Reason }
currency_advice = |item, profile| {
	is_wanted = |pattern|
		weight_of(
			pattern,
			profile,
		) > 0 or (profile.energy_shield_weight > 0 and increases_energy_shield(pattern))
	useful = item.rune_effects.keep_if(
		|effect| profile.slots.any(|slot| Kind.is_named(effect.gear, slot.class)) and is_wanted(
			Item.stat_of(effect.stat).pattern,
		),
	)
	if contains_name(item.name, "Uncut Support Gem") {
		{ action: Use, reason: UncutSupport }
	} else if item.class == UncutGems {
		{ action: Use, reason: UncutSkill }
	} else if item.name.ends_with(" Shard") {
		{ action: Keep, reason: Shard(item.stack_size) }
	} else if item.rune_effects.is_empty() {
		{ action: Keep, reason: Stack({ name: item.name, count: item.stack_size }) }
	} else if useful.is_empty() {
		{ action: Stash, reason: UselessRune }
	} else {
		{ action: Keep, reason: Rune(useful) }
	}
}

## Whether the build has the skill as a gem, or wants it from the gear that grants it.
uses_skill : Str, Verdict.Profile -> Bool
uses_skill = |name, profile| {
	has_gem = profile.skills.any(|skill| Skill.is_same(skill.name, name))
	has_gem or profile.granted_skills.any(|wanted| contains_name(name, wanted.skill)) or weight_of(
		"Level # ${name}",
		profile,
	) > 0
}

recycle :
	Item,
	{ player : Verdict.Player, waste : Verdict.Waste } -> {
		action : Verdict.Action,
		reason : Verdict.Reason,
	}
recycle = |item, { player, waste }|
	if item.socket != NoSocket or item.quality > 0 {
		if player.can_salvage {
			{ action: Salvage, reason: Recycle(waste) }
		} else {
			{ action: Stash, reason: SalvageLater(waste) }
		}
	} else {
		match item.rarity {
			Magic | Rare => { action: Disenchant, reason: Recycle(waste) }
			Normal => { action: Sell, reason: TooPlainToDisenchant(waste) }
			Unique | Currency | Gem | Other(_) => { action: Sell, reason: Recycle(waste) }
		}
	}

## The attributes this build won't have enough of, or nothing.
never_reached : [Never(List(Item.AttributeNeeded)), ..] -> List(Item.AttributeNeeded)
never_reached = |reach|
	match reach {
		Never(attributes) => attributes
		_ => []
	}

## Whether it's a kind of armour that has stopped being worth a look. The filter goes by the area's
## level and this by the player's, which are close.
is_outgrown : Item, { profile : Verdict.Profile, level : Level.Known } -> Bool
is_outgrown = |item, { profile, level }| {
	is_pure = item.energy_shield > 0 and !item.has_armour_or_evasion
	is_after = |last_level| Level.is_above(level, last_level)
	is_late = profile.pure_energy_shield_after_level.map_ok(is_after) ?? False
	Kind.is_armour(item.class) and !is_pure and is_late
}

## Whether an unidentified blue item grants a skill that's worth nothing to this build, and two
## great stats wouldn't make up for it. A yellow one has room for more, so that's always worth a
## look.
is_beaten_for_its_skill : Item, { worn_score : Dec, profile : Verdict.Profile } -> Bool
is_beaten_for_its_skill = |item, { worn_score, profile }| {
	level_weights = profile.weights.keep_if(|entry| entry.stat.starts_with("+# to Level of "))
		.map(|entry| entry.weight)
	great_stat = 2 * (level_weights.max() ?? 0)
	item.rarity == Magic and item.granted_skill.is_ok() and skill_score(
		item,
		profile,
	) == 0 and great_stat > 0 and Verdict.score(
		item,
		profile,
	) + 2 * great_stat <= worn_score
}

## The attributes that a passive or two more would give enough of, or nothing.
near : [Near(List({ name : Item.Attribute, passives : U64 })), ..] -> List(
	{
		name : Item.Attribute,
		passives : U64,
	},
)
near = |reach|
	match reach {
		Near(ways) => ways
		_ => []
	}

## Says so when what an item replaces adds to an attribute it needs, because the game only tells
## whether there's enough with that still on. Gems and other gear can need it too. How much they
## need isn't known, so the player has to check.
better_reason : Item, Reach.Gear -> Verdict.Reason
better_reason = |item, { kept, replaced }| {
	given_by_replaced = |name| replaced.map(|other| other.given(name)).sum()
	at_risk = item.attributes_needed.keep_if(|{ name, .. }| given_by_replaced(name) > 0)
	lost = Reach.attributes
		.map(
			|name| {
				name,
				amount: given_by_replaced(name).minus_saturated(item.given(name)),
				is_unmet: False,
			},
		)
		.keep_if(|{ amount, .. }| amount >= Support.attribute_each)
	is_needed_by_gear = kept.any(
		|other| other.attributes_needed.any(
			|{ name, .. }| lost.any(|attribute| attribute.name == name),
		),
	)
	if !at_risk.is_empty() {
		BetterIfYouKeep(at_risk)
	} else if !lost.is_empty() {
		BetterButLoses({ attributes: lost, is_needed_by_gear: is_needed_by_gear })
	} else {
		Better
	}
}

is_no_better : Verdict.Reason -> Bool
is_no_better = |reason|
	match reason {
		Recycle(NoBetter) | SalvageLater(NoBetter) | TooPlainToDisenchant(NoBetter) => True
		_ => False
	}

## Whether an item would be better if every point of resistance counted.
scores_more : Item, { replaced : List(Item), profile : Verdict.Profile } -> Bool
scores_more = |item, { replaced, profile }|
	Verdict.score(item, profile) > replaced.map(|other| Verdict.score(other, profile)).sum()

## The stat as the build spells it, because a word read off the screen can be wrong.
shown_stat : Item.Stat, Verdict.Profile -> Str
shown_stat = |{ pattern, value }, profile| {
	spelled = profile.weights.find_first(|entry| Item.is_same_stat(entry.stat, pattern))
		.map_ok(|entry| entry.stat) ?? pattern
	spelled.replace_first("#", value.to_str().drop_suffix(".0"))
}

no_orb_tip : Verdict.OrbTip
no_orb_tip = Err(NoOrb)

## What the level of a granted skill is worth. Without a weight, each level of a skill this build
## wants counts as one point, so it decides between items that are alike otherwise.
skill_score : Item, Verdict.Profile -> Dec
skill_score = |item, profile|
	match item.granted_skill {
		Ok(skill) => {
			{ pattern, value } = Item.stat_of(skill)
			is_wanted = named_skill(skill, { class: item.class, profile }).is_ok()
			value * (
				profile.weights.find_first(
					|entry| Item.is_same_stat(entry.stat, pattern),
				).map_ok(|entry| entry.weight) ?? (if (is_wanted) 1 else 0)
			)
		}
		Err(NoSkill) => 0
	}

## The skill an item grants that's worth something to this build, as the build spells it.
wanted_skill : Item, Verdict.Profile -> Try(Str, [NoneWanted])
wanted_skill = |item, profile| {
	skill = item.granted_skill ? |_| NoneWanted
	{ pattern, .. } = Item.stat_of(skill)
	is_weighed = |entry| entry.weight > 0 and Item.is_same_stat(entry.stat, pattern)
	named_skill(skill, { class: item.class, profile }).on_err(
		|_| profile.weights.find_first(is_weighed)
			.map_ok(|entry| entry.stat.drop_prefix("Level # "))
			.map_err(|_| NoneWanted),
	)
}

## The one of the skills that the build wants from a class of item that this is.
named_skill :
	Str, { class : Kind.Class, profile : Verdict.Profile } -> Try(Str, [NoneWanted])
named_skill = |skill, { class, profile }|
	profile.granted_skills
		.find_first(|wanted| wanted.class == class and contains_name(skill, wanted.skill))
		.map_ok(|wanted| wanted.skill)
		.map_err(|_| NoneWanted)

contains_name : Str, Str -> Bool
contains_name = |longer, name| longer.with_ascii_lowercased().contains(name.with_ascii_lowercased())

## The orb that makes one item into another, if any. Orbs keep every stat and add one or more. A
## rune adds a stat too, so an item with a socket could have had either.
orb_between : Item, Item -> Try(Verdict.Orb, [NoOrb])
orb_between = |before, now| {
	has_more = now.stats.len() > before.stats.len() and before.socket == NoSocket
	if !before.can_become(now) or !before.keeps_stats(now) or !(
		before.is_identified and now.is_identified,
	) {
		return Err(NoOrb)
	}
	match (before.rarity, now.rarity) {
		(Normal, Magic) => Ok(Transmutation)
		(Magic, Magic) if has_more => Ok(Augmentation)
		(Magic, Rare) => Ok(Regal)
		(Rare, Rare) if has_more => Ok(Exalted)
		_ => Err(NoOrb)
	}
}

## What a stat would add to the score of an item that doesn't have it yet. More of the item's own
## energy shield adds to the increases that are in that number already.
worth_of_adding : Item.Stat, { item : Item, profile : Verdict.Profile } -> Dec
worth_of_adding = |{ pattern, value }, { item, profile }|
	if increases_energy_shield(pattern) {
		increases = item.stats.keep_if(|stat| increases_energy_shield(stat.pattern))
			.map(|stat| stat.value)
			.sum()
		item.energy_shield * value / (100 + increases) * profile.energy_shield_weight
	} else {
		worth_to({ pattern, value }, { item, profile })
	}

## Whether a stat is about the energy shield of the item it's on, which has no weight of its own.
increases_energy_shield : Str -> Bool
increases_energy_shield = |pattern| {
	defences = [
		"Energy Shield",
		"Armour and Energy Shield",
		"Evasion and Energy Shield",
		"Armour, Evasion and Energy Shield",
	]
	defences.any(|defence| Item.is_same_stat(pattern, "#% increased ${defence}"))
}

## What a stat adds to the item's score. One about the item's own energy shield is already in that
## number, and one about what a flask does is worth the same to any build.
worth_to : Item.Stat, { item : Item, profile : Verdict.Profile } -> Dec
worth_to = |{ pattern, value }, { item, profile }|
	if item.energy_shield > 0 and pattern.with_ascii_lowercased().ends_with("energy shield") {
		added = if (pattern.contains("%")) item.energy_shield * value / (100 + value) else value
		added * profile.energy_shield_weight
	} else if Kind.is_flask(item.class) and Flask.is_counted(pattern) {
		Flask.worth({ pattern, value })
	} else {
		value * weight_of(pattern, profile)
	}

## A stat that does two things at once is worth as much as both, unless it has a weight of its own.
weight_of : Str, Verdict.Profile -> Dec
weight_of = |pattern, profile| {
	own_weight = |stat|
		profile.weights.find_first(|entry| Item.is_same_stat(entry.stat, stat))
			.map_ok(|entry| entry.weight)
	own_weight(pattern) ?? Item.halves_of(pattern).map(|half| own_weight(half) ?? 0).sum()
}

fits : Item, Verdict.Slot -> Bool
fits = |item, { class, needs_energy_shield }|
	class == item.class and (!needs_energy_shield or item.energy_shield > 0)

## The skill this build wants from this kind of item, when the item grants a different one.
missing_skill : Item, Verdict.Profile -> Try(Str, [NoneMissing])
missing_skill = |item, profile| {
	granted = item.granted_skill.map_ok(|skill| skill.with_ascii_lowercased()) ? |_| NoneMissing
	is_missing = |wanted| !granted.contains(wanted.skill.with_ascii_lowercased())
	profile.granted_skills
		.find_first(|wanted| wanted.class == item.class and is_missing(wanted))
		.map_ok(|wanted| wanted.skill)
		.map_err(|_| NoneMissing)
}

verdict_for : Str -> Verdict
verdict_for = |text|
	Verdict.decide(test_item(text), { worn_score: 0, profile: test_profile, player: test_player })

test_item : Str -> Item
test_item = |text|
	match Item.parse(text) {
		Ok(item) => item
		Err(NotAnItem) => crash "This should be an item"
	}

test_profile : Verdict.Profile
test_profile = {
	slots: [
		{ class: Wands, needs_energy_shield: False },
		{ class: Gloves, needs_energy_shield: True },
		{ class: Sceptres, needs_energy_shield: False },
	],
	later_slots: [],
	granted_skills: [{ class: Sceptres, skill: "Skeletal Warrior", bases: ["Rattling Sceptre"] }],
	energy_shield_weight: 0.5,
	pure_energy_shield_after_level: Ok(16),
	resisted: Resisted.unknown,
	weights: [
		{ stat: "#% increased Spell Damage", weight: 1 },
		{ stat: "+#% to Fire Resistance", weight: 1 },
	],
	search: Err(NotSet),
	skills: ["Contagion", "BoneCage", "AlchemistsBoon"].map(
		|name| { name, note: Err(NoNote), from_level: 1, is_cut: True },
	),
	level_order: [],
	support_order: [],
	supports: [],
	plan: Reach.no_plan,
	play: { sources: [], stages: [] },
}

test_player : Verdict.Player
test_player = { level: Ok(8), can_salvage: False, gear: Reach.nothing_worn }

expect {
	verdict = verdict_for(
		\\Item Class: Wands
		\\Rarity: Magic
		\\Bone Wand
		\\--------
		\\20% increased Spell Damage
	)
	verdict.action == Wear
}
expect {
	verdict = verdict_for(
		\\Item Class: Wands
		\\Rarity: Magic
		\\Bone Wand
		\\--------
		\\20% Increased Spell Damage
	)
	verdict.action == Wear
}
expect {
	verdict = verdict_for(
		\\Item Class: Wands
		\\Rarity: Magic
		\\Bone Wand
		\\--------
		\\20% Increased {ell Damage
	)
	verdict.good_stats == ["20% increased Spell Damage"]
}
expect verdict_for("Item Class: Wands\nRarity: Rare\nBone Wand\n--------\nUnidentified")
	.action == Identify

# A ring can have two resistances in one stat. A weight for the whole stat comes before those for
# its halves.
expect {
	ring = Item.parse(
		\\Item Class: Rings
		\\Rarity: Normal
		\\Two-Stone Ring
		\\--------
		\\+12% to Fire and Cold Resistances
	)
	score_with = |weights| ring.map_ok(|item| Verdict.score(item, { ..test_profile, weights }))
	fire = { stat: "+#% to Fire Resistance", weight: 1 }
	cold = { stat: "+#% to Cold Resistance", weight: 0.5 }
	both = { stat: "+#% to Fire and Cold Resistances", weight: 2 }
	[score_with([fire]), score_with([fire, cold]), score_with([fire, cold, both])] == [
		Ok(12),
		Ok(18),
		Ok(24),
	]
}
expect {
	verdict = verdict_for(
		\\Item Class: Wands
		\\Rarity: Magic
		\\Bone Wand
		\\--------
		\\Requires: Level 20, 30 Int
		\\--------
		\\20% increased Spell Damage
	)
	verdict.action == Stash
}

## What a wand's card says when it needs this.
wand_needing : Str, Dec -> (Verdict.Action, Verdict.Reason)
wand_needing = |requirements, worn_score| {
	{ action, reason, .. } = Verdict.decide(
		test_item(
			\\Item Class: Wands
			\\Rarity: Magic
			\\Bone Wand
			\\--------
			\\Requires: ${requirements}
			\\--------
			\\20% increased Spell Damage
		),
		{ worn_score, profile: test_profile, player: test_player },
	)
	(action, reason)
}

# Only what's missing is named, and only for an item that's worth keeping.
expect {
	strength = |amount| Attribute({ name: Strength, amount, is_unmet: True })
	one_passive = { name: Strength, passives: 1 }
	[
		wand_needing("Level 8, 9 Str, 30 Int", 0),
		wand_needing("Level 8, 9 (unmet) Str, 30 Int", 0),
		wand_needing("9 (unmet) Strength, 8 (unmet) Dex", 0),
		wand_needing("Level 20, 9 (unmet) Str, 30 Int", 0),
		wand_needing("16 (unmet) Str", 0),
		wand_needing("30 (unmet) Str", 0),
		wand_needing("Level 8, 9 (unmet) Str", 20),
	] == [
		(Wear, Better),
		(Stash, Needs({ missing: [strength(9)], near: [one_passive] })),
		(
			Stash,
			Needs({
				missing: [strength(9), Attribute({ name: Dexterity, amount: 8, is_unmet: True })],
				near: [one_passive, { name: Dexterity, passives: 1 }],
			}),
		),
		(Stash, Needs({ missing: [Level(20), strength(9)], near: [one_passive] })),
		(Stash, Needs({ missing: [strength(16)], near: [{ name: Strength, passives: 2 }] })),
		(Stash, Needs({ missing: [strength(30)], near: [] })),
		(Disenchant, Recycle(NoBetter)),
	]
}

# An item that gives some of the attribute back loses less of it, and other gear can need it too.
expect {
	gloves = |requirements, stats| test_item(
		\\Item Class: Gloves
		\\Rarity: Rare
		\\Thing
		\\--------
		\\Requires: ${requirements}
		\\--------
		\\${stats}
	)
	reason = |stats, kept|
		better_reason(
			gloves("Level 5", stats),
			{ kept, replaced: [gloves("Level 5", "+12 to all Attributes")] },
		)
	intelligence = { name: Intelligence, amount: 12, is_unmet: False }
	[
		reason("+9 to Strength\n+12 to Dexterity", []),
		reason("+9 to Strength\n+7 to Dexterity", []),
		reason("+12 to all Attributes", []),
		reason("+12 to Strength\n+12 to Dexterity", [gloves("Level 5, 20 Int", "")]),
		reason("+12 to Strength\n+12 to Dexterity", [gloves("Level 5, 20 Str", "")]),
	] == [
		BetterButLoses({ attributes: [intelligence], is_needed_by_gear: False }),
		BetterButLoses({
			attributes: [{ name: Dexterity, amount: 5, is_unmet: False }, intelligence],
			is_needed_by_gear: False,
		}),
		Better,
		BetterButLoses({ attributes: [intelligence], is_needed_by_gear: True }),
		BetterButLoses({ attributes: [intelligence], is_needed_by_gear: False }),
	]
}

# One that's out of reach goes, whether it's identified, for sale or only dropped, unless the build
# wants the attribute.
expect {
	planned = {
		..test_profile,
		plan: { ascendancy: Err(NoAscendancy), attribute_passives: ["intelligence15"], length: 60 },
	}
	wanting = { ..planned, weights: planned.weights.append({ stat: "+# to Strength", weight: 1 }) }
	wand = |last_line| Item.parse(
		\\Item Class: Wands
		\\Rarity: Magic
		\\Bone Wand
		\\--------
		\\Requires: 60 (unmet) Str
		\\--------
		\\${last_line}
	)
	owned = |last_line, profile|
		wand(last_line)
			.map_ok(|item| Verdict.decide(item, { worn_score: 0, profile, player: test_player }))
			.map_ok(|{ action, reason, .. }| (action, reason))
	for_sale = wand("20% increased Spell Damage")
		.map_ok(
			|item| Verdict.buy(
				item,
				{ worn_score: 0, profile: planned, player: test_player, missing_gold: 0 },
			),
		)
		.map_ok(|{ action, reason, .. }| (action, reason))
	strength = { name: Strength, amount: 60, is_unmet: True }
	gone = Recycle(Unreachable([strength]))
	[
		owned("20% increased Spell Damage", planned),
		owned("Unidentified", planned),
		for_sale,
		owned("20% increased Spell Damage", wanting),
	] == [
		Ok((Disenchant, gone)),
		Ok((Disenchant, gone)),
		Ok((DontBuy, gone)),
		Ok((Stash, Needs({ missing: [Attribute(strength)], near: [] }))),
	]
}

expect verdict_for("Item Class: Gloves\nRarity: Rare\nIron Gloves\n--------\nArmour: 20")
	.action == Disenchant
expect verdict_for("Item Class: Gloves\nRarity: Normal\nIron Gloves\n--------\nSockets: S")
	.action == Stash

# Of the bows that the build doesn't use, only the white one says why it isn't disenchanted.
expect ["Normal\nCrude Bow", "Magic\nCrude Bow\n--------\nUnidentified", "Relic\nCrude Bow"].map(
	|bow| {
		{ action, reason, .. } = verdict_for("Item Class: Bows\nRarity: ${bow}")
		(action, reason)
	},
) == [
	(Sell, TooPlainToDisenchant(NotForBuild)),
	(Disenchant, Recycle(NotForBuild)),
	(Sell, Recycle(NotForBuild)),
]

buying :
	Str,
	{ worn_score : Dec, missing_gold : U64, level : Level.Known } -> {
		action : Verdict.Action,
		reason : Verdict.Reason,
	}
buying = |text, { worn_score, missing_gold, level }| {
	{ action, reason, .. } = Verdict.buy(
		test_item(text),
		{ worn_score, profile: test_profile, player: { ..test_player, level }, missing_gold },
	)
	{ action, reason }
}

wand_for_sale : Str
wand_for_sale =
	\\Item Class: Wands
	\\Rarity: Magic
	\\Bone Wand
	\\--------
	\\Requires: Level 8
	\\20% increased Spell Damage
	\\Sockets: S

expect buying(wand_for_sale, { worn_score: 0, missing_gold: 0, level: Ok(8) }) == {
	action: Buy,
	reason: Better,
}
expect buying(wand_for_sale, { worn_score: 0, missing_gold: 0, level: Ok(100) }).reason == Better
expect buying(wand_for_sale, { worn_score: 0, missing_gold: 0, level: Err(UnknownLevel) }) == {
	action: Buy,
	reason: BetterAtLevel(8),
}
expect buying(wand_for_sale, { worn_score: 0, missing_gold: 340, level: Ok(8) }) == {
	action: DontBuyYet,
	reason: NeedsGold(340),
}
expect buying(wand_for_sale, { worn_score: 0, missing_gold: 340, level: Ok(7) }) == {
	action: DontBuyYet,
	reason: Needs({ missing: [Level(8)], near: [] }),
}
expect buying(
	wand_for_sale.replace_first("Level 8", "Level 8, 9 (unmet) Str"),
	{ worn_score: 0, missing_gold: 0, level: Ok(8) },
) == {
	action: DontBuyYet,
	reason: Needs({
		missing: [Attribute({ name: Strength, amount: 9, is_unmet: True })],
		near: [{ name: Strength, passives: 1 }],
	}),
}

# It never says to salvage something that isn't owned.
expect buying(wand_for_sale, { worn_score: 20, missing_gold: 340, level: Ok(8) }) == {
	action: DontBuy,
	reason: Recycle(NoBetter),
}
expect {
	texts = [
		"Bows\nRarity: Normal\nCrude Bow",
		"Skill Gems\nRarity: Gem\nSkeletal Sniper",
		"Stackable Currency\nRarity: Currency\nRegal Orb",
		"Belts\nRarity: Unique\nThing\nBelt",
	]
	action_of = |text| {
		bought = buying("Item Class: ${text}", { worn_score: 0, missing_gold: 0, level: Ok(8) })
		bought.action
	}
	texts.map(action_of) == [DontBuy, DontBuy, YourCall, YourCall]
}

action_at_level : Level.Known, Str -> Verdict.Action
action_at_level = |level, text| {
	player = { ..test_player, level }
	Verdict.decide(test_item(text), { worn_score: 0, profile: test_profile, player }).action
}

# Mixed armour is worth a look until the build outgrows it, unless it's known to be better. It isn't
# thrown away when the level isn't known.
expect {
	gloves =
		\\Item Class: Gloves
		\\Rarity: Rare
		\\Thing
		\\--------
		\\Evasion Rating: 20
		\\Energy Shield: 9
		\\Unidentified
	levels = [Ok(16), Ok(17), Ok(100), Err(UnknownLevel)]
	levels.map(|level| action_at_level(level, gloves)) == [
		Identify,
		Disenchant,
		Disenchant,
		Identify,
	]
}
expect action_at_level(
	Ok(17),
	"Item Class: Gloves\nRarity: Rare\nThing\n--------\nArmour: 20\nEnergy Shield: 9\nUnidentified",
) == Disenchant
expect {
	gloves =
		\\Item Class: Gloves
		\\Rarity: Rare
		\\Thing
		\\--------
		\\Armour: 20
		\\Energy Shield: 9
		\\+10% to Fire Resistance
	action_at_level(Ok(17), gloves) == Wear
}
expect action_at_level(
	Ok(17),
	"Item Class: Gloves\nRarity: Rare\nThing\n--------\nEnergy Shield: 18\nUnidentified",
) == Identify
expect action_at_level(
	Ok(17),
	"Item Class: Wands\nRarity: Rare\nBone Wand\n--------\nUnidentified",
) == Identify

expect {
	verdict = verdict_for(
		\\Item Class: Sceptres
		\\Rarity: Magic
		\\Superior Stoic Sceptre
		\\--------
		\\Quality: +5%
		\\Spirit: 100
		\\[O Grants Skill: Level 3 Discipline
		\\Unidentified
	)
	verdict.reason == SalvageLater(
		WantsSkill("Skeletal Warrior"),
	)
}
expect {
	verdict = verdict_for(
		\\Item Class: Sceptres
		\\Rarity: Magic
		\\Rattling Sceptre
		\\--------
		\\Grants Skill: Level 2 Skeletal Warrior Minion
		\\Unidentified
	)
	verdict.action == Identify
}
expect {
	verdict = verdict_for(
		\\Item Class: Sceptres
		\\Rarity: Normal
		\\Rattling Sceptre
		\\--------
		\\Grants Skill: Level 3 Skeletal Warrior Minion
	)
	verdict.score == 3
}
expect {
	verdict = verdict_for(
		\\Item Class: Sceptres
		\\Rarity: Normal
		\\Stoic Sceptre
		\\--------
		\\Grants Skill: Level 3 Discipline
	)
	verdict.score == 0
}
expect {
	weighted = {
		..test_profile,
		weights: [{ stat: "Level # Skeletal Warrior Minion", weight: 20 }],
	}
	sceptre = Item.parse(
		\\Item Class: Sceptres
		\\Rarity: Normal
		\\Rattling Sceptre
		\\--------
		\\Grants Skill: LEVEL 3 SKELETAL WARRIOR MINION
	)
	sceptre.map_ok(|item| Verdict.score(item, weighted)) == Ok(60)
}
expect verdict_for("Item Class: Sceptres\nRarity: Magic\nRattling Sceptre\n--------\nUnidentified")
	.action == Identify

# A wand with another skill is only worth a scroll while its stats could still beat what's worn.
# Without a weight for the levels of skills, there's no telling how good those can be.
expect {
	levels = { stat: "+# to Level of all Spell Skills", weight: 20 }
	weights = [
		{ stat: "Level # Bone Blast", weight: 15 },
		levels,
		{ stat: "#% increased Spell Damage", weight: 0.5 },
	]
	action_for = |{ rarity, skill, worn_score, known_weights }|
		Verdict.decide(
			test_item(
				\\Item Class: Wands
				\\Rarity: ${rarity}
				\\Wand
				\\--------
				\\${skill}
				\\Unidentified
			),
			{
				worn_score,
				profile: { ..test_profile, weights: known_weights },
				player: test_player,
			},
		).action
	other = {
		rarity: "Magic",
		skill: "Grants Skill: Level 3 Mana Drain",
		worn_score: 80,
		known_weights: weights,
	}
	wands = [
		other,
		{ ..other, worn_score: 79 },
		{ ..other, rarity: "Rare" },
		{ ..other, skill: "Grants Skill: Level 3 Bone Blast", worn_score: 125 },
		{ ..other, skill: "Requires: Level 2" },
		{ ..other, known_weights: weights.drop_if(|entry| entry == levels) },
	]
	wands.map(action_for) == [Disenchant, Identify, Identify, Identify, Identify, Identify]
}

# Each orb's count is its own.
expect Verdict.every_orb.map(
	|orb| Verdict.every_orb.map(
		|other| Verdict.count_of(Verdict.with_count(Verdict.no_orbs, { orb, count: 3 }), other),
	),
) == [[3, 0, 0, 0], [0, 3, 0, 0], [0, 0, 3, 0], [0, 0, 0, 3]]

# Only the orbs that are counted are known by name.
expect ["Regal Orb", "Orb of Transmutation", "Chaos Orb"].map(Verdict.orb_named) == [
	Ok(Regal),
	Ok(Transmutation),
	Err(NotAnOrb),
]

expect {
	robe = Item.parse(
		\\Item Class: Body Armours
		\\Rarity: Magic
		\\Robe
		\\--------
		\\Energy Shield: 26
		\\--------
		\\+5 to maximum Energy Shield
	)
	profile = { ..test_profile, weights: [{ stat: "+# to maximum Energy Shield", weight: 1 }] }
	robe.map_ok(|item| Verdict.score(item, profile)) == Ok(13)
}

# Energy shield has no weight of its own on armour, where it's part of the item's.
expect {
	gloves = verdict_for(
		\\Item Class: Gloves
		\\Rarity: Magic
		\\Thing
		\\--------
		\\Energy Shield: 30
		\\50% increased Energy Shield
		\\+5 to Strength
	)
	gloves.good_stats == ["50% increased Energy Shield"]
}
expect {
	verdict = verdict_for(
		\\Item Class: Gloves
		\\Rarity: Unique
		\\Facebreaker
		\\Stocky Mitts
		\\--------
		\\50% increased Stun Buildup
	)
	verdict.action == Stash
}
expect {
	verdict = verdict_for(
		\\Item Class: Wands
		\\Rarity: Unique
		\\Thing
		\\Bone Wand
		\\--------
		\\20% increased Spell Damage
	)
	verdict.action == Keep
}
expect verdict_for("Item Class: Skill Gems\nRarity: Gem\nContagion").action == Keep
expect verdict_for("Item Class: Skill Gems\nRarity: Gem\nBone Cage").action == Keep
expect verdict_for("Item Class: Skill Gems\nRarity: Gem\nSkeletal Sniper").action == Stash
expect verdict_for("Item Class: Skill Gems\nRarity: Gem\nAlchemist's Boon").action == Keep

# A skill that no gem is known to make can't be said to be one to stash. It can come from gear, a
# passive or an ascendancy, be a basic attack, or be a name that was misread.
expect ["Contagion", "Exsanguinate", "Bone Shatter", "Mace Strike", "Bone Cag"].map(
	|name| {
		verdict = verdict_for("Item Class: Skill Gems\nRarity: Gem\n${name}")
		(verdict.action, verdict.reason)
	},
) == [
	(Keep, UsesSkill),
	(YourCall, UnknownSkill),
	(Stash, NotForBuild),
	(YourCall, UnknownSkill),
	(YourCall, UnknownSkill),
]

# For sale, what a skill like that is worth can't be told.
expect {
	bought = buying(
		"Item Class: Skill Gems\nRarity: Gem\nExsanguinate",
		{ worn_score: 0, missing_gold: 0, level: Ok(8) },
	)
	bought == { action: YourCall, reason: CantTellWorth }
}

# The skills panel also shows the skills that come from gear.
expect verdict_for("Item Class: Skill Gems\nRarity: Gem\nSkeletal Warrior Minion").action == Keep
expect {
	weighted = { ..test_profile, weights: [{ stat: "Level # Bone Blast", weight: 15 }] }
	skills = ["Bone Blast", "Bone Storm"].map(
		|name| test_item(
			\\Item Class: Skill Gems
			\\Rarity: Gem
			\\${name}
		),
	)
	skills.map(
		|skill| Verdict.decide(skill, { worn_score: 0, profile: weighted, player: test_player })
			.action,
	) == [Keep, Stash]
}
expect verdict_for("Item Class: Uncut Gems\nRarity: Currency\nUncut Skill Gem (level 2)")
	.action == Use
expect verdict_for("Item Class: Uncut Gems\nRarity: Currency\nUNCUT SUPPORT GEM (LEVEL 1)")
	.reason == UncutSupport
expect {
	verdict = verdict_for(
		\\Item Class: Stackable Currency
		\\Rarity: Currency
		\\Orb of Transmutation
		\\--------
		\\Stack Size: 10/40
	)
	verdict.reason == Stack({
		name: "Orb of Transmutation",
		count: 10,
	})
}
expect {
	verdict = verdict_for(
		\\Item Class: Stackable Currency
		\\Rarity: Currency
		\\Lesser Desert Rune
		\\--------
		\\Martial Weapon: Adds 4 to 6 Fire Damage
		\\Armour: +10% to Fire Resistance
	)
	verdict.reason == Rune([
		{ gear: "Armour", stat: "+10% to Fire Resistance" },
	])
}
expect {
	verdict = verdict_for(
		\\Item Class: Stackable Currency
		\\Rarity: Currency
		\\Lesser Robust Rune
		\\--------
		\\All Equipment: +6 to Strength
	)
	verdict.action == Stash
}
expect ["Jewels", "Quest Items"].map(
	|class| verdict_for("Item Class: ${class}\nRarity: Magic\nEmerald").action,
) == [Keep, QuestItem]

rune_for : List(Str) -> Try(Str, [NoneFits])
rune_for = |worn| {
	found = Verdict.best_rune(
		[test_item(storm_rune)],
		{ worn: worn.map(test_item), level: Ok(8), profile: test_profile },
	)
	found.map_ok(|{ item, stat, .. }| "${item.class.name()}: ${stat}")
}

storm_rune : Str
storm_rune =
	\\Item Class: Stackable Currency
	\\Rarity: Currency
	\\Storm Rune
	\\--------
	\\Martial Weapon: Adds 1 to 10 Lightning Damage
	\\Wand or Staff: 25% increased Spell Damage
	\\Armour: +10% to Fire Resistance

rare_gloves : Str
rare_gloves =
	\\Item Class: Gloves
	\\Rarity: Rare
	\\Thing
	\\Gloves
	\\--------
	\\Energy Shield: 9
	\\Sockets: S
	\\5% increased Spell Damage
	\\6% increased Spell Damage

rare_wand : Str
rare_wand =
	\\Item Class: Wands
	\\Rarity: Rare
	\\Thing
	\\Bone Wand
	\\--------
	\\Sockets: S
	\\30% increased Spell Damage
	\\+10% to Fire Resistance

# A wand gets more out of it than gloves, but only copied text says that its socket is empty. Read
# off the screen, the stat it has already could be from the same rune.
expect rune_for([rare_gloves, "${rare_wand}\nItem Level: 5"]) == Ok(
	"Wands: 25% increased Spell Damage",
)
expect rune_for([rare_gloves, rare_wand]) == Ok("Gloves: +10% to Fire Resistance")
expect rune_for([rare_gloves.replace_first("\nSockets: S", "")]) == Err(NoneFits)
expect rune_for(["${rare_gloves}\n+10% to Cold Resistance (rune)"]) == Err(NoneFits)
expect rune_for([rare_gloves.replace_first("Rare", "Magic")]) == Ok(
	"Gloves: +10% to Fire Resistance",
)
expect rune_for([
	rare_gloves.replace_first("6% increased Spell Damage", "6% increased Spell Damage (implicit)"),
]) == Err(NoneFits)
expect rune_for([rare_gloves.replace_first("\n6% increased Spell Damage", "")]) == Err(NoneFits)

iron_rune : Str
iron_rune =
	\\Item Class: Stackable Currency
	\\Rarity: Currency
	\\Lesser Iron Rune
	\\--------
	\\Martial Weapon: 14% Increased Physical Damage
	\\Wand or Staff: 25% Increased Spell Damage
	\\Armour: 14% Increased Armour, Evasion and Energy Shield

# More of all three defences is only worth something to a build that wants energy shield.
expect {
	reason = |energy_shield_weight| {
		about = {
			worn_score: 0,
			profile: { ..test_profile, energy_shield_weight },
			player: test_player,
		}
		Item.parse(iron_rune).map_ok(|item| Verdict.decide(item, about).reason)
	}
	spell = { gear: "Wand or Staff", stat: "25% Increased Spell Damage" }
	[0.5, 0].map(reason) == [
		Ok(
			Rune([
				spell,
				{ gear: "Armour", stat: "14% Increased Armour, Evasion and Energy Shield" },
			]),
		),
		Ok(Rune([spell])),
	]
}

# A rune can be for one kind of armour, or for something that this build doesn't use.
expect {
	action_for = |gear| {
		rune = verdict_for(
			\\Item Class: Stackable Currency
			\\Rarity: Currency
			\\Rune of Testing
			\\--------
			\\${gear}: +10% to Fire Resistance
		)
		rune.action
	}
	["Gloves", "Body Armours", "Weapon", "Shields"].map(action_for) == [Keep, Stash, Keep, Stash]
}

# What it adds goes by the energy shield from before any increases: 10.5 to the plain gloves, and
# half of 10.15 to the others. The other rune adds 10.
expect {
	gloves = |name, stats|
		\\Item Class: Gloves
		\\Rarity: Rare
		\\${name}
		\\Gloves
		\\--------
		\\Sockets: S
		\\${stats}
		\\5% increased Spell Damage
		\\6% increased Spell Damage
	increased = gloves(
		"Increased",
		"Energy Shield: 145\n60% increased Evasion and Energy Shield\n40% increased Energy Shield",
	)
	plain = gloves("Plain", "Energy Shield: 150")
	best = |worn| {
		found = Verdict.best_rune(
			[storm_rune, iron_rune].map(test_item),
			{ worn: worn.map(test_item), level: Ok(8), profile: test_profile },
		)
		found.map_ok(|{ rune, item, .. }| "${rune.name} in ${item.name}")
	}
	[best([increased, plain]), best([increased])] == [
		Ok("Lesser Iron Rune in Plain"),
		Ok("Storm Rune in Increased"),
	]
}

## A mana flask as the game makes it, by what its base does and one modifier.
mana_flask_score : { recovers : Str, most : Str, modifier : Str } -> Dec
mana_flask_score = |{ recovers, most, modifier }|
	Verdict.score(
		test_item(
			\\Item Class: Mana Flasks
			\\Rarity: Magic
			\\Mana Flask
			\\--------
			\\Recovers ${recovers} Seconds
			\\Consumes 10 of ${most} Charges on Use
			\\${modifier}
		),
		{
			..test_profile,
			weights: [
				{ stat: "#% increased Charges gained", weight: 9 },
				{ stat: "#% increased Duration", weight: 9 },
			],
		},
	)

# A better base beats the one before it with more charges gained, and charges a second beat any
# other modifier.
expect {
	medium = |modifier| { recovers: "70 Mana over 3", most: "65", modifier }
	greater = |modifier| { recovers: "90 Mana over 2.50", most: "70", modifier }
	worst_to_best = [
		medium("Refill at Wells"),
		medium("30% increased Charges gained"),
		greater("Refill at Wells"),
		greater("22% Chance to gain a Charge when you kill an enemy"),
		greater("70% increased Charges gained"),
		greater("Gains 0.15 Charges per Second"),
	].map(mana_flask_score)
	worst_to_best == worst_to_best.sort_by(|score| score)
		and worst_to_best.first() != worst_to_best.last()
}

# The build has no say in what a flask's own text covers, only in the rest.
expect {
	flask = |modifier|
		mana_flask_score({ recovers: "100 Mana over 1", most: "75", modifier })
	[
		flask("Refill at Wells"),
		flask("50% increased Charges gained"),
		flask("5% increased Duration"),
	] == [200, 250, 245]
}

# The same stat on a charm has the weight that the build gives it.
expect {
	charm = test_item(
		\\Item Class: Charms
		\\Rarity: Magic
		\\Charm
		\\--------
		\\20% increased Charges gained
	)
	weights = |weight| [{ stat: "#% increased Charges gained", weight }]
	valued = |weight| {
		profile = { ..test_profile, weights: weights(weight) }
		(
			Verdict.score(charm, profile),
			worth_to(
				{
					pattern: "#% increased Charges gained",
					value: 20,
				},
				{ item: charm, profile },
			),
		)
	}
	[valued(2), valued(0)] == [(40, 40), (0, 0)]
}

# What helps a flask is a good stat on any build.
expect {
	modifiers = ["22% increased Charges gained", "22% reduced Amount Recovered"]
	flask = test_item(
		\\Item Class: Mana Flasks
		\\Rarity: Magic
		\\Mana Flask
		\\--------
		\\Recovers 70 Mana over 3 Seconds
		\\Consumes 10 of 65 Charges on Use
		\\${Str.join_with(modifiers, "\n")}
	)
	Verdict.decide(
		flask,
		{ worn_score: 0, profile: test_profile, player: test_player },
	).good_stats == modifiers.take_first(1)
}

spent_between : Str, Str -> Try(Verdict.Orb, [NoOrb])
spent_between = |before, now|
	orb_between(test_item("Item Class: ${before}"), test_item("Item Class: ${now}"))

# Each orb leaves its own mark. The name changes with the rarity, and can be read in other capitals.
expect spent_between(
	"Belts\nRarity: Normal\nSuperior Rawhide Belt\n--------\n+5 to Life",
	"Belts\nRarity: Magic\nStout Rawhide Belt\n--------\n+5 to Life\n+3 to Strength",
) == Ok(Transmutation)

## A blue wand with one stat.
skilled_wand : Str
skilled_wand = "Wands\nRarity: Magic\nBone Wand of Skill\n--------\n9% increased Cast Speed"

expect {
	augmented =
		\\Wands
		\\Rarity: Magic
		\\Hexing Bone Wand of Skill
		\\--------
		\\20% Increased Spell Damage
		\\9% Increased Cast Speed
	spent_between(skilled_wand, augmented) == Ok(Augmentation)
}
expect {
	before = "Wands\nRarity: Magic\nHexing Bone Wand of Skill\n--------\n20% increased Spell Damage"
	now =
		\\Wands
		\\Rarity: Rare
		\\Doom Song
		\\BONE WAND
		\\--------
		\\20% increased Spell Damage
		\\+9 to maximum Mana
	spent_between(before, now) == Ok(Regal)
}
expect spent_between(
	"Wands\nRarity: Rare\nDoom Song\nBone Wand\n--------\n+9 to maximum Mana",
	"Wands\nRarity: Rare\nDoom Song\nBone Wand\n--------\n+9 to maximum Mana\n+5 to Strength",
) == Ok(Exalted)
expect {
	before =
		\\Life Flasks
		\\Rarity: Normal
		\\Medium Life Flask
		\\--------
		\\Consumes 10 of 65 Charges on Use
	now =
		\\Life Flasks
		\\Rarity: Magic
		\\Medium Life Flask of the Wide
		\\--------
		\\Consumes 10 of 81 Charges on Use
		\\25% increased Maximum Charges
	spent_between(before, now) == Ok(Transmutation)
}

# Another item, the same one again, or one that may have had a rune put in, says nothing.
expect spent_between(
	"Wands\nRarity: Normal\nBone Wand",
	"Wands\nRarity: Magic\nAshen Wand of Skill\n--------\n9% increased Cast Speed",
) == Err(NoOrb)
expect {
	now =
		\\Wands
		\\Rarity: Rare
		\\Doom Song
		\\Bone Wand
		\\--------
		\\8% increased Cast Speed
		\\+9 to maximum Mana
	spent_between(skilled_wand, now) == Err(NoOrb)
}
expect spent_between(skilled_wand, skilled_wand) == Err(NoOrb)
expect {
	before =
		\\Boots
		\\Rarity: Rare
		\\Doom Pace
		\\Boots
		\\--------
		\\Sockets: S
		\\--------
		\\+9 to maximum Life
	spent_between(before, "${before}\n+6 to Strength") == Err(NoOrb)
}

## A staff's action and reason at a level, next to a score to beat.
staff_at : Level.Known, { text : Str, worn_score : Dec } -> (Verdict.Action, Verdict.Reason)
staff_at = |level, { text, worn_score }| {
	profile = Verdict.wanted_now(staves_later, at_level(level))
	player = { ..test_player, level }
	{ action, reason, .. } = Verdict.decide(test_item(text), { worn_score, profile, player })
	(action, reason)
}

## A character at a level, whose skills and gear haven't been seen.
at_level : Level.Known -> Start.Character
at_level = |level| { level, skills: [], worn: [] }

## A build that changes to staves at level 31.
staves_later : Verdict.Profile
staves_later = {
	..test_profile,
	later_slots: [{ slot: { class: Staves, needs_energy_shield: False }, needs: [Level(31)] }],
	weights: test_profile.weights.append({ stat: "Level # Bone Blast", weight: 15 }),
}

yellow_staff : Str
yellow_staff =
	\\Item Class: Staves
	\\Rarity: Rare
	\\Doom Song
	\\Voltaic Staff
	\\--------
	\\Requires: Level 2
	\\--------
	\\Grants Skill: Level 3 Lightning Bolt
	\\--------
	\\50% increased Spell Damage

# A staff isn't something to wear until the build changes to it, but a better one is worth keeping.
expect [Err(UnknownLevel), Ok(30), Ok(31), Ok(32)].map(
	|level| staff_at(level, { text: yellow_staff, worn_score: 49 }),
) == [
	(Stash, BetterFrom([Level(31)])),
	(Stash, BetterFrom([Level(31)])),
	(Wear, Better),
	(Wear, Better),
]

# One that's no better isn't kept, whatever the level.
expect [Err(UnknownLevel), Ok(30), Ok(31)].map(
	|level| staff_at(level, { text: yellow_staff, worn_score: 50 }),
) == List.repeat((Disenchant, Recycle(NoBetter)), 3)

# Its stats have to be known to tell.
expect {
	text = yellow_staff.replace_first("50% increased Spell Damage", "Unidentified")
	staff_at(Ok(30), { text, worn_score: 49 }) == (Identify, CouldSuit)
}

# A seller's staff waits for that level too.
expect {
	player = { ..test_player, level: Ok(30) }
	for_sale = Verdict.buy(
		test_item(yellow_staff),
		{ worn_score: 0, profile: staves_later, player, missing_gold: 0 },
	)
	(for_sale.action, for_sale.reason) == (DontBuyYet, BetterFrom([Level(31)]))
}

# Only what the slot takes is used from its level: here, gloves with energy shield.
expect {
	slot = { class: Gloves, needs_energy_shield: True }
	profile = { ..test_profile, slots: [], later_slots: [{ slot, needs: [Level(31)] }] }
	gloves = |defence| test_item("Item Class: Gloves\nRarity: Rare\nThing\n--------\n${defence}")
	["Energy Shield: 9", "Armour: 9"].map(
		|defence| Verdict.used_from(gloves(defence), profile),
	) == [Ok([Level(31)]), Err(NotLater)]
}

# The first level it's used from is the one that counts, and once that's reached, none does.
expect {
	slot = { class: Staves, needs_energy_shield: False }
	later = {
		..staves_later,
		later_slots: [45, 31].map(|level| { slot, needs: [Level(level)] }),
	}
	[Ok(30), Ok(31), Ok(45)].map(
		|level| {
			now = Verdict.wanted_now(later, at_level(level))
			(Verdict.used_from(test_item(yellow_staff), now), now.later_slots.len())
		},
	) == [(Ok([Level(31)]), 2), (Err(NotLater), 1), (Err(NotLater), 0)]
}

# A staff that waits for a skill is kept until the skills window has shown it, whatever the level,
# and then it's worn.
expect {
	exsanguinate = Skill({ skill: "Exsanguinate", level: Err(AnyLevel) })
	slot = { class: Staves, needs_energy_shield: False }
	later = { ..staves_later, later_slots: [{ slot, needs: [exsanguinate] }] }
	with_skills = |names| { ..at_level(Ok(40)), skills: names.map(|name| { name, level: 1 }) }
	decided = |names| {
		profile = Verdict.wanted_now(later, with_skills(names))
		player = { ..test_player, level: Ok(40) }
		{ action, reason, .. } = Verdict.decide(
			test_item(yellow_staff),
			{ worn_score: 49, profile, player },
		)
		(action, reason)
	}
	[decided(["BONE CAGE"]), decided(["EXSANGUINATE"])] == [
		(Stash, BetterFrom([exsanguinate])),
		(Wear, Better),
	]
}

# Of slots it fits, one that waits for no level counts before one that waits for a level.
expect {
	exsanguinate = Skill({ skill: "Exsanguinate", level: Err(AnyLevel) })
	slot = { class: Staves, needs_energy_shield: False }
	later = {
		..staves_later,
		later_slots: [{ slot, needs: [Level(31)] }, { slot, needs: [exsanguinate] }],
	}
	now = Verdict.wanted_now(later, at_level(Ok(30)))
	Verdict.used_from(test_item(yellow_staff), now) == Ok([exsanguinate])
}

# Of what a slot waits for, only what isn't met yet is left.
expect {
	exsanguinate = Skill({ skill: "Exsanguinate", level: Err(AnyLevel) })
	slot = { class: Staves, needs_energy_shield: False }
	later = { ..staves_later, later_slots: [{ slot, needs: [Level(31), exsanguinate] }] }
	needs_at = |level|
		Verdict.wanted_now(later, at_level(Ok(level))).later_slots.map(|{ needs, .. }| needs)
	[30, 31].map(needs_at) == [[[Level(31), exsanguinate]], [[exsanguinate]]]
}

# One that lacks the skill the build wants isn't used from any level.
expect {
	slot = { class: Sceptres, needs_energy_shield: False }
	profile = { ..test_profile, slots: [], later_slots: [{ slot, needs: [Level(31)] }] }
	sceptre = |skill| test_item(
		\\Item Class: Sceptres
		\\Rarity: Normal
		\\Stoic Sceptre
		\\--------
		\\Grants Skill: Level 3 ${skill}
	)
	["Skeletal Warrior Minion", "Discipline"].map(
		|skill| Verdict.used_from(sceptre(skill), profile),
	) == [Ok([Level(31)]), Err(NotLater)]
}

## A wand or sceptre with a skill, as worn.
granting : Str, Str -> Item
granting = |class, skill| test_item(
	\\Item Class: ${class}
	\\Rarity: Normal
	\\Thing
	\\--------
	\\Grants Skill: Level 3 ${skill}
)

# A ring takes the place of one of two, and gloves of the only ones there are.
expect {
	white = |class| test_item("Item Class: ${class}\nRarity: Normal\nThing")
	named = |class, replaced|
		Verdict.takes_off(class, { replaced, profile: staves_later }).one_of_two
	[named(Rings, [white("Rings")]), named(Rings, []), named(Gloves, [white("Gloves")])] == [
		["Thing"],
		[],
		[],
	]
}

# The skills this build wants go with the weapons a staff takes the place of. One it has no use for,
# or weighs at 0, isn't missed, and another wand takes nothing else off.
expect {
	weightless = {
		..staves_later,
		granted_skills: [],
		weights: [{ stat: "Level # Bone Blast", weight: 0 }],
	}
	replaced = [granting("Wands", "Bone Blast"), granting("Sceptres", "Skeletal Warrior Minion")]
	useless = [granting("Wands", "Mana Drain")]
	[
		Verdict.takes_off(Staves, { replaced, profile: staves_later }),
		Verdict.takes_off(Staves, { replaced: useless, profile: staves_later }),
		Verdict.takes_off(Staves, { replaced, profile: weightless }),
		Verdict.takes_off(Wands, { replaced: useless, profile: staves_later }),
	] == [
		{ gear: [Wands, Sceptres], skills: ["Bone Blast", "Skeletal Warrior"], one_of_two: [] },
		{ gear: [Wands], skills: [], one_of_two: [] },
		{ gear: [Wands, Sceptres], skills: [], one_of_two: [] },
		{ gear: [], skills: [], one_of_two: [] },
	]
}

## What's said about a ring in the place of another, with this much fire and cold resistance.
ring_verdict : (I64, I64), { stats : Str, replaced : Str } -> Verdict
ring_verdict = |(fire, cold), { stats, replaced }| {
	ring = |text| test_item("Item Class: Rings\nRarity: Magic\nThing\n--------\n${text}")
	profile = {
		..test_profile,
		slots: [{ class: Rings, needs_energy_shield: False }],
		weights: [
			{ stat: "+#% to Fire Resistance", weight: 1 },
			{ stat: "+#% to Cold Resistance", weight: 1 },
			{ stat: "+# to maximum Life", weight: 1 },
		],
		resisted: {
			known: [
				{ damage: Fire, percent: fire },
				{ damage: Cold, percent: cold },
				{ damage: Lightning, percent: 41 },
			],
			enough: 30,
			source: Gear,
		},
	}
	gear = { kept: [], replaced: [ring(replaced)] }
	worn_score = Verdict.score_beside(gear.replaced, { replaced: gear.replaced, profile })
	Verdict.decide(
		ring(stats),
		{ worn_score, profile, player: { level: Ok(15), can_salvage: True, gear } },
	)
}

# Fire that's low is worth a ring, and cold that there's enough of isn't. What the item would
# replace gives its own share first.
expect {
	replaced = "+9% to Fire Resistance\n+6 to maximum Life"
	fire = ring_verdict((26, 30), { stats: "+25% to Fire Resistance", replaced })
	cold = ring_verdict((26, 30), { stats: "+27% to Cold Resistance", replaced })
	[fire, cold].map(
		|{ action, score, worn_score, resistance, .. }| (action, score, worn_score, resistance),
	) == [
		(Wear, 19, 15, Ok(Raises({ lowest: [Fire], source: Gear }))),
		(Disenchant, 13.5, 15, Ok(Drops({ damage: Fire, to: 17, source: Gear }))),
	]
}

# The resistances are only the reason when the item would be better with every point counted.
expect {
	resistance = |stats, replaced| ring_verdict((42, 40), { stats, replaced }).resistance
	[
		resistance("+27% to Cold Resistance", "+25% to Fire Resistance"),
		resistance("+24% to Cold Resistance", "+25% to Fire Resistance"),
	] == [Ok(Drops({ damage: Fire, to: 17, source: Gear })), Err(NothingToSay)]
}
