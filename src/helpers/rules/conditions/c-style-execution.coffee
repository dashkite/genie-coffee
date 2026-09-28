import registry from "./registry"

cStyleExecution = ( context, params ) ->
  { input, tokens } = context
  return [] unless tokens? and tokens.length > 0

  matches = []
  rawInput = input ? ""

  for token, index in tokens
    loc = token[ 2 ]
    continue unless loc?

    if token[ 0 ] == "CALL_START"
      prev = tokens[ index - 1 ]
      next = tokens[ index + 1 ]
      if prev? and ( prev[ 0 ] == "IDENTIFIER" or prev[ 0 ] == "PROPERTY" )
        if !prev.spaced and next? and next[ 0 ] != "CALL_END"
          matches.push
            line: prev[ 2 ].first_line + 1
            column: prev[ 2 ].first_column + 1
            range: [ prev[ 2 ].range[ 0 ], loc.range[ 1 ] ]
            value: rawInput.slice prev[ 2 ].range[ 0 ], loc.range[ 1 ]
            token: token

  matches

registry.add "c-style-execution", cStyleExecution

export default cStyleExecution
export { cStyleExecution }
