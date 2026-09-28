import registry from "./registry"
import { walkAST } from "../ast"

incidentalComprehensionReturn = ( context, params ) ->
  { ast } = context
  return [] unless ast?

  matches = []

  walkAST ast, ( node ) ->
    loc = node.locationData
    return unless loc?

    if node.constructor?.name == "Code"
      exprs = node.body?.expressions ? []
      lastExpr = exprs[ exprs.length - 1 ]
      if lastExpr?.constructor?.name == "For"
        lastLoc = lastExpr.locationData
        matches.push
          line: ( lastLoc?.first_line ? loc.first_line ) + 1
          column: ( lastLoc?.first_column ? 0 ) + 1
          range: lastLoc?.range ? loc.range ? [ 0, 0 ]
          value: "for"
          node: lastExpr

  matches

registry.add "incidental-comprehension-return", incidentalComprehensionReturn

export default incidentalComprehensionReturn
export { incidentalComprehensionReturn }
