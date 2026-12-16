import pf.Overlay
import Cards
import Gear
import Item
import Kind
import Tooltip
import Verdict
import Worn
import "screens/character.json" as character_text : Str
import "screens/linen_belt.json" as linen_belt_text : Str
import "screens/regal_orb.json" as regal_orb_text : Str
import "screens/worn_wand.json" as worn_wand_text : Str

## Decides what to say about an item, from what was read and what's remembered.
Judge := [].{

	Memory : { level : U64, orbs : Verdict.Orbs, worn : List(Item), pictures : List(Gear.SlotPicture) }

	## Everything read from the screen for one press. The gear and bag are empty if they weren't
	## showing.
	Screen : { width : U32, lines : List(Tooltip.Line), slots : List(Gear.SlotPicture), bag : Gear.Picture }

	## What's remembered next, and the card to show.
	Judged : { memory : Memory, card : Overlay.Card }

	## Items are saved as the text they were read from, so they're read afresh each time.
	to_saved : Memory -> Str
	to_saved = |{ level, orbs, worn, pictures }| {
		saved : Saved
		saved = { level, orbs, worn: worn.map(|item| item.text), pictures }
		Json.to_str(saved)
	}

	## Reads what was saved, or starts afresh.
	from_saved : Str -> Memory
	from_saved = |text| {
		saved : Try(Saved, [InvalidJson(Str)])
		saved = Json.parse(text)

		# Files from before gear pictures were kept don't have any.
		without_pictures : Try({ level : U64, orbs : Verdict.Orbs, worn : List(Str) }, [InvalidJson(Str)])
		without_pictures = Json.parse(text)
		{ level, orbs, worn, pictures } = match (saved, without_pictures) {
			(Ok(known), _) => known
			(_, Ok(known)) => { level: known.level, orbs: known.orbs, worn: known.worn, pictures: [] }
			_ => { level: unknown_level, orbs: { transmutation: 0, augmentation: 0, regal: 0, exalted: 0 }, worn: [], pictures: [] }
		}
		{ level, orbs, worn: worn.keep_oks(Item.parse), pictures }
	}

	## Judges an item the game copied, which may be one that's being put on.
	copy : Memory, Str, { profile : Verdict.Profile, puts_on : Bool } -> Judged
	copy = |before, text, { profile, puts_on }|
		match Item.parse(text) {
			Err(NotAnItem) => { memory: before, card: Cards.message("That isn't an item", "Point at an item first.") }
			Ok(item) => {
				wears = puts_on and Kind.is_gear(item.class)
				worn = if (wears) Worn.wear(before.worn, item, profile) else before.worn
				memory = { ..before, worn, orbs: Verdict.count_orbs(before.orbs, item) }
				{ memory, card: item_card(memory, item, { profile, newly_worn: wears }) }
			}
		}

	## Brings everything remembered up to date with the screen, then judges the item pointed at.
	screen : Memory, Screen, Verdict.Profile -> Judged
	screen = |before, { width, lines, slots, bag }, profile| {
		tooltips = Tooltip.read(lines)
		pointed_at = item_in(tooltips.pointed_at)
		worn = item_in(tooltips.worn)
		seen = if (pointed_at == Err(NoTooltip)) slots else Gear.without_empty(slots)
		synced = Gear.sync({ worn: before.worn, pictures: before.pictures }, { read: worn.map_err(|_| NothingRead), seen }, profile)
		orbs = pointed_at.map_ok(|item| Verdict.count_orbs(before.orbs, item)).ok_or(before.orbs)
		memory = { ..before, orbs, worn: synced.remembered.worn, pictures: synced.remembered.pictures }
		shown = match (pointed_at, Tooltip.picked_orb(lines)) {
			(Err(NoTooltip), _) if Gear.is_shown(lines, width) => Cards.status({ level: memory.level, orbs: memory.orbs, free_squares: Gear.count_free(bag), is_up_to_date: synced.unsure_of.is_empty() })
			(Err(NoTooltip), _) => Cards.nothing
			(Err(ShowsRanges), _) => Cards.message("I can't read roll ranges", "Hide those first.")
			(Err(Unclear), _) => Cards.message("I can't read all of it", "Move off it and back, then try again.")
			(Ok(item), Ok(orb)) => crafting_card(item, orb, profile)
			(Ok(item), Err(NotCrafting)) => item_card(memory, item, { profile, newly_worn: memory.worn != before.worn and worn == pointed_at })
		}
		unsure_frames = Gear.visible_slots(width, Tooltip.covered_areas(lines)).keep_if(|{ slot, .. }| synced.unsure_of.contains(slot)).map(|{ frame, .. }| frame)
		{ memory, card: Cards.point_out(shown, unsure_frames) }
	}
}

Saved : { level : U64, orbs : Verdict.Orbs, worn : List(Str), pictures : List(Gear.SlotPicture) }

## Nothing needs more than level 100, so an unknown level never rules an item out.
unknown_level : U64
unknown_level = 100

item_in : Try(Str, Tooltip.Problem) -> Try(Item, Tooltip.Problem)
item_in = |tooltip|
	match tooltip {
		Ok(text) => Item.parse(text).map_err(|_| Unclear)
		Err(problem) => Err(problem)
	}

item_card : Judge.Memory, Item, { profile : Verdict.Profile, newly_worn : Bool } -> Overlay.Card
item_card = |{ level, orbs, worn, .. }, item, { profile, newly_worn }|
	if Worn.holds(worn, item, profile) {
		Cards.worn({ name: item.name, is_new: newly_worn, orb_tip: Verdict.improve(item, profile, orbs) })
	} else {
		Cards.verdict(item, Verdict.decide(item, Worn.score_to_beat(worn, item, profile), profile, { level, can_salvage: False, orbs }))
	}

## The game already says when an orb can't be used at all.
crafting_card : Item, { name : Str, refusal : Str }, Verdict.Profile -> Overlay.Card
crafting_card = |item, orb, profile| {
	advice = if (orb.refusal.is_empty()) Verdict.craft(item, orb.name, profile) else { action: "Can't use it", reason: orb.refusal }
	Cards.crafting({ orb: orb.name, item: item.name, advice })
}

test_profile : Verdict.Profile
test_profile = {
	slots: [{ class: "Wands", needs_energy_shield: False }, { class: "Belts", needs_energy_shield: False }],
	granted_skills: [],
	energy_shield_weight: 0,
	weights: [{ stat: "#% more Spell Damage", weight: 1 }, { stat: "#% increased Mana Regeneration Rate", weight: 0.5 }, { stat: "#% increased Mana Recovery from Flasks", weight: 0.1 }],
	skills: [],
}

new_memory : Judge.Memory
new_memory = Judge.from_saved("")

screen_from : Str -> Judge.Screen
screen_from = |text| {
	screen : Try(Judge.Screen, [InvalidJson(Str)])
	screen = Json.parse(text)
	screen.ok_or({ width: 0, lines: [], slots: [], bag: [] })
}

look : Judge.Memory, Str -> Judge.Judged
look = |memory, text| Judge.screen(memory, screen_from(text), test_profile)

texts : Judge.Judged -> List(Str)
texts = |judged| judged.card.lines.map(|line| line.text)

outline_reminder = "Point at the outlined gear so I can update it."

after_wand : Judge.Memory
after_wand = look(new_memory, worn_wand_text).memory

copied_belt = "Item Class: Belts\nRarity: Magic\nThing\n--------\n40% increased Mana Recovery from Flasks"

copied_orbs = "Item Class: Stackable Currency\nRarity: Currency\nRegal Orb\n--------\nStack Size: 3/20"

wear : Judge.Memory, Str -> Judge.Judged
wear = |memory, text| Judge.copy(memory, text, { profile: test_profile, puts_on: True })

expect texts(look(new_memory, worn_wand_text)) == ["Remembered as worn", "Apprentice's Bone Wand of Excitement", outline_reminder]
expect texts(look(after_wand, worn_wand_text)) == ["You're wearing this", "Apprentice's Bone Wand of Excitement", outline_reminder]

# The wand's slot is recognized on another screen, so only the rest are outlined.
expect look(new_memory, character_text).card.outlines.len() == 9
expect look(after_wand, character_text).card.outlines.len() == 8
expect look(after_wand, character_text).memory == after_wand

expect texts(look({ ..new_memory, level: 8, pictures: screen_from(character_text).slots }, character_text)) == [
	"Your gear is up to date",
	"Level 8, 59 of 60 bag squares free",
	"Point at your orbs to count them.",
]

expect texts(look(after_wand, linen_belt_text)) == [
	"Wear",
	"Linen Belt",
	"It's better than what you're wearing.",
	"31% Increased Mana Recovery from Flasks",
	"Score 3.1, yours 0",
	outline_reminder,
]
expect texts(look(wear(after_wand, copied_belt).memory, linen_belt_text)).first() == Ok("Sell")

expect texts(look(after_wand, regal_orb_text)) == ["Use it", "Regal Orb on Apprentice's Bone Wand of Excitement", "Both stats are good, and it adds a third."]

expect texts(wear(new_memory, copied_belt)).first() == Ok("Remembered as worn")
expect Judge.copy(new_memory, copied_belt, { profile: test_profile, puts_on: False }).memory == new_memory
expect wear(new_memory, copied_orbs).memory == { ..new_memory, orbs: { ..new_memory.orbs, regal: 3 } }
expect wear(new_memory, "Item Class: Jewels\nRarity: Magic\nEmerald").memory == new_memory
expect texts(wear(new_memory, "hello")) == ["That isn't an item", "Point at an item first."]

expect Judge.from_saved(Judge.to_saved(after_wand)) == after_wand

# A file from before gear pictures were kept.
expect Judge.from_saved("{\"level\":8,\"orbs\":{\"augmentation\":1,\"exalted\":0,\"regal\":0,\"transmutation\":2},\"worn\":[\"${copied_belt.replace_each("\n", "\\n")}\"]}") == {
	level: 8,
	orbs: { transmutation: 2, augmentation: 1, regal: 0, exalted: 0 },
	worn: wear(new_memory, copied_belt).memory.worn,
	pictures: [],
}
