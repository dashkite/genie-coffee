import fs from "node:fs"
import path from "node:path"
import chalk from "chalk"
import { Path } from "@dashkite/masonry-targets/helpers"
import { getRepoStateHash } from "./repo-state"
import { AuditChecker } from "./audit-checker"
import {
  AuditFixer
  ProtocolViolationError
} from "./audit-fixer"
import report from "./report"

discoverTargetFiles = ( targets, PathHelper = Path ) ->
  paths = new Set()
  return [] if !targets?

  for target, builds of targets
    for build in builds ? []
      patterns = build.glob
      root = build.root ? "."
      if patterns?
        matched = await PathHelper.glob patterns, cwd: root
        for p in matched ? []
          resolved = if root == "." then p else path.join root, p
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

class AuditOrchestrator

  constructor: ( options = {}) ->
    @options = options.audit
    @targets = options.targets
    @fix = options.fix ? true

    @checker = new AuditChecker @options
    @fixer = new AuditFixer @options if @fix

    @seen = new Set()
    @state = null
    @fixCount = 0
    @passCount = 0
    @startTime = 0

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
        for v in violations
          byFile.set v.file, [] if !byFile.has v.file
          content = fs.readFileSync v.file, "utf8"
          lines = content.split "\n"
          excerpt = if v.issue.line? then lines[ v.issue.line - 1 ]?.trim() else undefined
          issues = byFile.get v.file
          issues.push
            task: "audit"
            file: v.file
            line: v.issue.line
            column: v.issue.column ? 1
            code: v.rule.codes?[ 0 ] ? v.rule.id ? v.rule.title
            message: v.issue.message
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
        exitReason = "escalation-needs-review"
        unresolvedIssue =
          file: file
          rule: rule.title ? rule.id ? rule.codes?[ 0 ]
          issue: reviewIssue
        lineDisplay = if reviewIssue.line? then " (line #{ reviewIssue.line })" else ""
        console.warn chalk.yellow "⚠ Audit fix halted for developer review on #{ file }#{ lineDisplay } [#{ unresolvedIssue.rule }]:"
        console.warn chalk.yellow "  #{ reviewIssue.message }"
        break

      @fixCount += issueList.length
      ruleTitle = rule.title ? rule.id ? rule.codes?[ 0 ]
      lineInfo = if issueList.length == 1 && issueList[ 0 ].line?
        " (line #{ issueList[ 0 ].line })"
      else if issueList.length > 1
        " (#{ issueList.length } issues)"
      else
        ""
      msgSuffix = if issueList.length == 1
        ": #{ issueList[ 0 ].message }"
      else
        ""
      console.log chalk.blue "Fixing [#{ ruleTitle }] in #{ file }#{ lineInfo }#{ msgSuffix }"

      try
        await @fixer.fix file, rule, issueList
      catch fixError
        if fixError.isNeedsReview || ( fixError.severity == "needs-review" )
          exitReason = "escalation-needs-review"
          line = fixError.line ? ( if issueList.length == 1 then issueList[ 0 ].line else undefined )
          unresolvedIssue =
            file: file
            rule: ruleTitle
            issue:
              severity: "needs-review"
              message: fixError.message
              line: line
          lineDisplay = if line? then " (line #{ line })" else ""
          console.warn chalk.yellow "⚠ Audit fix halted for developer review on #{ file }#{ lineDisplay } [#{ ruleTitle }]:"
          console.warn chalk.yellow "  #{ fixError.message }"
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

    console.log chalk.cyan "Audit fix finished: #{ @fixCount } fixes applied across #{ @passCount } passes (total tokens: #{ totalTokens })."
    summary

export {
  AuditOrchestrator
  discoverTargetFiles
  evaluateConvergence
}
export default AuditOrchestrator
