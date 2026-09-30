import fs from "node:fs"
import path from "node:path"
import yaml from "js-yaml"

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
    1. Focus strictly on #{ filePath }. Do NOT search outside the current repository
       or explore parent directories. All required rule details are provided above.
    2. Standard `grep` is blocked. If repository searches are needed, use `git grep`.
    3. Do NOT execute `genie audit` or `genie lint` recursively.
    4. If decomposing code into multiple files, use `npx rm-repo-file <path>` to remove
       any superseded files within the repository. Do NOT use `rm` or `rm -rf`.
    5. After each file update, run tests via `pnpm test` to verify that your changes
       did not introduce any regressions.
    6. If tests fail, inspect the errors and adjust your changes until `pnpm test` passes.
    7. Output ONLY the complete updated CoffeeScript source code enclosed in
       <fixed_code> and </fixed_code> tags.
    8. Do NOT include conversational preamble or markdown backticks outside the tags.
  """

extractFixedCode = ( stdout, fallbackInput ) ->
  match = stdout?.match /<fixed_code>([\s\S]*?)<\/fixed_code>/
  fixedCode = match?[ 1 ]?.trim()
  if ! fixedCode?
    fenceMatch = stdout?.match /```(?:coffeescript|coffee)?\n([\s\S]*?)```/
    fixedCode = fenceMatch?[ 1 ]?.trim()
  fixedCode ? fallbackInput

export {
  auditGuidelineByCode
  formatIssueNode
  buildIssuesXml
  groupIssuesByRule
  findRuleForIssue
  buildAuditFixPrompt
  extractFixedCode
}
