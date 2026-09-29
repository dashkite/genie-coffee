import register from "./registry"

convertSingleToDouble = ( raw ) ->
  return raw unless raw?

  if ( raw.startsWith "'''" ) && ( raw.endsWith "'''" )
    inner = raw.slice 3, -3
    inner = inner.replace /(^|[^\\])#\{/g, ( match, prefix ) ->
      prefix + "\\\#{"
    inner = inner.replace /"""/g, '\\"\\"\\"'
    return "\"\"\"#{ inner }\"\"\""

  if ( raw.startsWith "'" ) && ( raw.endsWith "'" )
    inner = raw.slice 1, -1
    result = ""
    i = 0
    while i < inner.length
      ch = inner[ i ]
      if ch == "\\"
        if i + 1 < inner.length
          nextCh = inner[ i + 1 ]
          if nextCh == "'"
            result += "'"
            i += 2
            continue
          else
            result += ch + nextCh
            i += 2
            continue
      if ch == '"'
        result += '\\"'
      else if ( ch == "#" ) && ( inner[ i + 1 ] == "{" )
        result += "\\\#{"
        i += 2
        continue
      else
        result += ch
      i++

    return "\"#{ result }\""

  raw

action = ( match, params, context ) ->
  return null unless match?.range? and match?.value?

  replacement = convertSingleToDouble match.value

  {
    range: match.range
    text: replacement
    ruleId: match.ruleId
    line: match.line
  }

register "double-quotes", action

export default action
export { convertSingleToDouble }
