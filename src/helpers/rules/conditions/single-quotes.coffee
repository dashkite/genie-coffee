import registry from "./registry"
import { getRaw } from "../tokens"

singleQuotes = ( context, params ) ->
  { input, tokens } = context
  return [] unless tokens? and tokens.length > 0

  matches = []
  rawInput = input ? ""
  quoteChar = params?.quote ? "'"

  for token in tokens
    loc = token[ 2 ]
    continue unless loc?.range?

    if token[ 0 ] == "STRING"
      if rawInput[ loc.range[ 0 ] ] == quoteChar
        matches.push
          line: loc.first_line + 1
          column: loc.first_column + 1
          range: loc.range
          value: getRaw rawInput, token
          token: token

  matches

registry.add "single-quotes", singleQuotes

export default singleQuotes
export { singleQuotes }
