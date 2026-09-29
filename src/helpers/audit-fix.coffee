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
  for code in rule.codes ? []
    guideline = if rule.title? then "#{ rule.title }: #{ rule.description?.trim() }" else rule.description?.trim()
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

auditFixSource = ( input, filePath = "source.coffee", issues = null ) ->
  if ! issues?
    issues = await checkSemanticRules input, filePath

  if ( ! issues? ) || ( issues.length == 0 )
    return input

  issuesXml = buildIssuesXml issues, filePath

  prompt = """
    [SYSTEM BACKGROUND ALIGNMENT]
    The continuous alignment loop detected the following issues on #{ filePath }:
    #{ issuesXml }

    Please fix these issues immediately. Once resolved, resume your original plan and proceed with your intended workflow (e.g., running tests).

    Original CoffeeScript source:
    #{ input }

    Refactor the CoffeeScript source code to resolve all identified issues while strictly preserving required functionality and adhering to Dashkite coding guidelines.
    Output the complete updated CoffeeScript source code enclosed in <fixed_code> and </fixed_code> tags.
    Do NOT include any conversational preamble, markdown backticks, or explanations outside the tags.
  """

  { stdout } = await execa "agy",
    [ "--dangerously-skip-permissions", "--print", prompt ],
    env:
      "GENIE_COFFEE_AUDIT": "true"

  match = stdout?.match /<fixed_code>([\s\S]*?)<\/fixed_code>/
  fixedCode = match?[ 1 ]?.trim()

  if ! fixedCode?
    fenceMatch = stdout?.match /```(?:coffeescript|coffee)?\n([\s\S]*?)```/
    fixedCode = fenceMatch?[ 1 ]?.trim()

  fixedCode ? input

auditFix = ( context ) ->
  { source, input } = context
  return context unless input?

  auditCachePath = path.join ".genie/coffee", "audit", source.path
  lintCachePath = path.join ".genie/coffee", "lint", source.path

  cachedAuditIssues = []
  if fs.existsSync auditCachePath
    try
      auditData = JSON.parse fs.readFileSync auditCachePath, "utf8"
      cachedAuditIssues = auditData.issues ? []
    catch
      cachedAuditIssues = []
  else
    cachedAuditIssues = await checkSemanticRules input, source.path

  unfixableLintIssues = []
  fixableRemainingIssues = []
  if fs.existsSync lintCachePath
    try
      lintData = JSON.parse fs.readFileSync lintCachePath, "utf8"
      for issue in lintData.issues ? []
        if ( ! issue.code? ) || ( ! fixableLintCodes.has issue.code )
          unfixableLintIssues.push {
            task: "lint"
            line: issue.line
            code: issue.code
            message: issue.message ? issue.text
          }
        else
          fixableRemainingIssues.push issue
    catch
      null

  if fixableRemainingIssues.length > 0
    for issue in fixableRemainingIssues
      ruleDesc = if issue.message? then ": #{ issue.message }" else ""
      loc = if issue.line? then " (line #{ issue.line })" else ""
      if isPretty()
        console.warn chalk.yellow "  ⚠ Warning: #{ source.path } has an unfixed issue marked as fixable: #{ issue.code }#{ loc }#{ ruleDesc }"
      else
        console.warn "Warning: #{ source.path } has an unfixed issue marked as fixable: #{ issue.code }#{ loc }#{ ruleDesc }"

  allIssues = [ cachedAuditIssues..., unfixableLintIssues... ]

  if allIssues.length == 0
    return context

  try
    fixed = await auditFixSource input, source.path, allIssues
    if ( fixed? ) && ( fixed != input )
      fs.writeFileSync source.path, fixed, "utf8"
      console.log "Audit fixed #{ source.path }"
      context.input = fixed
      try
        fs.unlinkSync auditCachePath
      catch
        null
      try
        fs.unlinkSync lintCachePath
      catch
        null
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
}
