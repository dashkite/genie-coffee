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
    if !groupsMap.has key
      groupsMap.set key,
        rule: rule
        ruleKey: key
        issues: []
    groupsMap.get( key ).issues.push issue
  Array.from groupsMap.values()

buildAuditFixPrompt = ( filePath, input, rule, issuesXml ) ->
  ruleTitle = rule?.title ? "Code Quality Guidelines"
  ruleDesc = rule?.description?.trim() ? "Adhere to Dashkite coding standards."
  remediationBlock = if rule?.fix?.prompt?
    """

    Remediation Guidance:
    #{ rule.fix.prompt.trim() }
    """
  else
    ""

  """
    [SYSTEM BACKGROUND ALIGNMENT]
    The continuous alignment loop detected the following issues on #{ filePath }
    for rule: "#{ ruleTitle }":

    #{ issuesXml }

    Guideline:
    #{ ruleDesc }#{ remediationBlock }

    Original CoffeeScript source:

    #{ input }

    Refactor #{ filePath } to resolve all identified issues for this rule while
    strictly preserving required functionality and adhering to Dashkite coding
    guidelines.

    Mandatory Instructions & Alternatives:
    1. Surgical Refactoring Scope:
       Focus strictly and exclusively on #{ filePath }.
       Do NOT inspect commit history (`git log`).
       Do NOT search unrelated files or other directories (`git grep`).
       All required rule details and context are provided above.
    2. Headless Sandbox Enforcement:
       Unapproved shell commands (`node -e`, `python3 -c`, `coffee -e`, `find`, `rm`)
       are strictly blocked and will cause immediate session abortion.
    3. Use ONLY the following sanctioned tools and workflows:
       - Inspecting code: Use `view_file` (with StartLine/EndLine). Issue coordinates
         are already provided above; do NOT run scripts to count or measure lines.
       - Editing code: Apply edits directly to #{ filePath } using `replace_file_content`
         or `write_to_file`. NEVER use `sed`, `awk`, or bash scripts.
       - Deleting files during decomposition: Use `npx rm-repo-file <path>`.
         NEVER use `rm`, `rm -rf`, or `unlink`.
       - Status & diffs: Use `git status` or `git diff #{ filePath }`.
       - Regression verification: Run `pnpm test` ONCE after making your edits to
         confirm tests pass. Do NOT run `genie audit` or `genie lint` recursively.
       - Reactive command execution: When executing `pnpm test`, if the command is
         sent to the background as a task, DO NOT poll with `manage_task status`, DO NOT
         schedule timers, and DO NOT inspect logs. Cease calling tools immediately; the
         system will automatically resume execution when the command completes.
    4. If tests fail, inspect the errors, adjust your changes, and re-run `pnpm test`.
    5. Output ONLY the complete updated CoffeeScript source code enclosed in
       <fixed_code> and </fixed_code> tags.
    6. Do NOT include conversational preamble or markdown backticks outside the tags.
  """

extractFixedCode = ( stdout, fallbackInput ) ->
  match = stdout?.match /<fixed_code>([\s\S]*?)<\/fixed_code>/
  fixedCode = match?[ 1 ]?.trim()
  if !fixedCode?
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
