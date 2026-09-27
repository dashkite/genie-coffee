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

audit = ( context ) ->
  if process.env.GENIE_COFFEE_AUDIT?
    console.warn "Genie Coffee: Audit invoked recursively"
    return context
  { source, input } = context
  return context unless input?

  try
    issues = await checkSemanticRules input, source.path
    lines = input.split "\n"

    if issues.length > 0
      if isPretty()
        console.warn "\n", chalk.cyan.bold "  ◆ #{ source.path } (Audit)"

        for issue in issues
          pipe = chalk.dim "│"
          loc = chalk.dim "    ↳ line #{ issue.line }"
          msg = "      #{ pipe } " + chalk.yellow "⚠ #{ issue.message }"

          excerpt = lines[ issue.line - 1 ]?.trim()
          if excerpt? and excerpt.length > 0
            code = "      #{ pipe } #{ excerpt }"
            console.warn "#{ loc }\n#{ code }\n#{ msg }"
          else
            console.warn "#{ loc }\n#{ msg }"
      else
        for issue in issues
          console.log "<issue task=\"audit\" file=\"#{source.path}\" line=\"#{issue.line}\" severity=\"warn\"><message>#{issue.message}</message></issue>"
  catch err
    console.error chalk.red "Audit failed for #{source.path}: #{err.message}"

  context

export default audit
export { audit, checkSemanticRules }
