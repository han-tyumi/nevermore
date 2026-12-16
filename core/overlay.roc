## Shows a verdict on the copied item when a shortcut is pressed.
app [main!] { pf: platform "../overlay/platform/main.roc" }

import pf.Overlay
import Item
import Verdict
import "../profiles/blood-mage.json" as profile_json : Str

Shortcut : [Judge, RememberAsWorn, Quit]

Model : { profile : Verdict.Profile, player : Verdict.Player, worn : Dict(Str, Item) }

main! : List(Str) => Try({}, _)
main! = |_args| {
	profile : Try(Verdict.Profile, [InvalidJson(Str)])
	profile = Json.parse(profile_json)

	model : Model
	model = { profile: profile?, player: placeholder_player, worn: Dict.empty() }

	Overlay.run!({
		title: "Nevermore",
		shortcuts: [{ keys: "Ctrl+Alt+D", message: Judge }, { keys: "Ctrl+Alt+W", message: RememberAsWorn }, { keys: "Ctrl+Alt+Q", message: Quit }],
		model,
		update!,
	})
}

## Stands in until these are read from the game log and the orb stacks.
placeholder_player : Verdict.Player
placeholder_player = { level: 8, can_salvage: False, orbs: { transmutation: 0, augmentation: 0, regal: 0, exalted: 0 } }

update! : Model, Shortcut => { model : Model, card : Try(Overlay.Card, [NoCard]) }
update! = |model, shortcut|
	match (Item.parse(Overlay.clipboard_text!({})), shortcut) {
		(_, Quit) => {
			Overlay.close!({})
			{ model, card: Err(NoCard) }
		}
		(Err(NotAnItem), _) => { model, card: Ok(message_card("That isn't an item.", "Copy one in the game first.")) }
		(Ok(item), Judge) => {
			worn = model.worn.get(item.class).map_err(|_| NothingWorn)
			{ model, card: Ok(verdict_card(item, Verdict.decide(item, worn, model.profile, model.player))) }
		}
		(Ok(item), RememberAsWorn) => {
			model: { ..model, worn: model.worn.insert(item.class, item) },
			card: Ok(message_card("Wearing", item.name)),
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
