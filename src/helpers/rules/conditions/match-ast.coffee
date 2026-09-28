walkAST = ( node, visitor ) ->
  return unless node?
  visitor node
  if node.children?
    for childName in node.children
      child = node[ childName ]
      if Array.isArray child
        for c in child
          walkAST c, visitor
      else if child?
        walkAST child, visitor
  else if node.traverseChildren?
    node.traverseChildren false, ( c ) -> walkAST c, visitor

defaultCombinators = new Set [ "map", "filter", "reduce", "forEach", "find" ]

matchAST = ( context, params ) ->
  { ast, input } = context
  return [] unless ast?

  matches = []
  rawInput = input ? ""

  walkAST ast, ( node ) ->
    loc = node.locationData
    return unless loc?

    # 1. Multiline anonymous combinator callbacks
    if params[ "multiline-combinator" ]
      if node.constructor?.name == "Call"
        # Check callee member name (e.g. items.map, users.filter)
        propName = node.variable?.properties?[ 0 ]?.name?.value
        targetCombinators = if params.combinators? then new Set( params.combinators ) else defaultCombinators
        if targetCombinators.has propName
          for arg in node.args ? []
            if arg.constructor?.name == "Code"
              argLoc = arg.locationData
              if argLoc? and argLoc.first_line != argLoc.last_line
                matches.push
                  line: loc.first_line + 1
                  column: ( loc.first_column ? 0 ) + 1
                  range: loc.range ? [ 0, 0 ]
                  value: propName
                  node: node

    # 2. Redundant return await
    if params[ "redundant-return-await" ]
      if node.constructor?.name == "Return"
        expr = node.expression
        if ( expr?.constructor?.name == "Await" ) or ( expr?.constructor?.name == "Op" and expr.operator == "await" )
          matches.push
            line: loc.first_line + 1
            column: ( loc.first_column ? 0 ) + 1
            range: loc.range ? [ 0, 0 ]
            value: "return await"
            node: node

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

    # 3. Incidental comprehension return
    if params[ "terminal-comprehension-missing-return" ]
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

export default matchAST
export { matchAST }
