import pf.Overlay

import Digits
import Fixture
import Item
import Panel
import Squares
import Verdict

## Tells what's in the stash's currency and rune tabs, where each kind has its own place. The game
## dims the picture of a kind that isn't there.
Stash :: [].{

	## What a slot is for: an orb, a rune by its name, or another material to use on gear.
	Holds : [Orb(Verdict.Orb), Rune(Str), Material(Verdict.Material)]

	## A kind's square on a picture 3200 pixels tall, and the two parts of it that are compared. One
	## is below the number, which changes with each use. The other is the top of the border, which
	## looks different when something is over the number.
	Slot : {
		holds : Holds,
		frame : Overlay.ScreenArea,
		compared : Overlay.ScreenArea,
		border : Overlay.ScreenArea,
		owned : Squares.Picture,
		dimmed : Squares.Picture,
	}

	## The slots that can be found on a screen this wide. Their places are only known at 16:10.
	slots_on : Panel.Width -> List(Slot)
	slots_on = |screen_width| if (Panel.shape(screen_width) == SixteenByTen) slots else []

	## How many cells of colour are read from the part of a slot below the number, across and down.
	grid : { columns : U32, rows : U32 }
	grid = { columns: 4, rows: 3 }

	## How many cells of colour are read from the top of a slot's border, across and down.
	border_grid : { columns : U32, rows : U32 }
	border_grid = { columns: 8, rows: 1 }

	## Whether there's a number to read in a slot that looks like this.
	has_number : Slot, Squares.Picture -> Bool
	has_number = |known, picture|
		match known.holds {
			Orb(_) => look_of(known, picture) == Owned
			Rune(_) | Material(_) => False
		}

	## How many there are of each orb that can be told. What's seen is each slot in turn: the part
	## that's compared, the border, and the number if it has one.
	count_orbs : List(Squares.Picture) -> List({ orb : Verdict.Orb, count : U64 })
	count_orbs = |seen| {
		count_in = |known, picture|
			match known.holds {
				Rune(_) | Material(_) => Err(Unsure)
				Orb(orb) =>
					match look_of(known, picture) {
						Owned => {
							count = Digits.read(picture.drop_first(compared_cells + border.len()))?
							Ok({ orb, count })
						}
						Dimmed => Ok({ orb, count: 0 })
						Unsure => Err(Unsure)
					}
			}
		slots.map2(seen, count_in).keep_oks(|counted| counted)
	}

	## Which runes are there, of the ones that can be told.
	find_runes : List(Squares.Picture) -> List({ rune : Str, is_owned : Bool })
	find_runes = |seen| {
		rune_in = |known, picture|
			match (known.holds, look_of(known, picture)) {
				(Rune(rune), Owned) => Ok({ rune, is_owned: True })
				(Rune(rune), Dimmed) => Ok({ rune, is_owned: False })
				(Rune(_), Unsure) | (Orb(_), _) | (Material(_), _) => Err(NotARune)
			}
		slots.map2(seen, rune_in).keep_oks(|found| found)
	}

	## Where an orb, rune or material is, if it's surely there.
	find : List(Squares.Picture), Str -> Try(Overlay.ScreenArea, [NotInSight])
	find = |seen, name| {
		slots_holding_it = slots.map2(seen, |known, picture| { known, picture }).keep_if(
			|{ known, picture }| name_of(known.holds) == name and Squares.is_alike(
				known.owned,
				picture.take_first(compared_cells),
			),
		)
		slots_holding_it.first().map_ok(|{ known, .. }| known.frame).map_err(|_| NotInSight)
	}

	## The Exalted Orb was only ever seen dimmed, and the others only owned, apart from the Regal
	## Orb. The game dims by drawing the same picture at a fifth of its strength, so the rest
	## follows. Nothing asks whether a material is dimmed, so those have no such picture.
	slots : List(Slot)
	slots = [
		slot({
			holds: Orb(Transmutation),
			left: 782,
			top: 578,
			owned: [
				0x122442,
				0x1f5190,
				0x4384cb,
				0x4a7ba3,
				0x182d48,
				0x173e74,
				0x174274,
				0x2f5b89,
				0x1b293e,
				0x22406c,
				0x0d203a,
				0x091e37,
			],
			dimmed: [
				0x090c13,
				0x0d1723,
				0x131f2e,
				0x141c24,
				0x080d15,
				0x0b121d,
				0x09121d,
				0x0f1721,
				0x0a0c10,
				0x0b121b,
				0x060a11,
				0x06090e,
			],
		}),
		slot({
			holds: Orb(Augmentation),
			left: 782,
			top: 778,
			owned: [
				0x3f71a8,
				0x3c5278,
				0x496187,
				0x2c3a5a,
				0x4d6d9c,
				0x3e5f95,
				0x394e6c,
				0x1b253c,
				0x5a82bb,
				0x364c69,
				0x28374f,
				0x18223b,
			],
			dimmed: [
				0x121b28,
				0x13171e,
				0x141920,
				0x0e0f15,
				0x131a26,
				0x121824,
				0x10141b,
				0x0b0c12,
				0x161e29,
				0x0f141b,
				0x0b0e15,
				0x090a0e,
			],
		}),
		slot({
			holds: Orb(Regal),
			left: 782,
			top: 978,
			owned: [
				0x415170,
				0x5f5e62,
				0x5e5038,
				0x8f7148,
				0x5476ae,
				0x545366,
				0x58452a,
				0x554229,
				0x314a6a,
				0x383a4a,
				0x59462e,
				0x6b573a,
			],
			dimmed: [
				0x11151b,
				0x171718,
				0x171510,
				0x211a12,
				0x141c29,
				0x151418,
				0x16120e,
				0x15110e,
				0x0e1219,
				0x101014,
				0x15110e,
				0x18140f,
			],
		}),
		slot({
			holds: Orb(Exalted),
			left: 782,
			top: 1178,
			owned: [
				0x54442c,
				0x4c3e2a,
				0x4b402e,
				0x7b6c4d,
				0x39362f,
				0x252118,
				0x453926,
				0x4b3d2a,
				0x292219,
				0x322918,
				0x504635,
				0x50432f,
			],
			dimmed: [
				0x15120e,
				0x14110e,
				0x15120f,
				0x211d16,
				0x100f0f,
				0x0d0c0c,
				0x12100d,
				0x14120f,
				0x0e0d0c,
				0x0f0d0c,
				0x14130f,
				0x14110d,
			],
		}),
		slot({
			holds: Rune("Lesser Desert Rune"),
			left: 782,
			top: 720,
			owned: [
				0x6b8dc4,
				0x698ec8,
				0x607296,
				0x2c2a2a,
				0x606875,
				0x4c4b51,
				0x3a3635,
				0x45413d,
				0x292624,
				0x292726,
				0x201f1f,
				0x232224,
			],
			dimmed: [
				0x1a212d,
				0x1c232e,
				0x191c23,
				0x0e0c0c,
				0x17191e,
				0x151416,
				0x101011,
				0x131212,
				0x0d0b0b,
				0x0d0d0d,
				0x090a0b,
				0x0b0a0a,
			],
		}),
		slot({
			holds: Rune("Lesser Storm Rune"),
			left: 2022,
			top: 720,
			owned: [
				0x6582af,
				0x5b74aa,
				0x494f66,
				0x2d2b2b,
				0x616b7a,
				0x5f6c83,
				0x3a3736,
				0x45403c,
				0x292623,
				0x292727,
				0x1f1f1f,
				0x232224,
			],
			dimmed: [
				0x191f29,
				0x191e28,
				0x141519,
				0x0e0c0c,
				0x171a1f,
				0x191b20,
				0x101011,
				0x131212,
				0x0d0b0b,
				0x0d0d0d,
				0x090a0b,
				0x0b0a0a,
			],
		}),
		slot({
			holds: Rune("Lesser Robust Rune"),
			left: 782,
			top: 1320,
			owned: [
				0x4c5d89,
				0x6884b4,
				0x586580,
				0x2d2c2f,
				0x728196,
				0x4d4b50,
				0x3a3636,
				0x44403c,
				0x292624,
				0x282726,
				0x201f1f,
				0x232324,
			],
			dimmed: [
				0x141721,
				0x1c212a,
				0x17191f,
				0x0e0d0d,
				0x1a1e24,
				0x151416,
				0x101011,
				0x131212,
				0x0d0b0b,
				0x0d0d0d,
				0x090a0b,
				0x0b0a0a,
			],
		}),
		slot({
			holds: Rune("Lesser Resolve Rune"),
			left: 2022,
			top: 1320,
			owned: [
				0x485883,
				0x7292c1,
				0x5e6a81,
				0x303033,
				0x6e7c91,
				0x4d4b50,
				0x3a3636,
				0x44403c,
				0x292623,
				0x292726,
				0x201f1f,
				0x232324,
			],
			dimmed: [
				0x131620,
				0x1e242c,
				0x191a1f,
				0x0e0d0d,
				0x1a1d23,
				0x151416,
				0x101011,
				0x131212,
				0x0d0b0b,
				0x0d0d0d,
				0x090a0b,
				0x0b0a0a,
			],
		}),
		slot({
			holds: Material(Alchemy),
			left: 1382,
			top: 578,
			owned: [
				0x4c402f,
				0x846e4a,
				0x896b44,
				0x9b7d55,
				0x483c2d,
				0x6b573c,
				0x5d482e,
				0x543d22,
				0x36312c,
				0x2d261d,
				0x564229,
				0x372916,
			],
			dimmed: [],
		}),
		slot({
			holds: Material(Etcher),
			left: 1981,
			top: 1038,
			owned: [
				0x0e0f25,
				0x323a41,
				0x201f24,
				0x09081f,
				0x363944,
				0x16171f,
				0x101028,
				0x07071f,
				0x202531,
				0x08081f,
				0x07071f,
				0x06061f,
			],
			dimmed: [],
		}),
		slot({
			holds: Material(Scrap),
			left: 2182,
			top: 1038,
			owned: [
				0x252322,
				0x35322f,
				0x423f3c,
				0x4a484a,
				0x171417,
				0x2e2b29,
				0x302d2d,
				0x3c393a,
				0x1e1a1c,
				0x282220,
				0x231f1e,
				0x28272b,
			],
			dimmed: [],
		}),
		slot({
			holds: Material(Whetstone),
			left: 2381,
			top: 1038,
			owned: [
				0x5b5755,
				0x6d6660,
				0x5d5652,
				0x141020,
				0x635f5b,
				0x474340,
				0x171422,
				0x100e20,
				0x585551,
				0x1c1b23,
				0x06061d,
				0x06061e,
			],
			dimmed: [],
		}),
	]

	## What those runes do, as their tooltips say. Nothing in the tab itself says it.
	runes : List(Item)
	runes = [desert_rune, storm_rune, robust_rune, resolve_rune]
		.keep_oks(|text| Item.parse("Item Class: Stackable Currency\nRarity: Currency\n${text}"))
}

## A dimmed picture is so dark that it has to match more closely.
look_of : Stash.Slot, Squares.Picture -> [Owned, Dimmed, Unsure]
look_of = |{ owned, dimmed, .. }, picture| {
	compared = picture.take_first(compared_cells)
	if !Squares.matches(
		picture.sublist({ start: compared_cells, len: border.len() }),
		border,
		{ tolerance: 10 },
	) {
		Unsure
	} else if Squares.is_alike(compared, owned) {
		Owned
	} else if Squares.matches(compared, dimmed, { tolerance: 10 }) {
		Dimmed
	} else {
		Unsure
	}
}

## The top of every slot's border looks the same.
border : Squares.Picture
border = [0x342f29, 0x2c2724, 0x2e2926, 0x2e2926, 0x2e2926, 0x2c2724, 0x272221, 0x312b26]

## What the game calls what a slot holds.
name_of : Stash.Holds -> Str
name_of = |holds|
	match holds {
		Orb(orb) => Verdict.orb_name(orb)
		Rune(rune) => rune
		Material(material) => Verdict.material_name(material)
	}

compared_cells : U64
compared_cells = 12

slot : {
	holds : Stash.Holds,
	left : U32,
	top : U32,
	owned : Squares.Picture,
	dimmed : Squares.Picture,
} -> Stash.Slot
slot = |{ holds, left, top, owned, dimmed }| {
	holds,
	frame: { left, top, right: left + 156, bottom: top + 156 },
	compared: { left: left + 40, top: top + 60, right: left + 120, bottom: top + 120 },
	border: { left: left - 8, top: top - 10, right: left + 168, bottom: top + 2 },
	owned,
	dimmed,
}

desert_rune : Str
desert_rune =
	\\Lesser Desert Rune
	\\--------
	\\Martial Weapon: Adds 4 to 6 Fire Damage
	\\Wand or Staff: Gain 12% of Damage as Extra Fire Damage
	\\Armour: +10% to Fire Resistance

storm_rune : Str
storm_rune =
	\\Lesser Storm Rune
	\\--------
	\\Martial Weapon: Adds 1 to 10 Lightning Damage
	\\Wand or Staff: Gain 12% of Damage as Extra Lightning Damage
	\\Armour: +10% to Lightning Resistance

robust_rune : Str
robust_rune =
	\\Lesser Robust Rune
	\\--------
	\\All Equipment: +6 to Strength

resolve_rune : Str
resolve_rune =
	\\Lesser Resolve Rune
	\\--------
	\\All Equipment: +6 to Intelligence

expect Stash.find(Fixture.stash_tabs.currency, "Orb of Augmentation")
	.map_ok(|area| area.top) == Ok(778)
expect Stash.find(Fixture.stash_tabs.runes, "Lesser Robust Rune").map_ok(
	|area| { left: area.left, top: area.top },
) == Ok({ left: 782, top: 1320 })
expect [
	Stash.find(Fixture.stash_tabs.currency, "Regal Orb"),
	Stash.find([], "Orb of Augmentation"),
] == [
	Err(NotInSight),
	Err(NotInSight),
]

expect Verdict.every_material.map(Verdict.material_name)
	.all(|name| Stash.find(Fixture.stash_tabs.runes, name) == Err(NotInSight))

# Each material is found in its own place, and only in the currency tab.
expect {
	lefts = Verdict.every_material.map(Verdict.material_name)
		.keep_oks(|name| Stash.find(Fixture.stash_tabs.currency, name))
		.map(|area| area.left)
	lefts == [1382, 2182, 2381, 1981]
}

# An orb that's dimmed is one there's none of.
expect Stash.count_orbs(Fixture.stash_tabs.currency) == [
	{ orb: Transmutation, count: 11 },
	{ orb: Augmentation, count: 12 },
	{ orb: Regal, count: 0 },
	{ orb: Exalted, count: 0 },
]
expect Stash.find_runes(Fixture.stash_tabs.runes) == Stash.runes.map(
	|rune| { rune: rune.name, is_owned: True },
)

## What's left to see when something dark is over the right half of every slot.
half_covered : List(Squares.Picture) -> List(Squares.Picture)
half_covered = |seen| seen.map(
	|picture| picture.map_with_index(
		|color, index| if index >= compared_cells + 4 and index < compared_cells + border.len() {
			0x0a0a0a
		} else {
			color
		},
	),
)

# Neither tab says anything about what's in the other, and nor does one that's partly covered.
expect [Fixture.stash_tabs.runes, half_covered(Fixture.stash_tabs.currency), []]
	.map(Stash.count_orbs) == [
	[],
	[],
	[],
]
expect [Fixture.stash_tabs.currency, half_covered(Fixture.stash_tabs.runes), []]
	.map(Stash.find_runes) == [
	[],
	[],
	[],
]

# A number that can't be read isn't none.
expect {
	without_numbers = Fixture.stash_tabs.currency.map(
		|picture| picture.take_first(compared_cells + border.len()),
	)
	Stash.count_orbs(without_numbers).map(|{ orb, .. }| orb) == [Regal, Exalted]
}

expect {
	rune_of = |{ holds, .. }|
		match holds {
			Rune(rune) => Ok(rune)
			Orb(_) | Material(_) => Err(NotARune)
		}
	Stash.slots.keep_oks(rune_of) == Stash.runes.map(|rune| rune.name)
}
expect [5120, 5688].map(|screen_width| Stash.slots_on(Ok(screen_width)).len()) == [12, 0]

# A rune isn't counted as an orb, even when a number shows on its square.
expect {
	number = (Fixture.stash_tabs.currency.first() ?? []).drop_first(compared_cells + border.len())
	Stash.count_orbs(Fixture.stash_tabs.runes.map(|picture| picture.concat(number))) == []
}

# A rune's slot has no number to read, even when the rune is there.
expect {
	desert = Stash.slots.find_first(|known| known.holds == Rune("Lesser Desert Rune"))?
	picture = Fixture.stash_tabs.runes.get(4)?
	!Stash.has_number(desert, picture)
}

# An orb's slot has one when the orb is there.
expect {
	transmutation = Stash.slots.first()?
	picture = Fixture.stash_tabs.currency.first()?
	Stash.has_number(transmutation, picture)
}
