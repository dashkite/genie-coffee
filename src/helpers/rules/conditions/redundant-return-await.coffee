import registry from "./registry"
import { walkAST } from "../ast"

redundantReturnAwait = ( context, params ) ->
  { ast } = context
  return [] unless ast?

  matches = []

  walkAST ast, ( node ) ->
    loc = node.locationData
    return unless loc?

    # 1. Explicit return await
    if node.constructor?.name == "Return"
      expr = node.expression
      if ( expr?.constructor?.name == "Await" ) or ( expr?.constructor?.name == "Op" and expr.operator == "await" )
        matches.push
          line: loc.first_line + 1
          column: ( loc.first_column ? 0 ) + 1
          range: loc.range ? [ 0, 0 ]
          value: "return await"
          node: node

    # 2. Terminal implicit await in function body
    if node.constructor?.name == "Code"
      exprs = node.body?.expressions ? []
      lastExpr = exprs[ exprs.length - 1 ]
      if ( lastExpr?.constructor?.name == "Await" ) or ( lastExpr?.constructor?.name == "Op" and lastExpr.operator == "await" )
        lastLoc = lastExpr.locationData
        matches.push
          line: ( lastLoc?.first_line ? loc.first_line ) + 1
          column: ( lastLoc?.first_column ? 0 ) + 1
          range: lastLoc?.range ? loc.range ? [ 0, 0 ]
          value: "await"
          node: lastExpr

  matches

registry.add "redundant-return-await", redundantReturnAwait

export default redundantReturnAwait
export { redundantReturnAwait }
