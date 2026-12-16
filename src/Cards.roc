import pf.Overlay
import Item
import Verdict

## The wording and colours of the cards.
Cards := [].{

	no_build : Overlay.Card
	no_build = message("I don't know your build", "Pick one in the game that has a \"nevermore\" section.")

	nothing : Overlay.Card
	nothing = message("Nothing to judge", "Point at an item first.")

	message : Str, Str -> Overlay.Card
	message = |title, detail| card([heading(title), body(detail, muted)])

	worn : { name : Str, is_new : Bool, orb_tip : Str } -> Overlay.Card
	worn = |{ name, is_new, orb_tip }|
		card([
			heading(if (is_new) "Remembered as worn" else "You're wearing this"),
			body(name, muted),
			tip(orb_tip),
		])

	status : { level : U64, orbs : Verdict.Orbs, free_squares : U64, is_up_to_date : Bool } -> Overlay.Card
	status = |{ level, orbs, free_squares, is_up_to_date }| {
		count = |amount, name| if (amount > 0) ["${amount.to_str()} ${name}"] else []
		owned = count(orbs.transmutation, "Transmutation")
			.concat(count(orbs.augmentation, "Augmentation"))
			.concat(count(orbs.regal, "Regal"))
			.concat(count(orbs.exalted, "Exalted"))
		card([
			heading(if (is_up_to_date) "Your gear is up to date" else "Your gear has changed"),
			body("Level ${level.to_str()}, ${free_squares.to_str()} of 60 bag squares free", muted),
			body(if (owned.is_empty()) "Point at your orbs to count them." else "Orbs last counted: ${owned |> Str.join_with(", ")}", muted),
		])
	}

	verdict : Item, Verdict -> Overlay.Card
	verdict = |item, verdict_on_it|
		card(
			[
				headline(verdict_on_it.action),
				body(item.name, muted),
				body(verdict_on_it.reason, plain),
			]
				.concat(verdict_on_it.good_stats.map(|stat| body(stat, stat_color)))
				.append(body(if (verdict_on_it.score > 0 or verdict_on_it.worn_score > 0) "Score ${short(verdict_on_it.score)}, yours ${short(verdict_on_it.worn_score)}" else "", muted))
				.append(tip(verdict_on_it.orb_tip)),
		)

	crafting : { orb : Str, item : Str, advice : { action : Str, reason : Str } } -> Overlay.Card
	crafting = |{ orb, item, advice }|
		card([
			headline(advice.action),
			body("${orb} on ${item}", muted),
			body(advice.reason, plain),
		])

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
}

card : List(Overlay.Line) -> Overlay.Card
card = |lines| { lines: lines.drop_if(|line| line.text.is_empty()), outlines: [], background: 0x17060a, border: 0x6b2a38, seconds: 8 }

heading : Str -> Overlay.Line
heading = |text| { text, color: plain, size: 18, bold: True }

headline : Str -> Overlay.Line
headline = |text| { text, color: action_color(text), size: 26, bold: True }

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
