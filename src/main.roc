## Shows a verdict on the item you're pointing at when a shortcut is pressed.
app [main!] { pf: platform "../overlay/platform/main.roc" }

import pf.Overlay
import Build
import Filter
import Gear
import Item
import Tooltip
import Verdict
import Worn

Shortcut : [LookAtScreen, JudgeCopy, WearCopy, UpdateFilter, Quit]

Model : { profile : Verdict.Profile, saved : Saved }

Saved : { level : U64, orbs : Verdict.Orbs, worn : List(Str), pictures : List(Gear.SlotPicture) }

game_title = "Path of Exile 2"

## Nothing needs more than level 100, so an unknown level never rules an item out.
unknown_level = 100

main! : List(Str) => Try({}, _)
main! = |_args| {
	Overlay.run!({
		title: "Nevermore",
		shortcuts: [
			# A controller can't use the game's copy shortcut, because any key press in the stash
			# moves from the item to the search box.
			{ keys: "F13", message: LookAtScreen },
			{ keys: "F14", message: LookAtScreen },
			{ keys: "Ctrl+Alt+D", message: JudgeCopy },
			{ keys: "Ctrl+Alt+W", message: WearCopy },
			{ keys: "Ctrl+Alt+F", message: UpdateFilter },
			{ keys: "Ctrl+Alt+Q", message: Quit },
		],
		init!: load_saved!,
		update!,
	})
}

load_saved! : {} => Saved
load_saved! = |{}| {
	text = Overlay.load!({})
	saved : Try(Saved, [InvalidJson(Str)])
	saved = Json.parse(text)

	# Files from before gear pictures were kept don't have any.
	without_pictures : Try({ level : U64, orbs : Verdict.Orbs, worn : List(Str) }, [InvalidJson(Str)])
	without_pictures = Json.parse(text)
	match (saved, without_pictures) {
		(Ok(known), _) => known
		(_, Ok({ level, orbs, worn })) => { level, orbs, worn, pictures: [] }
		_ => { level: unknown_level, orbs: { transmutation: 0, augmentation: 0, regal: 0, exalted: 0 }, worn: [], pictures: [] }
	}
}

update! : Saved, Shortcut => { model : Saved, card : Try(Overlay.Card, [NoCard]) }
update! = |saved, shortcut|
	match shortcut {
		Quit => {
			Overlay.close!({})
			{ model: saved, card: Err(NoCard) }
		}
		LookAtScreen =>
			match Overlay.read_screen!(game_title) {
				Err(NotInFront) => { model: saved, card: Err(NoCard) }
				Err(Unreadable) => { model: saved, card: Ok(nothing_card) }
				Ok({ width, lines }) => follow_build!(saved, |model| look!(model, width, clear_up!(lines)))
			}
		JudgeCopy => use_copy!(saved, { puts_on: False })
		WearCopy => use_copy!(saved, { puts_on: True })
		UpdateFilter => { model: saved, card: Ok(update_filter!({})) }
	}

## Handles a shortcut with the build picked in the game, read afresh because it can change.
follow_build! : Saved, (Model => { model : Model, card : Try(Overlay.Card, [NoCard]) }) => { model : Saved, card : Try(Overlay.Card, [NoCard]) }
follow_build! = |saved, handle!|
	match read_profile!({}) {
		Err(NoBuild) => { model: saved, card: Ok(no_build_card) }
		Ok(profile) => {
			handled = handle!({ profile, saved })
			{ model: handled.model.saved, card: handled.card }
		}
	}

read_profile! : {} => Try(Verdict.Profile, [NoBuild])
read_profile! = |{}| {
	for path in Build.active_files(read_setting!("active_builds").ok_or("")) {
		match Build.profile_in(Overlay.read_file!(path).ok_or("")) {
			Ok(profile) => {
				return Ok(profile)
			}
			Err(NoSection) => {}
		}
	}
	Err(NoBuild)
}

game_files! : {} => Str
game_files! = |{}| "${Overlay.documents_folder!({})}/My Games/Path of Exile 2"

## The game's settings have lines such as "item_filter=My filter.filter".
read_setting! : Str => Try(Str, [NotFound])
read_setting! = |name| {
	line = Overlay.last_line_with!({ path: "${game_files!({})}/poe2_production_Config.ini", text: "${name}=" })?
	Ok(line.drop_prefix("${name}="))
}

## Brings the item filter picked in the game up to date with the build.
update_filter! : {} => Overlay.Card
update_filter! = |{}| {
	name = read_setting!("item_filter").ok_or("")
	path = "${game_files!({})}/${name}"
	match (read_profile!({}), Overlay.read_file!(path)) {
		(Err(NoBuild), _) => no_build_card
		(_, Err(NotFound)) => message_card("I can't find your item filter", "Pick one in the game's options that's on this computer.")
		(Ok(profile), Ok(filter)) =>
			match Filter.update(filter, profile) {
				Err(NoMarkers) => message_card("I can't change this filter", "It needs lines that mark where my rules go.")
				Ok(updated) if updated == filter => message_card("Your filter already matches your build", name)
				Ok(updated) =>
					match Overlay.write_file!({ path, text: updated }) {
						Ok({}) => message_card("Your filter now matches your build", "Reload it in the game's options.")
						Err(NotWritten) => message_card("I couldn't save your filter", name)
					}
			}
	}
}

use_copy! : Saved, { puts_on : Bool } => { model : Saved, card : Try(Overlay.Card, [NoCard]) }
use_copy! = |saved, { puts_on }|
	match Overlay.copy_from!(game_title) {
		Err(NotInFront) => { model: saved, card: Err(NoCard) }
		Err(NothingCopied) => { model: saved, card: Ok(nothing_card) }
		Ok(text) => follow_build!(saved, |model| judge_copy!(model, text, { puts_on: puts_on }))
	}

judge_copy! : Model, Str, { puts_on : Bool } => { model : Model, card : Try(Overlay.Card, [NoCard]) }
judge_copy! = |{ profile, saved }, text, { puts_on }| {
	is_gear = Item.parse(text).map_ok(|item| item.rarity != "Currency" and item.rarity != "Gem").ok_or(False)
	wears = puts_on and is_gear
	worn = if (wears) Worn.wear(saved.worn, text, profile) else saved.worn
	model = remember!({ profile, saved }, { ..saved, worn }, Ok(text))
	{ model, card: Ok(item_card(model, text, { newly_worn: wears })) }
}

## Brings everything remembered up to date with the screen, then judges the item pointed at.
look! : Model, U32, List(Overlay.ScreenLine) => { model : Model, card : Try(Overlay.Card, [NoCard]) }
look! = |{ profile, saved }, width, lines| {
	tooltips = Tooltip.read(lines)
	shows_gear = Gear.is_shown(lines, width)
	slots = if (shows_gear) Gear.visible_slots(width, Tooltip.covered_areas(lines)) else []
	var $seen = []
	for { slot, area, .. } in slots {
		$seen = $seen.append({ slot, picture: Overlay.colors_in!(area, Gear.grid) })
	}
	seen = if (tooltips.pointed_at == Err(NoTooltip)) $seen else Gear.without_empty($seen)
	synced = Gear.sync({ worn: saved.worn, pictures: saved.pictures }, { read: tooltips.worn.map_err(|_| NothingRead), seen }, profile)
	model = remember!({ profile, saved }, { ..saved, worn: synced.remembered.worn, pictures: synced.remembered.pictures }, tooltips.pointed_at.map_err(|_| NothingRead))
	shown = match (tooltips.pointed_at, Tooltip.picked_orb(lines)) {
		(Err(NoTooltip), _) if shows_gear => status_card(model.saved, Gear.count_free(Overlay.colors_in!(Gear.bag_area(width), Gear.bag_grid)), synced.unsure_of.is_empty())
		(Err(NoTooltip), _) => nothing_card
		(Err(ShowsRanges), _) => message_card("I can't read roll ranges", "Hide those first.")
		(Err(Unclear), _) => message_card("I can't read all of it", "Move off it and back, then try again.")
		(Ok(text), Ok(orb)) => crafting_card(text, orb, profile)
		(Ok(text), Err(NotCrafting)) => item_card(model, text, { newly_worn: model.saved.worn != saved.worn and tooltips.worn == tooltips.pointed_at })
	}
	unsure_frames = slots.keep_if(|{ slot, .. }| synced.unsure_of.contains(slot)).map(|{ frame, .. }| frame)
	{ model, card: Ok(point_out(shown, unsure_frames)) }
}

## Saves what changed, along with the level and any stack of orbs that was just read.
remember! : Model, Saved, Try(Str, _) => Model
remember! = |{ profile, saved }, updated, read| {
	orbs = read.map_ok(|text| Item.parse(text).map_ok(|item| Verdict.count_orbs(saved.orbs, item)).ok_or(saved.orbs)).ok_or(saved.orbs)
	next = { ..updated, level: current_level!(saved.level), orbs }
	if next != saved {
		Overlay.save!(Json.to_str(next))
	}
	{ profile, saved: next }
}

## Reads the parts of a tooltip with missing text again.
clear_up! : List(Overlay.ScreenLine) => List(Overlay.ScreenLine)
clear_up! = |lines| {
	var $lines = lines
	for area in Tooltip.unclear_areas(lines) {
		$lines = Tooltip.replace_area($lines, area, Overlay.read_area!(area))
	}
	$lines
}

item_card : Model, Str, { newly_worn : Bool } -> Overlay.Card
item_card = |{ profile, saved }, text, { newly_worn }|
	match Item.parse(text) {
		Err(NotAnItem) => message_card("That isn't an item", "Point at an item first.")
		Ok(item) =>
			if Worn.holds(saved.worn, item, profile) {
				card([
					{ text: if (newly_worn) "Remembered as worn" else "You're wearing this", color: plain, size: 18, bold: True },
					body(item.name, muted),
					tip(Verdict.improve(item, profile, saved.orbs)),
				])
			} else {
				player = { level: saved.level, can_salvage: False, orbs: saved.orbs }
				verdict_card(item, Verdict.decide(item, Worn.score_to_beat(saved.worn, item, profile), profile, player))
			}
	}

status_card : Saved, U64, Bool -> Overlay.Card
status_card = |{ level, orbs, .. }, free_squares, is_up_to_date| {
	count = |amount, name| if (amount > 0) ["${amount.to_str()} ${name}"] else []
	owned = count(orbs.transmutation, "Transmutation")
		.concat(count(orbs.augmentation, "Augmentation"))
		.concat(count(orbs.regal, "Regal"))
		.concat(count(orbs.exalted, "Exalted"))
	card([
		{ text: if (is_up_to_date) "Your gear is up to date" else "Your gear has changed", color: plain, size: 18, bold: True },
		body("Level ${level.to_str()}, ${free_squares.to_str()} of 60 bag squares free", muted),
		body(if (owned.is_empty()) "Point at your orbs to count them." else "Orbs last counted: ${owned |> Str.join_with(", ")}", muted),
	])
}

## Outlines the gear that needs to be pointed at.
point_out : Overlay.Card, List(Overlay.ScreenArea) -> Overlay.Card
point_out = |shown, frames|
	if frames.is_empty() {
		shown
	} else {
		{
			..shown,
			lines: shown.lines.append({ text: "Point at the outlined gear so I can update it.", color: warning_color, size: 14, bold: True }),
			outlines: frames.map(|area| { area, color: warning_color }),
		}
	}

## The game logs lines such as ": Someone (Witch) is now level 8".
current_level! : U64 => U64
current_level! = |saved_level|
	match Overlay.program_folder!(game_title) {
		Err(NotRunning) => saved_level
		Ok(folder) => {
			marker = " is now level "
			match Overlay.last_line_with!({ path: "${folder}/logs/Client.txt", text: marker }) {
				Err(NotFound) => saved_level
				Ok(line) =>
					line
						.split_first(marker)
						.map_ok(|parts| U64.from_str(parts.after.trim()).ok_or(saved_level))
						.ok_or(saved_level)
			}
		}
	}

verdict_card : Item, Verdict -> Overlay.Card
verdict_card = |item, verdict|
	card(
		[
			{ text: verdict.action, color: action_color(verdict.action), size: 26, bold: True },
			body(item.name, muted),
			body(verdict.reason, plain),
		]
			.concat(verdict.good_stats.map(|stat| body(stat, stat_color)))
			.append(body(if (verdict.score > 0 or verdict.worn_score > 0) "Score ${short(verdict.score)}, yours ${short(verdict.worn_score)}" else "", muted))
			.append(tip(verdict.orb_tip)),
	)

## The game already says when an orb can't be used at all.
crafting_card : Str, { name : Str, refusal : Str }, Verdict.Profile -> Overlay.Card
crafting_card = |text, orb, profile| {
	item = Item.parse(text)
	name = item.map_ok(|known| known.name).ok_or("this")
	advice = match item {
		Ok(known) if orb.refusal.is_empty() => Verdict.craft(known, orb.name, profile)
		_ => { action: "Can't use it", reason: orb.refusal }
	}
	card([
		{ text: advice.action, color: action_color(advice.action), size: 26, bold: True },
		body("${orb.name} on ${name}", muted),
		body(advice.reason, plain),
	])
}

no_build_card : Overlay.Card
no_build_card = message_card("I don't know your build", "Pick one in the game that has a \"nevermore\" section.")

nothing_card : Overlay.Card
nothing_card = message_card("Nothing to judge", "Point at an item first.")

message_card : Str, Str -> Overlay.Card
message_card = |title, detail| card([{ text: title, color: plain, size: 18, bold: True }, body(detail, muted)])

card : List(Overlay.Line) -> Overlay.Card
card = |lines| { lines: lines.drop_if(|line| line.text.is_empty()), outlines: [], background: 0x17060a, border: 0x6b2a38, seconds: 8 }

body : Str, U32 -> Overlay.Line
body = |text, color| { text, color, size: 14, bold: False }

tip : Str -> Overlay.Line
tip = |text| { text, color: tip_color, size: 14, bold: True }

short : Dec -> Str
short = |number| number.to_str().drop_suffix(".0")

plain : U32
plain = 0xf6e9df

muted : U32
muted = 0xdcbfb3

stat_color : U32
stat_color = 0xe39a63

tip_color : U32
tip_color = 0x78b4ff

warning_color : U32
warning_color = 0xffb400

action_color : Str -> U32
action_color = |action|
	match action {
		"Wear" | "Keep" => 0xcd5aff
		"Salvage" => 0x46dc5f
		"Disenchant" => 0xffb400
		"Identify" | "Use" | "Use it" => 0x78b4ff
		"Stash" | "Save it" => 0x14f0f0
		_ => muted
	}
