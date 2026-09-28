import registry from "./registry"
import { getRaw, consumeTrailingWhitespace } from "../tokens"

forbiddenOperators = new Set [ "and", "or", "not", "is", "isnt" ]
operatorTypes = new Set [ "LOGIC", "COMPARE", "UNARY", "UNARY_MATH", "&&", "||" ]

englishOperators = ( context, params ) ->
  { input, tokens } = context
  return [] unless tokens? and tokens.length > 0

  matches = []
  rawInput = input ? ""

  for token, index in tokens
    loc = token[ 2 ]
    continue unless loc?

    if operatorTypes.has token[ 0 ]
      raw = getRaw rawInput, token
      if forbiddenOperators.has raw
        targetRange = if raw == "not"
          consumeTrailingWhitespace tokens, index, loc
        else
          loc.range

        matches.push
          line: loc.first_line + 1
          column: loc.first_column + 1
          range: targetRange
          value: raw
          token: token

  matches

registry.add "english-operators", englishOperators

export default englishOperators
export { englishOperators }
