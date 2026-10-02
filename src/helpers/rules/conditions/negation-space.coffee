import register from "./registry"

condition = ( context, params ) ->
  { input, tokens } = context
  return [] if !tokens? && tokens.length > 0

  matches = []
  rawInput = input ? ""

  for token, index in tokens
    loc = token[ 2 ]
    continue if !loc?

    isUnaryNot = ( token[ 0 ] in [ "UNARY", "UNARY_MATH" ] ) && ( token[ 1 ] == "!" )
    if isUnaryNot && token.spaced
      nextTok = tokens[ index + 1 ]
      if nextTok? && nextTok[ 0 ] != "TERMINATOR" && nextTok[ 0 ] != "CALL_START"
        spaceRange = [ loc.range[ 1 ], nextTok[ 2 ].range[ 0 ] ]
        matches.push
          line: loc.first_line + 1
          column: loc.first_column + 1
          range: spaceRange
          value: rawInput.slice spaceRange[ 0 ], spaceRange[ 1 ]
          token: token
          nextToken: nextTok

  matches

register "negation-space", condition
