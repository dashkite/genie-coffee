import fs from "node:fs/promises"
import path from "node:path"
import yaml from "js-yaml"
import { rulesConfig as defaultRulesConfig } from "./audit"

validateRuleContract = ( rule ) ->
  if !rule? || typeof rule.id != "string" || rule.id.trim() == ""
    throw new Error "Audit rule must have a non-empty string id"
  if typeof rule.title != "string" || rule.title.trim() == ""
    throw new Error "Audit rule must have a non-empty string title"
  if typeof rule.description != "string" || rule.description.trim() == ""
    throw new Error "Audit rule must have a non-empty string description"
  if rule.codes? && !Array.isArray rule.codes
    throw new Error "Audit rule codes must be an array"
  return

validateAuditRulesConfig = ( config ) ->
  if !Array.isArray config
    throw new Error "Audit rules configuration must be an array"
  for rule in config
    validateRuleContract rule
  return

loadAuditRulesConfig = ( filePath ) ->
  try
    await fs.access filePath
  catch
    throw new Error "Audit rules file not found: #{ filePath }"
  content = await fs.readFile filePath, "utf8"
  config = yaml.load content
  validateAuditRulesConfig config
  config

formatRuleGuideline = ( rule ) ->
  "#{ rule.title }: #{ rule.description.trim() }"

auditRulesConfig = []
auditGuidelineByCode = new Map()

populateAuditRules = ( config ) ->
  auditRulesConfig.length = 0
  for rule in config
    auditRulesConfig.push rule
    guideline = formatRuleGuideline rule
    auditGuidelineByCode.set rule.id, guideline
    for code in rule.codes ? []
      auditGuidelineByCode.set code, guideline
  return

populateAuditRules defaultRulesConfig

formatGuidelineNode = ( code ) ->
  guideline = auditGuidelineByCode.get code
  if guideline?
    "\n  <guideline>#{ guideline }</guideline>"
  else
    ""

formatIssueTag = ( issue, filePath ) ->
  task = issue.task ? (if issue.code? then "lint" else "audit")
  codeAttribute = if issue.code? then " code=\"#{ issue.code }\"" else ""
  "<issue task=\"#{ task }\" file=\"#{ filePath }\"
    line=\"#{ issue.line }\"#{ codeAttribute } severity=\"warn\">"

formatIssueNode = ( issue, filePath ) ->
  message = issue.message ? issue.text
  guidelineNode = formatGuidelineNode issue.code
  """#{ formatIssueTag issue, filePath }
  <message>#{ message }</message>#{ guidelineNode }
</issue>"""

buildIssuesXml = ( issues, filePath = "source.coffee" ) ->
  nodes =
    for issue in issues
      formatIssueNode issue, filePath
  nodes.join "\n"

ruleMatchesCode = ( rule, code ) ->
  ( rule.id == code ) || ( rule.codes?.includes code )

ruleMatchesText = ( rule, issue ) ->
  ( issue.message?.includes rule.title ) ||
  ( issue.text?.includes rule.title )

findRuleForIssue = ( issue ) ->
  if issue.code?
    matched = auditRulesConfig.find ( rule ) -> ruleMatchesCode rule, issue.code
    if matched?
      return matched
  for rule in auditRulesConfig
    if ruleMatchesText rule, issue
      return rule
  null

getIssueRuleKey = ( rule, issue ) ->
  rule?.id ? issue.code ? "generic"

ensureIssueGroup = ( groupsMap, key, rule ) ->
  if !groupsMap.has key
    groupsMap.set key,
      rule: rule
      ruleKey: key
      issues: []
  groupsMap.get key

appendIssueToGroup = ( groupsMap, issue ) ->
  rule = findRuleForIssue issue
  key = getIssueRuleKey rule, issue
  group = ensureIssueGroup groupsMap, key, rule
  group.issues.push issue

groupIssuesByRule = ( issues ) ->
  groupsMap = new Map()
  for issue in issues
    appendIssueToGroup groupsMap, issue
  Array.from groupsMap.values()

mandatoryInstructionsTemplate = """
Mandatory Instructions & Alternatives:
1. Surgical Refactoring Scope:
   Focus strictly and exclusively on %FILE_PATH%.
   Do NOT re-read the file if target lines and context are already
   provided above.
   Do NOT inspect commit history (`git log`).
   Do NOT search unrelated files or other directories (`git grep`).
   All required rule details and context are provided above.
2. Headless Sandbox Enforcement:
   Unapproved shell commands (`node -e`, `python3 -c`, `coffee -e`,
   `find`, `rm`) are strictly blocked and will cause immediate session
   abortion.
3. Use ONLY the following sanctioned tools and workflows:
   - Inspecting code: Target coordinates are already provided above. Only call
     `view_file` (with StartLine/EndLine) if you need broader
     unprovided context.
     NEVER run scripts to count or measure lines.
   - Editing code: Apply edits directly to %FILE_PATH% using
     `replace_file_content` or `write_to_file`. NEVER use `sed`, `awk`,
     or bash scripts.
   - Status & diffs: When `replace_file_content` succeeds, your edit has
     been applied. Do NOT call `git diff` or `git status` solely to
     re-verify successful edits.
   - Deleting files during decomposition: Use `npx rm-repo-file <path>`.
     NEVER use `rm`, `rm -rf`, or `unlink`.
   - Regression verification: Run `pnpm test` ONCE after making your edits to
     confirm tests pass. Do NOT run `genie audit` or `genie lint` recursively.
   - Reactive command execution: When executing `pnpm test`, if the command
     is sent to the background as a task, DO NOT poll with
     `manage_task status`, DO NOT schedule timers, and DO NOT inspect logs.
     Cease calling tools immediately; the system will automatically resume
     execution when the command completes.
4. Escalation to Developer:
   If resolving the violation requires altering public interface contracts,
   or requires resolving ambiguous domain state or lifecycle semantics, do NOT
   make speculative edits. Instead, output:
   <issue severity="needs-review">
     <message>
       Explanation of the architectural question for developer review
     </message>
   </issue>
5. Output format:
   If code changes were made, output ONLY the complete updated CoffeeScript
   source code enclosed in <fixed_code> and </fixed_code> tags.
   If escalating, output ONLY the <issue severity="needs-review"> tag above.
6. Do NOT include conversational preamble or markdown backticks outside
   the tags.
"""

formatPromptHeader = ( filePath, ruleTitle, issuesXml ) ->
  """
  [SYSTEM BACKGROUND ALIGNMENT]
  The continuous alignment loop detected the following issues on #{ filePath }
  for rule: "#{ ruleTitle }":

  #{ issuesXml }
  """

formatRemediationBlock = ( rule ) ->
  if !rule?.fix?.prompt?
    return ""
  "\n\nRemediation Guidance:\n#{ rule.fix.prompt.trim() }"

formatGuidelineSection = ( rule ) ->
  "Guideline:\n#{ rule.description.trim() }#{ formatRemediationBlock rule }"

formatSourceSection = ( filePath, input ) ->
  """
  Original CoffeeScript source:

  #{ input }

  Refactor #{ filePath } to resolve all identified issues for this
  rule while strictly preserving required functionality and adhering
  to Dashkite coding guidelines.
  """

formatMandatoryInstructions = ( filePath ) ->
  mandatoryInstructionsTemplate.replace /%FILE_PATH%/g, filePath

buildAuditFixPrompt = ( filePath, input, rule, issuesXml ) ->
  header = formatPromptHeader filePath, rule.title, issuesXml
  guidelines = formatGuidelineSection rule
  source = formatSourceSection filePath, input
  instructions = formatMandatoryInstructions filePath
  [ header, guidelines, source, instructions ].join "\n\n"

extractFixedCode = ( stdout, fallbackInput ) ->
  match = stdout?.match /<fixed_code>([\s\S]*?)<\/fixed_code>/
  fixedCode = match?[ 1 ]?.trim()
  if !fixedCode?
    fenceMatch = stdout?.match /```(?:coffeescript|coffee)?\n([\s\S]*?)```/
    fixedCode = fenceMatch?[ 1 ]?.trim()
  fixedCode ? fallbackInput

extractEscalation = ( stdout ) ->
  match = stdout?.match ///
    <issue[^>]*severity=["']needs-review["'][^>]*>
    [\s\S]*?
    <message>([\s\S]*?)<\/message>
  ///
  if match?
    return match[ 1 ].trim()
  null

export {
  auditGuidelineByCode
  formatIssueNode
  buildIssuesXml
  groupIssuesByRule
  findRuleForIssue
  buildAuditFixPrompt
  extractFixedCode
  extractEscalation
}
