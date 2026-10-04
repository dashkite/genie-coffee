import register from "./registry"

condition = ( context, params ) ->
  { input, tokens } = context
  return [] if !tokens? && tokens.length > 0

  matches = []
  rawInput = input ? ""

  for token, index in tokens
    loc = token[ 2 ]
    continue if !loc?

    if token[ 0 ] == "CALL_START"
      prev = tokens[ index - 1 ]
      next = tokens[ index + 1 ]
      if prev? && ( prev[ 0 ] == "IDENTIFIER" || prev[ 0 ] == "PROPERTY" )
        hasImmediateParen = rawInput[ prev[ 2 ].range[ 1 ] ] == "("
        if hasImmediateParen && next? && next[ 0 ] != "CALL_END"
          matches.push
            line: prev[ 2 ].first_line + 1
            column: prev[ 2 ].first_column + 1
            range: [ prev[ 2 ].range[ 0 ], loc.range[ 1 ] ]
            value: rawInput.slice prev[ 2 ].range[ 0 ], loc.range[ 1 ]
            token: token

  matches

register "c-style-execution", condition
