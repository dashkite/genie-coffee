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

export { walkAST }
export default { walkAST }
