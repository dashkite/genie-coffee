import execa from "execa"
import fs from "node:fs"
import path from "node:path"
import chalk from "chalk"
import yaml from "js-yaml"
import { checkSemanticRules } from "./audit"

isPretty = ->
  not Boolean(
    process.env.CI or
    process.env.NO_COLOR or
    process.env.TERM == "dumb"
  )

lintRulesFile = path.join __dirname, "lint-rules.yaml"
lintRulesConfig = yaml.load fs.readFileSync lintRulesFile, "utf8"
fixableLintCodes = new Set(
  lintRulesConfig
    .filter ( rule ) -> ( rule.action? or rule.fix? )
    .map ( rule ) -> rule.id
)

auditRulesFile = path.join __dirname, "audit-rules.yaml"
auditRulesConfig = yaml.load fs.readFileSync auditRulesFile, "utf8"

auditGuidelineByCode = new Map()
for rule in auditRulesConfig ? []
  guideline = if rule.title? then "#{ rule.title }: #{ rule.description?.trim() }" else rule.description?.trim()
  if rule.id?
    auditGuidelineByCode.set rule.id, guideline
  for code in rule.codes ? []
    auditGuidelineByCode.set code, guideline

formatIssueNode = ( issue, filePath ) ->
  task = issue.task ? (if issue.code? then "lint" else "audit")
  codeAttr = if issue.code? then " code=\"#{ issue.code }\"" else ""
  msg = issue.message ? issue.text
  guideline = if issue.code? then auditGuidelineByCode.get issue.code else null
  guidelineNode = if guideline? then "\n  <guideline>#{ guideline }</guideline>" else ""
  """<issue task="#{ task }" file="#{ filePath }" line="#{ issue.line }"#{ codeAttr } severity="warn">
  <message>#{ msg }</message>#{ guidelineNode }
</issue>"""

buildIssuesXml = ( issues, filePath = "source.coffee" ) ->
  nodes =
    for issue in issues
      formatIssueNode issue, filePath
  nodes.join "\n"

findRuleForIssue = ( issue ) ->
  if issue.code?
    matched = auditRulesConfig.find ( r ) ->
      ( r.id == issue.code ) || ( r.codes?.includes issue.code )
    if matched?
      return matched
  for rule in auditRulesConfig
    if ( issue.message?.includes rule.title ) || ( issue.text?.includes rule.title )
      return rule
  null

groupIssuesByRule = ( issues ) ->
  groupsMap = new Map()
  for issue in issues
    rule = findRuleForIssue issue
    key = rule?.id ? issue.code ? "generic"
    if ! groupsMap.has key
      groupsMap.set key,
        rule: rule
        ruleKey: key
        issues: []
    groupsMap.get( key ).issues.push issue
  Array.from groupsMap.values()

buildAuditFixPrompt = ( filePath, input, rule, issuesXml ) ->
  ruleTitle = rule?.title ? "Code Quality Guidelines"
  ruleDesc = rule?.description?.trim() ? "Adhere to Dashkite coding standards."

  """
    [SYSTEM BACKGROUND ALIGNMENT]
    The continuous alignment loop detected the following issues on #{ filePath }
    for rule: "#{ ruleTitle }":

    #{ issuesXml }

    Guideline:
    #{ ruleDesc }

    Original CoffeeScript source:

    #{ input }

    Refactor #{ filePath } to resolve all identified issues for this rule while
    strictly preserving required functionality and adhering to Dashkite coding guidelines.

    Instructions:
    1. You have full access to internal tools to read, write, and search files.
    2. If decomposing code into multiple files, use `npx rm-repo-file <path>` to remove
       any superseded files within the repository. Do NOT use `rm` or `rm -rf`.
    3. After each file update, run tests via `pnpm test` to verify that your changes
       did not introduce any regressions.
    4. If tests fail, inspect the errors and adjust your changes until `pnpm test` passes.
    5. Output ONLY the complete updated CoffeeScript source code enclosed in
       <fixed_code> and </fixed_code> tags.
    6. Do NOT include conversational preamble or markdown backticks outside the tags.
  """

extractFixedCode = ( stdout, fallbackInput ) ->
  match = stdout?.match /<fixed_code>([\s\S]*?)<\/fixed_code>/
  fixedCode = match?[ 1 ]?.trim()
  if ! fixedCode?
    fenceMatch = stdout?.match /```(?:coffeescript|coffee)?\n([\s\S]*?)```/
    fixedCode = fenceMatch?[ 1 ]?.trim()
  fixedCode ? fallbackInput

auditFixSource = ( input, filePath = "source.coffee", issues = null, rule = null ) ->
  if ! issues?
    issues = await checkSemanticRules input, filePath

  if ( ! issues? ) || ( issues.length == 0 )
    return input

  rule ?= findRuleForIssue issues[ 0 ]
  issuesXml = buildIssuesXml issues, filePath
  prompt = buildAuditFixPrompt filePath, input, rule, issuesXml

  { stdout } = await execa "agy",
    [
      "--agent", "audit-fix",
      "--mode", "accept-edits",
      "--print", prompt
    ],
    env:
      "GENIE_COFFEE_AUDIT": "true"

  extractFixedCode stdout, input

readCachedAuditIssues = ( auditCachePath, input, filePath ) ->
  if fs.existsSync auditCachePath
    try
      auditData = JSON.parse fs.readFileSync auditCachePath, "utf8"
      return auditData.issues ? []
    catch
      return []
  await checkSemanticRules input, filePath

readUnfixableLintIssues = ( lintCachePath, sourcePath ) ->
  unfixable = []
  remaining = []
  if fs.existsSync lintCachePath
    try
      lintData = JSON.parse fs.readFileSync lintCachePath, "utf8"
      for issue in lintData.issues ? []
        if ( ! issue.code? ) || ( ! fixableLintCodes.has issue.code )
          unfixable.push
            task: "lint"
            line: issue.line
            code: issue.code
            message: issue.message ? issue.text
        else
          remaining.push issue
    catch
      null
  warnRemainingFixable remaining, sourcePath
  unfixable

warnRemainingFixable = ( remainingIssues, sourcePath ) ->
  for issue in remainingIssues
    ruleDesc = if issue.message? then ": #{ issue.message }" else ""
    loc = if issue.line? then " (line #{ issue.line })" else ""
    msg = "Warning: #{ sourcePath } has an unfixed issue marked as fixable: #{ issue.code }#{ loc }#{ ruleDesc }"
    if isPretty()
      console.warn chalk.yellow "  ⚠ #{ msg }"
    else
      console.warn msg

clearCacheMarkers = ( auditCachePath, lintCachePath ) ->
  try
    fs.unlinkSync auditCachePath
  catch
    null
  try
    fs.unlinkSync lintCachePath
  catch
    null

applyRuleFixes = ( input, sourcePath, ruleGroups ) ->
  currentInput = input
  for group in ruleGroups
    fixed = await auditFixSource currentInput, sourcePath, group.issues, group.rule
    if ( fixed? ) && ( fixed != currentInput )
      currentInput = fixed
      ruleLabel = group.rule?.title ? group.ruleKey
      console.log "Audit fixed #{ sourcePath } [#{ ruleLabel }]"
  currentInput

auditFix = ( context ) ->
  { source, input } = context
  if ! input?
    return context

  auditCachePath = path.join ".genie/coffee", "audit", source.path
  lintCachePath = path.join ".genie/coffee", "lint", source.path

  cachedAudit = await readCachedAuditIssues auditCachePath, input, source.path
  unfixableLint = readUnfixableLintIssues lintCachePath, source.path
  allIssues = [ cachedAudit..., unfixableLint... ]

  if allIssues.length == 0
    return context

  ruleGroups = groupIssuesByRule allIssues
  try
    updated = await applyRuleFixes input, source.path, ruleGroups
    # Check if disk file was modified directly by agent
    if fs.existsSync source.path
      diskContent = fs.readFileSync source.path, "utf8"
      if diskContent != input
        updated = diskContent
    if updated != input
      fs.writeFileSync source.path, updated, "utf8"
      context.input = updated
      clearCacheMarkers auditCachePath, lintCachePath
  catch error
    console.error "Audit fix failed for #{ source.path }: #{ error.message }"

  context

export default auditFix
export {
  auditFix
  auditFixSource
  auditGuidelineByCode
  formatIssueNode
  buildIssuesXml
  groupIssuesByRule
  findRuleForIssue
}
