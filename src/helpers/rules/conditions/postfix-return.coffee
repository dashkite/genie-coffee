import registry from "./registry"

postfixReturn = ( context, params ) ->
  { input, tokens } = context
  return [] unless tokens? and tokens.length > 0

  matches = []
  rawInput = input ? ""

  for token, index in tokens
    loc = token[ 2 ]
    continue unless loc?

    if token[ 0 ] == "RETURN"
      j = index + 1
      while j < tokens.length
        nextTok = tokens[ j ]
        break if nextTok[ 0 ] == "TERMINATOR"
        if nextTok[ 0 ] == "POST_IF"
          matches.push
            line: loc.first_line + 1
            column: loc.first_column + 1
            range: [ loc.range[ 0 ], nextTok[ 2 ].range[ 1 ] ]
            value: rawInput.slice loc.range[ 0 ], nextTok[ 2 ].range[ 1 ]
            token: token
          break
        j++

  matches

registry.add "postfix-return", postfixReturn

export default postfixReturn
export { postfixReturn }
