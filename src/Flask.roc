## What a life or mana flask gives back, and how much that's worth.
Flask :: [].{

	## What one drink gives back and in how many seconds, the charges it takes and the most the
	## flask holds, and how much faster than usual it refills, in percent.
	Facts : {
		amount : Dec,
		seconds : Dec,
		charges : Try({ per_drink : Dec, most : Dec }, [Unread]),
		refill : Dec,
	}

	## How much a flask is worth. A drink is worth more when it gives back more, and faster. Then
	## half of it goes by how many drinks the flask holds, for a long fight, and half by how fast it
	## refills, for all the others.
	score : Facts -> Dec
	score = |{ amount, seconds, charges, refill }| {
		drink = if (seconds > 0) amount + amount / seconds else amount
		{ per_drink, most } = charges ?? usual_charges
		holds = most / usual_charges.most
		refills = 1 + refill / 100
		drink * (holds + refills) / 2 * usual_charges.per_drink / per_drink
	}

	## How many times a full flask can be drunk from.
	drinks : Facts -> Try(U64, [Unread])
	drinks = |{ charges, .. }|
		charges.map_ok(|{ per_drink, most }| (most / per_drink).to_u64_wrap())

	## How much faster than usual these stats refill a flask, in percent.
	refill_from : List({ pattern : Str, value : Dec }) -> Dec
	refill_from = |stats| {
		refills = |pattern| {
			name = pattern.with_ascii_lowercased()
			["charges gained", "gain a charge", "charges per second"]
				.any(|part| name.contains(part))
		}
		stats.keep_if(|{ pattern, .. }| refills(pattern)).map(Flask.worth).sum()
	}

	## How much better one of those stats makes a flask, in percent, or nothing if it's worse. What
	## gives charges without a kill is worth more than any that needs one, because it's the only one
	## that fills a flask up again while fighting a single monster.
	worth : { pattern : Str, value : Dec } -> Dec
	worth = |{ pattern, value }| {
		name = pattern.with_ascii_lowercased()
		is_less = name.contains("reduced")
		is_cost = name.contains("charges per use")
		if !Flask.is_counted(pattern) or is_less != is_cost {
			0
		} else if name.contains("per second") {
			value * a_charge_per_second
		} else {
			value
		}
	}

	## Whether a stat is part of what [Flask.score] goes by, so it has no weight of its own.
	is_counted : Str -> Bool
	is_counted = |pattern| {
		name = pattern.with_ascii_lowercased()
		is_about_it = ["amount recovered", "recovery rate", "charge"]
			.any(|part| name.contains(part))
		is_about_it and !Flask.is_base_text(pattern)
	}

	## Whether a line is in the text of any flask: what it recovers and uses, and how to use it,
	## which has no number.
	is_base_text : Str -> Bool
	is_base_text = |pattern|
		!pattern.contains("#") or ["Recovers ", "Consumes "].any(
			|start| pattern.starts_with(start),
		)
}

## What most flasks have, from level 16 on.
usual_charges : { per_drink : Dec, most : Dec }
usual_charges = { per_drink: 10, most: 75 }

## The least of these that a flask can have is 0.15, which makes 75% of it. The most that any other
## stat can refill a flask faster is 70%.
a_charge_per_second : Dec
a_charge_per_second = 500

flask : Flask.Facts
flask = { amount: 90, seconds: 2.5, charges: Ok({ per_drink: 10, most: 75 }), refill: 0 }

# The amount and the amount per second both count, then half the charges and half the refilling.
expect [
	flask,
	{ ..flask, seconds: 0 },
	{ ..flask, charges: Ok({ per_drink: 10, most: 150 }) },
	{ ..flask, charges: Ok({ per_drink: 5, most: 75 }) },
	{ ..flask, charges: Err(Unread) },
	{ ..flask, refill: 100 },
].map(Flask.score) == [126, 90, 189, 252, 126, 189]

expect [
	{ ..flask, charges: Ok({ per_drink: 10, most: 81 }) },
	{ ..flask, charges: Err(Unread) },
].map(Flask.drinks) == [Ok(8), Err(Unread)]

# Less of what it costs is better, and less of anything else is worse.
expect [
	{ pattern: "#% increased Amount Recovered", value: 41 },
	{ pattern: "#% reduced Amount Recovered", value: 50 },
	{ pattern: "#% Increased Recovery Rate", value: 42 },
	{ pattern: "#% increased maximum Charges", value: 25 },
	{ pattern: "#% reduced Charges per use", value: 17 },
	{ pattern: "#% increased Charges per use", value: 17 },
	{ pattern: "#% Chance to gain a charge when you kill an enemy", value: 22 },
	{ pattern: "Gains # Charges per Second", value: 0.2 },
	{ pattern: "+# to maximum Life", value: 9 },
	{ pattern: "Consumes # of # Charges on Use", value: 40 },
].map(Flask.worth) == [41, 0, 42, 25, 17, 0, 22, 100, 0, 0]

# Only what brings charges back refills it.
expect Flask.refill_from([
	{ pattern: "#% increased Charges gained", value: 30 },
	{ pattern: "#% Chance to gain a charge when you kill an enemy", value: 22 },
	{ pattern: "Gains # Charges per Second", value: 0.15 },
	{ pattern: "#% increased maximum Charges", value: 25 },
	{ pattern: "#% reduced Charges per use", value: 17 },
	{ pattern: "#% increased Recovery rate", value: 41 },
]) == 127
