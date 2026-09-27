import execa from "execa"
import yaml from "js-yaml"
import fs from "node:fs"
import path from "node:path"
import chalk from "chalk"

rulesFile = path.join __dirname, "audit-rules.yaml"
rulesConfig = yaml.load fs.readFileSync rulesFile, "utf8"

isPretty = ->
  not Boolean(
    process.env.CI or
    process.env.NO_COLOR or
    process.env.TERM == "dumb"
  )

checkSemanticRules = ( input, filePath = "source.coffee" ) ->
  return [] unless input?

  lines = input.split "\n"
  numberedLines = lines.map (line, i) -> "#{i + 1}: #{line}"
  numberedCode = numberedLines.join "\n"

  rulesText = rulesConfig.map((r) -> "- #{r.title}: #{r.description}").join "\n"

  prompt = """
    You are an expert CoffeeScript code auditor reviewing semantic rules.
    Review the following code:
    #{numberedCode}

    Check the code for violations of the following semantic rules:
    #{rulesText}

    Do NOT use any tools. Perform only static analysis of the code provided above.

    If you find any violations, you MUST output them strictly in the following XML format:
    <issue task="audit" file="#{filePath}" line="[LINE_NUMBER]" severity="warn">
      <message>[DESCRIPTION OF ISSUE]</message>
    </issue>

    Only output the raw XML nodes. Do NOT include markdown code blocks, explanations, or conversational text.
    If there are no violations, output exactly: <!-- OK -->
  """

  { stdout } = await execa "agy",
    [ "--dangerously-skip-permissions", "--print", prompt ],
    env:
      "GENIE_COFFEE_AUDIT": "true"

  output = stdout?.trim() ? ""
  return [] if output == "<!-- OK -->"

  issues = []
  regex = /<issue[^>]*line="([^"]+)"[^>]*>[\s\S]*?<message>([\s\S]*?)<\/message>/g
  while (match = regex.exec output) != null
    issues.push
      line: parseInt match[ 1 ]
      message: match[ 2 ].trim()

  issues

formatIssue = ({ line, message }, excerpt, file) ->
  if isPretty()
    pipe = chalk.dim "│"
    loc = chalk.dim "    ↳ line #{ line }"
    msg = "      #{ pipe } " + chalk.yellow "⚠ #{ message }"
    if excerpt? and excerpt.length > 0
      codeBlock = "      #{ pipe } #{ excerpt }"
      "#{ loc }\n#{ codeBlock }\n#{ msg }"
    else
      "#{ loc }\n#{ msg }"
  else
    """<issue task="audit" file="#{ file }" line="#{ line }" severity="warn">
  <message>#{ message }</message>
</issue>"""

audit = ( context ) ->
  if process.env.GENIE_COFFEE_AUDIT?
    console.warn "Genie Coffee: Audit invoked recursively"
    return context
  { source, input } = context
  return context unless input?

  context.issues ?= []
  context.cacheable ?= []
  context.cacheable.push "issues"

  try
    issues = await checkSemanticRules input, source.path
    lines = input.split "\n"

    hasPrintedHeader = false
    getHeader = ->
      if ! hasPrintedHeader
        hasPrintedHeader = true
        if isPretty() then "\n" + chalk.cyan.bold("  ◆ #{ source.path } (Audit)") else ""
      else ""

    for issue in issues
      header = getHeader()
      excerpt = lines[ issue.line - 1 ]?.trim()
      formatted = formatIssue issue, excerpt, source.path
      text = if header then "#{ header }\n#{ formatted }" else formatted

      context.issues.push {
        line: issue.line
        message: issue.message
        text
        isError: false
      }
  catch error
    console.error chalk.red "Audit failed for #{ source.path }: #{ error.message }"

  context

export default audit
export { audit, checkSemanticRules, formatIssue }

