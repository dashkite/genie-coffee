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

import {
  parseFixedCode as parseFixedCodeFromResponse
  parseEscalation as parseEscalationFromResponse
  parseAgentResponse
} from "./audit-response"

mandatoryInstructionsTemplate = """
<mandatory_instructions>
1. Surgical Scope:
   Focus strictly and exclusively on %FILE_PATH%.
   Do NOT re-read the file if target lines and context are already provided in
   <detected_issues> or <original_source>.
   Do NOT inspect commit history (`git log`) or search other directories
   (`git grep`).
   If the target code already conforms to the rule or the detected issue appears
   to be a false positive, do NOT explore repository directories (`ls`) or
   inspect linter rule definitions. Immediately halt and report a false positive
   (Outcome 3) explaining why the code conforms.
2. Headless Sandbox Enforcement:
   Unapproved shell commands (`node -e`, `python3 -c`, `coffee -e`, `find`,
   `rm`, `ls`, or unapproved npm scripts like `pnpm run test:audit`) are strictly
   blocked and will abort the session.
3. Sanctioned Tools & Workflows:
   - Multi-file inspection: `safe_fs/*` tools (`safe_grep`, `safe_find`,
     `safe_lines`, `safe_file_info`) and `view_file` are permitted when
     refactoring across multiple files or inspecting related module contracts.
   - Editing code: Apply edits directly to %FILE_PATH% using
     `replace_file_content` or `write_to_file`. NEVER use `sed`, `awk`, or
     bash scripts.
   - Status & diffs: When `replace_file_content` succeeds, your edit is
     applied. Do NOT call `git diff` or `git status` solely to re-verify
     successful edits.
   - Deleting files during decomposition: Use `npx rm-repo-file <path>`.
     NEVER use `rm`, `rm -rf`, or `unlink`.
   - Regression verification: Run `pnpm test` ONCE after completing your edits
     to confirm tests pass. NEVER run `pnpm run test:audit`, slow test targets,
     or recursive linter commands; permitted testing is strictly `pnpm test`.
   - Reactive command execution: If `pnpm test` runs as a background task,
     DO NOT poll with `manage_task status`, DO NOT schedule timers, and DO NOT
     inspect logs. Cease calling tools immediately; the messaging system will
     resume execution when the command completes.
4. Output Contract:
   You MUST terminate your response with structured JSON conforming to the output
   schema with EXACTLY ONE of the following three outcomes:

   [OUTCOME 1: Code Remediation (Fixed)]
   If you applied edits via tools or are providing the fixed code in the response:
   ```json
   {
     "status": "fixed",
     "code": "# Optional: complete updated source code if not applied via tools"
   }
   ```

   [OUTCOME 2: Developer Escalation]
   If resolving the violation is fundamentally ambiguous, breaks public
   interface contracts, or requires redesigning architectural lifecycle/state
   machines, do NOT make speculative edits. Instead, halt and emit:
   ```json
   {
     "status": "escalation",
     "line": <line_number_where_issue_arises>,
     "message": "<Detailed, concrete explanation of why developer intervention is needed>"
   }
   ```

   [OUTCOME 3: False Positive]
   If the target code already conforms to the rule, the flagged operation is
   valid in this specific context (e.g. CLI script or tool context), or the
   linter rule assumption does not apply, emit:
   ```json
   {
     "status": "false-positive",
     "line": <line_number_where_issue_arises>,
     "message": "<Technical explanation of why the detected issue is a false positive>"
   }
   ```

   CRITICAL CONSTRAINTS:
   - NEVER output literal placeholder text such as "Explanation of...", "Why
     developer intervention is required", or "<Detailed...".
   - State your actual technical findings and the specific line number where
     the conflict arises.
   - Output valid JSON conforming to the schema.
   - Any response containing neither valid tool modifications, status fixed,
     status escalation, nor status false-positive violates the output contract.
</mandatory_instructions>
"""

formatRemediationBlock = ( rule ) ->
  if !rule?.fix?.prompt?
    return ""
  """

    <remediation_guidance>
      Remediation Guidance:
      #{ rule.fix.prompt.trim() }
    </remediation_guidance>
  """

formatRuleSpecification = ( rule ) ->
  remediation = formatRemediationBlock rule
  """
  <rule_specification>
    <title>#{ rule.title }</title>
    <description>
      #{ rule.description.trim() }
    </description>#{ remediation }
  </rule_specification>
  """

formatDetectedIssues = ( issuesXml ) ->
  """
  <detected_issues>
  #{ issuesXml }
  </detected_issues>
  """

formatSourceSection = ( filePath, input ) ->
  """
  <original_source path="#{ filePath }">
  #{ input }
  </original_source>
  """

formatMandatoryInstructions = ( filePath ) ->
  mandatoryInstructionsTemplate.replace /%FILE_PATH%/g, filePath

formatAuditTaskHeader = ( filePath, input ) ->
  lineCount = ( input?.split "\n" )?.length ? 0
  """
  <audit_task type="remediation">
    <target_file path="#{ filePath }" lines="#{ lineCount }" />
  """

buildAuditFixPrompt = ( filePath, input, rule, issuesXml ) ->
  [
    formatAuditTaskHeader filePath, input
    formatRuleSpecification rule
    formatDetectedIssues issuesXml
    formatSourceSection filePath, input
    formatMandatoryInstructions filePath
    "</audit_task>"
  ].join "\n\n"

extractFixedCode = ( stdout, fallbackInput ) ->
  parsed = parseFixedCodeFromResponse stdout
  parsed?.code ? fallbackInput

extractEscalation = ( stdout ) ->
  parsed = parseEscalationFromResponse stdout
  parsed?.message ? null

export {
  auditGuidelineByCode
  formatIssueNode
  buildIssuesXml
  groupIssuesByRule
  findRuleForIssue
  buildAuditFixPrompt
  extractFixedCode
  extractEscalation
  parseAgentResponse
}
