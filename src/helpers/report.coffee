import chalk from "chalk"

isPretty = ->
  not Boolean(
    process.env.CI or
    process.env.NO_COLOR or
    process.env.TERM == "dumb"
  )

escapeXml = ( str ) ->
  str
    .replace /&/g, "&amp;"
    .replace /</g, "&lt;"
    .replace />/g, "&gt;"

formatXml = ( issue ) ->
  severityName = if issue.severity == 2 or issue.isError then "error" else "warn"
  codeTag = if issue.excerpt? and issue.excerpt.length > 0
    "\n  <code>#{ escapeXml issue.excerpt }</code>"
  else
    ""
  codeAttr = if issue.code then " code=\"#{ escapeXml issue.code }\"" else ""
  columnAttr = if issue.column? then " column=\"#{ issue.column }\"" else ""
  task = issue.task ? "lint"
  file = issue.file ? ""
  """<issue task="#{ task }" file="#{ file }" line="#{ issue.line }"#{ columnAttr }#{ codeAttr } severity="#{ severityName }">#{ codeTag }
  <message>#{ escapeXml issue.message }</message>
</issue>"""

formatPretty = ( issue ) ->
  pipe = chalk.dim "│"
  isErr = issue.severity == 2 or issue.isError
  icon = if isErr then "✖" else "⚠"
  color = if isErr then chalk.red else chalk.yellow
  colStr = if issue.column? then ", column #{ issue.column }" else ""
  loc = chalk.dim "    ↳ line #{ issue.line }#{ colStr }"
  msg = "      #{ pipe } " + color "#{ icon } #{ issue.message }"
  if issue.excerpt? and issue.excerpt.length > 0
    codeBlock = "      #{ pipe } #{ issue.excerpt }"
    "#{ loc }\n#{ codeBlock }\n#{ msg }"
  else
    "#{ loc }\n#{ msg }"

report = ( context ) ->
  if context.issues? and context.issues.length > 0
    # Validate contract: every issue must possess a message
    for issue in context.issues
      unless issue.message?
        filePath = context.source?.path ? issue.file ? "unknown file"
        throw new Error "Invalid issue on #{ filePath }: missing 'message'. Run clean task to refresh cache."

    if isPretty()
      filePath = context.source?.path ? context.issues[ 0 ]?.file ? ""
      isAudit = context.issues.some ( i ) -> i.task == "audit"
      headerSuffix = if isAudit then " (Audit)" else ""
      if filePath.length > 0
        console.warn "\n" + chalk.cyan.bold "  ◆ #{ filePath }#{ headerSuffix }"

    for issue in context.issues
      isErr = issue.severity == 2 or issue.isError
      formatted = if isPretty() then formatPretty issue else formatXml issue
      if isErr
        console.error formatted
      else
        console.warn formatted

  context

export default report
export { report, formatPretty, formatXml, isPretty, escapeXml }
