## Reads one JSON request per line and answers each with one line of JSON.
app [main!] { pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst" }

import pf.OsStr
import pf.Stdin
import pf.Stdout
import Item
import Verdict

Request : { item : Str, worn : Str, profile : Verdict.Profile, player : Verdict.Player }

Reply : { action : Str, reason : Str, name : Str, score : Dec, worn_score : Dec, good_stats : List(Str), orb_tip : Str }

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	for! line in Stdin.lines() {
		Stdout.line!(Json.to_str(reply_to(line?)))?
	}
	Ok({})
}

reply_to : Str -> Reply
reply_to = |line| {
	request : Try(Request, [InvalidJson(Str)])
	request = Json.parse(line)
	match request {
		Err(InvalidJson(problem)) => failure("The request wasn't valid: ${problem}")
		Ok({ item: item_text, worn, profile, player }) =>
			match Item.parse(item_text) {
				Err(NotAnItem) => failure("That isn't an item.")
				Ok(item) => {
					verdict = Verdict.decide(item, Item.parse(worn).map_err(|_| NothingWorn), profile, player)
					{
						action: verdict.action,
						reason: verdict.reason,
						name: item.name,
						score: verdict.score,
						worn_score: verdict.worn_score,
						good_stats: verdict.good_stats,
						orb_tip: verdict.orb_tip,
					}
				}
			}
	}
}

failure : Str -> Reply
failure = |reason| { action: "Unknown", reason, name: "", score: 0, worn_score: 0, good_stats: [], orb_tip: "" }
