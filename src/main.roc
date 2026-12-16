## Shows a verdict on the item you're pointing at when a shortcut is pressed.
app [main!] { pf: platform "../overlay/platform/main.roc" }

import pf.Overlay
import Item
import Verdict
import Worn
import "../profiles/blood-mage.json" as profile_json : Str

Shortcut : [Judge, RememberAsWorn, Quit]

Model : { profile : Verdict.Profile, saved : Saved }

Saved : { level : U64, orbs : Verdict.Orbs, worn : List(Str) }

game_title = "Path of Exile 2"

## Nothing needs more than level 100, so an unknown level never rules an item out.
unknown_level = 100

main! : List(Str) => Try({}, _)
main! = |_args| {
	profile : Try(Verdict.Profile, [InvalidJson(Str)])
	profile = Json.parse(profile_json)
	known_profile = profile?

	Overlay.run!({
		title: "Nevermore",
		shortcuts: [
			{ keys: "Ctrl+Alt+D", message: Judge },
			{ keys: "F13", message: Judge },
			{ keys: "R2+R3", message: Judge },
			{ keys: "Ctrl+Alt+W", message: RememberAsWorn },
			{ keys: "F14", message: RememberAsWorn },
			{ keys: "Hold R2+R3", message: RememberAsWorn },
			{ keys: "Ctrl+Alt+Q", message: Quit },
		],
		init!: |{}| { profile: known_profile, saved: load_saved!({}) },
		update!,
	})
}

load_saved! : {} => Saved
load_saved! = |{}| {
	saved : Try(Saved, [InvalidJson(Str)])
	saved = Json.parse(Overlay.load!({}))
	saved.ok_or({ level: unknown_level, orbs: { transmutation: 0, augmentation: 0, regal: 0, exalted: 0 }, worn: [] })
}

update! : Model, Shortcut => { model : Model, card : Try(Overlay.Card, [NoCard]) }
update! = |model, shortcut|
	if shortcut == Quit {
		Overlay.close!({})
		{ model, card: Err(NoCard) }
	} else {
		match Overlay.copy_from!(game_title) {
			Err(NotInFront) => { model, card: Err(NoCard) }
			Err(NothingCopied) => { model, card: Ok(message_card("Nothing to judge", "Point at an item first.")) }
			Ok(text) =>
				match Item.parse(text) {
					Err(NotAnItem) => { model, card: Ok(message_card("That isn't an item", "Point at an item first.")) }
					Ok(item) => respond!(model, shortcut, { text, item })
				}
		}
	}

respond! : Model, Shortcut, { text : Str, item : Item } => { model : Model, card : Try(Overlay.Card, [NoCard]) }
respond! = |{ profile, saved }, shortcut, { text, item }| {
	level = current_level!(saved.level)
	orbs = Verdict.count_orbs(saved.orbs, item)
	puts_on = shortcut == RememberAsWorn and item.rarity != "Currency"
	worn = if (puts_on) Worn.wear(saved.worn, text, profile) else saved.worn
	next = { level, orbs, worn }
	if next != saved {
		Overlay.save!(Json.to_str(next))
	}
	next_card = if puts_on {
		message_card("Wearing", item.name)
	} else if worn.contains(text) {
		message_card("You're wearing this", item.name)
	} else {
		player = { level, can_salvage: False, orbs }
		verdict_card(item, Verdict.decide(item, Worn.score_to_beat(worn, item, profile), profile, player))
	}
	{ model: { profile, saved: next }, card: Ok(next_card) }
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
			.append(body("Score ${short(verdict.score)}, yours ${short(verdict.worn_score)}", muted))
			.append({ text: verdict.orb_tip, color: tip_color, size: 14, bold: True }),
	)

message_card : Str, Str -> Overlay.Card
message_card = |title, detail| card([{ text: title, color: plain, size: 18, bold: True }, body(detail, muted)])

card : List(Overlay.Line) -> Overlay.Card
card = |lines| { lines: lines.drop_if(|line| line.text.is_empty()), background: 0x17060a, border: 0x6b2a38, seconds: 8 }

body : Str, U32 -> Overlay.Line
body = |text, color| { text, color, size: 14, bold: False }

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

action_color : Str -> U32
action_color = |action|
	match action {
		"Wear" | "Keep" => 0xcd5aff
		"Salvage" => 0x46dc5f
		"Disenchant" => 0xffb400
		"Identify" => 0x78b4ff
		"Stash" => 0x14f0f0
		_ => muted
	}
