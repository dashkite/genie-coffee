import register from "./registry"

action = ( match, params, context ) ->
  return null if !match?.range?

  replacement = null
  if typeof params == "string"
    replacement = params
  else if typeof params == "object" && params?
    if params.text?
      replacement = params.text
    else if match.value? && params[ match.value ]?
      replacement = params[ match.value ]

  return null if !replacement?

  {
    range: match.range
    text: replacement
    ruleId: match.ruleId
    line: match.line
  }

register "splice", action
