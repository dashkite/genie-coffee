import path from "node:path"
import chalk from "chalk"
import { Path } from "@dashkite/masonry-targets/helpers"
import { getRepoStateHash as defaultGetRepoStateHash } from "./repo-state"
import { AuditClient as DefaultAuditClient } from "./audit-client"
import { AuditChecker as DefaultAuditChecker } from "./audit-checker"
import { AuditFixer as DefaultAuditFixer } from "./audit-fixer"
import defaults from "./defaults"

discoverTargetFiles = ( targets, PathHelper = Path ) ->
  paths = new Set()
  return [] if ! targets?

  for target, builds of targets
    for build in builds ? []
      patterns = build.glob
      root = build.root ? "."
      if patterns?
        matched = await PathHelper.glob patterns, cwd: root
        for p in matched ? []
          resolved = if root == "." then p else path.join root, p
          paths.add resolved

  Array.from( paths ).sort()

class AuditOrchestrator

  constructor: ( options = {}, dependencies = {} ) ->
    @options = options
    @targets = options.targets
    auditConfig = options.audit ? {}
    hasCustomMax = auditConfig.max? && Object.keys( auditConfig.max ).length > 0
    maxOpts = if hasCustomMax
      iterations: auditConfig.max.iterations ? Infinity
      tokens: auditConfig.max.tokens ? Infinity
      duration: auditConfig.max.duration ? Infinity
    else
      defaults.audit.max

    @auditOpts =
      max: maxOpts
      session:
        max: {
          defaults.audit.session.max...
          ( auditConfig.session?.max ? {} )...
        }

    @maxPasses = @auditOpts.max.iterations
    @maxDuration = @auditOpts.max.duration
    @budget = @auditOpts.max.tokens

    @getRepoHash = dependencies.getRepoStateHash ? defaultGetRepoStateHash
    @Path = dependencies.Path ? Path

    @client = dependencies.client ? new DefaultAuditClient @auditOpts
    @checker = dependencies.checker ? new DefaultAuditChecker @auditOpts,
      Object.assign {}, dependencies, client: @client
    @fixer = dependencies.fixer ? new DefaultAuditFixer @auditOpts, dependencies

    @seen = new Set()
    @state = null
    @fixCount = 0
    @passCount = 0
    @startTime = 0

  run: ->
    @startTime = Date.now()
    initialHash = @getRepoHash()
    @state = initialHash
    @seen.add @state

    exitReason = null
    unresolvedIssue = null

    console.log chalk.cyan "Starting audit:fix convergence loop (initial repo state: #{ @state.slice 0, 7 })"

    loop
      @passCount++
      elapsed = Date.now() - @startTime

      if elapsed > @maxDuration
        exitReason = "duration-limit"
        console.warn chalk.yellow "⚠ Audit fix stopped: Duration limit (#{ Math.round @maxDuration / 1000 }s) exceeded."
        break

      if @client.tokens > @budget
        exitReason = "token-budget"
        console.warn chalk.yellow "⚠ Audit fix stopped: Token budget (#{ @budget } tokens) exceeded."
        break

      if @fixCount >= @maxPasses
        exitReason = "max-passes"
        console.warn chalk.yellow "⚠ Audit fix stopped: Maximum fix passes (#{ @maxPasses }) reached."
        break

      targetFiles = await discoverTargetFiles @targets, @Path

      onCheck = ( file, ruleTitle, rule, isCached ) =>
        if ! isCached
          console.log chalk.gray "Checking [#{ ruleTitle }] in #{ file } (#{ @state.slice 0, 7 })"

      violation = await @checker.findViolation targetFiles, onCheck

      if ! violation?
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

      newHash = @getRepoHash()

      if newHash == @state
        exitReason = "quiescence-zero-delta"
        unresolvedIssue =
          file: file
          rule: ruleTitle
          issue: issueList[ 0 ]
        console.warn chalk.yellow "⚠ Quiescence reached (Zero Delta): Agent fix produced no changes on disk for #{ file } [#{ ruleTitle }]#{ lineInfo }."
        console.warn chalk.yellow "  Remaining issue requires developer review: #{ issueList[ 0 ]?.message }"
        break

      if @seen.has newHash
        exitReason = "quiescence-cycle"
        unresolvedIssue =
          file: file
          rule: ruleTitle
          issue: issueList[ 0 ]
        console.warn chalk.yellow "⚠ Quiescence reached (Cycle Detected): Repository returned to previously seen state (#{ newHash.slice 0, 7 })."
        console.warn chalk.yellow "  Conflicting rules detected around #{ file } [#{ ruleTitle }]#{ lineInfo }."
        break

      @seen.add newHash
      @state = newHash
      console.log chalk.gray "Repo state updated: #{ @state.slice 0, 7 } (Fix ##{ @fixCount })"

      await @client.recycle()

    await @client.close()

    summary =
      exitReason: exitReason
      fixCount: @fixCount
      totalPasses: @passCount
      unresolvedIssue: unresolvedIssue
      initialHash: initialHash
      finalHash: @state
      tokens: @client.tokens
      turns: @client.turns

    console.log chalk.cyan "Audit fix finished: #{ @fixCount } fixes applied across #{ @passCount } passes (total tokens: #{ @client.tokens })."
    summary

export {
  AuditOrchestrator
  discoverTargetFiles
}
export default AuditOrchestrator
