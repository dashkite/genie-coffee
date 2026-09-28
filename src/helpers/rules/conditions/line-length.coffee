import registry from "./registry"

lineLength = ( context, params ) ->
  { input, lines } = context
  sourceLines = lines ? input?.split( "\n" ) ? []
  matches = []

  maxLength = if typeof params == "number" then params else ( params?[ "max-length" ] ? 100 )

  for line, index in sourceLines
    if line.length > maxLength
      matches.push
        line: index + 1
        column: 1
        range: [ 0, 0 ]
        value: line

  matches

registry.add "line-length", lineLength

export default lineLength
export { lineLength }
