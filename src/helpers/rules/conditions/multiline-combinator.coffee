import registry from "./registry"
import { walkAST } from "../ast"

defaultCombinators = new Set [ "map", "filter", "reduce", "forEach", "find" ]

multilineCombinator = ( context, params ) ->
  { ast } = context
  return [] unless ast?

  matches = []
  targetCombinators = if params?.combinators? then new Set( params.combinators ) else defaultCombinators

  walkAST ast, ( node ) ->
    loc = node.locationData
    return unless loc?

    if node.constructor?.name == "Call"
      propName = node.variable?.properties?[ 0 ]?.name?.value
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

  matches

registry.add "multiline-combinator", multilineCombinator

export default multilineCombinator
export { multilineCombinator }
