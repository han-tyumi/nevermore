## A value read from JSON that can turn out unusable without spoiling what's around it, so a mistake
## can be traced to the one value it's in. Broken has the parser's own words for what's wrong.
Lenient(inner) := [Fine(inner), Broken(Str)].{

	parser_for : encoding -> Parse(Lenient(inner), state)
		where [
			inner.parser_for : encoding -> Parse(inner, state),
			encoding.skip_record_field : encoding, state -> Try(state, [InvalidJson(Str)]),
		]
	parser_for = |encoding| {
		Inner : inner
		parse_inner = Inner.parser_for(encoding)
		|state| {
			match parse_inner(state) {
				Ok(parsed) => Ok({ value: Fine(parsed.value), rest: parsed.rest })
				Err(InvalidJson(message)) => {
					Encoding : encoding
					Ok({
						value: Broken(message),
						rest: Encoding.skip_record_field(encoding, state)?,
					})
				}
			}
		}
	}

	## A field that's missing, and the one written in its place, if any.
	Gap : { place : Str, found_instead : Try(Str, [NothingElse]) }

	## Where a value is, and what it should be.
	Mismatch : { place : Str, should_be : Str }

	## Takes the value out, or says what's wrong with it. Places are worded the way they're written
	## in the file, such as "slots entry 2: needs_energy_shield".
	usable : Lenient(inner), Mismatch -> Try(inner, [Missing(Gap), WrongType(Mismatch)])
	usable = |value, { place, should_be }|
		match value {
			Fine(inside) => Ok(inside)
			Broken(message) =>
				match message.split_first("Missing field: ") {
					Ok({ after, .. }) => Err(
						Missing({ place: "${place}: ${after}", found_instead: Err(NothingElse) }),
					)
					Err(NotFound) => Err(WrongType({ place, should_be }))
				}
		}

	## Reads each entry of a list, or says which one is wrong.
	read_list :
		Lenient(List(Lenient(entry))),
		{
			list : Str,
			each_is : Str,
			read_entry : entry, Str -> Try(read, [Missing(Gap), WrongType(Mismatch), ..others]),
		} -> Try(
			List(read),
			[Missing(Gap), WrongType(Mismatch), ..others],
		)
	read_list = |raw, { list, each_is, read_entry }| {
		entries = usable(raw, { place: list, should_be: "a list" })?
		var $read = []
		var $number = 1.U64
		for entry in entries {
			place = "${list} entry ${$number.to_str()}"
			$read = $read.append(read_entry(usable(entry, { place, should_be: each_is })?, place)?)
			$number = $number + 1
		}
		Ok($read)
	}

	## Finds a field that was left out or misspelled, which the parser wouldn't name.
	check_field_names :
		List(Str),
		{
			needed : List(Str),
			optional : List(Str),
		} -> Try({}, [Missing(Gap), UnknownField(Str)])
	check_field_names = |names, { needed, optional }| {
		missing = needed.drop_if(|field| names.contains(field))
		extra = names.drop_if(|name| needed.contains(name) or optional.contains(name))
		match (missing, extra) {
			([field, ..], _) => Err(
				Missing({ place: field, found_instead: extra.first().map_err(|_| NothingElse) }),
			)
			([], [name, ..]) => Err(UnknownField(name))
			([], []) => Ok({})
		}
	}
}

## Reads a value from where JSON is, and gives it with what's left.
Parse(value, state) : state -> Try({ value : value, rest : state }, [InvalidJson(Str)])
