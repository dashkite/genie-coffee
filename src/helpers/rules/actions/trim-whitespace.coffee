import register from "./registry"

action = ( match, params, context ) ->
  return null unless match?.range?

  {
    range: match.range
    text: ""
    ruleId: match.ruleId
    line: match.line
  }

register "trim-whitespace", action
