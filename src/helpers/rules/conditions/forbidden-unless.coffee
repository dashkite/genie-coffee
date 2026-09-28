import registry from "./registry"
import { getRaw, consumeTrailingWhitespace } from "../tokens"

forbiddenUnless = ( context, params ) ->
  { input, tokens } = context
  return [] unless tokens? and tokens.length > 0

  matches = []
  rawInput = input ? ""

  for token, index in tokens
    loc = token[ 2 ]
    continue unless loc?

    if token[ 0 ] in [ "IF", "POST_IF" ]
      raw = getRaw rawInput, token
      if raw == "unless"
        targetRange = consumeTrailingWhitespace tokens, index, loc
        matches.push
          line: loc.first_line + 1
          column: loc.first_column + 1
          range: targetRange
          value: raw
          token: token

  matches

registry.add "forbidden-unless", forbiddenUnless

export default forbiddenUnless
export { forbiddenUnless }
