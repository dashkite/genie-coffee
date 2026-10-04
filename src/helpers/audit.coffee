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
  guidanceBlock = if rule.fix?.prompt?
    "\n    Remediation Criteria & Guidance:\n    #{ rule.fix.prompt.trim() }\n"
  else
    ""
  """
    You are an expert CoffeeScript code auditor reviewing semantic rules.
    Review the following code:
    #{ numberedCode }

    Check the code strictly for violations of the following semantic rule:
    - #{ rule.title }: #{ rule.description?.trim() }#{ guidanceBlock }
    Do NOT use any tools. Perform only static analysis of the code provided
    above.

    If you find any violations, you MUST output a JSON array of issue objects:
    [
      {
        "line": 42,
        "message": "Description of issue",
        "severity": "warn"
      }
    ]

    If resolving the issue requires altering external interface contracts,
    redesigning architectural boundaries, or resolving ambiguous domain state,
    emit:
    [
      {
        "line": 42,
        "message":
          "<Describe specific contract ambiguity or architectural question>",
        "severity": "needs-review"
      }
    ]

    CRITICAL: DO NOT copy literal placeholder text such as
    "<Describe specific contract ambiguity...>". State your actual technical
    findings.
    Only output the raw JSON array. Do NOT include markdown code blocks,
    explanations, or conversational text.
    If there are no violations, output exactly: []
  """

parseAuditOutput = ( output, ruleCode ) ->
  trimmed = output?.trim() ? ""
  if ( !trimmed ) || ( trimmed == "[]" ) || ( trimmed == "<!-- OK -->" )
    return []

  cleanOutput = trimmed
  fenceMatch = trimmed.match /```(?:json)?\n?([\s\S]*?)```/
  if fenceMatch?
    cleanOutput = fenceMatch[ 1 ].trim()

  parseItems = ( items ) ->
    if !Array.isArray items
      return []
    for item in items
      line = if typeof item.line == "number"
        item.line
      else if item.line?
        parsedLine = parseInt item.line, 10
        if isNaN parsedLine then undefined else parsedLine
      else
        undefined
      line: line
      code: ruleCode
      message: item.message?.trim() ? ""
      severity: item.severity ? "warn"

  try
    parsedDirect = JSON.parse cleanOutput
    if Array.isArray parsedDirect
      return parseItems parsedDirect
    if Array.isArray parsedDirect?.issues
      return parseItems parsedDirect.issues
  catch

  start = cleanOutput.indexOf "["
  end = cleanOutput.lastIndexOf "]"
  if ( start == -1 ) || ( end == -1 ) || ( end < start )
    legacyIssues = []
    legacyRegex = /<issue[^>]*>[\s\S]*?<message>([\s\S]*?)<\/message>/g
    attrRegex = /line=["']?(\d+)["']?/
    severityRegex = /severity=["']?([^"'\s>]+)["']?/
    while ( match = legacyRegex.exec trimmed ) != null
      lineMatch = match[ 0 ].match attrRegex
      sevMatch = match[ 0 ].match severityRegex
      legacyIssues.push
        line: if lineMatch? then parseInt lineMatch[ 1 ], 10 else undefined
        code: ruleCode
        message: match[ 1 ].trim()
        severity: if sevMatch? then sevMatch[ 1 ] else "warn"
    return legacyIssues

  jsonStr = cleanOutput.slice start, end + 1
  try
    parsed = JSON.parse jsonStr
    parseItems parsed
  catch error
    []

checkSemanticRule = ( input, filePath, rule ) ->
  if !input?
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

ruleMatchesDescriptor = ( rule, descriptor ) ->
  ( rule.id == descriptor ) ||
  ( rule.title == descriptor ) ||
  ( rule.codes?.includes descriptor )

findRuleByDescriptor = ( selectedRule ) ->
  if typeof selectedRule == "string"
    rulesConfig.find ( rule ) -> ruleMatchesDescriptor rule, selectedRule
  else
    selectedRule

checkSemanticRules = ( input, filePath ) ->

  if !input?
    throw new Error "checkSemanticRules: no input provided"

  if !filePath?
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
  if !input?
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
        console.error chalk.red "Audit failed for #{ source.path }
          [#{ rule.title }]: #{ error.message }"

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
