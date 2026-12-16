## A value read from JSON that can turn out unusable without spoiling what's around it, so a mistake
## can be traced to the one value it's in. Broken has the parser's own words for what's wrong.
Lenient(a) := [Fine(a), Broken(Str)].{

	parser_for : encoding -> (state -> Try({ value : Lenient(a), rest : state }, [InvalidJson(Str)]))
		where [
			a.parser_for : encoding -> (state -> Try({ value : a, rest : state }, [InvalidJson(Str)])),
			encoding.skip_record_field : encoding, state -> Try(state, [InvalidJson(Str)]),
		]
	parser_for = |encoding| {
		Inner : a
		parse_inner = Inner.parser_for(encoding)
		|state| {
			match parse_inner(state) {
				Ok(parsed) => Ok({ value: Fine(parsed.value), rest: parsed.rest })
				Err(InvalidJson(message)) => {
					Encoding : encoding
					Ok({ value: Broken(message), rest: Encoding.skip_record_field(encoding, state)? })
				}
			}
		}
	}
}
