import fs from "node:fs"
import path from "node:path"
import chalk from "chalk"
import { Path } from "@dashkite/masonry-targets/helpers"
import { getRepoStateHash } from "./repo-state"
import { AuditChecker } from "./audit-checker"
import { computeContentHash } from "./audit-cache"
import {
  AuditFixer
  ProtocolViolationError
} from "./audit-fixer"
import report from "./report"
import defaults from "./defaults"

resolveEscalationsPath = ->
  path.join process.cwd(), ".genie", "coffee", "audit", "escalations.json"

readEscalations = ( filePath = resolveEscalationsPath() ) ->
  try
    if !fs.existsSync filePath
      return []
    JSON.parse fs.readFileSync filePath, "utf8"
  catch error
    console.warn "Failed to read escalations log:", error
    []

saveEscalations = ( filePath, escalations ) ->
  try
    fs.mkdirSync ( path.dirname filePath ), recursive: true
    fs.writeFileSync filePath,
      ( JSON.stringify escalations, null, 2 ) + "\n",
      "utf8"
  catch error
    console.warn "Failed to save escalations log:", error

appendEscalation = ( filePath = resolveEscalationsPath(), escalation ) ->
  escalations = readEscalations filePath
  escalations.push escalation
  saveEscalations filePath, escalations
  escalations

clearEscalations = ( filePath = resolveEscalationsPath() ) ->
  try
    fs.unlinkSync filePath if fs.existsSync filePath
  catch error
    console.warn "Failed to clear escalations log:", error

resolvePendingEscalationPath = resolveEscalationsPath
readPendingEscalation = readEscalations
savePendingEscalation = saveEscalations
clearPendingEscalation = clearEscalations

resolveBuildPath = ( root, matchedPath ) ->
  if root == "." then matchedPath else path.join root, matchedPath

collectBuildPaths = ( build, PathHelper, paths ) ->
  patterns = build.glob
  root = build.root ? "."
  if !patterns?
    return
  matched = await PathHelper.glob patterns, cwd: root
  for matchedPath in matched ? []
    paths.add resolveBuildPath root, matchedPath
  return

collectTargetPaths = ( targets, PathHelper, paths ) ->
  for target, builds of targets
    for build in builds ? []
      await collectBuildPaths build, PathHelper, paths
  return

discoverTargetFiles = ( targets, PathHelper = Path ) ->
  if !targets?
    return []
  paths = new Set()
  await collectTargetPaths targets, PathHelper, paths
  ( Array.from paths ).sort()

evaluateConvergence = ( seen, currentHash, newHash ) ->
  if newHash == currentHash
    action: "stop", reason: "quiescence-zero-delta"
  else if seen.has newHash
    action: "stop", reason: "quiescence-cycle"
  else
    action: "continue", state: newHash

getLineExcerpt = ( file, line ) ->
  if !line?
    return undefined
  lines = ( fs.readFileSync file, "utf8" ).split "\n"
  lines[ line - 1 ]?.trim()

resolveRuleCode = ( rule ) ->
  rule.codes?[ 0 ] ? rule.id ? rule.title

buildIssueLocation = ( file, issue ) ->
  line: issue.line
  column: issue.column ? 1
  excerpt: getLineExcerpt file, issue.line

formatViolationIssue = ( violation ) ->
  { file, issue, rule } = violation
  Object.assign ( buildIssueLocation file, issue ),
    task: "audit"
    file: file
    code: resolveRuleCode rule
    message: issue.message
    severity: 1
    isError: false

groupViolationsByFile = ( violations ) ->
  byFile = new Map()
  for violation in violations
    byFile.set violation.file, [] if !byFile.has violation.file
    ( byFile.get violation.file ).push formatViolationIssue violation
  byFile

reportCheckViolations = ( violations, fileCount ) ->
  for [ file, issues ] from groupViolationsByFile violations
    report { source: { path: file }, issues }
  console.log chalk.yellow "Audit finished:
    #{ violations.length } violation(s) found across
    #{ fileCount } file(s)."

reportCheckResult = ( violations, totalFiles ) ->
  if violations.length > 0
    reportCheckViolations violations, totalFiles
  else
    console.log chalk.green "✔ Audit clean pass: All
      #{ totalFiles } files compliant with 0 violations."
  clean: violations.length == 0
  violations: violations
  totalFiles: totalFiles

logCheckingRule = ( title, file, isCached ) ->
  console.log chalk.gray "Checking [#{ title }] in #{ file }" if !isCached

createEscalationRecord = ( file, rule, issue, message ) ->
  ruleId = rule.id ? rule.codes?[ 0 ] ? rule.title
  contentHash = computeContentHash fs.readFileSync file, "utf8"
  file: file
  ruleId: ruleId
  ruleTitle: rule.title ? ruleId
  line: issue?.line
  hash: contentHash
  message: message
  timestamp: ( new Date() ).toISOString()

formatEscalationTarget = ( file, line, ruleTitle ) ->
  lineDisplay = if line? then " (line #{ line })" else ""
  "#{ file }#{ lineDisplay } [#{ ruleTitle }]"

logMultilineYellow = ( message, indent = "  " ) ->
  lines = ( String message ).split "\n"
  for line in lines
    console.warn chalk.yellow "#{ indent }#{ line }"
  return

logDeferredEscalation = ( target, message ) ->
  console.warn chalk.yellow "\n⚠ Escalation deferred on #{ target }:"
  logMultilineYellow message
  console.warn chalk.gray "  (Auto-advance enabled: recorded to
    escalations.json, continuing to next fix...)\n"

logHaltedEscalation = ( target, message ) ->
  console.warn chalk.yellow "\n⚠ Audit fix halted for
    developer review on #{ target }:"
  logMultilineYellow message
  console.warn chalk.cyan "  Recorded to
    .genie/coffee/audit/escalations.json. To resume, run: npx genie
    audit:fix\n"

logEscalation = ( escalation, advance ) ->
  { file, line, ruleTitle, message } = escalation
  target = formatEscalationTarget file, line, ruleTitle
  if advance
    logDeferredEscalation target, message
  else
    logHaltedEscalation target, message

updateEscalationCache = ( checker, hash, ruleId ) ->
  await checker.ensureReady()
  checker.cache.set hash, ruleId, []

resolveRuleTitle = ( rule ) ->
  rule.title ? rule.id ? rule.codes?[ 0 ]

formatLineInformation = ( issueList ) ->
  if issueList.length == 1 && issueList[ 0 ].line?
    " (line #{ issueList[ 0 ].line })"
  else if issueList.length > 1
    " (#{ issueList.length } issues)"
  else
    ""

formatMessageSuffix = ( issueList ) ->
  if issueList.length == 1 then ": #{ issueList[ 0 ].message }" else ""

formatFixDetails = ( issueList ) ->
  "#{ formatLineInformation issueList }#{ formatMessageSuffix issueList }"

logFixAttempt = ( file, ruleTitle, issueList ) ->
  console.log chalk.blue "Fixing [#{ ruleTitle }] in
    #{ file }#{ formatFixDetails issueList }"

normalizeIssueList = ( issues, issue ) ->
  if Array.isArray issues
    issues
  else if issue?
    [ issue ]
  else
    []

buildUnresolvedIssue = ( file, ruleTitle, issue, error ) ->
  item = { file, rule: ruleTitle, issue }
  item.error = error if error?
  item

findReviewIssue = ( issueList ) ->
  issueList.find ( item ) -> item.severity == "needs-review"

buildEscalationStopResult = ( file, rule, issue ) ->
  ruleTitle = resolveRuleTitle rule
  action: "stop"
  exitReason: "escalation-needs-review"
  unresolvedIssue: buildUnresolvedIssue file, ruleTitle, issue

checkPreFixEscalation = ( orchestrator, file, rule, issueList ) ->
  reviewIssue = findReviewIssue issueList
  if !reviewIssue?
    return null
  await orchestrator.recordEscalation file, rule,
    reviewIssue, reviewIssue.message
  if orchestrator.advance
    return action: "continue"
  buildEscalationStopResult file, rule, reviewIssue

resolveReviewErrorLine = ( fixError, issueList ) ->
  if fixError.line?
    fixError.line
  else if issueList.length == 1
    issueList[ 0 ].line
  else
    undefined

handleReviewError = ( orchestrator, file, rule, issueList, fixError ) ->
  line = resolveReviewErrorLine fixError, issueList
  await orchestrator.recordEscalation file, rule, { line }, fixError.message
  if orchestrator.advance
    return action: "continue"
  issue = severity: "needs-review", message: fixError.message, line: line
  buildEscalationStopResult file, rule, issue

isProtocolViolation = ( fixError ) ->
  ( fixError instanceof ProtocolViolationError ) ||
  ( fixError.name in [
    "ProtocolViolationError"
    "PlaceholderEchoError"
    "InvalidCoordinateError"
  ] )

handleProtocolViolation = (
  file, ruleTitle, fixError, lineInformation
) ->
  console.error chalk.red "Agent violated protocol on
    #{ file } [#{ ruleTitle }]#{ lineInformation }:
    #{ fixError.message }"

logFixErrorGuidance = ( message ) ->
  if (
    ( message.includes "denied command" ) ||
    ( message.includes "denied action" ) ||
    ( message.includes "denied MCP tool" )
  )
    console.warn chalk.yellow "  Guidance: Preempt this action in
      prompt/profile or add permission in .gemini/settings.json."

handleGenericFixError = (
  file, ruleTitle, fixError, lineInformation
) ->
  console.error chalk.red "Agent fix failed for
    #{ file } [#{ ruleTitle }]#{ lineInformation }:
    #{ fixError.message }"
  logFixErrorGuidance fixError.message

isNeedsReviewError = ( fixError ) ->
  fixError.isNeedsReview || ( fixError.severity == "needs-review" )

logAdvanceGuidance = ->
  console.warn chalk.cyan "  To bypass failed fixes and continue auditing,
    run: npx genie audit:fix --advance\n"

dispatchFixError = ( orchestrator, context, fixError ) ->
  { file, rule, ruleTitle, issueList, lineInformation } = context
  firstIssue = issueList[ 0 ]
  line = resolveReviewErrorLine fixError, issueList
  if isProtocolViolation fixError
    handleProtocolViolation file, ruleTitle, fixError, lineInformation
  else
    handleGenericFixError file, ruleTitle, fixError, lineInformation
  await orchestrator.recordEscalation file, rule, { line }, fixError.message
  if orchestrator.advance
    return action: "continue"
  logAdvanceGuidance()
  exitReason = if isProtocolViolation fixError
    "protocol-violation"
  else
    "fix-error"
  action: "stop"
  exitReason: exitReason
  unresolvedIssue: buildUnresolvedIssue file, ruleTitle, firstIssue,
    fixError.message

classifyFixError = ( orchestrator, context, fixError ) ->
  { file, rule, issueList } = context
  if isNeedsReviewError fixError
    return await handleReviewError orchestrator, file, rule,
      issueList, fixError
  await dispatchFixError orchestrator, context, fixError

logZeroDeltaQuiescence = ( file, ruleTitle, lineInformation, issue ) ->
  console.warn chalk.yellow "⚠ Quiescence reached (Zero Delta):
    Agent fix produced no changes on disk for #{ file }
    [#{ ruleTitle }]#{ lineInformation }."
  console.warn chalk.yellow "  Remaining issue requires developer
    review: #{ issue?.message }"

logCycleQuiescence = ( file, ruleTitle, lineInformation, newHash ) ->
  console.warn chalk.yellow "⚠ Quiescence reached (Cycle Detected):
    Repository returned to previously seen state
    (#{ newHash.slice 0, 7 })."
  console.warn chalk.yellow "  Conflicting rules detected around
    #{ file } [#{ ruleTitle }]#{ lineInformation }."

handleConvergenceStop = ( convergence, context, newHash ) ->
  { file, ruleTitle, issueList, lineInformation } = context
  issue = issueList[ 0 ]
  if convergence.reason == "quiescence-zero-delta"
    logZeroDeltaQuiescence file, ruleTitle, lineInformation, issue
  else if convergence.reason == "quiescence-cycle"
    logCycleQuiescence file, ruleTitle, lineInformation, newHash
  action: "stop"
  exitReason: convergence.reason
  unresolvedIssue: buildUnresolvedIssue file, ruleTitle, issue

updateConvergenceState = ( orchestrator, newHash ) ->
  orchestrator.seen.add newHash
  orchestrator.state = newHash
  console.log chalk.gray "Repo state updated:
    #{ orchestrator.state.slice 0, 7 } (Fix ##{ orchestrator.fixCount })"

checkConvergence = ( orchestrator, context ) ->
  newHash = getRepoStateHash()
  convergence = evaluateConvergence orchestrator.seen,
    orchestrator.state, newHash
  if convergence.action == "stop"
    return handleConvergenceStop convergence, context, newHash
  updateConvergenceState orchestrator, convergence.state
  action: "continue"

isFalsePositive = ( fixResult ) ->
  ( fixResult?.type == "false-positive" ) ||
  ( fixResult?.status == "false-positive" )

handleFalsePositive = ( orchestrator, context, fixResult ) ->
  { file, rule, ruleTitle } = context
  contentHash = computeContentHash fs.readFileSync file, "utf8"
  ruleId = rule.id ? rule.codes?[ 0 ] ? ruleTitle
  await updateEscalationCache orchestrator.checker, contentHash, ruleId
  message = fixResult.message ? "Marked as false positive."
  console.log chalk.green "✔ Marked false positive on
    #{ file } [#{ ruleTitle }]:"
  lines = ( String message ).split "\n"
  for line in lines
    console.log chalk.gray "  #{ line }"
  action: "continue"

applyFixAttempt = ( orchestrator, context ) ->
  { file, rule, issueList } = context
  try
    fixResult = await orchestrator.fixer.fix file, rule, issueList
    if isFalsePositive fixResult
      return handleFalsePositive orchestrator, context, fixResult
    convergenceResult = checkConvergence orchestrator, context
    if convergenceResult.action == "continue"
      orchestrator.fixCount += issueList.length
    convergenceResult
  catch fixError
    await classifyFixError orchestrator, context, fixError

formatEscalationSummaryItem = ( escalation ) ->
  lineDisplay = if escalation.line? then ":#{ escalation.line }" else ""
  console.log chalk.yellow "  • #{ escalation.file }#{ lineDisplay }
    [#{ escalation.ruleTitle }]"
  lines = ( String escalation.message ).split "\n"
  for line in lines
    console.log chalk.gray "    #{ line }"
  return

reportEscalationsSummary = ( escalations ) ->
  if !escalations.length > 0
    return
  console.log chalk.yellow "\n⚠ #{ escalations.length } escalation(s)
    deferred for developer review:"
  for escalation in escalations
    formatEscalationSummaryItem escalation
  console.log chalk.cyan "  Detailed log written to
    .genie/coffee/audit/escalations.json\n"

computeTotalTokens = ( orchestrator ) ->
  orchestrator.checker.tokens + ( orchestrator.fixer?.tokens ? 0 )

collectOrchestratorMetrics = ( orchestrator ) ->
  fixCount: orchestrator.fixCount
  totalPasses: orchestrator.passCount
  finalHash: orchestrator.state
  tokens: computeTotalTokens orchestrator
  turns: orchestrator.checker.sessionTurns
  escalations: orchestrator.escalations

buildSummaryReport = (
  orchestrator, exitReason, unresolvedIssue, initialHash
) ->
  metrics = collectOrchestratorMetrics orchestrator
  Object.assign metrics,
    exitReason: exitReason ? null
    unresolvedIssue: unresolvedIssue ? null
    initialHash: initialHash

reportFixSummary = ( summary ) ->
  reportEscalationsSummary summary.escalations
  console.log chalk.cyan "Audit fix finished:
    #{ summary.fixCount } fixes applied across #{ summary.totalPasses } passes
    (total tokens: #{ summary.tokens })."
  summary

normalizeAuditOptions = ( options = {} ) ->
  auditOptions = Object.assign {}, defaults.audit, options.audit
  auditOptions.max ?= defaults.audit.max
  auditOptions

buildFixContext = ( violation ) ->
  { file, rule, issues, issue } = violation
  issueList = normalizeIssueList issues, issue
  ruleTitle = resolveRuleTitle rule
  lineInformation = formatLineInformation issueList
  { file, rule, ruleTitle, issueList, lineInformation }

class AuditOrchestrator

  constructor: ( options = {}) ->
    @options = normalizeAuditOptions options
    @targets = options.targets
    @fix = options.fix ? true
    @advance = options.advance ? @options.advance ? false
    @escalationsPath = options.escalationsPath ? @options.escalationsPath ?
      resolveEscalationsPath()
    @escalations = []
    @initServices()
    @initState()

  initServices: ->
    @checker = new AuditChecker @options
    @fixer = new AuditFixer @options if @fix

  initState: ->
    @seen = new Set()
    @state = null
    @fixCount = 0
    @passCount = 0
    @startTime = 0

  recordEscalation: ( file, rule, issue, message ) ->
    escalation = createEscalationRecord file, rule, issue, message
    @escalations.push escalation
    appendEscalation @escalationsPath, escalation
    await updateEscalationCache @checker, escalation.hash, escalation.ruleId
    logEscalation escalation, @advance
    escalation

  done: ->
    totalTokens = @checker.tokens + ( @fixer?.tokens ? 0 )
    (( Date.now() - @startTime ) >= @options.max.duration ) &&
      ( totalTokens >= @options.max.tokens ) &&
      ( @fixCount >= @options.max.iterations )

  runCheck: ->
    targets = await discoverTargetFiles @targets, Path
    console.log chalk.cyan "Starting audit for
      #{ targets.length } target file(s)..."
    onCheck = ( file, title, rule, isCached ) ->
      logCheckingRule title, file, isCached
    violations = await @checker.findAllViolations targets, onCheck
    await @checker.close()
    reportCheckResult violations, targets.length

  startFixLoop: ->
    @startTime = Date.now()
    initialHash = getRepoStateHash()
    @state = initialHash
    @seen.add @state
    console.log chalk.cyan "Starting audit:fix convergence loop
      (initial repo state: #{ @state.slice 0, 7 })"
    initialHash

  findNextViolation: ->
    targets = await discoverTargetFiles @targets, Path
    onCheck = ( file, title, rule, isCached ) =>
      console.log chalk.gray "Checking [#{ title }] in #{ file }
        (#{ @state.slice 0, 7 })" if !isCached
    violation = await @checker.findViolation targets, onCheck
    { violation, targetCount: targets.length }

  checkThresholdExceeded: ->
    if !@done()
      return false
    console.warn chalk.yellow "⚠ Audit fix stopped: Configured
      thresholds exceeded (duration, tokens, and passes)."
    true

  reportCleanPass: ( count ) ->
    console.log chalk.green "✔ Audit fix clean pass: All
      #{ count } files compliant with 0 violations."
    exitReason: "clean-pass"

  executeFixStep: ( violation ) ->
    context = buildFixContext violation
    escalation = await checkPreFixEscalation this,
      context.file, context.rule, context.issueList
    if escalation?
      return escalation
    logFixAttempt context.file, context.ruleTitle, context.issueList
    applyFixAttempt this, context

  runFixPass: ->
    @passCount++
    if @checkThresholdExceeded()
      return exitReason: "threshold-exceeded"
    { violation, targetCount } = await @findNextViolation()
    if !violation?
      return @reportCleanPass targetCount
    result = await @executeFixStep violation
    if result?.action == "stop" then result else null

  runFixLoop: ->
    loop
      result = await @runFixPass()
      if result?
        return result

  finishFix: ( exitReason, unresolvedIssue, initialHash ) ->
    await @checker.close()
    summary = buildSummaryReport this, exitReason, unresolvedIssue, initialHash
    reportFixSummary summary

  runFix: ->
    initialHash = @startFixLoop()
    result = await @runFixLoop()
    @finishFix result.exitReason, result.unresolvedIssue, initialHash

  run: ->
    if !@fix
      @runCheck()
    else
      @runFix()

export {
  AuditOrchestrator
  discoverTargetFiles
  evaluateConvergence
  isFalsePositive
  handleFalsePositive
  resolveEscalationsPath
  readEscalations
  saveEscalations
  appendEscalation
  clearEscalations
  resolvePendingEscalationPath
  readPendingEscalation
  savePendingEscalation
  clearPendingEscalation
}
export default AuditOrchestrator
