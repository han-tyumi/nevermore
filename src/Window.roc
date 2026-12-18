## Tells which of the game's windows is open, from the text on screen.
Window := [].{

	## What a window can be for, as the verdict on an item that belongs there.
	Purpose : [Disenchant, Sell]

	## What the open window is for, if that can be told. A tooltip can cover a window's title, so the
	## tooltip's own text counts too. The salvage bench's window isn't known, because no screenshot has
	## shown it.
	purpose : List({ text : Str, .. }) -> Try(Purpose, [NoWindow])
	purpose = |lines| {
		shows = |known| lines.any(|line| known.any(|text| line.text.caseless_ascii_equals(text)))
		if shows(["Your Offer", "Disenchants for:"]) {
			Ok(Disenchant)
		} else if shows(["Buy or Sell", "Buyback"]) or lines.any(|line| Window.is_button(line.text, "Buy Item") or Window.is_button(line.text, "Sell Item")) {
			Ok(Sell)
		} else {
			Err(NoWindow)
		}
	}

	## Whether this is the window of a seller with random items.
	sells_random : List({ text : Str, .. }) -> Bool
	sells_random = |lines| lines.any(|line| line.text.caseless_ascii_equals("Obscurities"))

	## Whether the game's build plan is open, where the skills to cut are.
	is_build_plan : List({ text : Str, .. }) -> Bool
	is_build_plan = |lines| lines.any(|line| line.text.caseless_ascii_equals("Build Plan"))

	## Whether the game's window with the skills in use is open.
	is_skills : List({ text : Str, .. }) -> Bool
	is_skills = |lines| lines.any(|line| line.text.starts_with("SUPPORT GEM CAPACITY"))

	## Whether a stash is open, going by the box under it that searches it.
	is_stash : List({ text : Str, .. }) -> Bool
	is_stash = |lines| lines.any(|line| line.text.with_ascii_lowercased().starts_with("enter keywords here"))

	## Whether this is the button with that name. The one to press can be read along with it, as in
	## "Y Buy Item".
	is_button : Str, Str -> Bool
	is_button = |text, name| text == name or text.ends_with(" ${name}")
}

purpose_of : List(Str) -> Try(Window.Purpose, [NoWindow])
purpose_of = |texts| Window.purpose(texts.map(|text| { text, left: 0 }))

expect purpose_of(["BUY OR SELL", "LI", "Buyback", "Enter keywords here..."]) == Ok(Sell)
expect ["Y Buy Item", "Sell Item"].map(|button| purpose_of(["Enter keywords here...", button])) == [Ok(Sell), Ok(Sell)]
expect ["YOUR OFFER", "DISENCHANTS FOR:"].map(|text| purpose_of([text, "ACCEPT"])) == [Ok(Disenchant), Ok(Disenchant)]

# The way there has the name in it too.
expect ["OBSCURITIES", "Buy Obscurities"].map(|text| Window.sells_random([{ text, left: 0 }])) == [True, False]

# Notes a player has over the game, and the rest of what's on screen, aren't windows.
expect purpose_of(["INVENTORY", "4. Blue or yellow name? Disenchant it.", "5. Plain white: sell it.", "SALVAGE BENCH", "ACCEPT"]) == Err(NoWindow)

expect [["SKILLS", "LVL:5 BONE CAGE", "SUPPORT GEM CAPACITY:"], ["for SKILLS, BUFF and DEBUFF information."]].map(|texts| Window.is_skills(texts.map(|text| { text, left: 0 }))) == [True, False]

# The inventory has a button for the notes of the build.
expect [["BUILD PLAN", "UNEARTH"], ["INVENTORY", "R) Show Build Planner Notes"]].map(|texts| Window.is_build_plan(texts.map(|text| { text, left: 0 }))) == [True, False]

expect [["INVENTORY", "Enter keywords here..."], ["INVENTORY"]].map(|texts| Window.is_stash(texts.map(|text| { text, left: 0 }))) == [True, False]
