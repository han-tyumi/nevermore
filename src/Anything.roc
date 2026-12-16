## Whatever a JSON value is, which leaves only the names of an object's fields to read.
Anything := {}.{

	parser_for : encoding -> (state -> Try({ value : Anything, rest : state }, [InvalidJson(Str)]))
		where [encoding.skip_record_field : encoding, state -> Try(state, [InvalidJson(Str)])]
	parser_for = |encoding| {
		|state| {
			Encoding : encoding
			Ok({ value: Anything.{}, rest: Encoding.skip_record_field(encoding, state)? })
		}
	}
}
