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

resolveEscalationsPath = ->
  path.join process.cwd(), ".genie", "coffee", "audit", "escalations.json"

readEscalations = ( filePath = resolveEscalationsPath() ) ->
  try
    if fs.existsSync filePath
      raw = fs.readFileSync filePath, "utf8"
      JSON.parse raw
    else
      []
  catch error
    console.warn "Failed to read escalations log:", error
    []

saveEscalations = ( filePath, escalations ) ->
  try
    directory = path.dirname filePath
    fs.mkdirSync directory, recursive: true
    fs.writeFileSync filePath, ( JSON.stringify escalations, null, 2 ) + "\n", "utf8"
  catch error
    console.warn "Failed to save escalations log:", error

appendEscalation = ( filePath = resolveEscalationsPath(), escalation ) ->
  escalations = readEscalations filePath
  escalations.push escalation
  saveEscalations filePath, escalations
  escalations

clearEscalations = ( filePath = resolveEscalationsPath() ) ->
  try
    if fs.existsSync filePath
      fs.unlinkSync filePath
  catch error
    console.warn "Failed to clear escalations log:", error

resolvePendingEscalationPath = resolveEscalationsPath
readPendingEscalation = readEscalations
savePendingEscalation = saveEscalations
clearPendingEscalation = clearEscalations

discoverTargetFiles = ( targets, PathHelper = Path ) ->
  paths = new Set()
  if !targets?
    return []

  for target, builds of targets
    for build in builds ? []
      patterns = build.glob
      root = build.root ? "."
      if patterns?
        matched = await PathHelper.glob patterns, cwd: root
        for matchedPath in matched ? []
          resolved = if root == "." then matchedPath else path.join root, matchedPath
          paths.add resolved

  ( Array.from paths ).sort()

evaluateConvergence = ( seen, currentHash, newHash ) ->
  if newHash == currentHash
    action: "stop"
    reason: "quiescence-zero-delta"
  else if seen.has newHash
    action: "stop"
    reason: "quiescence-cycle"
  else
    action: "continue"
    state: newHash

import defaults from "./defaults"

class AuditOrchestrator

  constructor: ( options = {}) ->
    @options = Object.assign {}, defaults.audit, options.audit
    @options.max ?= defaults.audit.max
    @targets = options.targets
    @fix = options.fix ? true
    @advance = options.advance ? @options.advance ? false
    @escalations = []

    @checker = new AuditChecker @options
    @fixer = new AuditFixer @options if @fix

    @seen = new Set()
    @state = null
    @fixCount = 0
    @passCount = 0
    @startTime = 0

  recordEscalation: ( file, rule, issue, message ) ->
    line = issue?.line
    ruleId = rule.id ? rule.codes?[ 0 ] ? rule.title
    ruleTitle = rule.title ? ruleId
    fileContent = fs.readFileSync file, "utf8"
    contentHash = computeContentHash fileContent

    escalation =
      file: file
      ruleId: ruleId
      ruleTitle: ruleTitle
      line: line
      hash: contentHash
      message: message
      timestamp: ( new Date() ).toISOString()

    @escalations.push escalation
    appendEscalation resolveEscalationsPath(), escalation
    await @checker.ensureReady()
    await @checker.cache.set contentHash, ruleId, []

    lineDisplay = if line? then " (line #{ line })" else ""
    if @advance
      console.warn chalk.yellow "\n⚠ Escalation deferred on #{ file }#{ lineDisplay } [#{ ruleTitle }]:"
      console.warn chalk.yellow "  #{ message }"
      console.warn chalk.gray "  (Auto-advance enabled: recorded to escalations.json, continuing to next fix...)\n"
    else
      console.warn chalk.yellow "\n⚠ Audit fix halted for developer review on #{ file }#{ lineDisplay } [#{ ruleTitle }]:"
      console.warn chalk.yellow "  #{ message }"
      console.warn chalk.cyan "  Recorded to .genie/coffee/audit/escalations.json. To resume, run: npx genie audit:fix\n"

    escalation

  done: ->
    totalTokens = @checker.tokens + ( @fixer?.tokens ? 0 )
    (( Date.now() - @startTime ) >= @options.max.duration ) &&
      ( totalTokens >= @options.max.tokens ) &&
      ( @fixCount >= @options.max.iterations )

  run: ->
    if !@fix
      targetFiles = await discoverTargetFiles @targets, Path

      console.log chalk.cyan "Starting audit for #{ targetFiles.length } target file(s)..."

      onCheck = ( file, ruleTitle, rule, isCached ) =>
        if !isCached
          console.log chalk.gray "Checking [#{ ruleTitle }] in #{ file }"

      violations = await @checker.findAllViolations targetFiles, onCheck
      await @checker.close()

      if violations.length > 0
        byFile = new Map()
        for violation in violations
          byFile.set violation.file, [] if !byFile.has violation.file
          content = fs.readFileSync violation.file, "utf8"
          lines = content.split "\n"
          excerpt = if violation.issue.line? then lines[ violation.issue.line - 1 ]?.trim() else undefined
          issues = byFile.get violation.file
          issues.push
            task: "audit"
            file: violation.file
            line: violation.issue.line
            column: violation.issue.column ? 1
            code: violation.rule.codes?[ 0 ] ? violation.rule.id ? violation.rule.title
            message: violation.issue.message
            severity: 1
            isError: false
            excerpt: excerpt

        for [ file, issues ] from byFile
          report { source: { path: file }, issues }

        console.log chalk.yellow "Audit finished: #{ violations.length } violation(s) found across #{ targetFiles.length } file(s)."
      else
        console.log chalk.green "✔ Audit clean pass: All #{ targetFiles.length } files compliant with 0 violations."

      return
        clean: violations.length == 0
        violations: violations
        totalFiles: targetFiles.length

    @startTime = Date.now()
    initialHash = getRepoStateHash()
    @state = initialHash
    @seen.add @state

    exitReason = null
    unresolvedIssue = null

    console.log chalk.cyan "Starting audit:fix convergence loop (initial repo state: #{ @state.slice 0, 7 })"

    loop
      @passCount++

      if @done()
        exitReason = "threshold-exceeded"
        console.warn chalk.yellow "⚠ Audit fix stopped: Configured thresholds exceeded (duration, tokens, and passes)."
        break

      targetFiles = await discoverTargetFiles @targets, Path

      onCheck = ( file, ruleTitle, rule, isCached ) =>
        if !isCached
          console.log chalk.gray "Checking [#{ ruleTitle }] in #{ file } (#{ @state.slice 0, 7 })"

      violation = await @checker.findViolation targetFiles, onCheck

      if !violation?
        exitReason = "clean-pass"
        console.log chalk.green "✔ Audit fix clean pass: All #{ targetFiles.length } files compliant with 0 violations."
        break

      { file, rule, issues, issue } = violation
      issueList = if Array.isArray issues
        issues
      else if issue?
        [ issue ]
      else
        []

      # Developer Escalation check
      needsReview = issueList.some ( item ) -> item.severity == "needs-review"
      if needsReview
        reviewIssue = issueList.find ( item ) -> item.severity == "needs-review"
        await @recordEscalation file, rule, reviewIssue, reviewIssue.message
        if @advance
          continue
        else
          exitReason = "escalation-needs-review"
          unresolvedIssue =
            file: file
            rule: rule.title ? rule.id ? rule.codes?[ 0 ]
            issue: reviewIssue
          break

      @fixCount += issueList.length
      ruleTitle = rule.title ? rule.id ? rule.codes?[ 0 ]
      lineInfo = if issueList.length == 1 && issueList[ 0 ].line?
        " (line #{ issueList[ 0 ].line })"
      else if issueList.length > 1
        " (#{ issueList.length } issues)"
      else
        ""
      messageSuffix = if issueList.length == 1
        ": #{ issueList[ 0 ].message }"
      else
        ""
      console.log chalk.blue "Fixing [#{ ruleTitle }] in #{ file }#{ lineInfo }#{ messageSuffix }"

      try
        await @fixer.fix file, rule, issueList
      catch fixError
        if fixError.isNeedsReview || ( fixError.severity == "needs-review" )
          line = fixError.line ? ( if issueList.length == 1 then issueList[ 0 ].line else undefined )
          await @recordEscalation file, rule, { line }, fixError.message
          if @advance
            continue
          else
            exitReason = "escalation-needs-review"
            unresolvedIssue =
              file: file
              rule: ruleTitle
              issue:
                severity: "needs-review"
                message: fixError.message
                line: line
            break

        if ( fixError instanceof ProtocolViolationError ) ||
           ( fixError.name in [ "ProtocolViolationError", "PlaceholderEchoError", "InvalidCoordinateError" ] )
          exitReason = "protocol-violation"
          unresolvedIssue =
            file: file
            rule: ruleTitle
            issue: issueList[ 0 ]
            error: fixError.message
          console.error chalk.red "Agent violated protocol on #{ file } [#{ ruleTitle }]#{ lineInfo }: #{ fixError.message }"
          break

        exitReason = "fix-error"
        unresolvedIssue =
          file: file
          rule: ruleTitle
          issue: issueList[ 0 ]
          error: fixError.message
        console.error chalk.red "Agent fix failed for #{ file } [#{ ruleTitle }]#{ lineInfo }: #{ fixError.message }"
        if ( fixError.message.includes "denied command" ) || ( fixError.message.includes "denied action" )
          console.warn chalk.yellow "  Guidance: Preempt this action in prompt/profile or add permission in .gemini/settings.json."
        break

      newHash = getRepoStateHash()
      convergence = evaluateConvergence @seen, @state, newHash

      if convergence.action == "stop"
        exitReason = convergence.reason
        unresolvedIssue =
          file: file
          rule: ruleTitle
          issue: issueList[ 0 ]
        if convergence.reason == "quiescence-zero-delta"
          console.warn chalk.yellow "⚠ Quiescence reached (Zero Delta): Agent fix produced no changes on disk for #{ file } [#{ ruleTitle }]#{ lineInfo }."
          console.warn chalk.yellow "  Remaining issue requires developer review: #{ issueList[ 0 ]?.message }"
        else if convergence.reason == "quiescence-cycle"
          console.warn chalk.yellow "⚠ Quiescence reached (Cycle Detected): Repository returned to previously seen state (#{ newHash.slice 0, 7 })."
          console.warn chalk.yellow "  Conflicting rules detected around #{ file } [#{ ruleTitle }]#{ lineInfo }."
        break

      @seen.add newHash
      @state = convergence.state
      console.log chalk.gray "Repo state updated: #{ @state.slice 0, 7 } (Fix ##{ @fixCount })"

    await @checker.close()

    totalTokens = @checker.tokens + ( @fixer?.tokens ? 0 )
    summary =
      exitReason: exitReason
      fixCount: @fixCount
      totalPasses: @passCount
      unresolvedIssue: unresolvedIssue
      initialHash: initialHash
      finalHash: @state
      tokens: totalTokens
      turns: @checker.sessionTurns
      escalations: @escalations

    if @escalations.length > 0
      console.log chalk.yellow "\n⚠ #{ @escalations.length } escalation(s) deferred for developer review:"
      for esc in @escalations
        lineDisplay = if esc.line? then ":#{ esc.line }" else ""
        console.log chalk.yellow "  • #{ esc.file }#{ lineDisplay } [#{ esc.ruleTitle }]"
        console.log chalk.gray "    #{ esc.message }"
      console.log chalk.cyan "  Detailed log written to .genie/coffee/audit/escalations.json\n"

    console.log chalk.cyan "Audit fix finished: #{ @fixCount } fixes applied across #{ @passCount } passes (total tokens: #{ totalTokens })."
    summary

export {
  AuditOrchestrator
  discoverTargetFiles
  evaluateConvergence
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
