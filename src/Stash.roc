import Bag
import Panel

## Finds orbs in the stash's currency tab, where each kind has its own place.
Stash := [].{
	Area : { left : U32, top : U32, right : U32, bottom : U32 }

	## Each orb's square on a picture 3200 pixels tall, and the part of it that's compared. That's
	## below the number, which changes with each use.
	slots : List({ orb : Str, frame : Area, compared : Area, picture : Bag.Picture })
	slots = [
		slot({ orb: "Orb of Transmutation", top: 578, picture: [0x122442, 0x1f5190, 0x4384cb, 0x4a7ba3, 0x182d48, 0x173e74, 0x174274, 0x2f5b89, 0x1b293e, 0x22406c, 0x0d203a, 0x091e37] }),
		slot({ orb: "Orb of Augmentation", top: 778, picture: [0x3f71a8, 0x3c5278, 0x496187, 0x2c3a5a, 0x4d6d9c, 0x3e5f95, 0x394e6c, 0x1b253c, 0x5a82bb, 0x364c69, 0x28374f, 0x18223b] }),
		slot({ orb: "Regal Orb", top: 978, picture: [0x415170, 0x5f5e62, 0x5e5038, 0x8f7148, 0x5476ae, 0x545366, 0x58452a, 0x554229, 0x314a6a, 0x383a4a, 0x59462e, 0x6b573a] }),
	]

	## The slots that can be found on a screen this wide. Their places are only known at 16:10.
	slots_on : U32 -> List({ orb : Str, frame : Area, compared : Area, picture : Bag.Picture })
	slots_on = |screen_width| if (Panel.shape(screen_width) == SixteenByTen) slots else []

	grid : { columns : U32, rows : U32 }
	grid = { columns: 4, rows: 3 }

	## Where an orb is, if it's surely there. The pictures are of each slot in turn. An empty slot
	## is much darker.
	find : List(Bag.Picture), Str -> Try(Area, [NotInSight])
	find = |pictures, orb| {
		in_sight = List.map2(slots, pictures, |known, picture| { known, picture }).keep_if(|{ known, picture }| known.orb == orb and Bag.is_alike(known.picture, picture))
		in_sight.first().map_ok(|{ known, .. }| known.frame).map_err(|_| NotInSight)
	}
}

slot = |{ orb, top, picture }| {
	orb,
	frame: { left: 782, top, right: 938, bottom: top + 156 },
	compared: { left: 822, top: top + 60, right: 902, bottom: top + 120 },
	picture,
}

pictures_in_tab : List(Bag.Picture)
pictures_in_tab = Stash.slots.map(|{ picture, .. }| picture)

expect Stash.find(pictures_in_tab, "Regal Orb").map_ok(|area| area.top) == Ok(978)
expect Stash.find(pictures_in_tab, "Exalted Orb") == Err(NotInSight)
expect Stash.find([], "Regal Orb") == Err(NotInSight)

# Another tab can have a different orb in the same place.
expect Stash.find(pictures_in_tab.drop_first(1), "Regal Orb") == Err(NotInSight)

expect [5120, 5688].map(|screen_width| Stash.slots_on(screen_width).len()) == [3, 0]
