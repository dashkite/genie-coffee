import fs from "node:fs/promises"
import path from "node:path"
import yaml from "js-yaml"
import { rulesConfig as defaultRulesConfig } from "./audit"

VALID_STAGES = [ "syntactic", "structural", "contract", "semantic" ]
VALID_SCOPES = [ "file", "project" ]

STAGE_PRIORITIES =
  syntactic: 1
  structural: 2
  contract: 3
  semantic: 4

validateRuleContract = ( rule ) ->
  if !rule? || typeof rule.id != "string" || rule.id.trim() == ""
    throw new Error "Audit rule must have a non-empty string id"
  if typeof rule.title != "string" || rule.title.trim() == ""
    throw new Error "Audit rule must have a non-empty string title"
  if typeof rule.description != "string" || rule.description.trim() == ""
    throw new Error "Audit rule must have a non-empty string description"
  if rule.codes? && !Array.isArray rule.codes
    throw new Error "Audit rule codes must be an array"
  if rule.stage? && !( rule.stage in VALID_STAGES )
    validStages = VALID_STAGES.join ", "
    throw new Error "Audit rule stage must be one of: #{ validStages }"
  if rule.scope? && !( rule.scope in VALID_SCOPES )
    validScopes = VALID_SCOPES.join ", "
    throw new Error "Audit rule scope must be one of: #{ validScopes }"
  rule.stage ?= "syntactic"
  rule.scope ?= "file"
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

fileInstructionsTemplate = """
<mandatory_instructions>
1. Surgical Scope:
   Focus strictly and exclusively on %FILE_PATH%.
   Do NOT re-read the file if target lines and context are already provided in
   <detected_issues> or <original_source>.
   Do NOT inspect commit history (`git log`) or search other directories.
   Do NOT run repository discovery or search tools (`safe_fs/*`, `safe_find`,
   `safe_grep`, `git grep`, `find`). Single-file scope strictly prohibits
   multi-file searches.
   If the target code already conforms to the rule or the detected issue appears
   to be a false positive, do NOT explore repository directories (`ls`) or
   inspect linter rule definitions. Immediately halt and report a false positive
   (Outcome 3) explaining why the code conforms.
2. Headless Sandbox Enforcement:
   Unapproved shell commands (`node -e`, `python3 -c`, `coffee -e`, `find`,
   `rm`, `ls`, or unapproved npm scripts like `pnpm run test:audit`) are
   strictly blocked and will abort the session.
3. Sanctioned Tools & Workflows:
   - File inspection: Coordinates and source are already provided. Only call
     `view_file` (with StartLine/EndLine) if you need broader context outside
     the provided lines. Do NOT call `safe_fs` tools or search other files.
   - Editing code: Apply edits directly to %FILE_PATH% using
     `replace_file_content` or `write_to_file`. NEVER use `sed`, `awk`, or
     bash scripts. Do NOT modify other files.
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
   You MUST terminate your response with structured JSON conforming to
   the output schema with EXACTLY ONE of the following three outcomes:

   [OUTCOME 1: Code Remediation (Fixed)]
   If you applied edits via tools or are providing the fixed code in
   the response:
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
     "message": "<Detailed explanation of why developer intervention is needed>"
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
     "message": "<Technical explanation of why the issue is a false positive>"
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

projectInstructionsTemplate = """
<mandatory_instructions>
1. Project Refactoring Scope:
   The primary violation was detected in %FILE_PATH%, but resolving this issue
   may require refactoring callers, extracting shared helper modules, or
   aligning interface contracts across this repository.
   You are permitted to search the repository (`git grep`, `safe_fs` tools,
   `view_file`) and modify related files (`replace_file_content`,
   `write_to_file`, `npx rm-repo-file`).
   Stay strictly focused on resolving the declared violation and directly
   affected callers/dependencies. Do NOT perform unprompted refactoring on
   unrelated modules. Do NOT explore parent repositories (`..`).
   If the target code already conforms to the rule or the detected issue appears
   to be a false positive, do NOT explore repository directories (`ls`) or
   inspect linter rule definitions. Immediately halt and report a false positive
   (Outcome 3) explaining why the code conforms.
2. Headless Sandbox Enforcement:
   Unapproved shell commands (`node -e`, `python3 -c`, `coffee -e`, `find`,
   `rm`, `ls`, or unapproved npm scripts like `pnpm run test:audit`) are
   strictly blocked and will abort the session.
3. Sanctioned Tools & Workflows:
   - Multi-file inspection: `safe_fs/*` MCP tools (`call_mcp_tool` with
     `ServerName: "safe_fs"`: `safe_grep`, `safe_find`, `safe_lines`,
     `safe_file_info`), `git grep`, and `view_file` (with line ranges)
     are permitted to inspect callers and related module contracts.
     Inspect specific line ranges rather than loading entire files.
   - Editing code: Apply edits using `replace_file_content` or `write_to_file`
     to %FILE_PATH% and directly affected callers/helpers. NEVER use `sed`,
     `awk`, or bash scripts.
   - Status & diffs: When `replace_file_content` succeeds, your edit is
     applied. Do NOT call `git diff` or `git status` solely to re-verify
     successful edits.
   - Deleting files during decomposition: Use `npx rm-repo-file <path>`.
     NEVER use `rm`, `rm -rf`, or `unlink`.
   - Regression verification: Run `pnpm test` ONCE after completing your edits
     to confirm tests pass across the repository. NEVER run
     `pnpm run test:audit`, slow test targets, or recursive linter commands;
     permitted testing is strictly `pnpm test`.
   - Reactive command execution: If `pnpm test` runs as a background task,
     DO NOT poll with `manage_task status`, DO NOT schedule timers, and DO NOT
     inspect logs. Cease calling tools immediately; the messaging system will
     resume execution when the command completes.
4. Output Contract:
   You MUST terminate your response with structured JSON conforming to
   the output schema with EXACTLY ONE of the following three outcomes:

   [OUTCOME 1: Code Remediation (Fixed)]
   If you applied edits via tools or are providing the fixed code in
   the response:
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
     "message": "<Detailed explanation of why developer intervention is needed>"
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
     "message": "<Technical explanation of why the issue is a false positive>"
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

mandatoryInstructionsTemplate = fileInstructionsTemplate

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

formatMandatoryInstructions = ( filePath, scope = "file" ) ->
  template = if scope == "project"
    projectInstructionsTemplate
  else
    fileInstructionsTemplate
  template.replace /%FILE_PATH%/g, filePath

formatScopePolicy = ( scope, filePath ) ->
  if scope == "project"
    """
    <scope_policy type="project">
      Primary Target: #{ filePath }
      Multi-File Refactoring Scope: You are permitted to inspect and refactor
      related files, callers, dependent modules, and tests within this
      repository solely to resolve this violation (e.g. updating call sites
      to 'await' an async function, extracting shared helper modules, or
      aligning interface contracts). Do NOT perform unprompted refactoring on
      unrelated code. Stay strictly within this repository; do NOT explore
      parent repositories.
    </scope_policy>
    """
  else
    """
    <scope_policy type="file">
      Primary Target: #{ filePath }
      Surgical Single-File Scope: Focus strictly and exclusively on refactoring
      #{ filePath }. Do NOT edit or refactor any other files. Do NOT use
      repository discovery tools (safe_fs/*, git grep, find).
    </scope_policy>
    """

formatAuditTaskHeader = ( filePath, input, rule = {} ) ->
  lineCount = ( input?.split "\n" )?.length ? 0
  scope = rule.scope ? "file"
  stage = rule.stage ? "syntactic"
  """
  <audit_task type="remediation" scope="#{ scope }" stage="#{ stage }">
    <target_file path="#{ filePath }" lines="#{ lineCount }" />
  """

buildAuditFixPrompt = ( filePath, input, rule = {}, issuesXml ) ->
  scope = rule.scope ? "file"
  [
    formatAuditTaskHeader filePath, input, rule
    formatScopePolicy scope, filePath
    formatRuleSpecification rule
    formatDetectedIssues issuesXml
    formatSourceSection filePath, input
    formatMandatoryInstructions filePath, scope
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
  formatAuditTaskHeader
  formatScopePolicy
  formatMandatoryInstructions
  extractFixedCode
  extractEscalation
  parseAgentResponse
  STAGE_PRIORITIES
  VALID_STAGES
  VALID_SCOPES
  validateRuleContract
  validateAuditRulesConfig
}
