trimWhitespace = ( match, params, context ) ->
  return null unless match?.range?

  {
    range: match.range
    text: ""
    ruleId: match.ruleId
    line: match.line
  }

export default trimWhitespace
export { trimWhitespace }
