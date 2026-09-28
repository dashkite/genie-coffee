import matchTokens from "./match-tokens"
import matchAST from "./match-ast"
import matchLines from "./match-lines"

Conditions =
  "match-tokens": matchTokens
  "match-ast": matchAST
  "match-lines": matchLines

export default Conditions
export { Conditions, matchTokens, matchAST, matchLines }
