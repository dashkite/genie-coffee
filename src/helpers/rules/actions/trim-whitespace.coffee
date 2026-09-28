import registry from "./registry"

trimWhitespace = ( match, params, context ) ->
  return null unless match?.range?

  {
    range: match.range
    text: ""
    ruleId: match.ruleId
    line: match.line
  }

registry.add "trim-whitespace", trimWhitespace

export default trimWhitespace
export { trimWhitespace }
