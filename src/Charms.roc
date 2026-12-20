import Age
import Fixture
import Item
import Resistances
import Resisted
import Runes

## Picks one of the charms that a reward offers. As their text has it, each of them raises one
## resistance for a few seconds when a hit of that kind lands, so one does most where there's least.
Charms :: [].{

	## Whether to take the charm that's pointed at, by the resistances that are lowest.
	Choice : [
		TakeIt({ lowest : List(Resisted.Damage), age : Age.Known }),
		TakeAnother({ lowest : List(Resisted.Damage), age : Age.Known }),
		LookFirst(Resistances.WhyLook),
	]

	## Whether to take a charm, if it raises fire, cold or lightning resistance. Nothing else about
	## charms is compared. The lowest of those is only known once all three were read.
	choose : Item, Resistances.Current -> Try(Choice, [NotCompared])
	choose = |charm, resistances| {
		raised = charm.stats
			.keep_oks(|{ pattern, .. }| Runes.raised_by(pattern))
			.find_first(|damage| damage != Chaos) ? |_| NotCompared
		if charm.class != Charms {
			return Err(NotCompared)
		}
		match resistances {
			Err(why) => Ok(LookFirst(why))
			Ok({ known, .. }) if !has_all(known) => Ok(LookFirst(NeverRead))
			Ok({ known, age }) => {
				lowest = Resisted.lowest(known).map_ok(|{ damages, .. }| damages) ?? []
				if lowest.contains(raised) {
					Ok(TakeIt({ lowest, age }))
				} else {
					Ok(TakeAnother({ lowest, age }))
				}
			}
		}
	}
}

has_all : Resisted.Known -> Bool
has_all = |known|
	[Fire, Cold, Lightning].all(|needed| known.any(|{ damage, .. }| damage == needed))

chosen : Str, Resistances.Current -> Try(Charms.Choice, [NotCompared])
chosen = |stat, resistances| Charms.choose(charm_with(stat), resistances)

charm_with : Str -> Item
charm_with = |stat|
	Fixture.item("Item Class: Charms\nRarity: Normal\nCharm\n--------\nLasts 4 Seconds\n${stat}")

# The one for the lowest resistance is the one to take, or either one of two that are as low.
expect {
	by = |stat, (fire, cold, lightning)| {
		known = [
			{ damage: Fire, percent: fire },
			{ damage: Cold, percent: cold },
			{ damage: Lightning, percent: lightning },
			{ damage: Chaos, percent: 0 },
		]
		chosen(stat, Ok({ known, age: Fresh }))
	}
	cold_stat = "+25% to Cold Resistance"
	[by(cold_stat, (18, 16, 38)), by(cold_stat, (16, 18, 38)), by(cold_stat, (16, 16, 38))] == [
		Ok(TakeIt({ lowest: [Cold], age: Fresh })),
		Ok(TakeAnother({ lowest: [Fire], age: Fresh })),
		Ok(TakeIt({ lowest: [Fire, Cold], age: Fresh })),
	]
}

# One that couldn't be read can be the lowest.
expect {
	known = [{ damage: Fire, percent: 18 }, { damage: Lightning, percent: 38 }]
	chosen("+25% to Fire Resistance", Ok({ known, age: Fresh })) == Ok(LookFirst(NeverRead))
}

# Without resistances to go by, it asks for a look at them, and only for a charm that they decide.
expect [
	"+25% to Cold Resistance",
	"+18% to Chaos Resistance",
	"Grants Immunity to Freeze",
].map(|stat| chosen(stat, Err(GearChanged(Belts)))) == [
	Ok(LookFirst(GearChanged(Belts))),
	Err(NotCompared),
	Err(NotCompared),
]

# Other rewards are judged as gear.
expect Charms.choose(
	Fixture.item("Item Class: Rings\nRarity: Normal\nRing\n--------\n+25% to Cold Resistance"),
	Err(NeverRead),
) == Err(NotCompared)
