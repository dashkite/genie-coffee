import register from "./registry"
import { walkAST } from "../ast"

getTailExpressions = ( node ) ->
  return [] if !node?
  name = node.constructor?.name
  if name == "Block"
    exprs = node.expressions ? []
    return [] if exprs.length == 0
    return getTailExpressions exprs[ exprs.length - 1 ]
  if name == "If"
    tails = []
    if node.body?
      tails = tails.concat getTailExpressions node.body
    if node.elseBody?
      tails = tails.concat getTailExpressions node.elseBody
    return tails
  if name == "Switch"
    tails = []
    for whenCase in node.cases ? []
      if whenCase.block?
        tails = tails.concat getTailExpressions whenCase.block
    if node.otherwise?
      tails = tails.concat getTailExpressions node.otherwise
    return tails
  if name == "Try"
    tails = []
    if node.attempt?
      tails = tails.concat getTailExpressions node.attempt
    catchPart = node[ "catch" ]
    if catchPart?.recovery?
      tails = tails.concat getTailExpressions catchPart.recovery
    return tails
  [ node ]

condition = ( context, params ) ->
  { ast, input } = context
  return [] if !ast?

  rawInput = input ? ""
  matches = []
  seenNodes = new Set()

  extractAwaitMatch = ( awaitNode ) ->
    return if seenNodes.has awaitNode
    seenNodes.add awaitNode

    loc = awaitNode.locationData
    return if !loc?

    operandLoc = awaitNode.first?.locationData
    start = loc.range?[ 0 ] ? 0
    end =
      if operandLoc?.range?[ 0 ]?
        operandLoc.range[ 0 ]
      else
        slice = rawInput.slice start
        m = slice.match /^await\s+/
        if m? then start + m[ 0 ].length else start + 6

    matches.push
      line: loc.first_line + 1
      column: ( loc.first_column ? 0 ) + 1
      range: [ start, end ]
      value: rawInput.slice start, end
      node: awaitNode

  walkAST ast, ( node ) ->
    # 1. Explicit return await anywhere (including inside conditionals / blocks)
    if node.constructor?.name == "Return"
      expr = node.expression
      if ( expr?.constructor?.name == "Await" ) || ( expr?.constructor?.name == "Op" && expr.operator == "await" )
        extractAwaitMatch expr

    # 2. Terminal implicit await in function body (including branches of trailing conditionals)
    if node.constructor?.name == "Code"
      exprs = node.body?.expressions ? []
      if exprs.length > 0
        tails = getTailExpressions exprs[ exprs.length - 1 ]
        for tail in tails
          if ( tail?.constructor?.name == "Await" ) || ( tail?.constructor?.name == "Op" && tail.operator == "await" )
            extractAwaitMatch tail

  matches

register "redundant-return-await", condition

export default condition
export { getTailExpressions }
