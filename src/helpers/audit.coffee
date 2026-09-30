import execa from "execa"
import yaml from "js-yaml"
import fs from "node:fs"
import path from "node:path"
import chalk from "chalk"
import { formatPretty as formatIssue } from "./report"
import * as Benchmark from "@dashkite/joy/time"

rulesFile = path.join __dirname, "audit-rules.yaml"
rulesConfig = yaml.load fs.readFileSync rulesFile, "utf8"

buildAuditPrompt = ( numberedCode, filePath, rule ) ->
  ruleCode = rule.codes?[ 0 ] ? rule.id ? rule.title
  """
    You are an expert CoffeeScript code auditor reviewing semantic rules.
    Review the following code:
    #{ numberedCode }

    Check the code strictly for violations of the following semantic rule:
    - #{ rule.title }: #{ rule.description?.trim() }

    Do NOT use any tools. Perform only static analysis of the code provided above.

    If you find any violations, you MUST output them strictly in the following XML format:
    <issue task="audit" file="#{ filePath }" line="[LINE_NUMBER]" code="#{ ruleCode }" severity="warn">
      <message>[DESCRIPTION OF ISSUE]</message>
    </issue>

    Only output the raw XML nodes. Do NOT include markdown code blocks, explanations, or conversational text.
    If there are no violations, output exactly: <!-- OK -->
  """

parseAuditOutput = ( output, ruleCode ) ->
  if ( ! output ) || ( output == "<!-- OK -->" )
    return []

  issues = []
  regex = /<issue[^>]*line="([^"]+)"[^>]*>[\s\S]*?<message>([\s\S]*?)<\/message>/g
  while ( match = regex.exec output ) != null
    issues.push
      line: parseInt match[ 1 ]
      code: ruleCode
      message: match[ 2 ].trim()
  issues

checkSemanticRule = ( input, filePath, rule ) ->
  if ! input?
    throw new Error "checkSemanticRule: no input provided"

  lines = input.split "\n"
  numberedLines = lines.map ( line, i ) -> "#{ i + 1 }: #{ line }"
  numberedCode = numberedLines.join "\n"
  ruleCode = rule.codes?[ 0 ] ? rule.id ? rule.title
  prompt = buildAuditPrompt numberedCode, filePath, rule

  { stdout } = await execa "agy",
    [
      "--print", prompt
      # "--output-format", "json"
    ],
    env:
      Object.assign {}, process.env,
        "GENIE_COFFEE_AUDIT": "true"

  parseAuditOutput ( stdout?.trim() ? "" ), ruleCode

findRuleByDescriptor = ( selectedRule ) ->
  if typeof selectedRule == "string"
    rulesConfig.find ( r ) ->
      ( r.id == selectedRule ) || ( r.title == selectedRule ) || ( r.codes?.includes selectedRule )
  else
    selectedRule

checkSemanticRules = ( input, filePath ) ->

  if ! input?
    throw new Error "checkSemanticRules: no input provided"

  if ! filePath?
    throw new Error "checkSemanticRules: no filePath provided"

  Promise.all do ->
    for rule in rulesConfig
      checkSemanticRule input, filePath, rule

recordAuditIssue = ( context, issue, lines, sourcePath ) ->
  excerpt = lines[ issue.line - 1 ]?.trim()
  context.issues.push
    task: "audit"
    file: sourcePath
    line: issue.line
    column: 1
    code: issue.code
    message: issue.message
    severity: 1
    isError: false
    excerpt: excerpt

audit = ( context ) ->
  if process.env.GENIE_COFFEE_AUDIT?
    console.warn "Genie Coffee: Audit invoked recursively"
    return context
  { source, input } = context
  if ! input?
    return context

  context.issues ?= []
  context.cacheable ?= []
  context.cacheable.push "issues"
  lines = input.split "\n"

  console.log "for file: #{ source.path }"

  _checkRule = ( rule, count = 0 ) ->
    try
      console.log "checking rule: #{ rule.title }"
      if count > 0
        console.log "(try ##{ count })"
      issues = await checkSemanticRule input, source.path, rule
      for issue in issues
        recordAuditIssue context, issue, lines, source.path
    catch error
      if ( /503|429/.test error.message ) && ( count < 5 )
        _checkRule rule, ++count
      else
        console.error chalk.red "Audit failed for #{ source.path } [#{ rule.title }]: #{ error.message }"

  { duration } = await Benchmark.measure "audit", ->
    # Promise.all ( _checkRule rule for rule in rulesConfig )
    for rule in rulesConfig
      await _checkRule rule

  console.log "#{ source.path } audited in #{ duration }ms"
  context

export default audit
export {
  audit
  buildAuditPrompt
  parseAuditOutput
  checkSemanticRule
  checkSemanticRules
  formatIssue
  rulesConfig
}
