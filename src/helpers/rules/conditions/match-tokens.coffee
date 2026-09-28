getRaw = ( input, token ) ->
  range = token?[ 2 ]?.range
  return "" unless range?
  input.slice range[ 0 ], range[ 1 ]

matchTokens = ( context, params ) ->
  { input, tokens } = context
  return [] unless tokens? and tokens.length > 0

  matches = []
  rawInput = input ? ""

  for token, index in tokens
    loc = token[ 2 ]
    continue unless loc?

    # 1. Quote check: string literal delimited by specific quote (e.g. single quote)
    if params.quote?
      if token[ 0 ] == "STRING"
        if rawInput[ loc.range[ 0 ] ] == params.quote
          matches.push
            line: loc.first_line + 1
            column: loc.first_column + 1
            range: loc.range
            value: getRaw rawInput, token
            token: token
      continue

    # 2. C-style call check: fn( arg ) vs fn arg or fn()
    if params[ "c-style" ]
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
      continue

    # 3. Sequence check (e.g. [ RETURN, POST_IF ] on the same line)
    if params.sequence?
      [ firstType, secondType ] = params.sequence
      if token[ 0 ] == firstType
        # look ahead for secondType on same line before TERMINATOR
        j = index + 1
        while j < tokens.length
          nextTok = tokens[ j ]
          break if nextTok[ 0 ] == "TERMINATOR"
          if nextTok[ 0 ] == secondType
            matches.push
              line: loc.first_line + 1
              column: loc.first_column + 1
              range: [ loc.range[ 0 ], nextTok[ 2 ].range[ 1 ] ]
              value: rawInput.slice loc.range[ 0 ], nextTok[ 2 ].range[ 1 ]
              token: token
            break
          j++
      continue

    # 4. Spacing check (e.g. UNARY ! with spaced: true before identifier/member)
    if params.spaced?
      targetTypes = if params.types? then params.types else ( if params.type? then [ params.type ] else null )
      typeMatch = !targetTypes? or ( token[ 0 ] in targetTypes )
      val = token[ 1 ]
      valMatch = !params.value? or ( val == params.value )
      if typeMatch and valMatch and token.spaced
        nextTok = tokens[ index + 1 ]
        if nextTok? and nextTok[ 0 ] != "TERMINATOR" and nextTok[ 0 ] != "CALL_START"
          spaceRange = [ loc.range[ 1 ], nextTok[ 2 ].range[ 0 ] ]
          matches.push
            line: loc.first_line + 1
            column: loc.first_column + 1
            range: spaceRange
            value: rawInput.slice spaceRange[ 0 ], spaceRange[ 1 ]
            token: token
            nextToken: nextTok
      continue

    # 5. Type and Value check (e.g. english operators, unless)
    targetTypes = if params.types? then params.types else ( if params.type? then [ params.type ] else null )
    typeMatch = !targetTypes? or ( token[ 0 ] in targetTypes )
    continue unless typeMatch

    targetValues = if params.values? then params.values else ( if params.value? then [ params.value ] else null )
    raw = getRaw rawInput, token
    
    valMatch = !targetValues? or ( raw in targetValues )
    if valMatch
      targetRange = loc.range
      shouldConsume = params[ "consume-trailing-whitespace" ] or ( params[ "consume-trailing-whitespace-for" ] and ( raw in params[ "consume-trailing-whitespace-for" ] ) )
      if shouldConsume
        nextTok = tokens[ index + 1 ]
        if nextTok? and nextTok[ 2 ]?.first_line == loc.first_line
          targetRange = [ loc.range[ 0 ], nextTok[ 2 ].range[ 0 ] ]

      matches.push
        line: loc.first_line + 1
        column: loc.first_column + 1
        range: targetRange
        value: raw
        token: token

  matches

export default matchTokens
export { matchTokens }
