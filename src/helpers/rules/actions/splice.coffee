import registry from "./registry"

splice = ( match, params, context ) ->
  return null unless match?.range?

  replacement = null
  if typeof params == "string"
    replacement = params
  else if typeof params == "object" and params?
    if params.text?
      replacement = params.text
    else if match.value? and params[ match.value ]?
      replacement = params[ match.value ]

  return null unless replacement?

  {
    range: match.range
    text: replacement
    ruleId: match.ruleId
    line: match.line
  }

registry.add "splice", splice

export default splice
export { splice }
