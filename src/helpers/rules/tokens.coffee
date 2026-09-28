getRaw = ( input, token ) ->
  range = token?[ 2 ]?.range
  return "" unless range?
  input.slice range[ 0 ], range[ 1 ]

consumeTrailingWhitespace = ( tokens, index, loc ) ->
  nextTok = tokens[ index + 1 ]
  if nextTok? and nextTok[ 2 ]?.first_line == loc.first_line
    [ loc.range[ 0 ], nextTok[ 2 ].range[ 0 ] ]
  else
    loc.range

export { getRaw, consumeTrailingWhitespace }
export default { getRaw, consumeTrailingWhitespace }
